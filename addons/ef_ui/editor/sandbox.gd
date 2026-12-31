@tool
extends PanelContainer
const S:=preload("skin.gd")
const Layout:=preload("../runtime/geometry.gd")
var host
var preview
var stage:Control
var log:Label
var generic:=false
var layout:Dictionary
var page:String
var shield:Control
var converter:HBoxContainer
var channels:OptionButton
var input:LineEdit
var schema:={}
var engine=Layout.backend()
var visuals
var states:={}
var numeric:={}
var pulses:={}
var values:={}
var state_menu:OptionButton
var pulse_menu:OptionButton
var amount:LineEdit
var update_btn:Button
var toggle_btn:Button
var _pressed:=""
var _hovered:=""
var _focused:=""

func open(editor)->void:
	host=editor
	generic=host.schema.GROUP==""
	layout=host.doc.data.duplicate(true)
	page=host.doc.screen
	set_anchors_and_offsets_preset(PRESET_FULL_RECT)
	add_theme_stylebox_override("panel",S.box(S.BG))
	var col:=S.col(self,0)
	var tools:=S.row(S.panel(col,S.PANE,14,10),9)
	S.chip(tools,"试用中",S.ACCENT,"play")
	log=S.cut(S.label(tools,"",13,S.SUB))
	S.btn(tools,"重置","repeat",restart,"恢复初始状态","outline")
	S.btn(tools,"退出 · Esc","cross",host._exit_test,"返回设计画布","primary")
	for widget in layout[page].values():
		if generic and widget.has("binding"):schema[widget.binding.key]=widget.binding.prop
		for rule in widget.get("events",[]):
			if rule.on=="event":pulses[rule.key]=host.schema.PULSES.get(rule.key,rule.key)
			elif rule.on in ["while","start","end"]:
				states[rule.key]=host.schema.STATES.get(rule.key,rule.key)
				numeric[rule.key]=rule.key in host.schema.NUMBERS if host.schema.STATES.has(rule.key) else rule.get("op","is") not in ["is","not"]
	if not states.is_empty() or not pulses.is_empty():_simulation_bar(col)
	if not schema.is_empty():
		var panel:=S.panel(col,S.BG,14,5)
		converter=S.row(panel,7)
		S.label(converter,"模拟数据",12,S.SUB)
		channels=OptionButton.new()
		channels.clip_text=true
		channels.custom_minimum_size.x=146
		for key in schema:channels.add_item(key)
		converter.add_child(channels)
		channels.item_selected.connect(_select)
		input=S.entry(converter,"","")
		input.text_submitted.connect(func(_v):send())
		S.btn(converter,"更新","next",send,"只向绑定同一数据键的控件发送值","tint",S.SKY,30)
		_select(0)
	stage=Control.new()
	stage.clip_contents=true
	stage.size_flags_vertical=SIZE_EXPAND_FILL
	col.add_child(stage)
	stage.resized.connect(fit)
	restart()

func _options(parent:Control,options:Dictionary)->OptionButton:
	var menu:=OptionButton.new()
	menu.clip_text=true
	menu.fit_to_longest_item=false
	menu.custom_minimum_size=Vector2(116,30)
	menu.size_flags_horizontal=SIZE_EXPAND_FILL
	for key in options:
		menu.add_item(options[key])
		menu.set_item_metadata(-1,key)
		menu.set_item_tooltip(-1,key)
	parent.add_child(menu)
	return menu

func _simulation_bar(parent:Control)->void:
	var bar:=S.row(S.panel(parent,S.BG,14,6),9)
	if not states.is_empty():
		S.chip(bar,"模拟状态",S.ACCENT,"inspect")
		state_menu=_options(bar,states)
		state_menu.item_selected.connect(_sync_state)
		toggle_btn=S.btn(bar,"","",_toggle_state,"切换当前状态的值，初始为关","outline",S.ACCENT,30)
		toggle_btn.custom_minimum_size.x=82
		amount=S.entry(bar,"","数值",true)
		amount.custom_minimum_size=Vector2(90,30)
		amount.size_flags_horizontal=SIZE_SHRINK_END
		amount.text_submitted.connect(func(_s):_set_number())
		update_btn=S.btn(bar,"设定","next",_set_number,"回车应用，初始为 0","tint",S.ACCENT,30)
	if not pulses.is_empty():
		if state_menu:S.line(bar,true)
		S.chip(bar,"模拟事件",S.SKY,"bolt")
		pulse_menu=_options(bar,pulses)
		S.btn(bar,"触发一次","play",func():pulse(pulse_menu.get_selected_metadata()),"可重复触发，不修改游戏数据","tint",S.SKY,30)

func _sync_state(_index:=0)->void:
	var key:String=state_menu.get_selected_metadata()
	var number:bool=numeric[key]
	amount.visible=number
	update_btn.visible=number
	toggle_btn.visible=not number
	if number:amount.text=S.dec(values[key],6)
	else:
		toggle_btn.text="已开启" if values[key] else "已关闭"
		host._toggle_style(toggle_btn,values[key],"check")

func _toggle_state()->void:
	var key:String=state_menu.get_selected_metadata()
	set_state(key,not values[key])

func _set_number()->void:
	var raw:=amount.text.strip_edges()
	if not S.valid_number(raw):
		log.text="请输入有效数字"
		amount.grab_focus()
		return
	set_state(state_menu.get_selected_metadata(),raw.to_float())

