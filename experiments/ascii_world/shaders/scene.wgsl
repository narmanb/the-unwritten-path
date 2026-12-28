// Ray tracing of the implicit world: heightfield terrain, SDF architecture
// and SDF tree crowns, at a few rays per character cell.

struct VOut {
    @builtin(position) pos: vec4<f32>,
    @location(0) ndc: vec2<f32>,
};

@vertex
fn vs_full(@builtin(vertex_index) vi: u32) -> VOut {
    var o: VOut;
    let x = f32((vi << 1u) & 2u) * 2.0 - 1.0;
    let y = f32(vi & 2u) * 2.0 - 1.0;
    o.pos = vec4(x, y, 0.0, 1.0);
    o.ndc = vec2(x, y);
    return o;
}

struct Hit {
    t: f32,
    mat: f32,
    id: f32,     // -1 terrain/sky/water, 0.. objects
    n: vec3<f32>,
};

const N_FIXED: u32 = 4u;

fn obj_bound(id: u32) -> vec4<f32> {
    switch id {
        case 0u: { return vec4(g.arch_c.xyz + vec3(0.0, 1.4, 0.0), 5.4 + 0.85 + 2.4); }
        case 1u: { return vec4(g.mono_c.xyz + vec3(2.5, 11.0, 0.0), 14.0); }
        case 2u: { return vec4(g.castle_c.xyz + vec3(0.0, 9.0, 0.0), 24.5); }
        case 3u: { return vec4(g.island.xyz + vec3(0.0, -3.5, 0.0), 10.5); }
        default: {
            let ti = id - N_FIXED;
            let nt = u32(g.island.w);
            if (ti >= nt) {
                let b = w.props[ti - nt];
                return vec4(b.xyz, abs(b.w) * 1.45 + 0.3);
            }
            // the island tree rides the island's bob (castle_c.w)
            let c = w.trees[id - N_FIXED].c;
            let bob = select(0.0, g.castle_c.w, f32(id - N_FIXED) == g.arch_c.w);
            return vec4(c.xyz + vec3(0.0, bob, 0.0), c.w + 0.1 + tree_wind_max());
        }
    }
}

fn obj_sdf(id: u32, p: vec3<f32>) -> vec2<f32> {
    switch id {
        case 0u: { return vec2(arch_sdf(p), MAT_ARCH); }
        case 1u: { return vec2(monolith_sdf(p), MAT_MONOLITH); }
        case 2u: { return castle_sdf(p); }
        case 3u: { return vec2(island_sdf(p), MAT_ISLAND); }
        default: {
            let ti = id - N_FIXED;
            let nt = u32(g.island.w);
            if (ti >= nt) {
                let b = w.props[ti - nt];
                if (b.w < 0.0) {
                    return vec2(boulder_sdf(b.xyz, -b.w, p), MAT_ROCK);
                }
                return vec2(bush_sdf(b, p), MAT_BUSH);
            }
            return tree_sdf(ti, p);
        }
    }
}

fn obj_normal(id: u32, p: vec3<f32>, e: f32) -> vec3<f32> {
    let k = vec2(1.0, -1.0);
    return normalize(
        k.xyy * obj_sdf(id, p + k.xyy * e).x +
        k.yyx * obj_sdf(id, p + k.yyx * e).x +
        k.yxy * obj_sdf(id, p + k.yxy * e).x +
        k.xxx * obj_sdf(id, p + k.xxx * e).x);
}

fn sphere_span(ro: vec3<f32>, rd: vec3<f32>, s: vec4<f32>) -> vec2<f32> {
    let oc = ro - s.xyz;
    let b = dot(oc, rd);
    let c = dot(oc, oc) - s.w * s.w;
    let h = b * b - c;
    if (h < 0.0) {
        return vec2(1e9, -1e9);
    }
    let sq = sqrt(h);
    return vec2(-b - sq, -b + sq);
}

// Safe step: within radius R of p the ground rises at most L per metre, so
// the gap d closes at most at (L*|rd.xz| - rd.y) per metre of ray. Stepping
// d / that rate (and no further than R) can't pass through a crest, while
// open country allows long strides. Each radius gives a safe step on its own,
// so the longest of them is taken.
fn bound_step(d: f32, l: f32, hz: f32, rdy: f32, cap: f32) -> f32 {
    return min(d / max(l * hz - rdy, 0.04), cap);
}

