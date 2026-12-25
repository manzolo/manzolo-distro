#!/bin/sh
# Runs INSIDE the tools container, after pack.sh left /out/disk.img (the root
# file system). Builds /out/vhd.raw: GPT, an EFI partition with GRUB, the root.
set -eu
: "${HOST_UID:=0}"; : "${HOST_GID:=0}"
: "${DISTRO_NAME:=My Distro}"
esp_mb=100
root_bytes=$(stat -c %s /out/disk.img)
root_mb=$((root_bytes / 1048576))

kernel=$(basename "$(ls /tmp/rootfs/boot/vmlinuz-* | sort -V | tail -n 1)")
initrd="initrd.img-${kernel#vmlinuz-}"
[ -e "/tmp/rootfs/boot/$initrd" ] || initrd="initramfs-${kernel#vmlinuz-}.img"    # Arch

# GRUB as one file. Its built-in configuration only finds the EFI partition
# and reads the real one from there, so that it can be changed with mcopy.
cat > /tmp/embed.cfg <<'EOF'
search --no-floppy --label DISTROEFI --set=esp
configfile ($esp)/EFI/BOOT/grub.cfg
EOF
grub-mkstandalone -O x86_64-efi -o /tmp/BOOTX64.EFI \
    --modules="part_gpt part_msdos fat ext2 search search_label configfile normal linux echo all_video" \
    "boot/grub/grub.cfg=/tmp/embed.cfg"
cat > /tmp/grub.cfg <<EOF
set timeout=2
menuentry "$DISTRO_NAME" {
    search --no-floppy --label distro-root --set=root
    linux /boot/$kernel root=LABEL=distro-root rw quiet splash plymouth.ignore-serial-consoles
    initrd /boot/$initrd
}
EOF

rm -f /tmp/esp.img
truncate -s ${esp_mb}M /tmp/esp.img
mkfs.vfat -F 32 -n DISTROEFI /tmp/esp.img >/dev/null
mmd -i /tmp/esp.img ::/EFI ::/EFI/BOOT
mcopy -i /tmp/esp.img /tmp/BOOTX64.EFI /tmp/grub.cfg ::/EFI/BOOT/

rm -f /out/vhd.raw
truncate -s $((1 + esp_mb + root_mb + 1))M /out/vhd.raw
sfdisk -q /out/vhd.raw <<EOF
label: gpt
start=1MiB, size=${esp_mb}MiB, type=U, name=EFI
start=$((1 + esp_mb))MiB, size=${root_mb}MiB, type=L, name=root
EOF
dd if=/tmp/esp.img of=/out/vhd.raw bs=1M seek=1 conv=notrunc,sparse status=none
dd if=/out/disk.img of=/out/vhd.raw bs=1M seek=$((1 + esp_mb)) conv=notrunc,sparse status=none
rm -f /out/disk.img
chown "$HOST_UID:$HOST_GID" /out/vhd.raw
echo "disk:    $((1 + esp_mb + root_mb + 1)) MiB, EFI + root, boots $kernel"
