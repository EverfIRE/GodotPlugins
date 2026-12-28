@tool
extends RefCounted
## The saved RF height is the playable result. Each region stores its most recent
## additive correction so moving a road can remove just that correction, even after reopen.
const Backend = preload("res://addons/ef_pcg/backend.gd")
const Surface = preload("res://addons/ef_pcg/surface.gd")
const Heights = preload("res://addons/ef_pcg/height_tools.gd")
const DELTA := &"linyuan_grade_delta_v1"
const CORE := .32
var _banks := PackedVector2Array()
var _row_start := -100.
var _bank_step := .25
const SMOOTH_RADIUS := .5

var town: Node3D
var terrain: Node3D
var applying := false
var timer: Timer
var entries := {}
# Rectangles use global lattice coordinates, including for negative region locations.
var dirty := {} # Vector2i region -> Rect2i disjoint from all other region work
var changed_regions := {}
var _layout := {} # instance IDs only, so an evicted region can actually be released
var _side := 0
var _step := 0.
var _radius := 0
var changed_samples := 0
var _jobs:=[]
var _partial:={}
var _version:=0
var _reading:=-1

func has_jobs() -> bool:
	return not _jobs.is_empty()

func _begin() -> void:
	if applying or not is_instance_valid(timer) or not town.is_inside_tree():
		return
	poll()
	timer.stop()
	_partial.clear()
	_jobs.clear()
	changed_samples=0
	changed_regions.clear()
	_reading=_version
	# All blocks read the same original height field. Commit only when
	# every block is ready. Later edits invalidate this snapshot.
	for loc in dirty:
		var area:Rect2i=dirty[loc]
		for y in range(area.position.y,area.end.y,26):
			for x in range(area.position.x,area.end.x,40):
				_jobs.append([loc,area.intersection(Rect2i(x,y,40,26))])
	if not _jobs.is_empty():
		town._wake_preview()

func advance() -> void:
	if _reading!=_version:
		_jobs.clear()
		_partial.clear()
		if not dirty.is_empty() and is_instance_valid(timer):
			timer.start()
		return
	var begin:=Time.get_ticks_usec()
	while not _jobs.is_empty() and Time.get_ticks_usec()-begin<8000:
		var task:Array=_jobs.pop_back()
		if not _layout.has(task[0]):
			continue
		var result:=_compute_tile(task[0],task[1])
		if not result.is_empty():
			_partial.get_or_add(task[0],[]).append(result)
	if not _jobs.is_empty():
		return
	var staged:={}
	for loc in _partial:
		var block: Resource=terrain.data.get_region(loc)
		if not block:continue
		var area:Rect2i=_partial[loc][0].area
		for piece in _partial[loc]:
			area=area.merge(piece.area)
		var local:=Rect2i(area.position-_bounds(loc).position,area.size)
		var heights:Image=block.height_map.get_region(local)
		var corrections:=_read_delta(block).get_region(local)
		for piece in _partial[loc]:
			var dst:Vector2i=piece.area.position-area.position
			var rect:=Rect2i(Vector2i.ZERO,piece.area.size)
			heights.blit_rect(piece.height,rect,dst)
			corrections.blit_rect(piece.correction,rect,dst)
		staged[loc]={"area":area,"height":heights,"correction":corrections}
	dirty.clear()
	_partial.clear()
	if not staged.is_empty():
		applying=true
		_commit(staged)
		applying=false



func setup(scene: Node3D) -> void:
	town = scene
	terrain = town.get_node("EditableGround")
	if town.get("shoreline_locks") and town.has_node("ValleyLandform/River"):
		var survey: Resource = town.get("shoreline_locks")
		_banks = survey.get_meta("banks",PackedVector2Array())
		_row_start = survey.get_meta("row_start",-100.)
		_bank_step = survey.get_meta("spacing",.25)
	timer = Timer.new()
	timer.name = "GradeDelay"
	timer.one_shot = true
	timer.wait_time = .18
	town.add_child(timer, false, Node.INTERNAL_MODE_BACK)
	timer.timeout.connect(_begin if Engine.is_editor_hint() and town.has_method("_wake_preview") else flush)
	terrain.data.region_map_changed.connect(_regions_changed, CONNECT_DEFERRED)
	poll(true)


func _regions_changed() -> void:
	if is_instance_valid(timer) and timer.is_inside_tree():
		poll()


func _bounds(loc: Vector2i) -> Rect2i:
	return Rect2i(loc * _side, Vector2i.ONE * _side)


