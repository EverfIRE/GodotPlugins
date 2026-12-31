@tool
extends EditorPlugin

const Screen=preload("editor/items/studio.gd")
const LootStudio=preload("editor/loot/studio.gd")
const S=preload("editor/skin.gd")
const Seed=preload("seed.gd")
const TITLE:="物品工坊"
var dock:EditorDock
var screen:Screen
var loot:LootStudio
var _pages:VBoxContainer

func _enter_tree():
	if Seed.ensure()!=OK:
		push_error(TITLE+"无法初始化项目数据，请检查 workshop_data 的写入权限")
		return
	if not ClassDB.class_exists(&"EFItemRuntime") or not ClassDB.class_exists(&"EFLootRuntime"):
		push_warning(TITLE+"的 GDExtension 尚未加载，请检查平台、二进制文件和导入状态")
	dock=EditorDock.new()
	dock.name=TITLE
	dock.set_title(TITLE)
	dock.set_layout_key("ef_items")
	dock.set_default_slot(EditorDock.DOCK_SLOT_MAIN_SCREEN)
	dock.set_available_layouts(EditorDock.DOCK_LAYOUT_MAIN_SCREEN)
	dock.set_closable(false)
	dock.set_allow_switch_screen(true)
	dock.set_dock_icon(S.ic("box",S.ACCENT,18))
	_pages=VBoxContainer.new()
	_pages.size_flags_vertical=Control.SIZE_EXPAND_FILL
	_pages.size_flags_horizontal=Control.SIZE_EXPAND_FILL
	dock.add_child(_pages)
	screen=Screen.new()
	screen.size_flags_vertical=Control.SIZE_EXPAND_FILL
	screen.size_flags_horizontal=Control.SIZE_EXPAND_FILL
	screen.source=screen.local_source
	screen.local_source.reload_data()
	screen.open_loot=show_loot
	screen.loot_path=LootStudio.API.PATH
	_pages.add_child(screen)
	add_dock(dock)
	add_to_group("ef_items")

func _exit_tree():
	if is_in_group("ef_items"):remove_from_group("ef_items")
	if is_instance_valid(dock):
		remove_dock(dock)
		dock.queue_free()

func _get_plugin_name()->String:
	return TITLE

func _save_external_data():
	if is_instance_valid(screen) and screen.doc.dirty:screen.autosave()
	if is_instance_valid(loot) and loot.doc.dirty:loot.autosave()

func _get_unsaved_status(for_scene:String)->String:
	if for_scene!="":return ""
	var names:=[]
	if is_instance_valid(screen) and screen.doc.dirty:names.append("物品库")
	if is_instance_valid(loot) and loot.doc.dirty:names.append("掉落池")
	if not names.is_empty():
		return "、".join(names)+"有未保存的修改。请在工坊中保存，退出时仅保留本机草稿。"
	return ""

func show_loot(item_id:=""):
	EditorInterface.set_main_screen_editor(TITLE)
	screen.hide()
	if not is_instance_valid(loot):
		loot=LootStudio.new()
		loot.size_flags_vertical=Control.SIZE_EXPAND_FILL
		loot.size_flags_horizontal=Control.SIZE_EXPAND_FILL
		loot.item_editor=func():return screen
		loot.go_to_item=show_item
		_pages.add_child(loot)
	loot.show()
	if item_id!="":loot.reveal_item(item_id)

func show_item(id:=""):
	EditorInterface.set_main_screen_editor(TITLE)
	if is_instance_valid(loot):loot.hide()
	screen.show()
	if id=="":return
	var row:=screen.doc.find(id)
	if row>=0:screen.reveal(row)
	else:screen.notify("找不到物品 · "+id,S.GOLD)

func reveal_record(id:String):
	show_item(id)

func attach_ability(id:String):
	show_item()
	if not screen.modal.visible:screen.binds.pick.call_deferred(-1,id)
