#!/bin/sh
# distro-bluetooth against a bluetoothctl that is a fake: it has four devices
# and writes down what it is asked. Run by the "look" stage of the Dockerfile.
#   test-bluetooth.sh PROGRAM    the filled template
set -eu
program=$1
work=$(mktemp -d)
trap 'rm -rf "${work:?}"' EXIT
checks=0
fail() { echo "test-bluetooth: FAILED: $*" >&2; exit 1; }
same() { # same WHAT EXPECTED GOT
    [ "$2" = "$3" ] || fail "$1: expected «$2», got «$3»"
    checks=$((checks + 1))
}
cat > "$work/bluetoothctl" <<'FAKE'
#!/bin/sh
echo "$*" >> "$ASKED"
case "$*" in
    list) [ -n "${NO_CARD:-}" ] || echo "Controller 00:00:00:00:00:00 pc [default]" ;;
    devices) printf '%s\n' "Device AA:AA:AA:AA:AA:01 Head phones 2" "Device AA:AA:AA:AA:AA:02 AA-AA-AA-AA-AA-02" \
        "Device AA:AA:AA:AA:AA:03 Mouse" "Device AA:AA:AA:AA:AA:04 Keyboard" ;;
    "info AA:AA:AA:AA:AA:01") printf '\tPaired: yes\n\tConnected: yes\n' ;;
    "info AA:AA:AA:AA:AA:03") printf '\tPaired: yes\n\tConnected: no\n' ;;
    info*) printf '\tPaired: no\n\tConnected: no\n' ;;
    *pair*) exit "${PAIR:-0}" ;;
esac
FAKE
printf '#!/bin/sh\n' > "$work/sleep"
chmod 755 "$work/bluetoothctl" "$work/sleep"
export ASKED="$work/asked" PATH="$work:$PATH"
# does ANSWERS: what is asked of bluetoothctl, but for the questions
does() { : > "$ASKED"; printf "$1" | sh "$program" --here > "$work/said"; grep -vE '^(list|devices|info .*)$' "$ASKED" | tr '\n' ';'; }
start="power on;--timeout 8 scan on;"

same "nothing but a look" "$start" "$(does 'q\n')"
same "three devices, not the one with no name" 3 "$(grep -cE '^ +[0-9]+  ' "$work/said")"
grep -q '^   1  Head phones 2  (' "$work/said" || fail "the first is not the headphones, connected: $(cat "$work/said")"
grep -q '^   3  Keyboard$' "$work/said" || fail "the third is not the keyboard, new"
checks=$((checks + 2))
same "a connected one is disconnected" "${start}disconnect AA:AA:AA:AA:AA:01;" "$(does '1\nq\n')"
same "a known one is connected" "${start}connect AA:AA:AA:AA:AA:03;" "$(does '2\nq\n')"
new="${start}--agent KeyboardDisplay pair AA:AA:AA:AA:AA:04;"
same "a new one is paired, trusted, connected" "${new}trust AA:AA:AA:AA:AA:04;connect AA:AA:AA:AA:AA:04;" "$(does '3\nq\n')"
same "a pairing that fails goes no further" "$new" "$(PAIR=1 does '3\nq\n')"
same "one is forgotten" "${start}remove AA:AA:AA:AA:AA:03;" "$(does 'd2\nq\n')"
same "with a space too" "${start}remove AA:AA:AA:AA:AA:03;" "$(does 'd 2\nq\n')"
same "answers that are nobody" "$start" "$(does '4\n0\nx\n1x\nd\n-1\nq\n')"
same "Enter looks again" "$start--timeout 8 scan on;" "$(does '\nq\n')"
same "the end of the input closes" "$start" "$(does '')"
export NO_CARD=1
if does '1\n' > "$work/none"; then :; fi
same "with no Bluetooth nothing is asked" "" "$(cat "$work/none")"
echo "test-bluetooth: $checks checks, all as expected"
