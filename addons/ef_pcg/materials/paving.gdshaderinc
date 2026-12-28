#include "res://addons/ef_pcg/field_noise.gdshaderinc"
#include "res://addons/ef_pcg/ground_light.gdshaderinc"
uniform bool ly_town_day = false;
uniform bool bridge_deck = false;
// Weathering, glancing light and aggregate warmth. Shared by all four bridges.
uniform vec3 street_finish = vec3(.78,.58,.62);
uniform float repair_seed = 0.;
uniform int cover_count = 0;
uniform vec4 service_covers[4]; // centre and road tangent in the survey plane

uniform float draw_lift = 0.;
uniform int finish = 0;
uniform vec2 crosswalks = vec2(-1.0);
uniform bool roadway = false;
uniform vec4 tint : source_color = vec4(1.);
uniform float pattern_scale = 1.0;
uniform vec2 tile_axis = vec2(1.,0.);
uniform vec2 zone_phases[8];
uniform vec2 edge_courses[64]; // signed width (negative = crosswise), offset in metres
uniform int zone_count = 0;
uniform vec4 zones[8]; // direction.xy, exclusive end of the polygon in zone_edges
uniform vec4 zone_edges[64];
uniform float plaza_feather = 0.;
uniform float plaza_noise = .58;
uniform float rim = 0.115;
uniform float seam_strength = 0.24;
uniform int markings = 1;
uniform float wheel_wear = .9;
uniform sampler2D dirt_map : source_color, repeat_enable, filter_linear_mipmap_anisotropic;
uniform sampler2D dirt_relief : repeat_enable, filter_linear_mipmap_anisotropic;
uniform sampler2D detail_map : repeat_enable, filter_linear_mipmap_anisotropic;

varying vec4 joining_style;
varying vec4 joining_color;
varying vec4 route;
varying vec2 joining_axis;
varying vec2 joining_cut;

// A negative distance marks a junction cap, encoded as -1 - distance.
float boundary_distance(float value) {
	return value < -.5 ? -1. - value : value;
}

void vertex() {
	// Dirt meets the terrain at the same height for shadows and oblique views.
	// Keep the remaining lift in depth only, without exposing the vertical skirt.
	float contact = finish == 3 ? 1. - smoothstep(0., .45, boundary_distance(UV2.x)) : 0.;
	VERTEX.y += draw_lift * (1. - contact);
	POSITION = PROJECTION_MATRIX * (MODELVIEW_MATRIX * vec4(VERTEX, 1.));
	if (contact > 0. && draw_lift > 0. && UV2.y < .5) {
		vec4 raised = POSITION + (PROJECTION_MATRIX * MODELVIEW_MATRIX[1]) * (draw_lift * contact);
		if (raised.w > .001) { POSITION.z = raised.z * POSITION.w / raised.w; }
	}
	joining_style = CUSTOM0;
	joining_color = CUSTOM1;
	route = CUSTOM2;
	joining_axis = CUSTOM3.xy;
	joining_cut = CUSTOM3.zw;
}

float hash(vec2 p) {
	vec3 q = fract(p.xyx * vec3(.1031, .1030, .0973));
	q += dot(q, q.yzx + 33.33);
	return fract((q.x + q.y) * q.z);
}

// A filtered stripe in metres. Avoid hard white pixels when the line is sub-pixel.
float stripe(float d, float half_width, float pixel) {
	return (1. - smoothstep(half_width-pixel, half_width+pixel, abs(d))) * min(1.,1.7*half_width/pixel);
}

// A few pieces of leaf litter and exposed aggregate collect in quiet corners.
// Use signed distances with a pixel footprint, never screen-space noise.
vec3 windfall(vec2 p, vec3 base, float amount, float px) {
	if (amount < .01 || px > .048) { return base; }
	vec2 cell = floor(p*3.95);
	float id = hash(cell);
	vec2 q = (fract(p*3.95)-.5-vec2(id-.5,fract(id*53.)-.5)*.48)/3.95;
	vec2 axis = normalize(vec2(fract(id*7.)-.5,fract(id*32.)-.499));
	vec2 s = vec2(dot(axis,q),dot(vec2(-axis.y,axis.x),q));
	float size = .019 + .032*fract(id*117.);
	float d = abs(s.y)*1.94 + abs(s.x)*.88 - size;
	float fleck_mask = 1.-smoothstep(-px,px,d);
	float density = amount*smoothstep(.48,.94,id)*(1.-smoothstep(.018,.048,px));
	vec3 chip = mix(vec3(.348,.276,.138),vec3(.695,.547,.29),fract(64.*id));
	base *= 1.-.26*(1.-smoothstep(.0,px+.018,d))*density;
	return mix(base,chip,density*fleck_mask*.88);
}

