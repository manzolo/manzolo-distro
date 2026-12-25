#!/usr/bin/env bash
# Install a live ISO on an empty disk in QEMU, then boot that disk alone,
# with BIOS and with UEFI, and check the installed system; then live with it:
# updates that touch its boot, and a boot broken and repaired from the ISO.
#   scripts/install-test.sh out/shell/iso/manzolo-shell-<version>.iso
# The serial console is where it reads the answers. On a graphical profile it
# also logs in through the login window, typing as a person would (for dms
# this PC has to give the virtual machine 3D; NO_SCREEN=1 leaves that out).
# The updates come from Debian: it needs the network, or OFFLINE=1.
set -euo pipefail
here=$(cd "$(dirname "$0")/.." && pwd)
iso=$1
# On the disk, not in /tmp, which is often RAM: a virtual disk takes gigabytes.
mkdir -p "$here/out"
work=$(mktemp -d "$here/out/install-test.XXXXXX"); trap '[[ -n ${KEEP_WORK:-} ]] && echo "kept: $work" || rm -rf "$work"' EXIT
ovmf_code=/usr/share/OVMF/OVMF_CODE_4M.fd
ovmf_vars=/usr/share/OVMF/OVMF_VARS_4M.fd
disk=$work/disk.img
truncate -s 8G "$disk"
# Too small for the system: refused before anything is written.
small=$work/small.img
truncate -s 1G "$small"
qemu=(qemu-system-x86_64 -machine q35,accel=kvm -cpu host -m 2048 -nic none -no-reboot
      -display none -monitor none -serial stdio)
# One line: sudo throws away what was typed ahead, so a second line sent
# with the first would be lost. And nothing put in the background with &:
# the console's job control stops a sudo that runs there (systemd-run instead).
one_line() { tr '\n' ';' <<< "$1" | sed 's/;$//'; }
# The answers are the lines that start with them: the command itself, echoed
# by the terminal, holds the same words after the prompt. The terminal's
# escape sequences go first: one can come before the first answer.
answers() { tr -d '\r' < "$1" | sed 's/\x1b\[[0-9;?]*[A-Za-z]//g' | grep -a -o -E "^$2" | LC_ALL=C sort -u | tr '\n' ' ' || true; }
# The firmware's memory, empty at every UEFI start: it remembers where the disk
# was, and the network card of the updates moves it. The firmware of Ubuntu
# 24.04 (the Action) then puts its own shell before the disk.
uefi=(-drive "if=pflash,format=raw,readonly=on,file=$ovmf_code" -drive "if=pflash,format=raw,file=$work/vars.fd")
empty_vars() { cp "$ovmf_vars" "$work/vars.fd"; }
fail=0

# 1. From the live ISO on a USB stick, the way a PC is installed: the stick
#    (writable, so only the installer's own check keeps it safe) is refused,
#    so are a disk too small, a disk that is no longer the one chosen (its
#    id differs) and a second installer started while the first one works;
#    the empty disk is installed, with a log kept. A
#    copy of the ISO: a broken check must not damage the real one.
cp --reflink=auto "$iso" "$work/stick.img"
install='printf "%s\n" test-secret > /tmp/pw
echo "LIST=$(sudo distro-install --list | cut -f1,4 | tr "\t\n" ":,")"
sudo distro-install --disk /dev/sda --password-file /tmp/pw --yes; echo "REFUSED=$?"
sudo distro-install --disk /dev/vdb --password-file /tmp/pw --yes 2>&1 | grep -q "vdb is too small" && echo SMALL=refused
sudo distro-install --disk /dev/vda --expect-id 1_other_disk --password-file /tmp/pw --yes 2>&1 | grep -q "no longer the disk" && echo MOVED=refused
sudo systemd-run --quiet --unit=first-install sh -c "distro-install --disk /dev/vda --hostname testbox --password-file /tmp/pw --yes > /tmp/install.log 2>&1; echo INSTALLED=\$? > /tmp/installed"
sleep 5; sudo distro-install --disk /dev/vdb --password-file /tmp/pw --yes 2>&1 | grep -q "another distro-install is running" && echo SECOND=refused
while [ ! -s /tmp/installed ]; do sleep 2; done; cat /tmp/installed
grep -q "==> Done" /var/log/distro-install.log && echo LOG=kept
tail -n 15 /tmp/install.log'
timeout 900 python3 "$here/scripts/serial-run.py" "$work/install.log" "$(one_line "$install")" -- \
    "${qemu[@]}" -device qemu-xhci -drive "if=none,id=stick,format=raw,file=$work/stick.img" \
    -device usb-storage,drive=stick,bootindex=0 -drive "file=$disk,format=raw,if=virtio" \
    -drive "file=$small,format=raw,if=virtio" || true
