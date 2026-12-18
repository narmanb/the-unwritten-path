// Shared declarations: uniforms, noise, the scene SDFs (mirrors src/world.rs)
// and the artist palette used by both the underpainting and the strokes.

struct Globals {
    view_proj: mat4x4<f32>,
    cam_pos: vec4<f32>,    // xyz, w = time (s)
    cam_fwd: vec4<f32>,    // xyz, w = pigment tick (10 Hz counter, frozen when motion is off)
    cam_right: vec4<f32>,  // xyz, w = tan(fov_y / 2)
    cam_up: vec4<f32>,     // xyz, w = aspect
    res: vec4<f32>,        // internal width, height, 1/w, 1/h
    sun: vec4<f32>,        // dir xyz, w = wind strength
    q: vec4<f32>,          // terrain steps, max distance, motion 0/1, view mode
    s: vec4<f32>,          // layer mask, coarse fade end, fine fade end, reflections 0/1
    arch_c: vec4<f32>,
    mono_c: vec4<f32>,
    castle_c: vec4<f32>,
    island: vec4<f32>,     // xyz, w = number of trees
    anim: vec4<f32>,       // wind clock, sky clock, brush jitter level, near-detail radius (m)
    clouds: vec4<f32>,     // cloud clock, cover (< -0.5: no clouds), unused, unused
    trail: array<vec4<f32>, 4>,  // walker: ahead, now, 0.7 s and 1.4 s ago (x, z, strength)
    ring: vec4<f32>,       // terrain ring grid cells per side, base cell (m), flora stroke scale, unused
};

struct TreeData {
    a: vec4<f32>,  // base xyz, trunk radius
    b: vec4<f32>,  // crown/trunk top xyz, kind
    c: vec4<f32>,  // bound centre xyz, bound radius
    d: vec4<f32>,  // first blob, blob count
};

struct WorldData {
    trees: array<TreeData, 16>,
    blobs: array<vec4<f32>, 128>,
    misc: vec4<f32>,                 // w = number of props
    props: array<vec4<f32>, 48>,     // bushes then boulders: centre xyz, radius (< 0: boulder)
    lakes: array<vec4<f32>, 8>,      // world lakes: centre xz, reach, water level (count in misc.z)
};

@group(0) @binding(0) var<uniform> g: Globals;
@group(0) @binding(1) var<uniform> w: WorldData;
@group(0) @binding(2) var height_tex: texture_2d<f32>;
@group(0) @binding(3) var lin_samp: sampler;
@group(0) @binding(4) var slope_tex: texture_2d<f32>;   // steepest slope within 12 m (r) / 3 m (g) / 48 m (b)
// the wider world (4 km square, 2 m texels): height hi + lo, normal x, z
@group(0) @binding(5) var world_a: texture_2d<f32>;
// conifer, aspen, páramo, meadow variation
@group(0) @binding(6) var world_b: texture_2d<f32>;
// world slope bounds (4 m texels) within 10 m (r) / 30 m (g) / 100 m (b)
@group(0) @binding(7) var world_slope: texture_2d<f32>;

const EXT_HALF: f32 = 2048.0;
const WM_N: f32 = 2048.0;
const WS_N: f32 = 1024.0;
const TREELINE: f32 = 270.0;
const SNOWLINE: f32 = 430.0;

const WORLD_HALF: f32 = 100.0;
const WATER_Y: f32 = 0.0;
const PI: f32 = 3.14159265;

const MAT_SKY: f32 = 0.0;
const MAT_GRASS: f32 = 1.0;
const MAT_PATH: f32 = 2.0;
const MAT_WATER: f32 = 3.0;
const MAT_FOLIAGE: f32 = 4.0;
const MAT_BARK: f32 = 5.0;
const MAT_ARCH: f32 = 6.0;
const MAT_CASTLE: f32 = 7.0;
const MAT_MONOLITH: f32 = 8.0;
const MAT_ISLAND: f32 = 9.0;
const MAT_PLAIN: f32 = 10.0;
const MAT_ROOF: f32 = 11.0;
const MAT_ROCK: f32 = 12.0;
const MAT_BUSH: f32 = 13.0;
const MAT_FLOWER: f32 = 14.0;
const MAT_CLOUD: f32 = 15.0;

// ------------------------------------------------------------------ noise

fn pcg(v: u32) -> u32 {
    let state = v * 747796405u + 2891336453u;
    let word = ((state >> ((state >> 28u) + 4u)) ^ state) * 277803737u;
    return (word >> 22u) ^ word;
}

fn hash3i(x: i32, y: i32, z: i32) -> u32 {
    return pcg(bitcast<u32>(x) ^ pcg(bitcast<u32>(y) ^ pcg(bitcast<u32>(z))));
}

fn hash_f(h: u32) -> f32 {
    return f32(h >> 8u) / 16777216.0;
}

fn hash11(x: f32) -> f32 {
    return hash_f(pcg(bitcast<u32>(x)));
}

