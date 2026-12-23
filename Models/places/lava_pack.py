"""Lava Veins as the app reads it, made from what the steps before it left in a folder. Needs numpy, scipy and Pillow.

    python3 Models/places/lava_pack.py <folder> <RecordPlayer/Resources/lava.bin>

The rock is one picture laid over a mesh through view 2's own camera; the lava's glow on it is a second picture that the app
adds as light, so it can rise and sink with the lava. Beside them comes what the app needs to draw the liquid itself."""
import math
import sys
import time

import numpy as np
from PIL import Image
from scipy import ndimage as nd

import lava_ground as lens
from lava_ground import BOTTOM, FINE, FIRST, LEFT, LOWEST, PH, PW, RIGHT, TOP, ground, proj, shut
from lava_liquid import BIN, DA, ROWS, pick, places, tile
from lava_spread import spread
from packing import PlaceFile, bytes_of, enc, lin, rtin, ss

Image.MAX_IMAGE_PIXELS = None
FOLDER = sys.argv[1] + "/"
K = FINE  # the app's rock is as fine as the picture itself
CW, CH = PW + LEFT + RIGHT, PH + TOP + BOTTOM
# the app's rock reaches further than the canvas the ground was read from, for tall and very wide windows
MORE = dict(left=200, right=300, top=200, bottom=420)
WIDE, TALL = PW + MORE["left"] + MORE["right"], PH + MORE["top"] + MORE["bottom"]
OX, OY = MORE["left"] - LEFT, MORE["top"] - TOP
CROPS = [(0, 0, 640, CH), (1040, 0, CW, 400)]  # the parts of the canvas that glow
SQUARE, CELLS = (-0.86, -0.50, 1.48), 2048  # the ground the mesh follows closely: a corner, a side, and cells along it
# how bright the rock is, how much less toward the viewer, and the haze round the lava
ROCK, FRONT, BLOOM = 0.80, 0.20, 0.10
SCALE = 1.3  # the glow is kept this much darker, so that it may also grow
BRIGHT = np.array([0.5, 0.4, 0.1])  # what a colour counts as light
BANK = 0.006  # metres from the bank that the liquid's own map keeps, as the app's `flow` reads it


def dusk(px, py):
    """1 in the picture's own frame, sinking into the dark outside it; places on the canvas in picture pixels"""
    x, y = px - LEFT, py - TOP
    d = np.hypot(
        np.where(x < 700, np.maximum(150 - x, 0) / 330, np.maximum(x - 1345, 0) / 280),
        np.where(y < 400, np.maximum(20 - y, 0) / 205, np.maximum(y - 735, 0) / 425)
    )
    return 1 - ss(0, 1, d)


def lit(py):
    """1 where the lava runs hot; it cools toward the ends above and below the picture"""
    return 1 - 0.75 * shut(0, py - TOP) ** 1.5


class Place:
    """what the steps before this one know about any spot of the ground"""

    def __init__(self):
        f = np.load(FOLDER + "shape.npz")
        self.f = {k: f[k] for k in ("x", "y", "z", "v", "op", "part", "unseen", "core", "zp")}
        self.deep, self.ground, self.rows = float(f["deep"]), float(f["ground"]), f["rows"]
        # the walls were read off a grid: evened out a little, they meet the liquid in a smooth line
        self.f["wall"] = np.where(self.f["op"], nd.gaussian_filter(self.f["z"].astype(np.float32), 1.4), self.f["z"])
        x, y = self.f["x"], self.f["y"]
        self.x0, self.y0, self.st = float(x[0]), float(y[0]), float(x[1] - x[0])
        light = np.load(FOLDER + "light.npz")
        self.sky = light["sky"]
        self.kept = nd.gaussian_filter(light["shade"].astype(np.float32), 0.8)
        self.big = float(x[-1] - x[0]) / self.kept.shape[1]
        q = np.load(FOLDER + "current.npz")
        self.q = {k: q[k] for k in q.files}
        q = np.load(FOLDER + "liquid.npz")
        self.liquid = {k: q[k] for k in q.files}
        self.side, self.columns = int(q["side"]), int(q["columns"])
        self.column, self.row = places(self.q, self.side)

    def plan(self, a, x, y, order=1):
        return nd.map_coordinates(
            a.astype(np.float32) if order else a,
            [(y - self.y0) / self.st, (x - self.x0) / self.st],
            order=order,
            mode="nearest"
        )

    def at(self, name, x, y, order=1):
        return self.plan(self.f[name], x, y, order)

    def shade(self, x, y):
        return np.clip(
            nd.map_coordinates(
                self.kept, [(y - self.y0) / self.big - 0.5, (x - self.x0) / self.big - 0.5], order=1, mode="nearest"
            ),
            0,
            1
        )

    def rock(self, x, y):
        return self.shade(x, y) * (ROCK - FRONT * ss(-0.05, -0.45, y))

    def beside(self):
        """which spots of the canvas the picture itself shows, or lie beside the lava, in picture pixels"""
        a = nd.distance_transform_edt(~self.f["core"][::K, ::K]) < 40
        a[:TOP + FIRST - 6] = a[TOP + LOWEST + 6:] = False
        a[TOP:TOP + PH, LEFT:LEFT + PW - 28] = True
        return a


