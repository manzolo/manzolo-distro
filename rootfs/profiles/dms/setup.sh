#!/bin/sh
# Runs before the user is created, so /etc/skel can still be completed.
set -eu
sed -i "s/@KEYBOARD@/$DISTRO_KEYBOARD/" /etc/skel/.config/niri/config.kdl
