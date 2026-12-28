extends SceneTree
## godot --headless --path . --script res://tests/preview_test.gd

const Preview = preload("res://addons/ef_ability/editor/preview.gd")
const Timeline = preload("res://addons/ef_ability/editor/timeline.gd")
const Simulator = preload("res://addons/ef_ability/editor/simulator.gd")
const S = preload("res://addons/ef_ability/editor/skin.gd")
var _checks := 0
var _failures := 0


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	_timing()
	_entry_and_tags()
	_triggers()
	_limits()
	_editing()
	await _timeline()
	await _simulator()
	print("Ability preview: %d checks, %d failed" % [_checks, _failures])
	quit(1 if _failures else 0)


func _check(condition: bool, detail: String) -> void:
	_checks += 1
	if not condition:
		_failures += 1
		push_error(detail)


func _ability(id: String) -> Dictionary:
	return {
		"id": id, "name": "能力 " + id, "category": "测试", "color": "#98BCEF", "description": "",
		"attributes": [{"key": "power", "name": "强度", "value": 8.0}],
		"tags": [], "chains": [], "events": [], "effects": [],
		"phases": [{"id": "hit", "name": "命中", "duration": 0.2, "condition": ""}],
	}


func _effect(kind := "damage", key := "power", formula := "power * 2") -> Dictionary:
	return {
		"id": kind, "name": "试算效果", "phase": "hit", "type": kind, "key": key, "target": "target",
		"formula": formula, "delay": 0.0, "interval": 0.0, "duration": 0.0, "condition": "",
		"stacks": 1, "stacking": "refresh",
	}


func _chain(to: String) -> Dictionary:
	return {"event": "Hit.Fire", "to": to, "chance": 1.0, "delay": 0.0, "condition": ""}


func _find(result: Dictionary, id: String, kind: String) -> Array:
	return result.rows.filter(func(row): return row.ability == id and row.kind == kind)


func _timing() -> void:
	var a := _ability("a")
	var b := _ability("b")
	var effect := _effect()
	effect.merge({"duration": 0.3, "interval": 0.1, "delay": 0.05, "stacks": 3, "stacking": "add"}, true)
	a.effects.append(effect)
	a.phases.push_front({"id": "aim", "name": "前摇", "duration": 0.1, "condition": ""})
	a.events.append({"mode": "emit", "key": "Hit.Fire", "phase": "hit", "condition": "power > 0"})
	a.chains.append(_chain("b"))
	a.chains[0].delay = 0.02
	b.effects.append(_effect())
	var data := {"version": 1, "abilities": [a, b]}
	var snapshot := data.duplicate(true)
	var run := Preview.simulate(data, "a", {"power": 13.0})
	_check(run.ok and data == snapshot, "预览不可修改输入")
	var hits := _find(run, "a", "effect")
	_check(hits.size() == 4 and hits[0].value == 26.0 and hits[0].index == 0, "周期含首尾，层数不乘单次数值")
	_check(hits.size() == 4 and is_equal_approx(hits[0].time, 0.15) and is_equal_approx(hits[-1].time, 0.45), "阶段起点加延迟，周期可跨阶段")
	var follow := _find(run, "b", "effect")
	_check(follow.size() == 1 and follow[0].value == 16.0 and is_equal_approx(follow[0].time, 0.32), "联动使用自身默认属性和指定延迟")
	_check(is_equal_approx(run.duration, 0.52), "预览时长含子能力完成时间")
	var ordered := true
	for i in range(1, run.rows.size()):
		ordered = ordered and run.rows[i].time >= run.rows[i - 1].time
	_check(ordered, "嵌套连锁与周期结算应按时间排列")
	a.phases[0].condition = "power < 0"
	a.events[0].condition = "false"
	_run_skip(data, "跳过的阶段不计入总时长", 0.35)


