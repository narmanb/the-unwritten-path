// Living brushstrokes: instanced, world-anchored pigment marks.
// One instance = one stroke; four vertices make a screen-aligned card whose
// visible shape is the brush mask from the procedural atlas.

@group(1) @binding(0) var info_tex: texture_2d<f32>;
@group(1) @binding(1) var atlas: texture_2d_array<f32>;
@group(1) @binding(2) var atlas_samp: sampler;
@group(1) @binding(3) var under_tex: texture_2d<f32>;

struct SIn {
    @location(0) a: vec4<f32>,
    @location(1) b: vec4<f32>,
    @location(2) c: vec4<f32>,
    @location(3) d: vec4<f32>,
};

struct SOut {
    @builtin(position) pos: vec4<f32>,
    @location(0) color: vec3<f32>,
    @location(1) uv: vec2<f32>,
    @location(2) @interpolate(flat) mask: i32,
    @location(3) @interpolate(flat) alpha: f32,
    @location(4) @interpolate(flat) depth: f32,
    @location(5) @interpolate(flat) mat_obj: vec2<f32>,
    @location(6) @interpolate(flat) tol: f32,
};

fn rot2(v: vec2<f32>, a: f32) -> vec2<f32> {
    let s = sin(a);
    let c = cos(a);
    return vec2(c * v.x - s * v.y, s * v.x + c * v.y);
}

fn accent(mat: f32, k: f32, r: f32) -> vec3<f32> {
    if (mat < 1.5) {
        if (k < 0.5) {
            return select(vec3(0.44, 0.36, 0.76), vec3(0.22, 0.40, 0.82), r < 0.5);
        }
        return select(vec3(0.98, 0.88, 0.40), vec3(0.95, 0.56, 0.28), r < 0.35);
    } else if (mat < 2.5) {
        if (k < 0.5) {
            return vec3(0.44, 0.40, 0.80);
        }
        return select(vec3(1.0, 0.93, 0.72), vec3(0.94, 0.58, 0.58), r < 0.4);
    } else if (mat < 3.5) {
        return select(vec3(0.96, 0.90, 0.78), vec3(0.30, 0.66, 0.70), r < 0.5);
    } else if (mat < 4.5) {
        if (k < 0.5) {
            return select(vec3(0.16, 0.30, 0.70), vec3(0.10, 0.46, 0.48), r < 0.5);
        }
        return select(vec3(0.94, 0.90, 0.42), vec3(0.98, 0.70, 0.30), r < 0.3);
    }
    return select(vec3(0.50, 0.42, 0.86), vec3(1.0, 0.78, 0.52), k > 0.5);
}

fn offscreen() -> SOut {
    var o: SOut;
    o.pos = vec4(2.0, 2.0, 2.0, 1.0);
    o.alpha = 0.0;
    return o;
}