fn noise3(p: vec3<f32>) -> f32 {
    let i = floor(p);
    let f = p - i;
    let ix = i32(i.x);
    let iy = i32(i.y);
    let iz = i32(i.z);
    let u = f * f * (3.0 - 2.0 * f);
    let x00 = mix(hash_f(hash3i(ix, iy, iz)), hash_f(hash3i(ix + 1, iy, iz)), u.x);
    let x10 = mix(hash_f(hash3i(ix, iy + 1, iz)), hash_f(hash3i(ix + 1, iy + 1, iz)), u.x);
    let x01 = mix(hash_f(hash3i(ix, iy, iz + 1)), hash_f(hash3i(ix + 1, iy, iz + 1)), u.x);
    let x11 = mix(hash_f(hash3i(ix, iy + 1, iz + 1)), hash_f(hash3i(ix + 1, iy + 1, iz + 1)), u.x);
    return mix(mix(x00, x10, u.y), mix(x01, x11, u.y), u.z) * 2.0 - 1.0;
}

fn smin(a: f32, b: f32, k: f32) -> f32 {
    let h = clamp(0.5 + 0.5 * (b - a) / k, 0.0, 1.0);
    return mix(b, a, h) - k * h * (1.0 - h);
}

// ------------------------------------------------------------------ terrain

fn terrain_uv(xz: vec2<f32>) -> vec2<f32> {
    // texel centres: texel i sits at -H + 2H * i / (N - 1)
    let n = 512.0;
    let f = (xz + WORLD_HALF) / (2.0 * WORLD_HALF) * (n - 1.0);
    return (f + 0.5) / n;
}

// 1 inside the home map, 0 in the wider world (blended at the home edge)
fn home_w(xz: vec2<f32>) -> f32 {
    return 1.0 - smoothstep(92.0, 99.0, max(abs(xz.x), abs(xz.y)));
}

fn world_uv(xz: vec2<f32>) -> vec2<f32> {
    let f = (xz + EXT_HALF) / (2.0 * EXT_HALF) * (WM_N - 1.0);
    return (f + 0.5) / WM_N;
}

fn world_suv(xz: vec2<f32>) -> vec2<f32> {
    let f = (xz + EXT_HALF) / (2.0 * EXT_HALF) * (WS_N - 1.0);
    return (f + 0.5) / WS_N;
}

// World height, blended here at full precision. Phone GPUs may filter a
// half-float texture at half precision, which terraces 200-1000 m heights
// into 0.1-0.5 m steps; four exact texel loads avoid that.
fn world_height(xz: vec2<f32>) -> f32 {
    let f = clamp((xz + EXT_HALF) / (2.0 * EXT_HALF) * (WM_N - 1.0), vec2(0.0), vec2(WM_N - 1.001));
    let i = vec2<i32>(floor(f));
    let t = f - floor(f);
    let a = textureLoad(world_a, i, 0).rg;
    let b = textureLoad(world_a, i + vec2(1, 0), 0).rg;
    let c = textureLoad(world_a, i + vec2(0, 1), 0).rg;
    let d = textureLoad(world_a, i + vec2(1, 1), 0).rg;
    return mix(mix(a.x + a.y, b.x + b.y, t.x), mix(c.x + c.y, d.x + d.y, t.x), t.y);
}

// conifer, aspen, páramo, meadow (0 inside the home valley)
fn biome(xz: vec2<f32>) -> vec4<f32> {
    return textureSampleLevel(world_b, lin_samp, world_uv(xz), 0.0);
}

// height, path weight, meadow variation, path angle
fn terrain_sample(xz: vec2<f32>) -> vec4<f32> {
    let hw = home_w(xz);
    var t = vec4(0.0);
    if (hw > 0.0) {
        t = textureSampleLevel(height_tex, lin_samp, terrain_uv(xz), 0.0);
    }
    if (hw < 1.0) {
        let b = textureSampleLevel(world_b, lin_samp, world_uv(xz), 0.0);
        t = mix(vec4(world_height(xz), 0.0, b.a * 2.0 - 1.0, 0.0), t, hw);
    }
    return t;
}

fn terrain_h(xz: vec2<f32>) -> f32 {
    let hw = home_w(xz);
    var h = 0.0;
    if (hw > 0.0) {
        h = textureSampleLevel(height_tex, lin_samp, terrain_uv(xz), 0.0).r;
    }
    if (hw < 1.0) {
        h = mix(world_height(xz), h, hw);
    }
    return h;
}

fn terrain_normal(xz: vec2<f32>) -> vec3<f32> {
    let hw = home_w(xz);
    var n = vec3(0.0, 1.0, 0.0);
    if (hw > 0.0) {
        let e = 0.4;
        let dx = terrain_h(xz + vec2(e, 0.0)) - terrain_h(xz - vec2(e, 0.0));
        let dz = terrain_h(xz + vec2(0.0, e)) - terrain_h(xz - vec2(0.0, e));
        n = normalize(vec3(-dx, 2.0 * e, -dz));
    }
    if (hw < 1.0) {
        // the world map stores per-texel normals: interpolated, so the 2 m
        // grid doesn't show as facets in the light
        let a = textureSampleLevel(world_a, lin_samp, world_uv(xz), 0.0);
        let wn = normalize(vec3(a.b, sqrt(max(1.0 - a.b * a.b - a.a * a.a, 0.0)), a.a));
        n = normalize(mix(wn, n, hw));
    }
    return n;
}

