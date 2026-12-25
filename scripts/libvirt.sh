#!/usr/bin/env bash
# The image as a libvirt virtual machine, visible in virt-manager.
#   libvirt.sh create   define and start the VM for PROFILE (replaces ours if present)
#   libvirt.sh remove   stop and undefine it (the files in out/ are kept)
#   libvirt.sh shot     save a screenshot of the running VM in out/<profile>/vm.png
# The VM boots the files in out/<profile>/ in place: after "make build",
# shut it down and start it again to get the new image.
set -euo pipefail
# On Ubuntu and Arch there is the disk file for Ventoy (make vhd), no more.
[[ ${BASE:-debian} == debian ]] || { echo "only with BASE=debian, for now" >&2; exit 1; }

here=$(cd "$(dirname "$0")/.." && pwd)
. "$here/distro.conf"
[[ -f "$here/distro.local.conf" ]] && . "$here/distro.local.conf"
profile=${PROFILE:-shell}
out="$here/out/$profile"
name="$DISTRO_ID-distro-$profile"
needs_3d=no
[[ -e "$here/rootfs/profiles/$profile/NEEDS_3D" ]] && needs_3d=yes
# A VM with 3D runs in the user's own libvirt session: there QEMU runs as
# you and can reach the graphics card. The system connection often cannot
# ("eglInitialize failed"), notably with the NVIDIA driver.
default_uri=qemu:///system
[[ $needs_3d == yes ]] && default_uri=qemu:///session
uri=${LIBVIRT_URI:-$default_uri}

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
        memory=1024
        [[ -f "$here/rootfs/profiles/$profile/MEMORY_MB" ]] && memory=$(cat "$here/rootfs/profiles/$profile/MEMORY_MB")
        network=network=default,model=virtio
        [[ $uri == qemu:///session ]] && network=user,model=virtio
        display=(--graphics none)
        if [[ -e "$here/rootfs/profiles/$profile/GRAPHICAL" ]]; then
            display=(--graphics spice --video virtio)
            if [[ $needs_3d == yes ]]; then
                # Two displays, in this order: spice is what the viewer opens,
                # egl-headless is where the 3D is computed (the way that works
                # with the NVIDIA driver too). With egl-headless first, the
                # viewer refuses to connect.
                display=(--graphics spice --graphics egl-headless --video virtio,accel3d=yes)
            fi
        fi
        splash=quiet
        [[ -e "$here/rootfs/profiles/$profile/GRAPHICAL" ]] && splash="quiet splash plymouth.ignore-serial-consoles"
        virt-install --connect "$uri" --name "$name" \
            --memory "$memory" --vcpus 2 --osinfo debian13 \
            --import --disk "path=$out/disk.img,format=raw,bus=virtio" \
            --boot "kernel=$out/vmlinuz,initrd=$out/initrd.img,kernel_args=root=LABEL=distro-root rw console=ttyS0 $splash" \
            --network "$network" \
            "${display[@]}" --noautoconsole
        echo "created: $name ($uri)"
        echo "console: virsh -c $uri console $name"
        echo "window:  virt-viewer -c $uri $name      (or virt-manager)"
        if [[ $uri == qemu:///session ]]; then
            echo "virt-manager lists only the system connection until you add this one:"
            echo "         virt-manager --connect $uri --show-domain-console $name"
        fi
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
