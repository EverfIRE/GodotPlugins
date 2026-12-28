extends SceneTree

const Graph := preload("res://addons/ef_ability/editor/chain_graph.gd")

var graph := Graph.new()
var signals_seen: Array = []
var failures := 0
var checks := 0


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	root.add_child(graph)
	graph.add_chain.connect(func(): signals_seen.append("add"))
	graph.open_ability.connect(func(id): signals_seen.append(id))
	graph.select_chain.connect(func(index): signals_seen.append(index))
	graph.size = Vector2(800, 300)
	graph.configure({}, "")
	await process_frame
	_expect(graph._hit(Vector2(400, 150)).is_empty(), "空目录不可操作")
	var data := {"abilities": [
		{"id": "root", "name": "焰心迸发", "chains": []},
		{"id": "echo", "name": "震荡回响", "chains": []},
		{"id": "end", "name": "回流", "chains": []},
	]}
	graph.configure(data, "root")
	_click(graph._empty_box.get_center())
	_click(Vector2(graph._root_box.end.x, 0))
	_expect(signals_seen == ["add", "add"], "空分支和端点可添加连锁")
	var rules: Array = data.abilities[0].chains
	rules.append({"to": "echo", "event": "Hit.Fire", "chance": 1.0})
	rules.append({"to": "echo", "event": "Hit.Fire", "chance": 0.5})
	graph.configure(data, "root", 1)
	await process_frame
	_expect(graph._visible_edges.size() == 2, "同目标重复边单独显示")
	var edge: Dictionary = graph._visible_edges[1]
	_expect(edge.selected, "选中原数组中的第二条")
	_click(edge.label.get_center())
	_click(edge.box.get_center())
	_click(edge.line[16])
	_expect(signals_seen.slice(2) == [1, "echo", 1], "点击标签、节点、连线")
	var center := graph.size * 0.5
	var before := (center - graph._origin) / graph._zoom
	graph.zoom_by(1.5)
	_expect(((center - graph._origin) / graph._zoom).is_equal_approx(before), "中心缩放锚点不变")
	var pan_before := graph._origin
	_button(center, MOUSE_BUTTON_MIDDLE, true)
	var motion := InputEventMouseMotion.new()
	motion.relative = Vector2(66, 30)
	motion.position = center + motion.relative
	graph._gui_input(motion)
	_button(motion.position, MOUSE_BUTTON_MIDDLE, false)
	_expect((graph._origin - pan_before).is_equal_approx(motion.relative), "中键拖动")
	graph.fit()
	_expect(graph._auto_fit, "恢复适配")
	rules.append({"to": "absent", "event": "Lost"})
	rules.append({"to": "root", "event": "Again"})
	data.abilities[1].chains = [{"to": "end"}]
	data.abilities[2].chains = [{"to": "root"}]
	graph.size = Vector2(440, 260)
	graph.configure(data, "root", 2)
	await process_frame
	_expect(graph._sources.size() == 1 and graph._targets[0].loop and graph._targets[3].loop, "识别多跳循环及自环")
	_expect(graph._visible_edges[1].broken, "目标不存在时标记缺失")
	_click(graph._visible_edges[1].box.get_center())
	_click(graph._visible_edges[2].box.get_center())
	_expect(signals_seen.slice(5) == [2, 3], "自环和缺失目标可直接修复")
	var upstream: Dictionary = graph._visible_edges[0]
	_click(upstream.label.get_center())
	_expect(signals_seen.slice(7) == ["end"], "未连接来源规则信号时仍能跳转")
	graph.open_source_chain.connect(func(id, index): signals_seen.append([id, index]))
	_click(upstream.label.get_center())
	_click(upstream.box.get_center())
	_expect(signals_seen.slice(8) == [["end", 0], "end"], "上游规则跳转保留下标，点击节点仅打开来源")
	for i in 1000:
		rules.append({"to": "echo", "event": "Damage.Hit.%d" % i})
	graph.configure(data, "root", 1001)
	for dimensions in [Vector2(440, 260), Vector2(518, 480), Vector2(850, 360), Vector2(970, 340), Vector2(1270, 680)]:
		graph.size = dimensions
		await process_frame
		_expect(graph._visible_edges.size() <= 9, "千条连锁仅布局可见页")
		var selected := 0
		for candidate in graph._visible_edges:
			selected += int(candidate.selected)
			var r: Rect2 = candidate.box
			_expect(Rect2(Vector2.ZERO, dimensions).encloses(Rect2(graph._origin + r.position * graph._zoom, r.size * graph._zoom)), "适配后节点位于视口内")
			_expect(not graph._root_box.intersects(r) and not graph._root_box.intersects(candidate.label), "分支与主节点不交叠")
		_expect(selected == 1, "调整尺寸后选中项仍可见")
	var old_page: int = graph._pages[1]
	var prev: Vector2 = graph._pagers[0].box.position + Vector2(12, 12)
	_button(prev, MOUSE_BUTTON_LEFT, true)
	_button(prev, MOUSE_BUTTON_LEFT, false)
	_expect(graph._pages[1] == old_page - 1, "正确翻页")
	graph.queue_free()
	await process_frame
	print("graph_test: %d checks, %d failures" % [checks, failures])
	quit(1 if failures else 0)


func _button(position: Vector2, button: MouseButton, pressed: bool) -> void:
	var input := InputEventMouseButton.new()
	input.button_index = button
	input.pressed = pressed
	input.position = position
	graph._gui_input(input)


func _click(world: Vector2) -> void:
	var point := graph._origin + world * graph._zoom
	_button(point, MOUSE_BUTTON_LEFT, true)
	_button(point, MOUSE_BUTTON_LEFT, false)


func _expect(value: bool, message: String) -> void:
	checks += 1
	if not value:
		failures += 1
		push_error(message)
