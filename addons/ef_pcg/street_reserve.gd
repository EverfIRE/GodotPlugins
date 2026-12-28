@tool
extends RefCounted
## Index the authored curves before the woodland batches / collision are created.
## The streamed map doesn't depend on live PCG surface meshes at this stage.
const CELL := 12.
const Cuts=preload("res://addons/ef_pcg/road_sections.gd")
const MAX_MARGIN := 4.
var cells := {}


func _index(points: PackedVector2Array, radius: float, radii:=PackedFloat32Array()) -> void:
	if points.size()<2:
		return
	var bounds := Rect2(points[0],Vector2.ZERO)
	for point in points:
		bounds = bounds.expand(point)
	for r in radii:radius=maxf(radius,r)
	bounds = bounds.grow(radius + MAX_MARGIN)
	var first := Vector2i((bounds.position/CELL).floor())
	var last := Vector2i((bounds.end/CELL).floor())
	var item := {"path":points,"radius":radius,"bounds":bounds,"radii":radii}
	for x in range(first.x,last.x+1):
		for y in range(first.y,last.y+1):
			var key := Vector2i(x,y)
			if not cells.has(key):
				cells[key] = []
			cells[key].append(item)


func prepare(town: Node3D) -> void:
	for folder in ["RoadNetwork","Pavements"]:
		var group := town.get_node_or_null(folder) as Node3D
		if not group or not group.visible:
			continue
		for node in group.get_children():
			if not node is Path3D or not node.visible or not node.curve or not node.get("width"):
				continue
			var shape := PackedVector2Array()
			var model: Transform3D = group.transform * node.transform
			var points:PackedVector3Array=node.curve.tessellate(5,4.)
			for local in points:
				var p: Vector3 = model * local
				shape.append(Vector2(p.x,p.z))
			_index(shape,0. if node.is_plaza else node.width*.5,Cuts.clearance_radii(node,points))
	var span := town.get_node_or_null("NorthwestViaduct") as Node3D
	if span and span.visible:
		var a := span.position
		var b := span.transform * Vector3(0,0,-span.bridge_length)
		_index(PackedVector2Array([Vector2(a.x,a.z),Vector2(b.x,b.z)]),span.clear_width*.5 + .9)
		# The gap exposes a wider rock slide below the deck.
		var near_end := span.transform * Vector3(0,0,-span.break_station)
		var far_end := span.transform * Vector3(0,0,-span.break_station-span.gap_length)
		_index(PackedVector2Array([Vector2(near_end.x,near_end.z),Vector2(far_end.x,far_end.z)]),span.clear_width + 4.8)


func occupied(origin: Vector3, margin: float) -> bool:
	var p := Vector2(origin.x,origin.z)
	var key := Vector2i((p/CELL).floor())
	if not cells.has(key):
		return false
	for item in cells[key]:
		if not item.bounds.has_point(p):
			continue
		var path: PackedVector2Array = item.path
		var pad: bool = item.radius == 0.
		if pad and Geometry2D.is_point_in_polygon(p,path):
			return true
		var clearance := minf(margin,MAX_MARGIN) + float(item.radius)
		for i in range(0 if pad else 1,path.size()):
			var edge := Geometry2D.get_closest_point_to_segment(p,path[i-1],path[i])
			if not item.radii.is_empty():
				clearance=minf(margin,MAX_MARGIN)+Cuts.radius_on(path,item.radii,i,edge)
			if p.distance_squared_to(edge) < clearance*clearance:
				return true
	return false
