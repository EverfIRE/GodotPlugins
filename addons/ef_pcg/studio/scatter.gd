@tool
extends Node3D
## One editable plot. Only the controls are serialized, never the generated instances.
## Obstacles and plots are siblings so multiple independent PCG layers can coexist.
const Surface = preload("../surface.gd")
const Rail = preload("../rail_path.gd")
const Shapes = preload("shapes.gd")
const Backend = preload("../backend.gd")
const BLOCKER := &"ef_pcg_blocker"
const MAX_CANDIDATES := 1000000

@export_group("散布范围")
@export var extent := Vector2(12,10):
	set(value):
		extent = value.clampf(.25,10000.)
		request()
@export_range(.1,30,.05,"suffix:m") var spacing := 2.35:
	set(value):
		spacing = clampf(value,.1,30.)
		request()
@export_range(0,1,.01) var density := .62:
	set(value):
		density = clampf(value,0.,1.)
		request()
@export var seed_value := 813:
	set(value):
		seed_value = value
		request()
@export_range(0,20,.05,"suffix:m") var clearance := .72:
	set(value):
		clearance = maxf(0.,value)
		request()

@export_group("实例外观")
@export_enum("常绿乔木","金叶树","砾石","草丛","路灯") var species := 0:
	set(value):
		species = clampi(value,0,Shapes.LABELS.size()-1)
		_default_mesh = null
		request()
## 设置后替换内置模型。模型原点应位于底部。
@export var prototype: Mesh:
	set(value):
		prototype = value
		request()
@export_range(.05,8,.05) var scale_factor := 1.0:
	set(value):
		scale_factor = clampf(value,.05,8.)
		request()

var draw: MultiMeshInstance3D
var issue := ""
var _pending := false
var _default_mesh: Mesh
var _clock := 0.
var _last := 0

func _ready():
	draw = MultiMeshInstance3D.new()
	draw.name = "Scatter"
	add_child(draw,false,Node.INTERNAL_MODE_BACK)
	set_notify_transform(true)
	set_process(Engine.is_editor_hint())
	request()

func _notification(what:int):
	if what==NOTIFICATION_TRANSFORM_CHANGED or what==NOTIFICATION_ENTER_TREE:
		request()
	elif what==NOTIFICATION_EXIT_TREE:
		_pending = false

func request():
	if not _pending and is_inside_tree() and is_node_ready():
		_pending = true
		rebuild.call_deferred()

func _process(delta:float):
	# Check editor-only sibling changes at a bounded rate. Gameplay never polls a scene.
	_clock -= delta
	if _clock > 0.: return
	_clock = .18
	if not _pending and _signature()!=_last: request()

func _signature() -> int:
	var stamp := 0
	for n in get_parent().get_children():
		if n is Rail:
			stamp = hash([stamp,n.global_transform,n.curve.get_baked_points() if n.curve else null,n.width])
		elif n is Surface:
			stamp = hash([stamp,n.footprint])
		elif n is MeshInstance3D and n.has_meta(BLOCKER):
			stamp = hash([stamp,n.global_transform,n.get_aabb()])
	return stamp

func _point(v:Vector3,anchor:Vector2) -> Vector2:
	var p := to_local(v)
	return anchor+Vector2(p.x,p.z)

func exclusions(anchor:=Vector2.ZERO) -> Array[PackedVector2Array]:
	var result: Array[PackedVector2Array] = []
	for n in get_parent().get_children():
		var loop := PackedVector2Array()
		if n is Rail:
			if n.curve and n.curve.point_count>=2:
				for p in n.curve.tessellate(5,4.):
					loop.append(_point(n.to_global(p),anchor))
				var radius := maxf(.1,n.width*.5)
				for shape in Geometry2D.offset_polyline(loop,radius,Geometry2D.JOIN_ROUND,Geometry2D.END_ROUND):
					result.append(shape)
			continue
		if n is Surface:
			for v in n.footprint:
				loop.append(_point(Vector3(v.x,global_position.y,v.y),anchor))
		elif n is MeshInstance3D and n.has_meta(BLOCKER) and n.mesh:
			var box: AABB = n.get_aabb()
			for i in 8:
				loop.append(_point(n.to_global(box.get_endpoint(i)),anchor))
			loop = Geometry2D.convex_hull(loop)
		if loop.size()>=3: result.append(loop)
	return result

func count() -> int:
	return draw.multimesh.instance_count if is_instance_valid(draw) and draw.multimesh else 0

static func _grid(coordinate:float,step:float) -> float:
	# Match EFPCGCore's scalar double division, including decimal steps such as 0.35 m.
	var q := coordinate/step
	var nearest := roundf(q)
	return nearest if absf(q-nearest)<1e-9 else q

static func candidates(area:Rect2,step:float) -> float:
	var end := area.end
	var nx := ceilf(_grid(end.x,step))-floorf(_grid(area.position.x,step))
	var nz := ceilf(_grid(end.y,step))-floorf(_grid(area.position.y,step))
	return nx*nz

func rebuild():
	_pending = false
	if not is_inside_tree() or not is_instance_valid(draw):return
	_last = _signature()
	issue = ""
	var origin := Vector2(global_position.x,global_position.z)
	var area := Rect2(origin-extent*.5,extent)
	if not Backend.core:
		issue = "未加载 EFPCGCore，请检查当前平台的原生库。"
	elif candidates(area,spacing)>MAX_CANDIDATES:
		issue = "候选点超过 100 万，请缩小区域或调高间距。"
	elif is_zero_approx(global_basis.determinant()):
		issue = "散布区域不能使用零缩放。"
	if Engine.is_editor_hint(): update_configuration_warnings()
	if not issue.is_empty():
		draw.multimesh = null
		return
	var points:PackedVector3Array = Backend.core.scatter(area,spacing,seed_value,density,exclusions(origin),clearance)
	if not prototype and not _default_mesh: _default_mesh = Shapes.make(species)
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.mesh = prototype if prototype else _default_mesh
	mm.instance_count = points.size()
	# One transform buffer upload. Stable position hashes preserve unaffected poses while editing.
	var data: PackedFloat32Array = Backend.core.instance_buffer(points, origin, spacing, seed_value, scale_factor)
	if not data.is_empty(): mm.buffer = data
	draw.multimesh = mm

func _get_configuration_warnings() -> PackedStringArray:
	return PackedStringArray() if issue.is_empty() else PackedStringArray([issue])
