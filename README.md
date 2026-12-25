# Manzolo OS

A small personal Linux that starts fast and carries only what it needs, on
**Debian 13, Ubuntu 26.04 or Arch**: the same desktop, a different base. And
the notes on how it is made, so that you can make your own.

![The desktop with the terminal](docs/screenshots/dms-terminal.png)

A personal project, still on its way to 1.0. Now at **0.12.0**; until 0.11
it was called Manzolo Distro, and its packages still are.

## Try it

**Download** a live ISO from the
[releases](https://github.com/manzolo/manzolo-os/releases/latest), write it
to a USB stick or put it on a Ventoy disk. Nothing touches the PC until you
choose "Install to disk", which erases the whole disk you pick. The ISOs
stand on Debian; Secure Boot must be off.

| Profile | What you get | On disk | Ready after |
|---|---|---|---|
| `shell` | a console | 426 MB | about 2.7 s |
| `desktop` | labwc, a bar, a terminal and Firefox: the light one | 1.6 GB | about 3.9 s |
| `dms` | niri with DankMaterialShell: the one in the picture | 1.9 GB | about 10 s |

(In QEMU, from the start of the kernel to a usable session.)

**Ubuntu and Arch** are for the `dms` profile, as a disk file for Ventoy
that you build yourself; they are younger, and
[some things differ](docs/HOWTO.md#debian-ubuntu-or-arch-underneath).

**See it** in [pictures, step by step](docs/TOUR.md), or being installed in
an 83 s video, in
[English](https://github.com/manzolo/manzolo-os/releases/download/videos-2/manzolo-distro-install.en.mp4)
or [Italian](https://github.com/manzolo/manzolo-os/releases/download/videos-2/manzolo-distro-install.it.mp4)
(filmed with 0.6.3, under the old name).

## What is in it

- One look from the boot screen to the programs, with two themes, orange and
  indigo.
- The author's [Manzolo Commander](https://github.com/manzolo/manzolo-commander),
  a two-panel file manager, and
  [Manzolo Notepad](https://github.com/manzolo/manzolo-notepad), in the
  graphical profiles.
- Printers, scanners, Bluetooth, a firewall. On Debian and Ubuntu the
  security updates go in on their own; Arch is updated by hand.
- A way back when something breaks: a guide (`distro-help`), and on Debian
  a recovery mode and `distro-install --repair` from the stick.

## Build it

You need Linux with Docker, QEMU and `/dev/kvm`. Nothing is installed on
your PC.

    make build PROFILE=dms              # the system
    make run PROFILE=dms                # start it in QEMU
    make iso PROFILE=dms                # a live ISO
    make vhd PROFILE=dms BASE=arch      # a disk file for Ventoy (or ubuntu, debian)

`make help` lists the rest. Name, user, language and keyboard are in
`distro.conf`; everything else is explained in **[docs/HOWTO.md](docs/HOWTO.md)**.

## License

MIT, see [LICENSE](LICENSE). It covers the files in this repository; the
packages installed in the image keep their own licenses.

The wallpaper (`rootfs/branding/wallpaper.jpg`) is an AI-generated picture
made from a family photo of the author as a child, the same used in
[Manzolo PE](https://github.com/manzolo/manzolo-pe). Whatever rights the
author holds in it are offered under the MIT licence; it is not a licence to
the depicted person's identity. Replace the file to use your own.
