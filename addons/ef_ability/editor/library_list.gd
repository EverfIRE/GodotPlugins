@tool
extends Control
## ScrollContainer 的单个子控件。只保存行偏移量与定义引用，不逐条创建控件。

signal chosen(id: String)
signal favorite(id: String)
signal context(id: String)

const S = preload("res://addons/ef_ability/editor/skin.gd")
const HEADER := 32
const ITEM := 54
const TOP := 3

var _scroll: ScrollContainer
var _groups := {}
var _collapsed := {}
var _by_id := {}
var _favorites := {}
var _errors := {}
var _selected := ""
var _rows: Array = []
var _offsets := PackedInt32Array()
var _indices := {}
var _hover := -1
var _over_star := false
var _pending := ""
var _selected_box := S.box(Color(S.ACCENT, .105), 7)
var _selected_hot := S.box(Color(S.ACCENT, .155), 7)
var _bar := S.box(S.ACCENT, 2)
var _hot := S.box(S.HOVER, 7)
var _counter := S.box(S.EDGE, 8)
var _star_hot := S.box(Color(S.GOLD, .13), 6)

func _init() -> void:
	focus_mode = FOCUS_ALL
	mouse_filter = MOUSE_FILTER_PASS
	size_flags_horizontal = SIZE_EXPAND_FILL
	size_flags_vertical = SIZE_EXPAND_FILL
	clip_contents = true

func _ready() -> void:
	_scroll = get_parent() as ScrollContainer
	if _scroll:
		# 整张列表是一个焦点对象，交给容器自动跟焦会跳回列表顶端。
		_scroll.follow_focus = false
		_scroll.get_v_scroll_bar().value_changed.connect(_on_scroll)
		_scroll.resized.connect(queue_redraw)
		_scroll.sort_children.connect(_settle)
	mouse_exited.connect(_set_hover.bind(-1, false))
	if not _pending.is_empty(): _settle.call_deferred()

func configure(abilities: Array, selected_id: String, favorites: Array, errors: Array) -> void:
	_selected = selected_id
	_groups.clear()
	_by_id.clear()
	_favorites.clear()
	_errors.clear()
	for id in favorites: _favorites[id] = true
	for id in errors: _errors[id] = true
	for a in abilities:
		var category: String = a.category if not a.category.strip_edges().is_empty() else "未分类"
		if not _groups.has(category): _groups[category] = []
		_groups[category].append(a)
		_by_id[a.id] = category
	_layout()

func _layout() -> void:
	_rows.clear()
	_indices.clear()
	_offsets.clear()
	var y := TOP
	for category in _groups:
		_offsets.append(y)
		_rows.append({"category": category})
		y += HEADER
		if _collapsed.has(category): continue
		for a in _groups[category]:
			_offsets.append(y)
			_indices[a.id] = _rows.size()
			_rows.append({"item": a})
			y += ITEM
	custom_minimum_size.y = y + TOP if not _rows.is_empty() else 100
	_set_hover(-1, false)
	queue_redraw()

func reveal(id: String) -> void:
	if not _by_id.has(id): return
	var category: String = _by_id[id]
	if _collapsed.erase(category):
		_layout()
	_pending = id
	_settle.call_deferred()

func _settle() -> void:
	if _pending.is_empty() or not _scroll or _scroll.size.y <= 0: return
	if not _indices.has(_pending):
		_pending = ""
		return
	var top := _offsets[_indices[_pending]]
	var bottom := top + ITEM
	var height := int(_scroll.size.y)
	# 新建或展开分组后，等待 ScrollContainer 更新滚动范围。
	if _scroll.get_v_scroll_bar().max_value < bottom and bottom > height: return
	if top < _scroll.scroll_vertical:
		_scroll.scroll_vertical = maxi(0, top - TOP)
	elif bottom > _scroll.scroll_vertical + height:
		_scroll.scroll_vertical = bottom - height + TOP
	_pending = ""

func _on_scroll(_value: float) -> void:
	if _hover >= 0:
		call_deferred("_update_hover")
	queue_redraw()

func _row_at(y: float) -> int:
	if _rows.is_empty() or y < TOP or y >= custom_minimum_size.y - TOP: return -1
	return _offsets.bsearch(floori(y), false) - 1

func _star_hit(index: int, point: Vector2) -> bool:
	return index >= 0 and _rows[index].has("item") and Rect2(
		size.x - 41, _offsets[index] + ITEM / 2 - 15, 30, 30).has_point(point)

func _update_hover() -> void:
	var point := get_local_mouse_position()
	var index := _row_at(point.y) if Rect2(Vector2.ZERO, size).has_point(point) else -1
	_set_hover(index, _star_hit(index, point))

func _set_hover(index: int, star: bool) -> void:
	if _hover == index and _over_star == star: return
	_hover = index
	_over_star = star
	mouse_default_cursor_shape = CURSOR_POINTING_HAND if index >= 0 else CURSOR_ARROW
	queue_redraw()

func _get_tooltip(at_position: Vector2) -> String:
	var index := _row_at(at_position.y)
	if index < 0: return ""
	var row: Dictionary = _rows[index]
	if not row.has("item"):
		return ("展开 " if _collapsed.has(row.category) else "折叠 ") + row.category
	var a: Dictionary = row.item
	if _star_hit(index, at_position): return "取消收藏" if _favorites.has(a.id) else "添加收藏"
	var tip := "%s\n%s" % [a.name, a.id]
	return tip + "\n存在校验错误" if _errors.has(a.id) else tip

