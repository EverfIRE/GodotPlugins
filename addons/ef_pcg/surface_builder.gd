@tool
extends RefCounted
const Backend = preload("backend.gd")
## Build one local-space road or plaza. No writes to Terrain3D maps.
const Cuts=preload("res://addons/ef_pcg/road_sections.gd")
const STEP := 0.32
var vertices := PackedVector3Array()
var indices := PackedInt32Array()
var coordinates := PackedVector2Array()
var is_route := false
var borders := PackedFloat32Array()
var outline := PackedVector3Array()
var wall_loop:=PackedVector3Array()
var custom_outline:=false
var data: Object
var frame: Transform3D
var inverse: Transform3D
var lift: float
var width: float
var ends := Vector2.ZERO
var run_length := 0.0
var blend_length := 0.0
var width_samples := PackedVector2Array()
var cross_steps := 2


func _set_widths(path: Path3D) -> void:
	width = path.width
	if path.is_plaza or not path.curve:
		return
	if not path.curve.closed:
		ends = path.terminal_widths
	blend_length = path.width_blend
	var widest := maxf(width,maxf(ends.x,ends.y))
	for extra in Cuts.offsets(path.curve).values():
		widest = maxf(widest,minf(Cuts.MAX_WIDTH,maxf(width,maxf(ends.x,ends.y))+float(extra)))
	cross_steps = maxi(2, ceili(widest / STEP))


func _width_at(station: float) -> float:
	if width_samples.is_empty():
		return width
	return width + Cuts.offset_at(width_samples,station)


func build(path: Path3D, terrain: Node3D) -> ArrayMesh:
	frame = path.global_transform
	if absf(frame.basis.determinant()) < 0.00001:
		return null
	inverse = frame.affine_inverse()
	if path.follow_ground and terrain:
		data = terrain.data
	lift = path.surface_offset + path.course_height()
	if data:
		lift = path.deck_lift()
	_set_widths(path)
	is_route = not path.is_plaza
	if not path.curve:
		return null
	if path.is_plaza:
		_plaza(path.curve)
	else:
		_road(path.curve, path.joints)
		# A constant offset of the centreline would lose the bridge approach.
		custom_outline = custom_outline or not ends.is_zero_approx() or not width_samples.is_empty()
		if path.finish == 3 and path.follow_ground and path.curve and not path.curve.closed and top_vertex_count:
			# End rows can be oblique after editing a cross section. Use their
			# actual segments rather than fading perpendicular to the path.
			var last := top_vertex_count - 1
			var across := cross_steps
			for end in 2:
				if not path.joints[end].is_zero_approx():
					continue
				var a := frame * vertices[0 if end == 0 else last - across]
				var b := frame * vertices[across if end == 0 else last]
				_bin_edge(Vector2(a.x, a.z), Vector2(b.x, b.z))
			for i in top_vertex_count:
				var at := frame * vertices[i]
				borders[i] = minf(borders[i], _border_distance(Vector2(at.x, at.z)))
	if vertices.is_empty() or indices.is_empty():
		return null
	var top_count := indices.size()
	if path.body_depth() > 0.001:
		_skirt(path.body_depth())
	return _assemble(top_count)


var grid_x := PackedFloat32Array()
var centerline: Curve2D
var seams: Array = []
var filling_crossing := false
var edge_bins:={}
var shared:={}

func _bin_edge(a:Vector2,b:Vector2) -> void:
	# UV2 only stores distance out to two metres. Outside that
	# radius an edge cannot contribute to this vertex.
	var lo:=Vector2i(((a.min(b)-Vector2(2.,2.))*.5).floor())
	var hi:=Vector2i(((a.max(b)+Vector2(2.,2.))*.5).floor())
	for x in range(lo.x,hi.x+1):
		for y in range(lo.y,hi.y+1):
			edge_bins.get_or_add(Vector2i(x,y),[]).append([a,b])


