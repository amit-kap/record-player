"""Lava Veins: the liquid the way the app keeps it, laid out straight: columns go down the stream, DA metres each, the side
stream after the main one, and rows go from bank to bank. Needs numpy, scipy and Pillow, and Xcode for its last step.

    python3 Models/places/lava_liquid.py <folder> RecordPlayer/Turntable/LavaEnvironment.swift

It reads what lava_ground.py left in the folder and writes liquid.npz:

    lanes    for every column: how far down the stream it lies in the pattern's own measure, how wide the stream is there,
             how much the pattern is drawn in across, and how far one column carries it on
    heat     how hot the picture's lava is on the whole, place by place. What moves is drawn over this
    noise    six pictures of repeating noise that the current is made with
    usual    the lava as the app then draws it, evened out over a minute"""
import json
import math
import os
import subprocess
import sys

import numpy as np
from PIL import Image
from scipy import ndimage as nd

from lava_ground import BACK, BOTTOM, FINE, LEFT, PH, PW, RIGHT, TOP, WIDTH, proj
from packing import lin, ss

Image.MAX_IMAGE_PIXELS = None
DA, ROWS, PAD, BIN = 0.0003, 96, 8, 8  # columns between the two streams, and how many share one measure of light
ACROSS = 128  # rows the picture's lava is read into
REF, BETA, GAMMA = 0.018, 0.5, 0.35  # a stream this wide shows the pattern as drawn; how it stretches where it is not
HEAT = np.array([  # the colours of glowing lava from cold to hot, as the app's kernel has them
    (0.010, 0.0005, 0.0003), (0.075, 0.0030, 0.0010), (0.27, 0.0120, 0.0030), (0.56, 0.043, 0.0080), (0.80, 0.115, 0.0160),
    (0.93, 0.235, 0.035), (0.975, 0.40, 0.082), (0.99, 0.60, 0.165), (1.0, 0.80, 0.29),
])


def tile(seed, lo, hi, n=512, span=0.064):
    """repeating noise with features between lo and hi metres, spread 1"""
    r = np.random.default_rng(seed).standard_normal((n, n))
    f = np.hypot(*np.meshgrid(np.fft.fftfreq(n, span / n), np.fft.fftfreq(n, span / n)))
    f[0, 0] = 1
    w = f ** -1.4 * (1 - np.exp(-(f * hi) ** 4)) * np.exp(-(f * lo) ** 2)
    a = np.fft.ifft2(np.fft.fft2(r) * w).real
    return (a / a.std()).astype(np.float32)


def pick(t, x, y, span=0.064):
    """repeating noise at these places, in metres"""
    n = len(t)
    x, y = np.asarray(x) / span * n, np.asarray(y) / span * n
    i, j = np.floor(x).astype(np.int64), np.floor(y).astype(np.int64)
    u, v = (x - i).astype(np.float32), (y - j).astype(np.float32)
    i, j = i % n, j % n
    k, l = (i + 1) % n, (j + 1) % n
    return (t[j, i] * (1 - u) + t[j, k] * u) * (1 - v) + (t[l, i] * (1 - u) + t[l, k] * u) * v


def layout(q):
    """where the side stream's columns start, and how many there are in all"""
    end = lambda c: q["a"][q["which"] == c].max() / DA
    side = int(math.ceil(end(1))) + PAD
    return side, int(math.ceil((side + end(2) + PAD) / BIN)) * BIN


def places(q, side):
    """column and row of every spot of the ground, taken from the nearest liquid"""
    near = nd.distance_transform_edt(~np.isfinite(q["a"]), return_distances=False, return_indices=True)
    a, n, which = (q[k][near[0], near[1]] for k in ("a", "n", "which"))
    return a / DA + np.where(which == 2, side, 0), (n + 1) / 2 * (ROWS - 1)


