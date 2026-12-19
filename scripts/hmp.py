#!/usr/bin/env python3
"""Talk to a QEMU monitor socket: press keys, type text, take a picture.

  hmp.py SOCKET key meta_l-t            one key or chord, QEMU names
  hmp.py SOCKET type LAYOUT "text"      type text; LAYOUT is the guest's (us, it)
  hmp.py SOCKET shot FILE.png           screendump (not with 3D acceleration)

Keys are sent by position, so what a key types depends on the guest's
keyboard layout: the table below knows the few symbols we need.
"""
import socket
import sys
import time

SYMBOLS = {
    "us": {"-": "minus", "/": "slash", ".": "dot", ";": "semicolon", " ": "spc", "\n": "ret"},
    "it": {"-": "slash", "/": "shift-7", ".": "dot", ";": "shift-comma", " ": "spc", "\n": "ret"},
}


def send(sock_path, lines, pause=0.12):
    s = socket.socket(socket.AF_UNIX)
    s.connect(sock_path)
    time.sleep(0.2)
    for line in lines:
        s.sendall((line + "\n").encode())
        time.sleep(pause)
    time.sleep(0.3)
    s.close()


def main():
    sock, action = sys.argv[1], sys.argv[2]
    if action == "key":
        send(sock, ["sendkey " + sys.argv[3]])
    elif action == "type":
        table = SYMBOLS[sys.argv[3]]
        keys = []
        for ch in sys.argv[4]:
            if ch in table:
                keys.append(table[ch])
            elif ch.isalnum() and ch.islower() or ch.isdigit():
                keys.append(ch)
            else:
                sys.exit("hmp.py: no key for %r on layout %s" % (ch, sys.argv[3]))
        send(sock, ["sendkey " + k for k in keys])
    elif action == "shot":
        send(sock, ["screendump %s -f png" % sys.argv[3]], pause=1.5)
    else:
        sys.exit(__doc__)


if __name__ == "__main__":
    main()
