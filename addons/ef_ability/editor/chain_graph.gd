@tool
extends Control
## 单跳关系图。保留边在原数组中的下标，同一目标的多条触发规则可独立编辑。

signal open_ability(id: String)
signal open_source_chain(id: String, index: int)
signal select_chain(index: int)
signal add_chain()

const S := preload("res://addons/ef_ability/editor/skin.gd")
const MIN_ZOOM := 0.45
const MAX_ZOOM := 2.5

var _id := ""
var _selected := -1
var _abilities := {}
var _sources: Array[Dictionary] = []
var _targets: Array[Dictionary] = []
var _pages := [0, 0]
var _rows := 2
var _compact := false
var _root_box := Rect2()
var _empty_box := Rect2()
var _bounds := Rect2()
var _visible_edges: Array[Dictionary] = []
var _pagers: Array[Dictionary] = []
var _zoom := 1.0
var _origin := Vector2.ZERO
var _auto_fit := true
var _drag_button := 0
var _hot := ""
var _drawing_graph := false


func _init() -> void:
	clip_contents = true
	mouse_filter = Control.MOUSE_FILTER_STOP
	mouse_force_pass_scroll_events = false
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	size_flags_vertical = Control.SIZE_EXPAND_FILL
	resized.connect(_layout)
	mouse_exited.connect(func(): _hover({}))


func configure(catalog: Dictionary, id: String, selected: int = -1) -> void:
	var changed := _id != id
	if changed:
		_pages = [0, 0]
		_auto_fit = true
	_id = id
	_abilities.clear()
	_sources.clear()
	_targets.clear()
	_hover({})
	var upstream := {}
	for a in catalog.get("abilities", []):
		if not a is Dictionary or not a.get("id") is String or a.id.is_empty():
			continue
		_abilities[a.id] = a
	for key in _abilities:
		var rules: Variant = _abilities[key].get("chains", [])
		if not rules is Array:
			continue
		for i in rules.size():
			var rule: Dictionary = rules[i] if rules[i] is Dictionary else {}
			var target := str(rule.get("to", ""))
			if not upstream.has(target):
				upstream[target] = []
			upstream[target].append(key)
			if key == id:
				_targets.append({"id": target, "index": i, "rule": rule})
			elif target == id:
				_sources.append({"id": key, "index": i, "rule": rule})
	# 反向找出能回到当前能力的节点。环只打标记，不递归展开。
	var pending := [id]
	var returns := {id: true}
	while not pending.is_empty():
		for key in upstream.get(pending.pop_back(), []):
			if not returns.has(key):
				returns[key] = true
				pending.append(key)
	for target in _targets:
		target.loop = returns.has(target.id)
	var previous := _selected
	_selected = selected if selected >= 0 and selected < _targets.size() else -1
	if _selected >= 0 and (changed or _selected != previous):
		_pages[1] = floori(float(_selected) / _rows)
	_layout()


func fit() -> void:
	_auto_fit = true
	_center()
	queue_redraw()


func zoom_by(factor: float) -> void:
	_zoom_at(size * 0.5, factor)


func _zoom_at(anchor: Vector2, factor: float) -> void:
	if not is_finite(factor) or factor <= 0.0:
		return
	var next := clampf(_zoom * factor, MIN_ZOOM, MAX_ZOOM)
	_origin = anchor + (_origin - anchor) * next / _zoom
	_zoom = next
	_auto_fit = false
	queue_redraw()


func _center() -> void:
	if not _bounds.has_area() or not size.x or not size.y:
		return
	var room := size - Vector2(32, 80 if not _pagers.is_empty() else 68)
	_zoom = clampf(minf(room.x / _bounds.size.x, room.y / _bounds.size.y), MIN_ZOOM, 1.12)
	_origin = (size * 0.5 - _bounds.get_center() * _zoom).round()


