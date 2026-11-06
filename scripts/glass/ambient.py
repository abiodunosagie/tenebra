"""Ambient Glass wallpapers for Tenebra.

Deep, dark light fields (warped noise like slow smoke, aurora curtains, an eclipse ring, light
shafts, drifting orbs, silk ribbons, layered dunes, a rising band) seen through panes of glass
(reeded, slanted, curved, horizontal, ripple rings, pillow cells, rain, frosted, or no glass at
all). The glass refracts each colour channel slightly differently, so rib edges carry the faint
colour fringe real glass has. Filmic tone mapping, a soft vignette and fine grain finish it.

Every design renders as a still (dark and light) and as a seamless loop: all motion follows a
closed path over the loop, and the noise is tileable, so the last frame runs into the first.

    python3 -I ambient.py list
    python3 -I ambient.py still <index> <out_dir> [w h]
    python3 -I ambient.py video <index> <out.mp4> [w h seconds fps]
    python3 -I ambient.py sheet <out.jpg>            (contact sheet of every design, small)
"""
import math
import subprocess
import sys
from dataclasses import dataclass

import numpy as np
from PIL import Image
from scipy.ndimage import map_coordinates

TAU = 2 * math.pi
GW, GH = 1440, 810            # scene grid: covers x in [-0.4, 1.4], y in [-0.15, 1.15]
X0, X1, Y0, Y1 = -0.4, 1.4, -0.15, 1.15


def hexc(h):
    return np.array([int(h[i:i + 2], 16) / 255 for i in (0, 2, 4)])


# ---------------------------------------------------------------- palettes (deep, restrained)

@dataclass(frozen=True)
class Palette:
    name: str
    base: str      # near black
    low: str       # the body colour of the light
    high: str      # the brightest part
    accent: str    # a second light, used sparingly
    paper: str     # light mode backdrop
    ink: str       # light mode tint


PALETTES = [
    Palette("Obsidian", "06070A", "3A1A0C", "E2551B", "F2A65A", "EEEAE4", "C4532A"),
    Palette("Petrol", "030A0D", "06333A", "1FB3B0", "E0A040", "E9EFEF", "1E8C8A"),
    Palette("Graphite", "070708", "2A2B2F", "C9CDD4", "8B93A1", "EFEFF0", "6E7480"),
    Palette("Indigo", "05050F", "1C1446", "6D5BFF", "D64C9A", "EEEDF5", "5B4BD8"),
    Palette("Moss", "040806", "12301F", "4FB07A", "C8D46A", "ECF0EC", "3E8C62"),
    Palette("Arctic", "03060B", "0E2238", "8FD3FF", "FFFFFF", "EBF1F6", "4C93C9"),
    Palette("Bordeaux", "090306", "3A0A18", "C2244F", "F08A8A", "F3ECEE", "A8324F"),
    Palette("Bronze", "080604", "33220E", "C8913C", "F4D58D", "F2EEE6", "A87A34"),
    Palette("Ultraviolet", "06040C", "260B3A", "9B4DFF", "3FD0FF", "EFEBF5", "7C4BD0"),
    Palette("Lagoon", "02080A", "042B33", "21C7D9", "7CF2C8", "E8F1F2", "1E9DAE"),
]


# ---------------------------------------------------------------- noise (tileable value noise)

class Noise:
    """Smooth tileable noise: random grids per octave, sampled with cubic interpolation and
    wrap-around, so moving through it on a circle loops seamlessly."""

    def __init__(self, seed, octaves=5, base=5):
        rng = np.random.default_rng(seed)
        self.grids = [rng.random((base * 2 ** o, base * 2 ** o)) for o in range(octaves)]

    def fbm(self, x, y):
        out = np.zeros_like(x)
        amp, total = 1.0, 0.0
        for g in self.grids:
            n = g.shape[0]
            out += amp * map_coordinates(g, [y * n, x * n], order=3, mode="grid-wrap")
            total += amp
            amp *= 0.5
        return out / total


def smooth(t):
    t = np.clip(t, 0, 1)
    return t * t * (3 - 2 * t)


