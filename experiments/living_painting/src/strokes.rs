//! Persistent world-space brush strokes.
//!
//! Every stroke is generated once at start-up from a deterministic seed and
//! never re-seeded: it has an anchor, an orientation taken from a semantic
//! direction field (path direction, terrain contours, ring tangent, tree
//! growth, sky currents, water flow), a size, a brush mask and a palette role.

use crate::world::*;
use bytemuck::{Pod, Zeroable};
use glam::{Vec2, Vec3};

#[repr(C)]
#[derive(Clone, Copy, Pod, Zeroable, Debug)]
pub struct Stroke {
    /// anchor xyz, length (m; radians for sky strokes)
    pub a: [f32; 4],
    /// orientation xyz, width/length ratio
    pub b: [f32; 4],
    /// surface normal xyz, seed in [0,1)
    pub c: [f32; 4],
    /// material + 16 * (object id + 1), layer (0 coarse, 1 fine, 2 sky), mask index, extra
    pub d: [f32; 4],
}

pub const LAYER_COARSE: f32 = 0.0;
pub const LAYER_FINE: f32 = 1.0;
pub const LAYER_SKY: f32 = 2.0;

pub const MASK_OIL: f32 = 0.0;
pub const MASK_DRY: f32 = 1.0;
pub const MASK_TAPER: f32 = 2.0;
pub const MASK_SPLIT: f32 = 3.0;
pub const MASK_DAB: f32 = 4.0;
pub const MASK_HOOK: f32 = 5.0;

pub const CHUNK: f32 = 16.0;
pub const CHUNKS_PER_SIDE: usize = 13;

#[derive(Clone, Debug, Default)]
pub struct Chunk {
    pub center: Vec3,
    pub radius: f32,
    /// (start, count) for: coarse ground, coarse objects, fine ground, fine objects
    pub ranges: [(u32, u32); 4],
}

pub struct StrokeSet {
    pub strokes: Vec<Stroke>,
    pub sky_start: u32,
    pub sky_count: u32,
    pub chunks: Vec<Chunk>,
}

struct Rng(u32);
impl Rng {
    fn f(&mut self) -> f32 {
        self.0 = pcg(self.0);
        hash_f(self.0)
    }
    fn range(&mut self, a: f32, b: f32) -> f32 {
        a + (b - a) * self.f()
    }
}

fn tangent_in_plane(n: Vec3, angle: f32) -> Vec3 {
    let t = Vec3::new(angle.cos(), 0.0, angle.sin());
    let p = t - n * t.dot(n);
    if p.length_squared() < 1e-6 {
        Vec3::X
    } else {
        p.normalize()
    }
}

fn pack_mat(mat: f32, obj: i32) -> f32 {
    mat + 16.0 * (obj + 1) as f32
}

fn mk(p: Vec3, len: f32, dir: Vec3, ratio: f32, n: Vec3, seed: f32, mat: f32, obj: i32, layer: f32, mask: f32, extra: f32) -> Stroke {
    Stroke {
        a: [p.x, p.y, p.z, len],
        b: [dir.x, dir.y, dir.z, ratio],
        c: [n.x, n.y, n.z, seed],
        d: [pack_mat(mat, obj), layer, mask, extra],
    }
}

