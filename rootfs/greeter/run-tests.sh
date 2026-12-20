#!/bin/sh
# The greeter's tests, one run per mode, on the X display given (xvfb-run).
set -eu
cd "$(dirname "$0")"
export GDK_BACKEND=x11 G_DEBUG=fatal-criticals
unset WAYLAND_DISPLAY
for mode in two one none info second nosock; do
    ./test-distro-greeter "$mode"
done