fn stroke_body(vi: u32, s: SIn) -> SOut {
    let corner = vec2(f32(vi & 1u), f32(vi >> 1u) * 2.0 - 1.0);
    let time = g.cam_pos.w;
    let wt = g.anim.x;   // wind clock (speed follows the Wind setting)
    let skt = g.anim.y;  // sky clock (speed follows the Sky setting)
    let motion = g.q.z;
    let tick = g.cam_fwd.w;
    let packed = s.d.x;
    let obj = floor(packed / 16.0) - 1.0;
    let mat = packed - (obj + 1.0) * 16.0;
    let layer = s.d.y;
    let dark = s.c.w >= 1.0;
    let seed = fract(s.c.w);
    let sbits = u32(seed * 16777216.0);
    let mask_bits = u32(g.s.x);

    // coarse / fine visibility toggle (sky keeps its own coarse/fine flag in d.w)
    var lay = layer;
    if (layer > 1.5) {
        lay = s.d.w;
    }
    if (lay < 0.5 && (mask_bits & 1u) == 0u) {
        return offscreen();
    }
    if (lay > 0.5 && (mask_bits & 2u) == 0u) {
        return offscreen();
    }

    var p = s.a.xyz;
    var dir = s.b.xyz;
    var n = s.c.xyz;
    var life = 1.0;
    var size = s.a.w;
    var flutter = 0.0;
    var gust_k = 0.0;
    let is_grass = mat == MAT_GRASS || mat == MAT_FLOWER;

    // slow pigment cadence: every stroke re-touches itself every ~0.7 s,
    // staggered so only a few change on any 10 Hz tick
    let period = 7.0;
    let k = floor((tick + seed * period) / period);
    let r1 = hash_f(pcg(sbits ^ pcg(u32(k) + 17u)));
    let r2 = hash_f(pcg(sbits ^ pcg(u32(k) + 91u)));
    let jitter_amt = select(0.0, g.anim.z, motion > 0.5);

    if (layer > 1.5 && mat == MAT_CLOUD) {
        // cloud strokes are already placed and moved in vs_cloud
        p = g.cam_pos.xyz + normalize(p) * 900.0;
        size = size * 900.0;
    } else if (layer > 1.5) {
        // sky: a direction; strokes ride the currents in world space
        let ph = fract(seed * 13.7 + skt * 0.03 * motion);
        life = sin(ph * PI);
        let spin = skt * 0.006 * motion;
        let cs = cos(spin);
        let sn = sin(spin);
        let q0 = p + dir * (ph - 0.5) * size * 1.8;
        let drift = normalize(vec3(cs * q0.x - sn * q0.z, q0.y, sn * q0.x + cs * q0.z));
        p = g.cam_pos.xyz + drift * 900.0;
        size = size * 900.0;
    } else if (mat == MAT_WATER) {
        let ph = fract(seed * 7.3 + time * 0.09 * motion);
        p += dir * (ph - 0.5) * 1.4;
        life = smoothstep(0.0, 0.25, ph) * smoothstep(1.0, 0.75, ph);
    } else if (mat == MAT_FOLIAGE || mat == MAT_BARK) {
        let wind = g.sun.w * motion;
        let sway = s.d.w * s.d.w;
        let phase = dot(p.xz, vec2(0.11, 0.07));
        let gust = 0.5 + 0.5 * sin(wt * 0.7 - phase * 1.3);
        let wd = normalize(vec3(0.8, 0.0, 0.6));
        // same sway as the underpainting tree (tree_wind), so no still ghost shows through
        p += tree_wind(u32(obj - 4.0), p.y);
        p.y += wind * sway * 0.06 * sin(wt * 2.3 + seed * 6.0);
        flutter = wind * select(0.0, 0.16, mat == MAT_FOLIAGE) * sway * sin(wt * 3.3 + seed * 40.0) * (0.4 + gust);
    } else if (is_grass) {
        // gusts rolling across the meadow: irregular world-space waves
        let wd2 = vec2(0.8, 0.6);
        let gw = noise3(vec3(p.x * 0.06 - wd2.x * wt * 0.55, p.z * 0.06 - wd2.y * wt * 0.55, wt * 0.08));
        gust_k = smoothstep(-0.15, 0.75, gw) * motion * min(g.sun.w, 3.0);
        if (dir.y > 0.7) {
            // upright blades bend downwind
            dir = normalize(dir + vec3(wd2.x, 0.0, wd2.y) * (0.15 * g.sun.w + 0.8 * gust_k) * motion);
            p += vec3(wd2.x, 0.0, wd2.y) * 0.05 * gust_k;
        } else {
            flutter = 0.07 * gust_k * sin(wt * 2.0 + seed * 30.0);
        }
        // flowers nod a little in the wind (never much)
        if (mat == MAT_FLOWER) {
            let nod = (0.012 * min(g.sun.w, 3.0) * motion + 0.035 * gust_k) * (0.55 + 0.45 * sin(wt * 2.1 + seed * 25.0));
            p += vec3(wd2.x, 0.0, wd2.y) * nod;
        }
        // flowers and upright blades part around the walker, then close again
        if (mat == MAT_FLOWER || dir.y > 0.7) {
            var push = vec2(0.0);
            for (var k = 0; k < 4; k++) {
                let tp = g.trail[k];
                let dv = p.xz - tp.xy;
                let r = length(dv);
                push += dv / max(r, 0.05) * tp.z * (1.0 - smoothstep(0.25, 1.3, r));
            }
            let pl = length(push);
            if (pl > 1.0) {
                push /= pl;
            }
            if (mat == MAT_FLOWER) {
                p += vec3(push.x, -0.12 * min(pl, 1.0), push.y) * 0.4;
            } else {
                dir = normalize(dir + vec3(push.x, 0.0, push.y) * 1.4);
                p += vec3(push.x, 0.0, push.y) * 0.12;
            }
        }
    }
    if (obj == 3.0 || obj == 4.0 + g.arch_c.w) {
        p.y += g.castle_c.w;
    }
    if (obj == 0.0) {
        let qa = p - g.arch_c.xyz;
        if (qa.y > 2.5 && abs(atan2(qa.x, qa.y - 2.9)) < 0.34) {
            p.y += g.mono_c.w;
        }
    }

    let to_cam = g.cam_pos.xyz - p;
    let dist = length(to_cam);
    let view_depth = dot(p - g.cam_pos.xyz, g.cam_fwd.xyz);
    if (view_depth < 0.12) {
        return offscreen();
    }
    // back-facing surface marks are hidden by the surface in front
    if (layer < 1.5 && mat != MAT_FOLIAGE && dot(n, to_cam) < -0.05 * dist) {
        return offscreen();
    }

    let clip = g.view_proj * vec4(p, 1.0);
    let clip2 = g.view_proj * vec4(p + dir * 0.05 * max(dist, 1.0), 1.0);
    let res = g.res.xy;
    var sdir = (clip2.xy / clip2.w - clip.xy / clip.w) * res * 0.5;
    if (dot(sdir, sdir) < 1e-6) {
        sdir = vec2(0.0, 1.0);
    }
    sdir = normalize(sdir);
    sdir = rot2(sdir, (r1 - 0.5) * 0.12 * jitter_amt + flutter);

    let focal = res.y * 0.5 / g.cam_right.w;
    var len_px = size * focal / view_depth;
    var wid_px = len_px * s.b.w;
    let max_px = res.y * 0.22;
    if (len_px > max_px) {
        let f = max_px / len_px;
        len_px *= f;
        wid_px *= f;
    }

    // alpha: sub-pixel fade, layer distance fade, near-camera fade, life
    var alpha = smoothstep(0.45, 1.3, wid_px) * life;
    let is_terrain = mat < 2.5 || mat == MAT_FLOWER || (mat == MAT_ROCK && obj < 0.0);
    let fade_mul = select(2.2, 1.0, is_terrain || mat == MAT_WATER);
    if (layer < 1.5) {
        if (lay < 0.5) {
            let e = g.s.y * fade_mul;
            alpha *= 1.0 - smoothstep(e * 0.72, e, dist);
        } else {
            let e = g.s.z * fade_mul;
            alpha *= 1.0 - smoothstep(e * 0.62, e, dist);
        }
        alpha *= smoothstep(0.3, 1.0, view_depth);
    }

    // anchor visibility against the underpainting depth (soft, 5 taps)
    let ndc = clip.xy / clip.w;
    let px = vec2<i32>(vec2((ndc.x * 0.5 + 0.5) * res.x, (0.5 - ndc.y * 0.5) * res.y));
    let pix_ang = 2.0 * g.cam_right.w / res.y;
    let ndv = abs(dot(n, to_cam / dist));
    var tol_a = 0.3 + view_depth * (0.05 + 2.0 * pix_ang / max(ndv, 0.03)) + size * 0.3;
    if (layer > 1.5) {
        tol_a = 0.0;
    }
    var vis = 0.0;
    let dims = vec2<i32>(textureDimensions(info_tex));
    for (var tap = 0; tap < 5; tap++) {
        var o = vec2<i32>(0, 0);
        if (tap == 1) { o = vec2(1, 0); }
        if (tap == 2) { o = vec2(-1, 0); }
        if (tap == 3) { o = vec2(0, 1); }
        if (tap == 4) { o = vec2(0, -1); }
        let q = clamp(px + o, vec2(0), dims - 1);
        let sd = textureLoad(info_tex, q, 0).r;
        if (layer > 1.5) {
            vis += select(0.0, 1.0, sd > 9000.0);
        } else {
            vis += select(0.0, 1.0, sd > view_depth - tol_a);
        }
    }
    alpha *= vis / 5.0;
    if (alpha < 0.004) {
        return offscreen();
    }

    // colour: the artist palette sampled at the anchor, with broken colour
    var c: vec3<f32>;
    let tone_j = (r2 - 0.5) * 0.06 * jitter_amt + 0.07 * min(gust_k, 1.5);
    let rv = hash_f(pcg(sbits + 7u));
    let ra = hash_f(pcg(sbits + 13u));
    if (layer > 1.5 && mat == MAT_CLOUD) {
        let d = normalize(s.a.xyz);
        var cc = cloud_colour(d, s.c.y) * (0.94 + 0.12 * rv) + tone_j;
        c = mix(sky_color(d), cc, smoothstep(0.01, 0.12, d.y) * 0.85 + 0.15);
    } else if (layer > 1.5) {
        let d = normalize(s.a.xyz);
        c = sky_with_clouds(d);
        // concentric light/dark rhythm in the swirls
        let ring = sin(dot(d, vec3(13.0, 29.0, 7.0)) + seed * 2.0);
        c *= 0.97 + 0.07 * ring + tone_j;
        if (ra < 0.12) {
            c = mix(c, select(vec3(0.99, 0.95, 0.80), vec3(0.42, 0.56, 0.95), d.y > 0.4), 0.35);
        } else if (ra < 0.18) {
            c = mix(c, vec3(0.70, 0.64, 0.92), 0.3);
        }
    } else if (mat == MAT_WATER) {
        let depth = s.d.w;
        let deep = clamp(depth / 3.2, 0.0, 1.0);
        let pal = palette_for(MAT_WATER, p, n, 0.0);
        var body = mix(pal.m, pal.s, deep);
        body = mix(vec3(0.38, 0.62, 0.56), body, smoothstep(0.0, 0.25, deep));
        let vd = -to_cam / dist;
        var r = reflect(vd, vec3(0.0, 1.0, 0.0));
        r.y = abs(r.y);
        let fres = 0.25 + 0.65 * pow(1.0 - abs(vd.y), 4.0);
        c = mix(body, sky_color(r), fres * 0.8);
        // pick up the underpainting under the anchor (reflections, shoreline light)
        let under = textureLoad(under_tex, clamp(px, vec2(0), dims - 1), 0).rgb;
        c = mix(c, under, 0.7);
        c *= 0.9 + 0.2 * rv + tone_j;
        if (ra < 0.18) {
            c = mix(c, accent(MAT_WATER, 0.5, rv), 0.5);
        }
    } else if (mat == MAT_FLOWER) {
        // a dab of pure colour, lit like the grass around it
        let fam = floor(s.d.w);
        let v = fract(s.d.w);
        let kl = light_k(MAT_GRASS, p, n);
        c = flower_color(fam) * (0.62 + 0.5 * kl) * (0.9 + 0.2 * v) + tone_j;
        if (ra < 0.12) {
            c = mix(c, vec3(1.0, 0.95, 0.8), 0.45);
        }
    } else {
        let kj = (rv - 0.5) * 0.28 + tone_j + select(0.0, -0.24, dark);
        c = shade(mat, p, n, s.d.w, kj);
        let kl = light_k(mat, p, n);
        let accent_p = select(0.15, 0.11, mat < 2.5);
        if (ra < accent_p) {
            c = mix(c, accent(mat, kl, rv), 0.4);
        }
        if (mat == MAT_BUSH && s.d.w > 0.5 && ra > 0.74 && !dark) {
            // blossom on some bushes
            let bc = select(select(vec3(0.99, 0.96, 0.90), vec3(0.99, 0.86, 0.36), s.d.w > 2.5), vec3(0.98, 0.62, 0.72), s.d.w < 1.5);
            c = mix(c, bc * (0.7 + 0.4 * kl), 0.8);
        }
        if (mat == MAT_FOLIAGE || mat == MAT_ARCH || mat == MAT_CASTLE || mat == MAT_MONOLITH || mat == MAT_ROOF || mat == MAT_ROCK || mat == MAT_BUSH) {
            let rim = pow(1.0 - clamp(dot(n, to_cam / dist), 0.0, 1.0), 3.0);
            c += vec3(0.45, 0.28, 0.12) * rim * max(dot(n, g.sun.xyz) + 0.3, 0.0) * 0.5;
        }
    }
    if (layer < 1.5) {
        c = haze(c, dist, -to_cam / dist);
    }

    // build the card in pixel space, depth from the anchor
    let perp = vec2(-sdir.y, sdir.x);
    let off_px = sdir * (corner.x - 0.5) * len_px + perp * corner.y * wid_px * 0.5;
    var o: SOut;
    o.pos = clip + vec4(off_px * 2.0 / res * clip.w, 0.0, 0.0);
    o.color = c;
    o.uv = vec2(corner.x, corner.y * 0.5 + 0.5);
    o.mask = i32(s.d.z);
    o.alpha = alpha;
    o.depth = view_depth;
    o.mat_obj = vec2(select(mat, 1.0, is_terrain), obj);
    o.tol = 0.15 + size * 0.6;
    return o;
}

