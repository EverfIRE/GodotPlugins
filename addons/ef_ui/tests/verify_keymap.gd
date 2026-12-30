extends SceneTree
## Uses a unique preference file, never the user's shortcuts.
const Studio:=preload("../editor/studio.gd")
const C:=KEY_MASK_CTRL
const H:=KEY_MASK_SHIFT
var editor:=Studio.new()
var view:=SubViewport.new()
var checks:=0
var errors:=0
var path:="user://ef_keymap_%d_%d"%[OS.get_process_id(),Time.get_ticks_usec()]

func _initialize():run.call_deferred()

func check(ok:bool,label:String)->void:
	checks+=1
	if not ok:
		errors+=1
		push_error("KEYMAP "+label)

func key(code:int)->void:
	for down in [true,false]:
		var event:=InputEventKey.new()
		event.keycode=code&KEY_CODE_MASK
		event.ctrl_pressed=(code&C)!=0
		event.shift_pressed=(code&H)!=0
		event.pressed=down
		view.push_input(event,true)
	await process_frame

func run()->void:
	var commands=editor.commands
	commands.keymap.path=path+".json"
	view.size=Vector2i(860,580)
	root.add_child(view)
	editor.start_path=path+".layout.json"
	view.add_child(editor)
	editor.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	for i in 3:await process_frame
	editor.canvas.grab_focus()
	await key(KEY_F1)
	for i in 4:await process_frame
	check(commands.query.has_focus() and not commands.empty.visible and commands._section[0].visible,"initial list")
	var top:float=commands.query.global_position.y
	commands.list.scroll_vertical=500
	await process_frame
	check(commands.list.scroll_vertical>0 and commands.query.global_position.y==top,"fixed search")
	commands.query.text="切换吸附"
	commands.query.text_changed.emit(commands.query.text)
	await process_frame
	check(commands.list.scroll_vertical==0 and commands.rows_by_id.snap[0].visible and not commands.rows_by_id.save[0].visible,"search by name")
	await key(KEY_ENTER)
	check(commands.recording=="snap","enter to record")
	await key(C|KEY_C)
	check(commands.recording=="snap" and commands.status.text.contains("复制组件"),"conflict retains other command")
	for reserved in [KEY_SPACE,KEY_TAB,KEY_F1,H|KEY_LEFT,KEY_DOWN]:
		await key(reserved)
		check(commands.recording=="snap" and commands.keymap.custom.is_empty(),"reserved key")
	await key(KEY_ESCAPE)
	check(editor.modal.visible and commands.recording=="" and commands.shortcut("snap")=="S","cancel without closing")
	commands.rows_by_id.snap[2].pressed.emit()
	await key(C|H|KEY_J)
	check(commands.shortcut("snap").ends_with("Shift+J") and not commands.keys.has(KEY_S),"custom combination")
	commands.refresh()
	check(commands.keys.get(C|H|KEY_J)=="snap" and commands.title("snap").ends_with("Shift+J"),"reload and menu caption")
	await key(KEY_ESCAPE)
	editor.canvas.grab_focus()
	var old:bool=editor.canvas.snapping
	await key(C|H|KEY_J)
	check(editor.canvas.snapping!=old,"dispatch")
	editor.search.grab_focus()
	await key(C|H|KEY_J)
	check(editor.canvas.snapping!=old,"do not dispatch in text field")
	await key(KEY_ESCAPE)
	await key(C|KEY_K)
	await process_frame
	editor.ui.search.text="Shift+J"
	editor.ui.search.text_changed.emit("Shift+J")
	check(editor.ui.filtered.has("snap"),"command palette reflects change")
	await key(KEY_ESCAPE)
	await key(KEY_F1)
	for i in 3:await process_frame
	commands.rows_by_id.reset[4].pressed.emit()
	await key(KEY_S)
	commands.refresh()
	check(commands.keys.get(KEY_S)=="reset","released default can be reused")
	commands.rows_by_id.snap[3].pressed.emit()
	check(commands.keys.get(KEY_S)=="reset" and commands.status.text.contains("恢复选中项"),"reset cannot steal a key")
	commands.rows_by_id.reset[3].pressed.emit()
	commands.rows_by_id.snap[3].pressed.emit()
	check(commands.keys.get(KEY_S)=="snap" and commands.keymap.custom.is_empty(),"single reset")
	commands.rows_by_id.reset[4].pressed.emit()
	await key(KEY_F8)
	check(commands.keys.get(KEY_F8)=="reset","new shortcut")
	commands.restore.pressed.emit()
	check(commands.keys.has(KEY_F8),"reset all requires confirmation")
	commands.restore.pressed.emit()
	commands.refresh()
	check(not commands.keys.has(KEY_F8) and commands.keymap.custom.is_empty(),"restore persisted")
	await key(KEY_ESCAPE)
	view.queue_free()
	await process_frame
	for ext in [".json",".layout.json"]:
		if FileAccess.file_exists(path+ext):DirAccess.remove_absolute(ProjectSettings.globalize_path(path+ext))
	print("EF_UI KEYMAP checks=",checks," failures=",errors)
	quit(int(errors>0))
