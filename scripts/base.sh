# Read by the other scripts: which system is underneath (BASE) and which
# profile. Debian is the default and has every profile; Ubuntu and Arch have
# the "dms" one, as a disk file for Ventoy (make vhd).
profile=${PROFILE:-shell}
base=${BASE:-debian}
[[ -d "$here/rootfs/profiles/$profile" ]] || { echo "unknown profile: $profile (see rootfs/profiles/)" >&2; exit 1; }
flavour=$profile
if [[ $base != debian ]]; then
    [[ -d "$here/rootfs/bases/$base" ]] || { echo "unknown base: $base (debian, or one of rootfs/bases/)" >&2; exit 1; }
    [[ $profile == dms ]] || { echo "on $base there is only the dms profile" >&2; exit 1; }
    flavour=$base-$profile
fi
out="$here/out/$flavour"
