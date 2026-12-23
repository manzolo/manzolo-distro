#!/bin/sh
# The two generators of the look (apply-look.sh, gtk-theme.py) against
# inputs whose answer is known, then against inputs wrong on purpose: each
# of those has to stop the generator, and the generator has to say why.
# Run by the first stage of the Dockerfile: no image is made with a
# generator that fills a file badly, or that lets a bad file through.
set -eu
here=$(cd "$(dirname "$0")" && pwd)
work=$(mktemp -d)
trap 'rm -rf "${work:?}"' EXIT
checks=0
fail() { echo "test-look: FAILED: $*" >&2; exit 1; }
same() { # same WHAT EXPECTED GOT
    [ "$2" = "$3" ] || fail "$1: expected «$2», got «$3»"
    checks=$((checks + 1))
}
# refuses WHAT WORD COMMAND...: the command fails, writes nothing on its
# output (half a theme is worse than none) and names WORD in what it says.
refuses() {
    what=$1 word=$2
    shift 2
    if "$@" > "$work/refused.out" 2> "$work/refused.err"; then
        fail "$what: accepted, it had to be refused"
    fi
    grep -q -- "$word" "$work/refused.err" \
        || fail "$what: refused without saying «$word»: $(cat "$work/refused.err")"
    [ ! -s "$work/refused.out" ] || fail "$what: refused, but something was written all the same"
    checks=$((checks + 1))
}

# --- apply-look.sh, with a look of its own: the test does not change when
# the colours of the distro do.
brand="$work/brand" overlay="$work/overlay" root="$work/root"
mkdir -p "$brand/words" "$overlay/etc/skel" "$overlay/usr/bin" "$root"
cp "$here/apply-look.sh" "$brand/"
printf '%s\n' 'LOOK_BG="#102030"' 'LOOK_FONT="Some Font"' 'LOOK_RADIUS="8"' > "$brand/look.conf"
echo 'LOOK_SAY_FILES="Files"' > "$brand/words/en.conf"
echo 'LOOK_SAY_FILES="File"' > "$brand/words/it.conf"
printf '%s\n' 'bg=@BG@ hex=@BG_HEX@ unit=(@BG_UNIT@)' 'font=@FONT@ r=@RADIUS@ say=@SAY_FILES@' \
    'sink=@@DEFAULT_AUDIO_SINK@@ mail=a@b.c' > "$overlay/etc/skel/style.in"
printf '%s\n' '#!/bin/sh' 'echo @SAY_FILES@' > "$overlay/usr/bin/tool.in"
chmod 755 "$overlay/usr/bin/tool.in"
echo 'not a template: @BG@' > "$overlay/etc/skel/plain"
fill() { # fill LANGUAGE: a fresh root, as build-rootfs.sh makes it, then the generator
    rm -rf "${root:?}" && mkdir -p "$root" && cp -a "$overlay/." "$root/"
    DISTRO_LANG=$1 "$brand/apply-look.sh" "$root" "$overlay"
}

fill it_IT.UTF-8 > "$work/said"
same "what it says" "apply-look: 2 files filled in (it)" "$(cat "$work/said")"
same "a filled file" \
    "$(printf '%s\n' 'bg=#102030 hex=102030 unit=(0.063, 0.125, 0.188)' 'font=Some Font r=8 say=File' 'sink=@DEFAULT_AUDIO_SINK@ mail=a@b.c')" \
    "$(cat "$root/etc/skel/style")"
same "the template is not left in the root" "gone" "$([ -e "$root/etc/skel/style.in" ] && echo there || echo gone)"
same "the template is still in the sources" "there" "$([ -e "$overlay/etc/skel/style.in" ] && echo there || echo gone)"
same "a file that is not a template" "not a template: @BG@" "$(cat "$root/etc/skel/plain")"
same "a filled program still runs" "File" "$("$root/usr/bin/tool")"
fill de_DE.UTF-8 > /dev/null
same "a language without words falls back to English" "Files" "$("$root/usr/bin/tool")"
fill C.UTF-8 > /dev/null
same "no language at all is English" "Files" "$("$root/usr/bin/tool")"

