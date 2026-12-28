extends SceneTree
## godot --headless --path . --script res://tests/library_list_test.gd

const StudioSkin = preload("res://addons/ef_ability/editor/skin.gd")
const API = preload("res://addons/ef_ability/runtime/ability_api.gd")
var _checks := 0
var _failures := 0
var _events: Array = []

class Probe extends "res://addons/ef_ability/editor/library_list.gd":
	var drawn: Array = []
	func _draw() -> void:
		drawn.clear()
		super()
	func _draw_item(a: Dictionary, top: int, hot: bool) -> void:
		drawn.append(a.id)
		super(a, top, hot)

func _initialize() -> void:
	_run.call_deferred()

func _check(ok: bool, message: String) -> void:
	_checks += 1
	if not ok:
		_failures += 1
		printerr("FAILED: " + message)

func _settle() -> void:
	for i in 4: await process_frame

func _key(list: Probe, code: Key) -> void:
	var event := InputEventKey.new()
	event.pressed = true
	event.keycode = code
	list._gui_input(event)

func _click(list: Probe, x: float, y: float, right := false) -> void:
	var event := InputEventMouseButton.new()
	event.button_index = MOUSE_BUTTON_RIGHT if right else MOUSE_BUTTON_LEFT
	event.position = Vector2(x, y)
	event.pressed = true
	list._gui_input(event)

func _run() -> void:
	var inside := PanelContainer.new()
	inside.theme = StudioSkin.palette()
	inside.size = Vector2(218, 280)
	root.add_child(inside)
	var scroll := StudioSkin.scroll(inside)
	var list := Probe.new()
	scroll.add_child(list)
	list.chosen.connect(func(id): _events.append("choose " + id))
	list.favorite.connect(func(id): _events.append("favorite " + id))
	list.context.connect(func(id): _events.append("context " + id))
	var abilities := []
	for i in 2000:
		var a := API.empty_ability("test.id%d" % i, "长名称用于验证在窄窗口的绘制范围 %d" % i)
		a.category = "第一类" if i < 1000 else "第二类"
		abilities.append(a)
	list.configure(abilities, "test.id0", ["test.id0"], ["test.id2"])
	await _settle()
	_check(list.get_child_count() == 0 and list.size.y > 100000, "single virtual canvas for 2000 entries")
	_check(list.size.x <= 218 and not scroll.get_h_scroll_bar().visible, "fits narrow viewport")
	_check(list.drawn.size() <= 7 and list.drawn.has("test.id0"), "only visible entries drawn")
	var top := float(list.TOP + list.HEADER + list.ITEM * .5)
	_check(list._get_tooltip(Vector2(list.size.x - 26, top)) == "取消收藏", "favorite tooltip")
	_check(list._get_tooltip(Vector2(60, top + list.ITEM * 2)).contains("错误"), "validation marker")
	_click(list, list.size.x - 26, top)
	_click(list, 65, top, true)
	_click(list, 65, top + list.ITEM)
	_key(list, KEY_UP)
	_key(list, KEY_DOWN)
	_check(_events == ["favorite test.id0", "context test.id0", "choose test.id1",
		"choose test.id0", "choose test.id1"], "star, context menu, selection and keyboard navigation")
	_click(list, 20, 12)
	await _settle()
	_check(list.size.y < 60000 and list.drawn.has("test.id1000"), "collapse category")
	list.reveal("test.id999")
	await _settle()
	_check(list.size.y > 100000 and list.drawn.size() <= 7 and list.drawn.has("test.id999"),
		"reveal expands a category and scrolls to the requested item")
	_key(list, KEY_END)
	await _settle()
	_check(list.drawn.has("test.id1999") and _events.back() == "choose test.id1999", "scroll to end")
	_key(list, KEY_HOME)
	await _settle()
	_check(list.drawn.has("test.id0") and _events.back() == "choose test.id0", "scroll to start")
	list.configure([], "", [], [])
	await _settle()
	_check(list.drawn.is_empty() and not scroll.get_v_scroll_bar().visible, "empty search")
	inside.queue_free()
	await process_frame
	print("Ability library: %d checks, %d failures" % [_checks, _failures])
	quit(1 if _failures else 0)
