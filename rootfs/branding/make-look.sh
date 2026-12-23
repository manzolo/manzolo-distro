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

# The GTK theme: the one inside the GTK library of this stage, the same the
# image has, light half and dark half, with GTK's blue turned to the accent.
gtk=$(echo /usr/lib/*-linux-gnu/libgtk-3.so.0)
theme="$out/usr/share/themes/Distro/gtk-3.0"
mkdir -p "$theme"
for half in "" -dark; do
    gresource extract "$gtk" "/org/gtk/libgtk/theme/Adwaita/gtk-contained$half.css" > "$work/gtk$half.css"
    "$here/gtk-theme.py" "$LOOK_ACCENT" < "$work/gtk$half.css" > "$theme/gtk$half.css"
done
# The few rules of ours, after GTK's.
"$here/apply-look.sh" "$work/after" "$here/gtk"
cat "$work/after/after-dark.css" >> "$theme/gtk-dark.css"

# The pictures plymouth can only take as PNG.
boot="$out/usr/share/plymouth/themes/manzolo"
mkdir -p "$boot"
"$here/apply-look.sh" "$work/pictures" "$here/pictures"
rsvg-convert "$work/pictures/spinner.svg" > "$boot/spinner.png"

chmod -R u=rwX,go=rX "$out"
