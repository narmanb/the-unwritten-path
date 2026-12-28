// The ASCII world. Every fragment here is one character cell.
//
// fs_cells  - one character per cell for ground, water, rock, buildings, round
//             trees and sky, chosen from what the rays met (never from colours)
// vs_grass  - tufts and flowers: ASCII objects planted at fixed world spots
// vs_flora  - conifers, aspens and frailejones, drawn from trunk, branch and
//             leaf characters at the size they have in the grid
//
// Target 0: ink colour, a = character code. Target 1: paper colour.

@group(1) @binding(0) var facts: texture_2d<f32>;

struct Ink {
    ch: u32,
    fg: vec3<f32>,
    bg: vec3<f32>,
    m: f32,      // material for the character scale, when not the hit's own
};

struct CellOut {
    @location(0) ink: vec4<f32>,
    @location(1) paper: vec4<f32>,
    @builtin(frag_depth) depth: f32,
};

const C_SPACE: u32 = 32u;
const C_BANG: u32 = 33u;
const C_QUOTE: u32 = 34u;
const C_HASH: u32 = 35u;
const C_PCT: u32 = 37u;
const C_AMP: u32 = 38u;
const C_APOS: u32 = 39u;
const C_LPAR: u32 = 40u;
const C_RPAR: u32 = 41u;
const C_STAR: u32 = 42u;
const C_PLUS: u32 = 43u;
const C_COMMA: u32 = 44u;
const C_DASH: u32 = 45u;
const C_DOT: u32 = 46u;
const C_SLASH: u32 = 47u;
const C_0: u32 = 48u;
const C_8: u32 = 56u;
const C_COLON: u32 = 58u;
const C_SEMI: u32 = 59u;
const C_EQ: u32 = 61u;
const C_AT: u32 = 64u;
const C_A: u32 = 65u;
const C_H: u32 = 72u;
const C_BACK: u32 = 92u;
const C_CARET: u32 = 94u;
const C_UNDER: u32 = 95u;
const C_TICK: u32 = 96u;
const C_N: u32 = 110u;
const C_O: u32 = 111u;
const C_V: u32 = 118u;
const C_W: u32 = 119u;
const C_BAR: u32 = 124u;
const C_TILDE: u32 = 126u;

const NEAR_Z: f32 = 0.05;
const FAR_Z: f32 = 8000.0;

fn enc(ch: u32) -> f32 {
    return f32(ch) / 255.0;
}

fn depth_of(vd: f32) -> f32 {
    return clamp(FAR_Z / (FAR_Z - NEAR_Z) * (vd - NEAR_Z) / max(vd, NEAR_Z), 0.0, 1.0);
}

// height of one character cell at distance 1 (its width is 3/4 of that)
fn cell_ang() -> f32 {
    return 2.0 * g.cam_right.w * g.res.w;
}

// nearest power of two: world patterns change size in clean octaves
fn lod2(x: f32) -> f32 {
    return exp2(floor(log2(max(x, 1e-4)) + 0.5));
}

fn whash(p: vec3<f32>, s: f32, salt: i32) -> f32 {
    let c = vec3<i32>(floor(p / s));
    return hash_f(hash3i(c.x + salt * 7919, c.y, c.z));
}

fn lum(c: vec3<f32>) -> f32 {
    return dot(c, vec3(0.3, 0.55, 0.15));
}

// a touch more colour than the painted palette
fn vivid(c: vec3<f32>, k: f32) -> vec3<f32> {
    return max(mix(vec3(lum(c)), c, k), vec3(0.0));
}

fn paper(c: vec3<f32>, k: f32) -> vec3<f32> {
    return vivid(c, 1.15) * k;
}

fn bright(c: vec3<f32>, k: f32) -> vec3<f32> {
    return min(vivid(c, 1.25) * k + 0.03, vec3(1.0));
}

// character for a line running along screen direction d (y up)
fn line_ch(d: vec2<f32>) -> u32 {
    let ax = abs(d.x);
    let ay = abs(d.y);
    if (ay > 2.2 * ax) {
        return C_BAR;
    }
    if (ax > 2.6 * ay) {
        return C_DASH;
    }
    return select(C_BACK, C_SLASH, d.x * d.y > 0.0);
}

fn to_screen_dir(v: vec3<f32>) -> vec2<f32> {
    return vec2(dot(v, g.cam_right.xyz), dot(v, g.cam_up.xyz));
}

// travelling gusts, 0..1, moving over the land with the wind
fn gust(xz: vec2<f32>) -> f32 {
    let q = xz * 0.055 - vec2(0.8, 0.6) * g.anim.x * 0.32;
    return smoothstep(-0.25, 0.55, noise3(vec3(q.x, 4.0, q.y)));
}

// grid position (cells) and view distance of a world point
fn to_grid(p: vec3<f32>) -> vec3<f32> {
    let q = g.view_proj * vec4(p, 1.0);
    let s = q.xy / max(q.w, 1e-3);
    return vec3((s.x * 0.5 + 0.5) * g.res.x, (0.5 - s.y * 0.5) * g.res.y, q.w);
}

// ------------------------------------------------------------------ surfaces

// Is there a mark on the ground in this cell? Marks sit at fixed world spots;
// each spot owns exactly one character, the cell it projects into. The spots
// thin out with distance (coarser spots take over one by one, by hash, never
// all at once). Returns the spot's hash in 0..1, or -1 for bare ground.
fn ground_site(p: vec3<f32>, rd: vec3<f32>, wide: f32, deep: f32, c: vec2<f32>, sparse: f32) -> f32 {
    let want = max(sqrt(wide * deep) * sparse, 0.045);
    let l = log2(want);
    let l0 = floor(l);
    let f = l - l0;
    let dir = normalize(rd.xz + vec2(1e-5, 0.0));
    for (var k = 0; k < 2; k++) {
        let s = exp2(l0 + f32(k));
        let n = i32(clamp(ceil(deep / s) + 1.0, 1.0, 5.0));
        for (var i = 0; i < n; i++) {
            let o = select((f32(i) / f32(n - 1) - 0.5) * deep * 1.1, 0.0, n == 1);
            let q = vec2<i32>(floor((p.xz + dir * o) / s));
            let h = hash3i(q.x, i32(l0) + k + 60, q.y);
            let keep = hash_f(pcg(h + 5u));
            if ((k == 0 && keep < f) || (k == 1 && keep > f)) {
                continue;
            }
            let xz = (vec2<f32>(q) + 0.15 + 0.7 * vec2(hash_f(h), hash_f(pcg(h)))) * s;
            let a = to_grid(vec3(xz.x, terrain_h(xz), xz.y));
            if (all(floor(a.xy) == floor(c))) {
                return hash_f(pcg(h + 9u));
            }
        }
    }
    return -1.0;
}

// the same for steep faces: spots fill a 3D grid
fn face_site(p: vec3<f32>, s: f32, c: vec2<f32>, salt: i32) -> f32 {
    let q = vec3<i32>(floor(p / s));
    let h = hash3i(q.x + salt * 7919, q.y, q.z);
    let o = vec3(hash_f(h), hash_f(pcg(h)), hash_f(pcg(h + 1u))) * 0.5 + 0.25;
    let a = to_grid((vec3<f32>(q) + o) * s);
    return select(-1.0, hash_f(pcg(h + 9u)), all(floor(a.xy) == floor(c)));
}