fn terrain_strokes(world: &World, out: &mut Vec<Stroke>, rng: &mut Rng) {
    let t = &world.terrain;
    // (spacing, min len, max len, layer, max radius, blades)
    let layers: [(f32, f32, f32, f32, f32, bool); 3] = [
        (1.0, 1.0, 1.6, LAYER_COARSE, 140.0, false),
        (0.34, 0.42, 0.66, LAYER_FINE, 78.0, false),
        (0.38, 0.22, 0.36, LAYER_FINE, 62.0, true),
    ];
    for (spacing, lmin, lmax, layer, rmax, blades) in layers {
        let n = (2.0 * 96.0 / spacing) as i32;
        for j in 0..n {
            for i in 0..n {
                let x = -96.0 + (i as f32 + rng.f()) * spacing;
                let z = -96.0 + (j as f32 + rng.f()) * spacing;
                if (x * x + z * z).sqrt() > rmax {
                    continue;
                }
                let h = t.height(x, z);
                if h < WATER_Y + 0.03 {
                    continue;
                }
                let tx = t.texel(x, z);
                let nrm = t.normal(x, z);
                let edge = tx[1] + 0.22 * (rng.f() - 0.5);
                let on_path = edge > 0.5;
                let rk = rockiness(Vec3::new(x, h, z), nrm);
                if blades && (on_path || tx[1] > 0.3 || rk > 0.3) {
                    continue;
                }
                if rk > 0.5 && !on_path {
                    out.push(rock_mark(Vec3::new(x, h, z), nrm, rng.range(lmin, lmax), layer, rng));
                    continue;
                }
                let seed = rng.f();
                let len = rng.range(lmin, lmax);
                let p = Vec3::new(x, h + 0.02, z);
                if blades {
                    // short upright grass marks with a slight lean
                    let lean = tangent_in_plane(nrm, rng.range(0.0, 6.28));
                    let dir = (Vec3::Y + lean * rng.range(0.15, 0.5)).normalize();
                    let mask = if rng.f() < 0.6 { MASK_TAPER } else { MASK_DRY };
                    out.push(mk(p + Vec3::Y * len * 0.35, len, dir, rng.range(0.2, 0.28), nrm, seed, MAT_GRASS, -1, layer, mask, tx[2]));
                    continue;
                }
                let angle = if tx[1] > 0.25 {
                    tx[3] + rng.range(-0.18, 0.18)
                } else {
                    let contour = nrm.x.atan2(-nrm.z);
                    let wander = noise3(Vec3::new(x * 0.035, 1.0, z * 0.035)) * std::f32::consts::PI;
                    let slope = smoothstep(0.02, 0.25, 1.0 - nrm.y);
                    lerp(wander, contour, slope) + rng.range(-0.35, 0.35)
                };
                let dir = tangent_in_plane(nrm, angle);
                let (mat, mask) = if on_path {
                    (MAT_PATH, if rng.f() < 0.55 { MASK_OIL } else { MASK_DRY })
                } else {
                    let r = rng.f();
                    (MAT_GRASS, if r < 0.4 { MASK_DRY } else if r < 0.75 { MASK_TAPER } else { MASK_SPLIT })
                };
                let ratio = if on_path { rng.range(0.34, 0.46) } else { rng.range(0.26, 0.38) };
                out.push(mk(p, len, dir, ratio, nrm, seed, mat, -1, layer, mask, tx[2]));
            }
        }
    }
}

/// a mark on bare rock: mostly along the strata, some down the face
fn rock_mark(p: Vec3, nrm: Vec3, len: f32, layer: f32, rng: &mut Rng) -> Stroke {
    let along = Vec3::Y.cross(nrm).normalize_or_zero();
    let downhill = (-Vec3::Y - nrm * (-nrm.y)).normalize_or_zero();
    let mut d = if rng.f() < 0.72 || downhill.length_squared() < 0.5 {
        let a = rng.range(-0.22, 0.22);
        (along * a.cos() + downhill * a.sin()).normalize_or_zero()
    } else {
        downhill
    };
    if d.length_squared() < 0.5 {
        d = tangent_in_plane(nrm, rng.range(0.0, 6.28));
    }
    let r = rng.f();
    let mask = if r < 0.45 { MASK_DRY } else if r < 0.75 { MASK_SPLIT } else { MASK_OIL };
    mk(p + nrm * 0.04, len, d, rng.range(0.3, 0.42), nrm, rng.f(), MAT_ROCK, -1, layer, mask, 0.0)
}

