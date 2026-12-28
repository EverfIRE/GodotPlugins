@tool
extends Path3D
## The curve and the inspector parameters are the saved source of this surface.
## The editor builds transient geometry. A release restores only the resolved mesh and collider.
const Builder = preload("res://addons/ef_pcg/surface_builder.gd")
const Sill = preload("res://addons/ef_pcg/plaza_edge.gdshader")
const Kerb = preload("res://addons/ef_pcg/curbstone.gdshader")
const Finish = preload("res://addons/ef_pcg/paving.gdshader")
const Profile = preload("profile.gd")
const Detail = Profile.Detail
const Dirt = Profile.Dirt
const Relief = Profile.Relief
signal surface_changed

@export_group("形状与贴地")
@export var is_plaza := false:
	set(value):
		is_plaza = value
		queue_rebuild()
## 整条道路的基础净宽。PCG 的单点宽度微调随基础宽度一起变化。
@export_range(0.25, 24, 0.01, "suffix:m") var width := 3.6:
	set(value):
		width = maxf(.25, value)
		queue_rebuild()
## 起点和终点的车行道净宽（米）。0 表示沿用道路宽度，可用于桥头、巷口渐变。
@export var terminal_widths := Vector2.ZERO:
	set(value):
		terminal_widths = value.clampf(0.,24.)
		queue_rebuild()
## 端宽影响范围。只在已有控制点处计算宽度，点间线性过渡。需要提前收口时请加点。
@export_range(.5, 40, .25, "suffix:m") var width_blend := 7.0:
	set(value):
		width_blend = maxf(.5, value)
		queue_rebuild()
@export var follow_ground := true:
	set(value):
		follow_ground = value
		queue_rebuild()
@export_range(-2, 6, 0.005, "or_greater", "or_less", "suffix:m") var surface_offset := 0.045:
	set(value):
		surface_offset = value
		queue_rebuild()
@export_range(0, 5, 0.01, "or_greater", "suffix:m") var thickness := 0.16:
	set(value):
		thickness = maxf(0., value)
		queue_rebuild()
@export var collision_enabled := true:
	set(value):
		collision_enabled = value
		queue_rebuild()
@export_group("地形反向修正")
## 以道路控制点的世界 Y、地台的统一标高为准。地面为基层，硬质面层与碰撞同步高出基层。
@export var control_grading := false:
	set(value):
		control_grading = value
		queue_rebuild()
## 自动整形地面并保留手刷底图。高架或不应改变地面的物件请关闭。
@export var grade_terrain := true:
	set(value):
		grade_terrain = value
		queue_rebuild()
## 平面重合时采用最近一次标高操作的结果，撤销时恢复上一层关系。
@export_storage var grade_order := 0:
	set(value):
		grade_order=value
		queue_rebuild()
## 路肩或地台边缘向外自然过渡的宽度。
@export_range(.4, 12., .1, "suffix:m") var grade_blend := 2.6:
	set(value):
		grade_blend = maxf(.4,value)
		queue_rebuild()
@export_range(0., 1., .05) var grade_smoothing := .72:
	set(value):
		grade_smoothing = value
		queue_rebuild()

## X 为沿路线的比例（0–1），Y 为该处的基面标高（米）。单点为等高地台。
## 留空时兼容原随地形模式。移动整个节点会相对原放样基准升降。
@export var grade_profile := PackedVector2Array():
	set(value):
		grade_profile = value
		queue_rebuild()
## 非普通街段请填明原因，例如桥头、山坡坡道或拆分台阶。
@export var grade_exception := ""

@export_group("路缘石与排水")
## 自动按相邻铺装和交叉口留空。独立修改保存在本条道路。
@export_enum("自动", "路缘石", "排水沟", "路缘石与排水沟", "无") var edge_style := 0:
	set(value):
		edge_style = value
		_request_frontage()
@export_range(.22,.66,.01,"suffix:m") var edge_width := .38:
	set(value):
		edge_width = value
		_request_frontage()
@export_range(.025,.12,.005,"suffix:m") var edge_height := .079:
	set(value):
		edge_height = value
		_request_frontage()
## 沥青、现浇公路无路缘石时的碎石护肩，沿外缘贴地。0 关闭，不改变净宽和碰撞。
@export_range(0.,.9,.01,"suffix:m") var verge_width := .36:
	set(value):
		verge_width=clampf(value,0.,.9)
		_request_frontage()
