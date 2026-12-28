@tool
extends Control
## 时间尺按编辑中的配置绘制。阶段拖动时仅修改本控件的几何数据，松开才提交。

signal picked(section: String, index: int)
signal retimed(index: int, seconds: float)
signal scrubbed(seconds: float)

const S = preload("res://addons/ef_ability/editor/skin.gd")
const RULER := 30
const TRACKS := 69
const LANE := 26
const VISIBLE := 5
const MARKS := {
	"damage": ["bolt", S.ORANGE], "heal": ["heal", S.GREEN], "tag": ["tag", S.LILAC],
	"event": ["event", S.GOLD], "add": ["plus", S.ACCENT], "multiply": ["formula", S.SKY],
	"set": ["edit", S.SKY], "custom": ["effect", S.SUB],
}

var _ability := {}
var _section := ""
var _index := -1
var _phases: Array = []
var _effects: Array = []
var _offset := 0
var _end := 0.0
var _head := -1.0
var _hover := Vector2(-1, -1)
var _scrubbing := false
var _drag := -1
var _down_x := 0.0
var _original := 0.0
var _proposed := 0.0
var _scale := 1.0


func _init() -> void:
	custom_minimum_size.y = 120
	clip_contents = true
	focus_mode = Control.FOCUS_CLICK
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	mouse_exited.connect(_leave)
	focus_exited.connect(_cancel)


func configure(ability: Dictionary, section: String, index: int) -> void:
	_drag = -1
	_scrubbing = false
	if ability.get("id") != _ability.get("id"):
		_offset = 0
		_head = -1.0
	_ability = ability
	_section = section
	_index = index
	_layout_tracks()
	if section == "effects" and index >= 0:
		_offset = clampi(_offset, index - VISIBLE + 1, index)
	_offset = clampi(_offset, 0, maxi(0, _effects.size() - VISIBLE))
	custom_minimum_size.y = maxf(120, TRACKS + 7 + LANE * mini(VISIBLE, _effects.size()))
	queue_redraw()


func span() -> float:
	return _end


func set_playhead(seconds: float) -> void:
	_head = seconds if is_finite(seconds) else -1.0
	queue_redraw()


func _seconds(value: Variant) -> float:
	if (value is int or value is float) and is_finite(value):
		return clampf(float(value), 0.0, 1e9)
	return 0.0


func _label_of(item: Dictionary, fallback: String) -> String:
	var title: Variant = item.get("name")
	if not title is String or title.strip_edges().is_empty():
		return fallback
	return title.left(90).replace("\n", " ")


func _layout_tracks() -> void:
	_phases.clear()
	_effects.clear()
	_end = 0.0
	var starts := {}
	var phases: Array = _ability.phases if _ability.get("phases") is Array else []
	for i in phases.size():
		var item: Dictionary = phases[i] if phases[i] is Dictionary else {}
		var length := _proposed if _drag == i else _seconds(item.get("duration"))
		if item.get("id") is String and item.id != "":
			starts[item.id] = _end
		_phases.append({"at": _end, "length": length, "label": _label_of(item, "阶段 %d" % (i + 1))})
		_end += length
	var effects: Array = _ability.effects if _ability.get("effects") is Array else []
	for i in effects.size():
		var item: Dictionary = effects[i] if effects[i] is Dictionary else {}
		var valid := item.get("phase") is String and starts.has(item.phase)
		var base: float = starts[item.phase] if valid else 0.0
		var at := base + _seconds(item.get("delay"))
		var length := _seconds(item.get("duration"))
		var kind: String = item.type if item.get("type") is String else ""
		var key: String = item.key if item.get("key") is String else ""
		_effects.append({"valid": valid, "at": at, "base": base, "length": length,
			"period": _seconds(item.get("interval")), "label": _label_of(item, "效果 %d" % (i + 1)),
			"caption": key.left(72) if kind in ["tag", "event"] else "", "mark": MARKS.get(kind, MARKS.custom)})
		if valid:
			_end = maxf(_end, at + length)
	if _drag < 0:
		_scale = maxf(_end, 1e-9) if _end > 0.0 else 1.0


