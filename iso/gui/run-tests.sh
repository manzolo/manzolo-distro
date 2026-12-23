#!/bin/sh
# The window against the fake installer, four ways, in English and in
# Italian; then the texts of the two runs side by side, and the steps of the
# real distro-install (its path is the first argument). Needs a display: run
# under xvfb-run (the ISO build does).
set -eu
here=$(cd "$(dirname "$0")" && pwd)
script=${1:-$here/../distro-install}
test=${TEST_BIN:-$here/test-distro-install-gtk}
export DISTRO_INSTALL="$here/fake-distro-install"
export GDK_BACKEND=x11 G_DEBUG=fatal-criticals NO_AT_BRIDGE=1
texts=$(mktemp -d); trap 'rm -rf "$texts"' EXIT
for lang in C it_IT.UTF-8; do
    for mode in ok late early nolist; do
        LANG=$lang TEXTS="$texts/$lang" "$test" "$mode"
    done
    LC_ALL=C sort -u -o "$texts/$lang" "$texts/$lang"
done
# A text both languages show is one that was forgotten, but for the disks,
# the percentages and the words that are the same.
same=$(LC_ALL=C comm -12 "$texts/C" "$texts/it_IT.UTF-8" | grep -v -E '^(/dev/.*|[0-9]+%|Password)$' || true)
[ -z "$same" ] || { echo "not translated:"; echo "$same"; exit 1; }
[ "$(wc -l < "$texts/C")" -ge 25 ] || { echo "too few texts were seen: $(wc -l < "$texts/C")"; exit 1; }
echo "texts: $(wc -l < "$texts/C") in English, $(wc -l < "$texts/it_IT.UTF-8") in Italian, none forgotten"
"$test" steps "$script"
