#!/usr/bin/env bash
# Boot out/<profile>/disk.img in QEMU with direct kernel boot.
#   qemu.sh run       interactive: serial console on this terminal, plus a
#                     window for graphical profiles (quit: "poweroff", Ctrl-A X)
#   qemu.sh report    headless; the guest prints its boot time and powers off
#   qemu.sh shot      like report, and saves out/<profile>/screen.png
#   qemu.sh monitor   headless with the QEMU monitor on a socket (for tour.sh)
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

memory=1024
[[ -f "$here/rootfs/profiles/$profile/MEMORY_MB" ]] && memory=$(cat "$here/rootfs/profiles/$profile/MEMORY_MB")

cmdline="root=LABEL=distro-root rw console=ttyS0 quiet"
# The graphical profiles have a boot screen (plymouth): "splash" asks for it,
# and plymouth would give it up for the serial console without the second word.
[[ $graphical == yes ]] && cmdline+=" splash plymouth.ignore-serial-consoles"
args=(
    -machine q35,accel=kvm -cpu host -smp 2 -m "$memory"
    -kernel "$out/vmlinuz" -initrd "$out/initrd.img"
    -drive "file=$out/disk.img,if=virtio,format=raw"
    -nic user,model=virtio-net-pci
    -no-reboot
)
# NEEDS_3D: the compositor wants real OpenGL, so the VM gets virgl (the
# host's GPU through QEMU). Without it, or with NO_3D=1, plain virtio-vga.
vga=virtio-vga; window=gtk; headless=none
if [[ -e "$here/rootfs/profiles/$profile/NEEDS_3D" && -z ${NO_3D:-} ]]; then
    vga=virtio-vga-gl; window=gtk,gl=on; headless=egl-headless
fi
if [[ $graphical == yes ]]; then
    args+=(-vga none -device "$vga" -device virtio-keyboard-pci -device virtio-tablet-pci)
elif [[ $mode == monitor ]]; then
    args+=(-vga std)      # a text screen, so that the console can be pictured
else
    args+=(-vga none)
fi

log="$out/boot.log"
case "$mode" in
    run)
        if [[ $graphical == yes ]]; then
            exec qemu-system-x86_64 "${args[@]}" -append "$cmdline" \
                -display "$window" -serial mon:stdio
        fi
        exec qemu-system-x86_64 "${args[@]}" -append "$cmdline" -nographic
        ;;
    report)
        rm -f "$log"
        timeout "${BOOT_TIMEOUT:-120}" qemu-system-x86_64 "${args[@]}" \
            -append "$cmdline distro.bootreport" \
            -display "$headless" -monitor none -serial "file:$log"
        ;;
    shot)
        [[ $graphical == yes ]] || { echo "profile $profile has no screen to capture" >&2; exit 1; }
        rm -f "$log" "$out/screen.png"
        if [[ $headless == egl-headless ]]; then
            # With 3D QEMU has no picture to give ("no surface"): the guest
            # takes the screenshot itself and we read it from the disk image.
            . "$here/distro.conf"
            [[ -f "$here/distro.local.conf" ]] && . "$here/distro.local.conf"
            timeout "${BOOT_TIMEOUT:-180}" qemu-system-x86_64 "${args[@]}" \
                -append "$cmdline distro.bootreport distro.shot distro.hold=${SHOT_HOLD:-20}" \
                -display "$headless" -monitor none -serial "file:$log" || true
            dir="/home/$DISTRO_USER/Pictures"
            file=$(debugfs -R "ls -p $dir" "$out/disk.img" 2>/dev/null | awk -F/ '$6 ~ /\.png$/ {print $6}' | sort | tail -n 1)
            [[ -n "$file" ]] && debugfs -R "dump \"$dir/$file\" $out/screen.png" "$out/disk.img" 2>/dev/null
        else
            sock="$out/monitor.sock"
            rm -f "$sock"
            timeout "${BOOT_TIMEOUT:-120}" qemu-system-x86_64 "${args[@]}" \
                -append "$cmdline distro.bootreport distro.hold=${SHOT_HOLD:-8}" \
                -display "$headless" -monitor "unix:$sock,server,nowait" -serial "file:$log" &
            qemu=$!
            # The guest prints its report, then waits before powering off.
            for _ in $(seq 1 300); do
                grep -aq 'DISTRO-BOOT: ' "$log" 2>/dev/null && break
                sleep 0.2
            done
            sleep 3
            python3 - "$sock" "$out/screen.png" <<'PY2'
import socket, sys, time
s = socket.socket(socket.AF_UNIX)
s.connect(sys.argv[1])
time.sleep(0.3)
s.sendall(("screendump %s -f png\n" % sys.argv[2]).encode())
time.sleep(1.5)
s.close()
PY2
            wait "$qemu" || true
            rm -f "$sock"
        fi
        if [[ -s "$out/screen.png" ]]; then
            echo "saved out/$profile/screen.png"
        else
            echo "no screenshot (see $log)" >&2
            exit 1
        fi
        ;;
    monitor)
        # Headless, with the QEMU monitor on a socket: scripts/tour.sh drives
        # it (keys, screenshots). The guest powers off by itself after
        # TOUR_HOLD seconds from the end of its boot.
        rm -f "$log" "$out/monitor.sock"
        exec timeout "${BOOT_TIMEOUT:-240}" qemu-system-x86_64 "${args[@]}" \
            -append "$cmdline distro.bootreport distro.hold=${TOUR_HOLD:-40}" \
            -display "$headless" -monitor "unix:$out/monitor.sock,server,nowait" -serial "file:$log"
        ;;
    *)
        echo "usage: $0 run|report|shot|monitor" >&2
        exit 2
        ;;
esac
