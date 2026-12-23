"""Shallow Creek: the deck on a slab of granite that slopes into running water. Blender 5.2, Cycles. Metres, x right, y away,
z up; zero is the middle of the plinth's top. scripts/build-creek.sh runs it, then creek_pack.py:

    Blender --background --factory-startup --python Models/places/creek.py -- <folder> [--samples 96]

It builds the slab, the tree's leaves above it and the plants, and writes into the folder what the light does there. The
stone's own grain comes after it, in creek_stone.py:

    shape.npz                    the slab's heights and its cracks
    canopy.npz                   the leaves above, which the app lets sway
    light.npz                    what falls on every place of the slab from the sun, with no leaves in its way, and from the
                                 sky, seen from straight above; the deck is not in the picture, its shadow is
    look.npy                     the table that turns light into the picture's colours
    plants.npz, tone-*.png       the grass, with the light on every point of it
    probe.npz                    what the deck sees all round it

The water is not here: the app draws it."""
import argparse
import math
import os
import sys
import time

import bpy
import numpy as np
from mathutils import Vector

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import stage
from stage import PLINTH, Graph

LEVEL, SLAB = -0.1090, -0.0900  # the water, and the stone under the deck's feet
LOOK, EXPOSURE = "AgX - Medium High Contrast", 0.12
SUN = dict(azimuth=188.0, elevation=30.0, strength=27.5, color=(1.0, 0.755, 0.46), angle=0.6)
SHORE = [  # the waterline: it passes just in front of the deck and swings up along its left side
    (-1.2, 0.36), (-0.70, 0.15), (-0.47, 0.030), (-0.355, -0.065), (-0.275, -0.165), (-0.19, -0.202), (0.0, -0.206),
    (0.18, -0.203), (0.29, -0.215), (0.42, -0.265), (0.60, -0.30), (1.2, -0.50),
]
CRACKS = [  # lines on the slab: points, width, depth
    (
        [(-0.95, 0.52), (-0.55, 0.36), (-0.33, 0.215), (-0.05, 0.245), (0.15, 0.262), (0.40, 0.15), (0.95, 0.02)],
        0.0030, 0.007
    ),
    ([(0.15, 0.262), (0.30, 0.42), (0.62, 0.62), (0.9, 0.95)], 0.0020, 0.005),
    ([(0.262, -0.215), (0.275, -0.08), (0.335, 0.03), (0.40, 0.15), (0.55, 0.40)], 0.0024, 0.006),
    ([(-0.55, 0.36), (-0.42, 0.62), (-0.30, 0.95)], 0.0018, 0.004),
]
LIP = (0.042, 0.170)  # how far from the waterline the slab begins to slope: beside the deck, and away from it
# what depth does to the bed's colour
ABSORB, SCATTER, CLOUDED, GLOW = (24.0, 9.5, 11.0), (0.007, 0.0150, 0.0135), 9.0, 0.10
STONE, CHALK = (0.40, 0.355, 0.300), 0.35  # the slab's mean colour, and that of the slab the light is caught on
LEAF_THROUGH = (0.28, 0.32, 0.18)
LEAF_LAYERS = ((1.9, 900, 0.050), (3.4, 760, 0.075))  # how far up toward the sun, twigs, a leaf's length
# where boughs hang between the sun and the stone: from, to, half as wide, how thick with leaves
BOUGHS = [
    ((-1.25, 0.50), (0.05, 0.62), 0.085, 1.0), ((-0.95, 0.16), (-0.48, 0.34), 0.060, 0.8), ((0.05, 0.62), (0.80, 0.50), 0.10, 0.9),
    ((0.40, 0.30), (0.75, -0.28), 0.085, 0.9), ((-0.80, -0.62), (0.10, -0.52), 0.080, 0.9), ((-0.92, 0.04), (-0.26, -0.40), 0.085, 0.8), ((-0.6, 1.0), (0.9, 0.95), 0.20, 1.0),
    ((-0.60, 0.37), (-0.10, 0.30), 0.052, 0.8), ((0.10, 0.45), (0.46, 0.20), 0.050, 0.8),
]
GRASS = [(0.232, 0.352, 420, 0.018, 0.030), (0.272, 0.392, 90, 0.011, 0.018)]  # x, y, blades, spread, height


# ---- noise and small tools
_rng = np.random.RandomState(1234)
_perm = np.tile(_rng.permutation(256), 3).astype(np.int32)
_grad = _rng.normal(size=(256, 3)).astype(np.float32)
_grad /= np.linalg.norm(_grad, axis=1, keepdims=True)