// water level of the world lake covering this point (-1e4 if none)
fn lake_level(xz: vec2<f32>) -> f32 {
    var lv = -1.0e4;
    let nl = u32(w.misc.z);
    for (var i = 0u; i < nl; i++) {
        let l = w.lakes[i];
        if (distance(xz, l.xy) < l.z) {
            lv = max(lv, l.w);
        }
    }
    return lv;
}

// bare rock above the treeline on moderate slopes too (talus, granite)
fn alpine_rock(p: vec3<f32>, n: vec3<f32>) -> f32 {
    let hi = smoothstep(TREELINE + 10.0, TREELINE + 110.0, p.y + 30.0 * noise3(p * 0.03));
    return hi * smoothstep(0.06, 0.22, 1.0 - n.y + 0.08 * noise3(p * 0.21));
}

// snow cover: high and not too steep
fn snow_w(p: vec3<f32>, n: vec3<f32>) -> f32 {
    let line = SNOWLINE + 45.0 * noise3(vec3(p.x * 0.012, 2.0, p.z * 0.012)) + 12.0 * noise3(p * 0.09);
    return smoothstep(line - 25.0, line + 25.0, p.y) * smoothstep(0.42, 0.68, n.y + 0.15 * noise3(p * 0.15));
}

// ------------------------------------------------------------------ SDF objects

fn sd_torus_xy(q: vec3<f32>, big: f32, small: f32) -> f32 {
    return length(vec2(length(q.xy) - big, q.z)) - small;
}

fn sd_box(q: vec3<f32>, b: vec3<f32>) -> f32 {
    let d = abs(q) - b;
    return length(max(d, vec3(0.0))) + min(max(d.x, max(d.y, d.z)), 0.0);
}

fn sd_cyl_y(q: vec3<f32>, r: f32, y0: f32, y1: f32) -> f32 {
    let d = vec2(length(q.xz) - r, abs(q.y - (y0 + y1) * 0.5) - (y1 - y0) * 0.5);
    return min(max(d.x, d.y), 0.0) + length(max(d, vec2(0.0)));
}

fn sd_cone_y(q: vec3<f32>, r: f32, y0: f32, y1: f32) -> f32 {
    let h = abs(y1 - y0);
    let t = clamp((q.y - y0) / (y1 - y0), 0.0, 1.0);
    let rad = r * (1.0 - t);
    let side = (length(q.xz) - rad) * h / sqrt(h * h + r * r);
    return max(max(side, min(y0, y1) - q.y), q.y - max(y0, y1));
}

fn arch_sdf(p: vec3<f32>) -> f32 {
    let q = p - g.arch_c.xyz;
    let ring = sd_torus_xy(q, 5.4, 0.85);
    let ang = atan2(q.x, q.y);
    let wedge = (abs(ang) - 0.36) * length(q.xy);
    let cut = max(ring, -wedge);
    let q2 = q - vec3(0.0, 2.9 + g.mono_c.w, 0.0);
    let ring2 = sd_torus_xy(q2, 5.4, 0.85);
    let ang2 = atan2(q2.x, q2.y);
    let wedge2 = (abs(ang2) - 0.27) * length(q2.xy);
    return min(cut, max(ring2, wedge2)) + 0.05 * noise3(p * 2.1);
}

fn monolith_sdf(p: vec3<f32>) -> f32 {
    var q = p - g.mono_c.xyz;
    q.x -= 0.022 * q.y * q.y;
    let a = q.y * 0.11;
    let s = sin(a);
    let c = cos(a);
    let r = vec3(c * q.x - s * q.z, q.y - 11.0, s * q.x + c * q.z);
    return (sd_box(r, vec3(1.2, 11.0, 0.65)) - 0.15) * 0.6;
}

fn sd_rect(p: vec2<f32>, b: vec2<f32>) -> f32 {
    let d = abs(p) - b;
    return length(max(d, vec2(0.0))) + min(max(d.x, d.y), 0.0);
}

fn crenel(s: f32, period: f32) -> f32 {
    let u = s / period;
    return abs(u - floor(u) - 0.5) * period - 0.36;
}

fn crenel_tower(q: vec3<f32>, r: f32, top: f32) -> f32 {
    let body = sd_cyl_y(q, r, -3.0, top + 1.2);
    let a = atan2(q.z, q.x) / (2.0 * PI) * 10.0;
    let notch = max(top - q.y, (abs(a - floor(a) - 0.5) - 0.21) * 2.0 * PI * r / 10.0);
    let hollow = sd_cyl_y(q, r - 0.7, top, top + 3.0);
    return max(max(body, -notch), -hollow);
}

