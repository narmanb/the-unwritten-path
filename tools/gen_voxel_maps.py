#!/usr/bin/env python3
"""Paint the voxel prototype's world as images.

Writes voxel/maps/height.f32 (raw little-endian float32 heights in metres,
row-major, row = z) which the game loads, voxel/maps/height.png (a viewable
16-bit copy: R high byte, G low byte, B = water),
voxel/maps/color.png (the painted ground: directional brush dabs with the
light baked in) and voxel/maps/trees.txt (one tree per line).

Deterministic: same seed, same world. World is 256 m x 256 m, centred on the
origin. Colour is painted at 2048 x 2048 (0.125 m), heights are 1024 x 1024
voxel columns (0.25 m). Run:  python3 tools/gen_voxel_maps.py
"""
import os
import sys

import numpy as np
from PIL import Image

N = 2048          # painting resolution (colour map): 0.125 m cells
CELL = 0.125
HN = 1024         # height map resolution: 0.25 m columns
HALF = N * CELL / 2.0
HMAX = 64.0  # metres represented by the 16-bit height range
SUN = np.array([-0.65, 0.42, -0.63])
SUN = SUN / np.linalg.norm(SUN)
rng = np.random.default_rng(1891)

coords = (np.arange(N) + 0.5) * CELL - HALF
X, Z = np.meshgrid(coords, coords)  # X[j, i] = x of column i; Z[j, i] = z of row j


def value_noise(freq, seed):
    """Smooth value noise, freq = cells of noise across the map."""
    r = np.random.default_rng(seed).random((freq + 3, freq + 3))
    g = (np.arange(N) + 0.5) / N * freq
    i = np.floor(g).astype(int)
    f = g - i
    f = f * f * (3 - 2 * f)
    a = r[np.ix_(i, i)]
    b = r[np.ix_(i, i + 1)]
    c = r[np.ix_(i + 1, i)]
    d = r[np.ix_(i + 1, i + 1)]
    fx = f[None, :]
    fy = f[:, None]
    return (a * (1 - fx) + b * fx) * (1 - fy) + (c * (1 - fx) + d * fx) * fy


def fbm(base, octaves, seed):
    out = np.zeros((N, N))
    amp, tot = 1.0, 0.0
    for o in range(octaves):
        out += value_noise(base * 2 ** o, seed + o) * amp
        tot += amp
        amp *= 0.5
    return out / tot


def box_blur(a, r):
    k = 2 * r + 1
    p = np.pad(a, r, mode="edge")
    c = np.cumsum(np.cumsum(np.pad(p, ((1, 0), (1, 0))), 0), 1)
    return (c[k:, k:] - c[:-k, k:] - c[k:, :-k] + c[:-k, :-k]) / (k * k)


def smoothstep(e0, e1, x):
    t = np.clip((x - e0) / (e1 - e0), 0, 1)
    return t * t * (3 - 2 * t)


def path_x(z):
    return 6.0 * np.sin(z * 0.034) + 4.0 * np.sin(z * 0.087 + 1.0) - 4.0


# ---------------------------------------------------------------- height
hills = fbm(4, 5, 10)
h = 3.0 + (hills - 0.5) * 9.0
h += 4.0 * smoothstep(-40, 90, X) * fbm(3, 3, 30)  # a higher eastern shoulder
rim_r = (np.abs(X) ** 3 + np.abs(Z) ** 3) ** (1 / 3) / HALF + (fbm(5, 3, 40) - 0.5) * 0.16
h += smoothstep(0.66, 0.97, rim_r) ** 1.4 * (26.0 + 22.0 * fbm(6, 4, 50))
# Lake basin in the west.
lake_d = np.hypot((X + 52.0) / 30.0, (Z + 18.0) / 21.0) + (fbm(10, 3, 70) - 0.5) * 0.35
lake = lake_d < 1.0
# Water sits just below the lowest part of its shore, so the banks slope down to it.
WATER = float(np.percentile(h[(lake_d > 1.0) & (lake_d < 1.2)], 3)) - 0.45
h = np.where(lake_d < 1.25, np.minimum(h, WATER + 0.1 + (lake_d - 1.0) * 5.0), h)
h = np.maximum(h, 0.0)
# The trail: flatten it into the hillside and sink it a little.
path_d = np.abs(X - path_x(Z))
path_w = 1.55 + (fbm(24, 2, 90) - 0.5) * 0.9
on_path = path_d < path_w
flat = box_blur(h, 20)
h = np.where(path_d < path_w + 2.5, h + (flat - 0.08 - h) * smoothstep(path_w + 2.5, path_w * 0.6, path_d), h)
# Small painted relief: a few centimetres of tufts so the ground has voxel steps.
h += (value_noise(300, 120) - 0.5) * 0.10 * ~on_path
# Water depth (metres) under the lake surface, kept for the water shading.
# The basin floor is clamped at 0 m, so shape the depth as a bowl for the
# shading: shallow at the shore, about 4.5 m in the middle.
lake_depth = np.where(lake_d < 1.05, np.maximum(WATER - h, (1.0 - lake_d) * 4.5 * (0.85 + 0.3 * fbm(12, 2, 75))), 0.0)
h = np.where(lake, WATER, h)

