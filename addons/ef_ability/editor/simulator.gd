@tool
extends HBoxContainer
## 编辑器试算面板。输入只保存在当前窗口，定位由外层工作区处理。

signal locate(id: String, section: String, index: int)

const S = preload("res://addons/ef_ability/editor/skin.gd")
const Preview = preload("res://addons/ef_ability/editor/preview.gd")
const CuePreview = preload("cue_preview.gd")

var _catalog := {}
var _id := ""
var _names := {}
var _fields := {}
var _defaults := {}
var _tag_buttons := {}
var _subjects := {}
var _pools := {}
var _stage: CuePreview
var _left: VBoxContainer
var _tags: LineEdit
var _seed: LineEdit
var _event: OptionButton
var _summary: Label
var _trace: VBoxContainer
var _trace_scroll: ScrollContainer
var _pending := false


func _init() -> void:
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	size_flags_vertical = Control.SIZE_EXPAND_FILL
	custom_minimum_size.y = 250
	add_theme_constant_override("separation", 14)
	resized.connect(_resize_left)


func configure(catalog: Dictionary, id: String) -> void:
	S.clear(self)
	_catalog = catalog
	_id = id
	_names.clear()
	_fields.clear()
	_defaults.clear()
	_tag_buttons.clear()
	_subjects.clear()
	_pools = {"stacks":{}, "cooldowns":{}}
	var current := {}
	if catalog.get("abilities") is Array:
		for a in catalog.abilities:
			if a is Dictionary and a.get("id") is String:
				_names[a.id] = a.name if a.get("name") is String else a.id
				if a.id == id:
					current = a
	_left = S.col(self, 9)
	_resize_left()
	_inputs(current)
	S.line(self, true)
	var right := S.col(self, 9)
	S.fill(right)
	var heading := S.row(right, 7)
	heading.custom_minimum_size.y = 29
	S.icon(heading, "event", S.ACCENT)
	S.label(heading, "试算轨迹", 15, S.INK, true)
	_summary = S.cut(S.label(heading, "", 12, S.SUB))
	_summary.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_stage = CuePreview.new()
	right.add_child(_stage)
	var card := S.panel(right, S.BG, 4, 4, 9, S.EDGE)
	card.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_trace_scroll = S.scroll(card)
	_trace = S.col(_trace_scroll, 0)
	_trace.name = "Trace"
	S.fill(_trace)
	S.note(right, "点击记录定位配置。试算会扣除消耗，效果值不回写。表现仅为时序示意。", S.FAINT, 12)
	_update_trace()


func _resize_left() -> void:
	if is_instance_valid(_left):
		_left.custom_minimum_size.x = clampf(roundf(size.x * 0.31), 192, 288)


