#!/usr/bin/env bash
# Boot out/<profile>/disk.img in QEMU with direct kernel boot.
#   qemu.sh run       interactive: serial console on this terminal, plus a
#                     window for graphical profiles (quit: "poweroff", Ctrl-A X)
#   qemu.sh report    headless; the guest prints its boot time and powers off
#   qemu.sh shot      like report, and saves out/<profile>/screen.png
set -euo pipefail

here=$(cd "$(dirname "$0")/.." && pwd)
profile=${PROFILE:-shell}
out="$here/out/$profile"
mode=${1:-run}

for f in disk.img vmlinuz initrd.img; do
    [[ -f "$out/$f" ]] || { echo "missing out/$profile/$f: run 'make build' first" >&2; exit 1; }
done

graphical=no
[[ -e "$here/rootfs/profiles/$profile/GRAPHICAL" ]] && graphical=yes

cmdline="root=LABEL=distro-root rw console=ttyS0 quiet"
args=(
    -machine q35,accel=kvm -cpu host -smp 2 -m 1024
    -kernel "$out/vmlinuz" -initrd "$out/initrd.img"
    -drive "file=$out/disk.img,if=virtio,format=raw"
    -nic user,model=virtio-net-pci
    -no-reboot
)
if [[ $graphical == yes ]]; then
    args+=(-vga none -device virtio-vga -device virtio-keyboard-pci -device virtio-tablet-pci)
else
    args+=(-vga none)
fi

log="$out/boot.log"
case "$mode" in
    run)
        if [[ $graphical == yes ]]; then
            exec qemu-system-x86_64 "${args[@]}" -append "$cmdline" \
                -display gtk -serial mon:stdio
        fi
        exec qemu-system-x86_64 "${args[@]}" -append "$cmdline" -nographic
        ;;
    report)
        rm -f "$log"
        timeout "${BOOT_TIMEOUT:-120}" qemu-system-x86_64 "${args[@]}" \
            -append "$cmdline distro.bootreport" \
            -display none -monitor none -serial "file:$log"
        ;;
    shot)
        [[ $graphical == yes ]] || { echo "profile $profile has no screen to capture" >&2; exit 1; }
        sock="$out/monitor.sock"
        rm -f "$log" "$sock" "$out/screen.png"
        timeout "${BOOT_TIMEOUT:-120}" qemu-system-x86_64 "${args[@]}" \
            -append "$cmdline distro.bootreport distro.hold=8" \
            -display none -monitor "unix:$sock,server,nowait" -serial "file:$log" &
        qemu=$!
        # The guest prints its report, then waits 8 s before powering off.
        for _ in $(seq 1 300); do
            grep -aq 'DISTRO-BOOT: ' "$log" 2>/dev/null && break
            sleep 0.2
        done
        sleep 3
        python3 - "$sock" "$out/screen.png" <<'PY'
import socket, sys, time
s = socket.socket(socket.AF_UNIX)
s.connect(sys.argv[1])
time.sleep(0.3)
s.sendall(("screendump %s -f png\n" % sys.argv[2]).encode())
time.sleep(1.5)
s.close()
PY
        wait "$qemu" || true
        rm -f "$sock"
        [[ -s "$out/screen.png" ]] && echo "saved out/$profile/screen.png"
        ;;
    *)
        echo "usage: $0 run|report|shot" >&2
        exit 2
        ;;
esac