# ---------------------------------------------------------------- trees
dens = fbm(7, 3, 200)
slope = np.hypot(*np.gradient(box_blur(h, 4), CELL))
trees = []
grid = 14  # cells of 1.75 m between candidates
for j in range(4, N - 4, grid):
    for i in range(4, N - 4, grid):
        jj = min(j + rng.integers(0, grid), N - 1)
        ii = min(i + rng.integers(0, grid), N - 1)
        x, z = X[jj, ii], Z[jj, ii]
        if lake_d[jj, ii] < 1.15 or path_d[jj, ii] < path_w[jj, ii] + 1.6 or slope[jj, ii] > 0.7:
            continue
        if rim_r[jj, ii] > 0.93:
            continue
        p = smoothstep(0.56, 0.70, dens[jj, ii]) * 0.6 + 0.004  # groves, open meadows between
        if rim_r[jj, ii] > 0.75:
            p *= 0.6
        if abs(x - path_x(z)) < 9 and abs(z - 92) < 10:
            continue  # keep the start view open
        if rng.random() < p * 0.62:
            u = rng.random()
            kind = 0 if u < 0.58 else (1 if u < 0.86 else 2)  # umbrella pine, cypress, bush
            trees.append((x, z, kind, 0.8 + 0.45 * rng.random(), rng.random() * 6.2832, int(rng.integers(0, 1 << 30))))
# Thin out trees standing too close together.
kept = []
for t in trees:
    if all((t[0] - k[0]) ** 2 + (t[1] - k[1]) ** 2 > (3.2 if t[2] != 2 else 2.2) ** 2 for k in kept[-400:]):
        kept.append(t)
trees = kept

# ---------------------------------------------------------------- ground colour
hs = box_blur(h, 6)
gz, gx = np.gradient(hs, CELL)
nrm = np.stack([-gx, np.ones_like(gx), -gz], -1)
nrm /= np.linalg.norm(nrm, axis=-1, keepdims=True)
light = np.clip(nrm @ SUN, 0, 1)
meadow = fbm(9, 3, 300)
warm = fbm(14, 2, 310)
grass = np.stack([0.42 + 0.30 * meadow, 0.62 + 0.16 * meadow, 0.36 - 0.06 * meadow], -1)
grass = grass * (1 - 0.35 * warm[..., None]) + np.array([0.86, 0.80, 0.42]) * 0.35 * warm[..., None]
path_col = np.array([0.95, 0.83, 0.62])
rock_col = np.array([0.66, 0.58, 0.72])
water_col = np.array([0.50, 0.74, 0.86])
high = smoothstep(14.0, 30.0, h)
steep = smoothstep(0.55, 1.2, slope)
col = grass
col = col * (1 - steep[..., None]) + rock_col * steep[..., None]
col = col * (1 - high[..., None] * 0.7) + np.array([0.56, 0.58, 0.82]) * high[..., None] * 0.7
pm = smoothstep(path_w + 0.5, path_w - 0.4, path_d)
col = col * (1 - pm[..., None]) + path_col * pm[..., None]
shore = (lake_d < 1.12) & ~lake
col[shore] = col[shore] * 0.5 + np.array([0.93, 0.84, 0.66]) * 0.5
col[lake] = water_col
# Tree shadows: violet-blue pools cast away from the sun.
shadow = np.zeros((N, N))
sd = -SUN[[0, 2]] / max(SUN[1], 0.2) * 3.0
for (x, z, kind, s, _, _) in trees:
    cx, cz = x + sd[0] * s, z + sd[1] * s
    rad = (3.2 if kind == 0 else (1.4 if kind == 1 else 1.6)) * s
    i0, i1 = int((cx - rad - 1 + HALF) / CELL), int((cx + rad + 1 + HALF) / CELL)
    j0, j1 = int((cz - rad - 1 + HALF) / CELL), int((cz + rad + 1 + HALF) / CELL)
    i0, j0 = max(i0, 0), max(j0, 0)
    i1, j1 = min(i1, N), min(j1, N)
    if i0 >= i1 or j0 >= j1:
        continue
    dd = np.hypot(X[j0:j1, i0:i1] - cx, (Z[j0:j1, i0:i1] - cz) * 1.25) / rad
    shadow[j0:j1, i0:i1] = np.maximum(shadow[j0:j1, i0:i1], smoothstep(1.0, 0.55, dd))
