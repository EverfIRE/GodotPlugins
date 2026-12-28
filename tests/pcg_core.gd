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
		test_batch_and_lips()
		test_relief()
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


const Batch = preload("res://addons/ef_pcg/path_selection.gd")
const Joint = preload("res://addons/ef_pcg/junction_profile.gd")

func test_batch_and_lips() -> void:
	var batch:=Batch.new()
	batch.pick(0,false,false,6,true)
	batch.pick(5,true,true,6,true)
	batch.pick(4,true,true,6,true)
	var c:=Curve3D.new()
	for i in 6:
		c.add_point(Vector3(i,2*i,3),Vector3.ONE,Vector3.BACK)
		c.set_point_tilt(i,.125*i)
	c.closed=true
	c.set_meta("tag",7)
	var edit:=Transform3D(Basis(Vector3.UP,.7),Vector3(-3,2,1.2))
	var ring:=PackedVector2Array([Vector2(-4,-2),Vector2(4,-2),Vector2(4,2),Vector2(-4,2)])
	var results:=[]
	for on in [false,true]:
		Backend.enabled=on
		var ids:=batch.indices(6,true)
		check(ids=={0:1.,4:1.,5:1.} and batch.indices(6,false)==ids,"shared endpoints")
		ids[1]=.42
		var draft:=c.duplicate(true) as Curve3D
		batch.transform_curve(draft,ids,edit)
		check(draft.closed and draft.get_meta("tag")==7 and draft.get_point_tilt(4)==.5 and draft.get_point_position(2)==c.get_point_position(2),"metadata and unselected point")
		results.append([draft,Joint.approach(ring,Vector2(0,6),Vector2(.2,1.),16.)])
		check(Joint.approach(ring,Vector2(0,-3),Vector2.ZERO,4.).is_empty(),"zero ray")
	for i in 6:
		var a:Curve3D=results[0][0]
		var b:Curve3D=results[1][0]
		check(a.get_point_position(i).is_equal_approx(b.get_point_position(i)) and a.get_point_in(i).is_equal_approx(b.get_point_in(i)) and a.get_point_out(i).is_equal_approx(b.get_point_out(i)),"weighted batch transform")
	check(results[0][1].normal==results[1][1].normal and results[0][1].position.is_equal_approx(results[1][1].position),"intersection ray")
	batch.points.clear()
	batch.spans.erase(4)
	check(batch.indices(6,false).is_empty() and batch.indices(6,true).size()==2,"closing edge")
	var b:=Builder.new()
	b.is_route=true
	for i in 217:
		b.vertices.append(Vector3((i%7-3)*.55,0.,float(i/7)*.25-3.75))
		b.coordinates.append(Vector2(.5,2.))
		b.borders.append(-1. if absf(b.vertices[-1].z)<2.5 else .2)
	b.top_vertex_count=b.vertices.size()
	for cap in [false,true]:
		for width in [0.,.42,2.2]:
			b.seams=[]
			for side in [-1.,1.]:
				b.seams.append({"rect":Rect2(-3,-2.5,6,5),"distance":5.,"blend":true,"cut_normal":Vector2(.16,side).normalized(),
					"outward":Vector2(0,side),"portal":Vector2(0.,2.5*side),"center":Vector2(0,side*2.),"half":1.52,"mouth_width":1.5,
					"cap":cap,"handles":Vector2(.32,-.7),"softness":width,"style":Vector4(4,1.25,.7,.1),"tile_angle":0.,"tint":Color(.1,.5,.8)})
				if width==0.:
					b.seams.back().lip=-.022
					b.seams.back().wear=1.
			var uv:=b.coordinates.duplicate()
			var got:Dictionary=Backend.core.surface_channels(b.vertices,b.borders,uv,b.frame,{"top":b.top_vertex_count,"route":true,"seams":b.seams,"width":b.width})
			var ref:=b._reference_channels()
			for key in ref:
				var same:bool=got[key]==ref[key]
				if key=="colors" and not same and got[key].size()==ref[key].size():
					same=true
					for i in got[key].size():
						if absf(got[key][i]-ref[key][i])>.000002:same=false
				check(same,"cut: "+key)
			b.coordinates=uv
			if not cap and width==0.:
				check(got.colors[3*4+3]==0. and got.colors[213*4+3]==0.,"opposite arms stay concrete")

const Relief=preload("res://addons/ef_pcg/junction_relief.gd")
func test_relief() -> void:
	for lip in [.022,.036]:
		var g:={"outward":Vector2(0,1),"center":Vector2(3,8),"cut_normal":Vector2(.22,.96).normalized(),
			"handles":Vector2(-.21,.37),"half":1.51,"mouth_width":1.42,"wear":.92,"lip":lip,"asphalt":lip==.022,"portal":Vector2(3,8),"rect":Rect2(0,5,6,6),"distance":4.,"cap":true}
		var results:=[]
		for on in [false,true]:
			Backend.enabled=on
			var model:=Builder.new()
			model.frame=Transform3D(Basis(Vector3.UP,.24),Vector3(3.,2.,8.))
			model.inverse=model.frame.affine_inverse()
			for k in 17:
				for j in 17:
					var point:=Vector3((j-8)*.25,0.,(k-8)*.25)
					var i:=model._vertex(point,Vector2(point.x,point.z),-1.25)
					if k and j:
						model._triangle(i-18,i-17,i-1)
						model._triangle(i-1,i-17,i)
			var plan:=Relief.plan(model.vertices,model.indices,model.borders,model.frame,g)
			Relief.new().apply(model,g)
			results.append([plan,model])
			var area:=0.
			for i in range(0,model.indices.size(),3):
				var a:Vector3=model.vertices[model.indices[i]]
				var ab:Vector3=model.vertices[model.indices[i+1]]-a
				var ac:Vector3=model.vertices[model.indices[i+2]]-a
				area-=ab.cross(ac).y*.5
			check(absf(area-16.)<.00005 and model.vertices.size()>289,"no gaps or overlap in bevel")
		var ref:Dictionary=results[0][0]
		var native:Dictionary=results[1][0]
		check(native.faces==ref.faces and native.active==ref.active,"relief plan")
		var a:Builder=results[0][1]
		var b:Builder=results[1][1]
		check(a.indices==b.indices and a.top_vertex_count==b.top_vertex_count,"step topology")
		var same:=a.vertices.size()==b.vertices.size()
		for i in mini(a.vertices.size(),b.vertices.size()):
			if a.vertices[i].distance_to(b.vertices[i])>.00001 or a.coordinates[i].distance_to(b.coordinates[i])>.00001:
				same=false
		check(same,"step height and UV interpolation")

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
