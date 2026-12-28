@tool
extends RefCounted
const I=preload("res://addons/ef_items/runtime/item_api.gd")
const S=preload("../skin.gd")
const Sim=preload("../simulator.gd")
var h
var body:VBoxContainer
var list:ItemList
var filter:LineEdit
var preview:Label
var trigger:String
var target:int
var rows:=[]
var query:=""
var search_timer:Timer
var _kind:=""
var _source:=-1
var _last:=[]

func _init(view):
	h=view

func build():
	var kind:String=h.doc.item.get("kind","")
	var bindings:Array=h.doc.item.get("bindings",[])
	if kind!="" and _source==h.source_stamp and _kind==kind and _last==bindings:return
	_kind=kind
	_last=bindings
	_source=h.source_stamp
	S.clear(body)
	if h.doc.item.is_empty():return
	var a:Dictionary=h.doc.item
	for i in a.bindings.size():card(a.bindings[i],i)
	if a.bindings.is_empty():
		S.gap(body,0,12)
		S.note(body,"还没有绑定能力。选择已有能力并设置触发时机，就能让这件物品产生效果。")
	var b:=S.btn(body,"从能力工坊添加","plus",pick,"搜索并绑定已有能力   Ctrl + E","tint",S.ACCENT,39)
	S.center_contents(b)
	S.note(body,"同一时机按列表顺序触发。修改源能力会影响所有引用它的物品。",S.FAINT,12)

func card(b:Dictionary,i:int):
	var a:Dictionary=h.index.get(b.ability_id,{})
	var missing:=a.is_empty()
	var color:Color=S.RED if missing else S.tint(a)
	if not b.enabled:color=S.FAINT
	var panel:=S.panel(body,S.CARD,13,13,10,S.EDGE if not missing else S.RED)
	var v:=S.col(panel,10)
	var header:=S.row(v,9)
	S.icon(S.panel(header,Color(color,.14),9,9,9),"warn" if missing else S.glyph(a),color,23)
	var title:=S.col(header,1)
	S.fill(title)
	S.cut(S.label(title,a.get("name","能力已丢失"),16,color,true))
	S.cut(S.label(title,b.ability_id,12,S.FAINT,false,true)).tooltip_text=b.ability_id
	S.btn(header,"","more",func():actions(header.get_child(-1),i),"替换、排序、解除绑定")
	if not missing and a.description!="":
		var desc:=S.note(v,a.description,S.SUB,13)
		desc.max_lines_visible=2
		desc.text_overrun_behavior=TextServer.OVERRUN_TRIM_ELLIPSIS
		desc.tooltip_text=a.description
	var entry:=S.row(v,6)
	h.dropdown(entry,I.TRIGGERS[h.doc.item.kind],b.trigger,func(value):
		var err:String=h.doc.bind_ability(b.ability_id,value,i)
		if err!="":h.notify(err,S.RED)
		else:h.binding_changed())
	S.btn(entry,"启用" if b.enabled else "停用","check" if b.enabled else "pause",func():
		h.doc.change_binding(i,"enabled",not b.enabled)
		h.binding_changed(),"切换是否触发","tint",S.ACCENT if b.enabled else S.FAINT,34)
	if missing:
		S.btn(v,"重新选择能力","link",pick.bind(i),"修复失效的引用","tint",S.RED)
		return
	for key in b.overrides:
		var name:String=key
		var exists:=false
		for attr in a.attributes:
			if attr.key==key:
				name=attr.name
				exists=true
		var row:=S.row(v,5)
		S.cut(S.label(row,name if exists else "已移除 · "+key,13,S.SUB if exists else S.RED))
		S.label(row,str(b.overrides[key]).trim_suffix(".0"),14,S.GOLD,true,true)
		S.btn(row,"","cross",func():
			var values:Dictionary=b.overrides.duplicate()
			values.erase(key)
			h.doc.change_binding(i,"overrides",values)
			h.binding_changed(),"恢复源能力的默认值","quiet",S.SUB,24)
	S.line(v)
	var tools:=S.row(v,2)
	var config:=S.btn(tools,"参数","inspect",params.bind(i),"设置这件物品专用的属性值","quiet",S.SUB,28)
	config.disabled=a.attributes.is_empty()
	S.btn(tools,"试算","play",simulate.bind(i),"带入局部参数和来源标签","quiet",S.SUB,28)
	S.gap(tools)
	S.btn(tools,"编辑源","next",func():h.to_source(b.ability_id),"前往能力工坊","ink",S.ACCENT,28)

func actions(anchor,i:int):
	var opts:=[["替换能力","repeat",pick.bind(i)]]
	if i>0:opts.append(["上移","up",move.bind(i,-1)])
	if i+1<h.doc.item.bindings.size():opts.append(["下移","down",move.bind(i,1)])
	opts.append(["解除绑定","trash",move.bind(i,0),S.RED])
	h.ui.actions(opts,anchor)

func move(i:int,offset:int):
	h.doc.move_binding(i,offset)
	h.binding_changed()
	if offset==0:h.notify("已解除绑定，可用 Ctrl + Z 撤销")

