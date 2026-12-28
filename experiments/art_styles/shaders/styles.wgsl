// The four art styles. Every mark is placed in world space: on the ground,
// on a wall, or on a plant. Nothing here looks at a finished picture.
// STYLE is prepended at build time: 0 paper cutout, 1 stained glass,
// 2 woodblock print, 3 ink that paints itself. PRINT: cut sheets (style 0)
// printed with the woodblock inks and carved marks. BLOCK: the ink sketch
// (style 3) that fills with woodblock colours where you have walked.

@group(1) @binding(0) var facts: texture_2d<f32>;
@group(1) @binding(1) var walked: texture_2d<f32>;

const PAPER: u32 = 0u;
const GLASS: u32 = 1u;
const WOOD: u32 = 2u;
const INK: u32 = 3u;

const NEAR_Z: f32 = 0.05;
const FAR_Z: f32 = 8000.0;
const KEY: vec3<f32> = vec3<f32>(0.09, 0.12, 0.22);      // woodblock key block
const LEAD: vec3<f32> = vec3<f32>(0.035, 0.035, 0.05);
const SHEET: vec3<f32> = vec3<f32>(0.955, 0.935, 0.885); // blank paper
const SUMI: vec3<f32> = vec3<f32>(0.10, 0.11, 0.15);

struct PaintOut {
    @location(0) col: vec4<f32>,
    // id (negative: takes no outline), distance, facing, ink amount
    @location(1) info: vec4<f32>,
    @builtin(frag_depth) depth: f32,
};

fn depth_of(vd: f32) -> f32 {
    return clamp(FAR_Z / (FAR_Z - NEAR_Z) * (vd - NEAR_Z) / max(vd, NEAR_Z), 0.0, 1.0);
}
fn px_ang() -> f32 { return 2.0 * g.cam_right.w * g.ring.w; }
fn lum(c: vec3<f32>) -> f32 { return dot(c, vec3(0.3, 0.55, 0.15)); }
fn sat(c: vec3<f32>, k: f32) -> vec3<f32> { return max(mix(vec3(lum(c)), c, k), vec3(0.0)); }
fn h2(c: vec2<i32>, s: i32) -> vec2<f32> {
    let h = hash3i(c.x, s, c.y);
    return vec2(hash_f(h), hash_f(pcg(h)));
}
fn gust(xz: vec2<f32>) -> f32 {
    let q = xz * 0.055 - vec2(0.8, 0.6) * g.anim.x * 0.32;
    return smoothstep(-0.25, 0.55, noise3(vec3(q.x, 4.0, q.y)));
}
// 1 inside a line of half width w (metres) with a soft edge one pixel wide
fn line_w(d: f32, w: f32, foot: f32) -> f32 {
    return 1.0 - smoothstep(w - 0.6 * foot, w + 0.6 * foot, d);
}

// ------------------------------------------------------------------ ink map
// How far the ink has soaked past this spot (m, negative: still blank)
fn soaked(p: vec3<f32>) -> f32 {
    let q = clamp((p.xz + EXT_HALF) / 2.0 - 0.5, vec2(0.0), vec2(2046.0));
    let i = vec2<i32>(floor(q));
    let f = q - floor(q);
    let v = mix(mix(textureLoad(walked, i, 0).r, textureLoad(walked, i + vec2(1, 0), 0).r, f.x),
        mix(textureLoad(walked, i + vec2(0, 1), 0).r, textureLoad(walked, i + vec2(1, 1), 0).r, f.x), f.y);
    return (v * 255.0 - 128.0) * 0.5;
}
fn bleed(p: vec3<f32>) -> f32 {
    let d = soaked(p);
    // runs and fingers along the front
    return d + 7.0 * noise3(p * 0.11) + 3.0 * noise3(p * 0.45) + 1.0 * noise3(p * 1.9);
}
// x: how much colour, y: the dark rim where the wash dried
fn wash_at(p: vec3<f32>) -> vec2<f32> {
    let d = bleed(p);
    return vec2(smoothstep(-0.5, 5.0, d), smoothstep(-0.8, 0.3, d) * (1.0 - smoothstep(0.3, 3.0, d)));
}

// ------------------------------------------------------------------ shards

struct Shard {
    site: vec2<f32>,
    edge: f32,      // distance to the border (m)
    key: f32,       // random per piece
    size: f32,
};

fn voro(q: vec2<f32>, s: f32, salt: i32) -> Shard {
    let u = q / s;
    let c = vec2<i32>(floor(u));
    var bd = 1e9;
    var bs = vec2(0.0);
    var bc = c;
    for (var j = -1; j <= 1; j++) {
        for (var i = -1; i <= 1; i++) {
            let cc = c + vec2(i, j);
            let st = vec2<f32>(cc) + 0.12 + 0.76 * h2(cc, salt);
            let d = dot(u - st, u - st);
            if (d < bd) { bd = d; bs = st; bc = cc; }
        }
    }
    var e = 1e9;
    for (var j = -1; j <= 1; j++) {
        for (var i = -1; i <= 1; i++) {
            let cc = c + vec2(i, j);
            let st = vec2<f32>(cc) + 0.12 + 0.76 * h2(cc, salt);
            let dv = st - bs;
            let l = length(dv);
            if (l > 0.001) { e = min(e, dot(0.5 * (st + bs) - u, dv / l)); }
        }
    }
    return Shard(bs * s, e * s, hash_f(hash3i(bc.x, salt + 77, bc.y)), s);
}

// Pieces on a plane through p (axes ax, ay). A piece splits into smaller ones
// as you come closer, one whole piece at a time.
fn shards(p: vec3<f32>, ax: vec3<f32>, ay: vec3<f32>, t: f32, s0: f32, ang: f32, flat_k: f32) -> Shard {
    let q = vec2(dot(p, ax), dot(p, ay));
    let grow = mix(1.0, clamp(sqrt(t / 5.0), 1.0, 3.2), flat_k);
    var k = clamp(ceil(log2(max(t * grow * ang / s0, 1.0))) + 1.0, 0.0, 12.0);
    var r: Shard;
    for (var i = 0; i < 4; i++) {
        let s = s0 * exp2(k);
        r = voro(q, s, i32(k) * 3 + 5);
        let ps = p + ax * (r.site.x - q.x) + ay * (r.site.y - q.y);
        let ds = distance(ps, g.cam_pos.xyz);
        if (k < 0.5 || ds * mix(1.0, clamp(sqrt(ds / 5.0), 1.0, 3.2), flat_k) > s / ang * 2.0) { break; }
        k -= 1.0;
    }
    return r;
}

// ------------------------------------------------------------------ stones
// x: distance to the nearest joint (m), y: tone of this stone
fn stones(q: vec3<f32>, n: vec3<f32>, h0: f32, foot: f32) -> vec2<f32> {
    let hb = max(exp2(ceil(log2(max(foot * 7.0, 0.01) / h0))), 1.0) * h0;
    let wb = hb * 2.1;
    let u = select(q.x, q.z, abs(n.x) > abs(n.z));
    let row = floor(q.y / hb);
    let us = u + fract(row * 0.5) * wb;
    let fu = (fract(us / wb) - 0.5) * wb;
    let fv = (fract(q.y / hb) - 0.5) * hb;
    return vec2(min(wb * 0.5 - abs(fu), hb * 0.5 - abs(fv)), hash_f(hash3i(i32(floor(us / wb)), i32(row), 3)));
}

// ------------------------------------------------------------------ colours

struct Ground {
    kind: f32,          // 0 grass, 1 path, 2 rock, 3 snow
    pal: Palette,
    flower: vec2<f32>,
};

// what the ground is here, with one clear winner (no blending)
fn ground_at(p: vec3<f32>, n: vec3<f32>) -> Ground {
    var o: Ground;
    let tx = terrain_sample(p.xz);
    let m = noise3(vec3(p.x * 0.18, 5.0, p.z * 0.18));
    let m2 = noise3(vec3(p.x * 0.7, 9.0, p.z * 0.7));
    let out_w = 1.0 - home_w(p.xz);
    o.kind = 0.0;
    o.flower = vec2(0.0);
    let rk = max(rockiness(p, n), alpine_rock(p, n) * out_w);
    if (tx.g + 0.10 * m + 0.05 * m2 > 0.5) {
        o.kind = 1.0;
        o.pal = palette_for(MAT_PATH, p, n, 0.0);
    } else if (out_w > 0.0 && snow_w(p, n) > 0.5) {
        o.kind = 3.0;
        o.pal = palette_for(MAT_GRASS, p, n, 0.0);
    } else if (rk > 0.45) {
        o.kind = 2.0;
        o.pal = palette_for(MAT_ROCK, p, n, 0.0);
    } else {
        var mv = tx.b + 0.25 * m;
        if (STYLE == PAPER || STYLE == WOOD) { mv = floor((mv + 0.06 * m2) * 5.0) / 5.0 + 0.1; }
        o.pal = palette_for(MAT_GRASS, p, n, mv);
        o.flower = flower_field(p.xz) * vec2(flower_room(p, n), 1.0);
    }
    return o;
}

