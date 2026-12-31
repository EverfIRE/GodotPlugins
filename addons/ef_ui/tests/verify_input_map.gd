extends SceneTree

const Bindings := preload("../runtime/input_map.gd")
var failures := 0
var checks := 0


func check(ok: bool, title: String) -> void:
	checks += 1
	print(("PASS " if ok else "FAIL ") + title)
	if not ok: failures += 1


func _initialize() -> void:
	var keys := Bindings.new()
	var event := InputEventKey.new()
	event.keycode = KEY_ENTER
	event.pressed = true
	check(keys.action(event) == "ui_accept" and keys.overrides().is_empty(), "default logical key")
	event.physical_keycode = KEY_TAB
	check(keys.action(event) == "ui_next", "physical key wins")
	event.echo = true
	check(keys.action(event).is_empty(), "repeat cannot retrigger")
	event.echo = false
	var changes := [0]
	keys.changed.connect(func(): changes[0] += 1)
	check(not keys.rebind("ui_next", KEY_ENTER).is_empty() and changes[0] == 0, "collision rejected before publishing")
	check(not keys.rebind("ui_next", KEY_SHIFT).is_empty(), "modifier rejected")
	check(keys.rebind("ui_next", KEY_P).is_empty() and changes[0] == 1, "remap emits once")
	check(keys.action(event).is_empty(), "old physical key no longer fires")
	event.physical_keycode = KEY_P
	event.pressed = false
	check(keys.action(event) == "ui_next" and keys.caption("ui_next") == "P", "key-up follows mapping")
	check(keys.overrides() == {"ui_next":KEY_P}, "minimal stable overrides")
	var copy := Bindings.new()
	copy.load_overrides(keys.overrides())
	check(copy.action(event) == "ui_next", "restore")
	copy.load_overrides({"ui_primary":KEY_2,"ui_secondary":KEY_1,"unknown":KEY_F,"ui_next":"oops","ui_extra":KEY_ENTER})
	check(copy.overrides() == {"ui_primary":KEY_2,"ui_secondary":KEY_1}, "keep swaps, drop corrupt and conflicting overrides")
	copy.persist = func(_bindings): return "read only"
	check(copy.rebind() == "read only" and copy.code("ui_primary") == KEY_2, "failed writes do not alter live state")
	check(keys.rebind("ui_next").is_empty() and keys.code("ui_next") == KEY_TAB, "restore one")
	var game := Bindings.new({"jump":KEY_SPACE}, {"jump":"跳跃"}, {KEY_W:"移动"})
	check(not game.rebind("jump",KEY_W).is_empty(), "reserved keys")
	check(game.rebind("jump",KEY_J).is_empty() and game.rebind().is_empty() and game.code("jump") == KEY_SPACE, "restore all")
	print("EF_UI INPUT MAP checks=%d failures=%d" % [checks, failures])
	quit(1 if failures else 0)
