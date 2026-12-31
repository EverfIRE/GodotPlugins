extends SceneTree
## Named tracks coexist with legacy motions. Exercise runtime and authoring APIs.
const Motion:=preload("../runtime/motion.gd")
const Effects:=preload("../runtime/effects.gd")
const Studio:=preload("../editor/studio.gd")
const View:=preload("../runtime/view.gd")
var checks:=0
var failures:=0
var path:="user://ef_effects_%d_%d"%[OS.get_process_id(),Time.get_ticks_usec()]

func _initialize():run.call_deferred()

func check(ok:bool,caption:String)->void:
	checks+=1
	if not ok:
		failures+=1
		push_error("EFFECTS "+caption)

func frames()->void:
	for i in 3:await process_frame

func key(code:Key,ctrl:=false)->void:
	for down in [true,false]:
		var event:=InputEventKey.new()
		event.pressed=down
		event.keycode=code
		event.ctrl_pressed=ctrl
		root.push_input(event,true)
	await process_frame

func shot(tag:String)->void:
	if DisplayServer.get_name()=="headless":return
	for arg in OS.get_cmdline_user_args():
		if not arg.begins_with("--shots="):continue
		await frames()
		await RenderingServer.frame_post_draw
		root.get_texture().get_image().save_png(arg.trim_prefix("--shots=").path_join("effects_"+tag+".png"))

func _runtime()->void:
	var first:=Motion.preset("turn")
	var second:=Motion.preset("pop")
	first.trigger="manual"
	second.trigger="manual"
	second.ms=40.
	second["keys"].back()[1]=42.
	var row:={"effects":{"hit":{"name":"受击","motion":first},"alert":{"name":"警示","motion":second}}}
	check(Effects.valid(row.effects) and Effects.valid({}),"valid named tracks")
	var bank:={}
	var id:=Effects.create(bank,"测试",first)
	var other:=Effects.create(bank,"测试",first)
	check(id!="" and other!="" and id!=other and bank[id].name!=bank[other].name,"new IDs and names are distinct")
	check(Effects.create(bank,"  ",first)=="" and Effects.create(bank,"空",{})=="" and bank.size()==2,"reject invalid creation without mutation")
	for bad in [null,4,[],{"":row.effects.hit},{"fx":null},{"fx":{"name":"空","motion":{}}},{"fx":{"name":" ","motion":first}},{"fx":{"name":"A","motion":4}}]:
		check(not Effects.valid(bad),"reject bad entry")
	var oversized:={}
	for i in Effects.LIMIT+1:oversized[str(i)]=row.effects.hit
	check(not Effects.valid(oversized),"limit checked")
	var node:=Button.new()
	node.position=Vector2(110.,98.)
	node.size=Vector2(153.,45.)
	node.pivot_offset=Vector2(22.,23.)
	node.rotation=.15
	node.modulate.a=.7
	node.scale=Vector2(1.3,.92)
	root.add_child(node)
	var original:=node.get_transform()
	var signals:=node.visibility_changed.get_connections().size()
	check(not Effects.play(node,row,"invalid") and not node.has_meta(Effects.ACTIVE),"missing id")
	check(Effects.play(node,row,"hit") and node.has_meta(Effects.ACTIVE) and node.modulate.a==0.,"named-only effect starts immediately")
	var player:Motion=node.get_meta(Effects.ACTIVE)
	var prior:=player.tween
	check(Effects.play(node,row,"alert") and not prior.is_valid() and player==node.get_meta(Effects.ACTIVE),"interrupt and reuse active player")
	await create_timer(.14).timeout
	await frames()
	check(not node.has_meta(Effects.ACTIVE) and original.is_equal_approx(node.get_transform()) and is_equal_approx(node.modulate.a,.7),"completion restores pose even with nonneutral final frame")
	check(node.visibility_changed.get_connections().size()==signals,"named-only signal detached")
	Effects.play(node,row,"hit")
	player=node.get_meta(Effects.ACTIVE)
	player.seek(50.)
	Effects.prepare(node,row)
	node.position+=Vector2(15.,34.)
	var moved:=node.position
	Effects.resume(node)
	check(node.position!=moved and player.progress==50.,"resume named-only effect after layout")
	node.hide()
	check(not node.has_meta(Effects.ACTIVE) and moved.is_equal_approx(node.position),"hidden restores rebased pose")
	check(not Effects.play(node,row,"hit"),"hidden control has no tween")
	node.show()
	Effects.play(node,row,"hit")
	Effects.prepare(node,{})
	check(not node.has_meta(Effects.ACTIVE),"reloaded track was removed")
	row.motion=Motion.preset("tap")
	var legacy:=Motion.new(node,false)
	legacy.bind(row.motion)
	node.button_down.emit()
	check(legacy.tween and legacy.tween.is_valid(),"legacy trigger")
	prior=legacy.tween
	Effects.play(node,row,"hit")
	check(not prior.is_valid() and legacy==node.get_meta(Effects.ACTIVE),"one writer when replacing default")
	legacy.seek(42.)
	node.button_down.emit()
	check(legacy.effect_id=="hit" and legacy.progress==42.,"explicit effect takes priority")
	Effects.stop(node)
	check(legacy.effect_id=="" and not node.has_meta(Effects.ACTIVE) and node.position.is_equal_approx(moved),"manual stop")
	node.button_down.emit()
	check(legacy.tween and legacy.tween.is_valid() and legacy.config==row.motion,"legacy reusable")
	legacy.detach()
	check(not node.has_meta(Motion.OWNER),"detached cleanly")
	node.queue_free()
	await process_frame