lit = np.clip(0.58 + 0.62 * light, 0, 1.1) * (1 - 0.32 * shadow)
lit = np.where(lake, 0.95, lit)
# Painterly light: shadows lean blue-violet, light leans warm yellow.
sh = smoothstep(0.85, 0.45, lit)[..., None]
lt = smoothstep(0.75, 1.05, lit)[..., None]
shaded = col * lit[..., None]
shaded = shaded * (1 - sh * 0.55) + (shaded * np.array([0.70, 0.78, 1.25]) + np.array([0.04, 0.02, 0.10])) * sh * 0.55
shaded = shaded * (1 - lt * 0.5) + (shaded * np.array([1.10, 1.04, 0.82]) + np.array([0.05, 0.04, 0.0])) * lt * 0.5

# Brush dabs: two offset layers of short strokes on a 3-cell grid. Each stroke
# is one colour (the shaded colour at its centre, varied), oriented along the
# trail on the path, along the contours on slopes, swirling on flat meadows,
# and rippling across the water.
iy, ix = np.mgrid[0:N, 0:N].astype(np.float32)
flow_a = (fbm(16, 2, 400) - 0.5) * 7.0  # swirls about 10 m across
contour = np.arctan2(gx, -gz)  # along contour lines
path_a = np.arctan2(1.0, 6.0 * 0.034 * np.cos(Z * 0.034) + 4.0 * 0.087 * np.cos(Z * 0.087 + 1.0))
ang = np.where(slope > 0.25, contour, flow_a)
ang = np.where(pm > 0.5, path_a, ang)
ang = np.where(lake, 0.15 + 0.2 * np.sin(X * 0.2), ang)
accents = np.array([[0.98, 0.86, 0.40], [0.55, 0.45, 0.85], [0.96, 0.62, 0.58], [0.40, 0.72, 0.70], [0.98, 0.95, 0.80]])


def paint(S, seed):
    out = shaded * 0.85
    best = np.full((N, N), -1.0, np.float32)
    for layer in range(2):
        off = layer * np.array([S * 0.5, S * 0.37])
        gxs = np.floor((ix - off[0]) / S)
        gys = np.floor((iy - off[1]) / S)
        ns = int(N / S) + 4
        rr = np.random.default_rng(seed + layer).random((ns + 2, ns + 2, 5)).astype(np.float32)
        for dj in (-1, 0, 1):
            for di in (-1, 0, 1):
                cx_i = np.clip(gxs + di, -1, ns - 1).astype(int) + 1
                cy_i = np.clip(gys + dj, -1, ns - 1).astype(int) + 1
                r = rr[cy_i, cx_i]
                cxp = (cx_i - 1 + r[..., 0]) * S + off[0]
                cyp = (cy_i - 1 + r[..., 1]) * S + off[1]
                ci = np.clip(cxp.astype(int), 0, N - 1)
                cj = np.clip(cyp.astype(int), 0, N - 1)
                a = ang[cj, ci] + (r[..., 2] - 0.5) * np.where(pm[cj, ci] > 0.5, 0.5, 2.0)
                dx, dy = np.cos(a), np.sin(a)
                ox, oy = ix - cxp, iy - cyp
                along = (ox * dx + oy * dy) / (S * 1.3)
                across = (-ox * dy + oy * dx) / (S * 0.45)
                across -= along * along * 0.7 * (r[..., 3] - 0.5)
                shape = along * along + across * across
                prio = r[..., 4] + layer * 0.3
                hit = (shape < 1.0) & (prio > best)
                if not hit.any():
                    continue
                c = shaded[cj, ci] * (0.80 + 0.40 * r[..., 3])[..., None]
                # Each stroke leans warm (yellow/orange) or cool (blue/green).
                tint = (r[..., 0] * 5.17 + r[..., 1] * 2.3) % 1.0
                c = c * (np.array([0.88, 0.97, 1.14]) * (1 - tint[..., None]) + np.array([1.12, 1.03, 0.82]) * tint[..., None])
                # Neo-impressionist accent dabs: a pure complementary colour.
                acc = (r[..., 2] * 7.31 + r[..., 4] * 3.7) % 1.0
                pick = (acc * 1000).astype(int) % len(accents)
                mix = np.where(acc < 0.22, 0.5, 0.0)[..., None]
                c = c * (1 - mix) + accents[pick] * mix * (0.55 + 0.6 * lit[cj, ci])[..., None]
                c *= (1 - 0.2 * smoothstep(0.55, 1.0, shape))[..., None]
                out = np.where(hit[..., None], c, out)
                best = np.where(hit, prio, best)
    return out