# ---------------------------------------------------------------- light fields

FIELDS = ["Smoke", "Aurora", "Eclipse", "Shafts", "Orbs", "Silk", "Dunes", "Rise", "Horizon", "Bloom"]


def field(kind, x, y, t, seed, noise):
    """Returns (body, high, accent) intensities in 0..1 on the scene grid at loop phase t."""
    c, s = math.cos(TAU * t), math.sin(TAU * t)
    rng = np.random.default_rng(seed)
    jx, jy = rng.uniform(-0.12, 0.12, 2)
    sc = rng.uniform(0.8, 1.25)            # each design's own scale
    n_lines = int(rng.integers(3, 6))      # silk strands and dune ridges
    if kind == "Smoke":                       # domain-warped noise: slow, deep smoke
        r = 0.12
        f0 = 0.28 * sc
        q = noise.fbm(x * f0 + r * c, y * f0 + r * s)
        w = noise.fbm(x * f0 + 1.1 * q + 0.3, y * f0 + 1.1 * q + 0.8)
        f = smooth((w - 0.30) / 0.55)
        body = f * 0.75
        high = smooth((w - 0.58) / 0.3) * 0.55 * (0.4 + 0.6 * smooth(1 - y))
        acc = smooth((q - 0.62) / 0.25) * 0.35
    elif kind == "Aurora":                    # curtains hanging from the top
        sway = 0.04 * np.sin(TAU * (y * 1.3 + t)) + noise.fbm(x * 0.7 + 0.15 * c, y * 0.2 + 0.15 * s) * 0.25
        curtain = np.sin(TAU * (x * 3.2 + sway * 2)) * 0.5 + 0.5
        fall = np.exp(-((y - (0.32 + jy)) / 0.30) ** 2)
        body = curtain ** 3 * fall
        high = curtain ** 12 * fall * smooth((0.55 - y) / 0.35)
        acc = np.exp(-((y - 0.95) / 0.25) ** 2) * 0.35
    elif kind == "Eclipse":                   # a thin bright ring with a soft corona
        cx, cy = 0.5 + jx * 2.2 + 0.02 * s, 0.5 + jy * 1.5 + 0.02 * c
        R = 0.16 * sc
        r = np.hypot(x - cx, (y - cy) * 0.5625)
        # a moon partly in front of the ring on some designs makes a crescent
        mo = np.hypot(x - cx - R * 0.35 * (jx > 0), (y - cy + R * 0.2 * (jy > 0)) * 0.5625)
        cover = smooth((mo - R * 0.98) / 0.01) if (jx > 0 or jy > 0) else 1
        ring = np.exp(-((r - R) / 0.010) ** 2) * cover
        corona = np.exp(-np.clip(r - R, 0, None) / (0.1 * sc)) * (r > R * 0.92) * cover
        R22 = R
        flare = np.exp(-((x - cx - 0.15 * c) ** 2 + (y - cy + 0.18) ** 2) / 0.003) * 0.5
        body = corona * 0.7
        high = ring + flare
        acc = np.exp(-((r - R22 * 1.1) / 0.05) ** 2) * 0.35 * (0.5 + 0.5 * np.sin(np.arctan2(y - cy, x - cx) * 2 + TAU * t))
    elif kind == "Shafts":                    # light shafts through haze
        ang = 0.35 + jx
        u = x * math.cos(ang) + y * math.sin(ang)
        beams = sum(np.exp(-((np.sin(TAU * (u * k + ph + t * d)) - 0.98) / 0.04) ** 2 * 0.5)
                    for k, ph, d in [(1.6, 0.1, 1), (2.7, 0.4, -1), (4.1, 0.7, 1)])
        haze = noise.fbm(x * 0.8 + 0.1 * c, y * 0.8 + 0.1 * s)
        body = smooth(haze - 0.2) * 0.7 * smooth(1.1 - y)
        high = np.clip(beams / 3, 0, 1) * smooth((0.9 - y) / 0.6) * (0.5 + haze)
        acc = np.exp(-((x - 0.1) ** 2 + (y + 0.05) ** 2) / 0.04) * 0.6
    elif kind == "Orbs":                      # spheres of light on slow orbits
        body = np.zeros_like(x)
        high = np.zeros_like(x)
        for i, (ox, oy, rr, sp) in enumerate([(0.35, 0.6, 0.20, 1), (0.72, 0.38, 0.14, -1), (0.55, 0.82, 0.10, 1)]):
            px, py = ox + jx + 0.05 * math.cos(TAU * t * sp + i), oy + jy * 0.5 + 0.04 * math.sin(TAU * t * sp + i)
            d = np.hypot(x - px, (y - py) * 0.5625)
            body += np.exp(-(d / (rr * 1.8)) ** 2) * (0.9 - 0.25 * i)
            high += np.exp(-(d / (rr * 0.55)) ** 2) * (0.8 - 0.2 * i)
        acc = np.exp(-((x - 0.9) ** 2 + (y - 0.1) ** 2) / 0.05) * 0.4
    elif kind == "Silk":                      # thin ribbons of light, like folded silk
        body = np.zeros_like(x)
        high = np.zeros_like(x)
        for k in range(n_lines):
            yy = 0.42 + jy + 0.06 * k * sc + 0.12 * np.sin(TAU * (x * (0.6 + 0.12 * k) + 0.2 * k) + TAU * t * (1 if k % 2 else -1))
            d = y - yy
            body += np.exp(-(d / 0.09) ** 2) * (0.5 - 0.07 * k)
            high += np.exp(-(d / (0.006 + 0.002 * k)) ** 2) * (0.9 - 0.12 * k)
        acc = np.exp(-((y - 0.15) / 0.3) ** 2) * 0.2
    elif kind == "Dunes":                     # stacked hills of dim light, far to near
        body = np.zeros_like(x)
        high = np.zeros_like(x)
        for k in range(n_lines):
            h = 0.40 + 0.12 * k * sc + 0.05 * np.sin(TAU * (x * (0.7 + 0.3 * k) + k * 0.37 + t * (0.5 if k % 2 else -0.5)))
            ridge = np.exp(-((y - h) / 0.012) ** 2)
            below = smooth((y - h) / 0.25) * np.exp(-np.clip(y - h, 0, None) / 0.18)
            body += below * (0.32 - 0.04 * k)
            high += ridge * (0.75 - 0.1 * k)
        acc = np.exp(-((x - 0.7 - jx) ** 2 + (y - 0.22) ** 2) / 0.01) * 0.9
    elif kind == "Horizon":                   # a low horizon of light under a deep sky
        hz = 0.68 + jy * 0.6 + 0.01 * s
        sky = smooth((hz - y) / 0.6) * smooth(1.2 - np.abs(x - 0.5 - jx) * 1.4)
        line = np.exp(-((y - hz) / 0.006) ** 2) * (0.6 + 0.4 * np.cos(TAU * (x - 0.5 - jx + 0.05 * c)))
        glow = np.exp(-((y - hz) / 0.08) ** 2) * np.exp(-((x - 0.5 - jx) / (0.35 * sc)) ** 2)
        body = sky * 0.25 + glow * 0.8
        high = line + glow * 0.4
        acc = np.exp(-((y - 0.05) / 0.2) ** 2) * 0.2
    elif kind == "Bloom":                     # one large soft sun, low in the frame
        bx, by = 0.5 + jx * 2 + 0.03 * c, 0.9 + jy * 0.5 + 0.02 * s
        d = np.hypot(x - bx, (y - by) * 0.5625)
        body = np.exp(-(d / (0.42 * sc)) ** 2)
        high = np.exp(-(d / (0.16 * sc)) ** 2) * 0.9
        acc = np.exp(-((x - bx + 0.4) ** 2 + (y - 0.1) ** 2) / 0.06) * 0.35
    else:                                     # "Rise": a band rising to the right, refined
        nx, ny = -0.74, -0.83
        n = math.hypot(nx, ny)
        d = ((x - 0.28 - jx - 0.04 * s) * nx + (y - 1.05 - 0.03 * c) * ny) / n * -1
        body = np.exp(-((d - 0.06) / 0.09) ** 2) * smooth((x - 0.2) / 0.4)
        high = np.exp(-((d - 0.03) / 0.022) ** 2) * smooth((x - 0.3) / 0.4)
        acc = np.exp(-((x - 0.1) ** 2 + (y + 0.05) ** 2) / 0.05) * 0.5
    return np.clip(body, 0, 1.5), np.clip(high, 0, 2), np.clip(acc, 0, 1)


