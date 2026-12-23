"""More of the same rock past the edges of the picture, sewn from pieces of the picture itself. Every piece is laid where it
agrees best with what is there already, and cut along the line where the two differ least; at the end the tones of all
pieces are drawn together, so that no join shows as a step."""
import time

import numpy as np
from scipy import ndimage as nd, sparse as sp
from scipy.signal import fftconvolve
from scipy.sparse.csgraph import breadth_first_order, maximum_flow
from scipy.sparse.linalg import splu

LIFT = 0.03  # added before taking logarithms, so that black cracks do not count for much


def red(a):
    """where rock glows, and close by: such spots say nothing about the tone of the rock"""
    return nd.binary_dilation(a[..., 0] - 0.5 * (a[..., 1] + a[..., 2]) > 0.05, iterations=3)


def slope(a):
    """how much a picture changes at every spot"""
    b = a.mean(-1)
    return nd.gaussian_filter(np.hypot(nd.sobel(b, 0), nd.sobel(b, 1)) / 8, 1.0)


def cut(old, new, fixed_old, fixed_new):
    """True where the new piece shows: the cheapest cut between the spots that must stay and the spots that must change.
    A difference costs less where the rock is busy anyway"""
    h, w = fixed_old.shape
    n = h * w
    e = np.sqrt(((old - new) ** 2).sum(-1)) / (slope(old) + slope(new) + 0.02)
    idx = np.arange(n).reshape(h, w)
    C = lambda a, b: np.maximum(((a + b) * 100).astype(np.int32), 1)
    a = [idx[:, :-1].ravel(), idx[:-1].ravel()]
    b = [idx[:, 1:].ravel(), idx[1:].ravel()]
    c = [C(e[:, :-1], e[:, 1:]).ravel(), C(e[:-1], e[1:]).ravel()]
    a, b, c = map(np.concatenate, (a, b, c))
    big = 10 ** 7
    so, sn = np.nonzero(fixed_old.ravel())[0], np.nonzero(fixed_new.ravel())[0]
    if not len(so):
        return np.ones((h, w), bool)
    r = np.r_[a, b, np.full(len(so), n), sn]
    q = np.r_[b, a, so, np.full(len(sn), n + 1)]
    g = sp.csr_matrix((np.r_[c, c, np.full(len(so) + len(sn), big)].astype(np.int32), (r, q)), (n + 2, n + 2))
    f = maximum_flow(g, n, n + 1)
    left = g - f.flow
    left.data = np.where(left.data > 0, left.data, 0)
    left.eliminate_zeros()
    reach = breadth_first_order(left, n, return_predecessors=False)
    keep = np.zeros(n + 2, bool)
    keep[reach] = True
    return ~keep[:n].reshape(h, w)


def evened(one, label, rounds=300):
    """what to multiply every spot by (as a logarithm) so that the joins vanish: nothing changes in piece 0, and over the
    others the correction runs as smoothly as it can while closing every step between two pieces"""
    glows = red(one)
    a = np.log(np.clip(one, 0, 1) + LIFT)

    def step(a, l, r, p, q):
        return np.where(((l[p] != l[q]) & ~r[p] & ~r[q])[..., None], np.clip(a[q] - a[p], -0.6, 0.6), 0.0)

    def system(a, l, r):
        h, w = l.shape
        free = l > 0
        number = -np.ones(l.shape, np.int64)
        number[free] = np.arange(free.sum())
        n = int(free.sum())
        rows, cols, data = [], [], []
        diag, right = np.zeros(n), np.zeros((n, 3))
        for p, q in ((np.s_[:, :-1], np.s_[:, 1:]), (np.s_[:-1], np.s_[1:])):
            i, j, by = number[p].ravel(), number[q].ravel(), step(a, l, r, p, q).reshape(-1, 3)
            for u, v, way in ((i, j, 1.0), (j, i, -1.0)):
                on = u >= 0
                np.add.at(diag, u[on], 1.0)
                for c in range(3):
                    right[:, c] += np.bincount(u[on], way * by[on, c], n)
                both = on & (v >= 0)
                rows.append(u[both])
                cols.append(v[both])
                data.append(np.full(both.sum(), -1.0))
        m = sp.csc_matrix((np.concatenate(data), (np.concatenate(rows), np.concatenate(cols))), (n, n)) + sp.diags(diag)
        out = np.zeros((h, w, 3))
        out[free] = splu(m.tocsc(), permc_spec="MMD_AT_PLUS_A", options=dict(SymmetricMode=True)).solve(right)
        return out

    h, w = label.shape[0] // 2 * 2, label.shape[1] // 2 * 2
    coarse = system(a[:h:2, :w:2], label[:h:2, :w:2], glows[:h:2, :w:2])
    c = np.zeros(a.shape)
    c[:h, :w] = np.repeat(np.repeat(coarse, 2, 0), 2, 1)
    c[h:], c[:, w:] = c[h - 1:h], c[:, w - 1:w]
    # then close by, at full size
    free = (label > 0)[..., None]
    steps, count = np.zeros(a.shape), np.zeros((*label.shape, 1))
    for p, q in ((np.s_[:, :-1], np.s_[:, 1:]), (np.s_[:-1], np.s_[1:])):
        by = step(a, label, glows, p, q)
        steps[p] += by
        steps[q] -= by
        count[p] += 1
        count[q] += 1
    for _ in range(rounds):
        s = steps.copy()
        s[:, :-1] += c[:, 1:]
        s[:, 1:] += c[:, :-1]
        s[:-1] += c[1:]
        s[1:] += c[:-1]
        c = np.where(free, 0.2 * c + 0.8 * s / count, 0.0)
    return c