func _left() -> float:
	return clampf(roundf(size.x * 0.245), 55, 144)


func _width() -> float:
	return maxf(1.0, size.x - _left() - 24.0)


func _x(t: float) -> float:
	return _left() + clampf(t / _scale, 0.0, 1.0) * _width()


func _time(x: float) -> float:
	return clampf((x - _left()) / _width(), 0.0, 1.0) * _end


func _text(text: String, x: float, cy: float, w: float, color: Color, px := 12, bold := false, mono := false, centered := false) -> void:
	if w < 6:
		return
	var f := S.font(bold, mono)
	var baseline := cy + (f.get_ascent(px) - f.get_descent(px)) * 0.5
	var align := HORIZONTAL_ALIGNMENT_CENTER if centered else HORIZONTAL_ALIGNMENT_LEFT
	draw_string(f, Vector2(roundf(x), roundf(baseline)), text, align, floorf(w), px, color)


func _icon_label(icon: String, caption: String, y: float, color: Color, text_color: Color) -> void:
	var left := 9.0
	if _left() >= 82:
		draw_texture(S.ic(icon, color, 15), Vector2(10, roundf(y - 7.5)))
		left = 31.0
	var width := _left() - left - 17
	var f := S.font()
	if f.get_string_size(caption, HORIZONTAL_ALIGNMENT_LEFT, -1, 12).x > width:
		caption = caption.left(maxi(1, int(width / 12) - 1)) + "…"
	_text(caption, left, y, width, text_color)


func _draw() -> void:
	if size.x <= 95:
		return
	draw_style_box(S.box(S.BG, 7, S.EDGE), Rect2(Vector2.ZERO, size))
	draw_style_box(S.box(S.PANE, 6), Rect2(1, 1, _left() - 12, size.y - 2))
	for y in [RULER, TRACKS - 2]:
		draw_line(Vector2(1, y), Vector2(size.x - 1, y), S.EDGE)
	var pointer := _hover.x >= _left() - 4 and Rect2(Vector2.ZERO, size).has_point(_hover)
	_draw_ruler(pointer or _drag >= 0 or _scrubbing)
	_draw_phases()
	for i in range(_offset, mini(_offset + VISIBLE, _effects.size())):
		_draw_effect(i)
	if _effects.is_empty():
		_icon_label("effect", "效果", TRACKS + 19, S.FAINT, S.SUB)
		_text("尚未添加效果", _left() + 5, TRACKS + 19, _width(), S.FAINT)
	if _effects.size() > VISIBLE:
		var track := float(LANE * VISIBLE - 4)
		var unit := track / _effects.size()
		var h := maxf(10, unit * VISIBLE)
		var top := TRACKS + 2 + (track - h) * _offset / (_effects.size() - VISIBLE)
		draw_style_box(S.box(S.EDGE, 2), Rect2(size.x - 8, TRACKS + 2, 4, track))
		draw_style_box(S.box(S.FAINT, 2), Rect2(size.x - 8, top, 4, h))
	if _head >= 0:
		var x := _x(_head)
		draw_line(Vector2(x, 25), Vector2(x, size.y - 3), S.ACCENT, 1.5)
		draw_colored_polygon(PackedVector2Array([Vector2(x - 5, 22), Vector2(x + 5, 22), Vector2(x + 5, 27), Vector2(x, 32), Vector2(x - 5, 27)]), S.ACCENT)
	if pointer or _drag >= 0 or _scrubbing:
		var x := clampf(_hover.x, _left(), _left() + _width())
		var label := S.dec(_time(x), 3) + "s"
		if _drag >= 0:
			x = _x(_phases[_drag].at + _proposed)
			label = S.dec(_proposed) + "s"
		draw_dashed_line(Vector2(x, 23), Vector2(x, size.y - 4), Color(S.INK, 0.6), 1, 4)
		var w := minf(size.x - 8, maxf(55, label.length() * 7.5 + 12))
		var left := clampf(x - w / 2, 4, size.x - w - 4)
		draw_style_box(S.box(S.ACCENT, 4), Rect2(left, 3, w, 19))
		_text(label, left, 12, w, S.BG, 12, true, true, true)


