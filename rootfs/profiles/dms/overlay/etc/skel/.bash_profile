# Start the desktop on the first virtual console, a plain shell elsewhere.
[ -f ~/.profile ] && . ~/.profile
# niri-session starts a login shell again, which reads this file again: the
# variable keeps it from starting itself forever.
if [ -z "$DISTRO_SESSION" ] && [ -z "$WAYLAND_DISPLAY" ] && [ "$(tty)" = /dev/tty1 ]; then
    export DISTRO_SESSION=niri
    # Not "exec": if the compositor cannot start (no working 3D on this
    # machine), stay in a shell that says so, and do not loop on the login.
    niri-session
    echo
    echo "The desktop ended or could not start: niri needs working 3D graphics."
    echo "Look at: journalctl --user -b -u niri    Power off: systemctl poweroff"
fi
