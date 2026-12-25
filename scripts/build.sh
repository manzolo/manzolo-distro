#!/usr/bin/env bash
# Build the root filesystem with Docker and pack it into out/<profile>/disk.img.
# Nothing is installed on the host; no root needed (docker group is enough).
set -euo pipefail

here=$(cd "$(dirname "$0")/.." && pwd)
. "$here/distro.conf"
[[ -f "$here/distro.local.conf" ]] && . "$here/distro.local.conf"
. "$here/scripts/base.sh"
image="$DISTRO_ID-distro-rootfs:$flavour"
version=$(cat "$here/VERSION")
mkdir -p "$out"

# Docker's cache does not know that a repository changed: the fingerprint of
# the indexes (the author's repository, Debian's security updates) is passed
# in, so a new package rebuilds the install step. Offline, the cache stays.
case $base in
    debian) indexes=(https://ubuntu-repo.manzolo.it/dists/resolute/InRelease
                     https://deb.debian.org/debian-security/dists/trixie-security/InRelease) ;;
    ubuntu) indexes=(https://ubuntu-repo.manzolo.it/dists/resolute/InRelease
                     http://security.ubuntu.com/ubuntu/dists/resolute-security/InRelease) ;;
    arch) indexes=(https://geo.mirror.pkgbuild.com/lastupdate) ;;
esac
apt_stamp=$(for u in "${indexes[@]}"; do
                curl -fsSL --max-time 20 "$u" 2>/dev/null || true
            done | sha256sum | cut -c1-16)

# NO_CACHE=1 rebuilds every step, to prove the recipe from zero.
# PACKAGE_TO=folder: only the package of our own files, there (scripts/package.sh).
what=(-t "$image")
[[ -n ${PACKAGE_TO:-} ]] && what=(--target package-out --output "type=local,dest=$PACKAGE_TO")
docker build --pull ${NO_CACHE:+--no-cache} --build-arg PROFILE="$profile" --build-arg BASE="$base" --build-arg APT_STAMP="$apt_stamp" \
    --build-arg DISTRO_ID="$DISTRO_ID" --build-arg DISTRO_NAME="$DISTRO_NAME" --build-arg DISTRO_VERSION="$version" \
    --build-arg DISTRO_USER="$DISTRO_USER" --build-arg DISTRO_AUTOLOGIN="$DISTRO_AUTOLOGIN" \
    --build-arg DISTRO_LANG="$DISTRO_LANG" --build-arg DISTRO_TIMEZONE="$DISTRO_TIMEZONE" \
    --build-arg DISTRO_KEYBOARD="$DISTRO_KEYBOARD" \
    "${what[@]}" "$here/rootfs"
[[ -z ${PACKAGE_TO:-} ]] || exit 0
# ROOTFS_ONLY=1: the image is all that is wanted (scripts/iso.sh, vhd.sh).
[[ -n ${ROOTFS_ONLY:-} ]] && exit 0

cid=$(docker create "$image" /bin/true)
trap 'docker rm -f "$cid" >/dev/null' EXIT

docker export "$cid" | docker run --rm -i \
    -v "$out:/out" \
    -v "$here/scripts/pack.sh:/pack.sh:ro" \
    -e HOST_UID="$(id -u)" -e HOST_GID="$(id -g)" \
    -e DISTRO_NAME="$DISTRO_NAME" -e DISTRO_ID="$DISTRO_ID" -e DISTRO_HOSTNAME="$DISTRO_HOSTNAME" \
    -e DISTRO_USER="$DISTRO_USER" -e DISTRO_PASSWORD="$DISTRO_PASSWORD" \
    -e VERSION="$version" -e IMAGE_SIZE="${IMAGE_SIZE:-4G}" \
    "$image" sh /pack.sh

ls -lh "$out"