func _draw_ruler(hovering: bool) -> void:
	_icon_label("clock", "时间", 15, S.FAINT, S.SUB)
	var rough := _scale / maxf(1, floorf(_width() / 64.0))
	var mag := pow(10.0, floorf(log(rough) / log(10.0)))
	var step := mag
	for factor in [1.0, 2.0, 2.5, 5.0, 10.0]:
		step = mag * factor
		if step >= rough:
			break
	var count := int(ceil(_scale / step)) * 5 if _end > 0 else 1
	var digits := clampi(1 - int(floorf(log(step) / log(10.0))), 1, 5)
	for n in count:
		var t := step * n / 5.0
		if t >= _scale:
			break
		var x := roundf(_x(t))
		var major := n % 5 == 0
		draw_line(Vector2(x, RULER - (8 if major else 4)), Vector2(x, RULER), S.LINE if major else S.EDGE)
		if major:
			draw_line(Vector2(x, RULER + 1), Vector2(x, size.y - 4), Color(S.EDGE, 0.6))
			if x < _x(_scale) - 51 and not (hovering and absf(x - _hover.x) < 56):
				_text(S.dec(t, digits) + "s", x - 22, 12, 44, S.FAINT, 11, false, true, true)
	var last := _x(_scale)
	if not hovering or _hover.x < last - 55:
		_text(S.dec(_scale, digits) + "s" if _end > 0 else "瞬发", last - 30, 12, 52, S.SUB, 11, false, _end > 0, true)
	draw_line(Vector2(last, 22), Vector2(last, size.y - 4), S.EDGE)


func _draw_phases() -> void:
	var selected := _drag if _drag >= 0 else (_index if _section == "phases" else -1)
	var hot := _phase_at(_hover)
	var current := selected if _drag >= 0 or hot < 0 else hot
	if current >= 0 and current < _phases.size() and _left() >= 82:
		_icon_label("phase", _phases[current].label, 49, S.STAGE[current % S.STAGE.size()], S.INK)
	else:
		_icon_label("phase", "阶段", 49, S.SKY, S.SUB)
	if _phases.is_empty():
		_text("尚未添加阶段", _left() + 5, 49, _width(), S.FAINT)
		return
	var last := -10.0
	for i in _phases.size():
		var start := _phase_x(i)
		if (_phase_x(i, true) - last < 1 and start - last < 1) or i == selected or i == hot:
			continue
		_phase_bar(i, false, false)
		last = start
	if hot >= 0 and hot != selected:
		_phase_bar(hot, false, true)
	if selected >= 0 and selected < _phases.size():
		_phase_bar(selected, true, hot == selected)


func _phase_x(i: int, right := false) -> float:
	# 所有阶段均为瞬发时，用等宽槽位保留选择和拖动入口。标尺仍显示瞬发。
	if _end == 0 and _drag < 0:
		return _left() + _width() * (i + int(right)) / _phases.size()
	var p: Dictionary = _phases[i]
	return _x(p.at + p.length if right else p.at)


func _phase_bar(i: int, selected: bool, hot: bool) -> void:
	var phase: Dictionary = _phases[i]
	var tint: Color = S.STAGE[i % S.STAGE.size()]
	var start := roundf(_phase_x(i))
	var finish := roundf(_phase_x(i, true))
	var w := finish - start
	if w < 5:
		_diamond(Vector2(start, 49), 6 if hot or selected else 4, tint)
		return
	var fill := Color(tint, 0.32 if selected else (0.26 if hot else 0.16))
	var edge := tint if selected else Color(tint, 0.68 if hot else 0.34)
	draw_style_box(S.box(fill, 4, edge), Rect2(start + 1, 36, w - 2, 26))
	if w < 14:
		return
	var caption: String = phase.label
	var len_text := S.dec(phase.length) + "s"
	var small := w < 40
	var room := w - (4.0 if small else 14.0)
	var px := 11 if small else 12
	var f := S.font(true)
	if f.get_string_size(caption + "  " + len_text, HORIZONTAL_ALIGNMENT_LEFT, -1, px).x <= room:
		caption += "  " + len_text
	elif f.get_string_size(caption, HORIZONTAL_ALIGNMENT_LEFT, -1, px).x > room:
		caption = str(i + 1)
	_text(caption, start + (2 if small else 6), 49, room, S.INK if hot or selected else tint, px, true, false, true)
	if not small:
		draw_line(Vector2(finish - 5, 43), Vector2(finish - 5, 55), Color(tint, 0.9 if hot or selected else 0.55), 2)


