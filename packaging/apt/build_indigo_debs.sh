#!/bin/bash
# Build INDIGO (indigo3) .debs from an INDIGO source checkout in Docker, for
# when Ain Imager needs a newer INDIGO than the one upstream has published.
#
# Usage: packaging/apt/build_indigo_debs.sh [-s indigo-source] [-p prerelease]
#                                           [-a "amd64 arm64"] [-o out-dir]
#
# Defaults: source = the target of the ./indigo symlink, prerelease "ain1",
# arches "amd64 arm64", out dist/indigo-debs.
#
# The steps are the ones of INDIGO's own tools/build_debs.sh (same base
# image, packages and `make package package-solver`), run with buildx so the
# architectures can build side by side. The version is the one in INDIGO's
# Makefile with the pre-release marker added: build 12 becomes 3.0-12~ain1,
# which dpkg sorts above upstream's 3.0-11 and below upstream's own 3.0-12,
# so apt moves to upstream's package once it is published. The source is
# taken from the committed HEAD with `git archive`.
#
# Output: indigo3_<version>_<arch>.deb and indigo3-solver_<version>_<arch>.deb,
# the names packaging/apt/update_repo.sh expects. INDIGO's own build names
# them indigo3-<version>-<arch>.deb; they are repacked with xz -9e, which
# takes the amd64 package from about 99 MiB to about 71 MiB, well under
# GitHub's 100 MiB limit for a file in the repository that hosts the apt repo.
# -N only does that renaming and repacking for the .debs already in out-dir.

set -euo pipefail

REPO_ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
SRC=""
PRERELEASE="ain1"
ARCHES="amd64 arm64"
OUT_DIR="$REPO_ROOT/dist/indigo-debs"
NORMALIZE_ONLY=0

while getopts "s:p:a:o:Nh" opt; do
	case "$opt" in
		s) SRC="$OPTARG" ;;
		p) PRERELEASE="$OPTARG" ;;
		a) ARCHES="$OPTARG" ;;
		o) OUT_DIR="$OPTARG" ;;
		N) NORMALIZE_ONLY=1 ;;
		*) sed -n '2,25p' "$0"; exit 1 ;;
	esac
done

# Rename INDIGO's indigo3-<version>-<arch>.deb to <package>_<version>_<arch>.deb
# and repack it with xz -9e; the contents stay as they are.
normalize() {
	mkdir -p "$OUT_DIR"
	docker run --rm -v "$OUT_DIR:/out" debian:bookworm-slim bash -euo pipefail -c '
		cd /out
		for f in indigo*-*.deb; do
			[ -e "$f" ] || continue
			case "$f" in *_*_*.deb) continue ;; esac
			n="$(dpkg-deb -f "$f" Package)_$(dpkg-deb -f "$f" Version)_$(dpkg-deb -f "$f" Architecture).deb"
			rm -rf /tmp/x && dpkg-deb -R "$f" /tmp/x
			dpkg-deb -Zxz -z9 -Sextreme --build /tmp/x "$n" >/dev/null
			rm -f "$f"
			echo "$f -> $n ($(stat -c %s "$n") bytes)"
		done'
}
if [ "$NORMALIZE_ONLY" = 1 ]; then
	normalize
	exit 0
fi
[ -n "$SRC" ] || SRC="$(cd "$REPO_ROOT/indigo" 2>/dev/null && pwd -P)" || true
[ -n "$SRC" ] && [ -f "$SRC/Makefile" ] || { echo "No INDIGO source; pass -s <dir>" >&2; exit 1; }
SRC="$(cd "$SRC" && pwd -P)"

INDIGO_VERSION="$(sed -n 's/^INDIGO_VERSION *= *//p' "$SRC/Makefile" | head -1)"
INDIGO_BUILD="$(sed -n 's/^INDIGO_BUILD *= *//p' "$SRC/Makefile" | head -1)"
VERSION="$INDIGO_VERSION-$INDIGO_BUILD~$PRERELEASE"
case "$INDIGO_VERSION" in 3.*) PACKAGE="indigo3" ;; *) PACKAGE="indigo" ;; esac

if [ -n "$(git -C "$SRC" status --porcelain --untracked-files=no)" ]; then
	echo "Note: $SRC has uncommitted changes; they are not built (git archive HEAD)." >&2
fi
echo "=== INDIGO $VERSION from $SRC at $(git -C "$SRC" rev-parse --short HEAD)"

WORK="$(mktemp -d "${TMPDIR:-/tmp}/indigo-deb.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT
NAME="indigo-$VERSION"
git -C "$SRC" archive --prefix="$NAME/" HEAD | tar -x -C "$WORK"
# The marker goes into the package version only; INDIGO_BUILD stays as is.
sed -i.bak "s/^INDIGO_PRERELEASE *=.*/INDIGO_PRERELEASE = $PRERELEASE/" "$WORK/$NAME/Makefile"
rm -f "$WORK/$NAME/Makefile.bak"
tar -czf "$WORK/$NAME.tar.gz" -C "$WORK" "$NAME"
rm -rf "${WORK:?}/$NAME"

cat >"$WORK/Dockerfile" <<EOF
ARG BASE_IMAGE
FROM \${BASE_IMAGE} AS build
RUN apt-get -y update && apt-get -y install wget unzip build-essential autoconf autotools-dev libtool cmake libudev-dev libavahi-compat-libdnssd-dev libusb-1.0-0-dev libcurl4-gnutls-dev libgphoto2-dev libz-dev git patchelf curl bsdmainutils
COPY $NAME.tar.gz /
WORKDIR /
RUN tar -zxf $NAME.tar.gz && rm $NAME.tar.gz
WORKDIR /$NAME/indigo_drivers/ccd_qhy/bin_externals/pthread_yield_compat
RUN make patchlib
WORKDIR /$NAME
RUN make package package-solver && mkdir /out && cp ${PACKAGE}-*.deb /out/

FROM scratch
COPY --from=build /out/ /
EOF

mkdir -p "$OUT_DIR"
PIDS=()
for ARCH in $ARCHES; do
	case "$ARCH" in
		amd64) PLATFORM="linux/amd64";  IMAGE="amd64/debian:bookworm-slim" ;;
		arm64) PLATFORM="linux/arm64";  IMAGE="arm64v8/debian:bookworm-slim" ;;
		armhf) PLATFORM="linux/arm/v7"; IMAGE="arm32v7/debian:bookworm-slim" ;;
		i386)  PLATFORM="linux/386";    IMAGE="i386/debian:bookworm-slim" ;;
		*) echo "Unknown architecture '$ARCH'" >&2; exit 1 ;;
	esac
	echo "=== Building $ARCH ($PLATFORM, $IMAGE), log $OUT_DIR/build-$ARCH.log"
	docker buildx build --platform "$PLATFORM" --build-arg BASE_IMAGE="$IMAGE" \
		--progress plain --output "type=local,dest=$OUT_DIR" "$WORK" >"$OUT_DIR/build-$ARCH.log" 2>&1 &
	PIDS+=("$!:$ARCH")
done
FAILED=0
for P in "${PIDS[@]}"; do
	if wait "${P%%:*}"; then echo "ok   ${P##*:}"; else echo "FAIL ${P##*:} (see $OUT_DIR/build-${P##*:}.log)"; FAILED=1; fi
done
normalize
echo "=== Packages in $OUT_DIR"
ls -l "$OUT_DIR"/*.deb 2>/dev/null || true
exit "$FAILED"
