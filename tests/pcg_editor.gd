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
		DirAccess.remove_absolute(ProjectSettings.globalize_path(file))
	test_curves()
	check(Scene.Scatter.candidates(Rect2(0,0,350,350),.35)==1000000,"decimal step at limit")
	check(Scene.Scatter.candidates(Rect2(-350,-350,350,350),.35)==1000000,"negative grid at limit")
	check(Scene.Scatter.candidates(Rect2(0,0,350.01,350),.35)>1000000,"partial excess cell")
	print("PCG editor: %d checks, %d failures"%[checks,failures])
	quit(int(failures>0))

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
