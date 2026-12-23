#!/bin/sh
# Runs before the user is created (build-rootfs.sh, step 5).
set -eu
# fuzzel 1.12 reads StartupNotify backwards: a program that says "true" is
# started without the token a window needs to come to the front, and choosing
# one that is open under another window did nothing. A copy without that line
# goes before the one of the package.
for app in it.manzolo.Commander it.manzolo.Notepad; do
    grep -q '^StartupNotify=true' "/usr/share/applications/$app.desktop"
    sed '/^StartupNotify=/d' "/usr/share/applications/$app.desktop" > "/usr/local/share/applications/$app.desktop"
done
