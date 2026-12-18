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

// kind: 0 prebuilt (home valley), 1 near detail, 2 world rings, 3 flora, 4 clouds
fn stroke_body(vi: u32, s: SIn, kind: u32) -> SOut {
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
    } else if ((mat == MAT_FOLIAGE || mat == MAT_BARK) && kind == 0u) {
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
    var fade_mul = select(2.2, 1.0, is_terrain || mat == MAT_WATER);
    if (mat == MAT_ROCK && obj < 0.0 && abs(n.y) < 0.75) {
        // the cliff face: its big marks stay on much further, or the face
        // thins to a pale smear between the near and far strokes
        fade_mul = 2.0;
    }
    if (layer < 1.5) {
        if (kind == 0u) {
            // prebuilt strokes: per-layer distance fades (the world rings
            // take over beyond them), and they give way to the world map at
            // the edge of the home valley
            if (lay < 0.5) {
                let e = g.s.y * fade_mul;
                alpha *= 1.0 - smoothstep(e * 0.72, e, dist);
            } else {
                let e = g.s.z * fade_mul;
                alpha *= 1.0 - smoothstep(e * 0.62, e, dist);
            }
            if (is_terrain || mat == MAT_WATER) {
                alpha *= home_w(p.xz);
            }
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
        // thin cloud is a veil of colour, only the dense parts go to full white
        let body = smoothstep(0.15, 0.7, s.c.x);
        c = mix(sky_color(d), cc, (smoothstep(0.01, 0.12, d.y) * 0.85 + 0.15) * (0.5 + 0.5 * body));
    } else if (layer > 1.5) {
        let d = normalize(s.a.xyz);
        c = sky_with_clouds(d);
        // concentric light/dark rhythm in the swirls
        let ring = sin(dot(d, vec3(13.0, 29.0, 7.0)) + seed * 2.0);
        // (kept quiet: the clouds now carry most of the sky's movement)
        c *= 0.985 + 0.03 * ring + tone_j * 0.5;
        if (ra < 0.07) {
            c = mix(c, select(vec3(0.99, 0.95, 0.80), vec3(0.42, 0.56, 0.95), d.y > 0.4), 0.16);
        } else if (ra < 0.11) {
            c = mix(c, vec3(0.70, 0.64, 0.92), 0.14);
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
    return stroke_body(vi, s, 0u);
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
    if ((home_w(xz) > 0.5 && hgt < WATER_Y + 0.03) || hgt < lake_level(xz) + 0.03) {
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
    let fl = flower_field(xz) * vec2(flower_room(vec3(xz.x, hgt, xz.y), nrm), 1.0);
    let rk = max(rockiness(vec3(xz.x, hgt, xz.y), nrm), alpine_rock(vec3(xz.x, hgt, xz.y), nrm) * (1.0 - home_w(xz)));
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
    var o = stroke_body(vi, s, 1u);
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
    // the layers keep their height above the viewer (see sky_with_clouds)
    let hgt = g.cam_pos.y + select(CLOUD_H0, CLOUD_H1, layer == 1u);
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
    // cheap rejects before any noise: below the horizon, or well behind the view
    let rel0 = vec3(q.x + off.x, hgt, q.y + off.y) - g.cam_pos.xyz;
    let dist0 = length(rel0);
    let el0 = rel0.y / dist0;
    if (el0 < 0.012 || dot(rel0, g.cam_fwd.xyz) < -0.4 * dist0 || dist0 > 3300.0) {
        return offscreen();
    }
    let dens = cloud_density(q, layer);
    let oh = smoothstep(0.14, 0.6, el0);
    if (dens < 0.08 || r2 > dens * mix(1.6, 2.6, oh)) {
        return offscreen();
    }
    let wp = vec3(q.x + off.x, hgt + (r3 - 0.5) * cs * 0.5, q.y + off.y);
    let rel = wp - g.cam_pos.xyz;
    let dist = length(rel);
    let d = rel / dist;
    // the cloud's shape: marks wrap around it along its contours (like a
    // painter modelling a cumulus), and its sun side is lit
    let e = cs * 1.5;
    let gx = cloud_density(q + vec2(e, 0.0), layer) - dens;
    let gz = cloud_density(q + vec2(0.0, e), layer) - dens;
    let grad = vec2(gx, gz) / e;
    let sun_xz = normalize(g.sun.xz);
    let lit = clamp(1.0 - 0.55 * (dens + dot(grad, sun_xz) * cs * 2.0), 0.0, 1.0);
    let wdir = normalize(select(vec2(0.8, 0.6), vec2(0.95, 0.31), layer == 1u));
    var along = wdir;
    let gl = length(grad);
    if (gl > 1e-5) {
        var ct = vec2(-grad.y, grad.x) / gl;
        if (dot(ct, wdir) < 0.0) {
            ct = -ct;
        }
        along = normalize(mix(wdir, ct, smoothstep(0.1, 0.6, gl * cs * 4.0) * 0.85));
    }
    let a = (r4 - 0.5) * 0.7;
    let t2 = vec3(along.x * cos(a) - along.y * sin(a), 0.0, along.x * sin(a) + along.y * cos(a));
    let len = cs * mix(1.3, 2.0, r5) * select(1.0, 1.4, layer == 1u);
    var s: SIn;
    // overhead marks would be huge: cap their angular size; they stay long
    // brush marks (not round dabs), so overhead clouds read as painted too
    s.a = vec4(d, min(len / dist, mix(0.2, 0.15, oh)));
    s.b = vec4(t2, mix(select(0.6, 0.36, layer == 1u), 0.52, oh) * mix(0.8, 1.2, r0));
    s.c = vec4(dens, lit, f32(layer), fract(r3 * 7.13 + r5));
    var mask = select(0.0, 4.0, r4 < 0.4);          // low on the horizon: some puffs
    if (oh > 0.5) {
        mask = select(0.0, 4.0, r4 < 0.25);          // overhead: soft loaded strokes
    }
    if (layer == 1u && r4 > 0.6) {
        mask = 5.0;                                  // high wisps: hooks
    }
    s.d = vec4(MAT_CLOUD, 2.0, mask, 0.0);
    var o = stroke_body(vi, s, 4u);
    o.alpha *= smoothstep(0.012, 0.06, d.y) * (1.0 - smoothstep(2200.0, 3200.0, dist)) * smoothstep(0.1, 0.45, dens) * mix(0.9, 0.7, oh) * mix(1.0, 0.75, smoothstep(0.08, 0.3, el0) * (1.0 - oh));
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

// ---------------------------------------------------------------- the wider world
// Ground strokes for the whole world, made on the GPU on nested grids around
// the camera. Each level doubles the cell size and covers twice the distance,
// so marks keep a steady size on screen out to the horizon; every mark is
// hashed from its world cell, so it stays put as the camera moves. Levels hand
// over to each other mark by mark (each has its own threshold) across a band.
// Drawn far level first; inside a level, outer rings first (back to front).
const RING_LEVELS: u32 = 8u;

// The i-th cell of a 2K x 2K grid, counted from the outermost square ring in.
fn ring_cell(i: u32, kk: u32) -> vec2<i32> {
    let K = i32(kk);
    let ii = i32(i);
    var k = i32(ceil(sqrt(f32(K * K) - f32(i) * 0.25))) - 1;
    if (ii >= 4 * K * K - 4 * k * k) {
        k -= 1;
    }
    if (ii < 4 * K * K - 4 * (k + 1) * (k + 1)) {
        k += 1;
    }
    let j = ii - (4 * K * K - 4 * (k + 1) * (k + 1));
    let side = j / (2 * k + 1);
    let t = j % (2 * k + 1);
    switch side {
        case 0: { return vec2(-k - 1 + t, -k - 1); }
        case 1: { return vec2(k, -k - 1 + t); }
        case 2: { return vec2(k - t, k); }
        default: { return vec2(-k - 1, k - t); }
    }
}

fn aspen_gold(xz: vec2<f32>) -> f32 {
    // whole groves turn together
    return select(0.2, 0.7, noise3(vec3(xz.x / 150.0, 8.0, xz.y / 150.0)) > 0.28);
}

@vertex
fn vs_far(@builtin(vertex_index) vi: u32, @builtin(instance_index) ii: u32) -> SOut {
    let level = ii >> 20u;
    let i = ii & 0xFFFFFu;
    let K = u32(g.ring.x) / 2u;
    let c = g.ring.y * f32(1u << level);
    let H = f32(K) * c;
    let base = vec2<i32>(floor(g.cam_pos.xz / c));
    let ci = base + ring_cell(i, K);
    let h0 = hash3i(ci.x, ci.y, 6151 + i32(level) * 7919);
    let r0 = hash_f(h0);
    let r1 = hash_f(pcg(h0 + 1u));
    let r2 = hash_f(pcg(h0 + 2u));
    let r3 = hash_f(pcg(h0 + 3u));
    let r4 = hash_f(pcg(h0 + 4u));
    let r5 = hash_f(pcg(h0 + 5u));
    let r6 = hash_f(pcg(h0 + 6u));
    let xz = (vec2<f32>(ci) + vec2(0.1 + 0.8 * r0, 0.1 + 0.8 * r1)) * c;
    if (max(abs(xz.x), abs(xz.y)) > EXT_HALF - 2.0) {
        return offscreen();
    }
    let rel = xz - g.cam_pos.xz;
    let e = max(abs(rel.x), abs(rel.y));
    let dist_h = length(rel);
    var wgt = 1.0;
    if (level > 0u) {
        wgt = smoothstep(0.4 * H, 0.48 * H, e);
    }
    if (level + 1u < RING_LEVELS) {
        wgt *= 1.0 - smoothstep(0.8 * H, 0.96 * H, e);
    }
    // the prebuilt strokes paint the near home valley
    let hw = home_w(xz);
    if (hw > 0.0) {
        let ef = g.s.y;
        wgt *= 1.0 - hw * (1.0 - smoothstep(0.72 * ef, ef, dist_h));
    }
    // near the camera the near-detail marks take over
    if (g.anim.w > 0.0) {
        wgt *= smoothstep(0.55 * g.anim.w, 0.95 * g.anim.w, dist_h);
    }
    let u = 0.08 + 0.84 * r6;
    let keep = smoothstep(u - 0.08, u + 0.08, wgt);
    if (keep < 0.01) {
        return offscreen();
    }
    // cull outside the view before the heavier work
    let hgt = terrain_h(xz);
    var p = vec3(xz.x, hgt, xz.y);
    let clip0 = g.view_proj * vec4(p, 1.0);
    if (clip0.w < 0.05) {
        return offscreen();
    }
    let marg = 1.0 + 3.0 * c / (g.cam_right.w * clip0.w) + 0.05;
    if (abs(clip0.x / clip0.w) > marg || abs(clip0.y / clip0.w) > marg + 0.25) {
        return offscreen();
    }

    var nrm = terrain_normal(xz);
    // the home cliff: a ring cell straddles its face, so its mark would sit
    // at a mid-face height and smear down it; the cliff's own strokes stay on
    // twice as far (see stroke_body), and the rings wait for them
    if (hw > 0.0 && nrm.y < 0.8) {
        let ef2 = g.s.y * 2.0;
        let w2 = 1.0 - hw * (1.0 - smoothstep(0.72 * ef2, ef2, dist_h));
        if (smoothstep(u - 0.08, u + 0.08, wgt * w2) < 0.01) {
            return offscreen();
        }
    }
    let tx = terrain_sample(xz);
    let b = biome(xz);
    let lv = lake_level(xz);
    let seed = fract(r5 * 0.999 + 0.0005);
    var len = c * mix(1.7, 2.6, r3);
    var dir: vec3<f32>;
    var ratio: f32;
    var mask: f32;
    var mat = MAT_GRASS;
    var extra = tx.b;
    var dark = 0.0;
    if (lv > hgt + 0.05 || (hw > 0.5 && hgt < WATER_Y - 0.05)) {
        // lake: level marks along the drift of the water
        let level_y = select(lv, WATER_Y, hw > 0.5 && hgt < WATER_Y - 0.05);
        mat = MAT_WATER;
        p = vec3(xz.x, level_y, xz.y);
        nrm = vec3(0.0, 1.0, 0.0);
        let a = 0.3 + (r4 - 0.5) * 0.3;
        dir = vec3(cos(a), 0.0, sin(a));
        ratio = mix(0.2, 0.3, r0);
        mask = select(MASK_DRY_F, 0.0, r2 < 0.6);
        extra = level_y - hgt;
    } else {
        let pw = vec3(xz.x, hgt, xz.y);
        let rk = max(rockiness(pw, nrm), alpine_rock(pw, nrm) * (1.0 - hw)) * (1.0 - smoothstep(0.3, 0.6, tx.g));
        let canopy = b.r + b.g;
        // steep faces have more surface per cell: somewhat bigger marks (the
        // underpainting fills the rest; huge marks smear mountains into fog)
        let steep = min(sqrt(1.0 / max(nrm.y, 0.35)), 1.35);
        let fl = flower_field(xz) * vec2(flower_room(pw, nrm), 1.0);
        if (rk > 0.5 + 0.2 * (r2 - 0.5)) {
            let along = normalize(cross(vec3(0.0, 1.0, 0.0), nrm) + vec3(1e-4, 0.0, 0.0));
            let downhill = normalize(vec3(0.0, -1.0, 0.0) + nrm * nrm.y + vec3(0.0, 1e-4, 0.0));
            let a = (r2 - 0.5) * 0.5;
            dir = normalize(along * cos(a) + downhill * sin(a));
            ratio = mix(0.3, 0.4, r0) * steep;
            len *= steep * 0.8;
            mat = MAT_ROCK;
            mask = select(select(0.0, 3.0, r5 < 0.75), MASK_DRY_F, r5 < 0.45);
            p = pw + nrm * 0.05;
        } else if (canopy > 0.25 && level >= 3u && dist_h > 330.0 && r5 < canopy * 1.2) {
            // distant forest: dabs at the treetops (nearer, single trees are drawn)
            mat = MAT_FOLIAGE;
            let is_aspen = b.g > b.r;
            extra = select(10.0, 11.0 + aspen_gold(xz), is_aspen);
            p = pw + vec3(0.0, select(9.0, 7.0, is_aspen) * (0.55 + 0.6 * r2), 0.0);
            let lean = tangent_in_plane(vec3(0.0, 1.0, 0.0), r4 * 6.28);
            dir = normalize(vec3(0.0, 1.0, 0.0) + lean * 0.35);
            nrm = normalize(vec3(-rel.x, 0.0, -rel.y) / max(dist_h, 1.0) + vec3(0.0, 0.8, 0.0) + lean * 0.4);
            ratio = mix(0.45, 0.6, r0);
            mask = select(3.0, 4.0, r3 < 0.5);
            dark = select(0.0, 1.0, r1 < 0.3);
            len = c * mix(1.4, 2.1, r3);
        } else if (level == 0u && fl.x > 0.0 && nrm.y > 0.85 && r4 > 1.0 - fl.x * 0.3) {
            // wildflowers in the alpine meadows
            len = c * mix(0.5, 0.8, r3);
            dir = tangent_in_plane(nrm, r2 * 6.28);
            ratio = mix(0.75, 0.95, r0);
            mat = MAT_FLOWER;
            mask = 4.0;
            p = pw + vec3(0.0, 0.2, 0.0);
            extra = fl.y + 0.1 + 0.8 * r1;
        } else if (level <= 1u && r4 < 0.3 && snow_w(pw, nrm) < 0.3) {
            // a standing tuft
            let lean = tangent_in_plane(nrm, r2 * 6.28);
            dir = normalize(vec3(0.0, 1.0, 0.0) + lean * mix(0.15, 0.5, r1));
            ratio = mix(0.2, 0.28, r0);
            mask = select(MASK_DRY_F, MASK_TAPER_F, r5 < 0.6);
            len *= 0.7;
            p = pw + vec3(0.0, len * 0.35, 0.0);
        } else {
            let contour = atan2(nrm.x, -nrm.z);
            let wander = noise3(vec3(xz.x * 0.035, 1.0, xz.y * 0.035)) * PI;
            let slope = smoothstep(0.02, 0.25, 1.0 - nrm.y);
            var angle = mix(wander, contour, slope) + (r4 - 0.5) * 0.7;
            if (tx.g > 0.25) {
                angle = tx.a + (r4 - 0.5) * 0.36;
            }
            dir = tangent_in_plane(nrm, angle);
            ratio = mix(0.28, 0.4, r0) * steep;
            len *= steep;
            mask = select(select(3.0, MASK_TAPER_F, r5 < 0.75), MASK_DRY_F, r5 < 0.4);
            p = pw + nrm * 0.03;
            if (tx.g > 0.5) {
                mat = MAT_PATH;
            }
        }
    }
    var s: SIn;
    s.a = vec4(p, len);
    s.b = vec4(dir, ratio);
    s.c = vec4(nrm, seed + dark);
    s.d = vec4(mat, select(1.0, 0.0, level >= 2u), mask, extra);
    var o = stroke_body(vi, s, 2u);
    o.alpha *= keep;
    return o;
}

// ---------------------------------------------------------------- flora
// Conifers, aspens and frailejones out in the world. The CPU places them (and
// collides with their trunks); each instance here is one plant, and its marks
// are generated from its seed. Marks per plant fall off smoothly with distance
// and grow to keep the plant covered, so there is no level-of-detail pop.
struct FIn {
    @location(0) a: vec4<f32>,  // base xyz, height
    @location(1) b: vec4<f32>,  // kind (0 conifer, 1 aspen, 2 frailejón), seed, unused, unused
};

@vertex
fn vs_flora(@builtin(vertex_index) vi: u32, f: FIn) -> SOut {
    // indexed: four corners per mark (see the flora index buffer)
    let k = vi / 4u;
    let corner = vi % 4u;
    let base = f.a.xyz;
    let H = f.a.w;
    let kind = f.b.x;
    let to_c = g.cam_pos.xyz - base;
    let dist = length(to_c);
    let sref = select(select(280.0, 260.0, kind > 0.5), 90.0, kind > 1.5) * g.ring.z;
    let d0 = select(30.0, 14.0, kind > 1.5);
    let st = max(sref * pow(d0 / max(dist, d0), 1.4), select(8.0, 5.0, kind > 1.5));
    let fk = f32(k);
    if (fk >= st) {
        return offscreen();
    }
    let grow = sqrt(sref / st);
    let hk = pcg(u32(f.b.y * 16777216.0) ^ pcg(k + 101u));
    let r0 = hash_f(hk);
    let r1 = hash_f(pcg(hk + 1u));
    let r2 = hash_f(pcg(hk + 2u));
    let r3 = hash_f(pcg(hk + 3u));
    let r4 = hash_f(pcg(hk + 4u));
    let r5 = hash_f(pcg(hk + 5u));
    let cam_ang = atan2(to_c.z, to_c.x);
    // sway with the wind, more toward the top
    let wd = normalize(vec3(0.8, 0.0, 0.6));
    let wind = min(g.sun.w, 3.0) * g.q.z;
    let ph = dot(base.xz, vec2(0.11, 0.07));
    let gust = 0.5 + 0.5 * sin(g.anim.x * 0.7 - ph * 1.3);
    let sway = wd * wind * H * 0.012 * (0.4 + 0.6 * gust) * (sin(g.anim.x * 1.4 - ph) * 0.6 + 0.4);

    var pl: vec3<f32>;
    var nrm: vec3<f32>;
    var dir: vec3<f32>;
    var len: f32;
    var ratio: f32;
    var mask: f32;
    var mat = MAT_FOLIAGE;
    var extra: f32;
    var dark = 0.0;
    if (kind < 0.5) {
        // spruce / fir: a narrow spire of drooping tiers
        let ntr = max(2.0, st * 0.07);
        if (fk < ntr) {
            let th = cam_ang + (r2 - 0.5) * 2.0;
            let tr = 0.2 * H / 14.0;
            pl = vec3(cos(th) * tr, r0 * 0.2 * H, sin(th) * tr);
            nrm = vec3(cos(th), 0.0, sin(th));
            dir = vec3(0.0, 1.0, 0.0);
            len = (0.6 + 0.5 * r3) * min(grow, 2.5);
            ratio = 0.32;
            mask = MASK_DRY_F;
            mat = MAT_BARK;
            extra = 10.0;
        } else if (fk < ntr + max(3.0, st * 0.14)) {
            // body: broad, dark dabs inside the spire so it reads solid
            // (the leafy marks go over them; far away these carry the shape)
            let t = 0.14 + 0.8 * r0;
            let taper = 1.0 - (t - 0.14) / 0.86;
            let th = cam_ang + (r2 - 0.5) * 2.2;
            let outw = vec3(cos(th), 0.0, sin(th));
            pl = vec3(0.0, t * H, 0.0) + outw * H * 0.2 * taper * 0.45;
            nrm = normalize(outw + vec3(0.0, 0.3, 0.0));
            dir = vec3(0.0, 1.0, 0.0);
            len = H * 0.2 * (0.25 + taper) * (0.85 + 0.3 * r4) * min(grow, 2.2);
            ratio = mix(0.6, 0.8, r5);
            mask = 4.0;
            extra = 10.0;
            dark = select(0.0, 1.0, r3 < 0.45);
            pl += sway * t * t;
        } else {
            let t = 0.14 + 0.86 * (1.0 - sqrt(r0));
            let taper = pow(1.0 - (t - 0.14) / 0.86, 0.95);
            let tiers = 1.0 + 0.16 * sin(t * H * 1.25 + f.b.y * 40.0);
            let R = H * 0.2 * taper * tiers * (0.75 + 0.3 * r1) + 0.12;
            let th = cam_ang + (r2 - 0.5) * 3.6;
            let outw = vec3(cos(th), 0.0, sin(th));
            let tang = vec3(-sin(th), 0.0, cos(th));
            pl = vec3(0.0, t * H, 0.0) + outw * R;
            nrm = normalize(outw + vec3(0.0, 0.55, 0.0));
            dir = normalize(outw * 0.8 + vec3(0.0, -0.55, 0.0) + tang * (r3 - 0.5) * 0.6);
            len = H * 0.085 * (1.15 - 0.5 * t) * (0.8 + 0.4 * r4) * grow;
            ratio = mix(0.32, 0.42, r5);
            mask = select(MASK_DRY_F, 3.0, r3 < 0.6);
            extra = 10.0;
            dark = select(0.0, 1.0, r5 < 0.22);
            pl += sway * t * t;
        }
    } else if (kind < 1.5) {
        // aspen: white trunk, a rounded crown of small quaking leaves
        let ntr = max(2.0, st * 0.16);
        if (fk < ntr) {
            let th = cam_ang + (r2 - 0.5) * 2.2;
            pl = vec3(cos(th) * 0.15, r0 * 0.76 * H, sin(th) * 0.15);
            nrm = vec3(cos(th), 0.0, sin(th));
            let knot = r5 < 0.22;
            dir = select(vec3(0.0, 1.0, 0.0), vec3(-sin(th), 0.0, cos(th)), knot);
            len = select(0.7 + 0.5 * r3, 0.25, knot) * min(grow, 2.5);
            ratio = select(0.3, 0.5, knot);
            mask = MASK_DRY_F;
            mat = MAT_BARK;
            extra = 11.0;
            dark = select(0.0, 1.0, knot);
            pl += sway * (pl.y / H) * (pl.y / H);
        } else if (fk < ntr + max(3.0, st * 0.12)) {
            // body of the crown: big soft dabs inside it, mostly in shade
            let th = cam_ang + (r2 - 0.5) * 2.4;
            let el = (r1 - 0.5) * 1.6;
            let v = vec3(cos(th) * cos(el), sin(el), sin(th) * cos(el));
            pl = vec3(0.0, 0.7 * H, 0.0) + v * vec3(0.19 * H, 0.3 * H, 0.19 * H) * 0.5;
            nrm = v;
            dir = tangent_in_plane(v, r3 * 6.28);
            len = H * 0.16 * (0.85 + 0.3 * r4) * min(grow, 2.2);
            ratio = mix(0.7, 0.9, r5);
            mask = 4.0;
            extra = 11.0 + aspen_gold(base.xz);
            dark = select(0.0, 1.0, r0 < 0.6);
            let yf = pl.y / H;
            pl += sway * yf * yf;
        } else {
            let th = cam_ang + (r2 - 0.5) * 3.4;
            let el = asin(2.0 * r1 - 1.0) * 0.95;
            let v = vec3(cos(th) * cos(el), sin(el), sin(th) * cos(el));
            let lump = 1.0 + 0.18 * noise3(v * 2.3 + vec3(f.b.y * 50.0));
            pl = vec3(0.0, 0.7 * H, 0.0) + v * vec3(0.19 * H, 0.3 * H, 0.19 * H) * lump * (0.8 + 0.25 * r0);
            nrm = v;
            let flut = wind * 0.5 * sin(g.anim.x * 7.0 + f.b.y * 60.0 + fk);
            let d0v = tangent_in_plane(v, r3 * 6.28);
            dir = normalize(d0v + cross(v, d0v) * flut);
            len = H * 0.072 * (0.8 + 0.4 * r4) * grow;
            ratio = mix(0.65, 0.85, r5);
            mask = select(4.0, 5.0, r3 < 0.35);
            extra = 11.0 + aspen_gold(base.xz);
            dark = select(0.0, 1.0, r5 < 0.2);
            let yf = pl.y / H;
            pl += sway * yf * yf;
        }
    } else {
        // frailejón: a shaggy column of old leaves under a silver rosette
        // far away there are few marks: one for the column, the rest mostly
        // for the silver rosette (what you see of a frailejón from afar)
        let ncol = select(2.0, 1.0, st < 12.0);
        let ntr = ncol + floor(st * select(0.38, 0.2, st < 12.0));
        let top = vec3(0.0, 0.84 * H, 0.0);
        if (fk < ncol) {
            // the column itself: one or two broad marks so it never reads as
            // a few loose sticks
            let side = vec3(-to_c.z, 0.0, to_c.x) / max(length(to_c.xz), 1e-3);
            pl = vec3(0.0, 0.42 * H, 0.0) + side * (fk - 0.5) * 0.12 * (ncol - 1.0);
            nrm = normalize(vec3(to_c.x, 0.0, to_c.z) + vec3(0.0, 1e-3, 0.0));
            dir = vec3(0.0, 1.0, 0.0);
            len = 0.86 * H;
            ratio = clamp(0.36 * min(grow, 1.6) / len, 0.12, 0.6);
            mask = MASK_DRY_F;
            mat = MAT_BARK;
            extra = 12.0;
        } else if (fk < ntr) {
            // the shaggy skirt of dead leaves hanging down it
            let th = cam_ang + (r2 - 0.5) * 2.6;
            let tr = 0.2 * (0.9 + 0.25 * r1);
            pl = vec3(cos(th) * tr, (0.06 + r0 * 0.78) * H, sin(th) * tr);
            nrm = vec3(cos(th), 0.0, sin(th));
            dir = normalize(vec3(0.0, -1.0, 0.0) + nrm * 0.35 + vec3(-sin(th), 0.0, cos(th)) * (r4 - 0.5) * 0.5);
            len = (0.26 + 0.16 * r3) * min(grow, 2.0);
            ratio = 0.5;
            mask = select(MASK_DRY_F, 3.0, r4 < 0.5);
            mat = MAT_BARK;
            extra = 12.0;
        } else if (r4 < 0.08) {
            // a yellow flower on a stalk above the rosette
            let th = r2 * 6.28;
            pl = top + vec3(cos(th) * 0.2, 0.35 + 0.25 * r1, sin(th) * 0.2);
            nrm = vec3(0.0, 1.0, 0.0);
            dir = tangent_in_plane(nrm, r3 * 6.28);
            len = 0.13 * min(grow, 2.0);
            ratio = 0.85;
            mask = 4.0;
            mat = MAT_FLOWER;
            extra = 1.1 + 0.8 * r5;
        } else {
            let th = r2 * 6.28;
            let el = mix(0.3, 1.15, r1);
            let v = vec3(cos(th) * cos(el), sin(el), sin(th) * cos(el));
            let ll = mix(0.34, 0.52, r3) * (0.7 + 0.3 * H / 2.0);
            pl = top + v * ll * 0.55;
            nrm = normalize(v + vec3(0.0, 0.6, 0.0));
            dir = v;
            len = ll * min(grow, 3.0);
            ratio = 0.42;
            mask = select(MASK_TAPER_F, 0.0, r4 < 0.5);
            extra = 12.0;
            dark = select(0.0, 1.0, r5 < 0.2);
        }
        pl += sway * 0.3 * (pl.y / max(H, 0.5));
    }
    var s: SIn;
    s.a = vec4(base + pl, len);
    s.b = vec4(dir, ratio);
    s.c = vec4(nrm, fract(r5 * 0.999 + 0.0005) + dark);
    s.d = vec4(mat, 1.0, mask, extra);
    var o = stroke_body(corner, s, 3u);
    // the last mark comes in gradually, and plants fade out at the edge of
    // the range drawn (forest canopy dabs carry on beyond it)
    let range = select(420.0, 160.0, kind > 1.5);
    o.alpha *= clamp(st - fk, 0.0, 1.0) * (1.0 - smoothstep(range * 0.86, range, dist));
    return o;
}