func _gui_input(event: InputEvent) -> void:
	if event is InputEventMouseMotion:
		var index := _row_at(event.position.y)
		_set_hover(index, _star_hit(index, event.position))
	elif event is InputEventMouseButton and event.pressed:
		if event.button_index not in [MOUSE_BUTTON_LEFT, MOUSE_BUTTON_RIGHT]: return
		var index := _row_at(event.position.y)
		if index < 0: return
		grab_focus()
		accept_event()
		var row: Dictionary = _rows[index]
		if not row.has("item"):
			if event.button_index == MOUSE_BUTTON_LEFT:
				if not _collapsed.erase(row.category): _collapsed[row.category] = true
				_layout()
				_update_hover.call_deferred()
			return
		var id: String = row.item.id
		if event.button_index == MOUSE_BUTTON_RIGHT:
			context.emit(id)
		elif _star_hit(index, event.position):
			favorite.emit(id)
		else:
			_choose(id)
	elif event is InputEventKey and event.pressed:
		if event.keycode in [KEY_UP, KEY_DOWN, KEY_HOME, KEY_END]:
			accept_event()
			var step := 1 if event.keycode in [KEY_DOWN, KEY_HOME] else -1
			var index := -1 if step > 0 else _rows.size()
			if event.keycode in [KEY_UP, KEY_DOWN]: index = _indices.get(_selected, index)
			index += step
			while index >= 0 and index < _rows.size():
				if _rows[index].has("item"):
					_choose(_rows[index].item.id)
					return
				index += step
		elif _indices.has(_selected) and (event.keycode == KEY_MENU or (event.keycode == KEY_F10 and event.shift_pressed)):
			accept_event()
			context.emit(_selected)

func _choose(id: String) -> void:
	_selected = id
	reveal(id)
	queue_redraw()
	chosen.emit(id)

func _draw() -> void:
	if size.x < 1: return
	if _rows.is_empty():
		draw_texture(S.ic("search", S.FAINT, 22), Vector2(roundf(size.x * .5) - 11, 26))
		_text("没有匹配的能力", 9, 67, size.x - 18, 13, S.FAINT, false, false, true)
		return
	var top := _scroll.scroll_vertical if _scroll else 0
	var bottom := top + (_scroll.size.y if _scroll else size.y)
	var index := maxi(0, _row_at(top))
	while index < _rows.size() and _offsets[index] < bottom:
		var row: Dictionary = _rows[index]
		if row.has("item"):
			_draw_item(row.item, _offsets[index], index == _hover)
		else:
			_draw_header(row.category, _offsets[index], index == _hover)
		index += 1

func _draw_header(category: String, top: int, hot: bool) -> void:
	var y := top + HEADER / 2
	var color := S.INK if hot else S.SUB
	draw_texture(S.ic("right" if _collapsed.has(category) else "down", color, 15), Vector2(13, y - 7))
	var count := str(_groups[category].size())
	var width := maxi(23, 10 + count.length() * 7)
	_text(category, 32, y, size.x - 55 - width, 13, color, true)
	draw_style_box(_counter, Rect2(size.x - 14 - width, y - 9, width, 18))
	_text(count, size.x - 14 - width, y, width, 11, S.SUB, false, true, true)

func _draw_item(a: Dictionary, top: int, hot: bool) -> void:
	var selected: bool = a.id == _selected
	var y := top + ITEM / 2
	var bounds := Rect2(7, top + 2, size.x - 14, ITEM - 4)
	if selected:
		draw_style_box(_selected_hot if hot else _selected_box, bounds)
		draw_style_box(_bar, Rect2(7, y - 13, 3, 26))
	elif hot:
		draw_style_box(_hot, bounds)
	var tint := S.tint(a)
	draw_style_box(S.box(Color(tint, .13), 8, Color(tint, .21)), Rect2(18, y - 17, 34, 34))
	draw_texture(S.ic(S.glyph(a), Color.WHITE, 21), Vector2(25, y - 10), tint)
	if _errors.has(a.id):
		draw_circle(Vector2(49, y - 14), 6, S.PANE)
		draw_circle(Vector2(49, y - 14), 4, S.RED)
	var marked := _favorites.has(a.id)
	var available := size.x - 62 - (41 if hot or marked else 17)
	_text(a.name if not a.name.is_empty() else "未命名", 62, y - 9, available, 14, S.INK, true)
	_text(a.id, 62, y + 11, available, 12, S.ACCENT if selected else S.FAINT, false, true)
	if hot or marked:
		var on_star := hot and _over_star
		if on_star: draw_style_box(_star_hot, Rect2(size.x - 39, y - 13, 26, 26))
		draw_texture(S.ic("star", S.GOLD if marked or on_star else S.FAINT, 18), Vector2(size.x - 35, y - 9))

func _text(value: String, x: float, center_y: float, width: float, px: int, color: Color,
		bold := false, mono := false, centered := false) -> void:
	if width <= 0: return
	var line := TextLine.new()
	line.add_string(value, S.font(bold, mono), px)
	line.width = width
	line.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	if centered: line.alignment = HORIZONTAL_ALIGNMENT_CENTER
	line.draw(get_canvas_item(), Vector2(x, center_y - roundf(line.get_size().y * .5)), color)
