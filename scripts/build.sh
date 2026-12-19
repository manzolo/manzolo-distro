#!/usr/bin/env bash
# Build the root filesystem with Docker and pack it into out/<profile>/disk.img.
# Nothing is installed on the host; no root needed (docker group is enough).
set -euo pipefail

here=$(cd "$(dirname "$0")/.." && pwd)
. "$here/distro.conf"
profile=${PROFILE:-shell}
[[ -d "$here/rootfs/profiles/$profile" ]] || { echo "unknown profile: $profile (see rootfs/profiles/)" >&2; exit 1; }
image="$DISTRO_ID-distro-rootfs:$profile"
version=$(cat "$here/VERSION")
out="$here/out/${PROFILE:-shell}"
mkdir -p "$out"

docker build --build-arg PROFILE="$profile" -t "$image" "$here/rootfs"

cid=$(docker create "$image" /bin/true)
trap 'docker rm -f "$cid" >/dev/null' EXIT

docker export "$cid" | docker run --rm -i \
    -v "$out:/out" \
    -v "$here/scripts/pack.sh:/pack.sh:ro" \
    -e HOST_UID="$(id -u)" -e HOST_GID="$(id -g)" \
    -e DISTRO_NAME="$DISTRO_NAME" -e DISTRO_ID="$DISTRO_ID" -e DISTRO_HOSTNAME="$DISTRO_HOSTNAME" \
    -e VERSION="$version" -e IMAGE_SIZE="${IMAGE_SIZE:-2G}" \
    "$image" sh /pack.sh

ls -lh "$out"