vec2 grid(vec2 at, vec2 axis) {
	return vec2(dot(at,axis),dot(at,vec2(-axis.y,axis.x)));
}

// Flush cast iron with a worn collar, two key slots and diamond tread.
// The paving itself carries the insert, so no floating decal or z-fighting.
void ironwork(vec2 uv, float px, float wear, inout vec3 paint, inout float polish, inout vec2 slope) {
	for (int i=0;i<cover_count;i++) {
		vec4 slot = service_covers[i];
		vec2 offset = uv-slot.xy;
		if (dot(offset,offset)>.4225) { continue; }
		vec2 p = grid(offset,slot.zw);
		float radius = length(p);
		float fine = 1.-smoothstep(.009,.041,px);
		float lip = stripe(radius-.361,.015,px);
		float ring = stripe(radius-.29,.009,px);
		float seat = stripe(radius-.329,.012,px);
		float key = max(abs(abs(p.x)-.22)-.021,abs(p.y)-.042);
		float holes = (1.-smoothstep(-px,px,key))*fine;
		vec2 cell = abs(fract(vec2(p.x-p.y,p.x+p.y)/.083)-.5)*.083;
		float grip = stripe(min(cell.x,cell.y),.007,px)*fine*(1.-smoothstep(.26,.28,radius));
		float rust = smoothstep(.3,.76,wear+.2*ly_patch(uv*8.));
		vec3 iron = mix(vec3(.193,.213,.22),vec3(.309,.257,.201),.61*rust);
		iron *= 1.+.15*(wear-.5)+.39*grip+.55*lip+.37*ring-.64*seat-.77*holes;
		paint *= 1.-.17*(1.-smoothstep(.38,.457+.057*wear,radius));
		float disc = 1.-smoothstep(.388-px,.388+px,radius);
		paint = mix(paint,iron,disc);
		polish = mix(polish,.38+.28*grip+.49*lip,disc);
		slope = mix(slope,.48*offset*(lip+ring)*fine,disc);
	}
}

// The two courses meet on a mitred cut, without a separate strip of bricks.
// Only a deliberately marked edge receives an extra row.
vec2 bond_coords(vec2 at, out vec4 trim, out vec3 course) {
	course = vec3(tile_axis,1.);
	vec2 coords = grid(at,tile_axis);
	trim = vec4(1e4,0.,0.,0.);
	int start = 0;
	for (int i=0; i<zone_count; i++) {
		bool inside = false;
		int end = int(zones[i].z);
		vec4 border = vec4(1e4,0.,0.,0.);
		for (int j=start; j<end; j++) {
			vec2 a = zone_edges[j].xy;
			vec2 b = zone_edges[j].zw;
			vec2 ab = b-a;
			if ((a.y>at.y)!=(b.y>at.y)) {
				if (at.x < a.x+ab.x*(at.y-a.y)/ab.y) { inside = !inside; }
			}
			float len2 = max(dot(ab,ab),1e-7);
			float t = dot(at-a,ab)/len2;
			float dist = length(at-a-ab*clamp(t,0.,1.));
			if (dist<border.x) { border=vec4(dist,t*sqrt(len2),edge_courses[j]); }
		}
		if (inside) {
			course = vec3(zones[i].xy,-1.);
			coords = grid(at,zones[i].xy)*vec2(1.,-1.) + zone_phases[i];
			trim = border;
		} else if (border.x<trim.x) {
			trim = border;
		}
		start = end;
	}
	return coords;
}