func _region_at(pixel: Vector2i) -> Vector2i:
	# Godot's integer division truncates toward zero.
	return Vector2i(floori(float(pixel.x) / _side), floori(float(pixel.y) / _side))


func _sync_layout(initial: bool) -> void:
	var next := {}
	var touched := {}
	var resized: bool = _side != int(terrain.region_size) or not is_equal_approx(_step, terrain.vertex_spacing)
	_side = int(terrain.region_size)
	_step = terrain.vertex_spacing
	_radius = maxi(1, roundi(SMOOTH_RADIUS / _step))
	if resized:
		entries.clear()
		dirty.clear()
	for block: Resource in terrain.data.get_regions_active():
		var loc: Vector2i = block.location
		next[loc] = block.get_instance_id()
		if resized or next[loc] != _layout.get(loc, 0):
			touched[loc] = true
	for loc in _layout:
		if not next.has(loc):
			dirty.erase(loc)
			touched[loc] = true
	_layout = next
	if not initial:
		# A new tile may carry an old correction. Its four neighbours also gain
		# (or lose) smoothing samples along the first/last few rows.
		for loc in touched:
			_mark(_bounds(loc).grow(_radius))


func _mark(area: Rect2i) -> void:
	_version+=1
	if not area.has_area() or _layout.is_empty():
		return
	var lo := _region_at(area.position)
	var hi := _region_at(area.end - Vector2i.ONE)
	# Never walk a long empty rectangle between distant roads or scattered tiles.
	if (hi.x-lo.x+1) * (hi.y-lo.y+1) >= _layout.size():
		for loc in _layout:
			_queue_tile(loc, area)
	else:
		for z in range(lo.y, hi.y+1):
			for x in range(lo.x, hi.x+1):
				var loc := Vector2i(x, z)
				if _layout.has(loc):
					_queue_tile(loc, area)


func _queue_tile(loc: Vector2i, area: Rect2i) -> void:
	var clipped := area.intersection(_bounds(loc))
	if clipped.has_area():
		dirty[loc] = dirty[loc].merge(clipped) if dirty.has(loc) else clipped


func sculpted(box: AABB) -> void:
	if applying or not is_instance_valid(timer):
		return
	var lo := Vector2(box.position.x,box.position.z)
	var hi := Vector2(box.end.x,box.end.z)
	if not lo.is_finite() or not hi.is_finite():
		return
	var low := Vector2i((lo.min(hi)/_step).floor())
	var rect := Rect2i(low, Vector2i((hi.max(lo)/_step).ceil()) - low + Vector2i.ONE).grow(_radius)
	for item in entries.values():
		if item.bounds.intersects(rect):
			_mark(rect)
			timer.start()
			break


func poll(initial := false) -> void:
	if applying or not is_instance_valid(timer):
		return
	_sync_layout(initial)
	var keep := {}
	for group in [town.get_node("RoadNetwork"),town.get_node("Pavements")]:
		for path in group.get_children():
			if not path is Surface or not path.grade_terrain or not path.curve or not path.is_visible_in_tree() or path.footprint.size() < 3:
				continue
			var id: int = path.get_instance_id()
			var key := hash([path.footprint,path.global_transform,path.datum,path.grade_blend,
				path.grade_smoothing,path.follow_ground,path.is_plaza,path.surface_offset,path.grade_profile,
				path.grade_order, path.control_grading, path.curve.get_baked_points() if path.control_grading or not path.follow_ground or not path.grade_profile.is_empty() else null])
			if entries.has(id) and entries[id].key == key:
				keep[id] = entries[id]
				continue
			if entries.has(id):
				_mark(entries[id].bounds)
			var polygon: PackedVector2Array = path.footprint
			var border := Curve2D.new()
			border.bake_interval = .6
			var rect := Rect2(polygon[0], Vector2.ZERO)
			for p in polygon:
				border.add_point(p)
				rect = rect.expand(p)
			border.add_point(polygon[0])
			var grow: float = path.grade_blend + CORE + SMOOTH_RADIUS
			rect = rect.grow(grow)
			var low := Vector2i((rect.position/_step).floor())
			var size := Vector2i((rect.end/_step).ceil()) - low + Vector2i.ONE
			var info := {"key":key, "bounds":Rect2i(low,size), "border":border,
				"polygon":polygon, "node":path, "line":_profile(path)}
			if path.is_plaza and path.control_grading and info.line.size()>1:
				info.faces=Heights.plaza_faces(info.line)
			if path.control_grading and (not path.is_plaza or info.has("faces")):
				# Lock the four lattice vertices supporting each control point,
				# including the two sides of a region seam.
				var pins := {}
				for i in path.curve.point_count:
					var point: Vector3 = path.to_global(path.curve.get_point_position(i))
					var grid := Vector2(point.x,point.z)/_step
					var base := Vector2i(grid.floor())
					for offset in [Vector2i.ZERO,Vector2i.RIGHT,Vector2i.DOWN,Vector2i.ONE]:
						var cell: Vector2i = base+offset
						var dist := grid.distance_squared_to(Vector2(cell))
						if not pins.has(cell) or dist < pins[cell].x:
							pins[cell] = Vector2(dist,point.y)
				info.pins = pins
			keep[id] = info
			if not initial:
				_mark(info.bounds)
	for id in entries:
		if not keep.has(id):
			_mark(entries[id].bounds)
	entries = keep
	if not initial and not dirty.is_empty() and (not has_jobs() or _reading!=_version):
		timer.start()


