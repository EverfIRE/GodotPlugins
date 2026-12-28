extends SceneTree
const Backend = preload("res://addons/ef_pcg/backend.gd")
const Regions = preload("res://addons/ef_pcg/region_selection.gd")
const Ops = preload("res://addons/ef_pcg/path_ops.gd")
const Builder = preload("res://addons/ef_pcg/surface_builder.gd")
var checks := 0
var failures := 0

func check(ok: bool, label: String) -> void:
	checks += 1
	if not ok:
		printerr("Failed ", label)
		failures += 1

func _initialize() -> void:
	check(Backend.core != null, "register EFPCGCore")
	if Backend.core:
		test_scatter()
		test_regions()
		test_paths()
		test_mesh()
	print("PCG core ", checks, " checks, failures=", failures)
	quit(int(failures > 0))

func test_scatter() -> void:
	var core := Backend.core
	var whole := Rect2(-17.5,-20,35,40)
	var blocked := PackedVector2Array([Vector2(-4,-3), Vector2(4,-3), Vector2(4,3), Vector2(-4,3)])
	var full: PackedVector3Array = core.scatter(whole, 0.7, -77, 0.78, [blocked], 0.6)
	var left: PackedVector3Array = core.scatter(Rect2(-17.5,-20,17.5,40), 0.7, -77, 0.78, [blocked], 0.6)
	var right: PackedVector3Array = core.scatter(Rect2(0,-20,17.5,40), 0.7, -77, 0.78, [blocked], 0.6)
	check(full.size() > 1200 and left.size() + right.size() == full.size(), "page totals")
	check(full == core.scatter(whole,0.7,-77,0.78,[blocked],0.6), "repeatability")
	check(full != core.scatter(whole,0.7,-76,0.78,[blocked],0.6), "seed")
	var origin := Vector2(1.9,-1.2)
	var buffer: PackedFloat32Array = core.instance_buffer(full,origin,0.7,-77,1.85)
	check(buffer == reference_buffer(full,origin,0.7,-77,1.85), "MultiMesh transform bytes")
	var expected := {}
	for p in full:
		var v := Vector2(p.x,p.z)
		check(whole.has_point(v) and v.distance_to(v.clamp(Vector2(-4,-3),Vector2(4,3))) > 0.6, "exclusion")
		expected[p] = true
	for p in right + left:
		check(expected.erase(p), "page overlap or missing")
	check(expected.is_empty(), "partition equivalence")
	check(core.scatter(whole, 0, 1, 1).is_empty(), "bad spacing")
	check(core.scatter(whole, 0.001, 1, 1).is_empty(), "budget")
	check(core.scatter(Rect2(0,0,350,350), 0.35, 1, 0.001).size() > 800, "exact decimal grid")
	check(core.scatter(Rect2(-350,-350,350,350), 0.35, 1, 0.001).size() > 800, "negative decimal grid")

func test_regions() -> void:
	var cells := {}
	var active := {}
	for x in range(-7,8):
		for z in range(-6,7):
			var cell := Vector2i(x,z)
			cells[cell] = {}
			if (z + x) % 3 == 0:
				active[cell] = true
	for point in [Vector2.ZERO, Vector2(11.193,-5.01), Vector2(-999,2000), Vector2(-128,64)]:
		for cap in [1, 7, 64, 300]:
			for overview in [true, false]:
				Backend.enabled = false
				var ref := Regions.select(cells,active,point,32,91,27,overview,cap)
				Backend.enabled = true
				var got := Regions.select(cells,active,point,32,91,27,overview,cap)
				check(ref == got and ref.keys() == got.keys(), "page order %s / %s / %s" % [point, cap, overview])

func test_paths() -> void:
	var c := Curve3D.new()
	var weights := {}
	for i in 48:
		c.add_point(Vector3(i, sin(i), cos(i*0.8)), Vector3(-1, i, 0), Vector3(1, -i, 0))
		c.set_point_tilt(i, i*0.1)
		if i % 4 != 2:
			weights[i] = sin(i)*0.3+0.6
	c.set_meta("test", 11)
	for closed in [true, false]:
		c.closed = closed
		var original: Dictionary = c.get("_data")
		Backend.enabled = false
		var ref := Ops.smooth(c,weights,0.75)
		Backend.enabled = true
		var got := Ops.smooth(c,weights,0.75)
		check(original == c.get("_data"), "source mutation")
		check(got.closed == closed and got.get_meta("test") == 11, "curve flags")
		check(got.get("_data") == ref.get("_data") and got.get("_data") != original, "handles and tilt")

func test_mesh() -> void:
	var b := Builder.new()
	b.width = 6.75
	b.width_samples = PackedVector2Array([Vector2(0,0.25), Vector2(8,-1), Vector2(36,0.75)])
	b.frame = Transform3D(Basis(Vector3.UP,0.25), Vector3(5,8,-4))
	b.top_vertex_count = 1999
	for i in 2400:
		b.vertices.append(Vector3(cos(i)*10,sin(i),i*0.007))
		b.coordinates.append(Vector2(i%8,i*0.012))
		b.borders.append(i%4-0.1)
	for route in [false,true]:
		b.is_route = route
		b.seams = []
		for blend in [false,true]:
			b.seams.append({"rect":Rect2(4,-3,6,6), "distance":7.265, "blend":blend,
				"tile_angle":32.46, "style":Vector4(1,2,3,0.5), "tint":Color(0.2,0.1,0.33)})
			var uv := b.coordinates.duplicate()
			var got: Dictionary = Backend.core.surface_channels(b.vertices,b.borders,uv,b.frame,
				{"top":b.top_vertex_count,"route":route,"width":b.width,"widths":b.width_samples,"seams":b.seams})
			var ref := b._reference_channels()
			for key in ref:
				check(got.get(key)==ref[key], "mesh buffer "+key)
			b.coordinates = uv



func reference_buffer(points: PackedVector3Array, origin: Vector2, spacing: float,
		seed: int, scale_factor: float) -> PackedFloat32Array:
	var data := PackedFloat32Array()
	data.resize(points.size()*12)
	for i in points.size():
		var p := points[i]
		var bits := hash(Vector3i(floori(p.x/spacing),seed,floori(p.z/spacing)))
		var angle := TAU*(bits & 65535)/65536.
		var s := scale_factor*(.75+.5*((bits>>16)&65535)/65535.)
		var off := i*12
		data[off] = s*cos(angle)
		data[off+2] = s*sin(angle)
		data[off+3] = p.x-origin.x
		data[off+5] = s
		data[off+8] = -data[off+2]
		data[off+10] = data[off]
		data[off+11] = p.z-origin.y
	return data