def gnoise(p):
    i = np.floor(p).astype(np.int32)
    f = (p - i).astype(np.float32)
    i &= 255
    u = f * f * f * (f * (f * 6 - 15) + 10)
    out = np.zeros(len(p), np.float32)
    for dx in (0, 1):
        for dy in (0, 1):
            for dz in (0, 1):
                h = _perm[_perm[_perm[i[:, 0] + dx] + i[:, 1] + dy] + i[:, 2] + dz]
                g = _grad[h]
                w = (u[:, 0] if dx else 1 - u[:, 0]) * (u[:, 1] if dy else 1 - u[:, 1]) * (u[:, 2] if dz else 1 - u[:, 2])
                out += w * (g[:, 0] * (f[:, 0] - dx) + g[:, 1] * (f[:, 1] - dy) + g[:, 2] * (f[:, 2] - dz))
    return out * 1.7


def fbm(p, octaves=4, gain=0.5):
    s, a, t = 0, 1.0, 0
    for k in range(octaves):
        s = s + a * gnoise(p * 2 ** k + 17.3 * k)
        t += a
        a *= gain
    return s / t


def noise_xy(X, Y, scale, seed, octaves=3):
    return fbm(np.stack([X * scale, Y * scale, np.full_like(X, seed * 3.7)], -1).reshape(-1, 3), octaves).reshape(X.shape)


def sstep(a, b, x):
    t = np.clip((x - a) / (b - a), 0, 1)
    return t * t * (3 - 2 * t)


def plinth_sdf(x, y):
    r = 0.004
    qx = np.abs(x) - (PLINTH[0] - r)
    qy = np.abs(y) - (PLINTH[1] - r)
    out = np.hypot(np.maximum(qx, 0), np.maximum(qy, 0))
    return out + np.minimum(np.maximum(qx, qy), 0) - r


# ---- the slab
def shore(X):
    """y of the waterline at each x"""
    q = np.array(SHORE)
    xs = np.linspace(-1.2, 1.2, 961)
    y = np.interp(xs, q[:, 0], q[:, 1])
    k = np.exp(-(np.arange(-60, 61) / 22.0) ** 2)
    k /= k.sum()
    y = np.convolve(np.pad(y, 60, mode="edge"), k, "valid")
    y += (
        0.010 * gnoise(np.stack([xs * 9, xs * 0 + 3.3, xs * 0], -1).astype(np.float32))
        + 0.004 * gnoise(np.stack([xs * 31, xs * 0 + 8.3, xs * 0], -1).astype(np.float32))
    )
    return np.interp(X, xs, y)


_far = {}


def from_shore(X, Y):
    """the distance to the waterline: positive on the stone, negative in the water"""
    if not _far:
        d = 0.004
        gx, gy = np.arange(-2.0, 1.9, d), np.arange(-1.7, 2.3, d)
        cx = np.linspace(-2.4, 2.4, 1921)
        cy = shore(cx)
        cy = np.where(cx < -1.2, cy + 0.42 * (-1.2 - cx), np.where(cx > 1.2, cy - 0.33 * (cx - 1.2), cy))
        best = np.full((len(gy), len(gx)), 1e9, np.float32)
        GX, GY = np.meshgrid(gx.astype(np.float32), gy.astype(np.float32))
        for i in range(0, len(cx), 8):
            for a, b in zip(cx[i:i + 8], cy[i:i + 8]):
                np.minimum(best, (GX - np.float32(a)) ** 2 + (GY - np.float32(b)) ** 2, out=best)
        _far.update(g=np.where(GY > np.interp(GX, cx, cy), 1, -1) * np.sqrt(best), x=gx[0], y=gy[0], d=d)
    u, v = (
        np.clip((X - _far["x"]) / _far["d"], 0, _far["g"].shape[1] - 1.001),
        np.clip((Y - _far["y"]) / _far["d"], 0, _far["g"].shape[0] - 1.001)
    )
    i, j = u.astype(int), v.astype(int)
    a, b = u - i, v - j
    g = _far["g"]
    return (g[j, i] * (1 - a) + g[j, i + 1] * a) * (1 - b) + (g[j + 1, i] * (1 - a) + g[j + 1, i + 1] * a) * b


def crack_field(X, Y):
    """distance to each crack; no crack runs straight"""
    wx = X + 0.020 * noise_xy(X, Y, 7.0, 41, 4) + 0.003 * noise_xy(X, Y, 60.0, 42, 3)
    wy = Y + 0.020 * noise_xy(X, Y, 7.0, 43, 4) + 0.003 * noise_xy(X, Y, 60.0, 44, 3)
    out = []
    for pts, w, d in CRACKS:
        best = np.full(X.shape, 9.0)
        for (ax, ay), (bx, by) in zip(pts[:-1], pts[1:]):
            vx, vy = bx - ax, by - ay
            t = np.clip(((wx - ax) * vx + (wy - ay) * vy) / (vx * vx + vy * vy), 0, 1)
            best = np.minimum(best, np.hypot(wx - ax - t * vx, wy - ay - t * vy))
        out.append((best, w, d))
    return out