static func _profile(path: Surface) -> PackedVector3Array:
	var line := PackedVector3Array()
	if path.control_grading:
		if path.is_plaza:
			var heights:=Heights.levels(path)
			if heights.is_empty():return line
			heights.sort()
			if heights[-1]-heights[0]<.0001:
				return PackedVector3Array([Vector3(0.,Heights.majority(heights),0.)])
		for p in path.curve.tessellate(5,4.):
			line.append(path.to_global(p))
		if path.is_plaza and not line.is_empty() and not line[0].is_equal_approx(line[-1]):
			line.append(line[0])
	elif not path.grade_profile.is_empty():
		var stops := path.grade_profile
		var baseline := path.global_position.y - path.datum
		if path.is_plaza or stops.size() == 1:
			return PackedVector3Array([Vector3(0.,baseline+stops[0].y,0.)])
		var ribbon := Curve2D.new()
		for p in path.curve.tessellate(5,4.):
			var w := path.to_global(p)
			ribbon.add_point(Vector2(w.x,w.z))
		var length := ribbon.get_baked_length()
		if length < .01:
			return line
		var fractions := PackedFloat32Array([0.,1.])
		for station in stops:
			fractions.append(clampf(station.x,0.,1.))
		for i in range(1,ribbon.point_count-1):
			fractions.append(ribbon.get_closest_offset(ribbon.get_point_position(i))/length)
		fractions.sort()
		var index := 0
		for t in fractions:
			var point := ribbon.sample_baked(t*length)
			if not line.is_empty() and point.distance_squared_to(Vector2(line[-1].x,line[-1].z))<.00001:
				continue
			while index+2<stops.size() and stops[index+1].x < t:
				index += 1
			var a := stops[index]
			var b := stops[index+1]
			var weight := clampf((t-a.x)/maxf(b.x-a.x,.0001),0.,1.)
			line.append(Vector3(point.x,baseline+lerpf(a.y,b.y,weight),point.y))
	elif not path.is_plaza and not path.follow_ground:
		for p in path.curve.tessellate(5,4.):
			line.append(path.to_global(p))
	return line


static func _road_height(line: PackedVector3Array, p: Vector2, fallback: float) -> float:
	var best := INF
	var value := fallback
	for i in range(1,line.size()):
		var a := Vector2(line[i-1].x,line[i-1].z)
		var b := Vector2(line[i].x,line[i].z)
		var v := b-a
		var t := clampf((p-a).dot(v)/maxf(.000001,v.length_squared()),0.,1.)
		var d := p.distance_squared_to(a+v*t)
		if d < best:
			best = d
			value = lerpf(line[i-1].y,line[i].y,t)
	return value


func fit_profiles() -> void:
	poll()
	for item in entries.values():
		if item.node.control_grading or not item.node.grade_profile.is_empty():
			_mark(item.bounds)
	flush()


func all() -> void:
	poll()
	for item in entries.values():
		_mark(item.bounds)
	for block: Resource in terrain.data.get_regions_active():
		if block.has_meta(DELTA):
			dirty[block.location] = _bounds(block.location)
	flush()