// the few inks of the woodblock print: light, middle, dark
fn wood_inks(mat: f32, kind: f32) -> Palette {
    var o: Palette;
    o.l = vec3(0.70, 0.73, 0.47); o.m = vec3(0.44, 0.58, 0.42); o.s = vec3(0.20, 0.37, 0.37);
    if (mat < 2.5) {
        if (kind > 2.5) { o.l = vec3(0.96, 0.94, 0.88); o.m = vec3(0.82, 0.86, 0.86); o.s = vec3(0.56, 0.67, 0.75); }
        else if (kind > 1.5) { o.l = vec3(0.80, 0.76, 0.66); o.m = vec3(0.52, 0.58, 0.61); o.s = vec3(0.26, 0.36, 0.49); }
        else if (kind > 0.5) { o.l = vec3(0.93, 0.84, 0.63); o.m = vec3(0.86, 0.73, 0.52); o.s = vec3(0.67, 0.54, 0.44); }
    } else if (mat < 4.5) { o.l = vec3(0.50, 0.61, 0.38); o.m = vec3(0.27, 0.45, 0.35); o.s = vec3(0.13, 0.28, 0.33); }
    else if (mat < 5.5) { o.l = vec3(0.66, 0.50, 0.38); o.m = vec3(0.45, 0.33, 0.29); o.s = vec3(0.24, 0.20, 0.27); }
    else if (mat < 6.5) { o.l = vec3(0.90, 0.56, 0.40); o.m = vec3(0.79, 0.35, 0.25); o.s = vec3(0.48, 0.21, 0.24); }
    else if (mat < 7.5) { o.l = vec3(0.94, 0.88, 0.75); o.m = vec3(0.83, 0.71, 0.59); o.s = vec3(0.52, 0.48, 0.53); }
    else if (mat < 8.5) { o.l = vec3(0.85, 0.66, 0.33); o.m = vec3(0.20, 0.33, 0.48); o.s = vec3(0.10, 0.17, 0.31); }
    else if (mat < 9.5) { o.l = vec3(0.86, 0.70, 0.50); o.m = vec3(0.68, 0.46, 0.36); o.s = vec3(0.40, 0.28, 0.33); }
    else if (mat > 10.5 && mat < 11.5) { o.l = vec3(0.83, 0.40, 0.28); o.m = vec3(0.69, 0.27, 0.22); o.s = vec3(0.39, 0.17, 0.23); }
    else if (mat > 11.5 && mat < 12.5) { o.l = vec3(0.80, 0.76, 0.66); o.m = vec3(0.52, 0.58, 0.61); o.s = vec3(0.26, 0.36, 0.49); }
    else if (mat > 12.5) { o.l = vec3(0.47, 0.59, 0.38); o.m = vec3(0.25, 0.43, 0.34); o.s = vec3(0.12, 0.27, 0.32); }
    return o;
}

// the same inks on bright new paper
fn sheet_inks(mat: f32, kind: f32) -> Palette {
    var o = wood_inks(mat, kind);
    o.s = sat(o.s, 1.30) * 1.10;
    o.m = sat(o.m, 1.42) * 1.08;
    o.l = min(sat(o.l, 1.35) * 1.05, vec3(1.0));
    if (mat < 2.5 && kind < 0.5) { o.s = vec3(0.08, 0.34, 0.31); o.m = vec3(0.24, 0.55, 0.30); o.l = vec3(0.62, 0.76, 0.32); }
    if (mat > 6.5 && mat < 7.5) { o.s = vec3(0.45, 0.38, 0.58); o.m = vec3(0.93, 0.70, 0.50); o.l = vec3(1.0, 0.91, 0.72); }
    return o;
}

fn block_inks(mat: f32, kind: f32) -> Palette {
    if (BLOCK) {
        var o = sheet_inks(mat, kind);
        if (mat < 2.5 && kind < 0.5) { o.s = vec3(0.13, 0.42, 0.36); o.m = vec3(0.36, 0.63, 0.34); o.l = vec3(0.80, 0.80, 0.36); }
        return o;
    }
    return wood_inks(mat, kind);
}

fn tone3(p: Palette, k: f32) -> vec3<f32> {
    if (k < 0.34) { return p.s; }
    if (k < 0.70) { return p.m; }
    return p.l;
}

// air between you and far things, in each style's own way
fn air(c: vec3<f32>, t: f32, rd: vec3<f32>) -> vec3<f32> {
    let f = 1.0 - exp(-t / 520.0);
    if (BLOCK) { return mix(c, vec3(0.74, 0.84, 0.87), 0.45 * f); }
    if (PRINT) { return mix(c, vec3(0.62, 0.78, 0.86), 0.52 * f); }
    if (STYLE == PAPER) { return mix(c, vec3(0.76, 0.80, 0.92), 0.70 * f); }
    if (STYLE == GLASS) { return mix(c, vec3(0.42, 0.40, 0.86), 0.45 * f); }
    if (STYLE == WOOD) { return mix(c, vec3(0.70, 0.76, 0.78), 0.62 * f); }
    return mix(c, SHEET, 0.72 * f);
}

// light coming through the glass: brighter toward the sun
fn lit_glass(c: vec3<f32>, rd: vec3<f32>, key: f32, q: vec2<f32>, s: f32) -> vec3<f32> {
    let sun = max(dot(rd, g.sun.xyz), 0.0);
    let streak = noise3(vec3(q.x / s * 2.2, q.y / s * 6.0, key * 40.0));
    let glow = 0.74 + 0.42 * key + 0.10 * streak + 0.75 * pow(sun, 5.0);
    return sat(c, 1.75) * glow;
}

// watercolour on paper: thin, grainy, lighter than the pigment itself
fn ink_wash(p: vec3<f32>) -> vec2<f32> {
    if (BLOCK) { return vec2(0.0); }     // here the ink style only draws the blank sketch
    return wash_at(p);
}

// land you have not reached yet carries a faint tint that starts just past
// where the colour around you ends, so no blank band is left between them
fn far_tint(t: f32) -> f32 { return 0.44 * smoothstep(48.0, 170.0, t); }

// woodblock colour soaking into the sketch: wet and thin at the front, with
// a dark tide line, then full strength with a little pooling
fn soak_in(sketch: vec3<f32>, print: vec3<f32>, p: vec3<f32>, t: f32) -> vec3<f32> {
    let w = wash_at(p);
    // the colour is brushed on wet: it pools in places and thins to paper in others
    let thin = 0.13 + 0.17 * noise3(p * 0.16) + 0.10 * noise3(p * 0.55);
    let wet = mix(print * 0.96, SHEET, clamp(thin, 0.0, 0.42));
    let far = far_tint(t);
    let c = mix(sketch, wet, max(w.x, far));
    return c * mix(vec3(1.0), vec3(0.62, 0.72, 0.84), w.y * 0.65);
}

fn washed(c: vec3<f32>, p: vec3<f32>, foot: f32, amt: vec2<f32>) -> vec3<f32> {
    let s = exp2(floor(log2(max(foot * 5.0, 0.004))));
    let grain = noise3(p / s) * 0.05;
    let pool = 0.80 + 0.22 * noise3(p * 0.7) + 0.12 * noise3(p * 0.21);
    let pig = clamp(sat(c, 0.92), vec3(0.0), vec3(1.0));
    let k = clamp(amt.x * (pool + grain) * 0.86, 0.0, 1.0);
    let full = SHEET * mix(vec3(1.0), pig * 1.08, k);
    return full * mix(1.0, 0.70, amt.y * 0.55);
}

// ------------------------------------------------------------------ surfaces

fn level_of(h: f32) -> f32 { return 8.5 * log2(1.0 + max(h + 5.0, 0.0) / 9.0); }

