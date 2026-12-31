@tool
extends Control
## The dock edits layout only. Preview controls are shared with the game.
const S := preload("skin.gd")
const Layers := preload("layers.gd")
const Library:=preload("library.gd")
const BaseDoc := preload("document.gd")
const Geometry:=preload("../runtime/geometry.gd")
const Canvas := preload("canvas.gd")
var schema=preload("../runtime/design.gd")
const SAVE_HINT := "保存全部页面布局"
const ALIGN := ["靠左","水平居中","靠右","靠上","垂直居中","靠下"]
const GLYPHS := [
	"M4 3v18M8 6h12v4H8ZM8 14h7v4H8Z",
	"M12 2v20M3 6h18v4H3ZM7 14h10v4H7Z",
	"M20 3v18M4 6h12v4H4ZM9 14h7v4H9Z",
	"M3 4h18M6 8h4v12H6ZM14 8h4v7h-4Z",
	"M2 12h20M6 3h4v18H6ZM14 7h4v10h-4Z",
	"M3 20h18M6 4h4v12H6ZM14 9h4v7h-4Z",
]
var start_path:String=schema.PATH
var doc:BaseDoc=BaseDoc.new()
var ui := Layers.new(self)
var commands:=preload("commands.gd").new(self)
var transfer:=preload("transfer.gd").new(self)
var command_btn:Button
var blank_hint:Label
var shortcut_buttons:={}
var hierarchy:=preload("hierarchy.gd").new(self)
var canvas:Canvas
var modal: ColorRect
var shade: ColorRect
var panel: PanelContainer
var layers: VBoxContainer
var tabs := {}
var journal_bar: PanelContainer
var journal_tabs := {}
var debug_toggle: Button
var align_buttons: Array[Button] = []
var rows := {}
var markers := {}
var fields := {}
var slider := HSlider.new()
var state: Label
var zoom_label: Button
var minus: Button
var plus: Button
var undo: Button
var redo: Button
var save_btn: Button
var reset_btn: Button
var remove_btn:Button
var guide: Button
var snap: Button
var expand: Button
var tools: Button
var note: Label
var readout: Label
var scale_hint: Label
var selected_label: Label
var scroller: ScrollContainer
var draft_timer := Timer.new()
var note_timer := Timer.new()
var inspector:=preload("properties.gd").new(self)
var play_btn:Button
var library:Button
var blank:CenterContainer
var _tester:Control
var _ready_to_edit := false
var _base := {}
var _unit := Vector2.ONE
var _start := {}
var _screen := ""
var _journal_page := ""
var _highlight := ""
var _full := false
var _restoring := false
var _selected_by_page := {}
var tree_panel:PanelContainer
var tree_toggle:Button
var resolution:Button
var count_label:Label
var search:LineEdit
var eye:Button
var lock_btn:Button
var anchor_btn:Button
var align_label:Label
var spacing: Array[Button]=[]
var add_btn:Button
var color_pick:ColorPickerButton
var icon_row:HBoxContainer
var icon_btn:Button
var symbol_row:HBoxContainer
var badge:Button
var custom_box:VBoxContainer
var content:LineEdit
var action_btn:Button
var action_name:LineEdit
var value_row:HBoxContainer
var ink_row:HBoxContainer
var fill_row:HBoxContainer
var state_row:HBoxContainer
var alignment:Button
var swatches:={}
const K:=preload("../runtime/widgets.gd")
const JUSTIFY:={"-1":"默认对齐","0":"左对齐","1":"居中","2":"右对齐"}
var _folded:={}
var _branches:={}
var _show_tree:=false
var _clipboard:={}
var _starts:={}
var _names:={}
var _row_state:={}
var _locked:=false
var _partial:=false
const ANCHORS:=["左上","顶部居中","右上","左侧居中","居中","右侧居中","左下","底部居中","右下"]
const SIZES:={"1280 × 720":Vector2(1280,720),"1920 × 1080":Vector2(1920,1080),"2560 × 1080":Vector2(2560,1080),"1024 × 768":Vector2(1024,768),"830 × 510":Vector2(830,510)}


func _make_canvas()->Canvas:
	return Canvas.new()

func _ready() -> void:
	canvas=_make_canvas()
	if not schema.SUBPAGES.is_empty():_journal_page=schema.SUBPAGES.keys().front()
	name = "UIDesigner"
	theme = S.palette()
	clip_contents = true
	mouse_filter = MOUSE_FILTER_STOP
	doc.open(start_path)
	var backdrop := S.panel(self,S.BG)
	backdrop.set_anchors_and_offsets_preset(PRESET_FULL_RECT)
	var outer := S.col(backdrop,0)
	_toolbar(outer)
	S.line(outer)
	var main := S.row(outer,0)
	main.size_flags_vertical = SIZE_EXPAND_FILL
	_layer_panel(main)
	var left := S.col(main,0)
	S.fill(left)
	_preview_bar(left)
	canvas.size_flags_vertical = SIZE_EXPAND_FILL
	left.add_child(canvas)
	_blank_canvas()
	canvas.picked.connect(_pick)
	canvas.boxed.connect(_box_select)
	canvas.clear_requested.connect(_clear_selection)
	canvas.context_requested.connect(_context)
	canvas.moved.connect(_drag)
	canvas.scaled.connect(_resize_part)
	canvas.stretched.connect(_stretch)
	canvas.extended.connect(_extend)
	canvas.art_dropped.connect(_drop_art)
	canvas.gesture_finished.connect(_finish_gesture)
	canvas.gesture_canceled.connect(func():
		doc.cancel_gesture()
		_partial=true)
	canvas.zoomed.connect(func(factor: float):
		zoom_label.text = "%d%%"%roundi(factor*100)
		minus.disabled = not canvas.can_zoom_out()
		plus.disabled = not canvas.can_zoom_in())
	canvas.changed_hint.connect(func(id: String):
		readout.text = id if id else ("C++" if Geometry.native_ready() else "脚本"))
	_inspector(main)
	S.line(outer)
	var foot := S.row(S.panel(outer,S.PANE,12,3),8)
	foot.size_flags_vertical = SIZE_SHRINK_END
	S.icon(foot,"drag",S.ACCENT,16)
	note = S.cut(S.label(foot,"",12,S.SUB))
	S.btn(foot,"快捷键","help",_shortcuts,"F1","quiet",S.SUB,26)
	modal = _mask(.60)
	shade = _mask(.15)
	shade.gui_input.connect(func(event):
		if event is InputEventMouseButton and event.pressed:
			ui.hide_menu()
			shade.accept_event())
	for timer in [draft_timer,note_timer]:
		timer.one_shot = true
		add_child(timer)
	draft_timer.timeout.connect(autosave)
	note_timer.timeout.connect(_status)
	resized.connect(_layout)
	visibility_changed.connect(_activate)
	_ready_to_edit = true
	_focus_screen.call_deferred()
	_layout()
	_refresh()
	if doc.read_error.is_empty(): _offer_draft()

func _mask(alpha: float) -> ColorRect:
	var cover := ColorRect.new()
	cover.color = Color(0,0,0,alpha)
	add_child(cover)
	cover.set_anchors_and_offsets_preset(PRESET_FULL_RECT)
	cover.hide()
	return cover

func _toolbar(parent: Control) -> void:
	var bar := S.row(S.panel(parent,S.PANE,13,9),6)
	var group := S.row(S.panel(bar,S.BG,3,3,8),3)
	for id in schema.PAGES:
		tabs[id] = S.btn(group,schema.PAGES[id],schema.PAGE_ICONS[id],show_page.bind(id),"编辑"+schema.PAGES[id]+"布局","ink",S.SUB,30)
	journal_bar = S.panel(bar,S.BG,3,3,8)
	var subpages := S.row(journal_bar,2)
	for id in schema.SUBPAGES:
		journal_tabs[id] = S.btn(subpages,schema.SUBPAGES[id],"",show_page.bind(id),"单独调整"+schema.SUBPAGES[id]+"页","ink",S.SUB,30)
	debug_toggle = S.btn(bar,"隐藏","minus",_toggle_debug,"隐藏或恢复控件","ink",S.SUB,30)
	add_btn=S.btn(bar,"新增","plus",_add_menu,"添加图标、文字或其他控件","tint",S.ACCENT,30)
	library=S.btn(bar,"组件库","library",_library,"组件、组合模板与可复用的界面片段","outline",S.SUB,30)
	play_btn=S.btn(bar,"试用","play",_test_run,"在隔离画布中体验交互","tint",S.SKY,30)
	command_btn=S.btn(bar,"","search",_commands,"搜索命令","quiet",S.SUB,29)
	command_btn.name="Commands"
	S.gap(bar)
	state = S.label(bar,"",13,S.FAINT)
	undo = S.btn(bar,"","undo",step.bind(false),"撤销")
	redo = S.btn(bar,"","redo",step.bind(true),"重做")
	S.line(bar,true)
	tools = S.btn(bar,"","more",_more,"重新加载、恢复默认布局与本机草稿")
	save_btn = S.btn(bar,"保存布局","save",save,SAVE_HINT,"primary",S.ACCENT,34)