func _layout() -> void:
	_visible_edges.clear()
	_pagers.clear()
	_empty_box = Rect2()
	var bilateral := not _sources.is_empty()
	var sides := 2 if bilateral else 1
	_compact = size.x < (866 if bilateral else 594)
	var width := (size.x - 44) / sides
	var center := Vector2(202, 98)
	var node := Vector2(184, 74)
	if _compact:
		center = Vector2(122 if bilateral and size.x < 540 else 160, 104)
		node = Vector2(clampf(width * 0.52, 138, 182), 94)
	var gap := clampf(width - center.x / sides - node.x, 36 if _compact else 168, 120 if _compact else 266)
	_root_box = Rect2(-center * 0.5, center)
	var stride := node.y + (14 if _compact else 24)
	var new_rows := clampi(floori((size.y - 62 + stride - node.y) / stride), 2, 8)
	if _rows != new_rows:
		if _selected >= 0 and _pages[1] == floori(float(_selected) / _rows):
			_pages[1] = floori(float(_selected) / new_rows)
		else:
			_pages[1] = floori(float(_pages[1] * _rows) / new_rows)
		_pages[0] = floori(float(_pages[0] * _rows) / new_rows)
		_rows = new_rows
	_bounds = _root_box
	for side in 2:
		var branch := _sources if side == 0 else _targets
		var direction := -1 if side == 0 else 1
		var page_count := maxi(1, ceili(float(branch.size()) / _rows))
		_pages[side] = clampi(_pages[side], 0, page_count - 1)
		var start: int = _pages[side] * _rows
		var count := mini(_rows, branch.size() - start)
		var x := direction * (center.x * 0.5 + gap + node.x * 0.5)
		if side == 1 and count == 0:
			var empty := Vector2(node.x, 66)
			_empty_box = Rect2(Vector2(x, 0) - empty * 0.5, empty)
			_bounds = _bounds.merge(_empty_box)
		if page_count > 1:
			var box := Rect2(10 if side == 0 else size.x - 176, 8, 166, 26)
			_pagers.append({"box": box, "side": side, "start": start, "size": branch.size(), "count": count})
		for slot in count:
			var edge := branch[start + slot].duplicate(false)
			var y := (slot - (count - 1) * 0.5) * stride
			var card := Rect2(Vector2(x, y) - node * 0.5, node)
			edge.box = card
			edge.side = side
			edge.name = "%d/%d" % [side, start + slot]
			edge.selected = side == 1 and edge.index == _selected
			edge.broken = not _abilities.has(edge.id)
			var pin := Vector2(direction * center.x * 0.5, 0)
			var end := Vector2(x - direction * node.x * 0.5, y)
			var span := gap if _compact else minf(80, gap * 0.30)
			var join := Vector2(pin.x + direction * (span - 9), y)
			var curve := PackedVector2Array()
			var arm := Vector2(direction * span * 0.48, 0)
			for step in 25:
				curve.append(pin.bezier_interpolate(pin + arm, join - arm, join, step / 24.0))
			curve.append(end)
			edge.line = curve
			edge.tip = end + Vector2(-5 if side == 1 else 15, 0)
			if _compact:
				edge.label = Rect2(card.position, Vector2(node.x, 32))
			else:
				var badge_width := minf(170, gap - span - 18)
				var badge_center := (join + end) * 0.5 - Vector2(direction * 7, 0)
				var badge := Vector2(badge_width, 43 if badge_width < 136 else 30)
				edge.label = Rect2(badge_center - badge * 0.5, badge)
			_visible_edges.append(edge)
			_bounds = _bounds.merge(card)
	if _auto_fit:
		_center()
	queue_redraw()