func _run_skip(data: Dictionary, title: String, duration: float) -> void:
	var run := Preview.simulate(data, "a")
	_check(run.ok and _find(run, "a", "skip").size() > 0 and _find(run, "b", "phase").is_empty() and is_equal_approx(run.duration, duration), title)


func _entry_and_tags() -> void:
	var a := _ability("a")
	a.phases.push_front({"id": "warm", "name": "前摇", "duration": 1.0, "condition": ""})
	a.events.append({"mode": "listen", "key": "Input.Cast", "phase": "hit", "condition": "power > 5"})
	a.tags = [{"mode": "require", "key": "State.Ready"}, {"mode": "block", "key": "State.Stun"}]
	var data := {"version": 1, "abilities": [a]}
	var ctx := {"event": "Input.Cast", "tags": PackedStringArray(["State.Ready.Full"])}
	var run := Preview.simulate(data, "a", {}, ctx)
	var phases := _find(run, "a", "phase")
	_check(phases.size() == 1 and phases[0].index == 1 and is_equal_approx(run.duration, 0.2), "入口事件应从关联阶段开始，子标签满足父级")
	_check(_find(Preview.simulate(data, "a", {"power": 1}, ctx), "a", "phase").is_empty(), "入口条件失败")
	ctx.event = "Other"
	_check(_find(Preview.simulate(data, "a", {}, ctx), "a", "phase").is_empty(), "无匹配监听者")
	ctx.event = ""
	_check(_find(Preview.simulate(data, "a", {}, ctx), "a", "phase").size() == 2, "手动激活跳过入口事件")
	ctx.tags = ["State.Ready", "State.Stun.Heavy"]
	_check(_find(Preview.simulate(data, "a", {}, ctx), "a", "phase").is_empty(), "命中阻止标签")
	a.tags.append({"key": "State.Ready", "mode": "owned"})
	_run_skip(data, "能力分类不算持有标签", 0.0)


func _triggers() -> void:
	var a := _ability("a")
	var b := _ability("b")
	var other := _ability("other")
	other.events.append({"mode": "listen", "key": "Hit.Fire", "phase": "", "condition": ""})
	a.tags.append({"mode": "grant", "key": "Buff.Flame"})
	a.effects = [_effect("tag", "Burning", ""), _effect("event", "Hit.Fire", "")]
	a.effects[0].target = "self"
	a.chains.append(_chain("b"))
	b.tags = [{"mode": "require", "key": "Buff"}, {"mode": "require", "key": "Burning"}]
	b.events.append({"mode": "emit", "key": "Hit.Fire", "phase": "", "condition": ""})
	b.chains.append(_chain("a"))
	var data := {"version": 1, "abilities": [a, b, other]}
	var run := Preview.simulate(data, "a")
	_check(run.ok and _find(run, "b", "phase").size() == 1, "事件效果可触发显式链，子节点继承标签")
	_check(_find(run, "other", "phase").is_empty(), "禁止隐式广播")
	_check(_find(run, "b", "warning").size() == 1 and _find(run, "a", "phase").size() == 1, "循环应终止")
	a.effects[0].target = "target"
	_check(_find(Preview.simulate(data, "a"), "b", "skip").size() == 1, "目标身上的标签不能赋给自身")
	a.chains[0].condition = "false"
	_run_skip(data, "链的条件失败", 0.2)
	a.chains[0].condition = ""
	a.chains[0].chance = 0
	_run_skip(data, "零概率不得触发", 0.2)
	a.chains[0].chance = 0.5
	var outcomes := {}
	for i in 20:
		run = Preview.simulate(data, "a", {}, {"seed": i})
		if run != Preview.simulate(data, "a", {}, {"seed": i}):
			_check(false, "固定种子必须复现全部记录")
		outcomes[_find(run, "a", "chain").size()] = true
	_check(outcomes.size() == 2, "种子可复现，非必定触发")