fn ink_ground(h: Hit, p: vec3<f32>, rd: vec3<f32>, col: vec3<f32>, foot: f32, c: vec2<f32>) -> Ink {
    let tx = terrain_sample(p.xz);
    let rk = max(rockiness(p, h.n), alpine_rock(p, h.n) * (1.0 - home_w(p.xz))) * (1.0 - smoothstep(0.3, 0.6, tx.g));
    let snow = snow_w(p, h.n) * (1.0 - home_w(p.xz));
    let deep = foot / max(-dot(rd, h.n), 0.12);
    // far off, marks sink into the colour of the land
    let calm = smoothstep(60.0, 700.0, h.t);
    var o: Ink;
    if (tx.g > 0.5) {
        // trodden path: pebbles and dust
        let r = ground_site(p, rd, foot * 0.75, deep, c, 1.6);
        o.bg = paper(col, 0.64);
        o.fg = bright(col, 1.0 + 0.35 * r);
        o.ch = C_SPACE;
        if (r > 0.90) { o.ch = C_O; }
        else if (r > 0.78) { o.ch = C_COLON; }
        else if (r > 0.30) { o.ch = C_DOT; }
        else if (r >= 0.0) { o.ch = C_COMMA; }
        return o;
    }
    if (snow > 0.5) {
        o.m = SCALE_SNOW;
        o.bg = paper(col, 0.80);
        o.fg = bright(col, 1.25);
        let r = ground_site(p, rd, foot * 0.75, deep, c, 2.5);
        o.ch = C_SPACE;
        if (r > 0.85) { o.ch = C_STAR; } else if (r >= 0.0) { o.ch = C_DOT; }
        return o;
    }
    if (rk > 0.45 || 1.0 - h.n.y > 0.42) {
        // bare rock: cracks run down the fall line, ledges follow the strata
        let sr = lod2(max(foot, 0.05) * 1.5);
        let down = normalize(vec3(h.n.x * h.n.y, h.n.y * h.n.y - 1.0, h.n.z * h.n.y) - vec3(0.0, 1e-3, 0.0));
        let band = floor(p.y / (sr * 3.0) + 0.6 * noise3(vec3(p.x, 0.0, p.z) / (sr * 9.0)));
        let band2 = floor((p.y + foot * 0.9) / (sr * 3.0) + 0.6 * noise3(vec3(p.x, 0.0, p.z) / (sr * 9.0)));
        let rr = face_site(p, lod2(max(foot, 0.05) * mix(1.5, 1.9, calm)), c, 3);
        o.m = MAT_ROCK;
        o.bg = paper(col, 0.58);
        o.fg = bright(col, 1.12);
        o.ch = C_SPACE;
        let ld = whash(vec3(p.x, band * sr, p.z), sr * 5.0, 5);
        if (g.s.x < 0.5 && band != band2 && ld > 0.72 + 0.12 * calm) {
            o.ch = C_UNDER;
            o.fg = bright(col, 0.45);
        } else if (rr > 0.45) {
            o.ch = line_ch(to_screen_dir(down));
            o.fg = bright(col, select(0.55, 1.25, rr > 0.78));
        } else if (rr >= 0.0 && rr < 0.10 * (1.0 - calm)) {
            o.ch = C_HASH;
        } else if (rr > 0.18) {
            o.ch = C_DOT;
        } else if (rr >= 0.0) {
            o.ch = C_PCT;
            o.fg = bright(col, 0.7);
        }
        o.fg = mix(o.fg, o.bg, 0.35 * calm);
        return o;
    }
    // grass between the planted tufts: quiet, close to the ground colour, and
    // brushed lighter where a gust passes
    let gu = gust(p.xz) * g.sun.w * g.q.z;
    o.bg = paper(col, 0.60 + 0.05 * gu);
    o.fg = bright(col, 0.92 + 0.22 * min(gu, 1.2));
    let r = ground_site(p, rd, foot * 0.75, deep, c, 1.7);
    o.ch = C_SPACE;
    if (r > 0.74) { o.ch = C_COMMA; }
    else if (r > 0.52) { o.ch = C_QUOTE; }
    else if (r > 0.34) { o.ch = select(C_APOS, C_SLASH, gu > 0.75); }
    else if (r > 0.20) { o.ch = C_W; }
    else if (r >= 0.0) { o.ch = C_DOT; }
    o.fg = mix(o.fg, o.bg, 0.38 + 0.15 * calm);
    return o;
}

fn ink_water(p: vec3<f32>, rd: vec3<f32>, t: f32, foot: f32) -> Ink {
    let lv = p.y;
    let depth = max(lv - terrain_h(p.xz), 0.0);
    let time = g.anim.z;
    let deep = clamp(depth / 3.0, 0.0, 1.0);
    var body = mix(vec3(0.20, 0.62, 0.72), vec3(0.06, 0.26, 0.66), smoothstep(0.0, 1.0, deep));
    // mirror of what stands beyond the water, broken by the ripples
    let wob = noise3(vec3(p.x * 0.6 + time * 0.3, p.z * 0.6, time * 0.35));
    var r = reflect(rd, normalize(vec3(wob * 0.05, 1.0, 0.0)));
    r.y = abs(r.y);
    var refl = sky_with_clouds(r);
    if (g.s.w > 0.5) {
        let rh = trace(p + vec3(0.0, 0.03, 0.0), r, i32(g.q.x) / 3, i32(g.q.x * 0.3), min(g.q.y, 1600.0));
        if (rh.mat != MAT_SKY) {
            refl = shade_hit(rh, p, r) * 0.8;
        }
    }
    let fres = 0.12 + 0.5 * pow(1.0 - abs(rd.y), 5.0);
    let col = haze(mix(body, refl, fres), t, rd);

    // ripples: two crossing wave trains that travel over the lake, plus a
    // slow swell. Their length follows the cell's reach over the water, so
    // far water shows long calm strokes and never boils
    let reach = foot / max(-rd.y, 0.02);
    let wl = max(lod2(sqrt(foot * reach)) * 5.0, 0.55);
    let ph = time * 1.9 / sqrt(wl);
    let warp = 1.6 * noise3(vec3(p.x / wl * 0.5, time * 0.12, p.z / wl * 0.5));
    let a = sin((p.x * 0.42 + p.z * 0.91) / wl * 6.283 + warp * 2.0 - ph * 2.0);
    let b = sin((p.x * -0.63 + p.z * 0.78) / wl * 4.6 + warp * 3.0 - ph * 1.4);
    let f = a * 0.6 + b * 0.4 + 0.5 * warp;
    var o: Ink;
    o.bg = paper(col, 0.74 + 0.05 * f);
    o.fg = bright(col, 1.2);
    o.ch = C_SPACE;
    if (f > 0.62) {
        o.ch = C_TILDE;
        o.fg = bright(mix(col, vec3(0.72, 0.90, 1.0), 0.45), 1.15);
    } else if (f > 0.22) {
        o.ch = C_TILDE;
    } else if (f > 0.0) {
        o.ch = C_DASH;
        o.fg = bright(col, 0.95);
    }
    // sun glints riding the crests
    let sd = pow(max(dot(reflect(rd, vec3(0.0, 1.0, 0.0)), g.sun.xyz), 0.0), 10.0);
    if (f > 0.75 - 0.5 * sd && whash(vec3(p.x, floor(time * 2.5) * 50.0, p.z), max(lod2(foot * 0.75), 0.02), 9) > 0.965 - 0.30 * sd) {
        o.ch = C_STAR;
        o.fg = vec3(1.0, 0.97, 0.82);
    }
    // foam that laps in and out along the shore
    let lap = 0.10 + 0.07 * sin(time * 1.1 + 2.5 * noise3(vec3(p.x * 0.35, 0.0, p.z * 0.35)));
    if (depth < lap + 0.03 * foot) {
        o.ch = C_TILDE;
        o.fg = haze(vec3(0.96, 0.98, 0.98), t, rd);
        o.bg = paper(mix(col, vec3(0.8, 0.9, 0.9), 0.35), 0.75);
    }
    return o;
}