func _preview_bar(parent: Control) -> void:
	var bar := S.row(S.panel(parent,S.BG,10,5),5)
	tree_toggle=S.btn(bar,"","menu",_toggle_layers,"切换图层与属性","ink",S.ACCENT,28)
	resolution=S.btn(bar,"1280 × 720","",_resolution_menu,"模拟不同显示尺寸","ink",S.SUB,28)
	readout = S.cut(S.label(bar,"C++" if Geometry.native_ready() else "脚本",12,S.SUB))
	guide = S.btn(bar,"辅助线","grid",_toggle_guides,"显示选框和安全区   G","ink",S.ACCENT,28)
	snap = S.btn(bar,"吸附","target",_toggle_snap,"贴合安全区、中心或其他组件的边界   Alt 暂停吸附","ink",S.ACCENT,28)
	S.line(bar,true)
	minus = S.btn(bar,"","minus",_zoom.bind(-1.0),"缩小画布","quiet",S.SUB,28)
	zoom_label = S.btn(bar,"100%","",canvas.reset_zoom,"适应窗口   0","quiet",S.SUB,28)
	zoom_label.custom_minimum_size.x = 56
	plus = S.btn(bar,"","plus",_zoom.bind(1.0),"放大画布","quiet",S.SUB,28)
	S.line(bar,true)
	expand = S.btn(bar,"收起面板","expand",_toggle_full,"收起或展开属性面板   F6","ink",S.ACCENT,28)
	_toggle_style(guide,canvas.guides,"grid")
	_toggle_style(snap,canvas.snapping,"target")

func _inspector(parent: Control) -> void:
	panel = S.panel(parent,S.PANE)
	var col := S.col(panel,0)
	var head := S.row(S.panel(col,S.PANE,14,9),6)
	S.icon(head,"inspect",S.ACCENT,17)
	S.cut(S.label(head,"组件调整",14,S.INK,true))
	remove_btn=S.btn(head,"","trash",_remove,"删除选中图层","quiet",S.RED,27)
	remove_btn.name="RemoveSelection"
	reset_btn = S.btn(head,"复位","repeat",_reset,"恢复选中组件的默认布局","ink",S.ACCENT,27)
	S.line(col)
	inspector.tabs(col)
	var scroll:=S.scroll(col)
	inspector.scroll=scroll
	var inset:=S.panel(scroll,S.PANE,13,12)
	S.fill(inset)
	var pad:=S.col(inset,9)
	var part := S.row(pad,5)
	selected_label = S.cut(S.label(part,"",16,S.INK,true))
	eye=S.btn(part,"隐藏","",_toggle_visible,"切换当前控件的可见性","outline",S.SUB,26)
	lock_btn=S.btn(part,"锁定","",_toggle_lock,"锁定后跳过画布选择和拖动","outline",S.SUB,26)
	pad=inspector.build(pad)
	var info:=S.row(pad,6)
	S.cut(S.label(info,"变换",12,S.FAINT))
	S.label(info,"偏移与显示尺寸 · px",11,S.FAINT)
	var xy := S.row(pad,9)
	_field(xy,"x","X")
	_field(xy,"y","Y")
	var dim:=S.row(pad,9)
	_field(dim,"width","W")
	_field(dim,"height","H")
	var label := S.row(pad,6)
	S.label(label,"缩放",13,S.SUB)
	scale_hint = S.cut(S.label(label,"",11,S.FAINT))
	var scale_box := S.row(label,3)
	scale_box.custom_minimum_size.x = 105
	_field(scale_box,"scale","%")
	slider.min_value = 15
	slider.max_value = 500
	slider.step = 1
	slider.add_theme_stylebox_override("slider",S.box(S.LINE,2,S.CLEAR,2,2))
	slider.add_theme_stylebox_override("grabber_area",S.box(S.ACCENT,2,S.CLEAR,2,2))
	slider.add_theme_stylebox_override("grabber_area_highlight",S.box(S.ACCENT,2,S.CLEAR,2,2))
	slider.custom_minimum_size.y = 17
	slider.mouse_default_cursor_shape = CURSOR_POINTING_HAND
	slider.tooltip_text = "按中心等比缩放，双击恢复 100%"
	slider.scrollable = false
	slider.drag_started.connect(doc.end_gesture)
	slider.drag_ended.connect(func(_changed): _finish_gesture())
	slider.value_changed.connect(func(v): _apply({"scale":v/100.},"gesture"))
	slider.gui_input.connect(func(e):
		if e is InputEventMouseButton and e.pressed and e.double_click: _apply({"scale":1.}))
	pad.add_child(slider)
	var anchors:=S.row(pad,5)
	S.label(anchors,"锚点",13,S.SUB)
	anchor_btn=S.btn(anchors,"自动","target",_anchor_menu,"钉到九宫格锚点，切换时保留当前位置","outline",S.SUB,29)
	S.fill(anchor_btn)
	var heading:=S.row(pad,2)
	align_label=S.cut(S.label(heading,"对齐画布",12,S.FAINT))
	for i in 2:
		var control:=S.btn(heading,["横向分布","纵向分布"][i],"",_group_align.bind(i,3),"至少选中三个组件","quiet",S.SUB,26)
		spacing.append(control)
	var align := S.row(pad,5)
	for i in ALIGN.size():
		var b := S.btn(align,"","",align_part.bind(i),ALIGN[i],"outline",S.SUB,29)
		align_buttons.append(b)
		var art := Image.new()
		art.load_svg_from_string('<svg xmlns="http://www.w3.org/2000/svg" width="17" height="17" viewBox="0 0 24 24"><path d="%s" stroke="#d0deee" stroke-width="1.7" fill="none" stroke-linejoin="round" stroke-linecap="round"/></svg>' % GLYPHS[i])
		b.icon = ImageTexture.create_from_image(art)
		b.icon_alignment = HORIZONTAL_ALIGNMENT_CENTER
		S.fill(b)
	_appearance(pad)
	inspector.surface=preload("surface.gd").new(self,pad)
	inspector.skin(custom_box)

func _layer_panel(parent:Control)->void:
	tree_panel=S.panel(parent,S.PANE)
	tree_panel.custom_minimum_size.x=208
	var column:=S.col(tree_panel,0)
	var title:=S.row(S.panel(column,S.PANE,12,10),7)
	S.icon(title,"brand",S.ACCENT,17)
	count_label=S.cut(S.label(title,"图层",14,S.INK,true))
	hierarchy.ready(title)
	shortcut_buttons.fold=S.btn(title,"","down",_fold_all,"展开或折叠全部","quiet",S.SUB,26)
	search=S.entry(S.panel(column,S.PANE,10,3),"","查找控件或 ID")
	search.clear_button_enabled=true
	search.tooltip_text="输入名称或 ID，↑ ↓ 浏览，Enter 选中，Esc 清除搜索"
	search.text_changed.connect(_filter_rows)
	scroller=S.scroll(column)
	var list_pad:=S.panel(scroller,S.PANE,6,5)
	S.fill(list_pad)
	layers=S.col(list_pad,2)
	var hint:=S.panel(column,S.BG,10,7)
	S.label(hint,"Shift 多选  ·  右键查看操作",11,S.FAINT)

func _appearance(pad:Control)->void:
	S.line(pad)
	var order_row:=S.row(pad,4)
	S.cut(S.label(order_row,"同级顺序",12,S.SUB))
	S.btn(order_row,"","down",_order.bind(-1),"降低一层","outline",S.SUB,28)
	_field(order_row,"order","Z")
	S.btn(order_row,"","up",_order.bind(1),"提高一层","outline",S.SUB,28)
	S.line(pad)
	S.label(pad,"外观",13,S.INK,true)
	var tint:=S.row(pad,7)
	color_pick=ColorPickerButton.new()
	color_pick.custom_minimum_size=Vector2(38,28)
	color_pick.edit_alpha=false
	color_pick.color_changed.connect(func(c):_property({"tint":c.to_html(false)},"color"))
	tint.add_child(color_pick)
	_field(tint,"opacity","不透明 %")
	icon_row=S.row(pad,5)
	icon_btn=S.btn(icon_row,"替换图标","box",_icons,"内置图标或项目中的贴图","outline",S.ACCENT,32)
	S.fill(icon_btn)
	icon_btn.clip_text=true
	S.btn(icon_row,"","repeat",_property.bind({"icon":""}),"恢复默认图标","quiet",S.SUB,28)
	symbol_row=S.row(pad,6)
	_field(symbol_row,"icon_scale","图标 %")
	badge=S.btn(symbol_row,"键标","",_toggle_badge,"显示或隐藏按键提示","ink",S.ACCENT,28)
	custom_box=S.col(pad,7)
	S.line(custom_box)
	S.label(custom_box,"组件内容",13,S.INK,true)
	content=S.entry(custom_box,"","文本或图层名称")
	content.max_length=128
	content.text_submitted.connect(func(_s):content.release_focus();canvas.grab_focus())
	content.focus_exited.connect(_commit_content)
	var interactions:Control=inspector.events
	action_btn=S.btn(interactions,"动作","event",_actions,"复用宿主提供的操作","outline",S.SUB,32)
	action_name=S.entry(interactions,"","动作 ID")
	action_name.max_length=80
	action_name.text_submitted.connect(func(_s):action_name.release_focus();canvas.grab_focus())
	action_name.focus_exited.connect(_commit_action)
	value_row=S.row(custom_box,6)
	_field(value_row,"value","初始值")
	ink_row=S.row(custom_box,5)
	_swatch(ink_row,"ink","文字")
	_field(ink_row,"font_px","字号")
	alignment=S.btn(ink_row,"居中","",_justify,"文本对齐","outline",S.SUB,28)
	fill_row=S.row(custom_box,5)
	_swatch(fill_row,"fill","底色")
	_field(fill_row,"rounding","圆角")
	state_row=S.row(custom_box,6)
	_swatch(state_row,"hover_fill","悬停")
	_swatch(state_row,"down_fill","按下")
	var buttons:=S.row(custom_box,6)
	shortcut_buttons.duplicate=S.btn(buttons,"复制","copy",_duplicate,"创建副本","outline",S.SUB,31)
	S.fill(shortcut_buttons.duplicate)
	shortcut_buttons.delete=S.btn(buttons,"删除","trash",_remove,"删除组件","tint",S.RED,31)
	S.fill(shortcut_buttons.delete)
	var bottom:=S.row(pad,4)
	shortcut_buttons.copy_style=S.btn(bottom,"复制样式","copy",_copy,"复制样式","quiet",S.SUB,28)
	S.fill(shortcut_buttons.copy_style)
	shortcut_buttons.paste_style=S.btn(bottom,"粘贴样式","drop",_paste,"粘贴样式","quiet",S.SUB,28)
	S.fill(shortcut_buttons.paste_style)

