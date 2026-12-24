#!/bin/sh
# Runs while the package is made (rootfs/package/build-package.sh), on its files.
set -eu
root=$1
# The weather in the panel is that of the city of the time zone: left to
# itself, DMS gives everybody New York's. (Another one: Settings, Weather.)
# zone.tab has the place of each zone as +DDMM+DDDMM or +DDMMSS+DDDMMSS.
place=$(awk -F '\t' -v zone="$DISTRO_TIMEZONE" '
    function degrees(s, whole,   v) {
        v = substr(s, 2, whole) + substr(s, 2 + whole, 2) / 60 + substr(s, 4 + whole, 2) / 3600
        return substr(s, 1, 1) == "-" ? -v : v
    }
    $3 == zone && match($2, /[-+][0-9]+$/) {
        printf "%.4f,%.4f", degrees(substr($2, 1, RSTART - 1), 2), degrees(substr($2, RSTART), 3)
    }' /usr/share/zoneinfo/zone.tab)
city=$(basename "$DISTRO_TIMEZONE" | tr _ ' ')
edit() {    # edit FILE JQ-FILTER
    jq --arg city "$city" --arg place "$place" "$2" "$1" > "$1.new" && mv "$1.new" "$1"
}
if [ -n "$place" ]; then
    edit "$root"/etc/skel/.local/state/dms/session.json '.weatherLocation = $city | .weatherCoordinates = $place'
    echo "weather: $city, $place"
else    # a zone that is no place (UTC)
    edit "$root"/etc/skel/.config/dms/settings.json '.weatherEnabled = false'
    echo "weather: off, $DISTRO_TIMEZONE is no city"
fi
