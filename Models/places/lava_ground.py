"""The lava place's ground, read out of one picture (lava_ground.jpg). Needs numpy, scipy and Pillow.

    python3 Models/places/lava_ground.py <folder>

The picture is laid out through view 2's own camera, so view 2 shows it exactly. Channels are cut down to the lava, plates
rise, cracks sink. It writes into the folder:

    canvas.png            the picture with a margin all round
    shape.npz             heights, channel walls and the outline of the liquid on the ground, in metres
    current.npz           where every spot of the liquid lies along its stream and across it
    bare.png, glow.png    the picture parted into bare rock and glow; the liquid itself is taken out, since the app draws it

The other scripts import the projection from here."""
import math
import os
import sys
import time

import numpy as np
from PIL import Image
from scipy import ndimage as nd, sparse as sp
from scipy.sparse.linalg import spsolve

from lava_spread import LIFT, evened
from packing import bytes_of, enc, lin, ss

Image.MAX_IMAGE_PIXELS = None
PICTURE = os.path.join(os.path.dirname(os.path.abspath(__file__)), "lava_ground.jpg")
PW, PH, FINE = 1344, 756, 2  # the size that everything below is measured in, and how much finer the picture is
OPEN = 0.81  # the power that opens the picture's shadows: the deck stands in a lighter dusk than the picture shows
CRISP = 0.4  # how much stronger fine edges are drawn
HUE = np.array([1.0, 1.03, 1.04], np.float32)  # and a touch cooler, toward the deck's own light
LEFT, RIGHT, TOP, BOTTOM = 136, 136, 64, 128  # the canvas's margins
ZOOM, SHIFT = 1.16, 0.045  # how the picture lies in view 2
GROUND, DEEP = -0.0905, 0.024  # the plates, below the plinth's top, and the liquid below the plates
WIDTH = 0.014  # metres: the usual width of a stream, which its length is measured by
STEP, BOX = 0.0007, (-0.86, 0.62, -0.50, 0.86)  # the grid the ground is worked out on

# view 2's camera: where it stands, its way, right and up. The app's own numbers
EYE = np.array((0.41946, -0.89953, 0.94753))
AHEAD = np.array((-0.29884, 0.64086, -0.70711))
AHEAD /= np.linalg.norm(AHEAD)
ASIDE = np.cross(AHEAD, (-0.29884, 0.64086, 0.70711))
ASIDE /= np.linalg.norm(ASIDE)
UPWARD = np.cross(ASIDE, AHEAD)
TAN = math.tan(math.radians(10))
BACK = -AHEAD[:2] / np.linalg.norm(AHEAD[:2])
# the streams' middles in the picture; they end in points a little past its edges
MAIN = [
    (119, -14), (124, 2), (140, 25), (143, 47), (160, 58), (180, 70), (196, 86), (225, 90), (250, 91), (262, 96),
    (268, 110), (284, 122), (289, 135), (297, 148), (294, 165), (290, 180), (282, 193), (289, 208), (305, 222), (318, 243),
    (338, 253), (350, 264), (349, 281), (340, 297), (331, 312), (321, 335), (307, 355), (312, 374), (313, 386), (298, 400),
    (285, 420), (274, 440), (264, 456), (262, 475), (256, 487), (263, 501), (276, 515), (291, 530), (305, 537), (310, 555),
    (303, 575), (301, 600), (299, 625), (296, 638), (312, 645), (330, 651), (345, 666), (353, 682), (355, 699), (354, 712),
    (366, 725), (380, 740), (386, 757), (381, 772), (396, 779), (414, 785), (429, 800), (437, 814), (440, 826)
]
SIDE = [
    (983, -14), (987, 0), (996, 12), (1012, 30), (1028, 41), (1036, 56), (1032, 70), (1036, 83), (1050, 92), (1058, 106),
    (1063, 122), (1073, 131), (1100, 140), (1125, 150), (1148, 160), (1170, 170), (1190, 164), (1215, 160), (1240, 157),
    (1256, 161), (1271, 172), (1290, 182), (1312, 194), (1326, 201)
]
FIRST, LAST, LOWEST = -14, 1326, 826  # nothing is open above, to the right and below of here: there the rock is whole

