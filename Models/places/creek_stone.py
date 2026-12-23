"""Shallow Creek's granite, as fine as a screen can show it: crystals, pits and splits worked out on a grid of their own and
lit there by the light creek.py caught on the slab. Needs numpy and scipy. creek_pack.py calls it."""
import math
from concurrent.futures import ProcessPoolExecutor
from multiprocessing import get_context

import numpy as np
import scipy.ndimage as nd
from scipy.spatial import cKDTree

from packing import ss

FINE = 0.00036  # metres a texel
# how pale each kind of crystal is, how many of them there are, and how proud it stands of the worn surface
FELDSPAR, QUARTZ, MICA = (0.380, 0.312, 0.232), (0.252, 0.230, 0.196), (0.056, 0.050, 0.044)
ALGAE = (0.62, 0.58, 0.30)  # what they leave of the stone's colour
FILM = (0.314, 0.257, 0.192)  # the weathered skin over all of them
GLEAM = (-0.364, -0.497, 0.787)  # wet stone that faces this way sends the sun on to the Side view
SUNNY, SKY = 0.90, (0.66, 0.74, 0.87)  # the shade is a little bluer than the sky alone makes it


class Stone:
    def __init__(self, folder):
        self.folder = folder
        s, light = np.load(folder + "shape.npz"), np.load(folder + "light.npz")
        self.x, self.y, self.z, self.crack = s["x"], s["y"], s["z"], s["crack"]
        self.level = float(s["level"])
        # how far every place on the stone is from the water's edge
        even = [np.arange(a[0], a[-1], 0.0025) for a in (self.y, self.x)]
        z = self.mesh(self.z, even[1], even[0])

        def back(a):
            rows = np.stack([np.interp(self.x, even[1], q) for q in a])
            return np.stack([np.interp(self.y, even[0], q) for q in rows.T], -1).astype(np.float32)

        self.ashore = back(nd.distance_transform_edt(z > self.level, 0.0025))

        # how much longer the way over the stone is than it looks from above, toward the back and to the right: the grain
        # follows the stone, so no slope smears it
        def longer(axis):
            steep = np.gradient(nd.gaussian_filter(z, 1.2), 0.0025, axis=axis)
            return back(nd.gaussian_filter1d(np.cumsum(np.sqrt(1 + steep ** 2) - 1, axis=axis) * 0.0025, 4.0, axis=1 - axis))

        self.longer = longer(0), longer(1)
        self.water = {k: s[k] for k in ("absorb", "scatter", "clouded", "glow")}
        self.light = {k: light[k] for k in light.files}
        self.look = np.load(folder + "look.npy")
        q = np.load(folder + "canopy.npz")
        self.sun = q["sun"].astype(float)

    def mesh(self, a, x, y):
        """one of the slab's own maps on the rows y and columns x"""
        i, j = np.interp(y, self.y, np.arange(len(self.y))), np.interp(x, self.x, np.arange(len(self.x)))
        j0, i0 = np.minimum(j.astype(int), len(self.x) - 2), np.minimum(i.astype(int), len(self.y) - 2)
        fx, fy = (j - j0).astype(np.float32), (i - i0).astype(np.float32)[:, None]
        rows = a[:, j0] * (1 - fx) + a[:, j0 + 1] * fx
        return rows[i0] * (1 - fy) + rows[i0 + 1] * fy

    def caught(self, name, x, y):
        out = None
        for part in ("far", "near"):
            a, (x0, x1, y0, y1) = self.light[f"{part}_{name}"].astype(np.float32), self.light[part + "_box"]
            h, w = a.shape[:2]
            i, j = (y - y0) / (y1 - y0) * h - 0.5, (x - x0) / (x1 - x0) * w - 0.5
            grid = np.meshgrid(i, j, indexing="ij")
            b = np.stack([nd.map_coordinates(a[..., k], grid, order=1, mode="nearest") for k in range(3)], -1)
            if out is None:
                out = b
            else:
                f = lambda v, a, b: ss(0, 0.04, np.minimum(v - a, b - v))
                m = (f(y, y0, y1)[:, None] * f(x, x0, x1))[..., None].astype(np.float32)
                out = out + (b - out) * m
        return out

    def colours(self, light):
        """light as the picture shows it"""
        n = len(self.look)
        at = (np.log2(np.maximum(light, 1e-6)) + 10) / 15 * (n - 1)
        flat = np.clip(at.reshape(-1, 3), 0, n - 1)[:, ::-1].T
        return np.stack([nd.map_coordinates(self.look[..., k], flat, order=1) for k in range(3)], -1).reshape(light.shape)


