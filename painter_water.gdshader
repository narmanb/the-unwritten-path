shader_type spatial;
render_mode unshaded,cull_disabled,fog_disabled;
uniform sampler2D atlas : source_color, filter_nearest, repeat_disable;
varying highp vec3 wp;
vec3 paint(vec2 uv){
	vec2 px=(vec2(1.0,2.0)*128.0+floor(fract(uv)*128.0)+.5)/512.0;
	return texture(atlas,px).rgb;
}
void vertex(){wp=(MODEL_MATRIX*vec4(VERTEX,1.0)).xyz;}
void fragment(){
	float d=length(wp-INV_VIEW_MATRIX[3].xyz);
	// Horizontal overlapping strokes; water animation moves pigments, not reflections.
	vec2 uv=wp.xz/vec2(9.0,3.3)+vec2(TIME*.021,TIME*.013);
	uv.x+=sin(wp.z*.38+TIME*.8)*.065;
	vec3 c=mix(paint(uv),paint(uv*.29+vec2(.3,.7)),.25+smoothstep(25.0,110.0,d)*.38);
	float ripple=sin(wp.z*2.6+sin(wp.x*.48+TIME*.57)*1.5-TIME*.8);
	float edge=step(.90,ripple)*step(.38,paint(uv*vec2(.67,1.0)).g);
	c=mix(c,vec3(.70,.76,.67),edge*.47);
	float bank=abs(wp.x-(-15.0+sin(wp.z*.045)*9.0));
	float lake=length(wp.xz+vec2(27.0,41.0));
	float shallows=max(smoothstep(3.5,5.5,bank)*(1.0-smoothstep(5.7,7.8,bank)),smoothstep(16.0,20.0,lake)*(1.0-smoothstep(21.0,24.0,lake)));
	c=mix(c,vec3(.46,.57,.51),shallows*.34);
	float density=mix(.009,.0056,smoothstep(18.0,85.0,d));
	float fog=clamp(1.0-exp(-d*density),0.0,.79);
	vec3 haze=mix(vec3(.32,.39,.46),vec3(.36,.41,.53),smoothstep(30.0,220.0,d)*.68);
	ALBEDO=mix(c,haze,fog);
}
