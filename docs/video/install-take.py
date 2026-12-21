#!/usr/bin/env python3
"""Film the installation of the dms ISO and the first start from the disk.

  docs/video/install-take.py ISO OUTDIR [--dry] [--until CUE]

QEMU runs in a window with 3D (the dms profile needs it) on a virtual X
screen of 1280x720, which ffmpeg records; the pointer and the keys come from
xdotool, as a person would use them. Each cue() notes when its line starts:
OUTDIR gets raw.mkv, cues.json (the format of the tour's dub.py: voice and
subtitles in Italian and English) and speed.json (the waits to play faster).
--dry records nothing and takes a picture at each line, in OUTDIR/rehearsal;
--until stops a few seconds after that line starts (to place the pointer).

Needs: Xvfb, xdotool, ImageMagick (import), ffmpeg, qemu-system-x86_64.
What the machine shows is in English and Italian (the live system is in
Italian); the demo computer is "manzolobox", password "demo".
"""
import json
import os
import re
import shutil
import signal
import subprocess
import sys
import time
from pathlib import Path

W, H = 1280, 720
DISPLAY = ":93"
HOSTNAME, PASSWORD, USER = "manzolobox", "demo", "manzolo"

TITLE = {"it": "Installare Manzolo Distro", "en": "Installing Manzolo Distro"}
CUES = [
    ("live", "Manzolo Distro, avviata dalla ISO in una macchina virtuale con un disco vuoto",
             "Manzolo Distro, started from the ISO in a virtual machine with an empty disk"),
    ("icon", "Per installarla sul disco c'è un'icona nel dock",
             "To install it on the disk there is an icon in the dock"),
    ("disks", "L'installatore mostra i dischi: quello da cui è partita non viene mai proposto",
              "The installer lists the disks: the one it started from is never offered"),
    ("form", "Si sceglie il disco, il nome del computer e la password: il pulsante si accende solo quando c'è tutto",
             "Choose the disk, the computer's name and the password: the button lights up only when all is there"),
    ("confirm", "Prima di cancellare il disco chiede conferma",
                "Before erasing the disk it asks to confirm"),
    ("copy", "Copia il sistema e installa l'avvio, per UEFI e per BIOS",
             "It copies the system and installs the boot loader, for UEFI and for BIOS"),
    ("done", "Finito: si spegne, si toglie la ISO e si riaccende",
             "Done: switch off, take out the ISO, switch on again"),
    ("boot", "Ora parte dal disco, con la finestra di accesso: si entra con la password scelta",
             "Now it starts from the disk, at the login window: in with the chosen password"),
    ("gone", "L'icona di installazione non c'è più: era solo della live",
             "The install icon is gone: it belonged to the live system"),
    ("term", "Il sistema gira dal disco, con il nome scelto",
             "The system runs from the disk, with the name chosen"),
]

# Where things are on the 1280x720 screen (found with --dry): the dock at
# the bottom, the installer window on the left half, its dialog in the middle.
AT = {
    "dock_install": (565, 683),
    "disk_vda": (340, 260),
    "name": (680, 334),
    "password": (680, 401),
    "again": (680, 441),
    "install": (907, 582),
    "erase": (880, 582),
    "poweroff": (900, 582),
    "dock_terminal": (590, 683),
    "login_password": (640, 427),   # the login window, in the middle
    "login_button": (738, 473),
}


def sh(*cmd, **kw):
    return subprocess.run(cmd, check=True, **kw)