func _swatch(parent:Control,key:String,caption:String)->void:
	S.label(parent,caption,12,S.SUB)
	var picker:=ColorPickerButton.new()
	picker.custom_minimum_size=Vector2(35,26)
	picker.edit_alpha=false
	picker.tooltip_text=caption+"颜色"
	picker.color_changed.connect(func(c):_property({key:c.to_html(false)},"color_"+key))
	parent.add_child(picker)
	swatches[key]=picker

func _justify()->void:
	ui.choices(alignment,JUSTIFY,func(key):_property({"justify":int(key)}),str(int(doc.entry.get("justify",-1))))

func _field(parent: Control, key: String, caption: String) -> void:
	var box := S.panel(parent,S.BG,7,2,6,S.EDGE)
	S.fill(box)
	var row := S.row(box,3)
	if key != "scale": S.label(row,caption,12,S.FAINT,true,true)
	var input := S.entry(row,"","",true)
	input.name = "Value_" + key
	input.alignment = HORIZONTAL_ALIGNMENT_RIGHT
	input.custom_minimum_size = Vector2(24,28)
	input.tooltip_text = {"x":"水平偏移，向右为正","y":"垂直偏移，向下为正","scale":"等比缩放，最大不超过画布范围","width":"显示宽度","height":"显示高度","order":"数值大的同级控件优先显示并接收输入","opacity":"5 到 100","icon_scale":"20 到 200","value":"0 到 100","font_px":"0 使用主题字号，最大 160","rounding":"0 到 100，-1 恢复默认圆角"}[key]
	input.add_theme_stylebox_override("normal",S.box(S.CLEAR,3,S.CLEAR,4,1))
	input.add_theme_stylebox_override("focus",S.box(S.CLEAR,3,S.ACCENT,4,1))
	input.text_submitted.connect(func(_text): input.release_focus(); canvas.grab_focus())
	input.focus_exited.connect(_commit.bind(key))
	fields[key] = input
	if key=="scale": S.label(row,caption,12,S.FAINT)

func _layout() -> void:
	if not _ready_to_edit: return
	var wide:=size.x>=1130
	panel.visible = not _full and (wide or not _show_tree)
	tree_panel.visible=not _full and (wide or _show_tree)
	tree_toggle.visible=not wide and not _full
	tree_panel.custom_minimum_size.x=clampf(size.x*.15,196.,246.)
	panel.custom_minimum_size.x=clampf(size.x*.215,255.,315.)
	var roomy:=size.x>=990 or _full
	expand.text = ("展开面板" if _full else "收起面板") if roomy else ""
	expand.custom_minimum_size.x = 28
	readout.visible = roomy
	for id in schema.PAGES:
		tabs[id].text = schema.PAGES[id] if size.x>=1030 else schema.PAGES[id].left(2) if id==schema.HOME else schema.PAGES[id].right(2)
	state.visible = size.x>=1140
	for id in shortcut_buttons:
		var action:String="delete" if id=="delete_multi" else id
		if commands.items.has(action):shortcut_buttons[id].tooltip_text=commands.title(action)
	if commands.items.has("delete"):remove_btn.tooltip_text=commands.title("delete")+"\n内置图层可重新显示，自定义组件可撤销恢复。"
	var shortcut:=commands.shortcut("commands")
	blank_hint.text="也可以拖入图片    ·    %s 搜索命令"%shortcut
	command_btn.text="命令  "+shortcut if size.x>=1370 or (size.x>=1020 and schema.GROUP=="") else ""
	library.text="组件库" if size.x>=1250 else ""
	play_btn.text="试用" if size.x>=1200 else ""
	add_btn.text="新增" if size.x>=960 else ""
	add_btn.custom_minimum_size.x=30
	save_btn.text = "保存布局" if size.x >= 980 else ""
	for ctrl in [guide,snap]:
		ctrl.text=("辅助线" if ctrl==guide else "吸附") if roomy else ""
		ctrl.custom_minimum_size.x=28
	ui.resize_modal()
	if shade.visible: ui.position_menu()

func _toggle_style(b: Button, on: bool, icon: String) -> void:
	var color := S.ACCENT if on else S.SUB
	if icon: b.icon = S.ic(icon,color,16)
	b.add_theme_stylebox_override("normal",S.box(Color(S.ACCENT,.12) if on else S.CLEAR,5,S.CLEAR,8,2))
	b.add_theme_stylebox_override("hover",S.box(Color(S.ACCENT,.19) if on else S.HOVER,5,S.CLEAR,8,2))
	b.add_theme_color_override("font_hover_color",S.ACCENT if on else S.INK)
	for key in ["font_color","font_focus_color"]: b.add_theme_color_override(key,color)

func _toggle_guides() -> void:
	canvas.guides = not canvas.guides
	_toggle_style(guide,canvas.guides,"grid")
	canvas.ink.queue_redraw()

func _toggle_snap() -> void:
	canvas.snapping = not canvas.snapping
	_toggle_style(snap,canvas.snapping,"target")

func _toggle_full() -> void:
	_full = not _full
	_layout()

func _zoom(delta: float) -> void:
	canvas.zoom_at(delta)

func _toggle_debug() -> void:
	if doc.screen != schema.HOME or Geometry.locked(doc.data[doc.screen],schema.SHORTCUT): return
	finish_edit()
	doc.select(schema.HOME,schema.SHORTCUT)
	canvas.chosen.clear()
	doc.set_values({"visible":not doc.entry.visible})
	_changed()
	if panel.visible: scroller.ensure_control_visible(rows[schema.SHORTCUT])
	if doc.entry.visible:
		canvas.reveal()
		_notify("控件已恢复，可在画布上拖动调整")

func show_page(id: String) -> void:
	if id == schema.GROUP: id = _journal_page
	if id == doc.screen: return
	finish_edit()
	doc.selection.clear()
	doc.select(id,_selected_by_page.get(id,""))
	_refresh()

func _rebuild() -> void:
	_screen = doc.screen
	commands.refresh()
	_highlight = ""
	canvas.reset_zoom()
	journal_bar.visible = schema.SUBPAGES.has(_screen)
	debug_toggle.visible = _screen == schema.HOME and schema.SHORTCUT!=""
	if journal_bar.visible: _journal_page = _screen
	var current:String = schema.GROUP if journal_bar.visible else _screen
	for id in tabs:
		_toggle_style(tabs[id],id==current,schema.PAGE_ICONS[id])
	for id in journal_tabs:
		_toggle_style(journal_tabs[id],id==_screen,"")
	canvas.chosen=doc.selection.duplicate()
	_build_rows()

func _build_rows()->void:
	S.clear(layers)
	rows.clear()
	markers.clear()
	_branches.clear()
	_row_state.clear()
	_names=schema.layers(_screen,doc.data[_screen])
	var page:Dictionary=doc.data[_screen]
	var children:={}
	for id in _names:children.get_or_add(Geometry.container(page,id),[]).append(id)
	var pending:Array=children.get("",[]).duplicate()
	pending.reverse()
	var ordered:={}
	while not pending.is_empty():
		var part:String=pending.pop_back()
		ordered[part]=_names[part]
		if children.has(part):
			children[part].reverse()
			pending.append_array(children[part])
	_names=ordered
	count_label.text="图层  ·  %d"%_names.size()
	for id in _names:
		var parent:=Geometry.container(doc.data[doc.screen],id)
		if parent!="":_branches[parent]=true
	for id in _names:
		var parent:=Geometry.container(doc.data[doc.screen],id)
		var row:=S.row(layers,2)
		if parent!="":S.gap(row,mini(70,Geometry.lineage(page,id).size()*15),1)
		if _branches.has(id):
			var fold:=S.btn(row,"","down",_fold.bind(id),"展开子控件","quiet",S.FAINT,21)
			_branches[id]=fold
			if not _folded.has(_screen+id):_folded[_screen+id]=false
		var glyph:String={"frame":"grid","button":"bolt","label":"edit","panel":"box","image":"library","progress":"phase","slider":"drag","check":"check","input":"menu"}.get(doc.data[_screen][id].get("kind",""),"box" if parent else "brand")
		var b:=S.btn(row,_names[id],glyph,_row_pick.bind(id),_names[id]+"    "+id,"ink",S.SUB,30)
		S.fill(b)
		b.alignment=HORIZONTAL_ALIGNMENT_LEFT
		b.clip_text=true
		b.name="Layer_"+id
		hierarchy.attach(b,id)
		var marker:=S.label(row,"",11,S.FAINT,false,true)
		rows[id]=b
		markers[id]=marker
	_filter_rows(search.text)
	scroller.scroll_vertical=0
	_highlight=""

