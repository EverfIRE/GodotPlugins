extends SceneTree
## Standalone trigger, binding and editor regression checks. No project writes.
const View:=preload("../runtime/view.gd")
const Rules:=preload("../runtime/reactions.gd")
const Studio:=preload("../editor/studio.gd")
const Motion:=preload("../runtime/motion.gd")
var checks:=0
var failures:=0
var calls:=[]
var path:="user://ef_reaction_%d_%d"%[OS.get_process_id(),Time.get_ticks_usec()]

func _initialize()->void:run.call_deferred()

func check(ok:bool,detail:String)->void:
	checks+=1
	if not ok:
		failures+=1
		push_error("REACTION "+detail)

func item(kind:String,events:Array=[])->Dictionary:
	return {"kind":kind,"x":0.,"y":0.,"scale":1.,"text":kind,"reactions":events}

func _runtime()->void:
	var trigger:=item("button",[
		{"on":"hover","effect":"show","target":"widget_2"},
		{"on":"hover","effect":"emit","action":"entered"},
		{"on":"leave","effect":"hide","target":"widget_2"},
		{"on":"click","effect":"emit","action":"first"},
		{"on":"click","effect":"show","target":"widget_2"},
		{"on":"click","effect":"play","target":"widget_2"},
		{"on":"click","effect":"emit","action":"second"}])
	trigger.action="original"
	trigger.link={"target":"widget_3","effect":"disable"}
	var page:={
		"widget_1":trigger,
		"widget_2":item("label"),
		"widget_3":item("button"),
		"widget_4":item("check",[
			{"on":"checked","effect":"enable","target":"widget_3"},
			{"on":"unchecked","effect":"disable","target":"widget_3"}]),
		"widget_5":item("slider",[
			{"on":"change","when":"gte","arg":60.,"effect":"show","target":"widget_2"},
			{"on":"change","when":"lt","arg":60.,"effect":"hide","target":"widget_2"},
			{"on":"change","when":"eq","arg":60.,"effect":"emit","action":"threshold"}]),
		"widget_6":item("input",[
			{"on":"change","when":"filled","effect":"emit","action":"typing"},
			{"on":"change","when":"empty","effect":"emit","action":"empty"},
			{"on":"submit","when":"text","arg":"yes","effect":"emit","action":"confirm"}])
	}
	page.widget_2.motion=Motion.preset("rise")
	page.widget_2.motion.trigger="manual"
	page.widget_4.binding={"key":"accepted","prop":"checked"}
	page.widget_5.binding={"key":"volume","prop":"value"}
	page.widget_6.binding={"key":"note","prop":"text"}
	check(Rules.valid(page,"widget_1",true),"valid standalone")
	check(not Rules.valid(page,"widget_1",false),"host rejects standalone responses")
	check(View.Design.validate({"canvas":page})=="","valid reactions in schema")
	var bad:=page.duplicate(true)
	for rule in [
		{"on":"click","effect":"enable","target":"widget_2"},
		{"on":"click","effect":"toggle","target":"missing"},
		{"on":"submit","effect":"emit","action":"bad source"},
		{"on":"click","effect":"emit","action":" "},
		{"on":"click","effect":"emit","action":"duplicate","target":"widget_1"},
		{"on":"click","effect":"call","action":"not a host action"},
		{"on":"click","effect":"hide","target":"widget_2","when":"unknown"},
		{"on":"click","effect":"hide","target":"widget_2","when":"gte","arg":0.},
		null]:
		bad.widget_1.reactions=[rule]
		check(View.Design.validate({"canvas":bad})!="","reject malformed response")
	bad.widget_1.reactions=trigger.reactions.duplicate(true)
	bad.widget_5.reactions[0].arg=INF
	check(View.Design.validate({"canvas":bad})!="","nonfinite threshold")
	var view:=View.new()
	view.layout={"canvas":page}
	view.size=Vector2(1000,600)
	root.add_child(view)
	var button:=view.widget("widget_1") as Button
	var label:=view.widget("widget_2") as Label
	var receiver:=view.widget("widget_3") as Button
	var check_box:=view.widget("widget_4") as CheckBox
	var slider:=view.widget("widget_5") as HSlider
	var entry:=view.widget("widget_6") as LineEdit
	view.action.connect(func(key):
		calls.append(key)
		if key=="first":button.mouse_entered.emit())
	button.mouse_exited.emit()
	check(not label.visible,"leave hides")
	button.mouse_entered.emit()
	check(label.visible and calls==["entered"],"hover shows")
	calls.clear()
	for i in 4:view.size+=Vector2(1,1)
	check(button.mouse_entered.get_connections().size()==1,"resize does not double connect")
	check_box.button_pressed=true
	button.pressed.emit()
	check(receiver.disabled,"existing link still applied")
	check(label.modulate.a==0.,"play target animation")
	check(calls==["first","second","original"],"action order, nested dispatch guard and original request")
	calls.clear()
	check_box.button_pressed=false
	check_box.button_pressed=true
	check(not receiver.disabled,"checked")
	check_box.button_pressed=false
	check(receiver.disabled,"unchecked")
	view.set_data({"accepted":true,"volume":60.,"note":"yes"})
	check(calls.is_empty() and receiver.disabled,"silent programmatic updates")
	slider.value=50
	check(not label.visible,"below threshold")
	slider.value=60
	check(label.visible and calls==["threshold"],"boundary threshold")
	calls.clear()
	entry.text="abc"
	entry.text_changed.emit(entry.text)
	entry.text_submitted.emit(entry.text)
	entry.text=""
	entry.text_changed.emit(entry.text)
	entry.text="yes"
	entry.text_submitted.emit(entry.text)
	check(calls==["typing","empty","confirm"],"text conditions and submit")
	calls.clear()
	var changed:=page.duplicate(true)
	changed.widget_1.reactions=[{"on":"hover","effect":"emit","action":"new"}]
	view.present("canvas",{"canvas":changed})
	button.mouse_entered.emit()
	check(calls==["new"] and button.mouse_exited.get_connections().is_empty(),"replace hover handler")
	changed.widget_1.erase("reactions")
	changed.widget_6.erase("reactions")
	view.present("canvas",{"canvas":changed})
	button.mouse_entered.emit()
	entry.text_submitted.emit(entry.text)
	check(calls==["new"] and not button.has_meta(Rules.META) and not entry.has_meta(Rules.META),"reload removes stale hooks")
	view.queue_free()
	await process_frame

