"""Fluted glass wallpapers for Tenebra.

A pane of reeded (fluted) glass stands in front of soft coloured light. Each vertical rib is a
small cylindrical lens: it shows a flipped, widened slice of the light behind it, so smooth
glows break into the stepped stripes of the reference picture. Everything here is computed,
nothing is downloaded.

    python3 -I fluted.py list
    python3 -I fluted.py still <index> <out_dir> [width height]
    python3 -I fluted.py video <index> <out.mp4> [width height seconds fps]

Each still is rendered twice, for dark mode and for light mode. Videos loop seamlessly: every
movement is a whole number of cycles over the loop, so the last frame runs into the first.
"""
import math
import subprocess
import sys
from dataclasses import dataclass, field

import numpy as np
from PIL import Image
from scipy.ndimage import map_coordinates

TAU = 2 * math.pi


# ---------------------------------------------------------------- palettes

@dataclass(frozen=True)
class Palette:
    name: str
    base: tuple            # the dark backdrop
    glow: tuple            # the soft light in one corner
    wash: tuple            # a broad tint over part of the frame
    band: tuple            # the main band of light
    band2: tuple           # a second light, for twin layouts
    paper: tuple           # the light-mode backdrop
    ink: tuple             # the light-mode band colour


def rgb(h):
    return tuple(int(h[i:i + 2], 16) / 255 for i in (0, 2, 4))


PALETTES = [
    Palette("Ember", rgb("090C0F"), rgb("5A5850"), rgb("0B2A33"), rgb("FF3D08"), rgb("FF9A3C"), rgb("F2EEE8"), rgb("E8582A")),
    Palette("Cobalt", rgb("05070F"), rgb("3B4A66"), rgb("0A1840"), rgb("2F6BFF"), rgb("7FD4FF"), rgb("EDF1F7"), rgb("3D74E8")),
    Palette("Violet", rgb("08060F"), rgb("4B3D60"), rgb("1E0B3A"), rgb("B13BFF"), rgb("FF5FA8"), rgb("F2EEF6"), rgb("9A55E0")),
    Palette("Jade", rgb("040B09"), rgb("3E5550"), rgb("06291F"), rgb("19D38A"), rgb("B6F05A"), rgb("ECF3EF"), rgb("2FAE7A")),
    Palette("Rose", rgb("0E0609"), rgb("5E4248"), rgb("33101E"), rgb("FF3F6E"), rgb("FFB0C2"), rgb("F6EEF0"), rgb("E25A7E")),
    Palette("Amber", rgb("0B0905"), rgb("5C5440"), rgb("2A1E08"), rgb("FFB020"), rgb("FFE27A"), rgb("F5F0E4"), rgb("E09A2A")),
    Palette("Aurora", rgb("04080C"), rgb("3A5560"), rgb("082A2E"), rgb("2AF0C0"), rgb("A25CFF"), rgb("ECF3F4"), rgb("2CB8A0")),
    Palette("Crimson", rgb("0A0405"), rgb("4E3C3C"), rgb("2A0608"), rgb("FF1E1E"), rgb("FF7A3A"), rgb("F4EDEC"), rgb("D93A36")),
    Palette("Lagoon", rgb("03090C"), rgb("365A64"), rgb("04263A"), rgb("12C8FF"), rgb("45FFD8"), rgb("EAF3F6"), rgb("2A9CCB")),
    Palette("Graphite", rgb("08090A"), rgb("6A6C70"), rgb("17191C"), rgb("D8DCE2"), rgb("8E97A3"), rgb("F1F1F2"), rgb("7A8088")),
]


# ---------------------------------------------------------------- layouts (the light behind the glass)

def gauss(x, y, cx, cy, sx, sy):
    return np.exp(-(((x - cx) / sx) ** 2 + ((y - cy) / sy) ** 2))


def line_distance(x, y, ax, ay, bx, by):
    nx, ny = by - ay, -(bx - ax)
    n = math.hypot(nx, ny)
    return (x - ax) * nx / n + (y - ay) * ny / n