# Brush dabs: short strokes (about 1.3 m) in the valley, broad strokes on the
# far mountains so they still read as brushwork from across the valley. Each
# stroke is one colour (the shaded colour at its centre, varied), oriented along
# the trail, along contours on slopes, swirling on meadows, rippling on water.
small = paint(4.0, 900)
big = paint(24.0, 950)
far = smoothstep(0.58, 0.78, rim_r + (value_noise(60, 990) - 0.5) * 0.12)[..., None]
out = small * (1 - far) + big * far
del small, big

os.makedirs("voxel/maps", exist_ok=True)
Image.fromarray((np.clip(out, 0, 1) * 255 + 0.5).astype(np.uint8)).save("voxel/maps/color.png")
# Voxel columns: average each 2 x 2 block of painting cells.
hc = h.reshape(HN, 2, HN, 2).mean(axis=(1, 3))
lake_c = lake.reshape(HN, 2, HN, 2).any(axis=(1, 3))
hc = np.where(lake_c, WATER, hc)
q = np.clip(np.round(hc / HMAX * 65535), 0, 65535).astype(np.uint32)
enc = np.stack([(q >> 8).astype(np.uint8), (q & 255).astype(np.uint8), np.where(lake_c, 255, 0).astype(np.uint8)], -1)
Image.fromarray(enc).save("voxel/maps/height.png")
# The game reads heights from this raw float32 file (row = z, column = x).
hc.astype("<f4").tofile("voxel/maps/height.f32")
# Lake depth at 0.5 m (512 x 512 float32): 0 outside the water.
ld = box_blur(lake_depth, 2).reshape(512, 4, 512, 4).mean(axis=(1, 3))
ld = np.where(lake.reshape(512, 4, 512, 4).any(axis=(1, 3)), np.maximum(ld, 0.05), 0.0)
ld.astype("<f4").tofile("voxel/maps/lake_depth.f32")
print("lake depth max %.2f m" % ld.max())
# ---------------------------------------------------------------- tree strokes
# Every tree is a cloud of brush-stroke dabs in a real 3D crown shape. One
# record per dab, laid out as Godot's MultiMesh buffer: 12 floats transform
# (identity basis, origin = dab centre), 4 colour (alpha = wind sway weight), 4 custom (stroke direction
# xyz, stroke length; negative = narrow bark stroke). Dabs are grouped in 32 m chunks so off-screen chunks
# are culled; dabs_index.txt lists the chunk record counts in file order.
def ground(x, z):
    gx = (x + HALF) / 0.25 - 0.5
    gz = (z + HALF) / 0.25 - 0.5
    i, j = int(np.floor(gx)), int(np.floor(gz))
    fx, fz = gx - i, gz - j
    i0, i1 = np.clip([i, i + 1], 0, HN - 1)
    j0, j1 = np.clip([j, j + 1], 0, HN - 1)
    return (hc[j0, i0] * (1 - fx) + hc[j0, i1] * fx) * (1 - fz) + (hc[j1, i0] * (1 - fx) + hc[j1, i1] * fx) * fz


