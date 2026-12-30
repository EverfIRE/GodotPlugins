@tool
extends RefCounted
## Personal shortcuts are independent of the layout and never ship in a scene.
const C:=KEY_MASK_CTRL
const A:=KEY_MASK_ALT
const H:=KEY_MASK_SHIFT
const FIXED:=["next","previous","inside","parent","help"]
const MODIFIERS:=[KEY_NONE,KEY_CTRL,KEY_SHIFT,KEY_ALT,KEY_META,KEY_CAPSLOCK,KEY_NUMLOCK,KEY_SCROLLLOCK]
const RESERVED:=[KEY_ESCAPE,KEY_SPACE,KEY_TAB,KEY_F1]
var path:="user://ef_ui_shortcuts.json"
var custom:={}
var defaults:={}
var aliases:={}

static func encode(event:InputEventKey)->int:
	var code:=int(event.keycode if event.keycode!=KEY_NONE else event.physical_keycode)
	if code==KEY_KP_ENTER:code=KEY_ENTER
	if event.is_command_or_control_pressed():code|=C
	if event.alt_pressed:code|=A
	if event.shift_pressed:code|=H
	return code

static func caption(code:int)->String:
	if not code:return ""
	var mask:=code&KEY_CODE_MASK
	var name:=("⌘+" if OS.get_name()=="macOS" else "Ctrl+") if code&C else ""
	if code&H:name+="Shift+"
	if code&A:name+="Alt+"
	return name+str({KEY_BRACKETLEFT:"[",KEY_BRACKETRIGHT:"]",KEY_EQUAL:"=",KEY_MINUS:"-",KEY_ESCAPE:"Esc",KEY_DELETE:"Delete"}.get(mask,OS.get_keycode_string(mask)))

static func reserved(code:int)->bool:
	var k:=code&KEY_CODE_MASK
	if k in RESERVED or k in MODIFIERS or k==KEY_KP_ENTER:return true
	if code in [A|KEY_F4,KEY_ENTER,H|KEY_ENTER]:return true
	return k in [KEY_LEFT,KEY_RIGHT,KEY_UP,KEY_DOWN] and not code&(A|C)

func load_keys(items:Dictionary,keys:Dictionary)->void:
	defaults.clear()
	aliases=keys.duplicate()
	for id in items:
		var code:int=items[id].code
		if code:defaults[code]=id
		aliases.erase(code)
	custom.clear()
	if FileAccess.file_exists(path):
		var input:=FileAccess.open(path,FileAccess.READ)
		if input and input.get_length()<65536:
			var data:Variant=JSON.parse_string(input.get_as_text())
			if data is Dictionary:
				for id in data:
					if id in FIXED or typeof(data[id]) not in [TYPE_INT,TYPE_FLOAT]:continue
					if data[id]<=0 or data[id]>int(KEY_CODE_MASK|A|C|H) or int(data[id])!=data[id]:continue
					var code:=int(data[id])
					if not reserved(code) and not custom.values().has(code) and defaults.get(code,"")!=id and not aliases.has(code):
						custom[id]=code
	# A freed default may be assigned to another command. Prune conflicts
	# introduced by a new default or a damaged preference file, including chains.
	var again:=true
	while again:
		again=false
		for id in custom.keys():
			var other:String=defaults.get(custom[id],"")
			if other!="" and not custom.has(other):
				custom.erase(id)
				again=true
	apply(items,keys)

func apply(items:Dictionary,keys:Dictionary)->void:
	keys.clear()
	keys.merge(aliases)
	for id in items:
		var item:Dictionary=items[id]
		var code:int=custom.get(id,item.code)
		if code:keys[code]=id
		item.shortcut=caption(code)+item.extra

func change(id:String,code:int,items:Dictionary,keys:Dictionary)->String:
	if id!="" and (id in FIXED or not items.has(id)):return "这项操作保留系统按键"
	var updated:=custom.duplicate()
	if id=="":updated.clear()
	else:
		if not code:code=items[id].code
		if custom.get(id,items[id].code)==code:return ""
		if code and reserved(code):return "此键用于基础操作，请换一组按键"
		var other:String=keys.get(code,custom.find_key(code) if code in custom.values() else "")
		if other!="":
			return "%s 已用于「%s」，请换一组按键"%[caption(code),items[other].label if items.has(other) else other]
		if code==items[id].code:updated.erase(id)
		else:updated[id]=code
	if updated==custom:return ""
	var temp:=path+".tmp"
	var output:=FileAccess.open(temp,FileAccess.WRITE)
	if not output:return "本机快捷键文件无法写入"
	var ok:=output.store_string(JSON.stringify(updated))
	output.close()
	if not ok or DirAccess.rename_absolute(ProjectSettings.globalize_path(temp),ProjectSettings.globalize_path(path))!=OK:
		DirAccess.remove_absolute(ProjectSettings.globalize_path(temp))
		return "未能保存，已保留原来的按键"
	custom=updated
	apply(items,keys)
	return ""
