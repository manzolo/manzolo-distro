# How to make your own small distro

This is the path followed to build Manzolo Distro, written so that you can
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

    git clone https://github.com/manzolo/manzolo-distro mydistro
    cd mydistro
    $EDITOR distro.conf              # name, id, hostname
    $EDITOR rootfs/base/packages.list
    make build && make run

You are logged in as root on the serial console. `poweroff` to leave.

## The build, step by step

### 1. The package list is the recipe

`rootfs/base/packages.list` has one package per line. `rootfs/Dockerfile`
installs it on `debian:trixie-slim` with `--no-install-recommends`, so you get
what you ask for and its hard dependencies, nothing more.

The 15 packages of the base, and why each is there:

- `systemd-sysv`, `udev`, `kmod`: init, device discovery, kernel modules.
- `linux-image-cloud-amd64`, `initramfs-tools`, `zstd`: the kernel and the
  small early filesystem it needs to find the disk.
- `e2fsprogs`: to check the ext4 root, and to create the image at build time.
- `iproute2`, `systemd-resolved`: the `ip` command and DNS.
- `less`, `nano`: a console you can actually work in.

### 2. Docker is the builder, not the runtime

Building a root filesystem the classic way (`debootstrap`) needs root.
Instead, a Dockerfile builds it as an ordinary image, then the container is
exported as a tar stream:

    docker build -t mydistro-rootfs rootfs/
    cid=$(docker create mydistro-rootfs /bin/true)
    docker export "$cid" | ...

Advantages: no root, cached layers (a rebuild after a small change takes
seconds), and the Dockerfile is a readable recipe.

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

Everything under `rootfs/base/overlay/` is copied over the root filesystem:

- `etc/systemd/network/20-wired.network`: DHCP on wired interfaces;
- `etc/systemd/system/*getty*.d/autologin.conf`: root logs in by itself on
  the console (a test convenience: remove it for anything real);
- `boot-report.service` and `usr/local/sbin/boot-report`: the boot measure,
  see below.

Two services are masked because they only cost time or block the boot here:
`systemd-firstboot` (asks questions on the console) and
`systemd-networkd-wait-online` (waits for the network before going on).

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

## Profiles

A profile is a directory under `rootfs/profiles/` with:

- `packages.list`: packages added to the base;
- `BOOT_BUDGET_MS`: its boot budget;
- `overlay/` (optional): files added or replaced;
- `setup.sh` (optional, executable): commands run at the end of the build.

`make build PROFILE=name` builds it into `out/name/`. Today there is only
`shell`, which adds nothing to the base.

## Traps met on the way

- The files Docker leaves empty in an export (above): without the fix the
  system boots with no hostname and no DNS.
- On zsh, an unquoted variable is not split into words: the scripts are bash
  and use arrays for the QEMU arguments.
- Boot times vary: out of six boots, five were between 2.0 and 2.2 s and one
  3.0 s. Leave room in the budget or the check cries wolf.

## Not there yet

Smaller or no initrd, a desktop profile, build options (keyboard, language,
user), a libvirt VM, a bootable ISO, real hardware. See the roadmap in the
README.
