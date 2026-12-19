# Start the desktop on the first virtual console, a plain shell elsewhere.
[ -f ~/.profile ] && . ~/.profile
# niri-session starts a login shell again, which reads this file again: the
# variable keeps it from starting itself forever.
if [ -z "$DISTRO_SESSION" ] && [ -z "$WAYLAND_DISPLAY" ] && [ "$(tty)" = /dev/tty1 ]; then
    export DISTRO_SESSION=niri
    # Not "exec": if the compositor cannot start (no working 3D on this
    # machine), stay in a shell that says so, and do not loop on the login.
    # On a real PC the graphics driver may still be loading its firmware at
    # the first login (nouveau takes seconds): until then there is only the
    # boot frame buffer, with no render node, and niri cannot start. Wait for
    # one, and try a second time if the first start fails anyway.
    for _ in $(seq 30); do
        ls /dev/dri/renderD* >/dev/null 2>&1 && break
        sleep 0.5
    done
    niri-session || { sleep 3; niri-session; }
    echo
    echo "The desktop ended or could not start: niri needs working 3D graphics."
    echo "Look at: journalctl --user -b -u niri    Power off: systemctl poweroff"
fi
