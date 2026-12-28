@tool
extends RefCounted
## Material joins are measured in world metres, independently from the
## grid-aligned Boolean window used for collision, markings and terrain.
const Backend=preload("backend.gd")
const ROAD_BASE:=.026
const PAD_BASE:=.014
const TAR:=.022
## A local height override runs out to the common asphalt level, so a single
## branch can be flush without lowering the rest of the main road.
static func step_delta(d:float,gate:Dictionary) -> float:
	var height:=lerpf(gate.lip,TAR,smoothstep(.065,.56,d))
	return smoothstep(-.016,.022,d)*height-(TAR if gate.asphalt else 0.)

static func adjustment(seams:Array,at:Vector2,cap:bool) -> float:
	var result:=0.
	for g in seams:
		if not g.has("lip") or g.cap!=cap:continue
		if not cap and (at-g.portal).dot(g.outward)<-.001:continue
		var gap:=at.distance_to(at.clamp(g.rect.position,g.rect.end))
		if gap>(.001 if cap else g.distance+.5):continue
		result+=step_delta(field(g,at)*(-1. if g.asphalt else 1.),g)
	return result

enum Mode { AUTO, CUT, FEATHER, LEGACY }

static func approach(outline:PackedVector2Array,origin:Vector2,outward:Vector2,reach:float) -> Dictionary:
	if outline.size()<3 or not origin.is_finite() or not outward.is_finite() or outward.length_squared()<1e-10 or not is_finite(reach) or reach<=0.:return {}
	if Backend.core:return Backend.core.approach(outline,origin,outward,reach)
	var result:={}
	var best:=reach
	var dir:=outward.normalized()
	for i in outline.size():
		var a:=outline[i]
		var edge:=outline[(i+1)%outline.size()]-a
		var det:=dir.cross(edge)
		if absf(det)<.000001:continue
		var d:=(origin-a).cross(edge)/det
		var t:=(a-origin).cross(dir)/det
		if t<-.00001 or t>1.00001 or d<-.06 or d>best:continue
		best=d
		var n:=Vector2(-edge.y,edge.x).normalized()
		result={"position":origin-dir*d,"normal":-n if n.dot(dir)<0. else n}
	return result

static func along(g:Dictionary,v:Vector2) -> float:
	var x:float=g.cut_normal.cross(v)
	var t:=clampf(.5+.5*x/g.half,0.,1.)
	var bend:float=3.*t*(1.-t)*lerpf(g.handles.x,g.handles.y,t)
	return v.dot(g.cut_normal)-bend-g.get("wear",0.)*(.011*sin(8.7*x+.35)+.008*sin(13.2*x-1.6))

static func field(g:Dictionary,at:Vector2) -> float:
	var v:Vector2=at-g.center
	var x:float=g.cut_normal.cross(v)
	var d:=along(g,v)
	if not g.cap:return -d
	var side:float=g.mouth_width-absf(g.outward.cross(v)) if g.get("mouth_width",0.)>0. else g.half-absf(x)
	return minf(d,side+.025)

static func _mouths(road:Path3D,rect:Rect2) -> Array:
	var points:=road.curve.tessellate(5,4.)
	var mouths:=[]
	var line:=PackedVector2Array()
	for v in points:
		var wp:=road.to_global(v)
		line.append(Vector2(wp.x,wp.z))
	var corners:=[rect.position,Vector2(rect.end.x,rect.position.y),rect.end,Vector2(rect.position.x,rect.end.y)]
	for i in range(1,line.size()):
		var dir:=line[i]-line[i-1]
		if dir.is_zero_approx():continue
		dir=dir.normalized()
		for k in 4:
			var hit=Geometry2D.segment_intersects_segment(line[i-1],line[i],corners[k-1],corners[k])
			if hit==null:continue
			var axis:=dir if not rect.has_point(hit+dir*.003) else -dir
			if not rect.grow(.0001).has_point(hit-axis*.003):continue
			var duplicate:=false
			for m in mouths:
				if m.origin.distance_to(hit)<.02:duplicate=true
			if duplicate:continue
			mouths.append({"origin":hit,"axis":axis,"end":int(axis==dir)})
	return mouths

static func _style(n:Path3D) -> Vector4:
	return Vector4(n.finish,n.pattern_scale,n.seam_strength,n.rim_width)

# Sample both edges of the actual branch. A single centre ray can land on a
# short chord in a bend and leave a triangular tongue beyond the second curb.
static func _lip(outline:PackedVector2Array,axis:Vector2,center:Vector2,radius:float,base:Vector2) -> Array:
	var side:=Vector2(-axis.y,axis.x)*radius
	var front:=center+axis*radius*2.
	var l:=approach(outline,front-side,axis,4.*radius)
	var r:=approach(outline,front+side,axis,4.*radius)
	if l.is_empty() or r.is_empty():return [center,base]
	var chord:Vector2=r.position-l.position
	var n:=Vector2(chord.y,-chord.x).normalized()
	var mid:Vector2=(l.position+r.position)*.5
	if n.dot(base)<.7 or mid.distance_to(center)>.5*radius:return [center,base]
	return [mid,n]

