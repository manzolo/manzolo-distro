#!/usr/bin/env bash
# Build the root filesystem with Docker and pack it into out/<profile>/disk.img.
# Nothing is installed on the host; no root needed (docker group is enough).
set -euo pipefail

here=$(cd "$(dirname "$0")/.." && pwd)
. "$here/distro.conf"
[[ -f "$here/distro.local.conf" ]] && . "$here/distro.local.conf"
profile=${PROFILE:-shell}
[[ -d "$here/rootfs/profiles/$profile" ]] || { echo "unknown profile: $profile (see rootfs/profiles/)" >&2; exit 1; }
image="$DISTRO_ID-distro-rootfs:$profile"
version=$(cat "$here/VERSION")
out="$here/out/${PROFILE:-shell}"
mkdir -p "$out"

# NO_CACHE=1 rebuilds every step, to prove the recipe from zero.
docker build ${NO_CACHE:+--no-cache} --build-arg PROFILE="$profile" \
    --build-arg DISTRO_USER="$DISTRO_USER" --build-arg DISTRO_AUTOLOGIN="$DISTRO_AUTOLOGIN" \
    --build-arg DISTRO_LANG="$DISTRO_LANG" --build-arg DISTRO_TIMEZONE="$DISTRO_TIMEZONE" \
    --build-arg DISTRO_KEYBOARD="$DISTRO_KEYBOARD" \
    -t "$image" "$here/rootfs"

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
