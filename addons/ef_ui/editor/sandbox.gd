@tool
extends PanelContainer
const S:=preload("skin.gd")
const View:=preload("../runtime/view.gd")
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
var engine=preload("../runtime/geometry.gd").backend()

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
	log=S.cut(S.label(tools,"点击按钮或拖动滑块，操作仅影响本次试用" if generic else "点击查看控件和动作，不会发送到游戏",13,S.SUB))
	S.btn(tools,"重置","repeat",restart,"恢复初始状态","outline")
	S.btn(tools,"退出 · Esc","cross",host._exit_test,"返回设计画布","primary")
	if generic:
		for widget in layout[page].values():
			if widget.has("binding"):schema[widget.binding.key]=widget.binding.prop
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

func restart()->void:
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
		preview.action.connect(func(id):log.text="动作   "+id)
		preview.edited.connect(func(id,value):log.text="值变化   "+id+"   →   "+str(value))
	else:
		shield=Control.new()
		stage.add_child(shield)
		shield.set_anchors_and_offsets_preset(PRESET_FULL_RECT)
		shield.gui_input.connect(_input_preview)
		var visuals=preview.active_visuals()
		visuals.designing=false
		for track in visuals.motions.values():
			if track.config.trigger=="enter":track.play()
		engine.prepare(preview.regions(),{},host.canvas.orders)
	fit()

func _input_preview(e:InputEvent)->void:
	if not e is InputEventMouseButton or not e.pressed or e.button_index!=MOUSE_BUTTON_LEFT:return
	var id:String=engine.pick(preview.get_transform().affine_inverse()*e.position)
	if id=="":return
	var row:Dictionary=layout[page].get(id,{})
	var visuals=preview.active_visuals()
	if visuals.nodes.has(id):
		if not visuals.nodes[id].is_visible_in_tree():return
		visuals._activate(id)
		if visuals.motions.has(id):visuals.play(id)
	else:
		for node in preview.find_children("*","Control",true,false):
			if node.get_meta(&"ef_track_id","")==id and node.has_meta(&"ef_track"):node.get_meta(&"ef_track").play()
	log.text="预览   "+host.canvas.labels.get(id,id)+"   ·   "+row.get("action",id)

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
	preview.set_data({key:value})
	log.text="模拟数据   "+key+"   →   "+str(value)
