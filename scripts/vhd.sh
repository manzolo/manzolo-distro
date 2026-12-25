#!/usr/bin/env bash
# Make out/<profile>/vhd/<id>-<profile>.vhd.vtoy: the profile as a disk file
# that Ventoy boots on a real PC (UEFI). Three steps:
#   1. the profile with the generic kernel, packed in a partitioned disk
#      (EFI partition with GRUB + root);
#   2. one boot in QEMU to run vtoyboot inside it: it must run in the
#      system itself, a chroot is not enough;
#   3. raw -> fixed-size VHD, the format Ventoy wants.
set -euo pipefail

here=$(cd "$(dirname "$0")/.." && pwd)
. "$here/distro.conf"
[[ -f "$here/distro.local.conf" ]] && . "$here/distro.local.conf"
. "$here/scripts/base.sh"
size_mb=${VHD_SIZE_MB:-32768}
version=$(cat "$here/VERSION")
# the line of the boot menu
title="$DISTRO_NAME $version"
[[ $base == debian ]] || title+=" ($(. "$here/rootfs/bases/$base/base.conf" && echo "$BASE_NAME"))"
out="$out/vhd"
target="$out/$DISTRO_ID-$flavour.vhd.vtoy"
mkdir -p "$out"

image="$DISTRO_ID-distro-rootfs:$flavour"
# Always through build.sh: see scripts/iso.sh.
PROFILE=$profile ROOTFS_ONLY=1 "$here/scripts/build.sh" >/dev/null
system="$DISTRO_ID-distro-vhd:$flavour"
tools="$DISTRO_ID-distro-vhd-tools"
docker build -q -f "$here/vhd/Dockerfile.tools" -t "$tools" "$here/vhd" >/dev/null
recipe="$here/vhd/Dockerfile.system"
[[ $base == debian ]] || recipe+="-$base"
docker build -q -f "$recipe" --build-arg BASE="$image" -t "$system" "$here/vhd" >/dev/null

# The password of distro.local.conf comes last, from its hash: vtoyboot runs
# inside the system, where sudo would stop and ask for it.
extra=$(mktemp -d)
trap 'rm -rf "$extra"' EXIT
if [[ -n $DISTRO_PASSWORD ]]; then
    printf '%s' "$DISTRO_PASSWORD" | docker run --rm -i "$tools" openssl passwd -6 -stdin > "$extra/hash"
    [[ $(cat "$extra/hash") = '$6$'* ]] || { echo "no hash of the password" >&2; exit 1; }
    chmod 600 "$extra/hash"
fi
# VHD_FIRST_RUN=no: a disk for oneself, that starts as it was built.
[[ ${VHD_FIRST_RUN:-yes} != no ]] || touch "$extra/no-first-run"

echo "== 1/3 disk"
cid=$(docker create "$system" /bin/true)
trap 'docker rm -f "$cid" >/dev/null; rm -rf "$extra"' EXIT
docker export "$cid" | docker run --rm -i \
    -v "$out:/out" \
    -v "$here/scripts/pack.sh:/pack.sh:ro" -v "$here/vhd/assemble.sh:/assemble.sh:ro" \
    -e HOST_UID="$(id -u)" -e HOST_GID="$(id -g)" \
    -e DISTRO_NAME="$title" -e DISTRO_ID="$DISTRO_ID" -e DISTRO_HOSTNAME="$DISTRO_HOSTNAME" \
    -e DISTRO_USER="$DISTRO_USER" -e DISTRO_PASSWORD="" -v "$extra:/password:ro" \
    -e VERSION="$version" -e IMAGE_SIZE="$((size_mb - 102))M" -e PACK_EXTRA=/extra \
    "$tools" sh -c 'if [ -e /password/hash ]; then install -m 600 /password/hash /extra/opt/vtoyboot/password-hash; fi; if [ -e /password/no-first-run ]; then touch /extra/opt/vtoyboot/no-first-run; fi; sh /pack.sh && sh /assemble.sh'

echo "== 2/3 vtoyboot, inside the system"
log="$out/vtoyboot.log"
python3 "$here/scripts/serial-run.py" "$log" \
    'cd /opt/vtoyboot && sudo sh vtoyboot.sh; echo "VTOYBOOT-RC=$?"; sudo sh /usr/local/sbin/vhd-keep-boot; cd; sudo sh /usr/local/sbin/vhd-initrd-check; sudo sh /usr/local/sbin/vhd-finish; sync' \
    -- qemu-system-x86_64 -machine q35,accel=kvm -cpu host -smp 2 -m 2048 \
        -kernel "$out/vmlinuz" -initrd "$out/initrd.img" \
        -append "root=LABEL=distro-root rw console=ttyS0 quiet" \
        -drive "file=$out/vhd.raw,format=raw,if=none,id=d0" -device ide-hd,drive=d0 \
        -nic none -no-reboot -display none -monitor none -serial stdio
# A recent systemd writes marks for the terminal that are not seen, before the
# lines looked for here: away with them.
sed -i -e 's/\r//g' -e 's/\x1b\][^\x1b\x07]*\(\x1b\\\|\x07\)//g' -e 's/\x1b\[[0-9;?]*[a-zA-Z]//g' "$log"
grep -a -q 'VTOYBOOT-RC=0' "$log" || { echo "vtoyboot failed: see $log" >&2; exit 1; }
echo "vtoyboot: OK"
# vtoyboot's "success" does not cover this: its boot script needs tools the
# initramfs may not have. Seen on a real PC: "grep: not found", no root.
if ! grep -a -q '^INITRD-CHECKED' "$log" || grep -a -q '^INITRD-MISSING=' "$log"; then
    tr -d '\r' < "$log" | grep -a '^INITRD-MISSING=' >&2 || true
    echo "the initramfs lacks tools vtoyboot needs: see $log" >&2; exit 1
fi
grep -a -q '^BOOT-KEPT' "$log" || { echo "an update could still change how the disk starts: see $log" >&2; exit 1; }
grep -a -q "^VHD-PASSWORD=${DISTRO_PASSWORD:+set}" "$log" || { echo "the password was not set: see $log" >&2; exit 1; }
want=asked
[[ ${VHD_FIRST_RUN:-yes} != no && -e $here/rootfs/profiles/$profile/GRAPHICAL ]] || want=""
grep -a -q "^VHD-FIRST-RUN=$want\$" "$log" || { echo "the questions of the first start are not as asked: see $log" >&2; exit 1; }
echo "initramfs: has what vtoyboot's script calls"
rm -f "$out/vmlinuz" "$out/initrd.img"

echo "== 3/3 fixed VHD"
rm -f "$target"
qemu-img convert -f raw -O vpc -o subformat=fixed,force_size "$out/vhd.raw" "$target"
rm -f "$out/vhd.raw"
ls -lh "$target"
echo "copy it to the Ventoy disk as it is: the name must end in .vtoy"