// stone laid in courses: joints are found where a course or a brick end
// passes through the cell, so walls keep clean one-character lines
fn ink_masonry(h: Hit, p: vec3<f32>, col: vec3<f32>, foot: f32, c: vec2<f32>) -> Ink {
    var o: Ink;
    o.bg = paper(col, 0.66);
    o.fg = bright(col, 0.42);
    if (h.n.y > 0.6) {
        o.ch = select(C_SPACE, C_DOT, whash(p, lod2(foot) * 2.0, 2) > 0.6);
        return o;
    }
    // from afar the stones are smaller than a character: only the shapes are
    // drawn. Coming closer, stones take over patch by patch
    if (g.s.x > 0.5 && whash(p, 2.0, 11) < smoothstep(0.55, 1.15, foot)) {
        let ci = vec2<i32>(c);
        let rl = fact(ci - vec2(1, 0), 1);
        let rr = fact(ci + vec2(1, 0), 0);
        let ru = fact(ci - vec2(0, 1), 2);
        let gap = 2.2;
        o.fg = bright(col, 1.0);
        if (ru.z != h.id || ru.x > h.t + gap) {
            o.ch = C_N;                  // battlements
        } else if (rl.z != h.id || rl.x > h.t + gap || rr.z != h.id || rr.x > h.t + gap) {
            o.ch = C_BAR;                // sides of towers and walls
        } else {
            let lk = light_k(MAT_CASTLE, p, h.n);
            // stone tones first, then only light and shade
            o.ch = select(C_SPACE, select(C_COLON, C_H, lk > 0.5), foot > 1.7);
            o.fg = bright(col, 0.78);
        }
        return o;
    }
    let q = p - g.castle_c.xyz;
    let hb = max(lod2(foot * 3.2), 0.5);
    let wb = hb * 2.0;
    let u = select(q.x, q.z, abs(h.n.x) > abs(h.n.z));
    let v = q.y;
    let row = floor(v / hb);
    let off = fract(row * 0.5) * wb;
    let hw = foot * 0.375;
    let e = foot * 0.5;
    let brick = hash_f(hash3i(i32(floor((u + off) / wb)), i32(row), i32(u * 0.0)));
    // each stone has its own tone
    o.bg *= 0.86 + 0.26 * brick;
    if (floor((v - e) / hb) != floor((v + e) / hb)) {
        o.ch = C_UNDER;
    } else if (floor((u + off - hw) / wb) != floor((u + off + hw) / wb)) {
        o.ch = C_BAR;
    } else if (brick > 0.6 && face_site(p, max(lod2(foot * 2.0), 0.1), c, 2) >= 0.0) {
        // worn stones
        o.ch = select(C_DOT, C_APOS, brick > 0.8);
        o.fg = mix(o.bg, bright(col, 1.1), 0.6);
    } else {
        o.ch = C_SPACE;
    }
    return o;
}

fn ink_leaves(h: Hit, p_in: vec3<f32>, col: vec3<f32>, foot: f32) -> Ink {
    // the leaf characters ride with the swaying crown
    var p = p_in;
    if (h.mat == MAT_FOLIAGE) {
        p -= tree_wind(u32(h.id) - N_FIXED, p.y);
    }
    let gu = gust(p.xz) * g.sun.w * g.q.z;
    p += vec3(0.05, 0.02, 0.04) * gu * sin(g.anim.x * 3.0 + p.x * 2.0 + p.y * 1.3);
    let s = max(lod2(foot * 1.05), 0.05);
    let r = whash(p, s, 4);
    let clump = noise3(p / max(s * 4.0, 0.5));
    var o: Ink;
    o.bg = paper(col, 0.56 + 0.14 * clump);
    o.fg = bright(col, 1.35 + 0.45 * clump) + vec3(0.03, 0.06, 0.02);
    if (r < 0.20) { o.ch = C_AMP; }
    else if (r < 0.40) { o.ch = C_AT; }
    else if (r < 0.56) { o.ch = C_PCT; }
    else if (r < 0.70) { o.ch = C_8; }
    else if (r < 0.82) { o.ch = C_O; }
    else if (r < 0.92) { o.ch = C_STAR; }
    else { o.ch = C_QUOTE; }
    if (clump < -0.38) {
        // gaps between the leaf clumps
        o.ch = select(C_COLON, C_SPACE, r > 0.5);
        o.bg *= 0.75;
    }
    if (r > 0.955) {
        o.fg = bright(mix(col, vec3(1.0, 0.95, 0.6), 0.4), 1.25);
    }
    return o;
}

const CLOUD_EDGE: f32 = 0.28;

fn in_cloud(c: vec2<f32>, hh: f32, l: u32) -> bool {
    let r = cell_ray(c);
    return r.y < 0.015 || cloud_density(g.cam_pos.xz + r.xz * hh / r.y - cloud_offset(l), l) > CLOUD_EDGE;
}

fn ink_sky(rd: vec3<f32>, c: vec2<f32>) -> Ink {
    let base = sky_color(rd);
    var o: Ink;
    o.ch = C_SPACE;
    o.bg = vivid(base, 1.1) * 0.95;
    o.fg = o.bg;
    if (g.clouds.y < -0.5 || rd.y < 0.015) {
        return o;
    }
    for (var k = 0u; k < 2u; k++) {
        let l = 1u - k;
        let hh = select(CLOUD_H0, CLOUD_H1, l == 1u);
        let q = g.cam_pos.xz + rd.xz * hh / rd.y - cloud_offset(l);
        let d = cloud_density(q, l);
        let fade = exp(-hh / rd.y / 3200.0) * smoothstep(0.01, 0.1, rd.y);
        if (d * fade < 0.04) {
            continue;
        }
        let sun_xz = normalize(g.sun.xz);
        let lit = 1.0 - 0.75 * cloud_density(q + sun_xz * 60.0, l);
        let cc = cloud_colour(rd, lit);
        o.bg = mix(o.bg, cc * 0.92, smoothstep(0.05, 0.6, d) * fade);
        o.fg = mix(o.bg, vec3(1.0, 0.99, 0.96), 0.75 * fade);
        // one line of characters traces the outline of the cloud
        o.ch = C_SPACE;
        if (d > CLOUD_EDGE) {
            let a = !in_cloud(c - vec2(1.0, 0.0), hh, l);
            let b = !in_cloud(c + vec2(1.0, 0.0), hh, l);
            let up = !in_cloud(c - vec2(0.0, 1.0), hh, l);
            let dn = !in_cloud(c + vec2(0.0, 1.0), hh, l);
            if (up) {
                o.ch = C_TILDE;
                if (a) { o.ch = C_SLASH; }
                if (b) { o.ch = C_BACK; }
            } else if (a) { o.ch = C_LPAR; }
            else if (b) { o.ch = C_RPAR; }
            else if (dn) { o.ch = C_UNDER; }
            else {
                // a few soft marks inside, drifting with the cloud
                let s = max(lod2(cell_ang() * hh / rd.y) * 4.0, 4.0);
                let h = hash3i(i32(floor(q.x / s)), i32(l), i32(floor(q.y / s)));
                let xz = (floor(q / s) + 0.2 + 0.6 * vec2(hash_f(h), hash_f(pcg(h)))) * s + cloud_offset(l);
                let at = to_grid(vec3(xz.x, g.cam_pos.y + hh, xz.y));
                if (all(floor(at.xy) == floor(c))) {
                    o.ch = select(C_TILDE, C_O, hash_f(pcg(h + 3u)) > 0.6);
                }
                o.fg = mix(o.bg, select(vec3(1.0), vec3(0.45, 0.5, 0.75), lit > 0.7), 0.4);
            }
        }
    }
    return o;
}

