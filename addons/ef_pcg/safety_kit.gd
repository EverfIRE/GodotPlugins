@tool
extends StaticBody3D
## Procedural road furniture. +Z faces approaching drivers.
enum Kind { BARRICADE, ROCKFALL, CHEVRON }

@export_enum("封路栏", "落石警告", "回弯线形标") var kind: int = Kind.BARRICADE:
	set(value):
		kind = value
		_refresh()

@export_range(0.6, 2.25, .01, "suffix:m") var post_height := 1.5:
	set(value):
		post_height = value
		_refresh()

@export_color_no_alpha var paint := Color("b9492d"):
	set(value):
		paint = value
		_refresh()

const STEEL := Color("515853")
const ZINC := Color("979689")
const ENAMEL := Color("e8dfbf")
const TIRE := Color("373933")
const AMBER := Color("eeac3b")
const INK := Color("393833")
var _builder: SurfaceTool


func _ready() -> void:
	_refresh()


func _refresh() -> void:
	if not is_node_ready():
		return
	var draw := get_node_or_null("Fittings") as MeshInstance3D
	if not draw:
		draw = MeshInstance3D.new()
		draw.name = "Fittings"
		add_child(draw)
		var mat := StandardMaterial3D.new()
		mat.vertex_color_use_as_albedo = true
		mat.vertex_color_is_srgb = true
		mat.roughness = .83
		draw.material_override = mat
	var collider := get_node_or_null("Support") as CollisionShape3D
	if not collider:
		collider = CollisionShape3D.new()
		collider.name = "Support"
		collider.shape = BoxShape3D.new()
		add_child(collider)
	var shape := collider.shape as BoxShape3D
	_builder = SurfaceTool.new()
	_builder.begin(Mesh.PRIMITIVE_TRIANGLES)
	if kind == Kind.BARRICADE:
		_gate()
		shape.size = Vector3(1.96, .8, .42)
	else:
		_sign()
		shape.size = Vector3(.15, post_height + .25, .15)
	collider.position = Vector3.UP * shape.size.y * .5
	_builder.index()
	draw.mesh = _builder.commit()
	_builder = null


# Merge the painted faces, supports and hardware into one surface.
func _solid(mesh: PrimitiveMesh, p: Vector3, color: Color, basis := Basis.IDENTITY) -> void:
	var data := mesh.get_mesh_arrays()
	var vertices: PackedVector3Array = data[Mesh.ARRAY_VERTEX]
	var normals: PackedVector3Array = data[Mesh.ARRAY_NORMAL]
	var indices: PackedInt32Array = data[Mesh.ARRAY_INDEX]
	_builder.set_color(color)
	for i in indices:
		_builder.set_normal(basis * normals[i])
		_builder.add_vertex(p + basis * vertices[i])


func _box(p: Vector3, size: Vector3, color: Color, tilt := 0.) -> void:
	var mesh := BoxMesh.new()
	mesh.size = size
	_solid(mesh, p, color, Basis(Vector3.RIGHT, tilt))


func _round(p: Vector3, radius: float, height: float, color: Color, face := false) -> void:
	var mesh := CylinderMesh.new()
	mesh.radial_segments = 20 if face else 8
	mesh.rings = 0
	mesh.top_radius = radius
	mesh.bottom_radius = radius
	mesh.height = height
	_solid(mesh, p, color, Basis(Vector3.RIGHT, PI * .5) if face else Basis.IDENTITY)


func _face(origin: Vector3, outline: PackedVector2Array, color: Color, scale := 1.) -> void:
	var indices := Geometry2D.triangulate_polygon(outline)
	_builder.set_normal(Vector3.BACK)
	_builder.set_color(color)
	indices.reverse()
	for i in indices:
		var v := outline[i] * scale
		_builder.add_vertex(origin + Vector3(v.x, v.y, 0.))


func barrier_mesh() -> ArrayMesh:
	_builder=SurfaceTool.new()
	_builder.begin(Mesh.PRIMITIVE_TRIANGLES)
	_gate()
	_builder.index()
	var result:=_builder.commit()
	_builder=null
	return result


func _gate() -> void:
	for x in [-.76, .76]:
		for side in [-1., 1.]:
			_box(Vector3(x, .355, side*.15), Vector3(.077, .8, .068), ZINC, -side*.315)
			_box(Vector3(x, .034, side*.268), Vector3(.22, .119, .15), TIRE)
		_round(Vector3(x, .75, 0), .069, .067, STEEL)
		_round(Vector3(x, .825, 0), .054, .095, AMBER)
		_round(Vector3(x, .876, 0), .039, .01, ENAMEL)
	_box(Vector3(0, .56, .15), Vector3(1.99, .316, .074), STEEL)
	_box(Vector3(0, .56, .189), Vector3(1.963, .284, .01), ENAMEL)
	for i in 6:
		var x := -.978 + i * .322
		_face(Vector3(x, .56, .197), [Vector2(0., -.141), Vector2(.16, -.141),
				Vector2(.322, .141), Vector2(.162, .141)], paint)
	for x in [-.945, .945]:
		for y in [.458, .662]:
			_round(Vector3(x, y, .199), .013, .008, STEEL, true)
	_box(Vector3(0., .835, .139), Vector3(.056, .26, .045), STEEL)
	_round(Vector3(0., .96, .18), .213, .024, ZINC, true)
	_round(Vector3(0., .96, .199), .202, .017, ENAMEL, true)
	_round(Vector3(0., .96, .211), .18, .01, paint, true)
	_box(Vector3(0., .96, .218), Vector3(.281, .078, .008), ENAMEL)


func _sign() -> void:
	var h := post_height
	_round(Vector3(0., (h-.07) * .5, -.06), .043, h+.47, ZINC)
	_round(Vector3(0., -.06, -.06), .122, .38, STEEL)
	_round(Vector3(0., .157, -.06), .072, .062, ZINC)
	for y in [-.136, .118]:
		_box(Vector3(0., h+y, -.043), Vector3(.39, .047, .028), STEEL)
		_box(Vector3(0., h+y, -.091), Vector3(.1, .045, .048), STEEL)
	if kind == Kind.CHEVRON:
		_box(Vector3(0., h, 0.), Vector3(.52, .689, .036), ZINC)
		_box(Vector3(0., h, .02), Vector3(.493, .658, .014), INK)
		_face(Vector3(0., h, .029), [Vector2(-.204, .29), Vector2(.006, .29),
				Vector2(.214, 0.), Vector2(.006, -.29), Vector2(-.204, -.29),
				Vector2(.004, 0.)], paint)
	else:
		var border := PackedVector2Array([Vector2(0., .514), Vector2(.47, -.30), Vector2(-.47, -.30)])
		# Thin metal backing faces away from traffic.
		var backing := PrismMesh.new()
		backing.size = Vector3(.94, .814, .039)
		_solid(backing, Vector3(0., h+.107, -.002), ZINC)
		_face(Vector3(0., h, .019), border, INK, .985)
		_face(Vector3(0., h, .022), border, paint, .879)
		_face(Vector3(0., h, .025), [Vector2(.0, .272), Vector2(.289, -.184),
				Vector2(.031, -.184), Vector2(.111, -.08), Vector2(.07, .008),
				Vector2(.085, .051), Vector2(-.031, .174)], INK)
		for stone in [Vector3(-.102, .097, .04), Vector3(-.015, .0, .03), Vector3(-.171, -.104, .058)]:
			_round(Vector3(stone.x, h+stone.y, .026), stone.z, .007, INK, true)
