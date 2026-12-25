# Read by build-rootfs.sh when the base is Arch: the steps 0 to 3, with
# pacman in the place of apt. The rest is the same for every base.

# 0. The image of Docker leaves out the translations: those of the language
#    of the distro are kept. Manuals and documentation stay out, as they do
#    on the Debian one. /etc/os-release is ours.
lang=$(echo "$DISTRO_LANG" | cut -d_ -f1 | cut -d. -f1)
cat > /etc/pacman.conf <<PACMAN_END
[options]
HoldPkg = pacman glibc
Architecture = auto
Color
ParallelDownloads = 5
DownloadUser = alpm
SigLevel = Required DatabaseOptional
LocalFileSigLevel = Optional
NoExtract = usr/share/man/* usr/share/info/* usr/share/doc/* usr/share/gtk-doc/* usr/share/help/*
NoExtract = usr/share/locale/* !usr/share/locale/$lang/* !usr/share/locale/${DISTRO_LANG%%.*}/* !usr/share/locale/locale.alias
NoExtract = etc/os-release

[core]
Include = /etc/pacman.d/mirrorlist

[extra]
Include = /etc/pacman.d/mirrorlist
PACMAN_END
# Only while building: a container has no Landlock.
sed 's/^DownloadUser.*/DisableSandbox/' /etc/pacman.conf > /tmp/pacman-build.conf
pac() { pacman --config /tmp/pacman-build.conf --noconfirm --noprogressbar "$@"; }

pac -Syu
# What is here already, once more, to get what the image left out.
pacman -Qqn | pac -S -

# 2. The packages.
more=""
if [ "$lang" != en ] && pacman -Si "firefox-i18n-$lang" > /dev/null 2>&1; then more="firefox-i18n-$lang"; fi
# shellcheck disable=SC2046,SC2086
pac -S --needed $(lists /tmp/bases/arch/packages.list) $more
lists /tmp/bases/arch/apps.list | while read -r app version; do
    curl -fsSL --retry 3 -o "/tmp/$app.pkg.tar.zst" \
        "https://github.com/manzolo/$app/releases/download/v$version/$app-$version-1-x86_64.pkg.tar.zst"
done
pac -U /tmp/manzolo-*.pkg.tar.zst
rm -f /tmp/manzolo-*.pkg.tar.zst /tmp/pacman-build.conf

# 3. Our files (a tar: there is no package of them for pacman yet).
tar -x -C / --no-overwrite-dir --keep-directory-symlink -f /tmp/package/files.tar
gtk-update-icon-cache -q -f /usr/share/icons/hicolor
rm -rf /var/cache/pacman/pkg/* /var/lib/pacman/sync/*

# What the packages of Debian arrange by themselves.
# - the initramfs, for any PC and not for the one that builds; made of
#   busybox and udev, which is what the hook of vtoyboot is written for
sed -i 's/^HOOKS=.*/HOOKS=(base udev plymouth microcode modconf keyboard keymap consolefont block filesystems fsck)/' /etc/mkinitcpio.conf
# - administrators (the name sorts before "distro-user", which wins)
echo '%wheel ALL=(ALL:ALL) ALL' > /etc/sudoers.d/10-wheel
chmod 440 /etc/sudoers.d/10-wheel
# - the names of the printers nearby
sed -i 's/^hosts:.*/hosts: mymachines files mdns4_minimal [NOTFOUND=return] resolve [!UNAVAIL=return] myhostname dns/' /etc/nsswitch.conf
# - the passwords of the programs, opened by the one typed at login
printf '%s\n' '-auth optional pam_gnome_keyring.so' '-session optional pam_gnome_keyring.so auto_start' >> /etc/pam.d/greetd
# - the swap in RAM
printf '%s\n' '[zram0]' 'zram-size = ram / 2' 'compression-algorithm = zstd' 'swap-priority = 100' > /etc/systemd/zram-generator.conf
# - the keyboard of the text console
echo "KEYMAP=$DISTRO_KEYBOARD" > /etc/vconsole.conf
# - at its first start systemd turns on what its presets say: not a second
#   program for the network, nor the homes that travel
mkdir -p /etc/systemd/system-preset
printf 'disable %s\n' 'systemd-networkd*' 'systemd-network-generator.service' 'systemd-homed*' \
    'NetworkManager-wait-online.service' > /etc/systemd/system-preset/00-distro.preset
# - the services: Arch starts nothing by itself
systemctl enable avahi-daemon.service bluetooth.service udisks2.service accounts-daemon.service fstrim.timer
systemctl --global enable pipewire.socket pipewire-pulse.socket wireplumber.service gnome-keyring-daemon.socket