RAMP = np.array([[0.20, 0.23, 0.52], [0.15, 0.40, 0.42], [0.28, 0.60, 0.36], [0.70, 0.80, 0.36], [0.96, 0.90, 0.62]])
ACCENT = np.array([[0.95, 0.56, 0.55], [0.60, 0.42, 0.82], [0.98, 0.78, 0.42], [0.35, 0.70, 0.78]])
SHADE_GREEN = np.array([0.20, 0.38, 0.33])
BOUNCE = np.array([0.55, 0.62, 0.32])
BARK = np.array([[0.40, 0.33, 0.62], [0.70, 0.46, 0.62], [0.95, 0.70, 0.66]])


def ramp(v, table):
    v = np.clip(v, 0, 0.999) * (len(table) - 1)
    i = np.floor(v).astype(int)
    f = (v - i)[..., None]
    return table[i] * (1 - f) + table[i + 1] * f


def cypress_highlights(r, top, radii, sc, dab_len, seed, n=36):
    """Small bright strokes on the sunlit tongues of a cypress flame."""
    phase = (seed % 97) * 0.37
    y = r.random(n * 3) * 2 - 1
    ring = r.normal(size=(n * 3, 2))
    ring /= np.linalg.norm(ring, axis=1, keepdims=True)
    band = np.sin(np.arctan2(ring[:, 1], ring[:, 0]) * 3 + y * 4.5 + phase)
    nrm = np.stack([ring[:, 0], 0.25 * np.ones(n * 3), ring[:, 1]], 1)
    nrm /= np.linalg.norm(nrm, axis=1, keepdims=True)
    light = np.clip(nrm @ SUN, -1, 1) * 0.5 + 0.5
    keep = np.argsort(-(band * 1.2 + light + r.random(n * 3) * 0.4))[:n]
    y, ring, band, light, nrm = y[keep], ring[keep], band[keep], light[keep], nrm[keep]
    prof = np.minimum(np.clip(1 - (y + 1) / 2, 0, 1) ** 0.75 * 1.15, 1.0)
    pos = top + np.stack([ring[:, 0] * prof * 1.02, y, ring[:, 1] * prof * 1.02], 1) * radii
    v = 0.36 + 0.38 * light + 0.1 * band + r.normal(0, 0.06, n)
    col = ramp(np.clip(v, 0, 0.98), RAMP)
    acc = r.random(n) < 0.18
    col[acc] = col[acc] * 0.45 + ACCENT[r.integers(0, len(ACCENT), acc.sum())] * 0.55
    off = pos - top
    tang = np.stack([-off[:, 2], np.zeros(n), off[:, 0]], 1)
    d = np.array([0.0, 1.0, 0.0]) + tang * 0.9 * np.sin(off[:, 1] * 1.3 + seed % 7)[:, None]
    d /= np.maximum(np.linalg.norm(d, axis=1, keepdims=True), 1e-4)
    lens = dab_len * sc ** 0.5 * 0.8 * (0.75 + 0.5 * r.random(n))
    return np.concatenate([pos, col, d, lens[:, None]], 1)


