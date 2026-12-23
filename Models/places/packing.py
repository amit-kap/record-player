"""The file the app reads a place from, and what goes into it: colour, smooth steps, a mesh laid over a grid of heights."""
import io
import json
import struct
import zlib

import numpy as np
from PIL import Image

STEP = 1 / 14000  # metres a point's x and z are counted in


def ss(a, b, x):
    t = np.clip((x - a) / (b - a), 0, 1)
    return t * t * (3 - 2 * t)


def lin(v):
    return np.where(v <= 0.04045, v / 12.92, ((np.maximum(v, 0) + 0.055) / 1.055) ** 2.4)


def enc(v):
    return np.where(v <= 0.0031308, v * 12.92, 1.055 * np.maximum(v, 1e-9) ** (1 / 2.4) - 0.055)


def bytes_of(v):
    return (np.clip(enc(np.clip(v, 0, 1)), 0, 1) * 255 + 0.5).astype(np.uint8)


def rtin(z, tol, top):
    """a watertight mesh of a (2^k+1) square height grid whose height error stays under tol (a grid of the same size); top =
    the largest cell edge in grid steps"""
    n = z.shape[0] - 1
    err = np.zeros((n + 1, n + 1), np.float32)
    idx = lambda q: (q[1], q[0])

    def children(a, b, c):
        m = (a + b) >> 1
        return (c, a, m), (b, c, m)

    # every triangle of the finest level, found by walking down from the two big ones; errors gathered on the way back up
    P0 = np.array([[0, 0], [n, n]]).T, np.array([[n, n], [0, 0]]).T, np.array([[n, 0], [0, n]]).T
    levels = [P0]
    while True:
        a, b, c = levels[-1]
        m = (a + b) >> 1
        if (np.abs(a - c).sum(0)).max() <= 1:
            break
        l, r = children(a, b, c)
        levels.append(tuple(np.concatenate([p, q], 1).astype(np.int32) for p, q in zip(l, r)))
    for k in range(len(levels) - 1, -1, -1):
        a, b, c = levels[k]
        m = (a + b) >> 1
        if np.abs(a - b).max() <= 1:
            continue
        e = np.abs((z[idx(a)] + z[idx(b)]) / 2 - z[idx(m)]) / tol[idx(m)]
        e = np.where(np.abs(a - b).max(0) > top, 9.0, e)
        if k < len(levels) - 1:
            l, r = children(a, b, c)
            for q in (l, r):
                h = (q[0] + q[1]) >> 1
                ok = np.abs(q[0] - q[1]).max(0) > 1
                e = np.where(ok, np.maximum(e, err[idx(h)]), e)
        np.maximum.at(err, idx(m), e.astype(np.float32))
    out = []
    front = P0
    while front[0].shape[1]:
        a, b, c = front
        m = (a + b) >> 1
        split = (np.abs(a - c).sum(0) > 1) & (err[idx(m)] > 1)
        out.append(np.stack([q[:, ~split] for q in (a, b, c)]))
        l, r = children(a[:, split], b[:, split], c[:, split])
        front = tuple(np.concatenate([p, q], 1) for p, q in zip(l, r))
    t = np.concatenate(out, 2)
    key = t[:, 1] * (n + 1) + t[:, 0]
    used, inv = np.unique(key.T.ravel(), return_inverse=True)
    return used % (n + 1), used // (n + 1), inv.reshape(-1, 3)


class PlaceFile:
    """a header that says where every array is, the arrays packed together, then the pictures as they are"""

    def __init__(self):
        self.arrays, self.blob, self.size, self.pictures, self.tail = {}, [], 0, {}, b""

    def put(self, name, a, planes=False):
        """planes: first bytes together, then second bytes, which packs far smaller"""
        a = np.ascontiguousarray(a)
        raw = a.reshape(-1).view(np.uint8).reshape(-1, a.dtype.itemsize).T.tobytes() if planes else a.tobytes()
        self.arrays[name] = dict(at=self.size, count=int(a.size), kind=a.dtype.name)
        self.blob.append(raw)
        self.size += len(raw)
        if self.size % 4:
            self.blob.append(b"\0" * (4 - self.size % 4))
            self.size += 4 - self.size % 4

    def shape(self, name, p, tri, rise):
        """points as steps from the point before, corners as steps from the corner before. Triangles near each other follow
        each other, and points are numbered as they are first used. Gives back which points those are, and the triangles"""
        c = p[tri].mean(1)
        q = ((c - p.min(0)) / 0.02).astype(np.int64)
        tri = tri[np.argsort(np.where(q[:, 1] % 2 == 0, q[:, 0], 9999 - q[:, 0]) + q[:, 1] * 10000, kind="stable")]
        used, first, inv = np.unique(tri.ravel(), return_index=True, return_inverse=True)
        order = np.argsort(first)
        rank = np.empty(len(first), np.int64)
        rank[order] = np.arange(len(first))
        keep, tri = used[order], rank[inv].reshape(-1, 3)
        w = np.round(np.stack([p[keep, 0] / STEP, p[keep, 2] / rise, -p[keep, 1] / STEP], -1)).astype(np.int64)
        assert np.abs(w).max() < 32767, name + " runs past what a step can hold"
        self.put(name + ".points", np.diff(w, axis=0, prepend=0).astype(np.int16), True)
        self.put(name + ".corners", np.diff(tri.ravel(), prepend=0).astype(np.int32), True)
        return keep, tri

    def picture(self, name, a, kind="JPEG", **how):
        f = io.BytesIO()
        Image.fromarray(a).save(f, kind, **how)
        self.pictures[name] = dict(at=len(self.tail), length=f.tell())
        self.tail += f.getvalue()

    def write(self, path, mark, **head):
        head = dict(arrays=self.arrays, length=self.size, pictures=self.pictures, step=STEP, **head)
        j = json.dumps(head, separators=(",", ":")).encode()
        j += b" " * (-len(j) % 4)
        z = zlib.compress(b"".join(self.blob), 9)[2:-4]
        with open(path, "wb") as f:
            f.write(mark + struct.pack("<II", len(j), len(z)) + j + z + self.tail)
        print(f"{path}: arrays {len(z) / 1e6:.2f} MB, pictures {len(self.tail) / 1e6:.2f} MB")