func build_sections(path: Path3D, terrain: Node3D, pieces: Array, caps: Array, joins: Array) -> ArrayMesh:
	frame = path.global_transform
	inverse = frame.affine_inverse()
	data = terrain.data if terrain else null
	lift = path.deck_lift()
	_set_widths(path)
	is_route = not path.is_plaza
	seams = joins
	centerline = Curve2D.new()
	centerline.bake_interval = .65
	var points: PackedVector3Array = path.curve.tessellate(5,4.0)
	var profile := Cuts.profile(path.curve,width,path.joints,Cuts.locks(path.curve))
	if profile.get("valid",false) and (profile.repaired or path.curve.has_meta(Cuts.WIDTH_KEY) or path.curve.has_meta(Cuts.KEY) or not ends.is_zero_approx()):
		points = profile.centers
	width_samples = Cuts.width_samples(path.curve,points,width,ends,blend_length)
	for p in points:
		centerline.add_point(Vector2(p.x,p.z))
	run_length = centerline.get_baked_length()
	# Only real dirt boundaries may fade. Clipped window edges are shared
	# with the junction cap and must never produce a crosswise stripe.
	if path.finish == 3:
		var outline_xz: PackedVector2Array = path.footprint
		for i in outline_xz.size():
			_bin_edge(outline_xz[i-1], outline_xz[i])
	_sweep(pieces)
	shared.clear() # Crossing UVs must have separate vertices at every seam.
	edge_bins.clear()
	filling_crossing = true
	for polygon: PackedVector2Array in caps:
		for i in polygon.size():
			if not _at_seam(polygon[i-1],polygon[i]):
				_bin_edge(polygon[i-1],polygon[i])
	_sweep(caps)
	for gate in seams:
		if gate.has("lip"):
			preload("junction_relief.gd").new().apply(self,gate)
	if indices.is_empty():
		return null
	var top_count := indices.size()
	if path.body_depth() > 0.001:
		for polygon in pieces:_outer_skirt(polygon,path.body_depth(),false)
		for polygon in caps:_outer_skirt(polygon,path.body_depth(),true)
	return _assemble(top_count)


func _border_distance(at:Vector2) -> float:
	var nearest:=4.
	for span in edge_bins.get(Vector2i((at*.5).floor()),[]):
		var foot:=Geometry2D.get_closest_point_to_segment(at,span[0],span[1])
		nearest=minf(nearest,at.distance_squared_to(foot))
	return sqrt(nearest)


func _section_vertex(at: Vector2) -> int:
	if shared.has(at):
		return shared[at]
	shared[at]=vertices.size()
	grid_x.append(at.x)
	var local := _road_point(at)
	var p := Vector2(local.x,local.z)
	if filling_crossing:
		# Only the external curb survives. Negative UV2.x encodes junction vertices.
		return _vertex(local,p,-1.-_border_distance(at))
	var station := centerline.get_closest_offset(p)
	var sample := centerline.sample_baked_with_rotation(station)
	var across := (p - sample.origin).dot(sample.y)
	var border := maxf(0., _width_at(station)*.5 - absf(across)) if edge_bins.is_empty() else _border_distance(at)
	return _vertex(local, Vector2(across,station), border)


func _road_point(at: Vector2) -> Vector3:
	var offset := lift
	if not filling_crossing:
		for join in seams:
			if join.get("cap",false):continue
			if join.has("outward") and (at-join.portal).dot(join.outward)<-.001:continue
			var rect: Rect2 = join.rect
			var gap := at.distance_to(at.clamp(rect.position, rect.end))
			if gap < .65:
				offset = lerpf(join.height, lift, smoothstep(0.,.65,gap))
				break
	var point := Vector3(at.x, 0, at.y)
	var h: float = data.get_surface_height(point) if data else NAN
	point.y = (h if is_finite(h) else frame.origin.y) + offset
	return inverse * point


func _at_seam(p: Vector2, q: Vector2) -> bool:
	for join in seams:
		var rect: Rect2 = join.rect
		if not rect.grow(.001).has_point((p+q)*.5):
			continue
		if absf(p.x-q.x)<.0001 and (absf(p.x-rect.position.x)<.0001 or absf(p.x-rect.end.x)<.0001):
			return true
		if absf(p.y-q.y)<.0001 and (absf(p.y-rect.position.y)<.0001 or absf(p.y-rect.end.y)<.0001):
			return true
	return false


