#!/usr/bin/env python3
"""Boot a VM whose serial console is on stdio, wait for the shell prompt,
run one command line, power off.  serial-run.py LOG 'command' -- qemu ...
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
    wait_for(b"\x00never\x00", 60)
try:
    os.kill(pid, 15)
except ProcessLookupError:
    pass
with open(log_path, "wb") as f:
    f.write(seen)
sys.exit(0 if ok else 1)
