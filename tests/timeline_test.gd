extends SceneTree
## godot --headless --path . --script res://tests/timeline_test.gd
## 事件经独立视口路由，不直接调用控件的输入处理方法。

const Timeline = preload("res://addons/ef_ability/editor/timeline.gd")
const EXAMPLE := {
	"id": "fire",
	"phases": [
		{"id": "aim", "name": "蓄力", "duration": 1.0},
		{"id": "hit", "name": "命中", "duration": 2.0},
	],
	"effects": [
		{"phase": "hit", "name": "灼烧", "type": "damage", "delay": 0.5, "duration": 2.5, "interval": 0.5},
		{"phase": "aim", "name": "蓄力标记", "type": "tag", "key": "Cast.Charged", "duration": 1.0},
	],
}

var view := SubViewport.new()
var bar := Timeline.new()
var picks := []
var edits := []
var seeks := []
var checks := 0
var failed := 0
var pressed := false
var previous := Vector2.ZERO


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	view.size = Vector2i(1320, 400)
	root.add_child(view)
	view.add_child(bar)
	bar.position = Vector2(40, 30)
	bar.size = Vector2(768, 206)
	bar.picked.connect(func(section, index): picks.append([section, index]))
	bar.retimed.connect(func(index, seconds): edits.append([index, seconds]))
	bar.scrubbed.connect(func(seconds): seeks.append(seconds))
	view.notify_mouse_entered()
	bar.configure(EXAMPLE, "phases", 0)
	await process_frame
	_selection()
	_drag()
	_cancel()
	_playhead()
	await _boundaries()
	await _many_tracks()
	view.free()
	print("Timeline: %d checks, %d failed" % [checks, failed])
	quit(1 if failed else 0)


func _check(ok: bool, message: String) -> void:
	checks += 1
	if not ok:
		failed += 1
		push_error(message)


func _move(x: float, y: float) -> void:
	var ev := InputEventMouseMotion.new()
	ev.position = bar.position + Vector2(x, y)
	ev.global_position = ev.position
	ev.relative = ev.position - previous
	ev.button_mask = MOUSE_BUTTON_MASK_LEFT if pressed else 0
	previous = ev.position
	view.push_input(ev, true)


func _button(x: float, y: float, down: bool, button := MOUSE_BUTTON_LEFT) -> void:
	if button == MOUSE_BUTTON_LEFT:
		pressed = down
	var ev := InputEventMouseButton.new()
	ev.position = bar.position + Vector2(x, y)
	ev.global_position = ev.position
	ev.pressed = down
	ev.button_index = button
	ev.button_mask = MOUSE_BUTTON_MASK_LEFT if pressed else 0
	previous = ev.position
	view.push_input(ev, true)


func _click(x: float, y: float, button := MOUSE_BUTTON_LEFT) -> void:
	_move(x, y)
	_button(x, y, true, button)
	_button(x, y, false, button)


func _selection() -> void:
	# 当前宽度下零点在 144 像素，末端在 744 像素，每秒 150 像素。
	_check(bar.span() == 4.0, "总时长需要覆盖阶段之后的持续效果")
	_check(is_equal_approx(bar._x(1.0), 294), "一秒边界位置不正确")
	_move(290, 49)
	_check(bar.mouse_default_cursor_shape == Control.CURSOR_HSIZE, "阶段尾端应显示时长调整手势")
	_check(picks.is_empty() and edits.is_empty() and seeks.is_empty(), "悬停不能提交任何操作")
	_click(210, 49)
	_click(462, 49)
	_click(25, 82)
	_click(211, 108)
	_check(picks == [["phases", 0], ["phases", 1], ["effects", 0], ["effects", 1]], "阶段与效果点击应保留源下标")
	_click(210, 49, MOUSE_BUTTON_RIGHT)
	_click(16, 17)
	_check(picks.size() == 4 and seeks.is_empty(), "右键和左侧时间标题不应改变选择")
	_check("0.5" in bar._get_tooltip(Vector2(25, 82)), "周期轨道悬停应显示间隔")
	_button(290, 49, true)
	_move(291, 49)
	_button(291, 49, false)
	_check(picks.size() == 5 and picks.back() == ["phases", 0] and edits.is_empty(), "边缘单击轻微抖动不得误改时长")


func _drag() -> void:
	var source := EXAMPLE.duplicate(true)
	bar.configure(source, "phases", 0)
	_button(290, 49, true)
	_move(320, 50)
	_move(365, 65)
	_check(is_equal_approx(bar.span(), 4.5), "预览需同步移动后续阶段及其延迟效果")
	_check(edits.is_empty(), "拖动过程中不得提交")
	_button(365, 65, false)
	_check(edits == [[0, 1.5]], "拖动松开时只提交一次，按初始比例尺换算")
	_check(source == EXAMPLE and bar.span() == 4, "信号交给调用方，不直接改写源配置")
	_button(290, 49, true)
	_move(-15, 49)
	_button(-15, 49, false)
	_check(edits.size() == 2 and edits.back() == [0, 0.0], "拖出控件左端仍收到松开事件并限制非负时长")
	_button(590, 49, true)
	_move(623, 49)
	_button(635, 49, false)
	_check(edits.size() == 3 and edits[-1][0] == 1 and is_equal_approx(edits[-1][1], 2.30), "应使用最终松开位置，避免遗漏最后一段位移")
	_check(seeks.is_empty(), "拖阶段不能同时拖动播放头")


