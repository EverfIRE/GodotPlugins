@tool
extends Node
## Runtime-only render proxies. No owners, changes to PackedScenes or duplicate
## colliders. Forest LOD, visibility ranges and hand-edited slots stay authoritative.
const Ecology = preload("res://addons/ef_pcg/ecology_profile.gd")
const ClusterTree=preload("res://addons/ef_pcg/instances/cluster_tree.gd")
const Palette=preload("res://addons/ef_pcg/instances/scatter_palette.gd")
const PLANTER := Ecology.PLANTER
const BED := Ecology.BED
const NATIVE_ROOTS := Ecology.CLUSTER_ROOTS
var tree:=ClusterTree.new()
var palette:=Palette.new()
var sources:={}
var _planters:={}
var _pots:Array[MultiMeshInstance3D]=[]
var _pending:={}
var _visible:={}
var _dirty:=true
var _pots_dirty:=false
var _last_view:=[]
var _world:Node3D
var _meadow:Node3D
var _active:=false
var _edit_timer:=0.
var enabled:=true:
	set(value):
		enabled=value
		if not is_inside_tree():return
		if value:_attach.call_deferred()
		else:_detach()

func _enter_tree() -> void:
	_world=get_parent()
	_meadow=_world.get_node_or_null("MeadowSward")
	# The streamed meadow maintains its own hierarchy and reuses its draws.
	if _meadow and not "sector_tree" in _meadow:_meadow=null
	process_priority=200
	# Parent gameplay scripts still trim paved areas and replace some meshes in
	# _ready. Read the finished geometry before the first frame is rendered.
	_attach.call_deferred()

func _attach() -> void:
	if not enabled or not is_inside_tree() or _active:return
	_active=true
	for group in NATIVE_ROOTS:
		var node:=_world.get_node_or_null(group)
		if node and node!=_meadow:_collect(node)
	for n in _world.find_children("*","MeshInstance3D",true,false):
		_consider(n)
	_rebuild_pots()
	get_tree().node_added.connect(_added)
	get_tree().node_removed.connect(_removed)
	if Engine.is_editor_hint() and _world.get("ecology"):
		_world.ecology.patched.connect(_changed)
	_update()

func _exit_tree() -> void:
	_detach()

func _detach() -> void:
	if not _active:return
	_active=false
	get_tree().node_added.disconnect(_added)
	get_tree().node_removed.disconnect(_removed)
	if Engine.is_editor_hint() and _world.get("ecology"):
		_world.ecology.patched.disconnect(_changed)
	for draw in tree.leaves:
		if is_instance_valid(draw):_restore(draw)
	for source in sources:
		if is_instance_valid(source):
			_restore(source)
			for draw in sources[source].draws:
				if is_instance_valid(draw):
					draw.hide()
					draw.queue_free()
	for source in _planters:
		if is_instance_valid(source):_restore(source)
	for draw in _pots:
		if is_instance_valid(draw):
			draw.hide()
			draw.queue_free()
	tree.clear()
	_visible.clear()
	_pending.clear()
	_planters.clear()
	_pots.clear()
	sources.clear()
	_dirty=true

func _collect(node:Node) -> void:
	if node.is_queued_for_deletion():return
	if node is MultiMeshInstance3D:_index(node)
	for n in node.get_children(true):_collect(n)

func _added(node:Node) -> void:
	if not (node is MultiMeshInstance3D or node is MeshInstance3D):return
	if not _world.is_ancestor_of(node) or (_meadow and _meadow.is_ancestor_of(node)):return
	_pending[node]=true

func _removed(node:Node) -> void:
	if not node is GeometryInstance3D:return
	_pending.erase(node)
	if tree.leaves.has(node):
		_restore(node)
		tree.erase(node)
		_visible.erase(node)
	if _planters.erase(node):
		_restore(node)
		_pots_dirty=true
	if sources.has(node):
		_restore(node)
		for draw in sources[node].draws:
			if is_instance_valid(draw):draw.queue_free()
		sources.erase(node)