func set_state(key:String,value:Variant)->bool:
	if not states.has(key):return false
	if numeric[key]:
		if typeof(value) not in [TYPE_INT,TYPE_FLOAT] or not is_finite(value):return false
	elif not value is bool:return false
	values[key]=value
	log.text="模拟状态   %s   →   %s"%[states[key],S.dec(value,6) if numeric[key] else ("开" if value else "关")]
	if state_menu.get_selected_metadata()==key:_sync_state()
	visuals.set_data({key:value})
	return true

func pulse(key:String)->bool:
	if not pulses.has(key):return false
	log.text="模拟事件   "+pulses[key]
	visuals.emit_event(key)
	return true

func restart()->void:
	_pressed=""
	_hovered=""
	_focused=""
	log.text="点击按钮或拖动滑块，操作仅影响本次试用" if generic else "点击查看控件和动作，不会发送到游戏"
	values.clear()
	for key in states:values[key]=0. if numeric[key] else false
	if state_menu:
		state_menu.select(0)
		_sync_state()
	if pulse_menu:pulse_menu.select(0)
	if channels:
		channels.select(0)
		_select(0)
	if preview:
		stage.remove_child(preview)
		preview.queue_free()
	if shield:
		stage.remove_child(shield)
		shield.queue_free()
		shield=null
	preview=host.canvas.preview.get_script().new()
	preview.size=host.canvas.viewport_size
	stage.add_child(preview)
	preview.present(page,layout)
	if generic:
		visuals=preview.visuals
		preview.action.connect(func(id):log.text="动作   "+id)
		preview.edited.connect(func(id,value):log.text="值变化   "+id+"   →   "+str(value))
	else:
		shield=Control.new()
		stage.add_child(shield)
		shield.set_anchors_and_offsets_preset(PRESET_FULL_RECT)
		shield.gui_input.connect(_input_preview)
		shield.mouse_exited.connect(_hover.bind(""))
		visuals=preview.active_visuals()
		visuals.designing=false
		visuals.events.bind(layout[page],visuals.controls,{})
		engine.prepare(preview.regions(),{},host.canvas.orders)
	# Establish the baseline before the first edge. Do not overwrite authored
	# initial values on controls with a data binding to the same key.
	for key in values:visuals.events.update(key,values[key])
	if not generic:
		for control in visuals.controls.values():
			if not control.has_meta(Layout.Motion.OWNER):continue
			var track:Layout.Motion=control.get_meta(Layout.Motion.OWNER)
			track.preview=false
			if track.config.trigger=="enter" and control.is_visible_in_tree():track.play()
	fit()

# The host preview is behind an input shield. Dispatch only to the isolated
# presentation bus. Never emit a real HUD button signal or gameplay action.
func _hover(id:String)->void:
	if _hovered==id:return
	if _hovered!="":visuals.events.local(_hovered,"leave")
	_hovered=id
	if id!="":_local(id,"hover")

func _local(id:String,trigger:String)->void:
	var control:Control=visuals.controls.get(id)
	if control and control.has_meta(Layout.Motion.OWNER):
		var track:Layout.Motion=control.get_meta(Layout.Motion.OWNER)
		if track.config.trigger==trigger and track.override_track.is_empty():track.play()
	visuals.events.local(id,trigger)

func _input_preview(e:InputEvent)->void:
	if not e is InputEventMouseMotion and not (e is InputEventMouseButton and e.button_index==MOUSE_BUTTON_LEFT):return
	var id:String=engine.pick(preview.get_transform().affine_inverse()*e.position)
	var control:Control=visuals.controls.get(id)
	if not control or not control.is_visible_in_tree():id=""
	_hover(id)
	if e is InputEventMouseMotion:return
	if e.pressed:
		if _focused!=id:
			if _focused!="":visuals.events.local(_focused,"blur")
			_focused=id
			if id!="":visuals.events.local(id,"focus")
		if id=="" or (control is BaseButton and control.disabled):return
		_pressed=id
		_local(id,"press")
		log.text="预览   "+host.canvas.labels.get(id,id)+"   ·   "+layout[page][id].get("action",id)
	elif _pressed!="":
		var prior:=_pressed
		_pressed=""
		visuals.events.local(prior,"release")
		if id!=prior:return
		if visuals.nodes.has(id):visuals.apply_link(layout[page][id].get("link",{}))
		visuals.events.local(id,"click")

func fit()->void:
	if not preview or stage.size.x<=0:return
	var k:Vector2=stage.size/host.canvas.viewport_size
	preview.scale=Vector2.ONE*minf(k.x,k.y)
	preview.position=((stage.size-preview.size*preview.scale)*.5).round()

func _select(index:int)->void:
	input.text=""
	var attribute:String=schema[channels.get_item_text(index)]
	input.placeholder_text="输入文本" if attribute=="text" else "0 到 100" if attribute=="value" else "输入 是 / 否"

func send()->void:
	var key:=channels.get_item_text(channels.selected)
	var attribute:String=schema[key]
	var raw:=input.text.strip_edges()
	var value:Variant=input.text
	if attribute=="value":
		if not S.valid_number(raw) or raw.to_float()<0 or raw.to_float()>100:
			log.text="请输入 0 到 100 之间的数值"
			return
		value=raw.to_float()
	elif attribute!="text":
		if raw.to_lower() not in ["是","否","true","false","0","1"]:
			log.text="请输入 是 或 否"
			return
		value=raw.to_lower() in ["是","true","1"]
	if not set_state(key,value):preview.set_data({key:value})
	log.text="模拟数据   "+key+"   →   "+str(value)
