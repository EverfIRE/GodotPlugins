@tool
extends RefCounted
## Keyboard bindings. Persist only action IDs and overrides, never layout-specific key strings.

signal changed

const DEFAULTS := {
	"ui_accept": KEY_ENTER, "ui_cancel": KEY_ESCAPE, "ui_next": KEY_TAB,
	"ui_primary": KEY_1, "ui_secondary": KEY_2, "ui_extra": KEY_3,
}
const LABELS := {
	"ui_accept": "确认", "ui_cancel": "取消", "ui_next": "切换",
	"ui_primary": "快捷操作 1", "ui_secondary": "快捷操作 2", "ui_extra": "快捷操作 3",
}

## Optional synchronous callback taking overrides and returning an empty string on success.
var persist: Callable
var defaults: Dictionary
var labels: Dictionary
var _reserved: Dictionary
var _keys: Dictionary
var _actions: Dictionary
var _captions: Dictionary


func _init(mapping: Dictionary = DEFAULTS, names: Dictionary = LABELS, reserved: Dictionary = {}) -> void:
	defaults = mapping.duplicate()
	defaults.make_read_only()
	labels = names.duplicate()
	labels.make_read_only()
	_reserved = reserved.duplicate()
	_apply(mapping.duplicate(), false)


static func key_name(key: int) -> String:
	return OS.get_keycode_string(key) if key else ""


static func event_code(event: InputEventKey) -> int:
	return event.physical_keycode if event.physical_keycode else event.keycode


func action(event: InputEventKey) -> String:
	if event.pressed and (event.echo or event.alt_pressed or event.meta_pressed):
		return ""
	return _actions.get(event_code(event), "")


func code(id: String) -> int:
	return _keys.get(id, 0)


func caption(id: String) -> String:
	return _captions.get(id, "")


func overrides() -> Dictionary:
	return _diff(_keys)


func _diff(keys: Dictionary) -> Dictionary:
	var result := {}
	for id in keys:
		if keys[id] != defaults[id]:
			result[id] = keys[id]
	return result


func _invalid(key: int) -> bool:
	return key <= 0 or key >= KEY_UNKNOWN or key & ~KEY_CODE_MASK \
		or key in [KEY_SHIFT, KEY_CTRL, KEY_ALT, KEY_META, KEY_CAPSLOCK, KEY_NUMLOCK, KEY_SCROLLLOCK] \
		or key_name(key).is_empty()


func rebind(id: String = "", key: int = 0) -> String:
	var updated := defaults.duplicate()
	if not id.is_empty():
		if not defaults.has(id):
			return "找不到此操作"
		if key == 0:
			key = defaults[id]
		if _invalid(key):
			return "请选择可单独使用的键"
		if _reserved.has(key):
			return "%s 已用于%s，请换一个键" % [key_name(key), _reserved[key]]
		var other: String = _actions.get(key, "")
		if other and other != id:
			return "%s 已用于「%s」，请换一个键" % [key_name(key), labels.get(other, other)]
		updated = _keys.duplicate()
		updated[id] = key
	elif key != 0:
		return "请选择要更改的操作"
	if updated == _keys:
		return ""
	if persist.is_valid():
		var error: String = persist.call(_diff(updated))
		if not error.is_empty():
			return error
	_apply(updated)
	return ""


func load_overrides(saved: Variant) -> void:
	var updated := defaults.duplicate()
	if saved is Dictionary:
		for id in defaults:
			var key: Variant = saved.get(id)
			if key is int and not _invalid(key) and not _reserved.has(key):
				updated[id] = key
		# Invalid or migrated profiles can contain collisions. Restore affected defaults
		# until unique. Valid swaps and unrelated overrides are preserved.
		while true:
			var owners := {}
			var conflicts := {}
			for id in updated:
				var key: int = updated[id]
				if owners.has(key):
					conflicts[owners[key]] = true
					conflicts[id] = true
				owners[key] = id
			if conflicts.is_empty():
				break
			var restored := false
			for id in conflicts:
				if updated[id] != defaults[id]:
					updated[id] = defaults[id]
					restored = true
			if not restored:
				break
	if _keys != updated:
		_apply(updated)


func _apply(keys: Dictionary, notify: bool = true) -> void:
	_keys = keys
	_actions.clear()
	_captions.clear()
	for id in keys:
		_actions[keys[id]] = id
		_captions[id] = key_name(keys[id])
	if notify:
		changed.emit()