fn terrain_step(p: vec3<f32>, rd: vec3<f32>, hz: f32, d: f32, t: f32) -> f32 {
    // world bounds (4 m texels, radii 10 / 30 / 100 m) hold everywhere: they
    // include the home map's own slopes. The caps leave room for the
    // bilinear interpolation of the bound between texels.
    let wsa = textureSampleLevel(world_slope, lin_samp, world_suv(p.xz), 0.0);
    let ws = wsa.rgb + 0.02;
    var s = max(max(bound_step(d, ws.x, hz, rd.y, 4.0), bound_step(d, ws.y, hz, rd.y, 24.0)), bound_step(d, ws.z, hz, rd.y, 94.0));
    // above the highest ground within 200 m (185 m allowing for the texel
    // blend), the ray can stride to the edge of that disc
    let above = p.y - wsa.a;
    if (above > 0.0) {
        var sk = 185.0 / max(hz, 1e-3);
        if (rd.y < 0.0) {
            sk = min(sk, above / -rd.y);
        }
        s = max(s, sk);
    }
    let cheb = max(abs(p.x), abs(p.z));
    if (cheb < 100.0) {
        // the home map's finer bounds (3 / 12 / 48 m), only for strides that
        // stay inside the home square
        let sl = textureSampleLevel(slope_tex, lin_samp, terrain_uv(p.xz), 0.0).rgb + 0.02;
        let sh = max(max(bound_step(d, sl.x, hz, rd.y, 12.0), bound_step(d, sl.y, hz, rd.y, 3.0)), bound_step(d, sl.z, hz, rd.y, 48.0));
        s = max(s, min(sh, (100.0 - cheb) / max(hz, 1e-3)));
    }
    let lo = (0.01 + 0.022 * t) / (1.0 + 0.5 * min(ws.x, 20.0));
    return max(s, lo);
}

fn march_terrain(ro: vec3<f32>, rd: vec3<f32>, tmax: f32, steps: i32) -> f32 {
    // clip to the terrain slab
    var t0 = 0.05;
    var t1 = tmax;
    let inv = 1.0 / rd;
    let ta = (vec3(-EXT_HALF, -12.0, -EXT_HALF) - ro) * inv;
    let tb = (vec3(EXT_HALF, 1100.0, EXT_HALF) - ro) * inv;
    let tmn = min(ta, tb);
    let tmx = max(ta, tb);
    t0 = max(t0, max(tmn.x, max(tmn.y, tmn.z)));
    t1 = min(t1, min(tmx.x, min(tmx.y, tmx.z)));
    if (t1 <= t0) {
        return -1.0;
    }
    let hz = length(rd.xz);
    var t = t0;
    var last_t = t;
    for (var i = 0; i < steps; i++) {
        let p = ro + rd * t;
        let d = p.y - terrain_h(p.xz);
        if (d < 0.0) {
            var a = last_t;
            var b = t;
            for (var k = 0; k < 6; k++) {
                let m = 0.5 * (a + b);
                let pm = ro + rd * m;
                if (pm.y - terrain_h(pm.xz) < 0.0) {
                    b = m;
                } else {
                    a = m;
                }
            }
            return 0.5 * (a + b);
        }
        last_t = t;
        // late in the budget, strides grow so far ground is still reached
        // (a thin far ridge may be skipped; its strokes still paint it)
        let late = smoothstep(0.35, 1.0, f32(i) / f32(steps));
        t += max(terrain_step(p, rd, hz, d, t), 0.1 * t * late);
        if (t > t1) {
            return -1.0;
        }
    }
    // out of steps while still inside the terrain slab and close to the
    // surface: treat it as a hit rather than letting the sky show through
    // (or still below the highest ground around: mountains, not sky)
    let pe = ro + rd * t;
    let mh = textureSampleLevel(world_slope, lin_samp, world_suv(pe.xz), 0.0).a;
    if (pe.y - terrain_h(pe.xz) < 0.06 * t + 1.0 || (pe.y < mh && t < t1)) {
        return min(t, t1);
    }
    return -1.0;
}