cmp -s "$iso" "$work/stick.img" || { echo "install: FAIL (the USB stick was written to)"; fail=1; }
cmp -s -n 1G "$small" /dev/zero || { echo "install: FAIL (the small disk was written to)"; fail=1; }
# LIST: what the graphical installer offers, the empty disk only (not in use).
got=$(answers "$work/install.log" '(REFUSED|INSTALLED|LIST|SMALL|MOVED|LOG|SECOND)=[a-z0-9:,]+')
if [[ $got == "INSTALLED=0 LIST=vda:0,vdb:0, LOG=kept MOVED=refused REFUSED=1 SECOND=refused SMALL=refused " ]]; then
    echo "install: OK ($got)"
else
    echo "install: FAIL (got: ${got:-nothing})"; tail -40 "$work/install.log" | tr -d '\r'; exit 1
fi

# 2. The disk alone: root on the disk, the name given, sudo asking for the
#    password given (and accepting it) at the start as well (no automatic
#    login), nothing failed, and no "Install to disk" icon: it belongs to
#    the live system.
check='echo "ROOT=$(findmnt -n -o FSTYPE /)"; echo "EFI=$(findmnt -n -o FSTYPE /boot/efi)"
echo "HOST=$(hostname)"; echo "STATE=$(systemctl is-system-running --wait)"
sudo -n true 2>/dev/null && echo SUDO=free || echo SUDO=asks
echo test-secret | sudo -S -p "" true && echo PASSWORD=ok
[ ! -e /usr/share/applications/distro-install-gtk.desktop ] && [ ! -e /usr/share/distro-install ] && echo ICON=gone
systemctl --failed --no-legend --plain | sed "s/^/FAILED-UNIT /"
command -v niri >/dev/null && echo NEEDS-3D
[ -d /etc/greetd ] && echo GRAPHICAL-PROFILE'
for fw in bios uefi; do
    firmware=()
    if [[ $fw = uefi ]]; then
        empty_vars
        firmware=("${uefi[@]}")
    fi
    log=$work/$fw.log
    SERIAL_LOGIN=manzolo:test-secret timeout 300 python3 "$here/scripts/serial-run.py" "$log" "$(one_line "$check")" -- \
        "${qemu[@]}" "${firmware[@]}" -drive "file=$disk,format=raw,if=virtio" || true
    got=$(answers "$log" '(ROOT|EFI|HOST|STATE|SUDO|PASSWORD|ICON)=[a-z0-9]+|LOGIN-ASKED')
    if [[ $got == "EFI=vfat HOST=testbox ICON=gone LOGIN-ASKED PASSWORD=ok ROOT=ext4 STATE=running SUDO=asks " ]]; then
        echo "$fw: OK ($got)"
    else
        echo "$fw: FAIL (got: ${got:-nothing})"
        tr -d '\r' < "$log" | grep -a "FAILED-UNIT" | sort -u || true
        tail -30 "$log" | tr -d '\r'; fail=1
    fi
done

# 3. A graphical profile: the login window. Its automatic login is gone; a
#    wrong password typed in the window is refused, the right one starts a
#    Wayland session on the screen with the desktop in it. The guest says
#    on a second serial line when the window is up; the keys come through
#    QEMU's monitor, as from a keyboard.
if [[ $fail = 0 && -z ${NO_SCREEN:-} ]] && grep -a -q '^GRAPHICAL-PROFILE' <(tr -d '\r' < "$work/bios.log"); then
    desktop=labwc display=none vga=virtio-vga
    if grep -a -q '^NEEDS-3D' <(tr -d '\r' < "$work/bios.log"); then
        desktop=niri display=egl-headless vga=virtio-vga-gl
    fi
    seat0='loginctl list-sessions --no-legend | while read s rest; do [ "$(loginctl show-session $s -p Seat --value)" = seat0 ] && loginctl show-session $s -p Name -p Type --value | tr "\n" " "; done'
    greeter="grep -q initial_session /etc/greetd/config.toml && echo AUTO=kept || echo AUTO=gone
