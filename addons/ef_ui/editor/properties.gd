@tool
extends RefCounted
## Contextual inspector. The design document owns all commits and undo steps.
const S:=preload("skin.gd")
const Layout:=preload("../runtime/geometry.gd")
const Motion:=Layout.Motion
const ALIGN:={"0":"靠前","1":"居中","2":"靠后"}
const FIT:={"0":"等比适应","1":"拉伸填满","2":"等比裁切"}
var host
var scroll:ScrollContainer
var buttons:Array[Button]=[]
var panes:Array[VBoxContainer]=[]
var events:VBoxContainer
var _tab:=0
var summary:Label
var multi:HBoxContainer
var group_btn:Button
var match_size:HBoxContainer
var match_label:Label
var alias_name:LineEdit
var names:HBoxContainer
var group:VBoxContainer
var flow:Button
var align:Button
var params:HBoxContainer
var frame_info:Label
var fit:Button
var edge:HBoxContainer
var stroke:HBoxContainer
var meter:HBoxContainer
var percent:Button
var nums:={}
var description:Label
var bindings:VBoxContainer
var prop:Button
var source:LineEdit
var event_body:VBoxContainer
var effect:Button
var target:Button
var event_hint:Label
var _prop:=""
var _effect:=""
var _key:=""
var _id:=""
var _kind:=""
var _editable:=false
var reactions
var rules
var appearance
var surface
var track_ui
var _scroll_pos:=[0,0,0]

func _init(owner):
	host=owner

func tabs(parent:Control)->void:
	var line:=S.row(S.panel(parent,S.PANE,11,3),4)
	for i in 3:
		var b:=S.btn(line,["设计","交互","动效"][i],["grid","bolt","clock"][i],select_tab.bind(i),["布局与外观","事件与数据绑定","预设与关键帧"][i],"ink",S.ACCENT,31)
		buttons.append(b)
		S.fill(b)

func select_tab(index:int)->void:
	host.finish_edit()
	reset_preview()
	_scroll_pos[_tab]=scroll.scroll_vertical
	_tab=index
	for i in 3:
		panes[i].visible=i==index
		host._toggle_style(buttons[i],i==index,["grid","bolt","clock"][i])
	scroll.set_deferred("scroll_vertical",_scroll_pos[index])
	if not host.panel.visible and not host._full:host._toggle_layers()
	host.canvas.grab_focus()

func build(pad:VBoxContainer)->VBoxContainer:
	summary=S.cut(S.label(pad,"",11,S.FAINT,false,true))
	for i in 3:
		panes.append(S.col(pad,9))
		panes[i].visible=i==0
		host._toggle_style(buttons[i],i==0,["grid","bolt","clock"][i])
	var design:=panes[0]
	names=S.row(design,6)
	S.label(names,"图层名",12,S.SUB)
	alias_name=S.entry(names,"","只改名称，不改显示文本")
	alias_name.max_length=64
	alias_name.text_submitted.connect(func(_t):alias_name.release_focus())
	alias_name.focus_exited.connect(func():
		if not host._restoring and _id==host.doc.selected and _id!="":
			host._property({"alias":alias_name.text.strip_edges()}))
	multi=S.row(design,4)
	group_btn=S.btn(multi,"组合","grid",host._group,"编组并保留每项原有动作","tint",S.ACCENT,30)
	host.shortcut_buttons.group=group_btn
	S.fill(group_btn)
	S.fill(S.btn(multi,"复制","copy",host._duplicate,"连同组内引用一起复制","outline",S.SUB,30))
	var delete_selection:=S.btn(multi,"删除","trash",host._remove,"删除所选组件，可撤销","quiet",S.RED,30)
	host.shortcut_buttons["delete_multi"]=delete_selection
	S.fill(delete_selection)
	match_label=S.cut(S.label(design,"",12,S.FAINT))
	match_size=S.row(design,4)
	for i in 3:
		var label:String=["等宽","等高","同尺寸"][i]
		var b:=S.btn(match_size,label,"",host._match_size.bind(i),"按最后选中的图层匹配尺寸，保留各自的中心点","outline",S.SUB,29)
		S.fill(b)
	group=S.col(design,6)
	var top:=S.row(group,5)
	S.cut(S.label(top,"组合布局",13,S.INK,true))
	S.btn(top,"解散","",host._unwrap,"将成员放回画布，保留显示位置","outline",S.SUB,27)
	flow=_menu(group,"flow",Layout.FLOWS)
	align=_menu(group,"align",ALIGN)
	params=S.row(group,5)
	_number(params,"gap","间隔",0,300,12)
	_number(params,"padding","内距",0,400,12)
	_number(params,"columns","列",1,128,3)
	frame_info=S.note(group,"",S.SUB,12)
	_build_events(panes[1])
	track_ui=preload("timeline.gd").new(host,panes[2])
	track_ui.bind_effect=rules.bind_effect
	return design

