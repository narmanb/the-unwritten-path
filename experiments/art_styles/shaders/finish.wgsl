// Outlines, cast shadows and edge smoothing. Everything here follows the
// outlines of real things (which object is it, how far away), never the
// colours of the picture.

@group(1) @binding(0) var paint_tex: texture_2d<f32>;
@group(1) @binding(1) var info_tex: texture_2d<f32>;

fn at(c: vec2<i32>) -> vec4<f32> {
    return textureLoad(info_tex, clamp(c, vec2(0), vec2<i32>(g.ring.xy) - 1), 0);
}
fn paint_at(c: vec2<i32>) -> vec3<f32> {
    return textureLoad(paint_tex, clamp(c, vec2(0), vec2<i32>(g.ring.xy) - 1), 0).rgb;
}

// is there an edge between these two pixels, r pixels apart?
fn cut(a: vec4<f32>, b: vec4<f32>, r: f32) -> f32 {
    if (a.x < 0.0 || b.x < 0.0) { return 0.0; }
    if (a.x != b.x) { return 1.0; }
    let t = min(a.y, b.y);
    let slope = 2.0 * g.cam_right.w * g.ring.w * r / min(a.z, b.z);
    return select(0.0, 1.0, abs(a.y - b.y) > t * (3.0 * slope + 0.04) + 0.25);
}

@fragment
fn fs_finish(@builtin(position) pos: vec4<f32>) -> @location(0) vec4<f32> {
    let c = vec2<i32>(pos.xy);
    let me = at(c);
    var col = paint_at(c);
    let unit = g.ring.y / 765.0;      // marks keep their size on any screen
    var o4 = array<vec2<i32>, 4>(vec2(1, 0), vec2(-1, 0), vec2(0, 1), vec2(0, -1));
    // soften the staircase between two things
    var nb = 0.0;
    var acc = vec3(0.0);
    for (var i = 0; i < 4; i++) {
        let b = at(c + o4[i]);
        if (b.x != me.x || cut(me, b, 1.0) > 0.5) { acc += paint_at(c + o4[i]); nb += 1.0; }
    }
    col = (col * 4.0 + acc) / (4.0 + nb);

    if (STYLE == 0u) {
        // sheets in front throw a soft shadow down and away from the sun
        let sx = -sign(dot(g.sun.xyz, g.cam_right.xyz)) * min(abs(dot(g.sun.xyz, g.cam_right.xyz)) * 1.6, 0.8);
        let dir = normalize(vec2(sx, 0.75));
        var s = 0.0;
        for (var i = 1; i <= 7; i++) {
            let d = f32(i) * 1.7 * unit;
            let b = at(vec2<i32>(pos.xy - dir * d));
            if (b.y < me.y * 0.93 - 0.25 && b.y < 5000.0) {
                let len = clamp(260.0 / max(b.y, 6.0), 2.2, 12.0) * unit;
                s = max(s, (1.0 - d / len) * smoothstep(0.0, 1.0, (me.y - b.y) / (0.10 * b.y + 0.2)));
            }
        }
        col *= mix(vec3(1.0), vec3(0.50, 0.50, 0.62), clamp(s, 0.0, 1.0) * 0.85);
    }
    if (STYLE != 0u || PRINT) {
        // outline: how much of a small ring around this pixel is something else
        var width = 1.5;
        if (STYLE == 1u) { width = 2.1; }
        if (STYLE == 2u) { width = 1.25; }
        if (PRINT) { width = 0.85; }
        let ro = g.cam_pos.xyz;
        let rd = cell_ray(pos.xy * g.ring.zw * g.res.xy);
        let near_t = min(me.y, 3000.0);
        if (STYLE == 3u) {
            // the brush presses harder in some places
            let p = ro + rd * near_t;
            let s = exp2(floor(log2(max(near_t, 1.0))));
            width *= 0.75 + 0.75 * noise3(p * 6.0 / s) + 0.35;
        }
        width = max(width * mix(1.0, 0.40, smoothstep(35.0, 320.0, near_t)), 0.55) * unit;
        var e = 0.0;
        var amt = me.w;
        for (var i = 0; i < 12; i++) {
            let a = f32(i) * 0.5235988;
            let b = at(vec2<i32>(floor(pos.xy + vec2(cos(a), sin(a)) * (width + 0.35))));
            let k = cut(me, b, width + 1.0);
            e += k;
            if (k > 0.5) { amt = max(amt, b.w); }
        }
        let l = smoothstep(1.0, 4.5, e) * mix(1.0, 0.62, smoothstep(60.0, 400.0, near_t));
        if (PRINT) { col = mix(col, vec3(0.10, 0.15, 0.26), l * g.s.x * mix(0.72, 0.30, smoothstep(40.0, 500.0, near_t))); }
        if (STYLE == 1u) { col = mix(col, vec3(0.035, 0.035, 0.05), l); }
        if (STYLE == 2u) { col = mix(col, vec3(0.09, 0.12, 0.22), l * mix(0.92, 0.55, smoothstep(300.0, 2500.0, near_t))); }
        if (STYLE == 3u) { col = mix(col, vec3(0.10, 0.11, 0.15), l * mix(0.26, 0.86, clamp(amt, 0.0, 1.0)) * mix(1.0, 0.45, smoothstep(200.0, 1500.0, near_t))); }
    }
    // the tooth of the sheet itself
    if (STYLE != 1u) {
        let q = pos.xy / unit;
        let fib = noise3(vec3(q * vec2(0.35, 0.9), 1.0)) + noise3(vec3(q * vec2(1.1, 0.4), 2.0));
        col *= 1.0 + 0.012 * fib;
    }
    if (g.s.z > 0.5) { col = pow(max(col, vec3(0.0)), vec3(2.2)); }
    return vec4(col, 1.0);
}
