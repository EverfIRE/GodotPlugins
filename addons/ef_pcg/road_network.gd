@tool
extends Node3D
## Roads share one top and one collision mesh at a crossing. All clipping is in world XZ.
const Surface = preload("res://addons/ef_pcg/surface.gd")
const Joint=preload("junction_profile.gd")
const GRID := 0.25
const CONTACT := 0.018
const LEVEL_TOLERANCE := 0.095

@export_group("路口网格")
@export var merge_intersections := true:
	set(value):
		merge_intersections = value
		_request()
@export_range(0., 2., .05, "suffix:m") var corner_radius := .55:
	set(value):
		corner_radius = value
		_request()
@export_range(.15, 3., .05, "suffix:m") var junction_margin := .45:
	set(value):
		junction_margin = value
		_request()

var intersections: Array = []


func _request() -> void:
	if is_inside_tree() and get_parent().has_method("_queue_mask"):
		get_parent()._queue_mask()


func resolve() -> void:
	intersections.clear()
	var records := []
	for road in get_children():
		if not road is Surface:
			continue
		road.cover_windows=[]
		if not merge_intersections or not road.join_network or not road.follow_ground \
				or not road.is_visible_in_tree() or road.is_plaza or road.footprint.size() < 3:
			road.reset_sections()
			road._update_covers()
			continue
		var outline := _simplify(road.footprint)
		if outline.size() < 3:
			road.reset_sections()
			continue
		var expanded := Geometry2D.offset_polygon(outline, CONTACT, Geometry2D.JOIN_MITER)
		var priority: int = road.junction_priority * 1000 + [400,300,200,100,500][road.finish] + int(road.width*2.)
		var record := {"node":road, "polygon":outline, "bounds":_bounds(outline).grow(CONTACT),
			"broad":expanded[0] if not expanded.is_empty() else outline, "priority":priority,
			"lift":road.road_lift(),
			"cuts":[], "patches":[], "seams":[]}
		for neighbor in records:
			if not record.bounds.intersects(neighbor.bounds) or absf(record.lift-neighbor.lift)>LEVEL_TOLERANCE:
				continue
			for overlap in Geometry2D.intersect_polygons(record.broad, neighbor.broad):
				if overlap.size() >= 3 and not _continuous(record,neighbor,overlap):
					_add_zone(_bounds(overlap), record, neighbor)
		records.append(record)
	for zone in intersections:
		_resolve_zone(zone)
	for entry in records:
		var road: Surface = entry.node
		for seam in entry.seams:
			if not seam.has("cut_normal"):road.cover_windows.append(seam.rect)
		road._update_covers()
		if entry.cuts.is_empty():
			road.reset_sections()
			continue
		var signature := hash([entry.cuts,entry.patches,entry.seams])
		if road.section_key == signature:
			continue
		var pieces: Array = [entry.polygon]
		for clip in entry.cuts:
			var result := []
			for piece in pieces:
				result.append_array(Geometry2D.clip_polygons(piece, clip))
			pieces = result
		road.set_sections(signature, pieces, entry.patches, entry.seams)


# Matching end sections are a continuation, not an intersection. Only
# ignore the contact halo of that exact shared segment. A second crossing
# between the same two paths must still get its own junction.
static func _continuous(a:Dictionary,b:Dictionary,contact:PackedVector2Array) -> bool:
	if a.node.finish!=b.node.finish or not is_equal_approx(a.lift,b.lift):return false
	for i in 2:
		if a.node.joints[i].is_zero_approx():continue
		var tip:Vector3=a.node.to_global(a.node.curve.get_point_position(0 if i==0 else a.node.curve.point_count-1))
		var center:=Vector2(tip.x,tip.z)
		for k in a.polygon.size():
			var p:Vector2=a.polygon[k-1]
			var q:Vector2=a.polygon[k]
			if center.distance_squared_to((p+q)*.5)>.000001:continue
			for j in b.polygon.size():
				if p.distance_squared_to(b.polygon[j])>.000001 or q.distance_squared_to(b.polygon[j-1])>.000001:continue
				for v in contact:
					if v.distance_to(Geometry2D.get_closest_point_to_segment(v,p,q))>CONTACT*1.8:return false
				return true
	return false