@fragment
fn fs_stroke(i: SOut) -> @location(0) vec4<f32> {
    let m = textureSample(atlas, atlas_samp, i.uv, i.mask);
    var a = m.r * i.alpha;
    // occlusion by a *different* nearer object (a trunk in front of grass marks)
    let info = textureLoad(info_tex, vec2<i32>(i.pos.xy), 0);
    let smat = select(info.g, 1.0, info.g < 2.5 && info.g > 0.5);
    let same = smat == i.mat_obj.x && info.b == i.mat_obj.y;
    if (i.mat_obj.x == MAT_SKY || i.mat_obj.x == MAT_CLOUD) {
        a *= select(0.0, 1.0, info.r > 9000.0);
    } else if (!same) {
        a *= smoothstep(i.depth - i.tol - 0.4, i.depth - i.tol, info.r);
    }
    if (a < 0.02) {
        discard;
    }
    // impasto: bristle ridges catch a little light
    let c = i.color * (0.88 + 0.24 * m.g);
    return vec4(c, a);
}

@vertex
fn vs_stroke(@builtin(vertex_index) vi: u32, s: SIn) -> SOut {
    return stroke_body(vi, s);
}

// ---------------------------------------------------------------- near detail
// Small marks generated on the GPU on a world-snapped grid around the camera.
// The prebuilt meadow strokes are 0.4-1.6 m long, which right under the camera
// become huge, soft smears; these 0.12-0.24 m marks keep the near ground crisp.
// Each mark is hashed from its world cell, so it stays put as the camera moves.
const NEAR_N: u32 = 128u;
const NEAR_H: f32 = 0.12;