def drift(shape, step, size, seed, x0=0.0, y0=0.0):
    """even noise with lumps of about this size in metres, tied to the place; 0 on average, 1 its usual height"""
    cell = max(step, size / 5)
    n = 1024
    a = nd.gaussian_filter(np.random.RandomState(seed).normal(size=(n, n)).astype(np.float32), 0.42 * size / cell / 1.2, mode="wrap")
    a /= a.std()
    v = (y0 + (np.arange(shape[0]) + 0.5) * step) / cell % n
    u = (x0 + (np.arange(shape[1]) + 0.5) * step) / cell % n
    order = 1 if cell > 1.01 * step else 0
    if order == 0:
        return a[np.floor(v).astype(int)][:, np.floor(u).astype(int)]
    i, j = np.floor(v).astype(int), np.floor(u).astype(int)
    fy, fx = (v - i).astype(np.float32)[:, None], (u - j).astype(np.float32)
    fy, fx = fy * fy * (3 - 2 * fy), fx * fx * (3 - 2 * fx)
    i1, j1 = (i + 1) % n, (j + 1) % n
    top, low = a[i], a[i1]
    return (top[:, j] * (1 - fx) + top[:, j1] * fx) * (1 - fy) + (low[:, j] * (1 - fx) + low[:, j1] * fx) * fy


def heaped(shape, step, size, seed, x0, y0, octaves=4, gain=0.55):
    out, amount = 0, 0
    for k in range(octaves):
        if size / 2 ** k < 1.6 * step:
            break
        out = out + gain ** k * drift(shape, step, size / 2 ** k, seed + 31 * k, x0, y0)
        amount += gain ** (2 * k)
    return out / math.sqrt(amount) if amount else np.zeros(shape, np.float32)


def crystals(X0, Y0, shape, step, across, seed):
    """for every place: which crystal it lies in, and how far in from that one's edge"""
    pad = 3 * across
    x1, y1 = X0 + shape[1] * step, Y0 + shape[0] * step
    i, j = np.meshgrid(np.arange(math.floor((X0 - pad) / across), math.ceil((x1 + pad) / across)),
                       np.arange(math.floor((Y0 - pad) / across), math.ceil((y1 + pad) / across)))
    i, j = i.ravel(), j.ravel()
    key = (i.astype(np.int64) * 73856093 ^ j.astype(np.int64) * 19349663 ^ seed * 83492791) & 0x7FFFFFFF
    rnd = np.random.RandomState(seed).rand(1 << 16, 4).astype(np.float32)[(key * 2654435761 >> 7) & 0xFFFF]
    points = np.stack([(i + rnd[:, 0]) * across, (j + rnd[:, 1]) * across], -1)
    X, Y = np.meshgrid(X0 + (np.arange(shape[1]) + 0.5) * step, Y0 + (np.arange(shape[0]) + 0.5) * step)
    # no crystal has straight sides
    X = X + 0.16 * across * drift(shape, step, 0.55 * across, seed + 5, X0, Y0)
    Y = Y + 0.16 * across * drift(shape, step, 0.55 * across, seed + 6, X0, Y0)
    d, who = cKDTree(points).query(np.stack([X.ravel(), Y.ravel()], -1), k=2, workers=1)
    return rnd[who[:, 0], 2:].reshape(*shape, 2), ((d[:, 1] - d[:, 0]) * 0.5).reshape(shape).astype(np.float32)