/// Steep ground has far more surface per square metre of map than flat
/// ground, so the regular terrain grid leaves the cliff face sparse. This
/// adds marks there in proportion to the extra area.
fn cliff_strokes(world: &World, out: &mut Vec<Stroke>, rng: &mut Rng) {
    let t = &world.terrain;
    let step = 0.15;
    let (x0, x1, z0, z1) = (-44.0, -12.0, -24.0, 64.0);
    let nx = ((x1 - x0) / step) as i32;
    let nz = ((z1 - z0) / step) as i32;
    for j in 0..nz {
        for i in 0..nx {
            let x = x0 + (i as f32 + rng.f()) * step;
            let z = z0 + (j as f32 + rng.f()) * step;
            let roll = rng.f();
            let nrm = t.normal(x, z);
            let extra_area = 1.0 / nrm.y.max(0.12) - 1.0;
            if extra_area < 0.25 {
                continue;
            }
            for (spacing, lmin, lmax, layer) in [(0.34, 0.42, 0.66, LAYER_FINE), (1.0, 1.0, 1.6, LAYER_COARSE)] {
                let prob = extra_area * (step / spacing) * (step / spacing);
                if roll > prob {
                    continue;
                }
                let h = t.height(x, z);
                let p = Vec3::new(x, h, z);
                if rockiness(p, nrm) > 0.5 {
                    out.push(rock_mark(p, nrm, rng.range(lmin, lmax), layer, rng));
                } else {
                    // grass clinging to the ledges, laid along the contour
                    let dir = tangent_in_plane(nrm, nrm.x.atan2(-nrm.z) + rng.range(-0.3, 0.3));
                    let r = rng.f();
                    let mask = if r < 0.4 { MASK_DRY } else if r < 0.75 { MASK_TAPER } else { MASK_SPLIT };
                    out.push(mk(p + nrm * 0.03, rng.range(lmin, lmax), dir, rng.range(0.26, 0.38), nrm, rng.f(), MAT_GRASS, -1, layer, mask, t.texel(x, z)[2]));
                }
            }
        }
    }
}

fn water_strokes(world: &World, out: &mut Vec<Stroke>, rng: &mut Rng) {
    let t = &world.terrain;
    let axis = Vec3::new(LAKE_ANGLE.cos(), 0.0, LAKE_ANGLE.sin());
    for (spacing, lmin, lmax, layer, ratio) in [(0.75, 1.8, 3.0, LAYER_COARSE, 0.13), (0.38, 0.8, 1.3, LAYER_FINE, 0.15)] {
        let x0 = LAKE_CENTER.x - 20.0;
        let z0 = LAKE_CENTER.y - 16.0;
        let nx = (40.0 / spacing) as i32;
        let nz = (32.0 / spacing) as i32;
        for j in 0..nz {
            for i in 0..nx {
                let x = x0 + (i as f32 + rng.f()) * spacing;
                let z = z0 + (j as f32 + rng.f()) * spacing;
                let h = t.height(x, z);
                if h > WATER_Y - 0.04 {
                    continue;
                }
                let a = rng.range(-0.07, 0.07);
                let dir = Vec3::new(axis.x * a.cos() - axis.z * a.sin(), 0.0, axis.x * a.sin() + axis.z * a.cos());
                let mask = if rng.f() < 0.6 { MASK_OIL } else { MASK_TAPER };
                out.push(mk(
                    Vec3::new(x, WATER_Y + 0.015, z),
                    rng.range(lmin, lmax),
                    dir,
                    ratio * rng.range(0.85, 1.2),
                    Vec3::Y,
                    rng.f(),
                    MAT_WATER,
                    -1,
                    layer,
                    mask,
                    WATER_Y - h,
                ));
            }
        }
    }
}

fn sdf_grad(f: &dyn Fn(Vec3) -> f32, p: Vec3) -> Vec3 {
    let e = 0.01;
    Vec3::new(
        f(p + Vec3::X * e) - f(p - Vec3::X * e),
        f(p + Vec3::Y * e) - f(p - Vec3::Y * e),
        f(p + Vec3::Z * e) - f(p - Vec3::Z * e),
    )
    .normalize_or_zero()
}

fn project(f: &dyn Fn(Vec3) -> f32, mut p: Vec3) -> Option<(Vec3, Vec3)> {
    for _ in 0..6 {
        let d = f(p);
        let n = sdf_grad(f, p);
        p -= n * d;
        if d.abs() < 0.004 {
            break;
        }
    }
    let d = f(p);
    if d.abs() > 0.04 {
        return None;
    }
    Some((p, sdf_grad(f, p)))
}