# stones that clearly stand out of the ground: middle, half size (picture pixels), rise in millimetres
STONES = [
    (622, 143, 38, 26, 9), (540, 118, 70, 34, 6), (298, 270, 30, 20, 9), (243, 215, 34, 34, 11), (358, 165, 42, 46, 6),
    (776, 252, 17, 10, 9), (788, 315, 15, 17, 9), (766, 282, 15, 10, 6), (842, 246, 13, 11, 6), (77, 180, 13, 8, 7),
    (642, 116, 11, 9, 8), (724, 430, 12, 13, 7), (1012, 306, 11, 6, 6), (1029, 310, 8, 5, 5), (1222, 522, 26, 26, 5),
    (1180, 540, 60, 40, 6), (1100, 90, 90, 48, 9), (1065, 640, 60, 50, 6), (1050, 740, 28, 18, 8), (1010, 742, 20, 15, 7)
]


def shut(px, py):
    """0 where a stream runs freely, rising to 1 at the point where it ends; places in picture pixels"""
    return np.clip(
        np.maximum(np.maximum((FIRST + 48 - py) / 48, (py - LOWEST + 56) / 56), (px - LAST + 36) / 36), 0, 1
    ).astype(np.float32)


def ground(px, py, z):
    """a spot in the picture (picture pixels) -> where its line of sight meets the height z"""
    u = np.asarray(px, float) / PW
    v = 1 - np.asarray(py, float) / PH
    d = (
        AHEAD
        + ASIDE * (((u - 0.5 - SHIFT) * ZOOM * 2 * TAN * 16 / 9)[..., None])
        + UPWARD * (((v - 0.5) * ZOOM * 2 * TAN)[..., None])
    )
    t = (z + GROUND - EYE[2]) / d[..., 2]
    return EYE[0] + d[..., 0] * t, EYE[1] + d[..., 1] * t


def path(pts, z, step=0.0006):
    """a line drawn on the picture, as places on the ground"""
    x, y = ground(*np.array(pts, float).T, z)
    s = np.r_[0, np.cumsum(np.hypot(np.diff(x), np.diff(y)))]
    t = np.arange(0, s[-1], step)
    k = 0.004 / step
    return (
        nd.gaussian_filter1d(np.interp(t, s, x), k, mode="nearest"),
        nd.gaussian_filter1d(np.interp(t, s, y), k, mode="nearest")
    )


def proj(x, y, z):
    """a point (z above the ground plane) -> canvas position in picture pixels, y down"""
    a, b, c = x - EYE[0], y - EYE[1], z + GROUND - EYE[2]
    f = a * AHEAD[0] + b * AHEAD[1] + c * AHEAD[2]
    u = (a * ASIDE[0] + b * ASIDE[1] + c * ASIDE[2]) / f / (2 * TAN * 16 / 9) / ZOOM + 0.5 + SHIFT
    v = (a * UPWARD[0] + b * UPWARD[1] + c * UPWARD[2]) / f / (2 * TAN) / ZOOM + 0.5
    return (u * PW + LEFT).astype(np.float32), ((1 - v) * PH + TOP).astype(np.float32)


def at(img, px, py):
    """look the canvas (twice the picture's size) up at picture-pixel places"""
    return nd.map_coordinates(img, [py * 2 - 0.5, px * 2 - 0.5], order=1, mode="mirror", prefilter=False)


def masks(s):
    """how much of every spot glows, and how much of it is liquid"""
    r = s[..., 0] - 0.5 * (s[..., 1] + s[..., 2])
    hot = ss(0.48, 0.62, s[..., 1]) * ss(0.12, 0.22, s[..., 0] - s[..., 2]) * ss(0.7, 0.85, s[..., 0])
    return np.maximum(ss(0.10, 0.28, r), hot), np.maximum(ss(0.25, 0.37, s[..., 1]) * ss(0.22, 0.42, r), hot)


def grown(a, k):
    return np.repeat(np.repeat(a, k, 0), k, 1)


