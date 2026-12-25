#!/bin/sh
# distro-first-run-apply on a real system: this container of the build, which
# is thrown away. Run by root, with the two programs in ./sbin.
#   test-apply.sh
set -eu
cd "$(dirname "$0")"
[ "$(id -u)" = 0 ] || { echo "test-apply.sh: for root, in a container" >&2; exit 2; }
[ ! -e /etc/distro/first-run ] && ! id -u first >/dev/null 2>&1 || { echo "test-apply.sh: not on a system in use" >&2; exit 2; }
PATH=$PWD/sbin:$PATH
export DISTRO_FIRST_RUN_HOSTS=/tmp/first-run-hosts
echo "127.0.0.1 localhost" > "$DISTRO_FIRST_RUN_HOSTS"
failures=0
ok() { echo "ok    $1"; }
bad() { echo "FAIL  $1"; failures=$((failures + 1)); }
check() { if eval "$2"; then ok "$1"; else bad "$1"; fi; }

# A system as the build leaves it.
useradd --create-home --uid 1000 first
passwd -d first > /dev/null
mkdir -p /etc/distro /etc/sudoers.d /etc/greetd /home/first/.config/niri /etc/skel/.config/niri \
    /etc/systemd/system/serial-getty@ttyS0.service.d /usr/share/X11/xkb/rules /usr/share/zoneinfo/Europe /usr/share/zoneinfo/America
printf '%s\n' '! layout' '  us              English (US)' '  it              Italian' '  de              German' \
    '! variant' '  intl            us: English (intl)' > /usr/share/X11/xkb/rules/base.lst
for zone in Europe/Rome America/New_York; do [ -e "/usr/share/zoneinfo/$zone" ] || echo TZif > "/usr/share/zoneinfo/$zone"; done
before() {
    : > /etc/distro/first-run
    echo 'first ALL=(ALL) NOPASSWD: ALL' > /etc/sudoers.d/distro-user
    echo 'first ALL=(root) NOPASSWD: /usr/local/sbin/distro-first-run-apply' > /etc/sudoers.d/distro-first-run
    printf '%s\n' 'XKBMODEL=pc105' 'XKBLAYOUT=it' 'XKBVARIANT="nodeadkeys"' > /etc/default/keyboard
    echo 'export XKB_DEFAULT_LAYOUT=it' > /etc/profile.d/keyboard.sh
    for file in /home/first/.config/niri/config.kdl /etc/skel/.config/niri/config.kdl; do
        printf '%s\n' 'input {' '    keyboard {' '        xkb {' '            layout "it"' '        }' '    }' '}' \
            'layout {' '    gaps 8' '}' > "$file"
    done
    chown -R first:first /home/first
    ln -sf /usr/share/zoneinfo/Europe/Rome /etc/localtime
    echo old-name > /etc/hostname
    printf '%s\n' "127.0.0.1 localhost" "127.0.1.1 old-name" > "$DISTRO_FIRST_RUN_HOSTS"
    printf '%s\n' '[default_session]' 'command = "greeter"' '' '# Automatic login, once per boot.' \
        '[initial_session]' 'command = "session"' 'user = "first"' > /etc/greetd/config.toml
    echo x > /etc/systemd/system/serial-getty@ttyS0.service.d/autologin.conf
    passwd -d first > /dev/null
}
state() { cat /etc/default/keyboard /etc/hostname /etc/greetd/config.toml /home/first/.config/niri/config.kdl; readlink /etc/localtime; ls /etc/sudoers.d /etc/distro; grep '^first:' /etc/shadow; }
hash_of() { awk -F: '$1 == "first" { print $2 }' /etc/shadow; }
# The password of the account, checked as a login would: its hash made again.
opens() { python3 - "$1" "$(hash_of)" <<'PY'
import sys
try:
    import crypt
except ImportError:
    import ctypes, ctypes.util
    lib = ctypes.CDLL(ctypes.util.find_library("crypt"))
    lib.crypt.restype = ctypes.c_char_p
    class crypt:
        crypt = staticmethod(lambda word, salt: (lib.crypt(word.encode(), salt.encode()) or b"").decode())
sys.exit(0 if sys.argv[2] and crypt.crypt(sys.argv[1], sys.argv[2]) == sys.argv[2] else 1)
PY
}
answers() { printf 'keyboard=%s\ntimezone=%s\nhostname=%s\nautologin=%s\npassword=%s\n' "$@"; }