def grain(st, x, y):
    """the stone's own surface over the slab's shape, in metres, and its colour in plain light"""
    step = x[1] - x[0]
    i, j = (np.rint(st.mesh(q, x, y) / step).astype(int) for q in st.longer)
    x0, y0 = x[0] + (j.min() - 0.5) * step, y[0] + (i.min() - 0.5) * step
    i, j = i - i.min() + np.arange(len(y))[:, None], j - j.min() + np.arange(len(x))
    shape = i.max() + 1, j.max() + 1
    noise = lambda size, seed, octaves=1: heaped(shape, step, size, seed, x0, y0, octaves)[i, j]
    big, rim = (q[i, j] for q in crystals(x0, y0, shape, step, 0.0036, 11))
    small, rim2 = (q[i, j] for q in crystals(x0, y0, shape, step, 0.0017, 12))
    worn = ss(-0.9, 1.3, noise(0.09, 21, 3))  # rubbed smooth in some places, rough in others
    h = 0.00044 * (big[..., 0] - 0.5) + 0.00028 * (small[..., 0] - 0.5)
    h = h - 0.00030 * (1 - ss(0, 0.0007, rim)) - 0.00012 * (1 - ss(0, 0.0005, rim2))
    h = h * (0.55 + 0.75 * worn)
    h = h + (0.00017 * noise(0.0045, 22, 2) + 0.00013 * noise(0.017, 23, 2) + 0.00040 * noise(0.060, 24, 2)) * (0.6 + 0.6 * worn)
    # pits where crystals have fallen out, and flakes that have come off in thin steps
    for size, deep, often, seed in ((0.0030, 0.0008, 2.25, 31), (0.0062, 0.0011, 2.85, 32), (0.0120, 0.0013, 3.25, 33)):
        h = h - deep * ss(often - 0.30, often + 0.35, noise(size, seed, 2) + 0.35 * (worn - 0.5))
    scale = noise(0.17, 41, 3)
    for at in (0.35, 1.30):
        h = h - 0.0007 * ss(at - 0.03, at + 0.03, scale + 0.05 * noise(0.004, 42))
    # the splits, their walls chipped
    gap = st.mesh(st.crack, x, y) - 0.0001 + 0.00030 * noise(0.0040, 51, 2) + 0.0005 * noise(0.015, 52)
    inside = ss(0.00035, -0.00055, gap)
    h = h - 0.0030 * inside - 0.0011 * ss(0.0050, 0.0, gap) * ss(0.2, 1.4, noise(0.011, 53, 2))

    kind = big[..., 1:]
    colour = np.where(kind < 0.62, np.float32(FELDSPAR), np.float32(QUARTZ)) * (0.86 + 0.28 * big[..., :1])
    mica = (small[..., 1] > 0.885)[..., None]
    colour = np.where(mica, np.float32(MICA) * (0.7 + 0.9 * small[..., :1]), colour * (0.93 + 0.14 * small[..., :1]))
    film = (0.44 + 0.14 * np.clip(noise(0.05, 61, 3), -1.5, 1.5))[..., None]
    colour = colour * (1 - film) + np.float32(FILM) * film
    # broad drifts: warmer where iron has stained it, greyer under old lichen, dark crusts of it here and there
    warm, grey = ss(-0.3, 1.5, noise(0.22, 62, 4)), ss(0.1, 1.5, noise(0.13, 63, 4))
    colour = colour * (1 + warm[..., None] * np.float32((0.05, -0.02, -0.13)))
    colour = colour * (1 - grey[..., None] * np.float32((0.27, 0.23, 0.17)))
    old = ss(0.75, 1.35, noise(0.24, 66, 5))  # broad skins of it, long dead
    colour = colour * (1 - 0.30 * old[..., None] * np.float32((1.0, 0.95, 0.86)))
    crust = ss(1.60, 2.10, noise(0.030, 64, 4) + 0.35 * noise(0.12, 65)) * 0.40
    colour = colour * (1 - crust[..., None]) + np.float32((0.105, 0.100, 0.088)) * crust[..., None]
    colour = colour * (1 - 0.72 * inside[..., None]) * (1 - 0.22 * ss(0.0035, 0.0, gap))[..., None]
    return h.astype(np.float32), colour.astype(np.float32), noise


def lit(st, box, step):
    """light sent back by the stone over a stretch of ground, first with the sun on it and then without; rows from the near
    side up. Worked out in strips, side by side"""
    x0, x1, y0, y1 = box
    x, y = x0 + (np.arange(round((x1 - x0) / step)) + 0.5) * step, y0 + (np.arange(round((y1 - y0) / step)) + 0.5) * step
    pad, tall = int(0.024 / step) + 2, 260
    jobs = []
    for a in range(0, len(y), tall):
        lo, hi = max(a - pad, 0), min(a + tall + pad, len(y))
        jobs.append((x, y[lo:hi], a - lo, min(tall, len(y) - a)))
    with ProcessPoolExecutor(8, get_context("spawn"), _open, (st.folder,)) as pool:
        parts = list(pool.map(_strip, jobs))
    return [np.concatenate(q) for q in zip(*parts)]


