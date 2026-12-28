@tool
extends RefCounted
## CPU pages are exact Terrain3D regions. Only the GPU copies have an apron,
## so an unloaded neighbour is never needed to read or write a cache entry.
const Backend = preload("res://addons/ef_pcg/backend.gd")
const Surface = preload("res://addons/ef_pcg/surface.gd")
const CHANNELS := {"height":"sculpt_heights", "control":"sculpt_control", "coverage":"paving_coverage"}
const SOIL := 1
const PAVING := 2
const ALL := SOIL | PAVING

var tiles := {} # Vector2i -> {height, control, coverage} Images
var slots := {} # Vector2i -> persistent array layer, independent of Terrain3D's layer order
var uploads := 0
var _town: Node3D
var _terrain: Node3D
var _meadow: Node3D
var _size := 0
var _step := 0.0
var _sources := {}
var _ranges := {}
var _polygons := {}
var _capacity := 0
var _textures := {}
var _index: ImageTexture


func setup(town: Node3D) -> void:
	_town = town
	_terrain = town.get_node("EditableGround")
	_meadow = town.get_node("MeadowSward")


## Offline baking only touches the requested region. Keep the saved images
## independent of Terrain3D resources and GPU neighbour padding.
func bake_tile(region: Resource) -> Dictionary:
	var bins := {region.location:[]}
	_collect(bins)
	var coverage := rasterize(bins[region.location], region.location,
			int(_terrain.region_size), _terrain.vertex_spacing)
	return {"height":region.height_map.duplicate(), "control":region.control_map.duplicate(),
			"coverage":coverage}


func cells_in(bounds: AABB) -> Array:
	var result := []
	var metres: float = float(_terrain.region_size) * _terrain.vertex_spacing
	var rect := Rect2(Vector2(bounds.position.x, bounds.position.z), Vector2(bounds.size.x, bounds.size.z)).abs()
	if not rect.position.is_finite() or not rect.end.is_finite():
		return tiles.keys()
	for key: Vector2i in tiles:
		if Rect2(Vector2(key) * metres, Vector2.ONE * metres).intersects(rect, true):
			result.append(key)
	return result


## On an ordinary stream step pass just the arriving cached pages. Terrain edits
## invalidate their own height/control, path edits compare old and new footprints.
func sync(cached: Dictionary = {}, dirty: Array = [], geometry_changed := false) -> void:
	uploads = 0
	if not _terrain.data:
		return
	var reset: bool = _size != int(_terrain.region_size) or _step != _terrain.vertex_spacing
	if reset:
		_size = int(_terrain.region_size)
		_step = _terrain.vertex_spacing
		_sources.clear()
		_polygons.clear()
		tiles.clear()
		slots.clear()
		_capacity = 0
	var active := {}
	for region: Resource in _terrain.data.get_regions_active():
		active[region.location] = region
	var topology := reset
	var changed := {}
	var recalc := {}
	for key: Vector2i in tiles.keys():
		if active.has(key):
			continue
		tiles.erase(key)
		slots.erase(key)
		_sources.erase(key)
		_polygons.erase(key)
		changed[key] = ALL
		topology = true
	for key: Vector2i in active:
		var region: Resource = active[key]
		var fresh: bool = not tiles.has(key) or _sources[key] != region.get_instance_id()
		var use_cache := cached.get(key) is Dictionary and _valid(cached[key])
		if not fresh and not dirty.has(key) and not use_cache and not geometry_changed:
			continue
		var page: Dictionary = tiles.get(key, {})
		if fresh:
			_polygons.erase(key)
			_sources[key] = region.get_instance_id()
			topology = true
		if fresh or dirty.has(key) or use_cache:
			var source: Dictionary = cached[key] if use_cache else page
			var from_terrain: bool = not use_cache or dirty.has(key) \
					or source.height.get_format() != region.height_map.get_format() \
					or source.control.get_format() != region.control_map.get_format()
			var height: Image = region.height_map if from_terrain else source.height
			var control: Image = region.control_map if from_terrain else source.control
			var coverage: Image = source.get("coverage")
			if fresh or dirty.has(key) or height != page.height or control != page.control or coverage != page.coverage:
				tiles[key] = {"height":height, "control":control, "coverage":coverage}
				changed[key] = ALL if fresh or coverage != page.coverage else SOIL
		if geometry_changed or (fresh and not use_cache):
			recalc[key] = []
	if not recalc.is_empty():
		_collect(recalc)
		for key: Vector2i in recalc:
			if not tiles[key].coverage or _polygons.get(key) != recalc[key]:
				_polygons[key] = recalc[key]
				tiles[key].coverage = rasterize(recalc[key], key, _size, _step)
				changed[key] = int(changed.get(key, 0)) | PAVING
	if not topology and changed.is_empty():
		return
	if topology:
		_assign_slots()
	_upload(changed, topology)
	# The terrain needs its shoulder mask even while grass cells are detached.
	if _town.get("paint"):
		_town.paint.update_verges(changed, tiles, _size, _step)
	if _meadow.get("cells") and _meadow.cells.data:
		_meadow.cells.changed_regions(changed, _size * _step)
		if Engine.is_editor_hint() and geometry_changed and _town.has_node("Woodland"):
			_town.get_node("Woodland").recheck_routes()
	var ranges := {}
	for key in active:
		ranges[key] = active[key].height_range
	if topology or _ranges != ranges:
		_ranges = ranges
		_meadow.set_resident_regions(ranges, _size * _step)