fn paint_ground(h: Hit, p: vec3<f32>, rd: vec3<f32>, foot: f32, st: u32) -> vec3<f32> {
    let n = h.n;
    let reach = foot / max(abs(dot(n, rd)), 0.03);
    let lk = 0.5 + 0.55 * dot(n, g.sun.xyz);
    let sh = select(1.0, tree_shadow(p), max(abs(p.x), abs(p.z)) < 130.0);
    if (st == PAPER) {
        // the land is a stack of cut sheets, one per height step
        let wob = 0.10 * noise3(vec3(p.x * 0.35, 1.0, p.z * 0.35)) + 0.22 * noise3(vec3(p.x * 0.07, 2.0, p.z * 0.07));
        let l = level_of(p.y) + wob;
        let b = floor(l);
        let f = l - b;
        let dl = 8.5 / log(2.0) / (14.0 + max(p.y, -4.9));
        let slope = max(length(n.xz) / max(n.y, 0.1), 0.02) * dl;
        var gd = ground_at(p, n);
        if (PRINT) {
            // golden meadow patches keep their own ink
            let gold = smoothstep(0.42, 0.56, gd.pal.m.r) * step(gd.kind, 0.5);
            gd.pal = sheet_inks(MAT_GRASS, gd.kind);
            gd.pal.m = mix(gd.pal.m, vec3(0.80, 0.68, 0.28), gold);
            gd.pal.l = mix(gd.pal.l, vec3(0.95, 0.80, 0.38), gold);
        }
        let hb = hash11(b * 1.37 + 3.0);
        let kq = floor(clamp(lk + 0.05 * wob, 0.0, 0.99) * 4.0) / 4.0 + 0.12;
        var c = ramp3(gd.pal.s, gd.pal.m, gd.pal.l, 0.12 + 0.62 * kq + 0.22 * hb);
        if (PRINT && gd.kind > 0.5 && gd.kind < 1.5) {
            // the path: a few printed dashes
            let u = p.z / 0.55;
            let j = hash11(floor(u));
            let r = hash_f(hash3i(i32(floor(u)), i32(floor(p.x / 1.5 + j * 5.0)), 6));
            c = mix(c, gd.pal.s, step(0.82, r) * step(abs(fract(p.x / 1.5 + j * 5.0) - 0.5), 0.34) * line_w(abs(fract(u) - 0.5) * 0.55, 0.018, reach) * 0.7 * (1.0 - smoothstep(12.0, 45.0, h.t)));
        }
        if (sh < 0.6) { c *= vec3(0.70, 0.72, 0.84); }   // tree shadows are cut out too
        // the sheet above throws a shadow, and its cut edge catches the light
        let up = (1.0 - f) / slope;
        let dn = f / slope;
        let w = 0.16 + 0.016 * h.t;
        c *= 1.0 - 0.42 * exp(-up / w) * smoothstep(0.0, 0.05, slope);
        c = mix(c, vec3(1.0, 0.98, 0.93), 0.65 * line_w(dn, 0.7 * reach + 0.012, reach) * smoothstep(0.02, 0.08, slope));
        return c;
    }
    if (st == GLASS) {
        let steep = n.y < 0.72;
        var ax = vec3(1.0, 0.0, 0.0);
        var ay = vec3(0.0, 0.0, 1.0);
        if (steep) {
            if (abs(n.x) > abs(n.z)) { ax = vec3(0.0, 0.0, 1.0); }
            ay = vec3(0.0, 1.0, 0.0);
        }
        let s = shards(p, ax, ay, h.t, 0.46, 0.075, select(1.0, 0.0, steep));
        let q = vec2(dot(p, ax), dot(p, ay));
        let ps = p + ax * (s.site.x - q.x) + ay * (s.site.y - q.y);
        var ns = n;
        if (!steep) { ns = terrain_normal(ps.xz); }
        let gd = ground_at(ps, ns);
        let k = 0.5 + 0.55 * dot(ns, g.sun.xyz);
        var c = ramp3(gd.pal.s, gd.pal.m, gd.pal.l, k * mix(0.55, 1.0, sh) + 0.40 * (s.key - 0.5));
        if (gd.kind < 0.5 && s.key < gd.flower.x * 0.45) { c = flower_color(gd.flower.y); }
        c = lit_glass(c, rd, s.key, q, s.size);
        return mix(c, LEAD, line_w(s.edge, 0.035 * s.size + 0.5 * foot, reach));
    }
    let gd = ground_at(p, n);
    if (st == WOOD) {
        let pal = block_inks(MAT_GRASS, gd.kind);
        let nn = noise3(vec3(p.x * 0.09, 3.0, p.z * 0.09));
        var k = lk + 0.16 * nn;
        if (gd.kind < 0.5) { k = k - 0.10; }
        if (sh < 0.55) { k = 0.2; }
        var c = tone3(pal, k);
        // the printer wiped the block: colour fades up the mountains
        if (p.y > 40.0) { c = mix(c, c * vec3(0.72, 0.86, 1.02), smoothstep(40.0, 330.0, p.y) * 0.75); }
        let s = exp2(ceil(log2(max(h.t, 6.0) / 6.0)));
        if (gd.kind > 1.5 && gd.kind < 2.5) {
            // rock: carved lines running down the face, broken here and there
            let u = (p.x * 0.8 + p.z * 0.6 + 0.9 * s * noise3(p * 0.35 / s)) / (0.85 * s);
            let cut = noise3(vec3(floor(u) * 7.0, p.y / (2.2 * s), 4.0));
            let v = p.y / (2.6 * s) + 0.35 * noise3(p * 0.22 / s);
            let d1 = min(fract(u), 1.0 - fract(u)) * 0.85 * s;
            let d2 = min(fract(v), 1.0 - fract(v)) * 2.6 * s;
            let ll = max(line_w(d1, 0.55 * foot + 0.028 * s * (0.4 + max(cut, 0.0)), foot) * step(0.02, cut), line_w(d2, 0.5 * foot + 0.012 * s, foot) * step(0.25, noise3(p * 0.5 / s)));
            c = mix(c, KEY, ll * 0.85 * (1.0 - smoothstep(300.0, 2500.0, h.t) * 0.6));
        } else if (gd.kind > 0.5 && gd.kind < 1.5) {
            // path: a few dashes along the ground
            let u = p.z / (0.30 * s);
            let r = hash_f(hash3i(i32(floor(u)), i32(floor(p.x / (0.9 * s) + hash11(floor(u)) * 5.0)), 6));
            let fx = abs(fract(p.x / (0.9 * s) + hash11(floor(u)) * 5.0) - 0.5);
            c = mix(c, pal.s * 0.8, step(0.84, r) * step(fx, 0.34) * line_w(abs(fract(u) - 0.5) * 0.30 * s, 0.014 * s, reach) * 0.8);
        }
        return c;
    }
    // ink
    let w = ink_wash(p);
    var c = ramp3(gd.pal.s, gd.pal.m, gd.pal.l, lk * mix(0.6, 1.0, sh) + 0.1);
    if (gd.kind < 0.5) { c = mix(c, flower_color(gd.flower.y), gd.flower.x * 0.35); }
    c = washed(c, p, foot, w);
    if (gd.kind > 1.5) {
        // dry brush down the rock: dense when the ink has reached it
        let s = exp2(ceil(log2(max(h.t, 8.0) / 8.0)));
        let br = noise3(vec3((p.x + p.z * 0.7) * 2.6 / s, p.y * 0.35 / s, 7.0)) + 0.5 * noise3(vec3((p.x + p.z * 0.7) * 6.5 / s, p.y * 0.8 / s, 3.0));
        let ink = smoothstep(0.24, 0.50, br + 0.45 * (0.5 - lk)) * (1.0 - 0.6 * step(2.5, gd.kind));
        c = mix(c, SUMI, ink * mix(0.10, 0.62, w.x));
        c = mix(c, c * vec3(0.80, 0.82, 0.88), 0.55 * (1.0 - smoothstep(0.25, 0.6, lk)));
    }
    return c;
}

fn paint_water(p: vec3<f32>, rd: vec3<f32>, t: f32, foot: f32, st: u32) -> vec3<f32> {
    let depth = max(p.y - terrain_h(p.xz), 0.0);
    let time = g.anim.z;
    let reach = foot / max(-rd.y, 0.02);
    // mirror image of the far shore
    let wob = noise3(vec3(p.x * 0.5 + time * 0.25, p.z * 0.5, time * 0.3));
    var r = reflect(rd, normalize(vec3(wob * 0.03, 1.0, 0.0)));
    r.y = abs(r.y);
    var mir = 0.0;
    let skim = 1.0 - smoothstep(0.07, 0.17, -rd.y);
    if (g.s.w > 0.5 && skim > 0.0) {
        let rh = trace(p + vec3(0.0, 0.03, 0.0), r, i32(g.q.x) / 3, i32(g.q.x * 0.3), min(g.q.y, 1600.0));
        mir = select(0.0, skim, rh.mat != MAT_SKY);
    }
    let sz = 1.3;
    let room = 1.0 - smoothstep(0.12, 0.45, reach / sz);
    // a travelling wave crest line across the lake, in bands
    let u = p.x * 0.8 + p.z * 0.6;
    let v = p.x * 0.6 - p.z * 0.8;
    let wl = 0.95 * sz;
    let ph = u / wl + 0.22 * sin(v / (0.9 * sz) + time * 0.7) + 1.1 * noise3(vec3(p.x * 0.16, time * 0.1, p.z * 0.16)) - time * 0.30;
    let b = floor(ph);
    let f = ph - b;
    let hb = hash11(b * 2.31 + 9.0);
    let shore = depth < 0.10 + 0.05 * sin(time * 1.1 + p.x) + 0.01 * t;
    if (st == PAPER) {
        var c = mix(vec3(0.25, 0.62, 0.80), vec3(0.10, 0.36, 0.68), clamp(depth / 2.5, 0.0, 1.0));
        if (PRINT) { c = mix(vec3(0.16, 0.56, 0.72), vec3(0.06, 0.29, 0.56), clamp(depth / 2.5, 0.0, 1.0)); }
        c = mix(c, vec3(0.62, 0.86, 0.93), 0.36 * mix(0.5, hb, room));
        c = mix(c, c * 0.72, 0.4 * mir);
        c *= 1.0 - 0.36 * room * exp(-(1.0 - f) * wl / (0.10 * sz));
        c = mix(c, vec3(0.93, 0.98, 1.0), 0.6 * room * line_w(f * wl, 0.02 * sz, reach));
        if (shore) { c = vec3(0.95, 0.98, 0.98); }
        return c;
    }
    if (st == GLASS) {
        // long pieces lying across the view of the waves
        let q = vec3(v * 0.38, 0.0, u + 0.25 * sin(v * 0.6 + time * 0.5));
        let s = shards(vec3(q.x, 0.0, q.z), vec3(1.0, 0.0, 0.0), vec3(0.0, 0.0, 1.0), t, 0.42, 0.075, 0.6);
        let tw = 0.5 + 0.5 * sin(time * (0.6 + s.key) + s.key * 40.0);
        var c = mix(vec3(0.05, 0.62, 0.86), vec3(0.04, 0.20, 0.82), fract(s.key * 7.0));
        c = mix(c, vec3(0.62, 0.93, 1.0), 0.55 * tw * step(0.55, fract(s.key * 13.0)));
        c = mix(c, vec3(0.10, 0.16, 0.44), 0.35 * mir);
        c = lit_glass(c, rd, 0.4 + 0.4 * tw, q.xz, 1.0);
        return mix(c, LEAD, line_w(s.edge, 0.035 * s.size + 0.5 * foot, reach));
    }
    if (st == WOOD) {
        let far = smoothstep(4.0, 90.0, t);
        var c = mix(vec3(0.16, 0.36, 0.56), vec3(0.60, 0.75, 0.76), far);
        c = mix(c, vec3(0.13, 0.27, 0.45), 0.4 * mir);
        if (depth < 0.9) { c = mix(c, vec3(0.68, 0.80, 0.74), 0.5); }
        // carved wave lines, each broken into strokes
        let br = noise3(vec3(v / (0.9 * sz), b * 5.0, 2.0));
        let ll = line_w(abs(f - 0.5) * wl, 0.035 * sz * clamp(br * 2.0 + 0.3, 0.0, 1.0), reach) * step(-0.12, br);
        c = mix(c, select(vec3(0.90, 0.92, 0.85), KEY, hb > 0.62), ll * 0.85 * room);
        if (shore) { c = vec3(0.95, 0.94, 0.87); }
        return c;
    }
    let w = ink_wash(p);
    var c = mix(vec3(0.42, 0.70, 0.80), vec3(0.16, 0.40, 0.64), clamp(depth / 2.5, 0.0, 1.0));
    c = mix(c, c * 0.62, 0.45 * mir);
    c = washed(c, vec3(p.x, u, p.z), foot, w);
    let br = noise3(vec3(v / (0.9 * sz), b * 5.0, 2.0));
    let ll = line_w(abs(f - 0.5) * wl, 0.05 * sz * clamp(br * 2.0, 0.0, 1.0), reach) * step(0.05, br);
    return mix(c, SUMI, room * ll * mix(0.16, 0.5, w.x));
}

