@tool
extends RefCounted
## Keys on editable scene roots survive saves and local renames. A deterministic
## source key also finds a freshly generated instance before the first save.
const Profile = preload("profile.gd")
const MAP = Profile.MAP
const STORE = Profile.STORE
const ID := &"linyuan_object_id"
const ACTIVE := &"linyuan_active_slots"
const REV := &"linyuan_edits_revision"
const LAYERS := ["PlacedObjects", "TownBuildings", "TownLanterns", "CrossingsAndCamp",
	"Footbridges", "PermanentWorks", "StreetPlots", "ValleyLandform", "Gameplay"]
const SYSTEMS := ["EditableGround", "RoadNetwork", "Railings", "Pavements", "Woodland", "MeadowSward",
	"RiverGravel", "BedrockShoulders", "SelectedWildflowers", "MatureWheatFields", "LeafLitter", "SouthExitRockfall"]

var records := {}
var paths := {}
var woodland := {}
var _tracked := {}
var _store: String
var _pending := false


static func source_id(path: String) -> String:
	return "scene:" + path.sha256_text().left(24)


static func slot_id(source: String, slot: int) -> String:
	return "line:%s:%d" % [source, slot]


static func stamp_slot(obj: Node3D, source: String, slot: int) -> void:
	obj.set_meta(ID, slot_id(source, slot))
	obj.set_meta(&"pcg_path", source)
	obj.set_meta(&"pcg_slot", slot)
	obj.set_meta(&"pcg_transform", obj.transform)


# New additions use a UUID. Path slots use the immutable source ID plus the
# ordinal, independent of the current cell, node name and visual template.
static func unique_id() -> String:
	return "manual:" + ResourceUID.id_to_text(ResourceUID.create_id())


static func slots(layer: Node, path: Node) -> PackedInt32Array:
	var active: PackedInt32Array = path.get_meta(ACTIVE, PackedInt32Array()).duplicate()
	if not path.placement_id.is_empty():
		for item in layer.get_children():
			if item.get_meta(&"pcg_path", "") == path.placement_id:
				var slot := int(item.get_meta(&"pcg_slot", -1))
				if slot >= 0 and not active.has(slot):
					active.append(slot)
	return active


# Missing slots are deletions only if the last generator run actually placed
# them. Shrinking a curve retires slots without reserving them as hand edits.
static func missing(layer: Node, path: Node) -> PackedInt32Array:
	var result := slots(layer, path)
	for item in layer.get_children():
		if item.get_meta(&"pcg_path", "") == path.placement_id:
			result.erase(int(item.get_meta(&"pcg_slot", -1)))
	return result


# Preserve manually moved and hidden items as well as deliberately empty
# slots, but allow a changed curve to shrink and later grow again.
static func _overrides(item:Node) -> Dictionary:
	var data:={}
	for key in [&"linyuan_component_edits",&"linyuan_child_edits",&"linyuan_prototype"]:
		if item.has_meta(key):data[key]=item.get_meta(key)
	if "layout_edits" in item and not item.layout_edits.is_empty():data[&"layout_edits"]=item.layout_edits
	return data


static func _apply_overrides(item:Node,row:Dictionary) -> void:
	for key in row.get("edits",{}):
		if key==&"layout_edits":item.layout_edits=row.edits[key]
		else:item.set_meta(key,row.edits[key])


static func _handmade(item:Node) -> bool:
	var data:=_overrides(item)
	data.erase(&"linyuan_prototype")
	return not data.is_empty() or item.get_children().any(func(child):return child.owner==item.owner and item.owner!=null)


static func placement_plan(layer: Node, path: Node, count: int, source: String, refill := false) -> Dictionary:
	var skip := {}
	var replace := []
	if not source.is_empty():
		if not refill:
			for slot in missing(layer, path):
				skip[slot] = true
		for item in layer.get_children():
			if item.get_meta(&"pcg_path", "") != source:
				continue
			if _handmade(item) or not item.visible or not item.transform.is_equal_approx(item.get_meta(&"pcg_transform", Transform3D.IDENTITY)):
				skip[int(item.get_meta(&"pcg_slot"))] = true
			else:
				replace.append(item)
	var active := PackedInt32Array(range(count))
	for slot in skip:
		if slot >= count:
			active.append(slot)
	return {"skip": skip, "replace": replace, "active": active}


