# How to make your own small distro

This is the path followed to build Manzolo OS, written so that you can
repeat it with your own name on it. It only describes what has actually been
built and measured; it grows with the project.

## What a "distro" is, in four pieces

1. **A kernel**: here Debian's `linux-image-cloud-amd64`, a kernel trimmed for
   virtual machines.
2. **A root filesystem**: the files of the system. Here, Debian packages
   chosen one by one, plus a handful of our own files.
3. **An init**: the first program, which starts everything else. Here systemd.
4. **A way to boot**: here QEMU loads the kernel directly, with no bootloader.

Making your own distro means deciding what goes into each of the four. You do
not have to compile anything.

## What you need

A Linux machine with Docker, QEMU and access to `/dev/kvm`. You do not need
root and you do not install anything else.

## Make it yours in one minute

    git clone https://github.com/manzolo/manzolo-os mydistro
    cd mydistro
    $EDITOR distro.conf              # name, user, language, keyboard
    cp your-picture.jpg rootfs/branding/wallpaper.jpg
    rm rootfs/base/apt/manzolo.*     # the author's package repository
    $EDITOR rootfs/base/packages.list
    make build && make run

You are logged in on the serial console. `sudo poweroff` to leave.

## Where things are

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

## The build, step by step

### 1. The package list is the recipe

`rootfs/base/packages.list` has one package per line. The Dockerfile starts
from `debian:trixie-slim` and runs `rootfs/build-rootfs.sh`, which installs
the list with `--no-install-recommends`: you get what you ask for and its
hard dependencies, nothing more. The script is short and in order: extra
repositories, packages, our files, language and time zone, the user, services.

The packages of the base, and why each is there (the kernel comes from the
profile):

- `systemd-sysv`, `udev`, `kmod`: init, device discovery, kernel modules.
- `initramfs-tools`, `zstd`: the small early filesystem the kernel needs to
  find the disk.
- `e2fsprogs`: to check the ext4 root, and to create the image at build time.
- `iproute2`, `systemd-resolved`, `ca-certificates`: the `ip` command, DNS,
  and trust for HTTPS package repositories.
- `sudo`, `less`, `nano`: a console you can actually work in.

Before the list, the language. Debian's Docker image throws away the
translations of every package it installs (`/etc/dpkg/dpkg.cfg.d/docker`):
the system was set to Italian and answered in English. The build keeps those
of the language in `distro.conf`, 3 MB, and installs again the few packages
the image already had, so that they get theirs.

### 2. Docker is the builder, not the runtime

Building a root filesystem the classic way (`debootstrap`) needs root.
Instead, a Dockerfile builds it as an ordinary image, then the container is
exported as a tar stream:

    docker build -t mydistro-rootfs rootfs/
    cid=$(docker create mydistro-rootfs /bin/true)
    docker export "$cid" | ...

Advantages: no root, cached layers (a rebuild after a small change takes
seconds), and the Dockerfile is a readable recipe.

One catch: the cache does not know that a package repository changed, and
would keep yesterday's packages. `scripts/build.sh` passes a fingerprint of
the repository indexes (`APT_STAMP`): when something is published there,
the install step runs again. `make iso` and `make vhd` always go through it.

### 3. Fix what the export leaves behind

`scripts/pack.sh` receives the tar stream inside a throwaway container and
repairs what Docker manages by itself in a running container:

- `/etc/hostname`, `/etc/hosts` and `/etc/resolv.conf` come out **empty**:
  they are written again (`resolv.conf` becomes the systemd-resolved link);
- `/.dockerenv` and `/usr/sbin/policy-rc.d` are removed;
- `/dev` is not extracted: the kernel fills it at boot;
- `/etc/fstab` and `/etc/os-release` are written (this is where the name in
  `distro.conf` ends up).

### 4. A disk image without root

    mke2fs -t ext4 -L distro-root -d /tmp/rootfs /out/disk.img 2G

`-d` fills a new ext4 filesystem from a directory: no loop device, no mount,
no root on the host. The image is one filesystem on the whole disk, with no
partition table: enough while the kernel is loaded from outside. Kernel and
initrd are copied out of `/boot` next to it.

### 5. Boot it

    qemu-system-x86_64 -machine q35,accel=kvm -cpu host -m 1024 \
        -kernel out/shell/vmlinuz -initrd out/shell/initrd.img \
        -append "root=LABEL=distro-root rw console=ttyS0 quiet" \
        -drive file=out/shell/disk.img,if=virtio,format=raw \
        -nic user,model=virtio-net-pci -nographic

`console=ttyS0` puts the console on the serial port, which `-nographic`
connects to your terminal.

## Our own files (the overlay)

Everything under `rootfs/base/overlay/` ends up on the root filesystem:

- `etc/systemd/network/20-wired.network`: DHCP on wired interfaces;
- `boot-report.service` and `usr/local/sbin/boot-report`: the boot measure,
  see below.

Two services are masked because they only cost time or block the boot here:
`systemd-firstboot` (asks questions on the console) and
`systemd-networkd-wait-online` (waits for the network before going on).

A profile that installs `network-manager` (dms does: Wi-Fi and VPN from the
panel, OpenVPN through `network-manager-openvpn`; and desktop: a click on the
network of the bar, or "Wi-Fi" in the list, opens `nmtui`) leaves the network to
NetworkManager instead: `build-rootfs.sh` removes `20-wired.network`,
disables systemd-networkd and masks `NetworkManager-wait-online` for the
same reason. Two managers on one interface fight over it.

### Our own files are a package

A distro made by copying files is finished the day it is installed: a
mistake in the login window stays there for ever. So `rootfs/package/`
turns all of it (the overlays, the look filled in, the login window, the
extra repositories and their keys, the name of the system) into
`<id>-distro-<profile>.deb`. The image installs it like any other package,
and `make package` leaves the three in `out/packages/`, for the APT
repository: `sudo apt upgrade` brings a new version everywhere.

- `/etc` files are conffiles: dpkg asks before replacing one that somebody
  changed. Not those of new users (`/etc/skel`), nor those `distro-theme`
  writes; the theme chosen is worn again after an update.
- What is already in somebody's home stays as it is.
- The packages of the lists are *recommended*: a new one comes with the
  update, one taken away does not take the rest with it.
- `/etc/os-release` belongs to Debian's `base-files`, whose next update
  would have put Debian's name back: the package diverts it.
- `rootfs/base/settings/` has the files that belong to other packages: they
  are written once, in the image, and are not updated.
- `apt` runs these scripts without `/usr/local/sbin` in the PATH: whole paths.

**If you change what is in here, change `DISTRO_ID` too**, or the author's
package, newer than yours, replaces it at the first `apt upgrade`.

## A system that can be left alone

Four small things of the base, in every profile. `--no-install-recommends`
keeps the image small, and also leaves out, without a word, what a normal
Debian takes for granted: nothing here had been noticed missing until
somebody asked what a distro for every day lacks.