func _outer_skirt(polygon: PackedVector2Array, depth: float, cap:bool) -> void:
	filling_crossing=cap
	for i in polygon.size():
		var a := polygon[i-1]
		var b := polygon[i]
		if _at_seam(a,b):
			continue
		var count := maxi(1,ceili(a.distance_to(b)/.25))
		for j in range(count+1):
			var at:=a.lerp(b,float(j)/count)
			var p := _road_point(at)
			p+=inverse.basis*Vector3.UP*preload("junction_profile.gd").adjustment(seams,at,cap)
			var v := _vertex(p,Vector2(p.x,p.z),0.)
			_vertex(p-Vector3.UP*depth,Vector2(p.x,p.z),0.)
			if j:
				indices.append_array(PackedInt32Array([v-2,v,v+1,v-2,v+1,v-1]))


# The terrain renderer and the collision sampler can disagree at a saddle or a cliff.
# Lift only offending faces, sharing corrections across duplicate strip vertices.
func _keep_clear(top_count: int) -> void:
	if not data or lift < .009 or not is_zero_approx(frame.basis.y.x) or not is_zero_approx(frame.basis.y.z):
		return
	var raised := {}
	for i in range(0,top_count,3):
		var a := vertices[indices[i]]
		var b := vertices[indices[i+1]]
		var c := vertices[indices[i+2]]
		var middle := frame * ((a+b+c)/3.)
		var required: float = data.get_surface_height(middle) + .012 - middle.y
		if not is_finite(required) or required <= .0001:
			continue
		for p: Vector3 in [a,b,c]:
			var key := Vector2i(roundi(p.x*1000.),roundi(p.z*1000.))
			raised[key] = maxf(raised.get(key,0.), required)
	if raised.is_empty():
		return
	for i in vertices.size():
		var p := vertices[i]
		var key := Vector2i(roundi(p.x*1000.),roundi(p.z*1000.))
		if raised.has(key):
			vertices[i].y += raised[key] / frame.basis.y.y


func _assemble(top_count: int) -> ArrayMesh:
	_keep_clear(top_count)
	var normals := PackedVector3Array()
	normals.resize(vertices.size())
	normals.fill(Vector3.UP)
	var channels: Dictionary = {}
	if Backend.core:
		channels = Backend.core.surface_channels(vertices, borders, coordinates, frame, {
			"top": top_vertex_count, "route": is_route, "width": width,
			"widths": width_samples, "seams": seams})
	if channels.is_empty():
		channels = _reference_channels()
	coordinates = channels.coordinates
	var uv2: PackedVector2Array = channels.uv2
	# The paired side vertices encode depth below the top edge in metres.
	for i in range(top_vertex_count+1,vertices.size(),2):
		uv2[i].y=1.+(frame.basis*(vertices[i-1]-vertices[i])).length()
	var colors: PackedFloat32Array = channels.colors
	var route: PackedFloat32Array = channels.route
	var kinds: PackedFloat32Array = channels.kinds
	var directions: PackedFloat32Array = channels.directions
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	var flags := 0
	if not colors.is_empty():
		arrays[Mesh.ARRAY_CUSTOM0] = kinds
		arrays[Mesh.ARRAY_CUSTOM1] = colors
		flags = (Mesh.ARRAY_CUSTOM_RGBA_FLOAT << Mesh.ARRAY_FORMAT_CUSTOM0_SHIFT) | (Mesh.ARRAY_CUSTOM_RGBA_FLOAT << Mesh.ARRAY_FORMAT_CUSTOM1_SHIFT)
		arrays[Mesh.ARRAY_CUSTOM3] = directions
		flags |= (Mesh.ARRAY_CUSTOM_RGBA_FLOAT if directions.size()==vertices.size()*4 else Mesh.ARRAY_CUSTOM_RG_FLOAT) << Mesh.ARRAY_FORMAT_CUSTOM3_SHIFT
	if is_route:
		arrays[Mesh.ARRAY_CUSTOM2] = route
		flags |= Mesh.ARRAY_CUSTOM_RGBA_FLOAT << Mesh.ARRAY_FORMAT_CUSTOM2_SHIFT
	arrays[Mesh.ARRAY_VERTEX] = vertices
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_TEX_UV] = coordinates
	arrays[Mesh.ARRAY_TEX_UV2] = uv2
	arrays[Mesh.ARRAY_INDEX] = indices
	var result := ArrayMesh.new()
	result.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays, [], {}, flags)
	result.set_meta("top_indices", top_count)
	return result