fn tree_strokes(world: &World, out: &mut Vec<Stroke>, rng: &mut Rng) {
    for (ti, tree) in world.trees.iter().enumerate() {
        let obj = ti as i32 + 4;
        let height = tree.height();
        let lumpy = if tree.kind == TreeKind::Round { 0.35 } else { 0.0 };
        let crown = |p: Vec3| {
            let mut c = f32::MAX;
            for (bc, r) in &tree.blobs {
                let d = (p - *bc).length() - r;
                c = if c == f32::MAX { d } else { smin_pub(c, d, 0.6) };
            }
            c + 0.3 * noise3(p * 0.95) + 0.12 * noise3(p * 2.7) + lumpy * noise3(p * 0.42 + Vec3::splat(17.0))
        };
        let swirl = rng.range(-0.6, 0.6);
        // foliage: coarse and fine shells plus a darker inner layer for depth
        for (spacing, lmin, lmax, layer, inset, kdark) in [
            (0.62, 0.8, 1.15, LAYER_COARSE, 0.25, -0.22f32),
            (0.55, 0.7, 1.0, LAYER_COARSE, 0.0, 0.0),
            (0.3, 0.34, 0.52, LAYER_FINE, 0.0, 0.0),
        ] {
            for (bc, r) in &tree.blobs {
                let area = 4.0 * std::f32::consts::PI * (r + 0.3) * (r + 0.3);
                let count = (area / (spacing * spacing)) as u32;
                for k in 0..count {
                    // fibonacci sphere with per-blob rotation
                    let fy = 1.0 - 2.0 * (k as f32 + 0.5) / count as f32;
                    let rr = (1.0 - fy * fy).sqrt();
                    let phi = k as f32 * 2.39996 + rng.f() * 0.4;
                    let dir = Vec3::new(rr * phi.cos(), fy, rr * phi.sin());
                    let guess = *bc + dir * (r + 0.1);
                    let Some((mut p, n)) = project(&crown, guess) else { continue };
                    if (p - *bc).length() > r + 1.2 {
                        continue;
                    }
                    if p.y < world.terrain.height(p.x, p.z) + 0.1 && tree.kind != TreeKind::Round {
                        continue;
                    }
                    p -= n * inset;
                    let (tdir, mask, ratio) = match tree.kind {
                        TreeKind::Cypress => {
                            // flame-like upward marks curling round the column
                            let around = Vec3::Y.cross(n).normalize_or_zero();
                            let d = (Vec3::Y * 1.0 + around * (0.35 + swirl * 0.3) + n * 0.1).normalize();
                            (d, if rng.f() < 0.5 { MASK_HOOK } else { MASK_TAPER }, rng.range(0.28, 0.38))
                        }
                        TreeKind::Spiral => {
                            let around = Vec3::Y.cross(n).normalize_or_zero();
                            ((around + Vec3::Y * 0.4).normalize(), MASK_HOOK, rng.range(0.3, 0.4))
                        }
                        TreeKind::Round => {
                            // clustered leaf masses: diagonal drooping marks, direction set per blob
                            let around = Vec3::Y.cross(n).normalize_or_zero();
                            let down = (n.cross(around)).normalize_or_zero();
                            let a = swirl + 0.7 + 0.25 * (rng.f() - 0.5);
                            let d = (around * a.cos() + down * a.sin()).normalize_or_zero();
                            let m = if rng.f() < 0.55 { MASK_DAB } else if rng.f() < 0.5 { MASK_HOOK } else { MASK_TAPER };
                            (d, m, rng.range(0.42, 0.6))
                        }
                    };
                    let sway = ((p.y - tree.base.y) / height).clamp(0.0, 1.0);
                    let mut s = mk(p, rng.range(lmin, lmax), tdir, ratio, n, rng.f(), MAT_FOLIAGE, obj, layer, mask, sway);
                    // encode a darker tone offset for the inner layer in the seed's integer part
                    if kdark < 0.0 {
                        s.c[3] += 1.0;
                    }
                    out.push(s);
                }
            }
        }
        // bark: strokes running along the trunk
        let axis = tree.top - tree.base;
        let len = axis.length();
        let ax = axis / len;
        let side = ax.cross(Vec3::X).normalize_or_zero();
        let side2 = ax.cross(side);
        let rings = (len / 0.2) as u32;
        for k in 0..rings {
            let h = (k as f32 + rng.f()) / rings as f32;
            let r = tree.trunk_r * (1.15 - 0.45 * h);
            let around = ((2.0 * std::f32::consts::PI * r) / 0.12).max(5.0) as u32;
            for m in 0..around {
                let a = (m as f32 + rng.f() * 0.6) / around as f32 * std::f32::consts::TAU;
                let n = side * a.cos() + side2 * a.sin();
                let p = tree.base + axis * h + n * r;
                if p.y < world.terrain.height(p.x, p.z) - 0.05 {
                    continue;
                }
                let layer = if m % 2 == 0 { LAYER_COARSE } else { LAYER_FINE };
                let m = if rng.f() < 0.6 { MASK_DRY } else { MASK_SPLIT };
                let d = (ax + side * rng.range(-0.12, 0.12)).normalize();
                out.push(mk(p, rng.range(0.3, 0.6), d, rng.range(0.28, 0.4), n, rng.f(), MAT_BARK, obj, layer, m, h * 0.5));
            }
        }
    }
}