// walls, rock, crowns, bushes: everything that isn't land or water
fn paint_thing(h: Hit, p: vec3<f32>, rd: vec3<f32>, foot: f32, st: u32) -> vec3<f32> {
    let n = h.n;
    let mat = h.mat;
    let leafy = mat == MAT_FOLIAGE || mat == MAT_BUSH;
    let built = mat == MAT_CASTLE || mat == MAT_ROOF;
    var pal = palette_for(mat, p, n, 0.0);
    if (PRINT) { pal = sheet_inks(mat, 0.0); }
    var k = light_k(mat, p, n);
    if (leafy) {
        // tufts of leaves, riding the tree's sway
        var q = p;
        if (mat == MAT_FOLIAGE) { q -= tree_wind(u32(max(h.id - 4.0, 0.0)), p.y); }
        k += 0.40 * noise3(q * 1.25) + 0.16 * noise3(q * 3.1);
    } else if (mat == MAT_ROCK || mat == MAT_ISLAND || mat == MAT_ARCH) {
        k += 0.16 * noise3(p * vec3(0.8, 1.8, 0.8));
    }
    let q = p - select(vec3(0.0), g.castle_c.xyz, built);
    if (st == PAPER) {
        let steps = select(3.0, 4.0, leafy);
        let v = clamp(k, 0.0, 0.999) * steps;
        let b = floor(v);
        var c = ramp3(pal.s, pal.m, pal.l, (b + 0.5) / steps);
        if (leafy) {
            c *= 1.0 - 0.30 * smoothstep(0.72, 1.0, fract(v)) * step(b, steps - 1.5);
        }
        if (mat == MAT_CASTLE && n.y < 0.6) {
            let s = stones(q, n, 0.55, foot);
            // a few stones are glued on as separate slips
            let on = step(0.76, s.y);
            c *= 1.0 + 0.07 * on * step(0.06, s.x);
            c *= 1.0 - 0.18 * on * line_w(abs(s.x - 0.05), 0.02, foot);
        }
        return c;
    }
    if (st == GLASS) {
        var ax = vec3(1.0, 0.0, 0.0);
        var ay = vec3(0.0, 1.0, 0.0);
        if (abs(n.y) > 0.75) { ay = vec3(0.0, 0.0, 1.0); }
        else if (abs(n.x) > abs(n.z)) { ax = vec3(0.0, 0.0, 1.0); }
        var c: vec3<f32>;
        var e: f32;
        var key: f32;
        var sz = 0.8;
        if (mat == MAT_CASTLE && n.y < 0.6) {
            let s = stones(q, n, 0.8, foot * 2.2);
            e = s.x;
            key = s.y;
        } else {
            let s = shards(q, ax, ay, h.t, 0.5, 0.062, 0.0);
            e = s.edge;
            key = s.key;
            sz = s.size;
        }
        // one colour per piece: smooth light, no texture from the surface
        let kk = 0.5 + 0.45 * dot(n, g.sun.xyz);
        c = ramp3(pal.s, pal.m, pal.l, kk + 0.55 * (key - 0.5));
        c = lit_glass(c, rd, key, vec2(dot(q, ax), dot(q, ay)), sz);
        return mix(c, LEAD, line_w(e, 0.03 * sz + 0.6 * foot, foot));
    }
    if (st == WOOD) {
        let wp = block_inks(mat, 0.0);
        var c = tone3(wp, k);
        if (mat == MAT_CASTLE && n.y < 0.6) {
            let s = stones(q, n, 0.55, foot);
            c = mix(c, wp.s * 0.72, 0.75 * line_w(s.x, 0.014 + 0.35 * foot, foot) * step(0.45, s.y));
        } else if (mat == MAT_ROOF) {
            let v = q.y / max(0.42, foot * 7.0);
            c = mix(c, wp.s * 0.7, 0.7 * line_w(min(fract(v), 1.0 - fract(v)) * 0.42, 0.02 + 0.3 * foot, foot));
        } else if (leafy) {
            // carved leaf ticks in the darker tones
            let v = p * 3.4;
            let d = abs(fract(v.y + 0.5 * noise3(p * 2.0) + abs(fract(v.x * 0.7 + v.z * 0.5) - 0.5)) - 0.5);
            c = mix(c, wp.s * 0.62, 0.8 * step(d, 0.10) * step(k, 0.62) * (1.0 - smoothstep(10.0, 45.0, h.t)));
        }
        return c;
    }
    let w = ink_wash(p);
    var c = washed(ramp3(pal.s, pal.m, pal.l, k + 0.08), p, foot, w);
    if (mat == MAT_CASTLE && n.y < 0.6) {
        let s = stones(q, n, 0.55, foot);
        c = mix(c, SUMI, line_w(s.x, 0.016 + 0.3 * foot, foot) * step(0.62, s.y + 0.2 * noise3(p * 1.5)) * mix(0.14, 0.5, w.x));
    } else if (leafy) {
        let dab = noise3(p * 4.2) + 0.6 * noise3(p * 8.0);
        c = mix(c, SUMI, smoothstep(0.30, 0.5, dab + 0.5 * (0.45 - k)) * mix(0.10, 0.62, w.x) * (1.0 - smoothstep(20.0, 120.0, h.t) * 0.6));
    } else if (mat == MAT_ROCK || mat == MAT_BARK || mat == MAT_ISLAND) {
        let br = noise3(vec3(p.x * 3.0, p.y * 0.8, p.z * 3.0));
        c = mix(c, SUMI, smoothstep(0.28, 0.5, br) * mix(0.10, 0.5, w.x));
    }
    c = mix(c, c * vec3(0.76, 0.78, 0.86), (1.0 - smoothstep(0.2, 0.5, light_k(mat, p, n))) * mix(0.2, 0.8, w.x));
    return c;
}

// ------------------------------------------------------------------ sky

fn cover_at(rd: vec3<f32>, l: u32, shift: vec2<f32>) -> f32 {
    if (g.clouds.y < -0.5 || rd.y < 0.015) { return 0.0; }
    let t = select(CLOUD_H0, CLOUD_H1, l == 1u) / rd.y;
    return cloud_density(g.cam_pos.xz + rd.xz * t - cloud_offset(l) + shift, l) * exp(-t / 3800.0);
}

