# Start the desktop on the first virtual console, a plain shell elsewhere.
[ -f ~/.profile ] && . ~/.profile
if [ -z "$WAYLAND_DISPLAY" ] && [ "$(tty)" = /dev/tty1 ]; then
    # Software rendering: works on any video card, no 3D drivers needed.
    export WLR_RENDERER=pixman
    exec labwc
fi
