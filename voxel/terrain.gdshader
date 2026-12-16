shader_type spatial;
// Voxel-column terrain, drawn without polygons: a full-screen pass that casts
// one ray per pixel through the height map, column by column (exact grid
// traversal). Each map cell is a flat-topped column of painted colour. Farther
// away the ray walks coarser columns (mip levels of the height map) so a column
// stays about `column_px` pixels wide: no sub-pixel columns, no sparkle.
// Writes real depth so brush-stroke trees sort correctly against the ground.
render_mode unshaded, cull_disabled, fog_disabled, depth_draw_always;

uniform sampler2D height_tex : filter_nearest_mipmap; // R32F heights in metres, with mips (read with texelFetch)
uniform sampler2D color_tex : source_color, filter_nearest_mipmap;
uniform int map_size = 1024;
uniform float cell = 0.25;          // voxel column size (height map)
uniform float color_texel = 0.125;  // painted colour map cell size
uniform float max_height = 52.0;
uniform float pixel_angle = 0.0075; // radians per screen pixel
// Column size follows this angle, never finer than the 180p one, so every
// quality setting walks the same columns and the world looks the same (finer
// columns at high resolution ran out of ray steps and lost the far mountains).
uniform float lod_pixel_angle = 0.0075;
uniform float column_px = 3.0;
uniform int max_level = 5;
uniform vec3 sun_dir = vec3(-0.65, 0.42, -0.63);
uniform vec3 haze_color : source_color = vec3(0.70, 0.71, 0.88);
uniform float haze_density = 0.0026;
uniform bool debug_sides = false;
// Lake: water depth in metres (0 = dry), 0.5 m texels over the whole map.
uniform sampler2D lake_tex : filter_linear, repeat_disable;
uniform float water_time = 0.0;     // seconds, set by the game
uniform float water_motion = 1.0;   // ripple drift and glint twinkle (0 = still)
uniform vec2 water_wind = vec2(0.8, 0.6);
// Ground seen at a shallow angle is squashed on screen: a column or paint
// texel that is 3 pixels wide may be under 1 pixel tall, and then it
// flickers as you walk. graze > 0 sizes columns and colour by that squashed
// height too (1 = fully, 0 = width only).
uniform float graze_columns = 0.5;
uniform float graze_color = 0.5;

varying vec2 ndc;

void vertex() {
	ndc = VERTEX.xy;
	POSITION = vec4(VERTEX.xy, 0.0, 1.0);
}

int level_at(float t, float squash) {
	return clamp(int(floor(log2(max(t * lod_pixel_angle * column_px * squash / cell, 1e-6)))), 0, max_level);
}

float whash(vec2 p) {
	return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453);
}