## 沿路线起点的米数，负值为关闭。人行横道会同步降低路缘。
@export var crosswalks:=Vector2(-1.,-1.):
	set(value):
		crosswalks=value
		_update_stripes()
		_request_frontage()
## 沥青、混凝土检修井。X 为沿线里程，Y 为相对中线的横向偏移（米）。
## 随曲线移动，自动避开标线、路缘和交叉口。可在 PCG 中拖动。
## 删除数组元素即可移除，不影响碰撞。
@export var service_covers := PackedVector2Array():
	set(value):
		service_covers = value
		_update_covers()
		if Engine.is_editor_hint() and is_node_ready():
			update_configuration_warnings()
## 每个出入口用中心里程 X 和半宽 Y 表示，单位米。
@export var driveways:=PackedVector2Array():
	set(value):
		driveways=value
		_request_frontage()

func is_opening(station:float) -> bool:
	for center in [crosswalks.x,crosswalks.y]:
		if center>=0. and absf(center-station)<1.53:
			return true
	for gate in driveways:
		if absf(gate.x-station)<=gate.y:
			return true
	return false

@export_storage var edge_edits: Dictionary = {}:
	set(value):
		edge_edits = value
		_request_frontage()
var edge_stamp := ""
var edge_draw: MeshInstance3D
var edge_blocks := []
var edge_by_id:={}
var edge_mesh: ArrayMesh

@export_group("路口连接")
@export var join_network := true:
	set(value):
		join_network = value
		queue_rebuild()
## 相交范围由优先级较高的路段提供铺装和碰撞。相同时主干路优先。
@export_range(-10, 10) var junction_priority := 0:
	set(value):
		junction_priority = value
		queue_rebuild()
## 公共铺装超出实际重叠区的距离，按 25 厘米网格对齐。-1 继承路网，全局值与局部值分开。
@export_range(-1.,6.,.05,"suffix:m") var junction_reach := -1.:
	set(value):
		junction_reach = -1. if value<0. else minf(value,6.)
		if is_node_ready():surface_changed.emit()
## 从公共铺装向本路渐变的距离，0 为直接拼接。标线与车辙同范围收束。
@export_range(0.,6.,.05,"suffix:m") var junction_blend := .9:
	set(value):
		junction_blend = clampf(value,0.,6.)
		if is_node_ready():surface_changed.emit()
## 自动为混凝土和沥青使用清晰的施工接缝。旧版渐变仍可显式使用。
@export_enum("自动","硬接缝","接缝羽化","旧版渐变") var junction_mode:=0:
	set(value):
		junction_mode=clampi(value,0,3)
		if is_node_ready():surface_changed.emit()
## 沿支路朝路口外退让，负值向主路内移动。
@export_range(-6.,6.,.01,"suffix:m") var junction_offset:=0.:
	set(value):
		junction_offset=clampf(value,-6.,6.)
		if is_node_ready():surface_changed.emit()
@export_range(-75.,75.,.5,"suffix:°") var junction_angle:=0.:
	set(value):
		junction_angle=clampf(value,-75.,75.)
		if is_node_ready():surface_changed.emit()
## 三次贝塞尔接缝左右控制柄沿法向的偏移（米）。
@export var junction_tangents:=Vector2.ZERO:
	set(value):
		junction_tangents=value.clampf(-6.,6.)
		if is_node_ready():surface_changed.emit()
## -1 继承路网转角半径，0 使用直角。
@export_range(-1.,6.,.05,"suffix:m") var junction_radius:=-1.:
	set(value):
		junction_radius=clampf(value,-1.,6.)
		if is_node_ready():surface_changed.emit()
@export_range(.1,1.5,.01) var junction_tension:=1.:
	set(value):
		junction_tension=clampf(value,.1,1.5)
		if is_node_ready():surface_changed.emit()
## 沥青层相对水泥面的高差，单位为米。0 保持共面。
@export_range(0.,.045,.001,"suffix:m") var junction_lip:=.022:
	set(value):
		junction_lip=clampf(value,0.,.045)
		if is_node_ready():surface_changed.emit()
## 控制接缝边缘的不规则程度、骨料与积灰，不影响路面内部。
@export_range(0.,1.5,.05) var junction_wear:=1.:
	set(value):
		junction_wear=clampf(value,0.,1.5)
		if is_node_ready():surface_changed.emit()
