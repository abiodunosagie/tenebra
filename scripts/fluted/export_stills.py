"""Put every Fluted Glass still in ~/Pictures, cropped to the shape of the Mac's screen.

The macOS photo screen saver fits a whole picture on the screen, so a 16:9 picture on a 16:10
MacBook screen gets black bars top and bottom. Cropping the middle to the screen's shape fills it,
the same crop the desktop already uses ("Fill Screen").

    python3 -I export_stills.py [screen_width screen_height]
"""
import json
import subprocess
import sys
from pathlib import Path

from PIL import Image

LIB = Path.home() / "Library/Application Support/Tenebra/Library"
OUT = Path.home() / "Pictures/Tenebra Fluted Glass"


def main_screen():
    out = subprocess.run(["system_profiler", "SPDisplaysDataType"], capture_output=True, text=True).stdout
    for line in out.splitlines():
        if "Resolution:" in line:
            w, _, h = line.split(":")[1].split()[:3]
            return int(w), int(h)
    return 16, 10


def main():
    sw, sh = (int(sys.argv[1]), int(sys.argv[2])) if len(sys.argv) > 2 else main_screen()
    OUT.mkdir(parents=True, exist_ok=True)
    for old in OUT.glob("*.jpg"):
        old.unlink()
    n = 0
    for d in sorted(LIB.glob("fluted-deep-*")):
        meta, pic = d / "meta.json", d / "wallpaper.jpg"
        if d.name.startswith("fluted-deep-motion-") or not (meta.exists() and pic.exists()):
            continue
        title = json.loads(meta.read_text())["title"].replace("/", "-")
        img = Image.open(pic)
        w, h = img.size
        if w / h > sw / sh:
            cw = round(h * sw / sh)
            box = ((w - cw) // 2, 0, (w - cw) // 2 + cw, h)
        else:
            ch = round(w * sh / sw)
            box = (0, (h - ch) // 2, w, (h - ch) // 2 + ch)
        img.crop(box).save(OUT / f"{title}.jpg", quality=93, subsampling=0)
        n += 1
    print(f"{n} stills cropped to {sw}:{sh} in {OUT}")


if __name__ == "__main__":
    main()
