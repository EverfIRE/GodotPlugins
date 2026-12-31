@tool
extends RefCounted
## Edits replace only the active pool. Published snapshots remain safe for the draft writer.
const API=preload("../../runtime/loot_api.gd")
const Items=preload("../../runtime/item_api.gd")
const Files=preload("../items/document.gd")
var path:String
var disk_hash:String
var read_error:=""
var data:={"version":1,"pools":[]}
var p:=-1
var g:=-1
var e:=-1
var stamp:=0
var saved_stamp:=0
var dirty:bool:
	get:return stamp!=saved_stamp
var history:=[]
var future:=[]
var _serial:=0
var _merge:=""
var _time:=0
var _prefix:String
var draft:String
var _writer:=Thread.new()
static var _live:={}

func pool()->Dictionary:
	return data.pools[p] if p>=0 and p<data.pools.size() else {}

func group()->Dictionary:
	return pool().groups[g] if g>=0 and g<pool().get("groups",[]).size() else {}

func entry()->Dictionary:
	return group().entries[e] if e>=0 and e<group().get("entries",[]).size() else {}

func selected()->Dictionary:
	return entry() if e>=0 else (group() if g>=0 else pool())

func select(pi:int,gi:=-1,ei:=-1):
	p=clampi(pi,0,data.pools.size()-1) if not data.pools.is_empty() else -1
	g=gi if gi>=0 and gi<pool().get("groups",[]).size() else -1
	e=ei if ei>=0 and ei<group().get("entries",[]).size() else -1
	_merge=""

func open(file:String)->bool:
	path=file
	if draft=="":
		_prefix="loot_"+ProjectSettings.globalize_path(path).sha256_text().left(16)+"_"
		draft="user://%s%d_%d.draft"%[_prefix,OS.get_process_id(),Time.get_ticks_usec()]
		_live[draft]=true
	var raw:=API.read(file)
	if raw.is_empty():
		read_error="掉落池文件格式或版本错误，已禁止覆盖。请修复后重新加载。"
		return false
	read_error=""
	data=raw
	disk_hash=Files.hash_of(path)
	select(0)
	history.clear()
	future.clear()
	_serial+=1
	stamp=_serial
	saved_stamp=stamp
	return true

static func unique(list:Array,prefix:String)->String:
	var ids:={}
	for row in list:ids[row.id]=true
	var i:=1
	while ids.has(prefix+str(i)):i+=1
	return prefix+str(i)

func _snapshot()->Dictionary:
	return {"data":data,"p":p,"g":g,"e":e,"stamp":stamp}

func _begin(key:="",copy_pool:=true):
	var now:=Time.get_ticks_msec()
	if key=="" or key!=_merge or now-_time>700 or not dirty:
		history.append(_snapshot())
		if history.size()>100:history.pop_front()
		data=data.duplicate()
		data.pools=data.pools.duplicate()
		if copy_pool and p>=0:data.pools[p]=pool().duplicate(true)
	future.clear()
	_time=now
	_merge=key
	_serial+=1
	stamp=_serial

func step(forward:bool):
	var source:=future if forward else history
	if source.is_empty():return
	var dest:=history if forward else future
	dest.append(_snapshot())
	var snap:Dictionary=source.pop_back()
	data=snap.data
	stamp=snap.stamp
	select(snap.p,snap.g,snap.e)

func edit(key:String,value:Variant,merge_key:=""):
	if not selected().has(key) or selected()[key]==value:return
	_begin(merge_key)
	selected()[key]=value

func append_pool(row:Dictionary):
	_begin("",false)
	data.pools.append(row.duplicate(true))
	select(data.pools.size()-1)

func append_group(row:Dictionary):
	if p<0:return
	_begin()
	pool().groups.append(row.duplicate(true))
	select(p,pool().groups.size()-1)

func add_entries(ids:Array,replace:=false,limit:=0):
	if g<0 or ids.is_empty() or (replace and e<0):return
	_begin()
	if replace:
		var row:=entry()
		row.item_id=ids.front()
		if limit>0:
			row.min=mini(row.min,limit)
			row.max=mini(row.max,limit)
	else:
		for id in ids:group().entries.append(API.create_entry(id))
		select(p,g,group().entries.size()-1)

