//! Scene description shared by the CPU (collision, stroke placement) and the
//! GPU (the same shapes are mirrored in `shaders/common.wgsl`).
//!
//! Nothing here is a mesh: terrain is a height function baked into a small
//! texture, everything else is a signed distance function (SDF).

use glam::{Vec2, Vec3};

pub const WORLD_HALF: f32 = 100.0;
pub const HM_RES: usize = 512;
pub const WATER_Y: f32 = 0.0;
pub const EYE_HEIGHT: f32 = 1.62;

pub const MAT_SKY: f32 = 0.0;
pub const MAT_GRASS: f32 = 1.0;
pub const MAT_PATH: f32 = 2.0;
pub const MAT_WATER: f32 = 3.0;
pub const MAT_FOLIAGE: f32 = 4.0;
pub const MAT_BARK: f32 = 5.0;
pub const MAT_ARCH: f32 = 6.0;
pub const MAT_CASTLE: f32 = 7.0;
pub const MAT_MONOLITH: f32 = 8.0;
pub const MAT_ISLAND: f32 = 9.0;
pub const MAT_ROOF: f32 = 11.0;
pub const MAT_ROCK: f32 = 12.0;
pub const MAT_BUSH: f32 = 13.0;
pub const MAT_FLOWER: f32 = 14.0;

/// The escarpment: a raised plateau west of the path whose eastern edge is a
/// sheer, ledged rock face running from CLIFF_A to CLIFF_B. At its ends it
/// relaxes into grassy slopes. It is part of the terrain height itself.
pub const CLIFF_A: Vec2 = Vec2::new(-25.0, -2.0);
pub const CLIFF_B: Vec2 = Vec2::new(-33.0, 44.0);
/// bushes + boulders sent to the GPU
pub const MAX_PROPS: usize = 48;

pub const LAKE_CENTER: Vec2 = Vec2::new(34.0, -4.0);
pub const LAKE_RADII: Vec2 = Vec2::new(16.0, 10.0);
pub const LAKE_ANGLE: f32 = 0.3;

pub const ARCH_XZ: Vec2 = Vec2::new(1.0, -46.0);
pub const ARCH_MAJOR: f32 = 5.4;
pub const ARCH_MINOR: f32 = 0.85;
pub const MONO_XZ: Vec2 = Vec2::new(-36.0, -22.0);
pub const CASTLE_XZ: Vec2 = Vec2::new(-14.0, -84.0);
pub const ISLAND: Vec3 = Vec3::new(40.0, 17.0, -42.0);

const PATH_POINTS: [[f32; 2]; 12] = [
    [8.0, 66.0],
    [5.0, 50.0],
    [-3.0, 38.0],
    [-5.0, 26.0],
    [0.0, 14.0],
    [9.0, 4.0],
    [12.0, -8.0],
    [8.0, -22.0],
    [2.0, -34.0],
    [1.0, -46.0],
    [-3.0, -58.0],
    [-13.0, -70.0],
];

// ---------------------------------------------------------------- hashing / noise

#[inline]
pub fn pcg(v: u32) -> u32 {
    let state = v.wrapping_mul(747_796_405).wrapping_add(2_891_336_453);
    let word = ((state >> ((state >> 28) + 4)) ^ state).wrapping_mul(277_803_737);
    (word >> 22) ^ word
}

#[inline]
pub fn hash3i(x: i32, y: i32, z: i32) -> u32 {
    pcg((x as u32) ^ pcg((y as u32) ^ pcg(z as u32)))
}

#[inline]
pub fn hash_f(h: u32) -> f32 {
    (h >> 8) as f32 / 16_777_216.0
}

fn fade(t: f32) -> f32 {
    t * t * (3.0 - 2.0 * t)
}

/// Value noise in [-1, 1]; identical formula in WGSL (`noise3`).
pub fn noise3(p: Vec3) -> f32 {
    let i = p.floor();
    let f = p - i;
    let (ix, iy, iz) = (i.x as i32, i.y as i32, i.z as i32);
    let u = Vec3::new(fade(f.x), fade(f.y), fade(f.z));
    let c = |dx: i32, dy: i32, dz: i32| hash_f(hash3i(ix + dx, iy + dy, iz + dz));
    let x00 = lerp(c(0, 0, 0), c(1, 0, 0), u.x);
    let x10 = lerp(c(0, 1, 0), c(1, 1, 0), u.x);
    let x01 = lerp(c(0, 0, 1), c(1, 0, 1), u.x);
    let x11 = lerp(c(0, 1, 1), c(1, 1, 1), u.x);
    let y0 = lerp(x00, x10, u.y);
    let y1 = lerp(x01, x11, u.y);
    lerp(y0, y1, u.z) * 2.0 - 1.0
}

pub fn fbm2(x: f32, z: f32, octaves: u32) -> f32 {
    let mut a = 0.5;
    let mut s = 0.0;
    let mut p = Vec3::new(x, 0.37, z);
    for _ in 0..octaves {
        s += a * noise3(p);
        p = Vec3::new(p.x * 2.03 + 1.7, p.y + 0.61, p.z * 2.03 - 2.3);
        a *= 0.5;
    }
    s
}

#[inline]
pub fn lerp(a: f32, b: f32, t: f32) -> f32 {
    a + (b - a) * t
}

pub fn smoothstep(e0: f32, e1: f32, x: f32) -> f32 {
    let t = ((x - e0) / (e1 - e0)).clamp(0.0, 1.0);
    t * t * (3.0 - 2.0 * t)
}

pub(crate) fn smin(a: f32, b: f32, k: f32) -> f32 {
    let h = (0.5 + 0.5 * (b - a) / k).clamp(0.0, 1.0);
    lerp(b, a, h) - k * h * (1.0 - h)
}

// ---------------------------------------------------------------- path & lake

pub struct PathLine {
    pts: Vec<Vec2>,
}