// mirrors world.rs castle_parts: (walls, towers, roofs)
fn castle_parts(q: vec3<f32>) -> vec3<f32> {
    let qxz = q.xz;
    let ring = max(sd_rect(qxz, vec2(12.8, 10.8)), -sd_rect(qxz, vec2(11.2, 9.2)));
    let along = select(q.z, q.x, abs(q.z) - 10.0 > abs(q.x) - 12.0);
    var walls = max(max(max(ring, q.y - 8.2), -3.0 - q.y), -max(7.0 - q.y, crenel(along, 1.6)));
    let block = max(sd_box(q - vec3(0.0, 3.2, 10.4), vec3(3.4, 6.2, 1.8)), -max(8.4 - q.y, crenel(q.x, 1.6)));
    walls = min(walls, block);
    let tq = vec3(abs(q.x) - 12.0, q.y, abs(q.z) - 10.0);
    var towers: f32;
    var roofs: f32;
    if (q.z > 0.0) {
        towers = crenel_tower(tq, 2.6, 11.0);
        roofs = 1e9;
    } else {
        towers = sd_cyl_y(tq, 2.6, -3.0, 11.0);
        roofs = sd_cone_y(tq, 3.1, 10.8, 15.8);
    }
    let gq = vec3(abs(q.x) - 3.6, q.y, q.z - 11.0);
    towers = min(towers, crenel_tower(gq, 2.0, 10.0));
    let kq = q - vec3(1.0, 0.0, -5.4);
    let k_along = select(kq.z, kq.x, abs(kq.z) - 3.8 > abs(kq.x) - 5.0);
    let keep = max(max(sd_box(kq - vec3(0.0, 2.1, 0.0), vec3(5.0, 8.1, 3.8)), -max(9.0 - kq.y, crenel(k_along, 1.5))),
        -sd_box(kq - vec3(0.0, 11.0, 0.0), vec3(4.3, 2.0, 3.1)));
    walls = min(walls, keep);
    var lt = q - vec3(4.5, 0.0, -3.0);
    lt.x -= 0.0065 * max(lt.y, 0.0) * max(lt.y, 0.0);
    towers = min(towers, sd_cyl_y(lt, 1.3, -3.0, 22.0) * 0.8);
    roofs = min(roofs, sd_cone_y(lt, 1.8, 21.8, 26.5) * 0.8);
    let st = q - vec3(-3.6, 0.0, -8.4);
    towers = min(towers, sd_cyl_y(st, 1.1, -3.0, 12.5));
    roofs = min(roofs, sd_cone_y(st, 1.5, 12.3, 15.6));
    let hq = q - vec3(-8.7, 0.0, 0.8);
    walls = min(walls, sd_box(hq - vec3(0.0, 1.0, 0.0), vec3(2.5, 4.0, 5.4)));
    let ry = hq.y - 5.0;
    roofs = min(roofs, max(max(abs(hq.x) * 0.77 + ry * 0.64 - 2.9 * 0.77, -ry), abs(hq.z) - 5.8));
    let wq = q - vec3(5.0, 0.0, 4.5);
    walls = min(walls, max(sd_cyl_y(wq, 0.85, -1.0, 0.95), -sd_cyl_y(wq, 0.55, -0.5, 2.0)));
    let gate = max(min(sd_rect(vec2(q.x, q.y + 0.4), vec2(1.6, 3.6)), length(vec2(q.x, q.y - 3.2)) - 1.6), abs(q.z - 10.6) - 3.0);
    walls = max(walls, -gate);
    towers = max(towers, -gate);
    return vec3(walls, towers, roofs);
}

fn castle_sdf(p: vec3<f32>) -> vec2<f32> {
    let c = castle_parts(p - g.castle_c.xyz);
    let w = min(c.x, c.y);
    if (c.z < w) {
        return vec2(c.z, MAT_ROOF);
    }
    return vec2(w, MAT_CASTLE);
}

// mirrors world.rs boulder_sdf
fn boulder_sdf(c: vec3<f32>, r: f32, p: vec3<f32>) -> f32 {
    let q = p - c;
    let e = length(vec3(q.x, q.y * 1.35, q.z * 1.1)) - r;
    return (e * 0.72 + 0.22 * r * noise3(p * 0.9 + vec3(3.1)) + 0.06 * r * noise3(p * 3.0)) * 0.8;
}

// mirrors world.rs rockiness: bare rock on steep ground, green patches left
fn rockiness(p: vec3<f32>, n: vec3<f32>) -> f32 {
    let steep = smoothstep(0.3, 0.45, (1.0 - n.y) + 0.2 * noise3(p * 0.25));
    let veg = smoothstep(0.3, 0.55, noise3(vec3(p.x * 0.18, p.y * 0.8, p.z * 0.18)));
    return steep * (1.0 - 0.9 * veg);
}

// mirrors world.rs bush_sdf
fn bush_sdf(b: vec4<f32>, p: vec3<f32>) -> f32 {
    let q = p - b.xyz;
    let e = length(vec3(q.x, q.y / 0.72, q.z)) - b.w;
    return e * 0.7 + 0.26 * b.w * noise3(p * 1.4);
}

// mirrors world.rs flower_field: (density, colour family 0..3)
fn flower_field(xz: vec2<f32>) -> vec2<f32> {
    let f = noise3(vec3(xz.x * 0.08, 5.3, xz.y * 0.08)) + 0.35 * noise3(vec3(xz.x * 0.23, 2.1, xz.y * 0.23));
    let dens = smoothstep(0.28, 0.62, f);
    let fam = noise3(vec3(xz.x * 0.045 + 7.7, 9.1, xz.y * 0.045)) * 0.5 + 0.5;
    return vec2(dens, clamp(floor(fam * 4.0), 0.0, 3.0));
}

