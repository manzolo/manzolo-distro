#!/usr/bin/env bash
# Boot a live ISO in QEMU, as a CD-ROM with BIOS and with UEFI, and check
# the live system: root on the RAM overlay, no failed unit, sudo working.
#   scripts/iso-test.sh out/shell/iso/manzolo-shell-<version>.iso
# Text profiles only: the serial console is where it reads the answers.
set -euo pipefail
here=$(cd "$(dirname "$0")/.." && pwd)
iso=$1
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
ovmf_code=/usr/share/OVMF/OVMF_CODE_4M.fd
ovmf_vars=/usr/share/OVMF/OVMF_VARS_4M.fd
check='echo "ROOT=$(findmnt -n -o FSTYPE /)"; echo "STATE=$(systemctl is-system-running)"; sudo -n true && echo SUDO=ok'
fail=0
for fw in bios uefi; do
    firmware=()
    if [[ $fw = uefi ]]; then
        cp "$ovmf_vars" "$work/vars.fd"
        firmware=(-drive "if=pflash,format=raw,readonly=on,file=$ovmf_code" -drive "if=pflash,format=raw,file=$work/vars.fd")
    fi
    log="$work/$fw.log"
    timeout 300 python3 "$here/scripts/serial-run.py" "$log" "$check" -- \
        qemu-system-x86_64 -machine q35,accel=kvm -cpu host -m 2048 "${firmware[@]}" \
        -cdrom "$iso" -boot d -nic none -no-reboot -display none -monitor none -serial stdio || true
    got=$(tr -d '\r' < "$log" | grep -a -o -E '(ROOT|STATE|SUDO)=[a-z]+' | grep -v '=$' | sort -u | tr '\n' ' ' || true)
    if [[ $got == "ROOT=overlay STATE=running SUDO=ok " ]]; then
        echo "$fw: OK ($got)"
    else
        echo "$fw: FAIL (got: ${got:-nothing})"; tail -30 "$log" | tr -d '\r'; fail=1
    fi
done
exit $fail
