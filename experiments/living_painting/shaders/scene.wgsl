// Underpainting / visibility pass.
// Full-screen triangle; every pixel ray-traces the implicit world:
// heightfield terrain, water plane, SDF architecture and SDF tree crowns.
// Writes the broad underpainting colour and (view depth, material, object id).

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

struct FOut {
    @location(0) color: vec4<f32>,
    @location(1) info: vec4<f32>,
};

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

// Directional, world-anchored broken-colour marks for the underpainting.
// Returns a signed value; amplitude fades with the pixel footprint so far
// ground does not shimmer.
fn ground_marks(p: vec3<f32>, n: vec3<f32>, flow_angle: f32, footprint: f32) -> vec2<f32> {
    let dir = vec2(cos(flow_angle), sin(flow_angle));
    let uv = vec2(dot(p.xz, dir), dot(p.xz, vec2(-dir.y, dir.x)));
    let a = noise3(vec3(uv.x * 0.9, uv.y * 2.6, 3.0));
    let b = noise3(vec3(uv.x * 2.2 + 7.0, uv.y * 6.0, 11.0));
    let fa = 1.0 - smoothstep(0.12, 0.45, footprint);
    let fb = 1.0 - smoothstep(0.05, 0.18, footprint);
    let coarse = noise3(vec3(p.x * 0.18, 5.0, p.z * 0.18));
    return vec2(a * fa * 0.7 + b * fb * 0.3, coarse);
}

fn shade_hit(h: Hit, ro: vec3<f32>, rd: vec3<f32>, footprint_scale: f32) -> vec3<f32> {
    if (h.mat == MAT_SKY) {
        return sky_with_clouds(rd);
    }
    let p = ro + rd * h.t;
    var c: vec3<f32>;
    if (h.mat == MAT_GRASS || h.mat == MAT_PATH) {
        let tx = terrain_sample(p.xz);
        let n = h.n;
        let foot = h.t * footprint_scale / max(abs(dot(n, rd)), 0.2);
        let contour = atan2(n.x, -n.z);
        let wander = noise3(vec3(p.x * 0.035, 1.0, p.z * 0.035)) * PI;
        let slope = smoothstep(0.02, 0.25, 1.0 - n.y);
        let along = select(mix(wander, contour, slope), tx.a, tx.g > 0.25);
        let m = ground_marks(p, n, along, foot);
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
        // broken colour: cool violet and warm yellow notes held in the marks
        // (not on bare rock: the meadow marks projected on a cliff face swirl)
        c = mix(c, vec3(0.42, 0.36, 0.70), smoothstep(0.35, 0.6, -m.x) * 0.25 * (1.0 - rk));
        c = mix(c, vec3(0.98, 0.84, 0.42), smoothstep(0.4, 0.65, m.x) * 0.2 * (1.0 - smoothstep(0.4, 0.6, edge)) * (1.0 - rk));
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

fn water_color(p: vec3<f32>, ro: vec3<f32>, rd: vec3<f32>, t: f32, depth: f32, tsteps: i32, osteps: i32) -> vec3<f32> {
    let time = g.cam_pos.w;
    let along = vec2(cos(0.3), sin(0.3));
    let u = dot(p.xz, along);
    let v = dot(p.xz, vec2(-along.y, along.x));
    // horizontal ribbons of pigment, drifting with the water
    let rib = noise3(vec3(u * 0.35 - time * 0.12 * g.q.z, v * 3.2, 1.0));
    var n = normalize(vec3(rib * 0.05, 1.0, noise3(vec3(u * 0.5, v * 6.0, 4.0 + time * 0.1 * g.q.z)) * 0.08));
    let deep = clamp(depth / 3.2, 0.0, 1.0);
    let pal = palette_for(MAT_WATER, p, n, 0.0);
    var body = mix(pal.m, pal.s, smoothstep(0.0, 1.0, deep));
    body = mix(vec3(0.38, 0.62, 0.56), body, smoothstep(0.0, 0.25, deep));
    var r = reflect(rd, n);
    r.y = abs(r.y);
    var refl = sky_color(r);
    if (g.s.w > 0.5) {
        let rh = trace(p + vec3(0.0, 0.02, 0.0), r, tsteps / 3, osteps / 2, min(g.q.y, 1600.0));
        if (rh.mat != MAT_SKY) {
            refl = shade_hit(rh, p, r, 0.02) * 0.82;
        }
    }
    let fres = 0.25 + 0.65 * pow(1.0 - abs(rd.y), 4.0);
    var c = mix(body, refl, fres);
    c = mix(c, vec3(0.92, 0.82, 0.55), smoothstep(0.22, 0.0, depth) * 0.45);
    return haze(c, t, rd);
}

@fragment
fn fs_scene(i: VOut) -> FOut {
    let ro = g.cam_pos.xyz;
    let th = g.cam_right.w;
    let rd = normalize(g.cam_fwd.xyz + i.ndc.x * th * g.cam_up.w * g.cam_right.xyz + i.ndc.y * th * g.cam_up.xyz);
    let tsteps = i32(g.q.x);
    let osteps = i32(g.q.x * 0.6);
    let tmax = g.q.y;
    // pixel angular footprint
    let foot_scale = 2.0 * th / g.res.y;

    var h = trace(ro, rd, tsteps, osteps, tmax);
    var col: vec3<f32>;
    var mat = h.mat;
    var t = h.t;
    // water plane in front of whatever was hit
    var water = false;
    if (rd.y < 0.0) {
        let tw = (WATER_Y - ro.y) / rd.y;
        if (tw > 0.0 && tw < h.t) {
            let pw = ro + rd * tw;
            let hd = terrain_h(pw.xz);
            if (hd < WATER_Y && abs(pw.x) < WORLD_HALF && abs(pw.z) < WORLD_HALF) {
                water = true;
                col = water_color(pw, ro, rd, tw, WATER_Y - hd, tsteps, osteps);
                mat = MAT_WATER;
                t = tw;
            }
        }
    }
    // the world's lakes: a level water plane over the lake bed
    if (!water && h.mat != MAT_SKY && h.id < 0.0 && rd.y < 0.0) {
        let ph = ro + rd * h.t;
        let lv = lake_level(ph.xz);
        if (lv > -1.0e3) {
            let tw = (lv - ro.y) / rd.y;
            if (tw > 0.0 && tw < h.t) {
                let pw = ro + rd * tw;
                let hd = terrain_h(pw.xz);
                if (hd < lv) {
                    water = true;
                    col = water_color(pw, ro, rd, tw, lv - hd, tsteps, osteps);
                    mat = MAT_WATER;
                    t = tw;
                }
            }
        }
    }
    if (!water) {
        col = shade_hit(h, ro, rd, foot_scale);
    }
    var o: FOut;
    o.color = vec4(col, 1.0);
    let view_depth = select(t * dot(rd, g.cam_fwd.xyz), 1.0e4, mat == MAT_SKY);
    o.info = vec4(view_depth, mat, select(h.id, -1.0, water), 1.0);
    return o;
}