fn paint_sky(rd: vec3<f32>, st: u32) -> vec3<f32> {
    let y = max(rd.y, 0.0);
    let sd = max(dot(rd, g.sun.xyz), 0.0);
    let ang = acos(min(sd, 1.0));
    let e = px_ang();
    if (st == PAPER) {
        let az = atan2(rd.x, rd.z);
        let v = y * 9.0 + 0.22 * sin(az * 9.0) + 0.12 * sin(az * 23.0 + 1.0);
        let b = min(floor(v), 6.0);
        let f = v - b;
        var c = mix(vec3(0.99, 0.86, 0.70), vec3(0.45, 0.68, 0.88), clamp(b / 3.5, 0.0, 1.0));
        c = mix(c, vec3(0.24, 0.44, 0.76), clamp((b - 3.0) / 4.0, 0.0, 1.0));
        if (PRINT) {
            // the wiped sky of the print, cut into sheets
            c = mix(vec3(0.97, 0.66, 0.44), vec3(0.97, 0.88, 0.68), clamp(b / 1.5, 0.0, 1.0));
            c = mix(c, vec3(0.42, 0.74, 0.82), clamp((b - 1.0) / 2.0, 0.0, 1.0));
            c = mix(c, vec3(0.10, 0.36, 0.62), clamp((b - 3.0) / 3.0, 0.0, 1.0));
        }
        c *= 1.0 - 0.16 * exp(-max(f, 0.0) * 9.0) * step(0.5, b);
        for (var i = 3; i >= 1; i--) {
            let r = 0.055 * f32(i) + 0.02;
            c *= 1.0 - 0.22 * (1.0 - smoothstep(r, r + 0.016, ang));
            var disc = mix(vec3(1.0, 0.95, 0.74), vec3(0.99, 0.74, 0.40), f32(i - 1) / 2.0);
            if (PRINT) { disc = mix(vec3(0.88, 0.25, 0.16), vec3(0.98, 0.72, 0.42), f32(i - 1) / 2.0); }
            c = mix(c, disc, 1.0 - smoothstep(r - e, r + e, ang));
        }
        for (var k = 0u; k < 2u; k++) {
            let l = 1u - k;
            let d = cover_at(rd, l, vec2(0.0));
            let d_sh = cover_at(normalize(rd + vec3(0.0, 0.014, 0.0)), l, vec2(0.0));
            c *= 1.0 - 0.20 * smoothstep(0.22, 0.34, d_sh);
            c = mix(c, vec3(0.90, 0.91, 0.97), smoothstep(0.30, 0.32, d));
            c *= 1.0 - 0.10 * smoothstep(0.50, 0.62, d_sh);
            c = mix(c, vec3(1.0, 0.99, 0.96), smoothstep(0.60, 0.62, d));
        }
        return c;
    }
    if (st == GLASS) {
        // pieces on a dome, long rays around the sun
        let sx = normalize(cross(vec3(0.0, 1.0, 0.0), g.sun.xyz));
        let sy = cross(g.sun.xyz, sx);
        let pa = atan2(dot(rd, sy), dot(rd, sx));
        let ring = log2(max(ang, 0.045) / 0.045) * 1.9;
        let ri = floor(ring);
        let n = 14.0 * exp2(floor(ri / 4.0));
        let off = 0.5 * fract(ri * 0.5) * 2.0 + 0.3 * noise3(vec3(ri, 1.0, 2.0));
        let au = (pa / 6.2831853 + 0.5) * n + off;
        let ai = floor(au);
        let r0 = 0.045 * exp2(ri / 1.9);
        let dw = 6.2831853 / n;
        let e1 = abs(fract(au) - 0.5);
        let ed = min((0.5 - e1) * dw * sin(max(ang, 0.05)), min(ang - r0, 0.045 * exp2((ri + 1.0) / 1.9) - ang));
        let key = hash_f(hash3i(i32(ai) % i32(n), i32(ri), 21));
        // colour is taken once, at the middle of the piece
        let am = 0.045 * exp2((ri + 0.5) / 1.9);
        let pm = ((ai + 0.5 - off) / n - 0.5) * 6.2831853;
        let rm = normalize(cos(am) * g.sun.xyz + sin(am) * (cos(pm) * sx + sin(pm) * sy));
        var c = mix(vec3(1.0, 0.62, 0.25), vec3(0.20, 0.50, 0.95), smoothstep(0.0, 0.30, rm.y));
        c = mix(c, vec3(0.10, 0.17, 0.72), smoothstep(0.25, 0.85, rm.y));
        c = mix(c, vec3(1.0, 0.80, 0.30), 1.0 - smoothstep(0.05, 0.42, am));
        let cl = max(cover_at(rm, 0u, vec2(0.0)), 0.7 * cover_at(rm, 1u, vec2(0.0)));
        c = mix(c, vec3(0.93, 0.94, 1.0), 0.80 * smoothstep(0.15, 0.6, cl));
        if (ang < 0.045) { return vec3(1.0, 0.96, 0.72); }
        c = sat(c, 1.25) * (0.80 + 0.34 * key + 0.05 * noise3(rd * 40.0) + 0.35 * exp(-ang * 3.0));
        return mix(c, LEAD, line_w(max(ed, 0.0), 1.8 * e, e));
    }
    if (st == WOOD) {
        // wiped gradation: indigo at the top, paper, warm at the horizon
        let grain = 0.5 * noise3(vec3(atan2(rd.x, rd.z) * 3.0, rd.y * 90.0, 1.0)) + 0.5 * noise3(vec3(atan2(rd.x, rd.z) * 5.0, rd.y * 260.0, 2.0));
        var c = mix(vec3(0.93, 0.70, 0.52), vec3(0.94, 0.89, 0.76), smoothstep(0.0, 0.13, y));
        c = mix(c, vec3(0.62, 0.76, 0.78), smoothstep(0.13, 0.36, y));
        c = mix(c, vec3(0.16, 0.30, 0.50), smoothstep(0.38, 0.80, y));
        c = mix(c, vec3(0.80, 0.28, 0.20), 1.0 - smoothstep(0.085 - e, 0.085 + e, ang));
        c *= 1.0 + 0.035 * grain;
        for (var k = 0u; k < 2u; k++) {
            let l = 1u - k;
            let d = cover_at(rd, l, vec2(0.0));
            c = mix(c, vec3(0.955, 0.93, 0.85), smoothstep(0.33, 0.35, d));
            c = mix(c, vec3(0.86, 0.87, 0.84), smoothstep(0.62, 0.64, d) * 0.8);
            let gd = max(length(vec2(dpdx(d), dpdy(d))), 1e-4);
            c = mix(c, KEY, 0.75 * (1.0 - smoothstep(0.7, 1.5, abs(d - 0.34) / gd)));
        }
        return c;
    }
    var c = SHEET;
    let up = smoothstep(0.10, 0.8, y) * (0.6 + 0.4 * noise3(rd * vec3(3.0, 6.0, 3.0)));
    // the sky takes colour above the ground that has been walked
    let here = smoothstep(0.0, 14.0, soaked(g.cam_pos.xyz));
    c *= mix(vec3(1.0), vec3(0.66, 0.80, 0.92), up * 0.75 * here);
    let cl = max(cover_at(rd, 0u, vec2(0.0)), 0.8 * cover_at(rd, 1u, vec2(0.0)));
    c = mix(c, SHEET, smoothstep(0.1, 0.5, cl));
    let below = cover_at(normalize(rd + vec3(0.0, 0.03, 0.0)), 0u, vec2(0.0));
    c *= 1.0 - 0.20 * smoothstep(0.25, 0.6, below) * (1.0 - smoothstep(0.3, 0.7, cl));
    let blot = ang + 0.006 * noise3(rd * 60.0);
    c = mix(c, vec3(0.84, 0.30, 0.22), 0.85 * (1.0 - smoothstep(0.066, 0.072, blot)));
    return c;
}

// ------------------------------------------------------------------ the land pass

fn to_hit(f: vec4<f32>) -> Hit { return Hit(f.x, f.y, f.z, unpack_n(f.w)); }

fn same_thing(a: vec4<f32>, na: vec3<f32>, pa: vec3<f32>, b: vec4<f32>, pb: vec3<f32>) -> bool {
    let la = a.z < 0.0 && a.y != MAT_WATER;
    let lb = b.z < 0.0 && b.y != MAT_WATER;
    if (a.y == MAT_SKY || b.y == MAT_SKY) { return a.y == b.y; }
    if (la && lb) { return abs(dot(na, pb - pa)) < 0.25 + 0.03 * a.x; }
    return a.z == b.z && (la == lb) && abs(a.x - b.x) < 0.5 + 0.05 * a.x;
}

@fragment
fn fs_paint(@builtin(position) pos: vec4<f32>) -> PaintOut {
    let ro = g.cam_pos.xyz;
    let gp = pos.xy * g.ring.zw * g.res.xy;
    let rd = cell_ray(gp);
    let q = gp - 0.5;
    let i0 = vec2<i32>(floor(q));
    let fr = q - floor(q);
    let mx = vec2<i32>(g.res.xy) - 1;
    var f: array<vec4<f32>, 4>;
    var wt: array<f32, 4>;
    var pp: array<vec3<f32>, 4>;
    for (var k = 0; k < 4; k++) {
        let o = vec2(k & 1, k >> 1u);
        let c = clamp(i0 + o, vec2(0), mx);
        f[k] = textureLoad(facts, c, 0);
        wt[k] = select(1.0 - fr.x, fr.x, o.x == 1) * select(1.0 - fr.y, fr.y, o.y == 1) + 1e-4;
        pp[k] = ro + cell_ray(vec2<f32>(c) + 0.5) * f[k].x;
    }
    // Which thing covers this pixel? The four rays around it vote by
    // closeness, which draws smooth outlines between ray positions.
    var best = 0;
    var bw = -1.0;
    for (var a = 0; a < 4; a++) {
        let na = unpack_n(f[a].w);
        var s = 0.0;
        for (var b = 0; b < 4; b++) {
            if (a == b || same_thing(f[a], na, pp[a], f[b], pp[b])) { s += wt[b]; }
        }
        s += 0.001 * wt[a];
        if (s > bw) { bw = s; best = a; }
    }
    var h = to_hit(f[best]);
    let nb = h.n;
    var it = 0.0;
    var sw = 0.0;
    var nn = vec3(0.0);
    for (var b = 0; b < 4; b++) {
        if (b == best || same_thing(f[best], nb, pp[best], f[b], pp[b])) {
            it += wt[b] / f[b].x;
            nn += wt[b] * unpack_n(f[b].w);
            sw += wt[b];
        }
    }
    h.t = sw / it;
    h.n = normalize(nn);
    var o: PaintOut;
    let foot = h.t * px_ang();
    if (h.mat == MAT_SKY) {
        var sky = paint_sky(rd, STYLE);
        if (BLOCK) { sky = mix(sky, paint_sky(rd, WOOD), 0.35 + 0.65 * smoothstep(-4.0, 20.0, soaked(ro))); }
        o.col = vec4(sky, 1.0);
        o.info = vec4(1.0, 60000.0, 1.0, 0.0);
        o.depth = 1.0;
        return o;
    }
    let p = ro + rd * h.t;
    var c: vec3<f32>;
    var id = 2.0;
    var facing = max(abs(dot(h.n, rd)), 0.02);
    if (h.mat == MAT_WATER) {
        c = paint_water(p, rd, h.t, foot, STYLE);
        if (BLOCK) { c = soak_in(c, paint_water(p, rd, h.t, foot, WOOD), p, h.t); }
        id = 3.0;
    } else if (h.mat == MAT_PLAIN) {
        c = select(vec3(0.72, 0.72, 0.86), vec3(0.55, 0.52, 0.90), STYLE == GLASS);
        if (STYLE == INK) { c = SHEET * 0.95; }
        if (STYLE == WOOD) { c = vec3(0.66, 0.74, 0.76); }
        id = 4.0;
    } else if (h.id < 0.0) {
        c = paint_ground(h, p, rd, foot, STYLE);
        if (BLOCK) { c = soak_in(c, paint_ground(h, p, rd, foot, WOOD), p, h.t); }
    } else {
        c = paint_thing(h, p, rd, foot, STYLE);
        if (BLOCK) { c = soak_in(c, paint_thing(h, p, rd, foot, WOOD), p, h.t); }
        id = 10.0 + h.id * 4.0 + select(0.0, 1.0, h.mat == MAT_ROOF || h.mat == MAT_BARK);
        if (h.mat == MAT_CASTLE && h.n.y > 0.7) { id += 2.0; }
    }
    c = air(c, h.t, rd);
    o.col = vec4(c, 1.0);
    o.info = vec4(id, min(h.t, 60000.0), facing, select(1.0, wash_at(p).x, STYLE == INK));
    o.depth = depth_of(h.t * dot(rd, g.cam_fwd.xyz));
    return o;
}

