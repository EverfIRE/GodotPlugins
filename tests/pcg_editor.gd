extends SceneTree
## Round-trip a real editable scene. No project assets, editor singleton or user files are required.
const Scene = preload("res://addons/ef_pcg/studio/scene.gd")
const Curves = preload("res://addons/ef_pcg/studio/curves.gd")
const Cuts = Curves.Cuts

var checks := 0
var failures := 0

func check(ok:bool,what:String):
	checks += 1
	if not ok:
		failures += 1
		push_error(what)

func _initialize():
	run.call_deferred()

func run():
	if not ClassDB.class_exists(&"EFPCGCore"):
		push_error("Missing EFPCGCore extension")
		quit(1)
		return
	var file := "user://ef_pcg_%d_%d.tscn"%[OS.get_process_id(),Time.get_ticks_usec()]
	var result := Scene.create_example(file)
	check(result==OK,"save new scene")
	if result==OK:
		check(Scene.create_example(file)==ERR_ALREADY_EXISTS,"protect existing file")
		await test_scene(file)
		await test_junction(file)
		DirAccess.remove_absolute(ProjectSettings.globalize_path(file))
	test_curves()
	test_closed_strip()
	check(Scene.Scatter.candidates(Rect2(0,0,350,350),.35)==1000000,"decimal step at limit")
	check(Scene.Scatter.candidates(Rect2(-350,-350,350,350),.35)==1000000,"negative grid at limit")
	check(Scene.Scatter.candidates(Rect2(0,0,350.01,350),.35)>1000000,"partial excess cell")
	print("PCG editor: %d checks, %d failures"%[checks,failures])
	quit(int(failures>0))

func test_closed_strip():
	var tool := SurfaceTool.new()
	tool.begin(Mesh.PRIMITIVE_TRIANGLES)
	for x in 2:
		for z in 3:
			tool.set_normal(Vector3.UP)
			tool.set_uv(Vector2(z,x))
			tool.set_uv2(Vector2(x,z))
			tool.add_vertex(Vector3(x,.125*x,z))
	for id in [0,3,4,0,4,1,1,4,5,1,5,2]:tool.add_index(id)
	preload("res://addons/ef_pcg/surface_builder.gd").close_strip(tool,3,Vector3.DOWN*.16)
	var arrays:=tool.commit_to_arrays()
	var vertices:PackedVector3Array=arrays[Mesh.ARRAY_VERTEX]
	check(vertices.size()==18 and arrays[Mesh.ARRAY_INDEX].size()==48,"strip sides include both ends")
	var loop:=[0,1,2,5,4,3]
	for j in loop.size():
		var start:=6+j*2
		check(vertices[start]==vertices[loop[j]] and vertices[start+1].is_equal_approx(vertices[start]+Vector3.DOWN*.16),"sloped side depth")

func load_scene(file:String) -> Node3D:
	var packed := ResourceLoader.load(file,"PackedScene",ResourceLoader.CACHE_MODE_IGNORE) as PackedScene
	var scene := packed.instantiate() as Node3D
	root.add_child(scene)
	await process_frame
	await process_frame
	return scene

func test_scene(file:String):
	var scene := await load_scene(file)
	var counts := PackedInt32Array()
	for node in scene.get_children():
		if node is Scene.Surface:
			check(node.draw.mesh!=null and node.draw.mesh.get_surface_count()>0,"build "+String(node.name))
			check(node.get_child_count()==0,"generated surface and body stay internal")
			if not node is Scene.Rail:check(node.footprint.size()>3,"usable footprint")
		if node is Scene.Scatter:
			counts.append(node.count())
			check(node.issue.is_empty() and node.count()>0,"spawn "+String(node.name))
			check(node.get_child_count()==0,"generated MultiMesh stays internal")
	check(counts.size()==4 and scene.get_node("相机").current,"playable demonstration")
	var road:Scene.Surface = scene.get_node("林间公路")
	var original := road.footprint.duplicate()
	road.width += .75
	await process_frame
	check(road.footprint!=original,"road width rebuilds footprint")
	var plot:Scene.Scatter = scene.get_node("松林")
	check(plot.exclusions().size()>=9,"road, plaza, rail and props participate")
	var before := plot.count()
	plot.density = 0.
	await process_frame
	check(plot.count()==0,"density change")
	plot.density = .92
	plot.seed_value = 824
	plot.prototype = BoxMesh.new()
	plot.extent = Vector2(14,14)
	await process_frame
	var after := plot.count()
	check(before>0 and after>0 and plot.draw.multimesh.mesh is BoxMesh,"custom mesh")
	var blocker := Scene.prop(plot.position)
	var obstacle := BoxMesh.new()
	obstacle.size = Vector3(20,3,20)
	blocker.mesh = obstacle
	scene.add_child(blocker,true)
	plot.rebuild()
	check(plot.count()==0,"prop blocks the complete area")
	blocker.free()
	plot.rebuild()
	check(plot.count()==after,"restoring the obstacles restores the scatter")
	var packet := PackedScene.new()
	check(packet.pack(scene)==OK and ResourceSaver.save(packet,file)==OK,"save edits")
	scene.free()
	scene = await load_scene(file)
	plot = scene.get_node("松林")
	check(plot.count()==after and plot.seed_value==824,"stable after reload")
	check(plot.prototype is BoxMesh and plot.extent==Vector2(14,14),"custom model and area saved")
	plot.extent = Vector2(10000,10000)
	await process_frame
	check(not plot.issue.is_empty() and plot.count()==0,"reject oversized job")
	scene.free()

