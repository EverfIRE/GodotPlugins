extends SceneTree
## Author a small settings panel, interact with it, export it and load it again.
const Studio:=preload("../editor/studio.gd")
const Motion:=preload("../runtime/motion.gd")
var checks:=0
var errors:=0
var editor:=Studio.new()
var path:="user://ef_workflow_%d_%d"%[OS.get_process_id(),Time.get_ticks_usec()]
var fired:=0
var change:=""

func _initialize():run.call_deferred()

func check(ok:bool,key:String):
	checks+=1
	if not ok:
		errors+=1
		push_error("WORKFLOW "+key)

func frames():
	for i in 3:await process_frame

func key(code:Key,ctrl:=false):
	for down in [true,false]:
		var event:=InputEventKey.new()
		event.pressed=down
		event.keycode=code
		event.ctrl_pressed=ctrl
		root.push_input(event,true)
	await process_frame

func shot(key:String):
	await frames()
	if DisplayServer.get_name()=="headless":return
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--shots="):
			await RenderingServer.frame_post_draw
			root.get_texture().get_image().save_png(arg.trim_prefix("--shots=").path_join("workflow_"+key+".png"))

func add(kind:String,props:Dictionary)->String:
	editor._add(kind)
	editor._property(props)
	return editor.doc.selected