# ---------------------------------------------------------------- glass

GLASSES = ["Reeded", "Fine Reeded", "Wide Reeded", "Slanted", "Curved", "Horizontal", "Rain", "Frosted", "Clear"]

# Ribbed glass breaks a thin line of light into teeth, so fields with fine lines (silk, ridges,
# a thin ring) sit behind glass that keeps lines whole; broad soft light suits the reeds.
GLASS_FOR = {
    "Smoke": ["Frosted", "Clear"],
    "Aurora": ["Reeded", "Fine Reeded", "Curved", "Clear", "Rain"],
    "Eclipse": ["Clear", "Frosted"],
    "Shafts": ["Slanted", "Fine Reeded", "Reeded", "Clear", "Frosted"],
    "Orbs": ["Reeded", "Wide Reeded", "Fine Reeded", "Horizontal", "Frosted", "Curved"],
    "Silk": ["Clear", "Frosted"],
    "Dunes": ["Clear", "Frosted"],
    "Horizon": ["Clear", "Frosted"],
    "Bloom": ["Reeded", "Wide Reeded", "Fine Reeded", "Slanted", "Curved", "Rain"],
    "Rise": ["Reeded", "Wide Reeded", "Fine Reeded", "Slanted", "Curved"],
}


def glass(kind, xs, ys, aspect, t):
    """For output pixels at (xs, ys) in 0..1 frame coordinates: the scene point each colour
    channel shows (dx, dy displacement before dispersion), the shade and the edge highlight."""
    one = np.ones_like(xs)
    zero = np.zeros_like(xs)
    if kind in ("Reeded", "Fine Reeded", "Wide Reeded", "Slanted", "Curved", "Horizontal"):
        ribs, mag = {"Reeded": (44, -2.3), "Fine Reeded": (90, -1.9), "Wide Reeded": (22, -2.6),
                     "Slanted": (48, -2.2), "Curved": (40, -2.2), "Horizontal": (26, -2.3)}[kind]
        if kind == "Horizontal":
            u_axis = ys * ribs / aspect * 0.5625 * 1.0
            k = np.floor(u_axis)
            u = u_axis - k
            dy = (u - 0.5) * (mag - 1) * (1 / ribs) * aspect / 0.5625
            dx = zero
        else:
            coord = xs.copy()
            if kind == "Slanted":
                coord = coord + ys * 0.16
            elif kind == "Curved":
                coord = coord + 0.035 * np.sin(TAU * ys * 1.1 + 0.6)
            u_axis = coord * ribs
            k = np.floor(u_axis)
            u = u_axis - k
            dx = (u - 0.5) * (mag - 1) / ribs
            dy = 0.010 * np.sin(np.pi * u)
        lens = np.clip(np.sin(np.pi * u), 0, 1)
        shade = 0.70 + 0.30 * lens ** 0.7
        edge = np.exp(-((u - 0.05) / 0.022) ** 2) + 0.5 * np.exp(-((u - 0.96) / 0.015) ** 2)
        return dx, dy, shade, edge
    if kind == "Rain":                        # streaked glass: soft vertical runs at random widths
        rng = np.random.default_rng(11)
        cols = rng.random(200)
        idx = np.clip((xs * 200).astype(int), 0, 199)
        wob = 0.004 * np.sin(TAU * (ys * 3 + cols[idx] * 5))
        dx = (cols[idx] - 0.5) * 0.012 + wob
        dy = 0.02 * np.sin(TAU * (ys * 0.5 + cols[idx]))
        return dx, dy, 0.88 + 0.12 * cols[idx], zero
    if kind == "Frosted":                     # no ribs: a fine sandblasted scatter
        # a smooth, fine warp (not per-pixel noise, which sparkles on thin lines)
        jx = 0.0012 * np.sin(TAU * (xs * 23 + ys * 7)) * np.sin(TAU * (ys * 19 - xs * 5))
        jy = 0.0012 * np.sin(TAU * (ys * 21 + xs * 9)) * np.sin(TAU * (xs * 17 + ys * 3))
        return jx, jy, one * 0.97, zero
    return zero, zero, one, zero              # "Clear"