class Take:
    def __init__(self, iso, out, dry, until=None):
        self.until = until
        self.iso, self.out, self.dry = Path(iso).resolve(), Path(out).resolve(), dry
        self.out.mkdir(parents=True, exist_ok=True)
        self.work = self.out / "work"
        self.work.mkdir(exist_ok=True)
        self.env = dict(os.environ, DISPLAY=DISPLAY, GDK_BACKEND="x11", NO_AT_BRIDGE="1")
        self.env.pop("WAYLAND_DISPLAY", None)
        self.procs = []
        self.t0 = None
        self.cues = []
        self.speed = []
        self.shots = 0

    # ---- the stage ---------------------------------------------------------
    def start_screen(self):
        p = subprocess.Popen(["Xvfb", DISPLAY, "-screen", "0", f"{W}x{H}x24", "-nolisten", "tcp"],
                             stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        self.procs.append(p)
        time.sleep(1.5)

    def qemu(self, live):
        args = ["qemu-system-x86_64", "-enable-kvm", "-cpu", "host", "-smp", "4", "-m", "4096",
                "-machine", "q35", "-drive", f"file={self.work / 'disk.img'},format=raw,if=virtio",
                "-nic", "user,model=virtio-net-pci", "-vga", "none", "-device", "virtio-vga-gl",
                "-device", "virtio-keyboard-pci", "-device", "virtio-tablet-pci",
                "-display", "gtk,gl=on,show-menubar=off",
                "-serial", f"file:{self.work / ('live' if live else 'disk')}.serial"]
        if live:
            args += ["-cdrom", str(self.iso)]
        q = subprocess.Popen(args, env=self.env, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        self.procs.append(q)
        # The window opens small; at 1280x720 the guest follows it.
        for _ in range(100):
            ids = subprocess.run(["xdotool", "search", "--class", "qemu"], env=self.env,
                                 capture_output=True, text=True).stdout.split()
            big = [i for i in ids if self.geometry(i)[0] > 100]
            if big:
                sh("xdotool", "windowsize", big[0], str(W), str(H), env=self.env)
                sh("xdotool", "windowmove", big[0], "0", "0", env=self.env)
                sh("xdotool", "windowfocus", big[0], env=self.env)
                return q
            time.sleep(0.3)
        sys.exit("the QEMU window did not open")

    def geometry(self, wid):
        out = subprocess.run(["xdotool", "getwindowgeometry", wid], env=self.env,
                             capture_output=True, text=True).stdout
        m = re.search(r"Geometry: (\d+)x(\d+)", out)
        return (int(m[1]), int(m[2])) if m else (0, 0)

    # ---- looking -----------------------------------------------------------
    def pixel(self, x, y):
        out = subprocess.run(["import", "-window", "root", "-crop", f"1x1+{x}+{y}", "-depth", "8", "txt:-"],
                             env=self.env, capture_output=True, text=True).stdout
        m = re.search(r"\((\d+),(\d+),(\d+)", out.splitlines()[-1] if out else "")
        return tuple(int(v) for v in m.groups()) if m else (0, 0, 0)

    def brightness(self):
        out = subprocess.run(["import", "-window", "root", "-resize", "64x36", "-colorspace", "gray",
                              "-format", "%[fx:mean]", "info:"], env=self.env, capture_output=True, text=True)
        try:
            return float(out.stdout.strip() or 0)
        except ValueError:
            return 0.0

    def wait(self, what, test, timeout):
        end = time.time() + timeout
        while time.time() < end:
            if test():
                return
            time.sleep(1)
        self.shot(f"timeout-{what}")
        sys.exit(f"waited {timeout} s for: {what}")

    def wait_desktop(self, timeout=240):
        # The wallpaper lights the screen; the dock comes a little after.
        self.wait("the desktop", lambda: self.brightness() > 0.2, timeout)
        time.sleep(7)

    def shot(self, name):
        d = self.out / "rehearsal"
        d.mkdir(exist_ok=True)
        self.shots += 1
        subprocess.run(["import", "-window", "root", str(d / f"{self.shots:02d}-{name}.png")], env=self.env)

    # ---- acting ------------------------------------------------------------
    def now(self):
        return time.time() - self.t0 if self.t0 else 0.0

    def cue(self, cid):
        it, en = next((c[1], c[2]) for c in CUES if c[0] == cid)
        if self.cues:
            self.cues[-1]["end"] = round(self.now(), 3)
        self.cues.append({"id": cid, "start": round(self.now(), 3), "end": None, "it": it, "en": en, "top": False})
        print(f"[{self.now():6.1f}] {cid}", flush=True)
        if self.dry:
            self.shot(cid)
        if self.until == cid:
            time.sleep(4)
            self.shot(cid + "-later")
            raise SystemExit(0)

    def read_time(self):
        """Let the last line be read: ~14 characters a second, 3.5 s at least."""
        c = self.cues[-1]
        need = max(3.5, max(len(c["it"]), len(c["en"])) / 14)
        left = c["start"] + need - self.now()
        if left > 0:
            time.sleep(left)

    def move(self, x, y, seconds=0.7):
        out = subprocess.run(["xdotool", "getmouselocation"], env=self.env, capture_output=True, text=True).stdout
        m = re.search(r"x:(\d+) y:(\d+)", out)
        x0, y0 = (int(m[1]), int(m[2])) if m else (W // 2, H // 2)
        steps = max(8, int(seconds * 40))
        for i in range(1, steps + 1):
            t = i / steps
            e = t * t * (3 - 2 * t)          # ease in and out
            subprocess.run(["xdotool", "mousemove", str(round(x0 + (x - x0) * e)), str(round(y0 + (y - y0) * e))],
                           env=self.env)
            time.sleep(seconds / steps)

    def click(self, where, pause=0.35):
        self.move(*AT[where])
        time.sleep(pause)
        sh("xdotool", "click", "1", env=self.env)

    def keys(self, *names):
        for n in names:
            sh("xdotool", "key", "--delay", "80", n, env=self.env)
            time.sleep(0.08)

    # The guest's keyboard is Italian; xdotool presses keys by position, so the
    # few symbols needed are pressed where they are on an Italian keyboard.
    IT = {"/": "shift+7", " ": "space", "-": "slash", "\n": "Return", ".": "period"}

    def type(self, text, per_key=0.11):
        for ch in text:
            sh("xdotool", "key", self.IT.get(ch, ch), env=self.env)
            time.sleep(per_key)

    def fast(self, factor):
        """From now on the wait plays faster, until slow()."""
        self.speed.append([round(self.now(), 3), None, factor])

    def slow(self):
        self.speed[-1][1] = round(self.now(), 3)

    # ---- the recording -----------------------------------------------------
    def record(self):
        if self.dry:
            self.t0 = time.time()
            return
        self.ffmpeg = subprocess.Popen(
            ["ffmpeg", "-y", "-loglevel", "error", "-f", "x11grab", "-draw_mouse", "0", "-video_size", f"{W}x{H}",
             "-framerate", "30", "-i", DISPLAY, "-c:v", "h264_nvenc", "-preset", "p5", "-cq", "18",
             "-pix_fmt", "yuv420p", str(self.out / "raw.mkv")],
            env=self.env, stdin=subprocess.PIPE)
        time.sleep(0.5)
        self.t0 = time.time()

    def stop(self):
        if self.cues and self.cues[-1]["end"] is None:
            self.cues[-1]["end"] = round(self.now(), 3)
        if not self.dry and getattr(self, "ffmpeg", None):
            self.ffmpeg.communicate(b"q", timeout=30)
        for p in reversed(self.procs):
            if p.poll() is None:
                p.send_signal(signal.SIGTERM)
                try:
                    p.wait(10)
                except subprocess.TimeoutExpired:
                    p.kill()
        clip = self.out.name
        (self.out / "cues.json").write_text(json.dumps(
            {"clip": clip, "title": TITLE, "lab": None, "series": "manzolo-distro", "order": 1,
             "cues": self.cues}, ensure_ascii=False, indent=2))
        (self.out / "speed.json").write_text(json.dumps(self.speed))

    # ---- the script --------------------------------------------------------
    def run(self):
        disk = self.work / "disk.img"
        if disk.exists():
            disk.unlink()
        with open(disk, "wb") as f:
            f.truncate(20 << 30)
        self.start_screen()
        live = self.qemu(live=True)
        self.move(900, 300, 0.1)
        self.wait_desktop()
        self.record()

        self.cue("live")
        self.move(700, 360, 1.5)
        self.read_time()

        self.cue("icon")
        self.move(*AT["dock_install"], 1.2)
        time.sleep(1.5)
        self.click("dock_install")
        time.sleep(4)
        self.read_time()

        self.cue("disks")
        self.move(AT["disk_vda"][0] + 60, AT["disk_vda"][1], 1.0)
        time.sleep(1)
        self.read_time()

        self.cue("form")
        self.click("disk_vda")
        time.sleep(0.6)
        self.click("name")
        self.keys("ctrl+a", "BackSpace")
        self.type(HOSTNAME)
        self.click("password")
        self.type(PASSWORD)
        self.click("again")
        self.type(PASSWORD)
        self.move(*AT["install"], 0.9)
        time.sleep(1)
        self.read_time()

        self.cue("confirm")
        self.click("install")
        time.sleep(2)
        self.move(*AT["erase"], 1.0)
        time.sleep(1.2)
        self.read_time()
        self.click("erase")

        self.cue("copy")
        self.read_time()
        self.fast(8)
        # The end: the "Switch off now" button, blue, where the hint was.
        self.wait("the end of the installation",
                  lambda: (lambda r, g, b: b > 150 and b > r + 60)(*self.pixel(*AT["poweroff"])), 900)
        self.slow()
        time.sleep(1)

        self.cue("done")
        time.sleep(1.5)
        self.click("poweroff")
        self.wait("the live system to switch off", lambda: live.poll() is not None, 120)
        time.sleep(1)

        # The live medium taken out: the same disk, alone.
        self.fast(4)
        self.qemu(live=False)
        # The login window: the system is up (the serial console asks for a
        # login), then the window lights the screen. One person, so no list:
        # the password field has the keyboard already.
        serial = self.work / "disk.serial"
        self.wait("the system up", lambda: serial.exists() and b"login:" in serial.read_bytes(), 180)
        self.wait("the login window", lambda: self.brightness() > 0.05, 90)
        time.sleep(3)
        self.slow()
        self.cue("boot")
        self.move(*AT["login_password"], 1.2)
        time.sleep(1.5)
        self.type(PASSWORD, 0.25)
        time.sleep(0.6)
        self.move(*AT["login_button"], 0.8)
        time.sleep(0.4)
        self.keys("Return")
        self.fast(3)
        self.wait_desktop()
        self.slow()
        self.read_time()

        self.cue("gone")
        self.move(AT["dock_install"][0] - 60, AT["dock_install"][1], 1.2)
        self.move(AT["dock_install"][0] + 200, AT["dock_install"][1], 2.0)
        self.read_time()

        self.cue("term")
        self.click("dock_terminal")
        time.sleep(3)
        self.type("findmnt /\n")
        time.sleep(0.8)
        self.type("hostname\n")
        time.sleep(1)
        self.read_time()
        time.sleep(2)
        if self.dry:
            self.shot("end")


def main():
    argv = sys.argv[1:]
    until = None
    if "--until" in argv:
        i = argv.index("--until")
        until = argv[i + 1]
        del argv[i:i + 2]
    args = [a for a in argv if not a.startswith("--")]
    if len(args) != 2:
        sys.exit(__doc__)
    for tool in ("Xvfb", "xdotool", "import", "ffmpeg", "qemu-system-x86_64"):
        if not shutil.which(tool):
            sys.exit(f"{tool} is missing")
    take = Take(args[0], args[1], "--dry" in sys.argv, until)
    try:
        take.run()
    finally:
        take.stop()
    print("->", take.out)


if __name__ == "__main__":
    main()
