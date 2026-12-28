@tool
extends RefCounted
## A crossing is always resolved in world space. Each terrain cell references
## every surface that touches it. A road that spans many cells is serialized once.
const Cuts=preload("res://addons/ef_pcg/road_sections.gd")
const Bake = preload("res://addons/ef_pcg/bake_cache.gd")
const Surface = preload("res://addons/ef_pcg/surface.gd")
var town: Node3D
var base := Bake.LOCAL
var old := {}
var sources := {}
var inputs := {}
var prior_parts := {}
var code := ""
var signature := ""
var rebuilt_cells := []
var rebuilt_parts := []
var reused_meshes := 0
var published := {}
var checksums := {}
var previous := {}
var corrupt := {}
var _map := ""
var _preview := ""


func setup(scene: Node3D, store := Bake.LOCAL) -> void:
	town = scene
	base = store
	code = Bake.pipeline()
	sources = Bake.sources()
	_map = FileAccess.get_sha256(Bake.MAP)
	_preview = FileAccess.get_sha256(Bake.PREVIEW)
	signature = Bake.digest([code, _map, _preview, sources])
	previous = Bake.index(base)
	if previous.get("code") == code:
		old = previous
		var saved: Dictionary = Bake.read_file(Bake.INDEX, base).get_meta("checksums", {})
		for file in Bake.files(old):
			var key: String = saved.get(file, "")
			if Bake.intact(base + file, key):
				checksums[file] = key
			else:
				corrupt[file] = true


func _save(payload: Resource, file: String) -> bool:
	if not Bake.publish(payload, file, base):
		return false
	checksums[file] = FileAccess.get_sha256(base + file)
	return not checksums[file].is_empty()


func _coords(bounds: Rect2, span: float) -> Array[Vector2i]:
	var result: Array[Vector2i] = []
	var low := Vector2i((bounds.position / span).floor())
	var high := Vector2i((bounds.end / span).floor())
	for z in range(low.y, high.y + 1):
		for x in range(low.x, high.x + 1):
			result.append(Vector2i(x, z))
	return result


func _depends(bounds: Rect2, ground: Node3D) -> String:
	var inputs_here := []
	var spacing: float = ground.vertex_spacing
	for cell in _coords(bounds.grow(spacing * 2.0), spacing * int(ground.region_size)):
		inputs_here.append([cell, sources.get(cell, "")])
	return Bake.digest([int(ground.region_size), spacing, inputs_here])


func prepare(path: Surface) -> void:
	var key := str(town.get_path_to(path))
	var ground := town.get_node("EditableGround") as Node3D
	var curve := path.curve
	if not curve:
		return
	var points := []
	for i in curve.point_count:
		points.append([curve.get_point_position(i), curve.get_point_in(i), curve.get_point_out(i), curve.get_point_tilt(i)])
	var road := town.get_node("RoadNetwork")
	# A reused page bypasses Surface.rebuild(). Restore its end tangents too,
	# or a continuous seam becomes a new junction on the second bake.
	var joints := path._joint_directions()
	var spec := [path.global_transform, points, curve.closed, curve.bake_interval, joints,
		path.is_visible_in_tree(), path.is_plaza, path.width, path.terminal_widths, path.width_blend, path.follow_ground, path.surface_offset,
		path.thickness, path.collision_enabled, path.grade_terrain, path.datum, path.join_network,
		path.grade_profile, path.grade_blend, path.grade_smoothing,
		path.junction_priority, path.junction_reach, path.junction_blend, path.junction_mode, path.junction_offset, path.junction_angle, path.junction_tangents,
		path.junction_radius, path.junction_tension, path.junction_lip, path.junction_wear, path.junction_ends, path.tile_angle, path.finish, path.tint, path.pattern_scale, path.rim_width, path.seam_strength,
		road.get("merge_intersections"), road.get("junction_margin"), road.get("corner_radius")]
	if curve.has_meta(Cuts.KEY):spec.append(Cuts.locks(curve))
	if curve.has_meta(Cuts.WIDTH_KEY):spec.append([Cuts.WIDTH_KEY,Cuts.offsets(curve)])
	inputs[key] = Bake.digest(spec)
	var info: Dictionary = old.get("parts", {}).get(key, {})
	if info.is_empty() or corrupt.has(info.file) or info.input != inputs[key] or _depends(info.bounds, ground) != info.terrain:
		return
	var data := Bake.read_file(info.file, base)
	if not data or not data.has_meta("part"):
		return
	path.joints = joints
	path.baked_part = data.get_meta("part").duplicate()
	# A nearby footprint can change without touching the actual curb.
	# Track inputs in the index, address payloads only by geometry.
	path.baked_part["edge_stamp"] = info.get("frontage","")
	path.section_key = info.section
	prior_parts[key] = path.baked_part


func _bounds(path: Surface) -> Rect2:
	var rect := Rect2(path.footprint[0], Vector2.ZERO)
	for pt in path.footprint:
		rect = rect.expand(pt)
	if path.draw.mesh:
		var box := path.global_transform * path.draw.mesh.get_aabb()
		rect = rect.merge(Rect2(box.position.x, box.position.z, box.size.x, box.size.z))
	return rect


func _same_trim(a:ArrayMesh,b:ArrayMesh) -> bool:
	if not a or not b:
		return a==b
	return a.surface_get_arrays(0)==b.surface_get_arrays(0)