pub fn smin_pub(a: f32, b: f32, k: f32) -> f32 {
    let h = (0.5 + 0.5 * (b - a) / k).clamp(0.0, 1.0);
    lerp(b, a, h) - k * h * (1.0 - h)
}

fn landmark_strokes(world: &World, out: &mut Vec<Stroke>, rng: &mut Rng) {
    let l = &world.marks;
    struct Obj<'a> {
        f: Box<dyn Fn(Vec3) -> f32 + 'a>,
        bound: (Vec3, f32),
        /// half extents of the box searched for surface (default: the sphere's cube)
        ext: Option<Vec3>,
        id: i32,
    }
    let objs = [
        Obj { f: Box::new(|p| arch_sdf(l, p)), bound: arch_bound(l), ext: None, id: 0 },
        Obj { f: Box::new(|p| monolith_sdf(l, p) / 0.6), bound: mono_bound(l), ext: None, id: 1 },
        Obj { f: Box::new(|p| castle_sdf(l, p).0), bound: castle_bound(l), ext: Some(CASTLE_EXT), id: 2 },
        Obj { f: Box::new(island_sdf), bound: island_bound(), ext: None, id: 3 },
    ];
    for o in objs.iter() {
        for (spacing, lmin, lmax, layer) in [(0.85, 1.1, 1.7, LAYER_COARSE), (0.42, 0.5, 0.8, LAYER_FINE)] {
            let (c, r) = o.bound;
            let e = o.ext.unwrap_or(Vec3::splat(r));
            let n = (2.0 * e / spacing).as_ivec3();
            for k in 0..n.z {
                for j in 0..n.y {
                    for i in 0..n.x {
                        let cell = c - e + Vec3::new(i as f32 + 0.5, j as f32 + 0.5, k as f32 + 0.5) * spacing;
                        let d = (o.f)(cell);
                        if d.abs() > spacing * 0.75 {
                            continue;
                        }
                        let guess = cell + Vec3::new(rng.f() - 0.5, rng.f() - 0.5, rng.f() - 0.5) * spacing;
                        let Some((p, nrm)) = project(&*o.f, guess) else { continue };
                        if p.y < world.terrain.height(p.x, p.z) - 0.15 {
                            continue;
                        }
                        let (mat, dir, mask, ratio) = match o.id {
                            0 => {
                                // follow the ring
                                let q = p - l.arch_c;
                                let radial = Vec3::new(q.x, q.y, 0.0).normalize_or_zero();
                                let tan = Vec3::Z.cross(radial);
                                let d = (tan + nrm * 0.05 + Vec3::Z * rng.range(-0.25, 0.25)).normalize();
                                (MAT_ARCH, d, if rng.f() < 0.6 { MASK_OIL } else { MASK_TAPER }, rng.range(0.3, 0.4))
                            }
                            1 => {
                                // vertical pulls that twist with the slab
                                let d = (Vec3::Y + Vec3::new(0.044 * (p.y - l.mono_c.y), 0.0, 0.0)).normalize();
                                let d = (d - nrm * d.dot(nrm)).normalize_or_zero();
                                (MAT_MONOLITH, d, if rng.f() < 0.5 { MASK_DRY } else { MASK_OIL }, rng.range(0.26, 0.36))
                            }
                            2 => {
                                let (_, m) = castle_sdf(l, p);
                                let (_, towers, _) = castle_parts(p - l.castle_c);
                                let d = if m == MAT_ROOF || nrm.y.abs() > 0.6 {
                                    let down = -Vec3::Y - nrm * (-nrm.y);
                                    down.normalize_or_zero()
                                } else if towers > 0.3 {
                                    // walls, keep and hall: horizontal courses
                                    Vec3::Y.cross(nrm).normalize_or_zero()
                                } else {
                                    let d = Vec3::Y - nrm * nrm.y;
                                    d.normalize_or_zero()
                                };
                                let d = if d.length_squared() < 0.5 { tangent_in_plane(nrm, 0.0) } else { d };
                                (m, d, if rng.f() < 0.6 { MASK_OIL } else { MASK_DRY }, rng.range(0.3, 0.42))
                            }
                            3 => {
                                // the floating island drips: vertical streaks underneath, contour marks on top
                                let d = if nrm.y > 0.45 {
                                    tangent_in_plane(nrm, rng.range(0.0, 6.28))
                                } else {
                                    let d = -Vec3::Y - nrm * (-nrm.y);
                                    d.normalize_or_zero()
                                };
                                (MAT_ISLAND, d, if rng.f() < 0.5 { MASK_DRY } else { MASK_TAPER }, rng.range(0.26, 0.38))
                            }
                            _ => {
                                // the cliff: horizontal strata on the faces, some vertical
                                // cracks, marks running downhill on the top
                                let d = if nrm.y > 0.6 {
                                    let down = -Vec3::Y - nrm * (-nrm.y);
                                    let d = down.normalize_or_zero();
                                    if d.length_squared() < 0.5 { tangent_in_plane(nrm, rng.range(0.0, 6.28)) } else { d }
                                } else if rng.f() < 0.68 {
                                    Vec3::Y.cross(nrm).normalize_or_zero()
                                } else {
                                    (Vec3::Y - nrm * nrm.y).normalize_or_zero()
                                };
                                let d = if d.length_squared() < 0.5 { tangent_in_plane(nrm, 0.0) } else { d };
                                let r = rng.f();
                                let m = if r < 0.45 { MASK_DRY } else if r < 0.75 { MASK_SPLIT } else { MASK_OIL };
                                (MAT_ROCK, d, m, rng.range(0.28, 0.42))
                            }
                        };
                        out.push(mk(p, rng.range(lmin, lmax), dir, ratio, nrm, rng.f(), mat, o.id, layer, mask, 0.0));
                    }
                }
            }
        }
    }
}

