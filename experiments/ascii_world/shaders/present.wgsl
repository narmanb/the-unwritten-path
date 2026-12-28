// Prints the character grid on the screen: looks up each cell's character in
// the pixel font and inks it over the cell's paper colour.

struct PresentU {
    screen: vec4<f32>,   // width, height, linear output 0/1, unused
    cell: vec4<f32>,     // cell width, height in screen pixels, columns, rows
};

@group(0) @binding(0) var ink_tex: texture_2d<f32>;
@group(0) @binding(1) var paper_tex: texture_2d<f32>;
@group(0) @binding(2) var glyph_tex: texture_2d<f32>;
@group(0) @binding(3) var<uniform> u: PresentU;

@vertex
fn vs_present(@builtin(vertex_index) vi: u32) -> @builtin(position) vec4<f32> {
    return vec4(f32((vi << 1u) & 2u) * 2.0 - 1.0, f32(vi & 2u) * 2.0 - 1.0, 0.0, 1.0);
}

fn dot_at(code: i32, q: vec2<f32>) -> f32 {
    let f = clamp(vec2<i32>(floor(q)), vec2(0), vec2(5, 7));
    return textureLoad(glyph_tex, vec2(code * 6 + f.x, f.y), 0).r;
}

@fragment
fn fs_present(@builtin(position) pos: vec4<f32>) -> @location(0) vec4<f32> {
    let cp = pos.xy / u.cell.xy;
    let c = min(vec2<i32>(cp), vec2<i32>(u.cell.zw) - 1);
    let ink = textureLoad(ink_tex, c, 0);
    let paper = textureLoad(paper_tex, c, 0).rgb;
    let code = clamp(i32(ink.a * 255.0 + 0.5) - 32, 0, 94);
    let q = (cp - vec2<f32>(c)) * vec2(6.0, 8.0);
    // four samples inside the pixel keep font dots even at any cell size
    let e = vec2(6.0, 8.0) / u.cell.xy * 0.25;
    let a = 0.25 * (dot_at(code, q + vec2(-e.x, -e.y)) + dot_at(code, q + vec2(e.x, -e.y)) + dot_at(code, q + vec2(-e.x, e.y)) + dot_at(code, q + e));
    var col = mix(paper, ink.rgb, a);
    if (u.screen.z > 0.5) {
        col = pow(col, vec3(2.2));
    }
    return vec4(col, 1.0);
}
