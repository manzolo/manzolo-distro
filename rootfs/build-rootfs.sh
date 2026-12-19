#!/bin/sh
# Runs inside the Docker build: turns debian:trixie-slim into the root
# filesystem of the distro. Inputs: /tmp/base, /tmp/profile, /tmp/branding
# and the DISTRO_* variables.
set -eu
export DEBIAN_FRONTEND=noninteractive

lists() { cat "$@" | grep -Ev '^[[:space:]]*(#|$)'; }

# 1. Extra package repositories: *.sources and their keys (*.asc).
apt-get update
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
lang=$(echo "$DISTRO_LANG" | cut -d_ -f1 | cut -d. -f1)
if dpkg -s firefox-esr >/dev/null 2>&1 && apt-cache show "firefox-esr-l10n-$lang" >/dev/null 2>&1; then
    apt-get install -y --no-install-recommends "firefox-esr-l10n-$lang"
fi
apt-get clean
rm -rf /var/lib/apt/lists/*

# 3. Our files: first the base ones, then the profile's (which may override).
cp -a /tmp/base/overlay/. /
if [ -d /tmp/profile/overlay ]; then cp -a /tmp/profile/overlay/. /; fi
chmod 755 /usr/local/sbin/boot-report
if [ -e /tmp/profile/GRAPHICAL ]; then
    install -D -m 644 /tmp/branding/wallpaper.jpg /usr/share/backgrounds/distro/wallpaper.jpg
    # The logo of the distro (LOGO= in os-release): the shell's launcher shows it
    install -D -m 644 /tmp/branding/icon.png /usr/share/icons/hicolor/128x128/apps/distro-logo.png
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
if [ "$DISTRO_AUTOLOGIN" = yes ]; then
    for unit in getty@tty1 serial-getty@ttyS0; do
        mkdir -p "/etc/systemd/system/$unit.service.d"
        printf '%s\n' '[Service]' 'ExecStart=' \
            "ExecStart=-/sbin/agetty --autologin $DISTRO_USER --noclear --keep-baud 115200,57600,38400,9600 %I \$TERM" \
            > "/etc/systemd/system/$unit.service.d/autologin.conf"
    done
fi

# 6. Services.
systemctl enable systemd-resolved.service boot-report.service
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