func _menu(parent:Control,key:String,options:Dictionary)->Button:
	var b:=S.btn(parent,"","down",Callable(),"","outline",S.SUB,32)
	b.pressed.connect(func():
		var current:=str(int(host.doc.entry.get(key,1 if key=="align" else 0)))
		host.ui.choices(b,options,func(choice):host._property({key:int(choice)}),current))
	return b

func _number(parent:Control,key:String,label:String,lo:int,hi:int,initial:int)->void:
	var box:=S.panel(parent,S.BG,5,1,5,S.EDGE)
	S.fill(box)
	var line:=S.row(box,3)
	S.label(line,label,12,S.SUB)
	var field:=S.entry(line,"","",true)
	field.alignment=HORIZONTAL_ALIGNMENT_RIGHT
	field.custom_minimum_size=Vector2(22,28)
	field.add_theme_stylebox_override("normal",S.box(S.CLEAR,2,S.CLEAR,2,0))
	field.tooltip_text="%s · %d 到 %d 像素"%[label,lo,hi]
	field.text_submitted.connect(func(_text):field.release_focus())
	nums[key]=[field,initial,box]
	field.focus_exited.connect(func():
		if not _editable or host._restoring or host.doc.selected!=_id:return
		if field.text.is_valid_int():host._property({key:clampi(field.text.to_int(),lo,hi)})
		field.text=str(int(host.doc.entry.get(key,initial))))

func skin(parent:Control)->void:
	fit=_menu(parent,"fit",FIT)
	edge=S.row(parent,4)
	host._swatch(edge,"edge","描边")
	_number(edge,"line","宽度",-1,32,-1)
	_number(edge,"shadow","阴影",0,64,0)
	stroke=S.row(parent,5)
	_number(stroke,"outline","文字描边",0,20,0)
	meter=S.row(parent,5)
	host._swatch(meter,"bar_base","底色")
	host._swatch(meter,"bar_fill","进度")
	percent=S.btn(meter,"百分比","",func():host._property({"percent":not host.doc.entry.get("percent",true)}),"显示进度百分比","quiet",S.SUB,26)
	parent.move_child(meter,3)
	parent.move_child(fit,3)
	parent.move_child(edge,4)
	parent.move_child(stroke,5)
	appearance=preload("appearance.gd").new(host,parent)

func _build_events(parent:Control)->void:
	description=S.note(parent,"",S.SUB,13)
	rules=preload("events.gd").new(host,parent)
	events=S.col(parent,5)
	S.label(events,"点击动作",13,S.INK,true)
	event_body=S.col(parent,6)
	S.label(event_body,"联动组件",13,S.INK,true)
	effect=S.btn(event_body,"","bolt",_effects,"选择点击时要做的事","outline",S.SUB,32)
	target=S.btn(event_body,"","target",_targets,"选择接收动作的组件","outline",S.SUB,32)
	target.clip_text=true
	event_hint=S.note(event_body,"",S.GOLD,12)
	reactions=preload("reactions.gd").new(host,parent)
	bindings=S.col(parent,6)
	S.line(bindings)
	S.label(bindings,"数据绑定",13,S.INK,true)
	prop=S.btn(bindings,"","link",_properties,"选择由数据更新的属性","outline",S.SUB,32)
	var row:=S.row(bindings,4)
	source=S.entry(row,"","数据键，例如 player.hp",true)
	source.max_length=64
	source.text_submitted.connect(func(_v):source.release_focus())
	source.focus_exited.connect(_bind)
	S.btn(row,"","cross",_unbind,"清除绑定","quiet",S.SUB,27)
	S.note(bindings,"宿主用 set_data 更新数据键。相同键的滑块、输入框、复选框可联动。",S.SUB,12)
	host.shortcut_buttons.preview=S.btn(parent,"试用界面","play",host._test_run,"试用当前界面","tint",S.ACCENT,34)

func _unbind()->void:
	source.text=""
	host._property({"binding":{}})

func _bind()->void:
	if host._restoring or host.doc.selected!=_id or not _editable or not bindings.visible:return
	var value:=source.text.strip_edges()
	host._property({"binding":{} if value=="" else {"key":value,"prop":_prop}})

func _properties()->void:
	host.ui.choices(prop,Layout.binding_choices(_kind),func(choice):
		_prop=choice
		prop.text="绑定属性 · "+Layout.FIELDS[_prop]
		if source.text.strip_edges()!="":_bind()
		else:source.grab_focus(),_prop)

func _options()->Dictionary:
	var choices:={}
	for id in host.doc.data[host.doc.screen]:
		var row:Dictionary=host.doc.data[host.doc.screen][id]
		if not row.has("kind"):continue
		if _effect in ["enable","disable"] and row.kind not in ["button","check"]:continue
		if _effect=="play" and not row.has("motion"):continue
		choices[id]=host.canvas.labels.get(id,id)+"   ·   "+id
	return choices

