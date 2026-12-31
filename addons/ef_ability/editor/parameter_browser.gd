@tool
extends RefCounted
## Only the selected ability is described. Trial edits never enter the document,
## its undo history, the draft, or the live catalog shared by other workshops.
const S=preload("skin.gd")
const D=preload("document.gd")
const API=D.API
const COLORS={"attributes":S.ACCENT,"phases":S.SKY,"effects":S.ORANGE,"costs":S.GOLD,"chains":S.LILAC,"cues":S.GREEN}

var host
var ability:Dictionary
var entries:Dictionary
var chosen:=""
var search:LineEdit
var tree:Tree
var value_input:LineEdit
var scope:Button
var details:VBoxContainer
var _scope:=""
var _scopes:={}
var _names:={}
var _terms:={}
var _inheritors:={}
var _rows:={}
var _draft:={}
var _count:Label
var _clear:Button
var _overrides:Button
var _split:BoxContainer
var _reset:Button
var _status:Label

func _init(editor):
	host=editor

func open():
	ability=host.doc.ability
	entries=API.Parameters.describe(ability)
	chosen=""
	_draft.clear()
	_scope=""
	_names.clear()
	_terms.clear()
	_inheritors.clear()
	_scopes={"":"全部参数","@":"已覆盖"}
	for p in ability.phases:
		_names[p.id]=p.name
	for key in entries:
		var e:Dictionary=entries[key]
		if chosen=="" and e.section==host.doc.section and e.index==host.doc.index:chosen=key
		if e.section=="phases" and e.attribute!="":
			if not _inheritors.has(e.attribute):_inheritors[e.attribute]=[]
			_inheritors[e.attribute].append(key)
		_scopes[e.section]="全局属性" if e.section=="attributes" else D.TITLES[e.section]+"参数"
		var title:String=_names.get(e.phase,"")
		_terms[key]=(key+" "+title+" "+e.name+" "+_scopes[e.section]+" "+e.formula).to_lower()
	for id in _names:_scopes["/"+id]="阶段 · "+_names[id]+"   "+id
	_show()

func _show(query:=""):
	var ui=host.ui
	ui.show("外部参数  ·  "+ability.name,"link",930,656,"带入试算",trial)
	ui.on_enter=func():
		if search.has_focus() and not Input.is_key_pressed(KEY_CTRL) and is_instance_valid(value_input) and value_input.is_visible_in_tree():
			ui.focus(value_input)
		else:trial()
	var intro:=S.row(ui.body,9)
	var id:=S.btn(intro,ability.id,"copy",host.copy_text.bind(ability.id),"复制能力 ID","ink",S.ACCENT,28)
	id.clip_text=true
	id.custom_minimum_size.x=clampf(S.font().get_string_size(ability.id).x+44,108,230)
	S.cut(S.label(intro,"临时值只作用于本次调用，留空沿用能力配置。",13,S.SUB))
	var filters:=S.row(ui.body,9)
	search=S.entry(filters,query,"搜索参数名、调用键、阶段或公式…")
	search.name="ParameterSearch"
	search.clear_button_enabled=true
	scope=S.btn(filters,_scopes[_scope],"filter",_choose_scope,"按参数类别或所属阶段筛选","outline",S.SUB,35)
	scope.name="ParameterFilter"
	scope.clip_text=true
	scope.custom_minimum_size.x=158
	_split=BoxContainer.new()
	_split.add_theme_constant_override("separation",14)
	_split.size_flags_vertical=Control.SIZE_EXPAND_FILL
	ui.body.add_child(_split)
	var list:=S.col(_split,7)
	list.size_flags_vertical=Control.SIZE_EXPAND_FILL
	S.fill(list)
	list.size_flags_stretch_ratio=1.18
	var bar:=S.row(list,8)
	_count=S.cut(S.label(bar,"",13,S.SUB,true))
	_overrides=S.btn(bar,"","filter",_toggle_edited,"只看已覆盖的参数","ink",S.ACCENT,28)
	tree=Tree.new()
	tree.name="ParameterList"
	tree.size_flags_vertical=Control.SIZE_EXPAND_FILL
	tree.columns=2
	tree.select_mode=Tree.SELECT_ROW
	tree.hide_root=true
	tree.set_column_expand_ratio(0,3)
	tree.set_column_expand_ratio(1,1)
	tree.set_column_custom_minimum_width(1,62)
	tree.set_column_clip_content(0,true)
	tree.set_column_clip_content(1,true)
	tree.add_theme_stylebox_override("panel",S.box(S.BG,8,S.EDGE,8,7))
	tree.add_theme_color_override("font_selected_color",S.ACCENT)
	for target in ["selected","selected_focus"]:
		tree.add_theme_stylebox_override(target,S.box(S.BG.lerp(S.ACCENT,.17),6))
	tree.add_theme_constant_override("v_separation",8)
	tree.add_theme_constant_override("h_separation",7)
	tree.add_theme_constant_override("item_margin",13)
	tree.add_theme_font_override("font",S.font())
	tree.add_theme_font_size_override("font_size",14)
	list.add_child(tree)
	var pane:=S.panel(_split,S.CARD,16,15,9,S.EDGE)
	S.fill(pane)
	details=S.col(pane,10)
	tree.item_selected.connect(_selected)
	tree.item_activated.connect(func():if is_instance_valid(value_input):ui.focus(value_input))
	tree.resized.connect(_scroll,CONNECT_DEFERRED)
	search.text_changed.connect(_search)
	search.gui_input.connect(_navigate)
	_clear=S.btn(ui.footer,"清空覆盖","repeat",_clear_all,"清空本次所有输入","quiet",S.SUB,34)
	ui.footer.move_child(_clear,0)
	var copy:=S.btn(ui.footer,"复制调用示例","copy",_copy_example,"复制含当前覆盖值的 GDScript 调用示例","outline",S.SUB,34)
	copy.name="CopyInvocation"
	ui.footer.move_child(copy,1)
	_split.resized.connect(_layout)
	_layout()
	_search(query)
	ui.focus(search)