func _diamond(p: Vector2, r: float, color: Color) -> void:
	draw_colored_polygon(PackedVector2Array([p + Vector2(0, -r), p + Vector2(r, 0), p + Vector2(0, r), p + Vector2(-r, 0)]), color)


func _draw_effect(i: int) -> void:
	var item: Dictionary = _effects[i]
	var cy := float(TRACKS + (i - _offset) * LANE + LANE / 2)
	var selected := _section == "effects" and i == _index
	var hot := _effect_at(_hover) == i
	var tint: Color = item.mark[1] if item.valid else S.RED
	if selected or hot:
		draw_style_box(S.box(Color(tint, 0.105 if selected else 0.06), 4), Rect2(4, cy - 12, size.x - 14, 24))
	if selected:
		draw_style_box(S.box(tint, 2), Rect2(3, cy - 8, 3, 16))
	_icon_label(item.mark[0] if item.valid else "warn", item.label, cy, tint, S.INK if selected or hot else S.SUB)
	if not item.valid:
		_text("阶段引用缺失", _left() + 4, cy, _width(), S.RED)
		return
	var x := _x(item.at)
	var finish := _x(item.at + item.length)
	var w := finish - x
	if item.base < item.at:
		draw_dashed_line(Vector2(_x(item.base), cy), Vector2(x, cy), Color(tint, 0.5), 1, 3)
	var note: String = item.caption
	if w > 2:
		draw_style_box(S.box(Color(tint, 0.22), 4, Color(tint, 0.75 if selected or hot else 0.42)), Rect2(x, cy - 8, w, 16))
		if item.period > 0:
			var periods: float = floor(item.length / item.period + 1e-10)
			var stride := maxf(1.0, ceilf(periods * 8 / w))
			if is_finite(periods):
				for n in range(1, int(periods / stride) + 1):
					var tick := _x(item.at + n * stride * item.period)
					draw_line(Vector2(tick, cy - 5), Vector2(tick, cy + 5), tint, 2)
				note = "%s 次" % S.dec(periods + 1.0, 0)
		elif not note.is_empty() and w > note.length() * 7 + 18:
			_text(note, x + 8, cy, w - 14, tint, 11, false, true)
			note = ""
	elif note.is_empty() and item.length <= 0:
		note = "瞬发"
	_diamond(Vector2(x, cy), 6 if selected or hot else 5, tint)
	if not note.is_empty():
		var room := _left() + _width() - finish - 10
		if room > 26:
			_text(note, finish + 9, cy, room, tint if hot else S.FAINT, 11)
		elif x - _left() >= 52 and note.length() < 7:
			_text(note, x - 51, cy, 43, S.FAINT, 11, false, false, true)


func _phase_at(p: Vector2) -> int:
	if p.y < RULER or p.y >= TRACKS or p.x < _left() - 6:
		return -1
	for i in _phases.size():
		var finish := _phase_x(i, true)
		if p.x >= _phase_x(i) - 3 and p.x <= finish + 2:
			# 瞬发标记居中覆盖前一条的末端，左侧手柄仍归前一条。
			if _end > 0 and i + 1 < _phases.size() and _phases[i + 1].length == 0 and absf(p.x - finish) <= 3:
				return i + 1
			return i
	return -1


func _effect_at(p: Vector2) -> int:
	if p.y < TRACKS or p.x < 0:
		return -1
	var i := int((p.y - TRACKS) / LANE)
	return _offset + i if i < VISIBLE and _offset + i < _effects.size() else -1


