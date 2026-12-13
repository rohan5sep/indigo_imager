#!/bin/bash
# Build Ain Imager .deb packages in Docker (buildx), one per architecture.
#
# Usage: packaging/apt/build_debs.sh [-r git-ref] [-v version] [-f indigo|indigo3]
#                                    [-a "amd64 arm64"] [-b base-image] [-o out-dir] [-j jobs]
#
# Defaults: ref sky-map-overlay, version 3.2-0+skymap1, flavor indigo3,
# arches "amd64 arm64", base debian:bookworm-slim (same as upstream, and the
# release the upstream indigo3 packages are built on), out dist/debs.
#
# The source is taken from the committed git ref with `git archive`, so
# uncommitted changes in the working tree are not packaged.
#
# Env: INDIGO_APT_SOURCE - the apt line the build installs INDIGO from
# (default: the upstream repository, see the Dockerfile). Point it at a
# local copy when the upstream one is slow from inside Docker, e.g.
#   INDIGO_APT_SOURCE="deb [trusted=yes] http://host.docker.internal:8765/ppa indigo main"

set -euo pipefail

REPO_ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
REF="sky-map-overlay"
VERSION="3.2-0+skymap1"
FLAVOR="indigo3"
ARCHES="amd64 arm64"
BASE_IMAGE="debian:bookworm-slim"
OUT_DIR="$REPO_ROOT/dist/debs"
JOBS=6

while getopts "r:v:f:a:b:o:j:h" opt; do
	case "$opt" in
		r) REF="$OPTARG" ;;
		v) VERSION="$OPTARG" ;;
		f) FLAVOR="$OPTARG" ;;
		a) ARCHES="$OPTARG" ;;
		b) BASE_IMAGE="$OPTARG" ;;
		o) OUT_DIR="$OPTARG" ;;
		j) JOBS="$OPTARG" ;;
		*) sed -n '2,13p' "$0"; exit 1 ;;
	esac
done

if [ "$FLAVOR" != "indigo" ] && [ "$FLAVOR" != "indigo3" ]; then
	echo "Invalid INDIGO flavor '$FLAVOR', expected 'indigo' or 'indigo3'" >&2
	exit 1
fi

COMMIT="$(git -C "$REPO_ROOT" rev-parse --short "$REF^{commit}")"
CONTEXT="$(mktemp -d "${TMPDIR:-/tmp}/ain-deb-context.XXXXXX")"
trap 'rm -rf "$CONTEXT"' EXIT

echo "Packaging $REF ($COMMIT) as $VERSION against $FLAVOR for: $ARCHES"
git -C "$REPO_ROOT" archive --format=tar --prefix="ain-imager-$VERSION/" "$REF" | gzip >"$CONTEXT/ain-imager-$VERSION.tar.gz"
cp "$REPO_ROOT/packaging/apt/Dockerfile" "$CONTEXT/Dockerfile"
mkdir -p "$OUT_DIR"

for ARCH in $ARCHES; do
	case "$ARCH" in
		amd64) PLATFORM="linux/amd64";  NAMESPACE="amd64" ;;
		arm64) PLATFORM="linux/arm64";  NAMESPACE="arm64v8" ;;
		armhf) PLATFORM="linux/arm/v7"; NAMESPACE="arm32v7" ;;
		i386)  PLATFORM="linux/386";    NAMESPACE="i386" ;;
		*) echo "Unknown architecture '$ARCH'" >&2; exit 1 ;;
	esac
	# Use the per-architecture official image (arm64v8/debian:...), as
	# scripts/build_in_docker.sh does: a plain "debian:..." is one local
	# image shared by all platforms, and once it holds a single platform
	# the build for the other one fails to resolve it.
	case "$BASE_IMAGE" in
		*/*) IMAGE="$BASE_IMAGE" ;;
		*)   IMAGE="$NAMESPACE/$BASE_IMAGE" ;;
	esac
	echo "=== Building $ARCH ($PLATFORM, $IMAGE)"
	SOURCE_ARG=()
	if [ -n "${INDIGO_APT_SOURCE:-}" ]; then
		SOURCE_ARG=(--build-arg "INDIGO_APT_SOURCE=$INDIGO_APT_SOURCE")
	fi
	docker buildx build \
		--platform "$PLATFORM" \
		--build-arg BASE_IMAGE="$IMAGE" \
		--build-arg FLAVOR="$FLAVOR" \
		--build-arg VERSION="$VERSION" \
		--build-arg JOBS="$JOBS" \
		${SOURCE_ARG[@]+"${SOURCE_ARG[@]}"} \
		--output "type=local,dest=$OUT_DIR" \
		"$CONTEXT"
done

echo "=== Packages in $OUT_DIR"
ls -l "$OUT_DIR"/*.deb