// ------------------------------------------------------------------ plants
// Grass, flowers and trees stand on the land as upright cut shapes. Their
// outlines are worked out per pixel, so they stay crisp at any size.

struct Obj {
    @builtin(position) pos: vec4<f32>,
    @location(0) uv: vec2<f32>,                         // metres: x from the middle, y up
    @location(1) @interpolate(flat) info: vec4<f32>,    // seed, kind, distance, height
    @location(2) @interpolate(flat) col: vec4<f32>,     // rgb or foot position; a = lean (m)
    @location(3) @interpolate(flat) hue: vec4<f32>,     // flower colour; a = pixel size (m)
    @location(4) vd: f32,
};

fn cull() -> Obj {
    var o: Obj;
    o.pos = vec4(-2.0, -2.0, -2.0, 1.0);
    return o;
}

fn stand(vi: u32, p: vec3<f32>, half_w: f32, height: f32, lift: f32) -> Obj {
    var o: Obj;
    let x = (f32(vi & 1u) * 2.0 - 1.0) * half_w;
    let y = mix(-0.04 * height, height, f32(vi >> 1u));
    let r = normalize(vec3(g.cam_right.x, 0.0, g.cam_right.z));
    let wp = p + r * x + vec3(0.0, y, 0.0);
    o.pos = g.view_proj * vec4(wp, 1.0);
    o.uv = vec2(x, y);
    o.vd = o.pos.w - lift;
    return o;
}

const GRASS_N: u32 = 64u;
const GRASS_LEVELS: u32 = 5u;
const GRASS_S0: f32 = 0.23;
const GRASS_D0: f32 = 5.6;

@vertex
fn vs_grass(@builtin(vertex_index) vi: u32, @builtin(instance_index) ii: u32) -> Obj {
    // Nested planting grid: walking toward a tuft never moves it, it only
    // gains neighbours.
    let lv = ii / (GRASS_N * GRASS_N);
    let k = ii % (GRASS_N * GRASS_N);
    let s = GRASS_S0 * f32(1u << lv);
    let c = vec2<i32>(floor(g.cam_pos.xz / s)) + vec2<i32>(i32(k % GRASS_N), i32(k / GRASS_N)) - i32(GRASS_N / 2u);
    if (lv + 1u < GRASS_LEVELS && (c.x & 1) == 0 && (c.y & 1) == 0) { return cull(); }
    let h0 = hash3i(c.x, i32(lv) + 40, c.y);
    let xz = (vec2<f32>(c) + vec2(hash_f(h0), hash_f(pcg(h0)))) * s;
    let r1 = hash_f(pcg(h0 + 1u));
    let r2 = hash_f(pcg(h0 + 2u));
    let dist = distance(xz, g.cam_pos.xz);
    let reach = GRASS_D0 * f32(1u << lv) * (0.75 + 0.5 * r1);
    if (dist > reach || dist < 0.8) { return cull(); }
    if (dot(vec3(xz.x, g.cam_pos.y, xz.y) - g.cam_pos.xyz, g.cam_fwd.xyz) < -1.0) { return cull(); }
    let p = vec3(xz.x, terrain_h(xz), xz.y);
    if ((max(abs(xz.x), abs(xz.y)) < WORLD_HALF && p.y < WATER_Y + 0.12) || p.y < lake_level(xz) + 0.12) { return cull(); }
    let tx = terrain_sample(xz);
    let n = terrain_normal(xz);
    let out_w = 1.0 - home_w(xz);
    let rk = max(rockiness(p, n), alpine_rock(p, n) * out_w);
    if (tx.g > 0.32 || rk > 0.4 || n.y < 0.62 || (out_w > 0.0 && snow_w(p, n) > 0.3)) { return cull(); }
    let q = p + vec3(0.0, 0.25, 0.0);
    if (distance(p.xz, g.castle_c.xz) < 20.0 && (castle_sdf(q).x < 0.2 || sd_rect(p.xz - g.castle_c.xz, vec2(11.5, 9.5)) < 0.0)) { return cull(); }
    let b = biome(xz);
    let tall = mix(1.0, 1.7, b.b * out_w) * (1.0 - 0.5 * b.r * out_w) * (1.0 - 0.45 * smoothstep(TREELINE - 60.0, TREELINE + 40.0, p.y) * (1.0 - b.b));
    var height = (0.20 + 0.34 * r2 * r2) * tall * (0.8 + 0.4 * tx.b);
    let fl = flower_field(xz) * vec2(flower_room(p, n), 1.0);
    let is_fl = hash_f(pcg(h0 + 3u)) < fl.x * 0.62;
    if (is_fl) { height = 0.28 + 0.26 * r2; }
    // calm styles leave open ground between the tufts
    if (STYLE == GLASS && !is_fl && lv > 1u) { return cull(); }
    let keep = select(0.75, 0.42, STYLE == WOOD || STYLE == INK);
    if (!is_fl && hash_f(pcg(h0 + 5u)) > keep) { return cull(); }
    if (is_fl && STYLE == GLASS) { height *= 1.25; }
    height *= 1.0 - smoothstep(0.82 * reach, reach, dist);
    let gu = gust(xz);
    let wv = g.sun.w * g.q.z * (0.12 + 0.75 * gu) * (0.65 + 0.35 * sin(g.anim.x * 2.1 - dot(xz, vec2(0.8, 0.6)) * 0.9 + r1 * 2.0));
    var push = vec3(0.8, 0.0, 0.6) * wv * height * 0.9;
    for (var i = 0; i < 4; i++) {
        let tr = g.trail[i];
        let d = xz - tr.xy;
        let l = length(d);
        push += vec3(d.x, 0.0, d.y) / max(l, 0.05) * tr.z * (1.0 - smoothstep(0.35, 1.15, l)) * height;
    }
    let lean = dot(push, g.cam_right.xyz);
    var o = stand(vi, p, height * 0.75 + abs(lean), height * 1.05, 0.05);
    let m = noise3(vec3(xz.x * 0.18, 5.0, xz.y * 0.18));
    let pal = palette_for(MAT_GRASS, p, n, tx.b + 0.25 * m);
    let lk = 0.5 + 0.55 * dot(n, g.sun.xyz);
    var gc = ramp3(pal.s, pal.m, pal.l, lk + 0.12 + 0.34 * (r1 - 0.5) + 0.12 * gu);
    if (STYLE == PAPER) { gc = mix(gc, pal.m, 0.35); }
    if (PRINT) { gc = mix(vec3(0.16, 0.44, 0.28), vec3(0.70, 0.78, 0.28), r1); }
    if (STYLE == WOOD) { gc = select(vec3(0.17, 0.33, 0.33), vec3(0.33, 0.50, 0.37), r1 > 0.5); }
    if (STYLE == GLASS) { gc = sat(gc, 1.4) * (0.55 + 0.45 * r1); }
    var amt = 1.0;
    if (STYLE == INK) {
        amt = wash_at(p).x;
        var full = mix(SUMI, gc * 0.75, 0.55);
        if (BLOCK) { full = select(vec3(0.05, 0.27, 0.25), vec3(0.50, 0.68, 0.24), r1 > 0.55); }
        gc = mix(mix(SHEET, SUMI, 0.22), full, amt);
    }
    o.col = vec4(air(gc, dist, vec3(0.0)), lean);
    var hue = flower_color(fl.y);
    if (STYLE == WOOD) { hue = mix(hue, vec3(0.86, 0.50, 0.36), 0.16); }
    if (STYLE == INK) { hue = mix(SHEET * 0.93, hue, amt); }
    o.hue = vec4(hue, dist * px_ang());
    o.info = vec4(r1, select(0.0, 1.0 + fl.y, is_fl), dist, height);
    return o;
}

fn seg_d(p: vec2<f32>, a: vec2<f32>, b: vec2<f32>) -> vec2<f32> {
    let d = b - a;
    let h = clamp(dot(p - a, d) / max(dot(d, d), 1e-9), 0.0, 1.0);
    return vec2(length(p - a - d * h), h);
}