impl PathLine {
    pub fn new() -> Self {
        let p: Vec<Vec2> = PATH_POINTS.iter().map(|a| Vec2::new(a[0], a[1])).collect();
        let mut pts = Vec::new();
        for i in 0..p.len() - 1 {
            let p0 = p[i.saturating_sub(1)];
            let p1 = p[i];
            let p2 = p[i + 1];
            let p3 = p[(i + 2).min(p.len() - 1)];
            for s in 0..24 {
                let t = s as f32 / 24.0;
                let t2 = t * t;
                let t3 = t2 * t;
                let q = 0.5
                    * ((2.0 * p1)
                        + (-p0 + p2) * t
                        + (2.0 * p0 - 5.0 * p1 + 4.0 * p2 - p3) * t2
                        + (-p0 + 3.0 * p1 - 3.0 * p2 + p3) * t3);
                pts.push(q);
            }
        }
        pts.push(*p.last().unwrap());
        Self { pts }
    }

    /// (distance, unit tangent, arc parameter 0..1)
    pub fn query(&self, q: Vec2) -> (f32, Vec2, f32) {
        let mut best = (f32::MAX, Vec2::X, 0.0);
        let n = self.pts.len() - 1;
        for i in 0..n {
            let a = self.pts[i];
            let b = self.pts[i + 1];
            let ab = b - a;
            let t = ((q - a).dot(ab) / ab.length_squared()).clamp(0.0, 1.0);
            let d = (q - (a + ab * t)).length();
            if d < best.0 {
                best = (d, ab.normalize(), (i as f32 + t) / n as f32);
            }
        }
        best
    }

    pub fn length(&self) -> f32 {
        self.pts.windows(2).map(|w| (w[1] - w[0]).length()).sum()
    }

    pub fn point(&self, s: f32) -> Vec2 {
        let n = self.pts.len() - 1;
        let f = (s.clamp(0.0, 1.0) * n as f32).min(n as f32 - 0.0001);
        let i = f as usize;
        self.pts[i].lerp(self.pts[i + 1], f - i as f32)
    }
}

pub fn lake_r(x: f32, z: f32) -> f32 {
    let d = Vec2::new(x, z) - LAKE_CENTER;
    let (s, c) = LAKE_ANGLE.sin_cos();
    let r = Vec2::new(c * d.x + s * d.y, -s * d.x + c * d.y);
    let q = r / LAKE_RADII;
    q.length() + 0.07 * fbm2(x * 0.11 + 9.0, z * 0.11, 2)
}

// ---------------------------------------------------------------- terrain

pub(crate) fn height_base(x: f32, z: f32, detail: bool) -> f32 {
    let r = (x * x + z * z).sqrt();
    let mut h = 1.1 + 1.7 * fbm2(x * 0.021 + 3.1, z * 0.021 - 1.7, 4);
    if detail {
        h += 0.32 * fbm2(x * 0.09, z * 0.09, 3);
    }
    let dir = Vec2::new(x, z) / r.max(1e-3);
    // rim hills, low to the east so a true horizon shows there
    let east = smoothstep(0.25, 0.9, dir.x) * smoothstep(-0.7, 0.2, -dir.y.abs() + 0.55);
    let rim_h = (8.0 + 7.0 * fbm2(dir.x * 2.3 + 5.0, dir.y * 2.3 - 3.0, 3)) * (1.0 - 1.15 * east);
    h += smoothstep(56.0, 94.0, r) * rim_h;
    // a hill under the castle with a flat top for it to stand on
    let dc = Vec2::new(x, z) - CASTLE_XZ;
    h += 8.0 * (-dc.length_squared() / 1100.0).exp();
    // a long skirt, so the path can climb to the gate
    let flat = smoothstep(48.0, 19.0, dc.length());
    if flat > 0.0 {
        h = lerp(h, castle_plateau(), flat);
    }
    h
}

fn castle_plateau() -> f32 {
    let (x, z) = (CASTLE_XZ.x, CASTLE_XZ.y);
    let r = (x * x + z * z).sqrt();
    let dir = Vec2::new(x, z) / r;
    let east = smoothstep(0.25, 0.9, dir.x) * smoothstep(-0.7, 0.2, -dir.y.abs() + 0.55);
    let rim_h = (8.0 + 7.0 * fbm2(dir.x * 2.3 + 5.0, dir.y * 2.3 - 3.0, 3)) * (1.0 - 1.15 * east);
    1.1 + 1.7 * fbm2(x * 0.021 + 3.1, z * 0.021 - 1.7, 4) + smoothstep(56.0, 94.0, r) * rim_h + 8.0
}

pub fn terrain_height_raw(path: &PathLine, x: f32, z: f32) -> (f32, f32, Vec2) {
    // the same ground the wider world uses (inside the home square it is
    // height_base + cliff), plus the path and the lake
    let mut h = crate::worldmap::ground_height(x, z);
    let (pd, tan, _) = path.query(Vec2::new(x, z));
    let w = smoothstep(2.9, 1.1, pd);
    if w > 0.0 {
        let hs = height_base(x, z, false);
        h = lerp(h, hs, w * 0.75) - 0.07 * w;
    }
    let lr = lake_r(x, z);
    if lr < 2.2 {
        let bowl = if lr < 1.0 {
            WATER_Y - 3.6 * (1.0 - lr * lr).powf(0.8)
        } else {
            WATER_Y + (lr - 1.0) * 3.2
        };
        h = smin(h, bowl, 0.7);
    }
    (h, w, tan)
}

pub struct Terrain {
    pub heights: Vec<f32>,
    /// rgba per texel: height, path weight, meadow variation, path tangent angle
    pub texels: Vec<[f32; 4]>,
}

impl Terrain {
    /// For every texel, the steepest slope of the (bilinear) height field
    /// within `radius` metres. The terrain march divides its step by this, so
    /// rays cannot jump through a cliff top, and can stride over flat meadow.
    pub fn slope_bound(&self, radius: f32) -> Vec<f32> {
        let n = HM_RES;
        let cell = 2.0 * WORLD_HALF / (n - 1) as f32;
        let s = crate::worldmap::raw_slopes(&self.heights, n, cell);
        crate::worldmap::max_filter(&s, n, (radius / cell).ceil() as usize)
    }