def slab_shape(xs, ys):
    """how high the slab lies at every place, and how far that place is from the nearest crack's wall, below 0 inside it"""
    X, Y = np.meshgrid(xs, ys)
    s = from_shore(X, Y) + 0.004 * noise_xy(X, Y, 24.0, 51, 4)
    sdf = plinth_sdf(X, Y)
    away = sstep(0.0, 0.12, sdf)
    top = SLAB + away * (0.062 * noise_xy(X, Y, 3.4, 52, 2) + 0.050 * sstep(0.12, 0.75, Y + 0.25 * np.abs(X)))
    # a sheet of the slab has split off: one long, worn step behind the deck, that dies away here and there
    e = Y - 0.300 - 0.24 * X + 0.09 * noise_xy(X, Y, 2.2, 53, 2) + 0.005 * noise_xy(X, Y, 24.0, 64, 3)
    top += away * 0.028 * sstep(-0.35, 0.30, noise_xy(X, Y, 1.7, 65, 2) + 0.18) * sstep(0.0, 0.026, e)
    # hollows scoured by floods
    for cx, cy, r, d in ((-0.42, 0.20, 0.10, 0.016), (0.45, 0.32, 0.13, 0.018), (0.38, -0.12, 0.09, 0.010)):
        top -= away * d * np.exp(-((X - cx) ** 2 + (Y - cy) ** 2) / r ** 2)
    top = SLAB + np.where(top > SLAB, top - SLAB, -0.006 * (1 - np.exp((top - SLAB) / 0.020)))  # hollows stay shallow, and dry
    L = LIP[0] + (LIP[1] - LIP[0]) * sstep(0.03, 0.22, sdf) * (0.8 + 0.7 * noise_xy(X, Y, 5.0, 54, 2))
    t = np.clip(1 - s / np.maximum(L, 0.012), 0, 1)
    z = np.where(s >= 0, LEVEL + (top - LEVEL) * (1 - t ** 1.7), 0)
    deep = np.maximum(-s, 0)
    ledge = 1 - np.exp(-deep / 0.17 * (1 + 0.5 * noise_xy(X, Y, 5.0, 55, 3)))
    z = np.where(s < 0, LEVEL - 0.070 * ledge, z)
    z += (
        (
            0.0095 * noise_xy(X, Y, 8.0, 56, 2)
            - 0.0070 * np.abs(noise_xy(X, Y, 5.0, 62, 2))
            + 0.0005 * noise_xy(X, Y, 55.0, 57, 2)
        )
        * (0.25 + 0.75 * away)
    )
    z -= np.where(s < 0, 0.009 * np.abs(noise_xy(X, Y, 6.0, 61, 3)) * sstep(0.0, 0.08, -s), 0)
    dry = LEVEL + 0.013 * sstep(0.0, 0.05, s)  # no hollow on the dry side reaches down to the water
    z = np.where(s > 0, 0.5 * (z + dry + np.sqrt((z - dry) ** 2 + 0.003 ** 2 * sstep(0.0, 0.05, s))), z)
    pit = noise_xy(X, Y, 150.0, 58, 2)
    z -= 0.0005 * sstep(0.25, 0.60, pit)
    crack = np.full_like(z, 9.0)
    for d, w, _ in crack_field(X, Y):
        # thin all along, never quite closed, and wider here and there
        half = 0.42 * w * np.clip(0.70 + 1.1 * noise_xy(X, Y, 11.0, 59, 4), 0.42, 1.35)
        half *= np.clip(0.75 + 1.2 * noise_xy(X, Y, 6.0, 63, 3), 0.55, 1)
        z -= 0.0022 * np.exp(-(d / (w * 5)) ** 2)
        crack = np.minimum(crack, d - half)
    z = np.where(sdf < 0.01, np.minimum(z, -0.0700), z)
    for fx in (-0.18, 0.18):
        for fy in (-0.135, 0.135):
            q = np.hypot(X - fx, Y - fy)
            z += (SLAB - 0.0002 - z) * sstep(0.066, 0.044, q)
    return z, crack


def granite():
    """the slab in its mean colours, for what the deck and the plants see of it"""
    g = Graph("Granite")
    bs = g.principled(color=(0.4, 0.4, 0.4), rough=0.85)
    z = g.node("ShaderNodeSeparateXYZ")
    g.link(g.world(), z.inputs[0])
    wet = g.ss(LEVEL + 0.0070, LEVEL + 0.0035, z.outputs["Z"])
    m = g.node("ShaderNodeMix", data_type="RGBA")
    g.link(wet, m.inputs["Factor"])
    m.inputs["A"].default_value, m.inputs["B"].default_value = (*STONE, 1), (*(v * 0.34 for v in STONE), 1)
    g.link(under_water(g, m.outputs["Result"]), bs.inputs["Base Color"])
    return g.mat