var top_vertex_count := 0


func _project(p: Vector3) -> Vector3:
	if data:
		var world := frame * p
		var y: float = data.get_surface_height(world)
		if is_finite(y):
			world.y = y + lift
			return inverse * world
	return p + Vector3.UP * lift


func _vertex(p: Vector3, uv: Vector2, edge: float) -> int:
	vertices.append(p)
	coordinates.append(uv)
	borders.append(edge)
	return vertices.size() - 1


func _triangle(a: int, b: int, c: int) -> void:
	# Godot front faces wind clockwise when viewed from above.
	var u := vertices[b] - vertices[a]
	var v := vertices[c] - vertices[a]
	var cross_y := u.z * v.x - u.x * v.z
	if absf(cross_y) < 0.0000001:
		return
	indices.append(a)
	indices.append(b if cross_y < 0 else c)
	indices.append(c if cross_y < 0 else b)


func _road(curve: Curve3D, joints: PackedVector3Array) -> void:
	if curve.point_count < 2:
		return
	var points := curve.tessellate(5, 4.0)
	var sections:=PackedVector3Array()
	var lateral_rows:=PackedVector3Array()
	# Interpolate the two shoulders across a bend. Applying the full miter
	# to just one dense mesh row makes locally widened shoulders fold back.
	var cut:=Cuts.profile(curve,width,joints,Cuts.locks(curve))
	if cut.get("valid",false) and (cut.repaired or curve.has_meta(Cuts.KEY) or curve.has_meta(Cuts.WIDTH_KEY) or not ends.is_zero_approx()):
		points=cut.centers
		sections=cut.side
		custom_outline=true
	width_samples = Cuts.width_samples(curve,points,width,ends,blend_length)
	if custom_outline:
		var dist:=0.
		for i in points.size():
			if i>0:
				var diff:=points[i]-points[i-1]
				dist+=Vector2(diff.x,diff.z).length()
			sections[i]*=_width_at(dist)/width
		lateral_rows.append(sections[0])
	var centers := PackedVector3Array()
	centers.append(points[0])
	for i in range(1, points.size()):
		var start := centers[-1]
		var length := Vector2(points[i].x - start.x, points[i].z - start.z).length()
		if length < 0.005:
			continue
		run_length += length
		var steps := ceili(length / STEP)
		for j in range(1, steps + 1):
			centers.append(start.lerp(points[i], float(j) / steps))
			if custom_outline:lateral_rows.append(sections[i-1].lerp(sections[i],float(j)/steps))
	if centers.size() < 2:
		return
	var right_edge := PackedVector3Array()
	var station := 0.0
	for i in centers.size():
		var p := centers[i]
		var a := p - centers[i - 1] if i > 0 else centers[1] - p
		var b := centers[i + 1] - p if i + 1 < centers.size() else a
		if i == 0 and not joints[0].is_zero_approx():
			a = -joints[0]
		if i == centers.size()-1 and not joints[1].is_zero_approx():
			b = joints[1]
		if i > 0:
			station += Vector2(a.x,a.z).length()
		var incoming := Vector3(-a.z, 0, a.x).normalized()
		var outgoing := Vector3(-b.z, 0, b.x).normalized()
		var lateral := (incoming + outgoing).normalized()
		if lateral.is_zero_approx():
			lateral = outgoing
		lateral /= maxf(0.6, lateral.dot(outgoing))
		var row_width := _width_at(station)
		# Interpolate shoulder positions, not a product of two changing
		# width and direction vectors. Straight spans stay straight.
		if custom_outline:lateral=lateral_rows[i]/(row_width*.5)
		for j in range(cross_steps + 1):
			var across := (float(j) / cross_steps - 0.5) * row_width
			var v := _project(p + across * lateral)
			var id := _vertex(v, Vector2(across, station), row_width * 0.5 - absf(across))
			if j == 0:
				outline.append(v)
			if j == cross_steps:
				right_edge.append(v)
			if i > 0 and j > 0:
				var prev := id - cross_steps - 1
				_triangle(prev - 1, prev, id)
				_triangle(prev - 1, id, id - 1)
	if custom_outline and ends.is_zero_approx() and width_samples.is_empty():
		# The editable footprint is sparse. Retain the actual projected
		# shoulder samples for the slab walls, including mid-span slopes.
		wall_loop=outline.duplicate()
		var opposite:=right_edge.duplicate()
		opposite.reverse()
		wall_loop.append_array(opposite)
		outline.clear()
		right_edge.clear()
		for j in points.size():
			outline.append(points[j]-sections[j])
			right_edge.append(points[j]+sections[j])
	right_edge.reverse()
	outline.append_array(right_edge)
	top_vertex_count = vertices.size()