func _add_zone(contact: Rect2, a: Dictionary, b: Dictionary) -> void:
	# Snap the cut planes to the heightfield so they share the same linear edge samples.
	var reach:=corner_radius+junction_margin
	# A local override belongs to this pair. If both arms opt in, respect
	# the tighter limit. Geometric overlap itself must always remain covered.
	var ar:float=a.node.junction_reach
	var br:float=b.node.junction_reach
	if ar>=0. or br>=0.:
		reach=minf(ar,br) if minf(ar,br)>=0. else maxf(ar,br)
	var configured:float=maxf(a.node.junction_radius,b.node.junction_radius)
	if configured>0.:reach=maxf(reach,configured+.1)
	var area := contact.grow(reach)
	var low := (area.position/GRID).floor()*GRID
	var high := (area.end/GRID).ceil()*GRID
	var rect := Rect2(low,high-low)
	var roads := {a.node:a,b.node:b}
	# A crossing may have three or more arms. Merge connected contact regions once.
	var i := 0
	while i < intersections.size():
		var existing: Dictionary = intersections[i]
		if not rect.intersects(existing.rect, true) or not _shares_member(roads, existing.roads):
			i += 1
			continue
		rect = rect.merge(existing.rect)
		roads.merge(existing.roads)
		intersections.remove_at(i)
		i = 0
	intersections.append({"rect":rect,"roads":roads})


static func _shares_member(a: Dictionary, b: Dictionary) -> bool:
	for key in a:
		if b.has(key):
			return true
	return false


func _resolve_zone(zone: Dictionary) -> void:
	var rect: Rect2 = zone.rect
	var primary: Dictionary = zone.roads.values()[0]
	var window := PackedVector2Array([rect.position,Vector2(rect.end.x,rect.position.y),rect.end,Vector2(rect.position.x,rect.end.y)])
	var patches: Array = []
	for member in zone.roads.values():
		if member.priority > primary.priority:
			primary = member
		member.cuts.append(window)
		for fragment in Geometry2D.intersect_polygons(member.polygon, window):
			_union_into(patches, fragment)
	# Only fillet real inside corners, never the artificial cuts at the window border.
	var caps := []
	var radius:=corner_radius
	var tension:=1.
	var local_priority:=-INF
	for part in zone.roads.values():
		var path:Path3D=part.node
		if (path.junction_radius>=0. or path.junction_tension!=1.) and part.priority>local_priority:
			radius=path.junction_radius if path.junction_radius>=0. else corner_radius
			tension=path.junction_tension
			local_priority=part.priority
	for polygon in patches:
		# A boolean union of three arms can leave a microscopic triangular
		# hole. Its outline used to acquire its own full-size kerb and
		# suppress rounding on every other contour in the junction.
		if Geometry2D.is_polygon_clockwise(polygon) and _area(polygon)<.16:continue
		var contour:=_clean_corner(polygon,rect)
		if contour.size()<3:continue
		var round_outer:=radius>.001 and not Geometry2D.is_polygon_clockwise(contour)
		caps.append(_fillet(contour,rect,radius,tension) if round_outer else contour)
	primary.patches.append_array(caps)
	for member in zone.roads.values():
		var winner: Surface = primary.node
		var own: Surface = member.node
		var blend := own.finish != winner.finish or own.pattern_scale != winner.pattern_scale or own.tint != winner.tint or own.seam_strength != winner.seam_strength or own.rim_width != winner.rim_width or (winner.finish in [1,2] and own.tile_angle != winner.tile_angle)
		if Joint.connect_arms(zone,primary,member):blend=false
		var spec := Vector4(winner.finish,winner.pattern_scale,winner.seam_strength,winner.rim_width)
		member.seams.append({"rect":rect, "height":winner.deck_lift(),"blend":blend,"style":spec,
			"tint":winner.tint,"distance":own.junction_blend,"tile_angle":winner.tile_angle})
	zone.patches = caps
	zone.owner = primary.node