def unroll(f, q, folder):
    """the picture's lava along each stream: its colour, how much of it the picture shows, and the stream's true width"""
    v, z, st, deep = f["v"], f["z"], float(f["x"][1] - f["x"][0]), float(f["deep"])
    pic = np.asarray(Image.open(folder + "canvas.png"))
    # a spot of the liquid is seen if nothing of the ground stands in the line of sight from it to view 2's camera
    ii, jj = np.nonzero(v)
    seen = np.ones(len(ii), bool)
    top = np.where(v, -1, z)
    for h in np.linspace(0.002, 0.034, 33):
        seen &= (
            nd.map_coordinates(top, [ii + BACK[1] * h / st, jj + BACK[0] * h / st], order=1, mode="nearest")
            < -deep + h - 0.0012
        )
    vis = np.zeros(v.shape, np.float32)
    vis[ii, jj] = seen
    print("the picture shows", seen.mean().round(2), "of the liquid")
    k = 4
    u, w = np.meshgrid((np.arange(k) + 0.5) / k - 0.5, (np.arange(k) + 0.5) / k - 0.5)
    out = []
    for c in (1, 2):
        ok = (q["which"] == c) & np.isfinite(q["a"])
        ii, jj = np.nonzero(ok)
        I, J = (ii[:, None] + w.ravel()[None]).ravel(), (jj[:, None] + u.ravel()[None]).ravel()
        at = lambda a: nd.map_coordinates(a, [I, J], order=1, mode="nearest")
        wt = np.maximum(at(ok.astype(np.float32)), 1e-3)
        a, n, s = at(np.where(ok, q["a"], 0)) / wt, at(np.where(ok, q["n"], 0)) / wt, at(vis) / wt
        m = wt > 0.6
        I, J, a, n, s = I[m], J[m], a[m], n[m], s[m]
        px, py = proj(f["x"][0] + J * st, f["y"][0] + I * st, -deep + 0 * I)
        inside = (px > 0) & (px < PW + LEFT + RIGHT - 1) & (py > 0) & (py < PH + TOP + BOTTOM - 1)
        spot = [np.clip(py * FINE - 0.5, 0, pic.shape[0] - 1), np.clip(px * FINE - 0.5, 0, pic.shape[1] - 1)]
        colour = lin(
            np.stack([nd.map_coordinates(pic[..., b], spot, order=1) for b in range(3)], -1).astype(np.float32) / 255
        )
        s = np.clip(s, 0, 1) * inside
        W = int(a.max() / DA) + 1
        col, row = (
            np.minimum((a / DA).astype(int), W - 1), np.clip(((n + 1) / 2 * (ACROSS - 1) + 0.5).astype(int), 0, ACROSS - 1)
        )
        count, much, im = np.zeros((ACROSS, W)), np.zeros((ACROSS, W)), np.zeros((ACROSS, W, 3))
        np.add.at(count, (row, col), 1)
        np.add.at(much, (row, col), s + 1e-3)
        for b in range(3):
            np.add.at(im[..., b], (row, col), colour[:, b] * (s + 1e-3))
        soft = lambda x: nd.gaussian_filter(x, (1.0, 1.3))
        im = np.stack([soft(im[..., b]) for b in range(3)], -1) / np.maximum(soft(much), 1e-6)[..., None]
        see = np.clip(soft(much) / np.maximum(soft(count), 1e-6), 0, 1)
        # the width at every column: how far its cells lie from the bank at the middle
        d = nd.map_coordinates((nd.distance_transform_edt(ok) * st).astype(np.float32), [I, J], order=1)
        half = np.zeros(W)
        np.maximum.at(half, col, d)
        half = nd.gaussian_filter1d(nd.maximum_filter1d(half, 9), 12)
        out.append((im.astype(np.float32), see.astype(np.float32), np.maximum(2 * half, 0.004).astype(np.float32)))
    return out


def lanes_of(streams, side, columns):
    out = np.zeros((columns, 4), np.float32)
    for (_, _, wide), start, end, shift in ((streams[0], 0, side, 0.0), (streams[1], side, columns, 3.1)):
        wide = nd.gaussian_filter1d(wide, 20)
        step = WIDTH * DA / wide
        along = np.cumsum(step * (wide / REF) ** BETA) + shift
        i = np.arange(end - start)
        n = np.minimum(i, len(wide) - 1)
        past = np.maximum(i - (len(wide) - 1), 0) * DA
        out[start:end] = np.stack([along[n] + past, wide[n], (REF / wide[n]) ** GAMMA, step[n]], -1)
    print("streams", (np.percentile(out[:, 1], [5, 50, 95]) * 1000).round(1), "mm wide")
    return out


