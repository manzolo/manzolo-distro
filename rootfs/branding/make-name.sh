#!/bin/sh
# The name and the version for the boot screen, as a picture on nothing:
#
#   make-name.sh "NAME" "VERSION" OUT.png
#
# The name in the colour of the text, the version stepping back. The width is
# that of the words: what is left empty at the sides is cut away, and the
# script of the boot screen can put it in the middle.
set -eu
[ $# -eq 3 ] || { echo "usage: make-name.sh NAME VERSION OUT.png" >&2; exit 2; }
. "$(dirname "$0")/look.conf"
exec python3 - "$1" "$2" "$3" "$LOOK_FG" "$LOOK_FG_DIM" "$LOOK_FONT" <<'END'
import sys
import cairo, gi
gi.require_version("Pango", "1.0")
gi.require_version("PangoCairo", "1.0")
from gi.repository import GLib, Pango, PangoCairo

name, version, out, fg, dim, font = sys.argv[1:]
quote = GLib.markup_escape_text


def layout(surface):
    context = cairo.Context(surface)
    words = PangoCairo.create_layout(context)
    words.set_font_description(Pango.FontDescription(font + " 17"))
    words.set_markup(f'<span foreground="{fg}" weight="600">{quote(name)}</span>'
                     f'<span foreground="{dim}">  {quote(version)}</span>', -1)
    return context, words


_, words = layout(cairo.ImageSurface(cairo.FORMAT_ARGB32, 1, 1))
wanted = words.get_context().load_font(words.get_font_description())
got = wanted.describe().get_family()
if got.split()[0] != font.split()[0]:
    sys.exit(f"make-name: no font {font} here, {got} in its place")
width, height = words.get_pixel_size()
surface = cairo.ImageSurface(cairo.FORMAT_ARGB32, width, height)
context, words = layout(surface)
PangoCairo.show_layout(context, words)
surface.write_to_png(out)
END
