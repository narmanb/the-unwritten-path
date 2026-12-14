shader_type spatial;
render_mode unshaded, fog_disabled, cull_disabled, depth_test_disabled, depth_draw_never;

uniform sampler2D scene_color : hint_screen_texture, filter_linear, repeat_disable;
uniform sampler2D scene_depth : hint_depth_texture, filter_nearest, repeat_disable;
uniform int preset = 1;

void vertex() {
	POSITION = vec4(VERTEX.xy, 1.0, 1.0);
}
float luminance(vec3 c) {
	return dot(c, vec3(0.2126, 0.7152, 0.0722));
}
float depth_weight(float center, float neighbor) {
	float relative = abs(center-neighbor)/max(max(center,neighbor)+0.000257,0.00001);
	return 1.0-smoothstep(0.085,0.31,relative);
}
float sample_weight(vec3 c, vec3 center, float z, float nz, float limit) {
	vec3 delta = c-center;
	return depth_weight(z,nz)/(1.0+dot(delta,delta)*limit);
}
vec4 region(vec3 c, vec3 a, vec3 b, vec3 k, float wa, float wb, float wk) {
	float total = 1.0+wa+wb+wk;
	vec3 avg = (c+a*wa+b*wb+k*wk)/total;
	float variance = (dot(c-avg,c-avg)+dot(a-avg,a-avg)*wa+
		dot(b-avg,b-avg)*wb+dot(k-avg,k-avg)*wk)/total;
	float confidence = (wa+wb+wk)/3.0;
	return vec4(avg,confidence*confidence/(0.006+variance));
}
void fragment() {
	vec2 uv = SCREEN_UV;
	vec2 texel = 1.0/VIEWPORT_SIZE;
	vec3 center = texture(scene_color,uv).rgb;
	float z = texture(scene_depth,uv).r;
	// Godot 4.3 Compatibility uses OpenGL NDC and reversed depth.
	vec4 view_pos = INV_PROJECTION_MATRIX*vec4(uv*2.0-1.0,z*2.0-1.0,1.0);
	float distance_m = abs(view_pos.z/max(abs(view_pos.w),0.000001));
	float foreground = 1.0-smoothstep(6.0,55.0,distance_m);
	bool strong = preset == 2;
	float radius = (strong?3.0:1.95)*mix(0.84,1.44,foreground);
	vec2 step_uv = max(texel*0.95,vec2(VIEWPORT_SIZE.y/VIEWPORT_SIZE.x,1.0)*(radius/240.0));
	// Small fixed brush groupings, no hard grid or time-dependent noise.
	vec2 grid = vec2(VIEWPORT_SIZE.x/VIEWPORT_SIZE.y,1.0)*(strong?280.0:380.0);
	vec2 anchor = (floor(uv*grid)+0.5)/grid;
	vec2 drift = (anchor-uv)*(strong?0.42:0.23)*smoothstep(180.0,480.0,VIEWPORT_SIZE.y);
	vec2 h = vec2(step_uv.x,step_uv.y*0.18);
	vec2 v = vec2(-step_uv.x*0.18,step_uv.y*0.88);
	vec2 l_uv = uv-h+drift;
	vec2 r_uv = uv+h+drift;
	vec2 u_uv = uv-v+drift;
	vec2 b_uv = uv+v+drift;
	vec2 lu_uv = uv-h-v+drift;
	vec2 ru_uv = uv+h-v+drift;
	vec2 lb_uv = uv-h+v+drift;
	vec2 rb_uv = uv+h+v+drift;
	vec3 l = texture(scene_color,l_uv).rgb;
	vec3 r = texture(scene_color,r_uv).rgb;
	vec3 u = texture(scene_color,u_uv).rgb;
	vec3 b = texture(scene_color,b_uv).rgb;
	vec3 lu = texture(scene_color,lu_uv).rgb;
	vec3 ru = texture(scene_color,ru_uv).rgb;
	vec3 lb = texture(scene_color,lb_uv).rgb;
	vec3 rb = texture(scene_color,rb_uv).rgb;
	float limit = strong?12.0:20.0;
	float wl = sample_weight(l,center,z,texture(scene_depth,l_uv).r,limit);
	float wr = sample_weight(r,center,z,texture(scene_depth,r_uv).r,limit);
	float wu = sample_weight(u,center,z,texture(scene_depth,u_uv).r,limit);
	float wb = sample_weight(b,center,z,texture(scene_depth,b_uv).r,limit);
	float wlu = sample_weight(lu,center,z,texture(scene_depth,lu_uv).r,limit);
	float wru = sample_weight(ru,center,z,texture(scene_depth,ru_uv).r,limit);
	float wlb = sample_weight(lb,center,z,texture(scene_depth,lb_uv).r,limit);
	float wrb = sample_weight(rb,center,z,texture(scene_depth,rb_uv).r,limit);
	vec4 a = region(center,l,u,lu,wl,wu,wlu);
	vec4 c = region(center,r,u,ru,wr,wu,wru);
	vec4 e = region(center,l,b,lb,wl,wb,wlb);
	vec4 f = region(center,r,b,rb,wr,wb,wrb);
	vec4 scores = vec4(a.a,c.a,e.a,f.a);
	scores *= scores;
	float total = dot(scores,vec4(1.0));
	vec3 clustered = (a.rgb*scores.x+c.rgb*scores.y+e.rgb*scores.z+f.rgb*scores.w+center*0.001)/(total+0.001);
	float support = clamp((wl+wr+wu+wb+wlu+wru+wlb+wrb)/4.0,0.0,1.0);
	float strength = (strong?0.91:0.74)*mix(0.84,1.0,foreground);
	strength *= mix(0.64,1.0,smoothstep(144.0,420.0,VIEWPORT_SIZE.y));
	vec3 painted = mix(center,clustered,strength*support);
	float lum = luminance(painted);
	float levels = strong?12.0:19.0;
	float snapped = floor(lum*levels+0.5)/levels;
	painted += vec3((snapped-lum)*(strong?0.50:0.28)*support);
	ALBEDO = clamp(painted,vec3(0.0),vec3(1.0));
	ALPHA = 1.0;
}