    pub fn generate(path: &PathLine) -> Self {
        let n = HM_RES;
        let mut heights = vec![0.0; n * n];
        let mut texels = vec![[0.0; 4]; n * n];
        for j in 0..n {
            for i in 0..n {
                let (x, z) = texel_world(i, j);
                let (h, w, tan) = terrain_height_raw(path, x, z);
                heights[j * n + i] = h;
                let meadow = fbm2(x * 0.045 - 7.0, z * 0.045 + 2.0, 3);
                texels[j * n + i] = [h, w, meadow, tan.y.atan2(tan.x)];
            }
        }
        Self { heights, texels }
    }

    pub fn height(&self, x: f32, z: f32) -> f32 {
        let n = HM_RES;
        let fx = ((x + WORLD_HALF) / (2.0 * WORLD_HALF) * (n - 1) as f32).clamp(0.0, (n - 1) as f32 - 0.001);
        let fz = ((z + WORLD_HALF) / (2.0 * WORLD_HALF) * (n - 1) as f32).clamp(0.0, (n - 1) as f32 - 0.001);
        let (i, j) = (fx as usize, fz as usize);
        let (tx, tz) = (fx - i as f32, fz - j as f32);
        let h = |a: usize, b: usize| self.heights[b * n + a];
        lerp(lerp(h(i, j), h(i + 1, j), tx), lerp(h(i, j + 1), h(i + 1, j + 1), tx), tz)
    }

    pub fn texel(&self, x: f32, z: f32) -> [f32; 4] {
        let n = HM_RES;
        let i = (((x + WORLD_HALF) / (2.0 * WORLD_HALF) * (n - 1) as f32).round() as isize).clamp(0, n as isize - 1) as usize;
        let j = (((z + WORLD_HALF) / (2.0 * WORLD_HALF) * (n - 1) as f32).round() as isize).clamp(0, n as isize - 1) as usize;
        self.texels[j * n + i]
    }

    pub fn normal(&self, x: f32, z: f32) -> Vec3 {
        let e = 0.4;
        let dx = self.height(x + e, z) - self.height(x - e, z);
        let dz = self.height(x, z + e) - self.height(x, z - e);
        Vec3::new(-dx, 2.0 * e, -dz).normalize()
    }
}

pub fn texel_world(i: usize, j: usize) -> (f32, f32) {
    let n = HM_RES as f32;
    (
        -WORLD_HALF + 2.0 * WORLD_HALF * i as f32 / (n - 1.0),
        -WORLD_HALF + 2.0 * WORLD_HALF * j as f32 / (n - 1.0),
    )
}

// ---------------------------------------------------------------- trees

#[derive(Clone, Copy, Debug, PartialEq)]
pub enum TreeKind {
    Round,
    Cypress,
    Spiral,
}

#[derive(Clone, Debug)]
pub struct Tree {
    pub base: Vec3,
    pub top: Vec3,
    pub trunk_r: f32,
    pub kind: TreeKind,
    pub blobs: Vec<(Vec3, f32)>,
    pub bound_c: Vec3,
    pub bound_r: f32,
}

pub const MAX_TREES: usize = 16;
pub const MAX_BLOBS: usize = 128;

fn make_tree(terrain: &Terrain, x: f32, z: f32, kind: TreeKind, height: f32, seed: u32, base_y: Option<f32>) -> Tree {
    let y = base_y.unwrap_or_else(|| terrain.height(x, z) - 0.3);
    let base = Vec3::new(x, y, z);
    let r = |k: u32| hash_f(pcg(seed.wrapping_mul(97).wrapping_add(k)));
    let lean = Vec3::new(r(1) - 0.5, 0.0, r(2) - 0.5) * 0.12 * height;
    let mut blobs = Vec::new();
    let top;
    let trunk_r;
    match kind {
        TreeKind::Round => {
            let crown_r = height * 0.42;
            let c = base + Vec3::Y * (height - crown_r * 0.9) + lean;
            top = c - Vec3::Y * crown_r * 0.2;
            trunk_r = 0.17 + height * 0.025;
            // an irregular crown: a lopsided two-part core, lobes at uneven angles,
            // one heavy side and a stretched/squashed silhouette that differs per tree
            let sx = 0.85 + 0.4 * r(3);
            let sy = 0.78 + 0.3 * r(4);
            let heavy = r(5) * std::f32::consts::TAU;
            let core = Vec3::new(heavy.cos(), 0.0, heavy.sin()) * crown_r * 0.22;
            blobs.push((c + core, crown_r * 0.55));
            blobs.push((c - core * 1.3 + Vec3::Y * crown_r * (0.12 - 0.25 * r(6)), crown_r * 0.45));
            for k in 0..7 {
                let a = heavy + std::f32::consts::PI * 0.15 + k as f32 * 0.9 + (r(10 + k) - 0.5) * 1.1;
                let e = (r(20 + k) - 0.35) * 1.3;
                // lobes on the heavy side sit further out and are bigger
                let side = 0.5 + 0.5 * (a - heavy).cos();
                let d = Vec3::new(a.cos() * e.cos() * sx, e.sin() * 0.8 * sy, a.sin() * e.cos() * sx);
                let dist = crown_r * (0.45 + 0.3 * r(40 + k) + 0.18 * side);
                let size = crown_r * (0.22 + 0.22 * r(30 + k) + 0.1 * side);
                blobs.push((c + d * dist, size));
            }
        }
        TreeKind::Cypress => {
            let w = height * 0.17;
            top = base + Vec3::Y * height * 0.35 + lean * 0.3;
            trunk_r = 0.16 + height * 0.012;
            for k in 0..5 {
                let f = k as f32 / 4.0;
                let c = base + Vec3::Y * (height * (0.28 + 0.62 * f)) + lean * f * 0.6
                    + Vec3::new((r(40 + k) - 0.5) * 0.4, 0.0, (r(50 + k) - 0.5) * 0.4);
                blobs.push((c, w * (1.15 - 0.75 * f * f)));
            }
        }
        TreeKind::Spiral => {
            top = base + Vec3::Y * height * 0.55;
            trunk_r = 0.2;
            for k in 0..9 {
                let f = k as f32 / 8.0;
                let a = f * 9.0 + r(60) * 6.0;
                let rr = height * 0.28 * (1.0 - 0.6 * f);
                let c = base + Vec3::new(a.cos() * rr, height * (0.45 + 0.55 * f), a.sin() * rr);
                blobs.push((c, height * (0.16 - 0.08 * f)));
            }
        }
    }
    let mut lo = base - Vec3::splat(trunk_r);
    let mut hi = base + Vec3::splat(trunk_r);
    for (c, rad) in &blobs {
        lo = lo.min(*c - Vec3::splat(*rad + 0.6));
        hi = hi.max(*c + Vec3::splat(*rad + 0.6));
    }
    let bound_c = (lo + hi) * 0.5;
    let bound_r = (hi - lo).length() * 0.5;
    Tree { base, top, trunk_r, kind, blobs, bound_c, bound_r }
}