def heat_of(streams, side, columns):
    out = np.zeros((ROWS, columns), np.float32)
    lum = np.array([0.3, 0.55, 0.15])
    for (im, see, wide), start, end in ((streams[0], 0, side), (streams[1], side, columns)):
        H, W = see.shape
        h = np.interp(im @ lum, HEAT @ lum, np.linspace(0, 1, len(HEAT)))
        n = np.linspace(-1, 1, H)[:, None]
        bank = (1 - np.abs(n)) * wide[None] / 2
        usual = 0.22 + 0.44 * ss(0.0, 0.0045, bank)
        s = np.clip((see - 0.45) / 0.4, 0, 1)
        g = lambda a: nd.gaussian_filter(a, (3.0, 8), mode="nearest")
        m = g(s) + 1e-4
        soft = g(h * s) / m
        k = ss(0, 1, m * 1.6)
        # where the picture shows no liquid, what it shows beside there tells how hot this reach is
        reach = nd.gaussian_filter1d((h * s).sum(0), 40) / np.maximum(nd.gaussian_filter1d(s.sum(0), 40), 1e-3)
        all_ = soft * k + (usual + 0.6 * (reach[None] - 0.55)) * (1 - k)
        row = np.arange(ROWS) / (ROWS - 1) * (H - 1)
        col = np.minimum(np.arange(end - start), W - 1)
        out[:, start:end] = nd.map_coordinates(all_.astype(np.float32), np.meshgrid(row, col, indexing="ij"), order=1)
    return out


def noise():
    """in the kernel's order: two that bend the liquid, one that cools it in patches, a broad one, a fine one, and the drift
    of the light on the banks. In units of a quarter of their spread"""
    half = lambda t: t if t.shape[0] == 256 else t.reshape(256, 2, 256, 2).mean((1, 3))
    t = np.stack(
        [
            half(a)
            for a in (
                tile(31, 0.005, 0.030), tile(32, 0.005, 0.030), tile(33, 0.006, 0.030), tile(35, 0.03, 0.15, 256, 0.32),
                tile(34, 0.0006, 0.0028), tile(21, 0.010, 0.060, 512, 0.32)
            )
        ]
    )
    return np.clip(np.round(t / 4 * 127), -127, 127).astype(np.int8)


def usual(folder, app, lanes, heat, tiles, side):
    """the app's own kernel, run over this liquid"""
    rows, columns = heat.shape
    rim = np.stack([heat, 0 * heat + 1, 0 * heat, 0 * heat + 1], -1).astype(np.float32)
    left = ["lanes.f32", "rim.f32", "noise.i8", "liquid.json", "usual.f32"]
    lanes.tofile(folder + left[0])
    rim.tofile(folder + left[1])
    tiles.tofile(folder + left[2])
    with open(folder + left[3], "w") as f:
        json.dump(dict(columns=columns, rows=rows, side=side), f)
    subprocess.run(
        ["xcrun", "swift", os.path.join(os.path.dirname(os.path.abspath(__file__)), "lava_kernel.swift"), app, folder],
        check=True
    )
    out = np.fromfile(folder + left[4], np.float32).reshape(rows, columns, 4)[..., :3]
    for name in left:
        os.remove(folder + name)
    return out


def main():
    folder = sys.argv[1] + "/"
    f, q = np.load(folder + "shape.npz"), np.load(folder + "current.npz")
    q = {k: q[k] for k in q.files}
    side, columns = layout(q)
    streams = unroll(f, q, folder)
    lanes, heat, tiles = lanes_of(streams, side, columns), heat_of(streams, side, columns), noise()
    mean = usual(folder, sys.argv[2], lanes, heat, tiles, side)
    np.savez(folder + "liquid.npz", lanes=lanes, heat=heat, noise=tiles, usual=mean, side=side, columns=columns)
    print("lava: laid out in", columns, "columns, on the whole", mean.mean((0, 1)).round(3))


if __name__ == "__main__":
    main()