fn ink_for(h: Hit, ro: vec3<f32>, rd: vec3<f32>, c: vec2<f32>) -> Ink {
    if (h.mat == MAT_SKY) {
        return ink_sky(rd, c);
    }
    let p = ro + rd * h.t;
    let foot = h.t * cell_ang();
    if (h.mat == MAT_WATER) {
        return ink_water(p, rd, h.t, foot);
    }
    var col = shade_hit(h, ro, rd);
    if (h.id < 0.0 && h.t > 40.0) {
        // distant land: the colour of all four rays, so ridges stay calm
        var sum = col;
        var cnt = 1.0;
        for (var k = 0; k < 4; k++) {
            let f = fact(vec2<i32>(c), k);
            if (f.z < 0.0 && f.y == h.mat && f.x < h.t * 1.6 && f.x != h.t) {
                sum += shade_hit(to_hit(f), ro, fact_ray(vec2<i32>(c), k));
                cnt += 1.0;
            }
        }
        col = sum / cnt;
    }
    if (h.mat == MAT_GRASS || h.mat == MAT_PATH) {
        return ink_ground(h, p, rd, col, foot, c);
    }
    if (h.mat == MAT_CASTLE) {
        return ink_masonry(h, p, col, foot, c);
    }
    if (h.mat == MAT_FOLIAGE || h.mat == MAT_BUSH) {
        return ink_leaves(h, p, col, foot);
    }
    let s = max(lod2(foot * 1.2), 0.04);
    let r = whash(p, s, 7);
    var o: Ink;
    o.bg = paper(col, 0.60);
    o.fg = bright(col, 1.15);
    o.ch = C_SPACE;
    if (h.mat == MAT_ROOF) {
        // rows of tiles
        let hb = max(lod2(foot * 1.4), 0.25);
        let row = floor(p.y / hb);
        let u = floor(p.x / hb + p.z / hb + 0.5 * row);
        o.ch = select(C_CARET, C_A, hash_f(hash3i(i32(u), i32(row), 1)) > 0.75);
        o.bg = paper(col, 0.55 + 0.12 * fract(row * 0.5) * 2.0);
    } else if (h.mat == MAT_BARK) {
        let rr = whash(vec3(p.x, p.y * 0.25, p.z), max(s * 0.7, 0.03), 8);
        o.ch = select(select(C_BAR, C_BANG, rr > 0.6), C_LPAR, rr > 0.85);
        o.fg = bright(col, select(0.55, 1.35, rr > 0.35));
    } else if (h.mat == MAT_MONOLITH) {
        o.ch = select(select(C_SPACE, C_BAR, r > 0.55), C_SLASH, r > 0.9);
        o.fg = bright(col, select(0.6, 1.4, r > 0.75));
    } else if (h.mat == MAT_ARCH) {
        o.ch = select(select(C_SPACE, C_DOT, r > 0.45), C_HASH, r > 0.8);
        o.fg = bright(col, select(1.2, 0.6, r > 0.8));
    } else if (h.mat == MAT_PLAIN) {
        o.ch = select(C_SPACE, C_DASH, r > 0.7);
    } else {
        // boulders and the island's underside
        if (r > 0.85) { o.ch = C_HASH; }
        else if (r > 0.70) { o.ch = C_PCT; }
        else if (r > 0.45) { o.ch = C_DOT; }
        o.fg = bright(col, select(1.2, 0.6, r > 0.7));
    }
    return o;
}

// ---- pure characters: nothing is painted behind them, so light and dark come
// from which character stands in the cell. Every material has its own scale
// from faint to heavy.
const SCALE_SNOW: f32 = 20.0;
const NIGHT: vec3<f32> = vec3<f32>(0.012, 0.014, 0.026);

fn scale_ch(mat: f32, k: f32) -> u32 {
    let i = u32(clamp(k, 0.0, 0.999) * 8.0);
    var a = vec4<u32>(46u, 46u, 58u, 45u);              // . . : -
    var b = vec4<u32>(43u, 120u, 88u, 35u);             // + x X #
    if (mat == MAT_SKY) {
        a = vec4<u32>(46u, 46u, 58u, 58u);              // . . : :
        b = vec4<u32>(43u, 111u, 56u, 64u);             // + o 8 @
    } else if (mat == MAT_GRASS) {
        a = vec4<u32>(46u, 46u, 44u, 44u);              // . . , ,
        b = vec4<u32>(39u, 39u, 34u, 34u);              // ' ' " "
    } else if (mat == MAT_PATH || mat == MAT_PLAIN) {
        a = vec4<u32>(46u, 46u, 58u, 58u);              // . . : :
        b = vec4<u32>(58u, 59u, 59u, 37u);              // : ; ; %
    } else if (mat == MAT_WATER) {
        a = vec4<u32>(46u, 45u, 45u, 45u);              // . - - -
        b = vec4<u32>(61u, 61u, 126u, 126u);            // = = ~ ~
    } else if (mat == MAT_CASTLE) {
        a = vec4<u32>(58u, 45u, 43u, 120u);             // : - + x
        b = vec4<u32>(88u, 90u, 56u, 48u);              // X Z 8 0
    } else if (mat == MAT_ARCH || mat == MAT_ISLAND) {
        a = vec4<u32>(58u, 99u, 111u, 115u);            // : c o s
        b = vec4<u32>(83u, 38u, 56u, 64u);              // S & 8 @
    } else if (mat == SCALE_SNOW) {
        a = vec4<u32>(58u, 43u, 42u, 42u);              // : + * *
        b = vec4<u32>(37u, 38u, 38u, 64u);              // % & & @
    } else if (mat == MAT_ROCK) {
        a = vec4<u32>(46u, 58u, 59u, 43u);              // . : ; +
        b = vec4<u32>(120u, 37u, 35u, 38u);             // x % # &
    } else if (mat == MAT_MONOLITH) {
        a = vec4<u32>(33u, 124u, 73u, 73u);             // ! | I I
        b = vec4<u32>(72u, 72u, 35u, 35u);              // H H # #
    }
    return select(b[i & 3u], a[i & 3u], i < 4u);
}

// full strength colour: on black, the ink has to carry all of it
fn neon(c: vec3<f32>, v: f32) -> vec3<f32> {
    let m = max(max(c.r, c.g), max(c.b, 1e-3));
    let h = c / m;
    return clamp(mix(vec3(lum(h)), h, 1.35), vec3(0.0), vec3(1.0)) * clamp(v, 0.0, 1.0);
}

// What stands behind the castle, seen from afar, is dimmed a little so the
// castle reads without being brighter itself. 1 = untouched.
fn castle_hush(p: vec3<f32>, t: f32) -> f32 {
    let to = g.castle_c.xyz + vec3(0.0, 8.0, 0.0) - g.cam_pos.xyz;
    let d = length(to);
    let rd = (p - g.cam_pos.xyz) / max(t, 0.1);
    let off = length(cross(to, rd));
    let behind = smoothstep(d + 8.0, d + 40.0, t) * step(0.0, dot(to, rd));
    return 1.0 - 0.32 * behind * smoothstep(35.0, 70.0, d) * (1.0 - smoothstep(20.0, 58.0, off));
}

fn on_black(i: Ink, hm: f32, t: f32) -> Ink {
    let mat = select(hm, i.m, i.m > 0.5);
    var o = i;
    let l = lum(i.bg);
    let far = select(smoothstep(150.0, 1500.0, t), 0.0, mat == MAT_SKY);
    if (i.ch == C_SPACE) {
        // stretch the tones of each material over its scale
        var k = l * 1.75 - 0.12;
        if (mat == MAT_SKY) { k = l * 1.35 - 0.30; }
        if (mat == MAT_WATER) { k = l * 1.9 - 0.12; }
        o.ch = scale_ch(mat, k);
        o.fg = neon(i.bg, (0.34 + 0.95 * l) * (1.0 - 0.2 * far));
        if (mat == MAT_SKY) { o.fg = neon(i.bg, 0.55 + 0.6 * l); }
        if (mat == MAT_ROCK) {
            // rock faces: wide tonal range, so light and shade shape the peaks
            // (haze lifts far tones: take that back out first)
            let c2 = l - 0.10 * smoothstep(60.0, 900.0, t);
            o.ch = scale_ch(mat, (c2 - 0.13) * 3.1);
            o.fg = neon(i.bg * vec3(1.06, 0.96, 1.04), 0.16 + 1.9 * c2);
        }
        if (mat == MAT_PATH) { o.fg = neon(i.bg, 0.45 + 0.9 * l); }
        if (mat == MAT_GRASS) { o.fg = neon(i.bg * vec3(0.80, 1.08, 0.84), 0.26 + 0.95 * l); }
    } else if (lum(i.fg) < l) {
        // dark lines (mortar, ledges) become light lines
        o.fg = neon(i.bg, 0.46 + 0.7 * l);
    } else {
        o.fg = neon(i.fg, 0.30 + 1.0 * lum(i.fg));
    }
    if (mat == MAT_CASTLE) {
        // a shade warmer and lighter than the violet rock behind it
        let far_c = smoothstep(30.0, 80.0, t);
        o.fg = min(o.fg * mix(vec3(1.0), vec3(1.10, 1.0, 0.86), far_c), vec3(1.0));
    }
    o.bg = NIGHT;
    return o;
}

