"""Shallow Creek as the app reads it, made from what creek.py left in a folder. Needs numpy, scipy and Pillow.

    python3 Models/places/creek_pack.py <folder> <RecordPlayer/Resources/creek.bin>

The stone is one picture seen from straight above, sunlit, laid over a mesh of the slab. What the app moves comes beside it:
the leaves above in four groups that each sway on their own, how much light a place loses when a leaf takes its sun, and a
strip that follows the shore, on which the water flows."""
import math
import sys
import time

import numpy as np
import scipy.ndimage as nd
import scipy.sparse as sp
from PIL import Image, ImageDraw

import creek_stone
from packing import PlaceFile, enc, lin, rtin, ss

FOLDER = sys.argv[1] + "/"
scene = np.load(FOLDER + "shape.npz")
LEVEL, G = float(scene["level"]), float(scene["slab"])

# ---- where the ground's picture has its texels: place, and millimetres a texel there
ACROSS = [
    (-1.9, 8.0), (-1.20, 4.5), (-0.92, 1.3), (-0.72, 0.55), (-0.58, 0.38), (0.40, 0.38), (0.52, 0.60), (0.70, 1.3), (0.95, 4.5),
    (1.7, 8.0),
]
ALONG = [
    (-1.6, 8.0), (-0.78, 4.5), (-0.56, 1.2), (-0.44, 0.45), (-0.38, 0.38), (0.20, 0.38), (0.66, 0.52), (0.84, 1.0), (1.05, 3.5),
    (2.2, 8.0),
]
FINE, ROUGH = (-0.92, 0.64, -0.56, 0.84), (-1.9, 1.7, -1.6, 2.2)  # the stretch worked out in full, and all of the slab


