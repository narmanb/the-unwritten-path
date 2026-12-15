shader_type spatial;
render_mode diffuse_lambert, specular_disabled;
uniform int kind = 0;
uniform bool near_detail = false;
uniform int motion_paint = 0;
uniform int ground_sampling = 0;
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
vec3 ink(int material_id,vec2 uv,float lod){
	if(material_id==1){return textureLod(dirt_tex,uv,lod).rgb;}
	if(material_id==2){return textureLod(rock_tex,uv,lod).rgb;}
	if(material_id==3){return textureLod(stone_tex,uv,lod).rgb;}
	if(material_id==4){return textureLod(bark_tex,uv,lod).rgb;}
	if(material_id==5){return textureLod(leaf_tex,uv,lod).rgb;}
	if(material_id==6){return textureLod(paving_tex,uv,lod).rgb;}
	return textureLod(grass_tex,uv,lod).rgb;
}
// All four fixed frequencies overlap continuously. No discrete octave
// selection, moving UV scale, or hard camera-distance cutoff.
vec4 grain_weights(float footprint){
	float target=log2(clamp(3.6/max(footprint,.001),3.5,36.0));
	vec4 delta=vec4(log2(3.5),3.0,log2(18.0),log2(36.0))-target;
	vec4 w=exp2(-.65*delta*delta);
	return w/dot(w,vec4(1.0));
}
vec3 grain_residual(int tile,vec2 uv){
	vec3 mean=ink(tile,uv,3.0);
	return clamp((ink(tile,uv,0.0)-mean)/max(mean,vec3(.12)),vec3(-.60),vec3(.60));
}
vec3 terrain_sample(int tile,vec2 uv,float distance_m,vec3 raw_color){
	if(kind!=0 || ground_sampling==0 || ground_sampling==3){return raw_color;}
	vec2 dx=dFdx(uv),dy=dFdy(uv);
	float ax=length(dx)*64.0,ay=length(dy)*64.0;
	float major=max(ax,ay),minor=min(ax,ay);
	float amount=smoothstep(.85,3.2,major);
	if(ground_sampling==1){amount*=.78*(1.0-smoothstep(12.0,48.0,distance_m));}
	if(amount<=.001){return raw_color;}
	float lod=clamp(log2(max(1.0,max(minor,major*.42))),0.0,4.0);
	float low=floor(lod),high=min(low+1.0,4.0);
	float axis=smoothstep(-.20,.20,(ax-ay)/max(major,.001));
	vec2 shift=mix(dy,dx,axis)*.26;
	vec3 a=mix(ink(tile,uv-shift,low),ink(tile,uv-shift,high),fract(lod));
	vec3 b=mix(ink(tile,uv+shift,low),ink(tile,uv+shift,high),fract(lod));
	return mix(raw_color,(a+b)*.5,amount);
}
void vertex() {
	wp = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	wn = normalize(MODEL_NORMAL_MATRIX * NORMAL);
}
// Fixed, continuous, aperiodic-ish warp: no frame or camera dependency.
// Multiple oblique frequencies reduce repeating alignment cheaply.
vec2 irregular_warp(vec2 q) {
    vec2 a = vec2(
        sin(dot(q, vec2(1.73, 0.91)) + 0.4),
        sin(dot(q, vec2(-0.83, 1.49)) + 2.2)
    );
    vec2 b = vec2(
        sin(dot(q, vec2(3.17, -2.11)) + 1.7),
        sin(dot(q, vec2(2.39, 3.43)) + 0.8)
    );
    return a * 0.34 + b * 0.13;
}

vec2 rotate_grain(vec2 q, vec2 cs) {
    return vec2(cs.x * q.x - cs.y * q.y,
                cs.y * q.x + cs.x * q.y);
}

// q is the existing material coordinate. Warps use fixed frequencies.
vec2 irregular_uv_a(vec2 q, vec2 w) {
    return rotate_grain(q * 5.7, vec2(0.9781, 0.2079))
           + w + vec2(0.27, 0.41);
}

vec2 irregular_uv_b(vec2 q, vec2 w) {
    return rotate_grain(q * 13.3, vec2(0.7880, 0.6157))
           + rotate_grain(w, vec2(0.7071, 0.7071)) * 1.3
           + vec2(0.61, 0.18);
}