func _builtin()->void:
	var node:=Button.new()
	root.add_child(node)
	var layout:=View.Design
	var row:=View.Design.BASE.duplicate()
	row.effects={"alert":{"name":"警示","motion":Motion.preset("shake")}}
	var data:={"canvas":{"badge":row}}
	var box:=Rect2(13,26,95,24)
	layout.place(node,box,data,"canvas","badge",layout.SIZE)
	check(Effects.play(node,row,"alert"),"built-in start")
	var player:Motion=node.get_meta(Effects.ACTIVE)
	player.seek(20.)
	for i in 30:
		box.position.x+=1.
		layout.place(node,box,data,"canvas","badge",layout.SIZE)
	check(is_equal_approx(node.position.x,box.position.x+10.),"no motion drift on repeated host layout")
	Effects.stop(node)
	check(node.position.is_equal_approx(box.position),"built-in stop restores latest base")
	row.motion=Motion.preset("tap")
	layout.place(node,box,data,"canvas","badge",layout.SIZE)
	check(Effects.play(node,row,"alert") and node.get_meta(Motion.OWNER)==node.get_meta(Effects.ACTIVE),"built-in reuses default player")
	player=node.get_meta(Effects.ACTIVE)
	player.seek(20.)
	box.position.y+=4.
	layout.place(node,box,data,"canvas","badge",layout.SIZE)
	check(node.position.is_equal_approx(box.position+Vector2(10.,0.)),"built-in explicit track survives reflow")
	row.erase("motion")
	layout.place(node,box,data,"canvas","badge",layout.SIZE)
	check(not node.has_meta(Effects.ACTIVE) and not node.has_meta(Motion.OWNER) and node.position.is_equal_approx(box.position),"remove default while active")
	node.queue_free()
	await process_frame