def chalk():
    """even and matt, to catch the light with"""
    g = Graph("Chalk")
    d = g.node("ShaderNodeBsdfDiffuse")
    d.inputs["Color"].default_value = (CHALK,) * 3 + (1,)
    g.link(d.outputs[0], g.out.inputs["Surface"])
    return g.mat


def under_water(g, colour):
    """the deeper, the more the bed's colour gives way to the water's own green-brown"""
    z = g.node("ShaderNodeSeparateXYZ")
    g.link(g.world(), z.inputs[0])
    d = g.math("MAXIMUM", g.math("SUBTRACT", LEVEL, z.outputs["Z"]), 0.0)
    parts = []
    for k in ABSORB:
        parts.append(g.math("EXPONENT", g.math("MULTIPLY", d, -k)))
    comb = g.node("ShaderNodeCombineXYZ")
    for i, p in enumerate(parts):
        g.link(p, comb.inputs[i])
    mul = g.node("ShaderNodeVectorMath", operation="MULTIPLY")
    g.link(colour, mul.inputs[0])
    g.link(comb.outputs[0], mul.inputs[1])
    mix = g.node("ShaderNodeMix", data_type="RGBA")
    amount = g.math("SUBTRACT", 1.0, g.math("EXPONENT", g.math("MULTIPLY", d, -CLOUDED)))
    g.link(amount, mix.inputs["Factor"])
    g.link(mul.outputs[0], mix.inputs["A"])
    mix.inputs["B"].default_value = (*SCATTER, 1)
    for nd in g.nt.nodes:
        if nd.type == "BSDF_PRINCIPLED":
            nd.inputs["Emission Color"].default_value = (*SCATTER, 1)
            g.link(g.math("MULTIPLY", amount, GLOW), nd.inputs["Emission Strength"])
    return mix.outputs["Result"]


# ---- the plants
class Ground:
    """how high the slab is"""

    def __init__(self, xs, ys, z):
        self.x0, self.y0, self.d, self.z = xs[0], ys[0], xs[1] - xs[0], z

    def window(self, x, y, r):
        i0, i1 = [int(np.clip((x + s * r - self.x0) / self.d, 0, self.z.shape[1] - 1)) for s in (-1, 1)]
        j0, j1 = [int(np.clip((y + s * r - self.y0) / self.d, 0, self.z.shape[0] - 1)) for s in (-1, 1)]
        return slice(j0, j1 + 1), slice(i0, i1 + 1)