func _effects()->void:
	host.ui.choices(effect,Layout.LINKS,func(choice):
		_effect=choice
		if choice=="":host._property({"link":{}});return
		var options:=_options()
		if options.is_empty():
			host._notify("请先为目标组件设置动效，再绑定播放动作",S.GOLD)
			_effect=host.doc.entry.get("link",{}).get("effect","")
			return
		_targets(),_effect)

func _targets()->void:
	var options:=_options()
	host.ui.choices(effect,options,func(id):host._property({"link":{"effect":_effect,"target":id}}),host.doc.entry.get("link",{}).get("target",""),true)

func reset_preview()->void:
	if track_ui:track_ui.stop()

func refresh(row:Dictionary,id:String,editable:bool)->void:
	var key:String=host.doc.screen+"/"+id
	var changed:=key!=_key
	_key=key
	_id=id
	_kind=row.get("kind","")
	_editable=editable
	if changed:
		scroll.scroll_vertical=0
		_scroll_pos=[0,0,0]
	var custom:=Layout.is_custom(id)
	var standalone:bool=host.schema.GROUP==""
	var labels:Dictionary={"frame":"布局容器"}
	labels.merge(host.schema.kinds(host.doc.screen))
	summary.text="从上方新增控件，或从文件系统拖入图片" if id=="" else (labels.get(_kind,"内置控件")+"   /   "+id)
	summary.tooltip_text=summary.text
	names.visible=_id!=""
	if not alias_name.has_focus():alias_name.text=row.get("alias","")
	alias_name.editable=editable
	multi.visible=host.canvas.chosen.size()>1
	group_btn.disabled=not editable
	match_size.visible=multi.visible and editable
	match_label.visible=match_size.visible
	if match_size.visible:
		match_label.text="以「%s」为准"%host.canvas.labels[id]
		match_label.tooltip_text=match_label.text+"  ·  点击下方按钮统一选区尺寸"
	group.visible=_kind=="frame"
	if group.visible:
		flow.text=Layout.FLOWS[str(int(row.get("flow",0)))]
		align.text="整体对齐   ·   "+ALIGN[str(int(row.get("align",1)))]
		params.visible=row.get("flow",0)>0
		align.visible=params.visible
		nums.columns[2].visible=row.get("flow",0)==3
		frame_info.text="保留各成员的位置。切换排列后仍可逐个微调。" if not params.visible else "按图层顺序排列。放大组合可等比缩放所有成员。"
	for k in nums:
		var f:LineEdit=nums[k][0]
		f.editable=editable
		if not f.has_focus():f.text=str(int(row.get(k,nums[k][1])))
	meter.visible=_kind in ["progress","slider"]
	percent.visible=_kind=="progress"
	host._toggle_style(percent,row.get("percent",true),"check")
	edge.visible=_kind in ["panel","button","label"]
	stroke.visible=_kind=="label"
	nums.line[2].visible=_kind!="label"
	nums.shadow[2].visible=_kind!="label"
	fit.visible=_kind=="image"
	fit.text=FIT[str(int(row.get("fit",0)))]
	events.visible=_kind=="button"
	event_body.visible=_kind in ["button","check"]
	bindings.visible=custom and standalone
	description.text="点击后发送动作 ID，也可以同时改变另一组件的状态。" if _kind=="button" else "关联数据或试用当前组件。" if custom and standalone else "可用状态控制显隐，也可在事件发生时播放动效。"
	if id=="":description.text="请先选择一个组件。"
	if event_body.visible:
		var link:Dictionary=row.get("link",{})
		_effect=link.get("effect","")
		effect.text=Layout.LINKS[_effect]
		target.visible=_effect!=""
		target.text=host.canvas.labels.get(link.get("target",""),"选择目标")
		event_hint.visible=_effect=="play" and not host.doc.data[host.doc.screen].get(link.get("target",""),{}).has("motion")
		event_hint.text="目标还没有动效，请先添加关键帧。"
	if bindings.visible:
		var binding:Dictionary=row.get("binding",{})
		_prop=binding.get("prop",{"slider":"value","progress":"value","check":"checked","label":"text","input":"text","button":"text"}.get(_kind,"visible"))
		prop.text="绑定属性 · "+Layout.FIELDS[_prop]
		if not source.has_focus():source.text=binding.get("key","")
	for b in [effect,target,prop,flow,align,fit]:b.disabled=not editable
	source.editable=editable
	rules.refresh(row,id,editable)
	reactions.refresh(row,editable)
	appearance.refresh(row,editable)
	surface.refresh(row,editable)
	track_ui.refresh(row,id,editable,changed)
