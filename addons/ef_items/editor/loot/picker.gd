@tool
extends RefCounted
## Keep picks in click order across searches and category changes.
const Art = preload("../items/art.gd")
const S = Art.S
const Items = preload("../../runtime/item_api.gd")
const Loot = preload("../../runtime/loot_api.gd")

var host
var search:LineEdit
var list:ItemList
var matches := []
var selected := []
var _terms := {}
var _filters := {}
var _kind := ""
var _replace := false
var _current := -1
var _limit := 0
var _clear:Button
var _status:Label
var _detail:Label

func open(owner, replace:bool):
	host = owner
	_replace = replace
	selected.clear()
	_terms.clear()
	_filters.clear()
	var taken := {}
	var group:Dictionary = host.doc.group()
	for e in group.entries:
		taken[e.item_id] = true
	_limit = 1 if replace else Loot.MAX_ENTRIES - group.entries.size()
	if _limit < 1:
		host.notify_user("掉落组已满，请先移除部分掉落物", S.GOLD)
		return
	for id in host.item_index:
		var item:Dictionary = host.item_index[id]
		if taken.has(id) or Loot.quantity_limit(item) < 1:continue
		_terms[id] = " ".join([item.name,id,_type(item),Items.RARITY.get(item.rarity,"")," ".join(item.tags)]).to_lower()
	var ui = host.ui
	ui.show(("替换掉落物" if replace else "添加掉落物")+"  ·  "+group.name,"box",635,587,"替换" if replace else "添加",accept)
	search = S.entry(ui.body,"","搜索物品名称、ID、品质或标签…")
	search.name = "LootSearch"
	search.clear_button_enabled = true
	search.right_icon = S.ic("search",S.FAINT)
	var tabs := S.row(ui.body,5)
	for k in ["","equipment","item","consumable"]:
		var b := S.btn(tabs,Items.KINDS.get(k,"全部"),"",_category.bind(k),"","quiet",S.SUB,29)
		b.name = "LootKind_"+k
		_filters[k] = S.fill(b)
	list = ItemList.new()
	list.name = "LootResults"
	list.select_mode = ItemList.SELECT_SINGLE if replace else ItemList.SELECT_TOGGLE
	list.fixed_icon_size = Vector2i(26,26)
	list.custom_minimum_size.y = 145
	list.size_flags_vertical = Control.SIZE_EXPAND_FILL
	list.add_theme_stylebox_override("panel",S.box(S.BG,8,S.EDGE,6,6))
	list.add_theme_stylebox_override("cursor",S.box(S.CLEAR,6,Color(S.ACCENT,.55)))
	for state in ["selected","selected_focus","hovered_selected","hovered_selected_focus"]:
		list.add_theme_stylebox_override(state,S.box(S.PANE.lerp(S.ACCENT,.15),6))
	list.add_theme_color_override("font_color",S.INK)
	list.add_theme_color_override("font_selected_color",S.ACCENT)
	list.add_theme_constant_override("v_separation",12)
	list.add_theme_constant_override("h_separation",10)
	ui.body.add_child(list)
	var bar := S.row(ui.body)
	_status = S.cut(S.label(bar,"",13,S.SUB))
	_clear = S.btn(bar,"清空已选","cross",_reset,"","ink",S.SUB,26)
	_detail = S.note(ui.body,"",S.FAINT)
	_detail.custom_minimum_size.y = 42
	_detail.max_lines_visible = 2
	_detail.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	search.text_changed.connect(_filter)
	search.gui_input.connect(_navigate)
	list.item_selected.connect(_describe)
	list.multi_selected.connect(_toggle)
	list.item_activated.connect(_activate)
	_category("")

func _category(kind:String):
	_kind = kind
	for key in _filters:
		var b:Button = _filters[key]
		b.add_theme_stylebox_override("normal",S.box(Color(S.ACCENT,.12) if key==kind else S.CLEAR,6))
		b.add_theme_color_override("font_color",S.ACCENT if key==kind else S.SUB)
	_filter(search.text)
	host.ui.focus(search)

func _type(item:Dictionary)->String:
	if item.kind=="equipment":
		return "装备 · "+Items.SLOTS.get(item.properties.slot,"未指定")
	return Items.KINDS.get(item.kind,"")