func _plaza(curve: Curve3D) -> void:
	if curve.point_count < 3:
		return
	var polygon := PackedVector2Array()
	var contour := curve.tessellate(5, 6.0)
	for p in contour:
		var coord := Vector2(p.x, p.z)
		if not polygon.is_empty() and coord.distance_squared_to(polygon[-1]) < 0.000001:
			continue
		polygon.append(coord)
	if polygon.size() > 2 and polygon[0].distance_squared_to(polygon[-1]) < 0.000001:
		polygon.resize(polygon.size() - 1)
	if polygon.size() < 3 or Geometry2D.triangulate_polygon(polygon).is_empty():
		return
	for i in polygon.size():
		var p := polygon[i]
		var q := polygon[(i+1) % polygon.size()]
		var steps := maxi(1, ceili(p.distance_to(q) / STEP))
		for j in steps:
			var at := p.lerp(q, float(j) / steps)
			outline.append(_project(Vector3(at.x, 0, at.y)))
	if data:
		for i in polygon.size():
			var at := frame * Vector3(polygon[i].x,0.,polygon[i].y)
			polygon[i] = Vector2(at.x,at.z)
	for i in polygon.size():
		_bin_edge(polygon[i-1],polygon[i])
	_sweep([polygon])


# World-space junction windows and all remaining road contours use the same 25 cm grid.
# All contours at a time are swept with even/odd fill, including the holes left by cuts.
func _sweep(contours: Array) -> void:
	var cuts := PackedFloat32Array()
	for loop: PackedVector2Array in contours:
		for pt in loop:
			cuts.append(pt.y)
	if cuts.size() < 3:
		return
	cuts.sort()
	if centerline or data:
		for step in range(ceili(cuts[0]*4.),ceili(cuts[-1]*4.)):
			cuts.append(step*.25)
		cuts.sort()
	for i in range(1, cuts.size()):
		var z0 := cuts[i-1]
		var z1 := cuts[i]
		if z1 - z0 < 0.00001:
			continue
		var edges: Array[Vector2] = []
		var middle := (z0 + z1) * 0.5
		for loop: PackedVector2Array in contours:
			for k in loop.size():
				var p := loop[k]
				var q := loop[(k + 1) % loop.size()]
				if (p.y > middle) == (q.y > middle):
					continue
				var slope := (q.x - p.x) / (q.y - p.y)
				edges.append(Vector2(p.x + slope * (z0 - p.y), p.x + slope * (z1 - p.y)))
		edges.sort_custom(func(a: Vector2, b: Vector2): return a.x + a.y < b.x + b.y)
		for k in range(1, edges.size(), 2):
			_fill_strip(z0, z1, edges[k - 1], edges[k])
	top_vertex_count = vertices.size()


