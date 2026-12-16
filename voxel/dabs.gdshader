shader_type spatial;
// One brush-stroke dab of a tree. Each instance is a small card centred on the
// dab, turned so its long side follows the dab's 3D stroke direction as seen
// on screen (fans, flames, bark). The card is never smaller than `min_px`
// pixels, so distant trees become broader strokes instead of sparkling.
// Instance data: COLOR = paint colour; INSTANCE_CUSTOM = direction xyz, length
// (negative length = narrow bark stroke).
render_mode unshaded, cull_disabled, fog_disabled;

uniform float pixel_angle = 0.0075;
uniform float min_px = 2.0;
uniform vec3 haze_color : source_color = vec3(0.70, 0.71, 0.88);
uniform float haze_density = 0.0026;

varying vec3 dab_color;
varying float dab_haze;
varying float dab_bend;
varying float dab_leaf; // 1 = leafy stroke (lobed edge), 0 = bark

void vertex() {
	vec3 center = MODEL_MATRIX[3].xyz;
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
	dab_bend = fract(sin(dot(center, vec3(12.9898, 78.233, 37.719))) * 43758.5453) - 0.5;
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