def places(knots, coarse=1):
    """edges of the texels along one side: their size changes evenly between the knots (place, millimetres a texel)"""
    p, d = np.array(knots).T
    x = np.linspace(p[0], p[-1], 200001)
    n = np.concatenate([[0], np.cumsum(np.diff(x) * 1000 / np.interp((x[1:] + x[:-1]) / 2, p, d))])
    count = int(round(n[-1] / 8)) * 8
    return np.interp(np.linspace(0, n[-1], count // coarse + 1), n, x)


def middles(edges):
    return (edges[1:] + edges[:-1]) / 2


def filter_(edges, x0, x1, n):
    """a matrix that averages n even samples between x0 and x1 over the texels between the edges"""
    d = (x1 - x0) / n
    c = middles(edges)
    w = np.maximum(np.diff(edges), d)
    lo = np.floor((c - w - x0) / d - 0.5).astype(int)
    r = int(np.ceil((2 * w / d).max())) + 2
    i = lo[:, None] + np.arange(r)
    at = x0 + (i + 0.5) * d
    k = np.maximum(0, 1 - np.abs(at - c[:, None]) / w[:, None])
    k /= np.maximum(k.sum(1, keepdims=True), 1e-9)
    i = np.clip(i, 0, n - 1)
    return sp.csr_matrix((k.ravel().astype(np.float32), (np.repeat(np.arange(len(c)), r), i.ravel())), shape=(len(c), n))


def resample(a, box, ex, ey):
    """a (rows from the far side down) onto texels between the edges ex, ey (ey rising); rows of the result also from the
    far side down"""
    h, w = a.shape[:2]
    X = filter_(ex, box[0], box[1], w)
    Y = filter_(ey, box[2], box[3], h)
    up = a[::-1].reshape(h, -1)
    b = (Y @ up).reshape(len(ey) - 1, w, -1)
    return np.stack([(X @ b[..., k].T).T for k in range(b.shape[2])], -1)[::-1]


def inside(box, ex, ey, edge):
    """1 well inside the box, 0 at its rim"""
    f = lambda v, a, b: ss(0, edge, np.minimum(v - a, b - v))
    return (f(middles(ey), box[2], box[3])[:, None] * f(middles(ex), box[0], box[1]))[::-1][..., None]


def ground():
    """the sunlit stone, sharp near the deck and coarser away from it, how much of its light every place gets from the sun,
    and what is left of that light where leaves take all of the sun"""
    st = creek_stone.Stone(FOLDER)
    near, far = creek_stone.lit(st, FINE, creek_stone.FINE), creek_stone.lit(st, ROUGH, 0.002)
    # up close the grain throws shadows of its own: far off the stone is as much darker
    x0, x1, y0, y1 = (int(round(v / 0.002)) for v in (FINE[0] - ROUGH[0], FINE[1] - ROUGH[0], FINE[2] - ROUGH[2], FINE[3] - ROUGH[2]))
    far = [b * (a.mean((0, 1)) / b[y0:y1, x0:x1].mean((0, 1))) for a, b in zip(near, far)]

    def over(ex, ey, which):
        a, b = (resample(q[which][::-1], box, ex, ey) for q, box in ((near, FINE), (far, ROUGH)))
        return lin(np.clip(st.colours(b + (a - b) * inside(FINE, ex, ey, 0.03)), 0, 1))

    stone = np.clip(np.round(enc(over(places(ACROSS), places(ALONG), 0)) * 255), 0, 255).astype(np.uint8)
    mx, my = places(ACROSS, 4), places(ALONG, 4)
    left = np.clip(over(mx, my, 1) / np.maximum(over(mx, my, 0), 1e-3), 0, 1)
    dry = height(*np.meshgrid(middles(mx), middles(my)[::-1])) > LEVEL + 0.012
    tint = np.median(left[dry & (left.mean(-1) < np.percentile(left[dry].mean(-1), 60))], 0)
    lit = np.clip((1 - (left / tint * tint.mean()).mean(-1)) / (1 - tint.mean()), 0, 1) * inside(FINE, mx, my, 0.02)[..., 0]
    print("ground", stone.shape, "mask", lit.shape, "in the shade", tint.round(3))
    return stone, np.round(lit * 255).astype(np.uint8), middles(mx), middles(my)[::-1], tint


# ---- the leaves above
LEAFBOX = (-1.15, 0.95, -0.75, 1.30)
LEAFSTEP = 0.005


def leaves():
    """what the sun throws of the leaves above onto the ground: four groups that sway on their own, as the light each lets
    through"""
    q = np.load(FOLDER + "canopy.npz")
    v, sun, through = q["v"].astype(float), q["sun"], float(q["through"].mean())
    far = (v[..., 2].mean(1) - G) / sun[2]
    p = v[..., :2] - sun[:2] * ((v[..., 2] - G) / sun[2])[..., None]
    c = v.mean(1)
    twig = np.concatenate([[0], np.cumsum(np.linalg.norm(np.diff(c, axis=0), axis=1) > 0.12)])
    layer = far > 3.3
    group = (np.random.RandomState(4).rand(twig.max() + 1) > 0.5)[twig] + 2 * layer
    fine = LEAFSTEP / 2
    x0, x1, y0, y1 = LEAFBOX
    pad = 0.10
    w, h = int(round((x1 - x0 + 2 * pad) / fine)), int(round((y1 - y0 + 2 * pad) / fine))
    out = []
    for g in range(4):
        n = np.zeros((h, w), np.float32)
        for poly in p[group == g]:
            u = (poly - (x0 - pad, y0 - pad)) / fine
            lo = np.floor(u.min(0)).astype(int)
            hi = np.ceil(u.max(0)).astype(int) + 1
            if (hi < 1).any() or lo[0] >= w or lo[1] >= h:
                continue
            im = Image.new("L", tuple(hi - lo))
            ImageDraw.Draw(im).polygon([tuple(k) for k in (u - lo)], fill=1)
            m = np.asarray(im)
            a = np.maximum(lo, 0)
            b = np.minimum(hi, (w, h))
            n[a[1]:b[1], a[0]:b[0]] += m[a[1] - lo[1]:b[1] - lo[1], a[0] - lo[0]:b[0] - lo[0]]
        t = through ** n
        r = far[group == g].mean() * math.tan(math.radians(float(q["angle"]) / 2)) / fine
        k = int(r) + 1
        Y, X = np.mgrid[-k:k + 1, -k:k + 1]
        disc = np.clip(r + 0.5 - np.hypot(X, Y), 0, 1)
        t = nd.convolve(t, disc / disc.sum(), mode="nearest")
        e = int(round(pad / fine))
        t = t[e:-e, e:-e]
        out.append((t[::2, ::2] + t[1::2, ::2] + t[::2, 1::2] + t[1::2, 1::2]) / 4)
    t = np.stack(out, -1)
    print("light through the leaves", t.shape, t.prod(-1).mean().round(3))
    return t


# ---- the stream
# millimetres a texel covers along the stream, by where along x that is, and out from the shore: finest where the views look
DOWN = [(-1.06, 2.2), (-0.84, 1.5), (-0.72, 0.68), (0.30, 0.68), (0.46, 1.4), (0.80, 2.2)]
OUT = [(-0.075, 1.8), (-0.022, 0.75), (0.0, 0.66), (0.26, 0.68), (0.36, 1.3), (0.475, 2.2)]
SMOOTH, COARSE = 0.085, 8
DEEP = 2e-5  # metres the depth is counted in


def height(px, py):
    """how high the slab lies at these places"""
    x, y = scene["x"], scene["y"]
    return nd.map_coordinates(
        scene["z"], [np.interp(py, y, np.arange(len(y))), np.interp(px, x, np.arange(len(x)))], order=1, mode="nearest"
    )


def guide():
    """a calm line along the shore: the current runs beside it. Its places and the side the water is on, at every COARSE-th
    edge of the columns, and how far down the stream those are"""
    p = np.concatenate([[(-1.9, 0.60)], scene["shore"], [(1.9, -0.75)]])
    l = np.concatenate([[0], np.cumsum(np.hypot(*np.diff(p, axis=0).T))])
    s = np.arange(0, l[-1], 0.001)
    c = np.stack([np.interp(s, l, p[:, i]) for i in (0, 1)], -1)
    c = nd.gaussian_filter1d(c, SMOOTH / 0.001, axis=0, mode="nearest")
    l = np.concatenate([[0], np.cumsum(np.hypot(*np.diff(c, axis=0).T))])
    zero = np.interp(0.0, c[:, 0], l)
    edges = places([(np.interp(x, c[:, 0], l), d) for x, d in DOWN])
    at = edges[::COARSE]
    C = np.stack([np.interp(at, l, c[:, i]) for i in (0, 1)], -1)
    t = np.gradient(C, at, axis=0)
    t /= np.hypot(*t.T)[:, None]
    return C, np.stack([t[:, 1], -t[:, 0]], -1), edges - zero


def water(stone):
    """the strip the water flows on: the stone under it and how deep it lies. Rows run from the shore out into the water"""
    C, N, down = guide()
    out = places(OUT)
    u = (np.arange(len(down) - 1) + 0.5) / COARSE
    d = middles(out)
    f = lambda a: np.stack([np.interp(u, np.arange(len(a)), a[:, i]) for i in (0, 1)], -1)
    p = f(C)[None] + f(N)[None] * d[:, None, None]
    depth = LEVEL - height(p[..., 0], p[..., 1])
    img = lin(stone.astype(np.float32) / 255)
    cx, cy = middles(places(ACROSS)), middles(places(ALONG))
    i = np.interp(p[..., 0], cx, np.arange(len(cx)))
    j = len(cy) - 1 - np.interp(p[..., 1], cy, np.arange(len(cy)))
    bed = np.stack([nd.map_coordinates(img[..., k], [j, i], order=1, mode="nearest") for k in range(3)], -1)
    print("stream", bed.shape, "deepest", depth.max().round(3))
    return (enc(np.clip(bed, 0, 1)) * 255 + 0.5).astype(np.uint8), depth[::2, ::2], np.concatenate([C, N], 1), down, out


# ---- the slab as a mesh

def slab():
    n = 2048
    x0, y0, d = -2.0, -1.6, 3.8 / n
    x, y = x0 + np.arange(n + 1) * d, y0 + np.arange(n + 1) * d
    X, Y = np.meshgrid(x, y)
    z = height(X, Y).astype(np.float32)
    z = np.where(z < LEVEL - 0.001, np.minimum(z, LEVEL - 0.0015), z)
    # the ledge at the back is so steep that the picture, taken from straight above, has next to no texels on it: spread it
    # out
    b = nd.gaussian_filter(z, 0.003 / d)
    gy, gx = np.gradient(b, d)
    steep = (np.hypot(gx, gy) > 0.55) & (Y > 0.29) & (z > LEVEL + 0.012)
    steep = nd.binary_opening(steep, iterations=2)
    w = nd.gaussian_filter(nd.distance_transform_edt(~steep) * d < 0.050, 0.014 / d, output=np.float32)
    z = (z * (1 - w) + nd.gaussian_filter(z, 0.036 / d) * w).astype(np.float32)
    # fine where the views look, coarse elsewhere and under the deck
    out = np.maximum.reduce([-1.02 - X, X - 0.72, -0.60 - Y, Y - 0.95, 0 * X])
    tol = 0.0008 + 0.0035 * ss(0, 0.45, out)
    under = np.minimum(0.20 - np.abs(X), 0.15 - np.abs(Y))
    tol = np.where(under > 0.01, 0.003, tol)
    wet = LEVEL - z
    tol = np.where(wet > 0.010, np.maximum(tol, 0.0035), tol)
    i, j, tri = rtin(z, tol.astype(np.float32), 16)
    p = np.stack([x[i], y[j], z[j, i]], -1)
    up = np.cross(p[tri[:, 1]] - p[tri[:, 0]], p[tri[:, 2]] - p[tri[:, 0]])[:, 2] < 0
    tri[up] = tri[up][:, ::-1]
    print("slab", len(p), "points", len(tri), "triangles")
    return p, tri


# ---- plants, with their light painted on

def plants():
    q = np.load(FOLDER + "plants.npz")
    p, quads = q["Grass_co"], q["Grass_quads"]
    tone = np.asarray(Image.open(FOLDER + "tone-Grass.png").convert("RGB"), np.uint8).reshape(-1, 3)[:len(p)]
    blades, side = len(p) // 24, 5  # a blade is two strips of twelve points; so many blades lie side by side in the picture
    sheet = np.zeros((-(-blades // side) * 2, 12 * side, 3), np.uint8)
    uv = []
    for b in range(blades):
        r, c = divmod(b, side)
        for e in (0, 1):
            sheet[r * 2 + e, c * 12:c * 12 + 12] = tone[b * 24 + e * 12:b * 24 + e * 12 + 12]
            uv += [(c * 12 + k, r * 2 + e) for k in range(12)]
    tri = np.concatenate([quads[:, [0, 1, 2]], quads[:, [0, 2, 3]]])
    print("plants", len(p), "points", len(tri), "triangles")
    return p, np.array(uv, np.uint8), tri, sheet


def under_trees(sky):
    """the light all round as it is under the tree: the open sky the probe saw, but for where leaves stand before it, and
    more trees low down. The leaves are where the water mirrors them (`above` in the kernels). The stone below lies in their
    shade as well: 0.59 of its light is left on average"""
    h, w = sky.shape[:2]
    el = np.pi * (0.5 - (np.arange(h) + 0.5) / h)[:, None]
    az = 2 * np.pi * ((np.arange(w) + 0.5) / w - 0.5)[None]
    r = np.stack(np.broadcast_arrays(np.sin(az) * np.cos(el), np.cos(az) * np.cos(el), np.sin(el)), -1)
    q = r[..., :2] / (1 + np.maximum(r[..., 2:], 0)) * 2

    def chance(i, j):
        n = (i.astype(np.int64) * 374761393 + j.astype(np.int64) * 668265263) & 0xFFFFFFFF
        n = ((n ^ (n >> 13)) * 1274126177) & 0xFFFFFFFF
        return ((n ^ (n >> 16)) & 0xFFFFFF) / 16777215.0

    def grain(p):
        i = np.floor(p).astype(int)
        f = p - i
        f = f * f * (3 - 2 * f)
        a, b = i[..., 0], i[..., 1]
        return (
            (chance(a, b) * (1 - f[..., 0]) + chance(a + 1, b) * f[..., 0]) * (1 - f[..., 1])
            + (chance(a, b + 1) * (1 - f[..., 0]) + chance(a + 1, b + 1) * f[..., 0]) * f[..., 1]
        )

    n = 0.50 * grain(q * 5 + 3) + 0.30 * grain(q * 14 + 11) + 0.20 * grain(q * 37 + 23)
    gap = ss(0.46, 0.66, n) * (0.12 + 0.88 * ss(0.10, 0.55, r[..., 2]))
    gap = nd.gaussian_filter(gap, 2.6, mode=("nearest", "wrap"))
    leaves = np.array([0.16, 0.20, 0.10]) * (0.35 + 1.3 * n)[..., None]
    # right of the deck the stone lies in the deck's own shadow
    own = (
        ss(0.35, 0.80, r[..., 0] / np.maximum(np.hypot(r[..., 0], r[..., 1]), 1e-6)) * ss(-0.12, -0.45, r[..., 2])
    )[..., None]
    below = 0.59 * (1 - own) + np.array([0.27, 0.32, 0.40]) * own
    out = np.where(r[..., 2:] > 0, np.minimum(sky, 6.0) * gap[..., None] + leaves * (1 - gap[..., None]), sky * below)
    # what comes up from the sunlit stone would turn the black deck brown: most of its colour is left out
    grey = out @ np.array([0.2126, 0.7152, 0.0722])
    return np.where(r[..., 2:] > 0, out, 0.85 * (out + 0.75 * (grey[..., None] - out)))


def main():
    t0 = time.time()
    f = PlaceFile()
    RISE = 1 / 150000
    lift = np.array([0, 0, G])
    stone, lit, mask_x, mask_y, tint = ground()
    p, tri = slab()
    f.shape("ground", p - lift, tri, RISE)
    p, uv, tri, sheet = plants()
    keep, _ = f.shape("plants", p - lift, tri, RISE)
    f.put("plants.places", uv[keep])
    f.put("mask.x", mask_x.astype(np.float32), True)
    f.put("mask.y", mask_y.astype(np.float32), True)
    t = leaves()
    f.put("leaves", np.round(np.clip(t, 0, 1) * 255).astype(np.uint8), True)
    bed, depth, along, down, out = water(stone)
    f.put("depth", np.diff(np.round(depth / DEEP).astype(np.int32), axis=1, prepend=0).astype(np.int16), True)
    f.put("guide", along.astype(np.float32), True)
    f.put("stream.down", down.astype(np.float32), True)
    f.put("stream.out", out.astype(np.float32), True)
    probe = np.load(FOLDER + "probe.npz")
    f.put("sky", under_trees(probe["middle"]).astype(np.float16))
    f.picture("ground", stone, quality=88, subsampling=2)
    f.picture("bed", bed, quality=92, subsampling=0)
    f.picture("lit", lit, quality=88)
    f.picture("plants", sheet, "PNG", optimize=True)
    f.write(
        sys.argv[2],
        b"CRK1",
        rise=RISE,
        ground=G,
        level=LEVEL,
        tint=tint.tolist(),
        mask=[len(mask_x), len(mask_y)],
        sheet=[sheet.shape[1], sheet.shape[0]],
        leaves=dict(box=list(LEAFBOX), size=[t.shape[1], t.shape[0]]),
        stream=dict(
            columns=len(down) - 1, rows=len(out) - 1, coarse=COARSE, depth=[depth.shape[1], depth.shape[0]], deep=DEEP
        ),
        sun=[float(v) for v in probe["sun"]]
    )
    print(f"creek: packed, {time.time() - t0:.0f} s")


if __name__ == "__main__":
    main()