func _fill_strip(z0: float, z1: float, left: Vector2, right: Vector2) -> void:
	var inner_lo := ceilf(maxf(left.x,left.y)*4.)*.25
	var inner_hi := floorf(minf(right.x,right.y)*4.)*.25
	if inner_hi-inner_lo > .5 and maxf(absf(left.y-left.x),absf(right.y-right.x)) > .32:
		# Isolate the two sloping edges, so a long glancing edge cannot
		# force high tessellation across the entire interior of a platform.
		_fill_band(z0,z1,left,Vector2(inner_lo,inner_lo))
		_fill_band(z0,z1,Vector2(inner_lo,inner_lo),Vector2(inner_hi,inner_hi))
		_fill_band(z0,z1,Vector2(inner_hi,inner_hi),right)
	else:
		_fill_band(z0,z1,left,right)


func _fill_band(z0: float, z1: float, left: Vector2, right: Vector2) -> void:
	# A steep side in XZ can span many metres in a very narrow band of Z.
	var span := maxf(z1 - z0, maxf(absf(left.y-left.x),absf(right.y-right.x)))
	var steps := maxi(1, ceili(span / (.25 if centerline or data else STEP)))
	var previous := PackedInt32Array()
	for j in range(steps + 1):
		var t := float(j) / steps
		var z := lerpf(z0, z1, t)
		var start := lerpf(left.x, left.y, t)
		var end := lerpf(right.x, right.y, t)
		var row := PackedInt32Array()
		var x := start
		while true:
			if centerline:
				row.append(_section_vertex(Vector2(x,z)))
			else:
				var at:=Vector2(x,z)
				if shared.has(at):
					row.append(shared[at])
				else:
					# Euclidean distance handles horizontal edges, corners and recesses.
					var v := _road_point(at) if data else _project(Vector3(x, 0, z))
					shared[at]=_vertex(v,at,_border_distance(at))
					row.append(shared[at])
			if x >= end - 0.00001:
				break
			var stride := .25 if centerline or data else STEP
			x = minf(end, (floorf(x / stride + 0.0001) + 1.0) * stride)
		if not previous.is_empty():
			_stitch(previous, row)
		previous = row


func _stitch(upper: PackedInt32Array, lower: PackedInt32Array) -> void:
	var i := 0
	var j := 0
	while i + 1 < upper.size() or j + 1 < lower.size():
		var advance_upper := j + 1 == lower.size()
		if not advance_upper and i + 1 < upper.size():
			advance_upper = (grid_x[upper[i+1]] <= grid_x[lower[j+1]]) if centerline else (coordinates[upper[i+1]].x <= coordinates[lower[j+1]].x)
		if advance_upper:
			_triangle(upper[i], upper[i+1], lower[j])
			i += 1
		else:
			_triangle(upper[i], lower[j+1], lower[j])
			j += 1


func _skirt(depth: float) -> void:
	var start := vertices.size()
	var wall:=outline if wall_loop.is_empty() else wall_loop
	for p in wall:
		_vertex(p, Vector2(p.x, p.z), 0.0)
		_vertex(p - Vector3.UP * depth, Vector2(p.x, p.z), 0.0)
	indices.append_array(_wall_indices(start,wall.size()))


# A sampled PCGODOT strip has an existing top and material. Use its exact
# perimeter, including both end rows, to close the exposed slab downwards.
static func close_strip(tool:SurfaceTool,columns:int,down:Vector3) -> void:
	var arrays:=tool.commit_to_arrays()
	var points:PackedVector3Array=arrays[Mesh.ARRAY_VERTEX]
	if columns<2 or points.size()<columns*2 or points.size()%columns!=0:return
	var last:=points.size()-columns
	var loop:=PackedInt32Array()
	for j in columns:loop.append(j)
	for i in range(columns*2-1,points.size(),columns):loop.append(i)
	for j in range(points.size()-2,last-1,-1):loop.append(j)
	for i in range(last-columns,0,-columns):loop.append(i)
	var first:=points.size()
	for i in loop.size():
		var id:=loop[i]
		var next:=loop[(i+1)%loop.size()]
		var outside:=down.cross(points[next]-points[id]).normalized()
		tool.set_normal(outside)
		tool.set_uv(arrays[Mesh.ARRAY_TEX_UV][id])
		tool.set_uv2(arrays[Mesh.ARRAY_TEX_UV2][id])
		tool.add_vertex(points[id])
		tool.add_vertex(points[id]+down)
	for index in _wall_indices(first,loop.size()):tool.add_index(index)

