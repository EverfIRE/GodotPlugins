extends SceneTree
## Opt-in level rehearsal. The regular F5 scene, its profile and its menus
## remain unchanged. Example: --script res://addons/ef_world/runtime/play.gd -- --board=main
const Library = preload("res://addons/ef_world/runtime/library.gd")
const Story = preload("res://addons/ef_world/runtime/engine.gd")
const Bridge = preload("res://addons/ef_world/runtime/bridge.gd")
const MINT := Color("#84e5c9")
const PAPER := Color("#f3eee1")
const DIM := Color("#b5c5c7")

var game := Story.new()
var bridge := Bridge.new()
var board:Dictionary
var source:Dictionary
var level
var slot:String
var overlay:CanvasLayer
var panel:PanelContainer
var content:VBoxContainer
var body:VBoxContainer
var summary:Label
var detail:Label
var display:Label
var notice:Label
var fold:Button
var resume:Button
var _last_view := ""
var _active := false
var _smoke := false
var _last_focus := true

func _initialize() -> void:
	_start.call_deferred()

func _start() -> void:
	var requested := "main"
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--board="): requested = arg.trim_prefix("--board=")
		if arg=="--story-smoke" and DisplayServer.get_name()=="headless": _smoke = true
	var catalog := Library.read()
	if catalog.is_empty():
		_abort("剧情库不可用，请先在世界与任务工坊检查并保存。")
		return
	source = Library.expand(catalog)
	for sheet in source.get("boards",[]):
		if sheet.id==requested:
			board = sheet
			break
	if board.is_empty() or not Library.index(source.objects).has(board.entry):
		_abort("未找到剧情图入口 · "+requested)
		return
	root.title = "世界与任务工坊 · "+board.name
	var path:String = ProjectSettings.get_setting("everfire/world/rehearsal_scene","")
	if path!="":
		var scene:=load(path) as PackedScene
		if not scene:
			_abort("无法加载联调场景")
			return
		level=scene.instantiate()
		root.add_child(level)
		current_scene=level
	slot = "user://story_rehearsal_"+requested.sha256_text().left(20)+".json"
	if _smoke: slot = "user://story_smoke_%s.json" % OS.get_process_id()
	game.configure(source)
	root.add_child(bridge)
	bridge.setup(game)
	if level:
		bridge.bind_level(level)
		if level.has_method("bind_story"):level.bind_story(bridge)
	_build_panel()
	bridge.changed.connect(_refresh)
	bridge.effect_requested.connect(_receipt)
	game.begin_run()
	game.enter(board.entry)
	_active = true
	print("STORY_PLAY_READY ",board.id," ",game.current)
	if _smoke:
		await process_frame
		quit(0 if game.status!="error" and not summary.text.is_empty() else 1)

func _abort(reason:String) -> void:
	push_error(reason)
	if not bridge.is_inside_tree(): bridge.free()
	quit(1)

func _process(delta:float) -> bool:
	if not _active: return false
	var focused := DisplayServer.get_name()=="headless" or root.has_focus()
	if focused!=_last_focus:
		_last_focus = focused
		game.clock.set_context("游戏失去焦点",not focused,"window")
	game.clock.set_context("游戏暂停",paused,"range")
	bridge.tick(delta)
	if game.clock.timers.has(game.current) and display:
		var holds:Array = game.clock.reasons(game.current)
		display.text = "剩余 %.1f 秒" % game.clock.timers[game.current].remaining
		if not holds.is_empty(): display.text += " · "+str(holds.front())
	return false

func _box(fill:Color,border:Color,pad:int) -> StyleBoxFlat:
	var box := StyleBoxFlat.new()
	box.bg_color = fill
	box.border_color = border
	box.set_border_width_all(1)
	box.set_corner_radius_all(6)
	box.content_margin_left = pad+3
	box.content_margin_right = pad+3
	box.content_margin_top = pad
	box.content_margin_bottom = pad
	return box

func _label(parent:Control,caption:String,color:Color,size:int) -> Label:
	var label := Label.new()
	label.text = caption
	label.add_theme_font_size_override("font_size",size)
	label.add_theme_color_override("font_color",color)
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	parent.add_child(label)
	return label

func _button(parent:Control,title:String,action:Callable,primary:bool=false) -> Button:
	var button := Button.new()
	button.text = title
	button.focus_mode = Control.FOCUS_NONE
	button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	button.clip_text = true
	button.tooltip_text = title
	button.custom_minimum_size = Vector2(45,31)
	button.add_theme_color_override("font_color",MINT if primary else PAPER)
	button.add_theme_stylebox_override("normal",_box(Color("#24403e" if primary else "#24333b"),Color("#3d7067" if primary else "#41545f"),4))
	button.add_theme_stylebox_override("hover",_box(Color("#345452"),MINT,4))
	button.add_theme_stylebox_override("pressed",_box(Color("#1b302e"),MINT,4))
	button.pressed.connect(action)
	parent.add_child(button)
	return button