## 0 与 1 对应曲线起点、终点。无覆盖时沿用道路参数。
@export_storage var junction_ends:Dictionary={}:
	set(value):
		junction_ends=value
		if is_node_ready():surface_changed.emit()
@export_storage var placement_id := ""
@export_storage var datum := 0.0

@export_group("铺装外观")
@export_enum("现浇混凝土公路","混凝土方砖", "小块路砖", "砂砾土路", "沥青公路") var finish := 0:
	set(value):
		finish = value
		_update_material()
		queue_rebuild()
@export var tint := Color.WHITE:
	set(value):
		tint = value
		_update_material()
@export_range(0.15, 5, 0.05) var pattern_scale := 1.0:
	set(value):
		pattern_scale = value
		_update_material()
## 以地图 X 轴为零度，正值转向 Z 轴。使用 PCG 的圈选分区调整局部方向。
@export_range(-180.,180.,.1,"degrees") var tile_angle := 0.:
	set(value):
		tile_angle = value
		_update_material()
## 分区主接缝默认只留灰缝。可在 PCG 中逐边调整压边砖位置、角度与起排。
@export_range(0.,.45,.005,"suffix:m") var tile_border := 0.:
	set(value):
		tile_border = clampf(value,0.,.45)
		_update_tiles()
const MAX_ZONES := 8
const MAX_EDGES := 64
@export_storage var tile_zones: Array = []:
	set(value):
		tile_zones = value
		_update_tiles()
## 砂砾土路地台的内侧羽化距离，0 保留清晰边缘，不改变地形或碰撞。
@export_range(0.,2.,.025,"suffix:m") var plaza_feather := .82:
	set(value):
		plaza_feather = clampf(value,0.,2.)
		_update_soil()
## 土质边缘的不规则程度。
@export_range(0.,1.,.01) var plaza_noise := .58:
	set(value):
		plaza_noise = clampf(value,0.,1.)
		_update_soil()
@export_range(0, 1, 0.01, "suffix:m") var rim_width := .115:
	set(value):
		rim_width = clampf(value,0.,1.)
		_update_material()
		if is_plaza:_request_frontage()
@export_range(0, .65, .01) var seam_strength := .24:
	set(value):
		seam_strength = value
		_update_material()
## 沥青与混凝土公路。关闭时同时隐藏人行横道和停止线，保留路缘石。
@export_enum("不画线", "磨损白边线", "黄色虚线", "白边线与黄虚线") var markings := 3:
	set(value):
		markings = value
		_update_stripes()
## 车辙沿曲线行进，泥路出现压实土带，沥青表现为磨耗。
@export_range(0., 1.5, .05) var wheel_wear := .9:
	set(value):
		wheel_wear = value
		_update_stripes()
@export var custom_finish: Material:
	set(value):
		custom_finish = value
		_update_material()

@export_group("沿线布置 · PCG 菜单执行")
## Drop a building, streetlight or any Node3D scene here. Placement is committed to editable instances.
@export var placement_scene: PackedScene
@export_range(0.5, 120, 0.1, "suffix:m") var spacing := 18.0
@export_range(-40, 40, 0.1, "suffix:m") var side_offset := 6.0
@export_range(0, 200, 0.1, "suffix:m") var start_distance := 4.0
@export_range(-180, 180, 1, "degrees") var yaw_offset := 0.0
@export_range(-10, 10, 0.05, "suffix:m") var height_offset := 0.0
@export_range(1, 200) var limit := 12
@export_range(0, 5, 0.05, "suffix:m") var jitter := 0.0
@export var placement_seed := 1

var baked_part: Dictionary
var section_key := -1
var source_mesh: ArrayMesh
var draw: MeshInstance3D
var _shape: CollisionShape3D
var _material: ShaderMaterial
var _town_light := false
var _terrain: Node3D
var _pending := false
var footprint := PackedVector2Array()
var _last_frame: Transform3D
var joints := PackedVector3Array([Vector3.ZERO, Vector3.ZERO])


func _request_frontage() -> void:
	if is_inside_tree() and is_node_ready():
		edge_stamp = ""
		var town:=get_parent().get_parent()
		if Engine.is_editor_hint() and town.has_method("queue_frontage"):
			town.queue_frontage()
		else:
			surface_changed.emit()

