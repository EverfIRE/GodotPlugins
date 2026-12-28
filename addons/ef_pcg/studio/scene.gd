@tool
extends RefCounted
const Surface = preload("../surface.gd")
const Rail = preload("../rail_path.gd")
const Ops = preload("../path_ops.gd")
const Scatter = preload("scatter.gd")
const Shapes = preload("shapes.gd")
const Layer = preload("layer.gd")
const TYPES := ["道路","地台","护栏","散布区","物件"]
enum Kind { ROAD, PLAZA, RAIL, PLOT, PROP }

static func kind(n:Node) -> int:
	if n is Rail: return Kind.RAIL
	if n is Surface: return Kind.PLAZA if n.is_plaza else Kind.ROAD
	if n is Scatter: return Kind.PLOT
	if n is MeshInstance3D and n.has_meta(Scatter.BLOCKER): return Kind.PROP
	return -1

static func path(type:int,points:PackedVector3Array) -> Path3D:
	var n = Rail.new() if type==Kind.RAIL else Surface.new()
	n.name = TYPES[type]
	n.curve = Curve3D.new()
	n.curve.resource_local_to_scene = true
	for p in points: n.curve.add_point(p)
	n.grade_terrain = false
	if type==Kind.RAIL:
		n.follow_ground = false
		n.join_network = false
		n.rail_style = 1
		n.fence_height = 1.05
	elif type==Kind.PLAZA:
		n.curve.closed = true
		n.is_plaza = true
		n.finish = 1
		n.markings = 0
		n.surface_offset = .12
	else:
		n.finish = 4
		n.width = 3.8
		n.surface_offset = .045
	return n

static func plot(center:Vector3,size:Vector2) -> Node3D:
	var n := Scatter.new()
	n.name = TYPES[Kind.PLOT]
	n.position = center
	n.extent = size
	return n

static func prop(point:Vector3) -> MeshInstance3D:
	var n := MeshInstance3D.new()
	n.name = TYPES[Kind.PROP]
	n.position = point
	n.mesh = Shapes.make(Shapes.Kind.BEACON)
	n.set_meta(Scatter.BLOCKER,true)
	return n

static func _add(root:Node3D,n:Node,label:String):
	n.name = label
	root.add_child(n,true)
	n.owner = root

static func demo() -> Node3D:
	var root := Layer.new()
	root.name = "PCG Garden"
	var ground := MeshInstance3D.new()
	var slab := BoxMesh.new()
	slab.size = Vector3(44,.8,32)
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color("697d49")
	mat.roughness = .97
	slab.material = mat
	ground.mesh = slab
	ground.position.y = -.4
	_add(root,ground,"草地")
	var road := path(Kind.ROAD,PackedVector3Array([Vector3(-22,0,6),Vector3(-12,0,6),
		Vector3(-3,0,2),Vector3(3,0,-4),Vector3(13,0,-6),Vector3(22,0,-6)]))
	var weights := {}
	for i in road.curve.point_count: weights[i] = 1.
	road.curve = Ops.smooth(road.curve,weights,.7)
	_add(root,road,"林间公路")
	var plaza := path(Kind.PLAZA,PackedVector3Array([Vector3(3,0,-.65),
		Vector3(10,0,-.65),Vector3(13,0,2.35),Vector3(13,0,6.5),
		Vector3(10.5,0,9),Vector3(3,0,9),Vector3(.5,0,6.5),Vector3(.5,0,2.35)]))
	_add(root,plaza,"观景地台")
	var rail := path(Kind.RAIL,PackedVector3Array([Vector3(.7,.12,3),Vector3(.7,.12,6.35),
		Vector3(3.1,.12,8.8),Vector3(10.4,.12,8.8),Vector3(12.8,.12,6.4),Vector3(12.8,.12,2.4)]))
	_add(root,rail,"木质围栏")
	for p:Vector3 in [Vector3(-16,0,8.35),Vector3(-8,0,7.1),Vector3(-1,0,3.45),
			Vector3(3.25,.12,.4),Vector3(9.8,.12,.4),Vector3(15,0,-3.6)]:
		_add(root,prop(p),"引路灯")
	var trees := plot(Vector3(-10.5,0,0),Vector2(20,29))
	trees.spacing = 2.35
	trees.density = .81
	_add(root,trees,"松林")
	var autumn := plot(Vector3(10.5,0,-.5),Vector2(20,28))
	autumn.species = Shapes.Kind.ASPEN
	autumn.seed_value = 331
	autumn.spacing = 2.85
	autumn.density = .7
	_add(root,autumn,"秋林")
	var grass := plot(Vector3.ZERO,Vector2(43,31))
	grass.species = Shapes.Kind.TUFT
	grass.seed_value = 971
	grass.spacing = .86
	grass.density = .68
	grass.clearance = .2
	_add(root,grass,"林下草丛")
	var rocks := plot(Vector3(-5,0,-.5),Vector2(31,29))
	rocks.species = Shapes.Kind.BOULDER
	rocks.seed_value = 732
	rocks.spacing = 3.2
	rocks.density = .46
	_add(root,rocks,"林边砾石")
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-47,-37,0)
	sun.light_color = Color("fff3d9")
	sun.light_energy = .95
	sun.shadow_enabled = true
	_add(root,sun,"斜阳")
	var sky := WorldEnvironment.new()
	sky.environment = Environment.new()
	sky.environment.background_mode = Environment.BG_COLOR
	sky.environment.background_color = Color("2b4857")
	sky.environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	sky.environment.ambient_light_color = Color("c2dcf6")
	sky.environment.ambient_light_energy = .42
	_add(root,sky,"环境")
	var cam := Camera3D.new()
	cam.projection = Camera3D.PROJECTION_ORTHOGONAL
	cam.size = 36.
	cam.look_at_from_position(Vector3(18,31,43),Vector3.ZERO,Vector3.UP)
	cam.current = true
	_add(root,cam,"相机")
	return root

static func create_example(file:String) -> Error:
	if FileAccess.file_exists(file):return ERR_ALREADY_EXISTS
	var garden := demo()
	var bundle := PackedScene.new()
	var err := bundle.pack(garden)
	garden.free()
	if err!=OK:return err
	return ResourceSaver.save(bundle,file)