func _layout():
	if not is_instance_valid(_split):return
	_split.vertical=_split.size.x<682 and _split.size.x>0
	host.ui.desired_size.y=810 if _split.vertical else 656
	host.ui.resize_modal()
	tree.custom_minimum_size.y=164 if _split.vertical else 235
	_clear.text="清空覆盖" if _split.size.x>=450 else ""

func _navigate(event:InputEvent):
	if not event is InputEventKey or not event.pressed or event.keycode not in [KEY_UP,KEY_DOWN]:return
	if _rows.is_empty():return
	var keys:=_rows.keys()
	var index:=posmod(keys.find(chosen)+(1 if event.keycode==KEY_DOWN else -1),keys.size())
	select_key(keys[index])
	search.accept_event()

func _choose_scope():
	host.ui.choices(scope,_scopes,_filter,_scope)

func _filter(key:String):
	_scope=key
	scope.text=_scopes[key]
	_search(search.text)

func _toggle_edited():
	_filter("" if _scope=="@" else "@")

func _search(text:String):
	tree.clear()
	_rows.clear()
	var root:=tree.create_item()
	var groups:={}
	var query:=text.to_lower().strip_edges()
	for key in entries:
		var e:Dictionary=entries[key]
		if _scope=="@":
			if not _draft.has(key):continue
		elif _scope!="" and _scope!=e.section and _scope!="/"+e.phase:continue
		if query!="" and not _terms[key].contains(query):continue
		var group:String="/"+e.phase if _names.has(e.phase) else e.section
		if not groups.has(group):
			var parent:=tree.create_item(root)
			parent.set_text(0,_scopes[group])
			parent.set_custom_color(0,S.SUB)
			parent.set_selectable(0,false)
			parent.set_selectable(1,false)
			groups[group]=parent
		var row:=tree.create_item(groups[group])
		row.set_text(0,e.name)
		row.set_icon(0,S.ic(D.GLYPHS[e.section],COLORS.get(e.section,S.SUB),16))
		row.set_custom_color(0,S.INK)
		row.set_metadata(0,key)
		row.set_tooltip_text(0,key)
		row.set_text_alignment(1,HORIZONTAL_ALIGNMENT_RIGHT)
		_rows[key]=row
		_row_value(key)
	if not _rows.has(chosen):chosen="" if _rows.is_empty() else _rows.keys().front()
	if chosen!="":select_key(chosen)
	else:
		S.clear(details)
		S.note(details,"尚未输入覆盖值。" if _scope=="@" and _draft.is_empty() else "没有匹配的参数。试试其他关键词或筛选条件。")
		S.btn(details,"显示全部参数","repeat",_reset_search,"","tint")
	_counts()