func set_frontage(stamp: String, mesh: ArrayMesh, blocks: Array) -> void:
	edge_stamp = stamp
	edge_mesh = mesh
	edge_blocks = blocks
	edge_by_id.clear()
	for piece in blocks:
		edge_by_id[piece.id]=piece
	if not mesh and not is_instance_valid(edge_draw):
		return
	if not is_instance_valid(edge_draw):
		edge_draw = MeshInstance3D.new()
		edge_draw.name = "PlazaTrim" if is_plaza else "RoadTrim"
		edge_draw.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		add_child(edge_draw,false,Node.INTERNAL_MODE_BACK)
	edge_draw.mesh = mesh
	if is_plaza:
		if not edge_draw.material_override is ShaderMaterial or edge_draw.material_override.shader != Sill:
			var trim:=ShaderMaterial.new()
			trim.shader=Sill
			trim.set_shader_parameter("ly_town_day",_town_light)
			edge_draw.material_override=trim
		_update_trim()
	elif _town_light or (mesh and mesh.get_meta("has_verge",false)):
		if not edge_draw.material_override is ShaderMaterial or edge_draw.material_override.shader != Kerb:
			var stone := ShaderMaterial.new()
			stone.shader = Kerb
			stone.set_shader_parameter("ly_town_day",_town_light)
			edge_draw.material_override = stone
	elif not edge_draw.material_override is StandardMaterial3D:
		var mat := StandardMaterial3D.new()
		mat.vertex_color_use_as_albedo = true
		mat.roughness = .92
		mat.emission_enabled = true
		mat.emission = Color(.021,.020,.019)
		mat.cull_mode = BaseMaterial3D.CULL_DISABLED
		edge_draw.material_override = mat

func _update_trim() -> void:
	if is_plaza and is_instance_valid(edge_draw) and edge_draw.material_override is ShaderMaterial:
		var trim:=edge_draw.material_override as ShaderMaterial
		trim.set_shader_parameter("finish",finish)
		trim.set_shader_parameter("width_m",rim_width)
		trim.set_shader_parameter("tint",tint)

func _ready() -> void:
	var map := get_parent()
	while map and not map.has_node("EditableGround"):
		map = map.get_parent()
	if map:
		_terrain = map.get_node("EditableGround") as Node3D
	if Engine.is_editor_hint() and curve:
		for sibling in get_parent().get_children():
			if sibling == self:
				break
			if sibling is Path3D and sibling.get_script() == get_script() and sibling.placement_id == placement_id:
				placement_id = ""
			if sibling is Path3D and sibling.curve == curve:
				curve = curve.duplicate()
	draw = MeshInstance3D.new()
	draw.name = "Surface"
	draw.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(draw, false, Node.INTERNAL_MODE_BACK)
	var body := StaticBody3D.new()
	body.name = "PavingBody"
	body.collision_mask = 0
	add_child(body, false, Node.INTERNAL_MODE_BACK)
	_shape = CollisionShape3D.new()
	body.add_child(_shape)
	_material = ShaderMaterial.new()
	_material.shader = Finish
	_town_light = map != null and map.has_node(preload("profile.gd").DAY_NODE)
	_material.set_shader_parameter("ly_town_day", _town_light)
	_material.set_shader_parameter("repair_seed",float(String(name).hash() % 1021))
	if _town_light and map.get_node(preload("profile.gd").DAY_NODE).has_method("bind_pavement"):
		map.get_node(preload("profile.gd").DAY_NODE).bind_pavement(_material)
	_material.set_shader_parameter("detail_map", Detail)
	_material.set_shader_parameter("dirt_map", Dirt)
	_material.set_shader_parameter("dirt_relief", Relief)
	_update_stripes()
	if map and map.has_method("prepare_surface"):
		map.prepare_surface(self)
	if not baked_part.is_empty():
		apply_page(baked_part)
		return
	curve_changed.connect(queue_rebuild)
	set_notify_transform(true)
	if _terrain and _terrain.data and Engine.is_editor_hint():
		_terrain.data.maps_edited.connect(_terrain_edited)
	rebuild()


## Empty geometry marks a sleeping surface. Keep its authored path and material alive.
func apply_page(part: Dictionary) -> void:
	baked_part = part if not part.is_empty() else {"sleeping":true}
	if not is_instance_valid(draw):
		return
	set_frontage(part.get("edge_stamp",""),part.get("edge_mesh"),[])
	draw.mesh = part.get("mesh")
	source_mesh = draw.mesh
	footprint = part.get("footprint", PackedVector2Array())
	cover_windows=part.get("cover_windows",[])
	_shape.shape = part.get("shape")
	_shape.disabled = not collision_enabled or not is_visible_in_tree() or _shape.shape == null
	_last_frame = global_transform
	_update_material()