_stone = None


def _open(folder):
    global _stone
    _stone = Stone(folder)


def _strip(job):
    x, y, start, tall = job
    return [q[start:start + tall] for q in strip_lit(_stone, x, y)]


def strip_lit(st, x, y):
    step = x[1] - x[0]
    h, colour, noise = grain(st, x, y)
    base = nd.gaussian_filter(st.mesh(st.z, x, y).astype(np.float32), 0.0009 / step)
    deep = np.maximum(st.level - base, 0)
    # the stone the water laps at is wet: dark, with the sky and the sun caught in its grain
    wet = ss(0.030, 0.015, st.mesh(st.ashore, x, y) + 0.0075 * noise(0.045, 71, 3)) * ss(0.0180, 0.0110, base - st.level)
    # the stream has rubbed the stone smooth, and mud and algae fill its pits
    h = h * (1 - 0.42 * ss(0.0, 0.010, deep)) * (1 - 0.40 * wet)
    z = base + h
    slope = lambda a: np.gradient(a, step)
    (by, bx), (ty, tx) = slope(base), slope(z)
    l = st.sun
    toward_ = lambda sx, sy, l: (l[2] - sx * l[0] - sy * l[1]) / np.sqrt(1 + sx * sx + sy * sy)
    toward = lambda sx, sy: toward_(sx, sy, l)
    turned = np.maximum(toward(tx, ty), 0) / np.maximum(toward(bx, by), 0.14)
    # the grain's own shadows
    over = np.zeros_like(z)
    flat = math.hypot(l[0], l[1])
    ux, uy, rise = l[0] / flat, l[1] / flat, l[2] / flat
    for k in (1, 2, 3, 4, 5, 6, 8, 10, 13, 16, 20):
        a = nd.shift(z, (-uy * k, -ux * k), order=1, mode="nearest", prefilter=False)
        over = np.maximum(over, a - z - k * step * rise)
    open_ = 1 - ss(0.0, 0.00016, over)
    low = sum(w * np.maximum(nd.gaussian_filter(h, r / step) - h, 0) / r for r, w in ((0.0008, 0.9), (0.0025, 1.3), (0.007, 1.5)))
    air = np.maximum(np.exp(-1.5 * low), 0.16)
    sun, sky = SUNNY * st.caught("sun", x, y) * (turned * open_)[..., None], st.caught("sky", x, y) * np.float32(SKY) * air[..., None]
    # some of the sun comes back from the stone round a pit
    sky = sky + 0.10 * st.caught("sun", x, y) * (air * (1 - turned.clip(0, 1) * open_))[..., None]
    colour = colour * (1 - wet[..., None] * np.float32((0.70, 0.73, 0.79)))
    # a skin of algae browns the bed, thicker farther in, and worn off here and there
    skin = ss(0.0005, 0.018, deep) * np.clip(0.80 + 0.34 * noise(0.045, 73, 4), 0.25, 1)
    colour = colour * (1 - skin[..., None] * (1 - np.float32(ALGAE)))
    bright = np.maximum(toward_(tx, ty, GLEAM), 0) ** 70 * wet * (deep <= 0)
    pale, bed = colour * sun + colour * sky, colour * sky
    pale = pale + (0.42 * bright * open_)[..., None] * st.caught("sun", x, y)
    return tuple(under_water(st, a, colour, deep) for a in (pale, bed))


def under_water(st, light, colour, deep):
    """the deeper, the more the bed gives way to the water's own green"""
    q = st.water
    d = deep[..., None]
    fade = np.exp(-d * q["absorb"].astype(np.float32))
    cloud = 1 - np.exp(-d * np.float32(q["clouded"]))
    share = light / np.maximum(colour, 1e-3)
    return (light * fade) * (1 - cloud) + np.float32(q["scatter"]) * cloud * (share + np.float32(q["glow"]))
