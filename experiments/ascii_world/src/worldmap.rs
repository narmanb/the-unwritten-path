//! The wider world around the home valley.
//!
//! A 4 km square of procedural terrain, baked once at start-up into a 2 m
//! heightmap for the GPU march. The home valley in the middle keeps its own
//! 0.4 m map; both are samples of the same `ground_height`, so they meet
//! without a seam.
//!
//! Layout (north is -z):
//! - north-north-west: a Rockies-style range. Glacial valleys with alpine
//!   lakes run up into it from the home valley; conifer and aspen forest up
//!   to a treeline, then rock, then snow.
//! - east: páramo. A high rolling plateau of tussock grass and frailejones
//!   with lagoons, and a snow-capped volcano on the horizon.
//! - elsewhere: foothills and a lake to the south. A ring of mountains closes
//!   the edge of the world.
//!
//! The same module places every tree and frailejón (CPU side, so the walker
//! collides with exactly what the GPU paints).

use crate::world::*;
use glam::{Vec2, Vec3};
use std::sync::OnceLock;

pub const EXT_HALF: f32 = 2048.0;
pub const WM_RES: usize = 2048;
/// slope bounds are kept at half resolution (4 m texels)
pub const SLOPE_RES: usize = 1024;
pub const MAX_LAKES: usize = 8;
/// the home heightmap is used inside this Chebyshev radius and blended out by HOME_BLEND1
pub const HOME_BLEND0: f32 = 92.0;
pub const HOME_BLEND1: f32 = 99.0;
/// slope-bound radii (m) of the world map's three channels
pub const WORLD_SLOPE_RADII: [f32; 3] = [10.0, 30.0, 100.0];
/// the slope texture's 4th channel: highest ground within this radius
pub const WORLD_MAXH_RADIUS: f32 = 200.0;

pub const VOLCANO: Vec2 = Vec2::new(1650.0, -180.0);
pub const TREELINE: f32 = 270.0;
pub const SNOWLINE: f32 = 430.0;

pub fn wm_cell() -> f32 {
    2.0 * EXT_HALF / (WM_RES - 1) as f32
}

/// 1 where the home map is used, 0 where the world map is (mirrored in WGSL)
pub fn home_w(x: f32, z: f32) -> f32 {
    1.0 - smoothstep(HOME_BLEND0, HOME_BLEND1, x.abs().max(z.abs()))
}

/// 2D gradient (Perlin) noise in about [-1, 1]. CPU only: the GPU never
/// evaluates the world terrain, it samples the baked map.
pub fn perlin2(x: f32, z: f32) -> f32 {
    let (ix, iz) = (x.floor(), z.floor());
    let (fx, fz) = (x - ix, z - iz);
    let (ix, iz) = (ix as i32, iz as i32);
    let grad = |a: i32, b: i32, dx: f32, dz: f32| {
        let h = hash3i(a, b, 77) >> 8;
        let ang = (h as f32 / 16_777_216.0) * std::f32::consts::TAU;
        ang.cos() * dx + ang.sin() * dz
    };
    let q = |t: f32| t * t * t * (t * (t * 6.0 - 15.0) + 10.0);
    let (u, v) = (q(fx), q(fz));
    let a = lerp(grad(ix, iz, fx, fz), grad(ix + 1, iz, fx - 1.0, fz), u);
    let b = lerp(grad(ix, iz + 1, fx, fz - 1.0), grad(ix + 1, iz + 1, fx - 1.0, fz - 1.0), u);
    lerp(a, b, v) * 1.414
}

/// Ridged multifractal on gradient noise: sharp ridge networks, roughly 0..1.
pub fn ridged(x: f32, z: f32, octaves: u32) -> f32 {
    let mut sum = 0.0;
    let mut amp = 0.5;
    let mut w = 1.0f32;
    let (mut px, mut pz) = (x, z);
    for _ in 0..octaves {
        let n = 1.0 - perlin2(px, pz).abs();
        let v = n * n * w;
        sum += v * amp;
        w = (v * 1.8).clamp(0.0, 1.0);
        amp *= 0.5;
        let (nx, nz) = (px * 1.6 - pz * 1.2, px * 1.2 + pz * 1.6); // rotate + scale by 2
        px = nx + 3.1;
        pz = nz - 1.3;
    }
    sum
}

