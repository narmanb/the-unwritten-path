shader_type spatial;
render_mode unshaded, cull_disabled;
varying vec3 wp;
float hash(vec2 p) {
	return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453);
}
void vertex() {
	wp = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}
void fragment() {
	vec2 p = floor(wp.xz * 9.0) / 9.0;
	float a = sin(p.x * 3.4 + sin(p.y * 1.4) * 2.0 + TIME * 1.2);
	float b = sin(p.y * 9.0 + p.x * 0.85 - TIME * 1.7);
	float line = step(0.82, a * 0.5 + b * 0.5);
	float grain = hash(floor(p * vec2(2.0, 8.0)));
	vec3 col = mix(vec3(0.10, 0.24, 0.25), vec3(0.27, 0.43, 0.44), floor((a * 0.25 + 0.5 + grain * 0.2) * 5.0) / 5.0);
	col = mix(col, vec3(0.49, 0.64, 0.59), line * 0.65);
	ALBEDO = col;
}
