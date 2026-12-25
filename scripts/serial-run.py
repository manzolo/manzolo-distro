#!/usr/bin/env python3
"""Boot a VM whose serial console is on stdio, wait for the shell prompt,
run one command line, power off.  serial-run.py LOG 'command' -- qemu ...
SERIAL_LOGIN=user:password: a system that asks for it gets logged in;
"LOGIN-ASKED" is then written to the log, for the test to see.
"""
import os, pty, select, sys, time

log_path, command = sys.argv[1], sys.argv[2]
qemu = sys.argv[sys.argv.index("--") + 1:]
pid, fd = pty.fork()
if pid == 0:
    os.execvp(qemu[0], qemu)

seen = b""
def wait_for(marker, timeout):
    global seen
    start = len(seen)
    end = time.time() + timeout
    while time.time() < end:
        if marker in seen[start:]:
            return True
        ready, _, _ = select.select([fd], [], [], 0.5)
        if ready:
            try:
                seen += os.read(fd, 65536)
            except OSError:
                return marker in seen[start:]
    return False

def wait_any(markers, timeout):
    """The first of the markers to appear, or None."""
    global seen
    start = len(seen)
    end = time.time() + timeout
    while time.time() < end:
        for m in markers:
            if m in seen[start:]:
                return m
        ready, _, _ = select.select([fd], [], [], 0.5)
        if ready:
            try:
                seen += os.read(fd, 65536)
            except OSError:
                return None
    return None

login = os.environ.get("SERIAL_LOGIN")
if login:
    user, password = login.split(":", 1)
    first = wait_any([b"login: ", b"$ "], 180)
    if first == b"login: ":
        time.sleep(1)
        os.write(fd, user.encode() + b"\n")
        if wait_for(b"assword: ", 30):
            time.sleep(0.5)
            os.write(fd, password.encode() + b"\n")
            seen += b"\nLOGIN-ASKED\n"

# The first "$ " can come while the boot is still printing: ask for a fresh
# prompt and wait for that one.
ok = wait_for(b"$ ", 180)
if ok:
    time.sleep(3)
    os.write(fd, b"\n")
    ok = wait_for(b"$ ", 30)
if ok:
    time.sleep(1)
    os.write(fd, command.encode() + b'; echo "RUN-""DONE"\n')
    ok = wait_for(b"RUN-DONE", 600)
    os.write(fd, b"sudo poweroff\n")
    # The system must go down by itself: a disk taken away from a running
    # one is not a disk to hand out.
    down = False
    end = time.time() + 90
    while time.time() < end and not down:
        wait_for(b"\x00never\x00", 1)
        down = os.waitpid(pid, os.WNOHANG)[0] == pid
    if not down:
        seen += b"\nPOWEROFF-NOT-DONE\n"
        sys.stderr.write("serial-run: the system did not power off\n")
        ok = False
try:
    os.kill(pid, 15)
except ProcessLookupError:
    pass
with open(log_path, "wb") as f:
    f.write(seen)
sys.exit(0 if ok else 1)