def usual_at(liquid, column, row):
    return np.stack(
        [
            nd.map_coordinates(liquid["usual"][..., i], [np.clip(row, 0, ROWS - 1), column - 0.5], order=1, mode="nearest")
            for i in range(3)
        ],
        -1
    )


# ---- the ground
def mesh(e):
    """the plates and the cracks' walls, fine where they bend, and flat ground carried on past the picture"""
    x0, y0, side = SQUARE
    X, Y = np.meshgrid(x0 + np.arange(CELLS + 1) * side / CELLS, y0 + np.arange(CELLS + 1) * side / CELLS)
    last = e.f["y"][-1]
    op = e.at("op", X, Y, 0) > 0.5
    z = np.where(op, e.at("wall", X, Y), e.at("z", X, Y))
    edge = np.minimum(np.minimum(X - x0, x0 + side - X), np.minimum(Y - y0, last - Y))
    z = np.where(op, z, z * ss(0, 0.03, edge))
    z = np.where(Y <= last, z, 0)
    op &= Y <= last
    near = nd.distance_transform_edt(~op) * side / CELLS
    i, j, tri = rtin(z.astype(np.float32), np.where(op | (near < 0.004), 0.00030, 0.0010).astype(np.float32), 32)
    p = np.stack([X[j, i], Y[j, i], z[j, i]], -1)
    flag = op[j, i]
    q = p[tri]
    a, b = q[:, 1] - q[:, 0], q[:, 2] - q[:, 0]
    over = a[:, 0] * b[:, 1] - a[:, 1] * b[:, 0] < 0
    tri[over] = tri[over][:, ::-1]
    p[:, :2] += eased(e, p, flag, tri, side / CELLS)
    gx, gy = np.meshgrid(np.linspace(-1.9, 1.7, 73), np.linspace(-1.6, 2.2, 77))
    r = np.arange(gx.size).reshape(gx.shape)
    quads = np.stack([r[:-1, :-1], r[:-1, 1:], r[1:, 1:], r[1:, :-1]], -1).reshape(-1, 4)
    m = 0.03
    cx, cy = gx.ravel()[quads], gy.ravel()[quads]
    quads = (
        quads[~((cx.min(1) > x0 + m) & (cx.max(1) < x0 + side - m) & (cy.min(1) > y0 + m) & (cy.max(1) < y0 + side - m))]
        + len(p)
    )
    m = 0.001
    low = np.where((gx > x0 - m) & (gx < x0 + side + m) & (gy > y0 - m) & (gy < y0 + side + m), -0.030, 0.0)
    p = np.concatenate([p, np.stack([gx, gy, low], -1).reshape(-1, 3)]).astype(np.float32)
    return (
        p,
        np.concatenate([flag, np.zeros(gx.size, bool)]),
        np.concatenate([tri, quads[:, [0, 1, 2]], quads[:, [0, 2, 3]]]).astype(np.int32)
    )


def eased(e, p, open_, tri, cell):
    """how far to move the points at the rim of a crack, so that the rim runs smoothly instead of along the grid"""
    m = nd.gaussian_filter(e.f["op"].astype(np.float32), 1.6) - 0.5
    gy, gx = np.gradient(m, e.st)
    m, gx, gy = (e.plan(a, p[:, 0], p[:, 1]) for a in (m, gx, gy))
    steep = np.maximum(np.hypot(gx, gy), 1e-6)
    in_, across = m / steep, np.stack([gx, gy], -1) / steep[:, None]  # metres into the crack, and the way in
    rim = tri[open_[tri].any(1) & ~open_[tri].all(1)]
    beside = np.zeros(len(p), bool)
    beside[rim] = True
    # the rock's last points go onto the line itself, the wall's first ones stay a little inside it
    far = np.where(open_, np.maximum(0.45 * cell - in_, 0), -in_)
    far = np.where(beside & (np.abs(far) < 1.6 * cell), far, 0)
    return across * far[:, None]