func _valid(tile: Dictionary) -> bool:
	for name in CHANNELS:
		var image := tile.get(name) as Image
		if not image or image.has_mipmaps() or image.get_size() != Vector2i(_size, _size):
			return false
	return tile.coverage.get_format() == Image.FORMAT_R8


func _collect(bins: Dictionary) -> void:
	for group in [_town.get_node("RoadNetwork"), _town.get_node("Pavements")]:
		for path in group.get_children():
			if path is Surface and path.is_visible_in_tree():
				_bin(path.footprint, bins)
	for zone in _town.get_node("RoadNetwork").intersections:
		for polygon in zone.patches:
			_bin(polygon, bins)


func _bin(polygon: PackedVector2Array, bins: Dictionary) -> void:
	if polygon.size() < 3:
		return
	var bounds := Rect2(polygon[0], Vector2.ZERO)
	for p in polygon:
		bounds = bounds.expand(p)
	var metres: float = float(_terrain.region_size) * _terrain.vertex_spacing
	# Surface.rebuild() mutates its PackedVector2Array in place. Keep one
	# immutable snapshot shared by all cells crossed by this polygon.
	var snapshot := PackedVector2Array()
	for key: Vector2i in bins:
		if bounds.intersects(Rect2(Vector2(key) * metres, Vector2.ONE * metres)):
			if snapshot.is_empty():
				snapshot = polygon.duplicate()
			bins[key].append(snapshot)


## Evaluate scan intersections in a single global sample grid, then clip the
## integer span to this page. Adjacent blocks make identical rounding choices.
static func rasterize(polygons: Array, key: Vector2i, size: int, step: float) -> Image:
	var image := Image.create(size, size, false, Image.FORMAT_R8)
	fill_polygons(image,polygons,key*size,step)
	return image


static func fill_polygons(image:Image, polygons:Array, origin:Vector2i, step:float, margin:=0) -> void:
	var size:=image.get_size()
	if polygons.is_empty():
		return
	if Backend.raster and not image.has_mipmaps() and image.get_format() in [Image.FORMAT_R8, Image.FORMAT_L8]:
		var output: PackedByteArray = Backend.raster.fill_polygons(
				image.get_data(), size, polygons, origin, step, margin)
		if not output.is_empty():
			image.set_data(size.x, size.y, false, image.get_format(), output)
			return
	for polygon: PackedVector2Array in polygons:
		if polygon.size() < 3:
			continue
		var scan := {}
		var a := polygon[-1] / step
		for point in polygon:
			var b := point / step
			var first := maxi(origin.y, ceili(minf(a.y, b.y) - .5))
			var end := mini(origin.y + size.y, ceili(maxf(a.y, b.y) - .5))
			for row in range(first, end):
				if not scan.has(row):
					scan[row] = []
				scan[row].append(a.x + (row + .5 - a.y) * (b.x - a.x) / (b.y - a.y))
			a = b
		for row in scan:
			var spans: Array = scan[row]
			spans.sort()
			for i in range(1, spans.size(), 2):
				var left := maxi(0, floori(spans[i - 1]) - origin.x - margin)
				var right := mini(size.x, ceili(spans[i]) - origin.x + margin)
				if left < right:
					var top:=maxi(0,row-origin.y-margin)
					var bottom:=mini(size.y,row-origin.y+1+margin)
					image.fill_rect(Rect2i(left, top, right-left, bottom-top), Color.WHITE)


