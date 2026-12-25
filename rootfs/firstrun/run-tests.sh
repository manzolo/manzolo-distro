#!/bin/sh
# The tests of the window of the first start, one run per mode, on the X
# display given (xvfb-run).
#   run-tests.sh          what the window does
#   run-tests.sh look     what the build made it wear, under $LOOK_ROOT, with
#                         every warning of GTK an error
set -eu
cd "$(dirname "$0")"
export GDK_BACKEND=x11 G_DEBUG=fatal-criticals
unset WAYLAND_DISPLAY
if [ "${1:-}" = look ]; then
    export G_DEBUG=fatal-warnings GTK_THEME="${LOOK_GTK:-Distro-dark}" \
        XDG_DATA_DIRS="$LOOK_ROOT/usr/share:/usr/local/share:/usr/share" \
        DISTRO_GREETER_STYLE="$LOOK_ROOT/usr/share/distro/greeter.css"
    exec ./test-distro-first-run look
fi
for mode in fields checks apply refused keyboard state mark; do
    ./test-distro-first-run "$mode"
done
