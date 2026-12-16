shader_type spatial;
render_mode unshaded, cull_disabled, fog_disabled;
uniform sampler2D atlas : source_color, filter_nearest, repeat_disable;
uniform sampler2D canopy : filter_linear, repeat_disable;
uniform int kind = 0;
uniform bool near_detail = false;
uniform int motion_paint = 0;
uniform sampler2D smooth_atlas : source_color, filter_linear_mipmap, repeat_disable;
// Astra investigation ladder. 0 = untouched artwork. Other values are
// diagnostic isolation views only and are never the default.
uniform int astra_diag = 0;
// Grain motion (Astra). 0 = Native: every pixel samples its own centre, as
// before. 1 = Even: each screen pixel keeps a fixed, never-changing offset of
// its sample point inside its own footprint, applied only to layers that are
// minified there. Stills keep the same statistics; in motion the rows whose
// walking flow is a whole number of pixels stop re-sampling identical points,
// so calm and scintillating stripes no longer alternate.
// 1 uses an interleaved-gradient pattern. Its offsets differ by nearly the
// same amount between rows 1, 2 or 3 apart, so weaker calm stripes return at
// shifted flows. 2 = Even 2: independent hashed offsets per pixel, with no
// such row-to-row structure. Same offset range, gate and still statistics.
uniform int grain_motion = 0;
// Van Gogh test style: repaint each surface as world-anchored brush strokes.
uniform bool van_gogh = false;
vec2 even_offset(vec2 fc){
	if(grain_motion==2){
		vec3 p3=fract(vec3(fc.xyx)*vec3(.1031,.1030,.0973));
		p3+=dot(p3,p3.yzx+33.33);
		return fract((p3.xx+p3.yz)*p3.zy)-.5;
	}
	float a=fract(52.9829189*fract(dot(fc,vec2(.06711056,.00583715))));
	float b=fract(52.9829189*fract(dot(fc.yx+vec2(5.0,11.0),vec2(.06711056,.00583715))));
	return vec2(a,b)-.5;
}
float grain_gate(float texels_per_pixel){
	return smoothstep(.75,1.5,texels_per_pixel);
}
// o.xy/o.zw = per-pixel offset along screen x/y in base uv units;
// s = base texels per pixel along screen x/y. k = the layer's uv scale.
vec2 jit(vec2 u,float k,vec4 o,vec2 s){
	return u+o.xy*grain_gate(k*s.x)+o.zw*grain_gate(k*s.y);
}
varying highp vec3 wp;
varying highp vec3 wn;
vec2 vg_hash2(vec2 q){
	vec3 p3=fract(vec3(q.xyx)*vec3(.1031,.1030,.0973));
	p3+=dot(p3,p3.yzx+33.33);
	return fract((p3.xx+p3.yz)*p3.zy);
}
float vg_noise(vec2 q){
	vec2 i=floor(q),f=fract(q);
	f=f*f*(3.0-2.0*f);
	return mix(mix(vg_hash2(i).x,vg_hash2(i+vec2(1,0)).x,f.x),mix(vg_hash2(i+vec2(0,1)).x,vg_hash2(i+vec2(1)).x,f.x),f.y);
}
vec3 pigment(float tile,vec2 uv){
	vec2 px=(vec2(mod(tile,4.0),floor(tile/4.0))*128.0+floor(fract(uv)*128.0)+.5)/512.0;
	return textureLod(atlas,px,0.0).rgb;
}
// Sample within each palette tile at a controlled mip level. The inset
// prevents neighboring atlas tiles bleeding into the selected material.
vec3 calm_pigment(float tile,vec2 uv,float lod){
	float margin=exp2(ceil(lod))*0.5;
	vec2 cell=clamp(fract(uv)*128.0,vec2(margin),vec2(128.0-margin));
	vec2 px=(vec2(mod(tile,4.0),floor(tile/4.0))*128.0+cell)/512.0;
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
	return pigment(tile,uv)-calm_pigment(tile,uv,3.5);
}
// Filter only terrain minification, leaving the display's pixel grid intact.
uniform int ground_sampling = 0;
vec3 terrain_sample(float tile,vec2 uv,float distance_m){
	vec3 raw_color=pigment(tile,uv);
	if(kind!=0 || ground_sampling==0 || ground_sampling==3){return raw_color;}
	vec2 dx=dFdx(uv),dy=dFdy(uv);
	float ax=length(dx)*128.0,ay=length(dy)*128.0;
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
	vec3 a=mix(calm_pigment(tile,uv-shift,low),calm_pigment(tile,uv-shift,high),fract(lod));
	vec3 b=mix(calm_pigment(tile,uv+shift,low),calm_pigment(tile,uv+shift,high),fract(lod));
	return mix(raw_color,(a+b)*.5,amount);
}
// Van Gogh strokes on a surface. q: surface coordinates in metres;
// cell: stroke spacing in metres; base_dir: main stroke direction in q;
// swirl: how strongly a world noise field bends it. Returns the colour of the
// topmost covering stroke (rgb) and coverage (a); colour is the material's own
// local colour at the stroke centre, mapped through uv_of (q -> uv Jacobian).
vec4 vg_strokes(vec2 q,float cell,vec2 base_dir,float swirl,float tile,vec2 uv,mat2 uv_of,float lod,float level){
	vec2 g=floor(q/cell);
	float best=-1.0;
	vec4 out_c=vec4(0.0);
	for(int j=-1;j<=1;j++){
		for(int i=-1;i<=1;i++){
			vec2 cl=g+vec2(float(i),float(j));
			vec2 r=vg_hash2(cl+level*57.0);
			vec2 c=(cl+r)*cell;
			float a=(vg_noise(c*.21+level*3.1)-.5)*6.2832*swirl;
			vec2 dir=normalize(base_dir*cos(a)+vec2(-base_dir.y,base_dir.x)*sin(a));
			vec2 o=q-c;
			float along=dot(o,dir)/(cell*1.6);
			float across=dot(o,vec2(-dir.y,dir.x))/(cell*.48);
			across-=along*along*.8*(r.x-.5);
			float shape=along*along+across*across;
			if(shape<1.0&&r.y>best){
				best=r.y;
				vec3 col=calm_pigment(tile,uv+uv_of*(c-q),lod);
				float jit=vg_hash2(cl*1.7+level*13.0).x;
				col*=.86+.30*jit;
				// Each stroke leans warm (yellow/orange) or cool (blue/green).
				float tint=vg_hash2(cl*2.3+level*7.0).y;
				col*=mix(vec3(.86,.96,1.16),vec3(1.14,1.04,.80),tint);
				col*=1.0-.13*smoothstep(.55,1.0,shape);
				out_c=vec4(col,1.0);
			}
		}
	}
	return out_c;
}
void vertex(){
	wp=(MODEL_MATRIX*vec4(VERTEX,1.0)).xyz;
	wn=normalize(MODEL_NORMAL_MATRIX*NORMAL);
}
void fragment(){
	vec3 p=wp;
	vec3 n=normalize(wn);
	vec2 wall=abs(n.x)>abs(n.z)?p.zy:p.xy;
	vec2 top=p.xz;
	vec2 plane=abs(n.y)>.63?top:wall;
	float d=length(p-INV_VIEW_MATRIX[3].xyz);
	float tile=0.0;
	vec2 uv=plane/4.5;
	float tone=.95;
	vec3 instance_col=vec3(1.0);
	// Stable, world-anchored washes and broken brush strokes.
	float wash=pigment(12.0,p.xz/23.0+vec2(.13,.73)).g;
	if(kind==0){
		float path=abs(p.x-mix(17.0+sin(p.z*.052)*6.0,22.0,1.0-smoothstep(-46.0,-22.0,p.z)));
		float bank=abs(p.x-(-15.0+sin(p.z*.045)*9.0));
		float lake=length(p.xz+vec2(27.0,41.0));
		tile=wash>.49?12.0:0.0;
		uv=top/6.8;
		if(abs(n.y)<.72||p.y>21.0){tile=2.0;uv=plane/8.0;}
		if(path<1.85+wash*.95||bank<5.9||lake<20.0){tile=1.0;uv=top/5.3;}
		if(abs(p.x-22.0)<13.4&&abs(p.z+59.0)<13.9){tile=7.0;uv=top/5.0;}
		float sun=dot(n,normalize(vec3(-.52,.76,.39)));
		tone=.79+floor(clamp(sun,0.0,1.0)*4.0)*.075;
		vec2 canopy_uv=clamp((p.xz+100.0)/200.0,vec2(0.0),vec2(1.0));
		tone*=texture(canopy,canopy_uv).r;
	}else if(kind==1||kind==6){
		tile=kind==1?5.0:6.0;
		uv=vec2(plane.x*.45,plane.y*.39)+vec2(wash*.35,0.0);
		float leaf_light=clamp(.52+.34*n.y-.22*n.x+.14*n.z,0.0,1.0);
		tone=.65+floor(leaf_light*5.0)*.11;
		instance_col=mix(vec3(1.0),COLOR.rgb,.65);
	}else if(kind==2){
		tile=4.0;
		uv=vec2((p.x+p.z*.73)/1.85,p.y/4.4);
		tone=.68+floor(clamp(.52-n.x*.34+n.z*.18,0.0,1.0)*4.0)*.14;
	}else if(kind==3||kind==7){
		tile=kind==7?10.0:3.0;
		uv=kind==7?plane/4.0:plane/5.0;
		tone=abs(n.y)>.63?1.13:(abs(n.x)>abs(n.z)?(n.x>0.0?.70:.91):(n.z>0.0?1.08:.77));
	}else if(kind==4){
		tile=6.0;
		uv=vec2(UV.x*.4,UV.y*.7);
		tone=.73+floor(clamp(UV.y,0.0,1.0)*4.0)*.14;
		instance_col=mix(vec3(1.0),COLOR.rgb,.62);
	}else if(kind==5||kind==8){
		tile=kind==8?11.0:2.0;
		uv=plane/(kind==8?22.0:4.1);
		tone=.76+floor(clamp(.55+.40*n.y-.22*n.x+.10*n.z,0.0,1.0)*4.0)*.12;
		instance_col=mix(vec3(1.0),COLOR.rgb,.55);
	}else if(kind==9){
		tile=8.0;
		uv=vec2(UV.x*.7,UV.y*1.3);
		tone=.74+floor(clamp(.55+.25*n.y-.32*n.x,0.0,1.0)*4.0)*.13;
	}else if(kind==10){
		tile=4.0;
		tone=.29;
		uv=plane/3.0;
	}
	vec4 jo=vec4(0.0);
	vec2 js=vec2(0.0);
	if(grain_motion>0){
		vec2 ddx=dFdx(uv),ddy=dFdy(uv);
		vec2 e=even_offset(FRAGCOORD.xy);
		jo=vec4(ddx*e.x,ddy*e.y);
		js=vec2(length(ddx),length(ddy))*128.0;
	}
	vec3 c=terrain_sample(tile,jit(uv,1.0,jo,js),d);
	// Broad color masses remain visible at 1080p. No screen-space pixelation.
	vec3 broad=terrain_sample(tile,jit(uv,.29,jo,js)*.29+vec2(.31,.47),d);
	c=mix(c,broad,.25+smoothstep(24.0,125.0,d)*.35);
	// Optional second experiment: the coarse foreground view needs small
	// painted marks to merge. Use a fixed world-space pigment frequency;
	// fade the contribution with distance, never animate or rescale the UVs.
	if (near_detail && d<26.0 && kind!=8 && kind!=10) {
		float detail_weight=0.68*(1.0-smoothstep(8.0,26.0,d));
		vec3 fine=terrain_sample(tile,jit(uv,3.5,jo,js)*3.5+vec2(.27,.41),d);
		c=mix(c,fine,detail_weight);
	}
	// The missing close-up texture detail is a projected-size problem.
	// Select a blend of fixed world-space detail scales according to the
	// actual pixel footprint, rather than smearing the completed image.
	vec2 footprint_uv=abs(dFdx(uv))+abs(dFdy(uv));
	float footprint=max(max(footprint_uv.x,footprint_uv.y)*128.0,0.001);
	if((motion_paint==1 || motion_paint==2) && d<58.0 && kind!=8 && kind!=10){
		float target=clamp(3.6/footprint,3.5,36.0);
		vec3 detail;
		if(target<8.0){
			detail=mix(terrain_sample(tile,jit(uv,3.5,jo,js)*3.5+vec2(.27,.41),d),terrain_sample(tile,jit(uv,8.0,jo,js)*8.0+vec2(.61,.18),d),smoothstep(3.5,8.0,target));
		}else if(target<18.0){
			detail=mix(terrain_sample(tile,jit(uv,8.0,jo,js)*8.0+vec2(.61,.18),d),terrain_sample(tile,jit(uv,18.0,jo,js)*18.0+vec2(.16,.73),d),smoothstep(8.0,18.0,target));
		}else{
			detail=mix(terrain_sample(tile,jit(uv,18.0,jo,js)*18.0+vec2(.16,.73),d),terrain_sample(tile,jit(uv,36.0,jo,js)*36.0+vec2(.42,.29),d),smoothstep(18.0,36.0,target));
		}
		// Match the local average luminance of the fine pigment to the
		// underlying material so the blend cannot create a pale ring.
		vec3 reference=mix(calm_pigment(tile,uv,4.0),calm_pigment(tile,uv*.29+vec2(.31,.47),3.0),.25+smoothstep(24.0,125.0,d)*.35);
		if(near_detail){
			reference=mix(reference,calm_pigment(tile,uv*3.5+vec2(.27,.41),4.0),.68*(1.0-smoothstep(8.0,26.0,d)));
		}
		vec3 detail_mean;
		if(target<8.0){
			detail_mean=mix(calm_pigment(tile,uv*3.5+vec2(.27,.41),4.0),calm_pigment(tile,uv*8.0+vec2(.61,.18),4.0),smoothstep(3.5,8.0,target));
		}else if(target<18.0){
			detail_mean=mix(calm_pigment(tile,uv*8.0+vec2(.61,.18),4.0),calm_pigment(tile,uv*18.0+vec2(.16,.73),4.0),smoothstep(8.0,18.0,target));
		}else{
			detail_mean=mix(calm_pigment(tile,uv*18.0+vec2(.16,.73),4.0),calm_pigment(tile,uv*36.0+vec2(.42,.29),4.0),smoothstep(18.0,36.0,target));
		}
		vec3 lum_weights=vec3(.2126,.7152,.0722);
		float correction=clamp(dot(reference,lum_weights)/max(dot(detail_mean,lum_weights),.06),.65,1.40);
		detail*=mix(1.0,correction,.85);
		float weight=.89*(1.0-smoothstep(9.0,58.0,d));
		// Keep the large-scale brushwork underneath, with sharper irregular
		// marks on top; no time-varying random noise.
		c=mix(c,detail,weight);
	}
	if(motion_paint==3 && d<62.0 && kind!=8 && kind!=10){
		// Stable world-space footprints on terrain avoid sudden derivative
		// changes when its material or texture projection switches.
		float fp=footprint;
		if(kind==0){
			float tile_size=tile==0.0||tile==12.0?6.8:(tile==1.0?5.3:(tile==7.0?5.0:8.0));
			fp=max(length(dFdx(p)),length(dFdy(p)))*128.0/tile_size;
		}
		vec4 w=grain_weights(fp);
		// Remove the local mean of each layer before combining. This keeps
		// the coarse surface palette while the fine marks add contrast.
		vec3 g0=(terrain_sample(tile,uv*3.5+vec2(.27,.41),d)-calm_pigment(tile,uv*3.5+vec2(.27,.41),3.5));
		vec3 g1=(terrain_sample(tile,uv*8.0+vec2(.61,.18),d)-calm_pigment(tile,uv*8.0+vec2(.61,.18),3.5));
		vec3 g2=(terrain_sample(tile,uv*18.0+vec2(.16,.73),d)-calm_pigment(tile,uv*18.0+vec2(.16,.73),3.5));
		vec3 g3=(terrain_sample(tile,uv*36.0+vec2(.42,.29),d)-calm_pigment(tile,uv*36.0+vec2(.42,.29),3.5));
		float gain=min(1.65,inversesqrt(dot(w,w)));
		vec3 grain=(g0*w.x+g1*w.y+g2*w.z+g3*w.w)*gain;
		vec3 base_mean=mix(calm_pigment(tile,uv,3.5),calm_pigment(tile,uv*.29+vec2(.31,.47),3.0),.25+smoothstep(24.0,125.0,d)*.35);
		vec3 layered=base_mean+(c-base_mean)*.38+grain*1.45;
		// Long continuous falloff; no near-field cutoff or separate ring.
		float amount=.92*(1.0-smoothstep(7.0,62.0,d));
		c=mix(c,clamp(layered,vec3(0.0),vec3(1.0)),amount);
	}
	// Fixed Grain: stable UV frequencies and constant weights everywhere.
	// No camera distance, projected footprint, mip selection or octave swaps.
	if(motion_paint==4 && kind!=10){
		vec2 u1=jit(uv,5.7,jo,js)*5.7+vec2(.27,.41);
		vec2 uj=jit(uv,13.3,jo,js);
		vec2 u2=vec2(uj.x*.86-uj.y*.51,uj.x*.51+uj.y*.86)*13.3+vec2(.61,.18);
		vec3 fine1=pigment(tile,u1);
		vec3 fine2=pigment(tile,u2);
		vec3 fine=mix(fine1,fine2,.32);
		// Keep underlying color masses and original light/shadow.
		c=mix(c,fine,.72);
	}
	if(motion_paint==2 && d>26.0){
		float lod=clamp(log2(max(footprint,1.0))+.25,0.0,4.0);
		vec3 base_filtered=calm_pigment(tile,uv,lod);
		vec3 broad_filtered=calm_pigment(tile,uv*.29+vec2(.31,.47),max(0.0,lod-1.75));
		vec3 stable=mix(base_filtered,broad_filtered,.25+smoothstep(24.0,125.0,d)*.35);
		c=mix(c,stable,.90*smoothstep(26.0,48.0,d));
	}
	if(van_gogh && kind!=10){
		// Surface coordinates in metres and their per-pixel size.
		vec2 q=plane;
		vec2 dir=vec2(0.0,1.0);
		float swirl=.35;
		bool flat_top=abs(n.y)>.63;
		if(kind==0){
			if(flat_top){
				// Along the trail on the path, rolling swirls in the grass.
				float px=mix(17.0+sin(p.z*.052)*6.0,22.0,1.0-smoothstep(-46.0,-22.0,p.z));
				float on_path=1.0-smoothstep(1.4,3.2,abs(p.x-px));
				vec2 along_path=normalize(vec2(.312*cos(p.z*.052),1.0));
				dir=normalize(mix(vec2(1.0,.35),along_path,on_path));
				swirl=mix(.55,.12,on_path);
			}else{dir=vec2(.25,1.0);swirl=.3;}
		}else if(kind==1||kind==6){
			// Flame-like strokes rising through the foliage.
			dir=flat_top?vec2(.6,.8):vec2(.15,1.0);swirl=.45;
		}else if(kind==2){dir=vec2(0.0,1.0);swirl=.12;q=vec2((p.x+p.z*.73),p.y);}
		else if(kind==3||kind==7){dir=flat_top?vec2(1.0,.3):vec2(1.0,.08);swirl=.12;}
		else if(kind==4||kind==9){dir=vec2(0.0,1.0);swirl=.25;}
		else{dir=vec2(.8,.6);swirl=.5;}
		dir=normalize(dir);
		vec2 qx=dFdx(q),qy=dFdy(q);
		vec2 ux=dFdx(uv),uy=dFdy(uv);
		float det=qx.x*qy.y-qx.y*qy.x;
		mat2 uv_of=abs(det)>1e-9?mat2(ux,uy)*inverse(mat2(qx,qy)):mat2(0.0);
		// Strokes about five pixels apart at every distance, in power-of-two
		// world sizes blended across levels so nothing pops or shimmers.
		float mpp=max(sqrt(abs(det)),max(length(qx),length(qy))*.25);
		mpp=max(mpp,1e-4);
		float lvl=log2(mpp*4.0/.05);
		float l0=floor(lvl);
		float cell0=.05*exp2(l0);
		vec4 s0=vg_strokes(q,cell0,dir,swirl,tile,uv,uv_of,2.0,l0);
		vec4 s1=vg_strokes(q,cell0*2.0,dir,swirl,tile,uv,uv_of,2.0,l0+1.0);
		float t=fract(lvl);
		vec3 under=mix(c,calm_pigment(tile,uv,3.0),.5)*.82;
		vec3 a0=mix(under,s0.rgb,s0.a);
		vec3 a1=mix(under,s1.rgb,s1.a);
		c=mix(a0,a1,smoothstep(.2,.8,t));
	}
	c*=instance_col*tone;
	float paint_light=clamp((tone-.55)*1.8,0.0,1.0);
	c=mix(c*vec3(.76,.85,1.14),c*vec3(1.16,1.06,.82),paint_light);
	// Moss wash on the foot of stone, blended into the same paint palette.
	if(kind==3){
		float moss=(1.0-smoothstep(14.5,16.8,p.y))*smoothstep(.39,.58,wash);
		c=mix(c,pigment(0.0,plane/5.5)*tone,moss*.6);
	}
	// Preserve midground greens and rock contrast; avoid a nearly opaque pale veil.
	float far_mix=smoothstep(18.0,85.0,d);
	float density=mix(kind==8?.0068:.0090,kind==8?.0047:.0056,far_mix);
	float fog=clamp(1.0-exp(-d*density),0.0,.79);
	if(van_gogh){fog*=.55;}
	vec3 haze=mix(vec3(.32,.39,.46),vec3(.44,.48,.56),clamp((p.y+2.0)/50.0,0.0,1.0));
	haze=mix(haze,vec3(.36,.41,.53),smoothstep(30.0,220.0,d)*.68);
	ALBEDO=clamp(mix(c,haze,fog),vec3(0.0),vec3(1.0));
	if(kind==0 && ground_sampling==3){ALBEDO=vec3(.32,.40,.27);}
	// Astra diagnostic ladder: add one ingredient at a time.
	// 1 one texture, one tile, nearest; no broad layer, light, fog or grain
	// 2 = 1 + broad 0.29x layer   3 = 2 + region tile switching
	// 4 = 3 + stepped light/canopy (no fog)   6 = synthetic white-noise texels
	// 7 = 1 with mip-filtered sampling (aliasing control)
	// 8 = stepped light/canopy on a constant colour, no texture
	// 9 = texel footprint: red = log2 texels per pixel across, green = down
	if(astra_diag>0){
		float dt=tile;
		vec2 du=uv;
		if(kind==0 && astra_diag!=3 && astra_diag!=4){dt=0.0;du=top/6.8;}
		vec2 dj=du;
		if(grain_motion>0){
			vec2 e=even_offset(FRAGCOORD.xy);
			vec2 ddx=dFdx(du),ddy=dFdy(du);
			dj=jit(du,1.0,vec4(ddx*e.x,ddy*e.y),vec2(length(ddx),length(ddy))*128.0);
		}
		vec3 q=pigment(dt,dj);
		if(astra_diag>=2 && astra_diag<=4){
			q=mix(q,pigment(dt,du*.29+vec2(.31,.47)),.25+smoothstep(24.0,125.0,d)*.35);
		}
		if(astra_diag==4 || astra_diag==8){
			if(astra_diag==8){q=vec3(.46,.52,.36);}
			q*=instance_col*tone;
			float pl=clamp((tone-.55)*1.8,0.0,1.0);
			q=mix(q*vec3(.76,.85,1.14),q*vec3(1.16,1.06,.82),pl);
		}
		if(astra_diag==6){
			vec2 cell=floor(fract(dj)*128.0);
			float h=fract(sin(dot(cell,vec2(12.9898,78.233))+dt*7.13)*43758.5453);
			q=vec3(.18)+vec3(.62,.58,.50)*h;
		}
		if(astra_diag==7){
			vec2 base=(vec2(mod(dt,4.0),floor(dt/4.0))*128.0+fract(du)*128.0)/512.0;
			q=textureGrad(smooth_atlas,base,dFdx(du)*.25,dFdy(du)*.25).rgb;
		}
		if(astra_diag==9){
			float sx=length(dFdx(du))*128.0, sy=length(dFdy(du))*128.0;
			q=vec3(clamp(log2(max(sx,1e-4))/8.0+.5,0.0,1.0),clamp(log2(max(sy,1e-4))/8.0+.5,0.0,1.0),0.0);
		}
		ALBEDO=q;
	}
}
