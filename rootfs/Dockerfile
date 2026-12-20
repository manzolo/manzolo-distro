# The root filesystem of the distro: base + one profile.
# Docker is only the builder: the container is exported and packed into a
# bootable disk image by scripts/pack.sh. Nothing here runs as a container.
# The steps are in build-rootfs.sh.
FROM debian:trixie-slim

ARG PROFILE=shell
ARG DISTRO_USER=user
ARG DISTRO_AUTOLOGIN=yes
ARG DISTRO_LANG=C.UTF-8
ARG DISTRO_TIMEZONE=UTC
ARG DISTRO_KEYBOARD=us
# A fingerprint of the package indexes (scripts/build.sh): when a package is
# published, the install step runs again instead of coming from the cache.
ARG APT_STAMP=

COPY base/ /tmp/base/
COPY profiles/${PROFILE}/ /tmp/profile/
COPY branding/ /tmp/branding/
COPY build-rootfs.sh /tmp/build-rootfs.sh
RUN /tmp/build-rootfs.sh && rm -rf /tmp/base /tmp/profile /tmp/branding /tmp/build-rootfs.sh
