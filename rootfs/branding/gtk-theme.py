#!/usr/bin/env python3
"""The GTK theme of the distro: GTK's own theme with one colour changed.

    gtk-theme.py ACCENT < gtk-contained-dark.css > gtk-dark.css

Adwaita paints what is selected, focused or suggested with one blue and
its shades: some forty colours of the same hue, darker, lighter and paler.
Each of them is given the hue of ACCENT ("#rrggbb") and keeps its place
among the others, so that the blue of a selected row (the colour the CSS
calls theme_selected_bg_color) becomes ACCENT itself and its shades follow.
Nothing else is touched: the greys, the red of an error, the sizes are
GTK's. It works the same on the light theme and on the dark one.

The CSS is the one inside the GTK library that is installed (gresource
extract), so the theme follows GTK when Debian updates it; the pictures it
names (the tick of a check box, the handles of a slider) stay inside the
library, and are called from there.

It stops, writing nothing, if the CSS has no blue to change, if one is
left, or if a picture is still asked to a folder that is not there: a GTK
that changed its ways is to be looked at, not shipped half painted. It also
refuses an accent too pale: GTK writes what is selected in white, whatever
the accent, and white on yellow cannot be read.
"""
import colorsys
import re
import sys

HEX = re.compile(r"#[0-9a-fA-F]{6}\b")
RGBA = re.compile(r"rgba\((\d+), *(\d+), *(\d+),([^)]*)\)")
# The ways of writing a colour that GTK's CSS does not use today, and that
# this script does not change: looked for at the end, so that a blue
# written in one of them is seen.
SHORT = re.compile(r"#([0-9a-fA-F])([0-9a-fA-F])([0-9a-fA-F])\b")
RGB = re.compile(r"rgb\((\d+), *(\d+), *(\d+)\)")
COMMENT = re.compile(r"/\*.*?\*/", re.S)
BASE = re.compile(r"@define-color theme_selected_bg_color (#[0-9a-fA-F]{6});")
# Put before every colour the painter writes, and taken away at the end: with
# a blue accent the new colours have the hue of the old ones, and only this
# tells them apart.
PAINTED = "\x02"
PAINTED_COLOUR = re.compile(PAINTED + r"(?:#[0-9a-f]{6}|rgba\([^)]*\))")
PICTURE = 'url("assets/'
INSIDE_GTK = 'url("resource:///org/gtk/libgtk/theme/Adwaita/assets/'


def hsv(r, g, b):
    return colorsys.rgb_to_hsv(r / 255, g / 255, b / 255)


def parts(colour):
    return tuple(int(colour[i:i + 2], 16) for i in (1, 3, 5))


def white_on(colour):
    """How well white reads on a colour: the contrast of WCAG, 1 to 21."""
    r, g, b = (x / 12.92 if x <= 0.03928 else ((x + 0.055) / 1.055) ** 2.4
               for x in (part / 255 for part in parts(colour)))
    return 1.05 / (0.2126 * r + 0.7152 * g + 0.0722 * b + 0.05)


class Painter:
    """Turns the colours of the family of `base` into those of `accent`."""

    def __init__(self, base, accent):
        self.base_hue, self.base_saturation, self.base_value = hsv(*parts(base))
        self.hue, self.saturation, self.value = hsv(*parts(accent))
        self.changed = 0

    def of_the_family(self, r, g, b):
        """The hue of the base (four degrees either way), and enough
        colour to have a hue at all: the greys are nobody's."""
        h, s, _ = hsv(r, g, b)
        return abs(h - self.base_hue) * 360 <= 4 and s >= 0.08

    def paint(self, r, g, b):
        """The colour that takes the place of this one, or None if it stays."""
        if not self.of_the_family(r, g, b):
            return None
        _, s, v = hsv(r, g, b)
        self.changed += 1
        # A darker shade goes down with the base; a lighter one keeps its
        # place between the base and full light. (Multiplied like the
        # others, all the lighter ones ended up as the same full orange.)
        if v <= self.base_value:
            v *= self.value / self.base_value
        else:
            v = self.value + (v - self.base_value) * (1 - self.value) / (1 - self.base_value)
        new = colorsys.hsv_to_rgb(self.hue, min(s * self.saturation / self.base_saturation, 1.0), v)
        return tuple(round(x * 255) for x in new)

    def hex(self, match):
        new = self.paint(*parts(match.group(0)))
        return match.group(0) if new is None else PAINTED + "#%02x%02x%02x" % new

    def rgba(self, match):
        new = self.paint(*(int(match.group(i)) for i in (1, 2, 3)))
        if new is None:
            return match.group(0)
        return PAINTED + "rgba(%d, %d, %d,%s)" % (*new, match.group(4))

    def left(self, css):
        """The colours of the family still in `css`, however written."""
        css = PAINTED_COLOUR.sub("", COMMENT.sub("", css))
        found = {text.lower() for text in HEX.findall(css)
                 if self.of_the_family(*parts(text))}
        found |= {"rgba(%s, %s, %s)" % (r, g, b) for r, g, b, _ in RGBA.findall(css)
                  if self.of_the_family(int(r), int(g), int(b))}
        found |= {"rgb(%s, %s, %s)" % rgb for rgb in RGB.findall(css)
                  if self.of_the_family(*(int(x) for x in rgb))}
        found |= {"#" + "".join(rgb) for rgb in SHORT.findall(css)
                  if self.of_the_family(*(int(x * 2, 16) for x in rgb))}
        return sorted(found)


class NotATheme(Exception):
    pass


def recolour(css, accent):
    """`css` with Adwaita's blue turned to `accent` and its pictures called
    from inside GTK; and how many colours were changed."""
    base = BASE.search(css)
    if base is None:
        raise NotATheme("no theme_selected_bg_color in the CSS given: is it GTK's theme?")
    if white_on(accent) < 3:
        raise NotATheme("%s is too pale: GTK writes what is selected in white, which on it reads "
                        "%.1f:1; at least 3:1 is needed" % (accent, white_on(accent)))
    painter = Painter(base.group(1), accent)
    css = RGBA.sub(painter.rgba, HEX.sub(painter.hex, css))
    left = painter.left(css)
    if left:
        raise NotATheme("blues left in the theme: " + " ".join(left))
    css = css.replace(PAINTED, "").replace(PICTURE, INSIDE_GTK)
    lost = sorted(set(re.findall(r'url\("(?!resource:)[^"]*"\)', css)))
    if lost:
        raise NotATheme("pictures asked to a folder the theme has not: " + " ".join(lost[:5]))
    return css, painter.changed


def main(argv):
    if len(argv) != 2 or not re.fullmatch(r"#[0-9a-fA-F]{6}", argv[1]):
        sys.exit("usage: gtk-theme.py '#rrggbb' < gtk-contained-dark.css > gtk-dark.css")
    try:
        css, changed = recolour(sys.stdin.read(), argv[1])
    except NotATheme as why:
        sys.exit("gtk-theme: %s" % why)
    sys.stdout.write("/* GTK's theme (Adwaita) with its blue turned to %s by\n"
                     " * branding/gtk-theme.py: %d colours changed, nothing else. */\n"
                     % (argv[1], changed))
    sys.stdout.write(css)


if __name__ == "__main__":
    main(sys.argv)
