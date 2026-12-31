@tool
extends RefCounted
const Art = preload("../items/art.gd")
const S = Art.S
const Items = preload("../../runtime/item_api.gd")
const Loot = preload("../../runtime/loot_api.gd")
const Picker = preload("picker.gd")
const FIELD_NAMES := {"chance":"Chance","weight":"Weight","rolls":"Rolls","min":"Minimum","max":"Maximum"}

var host
var picker := Picker.new()
var estimate:Label
var _share:Label
var _quantity_note:Label
var _slider:HSlider
var _chance:LineEdit
var _limit := 0

func build(owner,parent:VBoxContainer):
	host = owner
	var pool:Dictionary = host.doc.pool()
	if pool.is_empty():
		S.note(parent,"选择一个掉落池以编辑参数。")
		return
	var is_pool:bool = host.doc.g<0
	var is_entry:bool = host.doc.e>=0
	var row:Dictionary = host.doc.entry() if is_entry else (pool if is_pool else host.doc.group())
	var weighted:bool = not is_pool and (host.doc.group() if is_entry else pool).mode=="weighted"
	_share = null
	estimate = null
	_quantity_note = null
	var title := S.row(parent,6)
	S.icon(title,"box" if is_entry else ("brand" if is_pool else "grid"),S.ACCENT,19)
	S.cut(S.label(title,"掉落物" if is_entry else ("掉落池" if is_pool else "掉落组"),16,S.INK,true))
	if not is_pool:
		var enabled:bool = row.enabled
		var state := S.btn(title,"已启用" if enabled else "已停用","check" if enabled else "pause",
			host.edit.bind("enabled",not enabled,true),"停用后不参与判定及权重分配" if enabled else "恢复参与抽取","tint",S.ACCENT if enabled else S.GOLD,28)
		state.name = "LootEnabled"
		var index:int = host.doc.e if is_entry else host.doc.g
		var total:int = host.doc.group().entries.size() if is_entry else pool.groups.size()
		S.btn(title,"","up",host.move_selected.bind(-1),"上移","quiet",S.SUB,27).disabled = index==0
		S.btn(title,"","down",host.move_selected.bind(1),"下移","quiet",S.SUB,27).disabled = index==total-1
		if not is_entry:S.btn(title,"","copy",host.duplicate_selected,"复制掉落组","quiet",S.SUB,27)
		S.btn(title,"","trash",host.remove_selected,"移除掉落物" if is_entry else "删除掉落组","ink",S.RED,27)
	else:
		S.chip(title,"%d 个掉落组"%pool.groups.size(),S.SKY,"grid")
	if is_entry:
		_item(parent,row)
	else:
		_identity(parent,row,is_pool)
	_probability(parent,row,weighted,is_pool,is_entry)
	if is_entry:
		if _limit>0:_quantity(parent,row)
	else:
		_mode(parent,row,is_pool)
		if is_pool:
			S.btn(parent,"添加掉落组","plus",host.add_group,"","tint").disabled = pool.groups.size()>=Loot.MAX_GROUPS
		else:
			S.btn(parent,"添加掉落物","plus",pick.bind(host),"从物品工坊中选择","tint").disabled = row.entries.size()>=Loot.MAX_ENTRIES

func pick(owner,replace:=false):
	if owner.doc.group().is_empty() or (replace and owner.doc.entry().is_empty()):
		owner.notify_user("请先选择掉落组",S.GOLD)
		return
	picker.open(owner,replace)

func _card(parent:Control)->VBoxContainer:
	return S.col(S.panel(parent,S.CARD,13,12,9,S.EDGE),9)