def soft_band(d, width, tail):
    """A band with a bright core and a long fall-off on one side, like the reference."""
    core = np.exp(-((d - width * 0.8) / width) ** 2)
    t = np.clip(d, 0, None)
    return np.clip(0.85 * core + 0.5 * np.exp(-t / tail) * (d > 0), 0, 1.2)


def smooth(t):
    t = np.clip(t, 0, 1)
    return t * t * (3 - 2 * t)


def layout_masks(kind, x, y, phase, tilt):
    """Returns (glow, wash, band, band2) masks in 0..1 for a layout. `phase` (0..1) drives the
    slow motion of videos; stills use 0. `tilt` varies each variant a little."""
    s, c = math.sin(TAU * phase), math.cos(TAU * phase)
    glow = gauss(x, y, 0.10 + 0.04 * s, -0.05, 0.17, 0.32)
    wash = gauss(x, y, 0.30 + 0.05 * c, 0.15, 0.45, 0.36)
    band2 = np.zeros_like(x)
    if kind == "Rise":           # one band rising to the right
        d = line_distance(x, y, 0.28 + tilt + 0.05 * s, 1.05, 1.02 + tilt + 0.05 * s, 0.22 - 0.04 * c)
        band = soft_band(d, 0.07, 0.15) * smooth((x - 0.22) / 0.35)
    elif kind == "Fall":         # a band falling to the right
        d = line_distance(x, y, 1.02 - tilt - 0.05 * s, 1.05, 0.20 - tilt - 0.05 * s, 0.10 + 0.04 * c)
        band = soft_band(d, 0.07, 0.15) * smooth((0.85 - x) / 0.35)
        glow = gauss(x, y, 0.92 - 0.04 * s, -0.05, 0.17, 0.32)
    elif kind == "Arc":          # a curved band, the edge of a large circle below the frame
        r = np.hypot(x - (0.5 + tilt + 0.06 * s), (y - 1.55) * 0.9)
        band = soft_band(1.15 + 0.03 * c - r, 0.06, 0.18)
    elif kind == "Wave":         # a band that bends like a slow wave
        yy = 0.62 + 0.13 * np.sin(TAU * (x * 0.9 + phase) + tilt * 9)
        band = soft_band(y - yy, 0.06, 0.16)
    elif kind == "Bloom":        # a low sun behind the glass
        band = gauss(x, y, 0.62 + tilt + 0.05 * s, 0.78 + 0.03 * c, 0.20, 0.24) ** 0.9
        band2 = gauss(x, y, 0.62 + tilt + 0.05 * s, 0.78 + 0.03 * c, 0.42, 0.55) * 0.35
    elif kind == "Horizon":      # a glow along the lower third
        band = soft_band(y - (0.70 + 0.03 * s), 0.05, 0.22) * (0.75 + 0.25 * np.cos(TAU * (x - 0.5 + 0.1 * c)))
    elif kind == "Twin":         # two bands of two colours
        d1 = line_distance(x, y, 0.15 + tilt + 0.04 * s, 1.05, 0.85 + tilt + 0.04 * s, 0.05)
        d2 = line_distance(x, y, 0.45 + tilt - 0.04 * s, 1.05, 1.15 + tilt - 0.04 * s, 0.05)
        band = soft_band(d1, 0.05, 0.08) * smooth((x - 0.1) / 0.3)
        band2 = soft_band(d2, 0.05, 0.10) * smooth((x - 0.35) / 0.3)
    else:                        # "Corner": a flare from the lower right corner
        band = gauss(x, y, 0.92 + 0.03 * s, 0.98 + 0.03 * c, 0.50, 0.46) ** 1.4
        band2 = gauss(x, y, 0.98, 1.0, 0.22, 0.22) * 0.8
    return glow, wash, band, band2


LAYOUTS = ["Rise", "Arc", "Wave", "Bloom", "Horizon", "Twin", "Fall", "Corner"]


# ---------------------------------------------------------------- glass

@dataclass(frozen=True)
class Glass:
    name: str
    ribs: int              # ribs across the width
    mag: float             # how much each rib widens (negative flips) the slice behind it
    profile: str           # "round" | "prism" | "wavy" | "slant" | "double"


