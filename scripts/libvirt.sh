#!/usr/bin/env bash
# The image as a libvirt virtual machine, visible in virt-manager.
#   libvirt.sh create   define and start the VM for PROFILE (replaces ours if present)
#   libvirt.sh remove   stop and undefine it (the files in out/ are kept)
#   libvirt.sh shot     save a screenshot of the running VM in out/<profile>/vm.png
# The VM boots the files in out/<profile>/ in place: after "make build",
# shut it down and start it again to get the new image.
set -euo pipefail

here=$(cd "$(dirname "$0")/.." && pwd)
. "$here/distro.conf"
profile=${PROFILE:-shell}
out="$here/out/$profile"
name="$DISTRO_ID-distro-$profile"
uri=${LIBVIRT_URI:-qemu:///system}

v() { virsh -c "$uri" "$@"; }

remove() {
    if v dominfo "$name" >/dev/null 2>&1; then
        v destroy "$name" >/dev/null 2>&1 || true
        v undefine "$name" >/dev/null
        echo "removed: $name"
    fi
}

case "${1:-}" in
    create)
        for f in disk.img vmlinuz initrd.img; do
            [[ -f "$out/$f" ]] || { echo "missing out/$profile/$f: run 'make build' first" >&2; exit 1; }
        done
        remove
        display=(--graphics none)
        if [[ -e "$here/rootfs/profiles/$profile/GRAPHICAL" ]]; then
            display=(--graphics spice --video virtio)
        fi
        virt-install --connect "$uri" --name "$name" \
            --memory 1024 --vcpus 2 --osinfo debian13 \
            --import --disk "path=$out/disk.img,format=raw,bus=virtio" \
            --boot "kernel=$out/vmlinuz,initrd=$out/initrd.img,kernel_args=root=LABEL=distro-root rw console=ttyS0 quiet" \
            --network network=default,model=virtio \
            "${display[@]}" --noautoconsole
        echo "created: $name ($uri)"
        echo "console: virsh -c $uri console $name      window: virt-manager"
        ;;
    remove)
        remove
        ;;
    shot)
        v screenshot "$name" "$out/vm.png" >/dev/null
        echo "saved out/$profile/vm.png"
        ;;
    *)
        echo "usage: $0 create|remove|shot" >&2
        exit 2
        ;;
esac