func _is_edge(i: int, x: float) -> bool:
	return i >= 0 and absf(x - _phase_x(i, true)) <= 7


func _get_tooltip(at_position: Vector2) -> String:
	var i := _phase_at(at_position)
	if i >= 0:
		var phase: Dictionary = _phases[i]
		return "%s · 持续 %s 秒\n拖动右侧边缘调整时长" % [phase.label, S.dec(phase.length)]
	i = _effect_at(at_position)
	if i >= 0:
		var item: Dictionary = _effects[i]
		if not item.valid:
			return item.label + " · 请关联有效阶段"
		var tip := "%s · %s 秒开始" % [item.label, S.dec(item.at)]
		if item.length > 0:
			tip += " · 持续 %s 秒" % S.dec(item.length)
		if item.period > 0:
			tip += " · 每 %s 秒触发" % S.dec(item.period)
		if _effects.size() > VISIBLE:
			tip += "\n滚轮切换效果轨道 · %d / %d" % [i + 1, _effects.size()]
		return tip
	return "单击或拖动标尺定位时间" if at_position.y < RULER else ""


func _leave() -> void:
	if _drag < 0 and not _scrubbing:
		_hover = Vector2(-1, -1)
		queue_redraw()


func _cancel() -> void:
	_scrubbing = false
	if _drag >= 0:
		_drag = -1
		_layout_tracks()
	_leave()


func _scrub() -> void:
	set_playhead(_time(_hover.x))
	scrubbed.emit(_head)


func _drag_duration() -> float:
	var dx := _hover.x - _down_x
	return maxf(0, snappedf(_original + dx * _scale / _width(), 0.01)) if absf(dx) >= 2 else _original


func _gui_input(event: InputEvent) -> void:
	if event.is_action_pressed("ui_cancel") and (_drag >= 0 or _scrubbing):
		_cancel()
		accept_event()
		return
	if not event is InputEventMouse:
		return
	_hover = event.position
	queue_redraw()
	var phase := _phase_at(_hover)
	var effect := _effect_at(_hover)
	if event is InputEventMouseMotion:
		if _drag >= 0:
			_proposed = _drag_duration()
			_layout_tracks()
		elif _scrubbing:
			_scrub()
		elif _is_edge(phase, _hover.x):
			mouse_default_cursor_shape = CURSOR_HSIZE
		elif phase >= 0 or effect >= 0:
			mouse_default_cursor_shape = CURSOR_POINTING_HAND
		else:
			mouse_default_cursor_shape = CURSOR_CROSS if _hover.x >= _left() else CURSOR_ARROW
		return
	if not event is InputEventMouseButton:
		return
	if event.pressed and event.button_index in [MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_DOWN]:
		if _effects.size() > VISIBLE and _hover.y >= TRACKS:
			var direction := 1 if event.button_index == MOUSE_BUTTON_WHEEL_DOWN else -1
			var next := clampi(_offset + direction, 0, _effects.size() - VISIBLE)
			if next != _offset:
				_offset = next
				accept_event()
		return
	if event.button_index != MOUSE_BUTTON_LEFT:
		return
	accept_event()
	if event.pressed:
		grab_focus()
		if _is_edge(phase, _hover.x):
			_drag = phase
			_down_x = _hover.x
			_original = _phases[phase].length
			_proposed = _original
		elif phase >= 0:
			picked.emit("phases", phase)
		elif effect >= 0:
			picked.emit("effects", effect)
		elif _hover.x >= _left() - 5:
			_scrubbing = true
			_scrub()
	else:
		# 鼠标移动可能按帧合并，以松开位置为准。同一位置不重复发送定位信号。
		if _scrubbing and _head != _time(_hover.x):
			_scrub()
		_scrubbing = false
		if _drag >= 0:
			var i := _drag
			_proposed = _drag_duration()
			_drag = -1
			_layout_tracks()
			if not is_equal_approx(_original, _proposed):
				retimed.emit(i, _proposed)
			else:
				picked.emit("phases", i)