func _filter_rows(value:String)->void:
	var needle:=value.strip_edges().to_lower()
	for id in _branches:
		_branches[id].icon=S.ic("right" if _folded[_screen+id] else "down",S.FAINT,13)
	var page:Dictionary=doc.data[doc.screen]
	for id in rows:
		var show_row:bool=needle=="" or (_names[id]+" "+id).to_lower().contains(needle)
		for parent in Geometry.lineage(page,id):
			if needle=="" and _folded.get(_screen+parent,false):
				show_row=false
				break
			if needle!="" and _names.get(parent,"").to_lower().contains(needle):show_row=true
		rows[id].get_parent().visible=show_row

func _fold(id:String)->void:
	_folded[_screen+id]=not _folded[_screen+id]
	_filter_rows(search.text)

func _fold_all()->void:
	var collapse:=false
	for id in _branches:
		if not _folded[_screen+id]:collapse=true
	for id in _branches:_folded[_screen+id]=collapse
	_filter_rows(search.text)

func _toggle_layers()->void:
	_show_tree=not _show_tree
	_layout()
	if tree_panel.visible:search.grab_focus()

func _row_pick(id:String)->void:
	if Input.is_key_pressed(KEY_SHIFT) or Input.is_key_pressed(KEY_CTRL):_extend(id)
	else:_pick(id,true)

func _refresh() -> void:
	inspector.reset_preview()
	if _screen != doc.screen:
		search.text=""
		_rebuild()
	var selected:=doc.selected
	blank.visible=doc.data[doc.screen].is_empty()
	var page:Dictionary=doc.data[doc.screen]
	if _names.size()!=page.size() or not page.has_all(_names.keys()):_build_rows()
	for id in canvas.chosen.keys():
		if not page.has(id):canvas.chosen.erase(id)
	if not canvas.chosen.has(selected):
		canvas.chosen.clear()
		if selected!="":canvas.chosen[selected]=true
	doc.selection=canvas.chosen.duplicate()
	canvas.present(doc.screen,doc.data,selected)
	_base=canvas.preview.rest
	_unit=canvas.bounds.size/Geometry.SIZE
	if selected!="":_selected_by_page[doc.screen]=selected
	var shown:=canvas.regions.has(selected)
	_locked=Geometry.locked(page,selected)
	var editable:=shown and not _locked
	var row:=doc.entry
	var multi:=canvas.chosen.size()>1
	selected_label.text="已选 %d 项"%canvas.chosen.size() if multi else canvas.labels.get(selected,"未选择控件")
	var room:Vector2=canvas.bounds.size/(_base[selected].size*Vector2(row.get("sx",1.),row.get("sy",1.))).max(Vector2.ONE) if _base.has(selected) else Vector2.ONE
	var limit:=floori(minf(5.,minf(room.x,room.y))*100.+.001)
	slider.set_block_signals(true)
	slider.max_value=maxf(15,limit)
	slider.set_block_signals(false)
	scale_hint.text="已锁定" if _locked else ("未显示" if not shown else "上限 %d%%"%limit if limit<500 else "")
	for key in fields:
		fields[key].editable=editable
		if not fields[key].has_focus():_field_value(key)
	for button in align_buttons:button.disabled=not editable
	align_label.text="对齐选区" if multi else "对齐画布"
	for b in spacing:b.visible=canvas.chosen.size()>=3
	slider.editable=editable
	slider.set_value_no_signal(float(row.scale)*100.)
	eye.text="隐藏" if row.get("visible",true) else "显示"
	lock_btn.text="解锁" if row.get("locked",false) else "锁定"
	eye.disabled=selected=="" or _locked
	lock_btn.disabled=selected=="" or Geometry.locked(page,Geometry.container(doc.data[doc.screen],selected))
	var anchor:=int(row.get("anchor",-1))
	anchor_btn.text=ANCHORS[anchor] if anchor>=0 else "自动布局"
	anchor_btn.disabled=not editable
	color_pick.color=Color(row.get("tint","ffffff"))
	color_pick.disabled=not editable
	var caps:Array=schema.capabilities(doc.screen,selected)
	var kind:String=row.get("kind","")
	icon_row.visible="icon" in caps or kind in ["image","button"]
	icon_btn.disabled=not editable
	var icon:String=row.get("icon","")
	icon_btn.text="选择图标" if icon=="" else schema.ICONS.get(icon,icon.get_file())
	symbol_row.visible="icon_scale" in caps or kind=="button"
	badge.visible="badge" in caps
	_toggle_style(badge,row.get("badge",true),"check")
	custom_box.visible=Geometry.is_custom(selected)
	if custom_box.visible:
		if not content.has_focus():content.text=row.text
		content.editable=editable
		action_btn.visible=kind=="button" and not schema.ACTIONS.is_empty()
		action_btn.text=schema.ACTIONS.get(row.get("action",""),"动作")
		action_name.visible=kind=="button" and schema.ACTIONS.is_empty()
		if not action_name.has_focus():action_name.text=row.get("action","")
		value_row.visible=kind in ["slider","progress"]
		ink_row.visible=kind in ["label","button","input","check"]
		fill_row.visible=kind in ["button","panel"]
		state_row.visible=kind=="button"
		alignment.disabled=not editable
		alignment.text=JUSTIFY[str(int(row.get("justify",-1)))]
		action_name.editable=editable
		action_btn.disabled=not editable
		for key in swatches:
			var fallback:String={"edge":"08101b" if kind=="label" else "60bfb8","bar_fill":"57d6bf","bar_base":"203444"}.get(key,K.PANEL if kind=="panel" and key=="fill" else K.COLORS.get(key,"ffffff"))
			swatches[key].color=Color(row.get(key,fallback))
			swatches[key].disabled=not editable
	var renamed:=false
	for id in rows:
		var info:Dictionary=page[id]
		var current:=canvas.chosen.has(id)
		var msg:="隐藏" if not info.get("visible",true) else ("锁定" if info.get("locked",false) else ("•" if info!=Geometry.BASE and not Geometry.is_custom(id) and info!=schema.initial(doc.screen,id) else ""))
		if _row_state.get(id)==[current,msg,canvas.labels[id]]:continue
		_row_state[id]=[current,msg,canvas.labels[id]]
		var b:Button=rows[id]
		b.text=canvas.labels[id]
		if _names[id]!=b.text:
			_names[id]=b.text
			b.tooltip_text=b.text+"    "+id
			renamed=true
		b.add_theme_stylebox_override("normal",S.box(Color(S.ACCENT,.115) if current else S.CLEAR,5,S.CLEAR,8,2))
		b.add_theme_color_override("font_color",S.ACCENT if current else S.SUB)
		markers[id].text=msg
		markers[id].add_theme_color_override("font_color",S.ACCENT if current else S.GOLD)
	if renamed:_filter_rows(search.text)
	inspector.refresh(row,selected,editable)
	_highlight=selected
	_buttons()
	_status()

func _field_value(key:String)->void:
	if key in ["width","height"]:
		var area:Rect2=canvas.regions.get(doc.selected,Rect2())
		fields[key].text=str(roundi(area.size[0 if key=="width" else 1]))
		return
	var factor:=100 if key in ["scale","opacity","icon_scale"] else 1
	fields[key].text=str(roundi(doc.entry.get(key,Geometry.OPTIONAL.get(key,50))*factor))

func _buttons() -> void:
	var external := not doc.read_error.is_empty()
	state.text = "读取失败" if external else "未保存" if doc.dirty else "已保存"
	state.add_theme_color_override("font_color",S.RED if external else S.GOLD if doc.dirty else S.FAINT)
	undo.disabled = doc.history.is_empty()
	redo.disabled = doc.future.is_empty()
	remove_btn.disabled=doc.selected=="" or _locked or (canvas.chosen.size()==1 and not Geometry.is_custom(doc.selected) and not doc.entry.get("visible",true))
	reset_btn.disabled = doc.selected=="" or _locked or doc.entry == schema.initial(doc.screen,doc.selected)
	save_btn.disabled = external
	save_btn.tooltip_text = doc.read_error if external else SAVE_HINT+"   "+commands.shortcut("save")

	if debug_toggle.visible:
		debug_toggle.disabled=Geometry.locked(doc.data[doc.screen],schema.SHORTCUT)
		var shown: bool = doc.data[schema.HOME][schema.SHORTCUT].visible
		var title:String=schema.layers(schema.HOME)[schema.SHORTCUT]
		var caption:=("隐藏" if shown else "恢复")+title
		if debug_toggle.text == caption: return
		debug_toggle.text = caption
		debug_toggle.tooltip_text=caption+"，保留位置与缩放"
		_toggle_style(debug_toggle,not shown,"minus" if shown else "plus")

func _pick(id: String, from_panel := false) -> void:
	if id.is_empty() or not doc.data[doc.screen].has(id): return
	finish_edit()
	if from_panel or not canvas.chosen.has(id):canvas.chosen.clear()
	canvas.chosen[id]=true
	doc.select(doc.screen,id)
	if from_panel and _show_tree:
		_show_tree=false
		_layout()
	var unfold:=false
	for parent in Geometry.lineage(doc.data[doc.screen],id):
		if _folded.get(_screen+parent,false):
			_folded[_screen+parent]=false
			unfold=true
	if unfold:_filter_rows(search.text)
	if not canvas.guides: _toggle_guides()
	_refresh()
	_start = _visible_offsets()
	_start.original = doc.entry
	_starts=_offsets()
	if from_panel: canvas.reveal()
	if tree_panel.visible:scroller.ensure_control_visible(rows[id])
	canvas.grab_focus()