// one of the four rays of a cell
fn fact(c: vec2<i32>, k: i32) -> vec4<f32> {
    return textureLoad(facts, c * 2 + vec2(k & 1, k >> 1u), 0);
}

fn fact_ray(c: vec2<i32>, k: i32) -> vec3<f32> {
    return cell_ray(vec2<f32>(c) + vec2(0.25 + 0.5 * f32(k & 1), 0.25 + 0.5 * f32(k >> 1u)));
}

fn to_hit(f: vec4<f32>) -> Hit {
    var h: Hit;
    h.t = f.x;
    h.mat = f.y;
    h.id = f.z;
    h.n = unpack_n(f.w);
    return h;
}

@fragment
fn fs_cells(@builtin(position) pos: vec4<f32>) -> CellOut {
    let c = vec2<i32>(pos.xy);
    let ro = g.cam_pos.xyz;
    var f: array<vec4<f32>, 4>;
    var kn = 0;
    for (var k = 0; k < 4; k++) {
        f[k] = fact(c, k);
        if (f[k].x < f[kn].x) {
            kn = k;
        }
    }
    let near = to_hit(f[kn]);
    let rn = fact_ray(c, kn);
    let pn = ro + rn * near.t;
    // which quarters of the cell belong to the nearest thing?
    var mask = 0u;
    var count = 0u;
    var kf = -1;
    let ncl = near.id < 0.0 && near.mat != MAT_SKY;
    for (var k = 0; k < 4; k++) {
        var same = false;
        if (f[k].y != MAT_SKY && near.mat != MAT_SKY) {
            let fcl = f[k].z < 0.0;
            if (ncl && fcl) {
                let po = ro + fact_ray(c, k) * f[k].x;
                same = abs(dot(near.n, po - pn)) < 0.35 + 0.05 * near.t || f[k].x < near.t * 1.25;
            } else {
                same = f[k].z == near.id && f[k].x < near.t * 1.25 + 0.5;
            }
        } else {
            same = f[k].y == near.mat;
        }
        if (same) {
            mask |= 1u << u32(k);
            count++;
        } else {
            kf = k;
        }
    }
    var o: Ink;
    var t = near.t;
    var rd = rn;
    let mid = vec2<f32>(c) + 0.5;
    if (count >= 3u) {
        o = ink_for(near, ro, rn, mid);
        // ridgelines: this land ends here and much farther land (or sky)
        // starts in the cell above
        if (near.id < 0.0 && near.t > 30.0 && (near.mat == MAT_GRASS || near.mat == MAT_PATH) && c.y > 0) {
            let a0 = fact(c - vec2(0, 1), 2);
            let a1 = fact(c - vec2(0, 1), 3);
            if (min(a0.x, a1.x) > near.t * 1.22 + 6.0 && min(a0.z, a1.z) < 0.0) {
                // the crest runs across the slope the land has on screen
                let d = vec2(dot(near.n, g.cam_right.xyz), near.n.y);
                let e = line_ch(vec2(d.y, -d.x));
                o.ch = select(e, C_CARET, e == C_DASH);
                o.fg = bright(shade_hit(near, ro, rn), 1.3);
            }
        }
    } else {
        // an outline crosses this cell: the character takes its shape
        let far = to_hit(f[kf]);
        let rf = fact_ray(c, kf);
        let nc = shade_hit(near, ro, rn);
        let fk = ink_for(far, ro, rf, mid);
        o.bg = fk.bg;
        o.fg = bright(nc, 0.95);
        switch mask {
            case 3u: { o.ch = C_QUOTE; }
            case 12u: { o.ch = select(C_UNDER, C_EQ, near.mat == MAT_CASTLE); }
            case 5u, 10u: { o.ch = C_BAR; }
            case 6u: { o.ch = C_SLASH; }
            case 9u: { o.ch = C_BACK; }
            case 1u: { o.ch = C_TICK; }
            case 2u: { o.ch = C_APOS; }
            case 4u: { o.ch = C_COMMA; }
            default: { o.ch = C_DOT; }
        }
        if (near.mat == MAT_FOLIAGE || near.mat == MAT_BUSH) {
            // leafy outlines stay leafy
            o.ch = select(C_STAR, C_O, whash(pn, max(lod2(near.t * cell_ang()), 0.05), 4) > 0.5);
        }
        if (count == 1u) {
            t = far.t;
            rd = rf;
        }
    }
    if (g.s.x > 0.5) {
        o = on_black(o, near.mat, near.t);
        if (near.mat != MAT_SKY && near.mat != MAT_CASTLE && near.mat != MAT_ROOF) {
            o.fg *= castle_hush(pn, near.t);
        }
    }
    var out: CellOut;
    if (g.q.w > 1.5) {
        // checking views: what the cell knows, not what it looks like
        o.ch = u32(48.0 + near.mat);
        if (near.mat > 9.5) { o.ch = u32(55.0 + near.mat); }
        o.bg = vec3(fract(near.mat * 0.37), fract(near.mat * 0.61), fract(near.mat * 0.83)) * 0.6;
        o.fg = vec3(1.0);
    }
    out.ink = vec4(o.fg, enc(o.ch));
    out.paper = vec4(o.bg, 1.0);
    out.depth = select(depth_of(t * dot(rd, g.cam_fwd.xyz)), 1.0, t > 9.0e4);
    return out;
}

// ------------------------------------------------------------------ objects
// Objects are placed at a world point, then snapped to the character grid as
// one piece: they step from cell to cell together instead of crawling.

struct Obj {
    @builtin(position) pos: vec4<f32>,
    // foot cell x, y; top cell x, y
    @location(0) @interpolate(flat) ends: vec4<f32>,
    // seed, kind, view distance, half width in cells
    @location(1) @interpolate(flat) info: vec4<f32>,
    @location(2) @interpolate(flat) col: vec4<f32>,   // a: lean (cells at the top)
    @location(3) @interpolate(flat) hue: vec4<f32>,   // a: light from the right, -1..1
};

struct ObjOut {
    @location(0) ink: vec4<f32>,
    @location(1) paper: vec4<f32>,
};

fn cull() -> Obj {
    var o: Obj;
    o.pos = vec4(-2.0, -2.0, -2.0, 1.0);
    return o;
}

fn grid_quad(vi: u32, lo: vec2<f32>, hi: vec2<f32>, depth: f32) -> vec4<f32> {
    let c = vec2(f32(vi & 1u), f32(vi >> 1u));
    let q = mix(lo, hi, c) * g.res.zw;
    return vec4(q.x * 2.0 - 1.0, 1.0 - q.y * 2.0, depth, 1.0);
}

const GRASS_N: u32 = 64u;
const GRASS_LEVELS: u32 = 5u;
const GRASS_S0: f32 = 0.23;
const GRASS_D0: f32 = 5.6;