func run():
	editor.commands.keymap.path=path+"_keys.json"
	editor.start_path=path+".json"
	root.add_child(editor)
	editor.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	await frames()
	var canvas:=editor.canvas
	var doc:=editor.doc
	check(editor.blank.visible,"empty canvas onboarding")
	editor._library()
	await shot("library")
	var requested:=[]
	for button in editor.ui.body.find_children("*","Button",true,false):
		if button.text=="插入":requested.append(button)
	check(requested.size()==3,"component gallery")
	requested.back().pressed.emit()
	await frames()
	check(doc.data.canvas.size()==6 and doc.entry.text=="音量设置","gallery inserts the chosen template")
	editor._file_chosen(path+"_part.json","fragment")
	editor._file_chosen(path+"_part.json","import")
	check(doc.data.canvas.size()==12 and doc.data.canvas.widget_12.link.target=="widget_11" and doc.data.canvas.widget_12.frame=="widget_7","fragment remaps internal IDs")
	editor.step(false)
	editor.step(false)
	check(doc.data.canvas.is_empty(),"undo template and import")
	DirAccess.remove_absolute(ProjectSettings.globalize_path(path+"_part.json"))
	editor._insert(Studio.Library.preset("choice"))
	editor._test_run()
	await frames()
	editor._tester.preview.widget("widget_6").pressed.emit()
	check(not editor._tester.preview.widget("widget_1").visible,"confirmation template works")
	editor._exit_test()
	editor.step(false)
	editor._insert(Studio.Library.preset("message"))
	check(canvas.preview.visuals.motions.has("widget_1"),"group animation")
	editor.step(false)
	check(doc.data.canvas.is_empty(),"reset after gallery")
	var panel:=add("panel",{"text":"设置底板","fill":"1d2b40","sx":2.25,"sy":4.3,"rounding":9,"line":1,"edge":"374d66","shadow":12})
	var title:=add("label",{"text":"环境音效","font_px":25,"ink":"edf5ff","y":-120,"alias":"音频标题"})
	var value:={"key":"volume","prop":"value"}
	var slider:=add("slider",{"text":"音量","binding":value,"y":-50,"sx":1.4})
	var bar:=add("progress",{"text":"音量指示","binding":value,"y":6,"sx":1.4})
	var btn:=add("button",{"text":"切换指示","action":"toggle","link":{"effect":"toggle","target":bar},"fill":"076962","y":102,"sx":1.4,"sy":1.25,"rounding":9,"shadow":7})
	var base:Rect2=canvas.regions[slider]
	var before:=doc.history.size()
	editor._box_select(PackedStringArray([slider,bar]),false)
	editor._group()
	var frame:=doc.selected
	check(doc.entry.kind=="frame" and doc.history.size()==before+1,"atomic group")
	check(canvas.regions[slider].get_center().distance_to(base.get_center())<1.1,"wrap preserves position")
	check(canvas.preview.widget(slider).get_parent()==canvas.preview.widget(frame),"real parent")
	editor._property({"flow":2,"gap":18,"padding":12,"columns":2,"alias":"音量组件"})
	check(absf(canvas.regions[bar].position.y-canvas.regions[slider].end.y-18.)<1.1,"column gap")
	editor._apply({"x":-30.})
	check(absf(canvas.regions[slider].get_center().x-base.get_center().x+30.)<1.1,"group follows parent")
	editor._apply({"x":0.})
	editor._toggle_lock()
	check(not canvas.engine.pick(canvas.regions[slider].get_center()) in [frame,slider],"inherit lock")
	editor._toggle_lock()
	editor._toggle_visible()
	check(not canvas.regions.has(slider),"inherit visibility")
	editor._toggle_visible()
	editor._duplicate()
	var copy:=doc.selected
	check(doc.data.canvas.size()==9 and doc.entry.kind=="frame","duplicate group")
	editor._remove()
	check(doc.data.canvas.size()==6 and not doc.data.canvas.has(copy),"delete group")
	editor._pick(frame,true)
	var placed:Rect2=canvas.regions[bar]
	editor._unwrap()
	check(not doc.data.canvas[bar].has("frame") and canvas.regions[bar].get_center().distance_to(placed.get_center())<1.5,"ungroup placement")
	editor.step(false)
	check(doc.data.canvas[bar].frame==frame,"undo ungroup")
	editor._pick(btn,true)
	editor.inspector.select_tab(2)
	var time=editor.inspector.track_ui
	time.apply("pop")
	time.seek(37.)
	time._insert(5,22.)
	check(doc.entry.motion["keys"].size()==4 and is_equal_approx(canvas.preview.widget(btn).rotation_degrees,22.),"scrub inserts rotation")
	await shot("motion")
	time._remove()
	check(doc.entry.motion["keys"].size()==3,"remove intermediate key")
	editor.step(false)
	check(doc.entry.motion["keys"].size()==4,"undo keyframe edit")
	time.curve.grab_focus()
	await key(KEY_DELETE)
	check(doc.selected==btn and doc.entry.get("motion",{}).get("keys",[]).size()==3,"Delete only selected keyframe")
	await key(KEY_Z,true)
	check(doc.selected==btn and doc.entry.motion["keys"].size()==4,"undo keyboard keyframe delete")
	await key(KEY_BRACKETLEFT)
	check(time._index==0,"jump to first keyframe")
	var count:=doc.history.size()
	await key(KEY_BACKSPACE)
	check(doc.selected==btn and doc.history.size()==count,"protect first keyframe")
	time.scrub.grab_focus()
	time.seek(100.)
	await key(KEY_DELETE)
	check(doc.selected==btn and doc.history.size()==count,"protect final keyframe")
	time.seek(51.)
	await key(KEY_DELETE)
	check(doc.selected==btn and doc.history.size()==count,"empty track position consumes delete")
	await key(KEY_INSERT)
	check(doc.selected==btn and doc.entry.motion["keys"].size()==5 and time._at==51.,"Insert adds a keyframe")
	await key(KEY_D,true)
	check(doc.entry.motion["keys"].size()==6 and time._at==52.,"duplicate key without duplicating owner")
	await key(KEY_BACKSPACE)
	check(doc.entry.motion["keys"].size()==5 and doc.selected==btn,"Backspace removes key only")
	await key(KEY_BRACKETLEFT)
	time.remove.grab_focus()
	await key(KEY_DELETE)
	check(time.curve.has_focus() and doc.entry.motion["keys"].size()==4,"disabled delete button hands focus back to track")
	await key(KEY_BRACKETRIGHT)
	check(time._at==68.,"jump to next keyframe")
	editor.inspector.select_tab(1)
	check(is_zero_approx(canvas.preview.widget(btn).rotation),"static pose restored")
	await shot("events")
	editor.inspector.select_tab(0)
	await shot("design")
	editor._test_run()
	await frames()
	var sample=editor._tester.preview
	editor._tester.input.text="80"
	editor._tester.send()
	check(sample.widget(slider).value==80 and sample.widget(bar).value==80,"preview data input")
	editor._tester.input.text="bad"
	editor._tester.send()
	check(sample.widget(slider).value==80,"reject non numeric value")
	sample.widget(slider).value=73
	check(sample.widget(bar).value==73 and canvas.preview.widget(bar).value==50,"sandbox data isolation")
	sample.widget(btn).pressed.emit()
	check(not sample.widget(bar).visible and canvas.preview.widget(bar).visible,"sandbox link isolation")
	editor._exit_test()
	await frames()
	editor.save()
	check(doc.read_error=="" and not doc.dirty and doc.schema.read(doc.path).data==doc.data,"save and reopen full layout")
	check(editor.export_scene(path+".tscn")==OK,"export workflow")
	var packed:PackedScene=load(path+".tscn")
	var view=packed.instantiate()
	root.add_child(view)
	await frames()
	view.action.connect(func(key):fired+=int(key=="toggle"))
	view.edited.connect(func(id,_value):change=id)
	view.set_data({"volume":78})
	check(view.widget(bar).value==78 and view.widget(slider).value==78 and change=="","event-driven binding without feedback")
	view.widget(slider).value=64.
	check(view.widget(bar).value==64. and change==slider,"two-way input")
	view.widget(btn).pressed.emit()
	check(fired==1 and not view.widget(bar).visible,"link plus host action exactly once")
	view.size=Vector2(900,560)
	check(not view.widget(bar).visible and view.widget(bar).value==64.,"resize preserves interaction")
	check(view.play(btn) and view.widget(btn).modulate.a==0.,"motion restarts")
	await create_timer(.52).timeout
	check(is_equal_approx(view.widget(btn).modulate.a,1.) and is_zero_approx(view.widget(btn).rotation),"motion completes")
	editor._pick(bar,true)
	editor._remove()
	check(not doc.data.canvas[btn].has("link"),"deleted target unlinked")
	editor.step(false)
	check(doc.data.canvas[btn].link.target==bar,"undo restores references")
	var broken:=doc.data.duplicate(true)
	broken.canvas[frame].frame=frame
	check(editor.schema.validate(broken)!="","reject cycles")
	broken=doc.data.duplicate(true)
	broken.canvas[btn].motion["keys"][0][0]=30.
	check(editor.schema.save(broken,path+".json")!="" and editor.schema.read(path+".json").error=="","reject invalid track without overwrite")
	check(doc.data.canvas.has_all([title,panel]),"unrelated layers survive")
	editor.queue_free()
	view.queue_free()
	await frames()
	for ext in [".json",".tscn"]:DirAccess.remove_absolute(ProjectSettings.globalize_path(path+ext))
	print("EF_UI WORKFLOW checks=",checks," failures=",errors)
	quit(int(errors>0))