func _identity(parent:Control,row:Dictionary,is_pool:bool):
	var card := _card(parent)
	for key in ["name","id"]:
		var line := S.row(card,7)
		var is_id:bool = key=="id"
		S.label(line,"ID" if is_id else "名称",13,S.SUB).custom_minimum_size.x = 34
		var field := S.entry(line,row[key],"唯一 ID" if is_id else "显示名称",is_id)
		field.name = "LootId" if is_id else "LootName"
		field.text_changed.connect(func(value):host.edit(key,value,false,key))
		if is_id:
			field.tooltip_text = "供外部调用的掉落池 ID。改名后请同步更新引用。" if is_pool else "同一掉落池中的组 ID 必须唯一。"
			S.btn(line,"","copy",func():
				DisplayServer.clipboard_set(field.text)
				host.notify_user("已复制 "+field.text,S.ACCENT),"复制 ID","quiet",S.SUB,28)
	if is_pool:
		var bio := TextEdit.new()
		bio.name = "LootDescription"
		bio.placeholder_text = "用途、掉落来源或设计说明…"
		bio.custom_minimum_size.y = 61
		bio.wrap_mode = TextEdit.LINE_WRAPPING_BOUNDARY
		bio.add_theme_font_override("font",S.font())
		bio.text = row.description
		bio.text_changed.connect(func():host.edit("description",bio.text,false,"description"))
		card.add_child(bio)

func _item(parent:Control,row:Dictionary):
	var item:Dictionary = host.item_index.get(row.item_id,{})
	_limit = Loot.quantity_limit(item)
	var card := _card(parent)
	var line := S.row(card,10)
	if item.is_empty():
		S.icon(line,"warn",S.RED,30)
	else:
		var color:Color = Art.COLORS.get(item.rarity,S.SUB)
		var b := Art.tile(line,item.icon,color,50,host.open_item.bind(row.item_id))
		b.tooltip_text = "在物品工坊中查看"
		b.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	var label := S.col(line,2)
	S.fill(label)
	S.cut(S.label(label,item.get("name","物品引用已失效"),15,S.INK if _limit>0 else S.RED,true))
	S.cut(S.label(label,row.item_id,12,S.FAINT,false,true))
	if not item.is_empty():S.chip(line,Items.RARITY.get(item.rarity,"未知"),Art.COLORS.get(item.rarity,S.SUB))
	if _limit<1:S.note(card,"请选择可进入背包的有效物品。",S.RED)
	else:
		estimate=S.note(card,"",S.ACCENT,13)
		estimate.tooltip_text="每次开启时至少获得一次的概率，合并本池所有组和轮次。期望件数包含空掉落。"
		estimate.mouse_filter=Control.MOUSE_FILTER_PASS
	var actions := S.row(card,6)
	S.fill(S.btn(actions,"更换物品","repeat",pick.bind(host,true),"改为引用其他物品","tint",S.ACCENT,28)).name = "ReplaceItem"
	if not item.is_empty():
		S.fill(S.btn(actions,"编辑源","next",host.open_item.bind(row.item_id),"在物品工坊中编辑","ink",S.SUB,28)).name = "EditItem"