func _draw() -> void:
	draw_rect(Rect2(Vector2.ZERO, size), S.BG)
	var step := 22.0 * _zoom
	if step < 15:
		step *= 2.0
	var x := fposmod(_origin.x, step)
	while x < size.x:
		var y := fposmod(_origin.y, step)
		while y < size.y:
			draw_circle(Vector2(x, y), 1.05, Color(S.LINE, 0.65))
			y += step
		x += step
	if not _abilities.has(_id):
		_text("选择能力以查看连锁关系", Rect2(Vector2.ZERO, size), S.FAINT, 14, false, false, true)
		return
	_drawing_graph = true
	draw_set_transform(_origin, 0.0, Vector2.ONE * _zoom)
	for front in [false, true]:
		for edge in _visible_edges:
			if _highlight(edge) == front:
				_wire(edge)
	if _empty_box.has_area():
		_empty()
	for edge in _visible_edges:
		_branch(edge)
	_main()
	_drawing_graph = false
	draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)
	for pager in _pagers:
		_pager(pager)
	if size.y >= 218:
		var hint := "拖动平移   ·   滚轮缩放" if size.x > 530 else "滚轮缩放"
		_text(hint, Rect2(13, size.y - 28, 186, 21), S.FAINT, 11)
		_text("%d%%" % roundi(_zoom * 100), Rect2(size.x - 62, size.y - 28, 60, 21), S.FAINT, 12, false, true, true)


func _text(value: String, box: Rect2, color: Color, px: int, bold := false, mono := false, centered := false) -> void:
	# 非整数缩放下按屏幕像素光栅化文字，以免细小的事件和 ID 模糊。
	if _drawing_graph:
		draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)
		box = Rect2(_origin + box.position * _zoom, box.size * _zoom)
		px = maxi(6, roundi(px * _zoom))
	var font := S.font(bold, mono)
	var output := value.replace("\n", " ").replace("\r", " ")
	if font.get_string_size(output, HORIZONTAL_ALIGNMENT_LEFT, -1, px).x > box.size.x:
		var low := 0
		var high := mini(output.length(), 80)
		while low < high:
			var mid := ceili((high + low) * 0.5)
			if font.get_string_size(output.left(mid) + "…", HORIZONTAL_ALIGNMENT_LEFT, -1, px).x > box.size.x:
				high = mid - 1
			else:
				low = mid
		output = output.left(low) + "…"
	var pos := box.position + Vector2(0, (box.size.y - font.get_height(px)) * 0.5 + font.get_ascent(px))
	draw_string(font, pos.round(), output, HORIZONTAL_ALIGNMENT_CENTER if centered else HORIZONTAL_ALIGNMENT_LEFT, box.size.x, px, color)
	if _drawing_graph:
		draw_set_transform(_origin, 0.0, Vector2.ONE * _zoom)


func _icon(key: String, color: Color, center: Vector2, px: int) -> void:
	draw_texture_rect(S.ic(key, color, px * 2), Rect2(center - Vector2.ONE * px * 0.5, Vector2.ONE * px), false)


func _highlight(edge: Dictionary) -> bool:
	return edge.selected or _hot == edge.name or _hot == "node" + edge.name


func _color(edge: Dictionary) -> Color:
	if edge.broken:
		return S.RED
	if _highlight(edge):
		return S.ACCENT
	return S.GOLD if edge.get("loop", false) else (S.SKY if edge.side == 0 else S.LILAC)


func _wire(edge: Dictionary) -> void:
	var active := _highlight(edge)
	var tint := _color(edge)
	if active:
		draw_polyline(edge.line, Color(tint, 0.13), 7, true)
	draw_polyline(edge.line, Color(tint, 1.0 if active else 0.66), 2.1 if active else 1.6, true)
	var point: Vector2 = edge.tip
	draw_colored_polygon(PackedVector2Array([point, point + Vector2(-8, -4), point + Vector2(-8, 4)]), tint)