func _key(code:Key,ctrl:=false)->void:
	for down in [true,false]:
		var e:=InputEventKey.new()
		e.keycode=code
		e.physical_keycode=code
		e.ctrl_pressed=ctrl
		e.pressed=down
		Input.parse_input_event(e)
		Input.flush_buffered_events()
		await process_frame

func _shot(name:String)->void:
	if DisplayServer.get_name()=="headless":return
	for arg in OS.get_cmdline_user_args():
		if not arg.begins_with("--shots="):continue
		for i in 3:await process_frame
		await RenderingServer.frame_post_draw
		root.get_texture().get_image().save_png(arg.trim_prefix("--shots=").path_join("reactions_"+name+".png"))

func _references(data:Dictionary)->void:
	var copy:=preload("../editor/document.gd").new()
	copy.data=data.duplicate(true)
	copy.select("canvas","widget_2")
	var pair:={"widget_1":true,"widget_2":true}
	check(copy.fragment({"widget_2":true}).is_empty() and copy.fragment(pair).size()==2,"fragment requires references")
	var mapped:=copy.duplicate_set(pair)
	var fresh:Dictionary=copy.data.canvas[mapped.widget_2]
	check(fresh.reactions[1].target==mapped.widget_1,"duplicate remaps target")
	check(copy.remove({mapped.widget_1:true}) and fresh.reactions.size()==1 and fresh.reactions.front().action=="open","delete removes only affected response")
	copy.step(false)
	check(copy.data.canvas[mapped.widget_2].reactions.size()==2,"undo restores references")