def spread(fine, known, hold, source, free, k=2, size=144, seed=3):
    """fine: the canvas at k texels per picture pixel, values 0..1 as shown; known: where it is right already (picture
    pixels), and hold: which of that no piece may cover; source: (y, x) of the picture in the canvas and its size; free:
    which of its spots may be copied"""
    t0 = time.time()
    H, W = known.shape
    one = fine.reshape(H, k, W, k, 3).mean((1, 3))
    M = known.copy()
    label = np.where(known, 0, -1)
    rng = np.random.default_rng(seed)
    s = 4
    sy, sx, sh, sw = source
    P = one[sy:sy + sh, sx:sx + sw].copy()
    Pf = fine[sy * k:(sy + sh) * k, sx * k:(sx + sw) * k].copy()
    small = lambda a: a[: a.shape[0] // s * s, : a.shape[1] // s * s].reshape(
        a.shape[0] // s, s, a.shape[1] // s, s, *a.shape[2:]
    ).mean((1, 3))
    Ps, n = small(P), size // s
    ok = (
        nd.minimum_filter(
            free.astype(np.uint8), size, origin=(-(size // 2), -(size // 2)), mode="constant"
        )[::s, ::s][: Ps.shape[0] - n + 1, : Ps.shape[1] - n + 1]
        > 0
    )
    used = np.zeros(ok.shape)
    print("places to copy from", int(ok.sum()), flush=True)
    assert ok.sum() > 300
    corr = lambda a, m: fftconvolve(a, m[::-1, ::-1], mode="valid")
    done = 0
    while not M.all():
        # the next piece goes where the most is known around something unknown
        far = nd.distance_transform_edt(~M)
        iy, ix = np.nonzero(~M)
        q = rng.integers(0, len(iy), 4000)
        q = q[np.argmin(np.abs(far[iy[q], ix[q]] - size * 0.32))]
        y, x = np.clip(iy[q] - size // 2, 0, H - size), np.clip(ix[q] - size // 2, 0, W - size)
        y, x = y // s * s, x // s * s
        box = np.s_[y:y + size, x:x + size]
        m = M[box]
        old = one[box]
        if m.all():
            continue
        ms = small(m.astype(np.float32))
        os_ = small(old * m[..., None]) / np.maximum(ms, 1e-3)[..., None]
        many = max(ms.sum(), 1)
        e = 0
        apart = [(corr(Ps[..., c], ms) - (ms * os_[..., c]).sum()) / many for c in range(3)]
        lighter = sum(apart) / 3
        for c in range(3):
            both = corr(Ps[..., c] ** 2, ms) - 2 * corr(Ps[..., c], ms * os_[..., c]) + (ms * os_[..., c] ** 2).sum()
            # lighter or darker rock can be evened out later; other rock cannot, and hardly rock of another colour
            e = e + both / many - 0.8 * lighter ** 2 + 4 * (apart[c] - lighter) ** 2
        yy = np.arange(e.shape[0])[:, None] * s
        e = np.maximum(e, 0) + 0.004 * used + 0.0012 * np.abs(yy - (y - sy)).clip(0, 500) / 500
        e = np.where(ok, e, 9.0)
        best = np.argsort(e.ravel())[:6]
        j = best[rng.integers(0, 4)]
        py, px = np.unravel_index(j, e.shape)
        used[max(py - 9, 0):py + 10, max(px - 9, 0):px + 10] += 1
        py, px = py * s, px * s
        new = P[py:py + size, px:px + size]
        gain = np.ones(3)
        plain = (m & ~red(old))[..., None]
        if plain.sum() > 500:
            gain = (old * plain).sum((0, 1)) / np.maximum((new * plain).sum((0, 1)), 1e-6)
            gain = np.clip(gain.mean(), 0.72, 1.38) * np.clip(gain / gain.mean(), 0.92, 1.08)
        new = new * gain
        # what touches known ground outside this piece stays, what nothing is known of changes
        rim = np.zeros_like(m)
        rim[0], rim[-1], rim[:, 0], rim[:, -1] = y > 0, y + size < H, x > 0, x + size < W
        show = cut(old, new, rim & m | hold[box], ~m) | ~m
        f = fine[y * k:(y + size) * k, x * k:(x + size) * k]
        big = np.repeat(np.repeat(show, k, 0), k, 1)
        f[big] = np.clip(Pf[py * k:(py + size) * k, px * k:(px + size) * k] * gain, 0, 1)[big]
        old[show] = np.clip(new, 0, 1)[show]
        M[box] = True
        done += 1
        label[box][show] = done
    c = evened(one, label)
    print("pieces laid", done, "tones evened by up to", round(float(np.exp(np.abs(c).max())), 2), f"{time.time() - t0:.0f} s", flush=True)
    for i in range(3):
        fine[..., i] = np.clip((fine[..., i] + LIFT) * np.exp(np.repeat(np.repeat(c[..., i], k, 0), k, 1)) - LIFT, 0, 1)
    return fine