func _visible_offsets() -> Dictionary:
	# A scaled component can be clamped against the frame. Start at its visible
	# centre to move it immediately when the drag goes back into the canvas.
	var id := doc.selected
	var result := doc.entry.duplicate()
	if not canvas.regions.has(id): return result
	var offset: Vector2 = (canvas.regions[id].get_center()-_origin(id)) / _unit
	if absf(offset.x-result.x)>1.: result.x = roundf(offset.x)
	if absf(offset.y-result.y)>1.: result.y = roundf(offset.y)
	return result

func _drag(delta: Vector2) -> void:
	if canvas.chosen.size()>1:
		_move_many(_starts,delta,"gesture")
		return
	var by := (delta / _unit).round()
	_apply({"x":_start.x+by.x if by.x else _start.original.x,"y":_start.y+by.y if by.y else _start.original.y},"gesture")

func _resize_part(amount: float) -> void:
	_apply({"scale":_start.scale*amount},"gesture")

func align_part(index: int) -> void:
	finish_edit()
	if not canvas.regions.has(doc.selected) or _locked:return
	if canvas.chosen.size()>1:
		_group_align(0 if index<3 else 1,index%3)
		return
	var rect: Rect2 = canvas.regions[doc.selected]
	var axis := 0 if index < 3 else 1
	var bounds := canvas.bounds
	var coord: float = [bounds.position[axis]+rect.size[axis]*.5,bounds.get_center()[axis],bounds.end[axis]-rect.size[axis]*.5][index%3]
	var values := {}
	values["x" if axis==0 else "y"] = (coord-_origin(doc.selected)[axis])/_unit[axis]
	_apply(values)

func _apply(values: Dictionary, key := "") -> void:
	var id := doc.selected
	if not canvas.regions.has(id) or _locked:return
	if values.has("scale"):
		values.scale = clampf(roundf(values.scale*100.),slider.min_value,slider.max_value)/100.
	for dim in ["x","y"]:
		if not values.has(dim): continue
		if key == "gesture" and values[dim] == _start.original[dim]: continue
		var axis := 0 if dim == "x" else 1
		var origin: float = _origin(id)[axis]
		var half: float = canvas.regions[id].size[axis]*.5
		var low := floorf((canvas.bounds.position[axis]+half-origin)/_unit[axis])
		var high := ceilf((canvas.bounds.end[axis]-half-origin)/_unit[axis])
		values[dim] = clampf(roundf(values[dim]),low,high)
	var old := doc.entry
	doc.set_values(values,key)
	if old == doc.entry:
		for dim in values:
			if fields.has(dim):_field_value(dim)
		return
	_changed(key=="gesture")
	if key != "gesture": canvas.reveal()

func _commit(key: String) -> void:
	if not _ready_to_edit or _restoring or doc.selected=="" or _locked:return
	var raw: String = fields[key].text.strip_edges().trim_suffix("%")
	if not S.valid_number(raw):
		_field_value(key)
		_notify("请输入有效数字，已恢复上次的值",S.GOLD)
		return
	var value:=raw.to_float()/(100. if key in ["scale","icon_scale","opacity"] else 1.)
	if key in ["width","height"]:
		var axis:=0 if key=="width" else 1
		if not canvas.regions.has(doc.selected):return
		var rect:Rect2=canvas.regions[doc.selected]
		if roundi(rect.size[axis])==roundi(value):return
		_set_extent(axis,value)
		return
	if key in ["icon_scale","opacity","order","value","font_px","rounding"]:
		var limits:Vector2={"icon_scale":Vector2(.2,2.),"opacity":Vector2(.05,1.),"order":Vector2(-100,100),"value":Vector2(0,100),"font_px":Vector2(0,160),"rounding":Vector2(-1,100)}[key]
		value=clampf(value,limits.x,limits.y)
		if key in ["order","value","font_px","rounding"]:value=roundf(value)
		if not is_equal_approx(value,doc.entry.get(key,Geometry.OPTIONAL.get(key,50))):_property({key:value})
		else:_field_value(key)
		return
	if is_equal_approx(value,doc.entry[key]): return
	var values := {}
	values[key] = value
	_apply(values)

func finish_edit() -> void:
	if not _ready_to_edit: return
	var focus:=get_viewport().gui_get_focus_owner()
	if (focus is LineEdit or focus is TextEdit) and is_ancestor_of(focus):focus.release_focus()
	canvas.finish()
	_finish_gesture()

func _finish_gesture() -> void:
	doc.end_gesture()
	if _partial:
		_partial=false
		_refresh()
	else:_buttons()

func _reset() -> void:
	finish_edit()
	doc.reset(false)
	_changed()
	canvas.reveal()

func _reset_page() -> void:
	finish_edit()
	doc.reset(true)
	_changed()
	canvas.reset_zoom()
	_notify("当前页面已复位，可撤销")

func step(forward: bool) -> void:
	finish_edit()
	var previous:Dictionary=doc.data[doc.screen]
	doc.step(forward)
	var page:Dictionary=doc.data[doc.screen]
	if _screen==doc.screen and previous.size()==page.size():
		if previous.keys()!=page.keys():_build_rows()
		else:
			for id in page:
				if page[id].get("frame")!=previous[id].get("frame"):_build_rows();break
	canvas.chosen=doc.selection.duplicate()
	_changed()
	canvas.reveal()
	if tree_panel.visible and rows.has(doc.selected):scroller.ensure_control_visible(rows[doc.selected])

func _changed(geometry_only:=false) -> void:
	draft_timer.start(.75)
	if geometry_only and canvas.preview.has_method("move_layers"):
		# No rebuilding the layer tree, hit index or unrelated Controls between
		# pointer samples. Resolve the final selection once on release.
		canvas.preview.move_layers(canvas.chosen,canvas.regions)
		for key in ["x","y","width","height","scale"]:_field_value(key)
		slider.set_value_no_signal(doc.entry.scale*100.)
		if not _partial:_buttons()
		_partial=true
		canvas.ink.queue_redraw()
		return
	_partial=false
	_refresh()

func _activate() -> void:
	if not _ready_to_edit: return
	if not is_visible_in_tree():
		_exit_test()
		finish_edit()
		if doc.dirty: autosave()
		return
	if not doc.dirty and not modal.visible and doc.fingerprint() != doc.disk_hash:
		_reload()
	_focus_screen.call_deferred()

func _focus_screen()->void:
	# The main-screen TabBar keeps focus until the end of the editor switch.
	# Do not take keyboard input away from a text field or another dock.
	if not is_visible_in_tree() or modal.visible or shade.visible or _tester:return
	var current:=get_viewport().gui_get_focus_owner()
	if current==null or current is TabBar:canvas.grab_focus()

func save(force := false) -> void:
	finish_edit()
	var error := doc.save(force)
	if error == "conflict":
		ui.confirm("布局文件已在外部修改","覆盖会替换磁盘上的布局。要使用外部版本，请取消后在更多菜单中选择重新加载。","覆盖并保存",save.bind(true),true)
		return
	if not error.is_empty():
		_notify(error,S.RED)
		return
	_buttons()
	_notify("全部页面布局已保存")

func _reload() -> void:
	finish_edit()
	var old := doc.draft
	if not doc.open(start_path):
		_notify(doc.read_error,S.RED)
		_buttons()
		return
	doc.discard(old)
	_screen = ""
	_refresh()
	_notify("已载入项目布局")

func _request_reload() -> void:
	finish_edit()
	if doc.dirty:
		ui.confirm("重新加载布局","放弃未保存的布局修改与撤销记录，重新读取项目文件？","重新加载",_reload,true)
	else: _reload()

func _more() -> void:
	var entries := [["当前页面复位","repeat",_reset_page],["重新加载布局","drop",_request_reload],["快捷键","help",_shortcuts]]
	if schema.GROUP=="":
		entries.push_front(["导出场景…","upload",_file.bind("scene")])
		entries.push_front(["另存为…","copy",_file.bind("save")])
		entries.push_front(["新建布局","plus",_file.bind("new")])
		entries.push_front(["打开布局…","library",_file.bind("open")])
	if doc.previous_draft() != "": entries.append(["恢复本机草稿","undo",_offer_draft])
	ui.actions(entries,tools)

func _offer_draft() -> void:
	var old := doc.previous_draft()
	if old.is_empty(): return
	ui.confirm("发现未保存的界面布局","恢复后可撤销回当前项目版本。","恢复草稿",func():
		if doc.recover(old):
			_changed()
			_notify("已恢复本机草稿")
		else: _notify("草稿无法读取，已保留原文件",S.RED))
	ui.footer.move_child(S.btn(ui.footer,"丢弃草稿","trash",func():
		ui.confirm("丢弃草稿","确定要删除本机界面布局草稿？","丢弃",doc.discard.bind(old),true),"","ink",S.RED),0)

func autosave() -> void:
	if doc.autosave() != OK: _notify("本机草稿写入失败，请保存布局",S.RED)

func _exit_tree() -> void:
	doc.dispose()

func _status() -> void:
	if not doc.read_error.is_empty():
		_notify(doc.read_error,S.RED,false)
		return
	if doc.selected=="":
		_notify("点击「新增」创建组件，也可以从项目文件面板拖入贴图",S.SUB,false)
		return
	if not canvas.regions.has(doc.selected):
		if not doc.entry.get("visible",true):
			_notify("控件已隐藏，可在属性中点击「显示」恢复",S.GOLD,false)
		else: _notify("当前组件暂时无法预览",S.GOLD,false)
		return
	for id in canvas.regions:
		if id==doc.selected or Geometry.container(doc.data[doc.screen],id)==doc.selected or Geometry.container(doc.data[doc.screen],doc.selected)==id:continue
		var a:String=doc.entry.get("kind","")
		var b:String=doc.data[doc.screen][id].get("kind","")
		if a in ["panel","frame"] or b in ["panel","frame"]:continue
		var overlap: Rect2 = canvas.regions[doc.selected].intersection(canvas.regions[id])
		if minf(overlap.size.x,overlap.size.y) >= 3.:
			_notify("「%s」与「%s」重叠，可能遮挡内容或操作" % [canvas.labels[doc.selected],canvas.labels[id]],S.GOLD,false)
			return
	_notify("拖动组件移动   ·   拖动角点缩放   ·   方向键微调   ·   滚轮缩放画布，中键平移",S.SUB,false)

