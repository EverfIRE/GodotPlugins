// Kept in the local coordinates of the survey, shared by ground and blades.
uniform bool ly_brush_active = false;
uniform bool ly_town_day = false;
uniform sampler2D ly_paint : filter_linear, repeat_disable, hint_default_black;
uniform sampler2D ly_verge : filter_linear_mipmap, repeat_disable, hint_default_black;
uniform sampler2D ly_loose_verge : filter_linear_mipmap, repeat_disable, hint_default_black;
#include "res://addons/ef_pcg/field_noise.gdshaderinc"

// Pigment and grass clearance have different profiles. A kerb can be clean
// while the tufts alongside it still need to taper to avoid clipping it.
// X = soil tint, Y = tuft clearance, Z = extra detail at hard edges only.
vec3 ly_verge_profile(vec2 world) {
	vec2 uv = (world+vec2(192.,128.))/vec2(384.,256.);
	if (!ly_town_day) {
		float s = textureLod(ly_verge,uv,2.7).r;
		float n = textureLod(ly_verge,uv,1.7).r;
		return vec3(vec2(smoothstep(.035,.46,s*.72+n*.28)),0.);
	}
	float apron = textureLod(ly_verge,uv,2.).r;
	float lip = textureLod(ly_verge,uv,.85).r;
	if (apron+lip < .009) { return vec3(0.); }
	// The half-resolution class map and the aperture use the same 1 m mip.
	float dirt = textureLod(ly_loose_verge,uv,1.).r;
	float loose = smoothstep(.12,.76,dirt/max(apron,.06));
	float wear = clamp(.83*ly_patch(world*1.05)+.37*ly_patch(world*3.5),-1.,1.);
	float u = mix(apron,lip,.38);
	float crumbled = smoothstep(.018,.42,u+.97*wear*u*(1.-u));
	// Pin the actual dirt outline to ly_loam, including narrow footpaths.
	float earth = max(crumbled,smoothstep(.075,.32,lip));
	float hard = smoothstep(.065,.51,mix(apron,lip,.76));
	// Preserve the original meadow and dirt-path profiles outside the
	// contact band. Noise can vary the finish, never extend the band.
	float grass = smoothstep(.019,.34,apron*.84+lip*.16);
	vec2 original = vec2(hard*(.27+.22*wear),max(hard,grass));
	float coverage = apron*.77+lip*.23;
	float contact = smoothstep(.025,.38,coverage);
	float clearance = smoothstep(.012,.235,apron*.94+lip*.06+.011*wear);
	float shoulder = smoothstep(.012,.49,coverage);
	vec2 verge = vec2(max(hard*.22,shoulder*(.40+.29*wear)),max(hard,clearance));
	return vec3(mix(mix(original,verge,contact),vec2(earth),loose),contact*(1.-loose));
}
vec2 ly_shoulder_profile(vec2 world) {
	return ly_verge_profile(world).xy;
}
float ly_shoulder(vec2 world) {
	return ly_shoulder_profile(world).x;
}
vec4 ly_brush(vec2 p) {
    if (!ly_brush_active) { return vec4(0.); }
    return textureLod(ly_paint,(p+vec2(192.,128.))/vec2(384.,256.),0.);
}
vec3 ly_margin(vec3 color, vec2 world, float edge) {
	if (edge < .004) { return color; }
	if (!ly_town_day) {
		float moss = ly_patch(world*1.05)+.36*ly_patch(world*3.5);
		float exposed = smoothstep(.11,.84,edge+.29*moss);
		edge = clamp(.9*exposed+.1*edge,0.,1.);
	}
	return mix(color,ly_loam(world),edge);
}
vec3 field(vec2 p) {
 // Keep the colour anchored to the ground when the camera or grass moves.
 vec2 v=ly_rotate(p);
 vec2 bend=vec2(ly_patch(p*.205+vec2(14.62,-38.19)),ly_patch(v*.192+vec2(-44.91,19.03)));
 vec2 q=p+bend*1.04;
 float wide=ly_patch(ly_rotate(q)*.099+vec2(3.70,-8.24));
 float middle=ly_patch(q*.338+vec2(15.08,7.91));
 float fine=ly_patch(ly_rotate(ly_rotate(p))*.782+vec2(-27.98,43.79));
 float a=.55*wide+.20*middle+.012*fine+.054*bend.x-.035;
 float bank=(1.-smoothstep(.6,4.1,abs(p.x+16.2)-4.1))*(1.-smoothstep(7.,13.,abs(p.y-12.)));
 float b=.17*bend.y+.09*wide;
 vec3 clr=mix(vec3(.205,.309,.161),vec3(.383,.464,.211),smoothstep(-.98,1.01,a+.25*b));
 clr=mix(clr,vec3(.518,.516,.233),smoothstep(.09,1.22,a-.28*b));
 clr=mix(clr,vec3(.248,.358,.259),bank*.72);
 if (ly_town_day) {
    // Large cool hollows, sun-bleached seed heads and small warm patches.
    // Sample identically at the terrain surface and at the root of each fan.
    float growth = smoothstep(-.61,.76,a+.32*b+.059*fine);
    vec3 meadow = mix(vec3(.176,.304,.198),vec3(.415,.487,.241),growth);
    float straw = smoothstep(.18,.71,a-.32*b+.076*fine);
    meadow = mix(meadow,vec3(.533,.527,.271),.84*straw);
    meadow *= 1.+.045*middle+.034*fine;
    clr = mix(meadow,vec3(.248,.369,.252),bank*.56);
 }
 vec4 brush=ly_brush(p);
 vec3 brushed=mix(vec3(.172,.313,.164),vec3(.562,.466,.171),brush.r);
 return mix(clr,brushed*(.985+.075*middle+.12*wide),brush.g);
}
