#!/bin/sh
# Runs before the user is created, so /etc/skel can still be completed.
set -eu
sed -i "s/@KEYBOARD@/$DISTRO_KEYBOARD/" /etc/skel/.config/niri/config.kdl
# The defaults of /usr/share/glib-2.0/schemas/90_manzolo-distro.gschema.override
glib-compile-schemas /usr/share/glib-2.0/schemas