func _limits() -> void:
	var a := _ability("a")
	var data := {"version": 1, "abilities": [a]}
	a.effects = [_effect()]
	a.effects[0].interval = 1e-15
	a.effects[0].duration = 1200.0
	var run := Preview.simulate(data, "a")
	_check(run.rows.size() == Preview.MAX_ROWS and run.rows[-1].kind == "warning", "超短周期有界")
	a.effects[0].delay = 1e30
	_check(_find(Preview.simulate(data, "a"), "a", "warning").size() == 1, "超长延迟有界")
	data.abilities = []
	for i in range(Preview.MAX_DEPTH + 5):
		a = _ability("node%d" % i)
		a.events = [{"mode": "emit", "key": "Hit.Fire", "phase": "", "condition": ""}]
		a.chains = [_chain("node%d" % (i + 1))]
		data.abilities.append(a)
	run = Preview.simulate(data, "node0")
	_check(run.rows[-1].kind == "warning" and run.rows[-1].ability == "node%d" % (Preview.MAX_DEPTH - 1), "超长链有界")


func _editing() -> void:
	var a := _ability("a")
	var data := {"version": 1, "abilities": [a]}
	_check(not Preview.simulate({}, "a").ok, "空能力库应返回错误")
	_check(not Preview.simulate(data, "a", {"power": NAN}).ok, "拒绝无效试算属性")
	_check(not Preview.simulate(data, "a", {}, {"tags": null}).ok, "拒绝错误白板数据")
	a.effects = [_effect("damage", "power", "power / 0")]
	_check(not Preview.simulate(data, "a").ok, "公式错误应说明原因")
	a.effects[0].condition = "power < 0"
	_check(Preview.simulate(data, "a").ok, "跳过的效果不结算数值")
	a.effects[0].delay = INF
	_check(not Preview.simulate(data, "a").ok, "拒绝无限时间")
	a.effects = [null]
	_check(not Preview.simulate(data, "a").ok, "未填完的行不可崩溃")


func _mouse(t: Timeline, pos: Vector2, down := true, button := MOUSE_BUTTON_LEFT) -> void:
	var event := InputEventMouseButton.new()
	event.button_index = button
	event.position = pos
	event.pressed = down
	t._gui_input(event)


func _timeline() -> void:
	var t := Timeline.new()
	root.add_child(t)
	t.size = Vector2(460, 152)
	var a := _ability("test")
	a.effects = [_effect(), _effect("tag", "State.Burning", "1")]
	a.effects[0].interval = 0.001
	a.effects[0].duration = 0.6
	var changes: Array = []
	var picks: Array = []
	var scrubs: Array = []
	t.retimed.connect(func(i, seconds): changes.append([i, seconds]))
	t.picked.connect(func(section, i): picks.append([section, i]))
	t.scrubbed.connect(func(seconds): scrubs.append(seconds))
	t.configure(a, "phases", 0)
	await process_frame
	_check(is_equal_approx(t.span(), 0.6), "时间尺包含跨越阶段的效果")
	var phase := Vector2(t._x(0.1), 49)
	_mouse(t, phase)
	_mouse(t, phase, false)
	_mouse(t, Vector2(28, Timeline.TRACKS + 35))
	_check(picks == [["phases", 0], ["effects", 1]], "时间尺选择映射到真实下标")
	_mouse(t, Vector2(t._x(0.2) - 4, 50))
	var motion := InputEventMouseMotion.new()
	motion.position = Vector2(t._x(0.3) - 4, 50)
	t._gui_input(motion)
	await process_frame
	_check(changes.is_empty() and is_equal_approx(t._phases[0].length, 0.3), "移动时只预览，不提交")
	_mouse(t, motion.position, false)
	_check(changes.size() == 1 and changes[0][0] == 0 and is_equal_approx(changes[0][1], 0.3), "松开只提交一次")
	_check(a.phases[0].duration == 0.2, "控件不写入配置")
	var cursor := Vector2(t._x(0.45), 12)
	_mouse(t, cursor)
	_mouse(t, cursor, false)
	_check(scrubs.size() == 1 and is_equal_approx(scrubs[0], 0.45), "指针位置转换为秒数")
	for i in 25:
		a.effects.append(_effect())
	t.configure(a, "effects", 26)
	t.size.x = 1200
	await process_frame
	_check(t._offset == 22 and t.custom_minimum_size.y <= 210, "多轨保持高度上限，选中项自动滚入")
	_mouse(t, Vector2(30, 90), true, MOUSE_BUTTON_WHEEL_UP)
	_mouse(t, Vector2(30, 90))
	_check(picks.back() == ["effects", 21], "滚轮切换效果轨道")
	a.phases[0].duration = -1
	a.effects = [{"phase": "missing", "duration": 8.0}, null]
	t.configure(a, "effects", 0)
	t.size.x = 208
	t.set_playhead(0)
	await process_frame
	_check(t.span() == 0.0, "引用丢失或负数不能污染总时长")
	t.configure({"effects": null, "phases": [null]}, "phases", 3)
	await process_frame
	_check(t.span() == 0.0, "瞬发与待填写配置仍有可绘制的时间尺")
	t.free()


