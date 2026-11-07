"""Deep Fluted Glass: dark wallpapers made to match the owner's reference picture.

The reference is a pane of straight reeded glass in front of soft, out-of-focus light: a warm
grey glow in the top left, a deep teal wash, near-black below, and one band of orange rising to
the right. Each rib is a small cylindrical lens that shows a flipped, widened slice of the light
behind it, so the band breaks into soft stepped stripes. There are no curved or wavy shapes:
the ribs are straight and every edge of the light is soft on both sides.

Dark only. Variants change the colours, the angle and height of the band, the rib count and
which side the glow is on; never the shape family.

    python3 -I deep.py list
    python3 -I deep.py still <index> <out.jpg> [width height]
    python3 -I deep.py video <index> <out.mp4> [width height seconds fps]
"""
import math
import subprocess
import sys
from dataclasses import dataclass

import numpy as np
from PIL import Image
from scipy.ndimage import map_coordinates

TAU = 2 * math.pi


def rgb(h):
    return np.array([int(h[i:i + 2], 16) / 255 for i in (0, 2, 4)])


@dataclass(frozen=True)
class Palette:
    name: str
    base: str      # the near-black backdrop
    glow: str      # the soft, desaturated light in the top corner
    wash: str      # the deep cool tint over the upper half
    band: str      # the band of light
    haze: str      # the faint warm haze in the far top corner


# Each pairs a cool, deep wash with a warm or bright band, as the reference does.
PALETTES = [
    Palette("Ember", "07090B", "6A6559", "0C2C36", "FF4A12", "3A2418"),
    Palette("Copper", "08090A", "62605A", "0A2A30", "E8782A", "3A2A1C"),
    Palette("Crimson", "07080B", "5A5A62", "121E36", "F2262A", "361A1C"),
    Palette("Gold", "07090A", "666456", "0B2A26", "FFB22E", "383020"),
    Palette("Cobalt", "06070B", "5E5A52", "2A1C14", "2F6BFF", "182236"),
    Palette("Magenta", "08060B", "5C5866", "16123A", "F0308C", "301A2A"),
    Palette("Emerald", "06090A", "5A6060", "131A36", "16D07E", "1C2C26"),
    Palette("Ice", "07080A", "66686C", "16191E", "9FE4FF", "202830"),
    Palette("Violet", "07070B", "5E6066", "0B2830", "A04CFF", "261C36"),
    Palette("Rose", "09070A", "686266", "141E2C", "FF5C7A", "361E24"),
]


@dataclass(frozen=True)
class Variant:
    index: int
    palette: Palette
    ribs: int          # ribs across a 16:9 width; wider screens get more, so ribs keep their size
    start: tuple       # the band's lower end (x, y), in 0..1 of the frame
    end: tuple         # the band's upper end
    mirror: bool       # glow top right and band rising to the left
    look: str

    @property
    def title(self):
        return f"{self.palette.name} {self.look}"

    @property
    def slug(self):
        return f"{self.palette.name}-{self.look}".lower()


# Five band settings per palette: the reference itself, a steeper one, a lower one, a higher one,
# and the mirror. Rib counts stay near the reference's (about 60 across).
LOOKS = [
    ("Rise", 62, (0.30, 1.06), (1.04, 0.20), False),
    ("Steep", 58, (0.46, 1.08), (0.98, 0.02), False),
    ("Low", 66, (0.22, 1.10), (1.06, 0.48), False),
    ("High", 60, (0.12, 0.96), (0.94, 0.02), False),
    ("Mirror", 64, (0.30, 1.06), (1.04, 0.20), True),
]


def variants():
    out = []
    for p in PALETTES:
        for look, ribs, start, end, mirror in LOOKS:
            out.append(Variant(len(out), p, ribs, start, end, mirror, look))
    return out


# ---------------------------------------------------------------- the light behind the glass

def gauss(x, y, cx, cy, sx, sy):
    return np.exp(-(((x - cx) / sx) ** 2 + ((y - cy) / sy) ** 2))


def smooth(t):
    t = np.clip(t, 0, 1)
    return t * t * (3 - 2 * t)


def scene(v, x, y, phase):
    """Colour of the out-of-focus light at (x, y) in frame units. `phase` (0..1) moves the light
    slowly for the loops; every movement is a whole cycle, so a loop ends where it began."""
    if v.mirror:
        x = 1 - x
    s, c = math.sin(TAU * phase), math.cos(TAU * phase)
    p = v.palette
    col = np.empty(x.shape + (3,))
    col[:] = rgb(p.base)
    col += gauss(x, y, 0.06 + 0.03 * s, -0.10, 0.17, 0.30)[..., None] * rgb(p.glow) * 0.95
    col += gauss(x, y, 0.30 + 0.04 * c, 0.05, 0.48, 0.42)[..., None] * rgb(p.wash) * 0.55
    col += gauss(x, y, 0.98, -0.02, 0.22, 0.30)[..., None] * rgb(p.haze) * 0.6
    # The band: distance across a line. Its core fades softly to both sides, more slowly on the
    # lower right (the light spills down), and it dims towards its lower end.
    (ax, ay), (bx, by) = v.start, v.end
    dx = 0.045 * s
    ax, bx, by = ax + dx, bx + dx, by + 0.03 * c
    nx, ny = by - ay, -(bx - ax)
    n = math.hypot(nx, ny)
    d = (x - ax) * nx / n + (y - ay) * ny / n - 0.05
    width = np.where(d < 0, 0.045, 0.11)
    band = np.exp(-(d / width) ** 2)
    along = ((x - ax) * (bx - ax) + (y - ay) * (by - ay)) / ((bx - ax) ** 2 + (by - ay) ** 2)
    band *= 0.15 + 0.85 * smooth((along - 0.05) / 0.5)
    col *= 1 - 0.6 * np.clip(band, 0, 1)[..., None]   # the band covers the wash, keeping its colour clean
    col += band[..., None] * rgb(p.band) * 0.8
    return col


