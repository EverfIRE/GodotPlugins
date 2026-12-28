#include "res://addons/ef_pcg/field_noise.gdshaderinc"
#include "res://addons/ef_pcg/ground_light.gdshaderinc"

varying vec2 ground_pos;
uniform bool ly_town_day = true;

void vertex() {
	ground_pos = (MODEL_MATRIX*vec4(VERTEX,1.)).xz;
}

vec3 kerb(vec3 face, float up, float scale, out float rough) {
	// The authored vertex palette distinguishes oxidised metal, runoff,
	// and the cap and bevel of each kerb. Keep that relief intact.
	float stone = smoothstep(.025,.096,face.r-face.b);
	float water = ly_patch(ground_pos*.86);
	float mottling = ly_patch(ground_pos*5.)*(1.-smoothstep(.03,.15,scale));
	float stain = smoothstep(.16,.96,water+.31*mottling);
	face *= mix(vec3(.89,.96,.99),vec3(.963,.987,1.034),stone);
	face *= (.84+.16*up)*(1.+.046*mottling-.13*stain);
	face = mix(face,vec3(.365,.327,.233),stone*(.042+.14*stain));
	rough = mix(.68,.89,stone);
	return face;
}

// Irregular, faceted chips in a sand matrix. Rotate the lattice and vary
// the centre, scale and tint of each chip. Fade relief before subpixel size.
vec3 ballast(vec2 world, float t, float px, out vec2 slope) {
	vec2 pos = ly_rotate(world);
	float patch = ly_patch(pos*2.4);
	float clumps = ly_patch(world*7.4);
	float grit = ly_patch(pos*31.)*(1.-smoothstep(.012,.053,px));
	float near = 1.-smoothstep(.011,.048,px);
	vec2 grid = pos*vec2(16.7,20.3) + vec2(.26*clumps,.17*patch);
	vec2 key = floor(grid);
	vec2 seed = vec2(ly_value(key),ly_value(key+vec2(43.6,5.3)));
	vec2 d = fract(grid)-.5-.16*seed;
	float size = .29+.095*seed.y+.05*clumps;
	float dist = max(abs(d.y),max(abs(d.x)*.9,(abs(d.x)+abs(d.y))*.72));
	float aa = clamp(px*11.,.025,.43);
	float chip = (1.-smoothstep(size-aa,size+aa,dist))*near;
	float bed = smoothstep(.37,.67,t);
	float rim = t+.154*patch+.087*clumps+.079*grit-.17*chip;
	if (rim>.826) { discard; }
	vec3 dust = mix(vec3(.289,.257,.204),vec3(.454,.398,.287),.46+.32*patch+.21*clumps);
	vec3 rock = mix(vec3(.279,.256,.228),vec3(.528,.494,.418),.46+.43*seed.x);
	rock *= 1.+.34*d.y-.22*d.x+.15*grit;
	vec3 fill = mix(dust,rock,chip)*(.94+.18*grit+.082*clumps);
	vec3 lip = vec3(.418,.407,.372)*(1.+.061*patch+.11*clumps+.14*grit);
	vec3 col = mix(lip,fill,bed);
	col *= 1.-.28*(1.-smoothstep(.0,.236,abs(t-.54+.044*clumps)));
	slope = vec2(.08*grit,-.071*grit) + chip*bed*vec2(.75*d.x-.66*d.y,.66*d.x+.75*d.y);
	return col;
}

void fragment() {
	vec3 n = FRONT_FACING ? NORMAL : -NORMAL;
	float px = length(fwidth(ground_pos));
	vec3 face;
	float rough = .94;
	if (COLOR.a < .87) {
		vec2 slope;
		face = ballast(ground_pos,COLOR.a*1.25,px,slope);
		n = normalize(n+mat3(VIEW_MATRIX)*vec3(slope.x,0.,slope.y));
	} else {
		float up = clamp((INV_VIEW_MATRIX*vec4(n,0.)).y,0.,1.);
		face = kerb(COLOR.rgb,up,px,rough);
	}
	NORMAL = n;
	ALBEDO = face;
	EMISSION = ly_bounce(face,ly_town_day);
	ROUGHNESS = rough;
}

void light() {
	float sun = max(dot(NORMAL,LIGHT),0.);
	DIFFUSE_LIGHT += LIGHT_COLOR*ly_ground_sun(sun,ly_town_day,LIGHT_IS_DIRECTIONAL)*ATTENUATION/PI;
}
