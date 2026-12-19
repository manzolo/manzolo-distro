# Manzolo Distro

A very small Debian-based system that boots fast and carries nothing it does
not need, and the notes on how it is made, so that you can make your own.

This is a personal project and a work in progress. Today it produces a disk
image for virtual machines; ISO and real hardware come later.

**Want to build your own?** Read [docs/HOWTO.md](docs/HOWTO.md): it explains
every piece and what to change.

## Where it stands (0.2.0, 2026-12-19)

Debian 13 (trixie) base, two profiles to choose from at build time:

| Profile | What you get | On disk | Ready after |
|---|---|---|---|
| `shell` | a root console | 200 MB | about 2.1 s |
| `desktop` | labwc (Wayland) with one terminal, as a normal user | 574 MB | about 3.3 s |

![The desktop profile](docs/desktop.png)

- Times are measured inside the guest in QEMU/KVM, from the start of the
  kernel. Firmware time is not included.
- Wired network with DHCP and DNS (systemd-networkd, systemd-resolved).
- Logins are automatic and there is no password and no SSH: fine for a local
  test VM, to be changed before any real use.

## Use

    make build           # out/shell/: disk.img, vmlinuz, initrd.img
    make run             # boot it here; leave with "poweroff" or Ctrl-A X
    make boot-time       # boot headless, print the time, fail if over budget
    make vm              # the same image as a libvirt VM (virt-manager)
    make vm-rm           # remove that VM

Add `PROFILE=desktop` to any of them for the desktop. `make screenshot
PROFILE=desktop` saves a picture of the screen without opening a window.

Needs Docker, QEMU and access to `/dev/kvm` (Linux host); libvirt only for
`make vm`. Nothing is installed on the host and the build does not run as
root.

## Layout

    distro.conf                  name, id and hostname of the distro
    VERSION
    rootfs/Dockerfile            builds base + one profile
    rootfs/base/packages.list    the packages every profile gets
    rootfs/base/overlay/         our files, copied over the root filesystem
    rootfs/profiles/<name>/      packages.list, BOOT_BUDGET_MS, and optionally
                                 overlay/ and setup.sh
    scripts/build.sh             docker build, export, pack
    scripts/pack.sh              runs in the container: tar stream -> disk.img
    scripts/qemu.sh              boots the image (direct kernel boot)
    scripts/boot-time.sh         measures the boot and checks the budget
    scripts/libvirt.sh           the image as a libvirt VM

## Roadmap

1. Build options in `distro.conf`: keyboard, language, time zone, a user
   with a password.
2. Diet: the initrd (17 MB for shell, 35 MB for desktop), then services one
   at a time, measuring after each cut.
3. Bootable ISO (BIOS and UEFI) with the profile in the boot menu, then real
   hardware.

## License

MIT, see [LICENSE](LICENSE). It covers the files in this repository; the
packages installed in the image keep their own licenses.