static func _area(poly:PackedVector2Array) -> float:
	var total:=0.
	for i in poly.size():total+=(poly[i-1]-poly[0]).cross(poly[i]-poly[0])
	return absf(total)*.5

static func _clean_corner(poly:PackedVector2Array,rect:Rect2) -> PackedVector2Array:
	var result:=poly.duplicate()
	var interior:=rect.grow(-.003)
	var i:=0
	while i<result.size() and result.size()>3:
		var p:=result[i]
		if not interior.has_point(p):
			i+=1
			continue
		var a:=result[i-1]
		var b:=result[(i+1)%result.size()]
		var miss:=p.distance_to(Geometry2D.get_closest_point_to_segment(p,a,b))
		var spike:=(minf(p.distance_to(a),p.distance_to(b))<.85 or a.distance_to(b)<.06) and (p-a).normalized().dot((b-p).normalized())<-.85
		if miss<.003 or spike:
			result.remove_at(i)
			i=maxi(0,i-1)
		else:i+=1
	if Geometry2D.triangulate_polygon(result).is_empty():return poly
	return result


static func _union_into(patches: Array, polygon: PackedVector2Array) -> void:
	var i := 0
	while i < patches.size():
		var joined := Geometry2D.merge_polygons(patches[i], polygon)
		if joined.size() == 1:
			polygon = joined[0]
			patches.remove_at(i)
			i = 0
			continue
		if joined.size() > 1 and Geometry2D.is_polygon_clockwise(joined[1]):
			# Nested contours are filled using the even/odd rule by the mesh sweep.
			patches[i] = joined[0]
			for j in range(1, joined.size()):
				patches.append(joined[j])
			return
		i += 1
	patches.append(polygon)


func _fillet(polygon: PackedVector2Array, rect: Rect2, radius:float, tension:float) -> PackedVector2Array:
	var area := 0.
	for i in polygon.size():
		area += polygon[i-1].cross(polygon[i])
	var result := PackedVector2Array()
	for i in polygon.size():
		var p := polygon[i]
		var a := p-polygon[i-1]
		var b := polygon[(i+1)%polygon.size()]-p
		var turn := a.angle_to(b)
		if turn*area >= 0. or absf(turn)<.13 or absf(turn)>3.05 or not rect.grow(-.005).has_point(p):
			result.append(p)
			continue
		var tangent := tan(absf(turn)*.5)
		var trim := minf(radius*tangent,minf(a.length(),b.length())*.48)
		if trim < .012:
			result.append(p)
			continue
		var direction := a.normalized()
		var origin := p-direction*trim
		var center := origin + Vector2(-direction.y,direction.x)*signf(turn)*(trim/tangent)
		var steps := maxi(3, ceili(absf(turn)*5.))
		var end:=p+b.normalized()*trim
		var arm:=minf(trim*.97,4./3.*(trim/tangent)*tan(absf(turn)*.25)*tension)
		for j in range(steps+1):
			var t:=float(j)/steps
			if is_equal_approx(tension,1.):
				result.append(center + (origin-center).rotated(turn*t))
			else:
				result.append(origin.bezier_interpolate(origin+direction*arm,end-b.normalized()*arm,end,t))
	return polygon if Geometry2D.triangulate_polygon(result).is_empty() else result


static func _bounds(points: PackedVector2Array) -> Rect2:
	var rect := Rect2(points[0],Vector2.ZERO)
	for p in points:
		rect = rect.expand(p)
	return rect


static func _simplify(points: PackedVector2Array) -> PackedVector2Array:
	var result := PackedVector2Array()
	for i in points.size():
		var a := points[i] - points[i-1]
		var b := points[(i+1)%points.size()] - points[i]
		if a.dot(b) <= 0. or absf(a.cross(b)) > .00001:
			result.append(points[i])
	return result