fn tangent_in_plane(n: vec3<f32>, angle: f32) -> vec3<f32> {
    let t = vec3(cos(angle), 0.0, sin(angle));
    let q = t - n * dot(t, n);
    if (dot(q, q) < 1e-6) {
        return vec3(1.0, 0.0, 0.0);
    }
    return normalize(q);
}

@vertex
fn vs_near(@builtin(vertex_index) vi: u32, @builtin(instance_index) ii: u32) -> SOut {
    let rad = g.anim.w;
    let cell = ii / 2u;
    let sub = ii & 1u;
    let base = vec2<i32>(floor(g.cam_pos.xz / NEAR_H)) - vec2(i32(NEAR_N / 2u));
    let ci = base + vec2(i32(cell % NEAR_N), i32(cell / NEAR_N));
    let h0 = hash3i(ci.x, ci.y, 7919 + i32(sub));
    let r0 = hash_f(h0);
    let r1 = hash_f(pcg(h0 + 1u));
    let r2 = hash_f(pcg(h0 + 2u));
    let r3 = hash_f(pcg(h0 + 3u));
    let r4 = hash_f(pcg(h0 + 4u));
    let r5 = hash_f(pcg(h0 + 5u));
    let xz = (vec2<f32>(ci) + vec2(r0, r1)) * NEAR_H;
    let dc = distance(xz, g.cam_pos.xz);
    // skip cells outside the radius or well behind the camera
    if (dc > rad || dot(xz - g.cam_pos.xz, g.cam_fwd.xz) < -0.6) {
        return offscreen();
    }
    let tx = terrain_sample(xz);
    let hgt = tx.r;
    if (hgt < WATER_Y + 0.03) {
        return offscreen();
    }
    let nrm = terrain_normal(xz);
    let on_path = tx.g + 0.22 * (r2 - 0.5) > 0.5;
    let seed = fract(r5 * 0.999 + 0.0005);
    var p = vec3(xz.x, hgt + 0.02, xz.y);
    var len = mix(0.13, 0.24, r3);
    var dir: vec3<f32>;
    var ratio: f32;
    var mat = MAT_GRASS;
    var mask: f32;
    let fl = flower_field(xz);
    let rk = rockiness(vec3(xz.x, hgt, xz.y), nrm);
    if (rk > 0.5 && !on_path) {
        // bare rock: marks along the strata
        let along = normalize(cross(vec3(0.0, 1.0, 0.0), nrm) + vec3(1e-4, 0.0, 0.0));
        let downhill = normalize(vec3(0.0, -1.0, 0.0) + nrm * nrm.y + vec3(0.0, 1e-4, 0.0));
        let a = (r2 - 0.5) * 0.44;
        dir = normalize(along * cos(a) + downhill * sin(a));
        ratio = mix(0.3, 0.42, r0);
        mat = MAT_ROCK;
        mask = select(select(0.0, 3.0, r5 < 0.75), MASK_DRY_F, r5 < 0.45);
        p = vec3(xz.x, hgt, xz.y) + nrm * 0.04;
    } else if (!on_path && tx.g < 0.12 && fl.x > 0.0 && nrm.y > 0.85 && r4 > 1.0 - fl.x * 0.38) {
        // a flower head among the near grass
        len = mix(0.09, 0.14, r3);
        dir = tangent_in_plane(nrm, r2 * 6.28);
        ratio = mix(0.75, 0.95, r0);
        mat = MAT_FLOWER;
        mask = 4.0;
        p += vec3(0.0, 0.18, 0.0);
    } else if (!on_path && tx.g < 0.3 && r4 < 0.4) {
        // short upright blade with a slight lean
        len = mix(0.12, 0.2, r3);
        let lean = tangent_in_plane(nrm, r2 * 6.28);
        dir = normalize(vec3(0.0, 1.0, 0.0) + lean * mix(0.15, 0.5, r1));
        ratio = mix(0.2, 0.28, r0);
        mask = select(MASK_DRY_F, MASK_TAPER_F, r5 < 0.6);
        p += vec3(0.0, len * 0.35, 0.0);
    } else {
        var angle: f32;
        if (tx.g > 0.25) {
            angle = tx.a + (r4 - 0.5) * 0.36;
        } else {
            let contour = atan2(nrm.x, -nrm.z);
            let wander = noise3(vec3(xz.x * 0.035, 1.0, xz.y * 0.035)) * PI;
            let slope = smoothstep(0.02, 0.25, 1.0 - nrm.y);
            angle = mix(wander, contour, slope) + (r4 - 0.5) * 0.7;
        }
        dir = tangent_in_plane(nrm, angle);
        if (on_path) {
            mat = MAT_PATH;
            ratio = mix(0.36, 0.46, r0);
            mask = select(MASK_DRY_F, 0.0, r5 < 0.55);
        } else {
            ratio = mix(0.28, 0.38, r0);
            mask = select(select(3.0, MASK_TAPER_F, r5 < 0.75), MASK_DRY_F, r5 < 0.4);
        }
    }
    var s: SIn;
    s.a = vec4(p, len);
    s.b = vec4(dir, ratio);
    s.c = vec4(nrm, seed);
    s.d = vec4(mat, 1.0, mask, select(tx.b, fl.y + 0.1 + 0.8 * r1, mat == MAT_FLOWER));
    var o = stroke_body(vi, s);
    o.alpha *= 1.0 - smoothstep(rad * 0.6, rad, dc);
    return o;
}