fn flower_color(fam: f32) -> vec3<f32> {
    if (fam < 0.5) {
        return vec3(0.90, 0.20, 0.14);   // poppies
    } else if (fam < 1.5) {
        return vec3(0.99, 0.82, 0.22);   // buttercups
    } else if (fam < 2.5) {
        return vec3(0.97, 0.95, 0.88);   // daisies
    }
    return vec3(0.56, 0.42, 0.90);       // cornflower violet
}

fn island_sdf(p: vec3<f32>) -> f32 {
    let q = p - g.island.xyz;
    let top = (length(vec3(q.x / 7.0, q.y / 1.4, q.z / 7.0)) - 1.0) * 1.3;
    let cone = sd_cone_y(q, 6.6, 0.0, -10.0);
    return smin(top, cone, 1.2) + 0.45 * noise3(p * 0.45);
}

// Wind sway of tree i at height y: a horizontal shear growing with height.
// Shared by the underpainting (tree_sdf) and the strokes, so the painted
// tree and its brush marks always move together.
fn tree_wind(i: u32, y: f32) -> vec3<f32> {
    let t = w.trees[i];
    let sway = clamp((y - t.a.y) / t.d.z, 0.0, 1.0);
    let wind = g.sun.w * g.q.z;
    let wt = g.anim.x;
    let phase = dot(t.a.xz, vec2(0.11, 0.07));
    let gust = 0.5 + 0.5 * sin(wt * 0.7 - phase * 1.3);
    let wd = vec3(0.8, 0.0, 0.6);
    return wd * wind * sway * sway * (0.18 + 0.3 * gust) * (sin(wt * 1.4 - phase) * 0.6 + 0.4);
}

// largest sideways reach of the sway (for bounds and step safety)
fn tree_wind_max() -> f32 {
    return 0.48 * g.sun.w * g.q.z;
}

fn tree_sdf(i: u32, p_in: vec3<f32>) -> vec2<f32> {
    let t = w.trees[i];
    // the tree on the floating island rides along with it
    var p = p_in - vec3(0.0, select(0.0, g.castle_c.w, f32(i) == g.arch_c.w), 0.0);
    // undo the wind shear (exact: it only moves points sideways)
    p -= tree_wind(i, p.y);
    // the shear stretches distances a little; step a bit shorter to stay safe
    let lip = 1.0 / (1.0 + 2.0 * tree_wind_max() / t.d.z);
    let pa = p - t.a.xyz;
    let ba = t.b.xyz - t.a.xyz;
    let h = clamp(dot(pa, ba) / dot(ba, ba), 0.0, 1.0);
    let trunk = length(pa - ba * h) - t.a.w * (1.15 - 0.45 * h);
    let first = u32(t.d.x);
    let count = u32(t.d.y);
    var crown = 1e9;
    for (var k = 0u; k < count; k++) {
        let b = w.blobs[first + k];
        let d = length(p - b.xyz) - b.w;
        crown = select(smin(crown, d, 0.6), d, k == 0u);
    }
    let lumpy = select(0.0, 0.35, t.b.w < 0.5);
    crown += 0.3 * noise3(p * 0.95) + 0.12 * noise3(p * 2.7) + lumpy * noise3(p * 0.42 + vec3(17.0));
    if (crown < trunk) {
        return vec2(crown * lip, MAT_FOLIAGE);
    }
    return vec2(trunk * lip, MAT_BARK);
}

// ------------------------------------------------------------------ palette & light

fn ramp3(s: vec3<f32>, m: vec3<f32>, l: vec3<f32>, k: f32) -> vec3<f32> {
    let kk = clamp(k, 0.0, 1.0);
    if (kk < 0.5) {
        return mix(s, m, kk * 2.0);
    }
    return mix(m, l, (kk - 0.5) * 2.0);
}

fn sky_color(rd: vec3<f32>) -> vec3<f32> {
    let y = rd.y;
    let zen = vec3(0.16, 0.27, 0.66);
    let mid = vec3(0.40, 0.58, 0.88);
    let hor = vec3(0.98, 0.84, 0.66);
    var c = mix(hor, mid, smoothstep(0.0, 0.22, y));
    c = mix(c, zen, smoothstep(0.2, 0.75, y));
    let sd = max(dot(rd, g.sun.xyz), 0.0);
    c += vec3(1.0, 0.72, 0.38) * (pow(sd, 8.0) * 0.35 + pow(sd, 90.0) * 0.6);
    // below the horizon: lavender haze over the distant plain
    c = mix(c, vec3(0.62, 0.58, 0.82), smoothstep(0.0, -0.08, y));
    return c;
}

// ------------------------------------------------------------------ clouds
// Two layers of clouds on flat sheets above the world, drifting with the wind:
// a low, faster, puffy layer and a high, slower, wispy one. Positions in
// "cloud space" move with the cloud, so a cloud keeps its shape as it travels.