func _build_panel() -> void:
	overlay = CanvasLayer.new()
	overlay.layer = 15
	overlay.process_mode = Node.PROCESS_MODE_ALWAYS
	root.add_child(overlay)
	panel = PanelContainer.new()
	panel.theme = Theme.new()
	panel.theme.default_font_size = 14
	panel.add_theme_stylebox_override("panel",_box(Color("#112129f4"),Color("#436a6c"),11))
	overlay.add_child(panel)
	var layout := VBoxContainer.new()
	layout.add_theme_constant_override("separation",7)
	panel.add_child(layout)
	var header := HBoxContainer.new()
	layout.add_child(header)
	_label(header,"剧情联调  /  "+board.name,MINT,14)
	fold = _button(header,"收起",_fold)
	fold.size_flags_horizontal = Control.SIZE_SHRINK_END
	summary = _label(layout,"",PAPER,18)
	body = VBoxContainer.new()
	body.add_theme_constant_override("separation",7)
	layout.add_child(body)
	var scroll := ScrollContainer.new()
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	body.add_child(scroll)
	content = VBoxContainer.new()
	content.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	content.add_theme_constant_override("separation",6)
	scroll.add_child(content)
	content.minimum_size_changed.connect(_layout)
	notice = _label(body,"存档仅含本图的剧情进度。",DIM,12)
	var row := HBoxContainer.new()
	body.add_child(row)
	_button(row,"保存进度",_save)
	resume = _button(row,"读档",_load_progress)
	resume.disabled = not FileAccess.file_exists(slot)
	_button(row,"重演",_restart)
	root.size_changed.connect(_layout)
	_layout()

func _layout() -> void:
	var view := root.get_visible_rect().size
	var width := minf(318,view.x-24)
	var top := maxf(76,minf(158,view.y*0.22))
	var available := maxf(56,view.y-top-258)
	content.get_parent().custom_minimum_size.y = minf(content.get_combined_minimum_size().y,available)
	panel.position = Vector2(view.x-width-14,top)
	panel.size = Vector2(width,0)

func _fold() -> void:
	body.visible = not body.visible
	fold.text = "收起" if body.visible else "展开"
	_layout.call_deferred()

func _refresh() -> void:
	var node:Dictionary = game.nodes.get(game.current,{})
	if node.is_empty(): return
	summary.text = node.get("name","")
	var view := game.current+"/"+game.status+"/"+str(game.remaining_events())+"/"+str(game.unknowns)
	if view==_last_view: return
	_last_view = view
	for child in content.get_children():
		content.remove_child(child)
		child.queue_free()
	var text:String = node.get("text","")
	if text!="": detail = _label(content,text,PAPER,15)
	display = _label(content,"",DIM,13)
	match game.status:
		"choice":
			display.text = "请选择"
			for index in game.choices.size():
				var edge:Dictionary = game.choices[index]
				_button(content,edge.get("label",edge.to),game.choose.bind(index),true)
		"waiting","external":
			if not game.pending.is_empty():
				display.text = str(node.get("actor",node.kind))
				_button(content,"模拟完成回执" if game.status=="external" else "继续",game.ack,true)
				if game.status=="external": _button(content,"模拟失败回执",game.ack.bind(false))
			elif node.kind=="条件":
				display.text = "等待条件重判"
				if not game.unknowns.is_empty():
					display.text += " · "+game.unknowns[0].key+" "+game.unknowns[0].reason
				_button(content,"重新判断",game.recheck)
			elif node.kind=="事件":
				var event:String = node.get("event","story.signal")
				var caption:String = Library.EVENTS.get(event,event)
				var filter:Dictionary = node.get("filter",{})
				display.text = "等待%s · 还需 %d 次" % [caption,game.remaining_events()]
				if filter.has("site_id"): display.text += " · "+str(filter.site_id)
				if event=="run.success":
					var row := HBoxContainer.new()
					content.add_child(row)
					_button(row,"模拟成功撤离",game.end_run.bind(true),true)
					_button(row,"模拟出击失败",game.end_run.bind(false))
				else:
					_button(content,"模拟 · "+caption,game.fire.bind(event,filter))
			else: display.text = "计时中"
		"finished": display.text = "已完成本次剧情"
		"error": display.text = str(game.history.back())
	_layout.call_deferred()

func _restart() -> void:
	_last_view = ""
	game.configure(source)
	game.begin_run()
	game.enter(board.entry)
	notice.text = "已重新开始，保留手动存档。"

func _receipt(packet:Dictionary) -> void:
	notice.text = ("获得 %s × %s" % [packet.key,packet.value]) if packet.op=="item" else ("已发送 "+str(packet.key))

func _save() -> void:
	var temp := slot+".%s.tmp" % OS.get_process_id()
	var file := FileAccess.open(temp,FileAccess.WRITE)
	if not file:
		notice.text = "未能创建存档。"
		return
	var text := JSON.stringify({"board":board.id,"entry":board.entry,"snapshot":game.snapshot()},"",false,true)
	file.store_string(text)
	file.flush()
	var err := file.get_error()
	file.close()
	if err==OK and FileAccess.get_file_as_string(temp)==text:
		err = DirAccess.rename_absolute(ProjectSettings.globalize_path(temp),ProjectSettings.globalize_path(slot))
	else: err = ERR_FILE_CORRUPT
	if err!=OK:
		DirAccess.remove_absolute(ProjectSettings.globalize_path(temp))
		notice.text = "写入失败，旧进度已保留。"
		return
	resume.disabled = false
	notice.text = "已保存本图剧情进度。"

func _load_progress() -> void:
	_last_view = ""
	var saved:Variant = JSON.parse_string(FileAccess.get_file_as_string(slot))
	if not saved is Dictionary or saved.get("board")!=board.id or saved.get("entry")!=board.entry or not saved.get("snapshot") is Dictionary or not game.restore(saved.snapshot,true):
		notice.text = "存档损坏或剧情入口已变更。"
		return
	game.clock.set_context("游戏暂停",paused,"range")
	game.clock.set_context("游戏失去焦点",not _last_focus,"window")
	game.clock.finish_restore()
	notice.text = "已恢复本图剧情，战斗保持原状。"