/// Rockies and páramo weights from a noise-warped bearing.
pub fn zones(x: f32, z: f32) -> (f32, f32) {
    let r = (x * x + z * z).sqrt();
    let wx = x + 180.0 * fbm2(x / 900.0 + 11.0, z / 900.0 - 4.0, 2);
    let wz = z + 180.0 * fbm2(x / 900.0 - 7.0, z / 900.0 + 5.0, 2);
    let ang = wx.atan2(-wz); // 0 = north, + = east
    let rk_dir = smoothstep(1.75f32.cos(), 0.95f32.cos(), (ang + 0.45).cos());
    let pa_dir = smoothstep(1.25f32.cos(), 0.7f32.cos(), (ang - 1.65).cos());
    let rk = rk_dir * smoothstep(200.0, 650.0, r);
    let pa = pa_dir * smoothstep(120.0, 420.0, r) * (1.0 - rk);
    (rk, pa)
}

fn region_height(x: f32, z: f32) -> f32 {
    let r = (x * x + z * z).sqrt();
    let (rk, pa) = zones(x, z);
    let mut h = 20.0
        + 40.0 * fbm2(x / 520.0 + 1.3, z / 520.0 - 2.1, 3)
        + 14.0 * fbm2(x / 140.0 + 3.0, z / 140.0, 3)
        + 110.0 * smoothstep(400.0, 1400.0, r) * (0.5 + 0.5 * fbm2(x / 800.0, z / 800.0 + 9.0, 2));
    if pa > 0.0 {
        let out = (ridged(x / 300.0 + 5.0, z / 300.0, 4) - 0.62).max(0.0);
        let hp = 30.0
            + 150.0 * smoothstep(130.0, 560.0, r)
            + 20.0 * fbm2(x / 260.0, z / 260.0 + 3.0, 3)
            + 6.0 * fbm2(x / 70.0 + 2.0, z / 70.0, 2)
            + 70.0 * out;
        h = lerp(h, hp, pa);
    }
    if rk > 0.0 {
        let m = ridged(x / 700.0, z / 700.0, 6);
        // ridged noise has a median near 0.5: most peaks 450-650 m, a few higher
        let hr = 70.0 + 760.0 * m.powf(1.8) * smoothstep(250.0, 800.0, r);
        h = lerp(h, hr, rk);
    }
    // a volcano beyond the páramo
    let dv = (Vec2::new(x, z) - VOLCANO).length();
    if dv < 1250.0 {
        let mut vh = 900.0 * (1.0 - dv / 1250.0).powf(1.7);
        if dv < 110.0 {
            vh -= 45.0 * (1.0 - (dv / 110.0).powi(2));
        }
        h += vh * (1.0 + 0.04 * noise3(Vec3::new(x / 60.0, 2.0, z / 60.0)));
    }
    // mountains close the edge of the world (lower behind the volcano)
    // a rounded, wandering ring (a square one shows straight contour lines)
    let cheb = x.abs().max(z.abs());
    let rr = 0.55 * cheb + 0.45 * r + 120.0 * fbm2(x / 400.0 - 2.0, z / 400.0 + 6.0, 2);
    let ring = smoothstep(1300.0, 1850.0, rr);
    if ring > 0.0 {
        let pa_d = smoothstep(0.3, 0.8, pa);
        let rh = (380.0 + 500.0 * ridged(x / 520.0 + 9.0, z / 520.0, 5)) * (1.0 - 0.55 * pa_d);
        h = lerp(h, h.max(rh), ring);
    }
    h
}

struct Valley {
    pts: &'static [[f32; 2]],
    f0: f32,
    f1: f32,
    half: f32,
    /// sheer granite walls (a canyon) rather than a U-shaped glacial trough
    cliff: bool,
}

