@tool
extends RefCounted
## Low frequency tint and grass density are independent. Red/green = dryness
## and coverage. Blue/alpha = density and coverage. All coordinates in map metres.
const Ecology = preload("res://addons/ef_pcg/ecology_profile.gd")
const Layer = preload("res://addons/ef_pcg/ecology_layer.gd")
const Masks = preload("res://addons/ef_pcg/region_masks.gd")
const Surface = preload("res://addons/ef_pcg/surface.gd")
const CORNER := Vector2(-192,-128)
const SIZE := Vector2i(1536,1024)
const SCALE := 4.0
var natural_border := {}
var map: Image
var texture: ImageTexture
var coverage: Image
var shoulders: ImageTexture
var _loose: Image
var loose_shoulders: ImageTexture
var _dirt_paths := {}
var owner: Node3D
var _ground: Node3D
var _material: Resource
var layer: Layer
var dirty_boxes: Array[Rect2i] = []

func attach(town: Node3D, data: Layer) -> void:
	owner = town
	layer = data
	coverage = Image.create(SIZE.x,SIZE.y,false,Image.FORMAT_R8)
	coverage.generate_mipmaps()
	shoulders = ImageTexture.create_from_image(coverage)
	# Only the finish classification needs a second image. The precise 25 cm
	# suppression mask, including junctions and authored cutouts, is untouched.
	_loose = Image.create(SIZE.x >> 1, SIZE.y >> 1, false, Image.FORMAT_R8)
	_loose.generate_mipmaps()
	loose_shoulders = ImageTexture.create_from_image(_loose)
	for group in [owner.get_node("RoadNetwork"), owner.get_node("Pavements")]:
		group.child_entered_tree.connect(_watch_finish)
		group.child_exiting_tree.connect(_forget_finish)
		for path in group.get_children():
			_watch_finish(path)
	map = Image.create(SIZE.x, SIZE.y, false, Image.FORMAT_RGBA8)
	var forest = owner.get_node_or_null("Woodland")
	if forest and forest.get("boundary_mode"):
		# The border is generated first. User strokes and erasers overlay it.
		natural_border = {"points":forest.boundary.stations,"radius":2.35,"strength":.78,"dry":.55,"density":.40}
		_stamp(natural_border,Rect2i(Vector2i.ZERO,SIZE))
	for key in layer.strokes():
		_stamp(layer.records[key], Rect2i(Vector2i.ZERO, SIZE))
	texture = ImageTexture.create_from_image(map)
	_ground = owner.get_node("EditableGround")
	_ground.material_changed.connect(_bind_ground)
	_ground.tree_entered.connect(_bind_ground, CONNECT_DEFERRED)
	_bind_ground()
	owner.get_node("MeadowSward")._leaf_material.set_shader_parameter("ly_paint", texture)
	owner.get_node("MeadowSward")._leaf_material.set_shader_parameter("ly_verge",shoulders)
	owner.get_node("MeadowSward")._leaf_material.set_shader_parameter("ly_loose_verge",loose_shoulders)
	owner.get_node("MeadowSward")._leaf_material.set_shader_parameter("ly_brush_active",true)
	owner.get_node("MeadowSward")._leaf_material.set_shader_parameter("ly_town_day", owner.has_node(Ecology.DAY))
	layer.patched.connect(_changed)


# Terrain3D rebuilds its shader when editor tools change. It restores only
# serialized parameters, then notifies property_list_changed. Keep generated
# images out of ground_material.tres and rebind the existing GPU textures.
func _bind_ground() -> void:
	if not is_instance_valid(_ground) or not _ground.is_inside_tree():
		return
	if _material != _ground.material:
		if _material and _material.property_list_changed.is_connected(_bind_ground):
			_material.property_list_changed.disconnect(_bind_ground)
		_material = _ground.material
		if _material:
			_material.property_list_changed.connect(_bind_ground)
	if not _material:
		return
	var rid: RID = _material.get_material_rid()
	if not rid.is_valid():
		return
	RenderingServer.material_set_param(rid, "ly_paint", texture.get_rid())
	RenderingServer.material_set_param(rid, "ly_paint_offset", Vector2(owner.global_position.x, owner.global_position.z))
	RenderingServer.material_set_param(rid, "ly_verge", shoulders.get_rid())
	RenderingServer.material_set_param(rid, "ly_loose_verge", loose_shoulders.get_rid())
	RenderingServer.material_set_param(rid, "ly_brush_active", true)
	RenderingServer.material_set_param(rid, "ly_town_day", owner.has_node(Ecology.DAY))


# A material-only change leaves the coverage polygon identical. Listen for
# finish changes separately so switches and undo update even on a static path.
func _watch_finish(path: Node) -> void:
	if not path is Surface:
		return
	var callback := _finish_changed.bind(path)
	if not path.surface_changed.is_connected(callback):
		path.surface_changed.connect(callback)
	_dirt_paths[path.get_instance_id()] = path.finish == 3


func _forget_finish(path: Node) -> void:
	var callback := _finish_changed.bind(path)
	if path is Surface and path.surface_changed.is_connected(callback):
		path.surface_changed.disconnect(callback)
	_dirt_paths.erase(path.get_instance_id())


