//! Procedural brush-mask atlas: six genuinely different pigment marks,
//! generated once at start-up (no image assets).
//!
//! Each layer is 128 x 64: x runs along the stroke, y across it.
//! Channels: r = pigment coverage, g = bristle ridge (impasto highlight),
//! b = paint thickness, a = 1.

use crate::world::{noise3, smoothstep};
use glam::Vec3;

pub const W: usize = 128;
pub const H: usize = 64;
pub const LAYERS: usize = 6;

fn n2(x: f32, y: f32, s: f32) -> f32 {
    noise3(Vec3::new(x, y, s))
}

/// Coverage for a body with half-width profile `hw` around centreline `c`.
fn body(v: f32, c: f32, hw: f32, rag: f32) -> f32 {
    let d = (v - c).abs();
    smoothstep(hw + 0.02, hw - 0.08, d + rag)
}

fn bristles(u: f32, v: f32, seed: f32, density: f32) -> f32 {
    let wob = n2(u * 3.0, seed, 4.0) * 1.2;
    0.5 + 0.5 * n2(v * density + wob, u * 1.4, seed)
}

fn mask(layer: usize, u: f32, v: f32) -> [f32; 3] {
    let s = layer as f32 * 7.31;
    let rag = 0.07 * n2(u * 9.0, v * 3.0, s + 1.0);
    match layer {
        // 0: opaque oil, flat brush: rounded loaded start, dragging ragged tail
        0 => {
            let c = 0.06 * (u * 3.0 + 1.0).sin();
            let hw = 0.8 * smoothstep(0.0, 0.16, u).sqrt() * (1.0 - 0.3 * smoothstep(0.55, 1.0, u));
            let mut a = body(v, c, hw, rag);
            a *= smoothstep(0.995, 0.86 + 0.08 * n2(v * 6.0, 2.0, s), u);
            let br = bristles(u, v, s, 22.0);
            a *= 0.86 + 0.14 * br;
            [a, br, a * (0.7 + 0.3 * br)]
        }
        // 1: dry brush: bristle gaps open up as the paint runs out
        1 => {
            let c = 0.05 * (u * 2.0).sin();
            let hw = 0.86 * smoothstep(0.0, 0.1, u).sqrt();
            let mut a = body(v, c, hw, rag);
            let br = bristles(u, v, s, 26.0);
            let thr = 0.12 + 0.62 * u.powf(1.4);
            a *= smoothstep(thr - 0.07, thr + 0.07, br);
            a *= smoothstep(1.0, 0.9, u);
            [a, br, a * 0.6]
        }
        // 2: tapered comet: heavy start thinning to a point
        2 => {
            let c = 0.08 * (u * 2.5 + 0.5).sin();
            let hw = 0.82 * (1.0 - u).powf(0.75) * smoothstep(0.0, 0.08, u).sqrt();
            let mut a = body(v, c, hw, rag * 0.7);
            let br = bristles(u, v, s, 18.0);
            a *= 0.8 + 0.2 * br;
            [a, br, a * (1.0 - 0.6 * u)]
        }
        // 3: split / broken bristle: three ribbons diverging slightly
        3 => {
            let mut a: f32 = 0.0;
            for (k, off) in [-0.56f32, 0.0, 0.55].iter().enumerate() {
                let c = off * (0.85 + 0.25 * u) + 0.05 * (u * 4.0 + k as f32).sin();
                let hw = 0.27 * smoothstep(0.0, 0.12, u).sqrt() * (1.0 - 0.45 * u);
                let end = smoothstep(1.0, 0.75 + 0.2 * n2(k as f32 * 3.0, 1.0, s), u);
                a = a.max(body(v, c, hw, rag * 0.6) * end);
            }
            let br = bristles(u, v, s, 30.0);
            a *= 0.8 + 0.2 * br;
            [a, br, a * 0.8]
        }
        // 4: dab: a short loaded touch with a flattened, bristled edge
        4 => {
            let du = (u - 0.48) / 0.4;
            let e = (du * du + v * v * 0.95).sqrt() + 0.13 * n2(u * 7.0, v * 7.0, s) + 0.08 * (v * 2.0 + du).abs() * 0.5;
            let mut a = smoothstep(1.0, 0.86, e);
            let br = bristles(u, v, s, 16.0);
            a *= 0.85 + 0.15 * br;
            [a, br, a * (0.8 + 0.2 * (1.0 - e))]
        }
        // 5: hook: a curved, tapering sweep (sky currents, foliage curls)
        _ => {
            let c = 0.5 * (u * std::f32::consts::PI * 0.95).sin() - 0.25;
            let hw = 0.44 * (u * std::f32::consts::PI).sin().max(0.0).powf(0.55);
            let mut a = body(v, c, hw, rag * 0.6);
            let br = bristles(u, v - c, s, 20.0);
            a *= 0.82 + 0.18 * br;
            [a, br, a * 0.8]
        }
    }
}

/// Returns mip levels, each holding all layers (layer-major), RGBA8.
pub fn generate() -> Vec<(u32, u32, Vec<u8>)> {
    let mut levels: Vec<(u32, u32, Vec<f32>)> = Vec::new();
    let mut base = vec![0.0f32; W * H * LAYERS * 4];
    for l in 0..LAYERS {
        for y in 0..H {
            for x in 0..W {
                let u = (x as f32 + 0.5) / W as f32;
                let v = ((y as f32 + 0.5) / H as f32) * 2.0 - 1.0;
                let m = mask(l, u, v);
                let i = ((l * H + y) * W + x) * 4;
                base[i] = m[0].clamp(0.0, 1.0);
                base[i + 1] = m[1].clamp(0.0, 1.0);
                base[i + 2] = m[2].clamp(0.0, 1.0);
                base[i + 3] = 1.0;
            }
        }
    }
    levels.push((W as u32, H as u32, base));
    loop {
        let (w, h, prev) = levels.last().unwrap();
        if *w == 1 && *h == 1 {
            break;
        }
        let (w, h) = (*w as usize, *h as usize);
        let nw = (w / 2).max(1);
        let nh = (h / 2).max(1);
        let mut next = vec![0.0f32; nw * nh * LAYERS * 4];
        for l in 0..LAYERS {
            for y in 0..nh {
                for x in 0..nw {
                    for c in 0..4 {
                        let mut s = 0.0;
                        let mut k = 0.0;
                        for dy in 0..2 {
                            for dx in 0..2 {
                                let sx = (x * 2 + dx).min(w - 1);
                                let sy = (y * 2 + dy).min(h - 1);
                                s += prev[((l * h + sy) * w + sx) * 4 + c];
                                k += 1.0;
                            }
                        }
                        next[((l * nh + y) * nw + x) * 4 + c] = s / k;
                    }
                }
            }
        }
        levels.push((nw as u32, nh as u32, next));
    }
    levels
        .into_iter()
        .map(|(w, h, d)| (w, h, d.iter().map(|v| (v * 255.0 + 0.5) as u8).collect()))
        .collect()
}