/// Glacial valleys: flat floors rising gently, steep U-shaped walls.
const VALLEYS: [Valley; 3] = [
    // north, from the castle's valley mouth up to an alpine lake under the peaks
    Valley { pts: &[[-30.0, -125.0], [-55.0, -300.0], [-110.0, -500.0], [-80.0, -700.0], [-70.0, -800.0]], f0: 16.0, f1: 150.0, half: 55.0, cliff: false },
    // north-west
    Valley { pts: &[[-125.0, -30.0], [-290.0, -120.0], [-480.0, -300.0], [-650.0, -450.0]], f0: 14.0, f1: 205.0, half: 60.0, cliff: false },
    // a high side valley branching off the north one: a canyon between sheer
    // walls several hundred metres high
    Valley { pts: &[[-110.0, -500.0], [-300.0, -760.0], [-450.0, -1040.0]], f0: 92.0, f1: 262.0, half: 45.0, cliff: true },
];

/// (distance to the polyline, arc length from its start, total length)
fn polyline_query(pts: &[[f32; 2]], q: Vec2) -> (f32, f32, f32) {
    let mut best = (f32::MAX, 0.0);
    let mut acc = 0.0;
    for w in pts.windows(2) {
        let a = Vec2::new(w[0][0], w[0][1]);
        let b = Vec2::new(w[1][0], w[1][1]);
        let ab = b - a;
        let len = ab.length();
        let t = ((q - a).dot(ab) / (len * len)).clamp(0.0, 1.0);
        let d = (q - (a + ab * t)).length();
        if d < best.0 {
            best = (d, acc + t * len);
        }
        acc += len;
    }
    (best.0, best.1, acc)
}

#[derive(Clone, Copy, Debug)]
pub struct Lake {
    pub c: Vec2,
    pub r: f32,
    pub level: f32,
}

impl Lake {
    /// wobbly shoreline radius at this bearing
    fn shore_r(&self, q: Vec2) -> f32 {
        let d = q - self.c;
        let a = d.y.atan2(d.x);
        self.r * (1.0 + 0.16 * noise3(Vec3::new(a.cos() * 1.7 + self.c.x * 0.01, a.sin() * 1.7, 4.0)))
    }
    /// the shader treats ground below `level` within this radius as lake
    pub fn reach(&self) -> f32 {
        self.r * 1.19
    }
}

const LAKE_SITES: [(f32, f32, f32); 7] = [
    (-70.0, -800.0, 75.0),   // alpine lake at the head of the north valley
    (-650.0, -450.0, 85.0),  // north-west valley
    (-450.0, -1040.0, 58.0), // high side valley, at the treeline
    (720.0, 140.0, 55.0),    // páramo lagoons
    (960.0, -260.0, 48.0),
    (1180.0, 320.0, 62.0),
    (200.0, 640.0, 95.0), // foothill lake to the south
];

pub fn lakes() -> &'static [Lake] {
    static L: OnceLock<Vec<Lake>> = OnceLock::new();
    L.get_or_init(|| {
        LAKE_SITES
            .iter()
            .map(|&(x, z, r)| {
                // the water rises to just below the lowest point of the rim
                // around it (not to the centre's ground, which may be a rise)
                let c = Vec2::new(x, z);
                // (a moraine dams the last few metres where the rim dips)
                let centre = ground_before_lakes(x, z);
                let mut rim = f32::MAX;
                for k in 0..48 {
                    let a = k as f32 / 48.0 * std::f32::consts::TAU;
                    let q = c + Vec2::new(a.cos(), a.sin()) * r * 1.3;
                    rim = rim.min(ground_before_lakes(q.x, q.y) - 1.0);
                }
                let h = rim.max(centre - 25.0).min(centre + 4.0);
                Lake { c, r, level: (h * 4.0).floor() / 4.0 }
            })
            .collect()
    })
}

/// valleys meander a little: they are carved around this warped point
fn valley_q(x: f32, z: f32) -> Vec2 {
    Vec2::new(x + 28.0 * fbm2(x / 160.0, z / 160.0 - 4.0, 2), z + 28.0 * fbm2(x / 160.0 + 6.0, z / 160.0, 2))
}

