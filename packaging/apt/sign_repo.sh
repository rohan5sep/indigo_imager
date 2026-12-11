#!/bin/bash
# Sign an apt repository made by packaging/apt/update_repo.sh and export the
# public key that users install as the repository keyring.
#
# Usage: packaging/apt/sign_repo.sh <repo-dir> <gpg-key-id-or-fingerprint>
#
# Writes:
#   <repo-dir>/dists/<suite>/InRelease     (clear-signed Release)
#   <repo-dir>/dists/<suite>/Release.gpg   (detached signature)
#   <repo-dir>/ain-apt.gpg                 (binary public key, for signed-by=)
#   <repo-dir>/ain-apt.asc                 (armored public key)
#
# gpg asks for the key's passphrase itself (pinentry); this script never
# reads or stores it. Uses $GNUPGHOME if set.

set -euo pipefail

if [ $# -ne 2 ]; then
	sed -n '2,15p' "$0"
	exit 1
fi

REPO_DIR="$1"
KEY="$2"
SUITE="${SUITE:-stable}"
RELEASE="$REPO_DIR/dists/$SUITE/Release"

if [ ! -f "$RELEASE" ]; then
	echo "$RELEASE not found; run packaging/apt/update_repo.sh first" >&2
	exit 1
fi
command -v gpg >/dev/null || { echo "gpg not found (macOS: brew install gnupg)" >&2; exit 1; }

if [ -z "${GPG_TTY:-}" ] && tty -s; then
	export GPG_TTY="$(tty)"
fi
rm -f "$REPO_DIR/dists/$SUITE/InRelease" "$REPO_DIR/dists/$SUITE/Release.gpg"
gpg --yes --local-user "$KEY" --digest-algo SHA512 --clearsign --output "$REPO_DIR/dists/$SUITE/InRelease" "$RELEASE"
gpg --yes --local-user "$KEY" --digest-algo SHA512 --armor --detach-sign --output "$REPO_DIR/dists/$SUITE/Release.gpg" "$RELEASE"
gpg --batch --yes --export "$KEY" >"$REPO_DIR/ain-apt.gpg"
gpg --batch --yes --armor --export "$KEY" >"$REPO_DIR/ain-apt.asc"

gpg --batch --verify "$REPO_DIR/dists/$SUITE/InRelease"
echo "Signed $REPO_DIR/dists/$SUITE with $KEY"