func _notification(what: int) -> void:
	if what == NOTIFICATION_TRANSFORM_CHANGED and is_node_ready() and global_transform != _last_frame:
		queue_rebuild()
	elif what == NOTIFICATION_VISIBILITY_CHANGED and is_node_ready():
		_update_visibility()


func _update_visibility() -> void:
	if is_instance_valid(_shape):
		_shape.disabled = not is_visible_in_tree() or not collision_enabled
	surface_changed.emit()


func _terrain_edited(bounds: AABB) -> void:
	# Undo retains removed roads, and inactive scene tabs can still receive this signal.
	if not is_inside_tree() or not follow_ground or not source_mesh:
		return
	var area := global_transform * source_mesh.get_aabb()
	var patch := Rect2(bounds.position.x, bounds.position.z, bounds.size.x, bounds.size.z)
	if patch.grow(1.).intersects(Rect2(area.position.x, area.position.z, area.size.x, area.size.z)):
		edge_stamp = ""
		queue_rebuild()


func queue_rebuild() -> void:
	if _pending and is_inside_tree() and is_node_ready() and Engine.is_editor_hint():
		var root:=get_parent().get_parent()
		if root.has_method("preview_path") and root._is_edited_map():
			root.preview_path(self)
		return
	if not baked_part.is_empty() or _pending or not is_node_ready() or not is_inside_tree():
		return
	_pending = true
	var map:=get_parent().get_parent()
	if Engine.is_editor_hint() and map.has_method("preview_path") and map._is_edited_map():
		map.preview_path(self)
	else:
		rebuild.call_deferred()


func rebuild() -> void:
	_pending = false
	edge_stamp = ""
	if not is_inside_tree() or not is_instance_valid(draw):
		return
	_last_frame = global_transform
	joints = _joint_directions()
	var builder := Builder.new()
	var mesh := builder.build(self, _terrain)
	section_key = -1
	footprint.clear()
	for point in builder.outline:
		var world := global_transform * point
		footprint.append(Vector2(world.x, world.z))
	if not is_plaza and follow_ground and curve and curve.point_count >= 2 and not builder.custom_outline:
		_clean_outline()
	elif follow_ground and not builder.width_samples.is_empty() and footprint.size()>=4:
		# A tight inside shoulder can double back beyond the next control.
		# Resolve it once, then use the same contour for the deck and the collider.
		if Geometry2D.triangulate_polygon(footprint).is_empty():
			var contours:=Geometry2D.merge_polygons(footprint,PackedVector2Array())
			var largest:=0.
			for polygon:PackedVector2Array in contours:
				var area:=0.
				for i in polygon.size():area+=polygon[i-1].cross(polygon[i])
				if absf(area)>largest:
					largest=absf(area)
					footprint=polygon
			if largest>0.:
				mesh=Builder.new().build_sections(self,_terrain,[footprint],[],[])
	source_mesh=mesh
	_assign_mesh(mesh)
	_update_material()
	_update_visibility()
	if Engine.is_editor_hint():
		update_configuration_warnings()


func _clean_outline() -> void:
	# A proper offset of the centerline avoids bow-ties where a short span turns sharply.
	var route := PackedVector2Array()
	for pt in curve.tessellate(5,4.):
		var at := Vector2(pt.x,pt.z)
		if route.is_empty() or route[-1].distance_squared_to(at) > .000025:
			route.append(at)
	if route.size() < 2:
		return
	var polygons := Geometry2D.offset_polyline(route,width*.5,Geometry2D.JOIN_MITER,Geometry2D.END_BUTT)
	if polygons.size() != 1 or footprint.size()<4:
		return
	# The offset library gives each end a perpendicular butt. At a shared
	# end keep the mesh's actual bisector instead, without reordering the
	# polygon (its indices also identify hand-edited kerb modules).
	var shared:=[]
	for i in 2:
		if joints[i].is_zero_approx():continue
		var at:=route[0] if i==0 else route[-1]
		var d:=route[1]-route[0] if i==0 else route[-1]-route[-2]
		var side:=Vector2(-d.y,d.x).normalized()*width*.5
		var index:=0 if i==0 else (footprint.size()>>1)-1
		shared.append([at-side,footprint[index]])
		shared.append([at+side,footprint[footprint.size()-1-index]])
	footprint.clear()
	for p in polygons[0]:
		var world := to_global(Vector3(p.x,0,p.y))
		var at:=Vector2(world.x,world.z)
		for pair in shared:
			if p.distance_squared_to(pair[0])<.000001:
				at=pair[1]
				break
		footprint.append(at)


