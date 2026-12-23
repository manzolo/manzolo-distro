#!/bin/sh
# Makes the parts of the look that are not text with a few words to fill in
# (those are the templates of apply-look.sh): the GTK theme and the pictures.
#
#   make-look.sh OUT
#
# writes them under OUT as they go under / . Run by the "look" stage of the
# Dockerfile, which has the tools; the image only gets what comes out.
set -eu
[ $# -eq 1 ] || { echo "usage: make-look.sh OUT" >&2; exit 2; }
here=$(cd "$(dirname "$0")" && pwd)
out=$1
. "$here/look.conf"
work=$(mktemp -d)
trap 'rm -rf "${work:?}"' EXIT

# For each theme (distro-theme): its GTK theme and its pictures.
gtk=$(echo /usr/lib/*-linux-gnu/libgtk-3.so.0)
boot="$out/usr/share/plymouth/themes/manzolo"
mkdir -p "$boot"
for half in "" -dark; do
    gresource extract "$gtk" "/org/gtk/libgtk/theme/Adwaita/gtk-contained$half.css" > "$work/gtk$half.css"
done
make_theme() { # make_theme NAME GTK-NAME ACCENT
    # The GTK theme: the one inside the GTK library of this stage, the same
    # the image has, light half and dark half, with GTK's blue turned to the
    # accent; the few rules of ours after it.
    theme="$out/usr/share/themes/$2/gtk-3.0"
    mkdir -p "$theme" "$out/usr/share/themes/$2-dark/gtk-3.0"
    for half in "" -dark; do
        "$here/gtk-theme.py" "$3" < "$work/gtk$half.css" > "$theme/gtk$half.css"
    done
    LOOK_THEME=$1 "$here/apply-look.sh" "$work/$1/after" "$here/gtk"
    cat "$work/$1/after/after-dark.css" >> "$theme/gtk-dark.css"
    printf '%s\n' "/* The dark half of the theme, under the name a program looks for when it" \
        " * wants the dark twin of \"$2\". */" \
        "@import url(\"../../$2/gtk-3.0/gtk-dark.css\");" > "$out/usr/share/themes/$2-dark/gtk-3.0/gtk.css"
    # The pictures plymouth can only take as PNG.
    LOOK_THEME=$1 "$here/apply-look.sh" "$work/$1/pictures" "$here/pictures"
    rsvg-convert "$work/$1/pictures/spinner.svg" > "$boot/spinner-$1.png"
}
make_theme orange Distro "$LOOK_ACCENT"
make_theme indigo Distro-Indigo "$LOOK_INDIGO_ACCENT"
cp "$boot/spinner-orange.png" "$boot/spinner.png"

chmod -R u=rwX,go=rX "$out"
