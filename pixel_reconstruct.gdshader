shader_type canvas_item;
render_mode unshaded;

// One fragment per FINAL pixel. The source is a genuine higher-resolution
// 3D viewport, not an enlarged copy of the original low-resolution frame.
uniform sampler2D world_image : filter_nearest, repeat_disable;
uniform vec2 output_size = vec2(400.0,180.0);
uniform vec2 source_size = vec2(800.0,360.0);
uniform int sample_scale = 2;
uniform bool retain_grain = true;
uniform bool selective_paint = false;
uniform float reconstruction_strength : hint_range(0.0,1.0) = 0.5;

float cell_hash(vec2 cell) {
	// Stable per output cell. Only selects among real source colors.
	// No TIME, frame alternation, or added random color.
	vec3 p = fract(vec3(cell.xyx) * .1031);
	p += dot(p,p.yzx+33.33);
	return fract((p.x+p.y)*p.z);
}

void fragment() {
	vec2 cell = clamp(floor(UV*output_size),vec2(0.0),output_size-1.0);
	int scale = clamp(sample_scale,1,4);
	vec2 base = cell*float(scale);
	vec3 total = vec3(0.0);
	// Use the real sample nearest the original output pixel center, not a
	// randomly chosen subpixel. No artificial grain or temporal jitter.
	vec2 anchor_coord = clamp(base+vec2(floor(float(scale)*.5))+.5,vec2(.5),source_size-.5)/source_size;
	vec3 anchor = textureLod(world_image,anchor_coord,0.0).rgb;
	vec3 affinity_sum = vec3(0.0);
	float affinity_weight = 0.0;
	vec3 left_sum = vec3(0.0);
	vec3 right_sum = vec3(0.0);
	vec3 top_sum = vec3(0.0);
	vec3 bottom_sum = vec3(0.0);
	float lum_squared_sum = 0.0;
	vec3 chosen = vec3(0.0);
	float lo = 1.0;
	float hi = 0.0;
	int count = scale*scale;
	int chosen_index = min(count-1,int(floor(cell_hash(cell)*float(count))));
	const vec3 lum = vec3(.2126,.7152,.0722);
	for(int y=0;y<4;y++){
		for(int x=0;x<4;x++){
			if(x<scale && y<scale){
				vec2 coord = clamp(base+vec2(float(x),float(y))+.5,vec2(.5),source_size-.5)/source_size;
				vec3 c = textureLod(world_image,coord,0.0).rgb;
				total += c;
				float l = dot(c,lum);
				if(selective_paint){
					vec3 delta = c-anchor;
					float w = 1.0/(1.0+24.0*dot(delta,delta));
					affinity_sum += c*w;
					affinity_weight += w;
					lum_squared_sum += l*l;
					if(x*2<scale){left_sum+=c;}else{right_sum+=c;}
					if(y*2<scale){top_sum+=c;}else{bottom_sum+=c;}
				}
				lo = min(lo,l);
				hi = max(hi,l);
				if(y*scale+x==chosen_index){chosen=c;}
			}
		}
	}
	vec3 average = total/float(count);
	vec3 result = average;
	if(selective_paint && scale>1){
		// Strong coherent gradients tend to be silhouettes or brush edges.
		// Fine, less directional variation is more likely to be undersampled
		// texture detail. This is a heuristic, not a true aliasing detector.
		float inv_half = 2.0/float(count);
		float gradient = max(length((left_sum-right_sum)*inv_half),length((top_sum-bottom_sum)*inv_half));
		float avg_lum = dot(average,lum);
		float deviation = sqrt(max(0.0,lum_squared_sum/float(count)-avg_lum*avg_lum));
		float coherent = smoothstep(.65,1.8,gradient/(deviation*2.5+.025));
		float variation = smoothstep(.012,.10,deviation);
		vec3 similar = affinity_sum/max(affinity_weight,.001);
		vec3 filtered = mix(similar,average,.35);
		float amount = reconstruction_strength*mix(.85,.28,coherent)*mix(.35,1.0,variation);
		result = mix(anchor,filtered,amount);
	}else if(retain_grain){
		// Keep a controlled fraction of a real subpixel color. Suppress
		// strong contrast at silhouettes so the entire image does not
		// become noisy. All distances use the same reconstruction.
		float detail = mix(.78,.38,smoothstep(.08,.45,hi-lo));
		result = mix(average,chosen,detail);
	}
	COLOR = vec4(clamp(result,vec3(0.0),vec3(1.0)),1.0);
}
