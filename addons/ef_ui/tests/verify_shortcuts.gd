extends SceneTree
## Deliver keys through the viewport, including focus, modal and preview paths.
const Studio:=preload("../editor/studio.gd")
const L:=Studio.Geometry
const C:=KEY_MASK_CTRL
const H:=KEY_MASK_SHIFT
const A:=KEY_MASK_ALT
var editor:=Studio.new()
var view:=SubViewport.new()
var doc:Studio.BaseDoc
var checks:=0
var errors:=0
var path:="user://ef_keys_%s_%s"%[OS.get_process_id(),Time.get_ticks_usec()]

func _initialize():run.call_deferred()

func check(ok:bool,label:String):
	checks+=1
	if not ok:
		errors+=1
		push_error("SHORTCUT "+label)

func frames():
	for i in 3:await process_frame

func shot(label:String):
	if DisplayServer.get_name()=="headless":return
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--shots="):
			await frames()
			await RenderingServer.frame_post_draw
			view.get_texture().get_image().save_png(arg.trim_prefix("--shots=").path_join("keys_"+label+".png"))

func key(code:int):
	for down in [true,false]:
		var event:=InputEventKey.new()
		event.keycode=code&KEY_CODE_MASK
		event.ctrl_pressed=(code&C)!=0
		event.shift_pressed=(code&H)!=0
		event.alt_pressed=(code&A)!=0
		event.pressed=down
		view.push_input(event,true)
	await process_frame

func mouse(pos:Vector2,press:bool,delta:=Vector2.ZERO):
	var ev:InputEventMouse
	if delta==Vector2.ZERO:
		ev=InputEventMouseButton.new()
		ev.button_index=MOUSE_BUTTON_LEFT
		ev.pressed=press
	else:
		ev=InputEventMouseMotion.new()
		ev.relative=delta
	ev.global_position=pos
	ev.position=pos
	if press:ev.button_mask=MOUSE_BUTTON_MASK_LEFT
	view.push_input(ev,true)
	await process_frame

func drag(a:Vector2,b:Vector2,cancel:=false):
	await mouse(a,false,Vector2.ONE)
	await mouse(a,true)
	var by:=(b-a)*.5
	await mouse(a+by,true,by)
	await mouse(b,true,by)
	if cancel:await key(KEY_ESCAPE)
	await mouse(b,false)
	await frames()

