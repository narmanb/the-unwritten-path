shader_type spatial;
render_mode unshaded, cull_disabled, fog_disabled;
uniform sampler2D atlas : source_color, filter_nearest, repeat_disable;
varying highp vec3 wp;
void vertex(){wp=(MODEL_MATRIX*vec4(VERTEX,1.0)).xyz;}
void fragment(){
	vec2 uv=wp.xz*.5;
	uv.x+=TIME*.06+sin(uv.y*7.0+TIME)*.05;
	uv.y+=TIME*.021;
	vec2 pos=(vec2(1.0,1.0)*64.0+floor(fract(uv)*64.0)+.5)/512.0;
	vec3 c=texture(atlas,pos).rgb;
	float wave=sin(wp.x*1.6+wp.z*.45+TIME*.9)+sin(wp.z*2.7-TIME*1.2);
	c+=vec3(.09,.11,.09)*step(1.65,wave);
	c=mix(c,vec3(.52,.61,.63),.22);
	float fog=clamp(1.0-exp(-length(wp-INV_VIEW_MATRIX[3].xyz)*.0105),0.0,.91);
	vec3 haze=mix(vec3(.35,.42,.48),vec3(.53,.58,.57),clamp((wp.y+2.0)/38.0,0.0,1.0));
	haze=mix(haze,vec3(.43,.49,.56),smoothstep(38.0,220.0,length(wp-INV_VIEW_MATRIX[3].xyz))*.68);
	ALBEDO=mix(c,haze,fog);
}
