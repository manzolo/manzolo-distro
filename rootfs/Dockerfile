# Manzolo Distro root filesystem.
# Docker is only the builder: the container is exported and packed into a
# bootable disk image by scripts/pack.sh. Nothing here runs as a container.
FROM debian:trixie-slim

ENV DEBIAN_FRONTEND=noninteractive

COPY packages.list /tmp/packages.list
RUN apt-get update \
 && apt-get install -y --no-install-recommends $(grep -Ev '^\s*(#|$)' /tmp/packages.list) \
 && apt-get clean \
 && rm -rf /var/lib/apt/lists/* /tmp/packages.list

# Our files: network, autologin, boot report.
COPY overlay/ /

RUN chmod 755 /usr/local/sbin/boot-report \
 && systemctl enable systemd-networkd.service systemd-resolved.service boot-report.service \
 && systemctl mask systemd-firstboot.service systemd-networkd-wait-online.service