func _main() -> void:
	var current: Dictionary = _abilities[_id]
	var hue := _tint(current)
	var r := _root_box
	draw_style_box(S.box(Color(S.ACCENT, 0.065), 16), r.grow(6))
	draw_style_box(S.box(S.CARD.lerp(S.ACCENT, 0.045), 11, S.ACCENT), r)
	if _compact:
		_icon(_glyph(current), hue, Vector2(0, -26), 27)
		_text(str(current.get("name", "")), Rect2(r.position.x + 7, -7, r.size.x - 14, 25), S.INK, 16, true, false, true)
		_text(_id, Rect2(r.position.x + 8, 19, r.size.x - 16, 20), S.SUB, 12, false, true, true)
	else:
		draw_circle(r.position + Vector2(19, 18), 3, S.ACCENT)
		_text("当前能力", Rect2(r.position + Vector2(29, 8), Vector2(104, 21)), S.ACCENT, 12, true)
		var glyph := Rect2(r.position + Vector2(15, 38), Vector2(44, 44))
		draw_style_box(S.box(Color(hue, 0.12), 10, Color(hue, 0.23)), glyph)
		_icon(_glyph(current), hue, glyph.get_center(), 27)
		_text(str(current.get("name", "")), Rect2(r.position + Vector2(71, 35), Vector2(112, 26)), S.INK, 17, true)
		_text(_id, Rect2(r.position + Vector2(71, 62), Vector2(112, 20)), S.SUB, 12, false, true)
	if not _sources.is_empty():
		var pin := Vector2(r.position.x, 0)
		draw_circle(pin, 6, S.BG)
		draw_circle(pin, 4, S.SKY)
	var add := Vector2(r.end.x, 0)
	draw_circle(add, 15, S.BG)
	draw_circle(add, 12, S.ACCENT.lightened(0.18) if _hot == "add" else S.ACCENT)
	_icon("plus", S.BG, add, 18)


func _tint(a: Dictionary) -> Color:
	return S.tint(a) if a.get("color") is String else S.ACCENT


func _glyph(a: Dictionary) -> String:
	return S.glyph(a) if a.get("category") is String else "effect"


func _empty() -> void:
	var color := S.ACCENT if _hot == "add" else S.SUB
	var r := _empty_box
	draw_dashed_line(Vector2(_root_box.end.x, 0), Vector2(r.position.x, 0), S.LINE, 2, 6)
	draw_style_box(S.box(S.HOVER if _hot == "add" else S.PANE, 9, color if _hot == "add" else S.LINE), r)
	_icon("plus", color, r.get_center() - Vector2(37, 10), 16)
	_text("添加连锁", Rect2(r.position + Vector2(10, 10), Vector2(r.size.x, 25)), color, 14, true, false, true)
	_text("选择事件与目标能力", Rect2(r.position + Vector2(0, 34), Vector2(r.size.x, 20)), S.FAINT, 12, false, false, true)


func _chance(rule: Dictionary) -> String:
	var value: Variant = rule.get("chance", 1.0)
	if (value is int or value is float) and is_finite(float(value)):
		return S.dec(float(value) * 100, 2).trim_suffix(".0") + "%"
	return "—"