func _simulator() -> void:
	var a := _ability("a")
	var b := _ability("b")
	a.effects = [_effect()]
	a.events = [
		{"key": "Input.Hit", "mode": "listen", "phase": "", "condition": ""},
		{"key": "Hit.Fire", "mode": "emit", "phase": "", "condition": ""},
	]
	a.chains = [_chain("b")]
	a.tags = [{"key": "State.Silence", "mode": "block"}]
	var data := {"version": 1, "abilities": [a, b]}
	var original := data.duplicate(true)
	var sim := Simulator.new()
	sim.theme = S.palette()
	root.add_child(sim)
	sim.size = Vector2(850, 495)
	sim.configure(data, "a")
	var locations := []
	sim.locate.connect(func(id, section, index): locations.append([id, section, index]))
	await process_frame
	await process_frame
	_check(sim._trace.get_child_count() == 5 and sim._event.item_count == 2, "试算面板展示轨迹并列出入口")
	sim._trace.get_child(4).pressed.emit()
	_check(locations == [["b", "phases", 0]], "连锁目标定位到对应能力与阶段")
	sim._fields.power.text = "3.5"
	sim._fields.power.text_changed.emit("3.5")
	await process_frame
	_check(sim._trace.get_child(1)._row.value == 7.0, "覆盖输入实时重算")
	sim._tag_buttons["State.Silence"][0].pressed.emit()
	_check(sim._trace.get_child_count() == 1, "阻止标签可交互切换")
	sim._trace.get_child(0).pressed.emit()
	_check(locations.back() == ["a", "tags", 0], "阻止原因定位到对应标签")
	sim._seed.text = "abc"
	sim._seed.text_changed.emit("abc")
	await process_frame
	_check(sim._summary.text == "等待输入", "不合法的种子不得产生误导结果")
	sim._reset()
	_check(sim._trace.get_child_count() == 5 and sim._fields.power.text.to_float() == 8.0, "重置恢复原值")
	sim._event.select(1)
	sim._event.item_selected.emit(1)
	await process_frame
	_check(sim._trace.get_child(0)._row.kind == "event", "从指定监听事件演算")
	sim.size = Vector2(580, 250)
	await process_frame
	await process_frame
	var minimum := sim.get_combined_minimum_size()
	_check(minimum.x <= 580 and minimum.y <= 250, "试算面板窄屏应可滚动，实际最小尺寸 %s" % minimum)
	_check(sim._trace.size.x <= sim._trace_scroll.size.x and sim._left.size.x <= 210, "窄屏两栏适应可用宽度")
	_check(data == original, "试算面板不修改原始数据")
	sim.configure(data, "b")
	_check(sim._event.item_count == 1 and sim._trace.get_child_count() == 1, "切换能力后重建上下文")
	sim.free()