@vertex
fn vs_grass(@builtin(vertex_index) vi: u32, @builtin(instance_index) ii: u32) -> Obj {
    // Nested planting grid. Every spot has a rank: rank 0 spots are only
    // drawn close by, each higher rank is visible twice as far. Walking
    // towards a tuft never moves it, it only gains neighbours.
    let lv = ii / (GRASS_N * GRASS_N);
    let k = ii % (GRASS_N * GRASS_N);
    let s = GRASS_S0 * f32(1u << lv);
    let c = vec2<i32>(floor(g.cam_pos.xz / s)) + vec2<i32>(i32(k % GRASS_N), i32(k / GRASS_N)) - i32(GRASS_N / 2u);
    if (lv + 1u < GRASS_LEVELS && (c.x & 1) == 0 && (c.y & 1) == 0) {
        return cull();   // this spot belongs to a higher rank
    }
    let h0 = hash3i(c.x, i32(lv) + 40, c.y);
    let j = vec2(hash_f(h0), hash_f(pcg(h0)));
    let r1 = hash_f(pcg(h0 + 1u));
    let r2 = hash_f(pcg(h0 + 2u));
    let xz = (vec2<f32>(c) + j) * s;
    let dist = distance(xz, g.cam_pos.xz);
    let reach = GRASS_D0 * f32(1u << lv) * (0.75 + 0.5 * r1);
    if (dist > reach || dist < 0.8) {
        return cull();
    }
    let fwd = dot(vec3(xz.x, g.cam_pos.y, xz.y) - g.cam_pos.xyz, g.cam_fwd.xyz);
    if (fwd < -1.0) {
        return cull();
    }
    let p = vec3(xz.x, terrain_h(xz), xz.y);
    let a = to_grid(p);
    if (a.z < 0.5 || a.x < -12.0 || a.x > g.res.x + 12.0 || a.y < -4.0 || a.y > g.res.y + 40.0) {
        return cull();
    }
    if ((max(abs(xz.x), abs(xz.y)) < WORLD_HALF && p.y < WATER_Y + 0.12) || p.y < lake_level(xz) + 0.12) {
        return cull();
    }
    let tx = terrain_sample(xz);
    let n = terrain_normal(xz);
    let out_w = 1.0 - home_w(xz);
    let rk = max(rockiness(p, n), alpine_rock(p, n) * out_w);
    if (tx.g > 0.32 || rk > 0.4 || n.y < 0.62 || (out_w > 0.0 && snow_w(p, n) > 0.3)) {
        return cull();
    }
    // not inside the castle walls or a boulder
    let q = p + vec3(0.0, 0.25, 0.0);
    if (distance(p.xz, g.castle_c.xz) < 20.0 && (castle_sdf(q).x < 0.2 || sd_rect(p.xz - g.castle_c.xz, vec2(11.5, 9.5)) < 0.0)) {
        return cull();
    }
    let b = biome(xz);
    // tussocks on the paramo, short turf in the mountains, thin forest floor
    let tall = mix(1.0, 1.7, b.b * out_w) * (1.0 - 0.5 * b.r * out_w) * (1.0 - 0.45 * smoothstep(TREELINE - 60.0, TREELINE + 40.0, p.y) * (1.0 - b.b));
    var height = (0.20 + 0.34 * r2 * r2) * tall * (0.8 + 0.4 * tx.b);
    let fl = flower_field(xz) * vec2(flower_room(p, n), 1.0);
    let is_fl = hash_f(pcg(h0 + 3u)) < fl.x * 0.62;
    if (is_fl) {
        height = 0.28 + 0.26 * r2;
    }
    // new tufts grow in from nothing at the edge of their reach
    height *= 1.0 - smoothstep(0.82 * reach, reach, dist);
    let up = to_grid(p + vec3(0.0, height, 0.0));
    let foot_c = floor(a.xy);
    var rows = floor(a.y - up.y + 0.5);
    if (rows < 1.0 && !is_fl && lv < 2u && r1 < 0.5) {
        return cull();
    }
    rows = clamp(rows, 1.0, 60.0);
    // wind in gusts that travel over the meadow, and room for the walker
    let gu = gust(xz);
    let wt = g.anim.x;
    let wv = g.sun.w * g.q.z * (0.12 + 0.75 * gu) * (0.65 + 0.35 * sin(wt * 2.1 - dot(xz, vec2(0.8, 0.6)) * 0.9 + r1 * 2.0));
    var push = vec3(0.8, 0.0, 0.6) * wv * height * 0.9;
    for (var i = 0; i < 4; i++) {
        let tr = g.trail[i];
        let d = xz - tr.xy;
        let l = length(d);
        let kk = tr.z * (1.0 - smoothstep(0.35, 1.15, l)) * height;
        push += vec3(d.x, 0.0, d.y) / max(l, 0.05) * kk;
    }
    let lean = dot(push, g.cam_right.xyz) / (a.z * cell_ang() * 0.75);
    let half_w = clamp(ceil(rows * 0.42), 0.0, 14.0);
    let ext = ceil(abs(lean)) + half_w;

    var o: Obj;
    o.pos = grid_quad(vi, vec2(foot_c.x - ext, foot_c.y - rows + 1.0), vec2(foot_c.x + ext + 1.0, foot_c.y + 1.0), depth_of(a.z - 0.02 * a.z - 0.05));
    o.ends = vec4(foot_c, foot_c.x, foot_c.y - rows + 1.0);
    let rd = normalize(p - g.cam_pos.xyz);
    let m = noise3(vec3(xz.x * 0.18, 5.0, xz.y * 0.18));
    var gc = shade(MAT_GRASS, p, n, tx.b + 0.25 * m, 0.10 + 0.22 * (r1 - 0.5) + 0.16 * gu * g.sun.w * g.q.z);
    var tc = bright(haze(gc, dist, rd), 1.18);
    if (g.s.x > 0.5) {
        tc = neon(tc * vec3(0.78, 1.08, 0.80), 0.30 + 0.95 * lum(tc));
    }
    o.col = vec4(tc, lean);
    var hue = vec3(0.0);
    if (is_fl) {
        hue = bright(haze(flower_color(fl.y), dist * 0.5, rd), 1.15);
    }
    o.hue = vec4(hue, 0.0);
    o.info = vec4(r1, select(0.0, 1.0 + fl.y, is_fl), dist, half_w);
    return o;
}

