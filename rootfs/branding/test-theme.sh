#!/bin/sh
# distro-theme against a home and a system whose answer is known, then
# against wrong names. The gsettings, sudo and pkill it calls are fakes that
# write down what they were asked.
#   test-theme.sh ROOT    ROOT has the filled overlay (the "look" stage)
set -eu
here=$(cd "$(dirname "$0")" && pwd)
from=$1
. "$here/look.conf"
work=$(mktemp -d)
trap 'rm -rf "${work:?}"' EXIT
checks=0
fail() { echo "test-theme: FAILED: $*" >&2; exit 1; }
same() { # same WHAT EXPECTED GOT
    [ "$2" = "$3" ] || fail "$1: expected «$2», got «$3»"
    checks=$((checks + 1))
}
orange=${LOOK_ACCENT#\#} indigo=${LOOK_INDIGO_ACCENT#\#}

cp -a "$from" "$work/root"
root=$work/root home=$work/home fakes=$work/fakes
mkdir -p "$home" "$fakes" "$root/etc/skel/.config/labwc" "$root/etc/skel/.config/dms" "$root/etc/skel/.config/niri"
printf '%s\n' '<name>Distro</name>' '<name>Inter Variable</name>' > "$root/etc/skel/.config/labwc/rc.xml"
echo '"customThemeFile": "/usr/share/distro/dms-theme.json",' > "$root/etc/skel/.config/dms/settings.json"
printf '%s\n' "active-color \"#$orange\"" "color \"#${orange}80\" \"#$orange\"" 'urgent-color "#123456"' > "$root/etc/skel/.config/niri/config.kdl"
mkdir -p "$root/etc/skel/.config/mako" "$root/etc/skel/.config/swaylock"
echo "border-color=#$orange" > "$root/etc/skel/.config/mako/config"
echo "ring-ver-color=$orange" > "$root/etc/skel/.config/swaylock/config"
cp -a "$root/etc/skel/.config" "$home/"
for fake in gsettings sudo pkill; do
    printf '%s\n' '#!/bin/sh' "echo $fake \"\$*\" >> $work/asked" > "$fakes/$fake"
done
echo '[ "$1 $3" != "get gtk-theme" ] || cat "$GTK_NOW"' >> "$fakes/gsettings"
printf '%s\n' '#!/bin/sh' 'exit 1' > "$fakes/pgrep"
chmod 755 "$fakes"/*
echo "'Distro-dark'" > "$work/gtk"
export HOME="$home" GTK_NOW="$work/gtk" PATH="$fakes:$PATH" DISTRO_THEME_SHARE="$root/usr/share/distro" DISTRO_THEME_ROOT="$root"
unset XDG_CONFIG_HOME
theme=$root/usr/local/bin/distro-theme
all() { cat "$1/.config/niri/config.kdl" "$1/.config/labwc/rc.xml" "$1/.config/dms/settings.json" "$1/.config/gtk-4.0/gtk.css" "$1/.config/manzolo-notepad/settings.ini" "$1/.config/mako/config" "$1/.config/swaylock/config"; }
count() { grep -o -i -- "$1" | wc -l; }
before=$(all "$home")
many=$(echo "$before" | count "$orange")
[ "$many" -ge 4 ] || fail "only $many accents in the home to try it on"

same "the themes" "orange indigo" "$("$theme" --list | tr '\n' ' ' | sed 's/ $//')"
same "nothing chosen yet" "orange" "$("$theme" --current)"
"$theme" --desktop indigo
same "no orange is left in the home" 0 "$(all "$home" | count "$orange")"
same "every one became indigo" "$many" "$(all "$home" | count "$indigo")"
same "the light page of the editor and the dark one" "[colors] selection=#$indigo [colors-dark] selection=#$indigo" \
    "$(grep -E '^(\[colors|selection=)' "$home/.config/manzolo-notepad/settings.ini" | tr '\n' ' ' | sed 's/ $//')"
same "the notifications and the lock screen" "border-color=#$indigo ring-ver-color=$indigo" \
    "$(cat "$home/.config/mako/config" "$home/.config/swaylock/config" | tr '\n' ' ' | sed 's/ $//')"
same "a colour set by hand stays" 1 "$(all "$home" | count '#123456')"
same "the windows" "<name>Distro-Indigo</name> <name>Inter Variable</name>" "$(tr '\n' ' ' < "$home/.config/labwc/rc.xml" | sed 's/ $//')"
same "the shell of dms" '"customThemeFile": "/usr/share/distro/dms-theme-indigo.json",' "$(cat "$home/.config/dms/settings.json")"
same "the GTK programs" "gsettings set org.gnome.desktop.interface gtk-theme Distro-Indigo-dark" "$(grep ' set .*gtk-theme' "$work/asked")"
same "what is chosen now" "indigo #$indigo" "$("$theme" --current) $("$theme" --accent)"
same "the system has not changed" "$orange" "$(sed -n 's/.*active-color "#\(.*\)"/\1/p' "$root/etc/skel/.config/niri/config.kdl")"
"$theme" --desktop indigo
same "twice is as once" "$many" "$(all "$home" | count "$indigo")"
"$theme" --desktop orange
same "back as it was, to the letter" "$before" "$(all "$home")"

# Light, and a GTK theme somebody chose.
: > "$work/asked"; echo "'Distro'" > "$work/gtk"; "$theme" --desktop indigo
same "the light half stays light" "Distro-Indigo" "$(sed -n 's/.* set .* gtk-theme //p' "$work/asked")"
: > "$work/asked"; echo "'Yaru'" > "$work/gtk"; "$theme" --desktop orange
same "a GTK theme chosen by hand stays" "" "$(sed -n 's/.* set .* gtk-theme //p' "$work/asked")"

defaults=$root/usr/share/glib-2.0/schemas/90_distro-look.gschema.override
old=$(cat "$defaults" "$root/etc/gtk-3.0/settings.ini"; all "$root/etc/skel")
"$theme" --system indigo
same "the login window" "gtk-theme='Distro-Indigo-dark'" "$(grep '^gtk-theme' "$defaults")"
same "GNOME's name for it" "accent-color='$LOOK_INDIGO_ACCENT_NAME'" "$(grep '^accent' "$defaults")"
same "programs in Xwayland" "gtk-theme-name=Distro-Indigo-dark" "$(grep '^gtk-theme' "$root/etc/gtk-3.0/settings.ini")"
same "the users to come" "0 $many" "$(all "$root/etc/skel" | count "$orange") $(all "$root/etc/skel" | count "$indigo")"
pictures=$root/usr/share/plymouth/themes/manzolo
cmp -s "$pictures/spinner.png" "$pictures/spinner-indigo.png" || fail "the boot screen has not the indigo picture"
! cmp -s "$pictures/spinner-orange.png" "$pictures/spinner-indigo.png" || fail "the two pictures of the boot screen are the same"
"$theme" --system orange
same "the system back as it was" "$old" "$(cat "$defaults" "$root/etc/gtk-3.0/settings.ini"; all "$root/etc/skel")"

for gtk in Distro Distro-Indigo; do
    for half in "$gtk/gtk-3.0/gtk.css" "$gtk/gtk-3.0/gtk-dark.css" "$gtk-dark/gtk-3.0/gtk.css"; do
        [ -s "$root/usr/share/themes/$half" ] || fail "no $half"
        checks=$((checks + 1))
    done
done
for bad in green '' '.*' 'orange indigo'; do
    if "$theme" --desktop "$bad" > /dev/null 2> "$work/why"; then fail "the theme «$bad» was accepted"; fi
    grep -q "no theme" "$work/why" || fail "«$bad»: refused without saying why"
    checks=$((checks + 1))
done
same "a wrong name changes nothing" "$before" "$(all "$home")"
echo "test-theme: $checks checks, all as expected"
