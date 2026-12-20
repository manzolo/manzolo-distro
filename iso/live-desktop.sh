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
    sed -i 's/"dock":\[/"dock":["distro-install-gtk",/' "$f"
    grep -q '"distro-install-gtk"' "$f"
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
for f in /etc/skel/.config/waybar/config.jsonc /home/*/.config/waybar/config.jsonc; do
    [ -f "$f" ] || continue
    change "$f"
    sed -i -e 's|"modules-left": \[|"modules-left": ["custom/install", |' \
           -e 's|^    "custom/terminal": {|    "custom/install": {\n        "format": "Install",\n        "on-click": "distro-install-launch",\n        "tooltip": false\n    },\n&|' "$f"
    grep -q '"custom/install": {' "$f"
done