func _consider(n:MeshInstance3D) -> void:
	if not n.mesh or not n.layers or n.is_queued_for_deletion():return
	if n.mesh.has_meta("scatter_groups") or BED in n.name:
		_rebuild(n)
	elif (not PLANTER.is_empty() and PLANTER in n.mesh.resource_path) or (not Ecology.PLANTER_META.is_empty() and n.has_meta(Ecology.PLANTER_META) and Ecology.PLANTER_NAME in n.name):
		_planters[n]=[]
		_pots_dirty=true

func _rebuild(n:MeshInstance3D) -> void:
	if sources.has(n):
		for old in sources[n].draws:
			old.free()
		sources.erase(n)
		_restore(n)
	var groups:Array=n.mesh.get_meta("scatter_groups",[])
	var draws:Array[MultiMeshInstance3D]=[]
	for i in n.mesh.get_surface_count():
		var group:Array=groups[i] if i<groups.size() else []
		if group.is_empty() and not BED in n.name:
			for draw in draws:draw.free()
			return
		var kind:String="花坛" if group.is_empty() else group[0]
		var tags:PackedInt32Array=PackedInt32Array() if group.is_empty() else group[1]
		var pieces:=palette.build(n,i,kind,tags)
		if pieces.is_empty():
			for draw in draws:draw.free()
			return
		draws.append_array(pieces)
	if draws.is_empty():return
	sources[n]={"mesh":n.mesh,"draws":draws,"pose":n.global_transform}
	for draw in draws:
		n.add_child(draw,false,Node.INTERNAL_MODE_BACK)
		_index(draw)
	_hide(n)

func _rebuild_pots() -> void:
	for draw in _pots:draw.free()
	_pots.clear()
	var groups:={}
	var inv:=_world.global_transform.affine_inverse()
	for n:MeshInstance3D in _planters:
		_planters[n]=[n.global_transform,n.mesh,n.is_visible_in_tree(),n.layers]
		if not n.mesh or not n.layers or not n.is_visible_in_tree():
			_restore(n)
			continue
		var pose:=inv*n.global_transform
		var cell:=Vector2i(floori(pose.origin.x/48.),floori(pose.origin.z/48.))
		var key:=[cell,n.mesh,n.layers,n.cast_shadow,n.get_active_material(0)]
		groups.get_or_add(key,[]).append(pose)
		_hide(n)
	for key in groups:
		var poses:Array=groups[key]
		var mm:=MultiMesh.new()
		mm.transform_format=MultiMesh.TRANSFORM_3D
		mm.mesh=key[1]
		mm.instance_count=poses.size()
		var box:AABB
		for i in poses.size():
			mm.set_instance_transform(i,poses[i])
			var item:AABB=poses[i]*mm.mesh.get_aabb()
			box=item if i==0 else box.merge(item)
		mm.custom_aabb=box
		var draw:=MultiMeshInstance3D.new()
		draw.name="GPU_花槽_"+str(_pots.size())
		draw.layers=key[2]
		draw.cast_shadow=key[3]
		draw.material_override=key[4]
		draw.multimesh=mm
		_world.add_child(draw,false,Node.INTERNAL_MODE_BACK)
		_pots.append(draw)
		_index(draw)
	_pots_dirty=false

func _index(draw:MultiMeshInstance3D) -> void:
	var mm:=draw.multimesh
	if not mm or not mm.mesh or not mm.instance_count:return
	var box:=draw.custom_aabb
	if not box.has_surface():box=mm.custom_aabb
	if not box.has_surface():box=mm.get_aabb()
	if not box.has_surface():
		# Also works with the headless rendering driver.
		for i in mm.instance_count:
			var extent:=mm.get_instance_transform(i)*mm.mesh.get_aabb()
			box=extent if i==0 else box.merge(extent)
	# Directional shadows can land on screen even if their caster is outside.
	var world_box:=draw.global_transform*box
	var guard:=1.5
	if draw.cast_shadow!=GeometryInstance3D.SHADOW_CASTING_SETTING_OFF:
		# The town sun projects about 1.7 times the caster height.
		# Leave another 3 m for slopes at the receiver and animation.
		guard=maxf(6.,world_box.size.y*1.8+3.)
	var bounds:=world_box.grow(guard+draw.extra_cull_margin)
	if tree.leaves.has(draw) and tree.leaves[draw].box==bounds:return
	tree.put(draw,bounds)
	_visible[draw]=true
	_restore(draw)
	_dirty=true

