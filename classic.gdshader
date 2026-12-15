shader_type spatial;
render_mode unshaded, cull_disabled, fog_disabled;
uniform sampler2D atlas : source_color, filter_nearest, repeat_disable;
uniform int kind = 0;
uniform bool near_detail = false;
uniform int motion_paint = 0;
uniform sampler2D smooth_atlas : source_color, filter_linear_mipmap, repeat_disable;
uniform vec4 tint : source_color = vec4(1.0);
varying highp vec3 wp;
varying highp vec3 wn;
vec3 paint(float t, vec2 uv) {
	vec2 px = (vec2(mod(t,8.0),floor(t/8.0))*64.0+floor(fract(uv)*64.0)+0.5)/512.0;
	return textureLod(atlas,px,0.0).rgb;
}
vec3 calm_paint(float t,vec2 uv,float lod){
	float margin=exp2(ceil(lod))*0.5;
	vec2 cell=clamp(fract(uv)*64.0,vec2(margin),vec2(64.0-margin));
	vec2 px=(vec2(mod(t,8.0),floor(t/8.0))*64.0+cell)/512.0;
	return textureLod(smooth_atlas,px,lod).rgb;
}
// All four fixed frequencies overlap continuously. No discrete octave
// selection, moving UV scale, or hard camera-distance cutoff.
vec4 grain_weights(float footprint){
	float target=log2(clamp(3.6/max(footprint,.001),3.5,36.0));
	vec4 delta=vec4(log2(3.5),3.0,log2(18.0),log2(36.0))-target;
	vec4 w=exp2(-.65*delta*delta);
	return w/dot(w,vec4(1.0));
}
vec3 grain_residual(float tile,vec2 uv){
	return paint(tile,uv)-calm_paint(tile,uv,3.0);
}
// Filter only terrain minification, leaving the display's pixel grid intact.
uniform int ground_sampling = 0;
vec3 terrain_sample(float tile,vec2 uv,float distance_m){
	vec3 raw_color=paint(tile,uv);
	if(kind!=0 || ground_sampling==0 || ground_sampling==3){return raw_color;}
	vec2 dx=dFdx(uv),dy=dFdy(uv);
	float ax=length(dx)*64.0,ay=length(dy)*64.0;
	float major=max(ax,ay),minor=min(ax,ay);
	float amount=smoothstep(.85,3.2,major);
	if(ground_sampling==1){
		amount*=.78*(1.0-smoothstep(12.0,48.0,distance_m));
	}
	if(amount<=.001){return raw_color;}
	// Continuous mip blending, independent of the project's nearest-mip flag.
	// Two offset samples approximate the long axis of the pixel footprint.
	float lod=clamp(log2(max(1.0,max(minor,major*.42))),0.0,4.0);
	float low=floor(lod),high=min(low+1.0,4.0);
	// Smoothly select the long direction to avoid a new abrupt axis switch.
	float axis=smoothstep(-.20,.20,(ax-ay)/max(major,.001));
	vec2 shift=mix(dy,dx,axis)*.26;
	vec3 a=mix(calm_paint(tile,uv-shift,low),calm_paint(tile,uv-shift,high),fract(lod));
	vec3 b=mix(calm_paint(tile,uv+shift,low),calm_paint(tile,uv+shift,high),fract(lod));
	return mix(raw_color,(a+b)*.5,amount);
}
void vertex(){
	wp=(MODEL_MATRIX*vec4(VERTEX,1.0)).xyz;
	wn=normalize(MODEL_NORMAL_MATRIX*NORMAL);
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

void fragment(){
	vec3 p=wp;
	vec3 n=normalize(wn);
	vec2 side=abs(n.x)>abs(n.z)?p.zy:p.xy;
	vec2 wall=abs(n.y)>0.6?p.xz:side;
	float t=0.0;
	vec2 uv=UV;
	float shade=1.0;
	vec3 c=vec3(1.0);
	if(kind==0){
		// HTML terrain rule adapted to the newer, unchanged valley geography.
		uv=p.xz/5.0;
		float patch=paint(0.0,p.xz/22.0+vec2(.31,.17)).r;
		float path=abs(p.x-mix(17.0+sin(p.z*.052)*6.0,22.0,1.0-smoothstep(-46.0,-22.0,p.z)));
		float bank=abs(p.x-(-15.0+sin(p.z*.045)*9.0));
		float lake=length(p.xz+vec2(27.0,41.0));
		t=patch>.29?12.0:0.0;
		if(abs(n.y)<.72||p.y>21.0){t=2.0;}
		if(path<2.1+patch*1.1||bank<5.9||lake<20.0){t=1.0;}
		if(abs(p.x-22.0)<13.4&&abs(p.z+59.0)<13.9){t=7.0;uv=p.xz/3.2;}
		vec3 face=normalize(cross(dFdx(p),dFdy(p)));
		if(face.y>0.0){face=-face;}
		shade=clamp(.75+.4*(abs(face.y)*.8+face.x*.4-face.z*.4),.55,1.2)*(.88+patch*.48);
	}else if(kind==1||kind==6){
		t=kind==6?6.0:5.0;
		shade=1.12;
		c=COLOR.rgb;
	}else if(kind==2){
		t=4.0;
		uv=wall/vec2(2.2,3.0);
		shade=.80+.25*n.x-.11*n.z;
	}else if(kind==3||kind==7){
		t=kind==7?10.0:3.0;
		uv=wall/3.0;
		shade=abs(n.y)>.6?1.12:(abs(n.x)>abs(n.z)?(n.x>0.0?.68:.90):(n.z>0.0?1.0:.76));
	}else if(kind==4){
		t=6.0;
		c=COLOR.rgb;
		shade=1.05;
	}else if(kind==5||kind==8){
		t=kind==8?11.0:2.0;
		uv=kind==8?UV:wall/3.0;
		c=COLOR.rgb;
	}else if(kind==9){
		t=8.0;
		c=COLOR.rgb;
	}
	float d=length(p-INV_VIEW_MATRIX[3].xyz);
	vec3 pigment=terrain_sample(t,uv,d);
	float footprint=max(max((abs(dFdx(uv))+abs(dFdy(uv))).x,(abs(dFdx(uv))+abs(dFdy(uv))).y)*64.0,.001);
	if(near_detail && kind!=8){
		vec3 fine=terrain_sample(t,uv*3.5+vec2(.27,.41),d);
		pigment=mix(pigment,fine,.68*(1.0-smoothstep(8.0,26.0,d)));
	}
	if((motion_paint==1 || motion_paint==2) && d<58.0 && kind!=8){
		float target=clamp(3.6/footprint,3.5,36.0);
		float low=target<8.0?3.5:(target<18.0?8.0:18.0);
		float high=target<8.0?8.0:(target<18.0?18.0:36.0);
		float blend=smoothstep(low,high,target);
		vec3 fine=mix(terrain_sample(t,uv*low+vec2(.27,.41),d),terrain_sample(t,uv*high+vec2(.27,.41),d),blend);
		vec3 mean=mix(calm_paint(t,uv*low+vec2(.27,.41),3.0),calm_paint(t,uv*high+vec2(.27,.41),3.0),blend);
		vec3 base_mean=calm_paint(t,uv,3.0);
		vec3 weights=vec3(.2126,.7152,.0722);
		fine*=clamp(dot(base_mean,weights)/max(dot(mean,weights),.06),.65,1.40);
		pigment=mix(pigment,fine,.89*(1.0-smoothstep(9.0,58.0,d)));
	}
	if(motion_paint==3 && d<62.0 && kind!=8){
		float fp=footprint;
		if(kind==0){fp=max(length(dFdx(p)),length(dFdy(p)))*64.0/(t==7.0?3.2:5.0);}
		vec4 w=grain_weights(fp);
		vec3 g0=(terrain_sample(t,uv*3.5+vec2(.27,.41),d)-calm_paint(t,uv*3.5+vec2(.27,.41),3.0));
		vec3 g1=(terrain_sample(t,uv*8.0+vec2(.61,.18),d)-calm_paint(t,uv*8.0+vec2(.61,.18),3.0));
		vec3 g2=(terrain_sample(t,uv*18.0+vec2(.16,.73),d)-calm_paint(t,uv*18.0+vec2(.16,.73),3.0));
		vec3 g3=(terrain_sample(t,uv*36.0+vec2(.42,.29),d)-calm_paint(t,uv*36.0+vec2(.42,.29),3.0));
		vec3 grain=(g0*w.x+g1*w.y+g2*w.z+g3*w.w)*min(1.65,inversesqrt(dot(w,w)));
		vec3 mean=calm_paint(t,uv,3.0);
		vec3 layered=mean+(pigment-mean)*.38+grain*1.45;
		pigment=mix(pigment,clamp(layered,vec3(0.0),vec3(1.0)),.92*(1.0-smoothstep(7.0,62.0,d)));
	}
	if(motion_paint==4){
		vec2 u1=uv*5.7+vec2(.27,.41);
		vec2 u2=vec2(uv.x*.86-uv.y*.51,uv.x*.51+uv.y*.86)*13.3+vec2(.61,.18);
		pigment=mix(pigment,mix(paint(t,u1),paint(t,u2),.32),.72);
	}
	if (motion_paint == 5) {
		vec2 w = irregular_warp(uv);
		vec2 u1 = irregular_uv_a(uv, w);
		vec2 u2 = irregular_uv_b(uv, w);
		vec3 fine = mix(paint(t, u1), paint(t, u2), 0.32);
		pigment = mix(pigment, fine, 0.72);
	}
	if(motion_paint==2 && d>26.0){
		float lod=clamp(log2(max(footprint,1.0))+.25,0.0,3.0);
		pigment=mix(pigment,calm_paint(t,uv,lod),.90*smoothstep(26.0,48.0,d));
	}
	c=pigment*c*shade*tint.rgb;
	float fog=clamp(1.0-exp(-d*(kind==8?.0079:.0105)),0.0,.91);
	vec3 haze=mix(vec3(.35,.42,.48),vec3(.53,.58,.57),clamp((p.y+2.0)/38.0,0.0,1.0));
	// Only the distance gets cooler; the existing foreground colors stay intact.
	haze=mix(haze,vec3(.43,.49,.56),smoothstep(38.0,220.0,d)*.68);
	ALBEDO=clamp(mix(c,haze,fog),vec3(0.0),vec3(1.0));
	if(kind==0 && ground_sampling==3){ALBEDO=vec3(.32,.40,.27);}
}
