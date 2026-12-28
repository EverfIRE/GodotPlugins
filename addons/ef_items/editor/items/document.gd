@tool
extends RefCounted
const Items=preload("res://addons/ef_items/runtime/item_api.gd")

var path:String
var disk_hash:String
var read_error:=""
var data:={"version":1,"items":[]}
var current:=-1
var item:Dictionary:
	get:return data.items[current] if current>=0 and current<data.items.size() else {}
var dirty:bool:
	get:return stamp!=saved_stamp
var stamp:=0
var saved_stamp:=0
var history:=[]
var future:=[]
var _serial:=0
var _typing:=""
var _time:=0
var _prefix:String
var draft:String
static var live:={}
var writer:=Thread.new()

func open(file:String):
	path=file
	if draft.is_empty():
		_prefix="itemstudio_"+ProjectSettings.globalize_path(path).sha256_text().left(16)+"_"
		draft="user://%s%d_%d.draft"%[_prefix,OS.get_process_id(),Time.get_ticks_usec()]
		live[draft]=true
	var raw:=Items.read(file)
	read_error="物品文件格式错误，已禁止写入" if raw.is_empty() else ""
	if not read_error.is_empty():return
	data=raw
	disk_hash=hash_of(path)
	current=0 if not data.items.is_empty() else -1
	history.clear()
	future.clear()
	_typing=""
	_serial+=1
	stamp=_serial
	saved_stamp=stamp

static func hash_of(file:String)->String:
	return FileAccess.get_sha256(file) if FileAccess.file_exists(file) else ""

func snapshot()->Dictionary:
	return {"data":data,"index":current,"stamp":stamp}

func _begin(typing:="",copy_one:=true):
	var now:=Time.get_ticks_msec()
	if typing=="" or typing!=_typing or now-_time>700 or stamp==saved_stamp:
		history.push_back(snapshot())
		if history.size()>100:history.pop_front()
		data=data.duplicate()
		data.items=data.items.duplicate()
		if copy_one and current>=0:data.items[current]=item.duplicate(true)
	future.clear()
	_serial+=1
	stamp=_serial
	_time=now
	_typing=typing

func step(forward:bool):
	var source:=future if forward else history
	if source.is_empty():return
	var dest:=history if forward else future
	dest.append(snapshot())
	var entry:Dictionary=source.pop_back()
	current=entry.index
	stamp=entry.stamp
	data=entry.data
	_typing=""

func select(index:int):
	if index>=0 and index<data.items.size():
		_typing=""
		current=index

func find(id:String)->int:
	for i in data.items.size():
		if data.items[i].id==id:return i
	return -1

func unique(base:String)->String:
	var ids:={}
	for row in data.items:ids[row.id]=true
	var i:=1
	while ids.has(base+str(i)):i+=1
	return base+str(i)

func append(row:Dictionary):
	_begin("",false)
	current=data.items.size()
	data.items.append(row.duplicate(true))

func delete():
	_begin("",false)
	data.items.remove_at(current)
	current=mini(current,data.items.size()-1)

func edit(key:String,value,typing:=false):
	var custom:bool=item.properties.has(key)
	if (item.properties if custom else item).get(key)==value:return
	_begin(key if typing else "")
	if custom:item.properties[key]=value
	else:item[key]=value

func bind_ability(id:String,trigger:String,replace:=-1)->String:
	for n in item.bindings.size():
		var b:Dictionary=item.bindings[n]
		if n!=replace and b.trigger==trigger and b.ability_id==id:return "同一触发时机已绑定该能力，请更换时机或能力"
	_begin()
	var binding:={"ability_id":id,"trigger":trigger,"enabled":true,"overrides":{}}
	if replace<0:item.bindings.append(binding)
	else:
		binding.enabled=item.bindings[replace].enabled
		if item.bindings[replace].ability_id==id:binding.overrides=item.bindings[replace].overrides
		item.bindings[replace]=binding
	return ""

func change_binding(i:int,key:String,value):
	_begin()
	item.bindings[i][key]=value

func move_binding(i:int,offset:int):
	_begin()
	var b:Dictionary=item.bindings.pop_at(i)
	if offset!=0:item.bindings.insert(i+offset,b)

func save(index:Dictionary,force:=false)->String:
	if read_error!="":return read_error
	var errors:=Items.validate(data,index)
	if not errors.is_empty():
		select(errors[0].row)
		return errors[0].message
	if not force and hash_of(path)!=disk_hash:return "conflict"
	var error:=Items.write(data,path)
	if error!=OK:return "写入失败 · "+error_string(error)
	disk_hash=hash_of(path)
	saved_stamp=stamp
	_typing=""
	finish_draft()
	remove_draft(draft)
	return ""

func finish_draft()->Error:
	if writer.is_started():return writer.wait_to_finish()
	return OK

func schedule_draft()->Error:
	if writer.is_alive():return ERR_BUSY
	var err:=finish_draft()
	if not dirty:
		remove_draft(draft)
		return OK
	# Publish a read-only snapshot. Even a continued typing burst must copy
	# the edited row before changing anything the writer can still see.
	_typing=""
	var snap:={"data":data,"disk":disk_hash,"current":current}
	if writer.start(Items.write.bind(snap,ProjectSettings.globalize_path(draft)))!=OK:return autosave()
	return err

func autosave()->Error:
	finish_draft()
	if not dirty:
		remove_draft(draft)
		return OK
	return Items.write({"data":data,"disk":disk_hash,"current":current},draft)

func previous_draft()->String:
	var newest:=""
	var mtime:=-1
	for name in DirAccess.get_files_at("user://"):
		if not name.begins_with(_prefix) or not name.ends_with(".draft"):continue
		var file:="user://"+name
		if live.has(file):continue
		var t:=FileAccess.get_modified_time(file)
		if t>mtime:
			mtime=t
			newest=file
	return newest

func recover(file:String)->bool:
	var raw:Variant=JSON.parse_string(FileAccess.get_file_as_string(file))
	if not raw is Dictionary or not raw.get("data") is Dictionary or not raw.data.get("items") is Array or raw.data.get("version")!=1:return false
	for row in raw.data.items:
		if not Items.shape(row):return false
	_begin("",false)
	data=raw.data
	current=mini(maxi(int(raw.get("current",0)),0),data.items.size()-1)
	if raw.get("disk")!=disk_hash:disk_hash="recovered"
	if autosave()==OK:remove_draft(file)
	return true

func remove_draft(file:String):
	if FileAccess.file_exists(file):DirAccess.remove_absolute(ProjectSettings.globalize_path(file))

func dispose():
	finish_draft()
	if dirty:autosave()
	else:remove_draft(draft)
	live.erase(draft)