def surface(e):
    """the liquid's own flat sheet, reaching a little under its banks, and where each of its points lies along the stream
    and across."""
    m = nd.binary_dilation(e.f["v"], iterations=3)
    which = e.q["which"][
        tuple(nd.distance_transform_edt(~np.isfinite(e.q["a"]), return_distances=False, return_indices=True))
    ]
    ii, jj = np.nonzero(m)
    number = -np.ones(m.shape, np.int64)
    number[ii, jj] = np.arange(len(ii))
    same = (which[:-1, :-1] == which[1:, 1:]) & (which[1:, :-1] == which[:-1, 1:]) & (which[1:, 1:] == which[:-1, 1:])
    a, b = np.nonzero(m[:-1, :-1] & m[1:, :-1] & m[:-1, 1:] & m[1:, 1:] & same)
    quads = np.stack([number[a, b], number[a, b + 1], number[a + 1, b + 1], number[a + 1, b]], -1)
    tri = np.concatenate([quads[:, [0, 1, 2]], quads[:, [0, 2, 3]]]).astype(np.int32)
    x, y = e.f["x"][jj], e.f["y"][ii]
    return (
        np.stack([x, y, 0 * x - e.deep], -1),
        tri,
        np.stack([e.column[ii, jj] / e.columns, (np.clip(e.row[ii, jj], 0, ROWS - 1) + 0.5) / ROWS], -1).astype(np.float32)
    )