/// 1 on a valley's floor, falling to 0 up its walls
fn valley_floor(x: f32, z: f32) -> f32 {
    let q = valley_q(x, z);
    let mut m = 0.0f32;
    for v in VALLEYS.iter() {
        let (d, s, _) = polyline_query(v.pts, q);
        m = m.max(smoothstep(v.half + 25.0, v.half - 15.0, d) * smoothstep(0.0, 70.0, s + 35.0));
    }
    m
}

pub fn ground_before_lakes(x: f32, z: f32) -> f32 {
    // round blends (a square one shows); the home map samples this same
    // function, so home and world agree wherever they overlap
    let r = (x * x + z * z).sqrt();
    let t = smoothstep(96.0, 175.0, r);
    let mut h = if t < 1.0 { height_base(x, z, true) + cliff_add(x, z) } else { 0.0 };
    if t > 0.0 {
        h = lerp(h, region_height(x, z), t);
    }
    let carve = smoothstep(100.0, 140.0, r);
    if carve > 0.0 {
        // valleys meander a little
        let q = valley_q(x, z);
        for v in VALLEYS.iter() {
            let (d, s, len) = polyline_query(v.pts, q);
            if d > v.half + 260.0 {
                continue;
            }
            let floor = lerp(v.f0, v.f1, s / len) + 2.5 * fbm2(x / 90.0, z / 90.0 + 7.0, 2);
            // a U-shaped glacial valley: walls steepen with height
            let x = (d - v.half).max(0.0);
            let wall = if v.cliff { floor + x.powf(1.35) * 0.55 } else { floor + 0.35 * x + 0.0022 * x * x };
            let w = carve * smoothstep(0.0, 70.0, s + 35.0);
            h = lerp(h, smin(h, wall, 10.0), w);
        }
    }
    h
}

/// The ground everywhere (no path, no home lake): the home map adds those.
pub fn ground_height(x: f32, z: f32) -> f32 {
    let mut h = ground_before_lakes(x, z);
    let q = Vec2::new(x, z);
    for l in lakes() {
        let d = (q - l.c).length();
        let berm_r = l.r * 1.25;
        if d > berm_r + 300.0 {
            continue;
        }
        let sr = l.shore_r(q);
        // a basin: the lake bed, then banks rising away from the shore
        let x = (d - sr).max(0.0);
        let bed = if d < sr { l.level - 0.4 - 6.0 * (1.0 - (d / sr).powi(2)) } else { l.level - 0.4 + 0.5 * x + 0.004 * x * x };
        h = smin(h, bed, 4.0);
        if d >= sr {
            // a moraine keeps the water in all round (past the reach the
            // shader looks for it), then falls away like a dam's outer face
            let xb = (d - berm_r).max(0.0);
            let berm = l.level + 0.8 - 0.42 * xb - 0.01 * xb * xb;
            h = -smin(-h, -berm, 3.0);
        }
    }
    h
}

/// Frailejones grow in loose colonies across the páramo.
pub fn frailejon_patch(x: f32, z: f32) -> f32 {
    smoothstep(-0.25, 0.2, fbm2(x / 120.0 - 3.0, z / 120.0 + 8.0, 2))
}