func test_junction(file:String):
	var layer:=Scene.Layer.new()
	var main:=Scene.path(Scene.Kind.ROAD,PackedVector3Array([Vector3(-10,0,0),Vector3(10,0,0)])) as Scene.Surface
	var side:=Scene.path(Scene.Kind.ROAD,PackedVector3Array([Vector3(0,0,-10),Vector3(0,0,10)])) as Scene.Surface
	side.finish=0
	side.width=2.4
	Scene._add(layer,main,"Main")
	Scene._add(layer,side,"Arm")
	root.add_child(layer)
	for i in 3:await process_frame
	layer.resolve()
	check(layer.intersections.size()==1,"one intersection")
	if layer.intersections.size()!=1:
		layer.free()
		return
	var zone:Dictionary=layer.intersections[0]
	check(zone.owner==main and zone.get("mouths",[]).size()==2,"two opposing arms")
	if zone.get("mouths",[]).size()!=2:
		layer.free()
		return
	# The stepped profile has one continuous top with collision. Its concrete
	# side and the road beyond the run-out stay at their previous datum.
	var stepped:PackedVector3Array=main.draw.mesh.get_faces()
	var drive:PackedVector3Array=main._shape.shape.get_faces()
	var high:=-INF
	var low:=INF
	var valid:=true
	var upper:=false
	for v in drive:
		high=maxf(high,v.y)
		low=minf(low,v.y)
	for i in range(0,drive.size(),3):
		var ab:Vector3=drive[i+1]-drive[i]
		var ac:Vector3=drive[i+2]-drive[i]
		if ab.cross(ac).y>1.e-8:valid=false
	for v in drive:
		if absf(v.y-low)>.00001:
			if absf(v.z)>1.96 and absf(v.x)<1.14:valid=false
			if absf(v.z)<1.9:upper=true
	check(is_equal_approx(high-low,.022) and upper and valid,"22mm asphalt course, wound consistently")
	check(is_equal_approx(main.deck_lift()-side.deck_lift(),.022),"full lane asphalt height")
	var far_pt:=false
	for v in drive:
		if absf(v.x)>5.:
			far_pt=true
			if not is_equal_approx(v.y,high):far_pt=false;break
	check(far_pt,"asphalt extends to the end of the road")
	check(stepped.slice(0,drive.size())==drive,"render and collision share bevel triangles")
	main.junction_lip=.034
	side.junction_priority=1
	layer.resolve()
	high=-INF
	low=INF
	var right_side:=true
	for v in side._shape.shape.get_faces():
		high=maxf(high,v.y)
		low=minf(low,v.y)
	for v in side._shape.shape.get_faces():
		if v.y>low+.013 and absf(v.x)<1.18:right_side=false
	check(right_side and is_equal_approx(high-low,.034),"asphalt stays higher when concrete owns the crossing")
	side.junction_priority=0
	side.junction_lip=0.
	layer.resolve()
	check(main.draw.mesh.get_faces().size()<stepped.size(),"zero step removes local subdivisions")
	var original:PackedVector3Array=main.draw.mesh.get_faces()
	var collider:PackedVector3Array=main._shape.shape.get_faces()
	var original_channel=main.draw.mesh.surface_get_arrays(0)[Mesh.ARRAY_CUSTOM1]
	var params:={0:{"mode":1,"offset":.25,"angle":12.,"tangents":Vector2(.3,-.12)}}
	side.junction_ends=params
	await process_frame
	layer.resolve()
	var edited:Dictionary=layer.intersections[0]
	for item in edited.mouths:
		var g:Dictionary=item.cut
		if item.end==0:
			check(is_equal_approx(absf(g.center.y),main.width*.5+.25) and is_equal_approx(g.cut_normal.angle_to(g.outward),deg_to_rad(-12.)) and g.handles==params[0].tangents,"local cut in metres")
		else:
			check(g.softness==0 and g.handles==Vector2.ZERO and g.cut_normal.is_equal_approx(g.outward),"other end stays hard")
	check(main.draw.mesh.surface_get_arrays(0)[Mesh.ARRAY_CUSTOM1]!=original_channel,"material changed")
	check(main.draw.mesh.get_faces().size()==original.size() and main._shape.shape.get_faces().size()==collider.size(),"flush seam retains topology")
	check(main.draw.mesh.get_faces().slice(0,collider.size())==main._shape.shape.get_faces(),"adjusted step shares collision")
	var packet:=PackedScene.new()
	check(packet.pack(layer)==OK and ResourceSaver.save(packet,file)==OK,"save edited junction")
	layer.free()
	layer=await load_scene(file)
	layer.resolve()
	side=layer.get_node("Arm")
	check(side.junction_ends==params and layer.intersections[0].mouths.size()==2,"reopen junction")
	side.junction_mode=2
	side.junction_blend=.43
	layer.resolve()
	var feather:=0
	for item in layer.intersections[0].mouths:
		if is_equal_approx(item.cut.softness,.43):feather+=1
	check(feather==1,"feather only inherited end")
	side.junction_ends={}
	side.junction_mode=3
	layer.resolve()
	check(not layer.intersections[0].has("mouths"),"legacy blend")
	side.junction_mode=0
	side.junction_reach=2.
	side.junction_radius=.8
	side.junction_tension=.52
	layer.resolve()
	check(layer.intersections[0].rect.size.x>zone.rect.size.x,"larger fillet window")
	var top:PackedVector3Array=layer.get_node("Main").draw.mesh.get_faces()
	var hull:PackedVector3Array=layer.get_node("Main")._shape.shape.get_faces()
	check(top!=original and hull!=collider,"rounded corner and collision update together")
	layer.free()