- **Updates**: `unattended-upgrades`, 25 MB (Python, nearly all). Once a day
  it puts in what comes from Debian: security fixes and point releases,
  Firefox and the kernel included. The author's programs and the shell of
  `dms` wait for `sudo apt upgrade`. The configuration is written by
  `package/build-package.sh` with the name of the release in it: the program would ask
  `lsb_release`, which is not here. Tried by putting an older package in: it
  came back to the version of the security archive. Two exceptions: the live
  system does not update itself (it would fill the RAM), and in the disk file
  for Ventoy the kernel and the initramfs stay as they are
  (`vhd/extra/usr/local/sbin/vhd-keep-boot`), or it would not start any more.
- **The time**: `systemd-timesyncd`, 0.2 MB. The first question often leaves
  before the network is up: it is asked again after 5 seconds, not 30.
- **The firewall**: `nftables` and thirty lines, `/usr/share/distro/nftables.conf`. The PC
  calls out, nobody calls in, but for ping, the names of the local network
  (mDNS) and the containers and virtual machines of the PC itself. To open a
  door, a file of one line in `/etc/nftables.d`. Only our table is replaced
  or removed: Debian's unit empties all of them when it stops, Docker's
  included.
- **Memory in reserve**: `zram-tools`, 0.5 MB: a swap compressed in RAM, as
  big as half of it.

All of this first cost 0.7 s of every boot, and none of the services was to
blame when switched off alone. Two things were holding the others, each
enough by itself: `systemd-zram-generator`, because `/tmp` is mounted after
the swap, just while the kernel loads its drivers; and `systemd-binfmt`,
woken up by a file of Python's. Another package for the first, a
`path-exclude` of dpkg for the second.

The images for real PCs (ISO, disk file) also get the microcode of Intel and
AMD processors, 23 MB, from `non-free-firmware`.

## The look, in one file

`rootfs/branding/look.conf` is the identity of the graphical profiles: a
background and its shades, **one** accent, a font to read and one to type
with, the roundness of the corners, the icons. Everything that paints
something is made from it by the build, so the boot screen, the login
window, the bar, the windows, the terminal and the programs agree because
they cannot do otherwise. To try another colour, change `LOOK_ACCENT`, build
and look:

    make build PROFILE=desktop && make tour PROFILE=desktop
    make sheet      # out/sheet.html: the identity and the pictures, on a page

How it gets around:

- a file called `NAME.in` in an overlay is a template. `apply-look.sh`
  writes `NAME` from it, with `@ACCENT@`, `@FONT@` and the others filled in
  (`@ACCENT_HEX@` is without the `#`, `@ACCENT_UNIT@` is three numbers from
  0 to 1: every program has its own way to be told a colour). An at sign
  that has to stay is written twice. A word nobody defined stops the build,
  and so does a colour that is not `#` and six digits;
- `@SELECTED@` is made, not chosen: a fifth of the accent over the
  background, for a selected row whose words keep their own colours. On the
  accent itself, in the notifications of `dms`, the grey text could not be
  read and the orange buttons were not there. `@FIELD@`, where one types, is
  the last grey on which the accent is still 3:1, the least for an icon;
- a profile's own file wins over the shared one of the same name, template
  or not;
- the two terminals, foot in `desktop` and Ptyxis in `dms`, have the same
  eighteen colours, those of the Ubuntu palette;
- the words a person reads are in `rootfs/branding/words/`, one file per
  language, `@SAY_POWER_OFF@` in the templates. A language without a file
  gets English; a new one is thirteen lines;
- `rootfs/branding/overlay/` holds what every graphical profile shares: the
  settings of the GTK programs, the login window, the boot screen;
- the name and the version on the boot screen are a picture, `name.png`,
  written by `make-name.sh` from `distro.conf` and `VERSION`: plymouth can
  write by itself, but wants a font and its library in the initramfs. On an
  installed system it changes with the package (`update-initramfs`); in a
  disk file for Ventoy the initramfs stays as it is, and so does the number
  on that screen, until the disk is made again;
- the GTK theme, "Distro", is GTK's own with one colour changed.
  Adwaita paints what is selected or focused with a single blue and its
  shades, some forty colours of one hue: `gtk-theme.py` takes the CSS from
  inside the GTK library and gives that family the hue of the accent.
  Nothing to keep up to date by hand, no other theme to install, and both
  halves (light and dark) stay as complete as GTK's. Three rules of ours go
  after the dark half (`rootfs/branding/gtk/`): what is ticked is the accent
  itself, a word that is not found is a red that can be read, and the title
  bars GTK draws have the colours of those labwc draws;
- the programs of GNOME (libadwaita) take the accent from
  `~/.config/gtk-4.0/gtk.css`: they ask the desktop portal for it, and
  `xdg-desktop-portal-gtk` does not know it. With `accent-color` set to
  orange the switches of Ptyxis stayed blue. Whether to be dark they ask the
  portal too: `dms` has one, `desktop` says it in a variable
  (`/usr/lib/environment.d/60-distro.conf`), because the portal would take 21 MB of memory from
  the start for programs that are not there;
- the `look` stage of the Dockerfile tests all this before an image is made:
  the generators against known inputs and against wrong ones, then the login
  window is opened wearing the result, with every warning of GTK an error;
- the last step checks that what `look.conf` names is installed: a font or a
  pointer that is not there is replaced by another one, and nobody says so.
  Tried: a wrong font, a wrong pointer, wrong icons and a mistyped setting
  each stop the build, an identical copy does not.

Where it stops: a program that paints itself (the pages of Firefox), and the
plain GTK 4 programs somebody installs later: they come up dark, with the
right font and icons, and keep GTK's blue, because their theme is inside the
library.

An accent has to be read two ways: as a colour under white text and as a
line on the dark background. The orange of the icons (`#e0782f`) was fine as
a line and weak under text (3.0:1); `#cf5a0c`, from the same wallpaper, is
4.1:1 both ways. `make sheet` writes these numbers under each colour. GTK
writes white on what is selected, so an accent too pale for it (less than
3:1) stops the build.

### Two themes, orange and indigo

The accent is the only thing a second theme changes, so it is three more
lines of `look.conf` (`LOOK_INDIGO_ACCENT` and its companions). The build
makes with them what a program finds by the name of its theme: the GTK theme
"Distro-Indigo", the window theme of labwc, the theme of DMS, the spinner of
the boot screen. `distro-theme` ("Theme" in the list of the programs) goes
from one to the other while the system runs:

    distro-theme indigo             # the desktop, then the computer (password)
    distro-theme --desktop indigo   # this person's desktop only
    distro-theme --current

- in the files of a person (`~/.config`: the bar, the list of the programs,
  the terminal, niri, Notepad) it replaces the accent of the other theme,
  wherever it is written, and nothing else: a colour or a key changed by hand
  stays, and going back gives the same files to the letter;
- the bar, the windows and the shell change at once, and so does what is
  opened from then on. Commander, Notepad and the terminals already open
  keep the colour they started with: open them again;
- the login window, the boot screen and the users to come belong to the
  computer: that part runs with `sudo` and makes the initramfs again, where
  the boot screen is. The live and the disk files for Ventoy keep the orange
  one: the initramfs of the first is on the medium, that of the second was
  prepared by vtoyboot;
- `test-theme.sh`, in the `look` stage, puts the themes on and off a home
  and a system made for it: a wrong name changes nothing, and orange, indigo,
  orange is where it started.

