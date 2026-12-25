#!/usr/bin/env python3
"""The first start of a disk file (make vhd), answered as a person would.

  first-run-test.py DISK.vhd.vtoy [--keep-autologin] [--no-3d] [--shots DIR]

A copy of the disk is started in QEMU as Ventoy would start it (UEFI). The
window of the first choices must be there in the place of the desktop; the
keys go to it through QEMU's monitor, by position, as from a keyboard:
  - another keyboard is chosen (French: its letters are elsewhere), and the
    window comes back with it;
  - a name for the PC and a password are typed; by default the PC is told to
    ask for the password when it starts, with --keep-autologin not to.
Then the answers are looked for in the system, from the serial console, and
the disk is started a second time: the password that opens it is the one the
keys make ON THE CHOSEN KEYBOARD, at the text login and in the login window.

--no-3d starts the machine without 3D acceleration: the window of the first
choices does not need it, a desktop made with niri does and is then not
looked for; pictures (--shots) can only be taken this way.
Prints one line per check; exit 1 if any fails.
"""
import os
import pty
import re
import select
import shutil
import socket
import subprocess
import sys
import tempfile
import time

args = sys.argv[1:]
keep = "--keep-autologin" in args
no_3d = "--no-3d" in args
shots = args[args.index("--shots") + 1] if "--shots" in args else None
disk = next(a for a in args if not a.startswith("--") and a != shots)
USER = "manzolo"
# The keys of the password, by position, and what they make on each keyboard.
KEYS = "tastosegreto"
PASSWORD = {"it": "tastosegreto", "fr": "tqstosegreto"}
layout = "it" if keep else "fr"
password = PASSWORD[layout]

# next to the disk: a copy of 32 GB, sparse, wants the same file system
work = tempfile.mkdtemp(prefix="first-run-test-", dir=os.path.dirname(os.path.abspath(disk)))
copy = os.path.join(work, "disk.img")
mon = os.path.join(work, "monitor.sock")
failures = 0


def check(ok, what):
    global failures
    print(("ok    " if ok else "FAIL  ") + what, flush=True)
    if not ok:
        failures += 1
    return ok


# The disk, and a kernel line that also speaks on the serial console.
subprocess.run(["cp", "--sparse=always", disk, copy], check=True)
cfg = os.path.join(work, "grub.cfg")
subprocess.run(["mcopy", "-o", "-i", copy + "@@1M", "::/EFI/BOOT/grub.cfg", cfg], check=True)
lines = open(cfg).read().split("\n")
lines = [l + " console=tty0 console=ttyS0" if l.lstrip().startswith("linux ") else l for l in lines]
open(cfg, "w").write("\n".join(lines))
subprocess.run(["mcopy", "-o", "-i", copy + "@@1M", cfg, "::/EFI/BOOT/grub.cfg"], check=True)
shutil.copy("/usr/share/OVMF/OVMF_VARS_4M.fd", os.path.join(work, "vars.fd"))


