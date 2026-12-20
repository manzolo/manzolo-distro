#!/bin/sh
# The window against the fake installer, four ways. Needs a display: run
# under xvfb-run (the ISO build does).
set -eu
here=$(cd "$(dirname "$0")" && pwd)
export DISTRO_INSTALL="$here/fake-distro-install"
export GDK_BACKEND=x11 G_DEBUG=fatal-criticals NO_AT_BRIDGE=1
for mode in ok late early nolist; do
    "${TEST_BIN:-$here/test-distro-install-gtk}" "$mode"
done