impl Tree {
    /// top of the crown above the base; the wind sway grows with height over this
    pub fn height(&self) -> f32 {
        (self.blobs.iter().map(|b| b.0.y + b.1).fold(0.0f32, f32::max) - self.base.y).max(1.0)
    }
}

pub fn make_trees(terrain: &Terrain) -> Vec<Tree> {
    use TreeKind::*;
    let list: [(f32, f32, TreeKind, f32); 14] = [
        (-10.0, 32.0, Round, 7.5), // hero tree beside the path
        (-17.0, 17.0, Cypress, 11.0),
        (-21.0, 6.0, Round, 8.5),
        (17.0, 31.0, Round, 7.0),
        (21.0, 13.0, Cypress, 10.0),
        (19.0, -17.0, Round, 8.0),
        (49.0, 11.0, Round, 9.0),
        (50.0, -16.0, Cypress, 12.0),
        (-27.0, -6.0, Round, 9.5),
        (-19.0, -31.0, Cypress, 13.0),
        (-31.0, -45.0, Round, 9.0),
        (15.0, -37.0, Spiral, 9.0),
        (-6.0, -14.0, Round, 6.5),
        (24.0, 44.0, Cypress, 9.5),
    ];
    let mut trees: Vec<Tree> = list
        .iter()
        .enumerate()
        .map(|(i, (x, z, k, h))| make_tree(terrain, *x, *z, *k, *h, i as u32 + 3, None))
        .collect();
    // a tree growing on the floating island
    trees.push(make_tree(terrain, ISLAND.x + 1.0, ISLAND.z, TreeKind::Round, 6.0, 77, Some(ISLAND.y + 0.6)));
    trees
}

pub fn tree_sdf(t: &Tree, p: Vec3) -> (f32, f32) {
    // trunk capsule
    let pa = p - t.base;
    let ba = t.top - t.base;
    let h = (pa.dot(ba) / ba.length_squared()).clamp(0.0, 1.0);
    let taper = t.trunk_r * (1.15 - 0.45 * h);
    let trunk = (pa - ba * h).length() - taper;
    let mut crown = f32::MAX;
    for (c, r) in &t.blobs {
        let d = (p - *c).length() - r;
        crown = if crown == f32::MAX { d } else { smin(crown, d, 0.6) };
    }
    let lumpy = if t.kind == TreeKind::Round { 0.35 } else { 0.0 };
    crown += 0.3 * noise3(p * 0.95) + 0.12 * noise3(p * 2.7) + lumpy * noise3(p * 0.42 + Vec3::splat(17.0));
    if crown < trunk {
        (crown, MAT_FOLIAGE)
    } else {
        (trunk, MAT_BARK)
    }
}

// ---------------------------------------------------------------- surreal objects

pub struct Landmarks {
    pub arch_c: Vec3,
    pub mono_c: Vec3,
    pub castle_c: Vec3,
}

impl Landmarks {
    pub fn new(terrain: &Terrain) -> Self {
        Self {
            arch_c: Vec3::new(ARCH_XZ.x, terrain.height(ARCH_XZ.x, ARCH_XZ.y) + 3.4, ARCH_XZ.y),
            mono_c: Vec3::new(MONO_XZ.x, terrain.height(MONO_XZ.x, MONO_XZ.y) - 1.5, MONO_XZ.y),
            castle_c: Vec3::new(CASTLE_XZ.x, terrain.height(CASTLE_XZ.x, CASTLE_XZ.y) - 0.5, CASTLE_XZ.y),
        }
    }
}

fn sd_torus_xy(q: Vec3, big: f32, small: f32) -> f32 {
    Vec2::new(Vec2::new(q.x, q.y).length() - big, q.z).length() - small
}

pub fn arch_sdf(l: &Landmarks, p: Vec3) -> f32 {
    let q = p - l.arch_c;
    let ring = sd_torus_xy(q, ARCH_MAJOR, ARCH_MINOR);
    let ang = q.x.atan2(q.y);
    let wedge = (ang.abs() - 0.36) * Vec2::new(q.x, q.y).length();
    let cut = ring.max(-wedge);
    let q2 = q - Vec3::new(0.0, 2.9, 0.0);
    let ring2 = sd_torus_xy(q2, ARCH_MAJOR, ARCH_MINOR);
    let ang2 = q2.x.atan2(q2.y);
    let wedge2 = (ang2.abs() - 0.27) * Vec2::new(q2.x, q2.y).length();
    cut.min(ring2.max(wedge2)) + 0.05 * noise3(p * 2.1)
}

fn sd_box(q: Vec3, b: Vec3) -> f32 {
    let d = q.abs() - b;
    d.max(Vec3::ZERO).length() + d.x.max(d.y.max(d.z)).min(0.0)
}

pub fn monolith_sdf(l: &Landmarks, p: Vec3) -> f32 {
    let mut q = p - l.mono_c;
    q.x -= 0.022 * q.y * q.y;
    let a = q.y * 0.11;
    let (s, c) = a.sin_cos();
    let q = Vec3::new(c * q.x - s * q.z, q.y - 11.0, s * q.x + c * q.z);
    (sd_box(q, Vec3::new(1.2, 11.0, 0.65)) - 0.15) * 0.6
}

