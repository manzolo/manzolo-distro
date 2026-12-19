#!/bin/sh
# Runs INSIDE the builder container, as root, with the exported root
# filesystem (a tar stream) on stdin and the output directory on /out.
# Produces: /out/manzolo.img (ext4, whole disk), /out/vmlinuz, /out/initrd.img
set -eu

: "${IMAGE_SIZE:=2G}"
: "${HOST_UID:=0}"
: "${HOST_GID:=0}"
: "${VERSION:=dev}"

root=/tmp/rootfs
mkdir -p "$root"
tar -x -C "$root" --exclude='./dev/*' --exclude='dev/*' -f -

# What "docker export" leaves empty or docker-specific.
rm -f "$root/.dockerenv" "$root/usr/sbin/policy-rc.d"
echo manzolo > "$root/etc/hostname"
cat > "$root/etc/hosts" <<'EOF'
127.0.0.1 localhost
127.0.1.1 manzolo
::1       localhost ip6-localhost ip6-loopback
EOF
rm -f "$root/etc/resolv.conf"
ln -s /run/systemd/resolve/stub-resolv.conf "$root/etc/resolv.conf"

cat > "$root/etc/fstab" <<'EOF'
LABEL=manzolo-root / ext4 defaults,noatime 0 1
EOF

rm -f "$root/etc/os-release"
cat > "$root/etc/os-release" <<EOF
PRETTY_NAME="Manzolo Distro $VERSION"
NAME="Manzolo Distro"
VERSION_ID="$VERSION"
ID=manzolo
ID_LIKE=debian
EOF

kernel=$(ls "$root"/boot/vmlinuz-* | sort -V | tail -n 1)
initrd=$(ls "$root"/boot/initrd.img-* | sort -V | tail -n 1)
cp "$kernel" /out/vmlinuz
cp "$initrd" /out/initrd.img

rm -f /out/manzolo.img
mke2fs -q -t ext4 -L manzolo-root -d "$root" /out/manzolo.img "$IMAGE_SIZE"

chown "$HOST_UID:$HOST_GID" /out/vmlinuz /out/initrd.img /out/manzolo.img
chmod 644 /out/vmlinuz /out/initrd.img

echo "kernel:  $(basename "$kernel")"
echo "rootfs:  $(du -sh "$root" | cut -f1) used, image $IMAGE_SIZE (sparse)"
