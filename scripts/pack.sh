#!/bin/sh
# Runs INSIDE the builder container, as root, with the exported root
# filesystem (a tar stream) on stdin and the output directory on /out.
# Produces: /out/disk.img (ext4, whole disk), /out/vmlinuz, /out/initrd.img
set -eu

: "${IMAGE_SIZE:=4G}"
: "${HOST_UID:=0}"
: "${HOST_GID:=0}"
: "${VERSION:=dev}"
: "${DISTRO_NAME:=My Distro}"
: "${DISTRO_ID:=mydistro}"
: "${DISTRO_HOSTNAME:=mydistro}"
: "${DISTRO_USER:=user}"
: "${DISTRO_PASSWORD:=}"

root=/tmp/rootfs
mkdir -p "$root"
# --anchored: only the top-level /dev. Without it the pattern also emptied
# every directory called "dev" further down (a kernel module among them).
tar -x -C "$root" --anchored --exclude='./dev/*' --exclude='dev/*' -f -

# What "docker export" leaves empty or docker-specific.
rm -f "$root/.dockerenv" "$root/usr/sbin/policy-rc.d"
echo "$DISTRO_HOSTNAME" > "$root/etc/hostname"
cat > "$root/etc/hosts" <<EOF
127.0.0.1 localhost
127.0.1.1 $DISTRO_HOSTNAME
::1       localhost ip6-localhost ip6-loopback
EOF
rm -f "$root/etc/resolv.conf"
ln -s /run/systemd/resolve/stub-resolv.conf "$root/etc/resolv.conf"

cat > "$root/etc/fstab" <<'EOF'
LABEL=distro-root / ext4 defaults,noatime 0 1
EOF

# The password is set here and not in the Docker build, so that it never
# ends up in an image layer. Without one, sudo does not ask.
if [ -n "$DISTRO_PASSWORD" ]; then
    printf '%s:%s\n' "$DISTRO_USER" "$DISTRO_PASSWORD" | chpasswd --root "$root"
else
    echo "$DISTRO_USER ALL=(ALL) NOPASSWD: ALL" > "$root/etc/sudoers.d/distro-user"
    chmod 440 "$root/etc/sudoers.d/distro-user"
    # And no password at all, which is not the same as the locked account
    # useradd makes: after a logout the login window refused everybody.
    passwd --root "$root" -d "$DISTRO_USER" >/dev/null
fi

# The line shown above the login prompt on a text console.
# (The name and the version are read from /etc/os-release each time.)
printf '\\S{PRETTY_NAME} \\n \\l\n\n' > "$root/etc/issue"

# Extra files for this build only (make vhd: vtoyboot).
if [ -n "${PACK_EXTRA:-}" ] && [ -d "$PACK_EXTRA" ]; then
    cp -a "$PACK_EXTRA"/. "$root"/
fi

# make iso: the tree is all the next step needs (it stays in /tmp/rootfs).
if [ -n "${PACK_NO_DISK:-}" ]; then
    echo "rootfs:  $(du -sh "$root" | cut -f1) in $root"
    exit 0
fi

kernel=$(ls "$root"/boot/vmlinuz-* | sort -V | tail -n 1)
initrd=$root/boot/initrd.img-${kernel##*/vmlinuz-}
# Arch has other names, and always the same: vmlinuz-linux, initramfs-linux.img
[ -e "$initrd" ] || initrd=$root/boot/initramfs-${kernel##*/vmlinuz-}.img
cp "$kernel" /out/vmlinuz
cp "$initrd" /out/initrd.img

rm -f /out/disk.img
mke2fs -q -t ext4 -L distro-root -d "$root" /out/disk.img "$IMAGE_SIZE"

chown "$HOST_UID:$HOST_GID" /out/vmlinuz /out/initrd.img /out/disk.img
chmod 644 /out/vmlinuz /out/initrd.img

echo "kernel:  $(basename "$kernel")"
echo "rootfs:  $(du -sh "$root" | cut -f1) used, image $IMAGE_SIZE (sparse)"