fn sd_cyl_y(q: Vec3, r: f32, y0: f32, y1: f32) -> f32 {
    let d = Vec2::new(Vec2::new(q.x, q.z).length() - r, (q.y - (y0 + y1) * 0.5).abs() - (y1 - y0) * 0.5);
    d.x.max(d.y).min(0.0) + d.max(Vec2::ZERO).length()
}

/// cone with apex at y1 and base radius r at y0 (y1 may be below y0)
fn sd_cone_y(q: Vec3, r: f32, y0: f32, y1: f32) -> f32 {
    let h = (y1 - y0).abs();
    let t = ((q.y - y0) / (y1 - y0)).clamp(0.0, 1.0);
    let rad = r * (1.0 - t);
    let side = (Vec2::new(q.x, q.z).length() - rad) * h / (h * h + r * r).sqrt();
    let lo = y0.min(y1);
    let hi = y0.max(y1);
    side.max(lo - q.y).max(q.y - hi)
}

fn sd_rect(p: Vec2, b: Vec2) -> f32 {
    let d = p.abs() - b;
    d.max(Vec2::ZERO).length() + d.x.max(d.y).min(0.0)
}

/// distance into the gap between merlons (negative inside a gap); `s` runs
/// along the parapet, gaps of 0.72 m every `period` m
fn crenel(s: f32, period: f32) -> f32 {
    let u = s / period;
    (u - u.floor() - 0.5).abs() * period - 0.36
}

/// a round tower from below ground to `top`, with a crenellated, hollow parapet
fn crenel_tower(q: Vec3, r: f32, top: f32) -> f32 {
    let body = sd_cyl_y(q, r, -3.0, top + 1.2);
    let a = q.z.atan2(q.x) / std::f32::consts::TAU * 10.0;
    let notch = (top - q.y).max(((a - a.floor() - 0.5).abs() - 0.21) * std::f32::consts::TAU * r / 10.0);
    let hollow = sd_cyl_y(q, r - 0.7, top, top + 3.0);
    body.max(-notch).max(-hollow)
}

/// Parts of the castle (relative to its centre on the plateau), shared by the
/// walls, the strokes and collision. Mirrored in common.wgsl castle_sdf.
/// Curtain wall 25.6 x 21.6 m around a courtyard, four corner towers, a
/// gatehouse facing the path (+z), a keep against the north wall with the old
/// leaning tower and a stair turret, and a hall with a pitched roof.
pub fn castle_parts(q: Vec3) -> (f32, f32, f32) {
    let qxz = Vec2::new(q.x, q.z);
    // curtain wall with a crenellated parapet
    let ring = sd_rect(qxz, Vec2::new(12.8, 10.8)).max(-sd_rect(qxz, Vec2::new(11.2, 9.2)));
    let along = if q.z.abs() - 10.0 > q.x.abs() - 12.0 { q.x } else { q.z };
    let mut walls = ring.max(q.y - 8.2).max(-3.0 - q.y).max(-(7.0 - q.y).max(crenel(along, 1.6)));
    // gatehouse block between two flanking towers, crenellated
    let block = sd_box(q - Vec3::new(0.0, 3.2, 10.4), Vec3::new(3.4, 6.2, 1.8)).max(-(8.4 - q.y).max(crenel(q.x, 1.6)));
    walls = walls.min(block);
    // corner towers: crenellated to the south, conical roofs to the north
    let tq = Vec3::new(q.x.abs() - 12.0, q.y, q.z.abs() - 10.0);
    let mut towers;
    let mut roofs;
    if q.z > 0.0 {
        towers = crenel_tower(tq, 2.6, 11.0);
        roofs = 1e9;
    } else {
        towers = sd_cyl_y(tq, 2.6, -3.0, 11.0);
        roofs = sd_cone_y(tq, 3.1, 10.8, 15.8);
    }
    // gate towers
    let gq = Vec3::new(q.x.abs() - 3.6, q.y, q.z - 11.0);
    towers = towers.min(crenel_tower(gq, 2.0, 10.0));
    // keep, crenellated and hollow on top
    let kq = q - Vec3::new(1.0, 0.0, -5.4);
    let k_along = if kq.z.abs() - 3.8 > kq.x.abs() - 5.0 { kq.x } else { kq.z };
    let keep = sd_box(kq - Vec3::new(0.0, 2.1, 0.0), Vec3::new(5.0, 8.1, 3.8))
        .max(-(9.0 - kq.y).max(crenel(k_along, 1.5)))
        .max(-sd_box(kq - Vec3::new(0.0, 11.0, 0.0), Vec3::new(4.3, 2.0, 3.1)));
    walls = walls.min(keep);
    // the old leaning tower rises from the keep
    let mut lt = q - Vec3::new(4.5, 0.0, -3.0);
    lt.x -= 0.0065 * lt.y.max(0.0) * lt.y.max(0.0);
    towers = towers.min(sd_cyl_y(lt, 1.3, -3.0, 22.0) * 0.8);
    roofs = roofs.min(sd_cone_y(lt, 1.8, 21.8, 26.5) * 0.8);
    // stair turret on the keep's far corner
    let st = q - Vec3::new(-3.6, 0.0, -8.4);
    towers = towers.min(sd_cyl_y(st, 1.1, -3.0, 12.5));
    roofs = roofs.min(sd_cone_y(st, 1.5, 12.3, 15.6));
    // hall along the west wall, pitched roof
    let hq = q - Vec3::new(-8.7, 0.0, 0.8);
    walls = walls.min(sd_box(hq - Vec3::new(0.0, 1.0, 0.0), Vec3::new(2.5, 4.0, 5.4)));
    let ry = hq.y - 5.0;
    roofs = roofs.min((hq.x.abs() * 0.77 + ry * 0.64 - 2.9 * 0.77).max(-ry).max(hq.z.abs() - 5.8));
    // a well in the courtyard
    let wq = q - Vec3::new(5.0, 0.0, 4.5);
    walls = walls.min(sd_cyl_y(wq, 0.85, -1.0, 0.95).max(-sd_cyl_y(wq, 0.55, -0.5, 2.0)));
    // the gate passage: a round-headed arch through the gatehouse
    let pass = sd_rect(Vec2::new(q.x, q.y + 0.4), Vec2::new(1.6, 3.6))
        .min(Vec2::new(q.x, q.y - 3.2).length() - 1.6)
        .max((q.z - 10.6).abs() - 3.0);
    walls = walls.max(-pass);
    towers = towers.max(-pass);
    (walls, towers, roofs)
}