func _notify(message: String, tone := S.ACCENT, timed := true) -> void:
	note_timer.stop()
	note.text = message
	note.tooltip_text = message
	note.add_theme_color_override("font_color",tone)
	if timed: note_timer.start(3.)

func _shortcuts() -> void:
	commands.help()

func _input(e: InputEvent) -> void:
	if not _ready_to_edit or not is_visible_in_tree() or not e is InputEventKey or not e.pressed: return
	if _tester:
		if e.keycode==KEY_ESCAPE or commands.is_preview(e):
			_exit_test()
			get_viewport().set_input_as_handled()
		return
	var focus := get_viewport().gui_get_focus_owner()
	var holder := get_parent()
	if focus and focus != self and not is_ancestor_of(focus) and holder and not holder.is_ancestor_of(focus): return
	if modal.visible or shade.visible:
		if not commands.capture(e) and (e.echo or not ui.handle(e)):return
	elif focus==search and not e.is_command_or_control_pressed() and not e.alt_pressed and e.keycode in [KEY_UP,KEY_DOWN,KEY_ENTER,KEY_KP_ENTER,KEY_ESCAPE]:
		_search_key(e.keycode)
	elif focus is LineEdit or focus is TextEdit:
		if commands.field_shortcut(e):
			if not commands.handle(e,focus):return
		elif e.keycode==KEY_ESCAPE:
			_restoring=true
			focus.release_focus()
			_restoring=false
			_refresh()
			canvas.grab_focus()
		else:return
	elif not e.alt_pressed and not e.is_command_or_control_pressed() and e.keycode in [KEY_LEFT,KEY_RIGHT,KEY_UP,KEY_DOWN]:
		if focus is Range or not canvas.regions.has(doc.selected) or _locked:return
		var distance := 10 if e.shift_pressed else 1
		var delta := Vector2(int(e.keycode==KEY_RIGHT)-int(e.keycode==KEY_LEFT),int(e.keycode==KEY_DOWN)-int(e.keycode==KEY_UP))*distance
		var base := _visible_offsets()
		if canvas.chosen.size()>1:_move_many(_offsets(),delta*_unit,"nudge")
		elif delta.x: _apply({"x":base.x+delta.x},"nudge")
		else: _apply({"y":base.y+delta.y},"nudge")
	elif not commands.handle(e,focus):return
	get_viewport().set_input_as_handled()

func _origin(id:String)->Vector2:
	var index:=int(doc.data[doc.screen][id].get("anchor",-1))
	if index>=0:return canvas.bounds.position+Geometry.pin(index)*canvas.bounds.size
	return _base[id].get_center()

func _resolution_menu()->void:
	var options:={}
	for key in SIZES:options[key]=key
	ui.choices(resolution,options,_resolution,resolution.text)

func _resolution(key:String)->void:
	finish_edit()
	resolution.text=key
	canvas.set_resolution(SIZES[key])
	_refresh()

func _anchor_menu()->void:
	var opts:={"-1":"自动布局"}
	for i in 9:opts[str(i)]=ANCHORS[i]
	ui.choices(anchor_btn,opts,_pin,str(int(doc.entry.get("anchor",-1))))

func _pin(key:String)->void:
	if not canvas.regions.has(doc.selected) or _locked:return
	var index:=int(key)
	var point:Vector2=canvas.bounds.position+canvas.bounds.size*Geometry.pin(index) if index>=0 else _base[doc.selected].get_center()
	var by:Vector2=(canvas.regions[doc.selected].get_center()-point)/_unit
	doc.set_values({"anchor":index,"x":by.x,"y":by.y})
	_changed()

func _stretch(axis:int,ratio:float)->void:
	var dim:String="sx" if axis==0 else "sy"
	var natural:Vector2=_base[doc.selected].size
	_set_extent(axis,natural[axis]*_start.scale*_start.get(dim,1.)*ratio,"gesture")

func _set_extent(axis:int,value:float,key:="")->void:
	if _locked or not _base.has(doc.selected):return
	var base:float=_base[doc.selected].size[axis]*doc.entry.scale
	var prop:="sx" if axis==0 else "sy"
	var ratio:=clampf(clampf(value,4.,canvas.bounds.size[axis])/maxf(.001,base),.05,20.)
	_property({prop:ratio},key)

func _extend(id:String)->void:
	if not canvas.regions.has(id) or Geometry.locked(doc.data[doc.screen],id):return
	finish_edit()
	if canvas.chosen.has(id):
		if canvas.chosen.size()==1:
			_clear_selection()
			return
		canvas.chosen.erase(id)
		doc.select(doc.screen,canvas.chosen.keys().back())
	else:
		for part in canvas.chosen.keys():
			if Geometry.is_ancestor(doc.data[doc.screen],id,part) or Geometry.is_ancestor(doc.data[doc.screen],part,id) or not canvas.regions.has(part) or Geometry.locked(doc.data[doc.screen],part):
				canvas.chosen.erase(part)
		canvas.chosen[id]=true
		doc.select(doc.screen,id)
	_refresh()
	canvas.grab_focus()

func _offsets()->Dictionary:
	var result:={}
	for id in canvas.chosen:
		if not canvas.regions.has(id) or Geometry.locked(doc.data[doc.screen],id):continue
		var rect:Rect2=canvas.regions[id]
		result[id]={"offset":((rect.get_center()-_origin(id))/_unit).round(),"box":rect}
	return result

func _move_many(inputs:Dictionary,amount:Vector2,key:String)->void:
	var delta:=amount
	var batch:={}
	for row in inputs.values():
		delta=delta.clamp(canvas.bounds.position-row.box.position,canvas.bounds.end-row.box.end)
	for id in inputs:
		var position:Vector2=inputs[id].offset+(delta/_unit).round()
		batch[id]={"x":position.x,"y":position.y}
	doc.apply_many(batch,key)
	_changed(key=="gesture")

func _match_size(axis:int)->void:
	finish_edit()
	var count:=canvas.chosen.size()
	if count<2 or not canvas.regions.has(doc.selected):
		_notify("选择多个组件，最后选中的一项作为基准",S.GOLD)
		return
	var edits:={}
	var page:Dictionary=doc.data[doc.screen]
	var size_px:Vector2=canvas.regions[doc.selected].size
	for id in canvas.chosen:
		if not _base.has(id) or not canvas.regions.has(id) or Geometry.locked(page,id):
			_notify("请先显示并解锁所选图层",S.GOLD)
			return
		if id==doc.selected:continue
		var row:Dictionary=page[id]
		var natural:Vector2=_base[id].size*row.scale
		var ratio:=size_px/natural
		edits[id]={}
		for i in 2:
			if axis!=2 and i!=axis:continue
			if not is_finite(ratio[i]) or ratio[i]<.05 or ratio[i]>20.:
				_notify("目标尺寸超过允许的缩放范围，选区已保持原样",S.GOLD)
				return
			edits[id]["sx" if i==0 else "sy"]=float(ratio[i])
	doc.apply_many(edits)
	_changed()
	canvas.grab_focus()
	_notify("已匹配 %d 个组件的尺寸"%edits.size())

func _group_align(axis:int,mode:int)->void:
	finish_edit()
	if canvas.chosen.size()<(3 if mode==3 else 2) or _offsets().size()!=canvas.chosen.size():
		_notify("等距分布需要至少三个可见且未锁定的图层" if mode==3 else "请选择多个可见且未锁定的图层",S.GOLD)
		return
	var by:Dictionary=canvas.engine.arrange(canvas.chosen,axis,mode)
	var batch:={}
	for id in by:
		var coord:float=(canvas.regions[id].get_center()[axis]+by[id]-_origin(id)[axis])/_unit[axis]
		batch[id]={("x" if axis==0 else "y"):roundf(coord)}
	doc.apply_many(batch)
	_changed()

func _property(props:Dictionary,key:="")->void:
	if doc.selected=="" or _locked:return
	doc.set_values(props,key)
	_changed(key=="gesture")

func _toggle_visible()->void:
	_batch_flag("hide")

func _toggle_lock()->void:
	_batch_flag("lock")

func _toggle_badge()->void:
	_property({"badge":not doc.entry.get("badge",true)})

func _order(by:int)->void:
	_stack_selection("up" if by>0 else "down")

func _commit_content()->void:
	if _restoring or not Geometry.is_custom(doc.selected) or doc.entry.text==content.text:return
	_property({"text":content.text})

func _commit_action()->void:
	if _restoring or not action_name.visible or not Geometry.is_custom(doc.selected):return
	var key:=action_name.text.strip_edges()
	_property({"action":key if key else doc.selected})

func _actions()->void:
	ui.choices(action_btn,schema.ACTIONS,func(key):_property({"action":key}),doc.entry.action)