func attach(town: Node3D, store := STORE) -> void:
	if (store == STORE and town.scene_file_path != MAP) or not _store.is_empty():
		return
	_store = store
	var data: Resource
	if ResourceLoader.exists(store):
		data = ResourceLoader.load(store, "Resource", ResourceLoader.CACHE_MODE_IGNORE)
		if not data or data.get_meta(&"schema", 0) != 1:
			push_error(preload("profile.gd").EDITOR_TOWN+" · 未识别的手调记录版本，已保留原文件。")
			_store = ""
			return
		records = data.get_meta(&"objects", {})
		paths = data.get_meta(&"paths", {})
		woodland = data.get_meta(&"woodland", {})
	# The authored .tscn is authoritative on a normal reload. Only a rebuild
	# without the saved scene marker replays the sidecar over fresh sources.
	var replay := not town.has_meta(REV) and data != null
	var forest := town.get_node_or_null("Woodland")
	if replay and forest and "instance_poses" in forest:
		forest.instance_poses.merge(woodland, true)
	var layer := town.get_node_or_null("PlacedObjects")
	var rebind := {}
	for path in _paths(town):
		var key := str(town.get_path_to(path))
		if replay and paths.has(key):
			# A fresh generator may have chosen a new path UUID. Bind all of
			# its slots to the source key before looking up manual overrides.
			if not path.placement_id.is_empty() and path.placement_id != paths[key].source:
				rebind[path.placement_id] = paths[key].source
			path.placement_id = paths[key].source
			# Unedited generated slots absent from a freshly built scene should
			# be generated normally on the next run, never treated as deleted.
			var reserved := PackedInt32Array()
			for slot in paths[key].active:
				if records.has(slot_id(path.placement_id, slot)):
					reserved.append(slot)
			path.set_meta(ACTIVE, reserved)
	var removed: Array[Node] = []
	for obj in _editable(town):
		var generated: String = obj.get_meta(&"pcg_path", "")
		if rebind.has(generated):
			obj.set_meta(&"pcg_path", rebind[generated])
		var fresh := replay or not obj.has_meta(ID)
		var id := _identity(town, obj, true)
		var row: Dictionary = records.get(id, {})
		if fresh and row.get("deleted", false):
			removed.append(obj)
			continue
		if fresh and row.has("pose"):
			obj.transform = row.pose
			obj.visible = row.get("visible", true)
			_apply_overrides(obj,row)
		_track(id, obj, row)
	# Descendants are visited before parents so a subtree can be removed once.
	removed.reverse()
	for obj in removed:
		obj.free()
	if replay:
		_restore_missing(town)
	if layer:
		for path in _paths(town):
			if not path.placement_id.is_empty() and (replay or not path.has_meta(ACTIVE)):
				# Include untouched generated slots before the first deletion.
				path.set_meta(ACTIVE, slots(layer, path))


func _paths(town: Node3D) -> Array[Node]:
	var result: Array[Node] = []
	for key in ["RoadNetwork", "Pavements"]:
		var layer := town.get_node_or_null(key)
		if layer:
			for path in layer.get_children():
				if "placement_id" in path:
					result.append(path)
	return result


static func _editable(town: Node3D) -> Array[Node3D]:
	var result: Array[Node3D] = []
	for obj: Node3D in town.find_children("*", "Node3D", true, true):
		if obj.owner != town:
			continue
		var path := town.get_path_to(obj)
		if path.get_name(0) in SYSTEMS:
			continue
		if path.get_name_count() > 1 or path.get_name(0) not in LAYERS:
			result.append(obj)
	return result


func _identity(town: Node3D, obj: Node3D, initial: bool) -> String:
	var id := str(obj.get_meta(ID, ""))
	var source := str(obj.get_meta(&"pcg_path", ""))
	if not source.is_empty():
		id = slot_id(source, int(obj.get_meta(&"pcg_slot")))
	if id.is_empty():
		id = source_id(str(town.get_path_to(obj))) if initial else unique_id()
	if _tracked.has(id):
		var previous: Node = _tracked[id].ref.get_ref()
		if previous and previous != obj and town.is_ancestor_of(previous):
			# A native duplicate inherits metadata. Detach only the copy.
			id = unique_id()
			for key in [&"pcg_path", &"pcg_slot", &"pcg_transform"]:
				if obj.has_meta(key):
					obj.remove_meta(key)
	if obj.get_meta(ID, "") != id:
		obj.set_meta(ID, id)
	return id


func _track(id: String, obj: Node3D, row: Dictionary) -> void:
	_tracked[id] = {
		"ref": weakref(obj),
		"base": obj.get_meta(&"pcg_transform", row.get("base", obj.transform)),
		"shown": row.get("shown", true if obj.has_meta(&"pcg_path") else obj.visible),
	}