pub fn castle_sdf(l: &Landmarks, p: Vec3) -> (f32, f32) {
    let (walls, towers, roofs) = castle_parts(p - l.castle_c);
    let w = walls.min(towers);
    if roofs < w {
        (roofs, MAT_ROOF)
    } else {
        (w, MAT_CASTLE)
    }
}

pub fn island_sdf(p: Vec3) -> f32 {
    let q = p - ISLAND;
    let top = (Vec3::new(q.x / 7.0, q.y / 1.4, q.z / 7.0).length() - 1.0) * 1.3;
    let cone = sd_cone_y(q, 6.6, 0.0, -10.0);
    smin(top, cone, 1.2) + 0.45 * noise3(p * 0.45)
}

/// How much a terrain point reads as bare rock: steep ground, broken up by
/// noise so patches of green cling to the face (mirrored in common.wgsl).
pub fn rockiness(p: Vec3, n: Vec3) -> f32 {
    let steep = smoothstep(0.3, 0.45, (1.0 - n.y) + 0.2 * noise3(p * 0.25));
    // vegetation clings in bands that follow the strata
    let veg = smoothstep(0.3, 0.55, noise3(Vec3::new(p.x * 0.18, p.y * 0.8, p.z * 0.18)));
    steep * (1.0 - 0.9 * veg)
}

/// (along the cliff line, signed distance from it: + = plateau side)
pub fn cliff_coords(x: f32, z: f32) -> (f32, f32) {
    let ab = CLIFF_B - CLIFF_A;
    let len = ab.length();
    let t = ab / len;
    let side = Vec2::new(-t.y, t.x);
    let d = Vec2::new(x, z) - CLIFF_A;
    (d.dot(t), d.dot(side))
}

/// Height the escarpment adds to the terrain.
pub fn cliff_add(x: f32, z: f32) -> f32 {
    let len = (CLIFF_B - CLIFF_A).length();
    let (u, s0) = cliff_coords(x, z);
    if s0 < -12.0 || u < -40.0 || u > len + 40.0 {
        return 0.0;
    }
    // the face wanders in and out along its length
    // buttresses and recesses
    let s = s0 + 4.0 * noise3(Vec3::new(u * 0.045, 1.7, 0.3)) + 1.3 * noise3(Vec3::new(u * 0.18, 4.1, 0.9));
    let ends = smoothstep(-16.0, 6.0, u) * smoothstep(len + 16.0, len - 6.0, u);
    if ends <= 0.0 {
        return 0.0;
    }
    let height = 12.0 * (0.82 + 0.33 * noise3(Vec3::new(u * 0.05, 8.2, 2.0)) + 0.1 * noise3(Vec3::new(u * 0.31, 3.3, 7.0)));
    // sheer in the middle, a wide grassy slope at the ends
    let width = 4.4 + (1.0 - ends) * 22.0;
    let k = smoothstep(-0.5, width - 0.5, s);
    // ledges: a staircase profile (the flat steps hold grass); the steps
    // drift up and down along the face so they are not ruled lines
    let tau = std::f32::consts::TAU;
    let kk = (k + 0.07 * noise3(Vec3::new(u * 0.09, 2.2, 5.0))).clamp(0.0, 1.0);
    let f = (kk - (kk * tau * 2.0).sin() / (tau * 2.0) * ends).clamp(0.0, 1.0);
    let back = smoothstep(4.0, 34.0, s) * 2.5 * noise3(Vec3::new(x * 0.04, 6.6, z * 0.04)).abs();
    ends * (height * f + back)
}

pub struct Bush {
    pub c: Vec3,
    pub r: f32,
    /// 0 = plain, 1..3 = blossom colour
    pub blossom: f32,
}

pub fn bush_sdf(b: &Bush, p: Vec3) -> f32 {
    let q = p - b.c;
    let e = Vec3::new(q.x, q.y / 0.72, q.z).length() - b.r;
    e * 0.7 + 0.26 * b.r * noise3(p * 1.4)
}

pub fn bush_bound(b: &Bush) -> (Vec3, f32) {
    (b.c, b.r * 1.4 + 0.3)
}

pub struct Boulder {
    pub c: Vec3,
    pub r: f32,
}

/// a squat, weathered stone (mirrored in common.wgsl)
pub fn boulder_sdf(c: Vec3, r: f32, p: Vec3) -> f32 {
    let q = p - c;
    let e = Vec3::new(q.x, q.y * 1.35, q.z * 1.1).length() - r;
    (e * 0.72 + 0.22 * r * noise3(p * 0.9 + Vec3::splat(3.1)) + 0.06 * r * noise3(p * 3.0)) * 0.8
}

pub fn boulder_bound(b: &Boulder) -> (Vec3, f32) {
    (b.c, b.r * 1.45 + 0.3)
}

/// a point at the foot of the cliff, `out` metres in front of the face
fn cliff_foot(u: f32, out: f32) -> Vec2 {
    let ab = CLIFF_B - CLIFF_A;
    let t = ab.normalize();
    let side = Vec2::new(-t.y, t.x);
    CLIFF_A + t * u - side * out
}