for i in \$(seq 90); do pgrep -x distro-greeter >/dev/null && break; sleep 1; done
pgrep -x distro-greeter >/dev/null && echo GREETER=up
sleep 3; echo test-secret | sudo -S -p '' sh -c 'echo up > /dev/ttyS1'
for i in \$(seq 90); do $seat0 | grep -q 'manzolo wayland' && break; sleep 1; done
echo \"SESSION=\$($seat0 | grep -o 'manzolo wayland' | tr ' ' '-')\"
for i in \$(seq 30); do pgrep -x 'labwc|niri' >/dev/null && break; sleep 1; done
sleep 3; echo \"DESKTOP=\$(pgrep -x -l 'labwc|niri' | sed 's/.* //')\"
echo test-secret | sudo -S -p '' journalctl -b --no-pager | grep -q 'pam_unix(greetd:auth): authentication failure' && echo WRONG=refused"
    log=$work/greeter.log mon=$work/monitor.sock sig=$work/ttyS1
    # The same machine, with a screen and its monitor on a socket: the keys
    # go there.
    qemu_mon=() prev=
    for arg in "${qemu[@]}"; do
        [[ $prev == -monitor ]] && arg="unix:$mon,server,nowait"
        [[ $prev == -display ]] && arg=$display
        qemu_mon+=("$arg") prev=$arg
    done
    : > "$sig"
    SERIAL_LOGIN=manzolo:test-secret timeout 300 python3 "$here/scripts/serial-run.py" "$log" "$(one_line "$greeter")" -- \
        "${qemu_mon[@]}" -vga none -device "$vga" \
        -device virtio-keyboard-pci -serial "file:$sig" \
        -drive "file=$disk,format=raw,if=virtio" &
    runner=$!
    for _ in $(seq 240); do grep -q up "$sig" 2>/dev/null && break; sleep 1; done
    # The machine may be gone already (a failed check powers it off): the
    # keys are then lost, and the answers below say what went wrong.
    if grep -q up "$sig"; then
        python3 "$here/scripts/hmp.py" "$mon" type it "wrong-one
" 2>/dev/null || true
        sleep 6
        python3 "$here/scripts/hmp.py" "$mon" type it "test-secret
" 2>/dev/null || true
    fi
    wait "$runner" || true
    got=$(answers "$log" '(AUTO|GREETER|SESSION|DESKTOP|WRONG)=[a-z0-9-]+')
    if [[ $got == "AUTO=gone DESKTOP=$desktop GREETER=up SESSION=manzolo-wayland WRONG=refused " ]]; then
        echo "login window: OK ($got)"
    else
        echo "login window: FAIL (got: ${got:-nothing})"; tail -30 "$log" | tr -d '\r'; fail=1
    fi
fi
# 4. A year of updates in one: another kernel (an older one, Debian has no
#    newer to give), GRUB and the package that names the system put in again.
#    After that the same disk must start on both firmwares with the same
#    menu, name and boot screen as before, and with the kernel of before to
#    fall back on.
online=("${qemu[@]}")
for i in "${!online[@]}"; do [[ ${online[$i]} != none || ${online[$((i-1))]} != -nic ]] || online[i]=user,model=virtio-net-pci; done
# (BADSTART: the menu sets it, a start that worked takes it away; left there,
# the next menu would wait 30 seconds.)
state='echo "SPLASH=$(grep -c "quiet splash" /proc/cmdline)"; echo "NAME=$(. /etc/os-release; echo $ID)"
echo test-secret | sudo -S -p "" true
echo "MENU=$(sudo grep -c "^menuentry .$(. /etc/os-release; echo "$NAME $VERSION_ID")" /boot/grub/grub.cfg)"
echo "KERNELS=$(sudo grep -c "menuentry .*with Linux [0-9.]*+deb[0-9.]*-amd64. " /boot/grub/grub.cfg)"
echo "WAIT=$(sudo sed -n "s/^    set timeout=\([0-9]*\)$/\1/p" /boot/grub/grub.cfg | tail -n 1)"
echo "STATE=$(systemctl is-system-running --wait)"
echo "BADSTART=$(sudo grub-editenv list | grep -c recordfail)"'
start() { # start NAME FIRMWARE EXPECTED
    local firmware=()
    : > "$work/$1.log"    # a disk that does not start leaves it empty
    [[ $2 = uefi ]] && { empty_vars; firmware=("${uefi[@]}"); }
    SERIAL_LOGIN=manzolo:test-secret timeout 200 python3 "$here/scripts/serial-run.py" "$work/$1.log" "$(one_line "$state")" -- \
        "${qemu[@]}" "${firmware[@]}" -drive "file=$disk,format=raw,if=virtio" || true
    got=$(answers "$work/$1.log" '(SPLASH|NAME|MENU|KERNELS|WAIT|STATE|BADSTART)=[a-z0-9]+')
    if [[ $got == "$3" ]]; then echo "$1: OK ($got)"
    else echo "$1: FAIL (got: ${got:-nothing})"; tail -30 "$work/$1.log" | tr -d '\r'; fail=1; fi
}
if [[ $fail = 0 && -z ${OFFLINE:-} ]]; then
    update='echo test-secret | sudo -S -p "" true; export DEBIAN_FRONTEND=noninteractive
