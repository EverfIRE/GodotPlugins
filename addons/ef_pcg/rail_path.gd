@tool
extends "res://addons/ef_pcg/surface.gd"
## 只沿曲线搭建围栏，不参与铺路、地面整平、路口合并和自动除草。
const RailMesh=preload("res://addons/ef_pcg/rail_mesh.gd")
const STYLES:=["砖柱铁艺","榫接木栏","田园木栅","矮墙铁栏","双横钢栏","石桥护栏","铁艺门扇","施工隔离栏","断桥护栏","混凝土路障"]
@export_group("栏杆")
@export_enum("砖柱铁艺","榫接木栏","田园木栅","矮墙铁栏","双横钢栏","石桥护栏","铁艺门扇","施工隔离栏","断桥护栏","混凝土路障") var rail_style:=0:
	set(value):
		rail_style=clampi(value,0,STYLES.size()-1)
		queue_rebuild()
@export_range(.7,4.,.01,"suffix:m") var fence_height:=1.28:
	set(value):
		fence_height=clampf(value,.7,4.)
		queue_rebuild()
@export_range(.65,6.,.05,"suffix:m") var post_spacing:=2.45:
	set(value):
		post_spacing=clampf(value,.65,6.)
		queue_rebuild()
@export_range(.085,.45,.005,"suffix:m") var bar_spacing:=.175:
	set(value):
		bar_spacing=clampf(value,.085,.45)
		queue_rebuild()
## 每隔几跨放砖柱，0 为纯铁柱。
@export_range(0,16,1) var brick_every:=4:
	set(value):
		brick_every=clampi(value,0,16)
		queue_rebuild()
## 从起点数到第一根砖柱的跨数，用于对接已有的墙柱。
@export_range(0,16,1) var brick_start:=0:
	set(value):
		brick_start=clampi(value,0,16)
		queue_rebuild()
@export var metal_color:=Color("577665"):
	set(value):
		metal_color=value
		queue_rebuild()
@export var brick_color:=Color("853f32"):
	set(value):
		brick_color=value
		queue_rebuild()
var statistics:={}

func _init() -> void:
	width=.38
	control_grading=true
	grade_terrain=false
	surface_offset=0.

func _validate_property(property:Dictionary) -> void:
	if property.usage & PROPERTY_USAGE_SCRIPT_VARIABLE and property.name not in [
			"rail_style","width","surface_offset","collision_enabled","follow_ground","fence_height",
			"post_spacing","bar_spacing","brick_every","brick_start","metal_color","brick_color"]:
		property.usage=property.usage & ~PROPERTY_USAGE_EDITOR

func _ready() -> void:
	add_to_group(&"linyuan_rail_paths")
	var root:=get_parent()
	while root and not root.has_node("EditableGround"):root=root.get_parent()
	if root:_terrain=root.get_node("EditableGround") as Node3D
	if Engine.is_editor_hint() and curve:
		for other in get_parent().get_children():
			if other==self:break
			if other is Path3D and other.curve==curve:
				curve=curve.duplicate(true)
				break
	draw=MeshInstance3D.new()
	draw.name="RailMesh"
	add_child(draw,false,Node.INTERNAL_MODE_BACK)
	var body:=StaticBody3D.new()
	body.name="FenceBody"
	body.collision_mask=0
	add_child(body,false,Node.INTERNAL_MODE_BACK)
	_shape=CollisionShape3D.new()
	body.add_child(_shape)
	if Engine.is_editor_hint() and _terrain and _terrain.data:
		_terrain.data.maps_edited.connect(_terrain_edited)
	curve_changed.connect(queue_rebuild)
	set_notify_transform(true)
	rebuild()

func road_lift() -> float:
	return surface_offset

func queue_rebuild() -> void:
	if _pending or not is_node_ready() or not is_inside_tree():return
	_pending=true
	rebuild.call_deferred()

func rebuild() -> void:
	_pending=false
	if not is_inside_tree() or not draw:return
	_last_frame=global_transform
	footprint.clear()
	var kit:=RailMesh.new()
	source_mesh=kit.build(self,_terrain)
	draw.mesh=source_mesh
	statistics={"posts":kit.posts,"piers":kit.piers,"pickets":kit.pickets}
	if not kit.solid.is_empty() and collision_enabled:
		var barrier:=ConcavePolygonShape3D.new()
		barrier.backface_collision=true
		barrier.set_faces(kit.solid)
		_shape.shape=barrier
	else:_shape.shape=null
	_update_visibility()

func _get_configuration_warnings() -> PackedStringArray:
	return PackedStringArray(["栏杆至少需要两个控制点"]) if not curve or curve.point_count<2 else PackedStringArray()