fn make_boulders(terrain: &Terrain, trees: &[Tree]) -> Vec<Boulder> {
    let r = |k: u32| hash_f(pcg(k.wrapping_mul(0x9e37_79b9).wrapping_add(0xb01d)));
    // scree at the cliff foot, then a few out in the meadows
    let mut spots: Vec<(Vec2, f32)> = Vec::new();
    for (i, u) in [6.0f32, 13.0, 21.0, 30.0, 38.0].iter().enumerate() {
        spots.push((cliff_foot(*u + 3.0 * r(i as u32), 2.5 + 3.0 * r(i as u32 + 40)), 0.7 + 0.8 * r(i as u32 + 80)));
    }
    for (i, xz) in [Vec2::new(14.0, 47.0), Vec2::new(-14.0, 14.0), Vec2::new(19.0, 9.0), Vec2::new(-8.0, -30.0), Vec2::new(22.0, -26.0)]
        .iter()
        .enumerate()
    {
        spots.push((*xz, 0.6 + 0.9 * r(i as u32 + 120)));
    }
    let mut out = Vec::new();
    for (xz, rad) in spots {
        if trees.iter().any(|t| Vec2::new(t.base.x, t.base.z).distance(xz) < 1.5 + rad) {
            continue;
        }
        if terrain.texel(xz.x, xz.y)[1] > 0.3 || terrain.height(xz.x, xz.y) < WATER_Y + 0.2 {
            continue;
        }
        let h = terrain.height(xz.x, xz.y);
        out.push(Boulder { c: Vec3::new(xz.x, h - 0.08 * rad, xz.y), r: rad });
    }
    out
}

/// Flower meadows: (density 0..1, colour family 0..3) at a ground point.
pub fn flower_field(x: f32, z: f32) -> (f32, f32) {
    let f = noise3(Vec3::new(x * 0.08, 5.3, z * 0.08)) + 0.35 * noise3(Vec3::new(x * 0.23, 2.1, z * 0.23));
    let dens = smoothstep(0.28, 0.62, f);
    let fam = noise3(Vec3::new(x * 0.045 + 7.7, 9.1, z * 0.045)) * 0.5 + 0.5;
    (dens, (fam * 4.0).floor().clamp(0.0, 3.0))
}

fn make_bushes(terrain: &Terrain, trees: &[Tree], marks: &Landmarks, boulders: &[Boulder]) -> Vec<Bush> {
    // anchors: the cliff, trees and the path, so bushes gather where a painter
    // would put them rather than evenly everywhere
    let mut anchors: Vec<Vec2> = vec![cliff_foot(8.0, 4.0), cliff_foot(20.0, 4.0), cliff_foot(33.0, 4.0), cliff_foot(-6.0, 2.0)];
    for t in trees.iter().take(trees.len() - 1) {
        anchors.push(Vec2::new(t.base.x, t.base.z));
    }
    for p in PATH_POINTS.iter().take(9) {
        anchors.push(Vec2::new(p[0], p[1]));
    }
    let mut out: Vec<Bush> = Vec::new();
    let r = |k: u32| hash_f(pcg(k.wrapping_mul(2_654_435_761).wrapping_add(0x51ed)));
    let mut k = 0u32;
    while out.len() < 24 && k < 6000 {
        k += 1;
        let a = anchors[(r(k * 5) * anchors.len() as f32) as usize % anchors.len()];
        let ang = r(k * 5 + 1) * std::f32::consts::TAU;
        let dist = 2.8 + 5.0 * r(k * 5 + 2);
        let xz = a + Vec2::new(ang.cos(), ang.sin()) * dist;
        let rad = 0.75 + 0.75 * r(k * 5 + 3);
        if xz.length() > 74.0 {
            continue;
        }
        let tx = terrain.texel(xz.x, xz.y);
        let h = terrain.height(xz.x, xz.y);
        if tx[1] > 0.08 || h < WATER_Y + 0.4 || lake_r(xz.x, xz.y) < 1.15 {
            continue;
        }
        if trees.iter().any(|t| Vec2::new(t.base.x, t.base.z).distance(xz) < 2.0 + rad) {
            continue;
        }
        if xz.distance(ARCH_XZ) < 9.0 || xz.distance(MONO_XZ) < 8.0 || xz.distance(CASTLE_XZ) < 17.0 {
            continue;
        }
        if terrain.normal(xz.x, xz.y).y < 0.88 {
            continue;
        }
        let c = Vec3::new(xz.x, h + 0.3 * rad, xz.y);
        if boulders.iter().any(|b| Vec2::new(b.c.x, b.c.z).distance(xz) < b.r + rad) {
            continue;
        }
        if out.iter().any(|b| Vec2::new(b.c.x, b.c.z).distance(xz) < (b.r + rad) * 0.8) {
            continue;
        }
        let _ = marks;
        let bl = r(k * 5 + 4);
        let blossom = if bl < 0.3 { 1.0 + (bl / 0.1).floor() } else { 0.0 };
        out.push(Bush { c, r: rad, blossom });
    }
    out
}

// bounding spheres (centre, radius) used by both CPU and GPU culling
pub fn arch_bound(l: &Landmarks) -> (Vec3, f32) {
    (l.arch_c + Vec3::Y * 1.4, ARCH_MAJOR + ARCH_MINOR + 2.4)
}
pub fn mono_bound(l: &Landmarks) -> (Vec3, f32) {
    (l.mono_c + Vec3::new(2.5, 11.0, 0.0), 14.0)
}
pub fn castle_bound(l: &Landmarks) -> (Vec3, f32) {
    (l.castle_c + Vec3::new(0.0, 9.0, 0.0), 24.5)
}
/// half extents of a box around the castle (centred like castle_bound)
pub const CASTLE_EXT: Vec3 = Vec3::new(15.4, 18.0, 14.2);
pub fn island_bound() -> (Vec3, f32) {
    (ISLAND + Vec3::new(0.0, -3.5, 0.0), 10.5)
}

// ---------------------------------------------------------------- the world

pub struct World {
    pub path: PathLine,
    pub terrain: Terrain,
    pub trees: Vec<Tree>,
    pub marks: Landmarks,
    pub bushes: Vec<Bush>,
    pub boulders: Vec<Boulder>,
    /// the wider world around the home valley
    pub map: crate::worldmap::WorldMap,
}