GLASSES = [
    Glass("reeded", 46, -2.4, "round"),
    Glass("fine", 86, -2.0, "round"),
    Glass("wide", 26, -2.8, "round"),
    Glass("prism", 40, 2.2, "prism"),
    Glass("wavy", 44, -2.2, "wavy"),
    Glass("slant", 50, -2.3, "slant"),
    Glass("double", 34, -1.8, "double"),
]


# ---------------------------------------------------------------- variants

@dataclass(frozen=True)
class Variant:
    index: int
    palette: Palette
    layout: str
    glass: Glass
    tilt: float

    @property
    def title(self):
        return f"{self.palette.name} {self.layout}"

    @property
    def slug(self):
        return f"{self.palette.name}-{self.layout}-{self.glass.name}".lower()


def variants():
    """50 stills: every palette with five layouts, the glass changing from one to the next, so
    no two share both their colours and their shape."""
    out = []
    i = 0
    for p_i, p in enumerate(PALETTES):
        for k in range(5):
            layout = LAYOUTS[(p_i * 3 + k) % len(LAYOUTS)]
            glass = GLASSES[(p_i * 2 + k) % len(GLASSES)]
            tilt = ((p_i * 7 + k * 3) % 9 - 4) * 0.02
            out.append(Variant(i, p, layout, glass, tilt))
            i += 1
    return out


# The moving loops: picked from the stills, so each has a matching still.
VIDEO_PICKS = [0, 7, 13, 22, 31, 44]


# ---------------------------------------------------------------- rendering

def column_map(width, height, glass, y_rows):
    """For each output pixel: where (in 0..1 scene x) the glass makes it look, plus the rib shade
    and edge highlight. Rows are needed only by the wavy and slanted profiles."""
    rib = width / glass.ribs
    xs = np.arange(width, dtype=np.float64)[None, :]
    ys = y_rows[:, None]
    if glass.profile == "wavy":
        xs = xs + rib * 0.35 * np.sin(TAU * ys * 2.2)
    elif glass.profile == "slant":
        xs = xs + ys * height * 0.18
    k = np.floor(xs / rib)
    u = xs / rib - k
    if glass.profile == "double":
        u2 = (u * 2) % 1
        center = (k + (np.floor(u * 2) + 0.5) / 2) * rib
        xsrc = center + (u2 - 0.5) * (rib / 2) * glass.mag * 1.6
        u_shade = u2
    elif glass.profile == "prism":
        xsrc = (k + 0.5) * rib + (u - 0.5) * rib * glass.mag
        u_shade = u
    else:
        xsrc = (k + 0.5) * rib + (u - 0.5) * rib * glass.mag
        u_shade = u
    sin = np.clip(np.sin(np.pi * u_shade), 0, 1)
    if glass.profile == "prism":
        shade = 0.70 + 0.30 * u_shade                     # a flat facet lit from one side
    else:
        shade = 0.72 + 0.28 * sin ** 0.7
    edge = np.exp(-((u_shade - 0.05) / 0.025) ** 2)
    lift = 0.012 * sin                                     # the lens lifts the image a touch
    return xsrc / width, shade, edge, lift


def scene_grid(v, phase, gw, gh, dark):
    """The light behind the glass, on a coarse grid covering x in [-0.6, 1.6] and y in [-0.1, 1.1]
    (the glass looks a little outside the frame). It is smooth, so the full frame samples it."""
    gx = np.linspace(-0.6, 1.6, gw)[None, :]
    gy = np.linspace(-0.1, 1.1, gh)[:, None]
    x = np.broadcast_to(gx, (gh, gw))
    y = np.broadcast_to(gy, (gh, gw))
    glow, wash, band, band2 = layout_masks(v.layout, x, y, phase, v.tilt)
    p = v.palette
    if dark:
        c = np.empty((gh, gw, 3))
        c[:] = p.base
        c += glow[..., None] * np.array(p.glow) * 0.75
        c += wash[..., None] * np.array(p.wash) * 0.9
        c += band[..., None] * np.array(p.band) * 0.95
        c += band2[..., None] * np.array(p.band2) * 0.7
    else:
        # Light mode: pale paper, the light shows as a soft tint of the palette's ink.
        paper = np.array(p.paper)
        ink = np.array(p.ink)
        c = np.empty((gh, gw, 3))
        c[:] = paper
        c = c * (1 - 0.06 * glow[..., None]) + 0.06 * glow[..., None]
        mix = np.clip(0.75 * band + 0.45 * band2, 0, 0.92)[..., None]
        c = c * (1 - mix) + ink * mix
        c -= wash[..., None] * 0.035
    return c