echo 'colour: @NOBODY_SAID@' > "$overlay/etc/skel/broken.in"
refuses "a template with a word nobody defined" "NOBODY_SAID" fill it_IT.UTF-8
rm "$overlay/etc/skel/broken.in"

# A second overlay, as a profile has: each fills its own templates, and what
# the profile says wins, whether it is a template or a plain file.
profile="$work/profile"
mkdir -p "$profile/etc/skel"
echo 'the shared one' > "$overlay/etc/skel/both.in"
echo 'the shared one, @BG@' > "$overlay/etc/skel/plain-wins.in"
echo 'the one of the profile, @RADIUS@' > "$profile/etc/skel/both.in"
echo 'the one of the profile, plain' > "$profile/etc/skel/plain-wins"
echo 'only here, @RADIUS@' > "$profile/etc/skel/own.in"
echo 'protected: @@BG@@, next to one that is not: @BG@' > "$profile/etc/skel/at.in"
echo 'r=@RADIUS@' > "$profile/etc/skel/My file [1].in"
fill_both() { # the second overlay with a slash at the end, as a person may write it
    rm -rf "${root:?}" && mkdir -p "$root" && cp -a "$overlay/." "$root/" && cp -a "$profile/." "$root/"
    DISTRO_LANG=C.UTF-8 "$brand/apply-look.sh" "$root" "$overlay" "$profile/"
}
same "two overlays" "apply-look: 7 files filled in (en)" "$(fill_both)"
same "the first of two overlays" "bg=#102030" "$(sed -n '1s/ .*//p' "$root/etc/skel/style")"
same "the second of two overlays" "only here, 8" "$(cat "$root/etc/skel/own")"
same "the template of the profile wins" "the one of the profile, 8" "$(cat "$root/etc/skel/both")"
same "the plain file of the profile wins" "the one of the profile, plain" "$(cat "$root/etc/skel/plain-wins")"
same "a word between doubled at signs" "protected: @BG@, next to one that is not: #102030" "$(cat "$root/etc/skel/at")"
same "a name with a space and brackets" "r=8" "$(cat "$root/etc/skel/My file [1]")"
same "no template is left in the root" "" "$(find "$root" -name '*.in')"

cp "$brand/look.conf" "$work/look.conf"
for bad in 'A|B' 'A&B' 'A\\B'; do
    cp "$work/look.conf" "$brand/look.conf"
    printf '%s\n' "LOOK_FONT=\"$bad\"" >> "$brand/look.conf"
    refuses "a value sed would take as its own ($bad)" "LOOK_FONT" fill it_IT.UTF-8
done
cp "$work/look.conf" "$brand/look.conf"
refuses "no arguments" "usage" "$brand/apply-look.sh"

# The two colours made from the others, a fifth of the accent over each
# background. By hand, red: (255 + 4 * 16) / 5 = 63.8, 40 in hexadecimal.
echo '@SELECTED@ @SELECTED_HEX@ @LIGHT_SELECTED@' > "$overlay/etc/skel/selected.in"
printf '%s\n' 'LOOK_ACCENT="#ff8000"' 'LOOK_LIGHT_BG="#ffffff"' >> "$brand/look.conf"
fill C.UTF-8 > /dev/null
same "a fifth of the accent over each background" "#403326 403326 #ffe6cc" "$(cat "$root/etc/skel/selected")"
cp "$work/look.conf" "$brand/look.conf"
refuses "the same without an accent" "SELECTED" fill C.UTF-8
echo 'LOOK_ACCENT="orange"; LOOK_BG="#101010"' >> "$brand/look.conf"
refuses "an accent that is a word" "not orange over #101010" fill C.UTF-8
cp "$work/look.conf" "$brand/look.conf"
echo 'LOOK_GREY="#12345"' >> "$brand/look.conf"
refuses "a colour with a digit less" "LOOK_GREY" fill C.UTF-8
cp "$work/look.conf" "$brand/look.conf"
echo 'LOOK_GREY="#1234567"' >> "$brand/look.conf"
refuses "a colour with a digit more" "LOOK_GREY" fill C.UTF-8
cp "$work/look.conf" "$brand/look.conf"

