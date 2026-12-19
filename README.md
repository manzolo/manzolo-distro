# Manzolo Distro

A very small Debian-based system that boots fast and carries nothing it does
not need. Work in progress: today it is a disk image for virtual machines.

## Where it stands (0.1.0, 2026-12-19)

- Debian 13 (trixie) base, 15 packages asked for, 192 MB on disk.
- Boots in QEMU/KVM to a root console in about **2.1 s** (kernel 1.45 s +
  userspace 0.65 s), measured by `systemd-analyze` inside the guest. Firmware
  time is not included.
- Wired network with DHCP and DNS (systemd-networkd, systemd-resolved).
- Root logs in automatically on the console. There is no password and no SSH:
  fine for a local test VM, to be changed before any real use.

## Use

    make build       # out/manzolo.img, out/vmlinuz, out/initrd.img
    make run         # boot on this terminal; leave with "poweroff" or Ctrl-A X
    make boot-time   # boot headless, print the time, fail if over budget

Needs Docker, QEMU and access to `/dev/kvm`. Nothing is installed on the host
and nothing runs as root.

## How it is built

- `rootfs/packages.list` is the distro: one package per line.
- `rootfs/overlay/` holds our own files, copied over the root filesystem.
- `rootfs/Dockerfile` installs the list on `debian:trixie-slim`. Docker is only
  the builder: `scripts/build.sh` exports the container and `scripts/pack.sh`
  turns it into an ext4 disk image and pulls out kernel and initrd.
- `scripts/qemu.sh` boots the image with direct kernel boot (no bootloader).

## The boot budget

`BOOT_BUDGET_MS` is the limit for kernel + userspace. With
`manzolo.bootreport` on the kernel command line the guest prints its own
timings on the console and powers off; `scripts/boot-time.sh` reads them and
exits 1 when the total is over the budget. Lower the number every time the
boot gets faster, so that a regression fails.

Checked on 2026-12-19: a service sleeping 3 s added on purpose gave 5148 ms
and a failure; removed, 2146 ms and a pass.

## Next

1. Diet: the initrd (17 MB, most of the kernel time), then services one at a
   time, measuring after each cut.
2. A libvirt VM.
3. Decide the face: console only, one full-screen program, or a minimal desktop.
4. Bootable ISO (BIOS and UEFI), then real hardware with the generic kernel.
