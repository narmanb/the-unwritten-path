shader_type spatial;
// One brush-stroke dab of a tree. Each instance is a small card centred on the
// dab, turned so its long side follows the dab's 3D stroke direction as seen
// on screen (fans, flames, bark). The card is never smaller than `min_px`
// pixels, so distant trees become broader strokes instead of sparkling.
// Instance data: COLOR = paint colour, alpha = wind sway weight (0 trunk base,
// 1 crown edge); INSTANCE_CUSTOM = direction xyz, length (negative length =
// narrow bark stroke).
//
// Wind moves each stroke by: a steady lean downwind, a rocking sway whose
// gusts roll across the valley as a wave (nearby trees move together), and a
// small quick flutter per stroke. All scaled by the stroke's sway weight and
// faded out on distant trees, where sub-pixel motion would only shimmer.
render_mode unshaded, cull_disabled, fog_disabled;

uniform float pixel_angle = 0.0075;
uniform float min_px = 2.0;
uniform vec3 haze_color : source_color = vec3(0.70, 0.71, 0.88);
uniform float haze_density = 0.0026;
uniform float wind_strength = 1.0;   // 0 off
uniform vec2 wind_dir = vec2(0.8, 0.6);
uniform float wind_time = 0.0;       // seconds, set by the game

varying vec3 dab_color;
varying float dab_haze;
varying float dab_bend;
varying float dab_leaf; // 1 = leafy stroke (lobed edge), 0 = bark

void vertex() {
	vec3 center = MODEL_MATRIX[3].xyz;
	float sway_w = COLOR.a;
	float h1 = fract(sin(dot(center, vec3(12.9898, 78.233, 37.719))) * 43758.5453);
	if (wind_strength > 0.0 && sway_w > 0.0) {
		float cam_d = length(center - INV_VIEW_MATRIX[3].xyz);
		float keep = 1.0 - smoothstep(35.0, 80.0, cam_d);
		vec2 wd = normalize(wind_dir);
		float along = dot(center.xz, wd);
		// Gust envelope: broad waves travelling downwind across the valley.
		float gust = 0.55 + 0.45 * sin(along * 0.045 - wind_time * 0.9) * sin(dot(center.xz, vec2(-wd.y, wd.x)) * 0.03 + wind_time * 0.23);
		// Rocking: nearby strokes share the phase, so a tree moves as one.
		float rock = sin(wind_time * 1.35 - along * 0.12) * 0.75 + sin(wind_time * 2.9 - along * 0.2 + 1.3) * 0.25;
		float lean = 0.12 + 0.5 * gust * (0.5 + 0.5 * rock);
		vec3 disp = vec3(wd.x, 0.0, wd.y) * lean;
		// Flutter: each stroke shakes a little on its own.
		float fl = sin(wind_time * (6.0 + 3.0 * h1) + h1 * 6.2832) * (0.3 + 0.7 * gust);
		disp += vec3(-wd.y, 0.55, wd.x) * fl * 0.07 * (1.0 - smoothstep(12.0, 30.0, cam_d));
		center += disp * wind_strength * sway_w * keep;
		// Strokes bending downwind droop slightly.
		center.y -= 0.08 * wind_strength * sway_w * keep * lean;
	}
	vec3 vc = (VIEW_MATRIX * vec4(center, 1.0)).xyz;
	float dist = max(-vc.z, 0.05);
	float min_size = dist * pixel_angle * min_px;
	// Negative length = narrow bark stroke.
	float l = abs(INSTANCE_CUSTOM.w);
	float len = max(l, min_size * 1.5);
	float wid = max(l * (INSTANCE_CUSTOM.w < 0.0 ? 0.3 : 0.42), min_size);
	// Strokes almost touching the camera shrink away instead of filling the
	// screen as giant blobs when you stand inside a tree's edge.
	float near_fade = smoothstep(0.35, 2.2, dist);
	len *= near_fade;
	wid *= near_fade;
	vec2 d2 = (mat3(VIEW_MATRIX) * INSTANCE_CUSTOM.xyz).xy;
	d2 = length(d2) < 1e-3 ? vec2(0.0, 1.0) : normalize(d2);
	vec2 p2 = vec2(-d2.y, d2.x);
	vec3 v = vc + vec3(d2 * VERTEX.y * len + p2 * VERTEX.x * wid, 0.0);
	POSITION = PROJECTION_MATRIX * vec4(v, 1.0);
	dab_color = COLOR.rgb;
	dab_haze = clamp(1.0 - exp(-dist * haze_density), 0.0, 0.6);
	dab_bend = h1 - 0.5;
	dab_leaf = INSTANCE_CUSTOM.w < 0.0 ? 0.0 : 1.0;
}

void fragment() {
	vec2 q = UV * 2.0 - 1.0; // x across, y along the stroke
	q.x -= q.y * q.y * 0.9 * dab_bend;
	float s = q.x * q.x + q.y * q.y * 0.92;
	// Leafy strokes get a ragged, lobed edge (a clump of needles or leaves,
	// not a smooth egg); the lobes differ per stroke.
	float a = atan(q.y, q.x);
	float lobes = 0.5 + 0.5 * sin(a * 5.0 + dab_bend * 40.0) * sin(a * 3.0 - dab_bend * 25.0);
	float edge = 1.0 - dab_leaf * 0.34 * lobes;
	s /= edge * edge;
	if (s > 1.0) discard;
	vec3 c = dab_color * (1.0 - 0.16 * smoothstep(0.5, 1.0, s));
	ALBEDO = mix(c, haze_color, dab_haze);
}
