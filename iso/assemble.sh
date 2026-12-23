#!/bin/sh
# Runs INSIDE the tools container, after pack.sh left the finished root file
# system in /tmp/rootfs. Builds /out/<name>.iso: live/filesystem.squashfs,
# the kernel and initramfs next to it, GRUB for BIOS and UEFI.
set -eu
: "${HOST_UID:=0}"; : "${HOST_GID:=0}"
: "${DISTRO_NAME:=My Distro}"; : "${VERSION:=dev}"; : "${ISO_NAME:=distro.iso}"
root=/tmp/rootfs
tree=/tmp/iso
mkdir -p "$tree/live" "$tree/boot/grub"

kernel=$(ls "$root"/boot/vmlinuz-* | sort -V | tail -n 1)
initrd=$(ls "$root"/boot/initrd.img-* | sort -V | tail -n 1)
cp "$kernel" "$tree/live/vmlinuz"
cp "$initrd" "$tree/live/initrd.img"

# pack.sh wrote the fstab of the disk image; a live system has no such
# disk, and systemd would wait for it before giving up.
echo "# live system: the root is the medium plus a layer in RAM" > "$root/etc/fstab"

mksquashfs "$root" "$tree/live/filesystem.squashfs" -comp xz -noappend -quiet -e boot

# console=ttyS0 first, tty0 last: the screen keeps the boot messages, and a
# serial line (the tests in QEMU) still gets a login. "splash": the boot
# screen of the graphical profiles (plymouth; Esc shows the messages), which
# without plymouth.ignore-serial-consoles would give way to ttyS0.
# The colours: a text screen has sixteen, and brown is its orange.
cat > "$tree/boot/grub/grub.cfg" <<CFG
set timeout=3
set menu_color_normal=light-gray/black
set menu_color_highlight=white/brown
menuentry "$DISTRO_NAME $VERSION (live)" {
    linux /live/vmlinuz boot=live console=ttyS0 console=tty0 quiet splash plymouth.ignore-serial-consoles
    initrd /live/initrd.img
}
menuentry "$DISTRO_NAME $VERSION (live, in RAM: the medium can be removed)" {
    linux /live/vmlinuz boot=live toram console=ttyS0 console=tty0 quiet splash plymouth.ignore-serial-consoles
    initrd /live/initrd.img
}
CFG

label=$(echo "$DISTRO_NAME" | tr -cd 'A-Za-z0-9' | cut -c1-24 | tr a-z A-Z)
grub-mkrescue -o "/out/$ISO_NAME" "$tree" -- -volid "$label" >/dev/null 2>&1 \
    || { grub-mkrescue -o "/out/$ISO_NAME" "$tree" -- -volid "$label"; exit 1; }
chown "$HOST_UID:$HOST_GID" "/out/$ISO_NAME"
echo "iso:     $ISO_NAME, $(du -h "/out/$ISO_NAME" | cut -f1), system $(du -h "$tree/live/filesystem.squashfs" | cut -f1) compressed, boots $(basename "$kernel")"
