@tool
extends EditorPlugin

const Screen=preload("editor/studio.gd")
const S=preload("editor/skin.gd")
const Seed=preload("seed.gd")
const TITLE:="能力工坊"
var dock:EditorDock
var screen:Screen

func _enter_tree():
	if Seed.ensure()!=OK:
		push_error(TITLE+"无法初始化项目数据，请检查 workshop_data 的写入权限")
		return
	if not ClassDB.class_exists(&"EFAbilityRuntime"):
		push_warning(TITLE+"的 GDExtension 尚未加载，请检查平台、二进制文件和导入状态")
	dock=EditorDock.new()
	dock.name=TITLE
	dock.set_title(TITLE)
	dock.set_layout_key("ef_ability")
	dock.set_default_slot(EditorDock.DOCK_SLOT_MAIN_SCREEN)
	dock.set_available_layouts(EditorDock.DOCK_LAYOUT_MAIN_SCREEN)
	dock.set_closable(false)
	dock.set_allow_switch_screen(true)
	dock.set_dock_icon(S.ic("effect",S.ACCENT,18))
	screen=Screen.new()
	screen.size_flags_vertical=Control.SIZE_EXPAND_FILL
	screen.size_flags_horizontal=Control.SIZE_EXPAND_FILL
	screen.check_item_links=check_item_links
	screen.visibility_changed.connect(_sync)
	dock.add_child(screen)
	add_dock(dock)
	add_to_group("ef_ability")

func _exit_tree():
	if is_in_group("ef_ability"):remove_from_group("ef_ability")
	if is_instance_valid(dock):
		remove_dock(dock)
		dock.queue_free()

func _get_plugin_name()->String:
	return TITLE

func _save_external_data():
	if is_instance_valid(screen) and screen.doc.dirty:screen._autosave()

func _get_unsaved_status(for_scene:String)->String:
	if for_scene=="" and is_instance_valid(screen) and screen.doc.dirty:
		return TITLE+"有未保存的修改。请在工坊中保存，退出时仅保留本机草稿。"
	return ""

func _sync():
	if not screen._booted or not screen.is_visible_in_tree():return
	if not screen.doc.dirty and not screen.modal.visible and FileAccess.get_sha256(screen.doc.path)!=screen.doc.disk_hash:
		screen.reload_data()
	screen._layout.call_deferred()

func reveal_record(id:String,section:="base",index:=-1,create:=false):
	EditorInterface.set_main_screen_editor(TITLE)
	_reveal.call_deferred(id,section,index,create)

func _reveal(id:String,section:String,index:int,create:bool):
	if not screen._booted or screen.modal.visible:return
	if create:screen.new_ability()
	elif screen.doc.find_id(id)>=0:
		screen.open_reference(id,section,index)
		if section=="base":screen.switch_tab(0)
	elif id!="":screen.notify_user("找不到能力 · "+id,S.GOLD)

func check_item_links()->String:
	var path:="res://workshop_data/items.json"
	if not FileAccess.file_exists(path):return ""
	var disk=JSON.parse_string(FileAccess.get_file_as_string(path))
	if not disk is Dictionary or not disk.get("items") is Array:return "无法读取物品库"
	var catalogs:=[disk]
	var items=get_tree().get_first_node_in_group("ef_items")
	if items and items.screen.doc.dirty:catalogs.append(items.screen.doc.data)
	var definitions:={}
	for entry in screen.doc.catalog.abilities:definitions[entry.id]=entry
	for catalog in catalogs:
		for item in catalog.items:
			if not item is Dictionary or not item.get("bindings") is Array:return "物品库结构有误"
			for b in item.bindings:
				if not b is Dictionary or not b.get("ability_id") is String:return "物品绑定有误"
				if not definitions.has(b.ability_id):return str(item.get("name","物品"))+" 仍引用 "+b.ability_id
				var values:Variant=b.get("overrides",{})
				if not values is Dictionary:return "物品参数有误"
				var issue:=Screen.API.Parameters.check(definitions[b.ability_id],values)
				if issue!="":return str(item.get("name","物品"))+" · "+issue
	return ""
