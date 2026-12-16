shader_type spatial;
// Distance softening: the near ground and trees stay at full render
// resolution; farther away the picture gradually becomes larger, softly
// averaged pixel blocks (2x2, then 3x3), like the low-resolution look, so far
// detail reads as paint instead of fine noise. Uses the real scene depth, so a
// near tree against far hills stays sharp, and far blocks ignore near pixels
// (no halos). Drawn as one full-screen pass after the world.
render_mode unshaded, cull_disabled, fog_disabled, depth_test_disabled, depth_draw_never;

uniform sampler2D depth_tex : hint_depth_texture, filter_nearest;
uniform sampler2D screen_tex : hint_screen_texture, filter_nearest;
uniform float near_start = 7.0;  // metres: fully sharp up to here
uniform float near_end = 26.0;   // 2x2 blocks fully in from here
uniform float far_start = 45.0;  // 3x3 blocks start
uniform float far_end = 90.0;    // 3x3 blocks fully in from here
uniform float softness = 0.85;   // 0 = crisp blocks, 1 = averaged blocks
uniform float sky_dist = 52.0;   // the sky is softened as if this far away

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
	float w2 = smoothstep(near_start, near_end, dist);
	float w3 = smoothstep(far_start, far_end, dist);
	for (int b = 2; b <= 3; b++) {
		float wb = b == 2 ? w2 : w3;
		if (wb <= 0.0) continue;
		ivec2 o = (p / b) * b;
		vec3 sum = vec3(0.0);
		float wsum = 0.0;
		for (int j = 0; j < 3; j++) {
			for (int i = 0; i < 3; i++) {
				if (i >= b || j >= b) continue;
				ivec2 q = clamp(o + ivec2(i, j), ivec2(0), size - 1);
				// Only far pixels feed a block, so near edges do not bleed.
				float qd = view_dist(texelFetch(depth_tex, q, 0).r, q, size, INV_PROJECTION_MATRIX);
				float w = smoothstep(near_start, near_end, qd) + 1e-3;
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