func _add_menu()->void:
	finish_edit()
	var entries:=[]
	var kinds:Dictionary=schema.kinds(doc.screen)
	for key in kinds:
		entries.append([kinds[key],{"label":"edit","image":"box","panel":"grid","button":"bolt","check":"check","slider":"inspect","progress":"phase","input":"menu"}[key],_add.bind(key)])
	ui.actions(entries,add_btn)

func _add(kind:String,source:Dictionary={},at_drop:=false)->void:
	finish_edit()
	var id:=doc.create(kind,source,at_drop)
	if id.is_empty():
		_notify("当前页面已达到图层上限",S.GOLD)
		return
	canvas.chosen.clear()
	_changed()
	_pick(id,true)
	inspector.select_tab(0)
	if kind=="image" and source.is_empty() and schema.ICONS.is_empty():_icons()

func _duplicate()->void:
	finish_edit()
	var selected:=canvas.chosen.duplicate()
	var mapping:=doc.duplicate_set(selected)
	if mapping.is_empty():_notify("仅可复制未锁定的自定义组件，请检查图层数量和锁定状态",S.GOLD);return
	canvas.chosen.clear()
	for id in selected:canvas.chosen[mapping[id]]=true
	_changed()
	canvas.reveal()

func _remove()->void:
	finish_edit()
	if doc.selected=="":
		_notify("先在画布或图层列表中选择组件",S.GOLD)
		return
	var builtin:={}
	var page:Dictionary=doc.data[doc.screen]
	var count:=page.size()
	var hidden_count:=0
	for id in canvas.chosen:
		if not Geometry.is_custom(id):
			builtin[id]=true
			if page[id].get("visible",true):hidden_count+=1
	if not doc.remove(canvas.chosen):
		var hidden:=not _locked and hidden_count==0 and builtin.size()==canvas.chosen.size()
		_notify("已从画布移除，在图层中点「显示」即可恢复" if hidden else "请先解锁选中的图层及组内成员",S.GOLD)
		return
	canvas.chosen=builtin.duplicate()
	_changed()
	canvas.grab_focus()
	var parts:=PackedStringArray()
	if count>page.size():parts.append("删除 %d 个组件"%(count-page.size()))
	if hidden_count:parts.append("隐藏 %d 个内置图层，保留原动作"%hidden_count)
	_notify("已"+"，".join(parts)+"    ·    "+commands.shortcut("undo")+" 撤销")

func _copy()->void:
	if doc.selected=="":return
	_clipboard.clear()
	for key in ["surface","scale","sx","sy","opacity","icon","badge","icon_scale","tint","font_px","justify","rounding","ink","fill","hover_fill","down_fill","shadow","edge","line","fit","outline","bar_fill","bar_base","percent","paint"]:
		_clipboard[key]=doc.entry.get(key,Geometry.OPTIONAL.get(key,1.))
	_notify("已复制尺寸比例和外观")

func _paste()->void:
	if _clipboard.is_empty():return
	var changes:={}
	for id in canvas.chosen:
		if Geometry.locked(doc.data[doc.screen],id):continue
		var style:=_clipboard.duplicate()
		if not Geometry.is_custom(id):
			var caps:Array=schema.capabilities(doc.screen,id)
			for key in ["icon","icon_scale","badge","font_px","justify","rounding","ink","fill","hover_fill","down_fill","shadow","edge","line","fit","outline","bar_fill","bar_base","percent","paint"]:
				if key not in caps:style.erase(key)
		changes[id]=style
	doc.apply_many(changes)
	_changed()

func _drop_art(id:String,path:String,point:Vector2)->void:
	if not schema.valid_art(path):return
	if id!="":
		_pick(id,true)
		if icon_row.visible:
			_property({"icon":path})
			return
	var offset:Vector2=((point-canvas.bounds.get_center())/_unit).round()
	_add("image",{"kind":"image","x":offset.x,"y":offset.y,"scale":1.,"text":path.get_file().left(128),"icon":path},true)

func _icons()->void:
	if _locked:return
	var path:=LineEdit.new()
	ui.show("图标资源","box",550,505,"应用",func():
		var key:=path.text.strip_edges()
		if not schema.valid_art(key):ui.fail("请选择已导入项目的 PNG、WebP、JPG 或 SVG 图片");return
		ui.close()
		_property({"icon":key}))
	S.note(ui.body,"选择项目资源，或将图片从 Godot 文件系统直接拖到画布。清空路径可恢复默认图标。")
	var row:=S.row(ui.body,5)
	S.fill(path)
	row.add_child(path)
	path.placeholder_text="res:// …"
	path.text=doc.entry.get("icon","")
	path.clear_button_enabled=true
	S.btn(row,"浏览","search",_browse.bind(path),"选择项目内的图片","outline",S.ACCENT,32)
	var grid:=GridContainer.new()
	grid.columns=4
	grid.add_theme_constant_override("h_separation",8)
	grid.add_theme_constant_override("v_separation",8)
	ui.body.add_child(grid)
	for key in schema.ICONS:
		var b:=S.btn(grid,schema.ICONS[key],"",_choose_icon.bind(key),"","outline",S.SUB,64)
		b.icon=schema.art(key)
		b.expand_icon=true
		b.icon_alignment=HORIZONTAL_ALIGNMENT_CENTER
		b.vertical_icon_alignment=VERTICAL_ALIGNMENT_TOP
		b.add_theme_constant_override("icon_max_width",31)
		b.custom_minimum_size.x=110
	if schema.ICONS.is_empty():
		var image:=TextureRect.new()
		image.expand_mode=TextureRect.EXPAND_IGNORE_SIZE
		image.stretch_mode=TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		image.custom_minimum_size.y=170
		ui.body.add_child(image)
		path.text_changed.connect(func(value):image.texture=schema.art(value))
		image.texture=schema.art(path.text)

func _choose_icon(key:String)->void:
	ui.close()
	_property({"icon":key})

func _browse(field:LineEdit)->void:
	var dialog:=FileDialog.new()
	dialog.access=FileDialog.ACCESS_RESOURCES
	dialog.file_mode=FileDialog.FILE_MODE_OPEN_FILE
	dialog.filters=PackedStringArray(["*.png,*.webp,*.svg,*.jpg,*.jpeg ; 图片"])
	add_child(dialog)
	dialog.file_selected.connect(func(path):
		if is_instance_valid(field):field.text=path;field.text_changed.emit(path)
		dialog.queue_free())
	dialog.canceled.connect(dialog.queue_free)
	dialog.popup_centered_clamped(Vector2i(740,520))

func _file(mode:String)->void:
	finish_edit()
	if mode in ["open","new"] and doc.dirty:
		_notify("请先保存当前布局，或撤销未保存的修改",S.GOLD)
		return
	var picker:=FileDialog.new()
	picker.access=FileDialog.ACCESS_RESOURCES
	picker.file_mode=FileDialog.FILE_MODE_OPEN_FILE if mode in ["open","import"] else FileDialog.FILE_MODE_SAVE_FILE
	picker.filters=PackedStringArray(["*.tscn ; Godot 场景" if mode=="scene" else "*.json ; UI 布局"])
	add_child(picker)
	picker.file_selected.connect(func(path):
		picker.queue_free()
		_file_chosen(path,mode))
	picker.canceled.connect(picker.queue_free)
	picker.popup_centered_clamped(Vector2i(740,520))

func _file_chosen(path:String,mode:String)->void:
	if mode in ["import","fragment"]:
		if mode=="import":
			var result:Dictionary=schema.read(path)
			if result.error!="":_notify(result.error,S.RED);return
			_insert(result.data[doc.screen])
		else:
			if path==doc.path:_notify("请选择不同于当前布局的文件名",S.GOLD);return
			var rows:=doc.fragment(canvas.chosen)
			if rows.is_empty():_notify("请同时选择所属组合和所有联动目标",S.GOLD);return
			var problem:String=schema.save({doc.screen:rows},path)
			_notify(problem if problem!="" else "已保存布局片段",S.RED if problem!="" else S.ACCENT)
		return
	if mode=="scene":
		var error:=export_scene(path)
		_notify("已导出 "+path if error==OK else error_string(error),S.ACCENT if error==OK else S.RED)
		return
	if mode=="new" and FileAccess.file_exists(path):
		_notify("新建布局请使用新文件名",S.GOLD)
		return
	if mode in ["save","new"]:
		var error:String=schema.save(doc.data if mode=="save" else schema.defaults(),path)
		if error!="":_notify(error,S.RED);return
	if schema.read(path).error!="":
		_notify("该文件不是有效界面布局",S.RED)
		return
	doc.discard(doc.draft)
	start_path=path
	_reload()
	_offer_draft()

func export_scene(path:String)->Error:
	if schema.GROUP!="" or path.get_extension()!="tscn" or schema.validate(doc.data)!="":return ERR_INVALID_DATA
	var root:=preload("../runtime/view.gd").new()
	root.name="Interface"
	root.layout=doc.data.duplicate(true)
	# Godot's selected-scenes exporter can omit scripts used only via preload.
	root.runtime_dependencies.assign([Geometry,Geometry.Motion,Geometry.Reactions,Geometry.EventBus,Geometry.Keys,Geometry.Effects,Geometry.Surface,K,preload("../runtime/composition.gd"),preload("../runtime/design.gd")])
	for row in root.layout[schema.HOME].values():
		for resource in Geometry.Surface.dependencies(row.get("surface",{})):
			if resource not in root.surface_dependencies:root.surface_dependencies.append(resource)
		var key:String=row.get("icon","")
		if key.is_empty():continue
		var texture:Texture2D=schema.art(key)
		if not texture:
			root.free()
			return ERR_FILE_MISSING_DEPENDENCIES
		if texture not in root.image_dependencies:root.image_dependencies.append(texture)
	root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var scene:=PackedScene.new()
	var status:=scene.pack(root)
	root.free()
	if status!=OK:return status
	return ResourceSaver.save(scene,path)