func _branch(edge: Dictionary) -> void:
	var r: Rect2 = edge.box
	var badge: Rect2 = edge.label
	var a: Dictionary = _abilities.get(edge.id, {})
	var active := _highlight(edge)
	var tint := _color(edge)
	var hue := S.RED if edge.broken else _tint(a)
	var loop: bool = edge.get("loop", false)
	var border := tint if active or edge.broken else S.LINE
	var fill := S.HOVER if _hot == "node" + edge.name else S.CARD
	if active:
		draw_style_box(S.box(Color(tint, 0.09), 13), r.grow(4))
		fill = fill.lerp(tint, 0.06)
	draw_style_box(S.box(fill, 9, border), r)
	if _compact:
		r.position.y += badge.size.y
		r.size.y -= badge.size.y
	var tight := r.size.x < 160
	var margin := 9.0 if tight else 13.0
	var width := 30.0 if tight else 38.0
	var glyph := Rect2(r.position + Vector2(margin, (r.size.y - width) * 0.5), Vector2.ONE * width)
	draw_style_box(S.box(Color(hue, 0.13), 8), glyph)
	_icon("warn" if edge.broken else _glyph(a), hue, glyph.get_center(), 19 if tight else 23)
	var text_x := glyph.end.x + (7 if tight else 10)
	var available := r.end.x - text_x - margin
	var title := "目标缺失" if edge.broken else str(a.get("name", ""))
	var id_text := "未指定目标" if edge.id.is_empty() else str(edge.id)
	_text(title, Rect2(text_x, r.get_center().y - 23, available - (18 if loop else 0), 24), S.RED if edge.broken else S.INK, 14 if tight else 15, true)
	_text(id_text, Rect2(text_x, r.get_center().y + 2, available, 20), S.SUB, 11 if tight else 12, false, true)
	if loop:
		_icon("repeat", S.GOLD, Vector2(r.end.x - margin - 6, r.get_center().y - 10), 15)
	var bg := S.PANE.lerp(tint, 0.16 if active else 0.06)
	var chip := S.box(bg, 8, tint if active else Color(tint, 0.35))
	if _compact:
		chip.corner_radius_bottom_left = 0
		chip.corner_radius_bottom_right = 0
	draw_style_box(chip, badge)
	var event := str(edge.rule.get("event", ""))
	if event.is_empty():
		event = "未设事件"
	var odds := _chance(edge.rule)
	if badge.size.y > 40:
		_text(event, Rect2(badge.position + Vector2(4, 1), Vector2(badge.size.x - 8, 21)), S.INK, 12, false, true, true)
		_text(odds, Rect2(badge.position + Vector2(0, 21), Vector2(badge.size.x, 19)), tint, 12, true, false, true)
	else:
		var split := badge.end.x - (54 if odds.length() > 4 else 43)
		var height := badge.size.y
		draw_line(Vector2(split, badge.position.y + 8), Vector2(split, badge.end.y - 8), Color(tint, 0.28))
		_text(event, Rect2(badge.position + Vector2(4, 0), Vector2(split - badge.position.x - 8, height)), S.INK, 12, false, true, true)
		_text(odds, Rect2(split, badge.position.y, badge.end.x - split - 2, height), tint, 12, true, false, true)


func _pager(p: Dictionary) -> void:
	var r: Rect2 = p.box
	draw_style_box(S.box(S.PANE, 7, S.EDGE), r)
	var caption := "%s %d–%d / %d" % ["来源" if p.side == 0 else "目标", p.start + 1, p.start + p.count, p.size]
	_text(caption, r.grow_individual(-24, 0, -24, 0), S.SUB, 11, false, false, true)
	for delta in [-1, 1]:
		var enabled: bool = p.start > 0 if delta < 0 else p.start + p.count < p.size
		var hover := _hot == "page%d/%d" % [p.side, delta]
		var color := S.FAINT if not enabled else (S.ACCENT if hover else S.INK)
		_icon("up" if delta < 0 else "down", color, r.get_center() + Vector2(delta * 70, 0), 15)


func _hit(local: Vector2) -> Dictionary:
	if not _abilities.has(_id):
		return {}
	for p in _pagers:
		if p.box.has_point(local):
			var delta := -1 if local.x < p.box.get_center().x else 1
			if (delta < 0 and p.start > 0) or (delta > 0 and p.start + p.count < p.size):
				return {"name": "page%d/%d" % [p.side, delta], "side": p.side, "delta": delta, "tip": "上一页" if delta < 0 else "下一页"}
			return {}
	var world := (local - _origin) / _zoom
	if world.distance_to(Vector2(_root_box.end.x, 0)) <= 16 or _empty_box.has_point(world):
		return {"name": "add", "tip": "从当前能力添加连锁"}
	if _root_box.has_point(world):
		return {}
	var closest := 7.0 / _zoom
	var nearest := {}
	for e in _visible_edges:
		if e.label.has_point(world):
			return _edge_hit(e, false)
		if e.box.has_point(world):
			return _edge_hit(e, true)
		var line: PackedVector2Array = e.line
		for i in range(1, line.size()):
			var distance := world.distance_to(Geometry2D.get_closest_point_to_segment(world, line[i-1], line[i]))
			if distance < closest:
				closest = distance
				nearest = e
	return _edge_hit(nearest, false) if not nearest.is_empty() else {}


