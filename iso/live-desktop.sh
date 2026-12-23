#!/bin/sh
# Runs in the live image: puts "Install to disk" where the profile shows its
# launchers (the dock of dms, the bar of desktop). Each file it changes is
# kept first in /usr/share/distro-install/original, and distro-install puts
# those back on the installed system, so the icon stays on the live one only.
set -eu
keep=/usr/share/distro-install/original
change() { # path: keep the original, once
    mkdir -p "$keep$(dirname "$1")"
    cp -p "$1" "$keep$1"
}
for f in /etc/skel/.local/state/dms/session.json /home/*/.local/state/dms/session.json; do
    [ -f "$f" ] || continue
    change "$f"
    pins=$(jq '.dockPins.dock |= ["distro-install-gtk"] + .' "$f")
    printf '%s\n' "$pins" > "$f"    # in the file that is there: it is the user's
done
# niri tiles windows to the full height, and the dock covers their bottom,
# where the Install button is: the installer floats, centred, above the dock.
for f in /etc/skel/.config/niri/config.kdl /home/*/.config/niri/config.kdl; do
    [ -f "$f" ] || continue
    change "$f"
    cat >> "$f" <<'NIRI'

window-rule {
    match app-id="^distro-install-gtk$"
    open-floating true
    default-column-width { fixed 660; }
    default-window-height { fixed 540; }
}
NIRI
done
# GTK finds the icons in a list written when the packages were installed, and
# trusts it: without this the new one is a hole in the bar.
icons=/usr/share/icons/hicolor
if [ -f "$icons/icon-theme.cache" ]; then
    gtk-update-icon-cache -q -f "$icons"
    grep -q distro-install "$icons/icon-theme.cache"
fi
entry=/usr/share/applications/distro-install-gtk.desktop
lang=$(sed -n 's/^LANG=\([a-z]*\).*/\1/p' /etc/locale.conf)
name=$(sed -n "s/^Name\[$lang\]=//p" "$entry")
[ -n "$name" ] || name=$(sed -n 's/^Name=//p' "$entry")
for f in /etc/skel/.config/waybar/config.jsonc /home/*/.config/waybar/config.jsonc; do
    [ -f "$f" ] || continue
    change "$f"
    # Its picture is in the profile's style.css, like those of the others;
    # its name is the one of the program, in the language of the system.
    sed -i -e 's|"custom/editor"\]|"custom/editor", "custom/install"]|' \
           -e 's|^    "custom/terminal": {|    "custom/install": {\n        "format": " ",\n        "on-click": "setsid -f distro-install-launch",\n        "tooltip-format": "'"$name"'"\n    },\n&|' "$f"
    grep -q '"custom/editor", "custom/install"\]' "$f"
    grep -q '"custom/install": {' "$f"
done