func _probability(parent:Control,row:Dictionary,weighted:bool,is_pool:bool,is_entry:bool):
	var card := _card(parent)
	var top := S.row(card,7)
	S.icon(top,"target",S.ACCENT,17)
	S.cut(S.label(top,"整池触发率" if is_pool else ("物品掉落率" if is_entry else "组触发率"),14,S.INK,true))
	_chance = _number(top,"chance",row.chance,100)
	_chance.size_flags_horizontal = Control.SIZE_FILL
	_chance.custom_minimum_size.x = 94
	S.label(top,"%",14,S.ACCENT,true,true)
	_slider = HSlider.new()
	_slider.name = "ChanceSlider"
	_slider.min_value = 0
	_slider.max_value = 100
	_slider.step = .0001
	_slider.value = row.chance
	_slider.scrollable = false
	_slider.mouse_default_cursor_shape = Control.CURSOR_HSIZE
	_slider.custom_minimum_size.y = 19
	_slider.add_theme_stylebox_override("slider",S.box(S.LINE,3,S.CLEAR,0,3))
	for state in ["grabber_area","grabber_area_highlight"]:
		_slider.add_theme_stylebox_override(state,S.box(S.ACCENT,3,S.CLEAR,0,3))
	_slider.add_theme_icon_override("grabber",S.ic("target",S.ACCENT,17))
	_slider.add_theme_icon_override("grabber_highlight",S.ic("target",S.INK,17))
	_slider.tooltip_text = "拖动调整，右上方可精确输入至小数点后四位"
	card.add_child(_slider)
	_slider.value_changed.connect(func(n):_set_chance(snappedf(n,.1),"chance_slider"))
	var presets := S.row(card,3)
	for percent in [0,1,10,25,50,100]:
		var preset := S.btn(presets,"%d%%"%percent,"",_set_chance.bind(percent,""),"设置为 %d%%"%percent,"quiet",S.SUB,25)
		preset.add_theme_font_size_override("font_size",12)
		S.fill(preset)
	if weighted:
		S.line(card)
		var line := S.row(card,7)
		S.label(line,"权重",13,S.SUB)
		var weight := _number(line,"weight",row.weight,Loot.MAX_WEIGHT)
		weight.size_flags_horizontal = Control.SIZE_FILL
		weight.custom_minimum_size.x = 92
		_share = S.cut(S.label(line,"",13,S.GOLD,true))
		_share.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		_share.tooltip_text = "本项权重占所有已启用同级项的比重"
		_update_share()
		S.note(card,"先按权重选中，再判定概率。未命中时本轮落空。",S.SUB,12)
	elif is_pool:
		S.note(card,"每次调用仅判定一次，触发后才执行下方抽取轮次。",S.SUB,12)
	else:
		S.note(card,"每轮独立判定一次。命中后发放物品。" if is_entry else "每轮独立判定一次。命中后执行组内抽取。",S.SUB,12)

func _set_chance(value:float,key:String):
	_slider.set_value_no_signal(value)
	_chance.text = S.dec(value,4)
	_chance.set_meta("committed",_chance.text)
	_chance.add_theme_color_override("font_color",S.INK)
	host.edit("chance",value,false,key)

func _update_share():
	if _share==null:return
	var item:bool = host.doc.e>=0
	var data:Dictionary = host.doc.entry() if item else host.doc.group()
	var siblings:Array = host.doc.group().entries if item else host.doc.pool().groups
	var percent := Loot.share(data,siblings)
	var share := S.dec(percent,4)+"%"
	if percent>0 and percent<.0001:share="< 0.0001%"
	if percent<100 and percent>99.9999:share="> 99.9999%"
	_share.text = "选中率  "+share if data.enabled else "已停用"

func _mode(parent:Control,row:Dictionary,is_pool:bool):
	var card := _card(parent)
	var line := S.row(card,7)
	S.icon(line,"chain",S.SKY,17)
	S.label(line,"掉落组抽取" if is_pool else "组内物品抽取",14,S.INK,true)
	var opts := S.row(card,6)
	for mode in Loot.MODES:
		var active:bool = row.mode==mode
		var b := S.btn(opts,Loot.MODES[mode],"check" if active else "",host.edit.bind("mode",mode,true),"","tint" if active else "quiet",S.ACCENT,31)
		b.name = "LootMode_"+mode
		S.fill(b)
		S.center_contents(b)
	var noun := "组" if is_pool else "物品"
	var hint := "每轮逐一判定所有已启用的%s，可同时命中多项。"%noun
	if row.mode=="weighted":
		hint = "每轮按权重选一个%s，再判定其概率。多轮可重复选中。"%noun
	S.note(card,hint,S.SUB,12)
	var rolls := S.row(card,6)
	S.cut(S.label(rolls,"触发后抽取轮次",13,S.SUB))
	_stepper(rolls,"rolls",row.rolls,Loot.MAX_ROLLS)

