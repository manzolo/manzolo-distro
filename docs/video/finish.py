#!/usr/bin/env python3
"""Make the video from a take of install-take.py.

  docs/video/finish.py OUTDIR cut       raw.mkv -> cut.mkv: the waits in speed.json
                                        played faster, with "▶▶ 8×" on screen;
                                        cues.json moved to the new times
                                        (the take's own kept in cues.raw.json)
  docs/video/finish.py OUTDIR music     after the tour's dub.py: Satie under the
                                        voice of <clip>.voice.{it,en}-burned.mp4
                                        -> <clip>.{it,en}.mp4

Music: Erik Satie, Gymnopédie n. 1 (public domain), the file the tour uses.
"""
import json
import subprocess
import sys
from pathlib import Path

MUSIC = Path.home() / "Workspaces/qemu/qemu-iso-lab/artifacts/tour/music/satie-gymnopedie-1.ogg"
FONT = "/usr/share/fonts/truetype/dejavu/DejaVuSans-Bold.ttf"


def run(cmd):
    r = subprocess.run(cmd, capture_output=True, text=True)
    if r.returncode:
        sys.exit(f"✗ {cmd[0]}: {r.stderr[-1500:]}")
    return r.stdout


def duration(path):
    return float(run(["ffprobe", "-v", "error", "-show_entries", "format=duration", "-of", "csv=p=0", str(path)]))


def cut(out):
    raw = out / "raw.mkv"
    end = duration(raw)
    speed = [(a, b if b is not None else end, f) for a, b, f in json.loads((out / "speed.json").read_text())]
    # Pieces at normal speed between the fast ones.
    pieces, t = [], 0.0
    for a, b, f in sorted(speed):
        if a > t:
            pieces.append((t, a, 1))
        pieces.append((a, b, f))
        t = b
    if t < end:
        pieces.append((t, end, 1))

    def moved(x):
        """A time of the take, on the cut."""
        y = 0.0
        for a, b, f in pieces:
            if x >= b:
                y += (b - a) / f
            else:
                return y + max(0.0, x - a) / f
        return y

    parts, labels = [], []
    for i, (a, b, f) in enumerate(pieces):
        chain = f"[0:v]trim={a:.3f}:{b:.3f},setpts=(PTS-STARTPTS)/{f}"
        if f > 1:
            chain += (f",drawtext=fontfile={FONT}:text='▶▶ {f}×':fontsize=34:fontcolor=white"
                      ":box=1:boxcolor=black@0.55:boxborderw=12:x=w-tw-28:y=60")
        parts.append(chain + f",fps=30[v{i}]")
        labels.append(f"[v{i}]")
    graph = ";".join(parts) + ";" + "".join(labels) + f"concat=n={len(pieces)}:v=1:a=0[v]"
    run(["ffmpeg", "-y", "-loglevel", "error", "-i", str(raw), "-filter_complex", graph, "-map", "[v]",
         "-c:v", "h264_nvenc", "-preset", "p5", "-cq", "19", "-pix_fmt", "yuv420p", str(out / "cut.mkv")])

    cues_path, raw_cues = out / "cues.json", out / "cues.raw.json"
    if not raw_cues.exists():
        raw_cues.write_text(cues_path.read_text())
    data = json.loads(raw_cues.read_text())
    for c in data["cues"]:
        c["start"] = round(moved(c["start"]), 3)
        c["end"] = round(moved(c["end"]), 3) if c.get("end") is not None else None
    cues_path.write_text(json.dumps(data, ensure_ascii=False, indent=2))
    print(f"cut.mkv: {duration(out / 'cut.mkv'):.1f} s (the take: {end:.1f} s)")


def music(out):
    clip = json.loads((out / "cues.json").read_text())["clip"]
    for lang in ("it", "en"):
        src = out / f"{clip}.voice.{lang}-burned.mp4"
        dst = out / f"{clip}.{lang}.mp4"
        length = duration(src)
        # Quiet, looped, faded in and out, and lower still while the voice speaks.
        graph = (f"[1:a]volume=0.22,afade=t=in:d=2,afade=t=out:st={max(0, length - 3):.2f}:d=3[m];"
                 "[0:a]asplit=2[v][key];"
                 "[m][key]sidechaincompress=threshold=0.02:ratio=6:attack=30:release=600[duck];"
                 "[v][duck]amix=inputs=2:duration=first:normalize=0[a]")
        run(["ffmpeg", "-y", "-loglevel", "error", "-i", str(src), "-stream_loop", "-1", "-i", str(MUSIC),
             "-filter_complex", graph, "-map", "0:v", "-map", "[a]", "-c:v", "copy", "-c:a", "aac",
             "-b:a", "160k", "-t", f"{length:.3f}", "-movflags", "+faststart", str(dst)])
        print(f"{dst.name}: {length:.1f} s")


def main():
    if len(sys.argv) != 3 or sys.argv[2] not in ("cut", "music"):
        sys.exit(__doc__)
    out = Path(sys.argv[1]).resolve()
    {"cut": cut, "music": music}[sys.argv[2]](out)


if __name__ == "__main__":
    main()