func _editor()->void:
	var editor:=Studio.new()
	editor.start_path=path+".json"
	editor.commands.keymap.path=path+"_keys.json"
	root.add_child(editor)
	editor.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	await frames()
	editor._add("button")
	var button:=editor.doc.selected
	var node:Control=editor.canvas.preview.widget(button)
	var origin:=node.position
	editor.inspector.select_tab(2)
	var ui=editor.inspector.track_ui
	ui._new_menu()
	editor.ui._choose("shake")
	await frames()
	check(editor.modal.visible and ui.name_input.has_focus(),"new effect dialog")
	ui.name_input.text="   "
	editor.ui.primary.pressed.emit()
	check(editor.modal.visible and not editor.doc.entry.has("effects"),"empty name rejected")
	ui.name_input.text="受到攻击"
	editor.ui.primary.pressed.emit()
	check(not editor.modal.visible and editor.doc.entry.effects.size()==1 and not editor.doc.entry.has("motion"),"create without legacy motion")
	var hit:String=ui.effect_id
	ui.seek(20.)
	check(is_equal_approx(node.position.x,origin.x+10.) and is_equal_approx(node.position.y,origin.y),"scrub named track")
	ui.duplicate_fx.pressed.emit()
	var copied:String=ui.effect_id
	check(hit!=copied and editor.doc.entry.effects[copied].motion==editor.doc.entry.effects[hit].motion,"duplicate with independent ID")
	ui.rename_fx.pressed.emit()
	ui.name_input.text="受到攻击"
	editor.ui.primary.pressed.emit()
	check(editor.modal.visible,"reject duplicate label")
	ui.name_input.text="按压按钮"
	editor.ui.primary.pressed.emit()
	check(ui.effect_id==copied and editor.doc.entry.effects[copied].name=="按压按钮","rename keeps ID")
	ui.replace_fx.pressed.emit()
	editor.ui._choose("tap")
	ui.seek(47.)
	ui._insert(5,27.)
	check(editor.doc.entry.effects[hit].motion["keys"].size()==6 and editor.doc.entry.effects[copied].motion["keys"].size()==4,"edit one of two tracks")
	check(editor.doc.entry.effects[copied].motion.trigger=="manual","named tracks require event")
	check(is_equal_approx(node.rotation_degrees,27.),"named preview rotation")
	await shot("editing")
	ui._choose_menu()
	await shot("tracks")
	editor.ui._choose(hit)
	check(node.position.is_equal_approx(origin) and is_zero_approx(node.rotation) and ui.effect_id==hit,"switch restores rest pose")
	ui.delete_fx.pressed.emit()
	check(not editor.doc.entry.effects.has(hit),"delete separate effect")
	editor.step(false)
	check(editor.doc.entry.effects.has(hit),"undo named delete")
	ui.select_effect(hit)
	ui.picker.grab_focus()
	await key(KEY_D,true)
	check(editor.doc.entry.effects.size()==3 and editor.doc.selected==button,"duplicate selected effect by keyboard")
	ui.picker.grab_focus()
	await key(KEY_DELETE)
	check(editor.doc.entry.effects.size()==2 and editor.doc.selected==button,"delete effect without deleting component")
	ui.select_effect("")
	ui.apply("fade")
	ui.stop()
	check(editor.doc.entry.has("motion") and editor.doc.entry.effects.size()==2,"legacy and named tracks coexist")
	ui.select_effect(hit)
	ui.trigger.pressed.emit()
	check(editor.modal.visible and editor.inspector._tab==1,"open event editor from named track")
	editor.ui.primary.pressed.emit()
	check(not editor.modal.visible and editor.doc.entry.get("events",[]).size()==1 and editor.doc.entry.events[0].get("fx")==hit,"bind selected effect ID")
	editor.inspector.select_tab(2)
	var count:=editor.doc.history.size()
	ui.clear()
	check(editor.doc.history.size()==count and editor.doc.entry.effects.has(hit),"protect self reference")
	editor._property({"events":[]})
	editor._add("button")
	var source:=editor.doc.selected
	editor._property({"events":[{"on":"click","effect":"play","target":button,"fx":hit},{"on":"click","effect":"play","target":button}]})
	editor._pick(button,true)
	ui.select_effect(hit)
	ui.clear()
	check(editor.doc.entry.effects.has(hit),"protect cross-widget reference")
	ui.select_effect("")
	ui.clear()
	check(editor.doc.entry.has("motion"),"protect default track")
	editor._pick(source,true)
	editor._property({"events":[],"link":{"effect":"play","target":button}})
	editor._pick(button,true)
	ui.select_effect("")
	ui.clear()
	check(editor.doc.entry.has("motion"),"protect legacy action")
	editor._pick(source,true)
	editor._property({"link":{},"reactions":[{"on":"click","effect":"play","target":button}]})
	editor._pick(button,true)
	ui.select_effect("")
	ui.clear()
	check(editor.doc.entry.has("motion"),"protect legacy reaction")
	editor._pick(source,true)
	editor._property({"reactions":[]})
	editor._pick(button,true)
	ui.select_effect(hit)
	ui.seek(20.)
	editor.inspector.select_tab(0)
	check(origin.is_equal_approx(node.position),"tab change restores pose")
	editor.save()
	check(not editor.doc.dirty,"save named tracks")
	editor._reload()
	check(editor.doc.data.canvas[button].effects.has_all([copied,hit]),"preserve effect IDs on reload")
	check(editor.export_scene(path+".tscn")==OK,"scene export")
	var scene:PackedScene=load(path+".tscn")
	var view=scene.instantiate()
	root.add_child(view)
	await frames()
	var target:Control=view.widget(button)
	check(view.play_effect(button,copied),"play from exported layout")
	Effects.stop(target)
	view.queue_free()
	editor.queue_free()
	await frames()
	for ext in [".json",".tscn"]:
		DirAccess.remove_absolute(ProjectSettings.globalize_path(path+ext))

func run()->void:
	await _runtime()
	await _builtin()
	if not "--runtime-only" in OS.get_cmdline_user_args():await _editor()
	print("EF_UI EFFECTS checks=",checks," failures=",failures)
	quit(int(failures>0))