func _inputs(ability: Dictionary) -> void:
	var heading := S.row(_left, 7)
	S.icon(heading, "inspect", S.ACCENT)
	S.label(heading, "试算参数", 15, S.INK, true)
	S.gap(heading)
	var reset := S.btn(heading, "重置", "repeat", _reset, "恢复所有试算输入", "quiet", S.SUB, 29)
	reset.name = "Reset"
	var scroll := S.scroll(_left)
	var col := S.col(scroll, 10)
	S.fill(col)
	var attr_box := S.col(S.panel(col, S.CARD, 10, 10, 8), 6)
	S.label(attr_box, "属性覆盖", 13, S.SUB, true)
	if ability.get("attributes") is Array:
		for attr in ability.attributes.slice(0, Preview.MAX_ITEMS):
			if not attr is Dictionary or not attr.get("key") is String:
				continue
			var key: String = attr.key
			if key.is_empty() or _fields.has(key):
				continue
			var line := S.row(attr_box, 6)
			var title: String = attr.name if attr.get("name") is String else key
			var label := S.cut(S.label(line, title, 13))
			var value := str(attr.get("value", "")).trim_suffix(".0")
			var field := _number_input(line, value)
			field.tooltip_text = "%s · 默认 %s\n↑ ↓ 微调，按住 Shift 加速" % [key, value]
			label.tooltip_text = field.tooltip_text
			label.mouse_filter = Control.MOUSE_FILTER_PASS
			_fields[key] = field
			_defaults[key] = value
	if _fields.is_empty():
		S.note(attr_box, "当前能力没有可覆盖的属性", S.FAINT, 12)
	var pending := [ability]
	var visited := {}
	var by_id := {}
	for a in _catalog.get("abilities",[]):
		if a is Dictionary and a.has("id"): by_id[a.id] = a
	while not pending.is_empty():
		var node: Dictionary = pending.pop_back()
		if node.is_empty() or visited.has(node.id): continue
		visited[node.id] = true
		for link in node.get("chains",[]):
			if by_id.has(link.to): pending.append(by_id[link.to])
		for cost in node.get("costs",[]):
			if cost.kind == "attribute": continue
			var pool: Dictionary = _pools[Preview.Rules.POOLS[cost.kind]]
			if pool.has(cost.key): continue
			var group := S.col(col,3)
			var title := "初始层数" if cost.kind == "stack" else "冷却剩余秒数"
			S.label(group,title,13,S.SUB,true)
			var line := S.row(group,5)
			var caption := S.cut(S.label(line,cost.key,12,S.SKY))
			caption.tooltip_text = cost.key
			caption.mouse_filter = Control.MOUSE_FILTER_PASS
			pool[cost.key] = _number_input(line,"0")
			pool[cost.key].tooltip_text = cost.key
	var events := S.col(col, 5)
	S.label(events, "入口事件", 13, S.SUB, true)
	_event = OptionButton.new()
	_event.name = "EntryEvent"
	_event.fit_to_longest_item = false
	_event.clip_text = true
	_event.custom_minimum_size.y = 33
	_event.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	_event.add_item("手动激活")
	_event.set_item_metadata(0, "")
	_event.tooltip_text = "手动激活从第一阶段开始，选择事件则检查对应监听条件"
	var seen := {}
	if ability.get("events") is Array:
		for item in ability.events.slice(0, Preview.MAX_ITEMS):
			if item is Dictionary and item.get("mode") == "listen" and item.get("key") is String:
				if item.key != "" and not seen.has(item.key):
					seen[item.key] = true
					_event.add_item(item.key)
					_event.set_item_metadata(_event.item_count - 1, item.key)
	_event.select(0)
	_event.item_selected.connect(_queue_update)
	events.add_child(_event)
	var tags_box := S.col(col, 5)
	S.label(tags_box, "持有标签", 13, S.SUB, true)
	_tags = S.entry(tags_box, "", "多个标签用逗号分隔")
	_tags.name = "HeldTags"
	_tags.custom_minimum_size.y = 33
	_tags.text_changed.connect(_queue_update)
	if ability.get("tags") is Array:
		for item in ability.tags.slice(0, Preview.MAX_ITEMS):
			if not item is Dictionary or item.get("mode") not in ["block", "require"] or not item.get("key") is String:
				continue
			var key: String = item.key
			if key.is_empty() or _tag_buttons.has(key):
				continue
			var blocked: bool = item.mode == "block"
			var color := S.ORANGE if blocked else S.ACCENT
			var caption := ("阻止  " if blocked else "需要  ") + key
			var b := S.btn(tags_box, caption, "plus", _toggle_tag.bind(key), "切换标签 " + key, "tint", color, 26)
			b.clip_text = true
			b.alignment = HORIZONTAL_ALIGNMENT_LEFT
			b.add_theme_font_size_override("font_size", 12)
			_tag_buttons[key] = [b, color]
	for field in ["source_tags","target_tags","active_tags","blocked_tags"]:
		var caption: String = {"source_tags":"来源标签","target_tags":"目标标签","active_tags":"正在运行的能力标签","blocked_tags":"被其他能力阻止的标签"}[field]
		var group := S.col(col,4)
		S.label(group,caption,13,S.SUB,true)
		var input := S.entry(group,"","多个标签用逗号分隔")
		input.name = field
		input.custom_minimum_size.y = 33
		input.text_changed.connect(_queue_update)
		_subjects[field] = input
	var seed_row := S.row(col, 5)
	S.cut(S.label(seed_row, "随机种子", 13, S.SUB, true))
	_seed = _number_input(seed_row, "1")
	_seed.name = "Seed"
	_seed.tooltip_text = "使用相同整数种子可复现概率结果"
	S.btn(seed_row, "", "next", _step.bind(_seed, 1), "下一个种子", "outline", S.SUB, 30)