func _edge_hit(edge: Dictionary, node: bool) -> Dictionary:
	var a: Dictionary = _abilities.get(edge.id, {})
	var title := "%s  %s" % [a.get("name", "目标缺失"), edge.id]
	var action := "点击编辑连锁" if edge.side == 1 else "点击查看来源连锁"
	var full := "%s\n第 %d 条  ·  %s  ·  %s" % [title, edge.index + 1, edge.rule.get("event", ""), _chance(edge.rule)]
	var condition := str(edge.rule.get("condition", ""))
	if not condition.is_empty():
		full += "\n条件  " + condition.left(100)
	var delay: Variant = edge.rule.get("delay", 0)
	if (delay is int or delay is float) and delay > 0:
		full += "\n延迟  %s 秒" % S.dec(delay)
	if edge.get("loop", false):
		full += "\n这条连锁可回到当前能力"
	if node and not edge.broken and edge.id != _id:
		action = "点击打开能力"
	return {"name": ("node" if node else "") + edge.name, "edge": edge, "node": node, "tip": full + "\n" + action}


func _get_tooltip(at_position: Vector2) -> String:
	return _hit(at_position).get("tip", "")


func _hover(hit: Dictionary) -> void:
	var key: String = hit.get("name", "")
	mouse_default_cursor_shape = CURSOR_DRAG if _drag_button else (CURSOR_POINTING_HAND if key else CURSOR_ARROW)
	if _hot != key:
		_hot = key
		queue_redraw()


func _activate(hit: Dictionary) -> void:
	if hit.name == "add":
		add_chain.emit()
	elif hit.has("delta"):
		_pages[hit.side] += hit.delta
		_layout()
	else:
		var edge: Dictionary = hit.edge
		if hit.node and not edge.broken and edge.id != _id:
			open_ability.emit(edge.id)
		elif edge.side == 1:
			select_chain.emit(edge.index)
		elif not open_source_chain.get_connections().is_empty():
			open_source_chain.emit(edge.id, edge.index)
		else:
			open_ability.emit(edge.id)
			if is_inside_tree() and _id == edge.id:
				select_chain.emit(edge.index)


func _gui_input(event: InputEvent) -> void:
	if event is InputEventMagnifyGesture:
		_zoom_at(event.position, event.factor)
		accept_event()
	elif event is InputEventPanGesture:
		_origin -= event.delta * 18
		_auto_fit = false
		queue_redraw()
		accept_event()
	elif event is InputEventMouseMotion:
		if _drag_button:
			_origin += event.relative
			_auto_fit = false
			queue_redraw()
		else:
			_hover(_hit(event.position))
	elif event is InputEventMouseButton:
		if event.button_index in [MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_DOWN] and event.pressed:
			_zoom_at(event.position, 1.15 if event.button_index == MOUSE_BUTTON_WHEEL_UP else 1.0 / 1.15)
			_hover(_hit(event.position))
			accept_event()
		elif event.button_index in [MOUSE_BUTTON_LEFT, MOUSE_BUTTON_MIDDLE]:
			accept_event()
			var hit := _hit(event.position)
			if event.pressed:
				if event.button_index == MOUSE_BUTTON_MIDDLE or hit.is_empty():
					_drag_button = event.button_index
					_hover({})
				else:
					_activate(hit)
			elif event.button_index == _drag_button:
				_drag_button = 0
				_hover(hit)