def tone(c, dark):
    if dark:
        c = 1 - np.exp(-c * 1.6)
        return np.clip(c, 0, 1) ** (1 / 1.15)
    return np.clip(c, 0, 1)


def render(v, width, height, phase=0.0, dark=True, grain=0.006, seed=0, rows=None):
    gw, gh = 1600, 900
    grid = scene_grid(v, phase, gw, gh, dark)
    rows = rows or height
    out = np.empty((height, width, 3), np.float32)
    rng = np.random.default_rng(seed)
    for y0 in range(0, height, 360):
        y1 = min(height, y0 + 360)
        yr = (np.arange(y0, y1, dtype=np.float64) + 0.5) / height
        xsrc, shade, edge, lift = column_map(width, height, v.glass, yr)
        xsrc = np.broadcast_to(xsrc, (y1 - y0, width))
        ysrc = np.broadcast_to(yr[:, None], (y1 - y0, width)) + lift
        gx = (xsrc + 0.6) / 2.2 * (gw - 1)
        gy = (ysrc + 0.1) / 1.2 * (gh - 1)
        block = np.stack([map_coordinates(grid[..., ch], [gy, gx], order=1, mode="nearest") for ch in range(3)], -1)
        if dark:
            block = block * shade[..., None]
            block += (edge * (0.02 + block.mean(-1) * 0.10))[..., None]
        else:
            block = 1 - (1 - block) * (2 - shade)[..., None] ** 1.2   # ribs darken the paper a little
            block += (edge * 0.04)[..., None]
        block = tone(block, dark)
        if grain:
            block += rng.normal(0, grain, block.shape)
        out[y0:y1] = block
    return out


def save_still(v, out_dir, width, height):
    for dark in (True, False):
        img = render(v, width, height, dark=dark, seed=v.index * 2 + dark)
        name = "dark.jpg" if dark else "light.jpg"
        Image.fromarray(np.clip(img * 255 + 0.5, 0, 255).astype(np.uint8)).save(
            f"{out_dir}/{name}", quality=93, subsampling=0, optimize=True)


def save_video(v, path, width, height, seconds, fps, step=3):
    """A seamless loop: the light drifts behind fixed glass, one full cycle over the loop, so it
    moves slowly and evenly. Every `step`-th frame is rendered and the ones between are blended
    from their neighbours (at this speed the blend is invisible); the last frame blends into the
    first. Encoded as 10-bit HEVC (no banding in the dark gradients), tagged hvc1 for WebKit."""
    frames = int(seconds * fps)
    keys = frames // step
    ff = subprocess.Popen([
        "ffmpeg", "-hide_banner", "-loglevel", "error", "-y",
        "-f", "rawvideo", "-pix_fmt", "rgb48le", "-s", f"{width}x{height}", "-r", str(fps), "-i", "-",
        "-c:v", "hevc_videotoolbox", "-profile:v", "main10", "-pix_fmt", "p010le",
        "-b:v", "40M", "-maxrate", "60M", "-tag:v", "hvc1", "-movflags", "+faststart", path,
    ], stdin=subprocess.PIPE)

    def key(k):
        return render(v, width, height, phase=(k % keys) / keys, dark=True, grain=0.0025, seed=k)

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
            print(v.index, v.title, v.glass.name, v.slug)
    elif cmd == "still":
        v = vs[int(sys.argv[2])]
        w, h = (int(sys.argv[4]), int(sys.argv[5])) if len(sys.argv) > 5 else (7680, 4320)
        save_still(v, sys.argv[3], w, h)
    elif cmd == "video":
        v = vs[int(sys.argv[2])]
        w, h, secs, fps = (int(sys.argv[4]), int(sys.argv[5]), float(sys.argv[6]), int(sys.argv[7])) \
            if len(sys.argv) > 7 else (3840, 2160, 40, 24)
        save_video(v, sys.argv[3], w, h, secs, fps)
