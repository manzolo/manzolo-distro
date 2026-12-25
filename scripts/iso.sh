#!/usr/bin/env bash
# Make out/<profile>/iso/<id>-<profile>-<version>.iso: PROFILE as a live ISO
# that boots on BIOS and UEFI, from a DVD, a USB stick (dd) or Ventoy.
# Two steps: the system image with live-boot, then pack + squashfs + GRUB.
set -euo pipefail
# On Ubuntu and Arch there is the disk file for Ventoy (make vhd), no more.
[[ ${BASE:-debian} == debian ]] || { echo "only with BASE=debian, for now" >&2; exit 1; }

here=$(cd "$(dirname "$0")/.." && pwd)
. "$here/distro.conf"
[[ -f "$here/distro.local.conf" ]] && . "$here/distro.local.conf"
profile=${PROFILE:-shell}
[[ -d "$here/rootfs/profiles/$profile" ]] || { echo "unknown profile: $profile" >&2; exit 1; }
version=$(cat "$here/VERSION")
out="$here/out/$profile/iso"
name="$DISTRO_ID-$profile-$version.iso"
mkdir -p "$out"

# A published ISO must not carry a password: whoever downloads it would
# know it. ISO_ALLOW_PASSWORD=1 for a private build.
if [[ -n "$DISTRO_PASSWORD" && -z "${ISO_ALLOW_PASSWORD:-}" ]]; then
    echo "DISTRO_PASSWORD is set (distro.local.conf): an ISO is meant to be shared." >&2
    echo "Remove it, or ISO_ALLOW_PASSWORD=1 for an ISO that stays with you." >&2
    exit 1
fi

base="$DISTRO_ID-distro-rootfs:$profile"
# Always through build.sh: an image left from an earlier day would carry the
# packages of that day (the cache keeps what has not changed).
PROFILE=$profile ROOTFS_ONLY=1 "$here/scripts/build.sh" >/dev/null
system="$DISTRO_ID-distro-iso:$profile"
tools="$DISTRO_ID-distro-iso-tools"
docker build -q -f "$here/iso/Dockerfile.tools" -t "$tools" "$here/iso" >/dev/null
docker build -q -f "$here/iso/Dockerfile.system" --build-arg BASE="$base" -t "$system" "$here/iso" >/dev/null

cid=$(docker create "$system" /bin/true)
trap 'docker rm -f "$cid" >/dev/null' EXIT
docker export "$cid" | docker run --rm -i \
    -v "$out:/out" \
    -v "$here/scripts/pack.sh:/pack.sh:ro" -v "$here/iso/assemble.sh:/assemble.sh:ro" \
    -e HOST_UID="$(id -u)" -e HOST_GID="$(id -g)" \
    -e DISTRO_NAME="$DISTRO_NAME" -e DISTRO_ID="$DISTRO_ID" -e DISTRO_HOSTNAME="$DISTRO_HOSTNAME" \
    -e DISTRO_USER="$DISTRO_USER" -e DISTRO_PASSWORD="$DISTRO_PASSWORD" \
    -e VERSION="$version" -e PACK_NO_DISK=1 -e ISO_NAME="$name" \
    "$tools" sh -c 'sh /pack.sh && sh /assemble.sh'

(cd "$out" && sha256sum "$name" > "$name.sha256")
ls -lh "$out"