func _number_input(parent: Control, initial: String) -> LineEdit:
	var field := S.entry(parent, initial, "", true)
	field.custom_minimum_size = Vector2(80, 31)
	field.size_flags_horizontal = Control.SIZE_FILL
	field.alignment = HORIZONTAL_ALIGNMENT_RIGHT
	field.text_changed.connect(_queue_update)
	field.gui_input.connect(func(ev):
		if ev is InputEventKey and ev.pressed and ev.keycode in [KEY_UP, KEY_DOWN]:
			_step(field, (1 if ev.keycode == KEY_UP else -1) * (10 if ev.shift_pressed else 1))
			field.accept_event())
	return field


func _step(field: LineEdit, delta: int) -> void:
	var value := _numeric_text(field.text)
	if field == _seed:
		field.text = str(value.to_int() + delta)
	else:
		field.text = str(value.to_float() + delta)
	_queue_update()


func _numeric_text(text: String) -> String:
	return text.strip_edges().replace("，", ".").replace(",", ".")


func _reset() -> void:
	for key in _fields:
		_fields[key].text = _defaults[key]
	_tags.text = ""
	for input in _subjects.values(): input.clear()
	for pool in _pools.values():
		for input in pool.values(): input.text = "0"
	_event.select(0)
	_seed.text = "1"
	_update_trace()


func _held() -> Array:
	return _parse_tags(_tags.text)


func _parse_tags(value: String) -> Array:
	var tags := {}
	var cleaned := value.replace("，", ",").replace("、", ",").replace(" ", ",")
	for tag in cleaned.split(",", false):
		tags[tag.strip_edges()] = true
	return tags.keys()


func _toggle_tag(key: String) -> void:
	var tags := _held()
	if tags.has(key):
		tags.erase(key)
	else:
		tags.append(key)
	_tags.text = ", ".join(tags)
	_update_trace()


func _queue_update(_ignored: Variant = null) -> void:
	if not _pending:
		_pending = true
		_update_trace.call_deferred()


func _update_trace() -> void:
	_pending = false
	if not is_instance_valid(_trace):
		return
	var overrides := {}
	var bad_input := ""
	for key in _fields:
		var field: LineEdit = _fields[key]
		var raw := _numeric_text(field.text)
		var valid := S.valid_number(raw)
		var changed: bool = valid and raw.to_float() != _defaults[key].to_float()
		field.add_theme_color_override("font_color", S.RED if not valid else (S.ACCENT if changed else S.INK))
		if not valid:
			bad_input = "请为 %s 输入有效数值" % key
		elif changed:
			overrides[key] = raw.to_float()
	var tags := _held()
	for key in _tag_buttons:
		var pair: Array = _tag_buttons[key]
		pair[0].icon = S.ic("check" if tags.has(key) else "plus", pair[1], 14)
	_seed.add_theme_color_override("font_color", S.INK if _seed.text.is_valid_int() else S.RED)
	if not _seed.text.is_valid_int():
		bad_input = "随机种子需要填写整数"
	S.clear(_trace)
	var ctx := {"tags": tags, "event": _event.get_item_metadata(_event.selected), "seed": _seed.text.to_int()}
	for field in _subjects: ctx[field] = _parse_tags(_subjects[field].text)
	for name_key in _pools:
		ctx[name_key] = {}
		for key in _pools[name_key]:
			var input: LineEdit = _pools[name_key][key]
			var raw := _numeric_text(input.text)
			var valid := S.valid_number(raw) and raw.to_float() >= 0
			if name_key=="stacks": valid = valid and floorf(raw.to_float()) == raw.to_float()
			input.add_theme_color_override("font_color",S.INK if valid else S.RED)
			if valid: ctx[name_key][key] = raw.to_float()
			else: bad_input = key + (" 需要非负整数层数" if name_key=="stacks" else " 需要非负秒数")
	if not bad_input.is_empty():
		_stage.configure([], 0)
		_summary.text = "等待输入"
		S.note(S.panel(_trace, S.BG, 10, 12), bad_input, S.RED)
		return
	var result := Preview.simulate(_catalog, _id, overrides, ctx)
	_stage.configure(result.rows, result.duration)
	var effects := 0
	var chains := 0
	for i in result.rows.size():
		var row: Dictionary = result.rows[i]
		effects += int(row.kind == "effect")
		chains += int(row.kind == "chain")
		var step := _Step.new()
		var source: String = _names.get(row.ability, row.ability)
		step.setup(row, source if row.ability != _id else "", i == 0, i == result.rows.size() - 1)
		step.pressed.connect(locate.emit.bind(row.ability, row.section, row.index))
		_trace.add_child(step)
	_summary.text = "%s 秒    ·    %d 次效果    ·    %d 次连锁" % [S.dec(result.duration), effects, chains]
	if result.rows.is_empty():
		S.note(S.panel(_trace, S.BG, 10, 12), "请添加阶段或配置发出事件", S.SUB)


