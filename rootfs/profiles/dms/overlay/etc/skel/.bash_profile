# Start the desktop on the first virtual console, a plain shell elsewhere.
[ -f ~/.profile ] && . ~/.profile
# niri-session starts a login shell again, which reads this file again: the
# variable keeps it from starting itself forever.
if [ -z "$DISTRO_SESSION" ] && [ -z "$WAYLAND_DISPLAY" ] && [ "$(tty)" = /dev/tty1 ]; then
    export DISTRO_SESSION=niri
    exec niri-session
fi