func _write_surface(path: Surface, key: String, ground: Node3D) -> Dictionary:
	var mesh := path.draw.mesh as ArrayMesh
	var shape := path._shape.shape as ConcavePolygonShape3D
	var old_part: Dictionary = prior_parts.get(key, {})
	if not old_part.is_empty() and mesh == old_part.mesh and path.section_key == old.parts[key].section and path.cover_windows == old_part.get("cover_windows",[]):
		if path.edge_stamp==old_part.get("edge_stamp","") or _same_trim(path.edge_mesh,old_part.get("edge_mesh")):
			reused_meshes+=1
			var info:Dictionary=old.parts[key].duplicate()
			info.frontage=path.edge_stamp
			return info
	var bounds := _bounds(path)
	var payload := Resource.new()
	payload.set_meta("part", {"mesh":mesh, "shape":shape, "footprint":path.footprint, "edge_mesh":path.edge_mesh,"cover_windows":path.cover_windows})
	var content := Bake.digest([code, path.footprint, path.cover_windows, mesh.surface_get_arrays(0) if mesh else [],
			shape.get_faces() if shape else [], path.section_key,
			path.edge_mesh.surface_get_arrays(0) if path.edge_mesh else []])
	var file := "surface_" + content + ".res"
	if not checksums.has(file):
		if not _save(payload, file):
			return {}
		rebuilt_parts.append(key)
	return {"file":file, "input":inputs[key], "terrain":_depends(bounds, ground),
		"section":path.section_key, "bounds":bounds, "frontage":path.edge_stamp}


func _covered(path: Surface) -> bool:
	for zone in town.get_node("RoadNetwork").intersections:
		if zone.roads.has(path) and zone.owner != path and zone.owner.draw.mesh:
			if not path.collision_enabled or zone.owner._shape.shape:
				return true
	return false


func commit() -> bool:
	var ground := town.get_node("EditableGround") as Node3D
	var span: float = int(ground.region_size) * ground.vertex_spacing
	var terrain := {}
	var links := {}
	var patches := {}
	for region: Resource in ground.data.get_regions_active():
		var c: Vector2i = region.location
		if not sources.has(c):
			push_error("Missing Terrain3D region source " + str(c))
			return false
		terrain[c] = region
		links[c] = {}
		patches[c] = []
	if terrain.is_empty() or terrain.size() != sources.size() or town.get("_queued"):
		return false
	preload("res://addons/ef_pcg/frontage.gd").update(town)
	var parts := {}
	var triangles := 0
	var always := []
	for group in Bake.GROUPS:
		for path in town.get_node(group).get_children():
			if not path is Surface:
				continue
			var key := str(town.get_path_to(path))
			var valid: bool = path.draw.mesh != null and (not path.collision_enabled or path._shape.shape != null)
			if not inputs.has(key) or path.footprint.size() < 3 or (not valid and not _covered(path)):
				push_error("无法烘焙路面 " + key)
				return false
			if path.draw.mesh:
				triangles += int(path.draw.mesh.surface_get_array_index_len(0) / 3.0)
			var info := _write_surface(path, key, ground)
			if info.is_empty():
				return false
			parts[key] = info
			var found := false
			for c in _coords(info.bounds, span):
				if links.has(c):
					links[c][key] = [info.file, path.is_visible_in_tree(), path.global_transform]
					found = true
			if not found:
				always.append(key)
	var zones: Array = town.get_node("RoadNetwork").intersections
	for zone in zones:
		for coord in _coords(zone.rect, span):
			if patches.has(coord):
				patches[coord].append(zone.patches)
	var cells := {}
	for c: Vector2i in terrain:
		var fingerprint := Bake.digest([code, c, span, sources[c], links[c], patches[c]])
		var file := "cell_%d_%d_%s.res" % [c.x, c.y, fingerprint]
		if not checksums.has(file):
			var maps: Dictionary = town.get("masks").bake_tile(terrain[c])
			if not maps.has_all(["height","control","coverage"]):
				return false
			var data := Resource.new()
			data.set_meta("location", c)
			data.set_meta("maps", maps)
			data.set_meta("parts", links[c].keys())
			if not _save(data, file):
				return false
			rebuilt_cells.append(c)
		var path: String = Bake.REGIONS + ClassDB.class_call_static(&"Terrain3DUtil", &"location_to_filename", c)
		cells[c] = {"file":file, "mtime":FileAccess.get_modified_time(path), "parts":links[c].keys()}
	if signature != Bake.signature():
		push_error("地图在烘焙过程中有变化，保留原分区索引。")
		return false
	published = {"map":_map, "preview":_preview,
		"code":code, "signature":signature, "transform":town.global_transform,
		"size":int(ground.region_size), "spacing":ground.vertex_spacing, "cells":cells,
		"parts":parts, "always":always, "junctions":zones.size()}
	var index := Resource.new()
	index.set_meta("format", Bake.FORMAT)
	index.set_meta("catalog", published)
	var hashes := {}
	for file in Bake.files(published):
		hashes[file] = checksums[file]
	index.set_meta("checksums", hashes)
	if published != old or not corrupt.is_empty():
		if not Bake.publish(index, Bake.INDEX, base):
			return false
		if base == Bake.LOCAL:
			Bake.retire(published, previous)
	print("PCG_BAKED cells=", cells.size(), " rebuilt=", rebuilt_cells, " surfaces=", parts.size(),
		" reused=", reused_meshes, " new_mesh_files=", rebuilt_parts.size(), " junctions=", zones.size(),
		" triangles=", triangles)
	return true