# 单条记录只需一个按钮。按宽度换行，过长的表达式可在悬停时查看全文。
class _Step extends Button:
	const COLORS := {
		"phase": ["phase", S.SKY], "effect": ["effect", S.ORANGE], "event": ["event", S.LILAC],
		"chain": ["chain", S.ACCENT], "skip": ["minus", S.FAINT], "warning": ["warn", S.GOLD],
		"cost": ["clock", S.GOLD], "cue": ["play", S.LILAC],
	}
	const WRAP := TextServer.BREAK_MANDATORY | TextServer.BREAK_WORD_BOUND | TextServer.BREAK_ADAPTIVE
	var _row: Dictionary
	var _detail: String
	var _first: bool
	var _last: bool

	func setup(row: Dictionary, source: String, first: bool, last: bool) -> void:
		_row = row
		_first = first
		_last = last
		_detail = (source + " · " if source != "" else "") + row.detail
		tooltip_text = "%s\n%s\n点击定位配置" % [row.title, _detail]
		_detail = _detail.left(320)
		mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
		clip_contents = true
		accessibility_name = "%s 秒 %s %s" % [row.time, row.title, _detail]
		add_theme_stylebox_override("normal", S.box(S.CLEAR, 6))
		add_theme_stylebox_override("hover", S.box(S.CARD, 6))
		add_theme_stylebox_override("pressed", S.box(S.HOVER, 6))
		custom_minimum_size.y = 54
		resized.connect(_reflow)

	func _reflow() -> void:
		var height := S.font().get_multiline_string_size(_detail, HORIZONTAL_ALIGNMENT_LEFT, maxf(30, size.x - 121), 12, 3, WRAP).y
		custom_minimum_size.y = maxf(54, 35 + height)

	func _draw() -> void:
		var mark: Array = COLORS[_row.kind]
		var tint: Color = mark[1]
		var muted: bool = _row.kind == "skip"
		var center := Vector2(72, 17)
		if not _first:
			draw_line(Vector2(72, 0), Vector2(72, 6), S.LINE)
		if not _last:
			draw_line(Vector2(72, 28), Vector2(72, size.y), S.LINE)
		draw_circle(center, 11, Color(tint, 0.14), true, -1, true)
		draw_texture(S.ic(mark[0], tint, 14), center - Vector2(7, 7))
		draw_string(S.font(false, true), Vector2(1, 21), "%.2fs" % _row.time, HORIZONTAL_ALIGNMENT_RIGHT, 54, 12, S.SUB)
		var width := maxf(30, size.x - 121)
		var text_width := width
		if _row.kind in ["effect","cost"]:
			var value := str(_row.value).trim_suffix(".0")
			var w := minf(width * 0.36, S.font(true, true).get_string_size(value, HORIZONTAL_ALIGNMENT_LEFT, -1, 14).x + 5)
			draw_string(S.font(true, true), Vector2(93 + width - w, 22), value, HORIZONTAL_ALIGNMENT_RIGHT, w, 14, tint)
			text_width -= w + 6
		var title: String = ("跳过 · " if muted else "") + _row.title
		draw_string(S.font(true), Vector2(93, 22), title, HORIZONTAL_ALIGNMENT_LEFT, text_width, 13, S.FAINT if muted else S.INK)
		draw_multiline_string(S.font(), Vector2(93, 41), _detail, HORIZONTAL_ALIGNMENT_LEFT, width, 12, 3, S.FAINT if muted else S.SUB, WRAP)
		draw_texture(S.ic("right", S.ACCENT if is_hovered() else S.LINE, 14), Vector2(size.x - 19, 11))
