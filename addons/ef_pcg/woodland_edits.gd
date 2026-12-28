@tool
extends RefCounted
## Sparse overrides for trees, bushes, rocks and fallen wood. Neither selection
## nor a detail-level change creates a serialized node. Only edited poses persist.
const Handle = preload("res://addons/ef_pcg/woodland_handle.gd")
static var Legacy: Resource = preload("profile.gd").LEGACY

var _items := {}
var _cells := {}
var _key: String
var _delta := Transform3D.IDENTITY
var _poses: Dictionary


# Coordinates refer to the immutable survey, before terrain fitting, palette
# substitution, hand moves, cell partitioning or LOD compaction. A legacy
# array index is accepted once to migrate scenes saved before stable keys.
static func source_key(species: String, x: float, z: float, signature: float) -> String:
	return "%s_x%d_z%d_a%d" % [species, roundi(x*1000.0), roundi(z*1000.0), roundi(signature*1000.0)]


# The shipped scene already had nine adjusted objects. Resolve these using
# the original survey even if the source rows change before first Ctrl+S.
static func migrate(poses: Dictionary) -> void:
	var aliases: Dictionary = Legacy.get_meta(&"legacy_to_key") if Legacy else {}
	for original in aliases:
		if poses.has(original):
			include(aliases[original], original, poses)


static func include(id: String, legacy_id: String, poses: Dictionary) -> bool:
	if poses.has(legacy_id):
		if not poses.has(id):
			poses[id] = poses[legacy_id]
		poses.erase(legacy_id)
	return not poses.has(id) or poses[id] is Transform3D


func store(id: String, source: Transform3D, poses: Dictionary) -> Transform3D:
	var pose: Transform3D = poses.get(id, source)
	_delta = Transform3D.IDENTITY if not poses.has(id) else pose * source.affine_inverse()
	if Engine.is_editor_hint():
		_poses = poses
		_key = id
		_items[id] = {"source":source, "solids":[], "handle":null}
	return pose


func remember(cell_id: Vector2i, species: String) -> void:
	var group := str(cell_id) + species
	if not _cells.has(group):
		_cells[group] = PackedStringArray()
	_cells[group].append(_key)


func link_collider(body: StaticBody3D, slot: int, initial: Transform3D) -> void:
	body.shape_owner_set_transform(slot, _delta * initial)
	if Engine.is_editor_hint():
		_items[_key].solids.append([body,slot,initial])


func bind_batch(cell_id: Vector2i, species: String, draw: MultiMeshInstance3D, batch = null, cell = null) -> void:
	var ids: PackedStringArray = _cells[str(cell_id) + species]
	draw.set_meta(&"_wood_keys", ids)
	for i in ids.size():
		_items[ids[i]].merge({"draw":draw, "species":species, "slot":i, "batch":batch, "cell":cell})


func identify(draw: MultiMeshInstance3D, slot: int) -> String:
	if not draw.has_meta(&"_wood_keys"):
		return ""
	var ids: PackedStringArray = draw.get_meta(&"_wood_keys")
	return ids[slot] if slot >= 0 and slot < ids.size() else ""


# The LOD selector compacts mixed detail batches. Preserve the mapping from
# both draw calls to the same surveyed source item after each repack.
func split(batch, chosen: PackedInt32Array, detail: MultiMeshInstance3D) -> void:
	var ids: PackedStringArray = batch.draw.get_meta(&"_source_ids")
	var near := PackedStringArray()
	var far := PackedStringArray()
	for i in ids.size():
		if chosen.has(i):
			near.append(ids[i])
		else:
			far.append(ids[i])
	detail.set_meta(&"_wood_keys", near)
	batch.draw.set_meta(&"_wood_keys", far)


func handle(forest: Node3D, key: String) -> Node3D:
	if not _items.has(key):
		return null
	var obj: Dictionary = _items[key]
	if not is_instance_valid(obj.handle):
		var node := Handle.new()
		node.name = key
		node.set_meta(&"woodland_item", key)
		node.transform = _poses.get(key, obj.source)
		forest.add_child(node, true)
		node.set_notify_local_transform(true)
		node.moved.connect(_move.bind(key))
		obj.handle = node
	return obj.handle


# Keep the index in the live editor batch until an undo or a reload. A tiny
# invisible pose avoids singular billboard inverses. Rebuilding the batch
# omits the source and all of its collision owners entirely.
func remove(key: String) -> void:
	if not _items.has(key):
		return
	var obj: Dictionary = _items[key]
	_poses[key] = false
	for solid in obj.solids:
		solid[0].shape_owner_set_disabled(solid[1], true)
	var hidden: Transform3D = obj.source
	hidden.basis = Basis.IDENTITY.scaled(Vector3.ONE * .00001)
	hidden.origin.y -= 1000.0
	_draw(obj, key, hidden, false)


func restore(key: String, pose: Transform3D) -> void:
	if not _items.has(key):
		return
	for solid in _items[key].solids:
		solid[0].shape_owner_set_disabled(solid[1], false)
	_poses.erase(key)
	_move(pose, key)


func _move(pose: Transform3D, key: String) -> void:
	if _poses.get(key, pose) is bool or absf(pose.basis.determinant()) < .0000001:
		return
	var obj: Dictionary = _items[key]
	if pose.is_equal_approx(obj.source):
		_poses.erase(key)
	else:
		_poses[key] = pose
	var offset: Transform3D = pose * obj.source.affine_inverse()
	for solid in obj.solids:
		solid[0].shape_owner_set_transform(solid[1], offset * solid[2])
	_draw(obj, key, pose, true)


func _draw(obj: Dictionary, key: String, pose: Transform3D, grow_bounds: bool) -> void:
	var draw: MultiMeshInstance3D = obj.draw
	var batch = obj.batch
	if batch:
		var i: int = obj.slot
		batch.transforms[i] = pose
		# Preserve per-instance tint and canopy data while updating the 3x4 matrix.
		var buffer: PackedFloat32Array = batch.original_buffer
		for row in 3:
			for col in 4:
				buffer[i*20+row*4+col] = pose.basis[col][row] if col < 3 else pose.origin[row]
		batch.original_buffer = buffer
		if is_instance_valid(batch.close_draw) and batch.close_indices.has(i):
			draw = batch.close_draw
	var ids: PackedStringArray = draw.get_meta(&"_wood_keys")
	var slot := ids.find(key)
	if slot < 0:
		return
	draw.multimesh.set_instance_transform(slot,pose)
	if not grow_bounds:
		return
	var box := pose * draw.multimesh.mesh.get_aabb()
	draw.multimesh.custom_aabb = draw.multimesh.custom_aabb.merge(box)
	if batch:
		batch.draw.multimesh.custom_aabb = batch.draw.multimesh.custom_aabb.merge(box)
		obj.cell.bounds = obj.cell.bounds.merge(box)