@fragment
fn fs_grass(i: Obj) -> ObjOut {
    let c = floor(i.pos.xy);
    let rows = i.ends.y - i.ends.w + 1.0;
    let y = i.ends.y - c.y;             // 0 at the foot
    let x = c.x - i.ends.x;
    let v = (y + 0.5) / rows;
    let seed = i.info.x;
    let lean = i.col.a;
    var ch = 0u;
    var col = i.col.rgb;
    let sd = u32(seed * 65535.0);
    if (i.info.y > 0.5) {
        // a flower: one stem, a leaf or two, and a head
        let sx = floor(lean * v * v + 0.5);
        let top = y > rows - 1.5;
        if (top && abs(x - sx) < 0.5) {
            col = i.hue.rgb;
            let kind = u32(i.info.y);
            switch kind {
                case 1u: { ch = select(C_AT, C_STAR, rows < 3.0); }
                case 2u: { ch = select(C_O, C_STAR, rows < 2.0); }
                case 3u: { ch = C_STAR; }
                default: { ch = C_V; }
            }
        } else if (rows > 7.5 && y > rows - 3.5 && abs(x - sx) < 1.5) {
            // close up the head has petals around it
            col = i.hue.rgb;
            let dx = i32(x - sx);
            let dy = i32(y - (rows - 2.0));
            if (dy == 0) {
                ch = select(select(C_RPAR, C_LPAR, dx < 0), C_AT, dx == 0);
                if (dx == 0) { col = vec3(1.0, 0.86, 0.35); }
            } else if (dx == 0) {
                ch = select(C_BAR, C_DASH, dy > 0);
            } else if (dy > 0) {
                ch = C_DOT;
            } else {
                ch = select(C_APOS, C_TICK, dx < 0);
            }
        } else if (abs(x - sx) < 0.5) {
            ch = C_BAR;
        } else if (rows > 5.0 && abs(y - floor(rows * 0.4)) < 0.5 && abs(x - sx) < 1.5) {
            ch = select(C_BACK, C_SLASH, x > sx);
        }
    } else if (rows < 1.5) {
        // one character: the wind turns it
        if (abs(x) < 0.5) {
            if (lean > 0.5) { ch = C_SLASH; }
            else if (lean < -0.5) { ch = C_BACK; }
            else if (seed < 0.35) { ch = C_COMMA; }
            else if (seed < 0.6) { ch = C_QUOTE; }
            else if (seed < 0.8) { ch = C_W; }
            else { ch = C_V; }
        }
    } else {
        let nb = 3u + sd % 3u;
        for (var b = 0u; b < nb; b++) {
            let hb = pcg(sd * 8u + b);
            let side = hash_f(hb) * 2.0 - 1.0;
            let bh = rows * (1.0 - 0.6 * hash_f(pcg(hb)) * f32(min(b, 1u)));
            if (y >= bh) {
                continue;
            }
            let vb = (y + 0.5) / bh;
            let own = side * i.info.w * 0.75;
            let bx = side * min(rows * 0.10, 2.0) + own * vb * vb + lean * vb * vb * (bh / rows);
            if (abs(x - floor(bx + 0.5)) > 0.5) {
                continue;
            }
            // slope of the blade here, in cells per row
            let sl = 2.0 * (own + lean * bh / rows) * vb / bh;
            ch = C_BAR;
            if (sl > 0.30) { ch = C_SLASH; }
            if (sl < -0.30) { ch = C_BACK; }
            if (y + 1.0 >= bh) {
                ch = select(ch, C_APOS, abs(sl) < 0.30);
            }
            col = i.col.rgb * (0.62 + 0.48 * vb) * (0.88 + 0.24 * hash_f(hb + 9u));
            break;
        }
    }
    if (ch == 0u) {
        discard;
    }
    return ObjOut(vec4(min(col, vec3(1.0)), enc(ch)), vec4(0.0));
}

struct FloraIn {
    @location(0) a: vec4<f32>,   // foot xyz, height
    @location(1) b: vec4<f32>,   // kind, seed
};

@vertex
fn vs_flora(@builtin(vertex_index) vi: u32, v: FloraIn) -> Obj {
    let p = v.a.xyz;
    let a = to_grid(p);
    if (a.z < 0.6) {
        return cull();
    }
    let up = to_grid(p + vec3(0.0, v.a.w, 0.0));
    let kind = v.b.x;
    let seed = v.b.y;
    var ratio = 0.21;                      // half width / height, in metres
    if (kind > 0.5) { ratio = 0.27; }
    if (kind > 1.5) { ratio = 0.24; }
    let cw = a.z * cell_ang() * 0.75;
    let foot_c = floor(a.xy);
    let rows = max(floor(a.y - up.y + 0.5), 1.0);
    let half_w = floor(v.a.w * ratio * (0.85 + 0.3 * fract(seed * 7.3)) / cw + 0.5);
    let wt = g.anim.x;
    let gu = gust(p.xz);
    let wv = g.sun.w * g.q.z * (0.15 + 0.85 * gu) * (0.55 + 0.45 * sin(wt * 1.3 - dot(p.xz, vec2(0.11, 0.07)) + seed * 6.0));
    let stiff = select(select(0.045, 0.06, kind > 0.5), 0.02, kind > 1.5);
    let lean = wv * v.a.w * stiff * dot(vec3(0.8, 0.0, 0.6), g.cam_right.xyz) / cw;
    let shear = floor(up.x) - foot_c.x;
    let ext = half_w + ceil(abs(lean)) + 1.0;
    let lo = vec2(foot_c.x + min(shear, 0.0) - ext, foot_c.y - rows);
    let hi = vec2(foot_c.x + max(shear, 0.0) + ext + 1.0, foot_c.y + 1.0);
    if (hi.x < 0.0 || lo.x > g.res.x || hi.y < 0.0 || lo.y > g.res.y) {
        return cull();
    }
    var o: Obj;
    o.pos = grid_quad(vi, lo, hi, depth_of(a.z * 0.985 - 0.05));
    o.ends = vec4(foot_c, foot_c.x + shear, foot_c.y - rows + 1.0);
    o.info = vec4(seed, kind, distance(p, g.cam_pos.xyz), half_w);
    o.col = vec4(p, lean);
    o.hue = vec4(0.0, 0.0, 0.0, clamp(dot(g.sun.xyz, g.cam_right.xyz) * 1.4, -1.0, 1.0));
    return o;
}

struct Leaf {
    ch: u32,        // 0: nothing here
    k: f32,         // light along the palette
    bark: bool,
};

// Conifer. x: cells from the trunk, y: rows from the foot.
fn conifer(x: f32, y: f32, rows: f32, hw: f32, seed: u32, sun: f32) -> Leaf {
    var l = Leaf(0u, 0.5, false);
    let ax = abs(x);
    if (rows < 2.5) {
        if (ax < 0.5) {
            l.ch = select(C_CARET, C_A, y < 0.5);
        }
        return l;
    }
    // bare trunk under the skirt
    let tr = max(1.0, floor(rows * 0.09 + 0.5));
    if (y < tr) {
        let tw = floor(rows * 0.018);
        if (ax <= tw) {
            l.ch = select(C_BAR, C_H, tw < 0.5 && rows > 14.0);
            l.bark = true;
            l.k = 0.45 + 0.35 * sun * sign(x);
        }
        return l;
    }
    let ch = rows - tr;                      // crown rows
    let yc = y - tr;
    if (yc > ch - 1.5) {
        if (ax < 0.5) {
            l.ch = select(C_CARET, C_BAR, rows > 16.0);
            l.k = 0.8;
        }
        return l;
    }
    // tiers of branches: each flares out and droops, the next one starts
    // inside it. More tiers as the tree gets closer
    var tiers = 3.0;
    if (rows > 11.0) { tiers = 5.0; }
    if (rows > 24.0) { tiers = 9.0; }
    if (rows > 60.0) { tiers = 16.0; }
    let th = ch / tiers;
    let ti = floor(yc / th);
    let in_t = yc / th - ti;                 // 0 at the branch tips, 1 at the top
    let wob = hash_f(pcg(seed * 31u + u32(ti) * 2u + select(0u, 1u, x > 0.0)));
    let full = hw * pow(1.0 - (ti + 0.15) / tiers, 0.85) * (0.80 + 0.32 * wob);
    let w = max(full * (1.0 - 0.62 * in_t), 0.6);
    let edge = floor(w + 0.5);
    if (ax > edge + 0.1) {
        return l;
    }
    let row_i = u32(y);
    let r = hash_f(pcg(pcg(seed + row_i * 131u) + u32(i32(x) + 512)));
    let side = select(-1.0, 1.0, x > 0.0);
    l.k = 0.30 + 0.30 * in_t + 0.30 * sun * x / max(hw, 1.0) + 0.16 * (r - 0.5);
    if (in_t * th < 0.95 && ti > 0.0 && ax < edge - 0.5 && rows > 11.0) {
        // dark hollow under a tier, with the trunk showing through
        l.k = 0.06;
        l.ch = select(C_COLON, C_CARET, r > 0.45);
        if (ax < 0.5) { l.ch = C_BAR; l.bark = true; l.k = 0.3; }
        return l;
    }
    if (ax > edge - 0.6) {
        // branch ends
        l.ch = select(C_SLASH, C_BACK, x > 0.0);
        if (ax < 0.5) { l.ch = C_A; }
        if (in_t * th < 0.95 && rows > 11.0) {
            l.ch = select(C_COMMA, C_DOT, side > 0.0);
            if (r > 0.4) { l.ch = select(C_SLASH, C_BACK, x > 0.0); }
        }
        l.k += 0.18;
        return l;
    }
    if (ax < 0.5) {
        l.ch = select(C_BAR, C_CARET, r > 0.35);
    } else if (r < 0.34) {
        l.ch = select(C_SLASH, C_BACK, x > 0.0);
    } else if (r < 0.62) {
        l.ch = C_CARET;
        l.k += 0.10;
    } else if (r < 0.78) {
        l.ch = C_STAR;
    } else if (r < 0.90) {
        l.ch = C_W;
        l.k -= 0.08;
    } else {
        l.ch = C_V;
        l.k += 0.14;
    }
    return l;
}