fn boulder_strokes(world: &World, out: &mut Vec<Stroke>, rng: &mut Rng) {
    // boulders come after the bushes in the GPU prop list
    let first = 4 + world.trees.len() as i32 + world.bushes.len() as i32;
    for (bi, b) in world.boulders.iter().enumerate() {
        let f = |p: Vec3| boulder_sdf(b.c, b.r, p) / 0.8;
        let (c, r) = boulder_bound(b);
        for (spacing, lmin, lmax, layer) in [(0.4, 0.5, 0.8, LAYER_COARSE), (0.2, 0.25, 0.4, LAYER_FINE)] {
            let n = (2.0 * r / spacing) as i32;
            for k in 0..n {
                for j in 0..n {
                    for i in 0..n {
                        let cell = c - Vec3::splat(r) + Vec3::new(i as f32 + 0.5, j as f32 + 0.5, k as f32 + 0.5) * spacing;
                        if f(cell).abs() > spacing * 0.75 {
                            continue;
                        }
                        let guess = cell + Vec3::new(rng.f() - 0.5, rng.f() - 0.5, rng.f() - 0.5) * spacing;
                        let Some((p, nrm)) = project(&f, guess) else { continue };
                        if p.y < world.terrain.height(p.x, p.z) - 0.05 {
                            continue;
                        }
                        let mut s = rock_mark(p, nrm, rng.range(lmin, lmax), layer, rng);
                        s.d[0] = pack_mat(MAT_ROCK, first + bi as i32);
                        out.push(s);
                    }
                }
            }
        }
    }
}

