shader_type spatial;
render_mode diffuse_lambert, specular_disabled;
uniform int kind = 0;
uniform vec4 tint : source_color = vec4(1.0);
uniform sampler2D grass_tex : source_color, filter_nearest_mipmap, repeat_enable;
uniform sampler2D dirt_tex : source_color, filter_nearest_mipmap, repeat_enable;
uniform sampler2D rock_tex : source_color, filter_nearest_mipmap, repeat_enable;
uniform sampler2D stone_tex : source_color, filter_nearest_mipmap, repeat_enable;
uniform sampler2D bark_tex : source_color, filter_nearest_mipmap, repeat_enable;
uniform sampler2D leaf_tex : source_color, filter_nearest_mipmap, repeat_enable;
uniform sampler2D paving_tex : source_color, filter_nearest_mipmap, repeat_enable;
varying highp vec3 wp;
varying highp vec3 wn;
void vertex() {
	wp = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	wn = normalize(MODEL_NORMAL_MATRIX * NORMAL);
}
void fragment() {
	vec3 p = wp;
	vec3 n = normalize(wn);
	vec2 side = abs(n.x) > abs(n.z) ? p.zy : p.xy;
	vec2 wall = abs(n.y) > 0.60 ? p.xz : side;
	vec3 col;
	if (kind == 0) {
		vec2 uv = p.xz / 4.5;
		vec3 grass = texture(grass_tex, uv).rgb;
		vec3 dirt = texture(dirt_tex, uv).rgb;
		float patch = texture(grass_tex, p.xz / 21.0 + vec2(0.31, 0.17)).r;
		float path = abs(p.x - mix(17.0 + sin(p.z * 0.052) * 6.0,22.0,1.0-smoothstep(-46.0,-22.0,p.z)));
		float bank = abs(p.x - (-15.0 + sin(p.z * 0.045) * 9.0));
		float lake = length(p.xz + vec2(27.0, 41.0));
		float road = 1.0 - smoothstep(1.6, 2.6, path + (patch - 0.24) * 4.0);
		float shore = max(1.0 - smoothstep(4.8, 7.2, bank), 1.0 - smoothstep(18.5, 22.5, lake));
		col = mix(grass * mix(0.78, 1.23, smoothstep(0.12, 0.37, patch)), dirt, max(road, shore));
		float cliff = max(smoothstep(0.30, 0.68, 1.0 - abs(n.y)), smoothstep(15.5, 23.0, p.y));
		col = mix(col, texture(rock_tex, wall / 4.0).rgb, cliff);
		vec2 courtyard = abs(p.xz - vec2(22.0, -59.0));
		float paved = (1.0 - step(13.4, courtyard.x)) * (1.0 - step(13.9, courtyard.y));
		col = mix(col, texture(paving_tex, p.xz / 3.2).rgb, paved);
	} else if (kind == 1) {
		col = texture(leaf_tex, UV * vec2(2.0, 1.4)).rgb * COLOR.rgb;
	} else if (kind == 2) {
		col = texture(bark_tex, wall / vec2(1.9, 3.8)).rgb * COLOR.rgb;
	} else if (kind == 3) {
		col = texture(stone_tex, wall / vec2(3.2, 2.5)).rgb * COLOR.rgb;
	} else if (kind == 4) {
		col = texture(grass_tex, UV * 1.4).rgb * COLOR.rgb * mix(0.70, 1.26, clamp(UV.y, 0.0, 1.0));
	} else {
		col = texture(rock_tex, wall / 2.4).rgb * COLOR.rgb;
	}
	ALBEDO = clamp(col * tint.rgb, vec3(0.0), vec3(1.0));
	ROUGHNESS = 1.0;
}
