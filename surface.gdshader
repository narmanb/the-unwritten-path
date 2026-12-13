shader_type spatial;
render_mode diffuse_lambert, specular_disabled;
uniform int kind = 0;
uniform vec4 tint : source_color = vec4(1.0);
varying vec3 world_pos;
float hash(vec2 p) {
	return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453);
}
void vertex() {
	world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}
void fragment() {
	vec3 p = world_pos;
	vec2 cell = floor(p.xz * 8.0 + p.y * vec2(2.0, 7.0));
	float grain = hash(cell);
	float broad = hash(floor(p.xz * 1.4 + p.y * 0.3));
	float mark = hash(floor(p.xz * vec2(6.0, 2.2) + p.y * 8.0));
	vec3 col = tint.rgb * COLOR.rgb;
	if (kind == 0) {
		float path = abs(p.x - (17.0 + sin(p.z * 0.052) * 6.0));
		float bank = abs(p.x - (-15.0 + sin(p.z * 0.045) * 9.0));
		float lake = length(p.xz + vec2(27.0, 41.0));
		vec3 moss = mix(vec3(0.22, 0.30, 0.13), vec3(0.43, 0.46, 0.22), floor(broad * 5.0) / 4.0);
		vec3 dirt = mix(vec3(0.34, 0.25, 0.16), vec3(0.56, 0.44, 0.28), grain);
		col = mix(dirt, moss, step(1.9 + mark * 0.65, path));
		col = mix(col, vec3(0.37, 0.32, 0.22), 1.0 - smoothstep(4.5, 7.0, bank));
		col = mix(col, vec3(0.38, 0.34, 0.24), 1.0 - smoothstep(18.0, 22.0, lake));
		col = mix(col, vec3(0.40, 0.41, 0.38), smoothstep(9.0, 18.0, p.y));
	} else if (kind == 3) {
		vec2 q = vec2(p.x + p.z, p.y) * vec2(1.6, 2.8);
		q.x += mod(floor(q.y), 2.0) * 0.5;
		vec2 f = fract(q);
		float mortar = step(0.065, f.x) * step(0.075, f.y);
		float tone = hash(floor(q));
		col *= mix(0.70, 1.3, tone);
		col *= mix(0.47, 1.0, mortar);
		if (p.y < 5.0) { col = mix(col, vec3(0.22, 0.28, 0.15), broad * 0.4); }
	} else if (kind == 2) {
		col *= 0.72 + 0.42 * hash(floor(vec2(p.x * 18.0 + p.z * 18.0, p.y * 2.0)));
	}
	col *= 0.79 + 0.34 * floor(grain * 5.0) / 4.0 + 0.11 * mark;
	ALBEDO = clamp(col, vec3(0.0), vec3(1.0));
	ROUGHNESS = 1.0;
}
