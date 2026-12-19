# Manzolo Distro

A very small Debian-based system that boots fast and carries nothing it does
not need, and the notes on how it is made, so that you can make your own.

This is a personal project and a work in progress. Today it produces a disk
image for virtual machines; ISO and real hardware come later.

**Want to build your own?** Read [docs/HOWTO.md](docs/HOWTO.md): it explains
every piece and what to change.

## Where it stands (0.1.0, 2026-12-19)

- Debian 13 (trixie) base, 15 packages asked for, 192 MB on disk.
- Boots in QEMU/KVM to a root console in about **2.1 s** (kernel 1.5 s +
  userspace 0.65 s), measured by `systemd-analyze` inside the guest. Firmware
  time is not included.
- Wired network with DHCP and DNS (systemd-networkd, systemd-resolved).
- One profile, `shell`. A minimal desktop profile is the next one.
- Root logs in automatically on the console. There is no password and no SSH:
  fine for a local test VM, to be changed before any real use.

## Use

    make build       # out/shell/: disk.img, vmlinuz, initrd.img
    make run         # boot on this terminal; leave with "poweroff" or Ctrl-A X
    make boot-time   # boot headless, print the time, fail if over budget

Add `PROFILE=<name>` to any of them to pick another profile.

Needs Docker, QEMU and access to `/dev/kvm` (Linux host). Nothing is
installed on the host and nothing runs as root.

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

## Roadmap

1. Diet: the initrd (17 MB, most of the kernel time), then services one at a
   time, measuring after each cut.
2. A `desktop` profile: a minimal graphical session.
3. Build options in `distro.conf`: keyboard, language, time zone, a user.
4. A libvirt VM.
5. Bootable ISO (BIOS and UEFI), then real hardware with the generic kernel.

## License

MIT, see [LICENSE](LICENSE). It covers the files in this repository; the
packages installed in the image keep their own licenses.