const CLOUD_H0: f32 = 160.0;
const CLOUD_H1: f32 = 260.0;

fn cloud_offset(layer: u32) -> vec2<f32> {
    let t = g.clouds.x;
    if (layer == 0u) {
        return vec2(0.8, 0.6) * t * 7.0;
    }
    return vec2(0.95, 0.31) * t * 3.5;
}

fn cloud_density(q: vec2<f32>, layer: u32) -> f32 {
    // patches a few hundred metres across, so there are usually some
    // overhead as well as on the horizon
    var s = q / select(300.0, 470.0, layer == 1u);
    if (layer == 1u) {
        s.x *= 0.45;   // the high layer is stretched into streaks
    }
    let evolve = g.clouds.x * 0.004;
    var f = 0.0;
    var a = 0.55;
    for (var i = 0; i < 4; i++) {
        f += a * noise3(vec3(s, f32(layer) * 13.0 + evolve));
        s = s * 2.03 + vec2(1.7, 9.2);
        a *= 0.5;
    }
    let cover = g.clouds.y - select(0.0, 0.12, layer == 1u);
    return smoothstep(0.08, 0.40, f + cover);
}

fn cloud_colour(rd: vec3<f32>, lit: f32) -> vec3<f32> {
    var c = mix(vec3(0.55, 0.56, 0.80), vec3(1.0, 0.97, 0.90), lit);
    c += vec3(1.0, 0.82, 0.55) * pow(max(dot(rd, g.sun.xyz), 0.0), 6.0) * 0.35;
    return c;
}

// the sky with its clouds, for the underpainting and the sky strokes
fn sky_with_clouds(rd: vec3<f32>) -> vec3<f32> {
    var c = sky_color(rd);
    if (g.clouds.y < -0.5 || rd.y < 0.01) {
        return c;
    }
    // high layer first, the low layer in front of it
    for (var k = 0u; k < 2u; k++) {
        let l = 1u - k;
        // cloud layers keep their height above the viewer, so they stay
        // overhead in the mountains too
        let h = select(CLOUD_H0, CLOUD_H1, l == 1u);
        let t = h / rd.y;
        let q = g.cam_pos.xz + rd.xz * t - cloud_offset(l);
        let dens = cloud_density(q, l);
        if (dens > 0.001) {
            let sun_xz = normalize(g.sun.xz);
            let lit = 1.0 - 0.55 * cloud_density(q + sun_xz * 60.0, l);
            let fade = exp(-t / 3200.0) * smoothstep(0.01, 0.1, rd.y);
            // stronger overhead, where the cloud strokes are sparser on screen
            c = mix(c, cloud_colour(rd, lit), min(dens * 1.15, 1.0) * fade * mix(0.85, 1.0, smoothstep(0.3, 0.8, rd.y)));
        }
    }
    return c;
}

fn haze(c: vec3<f32>, dist: f32, rd: vec3<f32>) -> vec3<f32> {
    let f = (1.0 - exp(-dist / 140.0)) * 0.66;
    let hz = mix(vec3(0.70, 0.66, 0.86), vec3(0.98, 0.82, 0.66), pow(max(dot(rd, g.sun.xyz), 0.0), 4.0) * 0.6);
    // far away the haze lifts toward a cool blue-violet, and a little of the
    // light and shade comes back so distant ranges still read as mountains
    let far = smoothstep(250.0, 1800.0, dist);
    let lum = dot(c, vec3(0.3, 0.5, 0.2));
    let hz_far = mix(hz, vec3(0.58, 0.62, 0.88), 0.45) * (0.82 + 0.42 * lum);
    return mix(c, mix(hz, hz_far, far), f * (1.0 - 0.18 * far));
}

// soft analytic shadow from tree crowns (sphere occluders), 1 = lit
fn tree_shadow(p: vec3<f32>) -> f32 {
    var lit = 1.0;
    let n = u32(g.island.w);
    for (var i = 0u; i < n; i++) {
        let t = w.trees[i];
        let first = u32(t.d.x);
        // one big sphere approximating the crown: first blob of the tree
        let b = w.blobs[first];
        let oc = b.xyz - p;
        let tca = dot(oc, g.sun.xyz);
        if (tca > 0.0) {
            let d = sqrt(max(dot(oc, oc) - tca * tca, 0.0));
            let r = b.w * select(1.25, 1.0, t.b.w > 0.5);
            lit = min(lit, smoothstep(r * 0.55, r * 1.25, d));
        }
    }
    return lit;
}

struct Palette {
    s: vec3<f32>,
    m: vec3<f32>,
    l: vec3<f32>,
};