## Grading uses the foundation plane. Hard surfaces add their wearing course
## to the mesh itself, including the collision top. Keep authored free decks.
const Course=preload("junction_profile.gd")
func course_height() -> float:
	if not follow_ground or finish==3:return 0.
	var base:=0.
	if control_grading and grade_terrain:base=Course.PAD_BASE if is_plaza else Course.ROAD_BASE
	return base+tar_height()

func tar_height() -> float:
	return Course.TAR if follow_ground and finish==4 and not is_plaza else 0.

func deck_lift() -> float:
	return road_lift()+course_height()

func body_depth() -> float:
	return maxf(thickness,course_height()+.025) if finish!=3 else thickness

func road_lift() -> float:
	if grade_terrain and control_grading:
		return 0.
	if grade_terrain and get_parent().get_parent().has_method("fit_ground"):
		return surface_offset
	return surface_offset + global_position.y - datum


func set_sections(key: int, pieces: Array, caps: Array, seams: Array) -> void:
	section_key = key
	var map:=get_parent().get_parent()
	if Engine.is_editor_hint() and map.has_method("preview_section") and map._is_edited_map():
		map.preview_section(self,[key,pieces,caps,seams])
		return
	apply_sections(key,pieces,caps,seams)


func apply_sections(key:int,pieces:Array,caps:Array,seams:Array) -> void:
	if section_key!=key or not is_inside_tree():
		return
	var builder := Builder.new()
	_assign_mesh(builder.build_sections(self, _terrain, pieces, caps, seams))


func reset_sections() -> void:
	if section_key != -1:
		# A cached crossing carries its clipped cap. When the last neighbour
		# disappears, the original uncut strip must be rebuilt from the curve.
		if not baked_part.is_empty():
			baked_part = {}
			rebuild()
			return
		section_key = -1
		_assign_mesh(source_mesh)


func _assign_mesh(mesh: ArrayMesh) -> void:
	draw.mesh = mesh
	_shape.shape = null
	if mesh and collision_enabled:
		# Only the walkable cap is needed for a conforming surface.
		# Vertical skirts buried in the terrain would snag a walking character.
		var faces := mesh.get_faces()
		if follow_ground and road_lift() < .1:
			faces.resize(mesh.get_meta("top_indices"))
		var hull := ConcavePolygonShape3D.new()
		hull.backface_collision = true
		hull.set_faces(faces)
		_shape.shape = hull
	if Engine.is_editor_hint():
		update_gizmos()


# Matching street ends share the bisector of their tangents. Rebuild just affected neighbors.
func refresh_joints() -> void:
	if joints != _joint_directions():
		queue_rebuild()


func _joint_directions() -> PackedVector3Array:
	var result := PackedVector3Array([Vector3.ZERO, Vector3.ZERO])
	if is_plaza or not curve or curve.point_count < 2 or curve.closed or is_zero_approx(global_basis.determinant()):
		return result
	var ends := [to_global(curve.get_point_position(0)), to_global(curve.get_point_position(curve.point_count-1))]
	var inverse := global_basis.inverse()
	for other in get_parent().get_children():
		if not other is Path3D or other == self or other.get_script() != get_script():
			continue
		if other.is_plaza or not other.curve or other.curve.point_count < 2 or other.finish != finish or not other.is_visible_in_tree():
			continue
		for j in 2:
			var index: int = 0 if j == 0 else other.curve.point_count - 1
			var tip: Vector3 = other.to_global(other.curve.get_point_position(index))
			for i in 2:
				if tip.distance_squared_to(ends[i]) > .0036 or not result[i].is_zero_approx():
					continue
				# Use the adjoining mesh chord on both sides of this cut.
				# A fixed-distance sample on a Bezier yields a different tangent.
				var samples:PackedVector3Array=other.curve.tessellate(5,4.)
				for k in range(1,samples.size()):
					var p:=samples[k if j==0 else -1-k]
					var chord:Vector3=other.global_basis*(p-other.curve.get_point_position(index))
					if chord.length_squared()>.000025:
						result[i]=inverse*chord
						break
	return result