/// (conifer, aspen, páramo) in 0..1 for a point of ground: tree densities, and
/// the páramo's grassland (which colours the ground; frailejones grow on it in
/// colonies, see `frailejon_patch`).
pub fn densities(x: f32, z: f32, h: f32, ny: f32) -> [f32; 3] {
    let cheb = x.abs().max(z.abs());
    let away = smoothstep(105.0, 160.0, cheb);
    if away <= 0.0 {
        return [0.0; 3];
    }
    let (rk, pa) = zones(x, z);
    let q = Vec2::new(x, z);
    for l in lakes() {
        if (q - l.c).length() < l.reach() && h < l.level + 0.5 {
            return [0.0; 3];
        }
    }
    let wild = (1.0 - pa) * (0.35 + 0.65 * rk.max(0.0));
    let tl = TREELINE + 25.0 * noise3(Vec3::new(x / 90.0, 3.0, z / 90.0));
    let f = fbm2(x / 230.0 + 21.0, z / 230.0, 3) + 0.25 * fbm2(x / 60.0, z / 60.0 - 5.0, 2);
    let alt = smoothstep(18.0, 45.0, h) * (1.0 - smoothstep(tl - 45.0, tl, h));
    let flat = smoothstep(0.62, 0.78, ny);
    let mut conifer = smoothstep(-0.02, 0.2, f) * alt * wild * flat * away;
    let fa = fbm2(x / 180.0 + 40.0, z / 180.0 - 13.0, 3);
    let alt_a = smoothstep(12.0, 30.0, h) * (1.0 - smoothstep(150.0, 200.0, h));
    let mut aspen = smoothstep(0.08, 0.26, fa) * alt_a * wild * smoothstep(0.75, 0.88, ny) * away * (1.0 - 0.8 * conifer);
    conifer *= 1.0 - 0.5 * aspen;
    // valley floors are open meadow, with a few groves; the forest climbs the walls
    let vf = valley_floor(x, z);
    if vf > 0.0 {
        let grove = smoothstep(0.25, 0.5, fbm2(x / 70.0 + 9.0, z / 70.0 - 2.0, 2));
        conifer *= 1.0 - vf * (1.0 - 0.6 * grove);
        aspen *= 1.0 - 0.7 * vf * (1.0 - grove);
    }
    let paramo = pa * smoothstep(90.0, 130.0, h) * (1.0 - smoothstep(560.0, 620.0, h)) * smoothstep(0.7, 0.85, ny);
    [conifer.clamp(0.0, 1.0), aspen.clamp(0.0, 1.0), paramo.clamp(0.0, 1.0)]
}

/// Steepest slope from each texel to its four neighbours (bilinear surface bound).
pub fn raw_slopes(h: &[f32], n: usize, cell: f32) -> Vec<f32> {
    let mut s = vec![0.0f32; n * n];
    for j in 0..n {
        for i in 0..n {
            let c = h[j * n + i];
            let mut m = 0.0f32;
            if i + 1 < n {
                m = m.max((h[j * n + i + 1] - c).abs());
            }
            if i > 0 {
                m = m.max((h[j * n + i - 1] - c).abs());
            }
            if j + 1 < n {
                m = m.max((h[(j + 1) * n + i] - c).abs());
            }
            if j > 0 {
                m = m.max((h[(j - 1) * n + i] - c).abs());
            }
            s[j * n + i] = m / cell * std::f32::consts::SQRT_2;
        }
    }
    s
}

/// Separable square max filter of radius `r` texels (the square contains the disc).
pub fn max_filter(s: &[f32], n: usize, r: usize) -> Vec<f32> {
    let r = r as isize;
    let tmp: Vec<f32> = par_rows(n, |j, row: &mut [f32]| {
        for (i, v) in row.iter_mut().enumerate() {
            let mut m = 0.0f32;
            for k in -r..=r {
                let ii = (i as isize + k).clamp(0, n as isize - 1) as usize;
                m = m.max(s[j * n + ii]);
            }
            *v = m;
        }
    });
    let tmp = &tmp;
    par_rows(n, |j, row: &mut [f32]| {
        for (i, v) in row.iter_mut().enumerate() {
            let mut m = 0.0f32;
            for k in -r..=r {
                let jj = (j as isize + k).clamp(0, n as isize - 1) as usize;
                m = m.max(tmp[jj * n + i]);
            }
            *v = m;
        }
    })
}

/// Run `f(row)` for every row in parallel; rows are independent.
fn par_rows<T: Send + Default + Clone>(n: usize, f: impl Fn(usize, &mut [T]) + Sync) -> Vec<T> {
    let mut out = vec![T::default(); n * n];
    let threads = std::thread::available_parallelism().map(|v| v.get()).unwrap_or(4).clamp(1, 16);
    let rows_per = n.div_ceil(threads * 8);
    std::thread::scope(|sc| {
        let f = &f;
        let mut chunks: Vec<(usize, &mut [T])> = out.chunks_mut(rows_per * n).enumerate().collect();
        // hand the chunks out round-robin to `threads` workers
        let mut buckets: Vec<Vec<(usize, &mut [T])>> = (0..threads).map(|_| Vec::new()).collect();
        for (k, c) in chunks.drain(..).enumerate() {
            buckets[k % threads].push(c);
        }
        for b in buckets {
            sc.spawn(move || {
                for (ci, chunk) in b {
                    for (r, row) in chunk.chunks_mut(n).enumerate() {
                        f(ci * rows_per + r, row);
                    }
                }
            });
        }
    });
    out
}

