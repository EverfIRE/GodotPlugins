@tool
extends EditorPlugin

const Screen=preload("editor/studio.gd")
const S=preload("editor/skin.gd")
const TITLE:="界面设计器"
var dock:EditorDock
var screen:Screen

func _enter_tree():
	dock=EditorDock.new()
	dock.name=TITLE
	dock.set_title(TITLE)
	dock.set_layout_key("ef_ui")
	dock.set_default_slot(EditorDock.DOCK_SLOT_MAIN_SCREEN)
	dock.set_available_layouts(EditorDock.DOCK_LAYOUT_MAIN_SCREEN)
	dock.set_closable(false)
	dock.set_allow_switch_screen(true)
	dock.set_dock_icon(S.ic("grid",S.ACCENT,18))
	screen=Screen.new()
	screen.size_flags_vertical=Control.SIZE_EXPAND_FILL
	screen.size_flags_horizontal=Control.SIZE_EXPAND_FILL
	dock.add_child(screen)
	add_dock(dock)
	add_to_group("ef_ui")

func _exit_tree():
	if is_in_group("ef_ui"):remove_from_group("ef_ui")
	if is_instance_valid(dock):
		remove_dock(dock)
		dock.queue_free()

func _get_plugin_name()->String:
	return TITLE

func _save_external_data():
	if is_instance_valid(screen) and screen.doc.dirty:screen.autosave()

func _get_unsaved_status(for_scene:String)->String:
	if for_scene=="" and is_instance_valid(screen) and screen.doc.dirty:
		return TITLE+"有未保存的修改。请在设计器中保存，退出时仅保留本机草稿。"
	return ""