# ---- its pictures
def paint(e):
    """the rock, and the glow that is laid over it as light"""
    bare, glow = (
        lin(np.asarray(Image.open(FOLDER + n), np.float32) / 255).astype(np.float32) for n in ("bare.png", "glow.png")
    )
    H, W = bare.shape[:2]
    px, py = np.meshgrid((np.arange(W, dtype=np.float32) + 0.5) / K, (np.arange(H, dtype=np.float32) + 0.5) / K)
    s = e.shade(*ground(px - LEFT, py - TOP, e.f["zp"]))[..., None]
    # the liquid as it usually looks, laid in its place: only for the haze over it
    lx, ly = ground(px - LEFT, py - TOP, -e.deep + 0 * px)
    core = e.f["core"] & (e.at("v", lx, ly, 0) > 0)
    lx, ly = lx[core], ly[core]
    hot = np.zeros((H, W, 3), np.float32)
    hot[core] = usual_at(e.liquid, e.plan(e.column, lx, ly), e.plan(e.row, lx, ly))
    usual = hot[core].mean(0)
    ends = lit(py)[..., None].astype(np.float32)
    hot *= ends
    glow *= (
        ends * grown(ss(0, 26, nd.distance_transform_edt(np.pad(e.beside(), 1))[1:-1, 1:-1]))[..., None].astype(np.float32)
    )
    q, u = 4, 1158 * K / 1920
    small = (hot + 0.35 * glow).reshape(H // q, q, W // q, q, 3).mean((1, 3))
    haze = sum(
        w * np.stack([nd.gaussian_filter(small[..., i], r * u / q) for i in range(3)], -1)
        for r, w in ((5, 0.5), (18, 0.3), (60, 0.2))
    )
    haze = np.stack([nd.zoom(haze[..., i], q, order=1) for i in range(3)], -1) * BLOOM
    shown = bytes_of((glow * (0.35 + 0.65 * s) + haze) * dusk(px, py)[..., None] / SCALE)
    inside = shown.max(-1) > 2
    seen = np.zeros_like(inside)
    for a, b, c, d in CROPS:
        seen[b * K:d * K, a * K:c * K] = True
    print("glow covers", inside.mean().round(3), "of the canvas; the brightest left out", shown[~seen].max(), "of 255")
    return (
        more_rock(e, bare),
        [shown[b * K:d * K, a * K:c * K] for a, b, c, d in CROPS],
        nd.binary_dilation(inside, iterations=6),
        haze[::2, ::2].astype(np.float32),
        usual
    )


def grown(a):
    return np.repeat(np.repeat(a, K, 0), K, 1)


def more_rock(e, bare):
    """the bare rock carried on past the picture on every side, with the deck's shade and the dusk over it"""
    fine = np.zeros((TALL * K, WIDE * K, 3), np.float32)
    fine[OY * K:(OY + CH) * K, OX * K:(OX + CW) * K] = enc(np.clip(bare, 0, 1))
    known, hold = np.zeros((TALL, WIDE), bool), np.zeros((TALL, WIDE), bool)
    on = np.s_[OY:OY + CH, OX:OX + CW]
    known[on] = e.beside()
    hold[on] = nd.distance_transform_edt(known[on]) > 12
    glow = np.asarray(Image.open(FOLDER + "glow.png").resize((CW, CH), Image.BOX)).max(-1)
    # to the right the canvas goes on with one large piece of the picture; it is good but where lava ran in it
    more = np.zeros((CH, CW), bool)
    more[TOP + e.rows[0]:TOP + e.rows[1], LEFT + PW - 28:CW - 2] = True
    known[on] |= more & (nd.distance_transform_edt(~(more & (glow > 24))) > 26)
    fine *= grown(known)[..., None]
    own = np.s_[TOP:TOP + PH, LEFT:LEFT + PW]
    near = nd.distance_transform_edt(~e.f["core"][::K, ::K]) < 40
    # rock may be copied from anywhere that has neither lava nor its glow, nor the one stone that would be known again
    free = nd.distance_transform_edt(nd.binary_opening(glow[own] <= 40) & ~near[own]) > 3
    free[30:210, 430:700] = False
    free[:, PW - 28:] = False
    fine = spread(fine, known, hold, (MORE["top"], MORE["left"], PH, PW), free, K)
    px, py = np.meshgrid(
        (np.arange(WIDE * K, dtype=np.float32) + 0.5) / K - OX, (np.arange(TALL * K, dtype=np.float32) + 0.5) / K - OY
    )
    z = np.zeros((TALL * K, WIDE * K), np.float32)
    z[OY * K:(OY + CH) * K, OX * K:(OX + CW) * K] = e.f["zp"]
    much = e.rock(*ground(px - LEFT, py - TOP, z)) * dusk(px, py)
    return bytes_of(lin(fine) * much[..., None].astype(np.float32))


def banks(e):
    """the sides of the cracks that the picture never saw: a small picture of their own, in tiles seen from above, and a
    mesh that carries it a hair over the ground's"""
    T, S, st = 32, 65, e.st
    want = e.f["unseen"] > 0.02
    ny, nx = want.shape
    cell = want[:-1, :-1] & want[1:, :-1] & want[:-1, 1:] & want[1:, 1:]
    tiles = [(a, c) for a in range(0, ny - T, T) for c in range(0, nx - T, T) if cell[a:a + T, c:c + T].any()]
    per = int(math.ceil(math.sqrt(len(tiles))))
    size = per * S
    sheet = np.zeros((size, size, 3), np.float32)
    P, U, I, count = [], [], [], 0
    bare, glow = (
        lin(np.asarray(Image.open(FOLDER + n), np.float32) / 255).astype(np.float32) for n in ("bare.png", "glow.png")
    )
    n1, n2 = tile(41, 0.0009, 0.0045, 512, 0.128), tile(42, 0.004, 0.016, 256, 0.128)
    # they glow the way the sides that were seen do: bright at the liquid, dark red up to the rim
    stops = np.array([0.0, 0.22, 0.52, 0.82, 1.0])
    colours = np.array(
        [(0.004, 0.0002, 0.0001), (0.030, 0.0012, 0.0002), (0.125, 0.0050, 0.0010), (0.42, 0.030, 0.0035), (0.90, 0.13, 0.012)]
    )
    for t, (a, c) in enumerate(tiles):
        X, Y = np.meshgrid(e.x0 + (c + np.arange(S) / 2) * st, e.y0 + (a + np.arange(S) / 2) * st)
        z, part, unseen = (e.at(k, X, Y) for k in ("wall", "part", "unseen"))
        qx, qy = proj(X, Y, z)
        look = lambda im: np.stack(
            [nd.map_coordinates(im[..., i], [qy * FINE - 0.5, qx * FINE - 0.5], order=1, mode="mirror") for i in range(3)],
            -1
        )
        up = part + 0.13 * (0.55 * pick(n1, X, Y, 0.128) + 0.35 * pick(n2, X, Y, 0.128)) * ss(0.05, 0.4, part)
        own = np.stack([np.interp(up, stops, colours[:, i]) for i in range(3)], -1)
        w = np.clip(1.6 * unseen, 0, 1)[..., None]
        r, k = divmod(t, per)
        sheet[r * S:(r + 1) * S, k * S:(k + 1) * S] = (
            (
                look(bare) * (1 - (0.55 + 0.35 * part[..., None]) * w) * e.rock(X, Y)[..., None]
                + (look(glow) * (1 - w) + own * w) * (0.35 + 0.65 * e.shade(X, Y)[..., None]) * lit(qy)[..., None]
            )
            * dusk(qx, qy)[..., None]
        )
        ii, jj = np.nonzero(cell[a:a + T, c:c + T])
        used = np.zeros((T + 1, T + 1), bool)
        for di in (0, 1):
            for dj in (0, 1):
                used[ii + di, jj + dj] = True
        number = -np.ones((T + 1, T + 1), np.int64)
        vi, vj = np.nonzero(used)
        number[vi, vj] = np.arange(len(vi)) + count
        count += len(vi)
        P.append(np.stack([e.x0 + (c + vj) * st, e.y0 + (a + vi) * st, e.f["wall"][a + vi, c + vj] + 0.0012], -1))
        U.append(np.stack([(k * S + 2 * vj + 0.5) / size, (r * S + 2 * vi + 0.5) / size], -1))
        I += [
            np.stack([number[ii, jj], number[ii, jj + 1], number[ii + 1, jj + 1]], -1),
            np.stack([number[ii, jj], number[ii + 1, jj + 1], number[ii + 1, jj]], -1)
        ]
    return np.concatenate(P).astype(np.float32), np.concatenate(U), np.concatenate(I).astype(np.int32), bytes_of(sheet)


# ---- what the app needs to draw the liquid and its light
def rim_of(e, haze):
    """for every fourth column, from bank to bank: the liquid's heat, the dusk far from the deck, the haze over it, and how
    far it is to the bank, the whole of BANK being 1"""
    ii, jj = np.nonzero(e.f["v"] & np.isfinite(e.q["a"]))
    column, row = e.column[ii, jj], np.clip(e.row[ii, jj], 0, ROWS - 1)
    px, py = proj(e.x0 + jj * e.st, e.y0 + ii * e.st, -e.deep + 0 * ii)
    hot = lit(py)
    heat = (
        nd.map_coordinates(e.liquid["heat"], [row, np.clip(column - 0.5, 0, e.columns - 1)], order=1, mode="nearest")
        - 0.45 * (1 - hot)
    )
    far = dusk(px, py) * hot
    over = (
        np.stack([nd.map_coordinates(haze[..., i], [py - 0.5, px - 0.5], order=1, mode="nearest") for i in range(3)], -1)
        @ BRIGHT
        * far
    )
    v = e.f["v"]
    bank = nd.gaussian_filter((nd.distance_transform_edt(v) - nd.distance_transform_edt(~v)).astype(np.float32), 1.3)
    bank = np.clip(bank[ii, jj] * e.st / BANK, 0, 1)
    n = e.columns // 4
    spot = np.round(row).astype(int), np.minimum((column / 4).astype(int), n - 1)
    count = np.zeros((ROWS, n))
    np.add.at(count, spot, 1)
    out = []
    near = tuple(nd.distance_transform_edt(count == 0, sampling=(1, 1.5), return_distances=False, return_indices=True))
    for value in (heat, far, over, bank):
        a = np.zeros((ROWS, n))
        np.add.at(a, spot, value)
        out.append(nd.gaussian_filter(a[near] / count[near], (0.4, 0.5)))
    return np.stack(out, -1), column, row, e.x0 + jj * e.st, e.y0 + ii * e.st


def warmth(e, crop):
    """for a map over one of the glow's pictures: the stretch of liquid nearest to each spot, how much that one alone
    counts, and where on the ground the spot is"""
    a, b, c, d = crop
    g = 4
    px, py = np.meshgrid(np.arange(a, c, g) + g / 2, np.arange(b, d, g) + g / 2)
    x, y = ground(px - LEFT, py - TOP, nd.map_coordinates(e.f["zp"], [py * 2 - 0.5, px * 2 - 0.5], order=1, mode="nearest"))
    v = e.f["v"]
    i, j = (
        np.clip(np.round((y - e.y0) / e.st).astype(int), 0, v.shape[0] - 1),
        np.clip(np.round((x - e.x0) / e.st).astype(int), 0, v.shape[1] - 1)
    )
    alone = ss(0, 0.05, nd.gaussian_filter(v.astype(np.float32), 0.009 / e.st)[i, j])
    return np.stack([np.clip(e.column[i, j] / BIN, 0, e.columns // BIN - 1), alone, x, -y], -1).astype(np.float32)


def main():
    t0 = time.time()
    e = Place()
    f = PlaceFile()
    RISE = 1 / 400000
    rock, glows, glowing, haze, usual = paint(e)
    p, open_, tri = mesh(e)
    keep, tri = f.shape("ground", p, tri, RISE)
    p, open_ = p[keep], open_[keep]
    f.put("ground.open", open_.astype(np.uint8))
    # which triangles take the glow of either picture, seen from view 2 or from straight above
    hit = np.zeros(len(tri), np.uint8)
    for z in (p[:, 2], np.where(open_, p[:, 2], 0)):
        x, y = proj(p[:, 0], p[:, 1], z)
        on = nd.map_coordinates(glowing.astype(np.float32), [y * K - 0.5, x * K - 0.5], order=0, mode="constant") > 0
        for i, (a, b, c, d) in enumerate(CROPS):
            hit |= (on[tri].any(1) & ((x > a) & (x < c) & (y > b) & (y < d))[tri].all(1)).astype(np.uint8) << i
    f.put("ground.glow", hit)
    p, uv, tri, sheet = banks(e)
    keep, _ = f.shape("bank", p, tri, RISE)
    f.put("bank.places", np.round(uv[keep] * 65535).astype(np.uint16), True)
    p, tri, uv = surface(e)
    keep, _ = f.shape("lava", p, tri, RISE)
    f.put("lava.places", uv[keep], True)
    rim, column, row, x, y = rim_of(e, haze)
    f.put("lanes", e.liquid["lanes"], True)
    f.put(
        "rim", np.clip(np.round(rim * (1, 1, 8, 1) * 255), 0, 255).astype(np.uint8)
    )
    f.put("noise", e.liquid["noise"])
    bins = e.columns // BIN
    stretch = np.minimum((column / BIN).astype(int), bins - 1)
    close = np.bincount(stretch, np.exp(-(((x + 0.28) / 0.16) ** 2 + ((y + 0.10) / 0.22) ** 2)), bins)
    f.put("beside", (close / close.sum()).astype(np.float32))
    f.put("share", np.bincount(stretch, minlength=bins).astype(np.float32))
    maps = [warmth(e, crop) for crop in CROPS]
    for i, m in enumerate(maps):
        f.put(f"heat{i}", m, True)
    f.put("sky", e.sky.astype(np.float16))
    f.picture("rock", rock, quality=93, subsampling=0)
    f.picture("glow0", glows[0], quality=94, subsampling=0)
    f.picture("glow1", glows[1], quality=94, subsampling=0)
    f.picture("bank", sheet, quality=93, subsampling=0)
    listed = lambda a: [float(v) for v in a]
    camera = dict(
        at=listed(lens.EYE), ahead=listed(lens.AHEAD), right=listed(lens.ASIDE), up=listed(lens.UPWARD),
        wide=1 / (2 * lens.TAN * 16 / 9) / lens.ZOOM, tall=1 / (2 * lens.TAN) / lens.ZOOM, shift=[0.5 + lens.SHIFT, 0.5],
        picture=[PW, PH], margin=[MORE["left"], MORE["top"]], canvas=[WIDE, TALL]
    )
    f.write(
        sys.argv[2],
        b"LAV1",
        rise=RISE,
        ground=e.ground,
        lens=camera,
        crops=[[a + OX, b + OY, c + OX, d + OY] for a, b, c, d in CROPS],
        heat=[[m.shape[1], m.shape[0]] for m in maps],
        scale=SCALE,
        columns=e.columns,
        side=e.side,
        rows=ROWS,
        bin=BIN,
        rim=[rim.shape[1], rim.shape[0]],
        hue=listed(usual / (usual @ BRIGHT)),
        usual=float((usual_at(e.liquid, column, row) @ BRIGHT).mean())
    )
    print(f"lava: packed, {time.time() - t0:.0f} s")


main()
