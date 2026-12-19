#!/usr/bin/env bash
# Boot the image headless, read the boot time the guest prints, compare it
# with the budget. Exit 0 within budget, 1 over budget, 2 if no measure.
# For a profile with a session (desktop) the budget applies to the moment
# the session is ready, not to the end of systemd's startup.
#   boot-time.sh [BUDGET_MS]
#   boot-time.sh --parse "Startup finished in ... = 1.234s"   (prints ms)
set -euo pipefail

here=$(cd "$(dirname "$0")/.." && pwd)

# "1.234s", "850ms", "1min 2.345s" -> milliseconds
to_ms() {
    awk -v s="$1" 'BEGIN {
        n = split(s, part, " "); total = 0
        for (i = 1; i <= n; i++) {
            p = part[i]
            if (p ~ /^[0-9.]+min$/)     { sub(/min$/, "", p); total += p * 60000 }
            else if (p ~ /^[0-9.]+ms$/) { sub(/ms$/, "", p);  total += p }
            else if (p ~ /^[0-9.]+s$/)  { sub(/s$/, "", p);   total += p * 1000 }
            else { exit 1 }
        }
        printf "%d\n", total + 0.5
    }'
}

total_of() {
    local line=$1
    [[ "$line" == *" = "* ]] || return 1
    to_ms "${line##* = }"
}

if [[ "${1:-}" == "--parse" ]]; then
    total_of "$2"
    exit
fi

profile=${PROFILE:-shell}
budget=${1:-$(cat "$here/rootfs/profiles/$profile/BOOT_BUDGET_MS")}
log="$here/out/$profile/boot.log"

"$here/scripts/qemu.sh" report || true

line=$(grep -a -m1 'DISTRO-BOOT: ' "$log" 2>/dev/null | tr -d '\r' || true)
if [[ -z "$line" ]] || ! ms=$(total_of "$line"); then
    echo "no boot time measured (see $log)" >&2
    exit 2
fi

echo "${line#*DISTRO-BOOT: }"
ready=$(grep -a -m1 'DISTRO-READY: ' "$log" | tr -d '\r' | sed 's/.*DISTRO-READY: //' || true)
if [[ -n "$ready" ]]; then
    # The session reports when it became usable: that is what the budget is for.
    if ! ms=$(to_ms "${ready}s"); then
        echo "session never became ready (DISTRO-READY: $ready)" >&2
        exit 2
    fi
    echo "session ready ${ready} s after the kernel started"
fi
grep -a 'DISTRO-BLAME: ' "$log" | tr -d '\r' | sed 's/.*DISTRO-BLAME: /  /'
echo
if (( ms <= budget )); then
    echo "OK: ${ms} ms, budget ${budget} ms"
else
    echo "OVER BUDGET: ${ms} ms, budget ${budget} ms"
    exit 1
fi