# --- gtk-theme.py: a CSS of five lines, made like GTK's.
theme() { python3 "$here/gtk-theme.py" "$@"; }
css='@define-color theme_selected_bg_color #15539e;
a { color: #15539e; border-color: rgba(21, 83, 158, 0.5); }
b { color: #353535; background: #cc0000; }
c { background-image: url("assets/check-symbolic.svg"); }'
same "the blue becomes the accent, the rest stays" \
'@define-color theme_selected_bg_color #cf5a0c;
a { color: #cf5a0c; border-color: rgba(207, 90, 12, 0.5); }
b { color: #353535; background: #cc0000; }
c { background-image: url("resource:///org/gtk/libgtk/theme/Adwaita/assets/check-symbolic.svg"); }' \
    "$(echo "$css" | theme '#cf5a0c' | sed '1,2d')"
same "it says how many colours it changed" "3 colours changed" \
    "$(echo "$css" | theme '#cf5a0c' | sed -n '2s/.*: \([0-9]* colours changed\).*/\1/p')"
# Two shades of the same blue. The saturation is scaled as that of the base is
# (0.867 to 0.942). The value of the paler one (#a4c4ea, 0.918) keeps its place
# between the base and full light (0.620..1 becomes 0.812..1), that of the
# darker one (#0f3b71, 0.443) goes down with the base. By hand: #f5c5a5, #944009.
same "a paler shade and a darker one follow their colour" "#f5c5a5 #944009" \
    "$(echo "$css d { color: #a4c4ea; background: #0f3b71; }" | theme '#cf5a0c' | sed -n 's/.*d { color: \(#[0-9a-f]*\); background: \(#[0-9a-f]*\); }/\1 \2/p')"

# The neighbours: a grey with a touch of blue (#d2d6db: the hue of the base,
# saturation 0.04) and a teal 33 degrees away are not of the family.
same "a bluish grey and a teal stay" "#d2d6db #159e9e" \
    "$(echo "$css d { color: #d2d6db; background: #159e9e; }" | theme '#cf5a0c' | sed -n 's/.*d { color: \(#[0-9a-f]*\); background: \(#[0-9a-f]*\); }/\1 \2/p')"
# A blue is an accent like the others, also when it is the one GTK has.
same "a blue accent" "#1a73e8" "$(echo "$css" | theme '#1a73e8' | sed -n 's/^a { color: \(#[0-9a-f]*\);.*/\1/p')"
same "the accent equal to the blue of GTK" "#15539e" "$(echo "$css" | theme '#15539e' | sed -n 's/^a { color: \(#[0-9a-f]*\);.*/\1/p')"
same "no mark of the painter is left" "0" "$(echo "$css" | theme '#1a73e8' | tr -cd '\002' | wc -c)"

refuses "a CSS that is not GTK's theme" "theme_selected_bg_color" sh -c 'echo "a { color: #353535; }" | python3 "$0" "#cf5a0c"' "$here/gtk-theme.py"
refuses "an accent that is not a colour" "usage" sh -c 'echo "$1" | python3 "$0" orange' "$here/gtk-theme.py" "$css"
refuses "an accent on which white cannot be read" "too pale" sh -c 'echo "$1" | python3 "$0" "#f8be38"' "$here/gtk-theme.py" "$css"
refuses "a blue left, when the accent is a blue too" "blues left" sh -c 'echo "$1 e { color: #48c; }" | python3 "$0" "#1a73e8"' "$here/gtk-theme.py" "$css"
refuses "a blue written in a way the script does not change" "blues left" sh -c 'echo "$1 e { color: #48c; }" | python3 "$0" "#cf5a0c"' "$here/gtk-theme.py" "$css"
refuses "a picture in a folder the theme has not" "pictures" sh -c 'echo "$1 e { background-image: url(\"other/x.png\"); }" | python3 "$0" "#cf5a0c"' "$here/gtk-theme.py" "$css"

echo "test-look: $checks checks, all as expected"