func _reset_search():
	search.text=""
	_filter("")

func select_key(key:String):
	if not _rows.has(key):return
	var row:TreeItem=_rows[key]
	row.get_parent().collapsed=false
	row.select(0)
	_scroll.call_deferred()

func _scroll():
	if is_instance_valid(tree) and tree.is_inside_tree() and tree.get_selected():tree.scroll_to_item(tree.get_selected(),true)

func _row_value(key:String):
	if not _rows.has(key):return
	var row:TreeItem=_rows[key]
	var info:Dictionary=entries[key]
	var changed:=_draft.has(key)
	var inherited:bool=not changed and info.section=="phases" and _draft.has(info.attribute)
	var value:String=_draft[key] if changed else (_draft[info.attribute] if inherited else _default(info))
	row.set_text(1,value if changed or info.default!=null else "公式")
	row.set_tooltip_text(1,("继承全局覆盖  " if inherited else "")+value)
	var color:Color=S.ACCENT if changed else (S.SKY if inherited else S.FAINT)
	row.set_custom_color(1,S.RED if (changed or inherited) and not S.valid_number(value) else color)

func _default(info:Dictionary)->String:
	return info.formula if info.default==null else str(info.default).trim_suffix(".0")

func _counts():
	_count.text="%d / %d 个参数"%[_rows.size(),entries.size()]
	_overrides.text="已覆盖  "+str(_draft.size()) if _scope!="@" else "查看全部"
	_clear.disabled=_draft.is_empty()

func _selected():
	var row:=tree.get_selected()
	if not row or not row.get_metadata(0) is String:return
	chosen=row.get_metadata(0)
	var info:Dictionary=entries[chosen]
	S.clear(details)
	var color:Color=COLORS.get(info.section,S.SUB)
	var heading:=S.row(details,7)
	S.icon(heading,D.GLYPHS[info.section],color,19)
	S.cut(S.label(heading,info.name,16,S.INK,true))
	S.chip(heading,D.TITLES[info.section],color)
	if _names.has(info.phase):S.cut(S.label(details,"所属阶段   "+_names[info.phase]+"  ·  "+info.phase,13,S.SUB))
	var key_box:=S.row(S.panel(details,S.BG,10,7,6,S.EDGE),6)
	var text:=S.note(key_box,chosen,S.ACCENT,14)
	text.add_theme_font_override("font",S.font(false,true))
	text.max_lines_visible=3
	text.tooltip_text=chosen
	text.mouse_filter=Control.MOUSE_FILTER_PASS
	S.btn(key_box,"复制键","copy",host.copy_text.bind(chosen),"复制调用键 "+chosen,"ink",S.ACCENT,29).name="CopyParameterKey"
	var value:=_default(info)
	var formula:bool=info.formula!=""
	S.label(details,"默认公式" if formula else "默认值",13,S.SUB)
	var raw:=S.note(details,info.formula if formula else value,S.GOLD if formula else S.INK,15)
	raw.add_theme_font_override("font",S.font(false,true))
	raw.max_lines_visible=3
	raw.text_overrun_behavior=TextServer.OVERRUN_TRIM_ELLIPSIS
	raw.tooltip_text=raw.text
	raw.mouse_filter=Control.MOUSE_FILTER_PASS
	S.line(details)
	var title:=S.row(details)
	S.cut(S.label(title,"本次覆盖",14,S.INK,true))
	_reset=S.btn(title,"恢复默认","repeat",_reset_value,"清除此项覆盖","quiet",S.SUB,27)
	var placeholder:="沿用默认公式" if formula else "沿用 "+value
	if info.section=="phases" and _draft.has(info.attribute):placeholder="继承全局覆盖  "+_draft[info.attribute]
	value_input=S.entry(details,_draft.get(chosen,""),placeholder,true)
	value_input.name="ParameterValue"
	value_input.clear_button_enabled=true
	value_input.text_changed.connect(_edit)
	_status=S.note(details,"",S.SUB,13)
	_hint()