func flush() -> void:
	_jobs.clear()
	_partial.clear()
	if applying or not is_instance_valid(timer) or not town.is_inside_tree() or not terrain.data:
		return
	# A timer may fire in the same frame that a region or a path disappeared.
	poll()
	timer.stop()
	changed_samples = 0
	changed_regions.clear()
	if dirty.is_empty():
		return
	applying = true
	var start := Time.get_ticks_msec()
	# A read phase followed by one commit. Each tile sees the exact same unmodified
	# inputs at its borders, regardless of load order or the previous bake.
	var staged := {}
	for loc in dirty:
		var result := _compute_tile(loc, dirty[loc])
		if not result.is_empty():
			staged[loc] = result
	dirty.clear()
	if not staged.is_empty():
		_commit(staged)
		print("路基与铺装修正 %d 个分区，%d 个高度点，耗时 %d ms" % [changed_regions.size(),changed_samples,Time.get_ticks_msec()-start])
	applying = false


func _commit(staged: Dictionary) -> void:
	var release_edited: Array[Resource] = []
	var empty_delta := PackedByteArray()
	empty_delta.resize(_side * _side * 4)
	var collisions := {}
	for loc in staged:
		var item: Dictionary = staged[loc]
		var area: Rect2i = item.area
		var block: Resource = terrain.data.get_region(loc)
		var dst: Vector2i = area.position - _bounds(loc).position
		var local := Rect2i(Vector2i.ZERO, area.size)
		block.height_map.blit_rect(item.height, local, dst)
		var delta := _read_delta(block)
		delta.blit_rect(item.correction, local, dst)
		var bytes := delta.get_data()
		if bytes == empty_delta:
			block.remove_meta(DELTA)
		else:
			block.set_meta(DELTA, bytes)
		block.calc_height_range()
		terrain.data.set_region_modified(loc, true)
		if not block.edited:
			release_edited.append(block)
			block.edited = true
		changed_regions[loc] = area
		# Full collision tiles also read one extra vertex from the next region.
		collisions[loc] = true
		if dst.x == 0:
			collisions[loc + Vector2i.LEFT] = true
		if dst.y == 0:
			collisions[loc + Vector2i.UP] = true
		if dst == Vector2i.ZERO:
			collisions[loc - Vector2i.ONE] = true
	terrain.data.calc_height_range(false)
	terrain.data.update_maps(ClassDB.class_get_integer_constant(&"Terrain3DRegion", &"TYPE_HEIGHT"), false, false)
	for block in release_edited:
		block.edited = false
	if terrain.collision and terrain.collision_mode != ClassDB.class_get_integer_constant(&"Terrain3DCollision", &"DISABLED"):
		if terrain.collision.is_dynamic_mode():
			terrain.collision.update(Vector2i(2147483647,2147483647),true)
		else:
			for loc in collisions:
				if _layout.has(loc):
					terrain.collision.update(loc, false)
	var limits: Vector2 = terrain.data.get_height_range()
	for area: Rect2i in changed_regions.values():
		var box := AABB(Vector3(area.position.x*_step,limits.x-1.,area.position.y*_step),
			Vector3(area.size.x*_step,limits.y-limits.x+2.,area.size.y*_step))
		terrain.data.maps_edited.emit(box)


func _read_delta(block: Resource) -> Image:
	if block.has_meta(DELTA):
		var bytes: PackedByteArray = block.get_meta(DELTA)
		if bytes.size() == _side*_side*4:
			return Image.create_from_data(_side,_side,false,Image.FORMAT_RF,bytes)
	return Image.create(_side,_side,false,Image.FORMAT_RF)


