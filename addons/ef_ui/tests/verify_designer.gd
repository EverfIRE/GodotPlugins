extends SceneTree
## Runs in a headless, isolated project as well as in a host game.
const Studio:=preload("../editor/studio.gd")
const Geometry:=preload("../runtime/geometry.gd")
var checks:=0
var failures:=0
var called:=""
var path:="user://ef_ui_%d_%d"%[OS.get_process_id(),Time.get_ticks_usec()]

func check(condition:bool,detail:String)->void:
	checks+=1
	if not condition:
		failures+=1
		push_error(detail)

func _initialize()->void:
	run.call_deferred()

func _check_ranks(native,script,page:Dictionary,expected:Array,label:String)->void:
	var ranks:={}
	for i in expected.size():ranks[expected[i]]=i+1
	var a:Dictionary=native.priorities(page)
	var b:Dictionary=script.priorities(page)
	check(a==b,label+" native and script priorities")
	check(ranks.size()==page.size() and b==ranks,label+" exact contiguous hierarchy")
	check(Geometry.priorities(page)==ranks,label+" public priorities")

func _priority_parity(native,script)->void:
	check(native.has_method("priorities"),"native priorities method available")
	if not native.has_method("priorities"):return
	_check_ranks(native,script,{},[],"empty page")
	# Low-level callers may supply an explicit root instead of omitting frame.
	_check_ranks(native,script,{"a.b":{"frame":""},"a":{}},["a.b","a"],"explicit root overrides dotted ID")
	var ties:={"z.b":{"order":9},"z.a":{"order":9},"z":{},"a":{"order":0},
		"z.other":{"frame":"a","order":-100},"orphan.child":{}}
	_check_ranks(native,script,ties,["z","z.b","z.a","a","z.other","orphan.child"],"stable ties and explicit parent")
	# A later sibling covers the earlier branch, regardless of its children's local order.
	for backend in [native,script]:
		var ranks:Dictionary=backend.priorities(ties)
		var areas:={"a":Rect2(0,0,50,50),"z.a":Rect2(0,0,5,5),"z.b":Rect2(0,0,5,5)}
		backend.prepare(areas,{},ranks)
		check(backend.pick(Vector2.ONE)=="a","pick respects parent layer")
		backend.prepare(areas,{"a":true},ranks)
		check(backend.pick(Vector2.ONE)=="z.a","equal-order pick follows insertion order")
	# Stress the iterative ranker independently of the document's depth limit.
	var deep:={}
	var chain:=[]
	for i in range(1023,-1,-1):
		deep[str(i)]={"frame":str(i-1),"order":100} if i>0 else {"order":-1}
		chain.append(str(i))
	chain.reverse()
	deep["cover"]={}
	chain.append("cover")
	_check_ranks(native,script,deep,chain,"deep reverse insertion")
	# 64 branches of 16 cards with explicit frames and implicit dotted children.
	var mixed:={}
	var expected:=[]
	for i in 64:
		var group:="group_%d"%i
		for j in 16:
			var card:="card_%d_%d"%[i,j]
			mixed[card+".end"]={"order":100}
			mixed[card+".start"]={"order":-100}
			mixed[card]={"frame":group,"order":j%4}
		mixed[group]={"order":-i}
	for i in range(63,-1,-1):
		expected.append("group_%d"%i)
		for band in 4:
			for j in range(band,16,4):
				var card:="card_%d_%d"%[i,j]
				expected.append_array([card,card+".start",card+".end"])
	_check_ranks(native,script,mixed,expected,"3136 mixed layers")

