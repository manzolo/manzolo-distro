#!/bin/sh
# Runs inside the Docker build: turns debian:trixie-slim (or ubuntu, or
# archlinux: BASE) into the root filesystem of the distro. Inputs: /tmp/base, /tmp/profile, /tmp/branding,
# /tmp/package (our files, made into a package by package/build-package.sh)
# and the DISTRO_* variables.
set -eu
export DEBIAN_FRONTEND=noninteractive

lists() { cat "$@" | grep -Ev '^[[:space:]]*(#|$)'; }

if [ "$BASE" = arch ]; then
    . /tmp/bases/arch/install.sh
else

# 0. The language. Docker's Debian throws away the translations of every
#    package (/etc/dpkg/dpkg.cfg.d/docker): those of the language of the
#    distro are kept, about 3 MB, and the few packages that are here already
#    are put in again to get theirs.
lang=$(echo "$DISTRO_LANG" | cut -d_ -f1 | cut -d. -f1)
apt-get update
# Ubuntu's image has a user, where the first one goes. Either image can be
# weeks old: what is in it already is brought up to date as well.
if [ "$BASE" = ubuntu ]; then userdel --remove ubuntu 2> /dev/null; fi
apt-get upgrade -y
if [ "$DISTRO_LANG" != C.UTF-8 ]; then
    printf 'path-include=/usr/share/locale/%s/*\n' "$lang" "${DISTRO_LANG%%.*}" \
        > /etc/dpkg/dpkg.cfg.d/zz-distro-language
    again=$(dpkg-query -S "/usr/share/locale/$lang/LC_MESSAGES/*" 2>/dev/null \
        | cut -d: -f1 | tr -d ' ' | tr ',' '\n' | sort -u || true)
    # shellcheck disable=SC2086
    [ -z "$again" ] || apt-get install -y --reinstall --no-install-recommends $again
fi

# Python (it comes with the updates) asks to be started for every .pyc file
# that is run as a program. Nobody does, and at every boot the service that
# arranges it held the others for half a second.
echo 'path-exclude=/usr/lib/binfmt.d/python3*.conf' > /etc/dpkg/dpkg.cfg.d/zz-distro-binfmt

# 1. Extra package repositories: *.sources and their keys (*.asc).
apt-get install -y --no-install-recommends ca-certificates
mkdir -p /etc/apt/keyrings
extra=/tmp/profile/apt
if [ "$BASE" != debian ]; then
    extra=/tmp/bases/$BASE/apt
    cp -a "/tmp/bases/$BASE/overlay/." /    # who may give Firefox
