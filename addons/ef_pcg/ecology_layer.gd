@tool
extends Resource
## Survey-relative transforms, persistent exclusions and brush strokes. Slots
## are never serialized. One resource is shared by the map and its preview.
signal patched(changes: Dictionary, prior: Dictionary)
@export_storage var records: Dictionary = {}
@export_storage var next_order := 1
const Ecology = preload("res://addons/ef_pcg/ecology_profile.gd")
const RULE := "meadow1"
const Cuts=preload("res://addons/ef_pcg/road_sections.gd")
const SEED := Ecology.SEED
const START := Ecology.START
const CELL := 8.0

static func cell(point: Vector2) -> Vector2i:
	return Vector2i(((point - START) / CELL).floor())

static func origin(key: Vector2i) -> Vector2:
	return START + Vector2(key) * CELL

static func candidate(key: Vector2i, index: int) -> String:
	return "%s:%d:%d:%d:%d" % [RULE, SEED, key.x, key.y, index]

static func fresh(kind: String) -> String:
	return kind + "/" + Crypto.new().generate_random_bytes(12).hex_encode()

func previous(batch: Dictionary) -> Dictionary:
	var before := {}
	for key in batch:
		before[key] = records.get(key)
	return before

func patch(batch: Dictionary) -> void:
	var old := previous(batch)
	for key in batch:
		if batch[key] == null:
			records.erase(key)
		else:
			records[key] = batch[key].duplicate(true)
			next_order = maxi(next_order, int(batch[key].get("order", 0)) + 1)
	patched.emit(batch, old)
	emit_changed()

static func point(record: Dictionary) -> Vector2:
	var pose: Transform3D = record.pose
	return Vector2(pose.origin.x, pose.origin.z)

static func bounds(record: Dictionary) -> Rect2:
	var points: PackedVector2Array = record.points
	var box := Rect2(points[0], Vector2.ZERO)
	for pos in points:
		box = box.expand(pos)
	return box.grow(record.radius)

func strokes() -> Array:
	var result := []
	for key in records:
		if records[key].kind == "patch" and not records[key].get("deleted", false):
			result.append(key)
	result.sort_custom(func(x,y): return records[x].order < records[y].order)
	return result

func unmatched() -> PackedStringArray:
	var missing := PackedStringArray()
	for key: String in records:
		var item: Dictionary = records[key]
		if item.kind != "grass" or not item.has("source_cell"):
			continue
		if key != candidate(item.source_cell, item.index) or item.index < 0 or item.index >= 960:
			missing.append(key)
	return missing

const SURVEY = preload("res://addons/ef_pcg/profile.gd").SURVEY

# Query authored paths even when a distant streaming tile is not resident.
# No shapes, overrides or input points are changed by this check.
static func reserved(pos: Vector2, tall: bool) -> bool:
	var survey: JSON = SURVEY
	if not survey or not survey.data is Dictionary:
		return false
	for r in survey.data.get("clearings", []):
		if pos.x>r[0] and pos.x<r[2] and pos.y>r[1] and pos.y<r[3]:
			return true
	if tall:
		for line in survey.data.get("sight", []):
			var a := Vector2(line[0][0],line[0][2])
			var b := Vector2(line[1][0],line[1][2])
			if pos.distance_to(Geometry2D.get_closest_point_to_segment(pos,a,b))<1.35:
				return true
	return false

static func conflicts_with_route(town: Node3D, record: Dictionary) -> bool:
	var pos := point(record)
	if reserved(pos,record.kind=="tree"):
		return true
	for group_name in ["RoadNetwork","Pavements"]:
		var group := town.get_node_or_null(group_name)
		if not group:
			continue
		for path in group.get_children():
			if not path is Path3D or not path.visible or not path.curve or not path.get("width"):
				continue
			var line := PackedVector2Array()
			var mat: Transform3D = group.transform * path.transform
			var points:PackedVector3Array=path.curve.tessellate(5,4.)
			for source in points:
				var world: Vector3 = mat * source
				line.append(Vector2(world.x,world.z))
			if path.is_plaza:
				if Geometry2D.is_point_in_polygon(pos,line):
					return true
			else:
				var radii:=Cuts.clearance_radii(path,points)
				for i in range(1,line.size()):
					var foot:=Geometry2D.get_closest_point_to_segment(pos,line[i-1],line[i])
					var radius:float=path.width*.5 if radii.is_empty() else Cuts.radius_on(line,radii,i,foot)
					if pos.distance_to(foot) < radius:
						return true
	return false
