"""The surfaces laid on the deck's body for each theme (decision 92): a normal map and a roughness map each, and a
colour map for walnut. Tileable, so a part shows no seam. Run with Blender's Python, which has numpy:

    scripts/build-surfaces.sh

Roughness maps have a median of ROUGHNESS_MEDIAN: the app scales them by the theme's roughness / ROUGHNESS_MEDIAN,
so a theme's roughness stays its typical value and the map only adds the variation.
"""
import os
import struct
import sys
import zlib

import numpy as np

ROUGHNESS_MEDIAN = 0.4
OUT = sys.argv[sys.argv.index("--") + 1] if "--" in sys.argv else sys.argv[1]


def write_png(name, pixels):
    """Writes 8-bit grey (H x W) or RGB (H x W x 3) values in 0...1, top row first."""
    a = np.clip(np.round(pixels * 255), 0, 255).astype(np.uint8)
    h, w = a.shape[:2]
    kind = 0 if a.ndim == 2 else 2
    rows = a.reshape(h, -1)
    raw = b"".join(b"\x00" + rows[i].tobytes() for i in range(h))

    def chunk(tag, data):
        return struct.pack(">I", len(data)) + tag + data + struct.pack(">I", zlib.crc32(tag + data) & 0xFFFFFFFF)

    png = b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", w, h, 8, kind, 0, 0, 0))
    png += chunk(b"IDAT", zlib.compress(raw, 6)) + chunk(b"IEND", b"")
    with open(os.path.join(OUT, f"surface-{name}.png"), "wb") as f:
        f.write(png)


def field(n, seed, f0, width, stretch=1.0):
    """Tileable noise of features near f0 cycles per pixel (f0 0: smooth blotches), normalised to std 1.
    `stretch` > 1 draws features that long along x, for grain that runs left to right."""
    noise = np.random.default_rng(seed).standard_normal((n, n))
    fy = np.fft.fftfreq(n)[:, None]
    fx = np.fft.fftfreq(n)[None, :] * stretch
    radius = np.sqrt(fx**2 + fy**2)
    band = np.exp(-(((radius - f0) / width) ** 2))
    h = np.real(np.fft.ifft2(np.fft.fft2(noise) * band))
    h -= h.mean()
    return h / h.std()


def normal_map(height, strength):
    """Tangent-space normals from a height field; image rows go down while v goes up."""
    nx = -(np.roll(height, -1, 1) - np.roll(height, 1, 1)) * 0.5 * strength
    ny = (np.roll(height, -1, 0) - np.roll(height, 1, 0)) * 0.5 * strength
    length = np.sqrt(nx**2 + ny**2 + 1)
    return np.stack([nx / length, ny / length, 1 / length], axis=-1) * 0.5 + 0.5


def roughness_map(relative):
    """`relative` is the roughness as a multiple of the theme's; written so its median is ROUGHNESS_MEDIAN."""
    return np.clip(relative / np.median(relative) * ROUGHNESS_MEDIAN, 0.02, 1)


def smoothstep(a, b, x):
    t = np.clip((x - a) / (b - a), 0, 1)
    return t * t * (3 - 2 * t)


def srgb_to_linear(c):
    return np.where(c <= 0.04045, c / 12.92, ((c + 0.055) / 1.055) ** 2.4)


def linear_to_srgb(c):
    return np.where(c <= 0.0031308, c * 12.92, 1.055 * np.power(np.maximum(c, 0), 1 / 2.4) - 0.055)


def powder():
    """Studio: the real deck's satin paint. A fine pebbled grain over a softer orange-peel, both faint: the photos
    show an almost smooth sheen (T58). One repeat covers 66 mm."""
    n = 1024
    height = 0.45 * field(n, 11, 0.17, 0.07) + 0.55 * field(n, 12, 0.03, 0.012)
    write_png("powder-normal", normal_map(height, 0.12))
    rough = 1 + 0.015 * field(n, 13, 0, 0.004) + 0.035 * field(n, 14, 0.03, 0.012)
    write_png("powder-roughness", roughness_map(rough))