static func _wall_indices(first:int,count:int) -> PackedInt32Array:
	var result:=PackedInt32Array()
	for i in count:
		var a:=first+i*2
		var b:=first+(i+1)%count*2
		result.append_array(PackedInt32Array([a,b,b+1,a,b+1,a+1]))
	return result

func _reference_channels() -> Dictionary:
	var uv2 := PackedVector2Array()
	uv2.resize(vertices.size())
	for i in vertices.size():
		uv2[i] = Vector2(borders[i], 1.0 if i >= top_vertex_count else 0.0)
	var route := PackedFloat32Array()
	if is_route:
		route.resize(vertices.size()*4)
	var kinds := PackedFloat32Array()
	var colors := PackedFloat32Array()
	var directions := PackedFloat32Array()
	var blends := []
	var stride:=2
	for seam in seams:
		if seam.has("cut_normal"):stride=4
		if seam.blend and seam.distance>0.:
			blends.append(seam)
	if not blends.is_empty():
		kinds.resize(vertices.size()*4)
		colors.resize(vertices.size()*4)
		directions.resize(vertices.size()*stride)
	for i in vertices.size():
		var world := frame * vertices[i]
		var at := Vector2(world.x, world.z)
		# The mineral layer stays fixed in world metres. Store path-space
		# coordinates separately for markings, grooves and the approach fade.
		if is_route and i < top_vertex_count and borders[i] >= 0.:
			var fade := 1.
			for join in seams:
				if join.has("cut_normal"):continue
				var window: Rect2 = join.rect
				var distance := at.distance_to(at.clamp(window.position,window.end))
				var reach:float=join.distance
				if distance < reach:
					fade = minf(fade, smoothstep(.04*reach,reach,distance))
			route[4*i] = coordinates[i].x
			route[4*i+1] = coordinates[i].y
			route[4*i+2] = _width_at(coordinates[i].y)*.5
			route[4*i+3] = fade
		coordinates[i] = at
		if blends.is_empty():
			continue
		var best := INF
		for seam in blends:
			var rect: Rect2 = seam.rect
			var gap := at.distance_to(at.clamp(rect.position,rect.end))
			# Carry complete style data one extra grid diagonal beyond the
			# last visible vertex so interpolation cannot morph the finish ID.
			if not seam.get("cap",false) and seam.has("outward") and (at-seam.portal).dot(seam.outward)<-.001:continue
			var normalized:float=gap/seam.distance
			var mix_amount:=1.-smoothstep(.028,1.,normalized)
			if seam.has("cut_normal"):
				if seam.cap!=(borders[i]<0.) or gap>(.001 if seam.cap else seam.distance+.5):continue
				var d:=preload("junction_profile.gd").field(seam,at)
				if d < -maxf(.5,seam.softness*.5)-.42:continue
				normalized=gap-d*.001
				mix_amount=clampf(.5+d/maxf(1.,seam.softness),0.,1.)
			elif gap>seam.distance+.48:continue
			if normalized>=best:continue
			best=normalized
			var axis:=Vector2.from_angle(deg_to_rad(seam.tile_angle))
			directions[stride*i]=axis.x
			directions[stride*i+1]=axis.y
			if stride==4:
				directions[stride*i+2]=2.+seam.wear if seam.has("lip") else float(seam.has("cut_normal"))
				directions[stride*i+3]=-absf(seam.lip) if seam.has("lip") else minf(1.,seam.get("softness",0.))
			var style: Vector4 = seam.style
			var tint: Color = seam.tint
			var offset := i*4
			for j in 4:
				kinds[offset+j] = style[j]
			colors[offset] = tint.r
			colors[offset+1] = tint.g
			colors[offset+2] = tint.b
			colors[offset+3] = mix_amount
	return {"coordinates":coordinates, "uv2":uv2, "route":route, "kinds":kinds,
		"colors":colors, "directions":directions}