# ---------------------------------------------------------------- designs

@dataclass(frozen=True)
class Design:
    index: int
    palette: Palette
    field: str
    glass: str
    seed: int

    @property
    def title(self):
        return f"{self.palette.name} {self.field}"

    @property
    def slug(self):
        return f"{self.palette.name}-{self.field}-{self.glass}".lower().replace(" ", "-")


def designs():
    """50 designs. Each palette gets five different fields and five different kinds of glass, so
    no two designs share both their light and their glass, and neighbours never look alike."""
    out = []
    for p_i, p in enumerate(PALETTES):
        for k in range(5):
            f = FIELDS[(p_i * 3 + k * 2) % len(FIELDS)]
            options = GLASS_FOR[f]
            g = options[(p_i + k * 2) % len(options)]
            out.append(Design(len(out), p, f, g, 1000 + p_i * 17 + k * 3))
    return out


# ---------------------------------------------------------------- rendering

def scene(d, t, dark):
    gx = np.linspace(X0, X1, GW)[None, :]
    gy = np.linspace(Y0, Y1, GH)[:, None]
    x = np.broadcast_to(gx, (GH, GW)).copy()
    y = np.broadcast_to(gy, (GH, GW)).copy()
    noise = Noise(d.seed, octaves=3 if d.field == "Smoke" else 5)
    body, high, acc = field(d.field, x, y, t, d.seed, noise)
    p = d.palette
    if dark:
        c = np.empty((GH, GW, 3))
        c[:] = hexc(p.base)
        c += body[..., None] * hexc(p.low) * 1.4
        c += high[..., None] * hexc(p.high) * 0.95
        c += acc[..., None] * hexc(p.accent) * 0.35
    else:
        paper, ink = hexc(p.paper), hexc(p.ink)
        mix = np.clip(0.35 * body + 0.6 * high + 0.15 * acc, 0, 0.85)[..., None]
        c = paper * (1 - mix) + ink * mix
    return c