@fragment
fn fs_grass(i: Obj) -> PaintOut {
    let ht = i.info.w;
    let px = i.hue.a;
    let y = i.uv.y / ht;
    if (y < 0.0) { discard; }
    let x = i.uv.x - i.col.a * y * y;
    let seed = i.info.x;
    var c = i.col.rgb;
    var hit = false;
    var rim = false;
    if (i.info.y > 0.5) {
        // a flower: stem, two leaves, a head of petals facing you
        let hc = vec2((seed - 0.5) * 0.15 * ht, 0.80 * ht);
        let d = vec2(x, i.uv.y) - hc;
        let r = max(0.17 * ht, 1.2 * px);
        let a = atan2(d.y, d.x) + seed * 6.0;
        let np = select(5.0, 7.0, i.info.y > 2.5);
        let edge = r * (0.68 + 0.32 * abs(cos(a * np * 0.5)));
        let l = length(d);
        if (l < edge) {
            hit = true;
            c = i.hue.rgb;
            if (l < r * 0.34) { c = select(vec3(0.98, 0.78, 0.22), vec3(0.32, 0.20, 0.24), i.info.y < 1.5); }
            rim = edge - l < 1.1 * px + 0.012 * ht;
            if (STYLE == PAPER && d.y < -0.1 * r) { c *= 0.90; }
        } else {
            let sx = x - (seed - 0.5) * 0.15 * ht * y;
            if (y < 0.75 && abs(sx) < max(0.014 * ht, 0.55 * px)) { hit = true; }
            let lf = seg_d(vec2(abs(sx), i.uv.y), vec2(0.0, 0.12 * ht), vec2(0.17 * ht, 0.40 * ht));
            if (lf.x < 0.045 * ht * sin(3.1 * lf.y + 0.05)) { hit = true; }
        }
    } else {
        // blades, back to front
        let n = select(5, 3, STYLE == WOOD || STYLE == INK);
        for (var b = 0; b < n; b++) {
            let h = hash11(seed * 91.0 + f32(b) * 3.7);
            let h1 = hash11(seed * 37.0 + f32(b) * 9.1);
            let top = 0.55 + 0.45 * h1;
            if (y > top) { continue; }
            let v = y / top;
            let bx = ((f32(b) + 0.5) / f32(n) - 0.5) * 0.5 * ht + (h - 0.5) * 0.75 * ht * v * v;
            var w = select(0.050, 0.030, STYLE == WOOD || STYLE == INK) * ht * (1.0 - v * v);
            if (STYLE == GLASS) { w *= 1.35; }
            w = max(w, 0.5 * px * (1.0 - v));
            let d = abs(x - bx);
            if (d < w) {
                hit = true;
                c = i.col.rgb * (0.82 + 0.36 * h1);
                rim = d > w - 1.0 * px && w > 2.5 * px;
            }
        }
        if (STYLE == PAPER && hit) { c *= 0.78 + 0.22 * smoothstep(0.0, 0.5, y); }
    }
    if (!hit) { discard; }
    if (rim && ht > 14.0 * px) {
        if (STYLE == GLASS) { c = LEAD; }
        if (STYLE == WOOD && i.info.y > 0.5) { c = KEY; }
        if (STYLE == INK && i.info.y > 0.5) { c *= 0.6; }
    }
    return PaintOut(vec4(c, 1.0), vec4(-1.0, i.info.z, 1.0, 1.0), depth_of(i.vd));
}

struct FloraIn {
    @location(0) a: vec4<f32>,   // foot xyz, height
    @location(1) b: vec4<f32>,   // kind, seed
};

@vertex
fn vs_flora(@builtin(vertex_index) vi: u32, v: FloraIn) -> Obj {
    let p = v.a.xyz;
    let kind = v.b.x;
    var ratio = 0.23;
    if (kind > 0.5) { ratio = 0.30; }
    if (kind > 1.5) { ratio = 0.30; }
    let wv = g.sun.w * g.q.z * (0.15 + 0.85 * gust(p.xz)) * (0.55 + 0.45 * sin(g.anim.x * 1.3 - dot(p.xz, vec2(0.11, 0.07)) + v.b.y * 6.0));
    let stiff = select(select(0.045, 0.06, kind > 0.5), 0.02, kind > 1.5);
    let lean = wv * v.a.w * stiff * dot(vec3(0.8, 0.0, 0.6), g.cam_right.xyz);
    var o = stand(vi, p, v.a.w * ratio + abs(lean), v.a.w, 0.1);
    let dist = distance(p, g.cam_pos.xyz);
    o.info = vec4(v.b.y, kind, dist, v.a.w);
    o.col = vec4(p, lean);
    o.hue = vec4(0.0, 0.0, 0.0, dist * px_ang());
    return o;
}

struct Leaf {
    on: bool,
    bark: bool,
    k: f32,        // light 0..1
    part: f32,     // which cut piece
    edge: f32,     // distance to the piece's border (in tree heights)
    shade: f32,    // shadow from the piece in front, 0..1
    low: f32,      // 0 at the piece's lower edge, 1 at its top
};

// x across, y up, both in tree heights
fn conifer(x: f32, y: f32, seed: f32) -> Leaf {
    var o = Leaf(false, false, 0.5, 0.0, 0.0, 0.0, 0.5);
    let n = 5 + i32(seed * 2.99);
    let fat = 0.17 + 0.045 * fract(seed * 7.3);
    var sh = 0.0;
    for (var i = 0; i < n; i++) {       // from the top (front) down
        let u = f32(i) / f32(n);
        let top = 1.0 - u * 0.86;
        let hgt = 0.18 + 0.12 * u;
        let bot = top - hgt;
        let wid = fat * (0.22 + 0.78 * (u + 1.0 / f32(n)));
        let j = (hash11(seed * 50.0 + f32(i)) - 0.5) * 0.02;
        // branch tips along the lower edge
        let teeth = abs(fract((x + j) / wid * (1.5 + f32(i) * 0.5)) - 0.5) * 0.045 * (0.5 + u);
        let droop = 0.035 * abs(x) / wid;
        let v = (y - bot - teeth + droop) / hgt;
        let half = wid * (1.0 - pow(clamp(v, 0.0, 1.0), 0.85));
        let e = min((half - abs(x - j)) * 0.80, (y - bot - teeth + droop));
        if (v > 0.0 && v < 1.0 && e > 0.0) {
            o.on = true;
            o.k = 0.42 + 0.9 * x / max(wid, 0.01) * 0.25 + 0.25 * v;
            o.part = f32(i);
            o.edge = e;
            o.shade = sh;
            o.low = v;
            return o;
        }
        // how close below this tier we are: it throws a shadow down
        if (abs(x - j) < wid) { sh = max(sh, 1.0 - clamp(-v * hgt / 0.045, 0.0, 1.0)); }
    }
    if (abs(x) < 0.016 && y < 0.2) {
        o.on = true; o.bark = true; o.k = 0.4 + 14.0 * x; o.part = 30.0; o.edge = 0.016 - abs(x); o.shade = sh; o.low = 0.5;
    }
    return o;
}

fn aspen(x: f32, y: f32, seed: f32, dist: f32) -> Leaf {
    var o = Leaf(false, false, 0.5, 0.0, 0.0, 0.0, 0.5);
    let time = g.anim.x * min(g.sun.w, 2.0);
    var sh = 0.0;
    for (var i = 0; i < 9; i++) {
        let h1 = hash11(seed * 71.0 + f32(i) * 1.3);
        let h2 = hash11(seed * 23.0 + f32(i) * 5.1);
        let a = f32(i) * 2.4 + seed * 6.0;
        let rr = 0.13 * sqrt(f32(i) / 8.0);
        let ce = vec2(cos(a) * rr * 0.95, 0.68 + sin(a) * rr * 1.55 + 0.02 * h1);
        let r0 = 0.085 + 0.045 * h2;
        let d = vec2(x, y) - ce;
        let an = atan2(d.y, d.x);
        let r = r0 * (1.0 + 0.09 * sin(an * 7.0 + h1 * 20.0 + 0.4 * sin(time * 2.0 + h1 * 9.0)));
        let l = length(d);
        if (l < r) {
            o.on = true;
            o.k = 0.45 + 2.0 * ce.x + 1.3 * d.y / r * 0.22 + 0.25 * (h1 - 0.5);
            o.part = f32(i);
            o.edge = r - l;
            o.shade = sh;
            o.low = 0.5 + 0.5 * d.y / r;
            return o;
        }
        sh = max(sh, 1.0 - clamp((length(d + vec2(0.01, 0.02)) - r) / 0.035, 0.0, 1.0));
    }
    let bend = 0.02 * sin(y * 5.0 + seed * 9.0);
    if (y < 0.75 && abs(x - bend) < 0.014 * (1.3 - y)) {
        o.on = true; o.bark = true; o.k = 0.55 + 20.0 * (x - bend); o.part = 30.0; o.shade = sh; o.edge = 0.012 - abs(x - bend);
        if (hash11(floor(y * 60.0) + seed * 40.0) > 0.80) { o.k = 0.05; }
    }
    return o;
}

