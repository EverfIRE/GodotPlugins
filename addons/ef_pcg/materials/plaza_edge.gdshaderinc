#include "res://addons/ef_pcg/field_noise.gdshaderinc"
#include "res://addons/ef_pcg/ground_light.gdshaderinc"
uniform bool ly_town_day = false;

uniform int finish = 1;
uniform float width_m = .115;
uniform vec4 tint : source_color = vec4(1.);

// UVs use map metres for unbroken soil. UV2 is distance along and across
// the edge, so diagonal and concave boundaries get the same bevel.
void fragment() {
	float along = UV2.x;
	float across = UV2.y;
	float inset = -across / max(.001,width_m);
	float aa = clamp(fwidth(across)*.62,.001,.054);
	float patch = ly_patch(UV*2.7);
	float grit = ly_patch(UV*12.0);
	float reach = clamp(width_m*1.5,.09,.245);
	float contact = 1.-smoothstep(.005,reach,across+.019*grit+.013*patch);
	vec3 soil = ly_loam(UV) * (1.-.27*contact+.043*grit);
	vec3 color = soil;
	if (finish != 3) {
		float block = finish==2 ? .36 : .76;
		float cell = along/block;
		float gap = abs(fract(cell+.5)-.5)*block;
		float px = clamp(.6*fwidth(along),.001,.08);
		float groove = (1.-smoothstep(.003,.010+px,gap))*min(1.,.015/px);
		float stone = ly_value(vec2(floor(cell),43.));
		vec3 slab = finish==2 ? vec3(.476,.378,.291) : (finish==4 ? vec3(.39,.393,.365) : vec3(.528,.505,.449));
		float lip = smoothstep(.02,.16,inset)*(1.-smoothstep(.80,1.,inset));
		slab *= .83+.19*lip+.046*stone+.036*patch+.025*grit-.23*groove;
		slab += vec3(.067,.060,.049)*(1.-smoothstep(.04,.18+aa/width_m,abs(inset-.14)));
		slab *= mix(.65,1.,smoothstep(-.016,.003,-across));
		color = mix(slab*tint.rgb,soil,smoothstep(.013-aa,.018+aa,across));
		// A negative station denotes the flush infill beneath a shared curb.
		if (along < -.5) {
			color = slab*tint.rgb*(.88+.047*patch+.032*grit);
		}
	} else {
		color = mix(ly_loam(UV),soil, .55*contact);
	}
	NORMAL = normalize(mat3(VIEW_MATRIX)*vec3(0.,1.,0.));
	ALBEDO = color;
	EMISSION = ly_bounce(color,ly_town_day);
	ROUGHNESS = .94;
}

void light() {
	float sun = max(dot(NORMAL,LIGHT),0.);
	DIFFUSE_LIGHT += LIGHT_COLOR * ly_ground_sun(sun,ly_town_day,LIGHT_IS_DIRECTIONAL)/PI * ATTENUATION;
}