class Machine:
    def __init__(self):
        if os.path.exists(mon):
            os.unlink(mon)
        screen = ["-vga", "none", "-device", "virtio-vga", "-display", "none"] if no_3d else \
                 ["-vga", "none", "-device", "virtio-vga-gl", "-display", "egl-headless"]
        qemu = ["qemu-system-x86_64", "-machine", "q35,accel=kvm", "-cpu", "host", "-smp", "4", "-m", "4096",
                "-drive", "if=pflash,format=raw,readonly=on,file=/usr/share/OVMF/OVMF_CODE_4M.fd",
                "-drive", "if=pflash,format=raw,file=" + os.path.join(work, "vars.fd"),
                "-drive", "file=%s,format=raw,if=none,id=d0" % copy, "-device", "ide-hd,drive=d0,bootindex=1",
                "-device", "virtio-keyboard-pci", "-nic", "none", "-no-reboot",
                "-monitor", "unix:%s,server,nowait" % mon, "-serial", "stdio"] + screen
        self.pid, self.fd = pty.fork()
        if self.pid == 0:
            os.execvp(qemu[0], qemu)
        self.seen = b""
        self.count = 0

    def wait_any(self, markers, timeout):
        start = len(self.seen)
        end = time.time() + timeout
        while time.time() < end:
            for m in markers:
                if m in self.seen[start:]:
                    return m
            ready, _, _ = select.select([self.fd], [], [], 0.5)
            if ready:
                try:
                    self.seen += os.read(self.fd, 65536)
                except OSError:
                    return None
        return None

    def prompt(self, login=None):
        """Wait for a shell on the serial console; True if it asked who."""
        asked = False
        first = self.wait_any([b"login: ", b"$ "], 240)
        # "login: manzolo (automatic login)" is not a question
        if first == b"login: " and self.wait_any([b"(automatic login)"], 5):
            first = self.wait_any([b"$ "], 120)
        if first == b"login: ":
            asked = True
            if login:
                time.sleep(1)
                os.write(self.fd, USER.encode() + b"\n")
                if self.wait_any([b"assword: "], 30):
                    time.sleep(0.5)
                    os.write(self.fd, login.encode() + b"\n")
                first = self.wait_any([b"$ ", b"incorrect", b"login: "], 60)
        self.logged = first == b"$ "
        if self.logged:
            time.sleep(3)
            self.sh("true")
        return asked

    def sh(self, command, timeout=120):
        """One command line on the serial console: what it printed. The two
        marks are written so that the echo of the line does not hold them."""
        self.count += 1
        begin, end = "B-G-N-%d" % self.count, "E-N-D-%d" % self.count
        split = lambda mark: mark.replace("-", '""-')
        start = len(self.seen)
        os.write(self.fd, ('echo "%s"; %s; echo "%s"\n' % (split(begin), command, split(end))).encode())
        self.wait_any([end.encode()], timeout)
        text = self.seen[start:].decode(errors="replace").replace("\r", "")
        text = re.sub(r"\x1b\][^\x1b\x07]*(\x1b\\|\x07)|\x1b\[[0-9;?]*[a-zA-Z]", "", text)
        if begin not in text or end not in text:
            return ""
        text = text.split(begin, 1)[1].split(end)[0]
        # the kernel speaks on this console too (Arch: a line of audit for every sudo)
        text = re.sub(r"\[ *[0-9]+\.[0-9]+\] [^\n]*\n?", "", text)
        if os.environ.get("FIRST_RUN_TEST_SAYS"):
            sys.stderr.write("    $ %s\n    %r\n" % (command, text))
        return text.strip()

    def last(self, command):
        """The last line of what it printed: sudo may have had its say before."""
        return self.sh(command).split("\n")[-1]

    def hmp(self, lines, pause=0.15):
        s = socket.socket(socket.AF_UNIX)
        s.connect(mon)
        time.sleep(0.2)
        for line in lines:
            s.sendall((line + "\n").encode())
            time.sleep(pause)
        time.sleep(0.3)
        s.close()

    def keys(self, *names):
        self.hmp(["sendkey " + n for n in names])

    def type(self, text):
        self.keys(*["ret" if c == "\n" else c for c in text])

    def shot(self, name):
        if shots and no_3d:
            os.makedirs(shots, exist_ok=True)
            self.hmp(["screendump %s -f png" % os.path.join(shots, name)], pause=1.5)

    def off(self, secret):
        os.write(self.fd, ("echo %s | sudo -S -p '' poweroff\n" % secret).encode() if secret else b"sudo poweroff\n")
        end = time.time() + 90
        while time.time() < end:
            self.wait_any([b"\x00never\x00"], 1)
            if os.waitpid(self.pid, os.WNOHANG)[0] == self.pid:
                return True
        try:
            os.kill(self.pid, 15)
        except ProcessLookupError:
            pass
        return False


def until(machine, command, want, seconds):
    """Run the command until its answer holds what is wanted."""
    answer = ""
    for _ in range(seconds):
        answer = machine.sh(command)
        if want in answer:
            return answer
        time.sleep(1)
    return answer


