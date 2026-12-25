#!/usr/bin/env bash
# Boot a profile, use it like a person would (keys typed through the QEMU
# monitor) and save the pictures in docs/screenshots/. It is also a test:
# if the keyboard does not reach the guest, the pictures show it.
# The disk image is written to (shell history, pictures): rebuild it after.
set -euo pipefail

here=$(cd "$(dirname "$0")/.." && pwd)
. "$here/distro.conf"
[[ -f "$here/distro.local.conf" ]] && . "$here/distro.local.conf"
. "$here/scripts/base.sh"
shots="$here/docs/screenshots"
# the pictures of the documentation are those of the Debian one
[[ $base == debian ]] || shots="$out/shots"
sock="$out/monitor.sock"
log="$out/boot.log"
hmp() { "$here/scripts/hmp.py" "$sock" "$@"; }
mkdir -p "$shots"

boot() {            # boot in the background and wait for the session
    rm -f "$log"    # the report of the last boot is not that of this one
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
        echo "saved ${shots#"$here"/}/${!n}.png"
    done
    [[ $n -eq $# ]] || { echo "expected $# pictures in the guest, found $n" >&2; exit 1; }
}

case "$profile" in
    shell)
        TOUR_HOLD=15 boot 5
        hmp type "$DISTRO_KEYBOARD" $'cat /etc/os-release; systemd-analyze\n'
        sleep 2
        hmp shot "$shots/shell-console.png"; echo "saved ${shots#"$here"/}/shell-console.png"
        finish
        ;;
    desktop)
        picture() { hmp shot "$shots/desktop-$1.png"; echo "saved ${shots#"$here"/}/desktop-$1.png"; }
        TOUR_HOLD=160 boot 5
        picture first-boot
        hmp type "$DISTRO_KEYBOARD" $'cat /etc/os-release; systemd-analyze\n'; sleep 2
        picture terminal
        # The list of the programs, and two of them opened from it.
        hmp key meta_l-spc; sleep 2
        picture launcher
        hmp type "$DISTRO_KEYBOARD" $'comm\n'; sleep 5
        hmp key meta_l-spc; sleep 2
        hmp type "$DISTRO_KEYBOARD" $'note\n'; sleep 5
        picture programs
        # The other theme, put on from a terminal, and back.
        hmp key meta_l-t; sleep 2
        hmp type "$DISTRO_KEYBOARD" $'pkill -f manzolo-commander; distro-theme indigo\n'; sleep 14
        hmp key meta_l-spc; sleep 2
        hmp type "$DISTRO_KEYBOARD" $'comm\n'; sleep 5
        picture indigo
        hmp key alt-tab; sleep 1
        hmp type "$DISTRO_KEYBOARD" $'distro-theme orange; exit\n'; sleep 14
        hmp key meta_l-b; sleep 18
        picture browser
        # A picture of the screen, with the notification that says so, and the
        # lock screen: with no password Enter opens it.
        hmp key ctrl-print; sleep 2
        picture screenshot
        hmp key meta_l-l; sleep 2
        picture lock
        hmp key ret; sleep 2
        # The way out: the power list, then the login window.
        hmp key meta_l-t; sleep 2
        hmp type "$DISTRO_KEYBOARD" $'distro-power\n'; sleep 2
        picture power
        hmp key esc; sleep 1
        hmp type "$DISTRO_KEYBOARD" $'labwc --exit\n'; sleep 5
        picture login
        finish
        ;;
    dms)
        # First boot: the desktop as it comes out of the box.
        TOUR_HOLD=14 boot 6
        hmp key ctrl-print; sleep 3
        finish
        # Second boot, with what the shell wrote for itself at the first: the
        # launcher, the terminal, the control centre dark and light, the file
        # manager with the editor, the browser.
        TOUR_HOLD=190 boot 14
        hmp key meta_l-spc; sleep 3
        hmp type "$DISTRO_KEYBOARD" "manzolo"; sleep 2
        hmp key ctrl-print; sleep 3
        hmp key esc; sleep 1
        hmp key meta_l-t; sleep 8
        hmp type "$DISTRO_KEYBOARD" $'cat /etc/os-release; systemd-analyze\n'; sleep 3
        hmp key ctrl-print; sleep 6
        hmp type "$DISTRO_KEYBOARD" $'dms ipc call control-center open\n'; sleep 3
        hmp key ctrl-print; sleep 3
        hmp key esc; sleep 1
        hmp type "$DISTRO_KEYBOARD" $'dms ipc call theme light; dms ipc call control-center open\n'; sleep 4
        hmp key ctrl-print; sleep 3
        hmp key esc; sleep 1
        hmp type "$DISTRO_KEYBOARD" $'dms ipc call theme dark\n'; sleep 2
        # The other theme, and back.
        hmp type "$DISTRO_KEYBOARD" $'distro-theme indigo; dms ipc call control-center open\n'; sleep 16
        hmp key ctrl-print; sleep 3
        hmp key esc; sleep 1
        hmp type "$DISTRO_KEYBOARD" $'distro-theme orange\n'; sleep 14
        for program in commander notepad; do
            hmp key meta_l-spc; sleep 2
            hmp type "$DISTRO_KEYBOARD" "$program"; sleep 2
            hmp key ret; sleep 4
        done
        hmp type "$DISTRO_KEYBOARD" $'shopping list\nmilk\nbread'; sleep 2
        hmp key ctrl-print; sleep 3
        hmp key meta_l-b; sleep 20
        hmp key ctrl-print; sleep 3
        finish
        # Third boot, the login window: with the automatic login taken off
        # the disk, and without the 3D it does not need, so that the picture
        # can be taken from outside. (No session comes up: the guest says
        # that its boot is over half a minute later.)
        config=$(mktemp)
        debugfs -R "cat /etc/greetd/config.toml" "$out/disk.img" 2>/dev/null \
            | sed '/^# Automatic login/,$d' > "$config"
        printf '%s\n' "cd /etc/greetd" "rm config.toml" "write $config config.toml" \
            | debugfs -w -f - "$out/disk.img" >/dev/null 2>&1
        rm -f "$config"
        NO_3D=1 TOUR_HOLD=10 boot 2
        hmp shot "$shots/dms-login.png"; echo "saved ${shots#"$here"/}/dms-login.png"
        finish
        collect dms-desktop dms-launcher dms-terminal dms-control-center dms-light dms-indigo dms-programs dms-browser
        ;;
    *)
        echo "no tour for profile $profile" >&2
        exit 1
        ;;
esac