func _restore_missing(town: Node3D) -> void:
	for id in records:
		var row: Dictionary = records[id]
		if _tracked.has(id) or not row.has("pose") or not row.has("asset"):
			continue
		var parent := town.get_node_or_null(NodePath(row.parent))
		if not parent or (parent != town and not town.is_ancestor_of(parent)):
			continue
		var file: String = row.asset
		if not file.begins_with("res://") or file == MAP or not ResourceLoader.exists(file, "PackedScene"):
			continue
		var asset := load(file) as PackedScene
		if not asset:
			continue
		var obj := asset.instantiate()
		if not obj is Node3D:
			obj.free()
			continue
		if row.has("source"):
			obj.transform = row.base
			stamp_slot(obj, row.source, row.slot)
		obj.name = row.name
		obj.transform = row.pose
		obj.visible = row.visible
		_apply_overrides(obj,row)
		obj.set_meta(ID, id)
		obj.set_meta(&"_edit_group_", true)
		parent.add_child(obj, true)
		obj.owner = town
		_track(id, obj, row)


# Called before the editor packs the scene. Reconcile final nodes instead of
# logging transient drag events, reparent notifications or intermediate undos.
func capture(town: Node3D) -> void:
	if _store.is_empty():
		return
	var layer := town.get_node_or_null("PlacedObjects")
	var sources := {}
	paths.clear()
	for path in _paths(town):
		var source: String = path.placement_id
		if source.is_empty() or not layer:
			continue
		if sources.has(source):
			path.placement_id = ""
			if path.has_meta(ACTIVE):
				path.remove_meta(ACTIVE)
			continue
		var active := slots(layer, path)
		sources[source] = true
		path.set_meta(ACTIVE, active)
		paths[str(town.get_path_to(path))] = {"source":source, "active":active}
	# Only manual gaps survive. An automatic retirement or an explicit
	# release must never generate a new tombstone.
	for id: String in records.keys():
		if id.begins_with("line:"):
			records.erase(id)
	var seen := {}
	for obj in _editable(town):
		var id := _identity(town, obj, false)
		var info: Dictionary = _tracked.get(id, {})
		if info.is_empty() or info.ref.get_ref() != obj:
			_track(id, obj, records.get(id, {}))
			info = _tracked[id]
		seen[id] = true
		if not id.begins_with("manual:") and _overrides(obj).is_empty() and obj.transform.is_equal_approx(info.base) and obj.visible == info.shown:
			records.erase(id)
			continue
		var row := {"base":info.base, "shown":info.shown, "pose":obj.transform, "visible":obj.visible,
			"name":str(obj.name), "parent":str(town.get_path_to(obj.get_parent()))}
		var edits:=_overrides(obj)
		if not edits.is_empty():row.edits=edits
		if not obj.scene_file_path.is_empty():
			row.asset = obj.scene_file_path
		if obj.has_meta(&"pcg_path"):
			row.source = obj.get_meta(&"pcg_path")
			row.slot = obj.get_meta(&"pcg_slot")
		records[id] = row
	for id: String in _tracked:
		if seen.has(id) or id.begins_with("line:"):
			continue
		if id.begins_with("manual:"):
			records.erase(id)
		else:
			records[id] = {"deleted":true}
	for path in _paths(town):
		if layer and not path.placement_id.is_empty():
			for slot in missing(layer, path):
				records[slot_id(path.placement_id, slot)] = {"deleted":true}
	var forest := town.get_node_or_null("Woodland")
	if forest and "instance_poses" in forest:
		woodland = forest.instance_poses.duplicate()
	town.set_meta(REV, 1)
	_pending = true


# Commit only after Godot reports a successful scene save. A discarded edit
# session leaves the previous sidecar intact. Temporary output is a sibling.
func save() -> Error:
	if not _pending:
		return OK
	var data := Resource.new()
	data.set_meta(&"schema", 1)
	data.set_meta(&"objects", records)
	data.set_meta(&"paths", paths)
	data.set_meta(&"woodland", woodland)
	var temp := _store.get_basename() + ".tmp.tres"
	var err := ResourceSaver.save(data, temp)
	if err == OK:
		err = DirAccess.rename_absolute(ProjectSettings.globalize_path(temp), ProjectSettings.globalize_path(_store))
	if err != OK:
		push_error(preload("profile.gd").EDITOR_TOWN+" · 无法保存手调记录 %s (%s)" % [_store, error_string(err)])
	else:
		_pending = false
	return err