fn palette_for(mat: f32, p: vec3<f32>, n: vec3<f32>, extra: f32) -> Palette {
    var pal: Palette;
    if (mat < 1.5) {
        // grass / meadow, extra = meadow variation
        let mv = smoothstep(-0.15, 0.35, extra);
        pal.s = mix(vec3(0.12, 0.17, 0.38), vec3(0.26, 0.17, 0.42), mv);
        pal.m = mix(vec3(0.27, 0.50, 0.30), vec3(0.58, 0.56, 0.26), mv);
        pal.l = mix(vec3(0.80, 0.86, 0.42), vec3(0.98, 0.80, 0.42), mv);
        if (home_w(p.xz) < 1.0) {
            pal = world_ground(pal, p, n, mv);
        }
    } else if (mat < 2.5) {
        pal.s = vec3(0.40, 0.27, 0.52);
        pal.m = vec3(0.80, 0.56, 0.30);
        pal.l = vec3(1.00, 0.87, 0.60);
    } else if (mat < 3.5) {
        pal.s = vec3(0.05, 0.11, 0.36);
        pal.m = vec3(0.16, 0.38, 0.62);
        pal.l = vec3(0.62, 0.80, 0.90);
    } else if (mat < 4.5) {
        pal.s = vec3(0.08, 0.16, 0.30);
        pal.m = vec3(0.18, 0.42, 0.24);
        pal.l = vec3(0.72, 0.82, 0.32);
        if (extra >= 9.5) {
            pal = flora_palette(extra, false);
        }
    } else if (mat < 5.5) {
        pal.s = vec3(0.20, 0.12, 0.30);
        pal.m = vec3(0.46, 0.28, 0.24);
        pal.l = vec3(0.84, 0.58, 0.36);
        if (extra >= 9.5) {
            pal = flora_palette(extra, true);
        }
    } else if (mat < 6.5) {
        pal.s = vec3(0.34, 0.28, 0.56);
        pal.m = vec3(0.86, 0.60, 0.50);
        pal.l = vec3(1.00, 0.92, 0.74);
    } else if (mat < 7.5) {
        pal.s = vec3(0.36, 0.30, 0.62);
        pal.m = vec3(0.88, 0.64, 0.70);
        pal.l = vec3(1.00, 0.93, 0.82);
    } else if (mat < 8.5) {
        pal.s = vec3(0.04, 0.08, 0.24);
        pal.m = vec3(0.10, 0.28, 0.50);
        pal.l = vec3(0.96, 0.76, 0.32);
    } else if (mat < 9.5) {
        let top = smoothstep(0.35, 0.75, n.y);
        pal.s = mix(vec3(0.30, 0.14, 0.28), vec3(0.16, 0.22, 0.42), top);
        pal.m = mix(vec3(0.72, 0.36, 0.24), vec3(0.30, 0.52, 0.28), top);
        pal.l = mix(vec3(0.99, 0.70, 0.44), vec3(0.84, 0.86, 0.42), top);
    } else if (mat < 10.5) {
        pal.s = vec3(0.46, 0.42, 0.70);
        pal.m = vec3(0.62, 0.58, 0.82);
        pal.l = vec3(0.86, 0.76, 0.80);
    } else if (mat < 11.5) {
        pal.s = vec3(0.10, 0.14, 0.46);
        pal.m = vec3(0.20, 0.34, 0.78);
        pal.l = vec3(0.60, 0.74, 1.00);
    } else if (mat < 12.5) {
        // grey limestone at home: warm grey shadow (a blue one read as sky holes)
        // (warmer and deeper than before, so the face reads as solid rock
        // through the haze, not as a pale fog bank)
        pal.s = vec3(0.24, 0.21, 0.30);
        pal.m = vec3(0.54, 0.49, 0.46);
        pal.l = vec3(0.88, 0.80, 0.64);
        if (home_w(p.xz) < 1.0) {
            // granite in the mountains: rosy grey, violet shadow; snow on ledges
            var gr: Palette;
            gr.s = vec3(0.28, 0.22, 0.36);
            gr.m = vec3(0.60, 0.52, 0.54);
            gr.l = vec3(0.96, 0.86, 0.78);
            let k = 1.0 - home_w(p.xz);
            pal.s = mix(pal.s, gr.s, k);
            pal.m = mix(pal.m, gr.m, k);
            pal.l = mix(pal.l, gr.l, k);
            let sw = snow_w(p, n) * 0.8;
            pal.s = mix(pal.s, vec3(0.42, 0.46, 0.74), sw);
            pal.m = mix(pal.m, vec3(0.80, 0.84, 0.96), sw);
            pal.l = mix(pal.l, vec3(1.0, 0.98, 0.94), sw);
        }
    } else {
        // bushes: deeper, bluer greens than the trees
        pal.s = vec3(0.05, 0.13, 0.28);
        pal.m = vec3(0.13, 0.36, 0.24);
        pal.l = vec3(0.60, 0.78, 0.30);
    }
    return pal;
}

// how much room the ground leaves for wildflowers: none in forest shade, on
// snow or rock, few on the páramo
fn flower_room(p: vec3<f32>, n: vec3<f32>) -> f32 {
    if (home_w(p.xz) >= 1.0) {
        return 1.0;
    }
    let b = biome(p.xz);
    let k = (1.0 - smoothstep(0.1, 0.4, b.r)) * (1.0 - 0.7 * b.b) * (1.0 - smoothstep(TREELINE, TREELINE + 60.0, p.y));
    return mix(k, 1.0, home_w(p.xz));
}