def pine_canopy(r, top, radii, sc, trunk_top_y, seed):
    """Umbrella (stone) pine canopy: 5-8 leaf clumps on branches, forming a
    flat-bottomed dome. Returns crown dab positions, colours, stroke
    directions, lengths, and a list of bark records for the branches."""
    R, H = radii[0], radii[1]
    n_cl = int(r.integers(5, 9))
    ang0 = r.random() * 6.2832
    centres, crad = [], []
    for k in range(n_cl):
        if k == 0:
            c = top + np.array([0.0, H * 0.15, 0.0])
            cr = np.array([R * 0.5, H * 0.62, R * 0.5])
        else:
            a = ang0 + 6.2832 * (k - 1) / (n_cl - 1) + r.normal(0, 0.25)
            rr = R * (0.48 + 0.24 * r.random())
            c = top + np.array([np.cos(a) * rr, -H * 0.18 + H * 0.3 * r.random(), np.sin(a) * rr])
            s_ = 0.38 + 0.12 * r.random()
            cr = np.array([R * s_, H * (0.45 + 0.15 * r.random()), R * s_])
        centres.append(c)
        crad.append(cr)
    base = 1.0 * sc ** 0.5
    P, C, D, L = [], [], [], []
    branches = []
    for c, cr in zip(centres, crad):
        # Layers: (count, depth range, length factor, brightness shift)
        for count, d0, d1, lf, dv, upper in ((6, 0.0, 0.55, 1.9, -0.18, 0.0),
                                             (26, 0.72, 1.0, 1.0, 0.0, 0.25),
                                             (12, 0.9, 1.05, 0.55, 0.12, 1.0)):
            u = r.normal(size=(count, 3))
            u /= np.linalg.norm(u, axis=1, keepdims=True)
            # Top-layer strokes sit on the upper half; most surface strokes too.
            flip = r.random(count) < (0.5 + 0.5 * upper)
            u[:, 1] = np.where(flip, np.abs(u[:, 1]), u[:, 1])
            u[:, 1] = np.where(u[:, 1] < 0, u[:, 1] * 0.4, u[:, 1])  # flat underside
            depth = d0 + (d1 - d0) * r.random(count)
            off = u * depth[:, None] * cr
            pos = c + off
            # Light: mostly the whole canopy's dome, partly the clump's own.
            dome = (pos - top) / np.array([R, H * 1.3, R])
            nrm = 0.55 * dome / np.maximum(np.linalg.norm(dome, axis=1, keepdims=True), 1e-4) + 0.45 * u
            nrm /= np.maximum(np.linalg.norm(nrm, axis=1, keepdims=True), 1e-4)
            light = np.clip(nrm @ SUN, -1, 1) * 0.5 + 0.5
            under = 0.72 + 0.28 * smoothstep(-0.35, 0.3, nrm[:, 1])
            v = (0.16 + 0.80 * light * (0.5 + 0.5 * depth)) * under + dv + r.normal(0, 0.07, count)
            col = ramp(np.clip(v, 0.02, 0.98), RAMP)
            # Undersides: a cool shadow green rather than the ramp's navy,
            # with some warm light bounced up from the sunny grass.
            down = smoothstep(0.15, -0.5, nrm[:, 1])
            col = col * (1 - 0.6 * down[:, None]) + SHADE_GREEN * (0.75 + 0.5 * r.random((count, 1))) * 0.6 * down[:, None]
            bounce = (r.random(count) < 0.22) & (down > 0.3)
            col[bounce] = col[bounce] * 0.5 + BOUNCE * 0.5
            acc = r.random(count) < (0.16 if dv > 0 else (0.08 if dv == 0 else 0.0))
            col[acc] = col[acc] * 0.45 + ACCENT[r.integers(0, len(ACCENT), acc.sum())] * 0.55 * (0.6 + 0.6 * light[acc, None])
            # Needle strokes fan out from the clump, almost level.
            dd = np.stack([u[:, 0], u[:, 1] * 0.3 + 0.12, u[:, 2]], 1) + r.normal(0, 0.25, (count, 3))
            dd /= np.maximum(np.linalg.norm(dd, axis=1, keepdims=True), 1e-4)
            P.append(pos); C.append(col); D.append(dd)
            L.append(base * lf * (0.75 + 0.5 * r.random(count)))
        # Branch from the trunk top to the bottom of this clump.
        a = np.array([top[0], trunk_top_y - 0.4 * sc, top[2]])
        b = c - np.array([0.0, cr[1] * 0.35, 0.0])
        seg = b - a
        dist = np.linalg.norm(seg)
        if dist > 0.6:
            n = int(dist / 0.32) + 1
            t = (np.arange(n) + 0.5) / n
            bp = a + seg * t[:, None] + r.normal(0, 0.04, (n, 3))
            bc = ramp(0.15 + 0.5 * r.random(n), BARK) * 0.85
            bd = np.tile(seg / dist, (n, 1))
            branches.append(np.concatenate([bp, bc, bd, -(0.42 * sc ** 0.5) * np.ones((n, 1))], 1))
    return np.concatenate(P), np.concatenate(C), np.concatenate(D), np.concatenate(L), branches


