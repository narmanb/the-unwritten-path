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

@vertex
fn vs_stroke(@builtin(vertex_index) vi: u32, s: SIn) -> SOut {
    let corner = vec2(f32(vi & 1u), f32(vi >> 1u) * 2.0 - 1.0);
    let time = g.cam_pos.w;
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
    let is_grass = mat == MAT_GRASS;

    // slow pigment cadence: every stroke re-touches itself every ~0.7 s,
    // staggered so only a few change on any 10 Hz tick
    let period = 7.0;
    let k = floor((tick + seed * period) / period);
    let r1 = hash_f(pcg(sbits ^ pcg(u32(k) + 17u)));
    let r2 = hash_f(pcg(sbits ^ pcg(u32(k) + 91u)));
    let jitter_amt = select(0.0, 1.0, motion > 0.5);

    if (layer > 1.5) {
        // sky: a direction; strokes ride the currents in world space
        let ph = fract(seed * 13.7 + time * 0.03 * motion);
        life = sin(ph * PI);
        let spin = time * 0.006 * motion;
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
        let gust = 0.5 + 0.5 * sin(time * 0.7 - phase * 1.3);
        let wd = normalize(vec3(0.8, 0.0, 0.6));
        p += wd * wind * sway * (0.18 + 0.3 * gust) * (sin(time * 1.4 - phase) * 0.6 + 0.4);
        p.y += wind * sway * 0.06 * sin(time * 2.3 + seed * 6.0);
        flutter = wind * select(0.0, 0.16, mat == MAT_FOLIAGE) * sway * sin(time * 3.3 + seed * 40.0) * (0.4 + gust);
    } else if (is_grass) {
        // gusts rolling across the meadow: irregular world-space waves
        let wd2 = vec2(0.8, 0.6);
        let gw = noise3(vec3(p.x * 0.06 - wd2.x * time * 0.55, p.z * 0.06 - wd2.y * time * 0.55, time * 0.08));
        gust_k = smoothstep(-0.15, 0.75, gw) * motion;
        if (dir.y > 0.7) {
            // upright blades bend downwind
            dir = normalize(dir + vec3(wd2.x, 0.0, wd2.y) * (0.15 + 0.8 * gust_k) * motion);
            p += vec3(wd2.x, 0.0, wd2.y) * 0.05 * gust_k;
        } else {
            flutter = 0.07 * gust_k * sin(time * 2.0 + seed * 30.0);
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
    let is_terrain = mat < 2.5;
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
    let tone_j = (r2 - 0.5) * 0.06 * jitter_amt + 0.07 * gust_k;
    let rv = hash_f(pcg(sbits + 7u));
    let ra = hash_f(pcg(sbits + 13u));
    if (layer > 1.5) {
        let d = normalize(s.a.xyz);
        c = sky_color(d);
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
    } else {
        let kj = (rv - 0.5) * 0.28 + tone_j + select(0.0, -0.24, dark);
        c = shade(mat, p, n, s.d.w, kj);
        let kl = light_k(mat, p, n);
        let accent_p = select(0.15, 0.11, mat < 2.5);
        if (ra < accent_p) {
            c = mix(c, accent(mat, kl, rv), 0.4);
        }
        if (mat == MAT_FOLIAGE || mat == MAT_ARCH || mat == MAT_CASTLE || mat == MAT_MONOLITH || mat == MAT_ROOF) {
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
    if (i.mat_obj.x == MAT_SKY) {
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