// the wider world's ground: alpine meadow, forest floor, tundra, páramo, snow
fn world_ground(home: Palette, p: vec3<f32>, n: vec3<f32>, mv: f32) -> Palette {
    var pal = home;
    let b = biome(p.xz);
    // forest floor under the conifers: dark needles and shade
    let fo = smoothstep(0.15, 0.6, b.r);
    pal.s = mix(pal.s, vec3(0.05, 0.09, 0.22), fo);
    pal.m = mix(pal.m, vec3(0.15, 0.28, 0.21), fo);
    pal.l = mix(pal.l, vec3(0.50, 0.58, 0.30), fo);
    // tundra above the treeline: olive, ochre and rust
    let tl = TREELINE + 20.0 * noise3(vec3(p.x * 0.02, 5.0, p.z * 0.02));
    let tu = smoothstep(tl - 30.0, tl + 30.0, p.y);
    pal.s = mix(pal.s, vec3(0.26, 0.18, 0.34), tu);
    pal.m = mix(pal.m, mix(vec3(0.55, 0.50, 0.30), vec3(0.62, 0.42, 0.26), mv), tu);
    pal.l = mix(pal.l, vec3(0.92, 0.80, 0.52), tu);
    // páramo: golden tussock with silver-green notes
    let pa = smoothstep(0.1, 0.6, b.b);
    pal.s = mix(pal.s, vec3(0.30, 0.22, 0.38), pa);
    pal.m = mix(pal.m, mix(vec3(0.66, 0.56, 0.28), vec3(0.52, 0.58, 0.44), mv), pa);
    pal.l = mix(pal.l, vec3(0.98, 0.86, 0.52), pa);
    // snow
    let sw = snow_w(p, n);
    pal.s = mix(pal.s, vec3(0.42, 0.46, 0.74), sw);
    pal.m = mix(pal.m, vec3(0.80, 0.84, 0.96), sw);
    pal.l = mix(pal.l, vec3(1.0, 0.98, 0.94), sw);
    return pal;
}

// conifer (10), aspen (11; fraction > 0.5 = a golden grove), frailejón (12)
fn flora_palette(extra: f32, bark: bool) -> Palette {
    var pal: Palette;
    let kind = floor(extra + 0.001) - 10.0;
    let f = fract(extra);
    if (bark) {
        if (kind < 0.5) {
            pal.s = vec3(0.16, 0.10, 0.22);
            pal.m = vec3(0.36, 0.24, 0.22);
            pal.l = vec3(0.70, 0.50, 0.36);
        } else if (kind < 1.5) {
            // aspen: white bark
            pal.s = vec3(0.36, 0.34, 0.50);
            pal.m = vec3(0.82, 0.80, 0.74);
            pal.l = vec3(1.0, 0.98, 0.92);
        } else {
            // frailejón: shaggy skirt of old grey-brown leaves
            pal.s = vec3(0.38, 0.32, 0.30);
            pal.m = vec3(0.64, 0.56, 0.44);
            pal.l = vec3(0.86, 0.78, 0.62);
        }
        return pal;
    }
    if (kind < 0.5) {
        // spruce and fir: deep blue-green
        pal.s = vec3(0.03, 0.08, 0.20);
        pal.m = vec3(0.08, 0.26, 0.24);
        pal.l = vec3(0.40, 0.56, 0.34);
    } else if (kind < 1.5) {
        if (f > 0.5) {
            pal.s = vec3(0.32, 0.20, 0.22);
            pal.m = vec3(0.88, 0.62, 0.18);
            pal.l = vec3(1.0, 0.92, 0.48);
        } else {
            pal.s = vec3(0.10, 0.20, 0.28);
            pal.m = vec3(0.38, 0.60, 0.26);
            pal.l = vec3(0.88, 0.94, 0.48);
        }
    } else {
        // frailejón rosette: woolly silver-green
        pal.s = vec3(0.24, 0.32, 0.36);
        pal.m = vec3(0.54, 0.64, 0.50);
        pal.l = vec3(0.84, 0.90, 0.72);
    }
    return pal;
}

// light value in 0..1 used to pick along the palette ramp
fn light_k(mat: f32, p: vec3<f32>, n: vec3<f32>) -> f32 {
    var k = 0.5 + 0.55 * dot(n, g.sun.xyz);
    if ((mat < 2.5 || (mat > 8.5 && mat < 9.5)) && max(abs(p.x), abs(p.z)) < 130.0) {
        k *= mix(0.42, 1.0, tree_shadow(p));
    }
    if (mat > 3.5 && mat < 4.5) {
        k = k * 0.85 + 0.1;
    }
    return k;
}

fn shade(mat: f32, p: vec3<f32>, n: vec3<f32>, extra: f32, kofs: f32) -> vec3<f32> {
    let pal = palette_for(mat, p, n, extra);
    let k = light_k(mat, p, n) + kofs;
    var c = ramp3(pal.s, pal.m, pal.l, k);
    // cool sky fill from above on shadow sides
    c += vec3(0.05, 0.07, 0.16) * max(n.y, 0.0) * (1.0 - clamp(k, 0.0, 1.0));
    return c;
}