static func connect_arms(zone:Dictionary,primary:Dictionary,member:Dictionary) -> bool:
	var branch:Path3D=member.node
	var main:Path3D=primary.node
	if branch==main or branch.finish==main.finish:return false
	var mixed:bool=branch.finish in [0,4] and main.finish in [0,4]
	var rect:Rect2=zone.rect
	var found:=false
	var legacy:=[]
	for mouth in _mouths(branch,rect):
		var local:Dictionary=branch.junction_ends.get(mouth.end,{})
		var mode:int=local.get("mode",branch.junction_mode)
		if mode==Mode.LEGACY or mode==Mode.AUTO and not mixed:
			legacy.append([mouth,local.get("blend",branch.junction_blend)])
			continue
		var axis:Vector2=mouth.axis
		var outline:PackedVector2Array=primary.polygon
		var crossing:=approach(outline,mouth.origin,axis,rect.size.length())
		# A multi-road union can have another road between this arm and
		# the dominant one. The first contacted through lane defines the lip.
		for neighbor in zone.roads.values():
			if neighbor==member or neighbor==primary or neighbor.node.finish!=main.finish:continue
			var other:=approach(neighbor.polygon,mouth.origin,axis,rect.size.length())
			if not other.is_empty() and (crossing.is_empty() or mouth.origin.distance_to(other.position)<mouth.origin.distance_to(crossing.position)):
				crossing=other
				outline=neighbor.polygon
		var normal:Vector2=crossing.get("normal",axis)
		var origin:Vector2=crossing.get("position",mouth.origin)
		var side:=Vector2(-axis.y,axis.x)
		var l:=approach(member.polygon,mouth.origin,side,branch.width*3.)
		var r:=approach(member.polygon,mouth.origin,-side,branch.width*3.)
		var width:float=branch.width*.5
		if not l.is_empty() and not r.is_empty():
			width=maxf(.125,l.position.distance_to(r.position)*.5)
		if not crossing.is_empty():
			var lip:=_lip(outline,axis,origin,width,normal)
			origin=lip[0]
			normal=lip[1]
		var offset:float=local.get("offset",branch.junction_offset)
		var angle:float=local.get("angle",branch.junction_angle)
		# Near-parallel contacts must not flip material ownership.
		var limit:=deg_to_rad(74.)
		normal=axis.rotated(clampf(axis.angle_to(normal)+deg_to_rad(angle),-limit,limit))
		var handles:Vector2=local.get("tangents",branch.junction_tangents)
		var feather:float=local.get("blend",branch.junction_blend) if mode==Mode.FEATHER else 0.
		var half:float=width/maxf(.25,axis.dot(normal))
		var center:=origin+axis*offset
		var extent:=absf(offset)+maxf(absf(handles.x),absf(handles.y))+half+feather+1.
		# A diagonal strip can leave a window on two sides. The centreline's
		# exit alone would reject half its width and leave a step at the cut.
		var divide:Vector2=mouth.origin-axis*maxf(0.,(mouth.origin-rect.get_center()).dot(axis))
		var g:={"outward":axis,"portal":divide,"mouth_width":width,"center":center,"cut_normal":normal,"half":half,"handles":handles,
			"softness":feather,"rect":rect,"blend":true,"distance":extent,"height":main.deck_lift(),
			"cap":false,"tint":main.tint,"tile_angle":main.tile_angle,"style":_style(main)}
		if mixed and mode in [Mode.AUTO,Mode.CUT]:
			g.lip=local.get("lip",branch.junction_lip)
			g.asphalt=branch.finish==4
			g.height+=branch.tar_height()-main.tar_height()
			g.wear=local.get("wear",branch.junction_wear)
		member.seams.append(g)
		var opposite:=g.duplicate()
		opposite.merge({"cap":true,"style":_style(branch),"tile_angle":branch.tile_angle,"tint":branch.tint},true)
		if g.has("lip"):opposite.asphalt=main.finish==4
		primary.seams.append(opposite)
		zone.get_or_add("mouths",[]).append({"road":branch,"end":mouth.end,"cut":g})
		found=true
	if found:
		for item in legacy:
			member.seams.append({"portal":item[0].origin,"outward":item[0].axis,"rect":rect,
				"blend":true,"distance":item[1],"height":primary.lift,"style":_style(main),
				"tile_angle":main.tile_angle,"tint":main.tint})
	return found
