extends RefCounted
## Runtime only. Keep native Terrain3D data, collisions and the corresponding
## paving pages in one window. The editor retains its normal data_directory.
const Bake = preload("res://addons/ef_pcg/bake_cache.gd")
const UNSET := Vector2i(2147483647, 2147483647)
var ground: Node3D
var town: Node3D
var catalog: Dictionary
var active := {}
var wanted := {}
var pending := {}
var resident_parts := {}
var initial_pages := {}
var loaded := 0
var released := 0
var async_batches := 0
var last_point := Vector2.INF
var last_overview := false
var span: float
var lookup_reads := 0
var _retry_ms := 0
var _live := false
var _lookup := {} # bounded CPU-only height queries for distant authored fixtures
var _source_dir := ""
var _player: Node3D
var _overview: Camera3D
var _limit := 64


func configure(scene: Node3D, index: Dictionary) -> void:
	town = scene
	ground = scene.get_node("EditableGround")
	catalog = index
	span = float(index.size) * index.spacing
	_player = scene.get_node_or_null("../Player")
	_overview = scene.get_node_or_null("../OverviewCamera")
	_source_dir = ground.data_directory
	# Must happen before Terrain3D enters the world. Otherwise the extension
	# opens every .res before the first frame and only appears to stream.
	ground.data_directory = ""
	ground.tree_entered.connect(_start, CONNECT_ONE_SHOT)


func configure_live(scene: Node3D) -> void:
	town = scene
	ground = scene.get_node("EditableGround")
	_player = scene.get_node_or_null("../Player")
	_overview = scene.get_node_or_null("../OverviewCamera")
	_source_dir = ground.data_directory
	_live = true
	span = int(ground.region_size) * ground.vertex_spacing
	catalog = {"cells":{}, "size":int(ground.region_size), "spacing":ground.vertex_spacing}
	for c in ground.data.get_region_locations():
		active[c] = true
		catalog.cells[c] = {}
	loaded = active.size()
	tick()


func _start() -> void:
	# Terrain3D initializes with its default region size in an empty directory.
	# load_region sets the native size from the first authored region.
	var position := Vector3.ZERO
	if is_instance_valid(_player):
		position = _player.global_position if _player.is_inside_tree() else _player.get_parent().to_global(_player.position)
	var desired := select(position, false)
	if not desired.is_empty() and int(ground.region_size) != int(catalog.size):
		ground.data.load_region(desired.keys()[0], _source_dir, false)
	move_to(position, false, true)


func tick() -> void:
	var overview := is_instance_valid(_overview) and _overview.is_inside_tree() and _overview.is_current()
	var target := _overview as Node3D if overview else _player
	if not is_instance_valid(target):
		target = ground.get_clipmap_target()
	if not is_instance_valid(target):
		target = town.get_viewport().get_camera_3d()
	if is_instance_valid(target) and target.is_inside_tree():
		move_to(target.global_position, overview)
	elif not pending.is_empty():
		_poll(false)


func select(position: Vector3, overview: bool) -> Dictionary:
	var at := Vector2(position.x, position.z)
	var radius := maxf(0.0, float(town.get("load_radius")))
	return preload("region_selection.gd").select(catalog.cells, active, at, span, radius,
		float(town.get("unload_margin")), overview, _limit)


func move_to(position: Vector3, overview := false, immediate := false) -> void:
	if not position.is_finite():
		return
	var point := Vector2(position.x, position.z)
	var retry := _retry_ms > 0 and Time.get_ticks_msec() >= _retry_ms
	if retry or immediate or overview != last_overview or point.distance_squared_to(last_point) >= 1.0:
		var teleport := not active.has(Vector2i((point / span).floor()))
		immediate = immediate or overview != last_overview or teleport
		last_point = point
		last_overview = overview
		wanted = select(position, overview)
		for c: Vector2i in wanted:
			if active.has(c) or pending.has(c):
				continue
			var files := [_source_dir.path_join(ClassDB.class_call_static(&"Terrain3DUtil", &"location_to_filename", c))]
			if not _live:
				files.append(Bake.directory() + catalog.cells[c].file)
			var jobs := {}
			for file: String in files:
				var requested := not immediate and ResourceLoader.load_threaded_request(file, "", false, ResourceLoader.CACHE_MODE_IGNORE) == OK
				jobs[file] = requested
			pending[c] = jobs
		if pending.is_empty() and active.size() != wanted.size():
			_commit({})
	if not pending.is_empty():
		_poll(immediate)


func _poll(block: bool) -> void:
	if not block:
		for jobs: Dictionary in pending.values():
			for file in jobs:
				if jobs[file] and ResourceLoader.load_threaded_get_status(file) == ResourceLoader.THREAD_LOAD_IN_PROGRESS:
					return
	var pages := {}
	for cell in pending:
		var jobs: Dictionary = pending[cell]
		var resources := []
		for file in jobs:
			if jobs[file]:
				resources.append(ResourceLoader.load_threaded_get(file))
			else:
				resources.append(ResourceLoader.load(file, "", ResourceLoader.CACHE_MODE_IGNORE))
		if not wanted.has(cell):
			continue
		if not (resources[0] is Resource and resources[0].is_class(&"Terrain3DRegion")) or resources[0].region_size != catalog.size:
			push_error("地形分区读取失败 " + str(cell))
			continue
		# A damaged derived page must not drop valid Terrain3D/collision.
		# An absent page makes RegionMasks rasterize the active geometry.
		if not _live and (not resources[1] or resources[1].get_meta("location", UNSET) != cell):
			push_warning("本分区遮罩异常，改用现场生成 " + str(cell))
			resources[1] = null
		pages[cell] = resources
	pending.clear()
	if not block:
		async_batches += 1
	_retry_ms = 0
	for c in wanted:
		if not active.has(c) and not pages.has(c):
			_retry_ms = Time.get_ticks_msec() + 5000
			break
	_commit(pages)