func _box_select(ids:PackedStringArray,keep:bool)->void:
	var batch:=canvas.chosen.duplicate() if keep else {}
	var page:Dictionary=doc.data[doc.screen]
	for id in ids:batch[id]=true
	for key in batch.keys():
		if Geometry.locked(page,key) or not canvas.regions.has(key):batch.erase(key)
		for parent in Geometry.lineage(page,key):
			if batch.has(parent):batch.erase(key);break
	if batch.is_empty():return
	canvas.chosen=batch
	doc.select(doc.screen,batch.keys().back())
	_refresh()

func _group()->void:
	finish_edit()
	var pixel:=1.
	if canvas.preview.has_method("active_visuals"):
		var active=canvas.preview.active_visuals()
		for id in canvas.chosen:
			if active.nodes.has(id):
				var node:Control=active.nodes[id]
				pixel=(canvas.preview.get_global_transform().affine_inverse()*node.get_parent().get_global_transform()).get_scale().x
				break
	var id:=doc.wrap(canvas.chosen,canvas.regions,canvas.bounds,pixel)
	if id.is_empty():
		_notify("请选择同一层级至少两个未锁定的自定义组件。内置图层可多选对齐或移动。",S.GOLD)
		return
	_build_rows()
	_pick(id,true)
	draft_timer.start(.75)
	inspector.select_tab(0)
	_notify("已组合。可在属性面板选择横排、竖排或网格。")

func _unwrap()->void:
	finish_edit()
	var id:=doc.selected
	if doc.entry.get("kind")!="frame" or not canvas.regions.has(id):return
	var ratio:Vector2=canvas.regions[id].size/_base[id].size
	if not doc.unwrap(canvas.regions,canvas.bounds,ratio):
		_notify("请先显示并解锁所有成员，检查组合缩放范围",S.GOLD)
		return
	canvas.chosen.clear()
	_build_rows()
	_changed()

func _keyboard_context()->void:
	var where:=canvas.global_position+canvas.size*.5
	if canvas.regions.has(doc.selected):
		where=canvas.get_global_transform()*canvas._project(canvas.regions[doc.selected]).get_center()
	_context(doc.selected,where,true)

func _context(id:String,point:Vector2,keyboard:=false)->void:
	if id!="":_pick(id)
	var actions:=[]
	if id!="" and not _locked:
		actions.append("rename")
		if Geometry.is_custom(id):
			actions.append_array(["duplicate","copy","cut"])
		actions.append("copy_style")
		if not _clipboard.is_empty():actions.append("paste_style")
		if canvas.chosen.size()>1:actions.append("group")
		if doc.entry.get("kind")=="frame":actions.append("ungroup")
		actions.append_array(["hide","front","back"])
	if not transfer.payload.is_empty():actions.append_array(["paste","inplace"])
	if id!="":
		actions.append("lock")
		if not _locked:actions.append("delete")
	else:actions.append_array(["add","library","preview","fit"])
	actions.append("commands")
	commands.menu(actions,get_global_transform().affine_inverse()*point if keyboard else null)

func _commands()->void:
	commands.palette()

func _test_run()->void:
	finish_edit()
	if _tester:return
	var issue:String=schema.validate(doc.data)
	if issue!="":_notify(issue,S.RED);return
	inspector.reset_preview()
	_tester=preload("sandbox.gd").new()
	add_child(_tester)
	_tester.open(self)

func _exit_test()->void:
	if not _tester:return
	_tester.hide()
	_tester.queue_free()
	_tester=null
	canvas.grab_focus()

func _blank_canvas()->void:
	blank=CenterContainer.new()
	blank.mouse_filter=MOUSE_FILTER_IGNORE
	canvas.add_child(blank)
	blank.set_anchors_and_offsets_preset(PRESET_FULL_RECT)
	var card:=S.col(S.panel(blank,S.PANE,22,20,12,S.LINE),12)
	var head:=S.row(card,8)
	S.icon(head,"grid",S.ACCENT,22)
	S.label(head,"创建你的第一张界面",17,S.INK,true)
	S.label(card,"从组件开始，或用可交互的模板快速试做。",13,S.SUB)
	var start:=S.row(card,8)
	S.fill(S.btn(start,"浏览组件库","library",_library,"添加组件或组合模板","primary",S.ACCENT,36))
	S.fill(S.btn(start,"打开布局","drop",_file.bind("open"),"读取已有 JSON 文件","outline",S.SUB,36))
	S.line(card)
	blank_hint=S.label(card,"",12,S.FAINT)
	for item in blank.find_children("*","Control",true,false):
		if not item is BaseButton:item.mouse_filter=MOUSE_FILTER_IGNORE

func _library()->void:
	finish_edit()
	Library.gallery(self)

func _insert(rows:Dictionary)->void:
	finish_edit()
	var issue:=doc.insert(rows)
	if not issue.is_empty():_notify(issue,S.GOLD);return
	canvas.chosen.clear()
	_changed()
	_pick(doc.selected,true)
	inspector.select_tab(0)
	_notify("已插入 %d 个组件。点击「试用」体验联动。"%rows.size())

func _clear_selection()->void:
	finish_edit()
	canvas.chosen.clear()
	doc.selected=""
	_refresh()
	canvas.grab_focus()

func _select_all()->void:
	finish_edit()
	var page:Dictionary=doc.data[doc.screen]
	var ids:=PackedStringArray()
	for id in _names:
		if Geometry.container(page,id)=="" and canvas.regions.has(id) and not Geometry.locked(page,id):ids.append(id)
	if ids.is_empty():_clear_selection()
	else:_box_select(ids,false)
	canvas.grab_focus()

func _find_layers()->void:
	finish_edit()
	if _full:_toggle_full()
	if not tree_panel.visible:_toggle_layers()
	search.grab_focus()
	search.select_all()

func _search_key(code:Key)->void:
	if code==KEY_ESCAPE:
		search.clear()
		_filter_rows("")
		canvas.grab_focus()
		return
	var matches:=_listed_layers()
	if matches.is_empty():
		_notify("没有匹配的图层，请更换关键词",S.GOLD)
		return
	var current:=matches.find(doc.selected)
	var accept:=code in [KEY_ENTER,KEY_KP_ENTER]
	if current<0:current=matches.size()-1 if code==KEY_UP else 0
	elif not accept:current=posmod(current+(-1 if code==KEY_UP else 1),matches.size())
	var id:String=matches[current]
	if accept:
		search.clear()
		_filter_rows("")
		_pick(id,true)
		return
	# Let the user continue typing while previewing a match.
	canvas.chosen.clear()
	doc.select(doc.screen,id)
	_refresh()
	scroller.ensure_control_visible(rows[id])
	canvas.reveal()

func _listed_layers()->Array:
	var order:=[]
	for id in _names:
		if rows[id].get_parent().visible:order.append(id)
	return order

func _focus_field(field:LineEdit)->void:
	if not field.is_visible_in_tree() or not field.editable:return
	inspector.scroll.ensure_control_visible(field)
	field.grab_focus()
	field.select_all()

func _rename()->void:
	if doc.selected=="" or _locked or not canvas.regions.has(doc.selected):
		_notify("先选择一个可见且未锁定的图层",S.GOLD)
		return
	if _full:_toggle_full()
	inspector.select_tab(0)
	_focus_field.call_deferred(inspector.alias_name)

func _navigate(action:String)->void:
	var page:Dictionary=doc.data[doc.screen]
	if action=="parent":
		_pick(Geometry.container(page,doc.selected),true)
		return
	if action=="inside":
		for id in _names:
			if doc.selected!="" and Geometry.container(page,id)==doc.selected:
				_pick(id,true)
				return
		if Geometry.is_custom(doc.selected) and not _locked:
			if _full:_toggle_full()
			inspector.select_tab(0)
			_focus_field.call_deferred(content)
		return
	var order:=_listed_layers()
	if order.is_empty():return
	if action=="first" or action=="last":
		_pick(order.front() if action=="first" else order.back(),true)
		return
	var current:=order.find(doc.selected)
	if action=="previous" and current<0:current=0
	_pick(order[posmod(current+(1 if action=="next" else -1),order.size())],true)

func _batch_flag(action:String)->void:
	finish_edit()
	var page:Dictionary=doc.data[doc.screen]
	var all:=action in ["unlock","show"]
	var lock:=action in ["lock","unlock"]
	var key:="locked" if lock else "visible"
	var value:bool=not lock if all else not doc.entry.get(key,not lock)
	var edits:={}
	for id in (page if all else canvas.chosen):
		if action!="unlock" and Geometry.locked(page,Geometry.container(page,id) if lock else id):continue
		if page[id].get(key,not lock)!=value:edits[id]={key:value}
	if edits.is_empty():return
	doc.apply_many(edits)
	_changed()
	canvas.grab_focus()
	var verb:=("已锁定" if value else "已解锁") if lock else ("已显示" if value else "已隐藏")
	_notify("%s %d 个图层"%[verb,edits.size()])

func _stack_selection(action:String)->void:
	finish_edit()
	if canvas.chosen.is_empty():return
	var issue:=doc.stack(canvas.chosen,action)
	if issue!="":_notify(issue,S.GOLD);return
	_changed()
	canvas.grab_focus()

func _notification(what:int)->void:
	if what==NOTIFICATION_DRAG_END and _ready_to_edit:hierarchy.marker.hide()