func parity()->void:
	var native=Geometry.backend()
	var script=Geometry.backend(false)
	if OS.get_name() in ["Windows","Android"]:check(native.get_class()=="EFUILayout","native extension required for this test build")
	_priority_parity(native,script)
	var rng:=RandomNumberGenerator.new()
	rng.seed=6725
	var regions:={}
	var orders:={}
	var locks:={}
	for i in 512:
		var id:=str(i)
		var dim:=Vector2(rng.randf_range(12,200),rng.randf_range(10,80))
		var rect:=Rect2(Vector2(rng.randi_range(0,1200),rng.randi_range(0,680)),dim)
		var offset:=Vector2(rng.randf_range(-100,100),rng.randf_range(-200,200))
		var stretch:=Vector2(rng.randf_range(.1,4.),rng.randf_range(.2,3.))
		var scale:=rng.randf_range(.2,2.5)
		var a:Rect2=native.solve(rect,dim,Geometry.SIZE,offset,stretch,scale,i%10-1,i%2==0)
		var b:Rect2=script.solve(rect,dim,Geometry.SIZE,offset,stretch,scale,i%10-1,i%2==0)
		check(a.position.distance_to(b.position)<.001 and a.size.distance_to(b.size)<.001,"solve %d"%i)
		regions[id]=rect
		orders[id]=i%4
		if i%7==0:locks[id]=true
	var group:={"1":true,"2":true,"3":true,"4":true}
	for backend in [native,script]:
		backend.prepare(regions,locks,orders)
		backend.begin_drag(group,Rect2(10,10,1260,700))
	for i in 300:
		var point:=Vector2(rng.randf_range(0,1280),rng.randf_range(0,720))
		check(native.pick(point)==script.pick(point),"hit parity")
		var a:Vector4=native.snap(regions["1"],point,7.)
		var b:Vector4=script.snap(regions["1"],point,7.)
		for axis in 4:check(a[axis]==b[axis] or absf(a[axis]-b[axis])<.001,"snap parity")
	for axis in 2:
		for mode in 4:
			var a:Dictionary=native.arrange(group,axis,mode)
			var b:Dictionary=script.arrange(group,axis,mode)
			for id in group:check(absf(a[id]-b[id])<.001,"align and distribute parity")
	check(native.enclosed(Rect2(12,25,820,450))==script.enclosed(Rect2(12,25,820,450)),"marquee parity")
	for n in 32:
		var sizes:=PackedVector2Array()
		for i in n:sizes.append(Vector2(10+i*3,50+i%4))
		for mode in [1,2,3]:
			for alignment in 3:
				var a:PackedVector2Array=native.flow(sizes,Geometry.SIZE,mode,7.,9.,4,alignment)
				var b:PackedVector2Array=script.flow(sizes,Geometry.SIZE,mode,7.,9.,4,alignment)
				check(a==b and a.size()==n,"flow parity")
	var start:=Time.get_ticks_usec()
	for i in 10000:
		native.pick(Vector2(i%1280,i*3%720))
		native.snap(regions["1"],Vector2(i%960,i%640),7.)
	print("EF_UI geometry backend=",native.get_class()," 512 layers, 10000 pick+snap pairs usec=",Time.get_ticks_usec()-start)