#[derive(Clone, Copy, Debug)]
pub struct Flora {
    pub pos: Vec3,
    pub height: f32,
    /// 0 conifer, 1 aspen, 2 frailejón
    pub kind: u8,
    pub seed: f32,
    pub trunk_r: f32,
}

pub const FLORA_BUCKET: f32 = 64.0;
pub const FLORA_BUCKETS: usize = 64; // 64 x 64 m buckets over the 4 km square

pub struct WorldMap {
    pub heights: Vec<f32>,
    /// unit normal x, z per texel
    pub normals: Vec<[f32; 2]>,
    /// conifer, aspen, páramo, meadow variation (0..255)
    pub aux: Vec<[u8; 4]>,
    /// slope bounds at SLOPE_RES for WORLD_SLOPE_RADII, then the highest
    /// ground within WORLD_MAXH_RADIUS
    pub slopes: Vec<[f32; 4]>,
    pub flora: Vec<Vec<Flora>>,
    pub flora_count: usize,
}

impl WorldMap {
    pub fn generate(home: &Terrain) -> Self {
        let t0 = std::time::Instant::now();
        let lap = |what: &str| log::info!("world map: {what} at {:?}", t0.elapsed());
        let n = WM_RES;
        let cell = wm_cell();
        let _ = lakes();
        let heights: Vec<f32> = par_rows(n, |j, row: &mut [f32]| {
            let z = -EXT_HALF + j as f32 * cell;
            for (i, v) in row.iter_mut().enumerate() {
                *v = ground_height(-EXT_HALF + i as f32 * cell, z);
            }
        });
        let hs = &heights;
        lap("heights");
        let normals: Vec<[f32; 2]> = par_rows(n, |j, row: &mut [[f32; 2]]| {
            for (i, v) in row.iter_mut().enumerate() {
                let h = |a: usize, b: usize| hs[b.min(n - 1) * n + a.min(n - 1)];
                let dx = (h(i + 1, j) - h(i.saturating_sub(1), j)) / (2.0 * cell);
                let dz = (h(i, j + 1) - h(i, j.saturating_sub(1))) / (2.0 * cell);
                let nn = Vec3::new(-dx, 1.0, -dz).normalize();
                *v = [nn.x, nn.z];
            }
        });
        let ns = &normals;
        let aux: Vec<[u8; 4]> = par_rows(n, |j, row: &mut [[u8; 4]]| {
            let z = -EXT_HALF + j as f32 * cell;
            for (i, v) in row.iter_mut().enumerate() {
                let x = -EXT_HALF + i as f32 * cell;
                let nn = ns[j * n + i];
                let ny = (1.0 - nn[0] * nn[0] - nn[1] * nn[1]).max(0.0).sqrt();
                let d = densities(x, z, hs[j * n + i], ny);
                let meadow = fbm2(x * 0.045 - 7.0, z * 0.045 + 2.0, 3) * 0.5 + 0.5;
                let q = |f: f32| (f.clamp(0.0, 1.0) * 255.0).round() as u8;
                *v = [q(d[0]), q(d[1]), q(d[2]), q(meadow)];
            }
        });

        // slope bounds: the world map's own slopes, raised to the home map's
        // (finer, steeper) slopes inside the home square, then 2x2 max
        // downsampled to 4 m texels and max filtered at three radii
        lap("normals, biomes");
        let mut raw = raw_slopes(&heights, n, cell);
        let hn = HM_RES;
        let hraw = raw_slopes(&home.heights, hn, 2.0 * WORLD_HALF / (hn - 1) as f32);
        for j in 0..hn {
            for i in 0..hn {
                let (x, z) = texel_world(i, j);
                let wi = (((x + EXT_HALF) / cell).round() as usize).min(n - 1);
                let wj = (((z + EXT_HALF) / cell).round() as usize).min(n - 1);
                // a home texel touches up to the 2x2 world texels around it
                for (a, b) in [(0, 0), (1, 0), (0, 1), (1, 1)] {
                    let ii = (wi + a).saturating_sub(1).min(n - 1);
                    let jj = (wj + b).saturating_sub(1).min(n - 1);
                    let k = jj * n + ii;
                    raw[k] = raw[k].max(hraw[j * hn + i]);
                }
                let k = wj * n + wi;
                raw[k] = raw[k].max(hraw[j * hn + i]);
            }
        }
        let sn = SLOPE_RES;
        let mut half = vec![0.0f32; sn * sn];
        for j in 0..sn {
            for i in 0..sn {
                let mut m = 0.0f32;
                for (a, b) in [(0, 0), (1, 0), (0, 1), (1, 1)] {
                    m = m.max(raw[(2 * j + b) * n + 2 * i + a]);
                }
                // neighbours too: the half-res texel centre sits between them
                for (a, b) in [(-1i32, 0i32), (2, 0), (0, -1), (0, 2)] {
                    let ii = (2 * i as i32 + a).clamp(0, n as i32 - 1) as usize;
                    let jj = (2 * j as i32 + b).clamp(0, n as i32 - 1) as usize;
                    m = m.max(raw[jj * n + ii]);
                }
                half[j * sn + i] = m;
            }
        }
        let scell = 2.0 * EXT_HALF / (sn - 1) as f32;
        let filt: Vec<Vec<f32>> = WORLD_SLOPE_RADII.iter().map(|r| max_filter(&half, sn, (r / scell).ceil() as usize + 1)).collect();
        // highest ground nearby (rays above it can stride far)
        let mut hhalf = vec![0.0f32; sn * sn];
        for j in 0..sn {
            for i in 0..sn {
                let mut m = f32::MIN;
                for b in -1i32..=2 {
                    for a in -1i32..=2 {
                        let ii = (2 * i as i32 + a).clamp(0, n as i32 - 1) as usize;
                        let jj = (2 * j as i32 + b).clamp(0, n as i32 - 1) as usize;
                        m = m.max(heights[jj * n + ii]);
                    }
                }
                hhalf[j * sn + i] = m;
            }
        }
        let maxh = max_filter(&hhalf, sn, (WORLD_MAXH_RADIUS / scell).ceil() as usize + 1);
        let slopes = (0..sn * sn).map(|k| [filt[0][k], filt[1][k], filt[2][k], maxh[k] + 1.0]).collect();

        let mut map = Self { heights, normals, aux, slopes, flora: Vec::new(), flora_count: 0 };
        lap("slope bounds");
        map.place_flora();
        lap("flora");
        map
    }