fn bush_strokes(world: &World, out: &mut Vec<Stroke>, rng: &mut Rng) {
    let first = 4 + world.trees.len() as i32;
    for (bi, b) in world.bushes.iter().enumerate() {
        let f = |p: Vec3| bush_sdf(b, p) / 0.7;
        let (c, r) = bush_bound(b);
        let swirl = rng.range(-0.6, 0.6);
        for (spacing, lmin, lmax, layer, inset) in [
            (0.34, 0.42, 0.62, LAYER_COARSE, 0.12f32),
            (0.3, 0.38, 0.55, LAYER_COARSE, 0.0),
            (0.17, 0.2, 0.32, LAYER_FINE, 0.0),
        ] {
            let n = (2.0 * r / spacing) as i32;
            for k in 0..n {
                for j in 0..n {
                    for i in 0..n {
                        let cell = c - Vec3::splat(r) + Vec3::new(i as f32 + 0.5, j as f32 + 0.5, k as f32 + 0.5) * spacing;
                        if f(cell).abs() > spacing * 0.75 {
                            continue;
                        }
                        let guess = cell + Vec3::new(rng.f() - 0.5, rng.f() - 0.5, rng.f() - 0.5) * spacing;
                        let Some((mut p, nrm)) = project(&f, guess) else { continue };
                        if p.y < world.terrain.height(p.x, p.z) - 0.05 {
                            continue;
                        }
                        p -= nrm * inset;
                        let around = Vec3::Y.cross(nrm).normalize_or_zero();
                        let down = nrm.cross(around).normalize_or_zero();
                        let a = swirl + 0.6 + 0.3 * (rng.f() - 0.5);
                        let mut d = (around * a.cos() + down * a.sin()).normalize_or_zero();
                        if d.length_squared() < 0.5 {
                            d = tangent_in_plane(nrm, rng.range(0.0, 6.28));
                        }
                        let m = if rng.f() < 0.6 { MASK_DAB } else { MASK_HOOK };
                        let mut s = mk(p, rng.range(lmin, lmax), d, rng.range(0.45, 0.62), nrm, rng.f(), MAT_BUSH, first + bi as i32, layer, m, b.blossom);
                        if inset > 0.0 {
                            s.c[3] += 1.0;
                        }
                        out.push(s);
                    }
                }
            }
        }
    }
}

fn flower_strokes(world: &World, out: &mut Vec<Stroke>, rng: &mut Rng) {
    let t = &world.terrain;
    let spacing = 0.27;
    let n = (2.0 * 74.0 / spacing) as i32;
    for j in 0..n {
        for i in 0..n {
            let x = -74.0 + (i as f32 + rng.f()) * spacing;
            let z = -74.0 + (j as f32 + rng.f()) * spacing;
            let roll = rng.f();
            if x * x + z * z > 74.0 * 74.0 {
                continue;
            }
            let (dens, fam) = flower_field(x, z);
            if dens <= 0.0 || roll > dens * 0.68 {
                continue;
            }
            let tx = t.texel(x, z);
            let h = t.height(x, z);
            if tx[1] > 0.12 || h < WATER_Y + 0.25 || lake_r(x, z) < 1.1 {
                continue;
            }
            let nrm = t.normal(x, z);
            if nrm.y < 0.85 {
                continue;
            }
            let p = Vec3::new(x, h + 0.2, z);
            let dir = tangent_in_plane(nrm, rng.range(0.0, 6.28));
            let extra = fam + 0.1 + 0.8 * rng.f();
            out.push(mk(p, rng.range(0.13, 0.2), dir, rng.range(0.75, 0.95), (nrm + Vec3::Y).normalize(), rng.f(), MAT_FLOWER, -1, LAYER_FINE, MASK_DAB, extra));
        }
    }
}

/// Sky currents: a few swirl centres plus a slow horizontal drift.
pub fn sky_flow(d: Vec3) -> Vec3 {
    let centres = [
        (sky_dir(-1.75, 0.42), 1.0f32),
        (sky_dir(-0.6, 0.62), -0.8),
        (sky_dir(2.3, 0.5), 0.9),
        (sky_dir(0.7, 0.28), -0.7),
    ];
    let mut f = Vec3::Y.cross(d) * 0.35;
    for (c, s) in centres {
        let cosang = c.dot(d).clamp(-1.0, 1.0);
        let ang = cosang.acos();
        let wgt = (-(ang * ang) / 0.09).exp() * s;
        f += c.cross(d) * wgt * 2.5 / ang.max(0.05).min(1.0);
    }
    let f = f - d * f.dot(d);
    if f.length_squared() < 1e-8 {
        Vec3::Y.cross(d).normalize_or_zero()
    } else {
        f.normalize()
    }
}

pub fn sky_dir(az: f32, el: f32) -> Vec3 {
    Vec3::new(el.cos() * az.sin(), el.sin(), -el.cos() * az.cos())
}

