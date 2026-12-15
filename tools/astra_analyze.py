#!/usr/bin/env python3
"""Astra investigation metrics for captures from tools/astra_capture.gd.

Diagnostic only. Measures, per screen row and per local block, how often
neighbouring low-resolution pixels change colour (a proxy for the density of
visible pixel fragmentation), separately across (x) and down (y) the screen.
Streak ratio = vertical changes / horizontal changes; long horizontal
stretched strokes give a high ratio. Footprint captures (diag=9) are decoded
to texels per pixel.
"""
import glob
import os
import sys

import numpy as np
from PIL import Image

THRESH = 0.025


def load(folder, limit=None):
    files = sorted(glob.glob(os.path.join(folder, "f*.png")))[:limit]
    return np.stack([np.asarray(Image.open(f).convert("RGB"), dtype=np.float32) / 255.0 for f in files])


def srgb_to_linear(v):
    return np.where(v <= 0.04045, v / 12.92, ((v + 0.055) / 1.055) ** 2.4)


def footprint(frames, srgb=True):
    """Decode diag=9 captures to log2 texels/pixel (across, down)."""
    v = srgb_to_linear(frames) if srgb else frames
    return (v[..., 0] - 0.5) * 8.0, (v[..., 1] - 0.5) * 8.0


def changes(frames):
    d_x = np.abs(np.diff(frames, axis=2)).max(axis=-1) > THRESH
    d_y = np.abs(np.diff(frames, axis=1)).max(axis=-1) > THRESH
    return d_x[:, :-1, :], d_y[:, :, :-1]


def row_profiles(frames, cols=None):
    cx, cy = changes(frames)
    if cols is not None:
        cx, cy = cx[..., cols], cy[..., cols]
    return cx.mean(axis=2), cy.mean(axis=2)


def block_map(frames, bh=6, bw=6):
    cx, cy = changes(frames)
    t, h, w = cx.shape
    h2, w2 = h // bh * bh, w // bw * bw
    fx = cx[:, :h2, :w2].reshape(t, h2 // bh, bh, w2 // bw, bw).mean(axis=(2, 4))
    fy = cy[:, :h2, :w2].reshape(t, h2 // bh, bh, w2 // bw, bw).mean(axis=(2, 4))
    return fx, fy


if __name__ == "__main__":
    for folder in sys.argv[1:]:
        f = load(folder)
        px, py = row_profiles(f)
        print(os.path.basename(folder), "frames", len(f))
        for r in range(90, f.shape[1] - 1, 6):
            print("  row %3d  across %.3f  down %.3f  sd_t %.3f" % (r, px[:, r].mean(), py[:, r].mean(), py[:, r].std()))


def zone_metrics(frames, r0=100, r1=176, block=6, tsmooth=5):
    """Zone-ness of local fragmentation density.

    temporal: std over time of each ground block's density after a short
    temporal average (so per-frame boil is suppressed and only sweeping zones
    remain); spatial: mean density step between neighbouring blocks.
    """
    sub = frames[:, r0:r1]
    fx, fy = block_map(sub, block, block)
    dens = fx + fy
    streak = np.log2((fy + 0.03) / (fx + 0.03))
    k = np.ones(tsmooth) / tsmooth
    def tavg(a):
        return np.apply_along_axis(lambda s: np.convolve(s, k, mode="valid"), 0, a)
    d_t, s_t = tavg(dens), tavg(streak)
    spatial = np.concatenate([np.abs(np.diff(d_t, axis=1)).ravel(), np.abs(np.diff(d_t, axis=2)).ravel()]).mean()
    spatial_streak = np.concatenate([np.abs(np.diff(s_t, axis=1)).ravel(), np.abs(np.diff(s_t, axis=2)).ravel()]).mean()
    return {
        "density": float(dens.mean()),
        "temporal_density_sd": float(d_t.std(axis=0).mean()),
        "temporal_streak_sd": float(s_t.std(axis=0).mean()),
        "spatial_density_step": float(spatial),
        "spatial_streak_step": float(spatial_streak),
    }


def flip_kymograph(frames, cols=slice(None), thresh=THRESH):
    """rows x time: fraction of pixels in each row whose colour changed since
    the previous frame. Travelling stripes = coherent moving change bands."""
    d = np.abs(np.diff(frames, axis=0)).max(axis=-1) > thresh
    return d[:, :, cols].mean(axis=2).T


def best_shift_mismatch(frames, cols, max_dy=5, max_dx=2, band=3, thresh=THRESH):
    """Per row: fraction of pixels that still differ after the best integer
    shift (searched per row band) between consecutive frames. Low = the
    region moved coherently (calm); high = it re-sampled new texels (intense)."""
    t, h, w, _ = frames.shape
    out = np.full((t - 1, h), np.nan)
    c0, c1 = cols.start, cols.stop
    for i in range(t - 1):
        a, b = frames[i], frames[i + 1]
        for r in range(0, h - max_dy - band):
            best = 1.0
            for dy in range(0, max_dy + 1):
                for dx in range(-max_dx, max_dx + 1):
                    pa = a[r:r + band, c0:c1]
                    pb = b[r + dy:r + dy + band, c0 + dx:c1 + dx]
                    m = (np.abs(pa - pb).max(-1) > thresh).mean()
                    best = min(best, m)
            out[i, r] = best
    return out