func _caption(id:String)->String:
	var item:Dictionary = host.item_index[id]
	return ("✓   " if selected.has(id) else "")+item.name+"    ·    "+_type(item)+"    ·    "+id

func _filter(raw:String):
	var words := raw.to_lower().split(" ",false)
	matches.clear()
	_current = -1
	list.clear()
	for id in _terms:
		var item:Dictionary = host.item_index[id]
		if _kind!="" and _kind!=item.kind:continue
		var found := true
		for word in words:
			if not _terms[id].contains(word):
				found = false
				break
		if not found:continue
		var i := list.add_item(_caption(id),Art.texture(item.icon))
		list.set_item_tooltip(i,item.name+"  ·  "+id+"\n"+item.description)
		list.set_item_custom_fg_color(i,Art.COLORS.get(item.rarity,S.INK))
		matches.append(id)
		if selected.has(id):list.select(i,false)
	_detail.tooltip_text = ""
	if matches.is_empty():
		_detail.text = "没有可添加的物品。本组已有物品和环境交互道具不参与选择。" if _terms.is_empty() else "没有匹配的物品。试试切换分类或清空搜索。"
	elif _replace or not words.is_empty():
		_focus(0)
	else:
		_detail.text = "按选择顺序添加，切换分类或搜索时保留已选物品。"
		list.select(0,false)
		if not selected.has(matches[0]):list.deselect(0)
	list.ensure_current_is_visible.call_deferred()
	_update_status()

func _update_status():
	var count := selected.size()
	_status.text = "%d 项可选"%matches.size()
	if not _replace:_status.text += "    ·    单击多选，双击确认"
	_clear.visible = count>0
	_clear.tooltip_text = "、".join(selected.map(func(id):return host.item_index[id].name))
	var button:Button = host.ui.primary
	button.disabled = count==0 and _current<0
	if _replace:return
	button.text = "添加已选  ·  %d"%count if count>0 else ("添加当前项" if _current>=0 else "添加已选")
	if count>_limit:
		button.disabled = true
		host.ui.fail("本组还可添加 %d 项，请减少选择"%_limit)
	else:host.ui.error.hide()

func _reset():
	selected.clear()
	_filter(search.text)

func _describe(i:int):
	if i<0 or i>=matches.size():return
	if _current>=0:list.set_item_custom_bg_color(_current,S.CLEAR)
	_current = i
	if not list.is_selected(i):list.set_item_custom_bg_color(i,S.HOVER)
	var item:Dictionary = host.item_index[matches[i]]
	var details := "%s  ·  %s  ·  单次最多 %d 件"%[Items.RARITY.get(item.rarity,""),_type(item),Loot.quantity_limit(item)]
	_detail.text = (details+"     "+item.description).strip_edges()
	_detail.tooltip_text = _detail.text

func _focus(i:int):
	list.select(i,_replace)
	if not _replace and not selected.has(matches[i]):list.deselect(i)
	_describe(i)

func _toggle(i:int,active:bool):
	var id:String = matches[i]
	if active and not selected.has(id):selected.append(id)
	if not active:selected.erase(id)
	list.set_item_text(i,_caption(id))
	_describe(i)
	if not active:
		list.set_item_custom_bg_color(i,S.CLEAR)
		_current = -1
	_update_status()

func _navigate(e:InputEvent):
	if matches.is_empty() or not e is InputEventKey or not e.pressed:return
	if e.keycode not in [KEY_UP,KEY_DOWN]:return
	var i := posmod(_current+(1 if e.keycode==KEY_DOWN else -1),matches.size())
	if _current<0 and e.keycode==KEY_UP:i = matches.size()-1
	_focus(i)
	list.ensure_current_is_visible()
	_update_status()
	search.accept_event()

func _activate(i:int):
	if not _replace and not selected.has(matches[i]):selected.append(matches[i])
	_describe(i)
	_update_status()
	accept()

func accept():
	if not is_instance_valid(list) or not list.is_visible_in_tree() or host.ui.primary.disabled:return
	var ids := selected.duplicate()
	if ids.is_empty():
		if _current<0:return
		ids.append(matches[_current])
	host.ui.close()
	host.add_entries(ids,_replace)
