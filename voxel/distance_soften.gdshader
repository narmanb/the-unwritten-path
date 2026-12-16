shader_type spatial;
// Softening pass: turns the render into soft pixel blocks, by distance.
//   mode 1 "Near":  the close ground and trees get the biggest soft blocks
//                   (3x3 up close, 2x2 in the middle) so they match the
//                   distance, which is already coarse; far stays as rendered.
//   mode 2 "Even":  the whole picture in soft 2x2 blocks.
//   mode 3 "Far":   close stays sharp, distance goes to 2x2 then 3x3 blocks.
//   mode 4 "Even+Near": Even everywhere, plus bigger blocks close up: 3x3
//                   (near3) and optionally 4x4 (near4), each given as
//                   (fully on up to, gone by) in metres; gone by 0 = off.
// Uses the real scene depth: block pixels only blend with pixels at a similar
// distance, so a tree's edge never smears into the hills behind it. Drawn as
// one full-screen pass after the world.
render_mode unshaded, cull_disabled, fog_disabled, depth_test_disabled, depth_draw_never;

uniform sampler2D depth_tex : hint_depth_texture, filter_nearest;
uniform sampler2D screen_tex : hint_screen_texture, filter_nearest;
uniform int mode = 4;
uniform vec2 near3 = vec2(5.0, 14.0);
uniform vec2 near4 = vec2(0.0, 0.0);
// Even+Near distance (Far button): far2 = 2x2 blocks fade out (start, end;
// end 0 = keep everywhere), far3/far4 = bigger blocks fade in (end 0 = off).
uniform vec2 far2 = vec2(0.0, 0.0);
uniform vec2 far3 = vec2(0.0, 0.0);
uniform vec2 far4 = vec2(0.0, 0.0);
uniform float softness = 0.85;   // 0 = crisp blocks, 1 = averaged blocks
uniform float sky_dist = 52.0;   // the sky counts as this far away

void vertex() {
	POSITION = vec4(VERTEX.xy, 0.0, 1.0);
}

float view_dist(float d, ivec2 p, ivec2 size, mat4 inv_proj) {
	vec2 uv = (vec2(p) + 0.5) / vec2(size);
	vec4 v = inv_proj * vec4(uv * 2.0 - 1.0, d * 2.0 - 1.0, 1.0);
	return d >= 0.99999 ? sky_dist : -v.z / v.w;
}

void fragment() {
	// (Depth and screen textures are read here only: Godot cannot pass them
	// into helper functions.)
	ivec2 size = textureSize(screen_tex, 0);
	ivec2 p = ivec2(FRAGCOORD.xy);
	vec3 col = texelFetch(screen_tex, p, 0).rgb;
	float dist = view_dist(texelFetch(depth_tex, p, 0).r, p, size, INV_PROJECTION_MATRIX);
	float w2, w3, w4 = 0.0;
	if (mode == 1) {
		w2 = 1.0 - smoothstep(14.0, 34.0, dist);
		w3 = 1.0 - smoothstep(3.5, 9.0, dist);
	} else if (mode == 2) {
		w2 = 1.0;
		w3 = 0.0;
	} else if (mode == 4) {
		w2 = far2.y > 0.0 ? 1.0 - smoothstep(far2.x, far2.y, dist) : 1.0;
		w3 = 1.0 - smoothstep(near3.x, near3.y, dist);
		if (near4.y > 0.0) w4 = 1.0 - smoothstep(near4.x, near4.y, dist);
		if (far3.y > 0.0) w3 = max(w3, smoothstep(far3.x, far3.y, dist));
		if (far4.y > 0.0) w4 = max(w4, smoothstep(far4.x, far4.y, dist));
	} else {
		w2 = smoothstep(7.0, 26.0, dist);
		w3 = smoothstep(45.0, 90.0, dist);
	}
	for (int b = 2; b <= 4; b++) {
		float wb = b == 2 ? w2 : (b == 3 ? w3 : w4);
		if (wb <= 0.0) continue;
		ivec2 o = (p / b) * b;
		vec3 sum = vec3(0.0);
		float wsum = 0.0;
		for (int j = 0; j < 4; j++) {
			for (int i = 0; i < 4; i++) {
				if (i >= b || j >= b) continue;
				ivec2 q = clamp(o + ivec2(i, j), ivec2(0), size - 1);
				// Blend only with pixels at a similar distance (no halos).
				float qd = view_dist(texelFetch(depth_tex, q, 0).r, q, size, INV_PROJECTION_MATRIX);
				float w = 1.0 / (1.0 + 40.0 * abs(log(max(qd, 0.01) / max(dist, 0.01))));
				sum += texelFetch(screen_tex, q, 0).rgb * w;
				wsum += w;
			}
		}
		// Crisp block = its centre pixel; soft block = the average.
		vec3 crisp = texelFetch(screen_tex, clamp(o + ivec2(b / 2), ivec2(0), size - 1), 0).rgb;
		col = mix(col, mix(crisp, sum / wsum, softness), wb);
	}
	ALBEDO = col;
}