void fragment() {
	vec3 p = wp;
	vec3 n = normalize(wn);
	vec2 side = abs(n.x) > abs(n.z) ? p.zy : p.xy;
	vec2 wall = abs(n.y) > 0.60 ? p.xz : side;
	vec3 col;
	float d=length(p-INV_VIEW_MATRIX[3].xyz);
	int art_tile=0;
	vec2 art_uv=p.xz/4.5;
	if (kind == 0) {
		vec2 uv = p.xz / 4.5;
		vec3 grass = terrain_sample(0,uv,d,texture(grass_tex,uv).rgb);
		vec3 dirt = terrain_sample(1,uv,d,texture(dirt_tex,uv).rgb);
		float patch = texture(grass_tex, p.xz / 21.0 + vec2(0.31, 0.17)).r;
		float path = abs(p.x - mix(17.0 + sin(p.z * 0.052) * 6.0,22.0,1.0-smoothstep(-46.0,-22.0,p.z)));
		float bank = abs(p.x - (-15.0 + sin(p.z * 0.045) * 9.0));
		float lake = length(p.xz + vec2(27.0, 41.0));
		float road = 1.0 - smoothstep(1.6, 2.6, path + (patch - 0.24) * 4.0);
		float shore = max(1.0 - smoothstep(4.8, 7.2, bank), 1.0 - smoothstep(18.5, 22.5, lake));
		col = mix(grass * mix(0.78, 1.23, smoothstep(0.12, 0.37, patch)), dirt, max(road, shore));
		float cliff = max(smoothstep(0.30, 0.68, 1.0 - abs(n.y)), smoothstep(15.5, 23.0, p.y));
		col = mix(col, terrain_sample(2,wall/4.0,d,texture(rock_tex,wall/4.0).rgb), cliff);
		vec2 courtyard = abs(p.xz - vec2(22.0, -59.0));
		float paved = (1.0 - step(13.4, courtyard.x)) * (1.0 - step(13.9, courtyard.y));
		col = mix(col, terrain_sample(6,p.xz/3.2,d,texture(paving_tex,p.xz/3.2).rgb), paved);
		if(max(road,shore)>.5){art_tile=1;}
		if(cliff>.5){art_tile=2;art_uv=wall/4.0;}
		if(paved>.5){art_tile=6;art_uv=p.xz/3.2;}
	} else if (kind == 1) {
		art_tile=5;art_uv=UV*vec2(2.0,1.4);
		col = texture(leaf_tex, art_uv).rgb * COLOR.rgb;
	} else if (kind == 2) {
		art_tile=4;art_uv=wall/vec2(1.9,3.8);
		col = texture(bark_tex, art_uv).rgb * COLOR.rgb;
	} else if (kind == 3) {
		art_tile=3;art_uv=wall/vec2(3.2,2.5);
		col = texture(stone_tex, art_uv).rgb * COLOR.rgb;
	} else if (kind == 4) {
		art_uv=UV*1.4;
		col = texture(grass_tex, art_uv).rgb * COLOR.rgb * mix(0.70, 1.26, clamp(UV.y, 0.0, 1.0));
	} else {
		art_tile=2;art_uv=wall/2.4;
		col = texture(rock_tex, art_uv).rgb * COLOR.rgb;
	}
	vec2 fp=abs(dFdx(art_uv))+abs(dFdy(art_uv));
	float footprint=max(max(fp.x,fp.y)*64.0,.001);
	if(near_detail && motion_paint!=3 && d<58.0){
		float target=motion_paint>0?clamp(3.6/footprint,3.5,36.0):3.5;
		float lo=target<8.0?3.5:(target<18.0?8.0:18.0);
		float hi=target<8.0?8.0:(target<18.0?18.0:36.0);
		float a=smoothstep(lo,hi,target);
		vec2 u1=art_uv*lo+vec2(.27,.41);
		vec2 u2=art_uv*hi+vec2(.27,.41);
		vec3 detail=mix(terrain_sample(art_tile,u1,d,ink(art_tile,u1,0.0)),terrain_sample(art_tile,u2,d,ink(art_tile,u2,0.0)),a);
		vec3 mean=mix(ink(art_tile,u1,3.0),ink(art_tile,u2,3.0),a);
		vec3 factor=clamp(detail/max(mean,vec3(.08)),vec3(.60),vec3(1.45));
		float weight=motion_paint>0?.83*(1.0-smoothstep(9.0,58.0,d)):.68*(1.0-smoothstep(8.0,26.0,d));
		col*=mix(vec3(1.0),factor,weight);
	}
	if(motion_paint==3 && d<62.0){
		float footprint_stable=footprint;
		if(kind==0){footprint_stable=max(length(dFdx(p)),length(dFdy(p)))*64.0/4.5;}
		vec4 w=grain_weights(footprint_stable);
		vec2 grain_uv0=art_uv*3.5+vec2(.27,.41);
		vec3 grain_mean0=ink(art_tile,grain_uv0,3.0);
		vec3 g0=clamp((terrain_sample(art_tile,grain_uv0,d,ink(art_tile,grain_uv0,0.0))-grain_mean0)/max(grain_mean0,vec3(.12)),vec3(-.60),vec3(.60));
		vec2 grain_uv1=art_uv*8.0+vec2(.61,.18);
		vec3 grain_mean1=ink(art_tile,grain_uv1,3.0);
		vec3 g1=clamp((terrain_sample(art_tile,grain_uv1,d,ink(art_tile,grain_uv1,0.0))-grain_mean1)/max(grain_mean1,vec3(.12)),vec3(-.60),vec3(.60));
		vec2 grain_uv2=art_uv*18.0+vec2(.16,.73);
		vec3 grain_mean2=ink(art_tile,grain_uv2,3.0);
		vec3 g2=clamp((terrain_sample(art_tile,grain_uv2,d,ink(art_tile,grain_uv2,0.0))-grain_mean2)/max(grain_mean2,vec3(.12)),vec3(-.60),vec3(.60));
		vec2 grain_uv3=art_uv*36.0+vec2(.42,.29);
		vec3 grain_mean3=ink(art_tile,grain_uv3,3.0);
		vec3 g3=clamp((terrain_sample(art_tile,grain_uv3,d,ink(art_tile,grain_uv3,0.0))-grain_mean3)/max(grain_mean3,vec3(.12)),vec3(-.60),vec3(.60));
		vec3 grain=(g0*w.x+g1*w.y+g2*w.z+g3*w.w)*min(1.65,inversesqrt(dot(w,w)));
		col*=clamp(vec3(1.0)+grain*1.3*(1.0-smoothstep(7.0,62.0,d)),vec3(.55),vec3(1.45));
	}
	if(motion_paint==4){
		vec2 u1=art_uv*5.7+vec2(.27,.41);
		vec2 u2=vec2(art_uv.x*.86-art_uv.y*.51,art_uv.x*.51+art_uv.y*.86)*13.3+vec2(.61,.18);
		vec3 fine=mix(ink(art_tile,u1,0.0),ink(art_tile,u2,0.0),.32);
		vec3 mean=mix(ink(art_tile,u1,4.0),ink(art_tile,u2,4.0),.32);
		vec3 factor=clamp(fine/max(mean,vec3(.08)),vec3(.55),vec3(1.50));
		col*=mix(vec3(1.0),factor,.82);
	}
	if (motion_paint == 5) {
		vec2 w = irregular_warp(art_uv);
		vec2 u1 = irregular_uv_a(art_uv, w);
		vec2 u2 = irregular_uv_b(art_uv, w);
		vec3 fine = mix(ink(art_tile, u1, 0.0),
		                ink(art_tile, u2, 0.0), 0.32);
		vec3 mean = mix(ink(art_tile, u1, 4.0),
		                ink(art_tile, u2, 4.0), 0.32);
		vec3 factor = clamp(fine / max(mean, vec3(0.08)),
		                    vec3(0.55), vec3(1.50));
		col *= mix(vec3(1.0), factor, 0.82);
	}
	if(motion_paint==2 && d>26.0){
		float lod=clamp(log2(max(footprint,1.0)),0.0,3.0);
		vec3 before=ink(art_tile,art_uv,lod);
		vec3 after=ink(art_tile,art_uv,min(lod+1.0,4.0));
		vec3 factor=clamp(after/max(before,vec3(.08)),vec3(.70),vec3(1.30));
		col*=mix(vec3(1.0),factor,.65*smoothstep(26.0,48.0,d));
	}
	ALBEDO = clamp(col * tint.rgb, vec3(0.0), vec3(1.0));
	ROUGHNESS = 1.0;
	if(kind==0 && ground_sampling==3){ALBEDO=vec3(0.0);EMISSION=vec3(.32,.40,.27);}
}