func _quantity(parent:Control,row:Dictionary):
	var card := _card(parent)
	var bar := S.row(card,6)
	S.icon(bar,"box",S.GOLD,17)
	S.cut(S.label(bar,"单次掉落数量",14,S.INK,true))
	S.chip(bar,"上限 %d"%_limit,S.GOLD)
	if _limit==1 and row.min==1 and row.max==1:
		S.note(card,"每次命中固定掉落 1 件。",S.SUB,13)
		return
	var fields := S.row(card,12)
	for key in ["min","max"]:
		var col := S.col(fields,4)
		S.fill(col)
		S.label(col,"最少" if key=="min" else "最多",13,S.SUB)
		_number(col,key,row[key],_limit)
	_quantity_note = S.note(card,"",S.SUB,12)
	_update_quantity()

func _update_quantity():
	if _quantity_note==null:return
	var e:Dictionary = host.doc.entry()
	var ok:bool = e.min<=e.max and e.min>=1 and e.max<=_limit
	_quantity_note.add_theme_color_override("font_color",S.SUB if ok else S.RED)
	if not ok:
		_quantity_note.text = "最少不能超过最多，数量需在 1 至 %d 之间。"%_limit
	elif e.min==e.max:
		_quantity_note.text = "每次命中固定掉落 %d 件。"%e.min
	else:
		_quantity_note.text = "在 %d 至 %d 件之间等概率取整，含两端。"%[e.min,e.max]

func _stepper(line:Control,key:String,value:float,limit:int):
	var minus := S.btn(line,"","minus",Callable(),"减少一轮","quiet",S.SUB,27)
	var input := _number(line,key,value,limit)
	input.size_flags_horizontal = Control.SIZE_FILL
	input.custom_minimum_size.x = 65
	var plus := S.btn(line,"","plus",Callable(),"增加一轮","quiet",S.SUB,27)
	var refresh := func(text:String):
		minus.disabled = text.to_int()<=1
		plus.disabled = text.to_int()>=limit
	input.text_changed.connect(refresh)
	input.focus_exited.connect(func():refresh.call(input.text))
	refresh.call(input.text)
	for btn in [minus,plus]:
		var delta := -1 if btn==minus else 1
		btn.pressed.connect(func():
			input.text = str(clampi(input.text.to_int()+delta,1,limit))
			input.text_changed.emit(input.text))

func _number(parent:Control,key:String,value:float,limit:int)->LineEdit:
	var chance := key=="chance"
	var field := S.entry(parent,S.dec(value,4),"",true)
	field.name = FIELD_NAMES[key]
	field.custom_minimum_size.y = 32
	field.alignment = HORIZONTAL_ALIGNMENT_CENTER
	field.tooltip_text = "请输入 0 至 100，最多四位小数" if chance else "请输入 1 至 %d 的整数"%limit
	field.set_meta("committed",field.text)
	field.focus_entered.connect(func():field.set_meta("original",field.text))
	field.text_changed.connect(func(raw:String):
		var text := raw.strip_edges()
		var valid := text.is_valid_int() and text.to_int()>=1 and text.to_int()<=limit
		if chance:
			valid = S.valid_number(text) and Loot.valid_chance(text.to_float())
		field.add_theme_color_override("font_color",S.INK if valid else S.RED)
		# Never keep a valid prefix (e.g. 10 when typing 101%) in a draft or a save.
		if not valid:text=field.get_meta("original",field.get_meta("committed"))
		field.set_meta("committed",text)
		if chance:
			_slider.set_value_no_signal(text.to_float())
			host.edit(key,text.to_float(),false,key)
		else:
			host.edit(key,text.to_int(),false,key)
			if key=="weight":_update_share()
			if key=="min" or key=="max":_update_quantity())
	field.text_submitted.connect(func(_text):field.release_focus())
	field.focus_exited.connect(func():
		if not field.is_inside_tree() or not field.is_visible_in_tree():return
		if field.text!=field.get_meta("committed"):
			field.text = field.get_meta("committed")
			field.add_theme_color_override("font_color",S.INK)
			host.notify_user(field.tooltip_text,S.GOLD))
	return field