# Keep gameplay and PCG visibility properties intact. An engine visibility
# propagation (parent toggled, tier switched) must not re-enable a culled RID.
func _hide(draw:GeometryInstance3D) -> void:
	RenderingServer.instance_set_visible(draw.get_instance(),false)
	var again:=_hide.bind(draw)
	if not draw.visibility_changed.is_connected(again):draw.visibility_changed.connect(again)

func _restore(draw:GeometryInstance3D) -> void:
	var again:=_hide.bind(draw)
	if draw.visibility_changed.is_connected(again):draw.visibility_changed.disconnect(again)
	RenderingServer.instance_set_visible(draw.get_instance(),draw.is_visible_in_tree())

func _changed(_delta:Dictionary,_old:Dictionary) -> void:
	_edit_timer=1.

func _sync_edits() -> void:
	for n:MeshInstance3D in sources.keys():
		if sources[n].mesh!=n.mesh:
			_rebuild(n)
		elif sources[n].pose!=n.global_transform:
			sources[n].pose=n.global_transform
			for draw in sources[n].draws:_index(draw)
	for n:MeshInstance3D in _planters:
		if _planters[n]!=[n.global_transform,n.mesh,n.is_visible_in_tree(),n.layers]:
			_pots_dirty=true
			break

func _process(delta:float) -> void:
	if not _active:return
	if not _pending.is_empty():
		var pending:=_pending
		_pending={}
		for n in pending:
			if not is_instance_valid(n) or not n.is_inside_tree() or n.is_queued_for_deletion():continue
			if n is MeshInstance3D:_consider(n)
			elif not tree.leaves.has(n):
				var top:Node=n
				while top.get_parent()!=_world and top.get_parent():top=top.get_parent()
				if top.name in NATIVE_ROOTS:_index(n)
	if Engine.is_editor_hint():
		_sync_edits()
		_edit_timer+=delta
		if _edit_timer>.5:
			_edit_timer=0.
			for draw in tree.leaves.keys():_index(draw)
	if _pots_dirty:_rebuild_pots()
	_update()

func _update() -> void:
	var cameras:Array[Camera3D]=[]
	if Engine.is_editor_hint():
		var editor:=Engine.get_singleton(&"EditorInterface")
		for i in 4:
			var view:=editor.call(&"get_editor_viewport_3d",i) as SubViewport
			if view and view.get_parent().is_visible_in_tree() and view.get_camera_3d():
				cameras.append(view.get_camera_3d())
	elif get_viewport().get_camera_3d():
		cameras.append(get_viewport().get_camera_3d())
	var state:=[]
	for cam in cameras:state.append([cam.get_camera_transform(),cam.get_camera_projection()])
	if not _dirty and state.size()==_last_view.size():
		# Keep the last query across sub-pixel camera shake and short steps.
		# The movement budget stays inside the smallest guard band.
		var moved:=false
		for i in state.size():
			var pose:Transform3D=state[i][0]
			var last:Transform3D=_last_view[i][0]
			if state[i][1]!=_last_view[i][1] or pose.basis!=last.basis or pose.origin.distance_squared_to(last.origin)>.25:
				moved=true
				break
		if not moved:return
	_last_view=state
	_dirty=false
	var wanted:={}
	if cameras.is_empty():wanted=tree.leaves.duplicate()
	for cam in cameras:wanted.merge(tree.query(cam))
	for draw in _visible:
		if not wanted.has(draw):_hide(draw)
	for draw in wanted:
		if not _visible.has(draw):_restore(draw)
	_visible=wanted
