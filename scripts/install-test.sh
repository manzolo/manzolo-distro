#!/usr/bin/env bash
# Install a live ISO on an empty disk in QEMU, then boot that disk alone,
# with BIOS and with UEFI, and check the installed system.
#   scripts/install-test.sh out/shell/iso/manzolo-shell-<version>.iso
# Text profiles only: the serial console is where it reads the answers.
set -euo pipefail
here=$(cd "$(dirname "$0")/.." && pwd)
iso=$1
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
ovmf_code=/usr/share/OVMF/OVMF_CODE_4M.fd
ovmf_vars=/usr/share/OVMF/OVMF_VARS_4M.fd
disk=$work/disk.img
truncate -s 8G "$disk"
qemu=(qemu-system-x86_64 -machine q35,accel=kvm -cpu host -m 2048 -nic none -no-reboot
      -display none -monitor none -serial stdio)
# One line: sudo throws away what was typed ahead, so a second line sent
# with the first would be lost.
one_line() { tr '\n' ';' <<< "$1" | sed 's/;$//'; }
# The answers are the lines that start with them: the command itself, echoed
# by the terminal, holds the same words after the prompt. The terminal's
# escape sequences go first: one can come before the first answer.
answers() { tr -d '\r' < "$1" | sed 's/\x1b\[[0-9;?]*[A-Za-z]//g' | grep -a -o -E "^$2" | sort -u | tr '\n' ' ' || true; }
fail=0

# 1. From the live ISO on a USB stick, the way a PC is installed: the stick
#    (writable, so only the installer's own check keeps it safe) is refused,
#    the empty disk is installed. A copy of the ISO: a broken check must not
#    damage the real one.
cp --reflink=auto "$iso" "$work/stick.img"
install='printf "%s\n" test-secret > /tmp/pw
sudo distro-install --disk /dev/sda --password-file /tmp/pw --yes; echo "REFUSED=$?"
sudo distro-install --disk /dev/vda --hostname testbox --password-file /tmp/pw --yes > /tmp/install.log 2>&1; echo "INSTALLED=$?"
tail -n 15 /tmp/install.log'
timeout 900 python3 "$here/scripts/serial-run.py" "$work/install.log" "$(one_line "$install")" -- \
    "${qemu[@]}" -device qemu-xhci -drive "if=none,id=stick,format=raw,file=$work/stick.img" \
    -device usb-storage,drive=stick,bootindex=0 -drive "file=$disk,format=raw,if=virtio" || true
cmp -s "$iso" "$work/stick.img" || { echo "install: FAIL (the USB stick was written to)"; fail=1; }
got=$(answers "$work/install.log" '(REFUSED|INSTALLED)=[0-9]+')
if [[ $got == "INSTALLED=0 REFUSED=1 " ]]; then
    echo "install: OK ($got)"
else
    echo "install: FAIL (got: ${got:-nothing})"; tail -40 "$work/install.log" | tr -d '\r'; exit 1
fi

# 2. The disk alone: root on the disk, the name given, sudo asking for the
#    password given (and accepting it), nothing failed.
check='echo "ROOT=$(findmnt -n -o FSTYPE /)"; echo "EFI=$(findmnt -n -o FSTYPE /boot/efi)"
echo "HOST=$(hostname)"; echo "STATE=$(systemctl is-system-running --wait)"
sudo -n true 2>/dev/null && echo SUDO=free || echo SUDO=asks
echo test-secret | sudo -S -p "" true && echo PASSWORD=ok
systemctl --failed --no-legend --plain | sed "s/^/FAILED-UNIT /"'
for fw in bios uefi; do
    firmware=()
    if [[ $fw = uefi ]]; then
        cp "$ovmf_vars" "$work/vars.fd"
        firmware=(-drive "if=pflash,format=raw,readonly=on,file=$ovmf_code" -drive "if=pflash,format=raw,file=$work/vars.fd")
    fi
    log=$work/$fw.log
    timeout 300 python3 "$here/scripts/serial-run.py" "$log" "$(one_line "$check")" -- \
        "${qemu[@]}" "${firmware[@]}" -drive "file=$disk,format=raw,if=virtio" || true
    got=$(answers "$log" '(ROOT|EFI|HOST|STATE|SUDO|PASSWORD)=[a-z0-9]+')
    if [[ $got == "EFI=vfat HOST=testbox PASSWORD=ok ROOT=ext4 STATE=running SUDO=asks " ]]; then
        echo "$fw: OK ($got)"
    else
        echo "$fw: FAIL (got: ${got:-nothing})"
        tr -d '\r' < "$log" | grep -a "FAILED-UNIT" | sort -u || true
        tail -30 "$log" | tr -d '\r'; fail=1
    fi
done
exit $fail