fn aspen(x: f32, y: f32, rows: f32, hw: f32, seed: u32, sun: f32, time: f32) -> Leaf {
    var l = Leaf(0u, 0.5, false);
    let ax = abs(x);
    if (rows < 2.5) {
        if (ax < 0.5) {
            l.ch = select(C_O, C_BAR, y < 0.5 && rows > 1.5);
            l.bark = l.ch == C_BAR;
        }
        return l;
    }
    let v = (y + 0.5) / rows;
    let cv = (v - 0.66) / 0.36;
    let side = select(0u, 1u, x > 0.0);
    let bump = hash_f(pcg(seed * 17u + u32(v * 7.0) * 2u + side));
    let w = hw * sqrt(max(1.0 - cv * cv, 0.0)) * (0.72 + 0.4 * bump);
    if (v > 0.30 && ax <= max(w, 0.4)) {
        let cell = pcg(pcg(seed + u32(y) * 131u) + u32(i32(x) + 512));
        let r = hash_f(cell);
        // quaking leaves: each flips on its own beat
        let q = hash_f(pcg(cell + u32(floor(time * 3.0 + r * 9.0))));
        l.k = 0.42 + 0.22 * cv + 0.30 * sun * x / max(hw, 1.0) + 0.30 * (q - 0.5);
        l.ch = select(select(C_O, C_STAR, q > 0.6), C_AT, r > 0.7);
        if (r < 0.14 && ax < w - 1.0) {
            l.ch = C_COLON;
            l.k = 0.08;
        }
        return l;
    }
    let tw = floor(rows * 0.014);
    if (v < 0.5 && ax <= tw) {
        l.bark = true;
        l.ch = select(C_BAR, C_EQ, hash_f(pcg(seed + u32(y))) > 0.8);
        l.k = 0.6 + 0.3 * sun * sign(x);
    }
    return l;
}

fn frailejon(x: f32, y: f32, rows: f32, hw: f32, seed: u32, sun: f32) -> Leaf {
    var l = Leaf(0u, 0.5, false);
    let ax = abs(x);
    if (rows < 2.5) {
        if (ax < 0.5) {
            l.ch = select(C_STAR, C_BAR, y < 0.5 && rows > 1.5);
            l.bark = l.ch == C_BAR;
        }
        return l;
    }
    let v = (y + 0.5) / rows;
    let r = hash_f(pcg(pcg(seed + u32(y) * 131u) + u32(i32(x) + 512)));
    l.k = 0.5 + 0.3 * sun * x / max(hw, 1.0) + 0.2 * (r - 0.5);
    if (v > 0.62) {
        // rosette: long woolly leaves fanning out of the crown
        let q = vec2(x * 0.75, (v - 0.72) * rows);
        let rr = length(q) / max(hw * 0.75 + 0.5, 0.8);
        if (rr > 1.0 + 0.25 * (r - 0.5)) {
            return l;
        }
        l.k += 0.25 * (1.0 - rr) + 0.1;
        if (rr < 0.28) {
            l.ch = C_AT;
        } else {
            l.ch = line_ch(q);
        }
        return l;
    }
    let sk = max(floor(hw * (0.34 + 0.12 * sin(v * 9.0))), 0.0);
    if (ax <= sk) {
        l.bark = true;
        l.ch = select(select(C_BAR, C_W, r > 0.6), C_SEMI, r > 0.85);
        l.k -= 0.15 * (1.0 - v);
    }
    return l;
}

// the character a plant has in cell x, y (0 at the foot), if any
fn leaf_at(i: Obj, c: vec2<f32>) -> Leaf {
    let rows = i.ends.y - i.ends.w + 1.0;
    let y = i.ends.y - c.y;
    if (y < 0.0 || y >= rows) {
        return Leaf(0u, 0.5, false);
    }
    let v = (y + 0.5) / rows;
    let shift = floor((i.ends.z - i.ends.x) * v + i.col.a * v * v + 0.5);
    let x = c.x - i.ends.x - shift;
    let seed = u32(i.info.x * 65535.0);
    if (i.info.y < 0.5) {
        return conifer(x, y, rows, i.info.w, seed, i.hue.a);
    } else if (i.info.y < 1.5) {
        return aspen(x, y, rows, i.info.w, seed, i.hue.a, g.anim.x * min(g.sun.w, 2.0));
    }
    return frailejon(x, y, rows, i.info.w, seed, i.hue.a);
}

// Soft shadow a plant casts on the plants behind it, in the cells just
// outside its outline. Drawn after all plants; it only dims characters that
// belong to a plant farther away, and each cell once (stencil).
@fragment
fn fs_flora_shade(i: Obj) -> ObjOut {
    let c = floor(i.pos.xy);
    // small far trees cast none, or the shadow would swallow their neighbours
    let size = smoothstep(6.0, 20.0, i.ends.y - i.ends.w + 1.0);
    if (g.s.x < 0.5 || size <= 0.0 || leaf_at(i, c).ch != 0u) {
        discard;
    }
    let near = leaf_at(i, c + vec2(1.0, 0.0)).ch + leaf_at(i, c - vec2(1.0, 0.0)).ch + leaf_at(i, c + vec2(0.0, 1.0)).ch;
    if (near == 0u) {
        discard;
    }
    return ObjOut(vec4(vec3(mix(1.0, 0.42, size)), 1.0), vec4(1.0));
}

@fragment
fn fs_flora(i: Obj) -> ObjOut {
    let c = floor(i.pos.xy);
    let kind = i.info.y;
    let l = leaf_at(i, c);
    if (l.ch == 0u) {
        discard;
    }
    // aspens turn gold by grove (large patches), as in the ground palette
    var fr = 0.25;
    if (kind > 0.5 && kind < 1.5 && noise3(vec3(i.col.x * 0.012, 3.0, i.col.z * 0.012)) > 0.0) {
        fr = 0.75;
    }
    let pal = flora_palette(10.0 + kind + fr, l.bark);
    var col = ramp3(pal.s, pal.m, pal.l, clamp(l.k, 0.0, 1.0));
    col *= 0.78 + 0.5 * fract(i.info.x * 13.7);
    let rd = normalize(i.col.xyz - g.cam_pos.xyz);
    let hz = haze(col, i.info.z, rd);
    if (g.s.x > 0.5) {
        // each tree leans a little warmer or cooler and lighter or darker
        // than its neighbours, and the forest dims with depth
        let q = fract(i.info.x * 5.9);
        let hue = mix(vec3(0.80, 0.97, 1.06), vec3(1.22, 1.04, 0.78), q);
        let own = (0.84 + 0.30 * fract(i.info.x * 13.7)) * mix(1.0, 0.80, smoothstep(20.0, 260.0, i.info.z));
        let v = (0.22 + 1.05 * l.k) * own * castle_hush(i.col.xyz, i.info.z);
        return ObjOut(vec4(neon(mix(col, hz, 0.6) * hue, v), enc(l.ch)), vec4(NIGHT, 1.0));
    }
    return ObjOut(vec4(bright(hz, 1.22), enc(l.ch)), vec4(paper(haze(pal.s * 0.7 + col * 0.35, i.info.z, rd), 0.62), 1.0));
}
