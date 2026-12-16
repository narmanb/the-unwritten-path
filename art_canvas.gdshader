shader_type canvas_item;
render_mode unshaded;
uniform sampler2D world_image : filter_nearest, repeat_disable;
uniform int preset = 1;
uniform bool van_gogh = false;
uniform float camera_pitch = -0.08;
uniform float vertical_fov = 1.3439;

vec3 read_color(vec2 uv, vec2 texel) {
	vec2 p = (floor(clamp(uv,vec2(0.0),vec2(0.99999))/texel)+0.5)*texel;
	return texture(world_image,p).rgb;
}
float affinity(vec3 a,vec3 b,float k){
	vec3 delta=a-b;
	return 1.0/(1.0+k*dot(delta,delta));
}
vec3 cell_color(vec2 uv,vec2 texel,float rows,vec3 center){
	float height=min(rows,1.0/texel.y);
	vec2 grid=vec2(texel.y/texel.x,1.0)*height;
	vec2 p=(floor(uv*grid)+0.5)/grid;
	vec2 q=0.25/grid;
	vec3 a=read_color(p-q,texel);
	vec3 b=read_color(p+vec2(q.x,-q.y),texel);
	vec3 c=read_color(p+vec2(-q.x,q.y),texel);
	vec3 d=read_color(p+q,texel);
	float wa=affinity(a,center,8.0);
	float wb=affinity(b,center,8.0);
	float wc=affinity(c,center,8.0);
	float wd=affinity(d,center,8.0);
	return (a*wa+b*wb+c*wc+d*wd)/(wa+wb+wc+wd);
}
void fragment(){
	vec2 texel=TEXTURE_PIXEL_SIZE;
	vec2 uv=(floor(UV/texel)+0.5)*texel;
	vec3 center=read_color(uv,texel);
	vec3 result=center;
	if(preset==8){
		// Deliberately independent of scene depth and source color.
		result=mix(vec3(1.0,0.0,0.65),vec3(0.0,0.95,1.0),step(0.5,UV.x));
		if(UV.y<0.12){result=vec3(mod(floor(UV.x*24.0)+floor(UV.y*40.0),2.0));}
	}else if(preset>=1 && preset<=4){
		// Color-only canvas fallback. Estimate ground proximity from the
		// viewing ray; this is not a scene-depth buffer.
		float ray_y=sin(camera_pitch)-(uv.y-0.5)*2.0*tan(vertical_fov*0.5)*cos(camera_pitch);
		float estimated_distance=1.62/max(-ray_y,0.001);
		float near_weight=1.0-smoothstep(3.0,24.0,estimated_distance);
		float radius=preset==1?1.1:(preset==2?1.8:mix(1.4,3.4,near_weight));
		vec2 step_uv=max(texel,vec2(texel.y/texel.x,1.0)*(radius/240.0));
		vec3 l=read_color(uv-vec2(step_uv.x,0.0),texel);
		vec3 r=read_color(uv+vec2(step_uv.x,0.0),texel);
		vec3 u=read_color(uv-vec2(0.0,step_uv.y),texel);
		vec3 b=read_color(uv+vec2(0.0,step_uv.y),texel);
		float k=preset==1?24.0:(preset==2?14.0:8.0);
		float wl=affinity(l,center,k),wr=affinity(r,center,k),wu=affinity(u,center,k),wb=affinity(b,center,k);
		vec3 avg=(center+l*wl+r*wr+u*wu+b*wb)/(1.0+wl+wr+wu+wb);
		float strength=preset==1?0.40:(preset==2?0.70:mix(0.50,0.87,near_weight));
		result=mix(center,avg,strength);
		if(preset==4){
			vec3 c72=cell_color(uv,texel,72.0,center);
			vec3 c120=cell_color(uv,texel,120.0,center);
			vec3 coarse=mix(c120,c72,near_weight);
			result=mix(result,coarse,near_weight*0.90);
		}
		float lum=dot(result,vec3(.2126,.7152,.0722));
		float levels=preset==1?22.0:(preset==2?15.0:12.0);
		float target=mix(lum,floor(lum*levels+0.5)/levels,0.36);
		result*=clamp(target/max(lum,.001),.82,1.15);
	}
	if(van_gogh){
		// Van Gogh colour logic: richer colour, shadows pushed toward
		// ultramarine/violet, light toward chrome yellow and orange.
		float lum=dot(result,vec3(.2126,.7152,.0722));
		vec3 c=mix(vec3(lum),result,1.35);
		float shade=1.0-smoothstep(0.12,0.50,lum);
		float light=smoothstep(0.42,0.85,lum);
		c=mix(c,c*vec3(0.78,0.86,1.22)+vec3(0.02,0.01,0.06),shade*0.75);
		c=mix(c,c*vec3(1.12,1.04,0.80)+vec3(0.04,0.03,0.0),light*0.60);
		c=(c-0.5)*1.08+0.5;
		result=c;
	}
	COLOR=vec4(clamp(result,vec3(0.0),vec3(1.0)),1.0);
}