fi
for dir in /tmp/base/apt "$extra"; do
    [ -d "$dir" ] || continue
    cp "$dir"/*.sources /etc/apt/sources.list.d/
    cp "$dir"/*.asc /etc/apt/keyrings/
done
apt-get update

# 2. The packages: base + profile (+ locales, if a language is asked for).
names=/dev/null
[ "$BASE" = debian ] || names=/tmp/bases/$BASE/packages.sed
extra=""
[ "$DISTRO_LANG" = C.UTF-8 ] || extra="locales"
# shellcheck disable=SC2046
apt-get install -y --no-install-recommends \
    $(lists /tmp/base/packages.list /tmp/profile/packages.list | sed -f "$names") $extra
# Ubuntu keeps the translations of its programs in packages of their own.
if [ "$BASE" = ubuntu ] && [ "$DISTRO_LANG" != C.UTF-8 ]; then
    apt-get install -y --no-install-recommends "language-pack-$lang" "language-pack-gnome-$lang"
    apt-cache show "firefox-l10n-$lang" >/dev/null 2>&1 && apt-get install -y --no-install-recommends "firefox-l10n-$lang"
fi
# A translated Firefox, when Firefox is asked for and the language has one.
if dpkg -s firefox-esr >/dev/null 2>&1 && apt-cache show "firefox-esr-l10n-$lang" >/dev/null 2>&1; then
    apt-get install -y --no-install-recommends "firefox-esr-l10n-$lang"
fi

# 3. Our files: the package, then the few that belong to another package
#    and are only a choice made here (base/settings).
apt-get install -y --no-install-recommends /tmp/package/*.deb
cp -a /tmp/base/settings/. /
apt-get clean
rm -rf /var/lib/apt/lists/*

fi
if [ -e /tmp/profile/GRAPHICAL ]; then
    [ -e /usr/share/glib-2.0/schemas/org.gnome.desktop.interface.gschema.xml ] \
        || { echo "no gsettings-desktop-schemas: the look of the GTK programs has nowhere to go" >&2; exit 1; }
    for tool in /usr/lib/*-linux-gnu/glib-2.0/glib-compile-schemas /usr/bin/glib-compile-schemas; do
        [ ! -x "$tool" ] || break
    done
    "$tool" --strict /usr/share/glib-2.0/schemas
    # What look.conf names has to be installed: a font that is not there is
    # replaced by another one, and nobody says so.
    (
        . /tmp/branding/look.conf
        for font in "$LOOK_FONT" "$LOOK_FONT_MONO"; do
            [ -n "$(fc-list ":family=$font" family)" ] \
                || { echo "look.conf: no font «$font» in this profile (its packages.list)" >&2; exit 1; }
        done
        [ -e "/usr/share/icons/$LOOK_ICONS/index.theme" ] \
            || { echo "look.conf: no icons «$LOOK_ICONS» in this profile" >&2; exit 1; }
        [ -d "/usr/share/icons/$LOOK_CURSOR/cursors" ] \
            || { echo "look.conf: no pointer «$LOOK_CURSOR» in this profile" >&2; exit 1; }
    )
fi

# 4. Language, time zone, keyboard.
if [ "$DISTRO_LANG" != C.UTF-8 ]; then
    echo "$DISTRO_LANG UTF-8" > /etc/locale.gen
    locale-gen
fi
echo "LANG=$DISTRO_LANG" > /etc/locale.conf
ln -sf "/usr/share/zoneinfo/$DISTRO_TIMEZONE" /etc/localtime
echo "$DISTRO_TIMEZONE" > /etc/timezone
echo "export XKB_DEFAULT_LAYOUT=$DISTRO_KEYBOARD" > /etc/profile.d/keyboard.sh
# The text console too (console-setup reads this file at boot); the keymap is
# compiled now, so the boot does not have to.
cat > /etc/default/keyboard <<KEYBOARD_END
XKBMODEL=pc105
XKBLAYOUT=$DISTRO_KEYBOARD
XKBVARIANT=""
XKBOPTIONS=""
BACKSPACE=guess
KEYBOARD_END
if command -v setupcon > /dev/null; then setupcon --force --save-only; fi

# 5. The profile's own steps, then the user: after the overlays and the
#    profile, so that /etc/skel is complete.
if [ -x /tmp/profile/setup.sh ]; then /tmp/profile/setup.sh; fi
# DMS shows what is new in its version, once, over the first desktop: not to
# who has never seen the one before. The next version will show its own.
if [ -d /etc/skel/.config/dms ]; then
    if [ "$BASE" = arch ]; then shell=$(pacman -Q dux-shell); else shell=$(dpkg-query -W dms-git); fi
    shell=$(echo "$shell" | grep -oE '[0-9]+\.[0-9]+' | head -n 1)
    [ -n "$shell" ] || { echo "no version of DMS" >&2; exit 1; }
    echo "$shell" > "/etc/skel/.config/dms/.changelog-$shell"
fi
admins=sudo
[ "$BASE" != arch ] || admins=wheel
useradd --create-home --shell /bin/bash --groups "$admins" "$DISTRO_USER"
# adding a printer by hand is for this group
if getent group lpadmin >/dev/null; then usermod -a -G lpadmin "$DISTRO_USER"; fi
# The graphical profiles log in through greetd and distro-greeter, on the
# first console; the automatic login is greetd's "initial_session", the
# last part of its file (distro-install takes it away). The serial console
# stays a text login.
autologin_units="getty@tty1 serial-getty@ttyS0"
if [ -e /tmp/profile/GRAPHICAL ]; then
    # cage opens the screen and the input devices through logind; the groups
    # are there for a machine where that is not enough.
    greeter=_greetd
    [ "$BASE" != arch ] || greeter=greeter
    usermod -a -G video,render,input "$greeter"
    cat > /etc/greetd/config.toml <<GREETD_END
# Written by build-rootfs.sh. The login window: distro-greeter in cage.
[terminal]
vt = 1

[default_session]
command = "/usr/local/sbin/distro-greeter-session"
user = "$greeter"
GREETD_END
    if [ "$DISTRO_AUTOLOGIN" = yes ]; then
        cat >> /etc/greetd/config.toml <<GREETD_END

# Automatic login, once per boot (after a logout the window asks).
[initial_session]
command = "/usr/local/bin/distro-session"
user = "$DISTRO_USER"
GREETD_END
    fi
    # The first console is greetd's: no text login there.
    mkdir -p /etc/systemd/system/greetd.service.d
    printf '%s\n' '[Unit]' 'Conflicts=getty@tty1.service' 'After=getty@tty1.service' \
        > /etc/systemd/system/greetd.service.d/tty1.conf
    # Debian's package enables it already (its postinst): said here as well,
    # so the login window does not hang on a packaging choice. The QEMU
    # controprova cannot see this line for that reason.
    systemctl enable greetd.service
    autologin_units="serial-getty@ttyS0"
fi
if [ "$DISTRO_AUTOLOGIN" = yes ]; then
    for unit in $autologin_units; do
        mkdir -p "/etc/systemd/system/$unit.service.d"
        printf '%s\n' '[Service]' 'ExecStart=' \
            "ExecStart=-/sbin/agetty --autologin $DISTRO_USER --noclear --keep-baud 115200,57600,38400,9600 %I \$TERM" \
            > "/etc/systemd/system/$unit.service.d/autologin.conf"
    done
fi

# 6. Services.
systemctl enable systemd-resolved.service boot-report.service \
    systemd-timesyncd.service nftables.service
# The print server starts when somebody prints (its socket), not at boot.
if [ -e /usr/lib/systemd/system/cups.service ]; then
    systemctl disable cups.service
    systemctl enable cups.socket cups.path
fi
systemctl mask systemd-firstboot.service systemd-networkd-wait-online.service
if [ -x /usr/sbin/NetworkManager ]; then
    # A profile that installs NetworkManager (Wi-Fi and VPN from the panel)
    # leaves the whole network to it: two managers on one interface fight.
    rm -f /etc/systemd/network/20-wired.network
    systemctl disable systemd-networkd.service 2>/dev/null || true
    systemctl enable NetworkManager.service
    systemctl mask NetworkManager-wait-online.service
else
    systemctl enable systemd-networkd.service
fi

# 7. The boot and shutdown screen (a profile that installs plymouth): the
#    logo and a spinner, Esc for the messages. The kernel line asks for it
#    with "splash"; the initramfs is made again so that it starts there.
if [ -x /usr/sbin/plymouthd ]; then
    if command -v plymouth-set-default-theme > /dev/null; then
        plymouth-set-default-theme manzolo
        # On Arch the driver of the video card is not in the initramfs, and
        # plymouth waited for one that came when the desktop was starting: it
        # may draw on the screen the firmware left.
        if [ "$BASE" = arch ]; then echo UseSimpledrm=1 >> /etc/plymouth/plymouthd.conf; fi
    else    # Ubuntu: the theme is an alternative, as the editor
        theme=/usr/share/plymouth/themes
        update-alternatives --install $theme/default.plymouth default.plymouth $theme/manzolo/manzolo.plymouth 200
        update-alternatives --set default.plymouth $theme/manzolo/manzolo.plymouth
    fi
    if [ "$BASE" = arch ]; then mkinitcpio -P; else update-initramfs -u; fi
    # a boot screen that stayed out of the initramfs is not seen at all
    case "$BASE" in
        arch) lsinitcpio /boot/initramfs-linux.img ;;
        *) lsinitramfs "$(ls /boot/initrd.img-* | tail -n 1)" ;;
    esac | grep -q plymouth/themes/manzolo/manzolo.script || { echo "no boot screen in the initramfs" >&2; exit 1; }
fi

# 8. Programs from Flathub (a profile that installs flatpak): the remote is a
#    file of the overlay, and the repository of the system is made here, as
#    the person at the screen cannot make it and would see no remote at all.
if command -v flatpak > /dev/null; then
    flatpak remotes --system --columns=name | grep -qx flathub || { echo "no Flathub among the remotes" >&2; exit 1; }
    [ -d /var/lib/flatpak/repo ] || { echo "no Flatpak repository of the system" >&2; exit 1; }
fi