A third one: its three lines in `look.conf`, its line in
`branding/overlay/usr/share/distro/themes.in`, its call in `make-look.sh`, and
the places that say `indigo` in `build-rootfs.sh` and `distro-theme.in`.

## The first choices: distro.conf

    DISTRO_NAME, DISTRO_ID, DISTRO_HOSTNAME   who the distro is
    DISTRO_USER                               the user that is created
    DISTRO_AUTOLOGIN=yes|no                   log that user in at boot
    DISTRO_PASSWORD                           empty: no password, sudo does not ask
    DISTRO_LANG                               e.g. it_IT.UTF-8 (C.UTF-8 is lighter)
    DISTRO_TIMEZONE                           e.g. Europe/Rome
    DISTRO_KEYBOARD                           layout of the graphical session

A password does not belong in a file you publish: put it in
`distro.local.conf`, which git ignores and which overrides `distro.conf`.
It is applied while packing the image (`chpasswd --root`), not in the Docker
build, so it never stays in an image layer.

Not covered yet: the keyboard layout of the text console.

## Your own package repository

Any `*.sources` file in `rootfs/base/apt/` (or in a profile's `apt/`), with
its key next to it as `*.asc`, is added to the system before the packages
are installed. So a package list can ask for packages from it, and the
finished system can `apt install` from it.

`rootfs/base/apt/manzolo.sources` is the author's repository of shell tools.
Tried on 2026-12-19 in the running image: `sudo apt install ssh-manager`
installed version 2.8.3. It is an Ubuntu repository used from Debian: fine
for scripts, not something to rely on for compiled packages. The two in the
graphical profiles, Manzolo Commander and Manzolo Notepad, are built in a
clean Debian 13 and tried there before they go in it.

## Measuring the boot, and keeping it fast

"It boots fast" is a number, or it is nothing. The image measures itself:
with `distro.bootreport` on the kernel command line, a service waits for the
boot to finish, prints `systemd-analyze time` and the slowest units on the
console, and powers off. On the host:

    make boot-time

    Startup finished in 1.511s (kernel) + 656ms (userspace) = 2.168s
      300ms dev-vda.device
       93ms systemd-networkd.service
       ...
    OK: 2168 ms, budget 3500 ms

Each profile has a `BOOT_BUDGET_MS`. Over the budget, the command exits 1.
Lower the budget when the boot gets faster, so a regression is caught.

What the number covers: from the start of the kernel to the end of systemd's
startup. What it does not: the firmware and the bootloader, which on a real
PC add seconds no distro can remove.

Does the check really catch something? Tried: a service that sleeps 3 s,
added on purpose, gave 5148 ms and a failure; removed, 2146 ms and a pass.

## Profiles: shell, desktop, dms

A profile is a directory under `rootfs/profiles/` with:

- `packages.list`: packages added to the base, **including the kernel**;
- `BOOT_BUDGET_MS`: its boot budget;
- `overlay/` (optional): files added or replaced;
- `apt/` (optional): extra package repositories, as above;
- `setup.sh` (optional, executable): commands run in the build, before the
  user is created;
- marker files (optional): `GRAPHICAL` gives the VM a screen, `NEEDS_3D`
  gives it 3D acceleration, `MEMORY_MB` holds its RAM.

`make build PROFILE=name` builds it into `out/name/`.

**`shell`** is the base plus the cloud kernel. 426 MB, ready in about 2.7 s.

**`desktop`** is the light graphical session. 1.6 GB, about 3.9 s, a quarter
of it the browser:

- `linux-image-amd64`, the generic kernel: the cloud kernel has no graphics
  drivers at all;
- `libpam-systemd` and `dbus`, so that a normal user gets a seat (access to
  screen and input) when logging in;
- `labwc`, a small Wayland window manager, `foot`, a terminal, `swaybg` for
  the wallpaper, and two fonts: Inter for what is read, DejaVu Sans Mono for
  what is typed;
- `waybar`, a bar at the bottom (about 45 MB): four launchers, the open
  windows, network, volume, the clock, the way out. Without it a minimized
  window has nowhere to come back from;
- `fuzzel`, 350 kB: the list of the programs (`Super+Space`, or the logo on
  the bar), and the list the power button opens. `distro-programs` gives it
  as many lines as there are programs, and closes it when it is open;
- `pipewire`, `pipewire-pulse`, `wireplumber`, 13 MB: without them the bar
  has no volume to show and Firefox no sound to play;
- `firefox-esr` (about 310 MB). NetSurf was tried first: 90 MB, but with so
  little JavaScript that today's sites did not work. A full browser is the
  one thing that cannot be made light;
- `manzolo-commander`, the author's two-panel file manager, with `gvfs`
  (the wastebasket to look into and to empty) and `udisks2` (USB sticks in
  its bar): about 50 MB. It is the program that opens folders
  (`/etc/xdg/mimeapps.list`), "Files" in the bar and the menu, and the one
  D-Bus starts for a browser's "Show in folder"
  (`/usr/local/share/dbus-1/services/org.freedesktop.FileManager1.service`);
- `wlrctl`, 66 kB, for the launchers of the bar: `distro-open foot foot`
  brings the terminal to the front if it is open and starts it otherwise. A
  launcher that always starts a new copy fills the screen with terminals;
- `cups`, `avahi` and `ipp-usb`, 82 MB, for printers that need no driver
  (AirPrint, IPP Everywhere: nearly all those of the last ten years): they are
  in the print window of every program with nothing to set up. The server
  starts when somebody prints, not at boot. `simple-scan` with `sane-airscan`
  does the same for scanners: 93 MB, GTK 4 being most of it. For an old
  printer: `sudo apt install system-config-printer` and its driver;
- `bluez`, 8 MB, and `distro-bluetooth`, a list in a terminal like that of the
  Wi-Fi: a number connects, pairs or disconnects. The icon is in the bar only
  if the PC has Bluetooth. (blueman, the usual window, brings 92 MB.);
- `gstreamer1.0-libav`, 158 MB: mp4 in the preview of the file manager, and
  the library Firefox plays H.264 with, which is most of the videos of the
  web;
- `gnome-keyring`, 12 MB: where programs keep passwords, opened by the one
  typed at login. With the automatic login nobody types one, and the first
  program that needs it asks;
- `mate-polkit`, `mako`, `swaylock`, `swayidle`, `wlopm`, `grim`, `slurp`,
  `wl-clipboard`, 2.3 MB in all, for what DMS has inside: the window that
  asks for the password of who administers, the notifications, the lock
  screen (`Super+L`, and by itself after ten minutes; not where there is no
  password, as in the live system), the pictures of the screen (`Print` a
  part of it, `Ctrl+Print` all, in `~/Pictures` and ready to be pasted);
- `xdg-utils`, which opens a link with the browser, and `brightnessctl`,
  46 kB, for the brightness keys of a laptop.

How it looks is above ("The look, in one file"); the files it ends up in are
`/usr/share/themes/Distro/labwc/` (window borders, menus and the pictures of
the three buttons), `~/.config/waybar/`, `~/.config/foot/` and
`~/.config/fuzzel/`. The GTK programs read theirs from the defaults of
`org.gnome.desktop.interface` (`90_distro-look.gschema.override`): on
Wayland GTK 3 looks there and not in `~/.config/gtk-3.0/settings.ini`.

`~/.config/labwc/rc.xml` adds `Super+T` (terminal), `Super+B` (browser),
`Super+Space` (programs) and `Super+Q` (close), the same keys as in `dms`,
and the volume keys; `menu.xml` is the right-click menu. The launchers of
the bar have no words, only the icon of their program, and the name under
the pointer; the middle button opens another terminal or another browser. Of
the open windows only the one in use says its name: with every name written,
the fifth window pushed the clock and the power button off the screen.
The power button opens a list (`distro-power`: power off, restart, log out,
lock; Esc closes it), so that a stray click turns nothing off.
Both profiles have `polkitd`: without it only root may power off, and the
first try on a real PC ended with typing `shutdown` in a terminal.

How the session starts: **greetd** owns the first virtual console and
starts `/usr/local/bin/distro-session` (labwc here, niri in `dms`).
`WLR_RENDERER=pixman` asks for software rendering, which works on any video
card and needs no 3D; labwc's `autostart` shows the wallpaper and opens the
terminal.

With automatic login (`DISTRO_AUTOLOGIN=yes`, the default of a test image
and of the live ISO) greetd starts the session once per boot, as
`[initial_session]` at the end of `/etc/greetd/config.toml`. Without it, or
after logging out, it shows **the login window**: `distro-greeter`, ours,
about 560 lines of C with GTK 3 (`rootfs/greeter/`), inside `cage`, a
compositor for a single fullscreen program. The logo, the name of the
system, the users (one is a label, several a list), a password field,
Restart and Switch off, the wallpaper behind; in Italian when the system is.
Its theme is that of every GTK program and the rest is a style sheet,
`branding/overlay/usr/share/distro/greeter.css.in`; without it, or with a
mistake in it, the window is plain but can be read. It talks to greetd
over its socket (`create_session`, the password, `start_session`); a wrong
password gives "Wrong password." and the field again. Why not GDM or
LightDM: GDM brings GNOME Shell (hundreds of MB), LightDM an X server; greetd,
cage, json-glib and the greeter together are about 1.6 MB.

The greeter is built and tested in a stage of the Dockerfile of its own:
a fake greetd on a socket answers it, on a virtual X screen, in six cases
(one user, two, none, a message from PAM, a second secret question, no
socket), then a seventh time in the colours of the distro. Thirteen injected
defects, all caught, and seven more in the look. An image with no password
has a user with an empty one, not a locked one: after a logout Enter is
enough to come back. The installer removes
`[initial_session]` unless asked to keep the automatic login, and
`make install-test` then logs in through the window, typing a wrong password
and the right one as a person would (`scripts/hmp.py`, QEMU's monitor),
and checks that labwc, or niri, came up in a Wayland session of the user.

**`dms`** is niri, a scrolling Wayland compositor, with DankMaterialShell
(bar, launcher, notifications, settings), the Ptyxis terminal and Firefox.
1.9 GB, about 10 s:

- niri and DMS are not in Debian: they come from the DMS project's own
  repositories, added in `rootfs/profiles/dms/apt/`;
- the stable `dms` package could not be installed on Debian 13 on 2026-12-19
  (it depends on `libdux-qt-runtime0`, which those repositories do not carry
  for Debian 13), so the profile uses the development build, `dms-git`;
- greetd starts `distro-session`, which runs `niri-session`; a link in
  `~/.config/systemd/user/niri.service.wants/` starts DMS with it;
- `~/.config/niri/config.kdl` is a short configuration of ours: keyboard
  layout from `distro.conf`, `Mod+T` terminal, `Mod+Space` launcher, and a
  border of the accent around the window in use;
- sound is PipeWire, as in `desktop`; the volume and brightness keys go
  through the shell, which shows the level on the screen;
- the weather in the panel is that of the city of the time zone (`setup.sh`):
  left to itself, DMS gives everybody New York's;
- the wallpaper and the pins of the dock are written where DMS keeps them,
  `~/.local/state/dms/session.json`; `distro-session-ready` only brings the
  dock out at the first login (`dms ipc call dock reveal`);
- the shell takes its colours from a theme of ours,
  `/usr/share/distro/dms-theme.json`, filled in from
  `rootfs/branding/look.conf`; `~/.config/dms/settings.json` names it, and
  says the fonts, the corners and the clock. The theme has two halves, and
  "Dark mode" in the control centre goes from one to the other;
- left alone, DMS paints the programs as well: at the first login it wrote
  its lilac for GTK, Qt and Firefox under `~/.config`, with `matugen`. The
  setting `runDmsMatugenTemplates` is `false` here, and the programs wear
  what they wear in `desktop`. The switch then changes one thing outside the
  shell, `color-scheme`. Firefox follows it; GTK 3 does not know it, so
  `distro-gtk-theme`, a small service of the session, turns the GTK theme
  with it: the window to open a file stayed dark over a white browser.
  Commander and Notepad have a switch of their own;
- `firefox-esr`, with its translation when the language of `distro.conf`
  has one;
- `manzolo-commander` as the file manager, as in `desktop` (it replaced
  Thunar, 15 MB more, in 0.6.0), pinned in the dock;
- the dark theme: the setting is a default of the system (a schema override),
  but programs read it through the desktop portal. Without
  `xdg-desktop-portal` and `xdg-desktop-portal-gtk` the setting was there
  (`prefer-dark`) and Ptyxis and Firefox stayed light.

For a session, "systemd finished" is not "ready". The profile names a file in
`/etc/distro/ready-file`; the session writes there the uptime at which it
came up, and the budget is checked against that number.

    make screenshot PROFILE=desktop     # out/desktop/screen.png, no window

### 3D acceleration, and what it changes

niri refuses to draw without real OpenGL (its log says `software EGL
renderers are skipped`, and the screen stays on the text console). So a
`NEEDS_3D` profile is booted with QEMU's `virtio-vga-gl` device, which lends
the host's graphics card to the guest (virgl): `-display gtk,gl=on` with a
window, `-display egl-headless` without one.

With 3D on, QEMU can no longer grab the screen from outside (`screendump`
answers `no surface`). So `make screenshot` asks the guest to take the
picture itself (`niri msg action screenshot-screen`) and then reads the file
straight out of the disk image with `debugfs`, without mounting it.

### A place to look for programs

The dms profile has GNOME Software. Flathub is among its sources from the
start: the remote is a file of the overlay (`/etc/flatpak/remotes.d/`), and
the build stops if the finished system does not list it. On Debian and Ubuntu
it shows the packages of the system too, for which three packages that are
only "recommended" have to be named in the list (`gnome-software-plugin-deb`,
`packagekit`, `appstream`). On Arch it shows Flathub only: the system is
`pacman`'s.

One thing to know when trying it: started from a serial console or over SSH,
it stays empty ("DeployAppstream not allowed for user"), as only the person
at the screen may refresh the catalogue. `niri msg action spawn -- gnome-software`
starts it as a click would.

## Debian, Ubuntu or Arch underneath

The `dms` profile can stand on another system: the same desktop, the same
choices, another base.

    make vhd PROFILE=dms                # Debian 13, the default
    make vhd PROFILE=dms BASE=ubuntu    # Ubuntu 26.04 LTS
    make vhd PROFILE=dms BASE=arch      # Arch

Everything lands in `out/ubuntu-dms/` and `out/arch-dms/`. `make build`,
`screenshot`, `boot-time` and `tour` take `BASE` too. The live ISO, the
installer and the package for APT are Debian's only, for now: the script
says so.

What is shared is not copied: the look, the login window, the session, the
firewall and the settings come from the same folders. What differs is in
`rootfs/bases/NAME/`, and is short:

- `base.conf`: the names that go in `/etc/os-release`, and the browser's;
- `ubuntu/packages.sed`: three names of packages. The lists stay those of
  Debian. `ubuntu/apt/`: the PPAs of DankMaterialShell, and Mozilla's
  repository, because Ubuntu's `firefox` is a door to a snap
  (`overlay/etc/apt/preferences.d/firefox`);
- `arch/packages.list`: the same system with the names of Arch, whose own
  repositories have DankMaterialShell (`dux-shell`). `arch/apps.list`: the
  author's two programs, from their releases on GitHub. `arch/install.sh`:
  what the packages of Debian arrange by themselves and those of Arch leave
  to you (services, administrators, printers' names, the keyring at login).

| | Debian | Ubuntu | Arch |
|---|---|---|---|
| Kernel (2026-12-25) | 6.12 | 7.0 | 7.3 |
| DankMaterialShell | 2.1, development | 2.1, development | 2.2, stable |
| Firefox | ESR | current | current |
| Updates | security, by themselves | security and Firefox, by themselves | by hand: `sudo pacman -Syu` |
| Our own files | `apt upgrade` | nowhere yet | nowhere yet |

Found by starting them, not by reading: on Arch the unit of nftables ends at
once and took our rules away with it, so the firewall was open
(`RemainAfterExit` in our drop-in); on Ubuntu plymouth crashes with a theme of
this kind unless `plymouth-label` is there; on Arch the hook of vtoyboot
needs `dmsetup`, which nobody puts in the initramfs any more, and `which`.

## As a libvirt virtual machine

    make vm PROFILE=desktop      # defines and starts <id>-distro-desktop
    make vm-screenshot PROFILE=desktop
    make vm-rm PROFILE=desktop

The VM shows up in virt-manager. It boots the files in `out/<profile>/` in
place (direct kernel boot), so after a `make build` you only restart it.

The connection is `qemu:///system`, except for `NEEDS_3D` profiles, which go
to `qemu:///session`: there QEMU runs as you and can reach the graphics
card, while under the system connection it failed here with `eglInitialize
failed`. Set `LIBVIRT_URI` to force a connection.

A VM with 3D gets two displays, in this order: `spice`, which is what the
viewer opens, and `egl-headless`, where the 3D is computed. It is the
combination that works with the NVIDIA driver too. Tried and discarded:
spice with its own OpenGL and `virt-viewer --attach` (black window),
`egl-headless` first (the viewer refuses to connect).

**virt-manager shows only the system connection**, so a VM in
`qemu:///session` is running and nowhere to be seen. Add the connection
once, and it stays in the list:

    virt-manager --connect qemu:///session --show-domain-console manzolo-distro-dms

## On a real PC, from a Ventoy disk

[Ventoy](https://www.ventoy.net) can boot a Linux that lives in a disk file,
next to the ISOs. `make vhd PROFILE=desktop` makes that file,
`out/desktop/vhd/manzolo-desktop.vhd.vtoy`; copy it to the Ventoy disk as it
is (the name must end in `.vtoy`). UEFI only.

What changes from the image for the VM, and why:

- **the generic kernel** for every profile: the cloud one of `shell` has no
  drivers for real hardware (`vhd/Dockerfile.system`), and `dmsetup`, which vtoyboot needs;
- **a partition table and a boot loader**: an EFI partition with GRUB as a
  single file and a three-line `grub.cfg`, then the root. All assembled in a
  container with `sfdisk`, `mkfs.vfat`, `mcopy` and `dd`: no root, no loop
  devices (`vhd/assemble.sh`);
- **vtoyboot**, Ventoy's script that teaches the initramfs to find a root
  that is inside a file. It must run in the system itself, a chroot is not
  enough: the build boots the disk once in QEMU, runs it over the serial
  console and powers off (`scripts/serial-run.py`). Booted without UEFI on
  purpose, so that vtoyboot touches the initramfs and leaves the boot loader
  alone;
- **a fixed-size VHD**: Ventoy wants neither dynamic disks nor VHDX. The
  file takes all of its size, 32 GB by default (`VHD_SIZE_MB`): 4 GB filled up
  after the NVIDIA driver and Docker.

The first try on a real PC stopped in the initramfs: "grep: not found", then
"awk", "rm", and no root. vtoyboot's script assumes busybox, and a system
this small had only the klibc tools there. vtoyboot itself had ended with
success, and the file booted in a virtual machine, where that script has
nothing to do. So `busybox` is in the base now, and the build fails if the
rebuilt initramfs lacks one of the tools the script calls (proved by taking
busybox away: `INITRD-MISSING=awk`, `rm`).

Checked here: vtoyboot ends with success, the initramfs has those tools, and
the finished file boots to the desktop in a UEFI virtual machine, `dms`
included (with 3D). The `desktop` file then booted on a real PC. After a kernel update inside the system,
vtoyboot has to run again: easier to rebuild the file, and so the updates of
the kernel are held there.

The disk file also gets the firmware of the graphics cards (AMD, Intel,
NVIDIA, from Debian's `non-free-firmware`): without it a real PC falls back
to a plain frame buffer, with no 3D. The firmware of the Wi-Fi cards is there
too (Intel, Realtek, Atheros, MediaTek, Broadcom), as in the ISOs of the two
graphical profiles. The shell profile has no program to join a network: cable
only. On an NVIDIA card the `dms` profile runs on nouveau, the open
driver, not on NVIDIA's own. If niri cannot start, the login window comes
back, and `journalctl --user -b -u niri` says why.

The first real try of `dms` (an RTX 3080 Ti) stopped in that shell, and Ctrl+D,
which logs in again, brought the desktop up. At the first login nouveau was
still loading its firmware: there was only the boot frame buffer, with no
render node, and niri needs one. So `distro-session` now waits for
`/dev/dri/renderD*` (up to 15 s) and tries a second time if niri fails anyway.

A password set in `distro.local.conf` goes into the disk file last
(`vhd-finish`): vtoyboot runs inside the system and needs a `sudo` that does
not ask. The kernel stays the one of the day the file was made: for a newer
one, make the file again.

### The first start asks

A disk file goes to somebody who did not build it, and it used to arrive
with the keyboard, the time zone and the name of who did, no password, and a
`sudo` that never asked: all of that stayed so until somebody found
`distro-password`. Now the first start of a graphical profile shows, in the
place of the desktop, a window that looks like the login one
(`rootfs/firstrun/distro-first-run.c`) and asks, once:

- the **keyboard**, with a field to try the keys;
- the **time zone** and the **name of the PC**;
- a **password**, twice: it cannot be empty;
- whether the PC **asks for it when it starts** (yes, unless the box is
  cleared: then the automatic login stays, and `sudo` asks all the same).

How it is put together:

- `vhd-finish` leaves `/etc/distro/first-run`, and lets the user run one
  program as root without a password: `distro-first-run-apply`.
  `VHD_FIRST_RUN=no make vhd` leaves neither: a disk for yourself, that
  starts as it was built.
- `distro-session` (what greetd starts, with or without the login window)
  sees that file and runs `distro-first-run-session` before the desktop: the
  window alone on the screen inside `cage`, drawn in software, so it works
  also where the desktop will not.
- cage has one keyboard layout for its whole life. Choosing another one ends
  the window, which comes back at once with that layout and the answers
  given so far: **the password is typed with the keyboard that will be the
  system's**, the same the login window will have.
- The answers go to `distro-first-run-apply` on its standard input, the
  password last and never as an argument. It checks all of them before it
  writes anything, sets the password first, then the keyboard (login window,
  text console, niri of this user and of `/etc/skel`), the time zone, the
  name; it takes away the automatic login if asked, and at the end the file,
  its own permission and the open `sudo`. A second run refuses.
- Nobody is kept out: if the window cannot open, the desktop starts and the
  questions come back at the next login. Answering from a console (the same
  lines to `sudo distro-first-run-apply`) closes the window.

The language is not asked: the translations of the programs are chosen when
the image is built (`DISTRO_LANG`), and a system in another language is
another build.

Tested three ways. The window, on a virtual screen during the build, with a
made-up list of keyboards and a fake apply: what it proposes, what it
refuses, what reaches the apply, that the password never lands in the file
of the answers. The apply, as root in the container of the build: nine wrong
answers that must change nothing, then the password checked against its
hash, every file, a second run. And `make vhd-test PROFILE=dms`
(`scripts/first-run-test.py`): a copy of the real disk file started in QEMU,
the keys sent by position through the monitor. It walks the list up to the
French keyboard, types a name and a password, and then looks: the password
that opens `sudo`, the text login and the login window at the second start
is what those keys make **on a French keyboard**, and not what they make on
the Italian one. A second round keeps the automatic login. Three defects put
in on purpose were each caught: the password saved with the other answers,
the password set before the checks, `sudo` left open.

`distro-password` is still there, to change the password later.

The disk file also enables Debian's `contrib` and `non-free`, where NVIDIA's
own driver is (`nvidia-driver`). After installing it, vtoyboot's check is
worth a run: `sudo sh /usr/local/sbin/vhd-initrd-check`.

After the driver, niri came up on the boot console with no outputs ("Error
loading resource handles ... os error 95"): Debian's NVIDIA driver leaves kernel
mode setting off, which Wayland needs. `options nvidia-drm modeset=1 fbdev=1`
in `/etc/modprobe.d/` fixes it; `nvidia-manager` writes it on Debian.

`/etc/os-release` keeps the Debian `VERSION_CODENAME` (`build-package.sh` copies it):
without it Docker's installer wrote an apt source with an empty suite, and
every `apt update` failed after that.

The text console takes `DISTRO_KEYBOARD` too (`console-setup`, keymap compiled
at build time): before, only the graphical session had it.

## A live ISO

    make iso PROFILE=shell    # out/shell/iso/manzolo-shell-<version>.iso

The same system, made to boot from a DVD, a USB stick written with `dd`, or
Ventoy, on BIOS and UEFI machines, without touching the disks of the PC.
Everything you change lives in RAM and is gone at power off.

Four pieces:

- `iso/Dockerfile.system`: the profile with the generic kernel, the graphics
  firmware (as for the Ventoy disk), that of Intel's sound chips where there
  is sound (`firmware-sof-signed`, 35 MB: laptops of the last years are
  silent without it; not tried on one yet) and `live-boot`, the part of the
  initramfs that looks for the medium, mounts the compressed system read-only
  and puts a layer in RAM on top (an overlay: that is why `findmnt /` says
  `overlay`).
- `pack.sh`, as for every other image, with `PACK_NO_DISK=1`: it leaves the
  finished tree instead of an ext4 file.
- `iso/assemble.sh`: `mksquashfs` (xz) into `live/filesystem.squashfs`, the
  kernel and initramfs next to it, and `grub-mkrescue`, which makes one ISO
  with GRUB for both firmwares that is also a valid disk (a USB stick).
  The `fstab` of the disk image is emptied: systemd would wait for a disk
  that a live system does not have.
- `scripts/iso.sh` ties them together and writes the `.sha256`.

The second menu entry adds `toram`: the whole system is copied into memory,
and the stick can be pulled out.

**No password in an ISO.** A published ISO cannot hide one: whoever
downloads it would read it. With `DISTRO_PASSWORD` empty, the live user logs
in by itself and sudo does not ask, the usual choice of live systems
(nothing is written to the PC unless you ask for it). `make iso` refuses to
run with a password set, unless `ISO_ALLOW_PASSWORD=1` says that the ISO
stays with you.

`scripts/iso-test.sh out/shell/iso/*.iso` boots it in QEMU as a CD-ROM,
with BIOS and with UEFI (OVMF), and wants three answers on the serial line:
root on `overlay`, the system `running` (no failed unit), sudo working. An
ISO cut in half fails it. It was also booted by hand as a USB stick under
UEFI. Sizes at 0.8.0: shell 424 MB (most of it firmware), desktop 873 MB,
dms 974 MB; the shell one is up in 5.7 s.

The GRUB of the ISO is not signed: Secure Boot must be off (Ventoy has its
own way around that).

**Published by GitHub Actions.** `.github/workflows/iso.yml` runs on a tag
`v*` that matches `VERSION`: it builds the ISO of every profile, starts,
installs and updates each in QEMU, and only if all three pass attaches the
ISOs, their `.sha256` and the packages to the release of the tag, with
`docs/RELEASE.md` as its text. So the ISO people download is built from the
public code, not on someone's PC. All the steps: "Publishing a version".

## Installing on a disk

In the live system the "Install to disk" icon (the dock of `dms`, the bar of
`desktop`) opens a small window; in a terminal, and in `shell`:

    sudo distro-install

Both ask the same: the disk (never the medium it started from, nor a disk in
use), a name for the PC, the password of the user, and whether to log in
automatically (no, by default: a PC with a password asks for it at the
start too). Nothing is erased before a last confirmation. Then, in about a
minute:

- three GPT partitions: 1 MB for GRUB on BIOS machines, 512 MB of EFI
  (FAT32), the rest ext4 (`distro-root`);
- the system copied from `live/filesystem.squashfs` with `rsync`: the system
  as the ISO has it, not what was changed in the live session;
- the kernel and initramfs from the medium into `/boot`, with the `/vmlinuz`
  and `/initrd.img` links;
- `fstab` by UUID, the name of the PC, an empty `machine-id` (systemd makes
  a new one at the first boot), the password, the end of password-less sudo
  and of the automatic login;
- GRUB twice: for UEFI in the path every firmware looks at
  (`EFI/BOOT/BOOTX64.EFI`, `--removable`), plus a boot entry in the firmware
  when the live system started in UEFI mode; and for BIOS on the disk. It is
  done by `distro-boot`, inside the new system: the same program runs again
  when Debian publishes a new GRUB, so the first day and the updates give
  the same result. The menu is Debian's own (`update-grub`), with our name,
  wait and colours in `/etc/default/grub.d/distro.cfg`: every kernel, the
  one of before included, and a recovery mode for each.

Before erasing, what can be known is checked: the disk is still the one
chosen (size, serial and WWN, not only the name: a USB disk swapped for
another while one answers the questions gets the same name), it can start in
the mode the PC is using (4096-byte sectors: UEFI only), it is big enough, it is not in use (mounted,
swap, or under encryption, LVM or RAID even when not mounted), the kernel
and GRUB are there. Only one installer runs at a time, shutdown and sleep
are held off while it writes (`systemd-inhibit`), and its output goes to
`/var/log/distro-install.log` too and goes on if the window or the terminal
that shows it is closed: a disk is not left half written for that. It says
"Done" only once the disk is unmounted.

With `--disk`, `--hostname`, `--password-file` and `--yes` it asks nothing;
`--list` gives the disks one per line, for the window. The script is
`iso/distro-install`; the ISO carries the few tools it needs (`fdisk`,
`dosfstools`, `rsync`, GRUB for both firmwares).

**Repairing.** `sudo distro-install --repair` from the live system is for an
installed one that does not start, those of the versions before included: it
checks the file systems, finishes the updates left half way, makes the
initramfs again, and writes loaders and menu. It asks nothing, because it
only touches what the packages own; with more than one disk of ours it wants
`--disk`. The recovery mode of the menu opens a root shell: root has no
password here, and Debian's answer to that is to refuse
(`SYSTEMD_SULOGIN_FORCE`). Whoever sits at the PC can use it: the disk is not
encrypted, and it was readable from any stick anyway.

**The window** is `iso/gui/distro-install-gtk.c`, GTK 3 in C: it asks, runs
`sudo -n distro-install --list`, then the installer with `--yes`, and shows
its steps and the percentage `rsync` prints. All the checks stay in the
script. The password goes to it in a file only the user can read, in RAM,
gone at the end, never on the command line. The window cannot be closed
while it writes, and if it fails it says whether the disk was touched
("Nothing was written" before the step "Erasing", "The disk was erased"
after). In `dms` it floats above the dock (a niri window rule added by the
ISO), as the dock covers the bottom of tiled windows. It speaks the language
of the system, English or Italian; the details, which are the output of the
script, stay in English.

The icon belongs to the live system: `iso/live-desktop.sh` adds it to the
dock or the bar when the ISO is made, keeping the files it changes, and the
installer puts those back on the installed system. (GTK looks for the icons
in a list, `icon-theme.cache`, written when the packages were installed: a
new icon copied in the folder is a hole on the bar until the list is made
again. The ISO checks that it is in it.)

**Tests.** The window is built and tested at every ISO build, on a virtual
screen, against `iso/gui/fake-distro-install`: the disk list, the checks of
the form, Cancel, what reaches the installer (disk, id, name, password file
readable by the user only and gone afterwards), the progress, the end in
four ways (installed, failed before erasing, failed after, the disk list
refused). Twenty-five broken windows each made it fail: among them the
password file readable by others or left behind, a disk chosen by default,
a disk in use offered, the window closable while it writes, no question
before erasing, Cancel that erases anyway, the disk's id or `--yes` not
passed, the reason of a failure not shown, the end taken from the exit
alone (the last line, which `tee` can write after the exit, lost). An
identical copy passes.

All of it runs twice, in English and in Italian, and every text the window
showed is compared: one that is the same in both was forgotten, and stops
the ISO. So does a step of the real script without its Italian. Six more
broken copies: a label and a question left in English, a step renamed in
the script only, the disk lost in a translated step, "was the disk touched"
read from the translated words, the two outcomes exchanged.

`scripts/install-test.sh out/shell/iso/*.iso` (or `make install-test`)
installs for real in QEMU, the way a PC is installed: the ISO as a USB stick,
an empty virtual disk and a 1 GB one next to it. Refused, each with its
reason: the stick (checked byte by byte afterwards), the small disk (checked
still empty), a disk whose id is no longer the one chosen, a second
installer started while the first works. Then the disk alone boots with BIOS
and with UEFI and must ask for the password at the console, have root on
ext4, `/boot/efi` mounted, the name given, the system `running`, sudo asking
for the password and taking it, and no install icon left. Twelve broken installers each made it fail: no
BIOS loader, no UEFI one, sudo left free, the name not written, no EFI line
in `fstab`, no password, no size check (the small disk written to), no disk
id check, no lock, the automatic login kept, no log, the install icon left
on the installed system. An identical copy passes. One more, with the
check on the medium taken out, did not: the stick stayed whole anyway,
because the system will not erase a disk that is mounted. The check is
there for the plain message, and in case that ever changes.

Then it lives with that disk: another kernel, a new GRUB and `base-files`
from Debian, and it must start on both firmwares with our menu, name, wait
and boot screen; the boot is broken on purpose (menu, loaders, one initramfs,
a package left half way) and repaired from the ISO; and in BIOS mode a disk
with 4096-byte sectors is refused before anything is written. While it was
being made this caught, by itself: the package not finding `distro-boot`
(the PATH of `apt`), so that a new GRUB never reached the disk; and a repair
that skipped just the kernel whose initramfs was missing. The passage from
0.8.0 without the package, the disk swapped while the installer waits for an
answer (0.8.0 erased the wrong one) and the recovery mode were tried by hand.

**Filmed.** `docs/video/install-take.py` installs the `dms` ISO in QEMU as a
person would, with the pointer and the keyboard (xdotool on a virtual X
screen; QEMU in a window with 3D, since from outside QEMU cannot picture a
3D screen), and records it; `docs/video/finish.py` plays the waits faster,
and the tour's `dub.py` adds voice and subtitles in English and Italian.
The video is in the README.

Started with the second menu entry (`toram`) the medium is let go, and
with it the kernel, kept next to the compressed system: the installer says
so and asks to restart with the first entry.

**A review by another model.** Codex read the installers and listed 22
points. Done: the lock, the disk id, the fuller in-use check, the checks
before erasing, the inhibitor and the log, the loaders independent of each
other and the firmware entry, the automatic login, eMMC boot areas and
read-only disks left out, the end waiting for both the exit and the last
line, the switch-off checked, the message on what was touched, the Wi-Fi
firmware (five packages, `iso/Dockerfile.system`). Not done yet:

- Secure Boot (a signed shim and GRUB, as Debian's own installer uses);
- tests on other hardware: NVMe, eMMC, a disk with systems on it;
- encryption, keeping other systems on the disk, a user other than the one
  of the image.

## Publishing a version

A push to `main` publishes the code and nothing else: the release on GitHub
is born from the **tag**, the packages reach APT **by hand**. 0.10 and 0.11
were on `main` and on the author's disk while the last release was still
0.9.0, and nothing said so. The steps, in order:

1. **The number and the words.** `VERSION`; the version and the times in
   `README.md`; `docs/RELEASE.md`, which becomes the text of the release:
   what is new, and from which version one can update. For Arch, the last
   Notepad and Commander in `rootfs/bases/arch/apps.list`.
2. **Tests here**, for what the Action cannot do (it has no 3D and makes no
   disk files):

       make build PROFILE=dms && make boot-time PROFILE=dms
       make iso PROFILE=dms && make install-test PROFILE=dms
       make vhd PROFILE=dms BASE=debian && make vhd-test PROFILE=dms BASE=debian

   and the last line again with `BASE=ubuntu` and `BASE=arch`.
3. **A real PC.** The three disk files on the Ventoy disk: each written over
   the old one, then read back and compared (`cmp`). Started, and looked at:
   screen, network, sound, first questions, what is new. What was not tried
   is said in the release.
4. **Commit, push, tag.** The tag is `v` and what `VERSION` says, or the
   Action refuses it:

       git push origin main
       git tag "v$(cat VERSION)" && git push origin "v$(cat VERSION)"

5. **Wait for the Action** (`gh run watch`). Three profiles green, or no
   release at all. Then look at it: three ISOs, three `.sha256`, three
   packages.

       gh release view "v$(cat VERSION)"

6. **APT.** The packages of the release, not some built here, go to the
   repository ("Your own package repository"). The author's:

       gh release download "v$(cat VERSION)" -p '*.deb' -D out/release
       push-package.sh out/release/*_"$(cat VERSION)"_amd64.deb

   Then `sudo apt update && sudo apt upgrade` in a system installed with the
   version before: this is how everyone else gets it.
7. **Write down where things stand**: what is published, what is only on
   `main`, what was not tried.

If step 3 has to wait, the version stays without a tag, and step 7 says so.

Ubuntu and Arch are disk files only: they are in no release, and their fixes
come by making the disk again.

## Pictures that are also a test

    make tour PROFILE=dms        # docs/screenshots/dms-*.png

`scripts/tour.sh` boots a profile with the QEMU monitor on a socket and
`scripts/hmp.py` presses keys through it (`sendkey`), as a keyboard would:
shortcuts, text, Enter. Keys are sent by position, so the script knows which
key gives `/` or `-` on the guest's layout. Then it takes the picture: from
outside for `shell` and `desktop`, from inside (`Ctrl+Print` in niri, read
back with `debugfs`) for `dms`. The result is in [TOUR.md](TOUR.md).

The tour writes into the disk image: build it again afterwards.

## Traps met on the way

- The files Docker leaves empty in an export (above): without the fix the
  system boots with no hostname and no DNS.
- On zsh, an unquoted variable is not split into words: the scripts are bash
  and use arrays for the QEMU arguments.
- The cloud kernel boots faster but cannot drive a screen: a graphical
  profile needs the generic kernel, and pays for it (initrd 46 MB against 17:
  the boot screen brings every video driver in it).
- On Debian 13 the system language goes in `/etc/locale.conf`;
  `/etc/default/locale` is not read. Without `LANG=C.UTF-8` the terminal
  complains at every start.
- `niri-session` starts a login shell again, which reads `~/.bash_profile`
  again, which starts `niri-session` again: without a guard variable the
  session never comes up and nothing is logged.
- Debian's Docker image drops `/usr/share/doc`: do not count on example
  configuration files from there, ship your own.
- A shell heredoc inside another one must use a different end word, or the
  outer one ends early (met while writing these very scripts).
- "I see nothing" has more than one cause: here it was first a wrong display
  setup (black window), then a VM living in a connection virt-manager was
  not showing. Take a picture of the very window the person is looking at
  before deciding what is broken.
- `tar --exclude='dev/*'` is not anchored: it also emptied every directory
  called `dev` further down, a kernel module among them. Nothing complained
  until `update-initramfs` ran in the guest. `--anchored`.
- A picture taken too early lies: of a second boot of `dms` the tour brought
  back a plain grey screen. It waits for the report the guest prints in
  `boot.log`, and found the one of the boot before, still there: now it
  deletes the file first.
- Boot times vary: out of six boots, five were between 2.0 and 2.2 s and one
  3.0 s. Leave room in the budget or the check cries wolf.
- `~/.config/gtk-3.0/settings.ini` was written, right, and ignored: on
  Wayland, where the schema `org.gnome.desktop.interface` is installed (a
  browser brings it), GTK 3 takes theme, font and icons from there.
- A colour put in `~/.config/gtk-3.0/gtk.css` wins over the style sheet of
  the program itself, which then loses its own. A colour that is for
  everybody belongs in the theme.
- waybar cannot shorten the names of the open windows, and what does not fit
  falls off the right end: first the power button. Try it with ten windows,
  not with two.
- waybar ends the programs its buttons started when it is reloaded or its
  monitor goes away, a copy in progress included. `setsid -f` takes them out
  of its reach (`distro-open` does it).
- fuzzel 1.12 reads `StartupNotify` backwards: a program that says `true` is
  started without the token a window needs to come to the front, and choosing
  one that was open under another window did nothing. Two copies without that
  line are in `/usr/local/share/applications` (`desktop/setup.sh`).
- A user made by `useradd` with no password is locked, which is not the same
  as having an empty one: automatic login works, and after the first logout
  the login window refuses everybody. `passwd -d`.
- An override of a schema with a mistyped key is skipped with a warning that
  scrolls by: `glib-compile-schemas --strict`.
- labwc moves a new window a little when it would cover another, and takes
  the free part of the screen for its centre. The terminal of the first
  start was opened before the bar had taken its strip: another centre, and
  the second terminal came up over it, hiding all of it but a line. It now
  waits for the line of waybar's log that says the bar is there.

- Debian's `nftables.service` empties every table when it stops, those of
  Docker and libvirt too: a drop-in removes ours only.
- systemd-resolved and avahi both answer for the names of the local network:
  one of the two has to be told not to (`resolved.conf.d/avahi.conf`).
- The boot menu written by hand was right until the first new kernel: then
  Debian made it again, with its own name, wait and no boot screen. Nobody
  had tried a second kernel.
- `wpasupplicant` is only recommended by `network-manager`: installed with
  `--no-install-recommends`, the panel of `dms` was there and could not join
  any Wi-Fi network. Two radios made by the kernel (`mac80211_hwsim`), one
  of them an access point, try it without hardware.

- **Arch started without its boot screen**, and nothing failed: the picture
  was in the initramfs, the driver of the video card was not, and plymouth
  waited for it until the desktop came. `UseSimpledrm=1` in `plymouthd.conf`
  lets it draw on the screen of the firmware. Seen only by photographing the
  start five times a second. On a real PC with an
  NVIDIA card (RTX 3080, nouveau) the start is still black, while the
  power-off screen is there. The journal of Ubuntu and Arch says that
  plymouth starts on simpledrm, that nouveau takes the screen 1 to 3 seconds
  later and needs 2 more, and that plymouth has already ended by then. On
  Debian nouveau is ready first, but the logo has 0.7 seconds before the
  system is up, right when the screen changes resolution: most likely the
  monitor is still black. Not proved.

## Not there yet

1. 1.0, when it has been tried on real PCs: installing, Wi-Fi, suspend,
   Bluetooth, printing, scanning. Then a program that shows the updates, and what a
   laptop wants (battery, power profiles, suspend).
2. Diet: the initrd (17 MB for shell, 35 MB for the others), then services
   one at a time, measuring after each cut.
3. The installer ("Install to disk" in the live system, or
   `sudo distro-install`; whole disk only): next, keeping other systems on
   the disk, encryption, Secure Boot.