func test_curves():
	var c := Curve3D.new()
	c.add_point(Vector3.ZERO,Vector3.ZERO,Vector3(2,0,3))
	c.add_point(Vector3(8,0,0),Vector3(-2,0,1))
	c.add_point(Vector3(15,0,-3))
	Cuts.save(c,{1:.3})
	Cuts.set_offset(c,2,.6)
	var a := Curves.insert(c,0)
	check(c.point_count==3 and a.point_count==4,"independent undo draft")
	check(Cuts.locks(a)=={2:.3} and Cuts.offsets(a)=={3:.6},"shift authored metadata")
	check(Cuts.locks(c)=={1:.3} and Cuts.offsets(c)=={2:.6},"preserve original metadata")
	check(a.get_point_position(1).is_equal_approx(c.sample(0,.5)),"Bézier midpoint")
	check(a.sample(0,.5).is_equal_approx(c.sample(0,.25)),"preserve incoming handle")
	check(a.sample(1,.5).is_equal_approx(c.sample(0,.75)),"preserve outgoing handle")
	var b := Curves.remove(a,1)
	check(Cuts.locks(b)==Cuts.locks(c) and Cuts.offsets(b)==Cuts.offsets(c),"remove reindexes")
	var d := Curves.moved(c,1,Vector3(8,4,0))
	check(Cuts.locks(d)==Cuts.locks(c) and d.get_point_position(1).y==4.,"drag preserves locks")
	var extended := Curves.insert(c,2)
	check(extended.point_count==4 and extended.get_point_position(3)!=c.get_point_position(2),"extend end")
	c.closed = true
	check(Curves.valid(c),"valid closed contour")
	check(Curves.remove(c,0)==null,"minimum closed contour")
	check(Curves.insert(c,2).closed,"split wrapping segment")
