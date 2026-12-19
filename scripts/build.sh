#!/usr/bin/env bash
# Build the root filesystem with Docker and pack it into out/manzolo.img.
# Nothing is installed on the host; no root needed (docker group is enough).
set -euo pipefail

here=$(cd "$(dirname "$0")/.." && pwd)
image=manzolo-distro-rootfs
version=$(cat "$here/VERSION")
out="$here/out"
mkdir -p "$out"

docker build -t "$image" "$here/rootfs"

cid=$(docker create "$image" /bin/true)
trap 'docker rm -f "$cid" >/dev/null' EXIT

docker export "$cid" | docker run --rm -i \
    -v "$out:/out" \
    -v "$here/scripts/pack.sh:/pack.sh:ro" \
    -e HOST_UID="$(id -u)" -e HOST_GID="$(id -g)" \
    -e VERSION="$version" -e IMAGE_SIZE="${IMAGE_SIZE:-2G}" \
    "$image" sh /pack.sh

ls -lh "$out"