// Shared, world-locked mineral layer. Sample with explicit gradients so even
// fragments in the short secondary material transition choose the same mip.
vec3 paving(vec2 uv, vec2 dx, vec2 dy, float edge, vec4 style, vec3 pigment, vec2 coords, vec3 course, vec4 trim, out vec2 slope, out float polish) {
	int kind = int(round(style.x));
	float scale = max(.15,style.y);
	float seam = style.z;
	float border = style.w;
	vec2 p = uv / scale;
	vec2 gx = dx / scale;
	vec2 gy = dy / scale;
	float pixel = clamp(.47 * length(abs(gx)+abs(gy)),.001,.14);
	polish = 0.;
	mat2 rot = mat2(vec2(.8,.6),vec2(-.6,.8));
	vec4 micro = textureGrad(detail_map,p*.25,gx*.25,gy*.25);
	vec4 broad = textureGrad(detail_map,rot*p*.092+.37,rot*gx*.092,rot*gy*.092);
	vec4 fleck = textureGrad(detail_map,rot*p*.62,rot*gx*.62,rot*gy*.62);
	float grit = micro.r-.5 + .62*(fleck.r-.5);
	float cloud = (broad.g-.5)*1.25 + (micro.g-.5)*.68 + (fleck.g-.5)*.31;
	float chip = micro.b-.502;
	float drift = cloud*.20 + (fleck.g-.5)*.24 + grit*.075;
	float shoulder = 1.-smoothstep(.008, .095 + 1.85*border, edge + drift);
	float bank = 1.-smoothstep(-.045, .075+border*.36, edge + drift*.88);
	vec2 dirt_uv = p * .193 + .19;
	vec3 earth = textureGrad(dirt_map,dirt_uv,gx*.193,gy*.193).rgb;
	vec4 relief = textureGrad(dirt_relief,dirt_uv,gx*.193,gy*.193);
	float luma = dot(earth,vec3(.28,.58,.14));
	earth = mix(vec3(luma),earth,.56)*vec3(.95,1.07,1.17);
	earth *= .95 + cloud*.32 + (relief.a-.5)*.17 + grit*.15;
	vec3 grass = vec3(.33,.402,.195) * (1.+cloud*.26+grit*.065);
	vec2 grain = (relief.rg-.5)*vec2(1.,-1.);
	float age = ly_town_day ? street_finish.x : 0.;
	float wash = 0.;
	float sunbleach = 0.;
	if (ly_town_day) {
		// Deliberately independent of the local tile scale and course angle.
		wash = .71*ly_patch(uv*.244) + .29*ly_patch(uv*.87);
		sunbleach = smoothstep(-.51,.65,wash+.28*cloud+.12*grit);
	}
	vec3 base;
	if (kind == 4) {
		// Tar, oxidised binder, loose grit and sparse fissures. No slab grid.
		float patch = smoothstep(-.44,.43,cloud+grit*.11);
		base = mix(vec3(.303,.314,.324),vec3(.339,.341,.342),patch);
		base *= 1.+grit*.50+cloud*.056 + chip*.104 + (fleck.b-.502)*.17;
		base *= 1.-seam*(micro.a*.51+broad.a*.92);
		float dust = shoulder*(.19+.30*patch)+bank*.16;
		base = mix(base,earth*vec3(.92,.945,.94),dust);
		base += chip*(.045+shoulder*.33);
		if (!ly_town_day) { base = mix(base,grass,bank*.46); }
		slope = grain*(.17+.18*shoulder);
		if (ly_town_day) {
			// Cool binder, warm weathered aggregate, and a narrow tar seam.
			vec3 binder = vec3(.266,.288,.313);
			vec3 stone = mix(vec3(.366,.377,.377),vec3(.439,.399,.335),street_finish.z);
			float set = .33+.42*sunbleach+.14*cloud+.042*chip;
			vec3 macadam = mix(binder,stone,set);
			macadam *= 1.+.20*grit+.091*chip+.065*cloud;
			float splits = clamp(.8*micro.a+1.2*broad.a,0.,1.);
			macadam *= 1.-seam*splits;
			float grime = 1.-smoothstep(.035,.36+.44*sunbleach,edge+.58*drift);
			float leach = smoothstep(.01,.89,.3+wash+.57*cloud+.3*grit);
			float powder = age*grime*(.14+.75*leach)+.16*bank;
			vec3 fines = mix(vec3(.344,.332,.268),vec3(.535,.463,.345),leach);
			macadam = mix(macadam,fines*(1.+.19*grit+.12*chip),powder);
			macadam *= 1.-.23*(1.-smoothstep(.003,.119,edge))-.047*grime;
			base = mix(base,macadam,.89);
			base = windfall(uv,base,age*grime*(.44+.8*leach),pixel*scale);
			slope *= .61+.29*grime;
			polish = (.25+.35*(1.-sunbleach))*(1.-.72*grime);
		}
	} else if (kind == 3) {
		// Use the same soil pigment on either side of the surveyed outline.
		float moisture = .5 + .44*ly_patch(uv*.57)+.17*ly_patch(uv*1.75);
		vec3 path_color = mix(vec3(.476,.348,.212),vec3(.602,.454,.294),moisture);
		// Disturb the transition inside the band only. At the actual outline
		// the material, tint and relief must agree with the surrounding soil.
		float inset = 1.;
		if (roadway) {
			float u = clamp(edge / .41, 0., 1.);
			float variation = 3.1*drift + .60*ly_patch(uv*2.4) + .36*ly_patch(uv*6.7);
			inset = smoothstep(0., 1., u + 1.75*clamp(variation,-.9,.9)*u*(1.-u));
			pigment = mix(vec3(1.), pigment, inset);
		}
		base = mix(ly_loam(uv),mix(path_color,earth,.06)*(1.+cloud*.085+chip*.13),inset);
		slope = grain*.029*inset;
		if (ly_town_day) {
			vec3 dust = mix(vec3(.413,.321,.206),vec3(.611,.489,.321),clamp(.41+.3*sunbleach+.44*(moisture-.5),0.,1.));
			base = mix(base,dust*(1.+.054*grit+.068*cloud),.79*inset);
			base = windfall(uv,base,inset*age*smoothstep(.0,.79,wash+.31),pixel*scale);
			polish = .06*inset;
		}
	} else if (kind == 0) {
		// Continuous cast concrete. Fine broom grain and tyre wear, no paver cells.
		float aggregate = .105*grit+.072*chip+.08*(fleck.b-.5);
		float patina = smoothstep(-.59,.54,cloud+.18*drift);
		base = mix(vec3(.484,.495,.489),vec3(.545,.545,.513),patina);
		base *= 1.+aggregate-seam*(micro.a*.15+broad.a*.24);
		base = mix(base,earth,shoulder*.19+bank*.12);
		slope = grain*(.048+.046*shoulder);
		if (ly_town_day) {
			// Saw-cut yard slabs are independent from the road pour.
			vec2 cut_at = (p+vec2(.41,-.75)+.003*vec2(cloud,drift))/vec2(4.15,3.58);
			vec2 dist = (.5-abs(fract(cut_at)-.5))*vec2(4.15,3.58);
			float gap = min(dist.x,dist.y);
			float stain = smoothstep(.32,.91,.24+wash+.31*cloud+.115*grit);
			float joint = roadway ? 0. : stripe(gap,.010,pixel);
			float damp = roadway ? 0. : 1.-smoothstep(.006,.25+.25*stain,gap+.035*cloud);
			float step_light = roadway ? 0. : stripe(gap-.027,.012,pixel);
			float pour = roadway ? cloud*.23 : hash(floor(cut_at))-.5;
			vec3 mix_stone = mix(vec3(.458,.46,.441),vec3(.571,.54,.464),.31+.36*sunbleach+.15*patina);
			mix_stone *= 1.+.075*pour+.73*aggregate+.069*cloud;
			mix_stone *= 1.-seam*(joint*1.37+.55*broad.a+.43*micro.a)+.076*step_light;
			mix_stone *= 1.-age*(.06*damp+.124*stain+.045*shoulder);
			vec2 face = sign(fract(cut_at)-.5);
			vec2 bevel = dist.x<dist.y ? vec2(face.x,0.) : vec2(0.,face.y);
			slope += bevel*step_light*.12*(1.-smoothstep(.009,.048,pixel));
			base = mix(base,mix_stone,.94);
			polish = .25+.24*stain-.19*joint;
		}
	} else {
		vec2 spacing = kind == 1 ? vec2(.94) : vec2(.56,.305);
		vec2 brick = coords/scale;
		vec2 tiles = (brick + vec2(.43,.29) + vec2(drift,cloud)*.013) / spacing;
		if (kind == 2) {
			tiles.x += mod(floor(tiles.y),2.)*.5;
		}
		vec2 gap = (.5 - abs(fract(tiles)-.5))*spacing;
		float joint = min(gap.x,gap.y);
		float band = abs(trim.z)*.5;
		float edge_gap = abs(trim.x-band)/scale;
		// Use one mortar width at the turn. Avoid double-darkening where
		// the long bed joint meets the diagonal cut.
		joint = min(joint,edge_gap);
		float cut = stripe(joint, .009, pixel);
		float lip = stripe(joint-.023, .009, pixel);
		float variation = hash(floor(tiles))-.5;
		slope = grain*.075;
		base = kind == 1 ? vec3(.551,.504,.444) : vec3(.491,.39,.293);
		base *= 1.+(.081+.058*float(kind))*variation+grit*.055+cloud*.115+chip*.055;
		base *= 1.-seam*(cut*.93+.39*broad.a)+.052*lip;
		base = mix(base,earth*.85,.08+shoulder*.14+cut*.16);
		if (ly_town_day) {
			vec3 limestone = mix(vec3(.472,.452,.401),vec3(.608,.571,.481),.35+.30*sunbleach+.29*variation);
			vec3 clay = mix(vec3(.392,.334,.273),vec3(.623,.472,.337),.385+.22*sunbleach+.44*variation);
			vec3 face = kind==1 ? limestone : clay;
			float recess = 1.-smoothstep(.003,.095,joint+.015*cloud);
			face *= 1.+.055*grit+.057*cloud+.037*chip+.039*variation;
			face *= 1.-seam*(cut*1.09+.33*broad.a)+.047*lip;
			face *= 1.-age*(.076*recess+.085*shoulder+.08*bank);
			base = mix(base,face,.89);
			polish = .21+.18*sunbleach-.16*recess;
			// Tip the normal into each mortar joint. Follow the painted course
			// even in hand-rotated UV zones and retire the bevel before it aliases.
			vec2 side = sign(fract(tiles)-.5);
			vec2 bevel = gap.x<gap.y ? course.xy*side.x : vec2(-course.y,course.x)*side.y*course.z;
			slope += bevel*lip*.21*(1.-smoothstep(.008,.042,pixel))*step(joint+.001,edge_gap);
		}
		float aa = pixel*scale;
		if (band>.001 && trim.x < band+aa) {
			// Keep the long side across the cut even on a narrow soldier course.
			float length_m = trim.z<0. ? min(.305*scale,abs(trim.z)*(.305/.56)) : max(.56*scale,1.25*trim.z);
			float s = (trim.y-trim.w)/length_m;
			float cross_gap = abs(fract(s+.5)-.5)*length_m/scale;
			float row_joint = min(cross_gap,edge_gap);
			vec3 cap = kind==1 ? vec3(.542,.496,.432) : vec3(.478,.378,.285);
			cap *= 1.+.11*(hash(vec2(floor(s),31.))-.5)+.115*cloud+.055*grit;
			cap *= 1.-seam*stripe(row_joint,.009,pixel)+.052*stripe(row_joint-.023,.009,pixel);
			base = mix(base,cap,1.-smoothstep(band-aa,band+aa,trim.x));
		}
	}
	if (ly_town_day && kind != 3 && kind != 4) {
		float debris = age*shoulder*smoothstep(-.21,.83,wash+.44*grit);
		base = mix(base,vec3(.395,.351,.236)*(1.+.27*grit+.13*wash),.49*debris);
		base = windfall(uv,base,.89*debris,pixel*scale);
	}
	return max(base,vec3(.018))*pigment;
}

