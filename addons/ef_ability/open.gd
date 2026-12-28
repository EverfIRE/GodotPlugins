extends SceneTree
const Studio=preload("editor/studio.gd")
func _initialize():
	Engine.max_fps=90
	root.content_scale_mode=Window.CONTENT_SCALE_MODE_DISABLED
	root.title="能力工坊"
	root.min_size=Vector2i(830,610)
	if DisplayServer.get_name()!="headless":
		var room:=DisplayServer.screen_get_usable_rect().size-Vector2i(36,64)
		root.size=Vector2i(1480,900).min(room).max(root.min_size)
		if not "--position" in OS.get_cmdline_args():root.move_to_center.call_deferred()
	var editor:=Studio.new()
	editor.standalone=true
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--ability="):editor.start_id=arg.trim_prefix("--ability=")
		if arg.begins_with("--tab="):editor.start_tab=arg.trim_prefix("--tab=").to_int()
	root.add_child(editor)
	editor.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