fn trace(ro: vec3<f32>, rd: vec3<f32>, tsteps: i32, osteps: i32, tmax: f32) -> Hit {
    var h: Hit;
    h.t = tmax;
    h.mat = MAT_SKY;
    h.id = -1.0;
    h.n = vec3(0.0, 1.0, 0.0);
    let tt = march_terrain(ro, rd, tmax, tsteps);
    if (tt > 0.0) {
        h.t = tt;
        h.mat = MAT_GRASS;
    } else if (rd.y < -0.001) {
        // the distant painted plain beyond the world edge gives a true horizon
        let tp = (-3.0 - ro.y) / rd.y;
        if (tp < tmax * 4.0) {
            h.t = tp;
            h.mat = MAT_PLAIN;
        }
    }
    let n_obj = N_FIXED + u32(g.island.w) + u32(w.misc.w);
    var best_id = -1;
    for (var id = 0u; id < n_obj; id++) {
        let span = sphere_span(ro, rd, obj_bound(id));
        if (span.y < 0.0 || span.x > h.t) {
            continue;
        }
        var t = max(span.x, 0.05);
        let tend = min(span.y, h.t);
        for (var s = 0; s < osteps; s++) {
            let p = ro + rd * t;
            let d = obj_sdf(id, p).x;
            if (d < 0.003 + 0.0015 * t) {
                if (t < h.t) {
                    h.t = t;
                    best_id = i32(id);
                }
                break;
            }
            t += d;
            if (t > tend) {
                break;
            }
        }
    }
    if (best_id >= 0) {
        let id = u32(best_id);
        let p = ro + rd * h.t;
        h.mat = obj_sdf(id, p).y;
        h.id = f32(best_id);
        h.n = obj_normal(id, p, 0.01 + 0.001 * h.t);
    } else if (h.mat == MAT_GRASS) {
        let p = ro + rd * h.t;
        h.n = terrain_normal(p.xz);
        let tx = terrain_sample(p.xz);
        if (tx.g > 0.5) {
            h.mat = MAT_PATH;
        }
    }
    return h;
}

// Colour of what a ray hit (light, biome, haze). Colour only: no brush texture.
fn shade_hit(h: Hit, ro: vec3<f32>, rd: vec3<f32>) -> vec3<f32> {
    if (h.mat == MAT_SKY) {
        return sky_with_clouds(rd);
    }
    let p = ro + rd * h.t;
    var c: vec3<f32>;
    if (h.mat == MAT_GRASS || h.mat == MAT_PATH) {
        let tx = terrain_sample(p.xz);
        let n = h.n;
        let m = vec2(noise3(vec3(p.x * 0.11, 3.0, p.z * 0.11)) * 0.6, noise3(vec3(p.x * 0.18, 5.0, p.z * 0.18)));
        let grass = shade(MAT_GRASS, p, n, tx.b + 0.25 * m.y, m.x * 0.16);
        let edge = tx.g + 0.18 * m.x;
        let path = shade(MAT_PATH, p, n, 0.0, m.x * 0.14);
        c = mix(grass, path, smoothstep(0.38, 0.62, edge));
        // bare rock on the cliff and other steep ground, in strata
        let rk = max(rockiness(p, n), alpine_rock(p, n) * (1.0 - home_w(p.xz))) * (1.0 - smoothstep(0.3, 0.6, tx.g));
        if (rk > 0.0) {
            let strata = noise3(vec3(p.x * 0.3, p.y * 2.2, p.z * 0.3));
            // vertical cracks and water streaks
            let crack = smoothstep(0.35, 0.7, noise3(vec3(p.x * 0.8, p.y * 0.1, p.z * 0.8)));
            let rc = shade(MAT_ROCK, p, n, 0.0, strata * 0.2 + m.x * 0.03 - crack * 0.34);
            c = mix(c, rc, rk);
        }
        // flower meadows read as patches of colour where the marks have faded
        let fl = flower_field(p.xz) * vec2(flower_room(p, n), 1.0);
        let fl_far = smoothstep(8.0, 30.0, h.t);
        c = mix(c, flower_color(fl.y), fl.x * (0.12 + 0.2 * fl_far) * (1.0 - smoothstep(0.1, 0.3, tx.g)) * smoothstep(-0.2, 0.3, m.x + 0.2) * (1.0 - rk));
    } else if (h.mat == MAT_PLAIN) {
        let f = noise3(vec3(p.x * 0.01, 2.0, p.z * 0.03));
        c = shade(MAT_PLAIN, p, vec3(0.0, 1.0, 0.0), 0.0, f * 0.1);
    } else {
        var v = noise3(p * 0.9) * 0.08;
        if (h.mat == MAT_BARK) {
            v = noise3(vec3(p.x * 7.0, p.y * 0.9, p.z * 7.0)) * 0.22;
        }
        c = shade(h.mat, p, h.n, 0.0, v);
        // warm rim where forms turn away from the viewer
        let rim = pow(1.0 - clamp(dot(h.n, -rd), 0.0, 1.0), 3.0);
        c += vec3(0.45, 0.28, 0.12) * rim * max(dot(h.n, g.sun.xyz) + 0.3, 0.0) * 0.6;
    }
    return haze(c, h.t, rd);
}


