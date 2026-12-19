#!/usr/bin/env bash
# Boot a profile, use it like a person would (keys typed through the QEMU
# monitor) and save the pictures in docs/screenshots/. It is also a test:
# if the keyboard does not reach the guest, the pictures show it.
# The disk image is written to (shell history, pictures): rebuild it after.
set -euo pipefail

here=$(cd "$(dirname "$0")/.." && pwd)
. "$here/distro.conf"
[[ -f "$here/distro.local.conf" ]] && . "$here/distro.local.conf"
profile=${PROFILE:-shell}
out="$here/out/$profile"
shots="$here/docs/screenshots"
sock="$out/monitor.sock"
log="$out/boot.log"
hmp() { "$here/scripts/hmp.py" "$sock" "$@"; }
mkdir -p "$shots"

boot() {            # boot in the background and wait for the session
    PROFILE=$profile "$here/scripts/qemu.sh" monitor &
    qemu=$!
    for _ in $(seq 1 600); do
        grep -aq 'DISTRO-BOOT: ' "$log" 2>/dev/null && break
        sleep 0.2
    done
    sleep "${1:-3}"
}
finish() { wait "$qemu" || true; rm -f "$sock"; }

# Pictures taken inside the guest (3D profiles): read them back from the disk.
collect() {
    local dir="/home/$DISTRO_USER/Pictures" n=0 file
    for file in $(debugfs -R "ls -p $dir" "$out/disk.img" 2>/dev/null | awk -F/ '$6 ~ /\.png$/ {print $6}' | sort); do
        [[ $n -lt $# ]] || break
        n=$((n + 1))
        debugfs -R "dump \"$dir/$file\" $shots/${!n}.png" "$out/disk.img" 2>/dev/null
        echo "saved docs/screenshots/${!n}.png"
    done
    [[ $n -eq $# ]] || { echo "expected $# pictures in the guest, found $n" >&2; exit 1; }
}

case "$profile" in
    shell)
        TOUR_HOLD=15 boot 5
        hmp type us $'cat /etc/os-release; systemd-analyze\n'
        sleep 2
        hmp shot "$shots/shell-console.png"; echo "saved docs/screenshots/shell-console.png"
        finish
        ;;
    desktop)
        TOUR_HOLD=45 boot 5
        hmp shot "$shots/desktop-first-boot.png"; echo "saved docs/screenshots/desktop-first-boot.png"
        hmp type "$DISTRO_KEYBOARD" $'cat /etc/os-release; systemd-analyze\n'
        sleep 2
        hmp shot "$shots/desktop-terminal.png"; echo "saved docs/screenshots/desktop-terminal.png"
        hmp key meta_l-b; sleep 18
        hmp shot "$shots/desktop-browser.png"; echo "saved docs/screenshots/desktop-browser.png"
        finish
        ;;
    dms)
        # First boot: the welcome window of the shell.
        TOUR_HOLD=14 boot 6
        hmp key ctrl-print; sleep 3
        finish
        # Second boot: the desktop, the launcher, the terminal.
        TOUR_HOLD=85 boot 14
        hmp key ctrl-print; sleep 3
        hmp key meta_l-spc; sleep 3
        hmp type "$DISTRO_KEYBOARD" "ptyxis"; sleep 2
        hmp key ctrl-print; sleep 3
        hmp key esc; sleep 1
        hmp key meta_l-t; sleep 8
        hmp type "$DISTRO_KEYBOARD" $'cat /etc/os-release; systemd-analyze\n'; sleep 3
        hmp key ctrl-print; sleep 3
        hmp type "$DISTRO_KEYBOARD" $'dms ipc call control-center open\n'; sleep 3
        hmp key ctrl-print; sleep 3
        hmp key esc; sleep 1
        hmp key meta_l-b; sleep 20
        hmp key ctrl-print; sleep 3
        finish
        collect dms-welcome dms-desktop dms-launcher dms-terminal dms-control-center dms-browser
        ;;
    *)
        echo "no tour for profile $profile" >&2
        exit 1
        ;;
esac