func _update_stripes() -> void:
	if _material:
		_material.set_shader_parameter("markings", markings)
		_material.set_shader_parameter("crosswalks",crosswalks)
		_material.set_shader_parameter("wheel_wear", wheel_wear)
		_update_covers()


const Lids=preload("res://addons/ef_pcg/road_lids.gd")
var cover_windows:Array=[]
var resolved_covers:={}

func _update_covers(preview:Variant=null) -> void:
	if not _material or not is_inside_tree():return
	var slots:PackedVector2Array=service_covers if preview==null else preview
	resolved_covers=Lids.resolve(self,slots)
	var lids:=PackedVector4Array()
	for row:Dictionary in resolved_covers.values():lids.append(row.shader)
	_material.set_shader_parameter("cover_count",lids.size())
	if not lids.is_empty():
		lids.resize(Lids.MAX_SLOTS)
		_material.set_shader_parameter("service_covers",lids)


func _update_soil() -> void:
	if not _material:return
	_material.set_shader_parameter("plaza_feather",plaza_feather if is_plaza and follow_ground else 0.)
	_material.set_shader_parameter("plaza_noise",plaza_noise)

# The zone points move with the Path3D. Joint angles and module sizes use
# the same world XZ coordinates as the paving shader.
func tile_polygon(zone:Dictionary) -> PackedVector2Array:
	var outline:=PackedVector2Array()
	for pt in zone.points:
		var wp:=global_transform*Vector3(pt.x,0.,pt.y)
		outline.append(Vector2(wp.x,wp.z))
	return outline

func visible_joint(poly:PackedVector2Array,index:int) -> PackedVector2Array:
	var span:=PackedVector2Array([poly[index],poly[(index+1)%poly.size()]])
	if footprint.size()<3:return span
	var longest:=PackedVector2Array()
	var length:=0.
	for piece in Geometry2D.intersect_polyline_with_polygon(span,footprint):
		var size:=piece[0].distance_squared_to(piece[-1])
		if size>length:
			length=size
			longest=PackedVector2Array([piece[0],piece[-1]])
	return longest

func primary_joint(zone:Dictionary,poly:PackedVector2Array) -> int:
	if zone.has("seam_edge"):return posmod(zone.seam_edge,poly.size())
	var best:=0
	var longest:=0.
	for i in poly.size():
		var span:=visible_joint(poly,i)
		if span.size()<2:continue
		var size:=span[0].distance_squared_to(span[1])
		if size>longest:
			best=i
			longest=size
	return best

# A viewport drag may preview a temporary outline without dirtying the scene.
func _update_tiles(preview:Variant=null) -> void:
	if not _material:return
	var base:=Vector2.from_angle(deg_to_rad(tile_angle))
	_material.set_shader_parameter("tile_axis",base)
	var edges:=PackedVector4Array()
	var zones:=PackedVector4Array()
	var courses:=PackedVector2Array()
	var phases:=PackedVector2Array()
	if finish in [1,2]:
		var source:Array=tile_zones if preview==null else preview
		for zone in source:
			var poly:=tile_polygon(zone)
			if zones.size()>=MAX_ZONES or edges.size()+poly.size()>MAX_EDGES:break
			if poly.size()<3:continue
			var joint:=primary_joint(zone,poly)
			var overrides:Dictionary=zone.get("courses",{})
			for i in poly.size():
				var a:=poly[i]
				var b:=poly[(i+1)%poly.size()]
				edges.append(Vector4(a.x,a.y,b.x,b.y))
				# Signed width selects lengthwise or crosswise laying.
				courses.append(overrides.get(i,Vector2(tile_border if i==joint else 0.,0.)))
			# Reflect the starting grid across the cut. For a bisector the
			# running bond meets exactly, including every other half-brick.
			var first:=poly[joint]
			var last:=poly[(joint+1)%poly.size()]
			var tangent:=(last-first).normalized()
			var dir:=Vector2.from_angle(deg_to_rad(zone.angle))
			if dir.dot(base.reflect(tangent))<0.:dir=-dir
			var span:=visible_joint(poly,joint)
			var anchor:=(span[0]+span[1])*.5 if span.size()==2 else (first+last)*.5
			var delta:=base-dir
			var sum_axis:=base+dir
			phases.append(Vector2(anchor.dot(delta),anchor.dot(Vector2(-sum_axis.y,sum_axis.x))))
			zones.append(Vector4(dir.x,dir.y,edges.size(),0.))
	_material.set_shader_parameter("zone_count",zones.size())
	if not zones.is_empty():
		zones.resize(MAX_ZONES)
		phases.resize(MAX_ZONES)
		edges.resize(MAX_EDGES)
		courses.resize(MAX_EDGES)
		_material.set_shader_parameter("zones",zones)
		_material.set_shader_parameter("zone_phases",phases)
		_material.set_shader_parameter("zone_edges",edges)
		_material.set_shader_parameter("edge_courses",courses)