func _compute_tile(loc: Vector2i, area: Rect2i) -> Dictionary:
	# When extending the terrain, a new region needs work only at affected
	# footprints. A region carrying prior corrections also needs their removal.
	var active := area if terrain.data.get_region(loc).has_meta(DELTA) else Rect2i()
	var paths := []
	for item in entries.values():
		var clip := area.intersection(item.bounds)
		if clip.has_area():
			active = active.merge(clip) if active.has_area() else clip
			paths.append(item)
	if not active.has_area():
		return {}
	var patch := active.grow(_radius)
	var size := patch.size
	var surface := Image.create(size.x,size.y,false,Image.FORMAT_RF)
	var previous := Image.create(size.x,size.y,false,Image.FORMAT_RF)
	# Missing neighbours are not a sea-level height sample.
	surface.fill(Color(NAN,0,0))
	var lo := _region_at(patch.position)
	var hi := _region_at(patch.end - Vector2i.ONE)
	for z in range(lo.y,hi.y+1):
		for x in range(lo.x,hi.x+1):
			var neighbour := Vector2i(x,z)
			if not _layout.has(neighbour):
				continue
			var block: Resource = terrain.data.get_region(neighbour)
			var bounds := _bounds(neighbour)
			var source := patch.intersection(bounds)
			var dest := source.position - patch.position
			source.position -= bounds.position
			surface.blit_rect(block.height_map,source,dest)
			if block.has_meta(DELTA):
				previous.blit_rect(_read_delta(block),source,dest)
	var original := surface.get_data().to_float32_array()
	var edits := previous.get_data().to_float32_array()
	var src := original.duplicate()
	for i in src.size():
		src[i] -= edits[i]
	var protect := PackedFloat32Array()
	protect.resize(src.size())
	protect.fill(INF)
	var apron := PackedFloat32Array()
	apron.resize(src.size())
	var tie_in := PackedFloat32Array()
	tie_in.resize(src.size())
	var tie_weight := PackedFloat32Array()
	tie_weight.resize(src.size())
	# The protected bank suppresses ordinary grading. A deliberate crossing
	# carries its own short, continuous shoulder through that mask.
	var bank_support := PackedFloat32Array()
	bank_support.resize(src.size())
	var priority := PackedInt32Array()
	priority.resize(src.size())
	var influence := PackedFloat32Array()
	var sums := PackedFloat32Array()
	var total := PackedFloat32Array()
	var ceiling := PackedFloat32Array()
	influence.resize(src.size())
	sums.resize(src.size())
	total.resize(src.size())
	ceiling.resize(src.size())
	ceiling.fill(INF)
	for item in paths:
		var clip := active.intersection(item.bounds)
		var path: Surface = item.node
		var frame := path.global_transform
		var relative := frame.origin.y-path.datum
		var feather := path.grade_blend
		var border: Curve2D = item.border
		var polygon: PackedVector2Array = item.polygon
		for z in range(clip.position.y,clip.end.y):
			var k := (z-patch.position.y)*size.x + clip.position.x - patch.position.x - 1
			for x in range(clip.position.x,clip.end.x):
				k += 1
				var at := Vector2(x,z)*_step
				var distance := 0.
				if not Geometry2D.is_point_in_polygon(at,polygon):
					distance = at.distance_to(border.get_closest_point(at))
					if distance >= feather+CORE:
						continue
				# Quintic smootherstep, zero slope and zero curvature at both ends.
				var t := clampf((distance-CORE)/feather,0.,1.)
				var alpha := 1.-t*t*t*(t*(t*6.-15.)+10.)
				if path.control_grading and not _banks.is_empty():
					var apron_width := minf(1.85, CORE+feather)
					bank_support[k] = maxf(bank_support[k], 1.-smoothstep(.36,apron_width,distance))
				var target: float
				var weight := alpha*alpha*alpha
				if (path.control_grading or not path.grade_profile.is_empty()) and not item.line.is_empty():
					if item.line.size()==1:
						target=item.line[0].y
					elif item.has("faces"):
						target=Heights.plaza_height(item.faces,at)
						if not is_finite(target):target=_road_height(item.line,at,frame.origin.y)
					else:
						target=_road_height(item.line,at,frame.origin.y)
					# Preserve the legacy approach at the far edge but carry the
					# intersecting plateau across its shoulder without a vertical lip.
					apron[k] = maxf(apron[k],alpha)
					var strength := alpha*alpha / ((distance+.35)*(distance+.35))
					tie_in[k] += target*strength
					tie_weight[k] += strength
					# Keep the walking core authoritative. Do not blend the old
					# smoothing pass into a plateau when two shoulders overlap.
					if distance <= (.36 if path.control_grading else (.14 if path.is_plaza else CORE)):
						var rank := (4 if path.is_plaza else 3) if distance == 0. else (2 if path.is_plaza else 1)
						if path.control_grading:
							rank += 5
							if item.has("pins") and item.pins.has(Vector2i(x,z)):
								target = item.pins[Vector2i(x,z)].y
								rank = 11
							rank+=12*path.grade_order
						if rank > priority[k]:
							ceiling[k] = target
							priority[k] = rank
						elif rank == priority[k]:
							ceiling[k] = minf(ceiling[k],target)
					weight = 2.*strength
				elif path.follow_ground:
					var stride := size.x*_radius
					var mean := .25*(src[k-_radius]+src[k+_radius]+src[k-stride]+src[k+stride])
					if not is_finite(mean):
						# One-sided sampling would tilt the road at an unpopulated edge.
						mean = src[k]
					target = src[k] + relative + clampf((mean-src[k])*path.grade_smoothing,-.09,.09)
				else:
					target = frame.origin.y if path.is_plaza else _road_height(item.line,at,frame.origin.y)
					target -= maxf(0.,.035-path.surface_offset)
					if distance <= CORE:
						ceiling[k] = minf(ceiling[k],target)
					weight *= 1.+99.*alpha*alpha
				if not is_finite(target):
					continue
				if not path.control_grading and path.grade_profile.is_empty() and distance <= (.0 if path.is_plaza else .35):
					protect[k] = minf(protect[k],target)
				influence[k] = maxf(influence[k],alpha)
				sums[k] += (target-src[k])*weight
				total[k] += weight
	var changed := Rect2i()
	var solved := {}
	if Backend.raster:
		# The terrain owner gathers neighbours once. Pass an immutable snapshot
		# to the kernel and stage only the resulting local dirty rectangle.
		var fields := {"src":src, "influence":influence, "priority":priority,
				"apron":apron, "protect":protect, "tie_in":tie_in, "tie_weight":tie_weight,
				"ceiling":ceiling, "sums":sums, "total":total, "bank_support":bank_support}
		var shore := {}
		if not _banks.is_empty():
			shore = {"banks":_banks, "step":_step, "position":town.global_position,
					"row_start":_row_start, "bank_step":_bank_step}
		solved = Backend.raster.resolve_grading(original, edits, patch, _radius, fields, shore)
	if not solved.is_empty():
		changed = solved.changed
		changed_samples += solved.count
		original = solved.original
		edits = solved.edits
	else:
		for z in range(_radius, size.y-_radius):
			for x in range(_radius, size.x-_radius):
				var k := z*size.x+x
				if influence[k] == 0. and edits[k] == 0.:
					continue
				var shore_mix := 1.
				if priority[k] < 6 and not _banks.is_empty():
					var row := roundi(((patch.position.y+z)*_step-town.global_position.z-_row_start)/_bank_step)
					if row>=0 and row<_banks.size():
						var sample_x := (patch.position.x+x)*_step-town.global_position.x
						if sample_x>=_banks[row].x and sample_x<=_banks[row].y:
							# A locked cell must still lose the LAST road's delta.
							# Skipping it leaves islands after retract, delete or undo.
							shore_mix = 0.
						# Fade the shoulder into both the sides and the ends of the
						# protected bridge abutments, even on a meander.
						elif not priority[k] and sample_x >= _banks[row].x-8. and sample_x <= _banks[row].y+8.:
							const WIDTH := 1.95
							var nearest := WIDTH*WIDTH
							var reach := ceili(WIDTH/_bank_step)
							for r in range(maxi(0,row-reach),mini(_banks.size(),row+reach+1)):
								var gap := maxf(0.,maxf(_banks[r].x-sample_x,sample_x-_banks[r].y))
								var dz := (r-row)*_bank_step
								nearest = minf(nearest,gap*gap+dz*dz)
							shore_mix = smoothstep(0.,WIDTH,sqrt(nearest))
				var change := sums[k] / maxf(total[k],.0000001) * influence[k]
				var next := ceiling[k] if is_finite(ceiling[k]) else src[k]+change
				if apron[k] > 0. and is_finite(protect[k]) and not is_finite(ceiling[k]):
					next = lerpf(protect[k],tie_in[k]/maxf(.000001,tie_weight[k]),apron[k])
				shore_mix = maxf(shore_mix, bank_support[k])
				var restore := influence[k] == 0. or shore_mix == 0.
				next = src[k] if restore else lerpf(src[k],next,shore_mix)
				if not is_finite(next) or (absf(next-original[k]) < .00001 and not (restore and edits[k] != 0.)):
					continue
				original[k] = next
				edits[k] = original[k]-src[k]
				var cell := Rect2i(Vector2i(x,z), Vector2i.ONE)
				changed = changed.merge(cell) if changed.has_area() else cell
				changed_samples += 1
	if not changed.has_area():
		return {}
	surface.set_data(size.x,size.y,false,Image.FORMAT_RF,original.to_byte_array())
	previous.set_data(size.x,size.y,false,Image.FORMAT_RF,edits.to_byte_array())
	return {"area":Rect2i(patch.position+changed.position,changed.size),
		"height":surface.get_region(changed), "correction":previous.get_region(changed)}