func params(i:int):
	var b:Dictionary=h.doc.item.bindings[i]
	var a:Dictionary=h.index[b.ability_id]
	var fields:={}
	var apply:=func():
		var values:={}
		for key in fields:
			var text:String=fields[key].text.strip_edges()
			if text.is_empty():continue
			if not S.valid_number(text):
				h.ui.fail("请填写数字 · "+key)
				h.ui.focus(fields[key])
				return
			values[key]=text.to_float()
		h.ui.close()
		h.doc.change_binding(i,"overrides",values)
		h.binding_changed()
	h.ui.show("局部参数  ·  "+a.name,"formula",520,480,"应用",apply)
	S.note(h.ui.body,"仅影响当前物品。留空时跟随源能力，填写数值后可以单独调整。")
	for attr in a.attributes:
		var row:=S.row(h.ui.body)
		var name:=S.col(row,2)
		S.fill(name)
		S.cut(S.label(name,attr.name,14,S.INK,true))
		S.cut(S.label(name,attr.key,12,S.FAINT,false,true))
		var t:=S.entry(row,str(b.overrides.get(attr.key,"")),"默认 "+str(attr.value),true)
		t.clear_button_enabled=true
		fields[attr.key]=t
	S.btn(h.ui.body,"全部恢复默认","repeat",func():
		for field in fields.values():field.clear(),"","ink")
	if not fields.is_empty():h.ui.focus(fields.values()[0])

func pick(replace:=-1,preselect:=""):
	if h.doc.item.is_empty():h.notify("请先新建物品");return
	h.sync_index()
	target=replace
	var opts:Dictionary=I.TRIGGERS[h.doc.item.kind]
	trigger=opts.keys()[0] if target<0 else h.doc.item.bindings[target].trigger
	h.ui.show("选择能力" if target<0 else "替换能力","link",620,616,"绑定能力" if target<0 else "替换并重置参数",accept)
	var line:=S.row(h.ui.body,12)
	S.label(line,"触发时机",14,S.SUB)
	h.dropdown(line,opts,trigger,func(value):trigger=value)
	S.btn(line,"新建能力","plus",func():h.ui.close();h.to_source("",true),"前往能力工坊新建，完成后可绑定当前能力","ink")
	filter=S.entry(h.ui.body,"","搜索名称、ID、类别或标签…")
	filter.clear_button_enabled=true
	list=ItemList.new()
	list.custom_minimum_size.y=144
	list.size_flags_vertical=Control.SIZE_EXPAND_FILL
	list.add_theme_stylebox_override("panel",S.box(S.BG,8,S.EDGE,6,6))
	for key in ["selected_focus","selected","hovered_selected","hovered_selected_focus"]:
		list.add_theme_stylebox_override(key,S.box(S.PANE.lerp(S.ACCENT,.17),6))
	list.add_theme_color_override("font_selected_color",S.ACCENT)
	list.add_theme_constant_override("v_separation",14)
	list.add_theme_constant_override("h_separation",12)
	list.fixed_icon_size=Vector2i(21,21)
	h.ui.body.add_child(list)
	preview=S.note(h.ui.body,"",S.SUB)
	preview.custom_minimum_size.y=46
	preview.max_lines_visible=2
	preview.text_overrun_behavior=TextServer.OVERRUN_TRIM_ELLIPSIS
	list.item_selected.connect(describe)
	list.item_activated.connect(func(_idx):accept())
	search_timer=Timer.new()
	search_timer.one_shot=true
	filter.add_child(search_timer)
	search_timer.timeout.connect(results)
	filter.text_changed.connect(func(_txt):search_timer.start(.08))
	results(preselect)
	h.ui.focus(filter)

func results(preselect:=""):
	query=filter.text
	var pattern:=query.to_lower().strip_edges()
	list.clear()
	rows.clear()
	var idx:=0
	for id in h.index:
		var a:Dictionary=h.index[id]
		if pattern!="" and not h.search_terms[id].contains(pattern):continue
		if id==preselect:idx=rows.size()
		rows.append(id)
		list.add_item(a.name+"    ·    "+a.category+"    ·    "+id,S.ic(S.glyph(a),S.tint(a),21))
	h.ui.primary.disabled=rows.is_empty()
	if rows.is_empty():preview.text="未找到匹配的能力，可清空筛选或新建能力。";return
	list.select(idx)
	describe(idx)
	list.ensure_current_is_visible.call_deferred()

func navigate(diff:int):
	if query!=filter.text:results()
	if rows.is_empty():return
	var idx:=posmod(list.get_selected_items()[0]+diff,rows.size())
	list.select(idx)
	list.ensure_current_is_visible()
	describe(idx)

func describe(i:int):
	var a:Dictionary=h.index[rows[i]]
	preview.text="%d 个效果  ·  %d 个属性     %s"%[a.effects.size(),a.attributes.size(),a.description]
	preview.tooltip_text=preview.text

func accept():
	if query!=filter.text:results()
	if rows.is_empty():return
	var id:String=rows[list.get_selected_items()[0]]
	var err:String=h.doc.bind_ability(id,trigger,target)
	if err!="":h.ui.fail(err);return
	h.ui.close()
	h.show_page(2)
	h.binding_changed()
	if target==-1:h.reveal_last()
	h.notify("已绑定 "+h.index[id].name,S.ACCENT)

func simulate(i:int):
	if I.API.has_errors(h.source.doc.check()):h.notify("请先修复能力库中的错误",S.RED);return
	var b:Dictionary=h.doc.item.bindings[i]
	var data:Dictionary=h.source.doc.catalog.duplicate()
	data.abilities=data.abilities.duplicate()
	var n:int=h.source.doc.find_id(b.ability_id)
	var a:Dictionary=data.abilities[n].duplicate(true)
	data.abilities[n]=a
	for attr in a.attributes:attr.value=b.overrides.get(attr.key,attr.value)
	h.ui.show("能力试算  ·  "+a.name,"play",1060,720)
	var sim:=Sim.new()
	h.ui.body.add_child(sim)
	sim.configure(data,b.ability_id)
	sim._subjects.source_tags.text=", ".join([I.SOURCES[h.doc.item.kind]]+h.doc.item.tags)
	sim._update_trace()
	sim.locate.connect(func(id,section,index):h.ui.close();h.to_source(id,false,section,index))