# ---------------------------------------------------------------- the glass

def render(v, width, height, phase=0.0, grain=0.006, seed=0):
    """One frame. The scene is sampled on a coarse grid (it is smooth), then each output column
    looks through its rib: a flipped slice 2.4 times as wide as the rib, with the rib darker at
    its seams and a faint highlight on its left edge."""
    gw, gh = 1600, 900
    gx = np.linspace(-0.6, 1.6, gw)[None, :]
    gy = np.linspace(-0.1, 1.1, gh)[:, None]
    grid = scene(v, np.broadcast_to(gx, (gh, gw)), np.broadcast_to(gy, (gh, gw)), phase)

    ribs = v.ribs * (width / height) / (16 / 9)
    rib = width / ribs
    xs = np.arange(width, dtype=np.float64) + 0.5
    k = np.floor(xs / rib)
    u = xs / rib - k
    xsrc = ((k + 0.5) * rib + (u - 0.5) * rib * -2.4) / width
    sin = np.clip(np.sin(np.pi * u), 0, 1)
    shade = 0.80 + 0.20 * sin ** 0.6
    edge = np.exp(-((u - 0.06) / 0.03) ** 2)

    out = np.empty((height, width, 3), np.float32)
    rng = np.random.default_rng(seed)
    gxi = np.broadcast_to((xsrc + 0.6) / 2.2 * (gw - 1), (1, width))
    for y0 in range(0, height, 360):
        y1 = min(height, y0 + 360)
        yr = (np.arange(y0, y1, dtype=np.float64) + 0.5) / height
        gyi = np.broadcast_to(((yr + 0.1) / 1.2 * (gh - 1))[:, None], (y1 - y0, width))
        gxb = np.broadcast_to(gxi, (y1 - y0, width))
        block = np.stack([map_coordinates(grid[..., ch], [gyi, gxb], order=1, mode="nearest") for ch in range(3)], -1)
        block *= shade[None, :, None]
        block += (edge[None, :] * (0.012 + block.mean(-1) * 0.08))[..., None]
        block = 1 - np.exp(-block * 1.6)
        block = np.clip(block, 0, 1) ** (1 / 1.12)
        if grain:
            block += rng.normal(0, grain, block.shape)
        out[y0:y1] = block
    return out


def save_still(v, path, width, height):
    img = render(v, width, height, seed=v.index)
    Image.fromarray(np.clip(img * 255 + 0.5, 0, 255).astype(np.uint8)).save(
        path, quality=93, subsampling=0, optimize=True)


def save_video(v, path, width, height, seconds, fps, step=3):
    """A seamless loop: the light drifts one full cycle behind fixed glass. Every `step`-th frame
    is rendered and the frames between are blended; the last blends into the first. 10-bit HEVC,
    tagged hvc1 for WebKit."""
    frames = int(seconds * fps)
    keys = frames // step
    ff = subprocess.Popen([
        "ffmpeg", "-hide_banner", "-loglevel", "error", "-y",
        "-f", "rawvideo", "-pix_fmt", "rgb48le", "-s", f"{width}x{height}", "-r", str(fps), "-i", "-",
        "-c:v", "hevc_videotoolbox", "-profile:v", "main10", "-pix_fmt", "p010le",
        "-b:v", "40M", "-maxrate", "60M", "-tag:v", "hvc1", "-movflags", "+faststart", path,
    ], stdin=subprocess.PIPE)

    def key(k):
        return render(v, width, height, phase=(k % keys) / keys, grain=0.0025, seed=k)

    def write(img):
        ff.stdin.write(np.clip(img * 65535 + 0.5, 0, 65535).astype("<u2").tobytes())

    first = current = key(0)
    for k in range(keys):
        nxt = first if k == keys - 1 else key(k + 1)
        for j in range(step):
            a = j / step
            write(current if j == 0 else current * (1 - a) + nxt * a)
        current = nxt
    ff.stdin.close()
    if ff.wait() != 0:
        raise SystemExit(f"ffmpeg failed for {path}")


if __name__ == "__main__":
    cmd = sys.argv[1]
    vs = variants()
    if cmd == "list":
        for v in vs:
            print(v.index, v.title, v.slug)
    elif cmd == "still":
        w, h = (int(sys.argv[4]), int(sys.argv[5])) if len(sys.argv) > 5 else (7680, 4320)
        save_still(vs[int(sys.argv[2])], sys.argv[3], w, h)
    elif cmd == "video":
        w, h, secs, fps = (int(sys.argv[4]), int(sys.argv[5]), float(sys.argv[6]), int(sys.argv[7])) \
            if len(sys.argv) > 7 else (7680, 4320, 40, 24)
        save_video(vs[int(sys.argv[2])], sys.argv[3], w, h, secs, fps)