# 1. Answers that are wrong change nothing at all.
before
was=$(state)
refused() { # refused WHAT ANSWERS...
    what=$1; shift
    if answers "$@" | distro-first-run-apply > /dev/null 2>&1; then bad "$what: accepted"
    elif [ "$(state)" != "$was" ]; then bad "$what: refused, but something changed"
    else ok "$what"; fi
}
refused "a keyboard xkb does not have is refused" xx Europe/Rome pc no secret
refused "a variant is not a layout" intl Europe/Rome pc no secret
refused "a keyboard with a command in it" 'it;id' Europe/Rome pc no secret
refused "a time zone that is not there" de Europe/Nowhere pc no secret
refused "a path in the place of a time zone" de ../../etc/passwd pc no secret
refused "a name of the PC with a space" de Europe/Rome 'my pc' no secret
refused "a name of the PC with a sed command in it" de Europe/Rome 'a/e' no secret
refused "autologin that is neither yes nor no" de Europe/Rome pc maybe secret
refused "an empty password" de Europe/Rome pc no ''
if printf 'keyboard=de\nrm=-rf\n' | distro-first-run-apply > /dev/null 2>&1; then bad "a line nobody asked for: accepted"; else ok "a line nobody asked for is refused"; fi

# 2. Good answers, asking for the password at the start.
secret='pass word=è$'"'"'"\'
out=$(answers de America/New_York new-name no "$secret" | distro-first-run-apply 2>&1) || true
check "good answers are applied" '[ "$out" = FIRST-RUN-DONE ]'
check "the password is the one given, to the letter" 'opens "$secret"'
check "and no other" '! opens "pass" && ! opens ""'
check "the keyboard of the login window and of the console" 'grep -qx "XKBLAYOUT=de" /etc/default/keyboard && grep -qx "XKBVARIANT=\"\"" /etc/default/keyboard'
check "of the programs started from a login" 'grep -qx "export XKB_DEFAULT_LAYOUT=de" /etc/profile.d/keyboard.sh'
check "of the desktop of this person, who still owns the file" 'grep -q "^            layout \"de\"$" /home/first/.config/niri/config.kdl && [ "$(stat -c %U /home/first/.config/niri/config.kdl)" = first ]'
check "and of the people to come" 'grep -q "layout \"de\"" /etc/skel/.config/niri/config.kdl'
check "the layout of the windows is not a keyboard" 'grep -qx "layout {" /home/first/.config/niri/config.kdl'
check "the time zone" '[ "$(readlink /etc/localtime)" = /usr/share/zoneinfo/America/New_York ] && [ "$(cat /etc/timezone)" = America/New_York ]'
check "the name of the PC, and who it is on the network" '[ "$(cat /etc/hostname)" = new-name ] && [ "$(cat "$DISTRO_FIRST_RUN_HOSTS")" = "127.0.0.1 localhost
127.0.1.1 new-name" ]'
check "sudo asks from now on" '[ ! -e /etc/sudoers.d/distro-user ] && [ ! -e /etc/sudoers.d/distro-first-run ]'
check "the PC asks for the password when it starts" '! grep -q initial_session /etc/greetd/config.toml && [ ! -e /etc/systemd/system/serial-getty@ttyS0.service.d/autologin.conf ] && grep -q default_session /etc/greetd/config.toml'
check "the questions are not asked again" '[ ! -e /etc/distro/first-run ]'

# 3. A second time it does nothing: the password stays.
if answers us Europe/Rome other yes other | distro-first-run-apply > /dev/null 2>&1; then bad "a second run: accepted"; else ok "a second run is refused"; fi
check "and changes nothing" 'opens "$secret" && [ "$(cat /etc/hostname)" = new-name ]'

# 4. Keeping the automatic login.
before
answers it Europe/Rome kept yes simple | distro-first-run-apply > /dev/null
check "the automatic login can be kept" 'grep -q initial_session /etc/greetd/config.toml && [ -e /etc/systemd/system/serial-getty@ttyS0.service.d/autologin.conf ]'
check "sudo asks all the same" '[ ! -e /etc/sudoers.d/distro-user ] && opens simple'

echo "apply: $failures failed"
[ "$failures" = 0 ]
