shader_type canvas_item;
// Smoothing, after the world and the soft blocks, at render resolution.
//   style 1 "Soft":  edge-keeping blur: neighbours that look alike are
//                    averaged, strong colour edges stay.
//   style 3 "Strong": the same blur over a wider 5x5 area.
//   style 2 "Paint": oil-paint (Kuwahara) filter: each pixel takes the
//                    calmest of four 3x3 corners, so areas flatten into smooth
//                    patches of paint with clean edges.
// area picks where it applies, from where the ground would be on screen
// (camera pitch and field of view; nearby trees count as their ground):
//   0 all, 1 sky, 2 distance (and sky), 3 near ground.
render_mode unshaded;

uniform int style = 1;
uniform int area = 0;
uniform float camera_pitch = 0.0;
uniform float vertical_fov = 1.3439;
uniform float eye_height = 1.62;

vec3 px(sampler2D tex, ivec2 p, ivec2 size) {
	return texelFetch(tex, clamp(p, ivec2(0), size - 1), 0).rgb;
}

void fragment() {
	ivec2 size = textureSize(TEXTURE, 0);
	ivec2 p = ivec2(UV * vec2(size));
	vec3 c = px(TEXTURE, p, size);
	// Where on screen: estimated ground distance along this row.
	float v = (float(p.y) + 0.5) / float(size.y);
	float ray_y = sin(camera_pitch) - (v - 0.5) * 2.0 * tan(vertical_fov * 0.5) * cos(camera_pitch);
	float dist = ray_y >= -0.001 ? 1e4 : eye_height / -ray_y;
	float w = 1.0;
	if (area == 1) w = smoothstep(-0.01, 0.04, ray_y);
	else if (area == 2) w = smoothstep(15.0, 40.0, dist);
	else if (area == 3) w = 1.0 - smoothstep(6.0, 16.0, dist);
	vec3 r = c;
	if (w > 0.0) {
		if (style == 1 || style == 3) {
			int rad = style == 3 ? 2 : 1;
			float edge = style == 3 ? 8.0 : 12.0;
			vec3 sum = c;
			float ws = 1.0;
			for (int j = -2; j <= 2; j++) {
				for (int i = -2; i <= 2; i++) {
					if ((i == 0 && j == 0) || abs(i) > rad || abs(j) > rad) continue;
					vec3 n = px(TEXTURE, p + ivec2(i, j), size);
					vec3 d = n - c;
					float k = exp(-0.35 * float(i * i + j * j)) / (1.0 + edge * dot(d, d));
					sum += n * k;
					ws += k;
				}
			}
			r = sum / ws;
		} else {
			float best = 1e9;
			for (int q = 0; q < 4; q++) {
				ivec2 o = ivec2(q % 2 == 0 ? -2 : 0, q < 2 ? -2 : 0);
				vec3 m = vec3(0.0), m2 = vec3(0.0);
				for (int j = 0; j < 3; j++) {
					for (int i = 0; i < 3; i++) {
						vec3 n = px(TEXTURE, p + o + ivec2(i, j), size);
						m += n;
						m2 += n * n;
					}
				}
				m /= 9.0;
				vec3 var3 = m2 / 9.0 - m * m;
				float s = var3.r + var3.g + var3.b;
				if (s < best) { best = s; r = m; }
			}
		}
	}
	COLOR = vec4(mix(c, r, w), 1.0);
}
