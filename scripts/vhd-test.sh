#!/usr/bin/env bash
# The disk file of make vhd, started twice in QEMU: the first start with its
# questions answered through the keyboard, asking for the password at the
# next one; then once more, keeping the automatic login.
# (scripts/first-run-test.py says what is looked at.)
set -euo pipefail
here=$(cd "$(dirname "$0")/.." && pwd)
. "$here/distro.conf"
[[ -f "$here/distro.local.conf" ]] && . "$here/distro.local.conf"
. "$here/scripts/base.sh"
disk="$out/vhd/$DISTRO_ID-$flavour.vhd.vtoy"
[[ -f $disk ]] || { echo "no $disk: make vhd PROFILE=$profile first" >&2; exit 1; }
[[ -e "$here/rootfs/profiles/$profile/GRAPHICAL" ]] || { echo "the $profile profile has no window to ask: nothing to test" >&2; exit 1; }
[[ -z $DISTRO_PASSWORD ]] || { echo "this test is for a disk built without a password" >&2; exit 1; }
python3 "$here/scripts/first-run-test.py" "$disk"
python3 "$here/scripts/first-run-test.py" "$disk" --keep-autologin