def tone(c, dark):
    if not dark:
        return np.clip(c, 0, 1)
    a, b, cc, dd, e = 2.51, 0.03, 2.43, 0.59, 0.14            # ACES filmic curve
    c = c * 0.9
    return np.clip((c * (a * c + b)) / (c * (cc * c + dd) + e), 0, 1) ** (1 / 1.05)


def render(d, width, height, t=0.0, dark=True, grain=0.0045, seed=0):
    grid = scene(d, t, dark)
    aspect = width / height
    out = np.empty((height, width, 3), np.float32)
    rng = np.random.default_rng(seed)
    disp = np.array([1.035, 1.0, 0.965])                       # red bends least, blue most
    for y0 in range(0, height, 240):
        y1 = min(height, y0 + 240)
        ys = ((np.arange(y0, y1, dtype=np.float64) + 0.5) / height)[:, None] * np.ones((1, width))
        xs = ((np.arange(width, dtype=np.float64) + 0.5) / width)[None, :] * np.ones((y1 - y0, 1))
        dx, dy, shade, edge = glass(d.glass, xs, ys, aspect, t)
        block = np.empty((y1 - y0, width, 3), np.float32)
        for ch in range(3):
            sx = xs + dx * disp[ch]
            sy = ys + dy * disp[ch]
            gxp = (sx - X0) / (X1 - X0) * (GW - 1)
            gyp = (sy - Y0) / (Y1 - Y0) * (GH - 1)
            block[..., ch] = map_coordinates(grid[..., ch], [gyp, gxp], order=1, mode="nearest")
        if dark:
            block *= shade[..., None]
            block += (edge * (0.012 + block.mean(-1) * 0.08))[..., None]
        else:
            block = 1 - (1 - block) * (2 - shade)[..., None] ** 1.1
            block += (edge * 0.03)[..., None]
        block = tone(block, dark)
        vig = 1 - 0.28 * (((xs - 0.5) * 1.1) ** 2 + ((ys - 0.5) * 1.3) ** 2) if dark else 1 - 0.06 * ((xs - 0.5) ** 2 + (ys - 0.5) ** 2)
        block *= vig[..., None]
        if grain:
            block += rng.normal(0, grain, block.shape)
        out[y0:y1] = block
    return out