chunks = {}
trng = np.random.default_rng(4242)
for (x, z, kind, sc, yaw, seed) in trees:
    r = np.random.default_rng(seed)
    gy = ground(x, z)
    lean = r.normal(0, 0.06, 2)
    if kind == 0:
        trunk_h = (5.5 + 2.5 * r.random()) * sc
        radii = np.array([3.3, 1.25, 3.3]) * sc * (0.85 + 0.3 * r.random())
        n_crown, dab_len, n_trunk = 210, 1.05, 70
    elif kind == 1:
        trunk_h = 0.6 * sc
        radii = np.array([1.15, 4.6, 1.15]) * sc * (0.9 + 0.25 * r.random())
        n_crown, dab_len, n_trunk = 175, 0.85, 6
    else:
        trunk_h = 0.0
        radii = np.array([1.5, 1.0, 1.5]) * sc
        n_crown, dab_len, n_trunk = 80, 0.65, 0
    top = np.array([x + lean[0] * trunk_h, gy + trunk_h + (radii[1] * 0.75 if kind == 0 else radii[1]), z + lean[1] * trunk_h])
    if kind == 2:
        top[1] = gy + radii[1] * 0.75
    if kind == 0:
        # Umbrella pine: a flat canopy built from several leaf clumps, each
        # held up by a branch. Every clump is painted in three layers: big
        # dark core strokes (no see-through gaps), surface strokes shaded by
        # the light, and small bright strokes on top.
        pos, col, d, lens, branches = pine_canopy(r, top, radii, sc, gy + trunk_h, seed)
        recs = [np.concatenate([pos, col, d, lens[:, None]], 1)]
        recs.extend(branches)
        n_crown = 0
    else:
        recs = None
        # Crown dabs: mostly near the surface of the crown volume.
        u = r.normal(size=(n_crown, 3))
        u /= np.linalg.norm(u, axis=1, keepdims=True)
        # Mostly at the crown surface; some deep, darker dabs fill the gaps.
        depth = np.where(r.random(n_crown) < 0.24, 0.15 + 0.5 * r.random(n_crown), 0.74 + 0.26 * r.random(n_crown) ** 0.5)
        if kind == 1:  # flame: narrower toward the top, pointed tip
            u[:, 1] = r.random(n_crown) * 2 - 1
            prof = np.clip(1 - (u[:, 1] + 1) / 2, 0, 1) ** 0.75 * 1.15
            prof = np.minimum(prof, 1.0)
            ring = r.normal(size=(n_crown, 2))
            ring /= np.linalg.norm(ring, axis=1, keepdims=True)
            off = np.stack([ring[:, 0] * prof * depth, u[:, 1], ring[:, 1] * prof * depth], 1) * radii
            nrm = np.stack([ring[:, 0], 0.25 * np.ones(n_crown), ring[:, 1]], 1)
        else:
            if kind == 0:  # umbrella: flat underside, domed top, a few clumps
                u[:, 1] = np.where(u[:, 1] < 0, u[:, 1] * 0.35, u[:, 1])
            off = u * depth[:, None] * radii
            nrm = u / radii * radii.mean()
        nrm /= np.linalg.norm(nrm, axis=1, keepdims=True)
        pos = top + off
        light = np.clip(nrm @ SUN, -1, 1) * 0.5 + 0.5
        v = 0.12 + 0.78 * light * (0.45 + 0.55 * depth) + r.normal(0, 0.08, n_crown)
        if kind == 1:
            # Flame tongues: light and dark bands spiralling up the cypress.
            phase = (seed % 97) * 0.37
            band = np.sin(np.arctan2(ring[:, 1], ring[:, 0]) * 3 + u[:, 1] * 4.5 + phase)
            v = 0.08 + 0.58 * light * (0.45 + 0.55 * depth) + r.normal(0, 0.06, n_crown)
            v += 0.22 * band * (depth > 0.72)
        col = ramp(v, RAMP) * (0.92 + 0.16 * r.random())
        acc = r.random(n_crown) < 0.13
        col[acc] = col[acc] * 0.45 + ACCENT[r.integers(0, len(ACCENT), acc.sum())] * 0.55 * (0.6 + 0.6 * light[acc, None])
        # Stroke directions: fans for pines, rising flames for cypresses.
        if kind == 0:
            d = np.stack([off[:, 0], -0.15 * np.abs(off[:, 2]) * 0 + off[:, 1] * 0.2, off[:, 2]], 1)
        elif kind == 1:
            tang = np.stack([-off[:, 2], np.zeros(n_crown), off[:, 0]], 1)
            d = np.array([0.0, 1.0, 0.0]) + tang * 0.9 * np.sin(off[:, 1] * 1.3 + seed % 7)[:, None]
        else:
            d = np.cross(nrm, r.normal(size=(n_crown, 3)))
        d = d / np.maximum(np.linalg.norm(d, axis=1, keepdims=True), 1e-4)
    if recs is None:
        lens = dab_len * sc ** 0.5 * (0.75 + 0.5 * r.random(n_crown))
        # Deep strokes are the crown's dark core: bigger, so the crown reads
        # as a solid mass instead of separate floating leaves.
        core = depth < 0.72
        lens[core] *= 1.75
        col[core] *= 0.78
        recs = [np.concatenate([pos, col, d, lens[:, None]], 1)]
        if kind == 1:
            recs.append(cypress_highlights(r, top, radii, sc, dab_len, seed))
    if n_trunk:
        tt = r.random(n_trunk)
        tp = np.stack([x + lean[0] * trunk_h * tt + r.normal(0, 0.06, n_trunk), gy + trunk_h * tt * 1.05, z + lean[1] * trunk_h * tt + r.normal(0, 0.06, n_trunk)], 1)
        side = r.normal(size=(n_trunk, 2))
        side /= np.linalg.norm(side, axis=1, keepdims=True)
        tp[:, 0] += side[:, 0] * 0.10 * sc
        tp[:, 2] += side[:, 1] * 0.10 * sc
        tl = np.clip(side @ SUN[[0, 2]] * 0.5 + 0.5, 0, 1)
        tc = ramp(0.15 + 0.8 * tl + r.normal(0, 0.06, n_trunk), BARK)
        td = np.tile([0.0, 1.0, 0.0], (n_trunk, 1)) + np.stack([lean[0] * np.ones(n_trunk), np.zeros(n_trunk), lean[1] * np.ones(n_trunk)], 1)
        td /= np.linalg.norm(td, axis=1, keepdims=True)
        # Negative length marks a narrow bark stroke for the dab shader.
        recs.append(np.concatenate([tp, tc, td, -(0.55 * sc ** 0.5) * np.ones((n_trunk, 1))], 1))
    # Wind sway weight per stroke (stored as the colour's alpha): 0 at the
    # trunk base, rising with height, more toward the crown's outer edge;
    # bark sways less than leaves.
    allpos = np.concatenate([q[:, 0:3] for q in recs])
    tree_h = max(allpos[:, 1].max() - gy, 0.5)
    reach = max(np.hypot(allpos[:, 0] - x, allpos[:, 2] - z).max(), 0.5)
    for q in range(len(recs)):
        rq = recs[q]
        hgt = np.clip((rq[:, 1] - gy) / tree_h, 0, 1)
        out = np.hypot(rq[:, 0] - x, rq[:, 2] - z) / reach
        w = np.clip(hgt ** 1.6 + 0.35 * out * hgt, 0, 1)
        w = np.where(rq[:, 9] < 0, w * 0.6, w)
        recs[q] = np.concatenate([rq, w[:, None]], 1)
    key = (int(np.floor((x + HALF) / 32)), int(np.floor((z + HALF) / 32)))
    chunks.setdefault(key, []).extend(recs)

