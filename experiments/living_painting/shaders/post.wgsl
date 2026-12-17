// Upscale the internal-resolution painting to the display, with optional
// finishing (canvas weave, gentle vignette) and diagnostic views.

struct Post {
    screen: vec4<f32>,  // w, h, 1/w, 1/h
    mode: vec4<f32>,    // view mode, finishing 0/1, linear (sRGB) output 0/1, unused
};

@group(0) @binding(0) var paint: texture_2d<f32>;
@group(0) @binding(1) var info: texture_2d<f32>;
@group(0) @binding(2) var samp: sampler;
@group(0) @binding(3) var<uniform> post: Post;

struct VOut {
    @builtin(position) pos: vec4<f32>,
    @location(0) uv: vec2<f32>,
};

@vertex
fn vs_post(@builtin(vertex_index) vi: u32) -> VOut {
    var o: VOut;
    let x = f32((vi << 1u) & 2u);
    let y = f32(vi & 2u);
    o.pos = vec4(x * 2.0 - 1.0, 1.0 - y * 2.0, 0.0, 1.0);
    o.uv = vec2(x, y);
    return o;
}

fn h2(p: vec2<f32>) -> f32 {
    var q = fract(p * vec2(0.1031, 0.1030));
    q += dot(q, q.yx + 33.33);
    return fract((q.x + q.y) * q.x);
}

fn mat_color(m: f32) -> vec3<f32> {
    let i = i32(round(m));
    switch i {
        case 0: { return vec3(0.35, 0.55, 0.95); }
        case 1: { return vec3(0.25, 0.75, 0.25); }
        case 2: { return vec3(0.90, 0.65, 0.20); }
        case 3: { return vec3(0.10, 0.25, 0.80); }
        case 4: { return vec3(0.05, 0.45, 0.10); }
        case 5: { return vec3(0.45, 0.25, 0.10); }
        case 6: { return vec3(0.95, 0.55, 0.55); }
        case 7: { return vec3(0.95, 0.80, 0.90); }
        case 8: { return vec3(0.10, 0.70, 0.75); }
        case 9: { return vec3(0.80, 0.35, 0.20); }
        case 10: { return vec3(0.60, 0.55, 0.80); }
        case 12: { return vec3(0.55, 0.50, 0.45); }
        case 13: { return vec3(0.10, 0.55, 0.40); }
        default: { return vec3(0.30, 0.30, 1.00); }
    }
}

@fragment
fn fs_post(i: VOut) -> @location(0) vec4<f32> {
    let mode = i32(post.mode.x);
    var c: vec3<f32>;
    if (mode == 2) {
        let d = textureSampleLevel(info, samp, i.uv, 0.0).r;
        let v = select(1.0 - clamp(log2(1.0 + d) / 8.0, 0.0, 1.0), 0.0, d > 9000.0);
        c = vec3(v, v * 0.92, v * 0.8);
    } else if (mode == 3) {
        let dims = vec2<f32>(textureDimensions(info));
        let m = textureLoad(info, vec2<i32>(i.uv * dims), 0);
        c = mat_color(m.g) * (0.75 + 0.25 * fract(max(m.b, 0.0) * 0.37));
    } else if (mode == 4) {
        let v = textureSampleLevel(paint, samp, i.uv, 0.0).r;
        // heat ramp: 1 layer = blue .. 8+ layers = white
        let x = clamp(v / 0.72, 0.0, 1.0);
        c = mix(mix(vec3(0.02, 0.02, 0.1), vec3(0.1, 0.3, 0.9), smoothstep(0.0, 0.15, x)),
                mix(vec3(0.95, 0.5, 0.1), vec3(1.0, 1.0, 0.9), smoothstep(0.6, 1.0, x)),
                smoothstep(0.25, 0.6, x));
    } else {
        c = textureSampleLevel(paint, samp, i.uv, 0.0).rgb;
        if (post.mode.y > 0.5) {
            let px = i.pos.xy;
            // canvas weave: alternating warp and weft threads at display resolution
            let s = 0.85 * max(post.screen.y / 1080.0, 0.5);
            let q = px / (3.0 * s);
            let warp = sin(q.x * PI) * 0.5 + 0.5;
            let weft = sin(q.y * PI) * 0.5 + 0.5;
            let cell = (i32(floor(q.x)) + i32(floor(q.y))) & 1;
            let thread = select(warp * (0.6 + 0.4 * weft), weft * (0.6 + 0.4 * warp), cell == 1);
            let grain = h2(floor(px / (2.0 * s))) - 0.5;
            c *= 0.955 + 0.07 * thread + 0.03 * grain;
            // warm, soft vignette and a touch of pigment saturation
            let v = i.uv - 0.5;
            c *= 1.0 - 0.22 * dot(v, v) * 1.6;
            let l = dot(c, vec3(0.299, 0.587, 0.114));
            c = mix(vec3(l), c, 1.08);
        }
    }
    c = clamp(c, vec3(0.0), vec3(1.0));
    if (post.mode.z > 0.5) {
        c = pow(c, vec3(2.2));
    }
    return vec4(c, 1.0);
}

const PI: f32 = 3.14159265;