def lacquer():
    """Midnight: deep gloss lacquer, polished flat and even: under the studio's large light a ripple reads as leather
    and a cloudy sheen as smudges. Fine polishing swirls catch the light. One repeat covers 132 mm."""
    n = 1024
    write_png("lacquer-normal", normal_map(np.zeros((n, n)), 1))
    rough = np.ones((n, n))
    rng = np.random.default_rng(23)
    swirl = np.zeros((n, n))
    for _ in range(420):
        cx, cy = rng.uniform(0, n, 2)
        radius = rng.uniform(120, 1100)
        start = rng.uniform(0, 2 * np.pi)
        span = rng.uniform(40, 320) / radius
        angles = np.linspace(start, start + span, int(span * radius * 2) + 2)
        xs = np.mod(np.round(cx + radius * np.cos(angles)).astype(int), n)
        ys = np.mod(np.round(cy + radius * np.sin(angles)).astype(int), n)
        fade = np.sin(np.linspace(0, np.pi, len(angles)))
        np.maximum.at(swirl, (ys, xs), rng.uniform(0.3, 1) * fade)
    rough += 0.3 * swirl
    write_png("lacquer-roughness", roughness_map(rough))


def satin():
    """Arctic White: satin enamel. A soft, fine grain like eggshell, and gently clouded sheen. One repeat covers 66 mm."""
    n = 1024
    height = 0.4 * field(n, 31, 0.12, 0.05) + 0.6 * field(n, 32, 0.03, 0.012)
    write_png("satin-normal", normal_map(height, 0.75))
    rough = 1 + 0.06 * field(n, 33, 0, 0.005) + 0.12 * field(n, 34, 0.03, 0.012)
    write_png("satin-roughness", roughness_map(rough))


def walnut():
    """Walnut: oiled walnut veneer, grain running left to right. Growth rings with darker latewood, long fibre
    streaks, open pores and soft figure. One repeat covers 330 mm. Prints the tint for the theme: the colour map is
    the wood divided by it, so the theme's colour fade lands on the wood's own colour."""
    n = 2048
    y = np.arange(n)[:, None].astype(float)
    warp = 60 * field(n, 41, 0, 0.0016, stretch=3) + 9 * field(n, 42, 0, 0.005, stretch=4)
    rings = 72
    phase = (y + warp) / n * rings
    s = np.mod(phase, 1)
    latewood = smoothstep(0.55, 0.85, s) * (1 - smoothstep(0.93, 1.0, s))
    figure = field(n, 43, 0, 0.0025, stretch=5)
    fibre = field(n, 44, 0.05, 0.03, stretch=14)
    pores_raw = field(n, 45, 0.14, 0.05, stretch=7) + 0.6 * (1 - latewood)
    pores = smoothstep(np.quantile(pores_raw, 0.955), np.quantile(pores_raw, 0.99), pores_raw)

    light = srgb_to_linear(np.array([0.37, 0.24, 0.155]))
    dark = srgb_to_linear(np.array([0.17, 0.10, 0.062]))
    pore = srgb_to_linear(np.array([0.09, 0.05, 0.03]))
    mix = np.clip(0.4 + 0.22 * figure + 0.08 * fibre + 0.32 * latewood, 0, 1)[..., None]
    colour = light * (1 - mix) + dark * mix
    colour = colour * (1 - 0.75 * pores[..., None]) + pore * 0.75 * pores[..., None]
    tint = np.quantile(colour.reshape(-1, 3), 0.995, axis=0)
    write_png("walnut-color", linear_to_srgb(np.clip(colour / tint, 0, 1)))
    print("walnut tint (sRGB):", np.round(linear_to_srgb(tint), 3).tolist())

    height = -1.4 * pores + 0.18 * fibre + 0.25 * latewood
    write_png("walnut-normal", normal_map(height, 0.6))
    rough = 1 + 0.6 * pores - 0.12 * latewood + 0.06 * fibre + 0.05 * figure
    write_png("walnut-roughness", roughness_map(rough))


os.makedirs(OUT, exist_ok=True)
for make in (powder, lacquer, satin, walnut):
    make()