buf = []
index = []
for key in sorted(chunks):
    rec = np.concatenate(chunks[key], 0)
    n = len(rec)
    m = np.zeros((n, 20), np.float32)
    m[:, 0] = 1; m[:, 5] = 1; m[:, 10] = 1
    m[:, 3] = rec[:, 0]; m[:, 7] = rec[:, 1]; m[:, 11] = rec[:, 2]
    m[:, 12:15] = np.clip(rec[:, 3:6], 0, 1); m[:, 15] = rec[:, 10]  # alpha = wind sway weight
    m[:, 16:19] = rec[:, 6:9]; m[:, 19] = rec[:, 9]
    buf.append(m)
    index.append((key[0], key[1], n))
np.concatenate(buf, 0).astype("<f4").tofile("voxel/maps/dabs.f32")
with open("voxel/maps/dabs_index.txt", "w") as f:
    f.write("# chunk_x chunk_z dab_count (records in dabs.f32 in this order; 20 floats each)\n")
    for k in index:
        f.write("%d %d %d\n" % k)
print("dabs", sum(k[2] for k in index), "chunks", len(index))

with open("voxel/maps/trees.txt", "w") as f:
    f.write("# x z kind(0 umbrella pine, 1 cypress, 2 bush) scale yaw seed\n")
    for t in trees:
        f.write("%.2f %.2f %d %.3f %.3f %d\n" % t)
print("trees", len(trees), "height %.1f..%.1f" % (hc.min(), hc.max()), "water %.2f" % WATER)