    fn texel_f(&self, x: f32, z: f32) -> (usize, usize, f32, f32) {
        let n = WM_RES;
        let cell = wm_cell();
        let fx = ((x + EXT_HALF) / cell).clamp(0.0, (n - 1) as f32 - 0.001);
        let fz = ((z + EXT_HALF) / cell).clamp(0.0, (n - 1) as f32 - 0.001);
        (fx as usize, fz as usize, fx.fract(), fz.fract())
    }

    pub fn height(&self, x: f32, z: f32) -> f32 {
        let (i, j, tx, tz) = self.texel_f(x, z);
        let n = WM_RES;
        let h = |a: usize, b: usize| self.heights[b * n + a];
        lerp(lerp(h(i, j), h(i + 1, j), tx), lerp(h(i, j + 1), h(i + 1, j + 1), tx), tz)
    }

    pub fn normal(&self, x: f32, z: f32) -> Vec3 {
        let (i, j, tx, tz) = self.texel_f(x, z);
        let n = WM_RES;
        let g = |a: usize, b: usize| Vec2::from(self.normals[b * n + a]);
        let v = g(i, j).lerp(g(i + 1, j), tx).lerp(g(i, j + 1).lerp(g(i + 1, j + 1), tx), tz);
        Vec3::new(v.x, (1.0 - v.length_squared()).max(0.0).sqrt(), v.y).normalize()
    }

