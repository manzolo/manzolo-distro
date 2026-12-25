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
# The system underneath: Debian, or what bases/NAME/base.conf says.
BASE_NAME=Debian BASE_LIKE=debian BASE_BROWSER=firefox-esr
BASE_CODENAME=$(sed -n 's/^VERSION_CODENAME=//p' /usr/lib/os-release)
variant=""
if [ "${BASE:-debian}" != debian ]; then
    . "/bases/$BASE/base.conf"
    variant=" ($BASE_NAME)"
fi
name=$DISTRO_ID-distro-$PROFILE
[ -z "$variant" ] || name=$name-$BASE
pkg=$(mktemp -d)/pkg
mkdir -p "$pkg/DEBIAN" "$out"

lists() { cat "$@" | grep -Ev '^[[:space:]]*(#|$)'; }
names=/dev/null
[ ! -e "/bases/${BASE:-debian}/packages.sed" ] || names=/bases/$BASE/packages.sed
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
extra=/profile/apt
[ -z "$variant" ] || extra=/bases/$BASE/apt
for dir in /base/apt "$extra"; do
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
    /branding/make-name.sh "$DISTRO_NAME" "$DISTRO_VERSION" "$pkg/usr/share/plymouth/themes/manzolo/name.png"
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
    # The window of the first start (a disk file for Ventoy asks it).
    install -m 755 /firstrun/distro-first-run "$pkg/usr/local/bin/"
fi
# What the profile makes from the choices of distro.conf.
[ ! -x /profile/package.sh ] || /profile/package.sh "$pkg"
# What the base has of its own, and the name its browser goes by.
if [ -n "$variant" ]; then
    [ ! -d "/bases/$BASE/overlay" ] || cp -a "/bases/$BASE/overlay/." "$pkg/"
    grep -rlI firefox-esr "$pkg/etc" "$pkg/usr" | xargs -r sed -i "s/firefox-esr/$BASE_BROWSER/g"
fi

# Who this system is. The codename is the one of the Debian underneath:
# programs that add a repository (Docker's, NVIDIA's...) name it after that,
# and an empty one makes a broken apt source.
codename=$BASE_CODENAME
[ -n "$codename" ] || [ "$BASE_LIKE" = arch ] || { echo "no codename of $BASE_NAME" >&2; exit 1; }
cat > "$pkg/etc/os-release" <<END
PRETTY_NAME="$DISTRO_NAME $DISTRO_VERSION$variant"
NAME="$DISTRO_NAME"
VERSION_ID="$DISTRO_VERSION"
ID=$DISTRO_ID
ID_LIKE="$BASE_LIKE"
LOGO=distro-logo
END
[ -z "$codename" ] || echo "VERSION_CODENAME=$codename" >> "$pkg/etc/os-release"
case "$BASE_LIKE" in
    debian) echo "DEBIAN_CODENAME=$codename" >> "$pkg/etc/os-release" ;;
    ubuntu*) echo "UBUNTU_CODENAME=$codename" >> "$pkg/etc/os-release" ;;
esac
# The updates come by themselves from Debian and nobody else: its security
# fixes and its point releases. The name of the release is written out: the
# program asks lsb_release for it, which here knows of no such distro.
origins="    \"origin=Debian,codename=$codename,label=Debian\";
    \"origin=Debian,codename=$codename-security,label=Debian-Security\";"
# On Ubuntu the browser comes from Mozilla: a browser does not wait.
[ "${BASE:-debian}" != ubuntu ] || origins="    \"origin=Ubuntu,archive=$codename\";
    \"origin=Ubuntu,archive=$codename-security\";
    \"site=packages.mozilla.org\";"
mkdir -p "$pkg/etc/apt/apt.conf.d"
cat > "$pkg/etc/apt/apt.conf.d/52distro-updates" <<END
// What unattended-upgrades puts in by itself: everything else (the author's
// programs, the package of the distro, the shell of dms) waits for
// "sudo apt upgrade".
#clear Unattended-Upgrade::Origins-Pattern;
Unattended-Upgrade::Origins-Pattern {
$origins
};
END

# No template, no path of the build, nobody but root as the owner.
left=$(find "$pkg" -name '*.in')
[ -z "$left" ] || { echo "templates left in the package: $left" >&2; exit 1; }
chmod -R u=rwX,go=rX "$pkg"

for file in "$pkg"/usr/local/bin/* "$pkg"/usr/local/sbin/*; do
    [ ! -f "$file" ] || [ -x "$file" ] || { echo "not executable: $file" >&2; exit 1; }
done

# Arch has no use for a .deb: the files as they are, without what is for apt
# and for the GRUB of Debian, and with its own commands in the guide.
if [ "$BASE_LIKE" = arch ]; then
    rm -rf "$pkg/DEBIAN" "$pkg/etc/apt" "$pkg/etc/grub.d" "$pkg/etc/default/grub.d" "$pkg/usr/local/sbin/distro-boot"
    rm -rf "$pkg"/etc/systemd/system/apt-daily* "$pkg/etc/systemd/system/unattended-upgrades.service.d"
    sed -i -e 's/sudo dpkg --configure -a/sudo pacman -Syu/' -e '/sudo apt --fix-broken install/d' \
        -e 's/sudo apt clean/sudo pacman -Sc/' -e '/sudo apt autoremove/d' "$pkg"/usr/share/distro/help.*.txt
    ! grep -n 'apt \|dpkg' "$pkg"/usr/share/distro/help.*.txt || { echo "the guide still speaks of apt" >&2; exit 1; }
    # The shell of a person as on the others: the prompt, the colours of ls.
    cp /etc/skel/.bashrc /etc/skel/.profile "$pkg/etc/skel/"
    tar -C "$pkg" --owner=0 --group=0 -cf "$out/files.tar" .
    exit 0
fi

# Files of /etc that a person may change: dpkg asks before replacing them.
# Not the ones of new users (skel), nor those that distro-theme writes.
(cd "$pkg" && find etc -type f ! -path 'etc/skel/*' ! -path etc/os-release ! -path etc/gtk-3.0/settings.ini) \
    | sort | sed 's|^|/|' > "$pkg/DEBIAN/conffiles"

# The packages of the profile are recommended, not needed: a new one comes
# with the update, and one that somebody takes away does not take all this
# with it. The kernel is left out: a PC has another one than a virtual machine.
recommends=$(lists /base/packages.list /profile/packages.list | sed -f "$names" | grep -v '^linux-image-' | sort -u | paste -sd, | sed 's/,/, /g')
depends="base-files"
[ -z "$graphical" ] || depends="$depends, libgtk-3-0t64, libjson-glib-1.0-0"
# Ubuntu's GTK has a settings.ini of its own, where ours goes.
replaces=""
[ "${BASE:-debian}" != ubuntu ] || replaces="Replaces: libgtk-3-0t64
"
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
${replaces}Section: metapackages
Priority: optional
Homepage: https://github.com/manzolo/manzolo-distro
Description: $DISTRO_NAME, the "$PROFILE" profile
 What makes a $BASE_NAME into this distro: its look, its firewall, its login
 window, how it starts and how it is repaired, and the list of its programs.
END
for script in preinst postinst postrm; do
    sed "s|@NAME@|$name|g" "/package/$script" > "$pkg/DEBIAN/$script"
    chmod 755 "$pkg/DEBIAN/$script"
done
cp /package/triggers "$pkg/DEBIAN/triggers"
dpkg-deb --root-owner-group --build "$pkg" "$out/${name}_${DISTRO_VERSION}_$(dpkg --print-architecture).deb"
