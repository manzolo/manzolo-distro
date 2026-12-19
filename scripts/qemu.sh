#!/usr/bin/env bash
# Boot out/<profile>/disk.img in QEMU with direct kernel boot.
#   qemu.sh run       interactive serial console (quit: Ctrl-A X, or "poweroff")
#   qemu.sh report    headless; the guest prints its boot time and powers off
set -euo pipefail

here=$(cd "$(dirname "$0")/.." && pwd)
profile=${PROFILE:-shell}
out="$here/out/$profile"
mode=${1:-run}

for f in disk.img vmlinuz initrd.img; do
    [[ -f "$out/$f" ]] || { echo "missing out/$profile/$f: run 'make build' first" >&2; exit 1; }
done

cmdline="root=LABEL=distro-root rw console=ttyS0 quiet"
args=(
    -machine q35,accel=kvm -cpu host -smp 2 -m 1024
    -kernel "$out/vmlinuz" -initrd "$out/initrd.img"
    -drive "file=$out/disk.img,if=virtio,format=raw"
    -nic user,model=virtio-net-pci
    -no-reboot
)

case "$mode" in
    run)
        exec qemu-system-x86_64 "${args[@]}" -append "$cmdline" -nographic
        ;;
    report)
        log="$out/boot.log"
        rm -f "$log"
        timeout "${BOOT_TIMEOUT:-120}" qemu-system-x86_64 "${args[@]}" \
            -append "$cmdline distro.bootreport" \
            -display none -monitor none -serial "file:$log"
        ;;
    *)
        echo "usage: $0 run|report" >&2
        exit 2
        ;;
esac