// Painted water: colour from depth (sandy shallows, turquoise, deep
// ultramarine), horizontal ripple dashes drifting with the wind, the sky
// reflected more at grazing angles, and sun glints twinkling on the dashes.
vec3 water_color(vec3 painted, vec3 hp, vec3 rd, float depth, float t) {
	vec3 c = mix(vec3(0.42, 0.68, 0.60), vec3(0.16, 0.42, 0.62), smoothstep(0.05, 1.2, depth));
	c = mix(c, vec3(0.07, 0.14, 0.42), smoothstep(0.9, 3.8, depth));
	c = mix(vec3(0.74, 0.70, 0.50), c, smoothstep(0.04, 0.35, depth));
	c = mix(c, painted, 0.15);
	// Ripple dashes in rows across the wind; rows wave and drift downwind.
	vec2 w = normalize(water_wind);
	vec2 q = vec2(dot(hp.xz, w), dot(hp.xz, vec2(-w.y, w.x)));
	float tm = water_time * water_motion;
	q.y += 0.07 * sin(q.x * 1.3 + tm * 1.1);
	float row = floor(q.y / 0.3);
	float along = q.x - tm * (0.25 + 0.15 * whash(vec2(row, 3.0))) + whash(vec2(row, 1.0)) * 9.0;
	float wcell = floor(along / 1.15);
	float hv = whash(vec2(row, wcell));
	float f = fract(along / 1.15);
	float v = fract(q.y / 0.3);
	// Lens-shaped dash: tapered ends, thin gaps between the rows.
	float dash = smoothstep(0.0, 0.25, f) * smoothstep(1.0, 0.7, f) * smoothstep(0.0, 0.3, v) * smoothstep(1.0, 0.7, v);
	float near = 1.0 - smoothstep(25.0, 90.0, t);
	vec3 tint = hv > 0.6 ? vec3(0.78, 0.86, 0.92) : (hv < 0.28 ? vec3(0.12, 0.22, 0.52) : c);
	c = mix(c, tint, dash * 0.42 * near * smoothstep(0.1, 0.6, depth));
	// Sky reflection, stronger at grazing angles; dashes tilt it a little.
	vec3 n = normalize(vec3((hv - 0.5) * 0.12 * dash, 1.0, (whash(vec2(wcell, row)) - 0.5) * 0.12 * dash));
	vec3 r = reflect(rd, n);
	vec3 sky = mix(vec3(0.86, 0.85, 0.66), vec3(0.40, 0.58, 0.82), smoothstep(0.0, 0.35, r.y));
	float fres = 0.04 + 0.6 * pow(1.0 - abs(rd.y), 6.0);
	c = mix(c, sky, fres * 0.6);
	// Sun glints: twinkling bright dabs where a dash mirrors the sun.
	float sdot = max(dot(r, normalize(sun_dir)), 0.0);
	float twinkle = 0.5 + 0.5 * sin(tm * 2.6 + hv * 40.0);
	float sparkle = step(0.55, whash(vec2(wcell * 1.7, row * 2.3)));
	c += vec3(1.0, 0.93, 0.70) * pow(sdot, 140.0) * twinkle * dash * sparkle * 1.4 * smoothstep(5.0, 14.0, t);
	return c;
}