func run():
	doc=editor.doc
	view.size=Vector2i(1440,865)
	view.render_target_update_mode=SubViewport.UPDATE_ALWAYS
	root.add_child(view)
	editor.commands.keymap.path=path+"_keys.json"
	editor.start_path=path+".json"
	view.add_child(editor)
	editor.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	await frames()
	var board:=editor.canvas
	board.grab_focus()
	await key(KEY_T)
	check(doc.entry.get("kind")=="label","insert text")
	if doc.selected=="":finish();return
	var title:=doc.selected
	editor._property({"x":-155.,"ink":"ffbe55","y":-60.})
	await key(C|H|KEY_C)
	await key(KEY_B)
	var btn:=doc.selected
	check(doc.entry.get("kind")=="button","button")
	editor._property({"x":120.,"link":{"effect":"toggle","target":title},"reactions":[{"on":"hover","effect":"show","target":title}]})
	await key(C|H|KEY_V)
	check(doc.entry.get("ink")=="ffbe55" and doc.entry.x==120. and doc.entry.action==btn,"appearance only")
	await key(KEY_F2)
	await frames()
	var field:LineEdit=editor.inspector.alias_name
	check(field.has_focus(),"F2")
	field.text="确认操作"
	await key(C|KEY_A)
	check(field.has_selection() and board.chosen.size()==1,"native text selection")
	await key(C|KEY_S)
	check(doc.entry.get("alias")=="确认操作" and not doc.dirty and editor.rows[btn].text=="确认操作","save commits pending rename")
	board.grab_focus()
	await key(C|KEY_A)
	check(board.chosen.size()==2,"select roots")
	var previous_size:Vector2=board.regions[title].size
	editor.commands.call_action("match_size")
	check(board.regions[title].size.is_equal_approx(board.regions[btn].size),"match size to active item")
	await key(C|KEY_Z)
	check(board.regions[title].size.is_equal_approx(previous_size) and board.chosen.size()==2,"undo match size")
	await key(C|KEY_L)
	check(L.locked(doc.data.canvas,title) and L.locked(doc.data.canvas,btn),"lock batch")
	await key(C|H|KEY_L)
	check(not L.locked(doc.data.canvas,btn),"unlock page")
	await key(C|KEY_H)
	check(not L.shown(doc.data.canvas,title) and not L.shown(doc.data.canvas,btn),"hide batch")
	await key(C|H|KEY_H)
	check(L.shown(doc.data.canvas,title) and board.chosen.size()==2,"show page")
	await key(C|KEY_G)
	var inner:=doc.selected
	check(doc.entry.get("kind")=="frame","group")
	await key(C|KEY_Z)
	check(board.chosen.size()==2 and doc.data.canvas.size()==2,"restore selection on undo")
	await key(C|H|KEY_Z)
	check(doc.selected==inner and board.chosen.size()==1,"restore group on redo")
	await key(KEY_R)
	editor._property({"x":20.,"sx":2.2,"sy":3.2})
	await key(C|KEY_A)
	check(board.chosen.size()==2 and board.chosen.has(inner),"exclude descendants")
	var old:Rect2=board.regions[btn]
	await key(C|KEY_G)
	var outer:=doc.selected
	check(doc.data.canvas.size()==5 and L.lineage(doc.data.canvas,btn)==[inner,outer],"nested frames")
	if not doc.data.canvas.has(outer) or not doc.entry.has("fw"):finish();return
	check(board.regions[btn].get_center().distance_to(old.get_center())<1.,"group preserves visual position")
	editor._fold(outer)
	check(not editor.rows[btn].get_parent().visible,"ancestor collapsed")
	editor._pick(btn,true)
	check(editor.rows[btn].get_parent().visible,"reveal ancestors")
	await key(H|KEY_ENTER)
	check(doc.selected==inner,"select parent")
	await key(KEY_ENTER)
	check(doc.selected==title,"enter frame")
	await key(KEY_TAB)
	check(doc.selected==btn,"tab")
	await key(H|KEY_TAB)
	check(doc.selected==title,"previous")
	await key(KEY_BRACKETRIGHT)
	check(L.priorities(doc.data.canvas)[title]>L.priorities(doc.data.canvas)[btn],"raise")
	await key(C|KEY_BRACKETLEFT)
	check(L.priorities(doc.data.canvas)[title]<L.priorities(doc.data.canvas)[btn],"send back")
	editor._pick(inner,true)
	await key(C|H|KEY_G)
	check(doc.data.canvas[btn].frame==outer and doc.data.canvas[title].frame==outer and not doc.data.canvas.has(inner),"ungroup within parent")
	await key(C|KEY_Z)
	check(doc.selected==inner and doc.data.canvas[btn].frame==inner,"restore parent and children")
	editor._pick(outer,true)
	await key(C|KEY_C)
	await key(C|KEY_V)
	var map:=doc.inserted.duplicate()
	check(doc.data.canvas.size()==10 and map.size()==5,"paste tree")
	if not map.has(btn):finish();return
	var copy:Dictionary=doc.data.canvas[map[btn]]
	check(copy.link.target==map[title] and copy.reactions[0].target==map[title] and copy.action==map[btn],"remap links and action")
	check(doc.entry.x==doc.data.canvas[outer].x+16. and doc.selected==map[outer] and L.lineage(doc.data.canvas,map[btn])==[map[inner],map[outer]],"relative paste")
	await key(KEY_DELETE)
	check(doc.data.canvas.size()==5,"delete tree")
	await key(C|A|KEY_V)
	check(doc.entry.x==doc.data.canvas[outer].x,"paste in place")
	await key(KEY_BACKSPACE)
	check(doc.selected==outer,"delete selects adjacent root")
	await key(C|KEY_D)
	check(doc.data.canvas.size()==10,"recursive duplicate")
	await key(C|KEY_Z)
	editor._pick(title,true)
	await key(C|KEY_X)
	check(doc.data.canvas.size()==4 and not doc.data.canvas[btn].has("link"),"cut removes orphaned links")
	await key(C|KEY_V)
	check(doc.selected==title and doc.data.canvas[btn].link.target==title and doc.data.canvas[btn].reactions[0].target==title,"restore incoming links")
	await key(C|KEY_Z)
	await key(C|KEY_Z)
	check(doc.data.canvas.size()==5 and doc.selected==title,"undo cut")
	await key(KEY_F)
	check(board.can_zoom_out(),"frame selection")
	await key(H|KEY_0)
	check(is_equal_approx(board.factor,1.),"actual size")
	await key(H|KEY_1)
	await key(C|KEY_F)
	check(editor.search.has_focus(),"find layers")
	await key(KEY_ESCAPE)
	await key(A|KEY_3)
	check(editor.inspector._tab==2,"motion")
	await key(A|KEY_1)
	check(editor.inspector._tab==0,"design")
	await key(KEY_F1)
	await frames()
	check(editor.modal.visible and editor.commands._rows.size()>45,"shortcut sheet")
	await shot("shortcuts")
	await key(KEY_ESCAPE)
	await key(C|KEY_K)
	await frames()
	var finder:LineEdit=editor.ui.search
	check(editor.shade.visible and is_instance_valid(finder) and finder.has_focus(),"search commands")
	if is_instance_valid(finder):
		finder.text="切换吸附"
		finder.text_changed.emit(finder.text)
		var snap:bool=board.snapping
		await key(KEY_ENTER)
		check(board.snapping!=snap,"execute command result")
	await key(C|KEY_ENTER)
	check(editor._tester!=null,"preview")
	await key(KEY_ESCAPE)
	check(editor._tester==null,"exit preview")
	await key(C|KEY_S)
	var model:=doc.data.duplicate(true)
	var positions:=board.regions.duplicate()
	editor._reload()
	check(JSON.stringify(doc.data)==JSON.stringify(model) and editor.schema.validate(doc.data)=="","save and reopen")
	for id in positions:check(board.regions[id].is_equal_approx(positions[id]),"reopened geometry "+id)
	check(editor.export_scene(path+".tscn")==OK,"export nested design")
	var scene:=load(path+".tscn") as PackedScene
	if scene:
		var ui=scene.instantiate()
		view.add_child(ui)
		await frames()
		check(ui.widget(btn).get_parent()==ui.widget(inner) and ui.widget(inner).get_parent()==ui.widget(outer),"exported hierarchy")
		ui.widget(btn).pressed.emit()
		check(not ui.widget(title).visible,"exported action")
		ui.queue_free()
	await shot("editor")
	editor._pick(outer,true)
	editor._property({"scale":.75})
	editor._pick(btn,true)
	await frames()
	var before:Rect2=board.regions[btn]
	var top:Vector2=editor.count_label.get_global_rect().get_center()
	await drag(editor.rows[btn].get_global_rect().get_center(),top)
	check(not doc.entry.has("frame") and doc.selected==btn,"drag row out to header")
	check(board.regions[btn].get_center().distance_to(before.get_center())<1. and board.regions[btn].size.distance_to(before.size)<1.,"preserve size and center outside scaled parent")
	await drag(editor.rows[btn].get_global_rect().get_center(),editor.rows[inner].get_global_rect().get_center())
	check(doc.entry.get("frame")==inner,"drop into group")
	check(board.regions[btn].get_center().distance_to(before.get_center())<1.,"restore local transform")
	editor._pick(outer,true)
	var history:=doc.history.size()
	var error:=doc.reparent({outer:true},inner,0,board.regions,editor._base,board.bounds)
	check(not error.is_empty() and doc.history.size()==history,"block cycle")
	editor._pick(btn,true)
	var dest:Rect2=editor.rows[title].get_global_rect()
	await drag(editor.rows[btn].get_global_rect().get_center(),dest.get_center()-Vector2(0,6))
	check(doc.data.canvas.keys().front()==btn,"drag before sibling")
	await key(C|KEY_Z)
	check(doc.data.canvas.keys().front()==title,"undo sibling order")
	var redo:=doc.future.size()
	var pos:Vector2=board.get_global_transform()*board._project(board.regions[btn]).get_center()
	var original:Dictionary=doc.entry.duplicate(true)
	await drag(pos,pos+Vector2(46.1,33.9),true)
	check(doc.selected==btn and doc.entry==original and doc.future.size()==redo,"Esc cancel drag without losing redo")
	await key(C|KEY_Y)
	check(doc.data.canvas.keys().front()==btn,"redo after cancel")
	await key(C|KEY_S)
	editor._reload()
	check(doc.data.canvas.keys().front()==btn,"persist layer order")
	await key(C|KEY_F)
	editor.search.text="确认操作"
	editor.search.text_changed.emit(editor.search.text)
	await key(KEY_DOWN)
	check(doc.selected==btn and editor.search.has_focus(),"arrow keys preview the matching layer")
	await key(C|KEY_A)
	await key(KEY_DELETE)
	check(doc.data.canvas.has(btn) and editor.search.text=="","Delete in search only edits text")
	editor.search.text="确认操作"
	editor.search.text_changed.emit(editor.search.text)
	await key(KEY_ENTER)
	check(doc.selected==btn and board.has_focus() and editor.search.text=="","Enter focuses matching layer")
	await key(H|KEY_F10)
	await frames()
	check(editor.shade.visible and editor.shade.is_ancestor_of(view.gui_get_focus_owner()),"keyboard context menu receives focus")
	var labels:=[]
	for b in editor.shade.find_children("*","Button",true,false):labels.append(b.text)
	check(labels.any(func(t):return t.contains("Delete") and t.contains("Backspace")),"both delete bindings in menu")
	await key(KEY_ESCAPE)
	check(not editor.shade.visible,"Escape closes keyboard menu")
	board.grab_focus()
	await key(KEY_HOME)
	check(doc.selected==editor._listed_layers().front(),"Home")
	await key(KEY_END)
	check(doc.selected==editor._listed_layers().back(),"End")
	editor._pick(btn,true)
	await key(KEY_PAGEDOWN)
	check(L.priorities(doc.data.canvas)[btn]<L.priorities(doc.data.canvas)[title],"PageDown lowers one level")
	await key(KEY_PAGEUP)
	check(L.priorities(doc.data.canvas)[btn]>L.priorities(doc.data.canvas)[title],"PageUp raises one level")
	await key(C|KEY_0)
	check(board.can_zoom_in(),"Ctrl+0 fits")
	await key(KEY_DELETE)
	check(not doc.data.canvas.has(btn) and not editor.note.text.contains("内置"),"delete reports only authored components")
	await key(C|KEY_Z)
	check(doc.selected==btn,"undo restores deleted button")
	await key(KEY_F2)
	await frames()
	field.select_all()
	await key(KEY_BACKSPACE)
	check(field.text.is_empty() and doc.data.canvas.has(btn),"Backspace in field does not delete widget")
	await key(KEY_ESCAPE)
	check(doc.entry.get("alias")=="确认操作","cancel rename")
	await key(C|KEY_R)
	check(not doc.entry.has("ink") and doc.entry.link.target==title,"reset layout retains action target")
	await key(C|KEY_Z)
	check(doc.entry.ink=="ffbe55","undo reset")
	finish()

func finish():
	editor.doc.data=editor.doc._saved
	view.queue_free()
	for ext in [".json",".tscn"]:
		if FileAccess.file_exists(path+ext):DirAccess.remove_absolute(ProjectSettings.globalize_path(path+ext))
	print("EF_UI SHORTCUTS checks=%d failures=%d"%[checks,errors])
	quit(1 if errors else 0)
