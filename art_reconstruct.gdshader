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
float depth_weight(float center, float neighbor, float tolerance) {
	float relative = abs(center-neighbor)/max(max(center,neighbor)+0.000257,0.00001);
	return 1.0-smoothstep(0.085*tolerance,0.31*tolerance,relative);
}
float sample_weight(vec3 c, vec3 center, float z, float nz, float limit, float tolerance) {
	vec3 delta = c-center;
	return depth_weight(z,nz,tolerance)/(1.0+dot(delta,delta)*limit);
}
vec4 region(vec3 c, vec3 a, vec3 b, vec3 k, float wa, float wb, float wk) {
	float total = 1.0+wa+wb+wk;
	vec3 avg = (c+a*wa+b*wb+k*wk)/total;
	float variance = (dot(c-avg,c-avg)+dot(a-avg,a-avg)*wa+
		dot(b-avg,b-avg)*wb+dot(k-avg,k-avg)*wk)/total;
	float confidence = (wa+wb+wk)/3.0;
	return vec4(avg,confidence*confidence/(0.006+variance));
}
// Reconstruct one fixed virtual pixel cell with four subpixel samples.
 // The depth gate excludes samples across an occlusion edge.
vec3 cell_paint(vec2 uv, float rows, vec3 center, float z, vec2 viewport_size) {
	vec2 grid = vec2(viewport_size.x / viewport_size.y, 1.0) * min(rows,viewport_size.y);
	vec2 p = (floor(uv*grid)+0.5)/grid;
	vec2 quarter = 0.25/grid;
	vec2 a_uv = p+vec2(-quarter.x,-quarter.y);
	vec2 b_uv = p+vec2(quarter.x,-quarter.y);
	vec2 c_uv = p+vec2(-quarter.x,quarter.y);
	vec2 d_uv = p+quarter;
	vec3 a = texture(scene_color,a_uv).rgb;
	vec3 b = texture(scene_color,b_uv).rgb;
	vec3 c = texture(scene_color,c_uv).rgb;
	vec3 d = texture(scene_color,d_uv).rgb;
	float wa = depth_weight(z,texture(scene_depth,a_uv).r,1.1);
	float wb = depth_weight(z,texture(scene_depth,b_uv).r,1.1);
	float wc = depth_weight(z,texture(scene_depth,c_uv).r,1.1);
	float wd = depth_weight(z,texture(scene_depth,d_uv).r,1.1);
	float total = wa+wb+wc+wd;
	vec3 average = (a*wa+b*wb+c*wc+d*wd+center*0.0001)/(total+0.0001);
	return mix(center,average,smoothstep(0.15,1.5,total));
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
	bool strong = preset >= 2;
	bool brush = preset >= 3;
	// Keep the old presets for comparison. Brushwork uses a much larger
	// footprint at walking distance, without smearing the far skyline.
	float near_paint = 1.0-smoothstep(3.0,34.0,distance_m);
	float radius = (strong?3.0:1.95)*mix(0.84,1.44,foreground);
	if (brush) {
		radius = mix(2.65,6.4,near_paint);
	}
	vec2 step_uv = max(texel*0.95,vec2(VIEWPORT_SIZE.y/VIEWPORT_SIZE.x,1.0)*(radius/240.0));
	// Small fixed brush groupings, no hard grid or time-dependent noise.
	float grid_height = brush?mix(300.0,132.0,near_paint):(strong?280.0:380.0);
	vec2 grid = vec2(VIEWPORT_SIZE.x/VIEWPORT_SIZE.y,1.0)*grid_height;
	vec2 anchor = (floor(uv*grid)+0.5)/grid;
	float drift_strength = brush?mix(0.30,0.72,near_paint):(strong?0.42:0.23);
	vec2 drift = (anchor-uv)*drift_strength*smoothstep(144.0,360.0,VIEWPORT_SIZE.y);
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
	float limit = brush?mix(14.0,5.5,near_paint):(strong?12.0:20.0);
	float tolerance = brush?mix(1.0,1.40,near_paint):1.0;
	float wl = sample_weight(l,center,z,texture(scene_depth,l_uv).r,limit,tolerance);
	float wr = sample_weight(r,center,z,texture(scene_depth,r_uv).r,limit,tolerance);
	float wu = sample_weight(u,center,z,texture(scene_depth,u_uv).r,limit,tolerance);
	float wb = sample_weight(b,center,z,texture(scene_depth,b_uv).r,limit,tolerance);
	float wlu = sample_weight(lu,center,z,texture(scene_depth,lu_uv).r,limit,tolerance);
	float wru = sample_weight(ru,center,z,texture(scene_depth,ru_uv).r,limit,tolerance);
	float wlb = sample_weight(lb,center,z,texture(scene_depth,lb_uv).r,limit,tolerance);
	float wrb = sample_weight(rb,center,z,texture(scene_depth,rb_uv).r,limit,tolerance);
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
	if (brush) {
		strength = mix(0.73,0.98,near_paint)*mix(0.80,1.0,smoothstep(144.0,360.0,VIEWPORT_SIZE.y));
		// Paint on a softly aligned screen-space grid. Limit the grouping
		// to similar colors and depth so cliff edges and trunks survive.
		vec2 brush_uv = mix(uv,anchor,0.82);
		vec3 stamp = texture(scene_color,brush_uv).rgb;
		float stamp_z = texture(scene_depth,brush_uv).r;
		float stamp_weight = sample_weight(stamp,center,z,stamp_z,limit,tolerance);
		clustered = mix(clustered,stamp,0.20*near_paint*stamp_weight);
	}
	vec3 painted = mix(center,clustered,strength*support);
	float lum = luminance(painted);
	float levels = brush?mix(17.0,10.0,near_paint):(strong?12.0:19.0);
	float snapped = floor(lum*levels+0.5)/levels;
	if (brush) {
		// Preserve chroma rather than adding white to every channel.
		float target = mix(lum,snapped,mix(0.24,0.64,near_paint)*support);
		painted *= clamp(target/max(lum,0.001),0.78,1.15);
	} else {
		painted += vec3((snapped-lum)*(strong?0.50:0.28)*support);
	}
	// Extra reconstruction only for near geometry. Blend between fixed
	// grids, never slide a single grid's frequency with camera distance.
	// At 30m the result is exactly the existing Brushwork calculation.
	if (preset >= 4 && distance_m < 30.0) {
		vec3 coarse = painted;
		if (distance_m < 10.0) {
			vec3 p72 = cell_paint(uv,72.0,center,z,VIEWPORT_SIZE);
			vec3 p96 = cell_paint(uv,96.0,center,z,VIEWPORT_SIZE);
			coarse = mix(p72,p96,smoothstep(3.0,10.0,distance_m));
		} else if (distance_m < 19.0) {
			vec3 p96 = cell_paint(uv,96.0,center,z,VIEWPORT_SIZE);
			vec3 p120 = cell_paint(uv,120.0,center,z,VIEWPORT_SIZE);
			coarse = mix(p96,p120,smoothstep(10.0,19.0,distance_m));
		} else {
			coarse = cell_paint(uv,120.0,center,z,VIEWPORT_SIZE);
		}
		// Preserve a little of the base image, rather than hard posterization.
		float blend = 0.88*(1.0-smoothstep(19.0,30.0,distance_m));
		painted = mix(painted,coarse,blend);
	}
	// Obvious diagnostic: if this is not visible, the 3D post-pass is not
	// reaching the displayed viewport. The colored world shows depth bands.
	if (preset == 8) {
		vec3 depth_color = mix(vec3(1.0,0.08,0.65),vec3(0.04,0.9,1.0),smoothstep(4.0,35.0,distance_m));
		painted = mix(center,depth_color,0.78);
		if (uv.y<0.08) {
			float check=mod(floor(uv.x*24.0)+floor(uv.y*40.0),2.0);
			painted=vec3(check);
		}
	}
	ALBEDO = clamp(painted,vec3(0.0),vec3(1.0));
	ALPHA = 1.0;
}
