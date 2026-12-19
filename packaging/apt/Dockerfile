# Builds the Ain Imager .deb for one architecture, the same way
# scripts/build_in_docker.sh does, and exports only the .deb files.
# Driven by packaging/apt/build_debs.sh; the build context holds just the
# source tarball made by `git archive`.

ARG BASE_IMAGE=debian:bookworm-slim
FROM ${BASE_IMAGE} AS build

ARG FLAVOR=indigo3
ARG VERSION
ARG JOBS=6
ARG INDIGO_APT_SOURCE="deb [trusted=yes] https://indigo-astronomy.github.io/indigo_ppa/ppa indigo main"

# Same package list as scripts/build_in_docker.sh
RUN apt-get -y update && apt-get -y install wget unzip build-essential autoconf autotools-dev libtool cmake libudev-dev libavahi-compat-libdnssd-dev libusb-1.0-0-dev fxload libcurl4-gnutls-dev libgphoto2-dev libz-dev git curl bsdmainutils qtbase5-dev qtmultimedia5-dev devscripts cdbs apt-transport-https ca-certificates
RUN echo "${INDIGO_APT_SOURCE}" >/etc/apt/sources.list.d/indigo.list \
	&& apt-get update \
	&& apt-get -y install ${FLAVOR} \
	&& rm -rf /var/lib/apt/lists/*

ENV AIN_INDIGO_FLAVOR=${FLAVOR}
WORKDIR /build
COPY ain-imager-${VERSION}.tar.gz .
RUN tar -zxf ain-imager-${VERSION}.tar.gz && rm ain-imager-${VERSION}.tar.gz
WORKDIR /build/ain-imager-${VERSION}
# The package needs at least the INDIGO it is compiled against: libindigo has
# no shlibs file, so dpkg-shlibdeps cannot add that to Depends itself.
RUN V="$(dpkg-query -W -f='${Version}' ${FLAVOR})" \
	&& for f in debian/control debian/control.${FLAVOR}; do \
		if [ -f "$f" ]; then sed -i -E "/^Depends:/ s/, *${FLAVOR} *\$/, ${FLAVOR} (>= $V)/" "$f"; fi; \
	done \
	&& grep -h '^Depends:' debian/control.${FLAVOR} 2>/dev/null || grep -h '^Depends:' debian/control
RUN qmake \
	&& DEB_BUILD_PARALLEL=1 DEB_BUILD_OPTIONS="parallel=${JOBS}" scripts/builddeb.sh "${VERSION}" "${FLAVOR}" \
	&& mkdir /out \
	&& cp ../*.deb /out/ \
	&& rm -f /out/*-dbgsym_*.deb

FROM scratch
COPY --from=build /out/ /
