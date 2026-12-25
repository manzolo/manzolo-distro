Live ISOs of Manzolo OS (Manzolo Distro until 0.11), built by GitHub Actions from this tag: the code
you can read in the repository is what is inside.

| File | What it is |
|------|------------|
| `manzolo-shell-*.iso` | text only, the smallest |
| `manzolo-desktop-*.iso` | a light desktop (labwc + waybar) |
| `manzolo-dms-*.iso` | niri + DankMaterialShell; needs working 3D graphics |

**How to use one.** Write it to a USB stick (`dd`, or any image writer), put
it on a Ventoy disk, or burn a DVD. It boots on BIOS and UEFI PCs (Secure
Boot off). Nothing is written to the disks of the PC: what you change lives
in RAM and is gone at power off. The second boot entry copies the whole
system to RAM, so the stick can be removed.

**Installing.** In the live system, the "Install to disk" icon (in the dock
of `dms`, in the bar of `desktop`; `sudo distro-install` in a terminal, and
in `shell`) copies it to a disk of the PC: the WHOLE disk is erased, after
you confirm. It asks for a name and a password, and the installed system
starts on BIOS and UEFI (Secure Boot off) and asks for that password.

**Keep the stick.** If an installed system does not start any more, start
from the stick and run `sudo distro-install --repair`. The guide is in the
list of the programs, "When something is wrong" (`distro-help`).

**New since 0.9.0.** The name: Manzolo Distro is now Manzolo OS, written with
its version when it starts, in the boot menu and in the login window (the
packages keep their names). In `dms`: the speed of the network in the bar,
GNOME Software with Flathub. `mcommander`, the two panels in a terminal, in
the graphical profiles. Disk files for Ventoy, which one builds oneself,
exist on Ubuntu and Arch too and ask for keyboard, name and password at the
first start.

**Known, not solved yet.** On a PC with an NVIDIA RTX 3080 the screen stays
black while the system starts, until the first window: the boot screen with
the name is not seen there (at power off it is). In a virtual machine it is.
Of this version only the disk files on Ubuntu and Arch were started on that
PC: the Debian one, and the ISOs below, only in virtual machines (0.9.0, on
Debian, did run there).

**Already installed 0.8.0 or 0.9.0?** Nothing to install again: get the package of
your profile once (`shell`, `desktop` or `dms`), then `apt upgrade` does it.

    sudo apt update && sudo apt install manzolo-distro-desktop

**No password.** The live user (`manzolo`) logs in by itself and `sudo`
does not ask: a password inside a published ISO would be known to everyone.

Check the download with the `.sha256` file next to each ISO:

    sha256sum -c manzolo-dms-*.iso.sha256

How it is made, and how to make your own: [docs/HOWTO.md](https://github.com/manzolo/manzolo-os/blob/main/docs/HOWTO.md).
