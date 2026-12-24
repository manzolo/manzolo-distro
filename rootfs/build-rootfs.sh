#!/bin/sh
# Runs inside the Docker build: turns debian:trixie-slim into the root
# filesystem of the distro. Inputs: /tmp/base, /tmp/profile, /tmp/branding,
# /tmp/package (our files, made into a package by package/build-package.sh)
# and the DISTRO_* variables.
set -eu
export DEBIAN_FRONTEND=noninteractive

lists() { cat "$@" | grep -Ev '^[[:space:]]*(#|$)'; }

# 0. The language. Docker's Debian throws away the translations of every
#    package (/etc/dpkg/dpkg.cfg.d/docker): those of the language of the
#    distro are kept, about 3 MB, and the few packages that are here already
#    are put in again to get theirs.
lang=$(echo "$DISTRO_LANG" | cut -d_ -f1 | cut -d. -f1)
apt-get update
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
for dir in /tmp/base/apt /tmp/profile/apt; do
    [ -d "$dir" ] || continue
    cp "$dir"/*.sources /etc/apt/sources.list.d/
    cp "$dir"/*.asc /etc/apt/keyrings/
done
apt-get update

# 2. The packages: base + profile (+ locales, if a language is asked for).
extra=""
[ "$DISTRO_LANG" = C.UTF-8 ] || extra="locales"
# shellcheck disable=SC2046
apt-get install -y --no-install-recommends \
    $(lists /tmp/base/packages.list /tmp/profile/packages.list) $extra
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
if [ -e /tmp/profile/GRAPHICAL ]; then
    [ -e /usr/share/glib-2.0/schemas/org.gnome.desktop.interface.gschema.xml ] \
        || { echo "no gsettings-desktop-schemas: the look of the GTK programs has nowhere to go" >&2; exit 1; }
    /usr/lib/*-linux-gnu/glib-2.0/glib-compile-schemas --strict /usr/share/glib-2.0/schemas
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
XKBVARIANT=
XKBOPTIONS=
BACKSPACE=guess
KEYBOARD_END
setupcon --force --save-only

# 5. The profile's own steps, then the user: after the overlays and the
#    profile, so that /etc/skel is complete.
if [ -x /tmp/profile/setup.sh ]; then /tmp/profile/setup.sh; fi
useradd --create-home --shell /bin/bash --groups sudo "$DISTRO_USER"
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
    usermod -a -G video,render,input _greetd
    cat > /etc/greetd/config.toml <<GREETD_END
# Written by build-rootfs.sh. The login window: distro-greeter in cage.
[terminal]
vt = 1

[default_session]
command = "/usr/local/sbin/distro-greeter-session"
user = "_greetd"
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
    plymouth-set-default-theme manzolo
    update-initramfs -u
fi
