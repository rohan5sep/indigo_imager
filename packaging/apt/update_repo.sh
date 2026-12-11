#!/bin/bash
# Add .deb packages to a flat apt repository directory and regenerate its
# indexes, ready to be signed with packaging/apt/sign_repo.sh and published
# (for example as a GitHub Pages site).
#
# Usage: packaging/apt/update_repo.sh <repo-dir> [package.deb ...]
#
# Layout produced:
#   <repo-dir>/pool/main/<x>/<package>/<package>_<version>_<arch>.deb
#   <repo-dir>/dists/stable/main/binary-<arch>/Packages{,.gz}
#   <repo-dir>/dists/stable/Release   (unsigned; sign_repo.sh adds InRelease and Release.gpg)
#
# Packages already in the pool are kept, so the repository serves every
# version that was ever added unless you delete it from the pool. The
# indexes are built by apt-ftparchive in a Debian container, so nothing but
# Docker is needed on the host.

set -euo pipefail

if [ $# -lt 1 ]; then
	sed -n '2,17p' "$0"
	exit 1
fi

REPO_DIR="$1"
shift
SUITE="${SUITE:-stable}"
COMPONENT="main"
ORIGIN="${ORIGIN:-ain-apt}"
LABEL="${LABEL:-Ain Imager}"
DESCRIPTION="${DESCRIPTION:-Ain INDIGO Imager builds (unofficial)}"

mkdir -p "$REPO_DIR"
REPO_DIR="$(cd "$REPO_DIR" && pwd)"

for DEB in "$@"; do
	NAME="$(basename "$DEB")"
	PACKAGE="${NAME%%_*}"
	case "$PACKAGE" in
		lib*) PREFIX="$(printf '%s' "$PACKAGE" | cut -c1-4)" ;;
		*)    PREFIX="$(printf '%s' "$PACKAGE" | cut -c1)" ;;
	esac
	DEST="$REPO_DIR/pool/$COMPONENT/$PREFIX/$PACKAGE"
	mkdir -p "$DEST"
	cp "$DEB" "$DEST/"
	echo "Added $NAME"
done

# GitHub Pages: serve files as they are, without Jekyll.
touch "$REPO_DIR/.nojekyll"

docker run --rm -i \
	-v "$REPO_DIR:/repo" \
	-e SUITE="$SUITE" -e COMPONENT="$COMPONENT" -e ORIGIN="$ORIGIN" -e LABEL="$LABEL" -e DESCRIPTION="$DESCRIPTION" \
	debian:bookworm-slim bash -euo pipefail <<'EOF'
apt-get -qq update >/dev/null
apt-get -qq -y install --no-install-recommends apt-utils >/dev/null
cd /repo
ARCHES="$(find pool -name '*.deb' | sed -n 's/.*_\([a-z0-9]*\)\.deb$/\1/p' | grep -v '^all$' | sort -u | tr '\n' ' ' | sed 's/ $//')"
if [ -z "$ARCHES" ]; then
	echo "No architecture-specific packages in /repo/pool" >&2
	exit 1
fi
DIST="dists/$SUITE"
rm -rf "$DIST"
for ARCH in $ARCHES; do
	BIN="$DIST/$COMPONENT/binary-$ARCH"
	mkdir -p "$BIN"
	apt-ftparchive --arch "$ARCH" packages pool >"$BIN/Packages"
	gzip -9nkf "$BIN/Packages"
	echo "$ARCH: $(grep -c '^Package:' "$BIN/Packages") package(s)"
done
apt-ftparchive \
	-o APT::FTPArchive::Release::Origin="$ORIGIN" \
	-o APT::FTPArchive::Release::Label="$LABEL" \
	-o APT::FTPArchive::Release::Suite="$SUITE" \
	-o APT::FTPArchive::Release::Codename="$SUITE" \
	-o APT::FTPArchive::Release::Architectures="$ARCHES" \
	-o APT::FTPArchive::Release::Components="$COMPONENT" \
	-o APT::FTPArchive::Release::Description="$DESCRIPTION" \
	release "$DIST" >/tmp/Release
mv /tmp/Release "$DIST/Release"
EOF

echo "Indexes written to $REPO_DIR/dists/$SUITE (unsigned)."
echo "Next: packaging/apt/sign_repo.sh $REPO_DIR <your-key-id>"