// ------------------------------------------------------------------ facts pass
// 2 x 2 rays per character cell. This is not a picture: each texel holds what
// its ray met (distance, material, object id, packed surface normal).

fn pack_n(n: vec3<f32>) -> f32 {
    let q = n.xz / (abs(n.x) + abs(n.y) + abs(n.z));
    let o = select(q, (1.0 - abs(q.yx)) * select(vec2(-1.0), vec2(1.0), q >= vec2(0.0)), n.y < 0.0);
    let e = floor((o * 0.5 + 0.5) * 1023.0 + 0.5);
    return e.x * 1024.0 + e.y;
}

fn unpack_n(v: f32) -> vec3<f32> {
    let a = floor(v / 1024.0);
    let o = vec2(a, v - a * 1024.0) / 1023.0 * 2.0 - 1.0;
    let y = 1.0 - abs(o.x) - abs(o.y);
    let k = max(-y, 0.0);
    let q = o + select(vec2(k), vec2(-k), o >= vec2(0.0));
    return normalize(vec3(q.x, y, q.y));
}

// direction of the ray through a point of the character grid (in cells)
fn cell_ray(c: vec2<f32>) -> vec3<f32> {
    let nd = vec2(c.x * 2.0 * g.res.z - 1.0, 1.0 - c.y * 2.0 * g.res.w);
    let th = g.cam_right.w;
    return normalize(g.cam_fwd.xyz + nd.x * th * g.cam_up.w * g.cam_right.xyz + nd.y * th * g.cam_up.xyz);
}

@fragment
fn fs_facts(@builtin(position) pos: vec4<f32>) -> @location(0) vec4<f32> {
    let ro = g.cam_pos.xyz;
    let rd = cell_ray(pos.xy * 0.5);
    var h = trace(ro, rd, i32(g.q.x), i32(g.q.x * 0.6), g.q.y);
    if (rd.y < 0.0) {
        let tw = (WATER_Y - ro.y) / rd.y;
        let pw = ro + rd * tw;
        if (tw > 0.0 && tw < h.t && abs(pw.x) < WORLD_HALF && abs(pw.z) < WORLD_HALF && terrain_h(pw.xz) < WATER_Y) {
            h.t = tw;
            h.mat = MAT_WATER;
        } else if (h.mat != MAT_SKY && h.id < 0.0) {
            let lv = lake_level((ro + rd * h.t).xz);
            let tl = (lv - ro.y) / rd.y;
            if (lv > -1.0e3 && tl > 0.0 && tl < h.t && terrain_h((ro + rd * tl).xz) < lv) {
                h.t = tl;
                h.mat = MAT_WATER;
            }
        }
    }
    if (h.mat == MAT_WATER) {
        h.id = -1.0;
        h.n = vec3(0.0, 1.0, 0.0);
    }
    return vec4(select(h.t, 1.0e5, h.mat == MAT_SKY), h.mat, h.id, pack_n(h.n));
}