    /// nearest-texel densities (conifer, aspen, páramo) in 0..1
    pub fn aux_at(&self, x: f32, z: f32) -> [f32; 4] {
        let (i, j, tx, tz) = self.texel_f(x, z);
        let a = self.aux[(j + (tz > 0.5) as usize) * WM_RES + i + (tx > 0.5) as usize];
        a.map(|v| v as f32 / 255.0)
    }

    fn place_flora(&mut self) {
        let nb = FLORA_BUCKETS;
        let mut buckets: Vec<Vec<Flora>> = (0..nb * nb).map(|_| Vec::new()).collect();
        let mut count = 0;
        let mut put = |f: Flora, buckets: &mut Vec<Vec<Flora>>| {
            let bi = (((f.pos.x + EXT_HALF) / FLORA_BUCKET) as usize).min(nb - 1);
            let bj = (((f.pos.z + EXT_HALF) / FLORA_BUCKET) as usize).min(nb - 1);
            buckets[bj * nb + bi].push(f);
            count += 1;
        };
        // trees on a 4 m grid, frailejones on a 3 m grid
        for (cell, kinds, salt) in [(4.0f32, [0u8, 1], 911i32), (3.0, [2, 2], 3307)] {
            let cells = (2.0 * (EXT_HALF - 60.0) / cell) as i32;
            for cj in 0..cells {
                for ci in 0..cells {
                    let h0 = hash3i(ci, cj, salt);
                    let r0 = hash_f(h0);
                    let r1 = hash_f(pcg(h0 + 1));
                    let r2 = hash_f(pcg(h0 + 2));
                    let r3 = hash_f(pcg(h0 + 3));
                    let x = -(EXT_HALF - 60.0) + (ci as f32 + 0.15 + 0.7 * r1) * cell;
                    let z = -(EXT_HALF - 60.0) + (cj as f32 + 0.15 + 0.7 * r2) * cell;
                    if x.abs().max(z.abs()) < 106.0 {
                        continue;
                    }
                    let a = self.aux_at(x, z);
                    let kind = if kinds[0] == 2 {
                        if r0 < a[2] * frailejon_patch(x, z) * 0.42 {
                            2
                        } else {
                            continue;
                        }
                    } else if r0 < a[0] * 0.8 {
                        0
                    } else if r0 < a[0] * 0.8 + a[1] * 0.75 {
                        1
                    } else {
                        continue;
                    };
                    let y = self.height(x, z);
                    let (height, trunk_r) = match kind {
                        0 => (lerp(9.0, 21.0, r3) * (1.0 - 0.45 * smoothstep(TREELINE - 90.0, TREELINE, y)), 0.28),
                        1 => (lerp(8.0, 14.0, r3), 0.17),
                        _ => (lerp(0.9, 2.8, r3 * r3), 0.16),
                    };
                    put(Flora { pos: Vec3::new(x, y, z), height, kind, seed: hash_f(pcg(h0 + 4)), trunk_r }, &mut buckets);
                }
            }
        }
        self.flora = buckets;
        self.flora_count = count;
    }

    /// every plant whose bucket lies within `radius` of `c`
    pub fn flora_near(&self, c: Vec2, radius: f32, mut f: impl FnMut(&Flora)) {
        let nb = FLORA_BUCKETS as i32;
        let lo = ((c - Vec2::splat(radius) + EXT_HALF) / FLORA_BUCKET).floor();
        let hi = ((c + Vec2::splat(radius) + EXT_HALF) / FLORA_BUCKET).floor();
        for bj in (lo.y as i32).max(0)..=(hi.y as i32).min(nb - 1) {
            for bi in (lo.x as i32).max(0)..=(hi.x as i32).min(nb - 1) {
                for p in &self.flora[(bj * nb + bi) as usize] {
                    f(p);
                }
            }
        }
    }
}
