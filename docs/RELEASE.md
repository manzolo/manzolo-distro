Live ISOs of Manzolo Distro, built by GitHub Actions from this tag: the code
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

**Installing.** From the live system, `sudo distro-install` copies it to a
disk of the PC (the WHOLE disk is erased, after you type its name back),
asks for a name and a password, and makes it boot on BIOS and UEFI.

**No password.** The live user (`manzolo`) logs in by itself and `sudo`
does not ask: a password inside a published ISO would be known to everyone.

Check the download with the `.sha256` file next to each ISO:

    sha256sum -c manzolo-dms-*.iso.sha256

How it is made, and how to make your own: [docs/HOWTO.md](https://github.com/manzolo/manzolo-distro/blob/main/docs/HOWTO.md).