def to8(img):
    return Image.fromarray(np.clip(img * 255 + 0.5, 0, 255).astype(np.uint8))


def save_still(d, out_dir, w, h):
    for dark in (True, False):
        to8(render(d, w, h, dark=dark, seed=d.index * 2 + dark)).save(
            f"{out_dir}/{'dark' if dark else 'light'}.jpg", quality=94, subsampling=0, optimize=True)


def save_video(d, path, w, h, seconds, fps, step=2):
    """A seamless loop. Light moves slowly behind fixed glass, so every `step`-th frame is
    rendered and the frames between are blended from their neighbours (the last blends into the
    first, keeping the loop seamless). Encoded as 10-bit HEVC, tagged hvc1 so WebKit plays it."""
    frames = int(seconds * fps)
    keys = frames // step
    ff = subprocess.Popen([
        "ffmpeg", "-hide_banner", "-loglevel", "error", "-y",
        "-f", "rawvideo", "-pix_fmt", "rgb48le", "-s", f"{w}x{h}", "-r", str(fps), "-i", "-",
        "-c:v", "hevc_videotoolbox", "-profile:v", "main10", "-pix_fmt", "p010le",
        "-b:v", "45M", "-maxrate", "60M", "-tag:v", "hvc1", "-movflags", "+faststart", path,
    ], stdin=subprocess.PIPE)

    def key(k):
        return render(d, w, h, t=(k % keys) / keys, dark=True, grain=0.0025, seed=k)

    def write(img):
        ff.stdin.write(np.clip(img * 65535 + 0.5, 0, 65535).astype("<u2").tobytes())

    first = key(0)
    current = first
    for k in range(keys):
        nxt = first if k == keys - 1 else key(k + 1)
        for j in range(step):
            a = j / step
            write(current if a == 0 else current * (1 - a) + nxt * a)
        current = nxt
    ff.stdin.close()
    if ff.wait() != 0:
        raise SystemExit(f"ffmpeg failed for {path}")


def _tile(i):
    return to8(render(designs()[i], 640, 360, dark=True, grain=0))


if __name__ == "__main__":
    cmd = sys.argv[1]
    ds = designs()
    if cmd == "list":
        for d in ds:
            print(d.index, d.title, "|", d.glass)
    elif cmd == "still":
        d = ds[int(sys.argv[2])]
        w, h = (int(sys.argv[4]), int(sys.argv[5])) if len(sys.argv) > 5 else (7680, 4320)
        save_still(d, sys.argv[3], w, h)
    elif cmd == "video":
        d = ds[int(sys.argv[2])]
        w, h, secs, fps = (int(sys.argv[4]), int(sys.argv[5]), float(sys.argv[6]), int(sys.argv[7])) \
            if len(sys.argv) > 7 else (7680, 4320, 30, 24)
        save_video(d, sys.argv[3], w, h, secs, fps)
    elif cmd == "sheet":
        from concurrent.futures import ProcessPoolExecutor
        with ProcessPoolExecutor(12) as ex:
            tiles = list(ex.map(_tile, range(len(ds))))
        tw, th = tiles[0].size
        sheet = Image.new("RGB", (tw * 5, th * 10))
        for i, im in enumerate(tiles):
            sheet.paste(im, ((i % 5) * tw, (i // 5) * th))
        sheet.save(sys.argv[2], quality=88)