void fragment() {
	vec4 far_p = INV_PROJECTION_MATRIX * vec4(ndc, 1.0, 1.0);
	vec3 rd = normalize(mat3(INV_VIEW_MATRIX) * normalize(far_p.xyz / far_p.w));
	vec3 ro = INV_VIEW_MATRIX[3].xyz;
	float half_size = float(map_size) * cell * 0.5;
	// Avoid division by zero on axis-aligned rays.
	vec2 rdxz = vec2(abs(rd.x) < 1e-6 ? 1e-6 : rd.x, abs(rd.z) < 1e-6 ? 1e-6 : rd.z);
	float t = 0.05;
	bool hit = false;
	int side = 0; // 0 = top, 1 = x face, 2 = z face
	ivec2 hit_cell = ivec2(0);
	int hit_level = 0;
	float step_height = 0.0; // height of the visible column side
	ivec2 stepv = ivec2(rdxz.x > 0.0 ? 1 : -1, rdxz.y > 0.0 ? 1 : -1);
	vec2 inv = 1.0 / rdxz;
	// Integer grid walk (DDA) at one level; restarted at a coarser level as
	// the ray gets farther away.
	float slope = 1.0 / max(abs(rd.y), 0.06);
	float col_squash = pow(slope, graze_columns);
	int lvl = level_at(t, col_squash);
	float c = cell * exp2(float(lvl));
	int n = map_size >> lvl;
	ivec2 cv = ivec2(floor((ro.xz + rd.xz * t + half_size) / c));
	vec2 t_max = ((vec2(cv) + vec2(greaterThan(rdxz, vec2(0.0)))) * c - half_size - ro.xz) * inv;
	vec2 t_delta = abs(c * inv);
	int entered = 0;
	for (int i = 0; i < 520; i++) {
		if (cv.x < 0 || cv.y < 0 || cv.x >= n || cv.y >= n) break;
		float y_in = ro.y + rd.y * t;
		if (rd.y > 0.0 && y_in > max_height) break;
		float t_exit = min(t_max.x, t_max.y);
		float h = texelFetch(height_tex, cv, lvl).r;
		float y_out = ro.y + rd.y * t_exit;
		if (min(y_in, y_out) <= h) {
			hit = true;
			hit_cell = cv;
			hit_level = lvl;
			if (y_in <= h) {
				side = entered;
				ivec2 prev = cv - (entered == 1 ? ivec2(stepv.x, 0) : ivec2(0, stepv.y));
				step_height = h - texelFetch(height_tex, clamp(prev, ivec2(0), ivec2(n - 1)), lvl).r;
			} else {
				t += (h - y_in) / rd.y;
				side = 0;
			}
			break;
		}
		if (t_max.x < t_max.y) {
			t = t_max.x; t_max.x += t_delta.x; cv.x += stepv.x; entered = 1;
		} else {
			t = t_max.y; t_max.y += t_delta.y; cv.y += stepv.y; entered = 2;
		}
		int nl = level_at(t, col_squash);
		if (nl > lvl) {
			// The coarser cell contains the current point, so nothing ahead
			// is skipped. Switch only while the ray is above that coarser
			// column: switching inside it would raise a sudden wall of
			// column sides at a fixed distance.
			int ol = lvl + 1;
			float oc = cell * exp2(float(ol));
			vec2 inside = ro.xz + rd.xz * (t + oc * 1e-4);
			ivec2 ocv = ivec2(floor((inside + half_size) / oc));
			ocv = clamp(ocv, ivec2(0), ivec2((map_size >> ol) - 1));
			if (ro.y + rd.y * t > texelFetch(height_tex, ocv, ol).r) {
				lvl = ol;
				c = oc;
				n = map_size >> lvl;
				cv = ocv;
				t_max = ((vec2(cv) + vec2(greaterThan(rdxz, vec2(0.0)))) * c - half_size - ro.xz) * inv;
				t_delta = abs(c * inv);
			}
		}
	}
	if (!hit) discard;
	vec3 hp = ro + rd * t;
	vec3 col;
	if (side == 0) {
		vec2 uv = (hp.xz + half_size) / (float(map_size) * cell);
		float lod = clamp(log2(max(t * pixel_angle * 1.5 * pow(slope, graze_color) / color_texel, 1e-6)), 0.0, 9.0);
		col = textureLod(color_tex, uv, lod).rgb;
		float depth = texture(lake_tex, uv).r;
		if (depth > 0.0) {
			col = water_color(col, hp, rd, depth, t);
		}
	} else {
		// Column sides take the ground colour where the ray meets them (just
		// inside the column), shaded by which way they face.
		vec3 nrm = side == 1 ? vec3(-sign(rd.x), 0.0, 0.0) : vec3(0.0, 0.0, -sign(rd.z));
		vec2 uv = (hp.xz - nrm.xz * color_texel * 0.5 + half_size) / (float(map_size) * cell);
		float lod = clamp(log2(max(t * pixel_angle * 1.5 * pow(slope, graze_color) / color_texel, 1e-6)), 0.0, 9.0);
		col = textureLod(color_tex, uv, lod).rgb;
		float facing = max(dot(nrm, normalize(sun_dir)), 0.0);
		// Small steps between neighbouring columns stay the ground's colour;
		// only real ledges and hillsides get a shaded side.
		float ledge = smoothstep(0.06, 0.7, step_height);
		vec3 shaded = col * (0.66 + 0.30 * facing);
		shaded = mix(shaded, shaded * vec3(0.82, 0.86, 1.15), 0.5 * (1.0 - facing));
		col = mix(col * 0.96, shaded, ledge);
	}
	if (debug_sides && side != 0) col = vec3(1.0, 0.0, 0.0);
	float haze = 1.0 - exp(-t * haze_density);
	col = mix(col, haze_color, clamp(haze, 0.0, 0.6));
	ALBEDO = col;
	vec4 clip = PROJECTION_MATRIX * VIEW_MATRIX * vec4(hp, 1.0);
	DEPTH = clip.z / clip.w * 0.5 + 0.5;
}