func _cancel() -> void:
	var count := edits.size()
	_button(290, 49, true)
	_move(365, 49)
	var esc := InputEventKey.new()
	esc.keycode = KEY_ESCAPE
	esc.pressed = true
	view.push_input(esc, true)
	_button(365, 49, false)
	_check(edits.size() == count and bar.span() == 4.0, "Esc 应放弃预览")
	_button(290, 49, true)
	_move(365, 49)
	bar.release_focus()
	_button(365, 49, false)
	_check(edits.size() == count and bar.span() == 4.0, "失去焦点时取消未提交拖动")
	_button(290, 49, true)
	_move(365, 49)
	bar.configure(EXAMPLE, "effects", 0)
	_button(365, 49, false)
	_check(edits.size() == count and bar.span() == 4.0, "重新配置后不能提交旧阶段的拖动")


func _playhead() -> void:
	seeks.clear()
	bar.set_playhead(3.5)
	_check(bar._head == 3.5 and seeks.is_empty(), "外部播放推进不应回发定位信号")
	bar.set_playhead(-1)
	_check(bar._head < 0.0, "负数隐藏播放头")
	bar.set_playhead(INF)
	_check(bar._head < 0.0, "非法时间不得进入绘图")
	_button(294, 15, true)
	_move(519, 15)
	_check(seeks == [1.0, 2.5] and bar._head == 2.5, "拖动标尺即刻定位")
	_move(800, 15)
	_move(25, 15)
	_check(seeks.size() == 4 and seeks[-2] == 4.0 and seeks[-1] == 0.0, "拖出时间范围时限制在首尾")
	_button(369, 15, false)
	_check(not seeks.is_empty() and is_equal_approx(seeks.back(), 1.5), "播放头应落在松开的准确位置")
	var count := seeks.size()
	_move(450, 15)
	_check(seeks.size() == count, "松开后悬停不能继续定位")
	_click(444, 15)
	_check(seeks.size() == count + 1 and seeks.back() == 2.0, "单击标尺只发一次信号")
	bar.configure(EXAMPLE, "phases", 1)
	_check(bar._head == 2.0, "同一能力切换选中项保留播放位置")


func _boundaries() -> void:
	bar.configure({"id": "empty", "phases": [], "effects": []}, "base", -1)
	_check(bar.span() == 0 and bar._head < 0, "切换能力时重置播放头")
	_click(460, 15)
	_check(not seeks.is_empty() and seeks.back() == 0, "零秒时间轴始终定位到零")
	var a := EXAMPLE.duplicate(true)
	a.phases[0].duration = 0
	a.phases[1].duration = 0
	a.effects = []
	bar.configure(a, "base", -1)
	await process_frame
	picks.clear()
	_click(294, 49)
	_click(594, 49)
	_check(picks == [["phases", 0], ["phases", 1]], "多个瞬发阶段应可分别点选")
	a.phases[0].duration = 1.0
	a.phases[1].duration = 2.0
	a.phases.insert(1, {"id": "instant", "duration": 0, "name": "瞬发"})
	bar.configure(a, "phases", 1)
	picks.clear()
	_click(344, 49)
	_check(picks == [["phases", 1]], "边界上的瞬发标记不应被前一阶段拦截")
	_click(339, 49)
	_check(not picks.is_empty() and picks.back() == ["phases", 0], "瞬发标记旁边仍可操作前一阶段的手柄")
	a.phases = [{"id": "bad", "duration": NAN}, null, {"duration": -1.0}]
	a.effects = [{"phase": "missing", "duration": 50}, null, {"phase": "bad", "interval": INF}]
	bar.configure(a, "effects", 2)
	await process_frame
	_check(bar.span() == 0.0 and not bar._effects[0].valid, "缺引用和非有限数字不应拉长时间轴")
	_check("有效阶段" in bar._get_tooltip(Vector2(50, 83)), "悬停应指出缺失引用")


func _many_tracks() -> void:
	var many := {"id": "dense", "phases": [], "effects": []}
	for i in 1000:
		many.phases.append({"id": str(i), "duration": 0.001})
		many.effects.append({"phase": str(i), "duration": 0.1, "interval": 1e-10})
	bar.size.x = 460
	bar.configure(many, "effects", 999)
	await process_frame
	_check(is_equal_approx(bar.span(), 1.099), "密集阶段按时长累积，效果尾部计入总时长")
	_check(bar.custom_minimum_size.y <= 210 and bar._offset == 995, "大量效果要保持紧凑，自动定位末尾选中项")
	picks.clear()
	_click(15, 186)
	_click(15, 90, MOUSE_BUTTON_WHEEL_DOWN)
	_check(bar._offset == 995 and picks == [["effects", 999]], "最末行与滚轮下界")
	_click(15, 90, MOUSE_BUTTON_WHEEL_UP)
	_click(15, 82)
	_check(bar._offset == 994 and picks.back() == ["effects", 994], "滚轮换轨后仍按真实下标选择")
	bar.configure(many, "effects", 0)
	_click(15, 90, MOUSE_BUTTON_WHEEL_UP)
	_check(bar._offset == 0, "最上行不能向前越界")
	bar.size.x = 1200
	await process_frame
	_click((bar._left() + bar._x(bar.span())) / 2, 14)
	_check(not seeks.is_empty() and is_equal_approx(seeks.back(), bar.span() / 2.0), "调整宽度后定位与比例尺一致")