func _editor()->void:
	var editor:=Studio.new()
	editor.commands.keymap.path=path+"_keys.json"
	editor.start_path=path+".json"
	editor.size=Vector2(1320,820)
	root.add_child(editor)
	editor.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	await process_frame
	editor._add("label")
	editor._add("button")
	editor.inspector.select_tab(1)
	var panel=editor.inspector.reactions
	check(panel.panel.visible and panel.items.get_child_count()==1,"onboarding")
	panel.add.pressed.emit()
	panel._action.text="open"
	panel._apply()
	check(editor.doc.entry.reactions[0].action=="open","insert action")
	panel.edit(-1)
	panel._select_event("hover")
	panel._select_effect("show")
	editor.ui._choose("widget_1")
	panel._apply()
	check(editor.doc.entry.reactions.size()==2 and editor.doc.entry.reactions[1].target=="widget_1","target picker")
	await _shot("list")
	panel._duplicate(1)
	panel._move(2,-1)
	panel._move(1,-1)
	check(editor.doc.entry.reactions.size()==3 and editor.doc.entry.reactions.front().on=="hover","duplicate and sort")
	panel._remove(0)
	check(editor.doc.entry.reactions[0].action=="open","remove")
	editor.step(false)
	check(editor.doc.entry.reactions.size()==3,"undo remove")
	editor.step(true)
	_references(editor.doc.data)
	panel._rows[1].grab_focus()
	await _key(KEY_D,true)
	check(editor.doc.selected=="widget_2" and editor.doc.entry.reactions.size()==3 and panel._rows[2].has_focus(),"duplicate one response and keep focus")
	await _key(KEY_BRACKETLEFT)
	await _key(KEY_BRACKETLEFT)
	check(editor.doc.entry.reactions[0].on=="hover" and panel._rows[0].has_focus(),"move response earlier")
	await _key(KEY_BRACKETRIGHT)
	check(editor.doc.entry.reactions[0].on=="click" and panel._rows[1].has_focus(),"move response later")
	await _key(KEY_DELETE)
	check(editor.doc.selected=="widget_2" and editor.doc.entry.reactions.size()==2 and panel._rows[1].has_focus(),"Delete affects focused response only")
	await _key(KEY_Z,true)
	check(editor.doc.entry.reactions.size()==3 and panel._rows[1].has_focus(),"undo response deletion")
	await _key(KEY_Y,true)
	check(editor.doc.entry.reactions.size()==2,"redo response deletion")
	await _key(KEY_BACKSPACE)
	await _key(KEY_DELETE)
	await _key(KEY_DELETE)
	check(editor.doc.selected=="widget_2" and not editor.doc.entry.has("reactions") and panel.add.has_focus(),"empty list cannot fall through to component deletion")
	await _key(KEY_Z,true)
	await _key(KEY_Z,true)
	check(editor.doc.entry.reactions.size()==2,"undo last responses")
	await _key(KEY_INSERT)
	check(editor.modal.visible and panel._index==-1,"Insert opens new response")
	await _key(KEY_ESCAPE)
	panel.edit(0)
	panel._action.text="cancelled"
	panel._action.grab_focus()
	await _key(KEY_ESCAPE)
	check(not editor.modal.visible and editor.doc.entry.reactions.front().action=="open","Escape cancels without changes")
	editor._add("slider")
	panel.edit(-1)
	panel._select_condition("gte")
	panel._arg.text="200"
	panel._action.text="high"
	panel._apply()
	check(editor.modal.visible and editor.ui.error.visible and not editor.doc.entry.has("reactions"),"invalid condition stays in dialog")
	panel._arg.text="70"
	panel._arg.text_changed.emit("70")
	panel._arg.grab_focus()
	check(not editor.ui.error.visible,"editing clears stale validation error")
	await _shot("threshold")
	await _key(KEY_ENTER)
	check(editor.doc.entry.reactions[0].arg==70.,"condition accepted")
	editor.save()
	check(not editor.doc.dirty and View.Design.read(path+".json").data==editor.doc.data,"save and reload")
	check(editor.export_scene(path+".tscn")==OK,"export scene")
	var packed:PackedScene=load(path+".tscn")
	var view=packed.instantiate()
	root.add_child(view)
	calls.clear()
	view.action.connect(func(key):calls.append(key))
	view.widget("widget_3").value=90.
	check(calls==["high"],"exported interaction")
	view.queue_free()
	editor.queue_free()
	await process_frame
	for ext in [".json",".tscn"]:DirAccess.remove_absolute(ProjectSettings.globalize_path(path+ext))

func run()->void:
	await _runtime()
	await _editor()
	print("EF_UI REACTIONS checks=",checks," failures=",failures)
	quit(int(failures>0))