func run()->void:
	parity()
	for version in [1,2]:
		var legacy:=path+"_v%d.json"%version
		var content:={"canvas":{"widget_2":{"kind":"button","text":"Accept","action":"confirm","x":23.,"y":-75.,"scale":1.}}}
		var output:=FileAccess.open(legacy,FileAccess.WRITE)
		output.store_string(JSON.stringify({"version":version,"pages":content}))
		output.close()
		var fingerprint:=FileAccess.get_sha256(legacy)
		var file:=Studio.BaseDoc.new()
		check(file.open(legacy) and file.data==content and not file.dirty and file.fingerprint()==fingerprint,"legacy read-only layout v%d"%version)
		check(file.save()=="" and JSON.parse_string(FileAccess.get_file_as_string(legacy)).version==file.schema.VERSION,"upgrade on save v%d"%version)
		file.dispose()
		DirAccess.remove_absolute(ProjectSettings.globalize_path(legacy))
	var editor:=Studio.new()
	editor.start_path=path+".json"
	root.add_child(editor)
	editor.size=Vector2(1440,850)
	await process_frame
	await process_frame
	check(editor.doc.selected=="" and not editor.doc.dirty,"empty canvas")
	for kind in ["panel","button","label","slider","progress","check","input"]:
		editor._add(kind)
		check(editor.doc.entry.kind==kind and editor.canvas.regions.has(editor.doc.selected),"add "+kind)
		editor._apply({"x":(editor.doc.data.canvas.size()%4)*210.-420.,"y":floorf(editor.doc.data.canvas.size()/4.)*110.})
	editor._pick("widget_2",true)
	editor._property({"text":"Accept","action":"confirm","opacity":.75,"tint":"e6aa77"})
	editor._property({"justify":0,"font_px":22,"ink":"ffffff","fill":"304680","hover_fill":"4b649e","down_fill":"253258","rounding":14})
	var preview:Button=editor.canvas.preview.widget("widget_2")
	check(preview.alignment==HORIZONTAL_ALIGNMENT_LEFT and preview.get_theme_font_size("font_size")==22,"typography")
	check(preview.get_theme_stylebox("hover").bg_color==Color("4b649e") and preview.get_theme_stylebox("pressed").corner_radius_top_left==14,"button states")
	editor.step(false)
	check(preview.alignment==HORIZONTAL_ALIGNMENT_CENTER and preview.get_theme_stylebox("pressed").bg_color==Color("1b4048"),"undo restores style")
	editor.step(true)
	var rect:Rect2=editor.canvas.regions.widget_2
	editor._pin("0")
	check(editor.canvas.regions.widget_2.get_center().distance_to(rect.get_center())<1.,"keep position on reanchor")
	editor._set_extent(0,167.)
	editor._set_extent(1,59.)
	check(editor.canvas.regions.widget_2.size.distance_to(Vector2(167,59))<.1,"independent axes")
	editor._toggle_lock()
	editor._apply({"x":0})
	check(editor.doc.entry.x!=0 and editor.canvas.engine.pick(editor.canvas.regions.widget_2.get_center())!="widget_2","locked")
	editor._toggle_lock()
	editor._toggle_visible()
	check(not editor.canvas.regions.has("widget_2"),"no hidden hit")
	editor.step(false)
	check(editor.canvas.regions.has("widget_2"),"undo visible")
	editor._duplicate()
	check(editor.doc.data.canvas.size()==8,"duplicate")
	editor._remove()
	editor.step(false)
	check(editor.doc.selected=="widget_8" and editor.doc.entry.action=="confirm","restore deleted action")
	editor.step(true)
	check(editor.doc.data.canvas.size()==7,"redo")
	editor._pick("widget_2",true)
	editor._extend("widget_3")
	editor._extend("widget_4")
	editor._group_align(1,1)
	check(absf(editor.canvas.regions.widget_2.get_center().y-editor.canvas.regions.widget_4.get_center().y)<1.,"group align")
	editor._group_align(0,3)
	var test_icon:="--probe-icon" in OS.get_cmdline_user_args()
	if test_icon:
		var canvas=editor.canvas
		var icon:={"type":"files","files":PackedStringArray(["res://probe_icon.svg"])}
		var point:Vector2=canvas._frame.position+Vector2(220,160)*canvas.factor
		check(canvas._can_drop_data(point,icon),"project image import")
		canvas._drop_data(point,icon)
		check(canvas.regions.has("widget_8") and canvas.regions.widget_8.get_center().distance_to(Vector2(220,160))<1.5,"drop at cursor")
		canvas._drop_data(canvas._project(canvas.regions.widget_2).get_center(),icon)
		check(preview.icon!=null and editor.doc.data.canvas.size()==8,"drop icon on existing button")
	editor.save()
	check(not editor.doc.dirty and editor.schema.read(editor.start_path).data==editor.doc.data,"save and reopen")
	check(editor.export_scene(path+".tscn")==OK,"pack scene")
	var deps:=str(ResourceLoader.get_dependencies(path+".tscn"))
	for script in ["view","geometry","composition","widgets","design","motion","reactions"]:
		check(deps.contains("runtime/"+script+".gd"),"selected-scene export includes "+script)
	var scene:PackedScene=load(path+".tscn")
	if scene:
		var ui=scene.instantiate()
		root.add_child(ui)
		await process_frame
		check(ui.widget("widget_2") is Button and ui.widget("widget_2").text=="Accept","scene button")
		check(ui.widget("widget_2").get_theme_stylebox("hover").bg_color==Color("4b649e"),"scene preserves button style")
		if test_icon:
			check(ui.image_dependencies.size()==1 and ui.widget("widget_2").icon==ui.widget("widget_8").texture,"deduplicated texture")
			check(str(ResourceLoader.get_dependencies(path+".tscn")).contains("probe_icon.svg"),"exported texture dependency")
		ui.action.connect(func(id):called=id)
		ui.widget("widget_2").pressed.emit()
		check(called=="confirm","host action")
		check(ui.load_design(editor.start_path)=="" and ui.widget("widget_5") is ProgressBar,"runtime JSON")
		ui.queue_free()
	editor.queue_free()
	await process_frame
	for ext in [".json",".tscn"]:
		DirAccess.remove_absolute(ProjectSettings.globalize_path(path+ext))
	print("EF_UI checks=",checks," failures=",failures)
	quit(int(failures>0))