def grow_grass(ground):
    """thin uneven grass out of the cracks of the bank: clumps of different sizes, some blades dead, leaning to the light"""
    rng = np.random.RandomState(12)
    seg = 12
    V, L, S, Q = [], [], [], []
    base = 0
    for cx, cy, blades, spread, tall in GRASS:
        best = None
        for _ in range(260):
            q = np.array([cx, cy]) + rng.normal(0, 0.035, 2)
            free = (
                1.0 - 2.0 * np.hypot(*(q - (cx, cy)))
                if plinth_sdf(q[0], q[1]) > spread + 0.45 * tall * (q[1] > PLINTH[1])
                else -9
            )
            if best is None or free > best[0]:
                best = (free, q)
        cx, cy = best[1]
        grown, tries = 0, 0
        while grown < blades and tries < blades * 45:
            tries += 1
            a = rng.uniform(0, 2 * math.pi)
            rad = spread * rng.rand() ** 0.8
            x, y = cx + rad * math.cos(a) * 1.4, cy + rad * math.sin(a) * 0.8
            jj, ii = int((y - ground.y0) / ground.d), int((x - ground.x0) / ground.d)
            if (
                ground.z[jj - 1:jj + 2, ii - 1:ii + 2].max() > ground.z[jj, ii] + 0.003
                or plinth_sdf(np.array(x), np.array(y)) < 0.004
            ):
                continue  # too steep, or too near the deck
            length = tall * rng.uniform(0.35, 1.0)
            lean = rng.normal(math.radians(205), 0.85) if rng.rand() < 0.7 else a
            tilt, bend = 0.12 + abs(rng.normal(0, 0.28)), rng.uniform(0.3, 1.7)
            width = rng.uniform(0.0008, 0.0019)
            t = np.linspace(0, 1, seg)
            ang = tilt + bend * t ** 1.6
            ds = length / (seg - 1)
            out = np.concatenate([[0], np.cumsum(np.sin(ang[:-1]) * ds)])
            up = np.concatenate([[0], np.cumsum(np.cos(ang[:-1]) * ds)])
            mid = np.stack([x + out * math.cos(lean), y + out * math.sin(lean), ground.z[jj, ii] - 0.004 + up], -1)
            tw = lean + math.pi / 2 + rng.normal(0, 0.6)
            side = np.array([math.cos(tw), math.sin(tw), rng.normal(0, 0.3)])
            if ((np.abs(mid[:, 0]) < PLINTH[0] + 0.002) & (np.abs(mid[:, 1]) < PLINTH[1] + 0.002)).any():
                continue  # it would pass through the deck
            grown += 1
            w = width * np.minimum(1, (1 - t) * 2.6 + 0.04) * (0.7 + 0.3 * np.minimum(1, t * 6))
            V.append(np.concatenate([mid + side * w[:, None], mid - side * w[:, None]]))
            q = np.arange(seg - 1)
            L.append((np.stack([q, q + 1, q + 1 + seg, q + seg], -1) + base).ravel())
            base += 2 * seg
            S.append(np.tile(t, 2))
            Q.append(np.full(2 * seg, 1.0 if rng.rand() < 0.16 else rng.uniform(0, 0.55)))
        print(f"grass at {cx:.2f} {cy:.2f}: {grown} of {blades} blades", flush=True)
    g = Graph("Grass")
    t = g.node("ShaderNodeAttribute", attribute_name="along").outputs["Fac"]
    own = g.node("ShaderNodeAttribute", attribute_name="own").outputs["Fac"]
    ramp = g.node("ShaderNodeValToRGB")
    e = ramp.color_ramp.elements
    e[0].position, e[0].color = 0.0, (0.060, 0.075, 0.018, 1)
    e[1].position, e[1].color = 1.0, (0.36, 0.29, 0.11, 1)
    k = e.new(0.35)
    k.color = (0.095, 0.165, 0.026, 1)
    k = e.new(0.72)
    k.color = (0.185, 0.27, 0.045, 1)
    g.link(g.math("ADD", g.math("MULTIPLY", t, 0.50), g.math("MULTIPLY", own, 0.60)), ramp.inputs[0])
    bs = g.principled(color=(0.2, 0.3, 0.05), rough=0.45)
    g.link(ramp.outputs[0], bs.inputs["Base Color"])
    tr = g.node("ShaderNodeBsdfTranslucent")
    s = g.node("ShaderNodeVectorMath", operation="SCALE")
    g.link(ramp.outputs[0], s.inputs[0])
    s.inputs["Scale"].default_value = 1.6
    g.link(s.outputs[0], tr.inputs[0])
    mix = g.node("ShaderNodeMixShader")
    mix.inputs[0].default_value = 0.45
    g.link(bs.outputs[0], mix.inputs[1])
    g.link(tr.outputs[0], mix.inputs[2])
    g.link(mix.outputs[0], g.out.inputs["Surface"])
    L = np.concatenate(L)
    return stage.mesh_object(
        "Grass", np.concatenate(V), L, np.full(len(L) // 4, 4), g.mat, dict(along=np.concatenate(S), own=np.concatenate(Q))
    )


def canopy(out):
    """the tree above: leaves on twigs along its boughs, so the sun falls between them in clear patches"""
    rng = np.random.RandomState(8)
    s = np.array(to_sun())
    # a leaf's rim, along it and across it
    outline = np.array(
        [(0, 0), (0.18, 0.17), (0.45, 0.25), (0.75, 0.15), (1.0, 0), (0.75, -0.15), (0.45, -0.25), (0.18, -0.17)]
    )
    V = []
    for far, twigs, size in LEAF_LAYERS:
        q = rng.uniform(-1.30, 1.30, (twigs * 14, 2))
        wave = 0.09 * noise_xy(q[:, 0], q[:, 1], 3.1, 31, 3), 0.09 * noise_xy(q[:, 0], q[:, 1], 3.1, 32, 3)
        thick = np.zeros(len(q))
        for a, b, wide, much in BOUGHS:
            a, b = np.array(a), np.array(b)
            k = np.clip(((q - a) @ (b - a)) / ((b - a) @ (b - a)), 0, 1)
            d = np.hypot(*(q + np.stack(wave, -1) - a - k[:, None] * (b - a)).T)
            thick = np.maximum(thick, much * sstep(wide * 1.25, wide * 0.55, d))
        q = q[rng.rand(len(q)) < thick][:twigs]
        for gx, gy in q:
            root = np.array([gx, gy, -0.03]) + s * far + rng.normal(0, 0.05, 3)
            a = rng.normal(0.5, 1.1)
            along_ = np.array([math.cos(a), math.sin(a), rng.normal(-0.15, 0.2)])
            n = rng.randint(4, 8)
            sag = rng.uniform(0.1, 0.5)
            for i in range(n):
                p = root + along_ * (i * size * 0.55) - np.array([0, 0, sag * (i * size * 0.5) ** 2 * 4])
                b = a + (1 if i % 2 else -1) * rng.uniform(0.5, 1.2)
                e = np.array([math.cos(b), math.sin(b), rng.normal(-0.3, 0.35)])
                e /= np.linalg.norm(e)
                nrm = np.array([rng.normal(0, 0.45), rng.normal(0, 0.45), 1.0])
                f = np.cross(nrm, e)
                f /= np.linalg.norm(f)
                k = size * rng.uniform(0.7, 1.25)
                V.append(p + k * (outline[:, :1] * e + outline[:, 1:] * f))
    np.savez(out + "/canopy.npz", v=np.array(V, np.float32), sun=s, through=np.array(LEAF_THROUGH), angle=SUN["angle"])
    print("creek: leaves above", len(V), flush=True)


# ---- the light
def to_sun():
    az, el = math.radians(SUN["azimuth"]), math.radians(SUN["elevation"])
    return Vector((math.cos(el) * math.cos(az), math.cos(el) * math.sin(az), math.sin(el)))


def light():
    """a low warm sun from the left, a hazy sky that darkens upward, and a few thin clouds"""
    toward = to_sun()
    sun = bpy.data.objects.new("Sun", bpy.data.lights.new("Sun", "SUN"))
    sun.data.energy, sun.data.color, sun.data.angle = SUN["strength"], SUN["color"], math.radians(SUN["angle"])
    sun.rotation_euler = (-toward).to_track_quat("-Z", "Y").to_euler()
    bpy.context.collection.objects.link(sun)
    nt = bpy.context.scene.world.node_tree
    new, link = nt.nodes.new, nt.links.new

    def put(v, sock):
        if isinstance(v, tuple):
            sock.default_value = (*v, 1)
        elif isinstance(v, (int, float)):
            sock.default_value = v
        else:
            link(v, sock)

    def math_node(op, a, b=None):
        n = new("ShaderNodeMath")
        n.operation = op
        put(a, n.inputs[0])
        if b is not None:
            put(b, n.inputs[1])
        return n.outputs[0]

    def ss(a, b, v):
        n = new("ShaderNodeMapRange")
        n.interpolation_type = "SMOOTHSTEP"
        n.inputs["From Min"].default_value, n.inputs["From Max"].default_value = a, b
        link(v, n.inputs["Value"])
        return n.outputs[0]

    def mix(fac, a, b):
        n = new("ShaderNodeMix")
        n.data_type = "RGBA"
        put(fac, n.inputs["Factor"])
        put(a, n.inputs["A"])
        put(b, n.inputs["B"])
        return n.outputs["Result"]

    def vector(op, a, b, name=1):
        n = new("ShaderNodeVectorMath")
        n.operation = op
        for v, sock in ((a, n.inputs[0]), (b, n.inputs[name])):
            if isinstance(v, (tuple, int, float)):
                sock.default_value = v
            else:
                link(v, sock)
        return n.outputs["Value" if op == "DOT_PRODUCT" else "Vector"]

    def scaled(col, f):
        return vector("SCALE", col, f, "Scale")

    def grey(col):
        n = new("ShaderNodeRGBToBW")
        link(col, n.inputs[0])
        return n.outputs[0]

    way = new("ShaderNodeTexCoord").outputs["Generated"]
    sep = new("ShaderNodeSeparateXYZ")
    link(way, sep.inputs[0])
    up = sep.outputs["Z"]
    sky = new("ShaderNodeTexSky")
    sky.sky_type = "MULTIPLE_SCATTERING"
    sky.sun_disc = False
    sky.sun_elevation = math.radians(SUN["elevation"])
    sky.sun_rotation = math.atan2(toward.x, toward.y)
    sky.air_density = 1.0
    sky.aerosol_density = 1.0
    base = sky.outputs["Color"]
    # thin high haze: toward a pale warm white of the same brightness
    bright = grey(base)
    level = math_node("MULTIPLY", bright, 1.15)
    col = mix(0.45, base, scaled((1.0, 0.965, 0.93), level))
    # darker higher up, and a warm bright band low on the sun's side
    col = scaled(col, math_node("SUBTRACT", 1.0, math_node("MULTIPLY", ss(0.35, 0.98, up), 0.45)))
    flat = Vector((toward.x, toward.y, 0)).normalized()
    side = math_node(
        "POWER",
        math_node(
            "MAXIMUM", math_node("ADD", math_node("MULTIPLY", vector("DOT_PRODUCT", way, tuple(flat)), 0.5), 0.5), 0.0
        ),
        3.0
    )
    band = math_node("MULTIPLY", math_node("MULTIPLY", side, ss(0.45, 0.0, up)), math_node("MULTIPLY", bright, 0.4))
    col = vector("ADD", col, scaled((1.0, 0.80, 0.58), band))
    # a sheet of cloud high above, seen in perspective and stretched along the wind
    z = math_node("MAXIMUM", up, 0.04)
    comb = new("ShaderNodeCombineXYZ")
    link(math_node("DIVIDE", sep.outputs["X"], z), comb.inputs["X"])
    link(math_node("DIVIDE", sep.outputs["Y"], z), comb.inputs["Y"])
    place = new("ShaderNodeMapping")
    place.inputs["Scale"].default_value = (1.0, 2.4, 1.0)
    place.inputs["Rotation"].default_value = (0, 0, math.radians(28.0))
    link(comb.outputs[0], place.inputs["Vector"])
    warp = new("ShaderNodeTexNoise")
    warp.inputs["Scale"].default_value = 1.6 * 0.6
    warp.inputs["Detail"].default_value = 2
    link(place.outputs[0], warp.inputs["Vector"])
    cloud = new("ShaderNodeTexNoise")
    cloud.inputs["Scale"].default_value = 1.6
    cloud.inputs["Detail"].default_value = 8
    cloud.inputs["Roughness"].default_value = 0.58
    link(vector("ADD", place.outputs[0], scaled(warp.outputs["Color"], 0.35)), cloud.inputs["Vector"])
    thick = cloud.outputs["Fac"]
    # bright where it is thin and toward the sun, greyer underneath where it is thick
    glow = math_node("POWER", math_node("MAXIMUM", vector("DOT_PRODUCT", way, tuple(toward)), 0.0), 6.0)
    lit = math_node(
        "ADD",
        math_node("MULTIPLY", glow, 1.2),
        math_node("SUBTRACT", 1.25, math_node("MULTIPLY", ss(0.51, 0.84, thick), 1.25 - 0.70))
    )
    cover = math_node("MULTIPLY", math_node("MULTIPLY", ss(0.45, 0.70, thick), ss(0.02, 0.22, up)), 0.4)
    col = mix(cover, col, scaled(scaled((1.0, 0.97, 0.94), lit), level))
    col = mix(0.8, grey(col), col)
    bg = new("ShaderNodeBackground")
    bg.inputs["Strength"].default_value = 0.46
    link(col, bg.inputs["Color"])
    link(bg.outputs[0], new("ShaderNodeOutputWorld").inputs["Surface"])


# ---- what the app needs of all this
def axis(marks):
    """places along one side, their spacing changing smoothly between the marks (place, spacing)"""
    p, d = zip(*marks)
    out = [p[0]]
    while out[-1] < p[-1]:
        out.append(out[-1] + float(np.interp(out[-1], p, d)))
    return np.array(out)


def build(out):
    """the place, with everything standing in it; gives back the deck's parts and the plants"""
    deck = stage.build_deck()
    c = stage.setup_render(96, LOOK, EXPOSURE, clamp=6.0)
    c.glossy_bounces, c.sample_clamp_direct = 3, 30.0
    c.caustics_refractive = c.caustics_reflective = False
    # finer where the views look
    xs = axis([(-1.9, 0.010), (-1.10, 0.004), (-0.95, 0.0013), (0.72, 0.0013), (0.85, 0.004), (1.7, 0.010)])
    ys = axis([(-1.6, 0.010), (-0.72, 0.004), (-0.60, 0.0013), (0.80, 0.0013), (1.0, 0.004), (2.2, 0.010)])
    z, crack = slab_shape(xs, ys)
    stage.grid_mesh("Slab", xs, ys, z, granite())
    np.savez(
        out + "/shape.npz", x=xs, y=ys, z=z.astype(np.float32), crack=crack.astype(np.float32), shore=SHORE, level=LEVEL,
        slab=SLAB, absorb=ABSORB, scatter=SCATTER, clouded=CLOUDED, glow=GLOW
    )
    # the plants stand where they stood in the stills, which grew on this grid
    half, step = 0.85, 0.0011
    n = int(2 * half / step) + 1
    gx, gy = np.linspace(-half, half, n), np.linspace(-half + 0.10, half + 0.10, n)
    ground = Ground(gx, gy, slab_shape(gx, gy)[0])
    plants = [grow_grass(ground)]
    light()
    return deck, plants


def above(out, box, step, samples):
    """what falls on the slab, from straight above, as a white slab would send it back"""
    import OpenImageIO as oiio
    scene = bpy.context.scene
    stage.looking_down(scene.camera, *box)
    w, h = round((box[1] - box[0]) / step), round((box[3] - box[2]) / step)
    scene.render.resolution_x, scene.render.resolution_y = w, h
    scene.cycles.samples = samples
    stage.save_as("OPEN_EXR", "16")
    scene.render.filepath = out + "/above.exr"
    bpy.ops.render.render(write_still=True)
    f = oiio.ImageInput.open(scene.render.filepath)
    seen = np.asarray(f.read_image(0, 0, 0, 3, "float")).reshape(h, w, 3) / CHALK
    f.close()
    os.remove(scene.render.filepath)
    return seen[::-1].astype(np.float16)


def catch(out, samples):
    """the sun and the sky apart, over the stretch the views look at and, coarser, over all of the slab"""
    slab, lamp = bpy.data.objects["Slab"], bpy.data.objects["Sun"]
    air = next(n for n in bpy.context.scene.world.node_tree.nodes if n.type == "BACKGROUND").inputs["Strength"]
    stone, bright = slab.data.materials[0], air.default_value
    slab.data.materials[0] = chalk()
    got = {}
    for name, box, step in (("near", (-1.00, 0.76, -0.62, 1.00), 0.0010), ("far", (-1.9, 1.7, -1.6, 2.2), 0.005)):
        air.default_value = 0
        got[name + "_sun"] = above(out, box, step, samples)
        air.default_value, lamp.hide_render = bright, True
        got[name + "_sky"] = above(out, box, step, samples)
        lamp.hide_render = False
        got[name + "_box"] = box
        print("creek: light", name, got[name + "_sun"].shape, flush=True)
    np.savez(out + "/light.npz", **got)
    slab.data.materials[0] = stone


def look(out):
    """the picture's own way from light to colour, as a table over light doubled step by step"""
    scene, n = bpy.context.scene, 49
    v = 2.0 ** np.linspace(-10, 5, n)
    b, g, r = np.meshgrid(v, v, v, indexing="ij")
    im = bpy.data.images.new("Look", n * n, n, float_buffer=True)
    im.colorspace_settings.name = "Linear Rec.709"
    im.pixels.foreach_set(np.stack([r, g, b, 0 * r + 1], -1).transpose(1, 0, 2, 3).astype(np.float32).ravel())
    im.update()
    stage.save_as("PNG", "16")
    im.save_render(out + "/look.png", scene=scene)
    seen = bpy.data.images.load(out + "/look.png")
    seen.colorspace_settings.name = "Non-Color"
    a = np.empty(n ** 3 * 4, np.float32)
    seen.pixels.foreach_get(a)
    np.save(out + "/look.npy", a.reshape(n, n, n, 4)[..., :3].transpose(1, 0, 2, 3))  # by blue, green, red
    os.remove(out + "/look.png")


def light_on(out, plants):
    """the light that falls on every point of the plants, linear and as the picture shows it"""
    scene = bpy.context.scene
    scene.render.use_persistent_data = False  # or the first of them comes out black
    scene.cycles.samples = 256
    scene.render.bake.margin = 0
    got = {}
    for o in plants:
        a = o.data.color_attributes.new("Light", "FLOAT_COLOR", "CORNER")
        o.data.color_attributes.active_color = a
        for q in bpy.data.objects:
            q.select_set(False)
        o.select_set(True)
        bpy.context.view_layer.objects.active = o
        bpy.ops.object.bake(type="COMBINED", target="VERTEX_COLORS")
        a = o.data.color_attributes["Light"]
        n, points = len(o.data.loops), len(o.data.vertices)
        c = np.empty(n * 4, np.float32)
        a.data.foreach_get("color", c)
        corner = np.empty(n, np.int32)
        o.data.loops.foreach_get("vertex_index", corner)
        co = np.empty(points * 3, np.float32)
        o.data.vertices.foreach_get("co", co)
        s, w = np.zeros((points, 3)), np.zeros(points)
        np.add.at(s, corner, c.reshape(-1, 4)[:, :3])
        np.add.at(w, corner, 1)
        s /= np.maximum(w, 1)[:, None]
        got[o.name + "_co"], got[o.name + "_quads"] = co.reshape(-1, 3), corner.reshape(-1, 4)
        im = bpy.data.images.new("Tone" + o.name, points, 1, float_buffer=True)
        im.colorspace_settings.name = "Linear Rec.709"
        im.pixels.foreach_set(np.concatenate([s, np.ones((points, 1))], 1).astype(np.float32).ravel())
        im.update()
        stage.save_as("PNG", "16")
        im.save_render(f"{out}/tone-{o.name}.png", scene=scene)
        print("creek: light on", o.name, points, s.mean(0).round(3), flush=True)
    np.savez(out + "/plants.npz", **got)


def main():
    arg = argparse.ArgumentParser()
    arg.add_argument("folder")
    arg.add_argument("--samples", type=int, default=64)
    o = arg.parse_args(sys.argv[sys.argv.index("--") + 1:])
    out = os.path.abspath(o.folder)
    os.makedirs(out, exist_ok=True)
    t0 = time.time()
    deck, plants = build(out)
    canopy(out)
    print(f"creek: built, {time.time() - t0:.0f} s", flush=True)
    stage.new_camera()
    for q in deck + plants:
        q.visible_camera = False
    look(out)
    catch(out, o.samples)
    for q in plants:
        q.visible_camera = True
    light_on(out, plants)
    for q in deck:
        q.hide_render = True
    np.savez(out + "/probe.npz", middle=stage.view_all_round(out + "/probe.exr", 384), sun=np.array(to_sun()))
    print(f"creek: done, {time.time() - t0:.0f} s", flush=True)


main()
