#!/bin/bash
# Build the Ain Imager .app bundles on this Mac with Homebrew Qt 5, deploy
# them with macos_deploy.sh, pack them into a .dmg and render the Homebrew
# cask for it.
#
# Usage: packaging/homebrew/build_dmg.sh [-r git-ref] [-v version] [-g github-owner/repo]
#                                        [-R release-owner/repo]
#
# Defaults: ref sky-map-overlay, version 3.2-0+skymap1, homepage repo
# rohan5sep/indigo_imager, release repo rohan5sep/ain-apt (the GitHub
# repository whose release <version> carries the .dmg; the cask downloads it
# from there).
# Env: QT_PREFIX (default: brew --prefix qt@5), INDIGO_DIR (default: the
# target of the ./indigo symlink; INDIGO must be built there).
#
# Output in dist/macos:
#   AinImager-<version>-<arch>.dmg   ('+' in the version becomes '-')
#   ain-imager.rb                    (cask for the tap's Casks/ directory)

set -euo pipefail

REPO_ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
REF="sky-map-overlay"
VERSION="3.2-0+skymap1"
GITHUB_REPO="rohan5sep/indigo_imager"
RELEASE_REPO="rohan5sep/ain-apt"

while getopts "r:v:g:R:h" opt; do
	case "$opt" in
		r) REF="$OPTARG" ;;
		v) VERSION="$OPTARG" ;;
		g) GITHUB_REPO="$OPTARG" ;;
		R) RELEASE_REPO="$OPTARG" ;;
		*) sed -n '2,19p' "$0"; exit 1 ;;
	esac
done

QT_PREFIX="${QT_PREFIX:-$(brew --prefix qt@5)}"
INDIGO_DIR="${INDIGO_DIR:-$(cd "$REPO_ROOT/indigo" && pwd -P)}"
OUT_DIR="$REPO_ROOT/dist/macos"
SRC="$OUT_DIR/src"
STAGE="$OUT_DIR/stage"
FILE_VERSION="$(printf '%s' "$VERSION" | tr '+' '-')"
ARCH="$(uname -m)"
DMG="$OUT_DIR/AinImager-$FILE_VERSION-$ARCH.dmg"
APPS="ain_imager_src/ain_imager.app ain_viewer_src/ain_viewer.app ain_platesolver_src/ain_platesolver.app"

[ -x "$QT_PREFIX/bin/qmake" ] || { echo "qmake not found in $QT_PREFIX/bin (brew install qt@5)" >&2; exit 1; }
[ -f "$INDIGO_DIR/build/lib/libindigo_client.dylib" ] || { echo "INDIGO is not built in $INDIGO_DIR" >&2; exit 1; }

echo "Building $REF ($(git -C "$REPO_ROOT" rev-parse --short "$REF^{commit}")) as $VERSION with $QT_PREFIX and INDIGO in $INDIGO_DIR"
rm -rf "$SRC" "$STAGE"
mkdir -p "$SRC" "$STAGE"
git -C "$REPO_ROOT" archive "$REF" | tar -x -C "$SRC"
ln -s "$INDIGO_DIR" "$SRC/indigo"
# The working-tree deploy script, which takes MACDEPLOYQT and INDIGO_LIB from the environment
cp "$REPO_ROOT/macos_deploy.sh" "$SRC/macos_deploy.sh"
sed -i '' "s/\(AIN_VERSION \).*/\1\"$VERSION\"/" "$SRC/common_src/version.h"

cd "$SRC"
# Bundled libraries built here target the same macOS as Homebrew's Qt (11.0)
# instead of the running macOS. Homebrew's other bottles still set the floor.
export MACOSX_DEPLOYMENT_TARGET="${MACOSX_DEPLOYMENT_TARGET:-11.0}"
./build_libs.sh
"$QT_PREFIX/bin/qmake" ain_suite.pro
make -j"$(sysctl -n hw.ncpu)"
MACDEPLOYQT="$QT_PREFIX/bin/macdeployqt" INDIGO_LIB="$INDIGO_DIR/build/lib" ./macos_deploy.sh

# Every Mach-O file in the bundles may only point at the system or into the bundle.
BAD=0
MINOS="11.0"
for APP in $APPS; do
	while IFS= read -r FILE; do
		if file "$FILE" | grep -q 'Mach-O'; then
			# Load commands only; a dylib's own install name (otool -D) does not matter
			ID="$(otool -D "$FILE" | tail -n +2)"
			if otool -L "$FILE" | tail -n +2 | awk '{print $1}' | grep -v -x -F "${ID:-@none@}" | grep -E '^/(opt|Users|usr/local)/'; then
				echo "Non-bundled dependency in $FILE" >&2
				BAD=1
			fi
			V="$(otool -l "$FILE" | awk '/LC_BUILD_VERSION/{f=1} f&&/minos/{print $2; exit}')"
			if [ -n "$V" ] && [ "$(printf '%s\n%s\n' "$MINOS" "$V" | sort -V | tail -1)" = "$V" ]; then
				MINOS="$V"
			fi
		fi
	done < <(find "$APP" -type f)
	cp -R "$APP" "$STAGE/"
done
[ "$BAD" = 0 ] || { echo "Deployment left absolute paths outside the bundles" >&2; exit 1; }

ln -s /Applications "$STAGE/Applications"
hdiutil create -volname "Ain Imager $VERSION" -srcfolder "$STAGE" -ov -format UDZO "$DMG"
SHA256="$(shasum -a 256 "$DMG" | awk '{print $1}')"

case "${MINOS%%.*}" in
	11) MACOS=":big_sur" ;;
	12) MACOS=":monterey" ;;
	13) MACOS=":ventura" ;;
	14) MACOS=":sonoma" ;;
	15) MACOS=":sequoia" ;;
	26) MACOS=":tahoe" ;;
	27) MACOS=":golden_gate" ;;
	*)  echo "No Homebrew macOS symbol known for $MINOS; extend the list in $0" >&2; exit 1 ;;
esac
case "$ARCH" in
	arm64) CASK_ARCH=":arm64" ;;
	*)     CASK_ARCH=":x86_64" ;;
esac

sed -e "s|@VERSION@|$FILE_VERSION|g" \
	-e "s|@SHA256@|$SHA256|g" \
	-e "s|@GITHUB_REPO@|$GITHUB_REPO|g" \
	-e "s|@RELEASE_REPO@|$RELEASE_REPO|g" \
	-e "s|@ARCH@|$ARCH|g" \
	-e "s|@CASK_ARCH@|$CASK_ARCH|g" \
	-e "s|@MACOS@|$MACOS|g" \
	"$REPO_ROOT/packaging/homebrew/ain-imager.rb.in" >"$OUT_DIR/ain-imager.rb"

echo "=== $DMG"
echo "sha256 $SHA256, needs macOS >= $MINOS ($MACOS), $ARCH"
echo "Cask: $OUT_DIR/ain-imager.rb"