func _hint():
	var info:Dictionary=entries[chosen]
	var hint:="输入数值后，点击「带入试算」查看结果。"
	if info.section=="attributes":hint="全局属性作用于整个能力，指定阶段的局部值优先。"
	elif info.section=="phases" and info.field.begins_with("attr."):hint="只在当前阶段使用这个属性值，其他阶段仍读取全局属性。"
	elif info.formula!="":hint="填写后直接使用此值，清空后恢复公式计算。"
	elif info.field in ["delay","duration","interval"]:hint="时间单位为秒。"
	elif info.field=="stacks":hint="层数须为正整数。"
	elif info.field=="chance":hint="概率范围为 0 到 1，1 代表必定触发。"
	var invalid:bool=_draft.has(chosen) and not S.valid_number(_draft[chosen])
	value_input.add_theme_color_override("font_color",S.RED if invalid else S.ACCENT)
	_status.text="请输入有效数字。" if invalid else hint
	_status.add_theme_color_override("font_color",S.RED if invalid else S.SUB)
	_reset.disabled=not _draft.has(chosen)

func _edit(text:String):
	var raw:=text.strip_edges().replace("，",".").replace(",",".")
	if raw.is_empty():_draft.erase(chosen)
	else:_draft[chosen]=raw
	host.ui.error.hide()
	_hint()
	_row_value(chosen)
	for key in _inheritors.get(chosen,[]):_row_value(key)
	_counts()

func _reset_value():
	value_input.text=""
	_edit("")
	if _scope=="@":
		_search(search.text)
		return
	host.ui.focus(value_input)

func _clear_all():
	_draft.clear()
	host.ui.error.hide()
	_search(search.text)

func _values()->Dictionary:
	var values:={}
	for key in _draft:
		if not S.valid_number(_draft[key]):
			chosen=key
			_reset_search()
			host.ui.fail("请检查 "+key+" 的数值")
			host.ui.focus(value_input)
			return {}
		values[key]=_draft[key].to_float()
	var problem:String=API.Parameters.check(ability,values)
	if problem!="":
		host.ui.fail(problem)
		return {}
	return values

func trial():
	if not is_same(ability,host.doc.ability):
		host.notify_user("当前能力已变化，请重新选择参数",S.GOLD)
		host.ui.close()
		return
	var values:=_values()
	if values.size()!=_draft.size():return
	var catalog:Dictionary=host.doc.catalog.duplicate()
	catalog.abilities=catalog.abilities.duplicate()
	catalog.abilities[host.doc.current]=API.Parameters.apply(ability,values)
	var query:=search.text
	host.show_simulation(catalog,"外部试算 · %d 项覆盖"%values.size())
	var back:=S.btn(host.ui.footer,"调整参数","back",_show.bind(query),"返回并保留参数输入","tint",S.ACCENT,34)
	back.name="AdjustParameters"
	host.ui.footer.move_child(back,0)

func example(values:Dictionary)->String:
	var lines:=PackedStringArray([
		"# 初始化时配置一次，后续调用复用同一个 api。",
		"var api = preload(\"res://addons/ef_ability/runtime/ability_api.gd\").new()",
		"var file = api.load_catalog()",
		"if file.ok and not api.has_errors(api.configure(file.data)):",
		"    var id = "+JSON.stringify(ability.id),
		"    var overrides = "+JSON.stringify(values,"",false,true)])
	if values.is_empty() and chosen!="":
		var n:Variant=entries[chosen].default
		lines.append("    # overrides[%s] = %s"%[JSON.stringify(chosen),str(n if n!=null else 1.0)])
	lines.append_array(PackedStringArray([
		"    var ref = api.make_reference(id, \"Source.Environment\", \"example\", overrides)",
		"    var plan = api.resolve_reference(ref)",
		"    if plan.ok:",
		"        print(plan.definition, plan.changes)",
		"    else:",
		"        print(plan.error)"]))
	return "\n".join(lines)

func _copy_example():
	var values:=_values()
	if values.size()==_draft.size():host.copy_text(example(values))