def carry_right(small, glow):
    """more rock past the picture's right edge: a piece of the picture itself, joined along the line where both agree and
    evened in tone. Also the first and last row that it covers without being mirrored"""
    R = RIGHT
    band = 24
    best = None
    Y = np.arange(PH)
    my = lambda y: np.where(np.abs(y) % (2 * PH - 2) >= PH, 2 * PH - 2 - np.abs(y) % (2 * PH - 2), np.abs(y) % (2 * PH - 2))
    for dx in range(R + 6, 420, 6):
        for dy in range(-150, 151, 6):
            yy = my(Y - dy)
            c = small[yy][:, PW - band - dx:PW - dx]
            e = np.abs(small[:, PW - band:] - c).mean() + 5 * glow[yy][:, PW - band - dx:PW + R - dx].mean()
            if best is None or e < best[0]:
                best = (e, dx, dy)
    e, dx, dy = best
    yy = my(Y - dy)
    cost = nd.gaussian_filter(
        np.abs(small[:, PW - band:PW - 3] - small[yy][:, PW - band - dx:PW - 3 - dx]).sum(-1), 0.8
    ) ** 1.5
    acc = cost.copy()
    for j in range(1, PH):
        q = np.pad(acc[j - 1], 1, constant_values=9e9)
        acc[j] += np.minimum(np.minimum(q[:-2], q[1:-1]), q[2:])
    col = np.empty(PH, int)
    col[-1] = acc[-1].argmin()
    for j in range(PH - 2, -1, -1):
        lo = max(col[j + 1] - 1, 0)
        col[j] = lo + acc[j, lo:col[j + 1] + 2].argmin()
    col = col + PW - band
    print("to the right: a piece moved by", dx, dy, "misfit", round(float(e), 3))
    s0 = PW - band
    one = np.concatenate([small, np.zeros((PH, R, 3), np.float32)], 1)
    taken = np.arange(PW + R)[None] >= col[:, None]
    one[:, s0:] = np.where(taken[:, s0:, None], small[yy][:, s0 - dx:PW + R - dx], one[:, s0:])
    tone = evened(one, taken.astype(int))[:, s0:]
    near = nd.distance_transform_edt(~taken[:, s0:], return_distances=False, return_indices=True)
    tone = np.exp(tone[tuple(near)]).astype(np.float32)

    def go(a, k):
        x = np.arange((PW + R) * k)
        w = ss(-1.5, 1.5, x[None] / k - np.interp(np.arange(PH * k) / k, Y, col)[:, None])[..., None].astype(np.float32)
        yk = np.clip((my(Y - dy)[:, None] * k + np.arange(k)[None]).ravel(), 0, PH * k - 1)
        flip = np.repeat((Y - dy < 0) | (Y - dy >= PH), k)
        yk = np.where(flip, (yk // k) * k + (k - 1 - yk % k), yk)
        body = np.concatenate([a, np.zeros((a.shape[0], R * k, *a.shape[2:]), a.dtype)], 1)
        s0 = (PW - band) * k
        c = a[yk][:, s0 - dx * k:(PW + R - dx) * k]
        full = 255 if a.dtype == np.uint8 else 1
        c = np.clip((c / full + LIFT) * grown(tone, k) - LIFT, 0, 1).astype(np.float32) * full
        body[:, s0:] = body[:, s0:] * (1 - w[:, s0:]) + c * w[:, s0:] + (0.5 if a.dtype == np.uint8 else 0)
        return body

    return go, (max(dy, 0), min(PH + dy, PH))


def picture():
    """the picture in the deck's light. Shadows are opened in the large only: cracks, stones and edges keep the contrast that
    they have in the picture"""
    a = np.asarray(Image.open(PICTURE).convert("RGB"), np.float32) / 255
    # it came with a faint weave from dot to dot: that is halved, and shapes a few dots wide gain what the app's own drawing
    # softens
    f = np.hypot(np.fft.fftfreq(a.shape[0])[:, None], np.fft.rfftfreq(a.shape[1])[None])
    keep = 1 + CRISP * np.exp(-((f - 0.2) / 0.11) ** 2) - 0.5 * ss(0.34, 0.5, f)
    a = np.stack([np.fft.irfft2(np.fft.rfft2(a[..., q]) * keep, a.shape[:2]) for q in range(3)], -1)
    a = lin(np.clip(a, 0, 1)).astype(np.float32)
    y = a @ np.array([0.3, 0.55, 0.15], np.float32) + 0.002
    a = a ** OPEN
    rock = 1 - masks(enc(a))[0]
    around = nd.gaussian_filter(y * rock, 15 * FINE) / np.maximum(nd.gaussian_filter(rock, 15 * FINE), 1e-3)
    return Image.fromarray(bytes_of(a * HUE * ((y / np.maximum(around, 0.002)) ** ((1 - OPEN) * rock))[..., None]))


def canvas():
    """the picture carried on past its edges with pieces of itself: rock to the right and both streams below, mirrored to
    the left and above. Also the rows in which the rock to the right is not mirrored"""
    im = picture()
    small = np.asarray(im.resize((PW, PH), Image.BOX), np.float32) / 255
    glow, core = masks(small)
    go, rows = carry_right(small, glow)
    best = None
    for dy in range(130, 250, 2):
        for dx in range(20, 130, 2):
            a, b = np.s_[PH - 36:PH, 330:440], np.s_[PH - 36 - dy:PH - dy, 330 - dx:440 - dx]
            e = (
                np.abs(glow[a] - glow[b]).mean()
                + 2 * np.abs(core[a] - core[b]).mean()
                + 0.6 * np.abs(small[a] - small[b]).mean()
            )
            if best is None or e < best[0]:
                best = (e, dx, dy)
    e, dx, dy = best
    print("below: a piece moved by", dx, dy, "misfit", round(float(e), 3))
    L, R, T, B = LEFT, RIGHT, TOP, BOTTOM
    wide = go(small, 1)

    def cols(a, k, shift=0):
        x = np.abs(np.arange(-L * k, (PW + R) * k) - shift * k)
        return a[:, x]

    # where the copy takes over: a line through the places where both agree
    A, C = cols(wide, 1), cols(wide, 1, dx)
    band = 40
    cost = nd.gaussian_filter(np.abs(A[PH - band:PH - 4] - C[PH - band - dy:PH - 4 - dy]).sum(-1), 1.0) ** 1.5
    acc = cost.copy()
    for j in range(1, acc.shape[1]):
        q = np.pad(acc[:, j - 1], 1, constant_values=9e9)
        acc[:, j] += np.minimum(np.minimum(q[:-2], q[1:-1]), q[2:])
    row = np.empty(acc.shape[1], int)
    row[-1] = acc[:, -1].argmin()
    for j in range(acc.shape[1] - 2, -1, -1):
        lo = max(row[j + 1] - 1, 0)
        row[j] = lo + acc[lo:row[j + 1] + 2, j].argmin()
    row = nd.gaussian_filter1d(row.astype(float), 1.0) + PH - band
    k = FINE
    a = go(np.asarray(im), k)
    body = cols(a, k)
    top = body[1:T * k + 1][::-1]
    low = cols(a, k, dx)[(PH - band - dy) * k:(PH + B - dy) * k]
    full = np.concatenate([top, body, np.zeros((B * k, body.shape[1], 3), np.uint8)])
    y = np.arange((PH - band) * k, (PH + B) * k)[:, None] / k
    w = ss(
        -2.5, 2.5, y - np.interp(np.arange(body.shape[1]) / k, np.arange(len(row)), row)[None]
    )[..., None].astype(np.float32)
    s0 = (T + PH - band) * k
    full[s0:] = (full[s0:] * (1 - w) + low * w + 0.5).astype(np.uint8)
    return Image.fromarray(full), rows


def read(im):
    """which spots are liquid, which are open, and how high the rest stands, all as the picture shows it"""
    W, H = im.size[0] // FINE, im.size[1] // FINE
    s = np.asarray(im, np.float32) / 255
    glow, core = masks(s)
    lum = lin(s) @ np.array([0.3, 0.55, 0.15], np.float32)
    g = nd.gaussian_filter
    # the liquid, with the pieces of crust that swim in it, and the thin glowing lines apart from it
    c = nd.binary_closing(
        np.pad(core > 0.45, 20, mode="edge"), nd.generate_binary_structure(2, 1), iterations=7
    )[20:-20, 20:-20]
    c = nd.binary_fill_holes(c)
    lab, n = nd.label(c)
    size = nd.sum_labels(c, lab, np.arange(n + 1))
    c = (size > 900)[lab]
    o = glow > 0.38
    o = nd.binary_closing(np.pad(o, 20, mode="edge"), iterations=3)[20:-20, 20:-20] | c
    lab, n = nd.label(o, np.ones((3, 3)))
    size = nd.sum_labels(o, lab, np.arange(n + 1))
    o = (size > 60)[lab]
    o = nd.binary_fill_holes(o)
    whole = np.ones(o.shape, bool)
    whole[(TOP + FIRST) * 2:(TOP + LOWEST) * 2, :(LEFT + LAST) * 2] = False
    c[whole] = o[whole] = False
    # the shaded top of the walls belongs to the opening too
    dusk = g(np.where(o, 0, enc(lum)), 2.0) / np.maximum(g(1.0 - o, 2.0), 1e-3)
    near = nd.distance_transform_edt(~nd.binary_dilation(c, iterations=2))
    far, (up, _) = nd.distance_transform_edt(~o, return_indices=True)
    # only toward the far bank: dark rock on the near side is rock, since the picture cannot see that wall
    behind = np.arange(H * 2)[:, None] - up < 0.5 * far
    wide = nd.binary_dilation(nd.binary_opening(o, iterations=5), iterations=6)
    grow = (dusk < 0.115) & (far < np.where(behind, 22, 3)) & (nd.distance_transform_edt(~wide) < 26)
    o2 = nd.binary_opening(nd.binary_propagation(o, mask=o | grow), iterations=1) | o
    o2 = nd.binary_fill_holes(o2)
    o2[whole] = False
    # cracks, and how far every spot is from one
    bg = g(np.where(o2, np.median(lum), lum), 34)
    l1 = g(lum, 1.6)
    k = np.clip(1 - l1 / (0.50 * bg), 0, 1)
    k = np.where(o2, 0, k)
    hard = k > 0.30
    lab, n = nd.label(hard, np.ones((3, 3)))
    size = nd.sum_labels(hard, lab, np.arange(n + 1))
    hard = (size > 420)[lab]
    k = k * nd.binary_dilation(hard, iterations=2)
    busy = np.sqrt(g((np.log(lum + 0.004) - np.log(g(lum, 5) + 0.004)) ** 2, 14))
    wall = hard | o2
    d = nd.distance_transform_edt(~wall)
    gravel = ss(0.50, 0.68, busy)
    A = 0.0100 * (1 - 0.8 * gravel)
    z = A * (1 - np.exp(-d / 34.0))
    z = g(z, 9.0) - 0.0040 * gravel
    z = g(z, 6.0) - 0.0045 * g(k * nd.binary_dilation(hard, iterations=3), 1.5)
    z -= g(z, 220) * 0.55
    yy, xx = np.mgrid[0:H * 2, 0:W * 2].astype(np.float32) / 2
    xx -= LEFT
    yy -= TOP
    for (x, y, a, b, h) in STONES:
        q = ((xx - x) / a) ** 2 + ((yy - y) / b) ** 2
        z += h * 0.001 * np.clip(1 - q, 0, 1) ** 0.6 * (~o2)
    z = np.where(o2, 0, z).astype(np.float32)
    edge = nd.distance_transform_edt(~o2)
    z = z * ss(0, 16, edge) - 0.0012 * np.exp(-edge / 4) * (~o2)
    z = z.astype(np.float32)
    print(f"plates {z.min() * 1000:.1f} to {z.max() * 1000:.1f} mm")
    return c, o2, z


def driven(v, spine, x, y):
    """the pressure that drives one stream, 1 where it enters and 0 where it leaves: its cells, the neighbours of each (-1
    where there is a bank), and the pressure in them"""
    st = float(x[1] - x[0])
    ny, nx = v.shape
    sx, sy = spine
    i, j = np.round((sy - y[0]) / st).astype(int), np.round((sx - x[0]) / st).astype(int)
    q = (i > 1) & (j > 1) & (i < ny - 2) & (j < nx - 2)
    i, j = i[q], j[q]
    q = v[i, j]
    i, j = i[q], j[q]
    lab, _ = nd.label(v)
    ii, jj = np.nonzero(lab == lab[i[len(i) // 2], j[len(j) // 2]])
    n = len(ii)
    idx = -np.ones(v.shape, np.int64)
    idx[ii, jj] = np.arange(n)
    inlet, outlet = np.hypot(ii - i[0], jj - j[0]) * st < 0.006, np.hypot(ii - i[-1], jj - j[-1]) * st < 0.006
    E = [
        (di, dj, idx[np.clip(ii + di, 0, ny - 1), np.clip(jj + dj, 0, nx - 1)])
        for di, dj in ((0, 1), (1, 0), (0, -1), (-1, 0))
    ]
    diag = sum((b >= 0).astype(float) for *_, b in E)
    r = np.concatenate([np.nonzero(b >= 0)[0] for *_, b in E])
    col = np.concatenate([b[b >= 0] for *_, b in E])
    fix = inlet | outlet
    k = ~fix[r]
    M = sp.csr_matrix(
        (np.r_[-np.ones(k.sum()), np.where(fix, 1.0, diag)], (np.r_[r[k], np.arange(n)], np.r_[col[k], np.arange(n)])), (n, n)
    )
    return ii, jj, E, spsolve(M.tocsc(), np.where(inlet, 1.0, 0.0))


def falls(E, p):
    """how the pressure falls at every cell, across the grid and up it"""
    g = lambda b: np.where(b >= 0, p[np.maximum(b, 0)] - p, 0.0)
    (_, _, e), (_, _, n), (_, _, w), (_, _, s) = E
    return (g(e) - g(w)) / 2, (g(n) - g(s)) / 2


def lay(c, o2, z):
    """the same on the ground itself, with walls down to the liquid where the picture could not see them, and level under
    the player"""
    g = nd.gaussian_filter
    x0, x1, y0, y1 = BOX
    st = STEP
    X, Y = np.meshgrid(np.arange(x0, x1, st, np.float32), np.arange(y0, y1, st, np.float32))
    hgt = np.zeros_like(X)
    for i in range(5):
        px, py = proj(X, Y, hgt)
        hgt += (at(z, px, py) - hgt) * (0.9 if i else 1.0)
    px, py = proj(X, Y, 0 * X)
    op = at(o2.astype(np.float32), px, py) > 0.5
    D = DEEP
    tip = shut(px - LEFT, py - TOP)
    inn = nd.distance_transform_edt(op) * st
    ridge = nd.maximum_filter(np.where(op, inn, 0), size=int(0.03 / st))
    deep = np.clip(1.5 * 2 * ridge, 0.0045, D)
    deep = g(deep, 6)
    qx, qy = proj(X, Y, -D + 0 * X)
    liq = at(c.astype(np.float32), qx, qy) > 0.5
    end = shut(qx - LEFT, qy - TOP)
    cot = 1.0 / math.tan(math.radians(45))
    sx, sy = BACK * D * cot / st
    seen = (
        nd.map_coordinates(
            op.astype(np.float32),
            [np.mgrid[0:X.shape[0]] [:, None] + sy + 0 * X, np.arange(X.shape[1])[None] + sx + 0 * X],
            order=1,
            mode="nearest"
        )
        > 0.5
    )
    hidden = op & ~seen
    lane, open_lane = np.zeros(X.shape, bool), np.zeros(X.shape, bool)
    spine = {}
    for name, pts in (("main", MAIN), ("side", SIDE)):
        lx, ly = path(pts, -D)
        spine[name] = (lx, ly)
        i, j = np.round((ly - y0) / st).astype(int), np.round((lx - x0) / st).astype(int)
        q = (i >= 0) & (j >= 0) & (i < X.shape[0]) & (j < X.shape[1])
        lane[i[q], j[q]] = True
        for f in np.linspace(0, 1, 9):
            i, j = (
                np.round((ly + BACK[1] * D * f - y0) / st).astype(int),
                np.round((lx + BACK[0] * D * f - x0) / st).astype(int)
            )
            q = (i >= 0) & (j >= 0) & (i < X.shape[0]) & (j < X.shape[1])
            open_lane[i[q], j[q]] = True
    middle = nd.distance_transform_edt(~lane) * st
    lane = (middle < 0.0042 * (1 - 0.8 * end)) & (end < 1)
    aside = nd.distance_transform_edt(~open_lane) * st
    # toward their ends the crack and the liquid draw together to a point
    may = lambda t, d: (t <= 0) | (t < 1) & (d < 0.018 * (1 - t) + 0.0012)
    op &= may(tip, aside)
    op |= (aside < 0.0052 * (1 - 0.8 * tip)) & (tip < 1)
    op |= nd.binary_dilation(lane, iterations=2)
    op = nd.binary_fill_holes(op)
    inn = nd.distance_transform_edt(op) * st
    ridge = nd.maximum_filter(np.where(op, inn, 0), size=int(0.03 / st))
    deep = g(np.clip(3.0 * ridge, 0.0045, D), 6)
    v = lane | (liq | (hidden & (inn > 0.0055) & (nd.distance_transform_edt(~liq) * st < 0.030))) & op & (inn > 0.0015)
    ball = lambda q: (lambda a: np.hypot(*np.meshgrid(a, a)) <= q)(np.arange(-q, q + 1))
    v = nd.binary_closing(np.pad(v, 12, mode="edge"), ball(9))[12:-12, 12:-12]
    op |= nd.binary_dilation(v, iterations=2)
    v = nd.binary_opening(v, ball(5)) | lane
    v &= nd.binary_opening(v, ball(11)) | (middle < 0.008)  # no pockets off to the side, where nothing would flow
    v = nd.binary_fill_holes(v) & (may(end, middle) | lane)
    inn = nd.distance_transform_edt(op) * st
    lab, n = nd.label(v)
    keep = np.unique(lab[lane])
    v = np.isin(lab, keep[keep > 0])
    # nor pockets that the picture does not see, where the liquid would stand still
    still = np.zeros(v.shape, bool)
    for line in spine.values():
        ii, jj, E, p = driven(v, line, X[0], Y[:, 0])
        speed = np.zeros(v.shape)
        speed[ii, jj] = np.hypot(*falls(E, p))
        speed = g(speed, 2)
        still |= (speed > 0) & (speed < 0.3 * nd.maximum_filter(speed, size=int(0.03 / st)))
    v &= ~(nd.binary_dilation(nd.binary_opening(still, iterations=2), iterations=2) & ~liq & (middle > 0.0055))
    v = nd.binary_opening(v, ball(5)) | lane
    lab, n = nd.label(v)
    keep = np.unique(lab[lane])
    v = np.isin(lab, keep[keep > 0])
    dv = nd.distance_transform_edt(~v) * st
    rng = np.random.default_rng(5)
    rough = sum(g(rng.standard_normal(X.shape).astype(np.float32), q) * q * w for q, w in ((2.2, 1.0), (5, 1.0), (12, 0.8)))
    rough /= rough.std()
    near = dv < 0.045
    part = np.where(near, inn / np.maximum(inn + dv, 1e-6), 1 - np.exp(-inn / np.maximum(0.5 * deep, 1e-4)))
    dep = np.where(near, D, deep)
    wall_z = -dep * np.clip(part, 0, 1) ** 1.1 + 0.0011 * rough * 4 * np.clip(part, 0, 1) * (1 - np.clip(part, 0, 1))
    hz = np.where(op, wall_z, hgt)
    hz = np.where(v, -D - 0.006 * ss(0.0, 0.003, nd.distance_transform_edt(v) * st), hz)
    # which part of the walls the picture never saw
    depth = np.clip(-hz, 0, D)
    ii, jj = np.mgrid[0:X.shape[0], 0:X.shape[1]].astype(np.float32)
    seen = nd.map_coordinates(
        op.astype(np.float32), [ii + BACK[1] * depth * cot / st, jj + BACK[0] * depth * cot / st], order=1, mode="nearest"
    )
    # nor do we count what it saw of a near or a sideways bank, at so flat an angle that a few of its dots cover the whole wall
    wall = g(hz, 1.4)
    up, right = np.gradient(wall, st)
    to = np.stack([EYE[0] - X, EYE[1] - Y, EYE[2] - GROUND - wall])
    facing = (to[2] - right * to[0] - up * to[1]) / np.linalg.norm(to, axis=0) / np.sqrt(1 + right ** 2 + up ** 2)
    up, right = np.gradient(g(hz, 5.0), st)
    near = ss(-0.3, 0.1, (right * BACK[0] + up * BACK[1]) / np.maximum(np.hypot(right, up), 0.2))
    unseen = np.where(op, np.maximum(1 - seen, near * (1 - ss(0.15, 0.45, facing))) * (1 - ss(0.45, 0.8, end)), 0)
    unseen = g(unseen, 1.0)
    # level under the player
    under = 1 - ss(0.0, 0.05, np.hypot(np.maximum(np.abs(X) - 0.225, 0), np.maximum(np.abs(Y) - 0.175, 0)))
    flat = np.where(op, hz, np.minimum(hz * (1 - 0.6 * under), 0.006 * under + (1 - under) * 1))
    for a in (-0.18, 0.18):
        for b in (-0.135, 0.135):
            r = np.hypot(X - a, Y - b)
            q = 1 - ss(0.026, 0.055, r)
            flat = flat * (1 - q)
    gap = np.hypot(np.maximum(np.abs(X) - 0.226, 0), np.maximum(np.abs(Y) - 0.176, 0))
    print("nearest lava to the player", round(1000 * float(gap[v].min())), "mm")
    return dict(
        z=flat.astype(np.float32),
        op=op,
        v=v,
        unseen=unseen.astype(np.float32),
        part=np.where(op, np.clip(part, 0, 1), 0).astype(np.float32),
        x=X[0],
        y=Y[:, 0],
        core=c,
        open=o2,
        zp=z,
        ground=GROUND,
        deep=DEEP,
        **{f"spine_{k}": np.stack(q) for k, q in spine.items()}
    )


def current(f):
    """a thick liquid moves as a plug: each bit keeps its place across the crack (n, -1 one bank to 1 the other) and travels
    down it (a, metres; equal areas, so it runs quicker and stretches where the crack is narrow). Both follow from the
    pressure that drives it, solved over the cells of every stream"""
    v = f["v"]
    x, y = f["x"], f["y"]
    st = float(x[1] - x[0])
    ny, nx = v.shape
    A, N = (np.full(v.shape, np.nan, np.float32) for _ in range(2))
    which = np.zeros(v.shape, np.int8)
    lab, _ = nd.label(v)
    for c, name in enumerate(("main", "side"), 1):
        ii, jj, E, p = driven(v, f["spine_" + name], x, y)
        n = len(ii)
        gx, gy = falls(E, p)
        # the across coordinate is the partner of the pressure: its slope is the pressure's slope turned a quarter
        rhs = np.zeros(n)
        for di, dj, b in E:
            o = b >= 0
            tx, ty = -(gy[o] + gy[b[o]]) / 2, (gx[o] + gx[b[o]]) / 2
            rhs[o] -= tx * dj + ty * di
        r, col = np.concatenate([np.nonzero(b >= 0)[0] for *_, b in E]), np.concatenate([b[b >= 0] for *_, b in E])
        L = sp.csr_matrix(
            (np.r_[-np.ones(len(r)), np.bincount(r, minlength=n) + 1e-9], (np.r_[r, np.arange(n)], np.r_[col, np.arange(n)])),
            (n, n)
        )
        psi = spsolve(L.tocsc(), rhs)
        mid = (p > 0.05) & (p < 0.95)
        lo, hi = np.percentile(psi[mid], [0.5, 99.5])
        nn = np.clip(2 * (psi - lo) / (hi - lo) - 1, -1, 1)
        order = np.argsort(-p)
        a = np.empty(n)
        a[order] = np.arange(n) * st * st / WIDTH
        A[ii, jj], N[ii, jj], which[ii, jj] = a, nn, c
        print(name, "stream", round(n * st * st * 1e4), "cm2")
    return dict(a=A, n=N, which=which)


def parted(im, core_):
    """the picture as bare rock and as glow; their sum is the picture. Where the liquid was, the wall beside it is
    carried across: dark rock, lit red. The rock's pale lip would show as a grey line along the lava"""
    s = np.asarray(im, np.float32) / 255
    g = nd.gaussian_filter
    glow, core = masks(s)
    much = np.clip(g(glow, 1.0), 0, 1)[..., None]
    c = nd.binary_dilation(core_ | (core > 0.35), iterations=3)
    L = lin(s)
    grey = L[..., 2:3] * np.array([1.05, 0.98, 0.96], np.float32)
    base = L * (1 - much) + grey * much
    glo = np.maximum(L - base, 0) * much ** 0.5
    idx = nd.distance_transform_edt(
        c | (much[..., 0] < 0.05) & nd.binary_dilation(c, iterations=10), return_distances=False, return_indices=True
    )
    fb, fg = base[idx[0], idx[1]], glo[idx[0], idx[1]]
    for q in range(3):
        fb[..., q], fg[..., q] = g(fb[..., q], 1.6), g(fg[..., q], 2.2)
    fb = np.minimum(fb.mean(-1, keepdims=True), 0.016) * np.array([1.04, 0.99, 0.97], np.float32)
    # rough like the rock a little way off
    rough = nd.shift(base.mean(-1), (43, 118), order=0, mode="mirror")
    rough = np.clip(rough / np.maximum(g(rough, 7.0), 0.004), 0.35, 1.9)[..., None]
    red = np.maximum(fg[..., :1], 0.11) * rough
    fg = np.concatenate([red, 0.026 * red + 0.085 * red ** 2, 0.006 * red], -1)
    m = np.clip(g(c.astype(np.float32), 1.0), 0, 1)[..., None]
    return base * (1 - m) + fb * m, glo * (1 - m) + fg * m


def main():
    out = sys.argv[1] + "/"
    t0 = time.time()
    im, rows = canvas()
    im.save(out + "canvas.png", compress_level=1)
    f = lay(*read(im))
    np.savez(out + "shape.npz", rows=rows, **f)
    np.savez(out + "current.npz", **current(f))
    for name, a in zip(("bare", "glow"), parted(im, f["core"])):
        Image.fromarray(bytes_of(a)).save(out + name + ".png", compress_level=1)
    print(f"lava: ground read, {time.time() - t0:.0f} s")


if __name__ == "__main__":
    main()