func _update_material() -> void:
	if not _material:
		return
	_update_trim()
	_update_tiles()
	_update_covers()
	_update_soil()
	_material.set_shader_parameter("finish", finish)
	# A footpath can extend into a hard forecourt. Keep earth below masonry,
	# with enough depth separation from Terrain3D for an overhead view.
	var lift := .014 if is_plaza else .026
	if _town_light and finish == 3:
		lift = .005 if is_plaza else .008
	_material.set_shader_parameter("draw_lift", lift if control_grading and grade_terrain and (finish==3 or not follow_ground) else 0.)
	_material.set_shader_parameter("roadway", not is_plaza)
	_material.set_shader_parameter("pattern_scale", pattern_scale)
	_material.set_shader_parameter("tint", tint)
	_material.set_shader_parameter("rim", rim_width)
	_material.set_shader_parameter("seam_strength", seam_strength)
	draw.material_override = custom_finish if custom_finish else _material
	if is_node_ready() and baked_part.is_empty():
		surface_changed.emit()


func _get_configuration_warnings() -> PackedStringArray:
	if is_instance_valid(draw) and not source_mesh:
		return ["地台至少需要三个不自交的控制点，道路至少需要两个不同的控制点。"]
	if not service_covers.is_empty():
		if is_plaza or finish not in [0,4]:
			return ["检修井位置已保留，仅在混凝土和沥青道路上显示。"]
		if service_covers.size() > 4:
			return ["每条道路最多显示 4 个检修井。"]
		if curve:
			for slot in service_covers:
				if slot.x < .48 or slot.x > curve.get_baked_length() - .48:
					return ["检修井距道路两端应至少 0.48 米，超出范围的井盖已隐藏。"]
	return []


func placement_transforms(settings:Dictionary={}) -> Array[Transform3D]:
	var result: Array[Transform3D] = []
	if not curve or curve.point_count < 2:
		return result
	var cfg_placement_seed:int=settings.get("placement_seed",placement_seed)
	var cfg_limit:int=settings.get("limit",limit)
	var cfg_start_distance:float=settings.get("start_distance",start_distance)
	var cfg_spacing:float=settings.get("spacing",spacing)
	var cfg_side_offset:float=settings.get("side_offset",side_offset)
	var cfg_jitter:float=settings.get("jitter",jitter)
	var cfg_height_offset:float=settings.get("height_offset",height_offset)
	var cfg_yaw_offset:float=settings.get("yaw_offset",yaw_offset)
	var rng := RandomNumberGenerator.new()
	rng.seed = cfg_placement_seed
	var guide:=curve
	if is_plaza and not curve.closed and curve.point_count>=3:
		guide=curve.duplicate(true)
		guide.closed=true
	var length := guide.get_baked_length()
	for i in cfg_limit:
		var distance := cfg_start_distance + cfg_spacing * i
		if distance>length or (guide.closed and is_equal_approx(distance,length)):
			break
		var point := to_global(guide.sample_baked(distance))
		var tangent := global_basis * (guide.sample_baked(minf(length,distance+.1)) - guide.sample_baked(maxf(0.,distance-.1)))
		tangent.y = 0.
		if tangent.is_zero_approx():
			continue
		var side := tangent.normalized().cross(Vector3.UP)
		point += side * (cfg_side_offset + rng.randf_range(-cfg_jitter, cfg_jitter))
		if _terrain and _terrain.data:
			var ground_y: float = _terrain.data.get_surface_height(point)
			if not is_finite(ground_y):
				continue
			point.y = ground_y
		point.y += cfg_height_offset
		var facing := -side * signf(cfg_side_offset) if not is_zero_approx(cfg_side_offset) else tangent.normalized()
		var yaw := atan2(facing.x, facing.z) + deg_to_rad(cfg_yaw_offset)
		result.append(Transform3D(Basis(Vector3.UP, yaw), point))
	return result
