# The whole round, from nothing

What follows was run on 2026-12-19 on a PC with Docker, QEMU/KVM and
libvirt, after deleting the virtual machines, the `out/` directory and the
Docker images, and with the build cache switched off (`NO_CACHE=1`). Every
number and every picture comes from that run.

The pictures are not taken by hand: `make tour` boots the profile, presses
keys through the QEMU monitor as a person would on the keyboard, and saves
what is on the screen. So they are also the test that the keyboard, its
layout and the shortcuts work.

## 1. Build

    NO_CACHE=1 make build PROFILE=shell      # 28 s
    NO_CACHE=1 make build PROFILE=desktop    # 67 s
    NO_CACHE=1 make build PROFILE=dms        # 98 s

| Profile | Kernel | Packages | Root filesystem |
|---|---|---|---|
| `shell` | 6.12 cloud | 130 | 216 MB |
| `desktop` | 6.12 generic | 302 | 643 MB |
| `dms` | 6.12 generic | 486 | 1.4 GB |

After that run the desktop profile got a bar and Firefox in place of
NetSurf: it is now 968 MB and ready in about 3.7 s, and its pictures below
are the new ones.

Each build leaves `disk.img` (4 GB, sparse), `vmlinuz` and `initrd.img` in
`out/<profile>/`.

## 2. Measure the boot

    make boot-time PROFILE=shell
    Startup finished in 1.502s (kernel) + 794ms (userspace) = 2.296s
    OK: 2296 ms, budget 3500 ms

    make boot-time PROFILE=desktop
    session ready 3.68 s after the kernel started
    OK: 3680 ms, budget 4500 ms

    make boot-time PROFILE=dms
    session ready 9.42 s after the kernel started
    OK: 9420 ms, budget 13000 ms

For `dms` "ready" means the shell's service has started: the wallpaper and
the bar are painted a few seconds later.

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

`Super+B` opens Firefox, translated and dark. In the bar: the two
launchers on the left, the open windows in the middle, the clock.

![desktop: the browser](screenshots/desktop-browser.png)

## 5. The dms profile

    make tour PROFILE=dms

First boot: DankMaterialShell says hello, in the language of `distro.conf`.

![dms: welcome](screenshots/dms-welcome.png)

Second boot: the desktop, with the bar.

![dms: the desktop](screenshots/dms-desktop.png)

`Super+Space` opens the launcher; typing finds the programs.

![dms: the launcher](screenshots/dms-launcher.png)

`Super+T` opens Ptyxis, dark like the rest.

![dms: the terminal](screenshots/dms-terminal.png)

`Super+B` opens Firefox, translated and dark.

![dms: the browser](screenshots/dms-browser.png)

## 6. As libvirt virtual machines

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
