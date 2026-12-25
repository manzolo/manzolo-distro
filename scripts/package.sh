#!/usr/bin/env bash
# The packages of our own files, one for each profile, in out/packages/: what
# an APT repository gives to the systems installed already.
set -euo pipefail
# On Ubuntu and Arch there is the disk file for Ventoy (make vhd), no more.
[[ ${BASE:-debian} == debian ]] || { echo "only with BASE=debian, for now" >&2; exit 1; }
here=$(cd "$(dirname "$0")/.." && pwd)
for profile in shell desktop dms; do
    PROFILE=$profile PACKAGE_TO="$here/out/packages" "$here/scripts/build.sh"
done
ls -lh "$here/out/packages"