func _commit(pages: Dictionary) -> void:
	var data: Object = ground.data
	var added := {}
	var arrivals := 0
	for c: Vector2i in pages:
		var block: Resource = pages[c][0]
		block.location = c
		block.set_deleted(false)
		block.set_modified(false)
		block.set_edited(false)
		if not data.has_region(c) and data.add_region(block, false) != OK:
			push_error("无法激活地形 " + str(c))
			continue
		if not _live and pages[c][1]:
			added[c] = pages[c][1].get_meta("maps", {})
		arrivals += 1
		active[c] = true
		_lookup.erase(c)
		loaded += 1
	# Hold the last working window if an authored file failed to load.
	if _retry_ms > 0 and active.size() <= _limit:
		wanted.merge(active)
	var removals := 0
	for c in active.keys():
		if not wanted.has(c):
			data.remove_regionl(c, false)
			# remove_regionl only marks a region as deleted for the editor.
			# Release the native reference in this unsaved runtime data set.
			data.get_regions_all().erase(c)
			active.erase(c)
			removals += 1
			released += 1
	if arrivals == 0 and removals == 0:
		return
	# Region map changes rebuild Terrain3D FULL_GAME collision on this signal.
	data.update_maps()
	if ground.instancer and ground.instancer.is_enabled():
		ground.instancer.update_mmis(-1, UNSET, true)
	if not _live:
		bind_surfaces(active.keys())
	if town.is_node_ready():
		town.call("regions_changed", added)
	else:
		initial_pages = added


func bind_surfaces(cells: Array) -> void:
	var used := {}
	for key in catalog.always:
		used[key] = true
	for cell in cells:
		for key in catalog.cells[cell].parts:
			used[key] = true
	for key in resident_parts.keys():
		if not used.has(key):
			town.get_node(key).apply_page({})
			resident_parts.erase(key)
	for key in used:
		if resident_parts.has(key):
			continue
		var part := Bake.read_file(catalog.parts[key].file)
		if part and part.has_meta("part"):
			town.get_node(key).apply_page(part.get_meta("part"))
			resident_parts[key] = true
		else:
			push_error("路面缓存缺失 " + str(key))


func _vertex(v: Vector2i) -> float:
	var size := int(catalog.size)
	var coord := Vector2i(floori(float(v.x) / size), floori(float(v.y) / size))
	var pixel := v - coord * size
	if not catalog.cells.has(coord):
		return NAN
	if active.has(coord):
		var block: Resource = ground.data.get_region(coord)
		if block:
			return _read_pixel(block.height_map, block.control_map, pixel)
	if not _lookup.has(coord):
		var maps := {}
		if _live:
			var file := _source_dir.path_join(ClassDB.class_call_static(&"Terrain3DUtil", &"location_to_filename", coord))
			var region := ResourceLoader.load(file, "Terrain3DRegion", ResourceLoader.CACHE_MODE_IGNORE) as Resource
			if not region:
				return NAN
			maps = {"height":region.height_map, "control":region.control_map}
		else:
			var cell := Bake.read_file(catalog.cells[coord].file)
			if not cell:
				return NAN
			maps = cell.get_meta("maps")
		lookup_reads += 1
		if _lookup.size() >= 4:
			_lookup.erase(_lookup.keys()[0])
		_lookup[coord] = maps
	var tile: Dictionary = _lookup[coord]
	return _read_pixel(tile.height, tile.control, pixel)


static func _read_pixel(height: Image, control: Image, at: Vector2i) -> float:
	var packed: int = ClassDB.class_call_static(&"Terrain3DUtil", &"as_uint", control.get_pixelv(at).r)
	return NAN if ClassDB.class_call_static(&"Terrain3DUtil", &"is_hole", packed) else height.get_pixelv(at).r


## The initial forest is laid out in species order, not geographic order.
## Group far probes for this pass so that a page is read once per neighbourhood.
func planting_heights(planting: Dictionary, land: Node3D) -> Dictionary:
	var batches := {}
	for rows: PackedFloat32Array in planting.values():
		for i in range(0, rows.size(), 6):
			var point := Vector2(rows[i], rows[i+2])
			var cell := Vector2i(((point + Vector2(land.global_position.x, land.global_position.z)) / span).floor())
			if active.has(cell) or not catalog.cells.has(cell):
				continue
			if not batches.has(cell):
				batches[cell] = []
			batches[cell].append(point)
	var heights := {}
	for batch in batches.values():
		for point: Vector2 in batch:
			heights[point] = land.call("ground_height", point.x, point.y)
	return heights


func distant_height(world: Vector3) -> float:
	var sample := Vector2(world.x, world.z) / float(catalog.spacing)
	var lower := Vector2i(sample.floor())
	var f := sample - Vector2(lower)
	if sample.distance_to(sample.round()) * float(catalog.spacing) < 0.01:
		return _vertex(Vector2i(sample.round()))
	var h0 := lerpf(_vertex(lower), _vertex(lower + Vector2i.RIGHT), f.x)
	var h1 := lerpf(_vertex(lower + Vector2i.DOWN), _vertex(lower + Vector2i.ONE), f.x)
	return lerpf(h0, h1, f.y)


func close() -> void:
	# Balance requests even if the player closes the scene mid-transition.
	for jobs: Dictionary in pending.values():
		for file in jobs:
			if jobs[file]:
				ResourceLoader.load_threaded_get(file)
	pending.clear()
	_lookup.clear()
