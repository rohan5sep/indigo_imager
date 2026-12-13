#!/bin/bash
# Clean-container install test for the apt repository.
#
# Usage: packaging/apt/test_install.sh <repo-dir> [image ...]
#   ARCHES="amd64 arm64" (default) selects the platforms to test.
#   INDIGO_APT_SOURCE overrides the apt line for the upstream INDIGO repo.
#   Default images: debian:bookworm debian:trixie ubuntu:24.04 ubuntu:26.04
#
# A copy of <repo-dir> is signed with a throwaway key made inside a container
# (by packaging/apt/sign_repo.sh, the script you run with your real key) and
# served over HTTP on a private Docker network. Each image then follows the
# install instructions from packaging/README.md: keyring + sources.list.d
# entry, upstream INDIGO repo for indigo3, pin, `apt install ain-imager-indigo3`.
# Every installed binary must resolve all its libraries and keep running
# headless (QT_QPA_PLATFORM=offscreen) until `timeout` stops it.
# Then a stand-in for a newer upstream release (ain-imager-indigo3 99.0-0,
# another origin) is added: with the pin apt must keep this build, and
# without the pin it must pick 99.0-0, which shows the pin is what holds it.

set -euo pipefail

if [ $# -lt 1 ]; then
	sed -n '2,19p' "$0"
	exit 1
fi

HERE="$(cd "$(dirname "$0")" && pwd)"
SRC_REPO="$(cd "$1" && pwd)"
shift
IMAGES="${*:-debian:bookworm debian:trixie ubuntu:24.04 ubuntu:26.04}"
ARCHES="${ARCHES:-amd64 arm64}"
PACKAGE="${PACKAGE:-ain-imager-indigo3}"
INDIGO_PACKAGE="${INDIGO_PACKAGE:-indigo3}"
# Where indigo3 comes from; see INDIGO_APT_SOURCE in build_debs.sh for a local copy.
INDIGO_APT_SOURCE="${INDIGO_APT_SOURCE:-deb [trusted=yes] https://indigo-astronomy.github.io/indigo_ppa/ppa indigo main}"
NET="ain-apt-test"
SERVER="ain-apt-http"

WORK="$(mktemp -d "${TMPDIR:-/tmp}/ain-apt-test.XXXXXX")"
cleanup() {
	docker rm -f "$SERVER" >/dev/null 2>&1 || true
	docker network rm "$NET" >/dev/null 2>&1 || true
	rm -rf "$WORK"
}
trap cleanup EXIT

# 1. Signed copy of the repository, throwaway key.
cp -R "$SRC_REPO" "$WORK/repo"
cp "$HERE/sign_repo.sh" "$WORK/sign_repo.sh"
# Plus a flat repository with a stand-in for a newer upstream release.
docker run --rm -v "$WORK:/work" -e PACKAGE="$PACKAGE" debian:bookworm-slim bash -euo pipefail -c '
	apt-get -qq update >/dev/null
	apt-get -qq -y install --no-install-recommends gnupg apt-utils >/dev/null 2>&1
	export GNUPGHOME="$(mktemp -d)"
	gpg --batch --quiet --passphrase "" --quick-gen-key "ain-apt throwaway test key" ed25519 sign 1d
	bash /work/sign_repo.sh /work/repo "ain-apt throwaway test key" </dev/null

	mkdir -p /tmp/newer/DEBIAN /work/repo/newer-upstream
	printf "Package: %s\nVersion: 99.0-0\nArchitecture: all\nMaintainer: test <test@invalid>\nDescription: stand-in for a newer upstream release\n" "$PACKAGE" >/tmp/newer/DEBIAN/control
	dpkg-deb --build /tmp/newer "/work/repo/newer-upstream/${PACKAGE}_99.0-0_all.deb" >/dev/null
	cd /work/repo/newer-upstream
	apt-ftparchive packages . >Packages
	apt-ftparchive -o APT::FTPArchive::Release::Origin=newer-upstream release . >/tmp/Release
	mv /tmp/Release Release
'

# 2. Serve it.
docker network create "$NET" >/dev/null
docker run -d --rm --name "$SERVER" --network "$NET" -v "$WORK/repo:/srv:ro" \
	python:3-alpine python -m http.server 8000 --directory /srv >/dev/null

# 3. Install and start the binaries in each clean image.
cat >"$WORK/in_container.sh" <<EOF
set -eu
export DEBIAN_FRONTEND=noninteractive
apt-get -qq update >/dev/null
apt-get -qq -y install --no-install-recommends ca-certificates curl >/dev/null

# --- the steps from packaging/README.md, with the test server's URL ---
install -d -m 0755 /etc/apt/keyrings
curl -fsSL http://$SERVER:8000/ain-apt.gpg -o /etc/apt/keyrings/ain-apt.gpg
echo "$INDIGO_APT_SOURCE" >/etc/apt/sources.list.d/indigo.list
echo "deb [signed-by=/etc/apt/keyrings/ain-apt.gpg] http://$SERVER:8000 stable main" >/etc/apt/sources.list.d/ain-apt.list
printf 'Package: $PACKAGE\nPin: release o=ain-apt\nPin-Priority: 900\n' >/etc/apt/preferences.d/ain-apt.pref
apt-get -qq update
apt-get -qq -y install $PACKAGE >/tmp/install.log 2>&1 || { tail -40 /tmp/install.log; exit 1; }
# ---

echo "installed: \$(dpkg-query -W -f '\${Package} \${Version} \${Architecture}' $PACKAGE), $INDIGO_PACKAGE \$(dpkg-query -W -f '\${Version}' $INDIGO_PACKAGE)"
apt-cache policy $PACKAGE | sed -n '2,3p'
FAIL=0
for BIN in \$(dpkg -L $PACKAGE | grep '^/usr/bin/'); do
	if ldd "\$BIN" | grep 'not found'; then
		echo "FAIL \$BIN: missing libraries"; FAIL=1; continue
	fi
	set +e
	QT_QPA_PLATFORM=offscreen timeout 8 "\$BIN" >/tmp/run.log 2>&1
	RC=\$?
	set -e
	if [ \$RC -eq 124 ]; then
		echo "ok   \$BIN started and kept running"
	else
		echo "FAIL \$BIN exited with \$RC:"; tail -20 /tmp/run.log; FAIL=1
	fi
done

# A newer upstream release appears in another repository.
INSTALLED=\$(dpkg-query -W -f '\${Version}' $PACKAGE)
echo "deb [trusted=yes] http://$SERVER:8000/newer-upstream ./" >/etc/apt/sources.list.d/newer-upstream.list
apt-get -qq update
CANDIDATE=\$(apt-cache policy $PACKAGE | awk '/Candidate:/{print \$2}')
if [ "\$CANDIDATE" = "\$INSTALLED" ] && ! apt-get -s upgrade | grep -q "^Inst $PACKAGE "; then
	echo "ok   pin keeps \$INSTALLED although upstream offers 99.0-0"
else
	echo "FAIL pin: candidate is \$CANDIDATE, installed \$INSTALLED"; FAIL=1
fi
mv /etc/apt/preferences.d/ain-apt.pref /tmp/ain-apt.pref
CANDIDATE=\$(apt-cache policy $PACKAGE | awk '/Candidate:/{print \$2}')
if [ "\$CANDIDATE" = "99.0-0" ]; then
	echo "ok   without the pin apt would switch to 99.0-0"
else
	echo "FAIL control: without the pin the candidate is \$CANDIDATE, expected 99.0-0"; FAIL=1
fi
exit \$FAIL
EOF

RESULTS=""
STATUS=0
for IMAGE in $IMAGES; do
	for ARCH in $ARCHES; do
		case "$ARCH" in
			amd64) NAMESPACE="amd64" ;;
			arm64) NAMESPACE="arm64v8" ;;
			armhf) NAMESPACE="arm32v7" ;;
			i386)  NAMESPACE="i386" ;;
		esac
		# Per-architecture official images, see build_debs.sh
		case "$IMAGE" in
			*/*) RUN_IMAGE="$IMAGE" ;;
			*)   RUN_IMAGE="$NAMESPACE/$IMAGE" ;;
		esac
		echo "=== $IMAGE $ARCH ($RUN_IMAGE)"
		if docker run --rm --pull always --platform "linux/$ARCH" --network "$NET" \
			-v "$WORK/in_container.sh:/in_container.sh:ro" "$RUN_IMAGE" bash /in_container.sh; then
			RESULTS="$RESULTS\nPASS $IMAGE $ARCH"
		else
			RESULTS="$RESULTS\nFAIL $IMAGE $ARCH"
			STATUS=1
		fi
	done
done
printf "=== Summary$RESULTS\n"
exit $STATUS