func remove():
	if p<0:return
	_begin("",g>=0)
	if e>=0:
		group().entries.remove_at(e)
		select(p,g,mini(e,group().entries.size()-1))
	elif g>=0:
		pool().groups.remove_at(g)
		select(p,mini(g,pool().groups.size()-1))
	else:
		data.pools.remove_at(p)
		select(p)

func move_to(dest:int):
	var i:=e if e>=0 else g
	if i<0 or dest<0 or dest==i:return
	if dest>=(group().entries.size() if e>=0 else pool().groups.size()):return
	_begin()
	var rows:Array=group().entries if e>=0 else pool().groups
	rows.insert(dest,rows.pop_at(i))
	if e>=0:select(p,g,dest)
	else:select(p,dest)

# References are checked in the item domain, independent of the tool shelf.
static func check_links(file:String,items:Dictionary)->Dictionary:
	if file=="" or not FileAccess.file_exists(file):return {}
	var raw:=API.read(file)
	if raw.is_empty():return {"message":"无法验证掉落池文件，请先检查掉落池库。"}
	var index:=API.item_index(items)
	for row in raw.pools:
		for group_row in row.groups:
			for ref in group_row.entries:
				var limit:=API.quantity_limit(index.get(ref.item_id,{}))
				var label:="「%s / %s」引用 %s。"%[row.name,group_row.name,ref.item_id]
				if not index.has(ref.item_id):
					return {"message":label+"请先移除掉落引用，或保留此物品。","missing":ref.item_id}
				if limit<1 or ref.max>limit:
					return {"message":label+"每次最多掉落 %d 件，当前物品可用上限为 %d。请先调整掉落配置并保存。"%[ref.max,limit]}
	return {}

func save(index:Dictionary,force:=false,check_links_before_write:=Callable())->Dictionary:
	if read_error!="":return {"message":read_error}
	var issues:=API.validate(data,index)
	if not issues.is_empty():return issues.front()
	if not force and Files.hash_of(path)!=disk_hash:return {"conflict":true}
	if check_links_before_write.is_valid():
		var problem:String=check_links_before_write.call(data)
		if problem!="":return {"links":true,"message":problem}
	var err:=Items.write(data,path)
	if err!=OK:return {"message":"掉落池写入失败 · "+error_string(err)}
	disk_hash=Files.hash_of(path)
	saved_stamp=stamp
	_merge=""
	autosave()
	return {}

func _finish()->Error:
	return _writer.wait_to_finish() if _writer.is_started() else OK

func autosave(background:=false)->Error:
	if background and _writer.is_alive():return ERR_BUSY
	var err:=_finish()
	if not dirty:
		discard(draft)
		return OK
	var snap:=_snapshot()
	snap.disk=disk_hash
	_merge=""
	if background and _writer.start(Items.write.bind(snap,ProjectSettings.globalize_path(draft)))==OK:return err
	return Items.write(snap,draft)

func previous_draft()->String:
	var newest:=""
	var latest:=-1
	for file in DirAccess.get_files_at("user://"):
		if not file.begins_with(_prefix) or not file.ends_with(".draft"):continue
		var full:="user://"+file
		if _live.has(full):continue
		var pid:=file.trim_prefix(_prefix).get_slice("_",0).to_int()
		if pid>0 and pid!=OS.get_process_id() and OS.is_process_running(pid):continue
		var time:=FileAccess.get_modified_time(full)
		if time>latest:
			newest=full
			latest=time
	return newest

func recover(file:String)->bool:
	var json:=JSON.new()
	if json.parse(FileAccess.get_file_as_string(file))!=OK:return false
	var snap:Variant=json.data
	if not snap is Dictionary or not API.shape(snap.get("data")):return false
	for key in ["p","g","e"]:
		if not Items.API.Validator.is_number(snap.get(key)):return false
	_begin("",false)
	data=snap.data
	select(int(snap.p),int(snap.g),int(snap.e))
	if snap.get("disk")!=disk_hash:disk_hash="recovered"
	if autosave()==OK:discard(file)
	return true

func discard(file:String):
	if FileAccess.file_exists(file):DirAccess.remove_absolute(ProjectSettings.globalize_path(file))

func dispose():
	autosave()
	_live.erase(draft)