func _assign_slots() -> void:
	# Keep existing layers when walking from one cell to another. The tiny
	# lookup image uses one texel per region, never one texel per terrain vertex.
	var occupied := {}
	for layer in slots.values():
		occupied[layer] = true
	var next := 0
	for key in tiles:
		if slots.has(key):
			continue
		while occupied.has(next):
			next += 1
		slots[key] = next
		next += 1


func _bind(name: String, value: Variant) -> void:
	for material: ShaderMaterial in [_meadow._leaf_material, _meadow._petal_material]:
		material.set_shader_parameter(name, value)


func _upload(changed: Dictionary, topology: bool) -> void:
	if tiles.is_empty():
		_capacity = 0
		_textures.clear()
		_index = null
		_bind("sculpt_index", null)
		for channel in CHANNELS:
			_bind(CHANNELS[channel], null)
		_bind("has_sculpt", false)
		return
	var rebuild := _capacity < tiles.size() or _capacity > tiles.size() * 3
	if rebuild:
		if _capacity > tiles.size() * 3:
			slots.clear()
			_assign_slots()
		_capacity = tiles.size() + mini(4, tiles.size() >> 2)
		var first: Vector2i = tiles.keys()[0]
		for channel in CHANNELS:
			var layers: Array[Image] = []
			var sample: Image = tiles[first][channel]
			var blank := Image.create(_size + 2, _size + 2, false, sample.get_format())
			layers.resize(_capacity)
			layers.fill(blank)
			for key in tiles:
				layers[slots[key]] = padded(key, channel)
			var texture := Texture2DArray.new()
			if texture.create_from_images(layers) != OK:
				push_error("Cannot create grass region array: " + channel)
				_capacity = 0
				return
			_textures[channel] = texture
			_bind(CHANNELS[channel], texture)
		uploads = tiles.size()
	else:
		# Border samples also change when a neighbour leaves or arrives.
		var update := {}
		for key: Vector2i in changed:
			for z in range(-1, 2):
				for x in range(-1, 2):
					var cell := key + Vector2i(x, z)
					if tiles.has(cell):
						update[cell] = int(update.get(cell, 0)) | int(changed[key])
		for key in update:
			for channel in CHANNELS:
				var flag := PAVING if channel == "coverage" else SOIL
				if int(update[key]) & flag:
					_textures[channel].update_layer(padded(key, channel), slots[key])
		uploads = update.size()
	if topology or rebuild:
		var first: Vector2i = tiles.keys()[0]
		var rect := Rect2i(first, Vector2i.ONE)
		for key: Vector2i in slots:
			rect = rect.merge(Rect2i(key, Vector2i.ONE))
		var index := Image.create(rect.size.x, rect.size.y, false, Image.FORMAT_RF)
		for key: Vector2i in slots:
			index.set_pixelv(key - rect.position, Color(float(slots[key] + 1), 0, 0))
		_index = ImageTexture.create_from_image(index)
		_bind("sculpt_index", _index)
		_bind("sculpt_grid", Vector4(rect.position.x, rect.position.y, _size, _step))
		_bind("has_sculpt", true)


## Include the eight neighbouring strips/corners for bilinear filtering. At the
## outer edge replicate the last real sample instead of sampling height zero.
func padded(key: Vector2i, channel: String) -> Image:
	var image: Image = tiles[key][channel]
	var out := Image.create(_size + 2, _size + 2, false, image.get_format())
	for z in range(-1, 2):
		for x in range(-1, 2):
			var neighbour := key + Vector2i(x, z)
			var present := tiles.has(neighbour)
			var source: Image = tiles[neighbour][channel] if present else image
			var dx := x if present else -x
			var dz := z if present else -z
			var area := Rect2i(_size - 1 if dx < 0 else 0, _size - 1 if dz < 0 else 0,
					_size if x == 0 else 1, _size if z == 0 else 1)
			var target := Vector2i(_size + 1 if x > 0 else x + 1, _size + 1 if z > 0 else z + 1)
			out.blit_rect(source, area, target)
	return out
