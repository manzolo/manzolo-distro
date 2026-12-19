# The root filesystem of the distro: base + one profile.
# Docker is only the builder: the container is exported and packed into a
# bootable disk image by scripts/pack.sh. Nothing here runs as a container.
FROM debian:trixie-slim

ARG PROFILE=shell
ENV DEBIAN_FRONTEND=noninteractive

COPY base/packages.list /tmp/base.list
COPY profiles/${PROFILE}/ /tmp/profile/
RUN apt-get update \
 && apt-get install -y --no-install-recommends \
      $(cat /tmp/base.list /tmp/profile/packages.list | grep -Ev '^\s*(#|$)') \
 && apt-get clean \
 && rm -rf /var/lib/apt/lists/*

# Our files: first the base ones, then the profile's (which may override).
COPY base/overlay/ /
RUN if [ -d /tmp/profile/overlay ]; then cp -a /tmp/profile/overlay/. /; fi \
 && chmod 755 /usr/local/sbin/boot-report \
 && systemctl enable systemd-networkd.service systemd-resolved.service boot-report.service \
 && systemctl mask systemd-firstboot.service systemd-networkd-wait-online.service \
 && if [ -x /tmp/profile/setup.sh ]; then /tmp/profile/setup.sh; fi \
 && rm -rf /tmp/base.list /tmp/profile