const MASK_DRY_F: f32 = 1.0;
const MASK_TAPER_F: f32 = 2.0;

// ---------------------------------------------------------------- clouds
// Strokes for the two cloud layers, made on the GPU on a grid in cloud space
// (which travels with the wind), so each mark rides along with its cloud.
const CLOUD_N: u32 = 96u;

@vertex
fn vs_cloud(@builtin(vertex_index) vi: u32, @builtin(instance_index) ii: u32) -> SOut {
    if (g.clouds.y < -0.5) {
        return offscreen();
    }
    let layer = ii / (CLOUD_N * CLOUD_N);
    let cell = ii % (CLOUD_N * CLOUD_N);
    let cs = select(22.0, 34.0, layer == 1u);
    let hgt = select(CLOUD_H0, CLOUD_H1, layer == 1u);
    let off = cloud_offset(layer);
    let cc = g.cam_pos.xz - off;
    let base = vec2<i32>(floor(cc / cs)) - vec2(i32(CLOUD_N / 2u));
    let ci = base + vec2(i32(cell % CLOUD_N), i32(cell / CLOUD_N));
    let h0 = hash3i(ci.x, ci.y, 4049 + i32(layer) * 977);
    let r0 = hash_f(h0);
    let r1 = hash_f(pcg(h0 + 1u));
    let r2 = hash_f(pcg(h0 + 2u));
    let r3 = hash_f(pcg(h0 + 3u));
    let r4 = hash_f(pcg(h0 + 4u));
    let r5 = hash_f(pcg(h0 + 5u));
    let q = (vec2<f32>(ci) + vec2(r0, r1)) * cs;
    let dens = cloud_density(q, layer);
    // overhead (estimated from the cell's height above the eye) keep nearly
    // every cell, so the marks overlap into a soft body
    let rel0 = vec3(q.x + off.x, hgt, q.y + off.y) - g.cam_pos.xyz;
    let oh = smoothstep(0.14, 0.6, rel0.y / length(rel0));
    if (dens < 0.04 || r2 > dens * mix(1.6, 3.5, oh)) {
        return offscreen();
    }
    let wp = vec3(q.x + off.x, hgt + (r3 - 0.5) * cs * 0.5, q.y + off.y);
    let rel = wp - g.cam_pos.xyz;
    let dist = length(rel);
    let d = rel / dist;
    if (d.y < 0.012) {
        return offscreen();
    }
    let lit = 1.0 - 0.55 * cloud_density(q + normalize(g.sun.xz) * cs * 2.0, layer);
    // marks run along the wind, loosely
    let wdir = normalize(select(vec2(0.8, 0.6), vec2(0.95, 0.31), layer == 1u));
    let a = (r4 - 0.5) * 0.6;
    let t2 = vec3(wdir.x * cos(a) - wdir.y * sin(a), 0.0, wdir.x * sin(a) + wdir.y * cos(a));
    let len = cs * mix(1.2, 1.8, r5) * select(1.0, 1.4, layer == 1u);
    var s: SIn;
    // overhead marks would be huge: cap their angular size, keep them soft
    // overhead: bigger, rounder, softer marks that overlap (no spiky shards)
    s.a = vec4(d, min(len / dist * (1.0 + 0.5 * oh), mix(0.11, 0.26, oh)));
    s.b = vec4(t2, mix(select(0.62, 0.36, layer == 1u), 0.72, oh) * mix(0.8, 1.2, r0));
    s.c = vec4(dens, lit, f32(layer), fract(r3 * 7.13 + r5));
    s.d = vec4(MAT_CLOUD, 2.0, select(0.0, 4.0, r4 < mix(0.6, 1.0, oh)), 0.0);
    var o = stroke_body(vi, s);
    o.alpha *= smoothstep(0.012, 0.06, d.y) * (1.0 - smoothstep(2200.0, 3200.0, dist)) * smoothstep(0.04, 0.3, dens) * (1.0 - 0.8 * oh);
    return o;
}

// Diagnostic: stroke coverage / overdraw heat
@fragment
fn fs_coverage(i: SOut) -> @location(0) vec4<f32> {
    let m = textureSample(atlas, atlas_samp, i.uv, i.mask);
    let a = m.r * i.alpha;
    if (a < 0.02) {
        discard;
    }
    return vec4(0.09, 0.05, 0.02, 1.0);
}
