# Manzolo Distro

A very small Debian-based system that boots fast and carries nothing it does
not need, and the notes on how it is made, so that you can make your own.

This is a personal project and a work in progress. It produces a disk image
for virtual machines, a disk file that Ventoy boots on a real PC, and a live
ISO for BIOS and UEFI.

**Want to build your own?** Read [docs/HOWTO.md](docs/HOWTO.md): it explains
every piece and what to change.

## Where it stands (0.11.0, 2026-12-25)

Debian 13 (trixie) base, three profiles to choose from at build time:

| Profile | What you get | On disk | Ready after |
|---|---|---|---|
| `shell` | a console | 426 MB | about 2.7 s |
| `desktop` | labwc (Wayland) with a bar, a terminal and Firefox: the light desktop | 1.6 GB | about 3.9 s |
| `dms` | niri with DankMaterialShell, the Ptyxis terminal and Firefox | 1.9 GB | about 10 s |

![The desktop profile](docs/screenshots/desktop-programs.png)

![The dms profile](docs/screenshots/dms-terminal.png)

The `dms` profile also stands on **Ubuntu 26.04** and on **Arch**, as a disk
file for Ventoy: `make vhd PROFILE=dms BASE=ubuntu` (or `arch`). New, and on
trial: [what is shared and what differs](docs/HOWTO.md#debian-ubuntu-or-arch-underneath).

**See it all, step by step, in [docs/TOUR.md](docs/TOUR.md)**: the whole
round from nothing, with the times and a picture of every phase.

### Installing it on a PC (video, 83 s)

[![Installing Manzolo Distro: the live ISO, the installer, the login window at the first start from the disk](docs/video/install-poster.jpg)](https://github.com/manzolo/manzolo-distro/releases/download/videos-2/manzolo-distro-install.en.mp4)

From the live ISO, the "Install to disk" icon in the dock: choose the disk,
a name and a password, confirm, and the system is copied; switched off and
on again without the ISO, it starts from the disk at its login window,
where the password chosen lets you in. Filmed in QEMU by
`docs/video/install-take.py`, the way a person would do it, with version
0.6.3: the steps are the same, the colours have changed since. With voice
and subtitles in
[English](https://github.com/manzolo/manzolo-distro/releases/download/videos-2/manzolo-distro-install.en.mp4)
and [Italian](https://github.com/manzolo/manzolo-distro/releases/download/videos-2/manzolo-distro-install.it.mp4).

- Times are measured inside the guest in QEMU/KVM, from the start of the
  kernel to a usable session. Firmware time is not included.
- The first choices are in `distro.conf`: name, user, automatic login,
  language, time zone, keyboard.
- The graphical profiles have a login window of their own, light (greetd
  and a small GTK program, about 1.6 MB), and the author's two-panel file
  manager, [Manzolo Commander](https://github.com/manzolo/manzolo-commander),
  with the wastebasket, USB sticks and a small player for songs and videos
  in its preview (mp4 and H.264 included). In a terminal the same two
  panels are `mcommander`; `nano` is the editor there, in every profile.
- It looks after itself: Debian's security updates go in on their own once a
  day, the clock follows the network, a firewall lets nobody in
  (a line in `/etc/nftables.d` opens a door), and a compressed swap in
  RAM is there when memory runs short.
- It lasts: what is ours comes as a package, so a fix reaches the systems
  already installed with `sudo apt upgrade`; a new kernel keeps the menu,
  the name and the boot screen, and leaves the old one to fall back on.
- When something is wrong: a [guide](rootfs/base/overlay/usr/share/distro/help.en.txt)
  on the system and on the stick (`distro-help`), a recovery mode that
  works, and `sudo distro-install --repair` from the stick.
- In the graphical profiles printers and scanners of the last ten years are
  found by themselves, without drivers; Bluetooth is in the bar; the
  passwords that programs keep open with the one typed at login. `Super+L`
  locks the screen, `Print` takes a picture of it.
- One look for everything, from the boot screen to the programs: dark, one
  accent, one font, all of it in
  [one file](rootfs/branding/look.conf). `Super+Space` is the list of the
  programs, `Super+T` the terminal and `Super+B` the browser in both
  graphical profiles.
- Two themes, orange and indigo: "Theme" in the list of the programs, or
  `distro-theme indigo`. The desktop changes at once; the boot screen and
  the login window too, with the password.
- The author's package repository is configured: Manzolo Commander and
  Manzolo Notepad come from it in the graphical profiles, nothing else by
  default, and `sudo apt install ssh-manager` and friends just work.
- By default the user has no password and logs in by itself: fine for a
  local test VM. A disk file for Ventoy asks at its first start, before the
  desktop: keyboard, time zone, name of the PC, a password of your own, and
  whether to ask for it when the PC starts
  ([how](docs/HOWTO.md#the-first-start-asks)). The installer asks as well.

## Use

    make build           # out/shell/: disk.img, vmlinuz, initrd.img
    make run             # boot it here; leave with "sudo poweroff" or Ctrl-A X
    make boot-time       # boot headless, print the time, fail if over budget
    make screenshot      # save out/<profile>/screen.png (graphical profiles)
    make tour            # use it through the keyboard, save docs/screenshots/
    make sheet           # the look and those pictures on one page, out/sheet.html
    make vm              # the same image as a libvirt VM
    make vm-rm           # remove that VM
    make vhd             # a disk file that Ventoy boots on a real PC (UEFI)
    make iso             # a live ISO: BIOS and UEFI, DVD, USB stick or Ventoy
    make install-test    # install the ISO in QEMU, update it, break it, repair it
    make package         # our own files as .deb, for an APT repository

Add `PROFILE=desktop` or `PROFILE=dms` to any of them.

Needs Docker, QEMU and access to `/dev/kvm` (Linux host); libvirt only for
`make vm`. The `dms` profile also needs a host that can give 3D acceleration
to the VM (virgl). Nothing is installed on the host and the build does not
run as root.

## Layout

    distro.conf                  name, user, language, keyboard, ...
    VERSION
    rootfs/Dockerfile            base + one profile, steps in build-rootfs.sh
    rootfs/build-rootfs.sh       what happens inside the build, in order
    rootfs/base/packages.list    the packages every profile gets
    rootfs/base/overlay/         our files, copied over the root filesystem
    rootfs/base/settings/        the few files that belong to other packages
    rootfs/package/              how all of our files become one .deb
    rootfs/base/apt/             extra package repositories and their keys
    rootfs/branding/             the look (look.conf), the words of the bar and
                                 menus, the wallpaper, the logo, and the
                                 scripts that turn them into themes
    rootfs/profiles/<name>/      packages.list, BOOT_BUDGET_MS, and optionally
                                 overlay/, apt/, setup.sh, package.sh and
                                 marker files
    scripts/build.sh             docker build, export, pack
    scripts/pack.sh              runs in the container: tar stream -> disk.img
    scripts/qemu.sh              boots the image (direct kernel boot)
    scripts/boot-time.sh         measures the boot and checks the budget
    scripts/libvirt.sh           the image as a libvirt VM
    scripts/tour.sh, hmp.py      type in the guest and take the pictures
    scripts/sheet.py             the look and the pictures on one page
    iso/                         the live ISO, and distro-install, which copies
                                 it to a disk
    iso/gui/                     its graphical face (GTK 3, C), with its test
    scripts/install-test.sh      installs the ISO in QEMU and boots the disk
    docs/video/                  the installation filmed: the take and the cut

## Roadmap

1. 1.0, when it has been tried on real PCs: installing, Wi-Fi, suspend,
   Bluetooth, printing, scanning. Then a program that shows the updates, and what a
   laptop wants (battery, power profiles, suspend).
2. Diet: the initrd (17 MB for shell, 35 MB for the others), then services
   one at a time, measuring after each cut.
3. The installer ("Install to disk" in the live system, or
   `sudo distro-install`; whole disk only): next, keeping other systems on
   the disk, encryption, Secure Boot.

## License

MIT, see [LICENSE](LICENSE). It covers the files in this repository; the
packages installed in the image keep their own licenses.

The wallpaper (`rootfs/branding/wallpaper.jpg`) is an AI-generated picture
made from a family photo of the author as a child, the same used in
[Manzolo PE](https://github.com/manzolo/manzolo-pe). Whatever rights the
author holds in it are offered under the MIT licence; it is not a licence to
the depicted person's identity. Replace the file to use your own.