fn frailejon(x: f32, y: f32, seed: f32) -> Leaf {
    var o = Leaf(false, false, 0.5, 0.0, 0.0, 0.0, 0.5);
    let c = vec2(0.0, 0.70);
    let d = vec2(x, y) - c;
    for (var ring = 0; ring < 2; ring++) {
        let n = select(13.0, 9.0, ring == 0);
        let a = (atan2(d.y, d.x) / 6.2831853 + 0.5) * n + seed * 5.0 + f32(ring) * 0.5;
        let ia = floor(a);
        let f = abs(fract(a) - 0.5) * 2.0;
        let r = select(0.29, 0.17, ring == 0) * (0.85 + 0.2 * hash11(ia + seed * 90.0));
        let l = length(d);
        let e = r * (1.0 - f * f) - l;
        if (e > 0.0) {
            o.on = true;
            o.k = 0.72 - 0.26 * f32(ring) + 0.9 * d.y;
            o.part = ia + 20.0 * f32(ring);
            o.edge = min(e, (1.0 - f) * l * 3.14 / n);
            o.shade = select(0.0, 1.0 - smoothstep(0.12, 0.22, l), ring == 1);
            o.low = l / r;
            return o;
        }
    }
    if (y < 0.7 && abs(x) < 0.075 + 0.02 * sin(y * 40.0)) {
        o.on = true; o.bark = true; o.k = 0.45 + 4.0 * x; o.part = 60.0; o.edge = 0.075 - abs(x); o.shade = smoothstep(0.35, 0.6, y);
    }
    return o;
}

@fragment
fn fs_flora(i: Obj) -> PaintOut {
    let ht = i.info.w;
    let y = i.uv.y / ht;
    let x = (i.uv.x - i.col.a * y * y) / ht;
    let seed = i.info.x;
    let kind = i.info.y;
    let px = i.hue.a / ht;
    if (y < 0.0) { discard; }
    var l: Leaf;
    if (kind < 0.5) { l = conifer(x, y, seed); }
    else if (kind < 1.5) { l = aspen(x, y, seed, i.info.z); }
    else { l = frailejon(x, y, seed); }
    if (!l.on) { discard; }
    let big = smoothstep(18.0, 50.0, 1.0 / px);     // detail only when it has room
    var fr = 0.25;
    if (kind > 0.5 && kind < 1.5 && noise3(vec3(i.col.x * 0.012, 3.0, i.col.z * 0.012)) > 0.0) { fr = 0.75; }
    var pal = flora_palette(10.0 + kind + fr, l.bark);
    let own = fract(seed * 13.7);
    let tint = mix(vec3(0.90, 0.98, 1.06), vec3(1.12, 1.04, 0.84), fract(seed * 5.9));
    let foot = i.col.xyz;
    var c: vec3<f32>;
    var amt = 1.0;
    // the ink climbs a tree from its foot
    let climb = bleed(foot) + 3.0 - i.uv.y * 0.45 + 1.6 * noise3(vec3(x * 14.0, y * 9.0, seed * 30.0));
    var st = STYLE;
    if (BLOCK && climb > 1.0) { st = WOOD; }
    if (st == PAPER) {
        if (PRINT) {
            pal = sheet_inks(select(MAT_FOLIAGE, MAT_BARK, l.bark), 0.0);
            if (!l.bark) { pal.s = vec3(0.03, 0.21, 0.27); pal.m = vec3(0.07, 0.38, 0.31); pal.l = vec3(0.42, 0.62, 0.26); }
            if (kind > 0.5 && l.bark) { pal.s = KEY; pal.m = vec3(0.90, 0.87, 0.78); pal.l = vec3(0.98, 0.95, 0.86); }
            else if (kind > 0.5 && fr > 0.5) { pal.s = vec3(0.74, 0.34, 0.16); pal.m = vec3(0.93, 0.58, 0.18); pal.l = vec3(0.99, 0.80, 0.34); }
            else if (kind > 0.5) { pal.s = vec3(0.24, 0.48, 0.32); pal.m = vec3(0.48, 0.67, 0.30); pal.l = vec3(0.76, 0.82, 0.40); }
        }
        let v = 0.34 + 0.05 * l.part * select(0.0, 1.0, kind < 0.5) + 0.35 * (own - 0.5) + select(0.0, 0.5 * (l.k - 0.45), !l.bark);
        c = ramp3(pal.s, pal.m, pal.l, floor(clamp(v + 0.18, 0.0, 0.99) * 7.0) / 7.0 + 0.07) * tint;
        if (PRINT && kind < 0.5 && !l.bark) {
            // carved needle strokes, printed a shade darker than the sheet
            let s = abs(fract(x / 0.017 + 3.0 * (y - 0.5) * sign(x)) - 0.5);
            c = mix(c, c * 0.76, big * step(s, 0.15) * step(l.low, 0.10 + 0.30 * hash11(floor(x / 0.017) + seed * 31.0)));
        }
        c *= 1.0 - 0.42 * l.shade * big;
        c = mix(c, vec3(1.0, 0.98, 0.9), 0.35 * big * (1.0 - smoothstep(0.8 * px, 1.7 * px, l.edge)) * step(l.low, 0.6));
    } else if (st == GLASS) {
        // each tier is cut again into a few panes
        var side = floor(x / 0.055 + 0.5 + 0.8 * (y - 0.5));
        var e2 = abs(fract(x / 0.055 + 0.5 + 0.8 * (y - 0.5)) - 0.5);
        var pe = (0.5 - e2) * 0.055;
        if (kind > 0.5 || l.bark) { side = 0.0; pe = 1.0; }
        let key = hash_f(hash3i(i32(l.part), i32(side), i32(seed * 60000.0)));
        c = ramp3(pal.s, pal.m, pal.l, 0.28 + 0.62 * key) * tint;
        c = lit_glass(c, normalize(foot + vec3(0.0, i.uv.y, 0.0) - g.cam_pos.xyz), key, vec2(x, y), 0.15);
        let e = min(l.edge, pe);
        c = mix(c, LEAD, mix(0.25, 1.0, big) * (1.0 - smoothstep(0.0022 + 0.5 * px, 0.0022 + 1.4 * px, e)));
    } else if (st == WOOD) {
        var wp = block_inks(select(MAT_FOLIAGE, MAT_BARK, l.bark), 0.0);
        if (BLOCK && !l.bark) { wp.s = vec3(0.03, 0.21, 0.27); wp.m = vec3(0.08, 0.40, 0.32); wp.l = vec3(0.42, 0.62, 0.26); }
        if (kind > 0.5 && !l.bark) {
            if (fr > 0.5) { wp.l = vec3(0.90, 0.72, 0.36); wp.m = vec3(0.82, 0.55, 0.26); wp.s = vec3(0.60, 0.34, 0.25); if (BLOCK) { wp.l = vec3(0.99, 0.78, 0.32); wp.m = vec3(0.94, 0.55, 0.16); wp.s = vec3(0.74, 0.32, 0.16); } }
            else { wp.l = vec3(0.66, 0.70, 0.42); wp.m = vec3(0.46, 0.58, 0.38); wp.s = vec3(0.25, 0.42, 0.36); }
        }
        if (kind > 0.5 && l.bark) { wp.l = vec3(0.94, 0.91, 0.82); wp.m = vec3(0.86, 0.83, 0.76); wp.s = KEY; }
        c = tone3(wp, l.k + 0.3 * (own - 0.5));
        c = mix(c, wp.s, l.shade * big * 0.8);
        // carved needle strokes hanging from the lower edge of each tier
        if (kind < 0.5 && !l.bark) {
            let s = abs(fract(x / 0.013 + 3.0 * (y - 0.5) * sign(x)) - 0.5);
            c = mix(c, KEY, select(0.8, 0.5, BLOCK) * big * step(s, 0.20) * step(l.low, select(0.34, 0.12, BLOCK) + 0.25 * hash11(floor(x / 0.013) + seed * 31.0)));
        }
        c = mix(c, KEY, big * (1.0 - smoothstep(0.4 * px, 1.4 * px, l.edge)));
    } else {
        var w = vec2(smoothstep(-0.5, 4.0, climb), 0.0);
        if (BLOCK) { w = vec2(0.0); }
        amt = w.x;
        c = ramp3(pal.s, pal.m, pal.l, l.k + 0.18 + 0.3 * (own - 0.5)) * tint;
        c = washed(c, vec3(x, y, seed) * 14.0 + foot, 0.03, w);
        // brush: wet and dark at the drooping tips, dry toward the stem
        let br = noise3(vec3(x * 95.0, y * 26.0 + abs(x) * 60.0, seed * 50.0));
        var ink = smoothstep(0.55, 0.0, l.low + 0.35 * br);
        if (kind > 0.5) { ink = smoothstep(0.62, 0.15, l.low + 0.45 * br) * 0.7; }
        if (l.bark) { ink = select(0.35 + 0.4 * br, 0.9, kind < 0.5); }
        c = mix(c, SUMI, clamp(ink, 0.0, 1.0) * mix(0.16, 0.74, amt) * mix(0.55, 1.0, big));
        if (BLOCK) {
            // far trees take the same faint tint as the hills they stand on
            var tc = vec3(0.10, 0.40, 0.33);
            if (kind > 0.5 && l.bark) { tc = vec3(0.90, 0.87, 0.80); }
            else if (kind > 0.5 && fr > 0.5) { tc = vec3(0.94, 0.55, 0.16); }
            else if (kind > 0.5) { tc = vec3(0.46, 0.62, 0.32); }
            c = mix(c, tc * mix(0.8, 1.15, l.k), 1.25 * far_tint(i.info.z));
        }
    }
    c = air(c, i.info.z, vec3(0.0));
    let id = 300.0 + floor(seed * 4000.0);
    return PaintOut(vec4(c, 1.0), vec4(id, i.info.z, 1.0, amt), depth_of(i.vd));
}