fn sky_strokes(out: &mut Vec<Stroke>, rng: &mut Rng) {
    for (count, lmin, lmax, layer, ratio) in [(3800u32, 0.09, 0.15, LAYER_COARSE, 0.26), (8500, 0.045, 0.075, LAYER_FINE, 0.24)] {
        for k in 0..count {
            // fibonacci over the hemisphere, slightly below the horizon too
            let fy = -0.04 + 1.04 * (k as f32 + 0.5) / count as f32;
            let y = fy.powf(1.35).max(-0.04);
            let rr = (1.0 - y * y).max(0.0).sqrt();
            let phi = k as f32 * 2.39996 + rng.f() * 0.3;
            let d = Vec3::new(rr * phi.cos(), y, rr * phi.sin()).normalize();
            let f = sky_flow(d);
            let mask = if rng.f() < 0.55 { MASK_HOOK } else { MASK_TAPER };
            let mut s = mk(d, rng.range(lmin, lmax), f, ratio * rng.range(0.85, 1.15), -d, rng.f(), MAT_SKY, -1, LAYER_SKY, mask, 0.0);
            // remember the layer scale for the shader (coarse/fine toggle)
            s.d[3] = if layer == LAYER_COARSE { 0.0 } else { 1.0 };
            out.push(s);
        }
    }
}

impl StrokeSet {
    pub fn build(world: &World) -> Self {
        let mut rng = Rng(0x5eed_1234);
        let mut sky = Vec::new();
        sky_strokes(&mut sky, &mut rng);
        let mut ground = Vec::new();
        terrain_strokes(world, &mut ground, &mut rng);
        water_strokes(world, &mut ground, &mut rng);
        tree_strokes(world, &mut ground, &mut rng);
        landmark_strokes(world, &mut ground, &mut rng);
        bush_strokes(world, &mut ground, &mut rng);
        boulder_strokes(world, &mut ground, &mut rng);
        cliff_strokes(world, &mut ground, &mut rng);
        flower_strokes(world, &mut ground, &mut rng);

        // bucket by chunk and layer, shuffled inside each bucket so a budget
        // prefix is an unbiased subsample
        let n = CHUNKS_PER_SIDE;
        let mut buckets: Vec<[Vec<Stroke>; 4]> = (0..n * n).map(|_| Default::default()).collect();
        for s in ground {
            let cx = (((s.a[0] + 104.0) / CHUNK) as isize).clamp(0, n as isize - 1) as usize;
            let cz = (((s.a[2] + 104.0) / CHUNK) as isize).clamp(0, n as isize - 1) as usize;
            let is_obj = s.d[0] >= 16.0;
            let layer = if s.d[1] == LAYER_COARSE { 0 } else { 2 } + is_obj as usize;
            buckets[cz * n + cx][layer].push(s);
        }
        let mut strokes = Vec::new();
        let sky_start = 0;
        let sky_count = sky.len() as u32;
        strokes.extend(sky);
        let mut chunks = Vec::new();
        for b in buckets.iter_mut() {
            for l in b.iter_mut() {
                for i in (1..l.len()).rev() {
                    let j = (rng.f() * (i + 1) as f32) as usize;
                    l.swap(i, j.min(i));
                }
            }
            let all: Vec<&Stroke> = b.iter().flat_map(|l| l.iter()).collect();
            if all.is_empty() {
                continue;
            }
            let mut lo = Vec3::splat(f32::MAX);
            let mut hi = Vec3::splat(f32::MIN);
            for s in &all {
                let p = Vec3::new(s.a[0], s.a[1], s.a[2]);
                lo = lo.min(p - Vec3::splat(s.a[3] + 0.3));
                hi = hi.max(p + Vec3::splat(s.a[3] + 0.3));
            }
            let mut ranges = [(0u32, 0u32); 4];
            for (k, l) in b.iter().enumerate() {
                ranges[k] = (strokes.len() as u32, l.len() as u32);
                strokes.extend_from_slice(l);
            }
            chunks.push(Chunk { center: (lo + hi) * 0.5, radius: (hi - lo).length() * 0.5, ranges });
        }
        let _ = Vec2::ZERO;
        Self { strokes, sky_start, sky_count, chunks }
    }
}
