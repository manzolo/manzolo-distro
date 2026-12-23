#!/bin/sh
# The greeter's tests, one run per mode, on the X display given (xvfb-run).
#   run-tests.sh          what the window does, against a fake greetd
#   run-tests.sh look     what the build made it wear: the style sheet, the
#                         GTK theme and the pictures under $LOOK_ROOT, with
#                         every warning of GTK an error
set -eu
cd "$(dirname "$0")"
export GDK_BACKEND=x11 G_DEBUG=fatal-criticals
unset WAYLAND_DISPLAY
if [ "${1:-}" = look ]; then
    export G_DEBUG=fatal-warnings GTK_THEME="${LOOK_GTK:-Distro-dark}" \
        XDG_DATA_DIRS="$LOOK_ROOT/usr/share:/usr/local/share:/usr/share" \
        DISTRO_GREETER_STYLE="$LOOK_ROOT/usr/share/distro/greeter.css" \
        DISTRO_GREETER_ICONS="$LOOK_ROOT/usr/share/distro/icons"
    exec ./test-distro-greeter look
fi
for mode in two one none info second nosock; do
    ./test-distro-greeter "$mode"
done
