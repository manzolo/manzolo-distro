#!/bin/sh
# Fills in the templates of the look.
#
#   apply-look.sh ROOT OVERLAY...
#
# For every file NAME.in under an OVERLAY (the trees that were copied into
# ROOT), ROOT/NAME is written with each @WORD@ replaced by its value, and
# the copy of the template is taken away. The overlays are given in the
# order they were copied: what a later one has, template or plain file, wins
# over an earlier one. The words are the settings of look.conf and of
# words/<language>.conf, next to this script, without the LOOK_ prefix; the
# language is that of DISTRO_LANG, English when there is no file for it. A
# caller adds words of its own by exporting LOOK_NAME. A template that asks
# for a word nobody defined stops everything: a desktop with "@ACCENT@"
# written on it is not a thing to ship. With LOOK_THEME=indigo the accent is
# that of LOOK_INDIGO_ACCENT and its companions. An at sign that has to stay is
# written twice (@@DEFAULT_AUDIO_SINK@@), also around a word that exists.
set -eu

[ $# -ge 2 ] || { echo "usage: apply-look.sh ROOT OVERLAY..." >&2; exit 2; }
here=$(cd "$(dirname "$0")" && pwd)
root=$1
shift

lang=$(echo "${DISTRO_LANG:-en}" | cut -d_ -f1 | cut -d. -f1)
words="$here/words/$lang.conf"
[ -f "$words" ] || words="$here/words/en.conf"
. "$here/look.conf"
. "$words"

if [ "${LOOK_THEME:-orange}" != orange ]; then
    upper=$(echo "$LOOK_THEME" | tr 'a-z' 'A-Z')
    for part in ACCENT ACCENT_FG ACCENT_NAME; do
        eval "value=\${LOOK_${upper}_$part:-}"
        [ -n "$value" ] || { echo "apply-look: no LOOK_${upper}_$part in look.conf, for the theme $LOOK_THEME" >&2; exit 1; }
        eval "LOOK_$part=\$value"
    done
fi

# A colour is # and six digits. With five, or with a name, every program
# would make something of its own of it.
is_colour() { echo "$1" | grep -Eq '^#[0-9a-fA-F]{6}$'; }

# Two colours more, made from the others: @SELECTED@ and @LIGHT_SELECTED@, a
# fifth of the accent over each background. For what is selected where the
# words on it keep the colours they had (a notification, with its links and
# its buttons): on the accent itself they disappear.
over() { # over BACKGROUND: a fifth of the accent, four of it
    is_colour "$LOOK_ACCENT" && is_colour "$1" ||
        { echo "apply-look: a colour is # and six digits, not $LOOK_ACCENT over $1" >&2; exit 1; }
    for at in 1-2 3-4 5-6; do
        above=$(echo "${LOOK_ACCENT#\#}" | cut -c "$at")
        under=$(echo "${1#\#}" | cut -c "$at")
        printf '%02x' "$(( (0x$above + 4 * 0x$under + 2) / 5 ))"
    done
}
[ -z "${LOOK_ACCENT:-}" ] || [ -z "${LOOK_BG:-}" ] || LOOK_SELECTED="#$(over "$LOOK_BG")"
[ -z "${LOOK_ACCENT:-}" ] || [ -z "${LOOK_LIGHT_BG:-}" ] || LOOK_LIGHT_SELECTED="#$(over "$LOOK_LIGHT_BG")"

work=$(mktemp -d)
trap 'rm -rf "${work:?}"' EXIT
# While the words are filled in, a doubled at sign is this byte, which no
# text has.
kept=$(printf '\001')
printf 's|@@|%s|g\n' "$kept" > "$work/script"
for name in $(set | sed -n 's/^\(LOOK_[A-Z0-9_]*\)=.*/\1/p'); do
    eval "value=\$$name"
    word=${name#LOOK_}
    case "$value" in
        *'|'*|*'&'*|*'\'*) echo "apply-look: $name has a character a value cannot have (| & \\)" >&2; exit 1 ;;
    esac
    printf 's|@%s@|%s|g\n' "$word" "$value" >> "$work/script"
    if is_colour "$value"; then
        hex=${value#\#}
        r=$(printf '%d' "0x$(echo "$hex" | cut -c1-2)")
        g=$(printf '%d' "0x$(echo "$hex" | cut -c3-4)")
        b=$(printf '%d' "0x$(echo "$hex" | cut -c5-6)")
        unit=$(awk -v r="$r" -v g="$g" -v b="$b" 'BEGIN { printf "%.3f, %.3f, %.3f", r / 255, g / 255, b / 255 }')
        printf 's|@%s_HEX@|%s|g\n' "$word" "$hex" >> "$work/script"
        printf 's|@%s_UNIT@|%s|g\n' "$word" "$unit" >> "$work/script"
    else
        case "$value" in '#'*) echo "apply-look: $name: a colour is # and six digits, not $value" >&2; exit 1 ;; esac
    fi
done

filled=0
while [ $# -gt 0 ]; do
    overlay=${1%/}
    shift
    [ -d "$overlay" ] || continue
    find "$overlay" ! -type d -name '*.in' | sort > "$work/templates"
    while IFS= read -r template; do
        path=${template#"$overlay"/}
        made="$root/${path%.in}"
        # The copy goes, the source stays (ROOT may be the overlay itself).
        [ "$root/$path" -ef "$template" ] || rm -f "${root:?}/${path:?}"
        overridden=""
        for later in "$@"; do
            if [ -e "${later%/}/${path%.in}" ]; then overridden=yes; fi
        done
        [ -z "$overridden" ] || continue
        mkdir -p "$(dirname "$made")"
        sed -f "$work/script" "$template" > "$made"
        chmod --reference="$template" "$made"
        left=$(grep -o '@[A-Z][A-Z0-9_]*@' "$made" | sort -u | tr '\n' ' ' || true)
        if [ -n "$left" ]; then
            echo "apply-look: ${path%.in} asks for words nobody defined: $left" >&2
            exit 1
        fi
        sed -i "s/$kept/@/g" "$made"
        filled=$((filled + 1))
    done < "$work/templates"
done
echo "apply-look: $filled files filled in ($(basename "$words" .conf))"