impl World {
    pub fn build() -> Self {
        let path = PathLine::new();
        let terrain = Terrain::generate(&path);
        let trees = make_trees(&terrain);
        let marks = Landmarks::new(&terrain);
        let boulders = make_boulders(&terrain, &trees);
        let bushes = make_bushes(&terrain, &trees, &marks, &boulders);
        let map = crate::worldmap::WorldMap::generate(&terrain);
        Self { path, terrain, trees, marks, bushes, boulders, map }
    }

    /// Ground height anywhere: the home map in the middle, the world map
    /// outside, blended at the home edge exactly as the shaders do.
    pub fn height(&self, x: f32, z: f32) -> f32 {
        let w = crate::worldmap::home_w(x, z);
        if w >= 1.0 {
            return self.terrain.height(x, z);
        }
        let wh = self.map.height(x, z);
        if w <= 0.0 {
            return wh;
        }
        lerp(wh, self.terrain.height(x, z), w)
    }

    pub fn normal(&self, x: f32, z: f32) -> Vec3 {
        let w = crate::worldmap::home_w(x, z);
        if w >= 1.0 {
            return self.terrain.normal(x, z);
        }
        let wn = self.map.normal(x, z);
        if w <= 0.0 {
            return wn;
        }
        wn.lerp(self.terrain.normal(x, z), w).normalize()
    }

    /// Union of all solid objects (not terrain): (distance, material)
    pub fn objects_sdf(&self, p: Vec3) -> (f32, f32) {
        let mut best = (arch_sdf(&self.marks, p), MAT_ARCH);
        let m = monolith_sdf(&self.marks, p);
        if m < best.0 {
            best = (m, MAT_MONOLITH);
        }
        let c = castle_sdf(&self.marks, p);
        if c.0 < best.0 {
            best = c;
        }
        let i = island_sdf(p);
        if i < best.0 {
            best = (i, MAT_ISLAND);
        }
        for b in &self.boulders {
            let (c, br) = boulder_bound(b);
            if (p - c).length() - br > best.0 {
                continue;
            }
            let d = boulder_sdf(b.c, b.r, p);
            if d < best.0 {
                best = (d, MAT_ROCK);
            }
        }
        for b in &self.bushes {
            let (c, br) = bush_bound(b);
            if (p - c).length() - br > best.0 {
                continue;
            }
            let d = bush_sdf(b, p);
            if d < best.0 {
                best = (d, MAT_BUSH);
            }
        }
        for t in &self.trees {
            if (p - t.bound_c).length() - t.bound_r > best.0 {
                continue;
            }
            let d = tree_sdf(t, p);
            if d.0 < best.0 {
                best = d;
            }
        }
        best
    }

    /// Horizontal collision push-out for the walker (cylindrical body).
    pub fn collide(&self, pos: Vec3, radius: f32) -> Vec3 {
        let mut p = pos;
        for _ in 0..3 {
            // probe at knee and chest height
            for dy in [-1.1f32, -0.3] {
                let probe = p + Vec3::Y * dy;
                let (d, _) = self.objects_sdf(probe);
                if d < radius {
                    let e = 0.05;
                    let gx = self.objects_sdf(probe + Vec3::X * e).0 - self.objects_sdf(probe - Vec3::X * e).0;
                    let gz = self.objects_sdf(probe + Vec3::Z * e).0 - self.objects_sdf(probe - Vec3::Z * e).0;
                    let g = Vec2::new(gx, gz);
                    if g.length() > 1e-5 {
                        let n = g.normalize();
                        p.x += n.x * (radius - d);
                        p.z += n.y * (radius - d);
                    }
                }
            }
            // cliffs and very steep ground can't be walked up
            let e = 0.3;
            let gx = (self.height(p.x + e, p.z) - self.height(p.x - e, p.z)) / (2.0 * e);
            let gz = (self.height(p.x, p.z + e) - self.height(p.x, p.z - e)) / (2.0 * e);
            let grad = Vec2::new(gx, gz);
            if grad.length() > 1.4 {
                let down = -grad.normalize();
                p.x += down.x * 0.25;
                p.z += down.y * 0.25;
            }
            // tree trunks and frailejones out in the world
            let q = Vec2::new(p.x, p.z);
            let mut shove = Vec2::ZERO;
            self.map.flora_near(q, 4.0, |f| {
                let d = q - Vec2::new(f.pos.x, f.pos.z);
                let min = f.trunk_r + radius;
                let len = d.length();
                if len < min && len > 1e-4 {
                    shove += d / len * (min - len);
                }
            });
            p.x += shove.x;
            p.z += shove.y;
        }
        // the edge of the world (behind the ring of mountains anyway)
        let lim = crate::worldmap::EXT_HALF - 120.0;
        p.x = p.x.clamp(-lim, lim);
        p.z = p.z.clamp(-lim, lim);
        p
    }

    /// How deep the water is here (<= 0 on dry ground).
    pub fn water_depth(&self, x: f32, z: f32) -> f32 {
        let h = self.height(x, z);
        let mut d = -1.0f32;
        if crate::worldmap::home_w(x, z) > 0.5 {
            d = d.max(WATER_Y - h);
        }
        let q = Vec2::new(x, z);
        for l in crate::worldmap::lakes() {
            if (q - l.c).length() < l.reach() {
                d = d.max(l.level - h);
            }
        }
        d
    }

    /// One step of walking from `from` toward `to`: collisions, then water
    /// stops you at the shore (no swimming yet). Slides along the shore when
    /// only one direction is blocked; never traps you if you start in water.
    pub fn walk_step(&self, from: Vec3, to: Vec3, radius: f32) -> Vec3 {
        const WADE: f32 = 0.3;
        let p = self.collide(to, radius);
        let depth_now = self.water_depth(from.x, from.z);
        let ok = |q: Vec3| {
            let d = self.water_depth(q.x, q.z);
            d < WADE || d < depth_now - 0.01
        };
        if ok(p) {
            return p;
        }
        for q in [Vec3::new(p.x, p.y, from.z), Vec3::new(from.x, p.y, p.z)] {
            if ok(q) {
                return self.collide(q, radius);
            }
        }
        Vec3::new(from.x, p.y, from.z)
    }
}