sudo rm -f /boot/efi/EFI/BOOT/BOOTX64.EFI
for i in $(seq 30); do getent hosts deb.debian.org >/dev/null && break; sleep 1; done
sudo apt-get update >/dev/null
older=$(apt-cache search "^linux-image-6[0-9.]*[+]deb[0-9.]*-amd64$" | cut -d" " -f1 | grep -vxF "linux-image-$(uname -r)" | sort -V | tail -n 1)
sudo -E apt-get install -y $older >/tmp/log 2>&1; echo "KERNEL=$?"
sudo -E apt-get install -y --reinstall base-files grub-efi-amd64-bin grub-pc-bin >>/tmp/log 2>&1; echo "GRUB=$?"
sudo test -s /boot/efi/EFI/BOOT/BOOTX64.EFI && echo LOADER=written
[ -L /etc/os-release ] && echo NAME=lost
tail -n 30 /tmp/log'
    empty_vars
    SERIAL_LOGIN=manzolo:test-secret timeout 400 python3 "$here/scripts/serial-run.py" "$work/update.log" "$(one_line "$update")" -- \
        "${online[@]}" "${uefi[@]}" -drive "file=$disk,format=raw,if=virtio" || true
    got=$(answers "$work/update.log" '(KERNEL|GRUB|LOADER|NAME)=[a-z0-9]+')
    if [[ $got == "GRUB=0 KERNEL=0 LOADER=written " ]]; then echo "update: OK ($got)"
    else echo "update: FAIL (got: ${got:-nothing})"; tail -40 "$work/update.log" | tr -d '\r'; fail=1; fi
    same="BADSTART=0 KERNELS=2 MENU=1 NAME=manzolo SPLASH=1 STATE=running WAIT=2 "
    start updated-uefi uefi "$same"
    start updated-bios bios "$same"

    # 5. The boot broken on purpose (menu, loaders and initramfs gone, a
    #    package left half way), then the repair from the ISO.
    ruin='echo test-secret | sudo -S -p "" true
sudo rm -rf /boot/grub /boot/efi/EFI /boot/initrd.img-$(uname -r)
sudo sed -i "/^Package: file$/,/^$/s/^Status: .*/Status: install ok unpacked/" /var/lib/dpkg/status
sudo dd if=/dev/zero of=/dev/vda bs=440 count=1 conv=notrunc 2>/dev/null; echo "RUINED=$(dpkg-query -W -f "\${db:Status-Status}" file)"; sync'
    empty_vars
    SERIAL_LOGIN=manzolo:test-secret timeout 200 python3 "$here/scripts/serial-run.py" "$work/ruin.log" "$(one_line "$ruin")" -- \
        "${qemu[@]}" "${uefi[@]}" -drive "file=$disk,format=raw,if=virtio" || true
    empty_vars
    timeout 400 python3 "$here/scripts/serial-run.py" "$work/repair.log" \
        'sudo distro-install --repair --disk /dev/vdb 2>&1 | grep -q "no installed system found" && echo OTHER=refused; sudo distro-install --repair > /tmp/r 2>&1; echo "REPAIR=$?"; tail -n 25 /tmp/r' -- \
        "${online[@]}" "${uefi[@]}" -cdrom "$iso" -boot d -drive "file=$disk,format=raw,if=virtio" -drive "file=$small,format=raw,if=virtio" || true
    got="$(answers "$work/ruin.log" 'RUINED=[a-z]+')$(answers "$work/repair.log" '(OTHER|REPAIR)=[a-z0-9]+')"
    if [[ $got == "RUINED=unpacked OTHER=refused REPAIR=0 " ]]; then echo "repair: OK ($got)"
    else echo "repair: FAIL (got: ${got:-nothing})"; tail -40 "$work/repair.log" | tr -d '\r'; fail=1; fi
    start repaired-uefi uefi "$same"
    start repaired-bios bios "$same"
fi

# 6. In BIOS mode, a disk with 4096-byte sectors cannot start: said before
#    anything is written on it.
big=$work/big.img
truncate -s 8G "$big"
timeout 200 python3 "$here/scripts/serial-run.py" "$work/sectors.log" \
    'printf "x\n" > /tmp/pw; sudo distro-install --disk /dev/vda --password-file /tmp/pw --yes 2>&1 | grep -q "4096-byte sectors.*Nothing was written" && echo SECTORS=refused' -- \
    "${qemu[@]}" -cdrom "$iso" -boot d -drive "if=none,id=big,format=raw,file=$big" \
    -device virtio-blk-pci,drive=big,logical_block_size=4096,physical_block_size=4096 || true
if [[ $(answers "$work/sectors.log" 'SECTORS=refused') == "SECTORS=refused " ]] && cmp -s "$big" <(head -c 8G /dev/zero); then
    echo "sectors: OK (refused, nothing written)"
else
    echo "sectors: FAIL"; tail -20 "$work/sectors.log" | tr -d '\r'; fail=1
fi
exit $fail
