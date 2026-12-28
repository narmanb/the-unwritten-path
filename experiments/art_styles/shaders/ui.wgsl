// Native-resolution interface: solid rectangles and bitmap-font text.

struct Ui {
    screen: vec4<f32>,   // w, h, linear output 0/1, unused
};

@group(0) @binding(0) var font: texture_2d<f32>;
@group(0) @binding(1) var samp: sampler;
@group(0) @binding(2) var<uniform> ui: Ui;

struct VIn {
    @location(0) pos: vec2<f32>,
    @location(1) uv: vec2<f32>,
    @location(2) color: vec4<f32>,
};

struct VOut {
    @builtin(position) pos: vec4<f32>,
    @location(0) uv: vec2<f32>,
    @location(1) color: vec4<f32>,
};

@vertex
fn vs_ui(v: VIn) -> VOut {
    var o: VOut;
    o.pos = vec4(v.pos.x / ui.screen.x * 2.0 - 1.0, 1.0 - v.pos.y / ui.screen.y * 2.0, 0.0, 1.0);
    o.uv = v.uv;
    o.color = v.color;
    return o;
}

@fragment
fn fs_ui(i: VOut) -> @location(0) vec4<f32> {
    var a = i.color.a;
    if (i.uv.x >= 0.0) {
        a *= textureSampleLevel(font, samp, i.uv, 0.0).r;
    }
    var c = i.color.rgb;
    if (ui.screen.z > 0.5) {
        c = pow(c, vec3(2.2));
    }
    return vec4(c, a);
}
