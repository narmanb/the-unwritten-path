shader_type sky;
float hash(vec2 p) {
	return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453);
}
float noise2(vec2 p) {
	vec2 i = floor(p), f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	return mix(mix(hash(i), hash(i + vec2(1.0, 0.0)), f.x), mix(hash(i + vec2(0.0, 1.0)), hash(i + vec2(1.0)), f.x), f.y);
}
void sky() {
	vec3 d = normalize(EYEDIR);
	float h = max(d.y, 0.0);
	vec3 c = mix(vec3(0.58, 0.64, 0.63), vec3(0.22, 0.35, 0.49), floor(pow(h, 0.65) * 18.0) / 18.0);
	if (d.y > 0.015) {
		vec2 uv = floor(d.xz / (d.y + 0.22) * 92.0) / 92.0;
		float n = noise2(uv * 2.5) * 0.55 + noise2(uv * 6.1) * 0.28 + noise2(uv * 13.0) * 0.17;
		float mask = smoothstep(0.51, 0.68, n) * smoothstep(0.015, 0.15, d.y);
		vec3 cloud = mix(vec3(0.52, 0.58, 0.60), vec3(0.91, 0.87, 0.74), floor(smoothstep(0.53, 0.80, n) * 8.0) / 8.0);
		c = mix(c, cloud, floor(mask * 8.0) / 8.0);
	}
	float sun = dot(d, normalize(vec3(-0.65, 0.42, -0.63)));
	c += vec3(0.27, 0.19, 0.10) * pow(max(sun, 0.0), 22.0);
	c = mix(c, vec3(1.0, 0.88, 0.63), step(0.9987, sun));
	if (d.y < 0.0) { c = vec3(0.42, 0.48, 0.43); }
	COLOR = c;
}