desktop = "pgrep -x -l 'niri|labwc' | sed 's/.* //'"
state = "cat $XDG_RUNTIME_DIR/distro-first-run 2>/dev/null | tr '\\n' ' '"
# (by its command line: the name is too long for the kernel to keep whole)
running = "pgrep -f '^/usr/local/bin/distro-first-run --keyboard'"
window = running.replace("pgrep", "pgrep -a") + " | sed 's/^[0-9]* //'"
try:
    # ---- the first start ----------------------------------------------------
    m = Machine()
    asked = m.prompt()
    check(m.logged and not asked, "the disk starts, as it was built")
    needs_3d = m.sh("grep -q niri /usr/local/bin/distro-session && echo yes") == "yes"
    look_for_desktop = not (needs_3d and no_3d)
    got = until(m, window, "--keyboard", 90)
    check(got.endswith("--keyboard it"), "the window of the first choices is on the screen, with the keyboard of the build")
    time.sleep(2)
    check(m.sh(desktop) == "", "and no desktop behind it")
    check(m.last("sudo -n true && echo open") == "open", "(sudo is still open: nobody chose a password)")
    m.shot("first-run-1-asked.png")

    if layout != "it":
        # Up in the list, one keyboard at a time, until the wanted one: every
        # choice ends the window, which comes back with that keyboard.
        chosen = ""
        for _ in range(60):
            before = m.sh(running)
            m.keys("up")
            for _ in range(30):
                time.sleep(0.5)
                now = m.sh(running)
                if now and now != before:
                    break
            chosen = m.sh(window).rsplit(" ", 1)[-1]
            if chosen == layout:
                break
            time.sleep(0.8)
        check(chosen == layout, "another keyboard is chosen, and the window comes back with it (%s)" % chosen)
        check("keyboard=%s " % layout in m.sh(state), "with the answers given so far")
        time.sleep(1.5)
    # The keys: the name of the PC, the password twice, the box, Start.
    m.keys("tab")
    m.type("azerty")     # where the keys are tried: seen in the picture
    m.keys("tab", "tab")
    m.type("frpc")
    m.keys("tab")
    m.type(KEYS)
    m.keys("tab")
    m.type(KEYS)
    m.keys("tab")
    if keep:
        m.keys("spc")
    m.shot("first-run-2-answered.png")
    m.keys("tab", "spc")
    gone = until(m, "[ -e /etc/distro/first-run ] || echo gone", "gone", 40)
    check(gone == "gone", "the answers are taken: the questions will not be asked again")
    check(m.sh("cat /etc/hostname /proc/sys/kernel/hostname") == "frpc\nfrpc", "the PC has the name that was typed")
    check(m.sh("sudo -n true 2>/dev/null && echo open") == "", "sudo asks for the password")
    check(m.last("echo %s | sudo -S -p '' echo right" % password) == "right",
          "which is what the keys make on the chosen keyboard (%s)" % password)
    other = [p for k, p in PASSWORD.items() if k != layout][0]
    if other != password:
        check(m.sh("echo %s | sudo -S -k -p '' echo right 2>/dev/null" % other) == "",
              "and not what they make on another one (%s)" % other)
    sudo = "echo %s | sudo -S -p '' " % password
    check(m.sh("grep XKBLAYOUT /etc/default/keyboard; cat /etc/profile.d/keyboard.sh")
          == "XKBLAYOUT=%s\nexport XKB_DEFAULT_LAYOUT=%s" % (layout, layout), "the keyboard is the system's")
    if needs_3d:
        check(m.sh("grep -c 'layout \"%s\"' ~/.config/niri/config.kdl" % layout) == "1", "and the desktop's")
    auto = m.last(sudo + "grep -c initial_session /etc/greetd/config.toml")
    check(auto == ("1" if keep else "0"), "the automatic login is " + ("kept" if keep else "gone"))
    check(m.last(sudo + "ls /etc/sudoers.d | grep -c distro") == "0", "nothing of the first start is left for sudo")
    if look_for_desktop:
        got = until(m, desktop, "niri" if needs_3d else "labwc", 90)
        check(got != "", "the desktop starts right after (%s)" % got)
        if needs_3d:
            check("active" in until(m, "systemctl --user is-active dms", "active", 60), "with its shell")
    time.sleep(3)
    m.shot("first-run-3-after.png")
    check(m.off(password), "the PC switches off")

    # ---- the second start ---------------------------------------------------
    m = Machine()
    asked = m.prompt(password)
    if keep:
        check(m.logged and not asked, "second start: nobody is asked who they are")
    else:
        check(asked and m.logged, "second start: the text console asks, and that password opens it")
    time.sleep(8)
    check(m.sh(window) == "", "no questions this time")
    if keep:
        if look_for_desktop:
            check(until(m, desktop, "niri" if needs_3d else "labwc", 90) != "", "the desktop starts by itself")
    else:
        check(until(m, "pgrep -x distro-greeter >/dev/null && echo up", "up", 90) == "up", "the login window is on the screen")
        check(m.sh(desktop) == "", "and no desktop")
        time.sleep(3)
        m.shot("first-run-4-login.png")
        m.type(KEYS + "\n")
        seat = ("loginctl list-sessions --no-legend | while read s rest; do "
                "[ \"$(loginctl show-session $s -p Seat --value)\" = seat0 ] && "
                "loginctl show-session $s -p Name -p Type --value | tr '\\n' ' '; done")
        got = until(m, seat, USER + " wayland", 60)
        check(USER + " wayland" in got, "the same keys open it: the login window has that keyboard")
        if look_for_desktop:
            check(until(m, desktop, "niri" if needs_3d else "labwc", 90) != "", "and the desktop starts")
    time.sleep(3)
    m.shot("first-run-5-second-start.png")
    check(m.off(password), "the PC switches off")
finally:
    shutil.rmtree(work, ignore_errors=True)
print("first run: %d failed" % failures)
sys.exit(1 if failures else 0)
