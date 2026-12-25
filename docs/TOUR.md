# The whole round, from nothing

What follows was run on 2026-12-25, with version 0.12.0, on a PC with Docker,
QEMU/KVM and libvirt, on the Debian base. Every number and every picture
comes from that day, but the times of the builds from nothing (`NO_CACHE=1`),
which are of 0.7.1, and three pictures: the lock screen (0.8.0) and the two
of libvirt at the end.

The pictures are not taken by hand: `make tour` boots the profile, presses
keys through the QEMU monitor as a person would on the keyboard, and saves
what is on the screen. So they are also the test that the keyboard, its
layout and the shortcuts work.

## 1. Build

    NO_CACHE=1 make build PROFILE=shell      # 105 s
    NO_CACHE=1 make build PROFILE=desktop    # 185 s
    NO_CACHE=1 make build PROFILE=dms        # 208 s

| Profile | Kernel | Packages | Root filesystem |
|---|---|---|---|
| `shell` | 6.12 cloud | 227 | 426 MB |
| `desktop` | 6.12 generic | 730 | 1.6 GB |
| `dms` | 6.12 generic | 813 | 1.9 GB |

Each build leaves `disk.img` (4 GB, sparse), `vmlinuz` and `initrd.img` in
`out/<profile>/`.

## 2. Measure the boot

    make boot-time PROFILE=shell
    Startup finished in 1.448s (kernel) + 1.056s (userspace) = 2.505s
    OK: 2505 ms, budget 3500 ms

    make boot-time PROFILE=desktop
    Startup finished in 1.625s (kernel) + 1.482s (userspace) = 3.108s
    session ready 3.86 s after the kernel started
    OK: 3860 ms, budget 4500 ms

    make boot-time PROFILE=dms
    Startup finished in 1.842s (kernel) + 2.103s (userspace) = 3.946s
    session ready 10.55 s after the kernel started
    OK: 10550 ms, budget 13000 ms

For `dms` "ready" means the shell's service has started: the wallpaper and
the bar are on the screen by then, the dock comes out right after.

## 3. The shell profile

    make tour PROFILE=shell

The text console, the user logged in by itself, and two commands typed in.

![shell: the console](screenshots/shell-console.png)

## 4. The desktop profile

    make tour PROFILE=desktop

First boot: labwc, the wallpaper, the bar at the bottom, one terminal.

![desktop: first boot](screenshots/desktop-first-boot.png)

The same commands typed in the terminal. The guest keyboard is Italian, and
`/`, `-` and `;` arrive right.

![desktop: the terminal](screenshots/desktop-terminal.png)

`Super+Space`, or the logo on the bar, opens the list of the programs;
typing finds them.

![desktop: the list of the programs](screenshots/desktop-launcher.png)

Manzolo Commander and Manzolo Notepad, opened from there with four letters
each. In the bar: the launchers on the left, the open windows in the middle
(the one in use says its name), network, volume, clock and power button.

![desktop: the file manager and the editor](screenshots/desktop-programs.png)

`Super+B` opens Firefox, translated and dark.

![desktop: the browser](screenshots/desktop-browser.png)

`Ctrl+Print` keeps a picture of the screen in `~/Pictures`, `Print` one of a
part of it, and a notification says so.

![desktop: a screenshot and its notification](screenshots/desktop-screenshot.png)

`Super+L` locks the screen; with a password it locks by itself too, after ten
minutes with nobody there.

![desktop: the lock screen](screenshots/desktop-lock.png)

The way out: the power button asks what to do, and after "log out" there is
the login window.

![desktop: the power list](screenshots/desktop-power.png)

The other theme: `distro-theme indigo`, or "Theme" in the list.

![desktop: the indigo theme](screenshots/desktop-indigo.png)

![desktop: the login window](screenshots/desktop-login.png)

## 5. The dms profile

    make tour PROFILE=dms

First boot: niri, the wallpaper, the dock, and the bar with the clock in the
language of `distro.conf`.

![dms: the desktop](screenshots/dms-desktop.png)

The other pictures are of the second boot. `Super+Space` opens the launcher;
typing finds the programs.

![dms: the launcher](screenshots/dms-launcher.png)

`Super+T` opens Ptyxis, in the colours of the terminal of `desktop`.

![dms: the terminal](screenshots/dms-terminal.png)

The control centre, and the shell with its "Dark mode" switched off.

![dms: the control centre](screenshots/dms-control-center.png)

![dms: the light half](screenshots/dms-light.png)

The other theme, `distro-theme indigo`.

![dms: the indigo theme](screenshots/dms-indigo.png)

The file manager and the editor, opened from the launcher. The window in use
has the border of the accent.

![dms: the programs](screenshots/dms-programs.png)

After "log out", or without the automatic login, the login window: the same
program and the same files as in `desktop`.

![dms: the login window](screenshots/dms-login.png)

`Super+B` opens Firefox, translated and dark.

![dms: the browser](screenshots/dms-browser.png)

## 6. As libvirt virtual machines

(The two pictures here are of 2026-12-19, with the look of that day.)

    make vm PROFILE=shell        # manzolo-distro-shell    (qemu:///system)
    make vm PROFILE=desktop      # manzolo-distro-desktop  (qemu:///system)

The tour writes into the disk image (shell history, pictures), so the
images were built again, this time from the cache, before creating the VMs.
Both started. The desktop one, pictured through libvirt:

![desktop: in libvirt](screenshots/desktop-libvirt.png)

The `dms` VM lives in the user connection, because of the 3D:

    make vm PROFILE=dms          # manzolo-distro-dms      (qemu:///session, 3D)
    virt-manager --connect qemu:///session --show-domain-console manzolo-distro-dms

![dms: in virt-manager](screenshots/dms-libvirt.png)
