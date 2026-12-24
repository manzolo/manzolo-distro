#!/bin/sh
# Makes the package of one profile: everything of ours that is not a choice
# of the person or of the installation, in one .deb. The image installs it
# like any other package, and a system that is installed already gets the
# next one with "apt upgrade" (docs/HOWTO.md, "Our own files are a package").
#
#   build-package.sh OUT-FOLDER
#
# Run by the "package" stage of the Dockerfile: /base, /branding, /profile,
# /greeter, and /made (make-look.sh) are there, and the DISTRO_* variables.
set -eu
out=$1
name=$DISTRO_ID-distro-$PROFILE
pkg=$(mktemp -d)/pkg
mkdir -p "$pkg/DEBIAN" "$out"

lists() { cat "$@" | grep -Ev '^[[:space:]]*(#|$)'; }
graphical=""
[ ! -e /profile/GRAPHICAL ] || graphical=1

# First the base files, then what every graphical profile shares, then the
# profile's (which may override).
cp -a /base/overlay/. "$pkg/"
[ -z "$graphical" ] || cp -a /branding/overlay/. "$pkg/"
[ ! -d /profile/overlay ] || cp -a /profile/overlay/. "$pkg/"
# The extra repositories and their keys: a key that changes arrives with the
# package, before the old one is over.
mkdir -p "$pkg/etc/apt/sources.list.d" "$pkg/etc/apt/keyrings"
for dir in /base/apt /profile/apt; do
    [ -d "$dir" ] || continue
    cp "$dir"/*.sources "$pkg/etc/apt/sources.list.d/"
    cp "$dir"/*.asc "$pkg/etc/apt/keyrings/"
done

if [ -n "$graphical" ]; then
    install -D -m 644 /branding/wallpaper.jpg "$pkg/usr/share/backgrounds/distro/wallpaper.jpg"
    # The logo of the distro (LOGO= in os-release): the shell's launcher shows it.
    install -D -m 644 /branding/icon.png "$pkg/usr/share/icons/hicolor/128x128/apps/distro-logo.png"
    # The look (branding/look.conf): the GTK theme and the pictures, then
    # every template (NAME.in) of the two overlays filled in with its
    # colours, its fonts, the words of the language and the layout of the
    # keyboard (@KEYBOARD@).
    cp -a /made/. "$pkg/"
    install -m 644 /branding/icon.png "$pkg/usr/share/plymouth/themes/manzolo/logo.png"
    LOOK_KEYBOARD="$DISTRO_KEYBOARD" /branding/apply-look.sh "$pkg" /branding/overlay /profile/overlay
    # The second theme (distro-theme): the few files that a program finds by
    # the name of the theme, filled in with the other accent.
    second=$(mktemp -d)
    LOOK_THEME=indigo LOOK_KEYBOARD="$DISTRO_KEYBOARD" \
        /branding/apply-look.sh "$second" /branding/overlay /profile/overlay
    if [ -d "$second/usr/share/themes/Distro/labwc" ]; then
        cp -a "$second/usr/share/themes/Distro/labwc" "$pkg/usr/share/themes/Distro-Indigo/"
    fi
    if [ -e "$second/usr/share/distro/dms-theme.json" ]; then
        cp -a "$second/usr/share/distro/dms-theme.json" "$pkg/usr/share/distro/dms-theme-indigo.json"
    fi
    install -m 755 /greeter/distro-greeter /greeter/distro-greeter-session "$pkg/usr/local/sbin/"
fi
# What the profile makes from the choices of distro.conf.
[ ! -x /profile/package.sh ] || /profile/package.sh "$pkg"

# Who this system is. The codename is the one of the Debian underneath:
# programs that add a repository (Docker's, NVIDIA's...) name it after that,
# and an empty one makes a broken apt source.
codename=$(sed -n 's/^VERSION_CODENAME=//p' /usr/lib/os-release)
[ -n "$codename" ] || { echo "no VERSION_CODENAME in the Debian os-release" >&2; exit 1; }
cat > "$pkg/etc/os-release" <<END
PRETTY_NAME="$DISTRO_NAME $DISTRO_VERSION"
NAME="$DISTRO_NAME"
VERSION_ID="$DISTRO_VERSION"
ID=$DISTRO_ID
ID_LIKE=debian
VERSION_CODENAME=$codename
DEBIAN_CODENAME=$codename
LOGO=distro-logo
END
# The updates come by themselves from Debian and nobody else: its security
# fixes and its point releases. The name of the release is written out: the
# program asks lsb_release for it, which here knows of no such distro.
mkdir -p "$pkg/etc/apt/apt.conf.d"
cat > "$pkg/etc/apt/apt.conf.d/52distro-updates" <<END
// What unattended-upgrades puts in by itself: everything else (the author's
// programs, the package of the distro, the shell of dms) waits for
// "sudo apt upgrade".
#clear Unattended-Upgrade::Origins-Pattern;
Unattended-Upgrade::Origins-Pattern {
    "origin=Debian,codename=$codename,label=Debian";
    "origin=Debian,codename=$codename-security,label=Debian-Security";
};
END

# No template, no path of the build, nobody but root as the owner.
left=$(find "$pkg" -name '*.in')
[ -z "$left" ] || { echo "templates left in the package: $left" >&2; exit 1; }
chmod -R u=rwX,go=rX "$pkg"

for file in "$pkg"/usr/local/bin/* "$pkg"/usr/local/sbin/*; do
    [ ! -f "$file" ] || [ -x "$file" ] || { echo "not executable: $file" >&2; exit 1; }
done

# Files of /etc that a person may change: dpkg asks before replacing them.
# Not the ones of new users (skel), nor those that distro-theme writes.
(cd "$pkg" && find etc -type f ! -path 'etc/skel/*' ! -path etc/os-release ! -path etc/gtk-3.0/settings.ini) \
    | sort | sed 's|^|/|' > "$pkg/DEBIAN/conffiles"

# The packages of the profile are recommended, not needed: a new one comes
# with the update, and one that somebody takes away does not take all this
# with it. The kernel is left out: a PC has another one than a virtual machine.
recommends=$(lists /base/packages.list /profile/packages.list | grep -v '^linux-image-' | sort -u | paste -sd, | sed 's/,/, /g')
depends="base-files"
[ -z "$graphical" ] || depends="$depends, libgtk-3-0t64, libjson-glib-1.0-0"
cat > "$pkg/DEBIAN/control" <<END
Package: $name
Version: $DISTRO_VERSION
Architecture: $(dpkg --print-architecture)
Maintainer: Manzolo <manzolo@libero.it>
Installed-Size: $(du -sk --exclude=DEBIAN "$pkg" | cut -f1)
Depends: $depends
Recommends: $recommends
Provides: $DISTRO_ID-distro
Conflicts: $DISTRO_ID-distro
Section: metapackages
Priority: optional
Homepage: https://github.com/manzolo/manzolo-distro
Description: $DISTRO_NAME, the "$PROFILE" profile
 What makes a Debian into this distro: its look, its firewall, its login
 window, how it starts and how it is repaired, and the list of its programs.
END
for script in preinst postinst postrm; do
    sed "s|@NAME@|$name|g" "/package/$script" > "$pkg/DEBIAN/$script"
    chmod 755 "$pkg/DEBIAN/$script"
done
cp /package/triggers "$pkg/DEBIAN/triggers"
dpkg-deb --root-owner-group --build "$pkg" "$out/${name}_${DISTRO_VERSION}_$(dpkg --print-architecture).deb"
