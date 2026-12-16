shader_type sky;
// Van Gogh test style: the sky is built from short curved brush strokes laid
// along a flow field (spiral eddies, rings around the sun), in his blues,
// creams and yellows. Strokes are fixed to the sky, not to the screen; the
// whole field drifts and turns very slowly.
uniform float drift = 1.0;
// Swirl: every stroke glides along the flow (half a cell behind to half a
// cell ahead) on its own staggered cycle, fading in and out, so the sky keeps
// flowing around its eddies and the sun without the pattern ever smearing.
// sky_time < 0 = use the engine clock.
uniform float swirl = 0.0;          // 0 off, 1 normal
uniform float swirl_period = 7.0;   // seconds per stroke cycle
uniform float sky_time = -1.0;

const vec3 SUN_DIR = vec3(-0.65, 0.42, -0.63);

vec2 hash2(vec2 p) {
	vec3 p3 = fract(vec3(p.xyx) * vec3(.1031, .1030, .0973));
	p3 += dot(p3, p3.yzx + 33.33);
	return fract((p3.xx + p3.yz) * p3.zy);
}
float hash1(vec2 p) {
	return hash2(p + 17.0).x;
}
float noise2(vec2 p) {
	vec2 i = floor(p), f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	return mix(mix(hash1(i), hash1(i + vec2(1.0, 0.0)), f.x), mix(hash1(i + vec2(0.0, 1.0)), hash1(i + vec2(1.0)), f.x), f.y);
}
// Sky direction -> plane coordinates (and back: elevation from radius).
// Stereographic: strokes keep a similar on-screen size from horizon to zenith.
vec2 to_plane(vec3 d) {
	return 3.0 * d.xz / (max(d.y, 0.0) + 1.0);
}
float elevation(vec2 p) {
	float r2 = dot(p, p) / 9.0;
	return (1.0 - r2) / (1.0 + r2);
}
float cloudiness(vec2 p, float t) {
	vec2 q = p * 1.15 + vec2(t * 0.010, t * 0.004);
	return noise2(q) * 0.6 + noise2(q * 2.3 + 5.0) * 0.4;
}
// Stroke direction: a slowly turning base flow, bent into spirals around a
// few eddies, and into circles around the sun.
vec2 flow(vec2 p, vec2 sun_p, float t) {
	float a = (noise2(p * 0.55 + vec2(t * 0.004, 0.0)) - 0.5) * 3.2 + 0.4;
	vec2 v = vec2(cos(a), sin(a));
	const vec2 EDDY[4] = vec2[4](vec2(1.4, 0.9), vec2(-1.7, 1.6), vec2(0.6, -1.9), vec2(2.4, -0.6));
	for (int i = 0; i < 4; i++) {
		vec2 e = p - EDDY[i];
		float w = exp(-dot(e, e) * 1.6) * 2.2;
		v += w * normalize(vec2(-e.y, e.x) + e * 0.25);
	}
	vec2 s = p - sun_p;
	v += exp(-dot(s, s) * 2.5) * 4.0 * normalize(vec2(-s.y, s.x) + 1e-4);
	return normalize(v + 1e-4);
}
vec3 base_color(vec2 p, vec2 sun_p, float t, float jitter) {
	float h = elevation(p);
	vec3 c = mix(vec3(0.86, 0.85, 0.66), vec3(0.36, 0.55, 0.80), smoothstep(0.0, 0.28, h));
	c = mix(c, vec3(0.17, 0.29, 0.63), smoothstep(0.25, 0.80, h));
	float cl = cloudiness(p, t);
	float m = smoothstep(0.50, 0.66, cl);
	vec3 cloud = mix(vec3(0.62, 0.74, 0.86), vec3(0.96, 0.94, 0.82), smoothstep(0.58, 0.78, cl));
	c = mix(c, cloud, m);
	vec2 s = p - sun_p;
	float sd = length(s);
	float ring = 0.5 + 0.5 * cos(sd * 26.0);
	float halo = exp(-sd * sd * 3.0);
	c = mix(c, mix(vec3(0.98, 0.80, 0.34), vec3(0.99, 0.93, 0.60), ring), halo * 0.85);
	c = mix(c, vec3(1.0, 0.97, 0.72), smoothstep(0.16, 0.10, sd));
	// Each stroke picks a neighbouring shade, with a rare warm or green accent.
	c *= 0.90 + 0.22 * jitter;
	if (jitter > 0.94) c = mix(c, vec3(0.95, 0.84, 0.42), 0.45);
	else if (jitter < 0.04) c = mix(c, vec3(0.52, 0.74, 0.62), 0.40);
	return c;
}

void sky() {
	vec3 d = normalize(EYEDIR);
	if (AT_CUBEMAP_PASS) {
		// Reflections/radiance only: a cheap static gradient.
		COLOR = mix(vec3(0.80, 0.80, 0.66), vec3(0.24, 0.38, 0.68), clamp(d.y * 1.6, 0.0, 1.0));
	} else {
		float now = sky_time >= 0.0 ? sky_time : TIME;
		float t = now * drift;
		vec2 p = to_plane(d);
		vec2 sun_p = to_plane(normalize(SUN_DIR));
		vec3 col = vec3(0.0);
		float best = -1.0;
		float edge = 0.0;
		const float CELL = 0.06;
		// Two offset layers of strokes so the canvas is fully covered.
		for (int layer = 0; layer < 2; layer++) {
			vec2 gp = p / CELL + float(layer) * vec2(0.5, 0.37);
			vec2 g = floor(gp);
			for (int j = -1; j <= 1; j++) {
				for (int i = -1; i <= 1; i++) {
					vec2 cell = g + vec2(float(i), float(j));
					vec2 r = hash2(cell + float(layer) * 91.0);
					vec2 c = (cell + r - float(layer) * vec2(0.5, 0.37)) * CELL;
					vec2 dir = flow(c, sun_p, t);
					float life = 1.0;
					if (swirl > 0.0) {
						float ph = fract(now / swirl_period + hash1(cell * 3.1 + float(layer) * 7.0));
						c += dir * (ph - 0.5) * CELL * 0.95 * swirl;
						life = sin(ph * 3.14159);
					}
					vec2 q = p - c;
					float along = dot(q, dir) / (CELL * 1.55);
					float across = dot(q, vec2(-dir.y, dir.x)) / (CELL * 0.42);
					across -= along * along * 0.9 * (r.x - 0.5);
					float shape = along * along + across * across;
					float prio = swirl > 0.0 ? life + r.y * 0.15 : r.y + float(layer) * 0.2;
					if (shape < 1.0 && prio > best) {
						best = prio;
						edge = smoothstep(0.55, 1.0, shape);
						col = base_color(c, sun_p, t, hash1(cell * 1.7 + float(layer) * 13.0));
					}
				}
			}
		}
		col *= 1.0 - 0.14 * edge;
		if (best < 0.0) col = base_color(p, sun_p, t, 0.3) * 0.82;
		col = mix(col, vec3(0.80, 0.80, 0.66), smoothstep(0.06, 0.0, d.y));
		if (d.y < 0.0) col = vec3(0.45, 0.50, 0.42);
		COLOR = col;
	}
}