// A fractured aggregate face. Cell centres stay fixed in world space.
// x = coverage, y = mineral value, z = upper facet, w = contact shadow.
vec4 spall(vec2 uv, float spacing, float px) {
	vec2 st = uv/spacing;
	vec2 id = floor(st);
	float r = hash(id + vec2(11., 27.));
	vec2 v = fract(st)-.5 + .56 * (vec2(hash(id+3.7),hash(id+7.3))-.5);
	v.x += v.y*(r-.5)*.85;
	v.y *= 1.26-.49*hash(id+9.1);
	float d = max(max(abs(v.x),abs(v.y)),.72*abs(v.x)+.69*abs(v.y))-(.11+.21*hash(id-2.5));
	float w = clamp(px/spacing,.026,.48);
	float filled = 1.-smoothstep(-w,w,d);
	float bevel = 1.-smoothstep(.01,.07+w,abs(d));
	return vec4(filled, r-.5, (v.x-v.y)*bevel, bevel*(1.-filled));
}

void fragment() {
	float edge = boundary_distance(UV2.x);
	if (bridge_deck) { edge = max(0.,route.z-abs(route.x)); }
	vec2 dx = dFdx(UV);
	vec2 dy = dFdy(UV);
	float px = clamp(.5*length(fwidth(UV)),.001,.18);
	vec2 slope;
	vec4 trim = vec4(1e4,0.,0.,0.);
	vec2 coords = grid(UV,tile_axis);
	vec3 course = vec3(tile_axis,1.);
	if (zone_count>0) { coords = bond_coords(UV,trim,course); }
	float polish;
	vec3 color = paving(UV,dx,dy,edge,vec4(float(finish),pattern_scale,seam_strength,rim),tint.rgb,coords,course,trim,slope,polish);
	if (finish==3 && !roadway && plaza_feather>0. && edge<plaza_feather) {
		float u = clamp(edge/plaza_feather,0.,1.);
		float irregular = .64*ly_patch(UV*1.47)+.26*ly_patch(UV*4.1)+.1*ly_patch(UV*12.);
		// Both ends stay pinned. The verge under the mesh uses this same pigment.
		float fade_in = smoothstep(0.,1.,u+plaza_noise*irregular*u*(1.-u)*2.6);
		color = mix(ly_loam(UV),color,fade_in);
		slope *= fade_in;
	}
	float fade = roadway ? route.w : 0.;
	// Wheel tracks on narrow paths can otherwise brighten the last row.
	if (finish == 3) { fade *= smoothstep(.006, .32, edge); }
	// Directional details belong only to the arms, never the shared cap.
	if (roadway && (finish == 4 || finish == 3 || finish == 0)) {
		vec4 weather = textureGrad(detail_map,UV*.38,dx*.38,dy*.38);
		float drift = .051*sin(route.y*.68)+.038*sin(route.y*1.19+.9)+.075*(weather.g-.5);
		float offset = abs(route.x+drift);
		float wheel = abs(offset - min(.78,route.z*.54));
		float track = 1.-smoothstep(.055,.31+.16*weather.g,wheel);
		float wear = fade*wheel_wear*track*(.51+.74*weather.g);
		if (finish == 3) {
			float rut = stripe(wheel-.155,.024,px);
			color *= 1.+.153*wear-.075*rut*wear-.09*fade*(1.-smoothstep(.0,.46,offset))*wheel_wear;
			color += vec3(.026,.02,.014)*wear;
			slope *= 1.-.34*wear;
		} else {
			if (ly_town_day && finish==4) {
				// A pair of wheel paths per lane on wider streets. Blend to one
				// pair at the river crossings, without striping the junction cap.
				float lanes = smoothstep(1.88,2.36,route.z);
				float tire = mix(wheel,abs(abs(offset-route.z*.51)-.696),lanes);
				float film = 1.-smoothstep(.035,.32+.08*weather.g,tire);
				float rolled = street_finish.x*fade*wheel_wear*film*(.38+.69*weather.g);
				color *= 1.-.147*rolled;
				polish += .48*rolled;
				// Infrequent rectangular repair insets aligned with the road.
				float segment_id = floor(route.y/10.8);
				float id = hash(vec2(segment_id,repair_seed));
				float side = (id>.5 ? -1. : 1.)*route.z*(.41+.19*fract(17.*id));
				vec2 repair_uv = vec2(route.x-side,mod(route.y,10.8)-3.1-4.6*fract(id*8.));
				vec2 d = abs(repair_uv)-vec2(.27+.39*fract(31.*id),.48+.79*fract(id*23.));
				float sd = max(d.x,d.y)+.115*(weather.g-.5)+.042*(weather.r-.5);
				float putty = stripe(sd,.021,px);
				float repaired = 1.-smoothstep(-px,.045+px,sd);
				float local = bridge_deck ? 0. : fade*street_finish.x*step(.68,fract(id*19.));
				color *= 1.-local*(.116*repaired+.108*putty);
				polish += local*repaired*.12;
			} else {
				color *= 1.-(finish == 0 ? .046 : .123)*wear;
				if (finish==0) {
					// Fine transverse broom finish follows the road, including bends.
					float brush = sin(route.y*214.+weather.r*3.1)*(1.-smoothstep(.006,.023,px));
					color *= 1.+.018*brush*fade+.038*(weather.g-.5);
					polish += .13*wear;
				}
			}
			if (!bridge_deck && ly_town_day && edge<.52) {
				// Scuffed aggregate grades inward from the rolled edge.
				float dust = ly_patch(UV*3.4);
				float chips = ly_patch(UV*23.)*(1.-smoothstep(.009,.042,px));
				float margin = 1.-smoothstep(.012,.21+.104*dust,edge+.041*chips);
				color = mix(color,vec3(.342,.301,.249),margin*(.13+.064*dust));
				color *= 1.+margin*(.143*chips+.048*dust-.082);
				slope += vec2(chips,-chips)*.089*margin;
				polish *= 1.-.64*margin;
			}
			float distance_to_edge = route.z-abs(route.x);
			float line = stripe(distance_to_edge-.22,.038,px);
			float segment = abs(mod(route.y+.65,3.65)-1.825);
			float dash = stripe(route.x,.045,px)*(1.-smoothstep(.79-px,.79+px,segment));
			float paint = fade*smoothstep(.045,.59,weather.g+.45*(weather.r-.5)-weather.a*.5);
			if (ly_town_day) {
				float old = smoothstep(.48,.88,weather.g+.35*(weather.b-.5)+.26*weather.a);
				paint *= 1.-street_finish.x*(.11+.22*old+.34*track);
			}
			float gate = min(crosswalks.x >= 0. ? abs(route.y-crosswalks.x) : 1000.,
				crosswalks.y >= 0. ? abs(route.y-crosswalks.y) : 1000.);
			if (markings != 0 && gate < 1.95) {
				float bars = stripe(abs(mod(route.x+.225,.45)-.225),.122,px);
				bars *= smoothstep(.13-px,.13+px,distance_to_edge)*(1.-smoothstep(1.05-px,1.05+px,gate));
				float stop = stripe(gate-1.55,.072,px)*smoothstep(.19-px,.19+px,distance_to_edge);
				color=mix(color,vec3(.82,.77,.623),max(bars,stop)*(.5*paint+.31*fade));
				paint*=smoothstep(1.65,1.95,gate);
			}
			if ((markings == 1 || markings == 3) && route.z > .85) {
				color = mix(color,vec3(.837,.808,.701),line*paint*.86);
			}
			if (markings >= 2) {
				color = mix(color,vec3(.974,.718,.26),dash*paint*.91);
			}
			if (cover_count>0 && UV2.y<.5) {
				ironwork(UV,px,weather.g,color,polish,slope);
			}
		}
	}
	// Interpolate signed distance, then resolve the boundary per fragment.
	// Zero feather retains only one screen pixel of anti-aliasing.
	float amount = joining_color.a;
	float aa = clamp(fwidth(amount) * .5, .0001, .49);
	float seal = 0.;
	// CUSTOM3.z >= 2 stores wear on a concrete/asphalt joint. The two
	// sides have opposite ownership on a road strip and a crossing cap.
	bool mineral = joining_cut.x > 1.75 && UV2.y < .5 && roadway;
	float wear = clamp(joining_cut.x-2.,0.,1.5);
	float depth = max(0.,-joining_cut.y);
	float sign_to_tar = finish == 4 ? -1. : 1.;
	float dist = (amount-.5)*sign_to_tar;
	vec2 grad = vec2(dFdx(dist),dFdy(dist));
	vec2 normal_2d = vec2(grad.x*dy.y-grad.y*dx.y,grad.y*dx.x-grad.x*dy.x);
	normal_2d *= sign(dx.x*dy.y-dx.y*dy.x)/max(1.e-10,length(normal_2d));
	float pocket = 0.;
	float grain = 0.;
	float medium = 1.-smoothstep(.009,.038,px);
	float fine = 1.-smoothstep(.003,.013,px);
	if (mineral && abs(dist)<.44) {
		pocket = .65*ly_patch(UV*4.9)+.35*ly_patch(UV*11.3+5.7);
		float chip = ly_patch(UV*23.1+2.)*medium;
		grain = ly_patch(UV*56.3+4.2)*fine;
		dist += wear*(.022*pocket+.014*chip+.0095*grain);
		amount = .5+dist*sign_to_tar;
	}
	if (joining_cut.x > .5) {
		if (!mineral) {
			seal = (1.-smoothstep(.005, .015 + aa, abs(amount-.5))) * (1.-smoothstep(.0,.05,joining_cut.y));
		}
		float band = max(aa, joining_cut.y * .5);
		amount = smoothstep(.5-band, .5+band, amount);
	}
	if (amount > .0001 && joining_style.y > .1) {
		vec2 target_slope;
		float target_polish;
		vec3 neighbor = paving(UV,dx,dy,edge,joining_style,joining_color.rgb,grid(UV,joining_axis),vec3(joining_axis,1.),vec4(1e4,0.,0.,0.),target_slope,target_polish);
		color = mix(color,neighbor,amount);
		slope = mix(slope,target_slope,amount);
		polish = mix(polish,target_polish,amount);
	}
	color *= 1. - .19 * seal;
	if (mineral && abs(dist)<.4) {
		float tar = smoothstep(-aa,aa,dist);
		float extent = mix(.30,.21,tar) * (1.+.39*pocket);
		float weathered = wear*(1.-smoothstep(.015,extent,abs(dist)));
		// A dark, compressed asphalt edge. Fines settle below the step on
		// the concrete, where a few exposed stones catch grazing light.
		float overhang = 1.-smoothstep(.002,.038+depth+aa,abs(dist+.008));
		float occlusion = overhang*(.105+.147*clamp(depth/.022,0.,1.))*(1.-.06*tar);
		float rim_light = stripe(dist-.022,.008,px);
		float dust = (1.-tar)*clamp(.46+.46*pocket+.15*grain,0.,1.);
		color *= 1.-occlusion;
		color *= 1.+weathered*(.045*rim_light-.12*tar-.025*dust+.14*grain+.102*pocket);
		color = mix(color,color*vec3(1.01,.956,.887),weathered*dust);
		if (medium>0. && weathered>.001) {
			vec3 gravel = textureGrad(detail_map,UV*.84,dx*.84,dy*.84).rgb-.5;
			vec3 sand = textureGrad(detail_map,ly_rotate(UV)*1.52,ly_rotate(dx)*1.52,ly_rotate(dy)*1.52).rgb-.5;
			vec2 warp = vec2(grain,pocket)*.008+gravel.gb*.006;
			vec4 rock = spall(ly_rotate(UV)+warp,.032,px);
			vec4 grit = spall(UV-warp.yx,.0125,px);
			float scatter = smoothstep(-.40,.48,pocket+rock.y+.20*tar+.15*grain);
			float flecks = rock.x*rock.y*.59*scatter+rock.z*.15*scatter-.095*rock.w*scatter;
			float grains = grit.x*grit.y*.42+grit.z*.14-.08*grit.w;
			float fines = .93*gravel.r+.29*gravel.b+(.79*sand.r+.18*sand.b)*fine;
			color *= 1.+weathered*medium*(flecks+grains*fine+clamp(fines,-.36,.4));
			slope += weathered*medium*(vec2(rock.z*scatter,grit.z*fine)*.13+gravel.rb*.28);
			polish = mix(polish,.18,clamp(weathered*dust,0.,1.));
		}
		slope -= normal_2d * (1.-smoothstep(.0,.018+px,abs(dist-.011))) * clamp(depth/.104,0.,.39) * mix(.15,1.,tar);
	}
	vec3 face_normal = cross(dFdx(VERTEX),dFdy(VERTEX));
	if (UV2.y > .5 && finish != 3 && !bridge_deck) {
		// Follow the actual slab face, and expose a narrow worn arris above
		// the darker aggregate bed. All widths are measured in metres.
		float drop = max(0.,UV2.y-1.);
		float bed = smoothstep(.007,.035,drop);
		color *= (1.+.09*(1.-smoothstep(.001,.005+px,drop))-.21*bed);
		if (dot(face_normal,face_normal)>1.e-16) {
			NORMAL = normalize(face_normal)*sign(dot(face_normal,VIEW));
		}
		slope *= .2;
	} else if (!FRONT_FACING && UV2.y > .5) { NORMAL = -NORMAL; }
	NORMAL = normalize(NORMAL + mat3(VIEW_MATRIX)*vec3(slope.x,0.,slope.y));
	color *= mix(1.,finish == 3 ? .995 : (roadway ? .93 : .73),min(1.,UV2.y));
	ALBEDO = color;
	EMISSION = ly_bounce(color,ly_town_day);
	ROUGHNESS = .91-.33*clamp(polish,0.,1.)*(1.-min(1.,UV2.y));
	SPECULAR = 0.;
}

void light() {
	float sun = max(dot(NORMAL,LIGHT),0.);
	DIFFUSE_LIGHT += LIGHT_COLOR*ly_ground_sun(sun,ly_town_day,LIGHT_IS_DIRECTIONAL)/PI*ATTENUATION;
	if (ly_town_day && LIGHT_IS_DIRECTIONAL) {
		vec3 h = normalize(VIEW+LIGHT);
		float burnish = clamp((.91-ROUGHNESS)/.33,0.,1.);
		float glint = pow(max(dot(NORMAL,h),0.),mix(6.,21.,burnish));
		float grazing = pow(1.-clamp(dot(NORMAL,VIEW),0.,1.),3.);
		SPECULAR_LIGHT += LIGHT_COLOR*ATTENUATION/PI*glint*burnish*street_finish.y*(.43+.38*grazing)*sun;
	}
}