func _finish_changed(path: Surface) -> void:
	var id := path.get_instance_id()
	if _dirt_paths.get(id) == (path.finish == 3):
		return
	_dirt_paths[id] = path.finish == 3
	if path.footprint.is_empty() or not path.is_visible_in_tree():
		return
	var bounds := AABB(Vector3(path.footprint[0].x,0.,path.footprint[0].y),Vector3.ZERO)
	for p in path.footprint:
		bounds = bounds.expand(Vector3(p.x,0.,p.y))
	var bins := {}
	for key in owner.masks.cells_in(bounds):
		bins[key] = []
	if not bins.is_empty():
		_refresh_loose(bins, int(_ground.region_size))


func _refresh_loose(bins: Dictionary, side: int) -> void:
	if not owner.has_node(Ecology.DAY) or bins.is_empty():
		return
	# apply_page restores footprints before region arrival. Use those same
	# polygons on baked and live paths, without requiring a new cache format.
	for group in [owner.get_node("RoadNetwork"), owner.get_node("Pavements")]:
		for path in group.get_children():
			if path is Surface and path.finish == 3 and path.is_visible_in_tree():
				owner.masks._bin(path.footprint, bins)
	var half := side >> 1
	for key: Vector2i in bins:
		var rect := Rect2i(key*half - Vector2i(CORNER*SCALE*.5),Vector2i.ONE*half)
		if bins[key].is_empty():
			_loose.fill_rect(rect, Color.BLACK)
		else:
			var image := Masks.rasterize(bins[key], key, half, 2./SCALE)
			_loose.blit_rect(image, Rect2i(Vector2i.ZERO,rect.size),rect.position)
	_loose.generate_mipmaps()
	loose_shoulders.update(_loose)


func update_verges(dirty: Dictionary, pages: Dictionary, side: int, spacing: float) -> void:
	if not shoulders or not is_equal_approx(spacing,1.0/SCALE):
		return
	var changed := false
	var bins := {}
	for loc: Vector2i in dirty:
		if (int(dirty[loc]) & 2) == 0:
			continue
		var rect := Rect2i(loc*side-Vector2i(CORNER*SCALE),Vector2i.ONE*side)
		if not Rect2i(Vector2i.ZERO,SIZE).intersects(rect):
			continue
		if pages.has(loc):
			coverage.blit_rect(pages[loc].coverage,Rect2i(Vector2i.ZERO,rect.size),rect.position)
			bins[loc] = []
		else:
			coverage.fill_rect(rect,Color.BLACK)
			_loose.fill_rect(Rect2i(rect.position/2,rect.size/2),Color.BLACK)
		changed = true
	if changed:
		coverage.generate_mipmaps()
		shoulders.update(coverage)
		_refresh_loose(bins, side)


func _pixels(rect: Rect2) -> Rect2i:
	var lo := Vector2i(((rect.position - CORNER) * SCALE).floor())
	var hi := Vector2i(((rect.end - CORNER) * SCALE).ceil())
	return Rect2i(lo,hi-lo).grow(1).intersection(Rect2i(Vector2i.ZERO,SIZE))

func _changed(now: Dictionary, old: Dictionary) -> void:
	dirty_boxes.clear()
	for patch: Dictionary in [old,now]:
		for item in patch.values():
			if item != null and item.kind == "patch":
				var area := _pixels(Layer.bounds(item))
				if area.has_area() and not dirty_boxes.has(area):
					dirty_boxes.append(area)
	if dirty_boxes.is_empty():
		return
	var strokes := layer.strokes()
	for area in dirty_boxes:
		map.fill_rect(area, Color(0,0,0,0))
		if not natural_border.is_empty():
			_stamp(natural_border,area)
		for id in strokes:
			if _pixels(Layer.bounds(layer.records[id])).intersects(area):
				_stamp(layer.records[id], area)
	texture.update(map)

func _stamp(item: Dictionary, area: Rect2i) -> void:
	var r: float = item.radius
	for centre: Vector2 in item.points:
		var rect := _pixels(Rect2(centre,Vector2.ZERO).grow(r)).intersection(area)
		for y in range(rect.position.y,rect.end.y):
			for x in range(rect.position.x,rect.end.x):
				var distance := (CORNER + Vector2(x+.5,y+.5)/SCALE).distance_to(centre)
				if distance >= r:
					continue
				var blend := (1.0-smoothstep(.55*r,r,distance)) * float(item.strength)
				var c := map.get_pixel(x,y)
				if item.get("erase", false):
					c.g *= 1.0-blend
					c.a *= 1.0-blend
				else:
					if item.dry >= 0.0:
						c.g = blend + c.g*(1.0-blend)
						c.r = lerpf(c.r,item.dry,blend/maxf(c.g,.00001))
					if item.density >= 0.0:
						c.a = blend + c.a*(1.0-blend)
						c.b = lerpf(c.b,item.density,blend/maxf(c.a,.00001))
				map.set_pixel(x,y,c)

func sample(p: Vector2) -> Color:
	var xy := Vector2i(((p-CORNER)*SCALE).floor())
	return map.get_pixelv(xy) if Rect2i(Vector2i.ZERO,SIZE).has_point(xy) else Color(0,0,0,0)
