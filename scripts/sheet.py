#!/usr/bin/env python3
"""One page to judge the look by: the identity (rootfs/branding/look.conf) and
the pictures of the two graphical profiles, side by side.

    make tour PROFILE=desktop && make tour PROFILE=dms && make sheet

writes out/sheet.html, one file with the pictures inside. With BEFORE=DIR (a
folder with the pictures of another version, under the same names) each scene
shows that one too. Needs ImageMagick, to make the pictures small.
"""
import base64
import html
import os
import pathlib
import re
import subprocess

HERE = pathlib.Path(__file__).resolve().parent.parent
SHOTS = HERE / "docs/screenshots"
SCENES = [  # what it shows, the picture of "desktop", the picture of "dms"
    ("The desktop", "first-boot", "desktop"),
    ("The list of the programs", "launcher", "launcher"),
    ("The programs", "programs", "programs"),
    ("The terminal", "terminal", "terminal"),
    ("The browser", "browser", "browser"),
    ("The way out, the controls", "power", "control-center"),
    ("Switched to light by hand", None, "light"),
    ("The login window (the same in both)", "login", "login"),
]

GROUPS = [  # the title, how its colours begin, the background they are seen on
    ("Dark", "", "BG"),
    ("Light", "LIGHT_", "LIGHT_BG"),
    ("The terminal", "TERM_", "TERM_BG"),
]


def look():
    """The settings of look.conf, in the order and with the comments they have there."""
    found = []
    for line in (HERE / "rootfs/branding/look.conf").read_text().splitlines():
        m = re.match(r'LOOK_(\w+)="([^"]*)"\s*(?:# (.*))?$', line)
        if m:
            found.append((m.group(1), m.group(2), m.group(3) or ""))
        elif found and re.match(r"\s+# ", line):    # the note goes on
            name, value, note = found[-1]
            found[-1] = (name, value, note + " " + line.strip()[2:])
    return found


def luminance(colour):
    parts = [int(colour[i:i + 2], 16) / 255 for i in (1, 3, 5)]
    r, g, b = (x / 12.92 if x <= 0.03928 else ((x + 0.055) / 1.055) ** 2.4 for x in parts)
    return 0.2126 * r + 0.7152 * g + 0.0722 * b


def contrast(one, other):
    high, low = sorted((luminance(one), luminance(other)), reverse=True)
    return (high + 0.05) / (low + 0.05)


def picture(path):
    """A picture as part of the page, 1000 pixels wide at most."""
    if not path.exists():
        return '<p class="none">no picture</p>'
    data = subprocess.run(["magick", str(path), "-resize", "1000x>", "-quality", "82", "jpg:-"],
                          check=True, capture_output=True).stdout
    return '<img alt="" src="data:image/jpeg;base64,%s">' % base64.b64encode(data).decode()


def swatches(settings):
    """The colours in three groups, each measured on the background it is seen on."""
    value = {name: v for name, v, _ in settings}
    colours = [s for s in settings if re.fullmatch(r"#[0-9a-fA-F]{6}", s[1])]
    page = ""
    for title, prefix, background in GROUPS:
        cells = []
        for name, colour, note in colours:
            own = next((p for _, p, _ in GROUPS if p and name.startswith(p)), "")
            if own == prefix:
                cells.append('<div class="swatch"><i style="background:%s"></i><b>%s</b> <code>%s</code>'
                             '<small>%s</small><small>%.1f:1</small></div>'
                             % (colour, name[len(prefix):], colour, html.escape(note),
                                contrast(colour, value[background])))
        page += '<h2>%s</h2><div class="swatches %s" style="--on:%s">%s</div>' % (
            title, background.lower(), value[background], "".join(cells))
    return page


def main():
    settings = look()
    v = {name: value for name, value, _ in settings}
    before = os.environ.get("BEFORE")
    rows = []
    for what, desktop, dms in SCENES:
        cells = []
        for profile, name in (("desktop", desktop), ("dms", dms)):
            if name is None:
                cells.append("<div></div>")
                continue
            now = SHOTS / ("%s-%s.png" % (profile, name))
            cell = "<figure>%s<figcaption>%s</figcaption></figure>" % (picture(now), profile)
            old = pathlib.Path(before) / now.name if before else None
            if old and old.exists():
                cell += '<figure class="old">%s<figcaption>%s, before</figcaption></figure>' % (picture(old), profile)
            cells.append("<div>%s</div>" % cell)
        rows.append("<h2>%s</h2><div class=\"pair\">%s</div>" % (what, "".join(cells)))
    texts = "".join("<li><b>%s</b> %s</li>" % (n, html.escape(x)) for n, x, _ in settings if not x.startswith("#"))
    page = """<!doctype html>
<html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width">
<title>The look of the distro</title><style>
body { margin: 0; padding: 32px; background: %(BG)s; color: %(FG)s; font: 15px/1.5 "%(FONT)s", Inter, sans-serif; }
h1, h2 { font-weight: 600; } h2 { margin: 40px 0 12px; }
.swatches { display: flex; flex-wrap: wrap; gap: 12px; }
.swatch { width: 190px; } .swatch i { display: block; height: 56px; border-radius: %(RADIUS)spx; border: 6px solid var(--on); outline: 1px solid %(LINE)s; margin-bottom: 6px; }
.term_bg .swatch { width: 96px; } .term_bg .swatch i { height: 28px; }
small { display: block; color: %(FG_DIM)s; } code { color: %(FG_DIM)s; }
.sample { display: inline-block; margin: 16px 0; padding: 8px 18px; border-radius: %(RADIUS)spx; background: %(ACCENT)s; color: %(ACCENT_FG)s; }
.pair { display: grid; grid-template-columns: 1fr 1fr; gap: 20px; } @media (max-width: 900px) { .pair { grid-template-columns: 1fr; } }
figure { margin: 0 0 12px; } img { width: 100%%; display: block; border: 1px solid %(LINE)s; border-radius: %(RADIUS)spx; }
figcaption, .none { color: %(FG_DIM)s; font-size: 13px; margin-top: 4px; } .old img { opacity: .8; }
ul { columns: 2; padding-left: 18px; }
</style></head><body><h1>The look of the distro</h1>
""" % v
    page += '%s<p><span class="sample">What is selected: %.1f:1</span></p><ul>%s</ul>%s</body></html>\n' % (
        swatches(settings), contrast(v["ACCENT"], v["ACCENT_FG"]), texts, "".join(rows))
    out = HERE / "out/sheet.html"
    out.parent.mkdir(exist_ok=True)
    out.write_text(page)
    print("saved out/sheet.html")


if __name__ == "__main__":
    main()
