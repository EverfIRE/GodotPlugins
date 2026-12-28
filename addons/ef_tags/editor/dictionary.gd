@tool
extends Control

const S=preload("skin.gd")
const D=preload("document.gd")
const Layers=preload("layers.gd")
const Browser=preload("tag_browser.gd")
var draft:="user://ef_tags_"+ProjectSettings.globalize_path(D.API.DEFAULT_PATH).sha256_text().left(16)+".draft"
var doc=D.new()
var ui:=Layers.new(self)
var browser:=Browser.new()
var modal:=ColorRect.new()
var shade:=ColorRect.new()
var status:Label
var undo:Button
var redo:Button
var save_btn:Button

func _ready():
	theme=S.palette()
	clip_contents=true
	var frame:=S.panel(self,S.BG,18,14)
	frame.set_anchors_and_offsets_preset(PRESET_FULL_RECT)
	var body:=S.col(frame,12)
	var bar:=S.row(body)
	S.icon(bar,"tag",S.ACCENT,22)
	S.label(bar,"标签字典",19,S.INK,true)
	S.gap(bar)
	undo=S.btn(bar,"","undo",step.bind(false),"撤销")
	redo=S.btn(bar,"","redo",step.bind(true),"重做")
	S.btn(bar,"重新加载","repeat",reload_data,"读取磁盘版本","outline")
	save_btn=S.btn(bar,"保存","save",save,"保存标签与精确引用   Ctrl + S","primary")
	S.line(body)
	body.add_child(browser)
	S.line(body)
	status=S.cut(S.label(body,"",13,S.SUB))
	for layer in [modal,shade]:
		add_child(layer)
		layer.set_anchors_and_offsets_preset(PRESET_FULL_RECT)
		layer.color=Color(0,0,0,0.55)
		layer.hide()
	doc.open_catalog()
	browser.setup(self)
	refresh()
	resized.connect(ui.resize_modal)
	visibility_changed.connect(_sync)
	_restore.call_deferred()

func _sync():
	if not is_visible_in_tree() or doc.dirty or modal.visible:return
	if FileAccess.get_sha256(doc.path)!=doc.disk_hash:_read()

func _restore():
	if not FileAccess.file_exists(draft) or doc.read_error!="":return
	var old=JSON.parse_string(FileAccess.get_file_as_string(draft))
	if not old is Dictionary or not old.get("catalog") is Dictionary:return
	if D.API.has_errors(D.API.validate(old.catalog)):return
	ui.confirm("发现未保存的字典草稿","恢复后可撤销。如果磁盘版本已改变，保存将被拦截。","恢复",func():
		doc.replace(old.catalog)
		doc.disk_hash=old.get("disk","")
		open_dictionary())
	ui.footer.move_child(S.btn(ui.footer,"丢弃草稿","trash",func():_clear();ui.close(),"","ink",S.RED),0)

func refresh():
	undo.disabled=doc.history.is_empty()
	redo.disabled=doc.future.is_empty()
	save_btn.disabled=not doc.dirty or doc.read_error!=""
	if doc.dirty:autosave()
	elif doc.read_error=="":notify_user("已同步   ·   "+doc.path,S.SUB)
	if doc.read_error!="":notify_user(doc.read_error,S.RED)

func open_dictionary():
	browser._rebuild()
	refresh()

func step(forward:bool):
	if forward:doc.redo()
	else:doc.undo()
	if not doc.dirty:_clear()
	open_dictionary()

func _read():
	if doc.open_catalog():_clear()
	open_dictionary()

func reload_data():
	if doc.dirty:ui.confirm("重新加载","丢弃未保存的字典修改并载入磁盘版本？","重新加载",_read,true)
	else:_read()

func autosave():
	if not doc.dirty:return
	var temp:=draft+".tmp"
	var f:=FileAccess.open(temp,FileAccess.WRITE)
	if not f:notify_user("无法写入本机草稿",S.RED);return
	f.store_string(JSON.stringify({"catalog":doc.catalog,"disk":doc.disk_hash},"",false,true))
	f.flush()
	var err:=f.get_error()
	f.close()
	if err!=OK or DirAccess.rename_absolute(ProjectSettings.globalize_path(temp),ProjectSettings.globalize_path(draft))!=OK:
		notify_user("无法替换本机草稿",S.RED)

func _clear():
	if FileAccess.file_exists(draft):DirAccess.remove_absolute(ProjectSettings.globalize_path(draft))

func save():
	if not doc.dirty or doc.read_error!="":return
	var other=get_tree().get_first_node_in_group("ef_ability")
	if other and other.screen.doc.dirty:
		notify_user("能力库有未保存的更改，请先处理能力工坊的草稿。",S.GOLD)
		return
	var error:String=doc.save()
	if error!="":
		notify_user("磁盘版本已更改，草稿已保留。请核对后重新加载。" if error=="conflict" else error,S.RED)
		return
	_clear()
	refresh()

func notify_user(message:String,tint:=S.ACCENT):
	status.text=message
	status.add_theme_color_override("font_color",tint)

func copy_text(text:String):
	DisplayServer.clipboard_set(text)
	notify_user("已复制 · "+text)

func open_reference(id:String,section:String,index:int):
	var editor=get_tree().get_first_node_in_group("ef_ability")
	if editor:editor.reveal_record(id,section,index)
	else:notify_user("能力 ID · "+id+"    "+D.TITLES[section]+"  #"+str(index+1))

func find_references(path:String):
	ui.show("引用 · "+path,"link",580,450)
	for ref in browser.refs.get(path,[]):
		S.btn(ui.body,ref[0].name+"  ·  "+D.TITLES[ref[1]],"right",open_reference.bind(ref[0].id,ref[1],ref[2]))

func _input(event):
	if not is_visible_in_tree() or not event is InputEventKey or not event.pressed or event.echo:return
	var owner:=get_viewport().gui_get_focus_owner()
	if owner and owner!=self and not is_ancestor_of(owner):return
	if modal.visible:
		if not ui.handle(event):return
	elif event.is_command_or_control_pressed():
		match event.keycode:
			KEY_S:save()
			KEY_Z,KEY_Y:
				if owner is LineEdit:return
				step(event.shift_pressed or event.keycode==KEY_Y)
			_:return
	else:return
	get_viewport().set_input_as_handled()

func _exit_tree():
	if doc.dirty:autosave()
