@tool
extends RefCounted
## The runtime schema is authoritative. History and recovery belong to the editor.
const RULE_SETS:=["reactions","events"]
var schema=preload("../runtime/design.gd")
var path:String=schema.PATH
var data := {}
var screen:String=schema.HOME
var selected := ""
var selection:={}
var inserted:={}
var history := []
var future := []
var dirty: bool:
	get:
		if data!=_saved:return true
		# JSON preserves insertion order. It also determines equal-Z order and flow.
		for key in data:
			if data[key].keys()!=_saved[key].keys():return true
		return false
var entry: Dictionary:
	get: return data.get(screen,{}).get(selected,schema.BASE)
var read_error := ""
var disk_hash := ""
var draft := ""
var _saved := {}
var _coalesce := ""
var _stamp := 0
var _prefix := ""
var prefix:="ef_ui_"
static var _live := {}

func fingerprint() -> String:
	return FileAccess.get_sha256(path) if FileAccess.file_exists(path) else ""

func open(file: String) -> bool:
	var result:Dictionary = schema.read(file)
	if not result.error.is_empty() and not data.is_empty():
		read_error = result.error
		return false
	_live.erase(draft)
	path = file
	read_error = result.error
	data = result.data if read_error.is_empty() else schema.defaults()
	_saved = data.duplicate(true)
	disk_hash = fingerprint()
	_prefix = prefix + ProjectSettings.globalize_path(file).sha256_text().left(16) + "_"
	_new_draft()
	history.clear()
	future.clear()
	selection.clear()
	select(screen,selected)
	return read_error.is_empty()

func select(page: String, id: String) -> void:
	screen = page
	selected = id if data[page].has(id) else (data[page].keys().front() if not data[page].is_empty() else "")
	_coalesce = ""

func _snapshot() -> Dictionary:
	return {"data":data.duplicate(true),"screen":screen,"selected":selected,"selection":selection.duplicate()}

func _begin(key: String) -> void:
	var now := Time.get_ticks_msec()
	if key == "" or key != _coalesce or (key != "gesture" and now-_stamp > 500):
		history.append(_snapshot())
	if key!="gesture":
		if history.size()>100:history.pop_front()
		future.clear()
	_coalesce = key
	_stamp = now

func set_values(values: Dictionary, key := "") -> void:
	apply_many({selected:values},key)

func apply_many(batch:Dictionary,key:="")->void:
	var edits:={}
	for id in batch:
		if not data[screen].has(id):continue
		var next:Dictionary=data[screen][id].duplicate()
		next.merge(batch[id],true)
		for property in batch[id]:
			if next[property] is int:next[property]=float(next[property])
		for prop in schema.OPTIONAL:
			if prop=="visible" and id==schema.SHORTCUT:continue
			if next.has(prop) and next[prop]==schema.OPTIONAL[prop]:next.erase(prop)
		if next!=data[screen][id]:edits[id]=next
	if edits.is_empty():return
	_begin(key)
	data[screen].merge(edits,true)

func create(kind:String,source:Dictionary={},at_drop:=false)->String:
	var page:Dictionary=data[screen]
	if not schema.kinds(screen).has(kind) or page.size()>=1000:return ""
	if schema.GROUP!="" and page.size()-schema.layers(screen).size()>=100:return ""
	var index:=1
	while page.has("widget_%d"%index):index+=1
	var id:="widget_%d"%index
	var row:Dictionary=schema.BASE.duplicate()
	row.kind=kind
	row.text=schema.kinds(screen)[kind]
	if kind=="button":
		row.action=id if schema.ACTIONS.is_empty() else schema.ACTIONS.keys().front()
		if not schema.ACTIONS.is_empty():row.text=schema.ACTIONS[row.action]
	elif kind=="image" and not schema.ICONS.is_empty():row.icon=schema.ICONS.keys().front()
	elif kind=="panel":row.order=-1.
	if not source.is_empty():
		row=source.duplicate(true)
		if selected!="" and source==entry:_remap(row,{selected:id})
		if row.get("action","")==selected:row.action=id
		if row.has("hotkey"):
			for existing in page.values():
				if existing.get("hotkey")==row.hotkey:
					row.erase("hotkey")
					break
		var shift:=0. if at_drop else 16.
		row.x=clampf(row.x+shift,-schema.SIZE.x,schema.SIZE.x)
		row.y=clampf(row.y+shift,-schema.SIZE.y,schema.SIZE.y)
	_begin("")
	page[id]=row
	select(screen,id)
	return id

func _room(count:int)->bool:
	var page:Dictionary=data[screen]
	if schema.GROUP!="":return page.size()+count-schema.layers(screen).size()<=100
	return page.size()+count<=1000

func _next_id(page:Dictionary)->String:
	var index:=1
	while page.has("widget_%d"%index):index+=1
	return "widget_%d"%index

func wrap(ids:Dictionary,boxes:Dictionary,bounds:Rect2,pixel:=1.)->String:
	if ids.size()<2 or not _room(1):return ""
	var page:Dictionary=data[screen]
	var owner:String=entry.get("frame","")
	if not ids.has(selected):return ""
	var rect:=Rect2()
	var order:=-100.
	for id in ids:
		var child:Dictionary=page[id]
		if not schema.is_custom(id) or child.get("frame","")!=owner or schema.locked(page,id) or not boxes.has(id):return ""
		rect=boxes[id] if not rect.has_area() else rect.merge(boxes[id])
		order=maxf(order,child.get("order",0))
	var unit:Vector2=bounds.size/schema.SIZE
	rect=rect.grow_individual(12.*unit.x,12.*unit.y,12.*unit.x,12.*unit.y).intersection(bounds)
	var space:=Vector2.ONE*pixel
	var by:Vector2=(rect.get_center()-bounds.get_center())/unit
	var frame:=_next_id(page)
	var parent:={}
	if owner!="":
		if not boxes.has(owner):return ""
		var outer:Rect2=boxes[owner]
		space=outer.size/Vector2(page[owner].fw,page[owner].fh)
		var center:Vector2=(rect.get_center()-outer.position)/space
		parent={"frame":owner,"home_x":center.x,"home_y":center.y}
		by=Vector2.ZERO
	var dim:=rect.size/space
	var result:=page.duplicate()
	result[frame]={"kind":"frame","text":"组合","x":by.x,"y":by.y,"scale":1.,"fw":float(dim.x),"fh":float(dim.y),"order":order}
	result[frame].merge(parent)
	for id in ids:
		var child:Dictionary=page[id].duplicate()
		var pos:Vector2=(boxes[id].get_center()-rect.position)/space
		child.erase("anchor")
		child.merge({"x":0.,"y":0.,"frame":frame,"home_x":float(pos.x),"home_y":float(pos.y)},true)
		result[id]=child
	var candidate:=data.duplicate()
	candidate[screen]=result
	if schema.validate(candidate)!="":return ""
	_begin("")
	data[screen]=result
	select(screen,frame)
	return frame

func unwrap(boxes:Dictionary,bounds:Rect2,ratio:Vector2)->bool:
	var page:Dictionary=data[screen]
	if entry.get("kind")!="frame" or schema.locked(page,selected):return false
	var changes:={}
	var owner:String=entry.get("frame","")
	for id in page:
		var row:Dictionary=page[id]
		if row.get("frame")!=selected:continue
		if not boxes.has(id) or schema.locked(page,id):return false
		var pos:Vector2=(boxes[id].get_center()-bounds.get_center())*schema.SIZE/bounds.size
		var stretch:=Vector2(row.get("sx",1.),row.get("sy",1.))*ratio
		if stretch.x>20. or stretch.y>20. or stretch.x<.05 or stretch.y<.05:return false
		changes[id]={"x":float(pos.x),"y":float(pos.y),"sx":float(stretch.x),"sy":float(stretch.y)}
		if owner!="":
			if not boxes.has(owner):return false
			var box:Rect2=boxes[owner]
			var center:Vector2=(boxes[id].get_center()-box.position)*Vector2(page[owner].fw,page[owner].fh)/box.size
			changes[id].merge({"x":0.,"y":0.,"frame":owner,"home_x":center.x,"home_y":center.y},true)
	_begin("")
	for id in changes:
		for prop in ["frame","home_x","home_y","anchor"]:page[id].erase(prop)
		page[id].merge(changes[id],true)
	_erase({selected:true})
	select(screen,changes.keys().front() if not changes.is_empty() else "")
	return true

func _family(ids:Dictionary)->Dictionary:
	var page:Dictionary=data[screen]
	var all:={}
	for id in page:
		if ids.has(id):all[id]=true
		elif page[id].has("frame"):
			for ancestor in schema.lineage(page,id):
				if ids.has(ancestor):all[id]=true;break
	for id in all:
		if not schema.is_custom(id) or schema.locked(page,id):return {}
	return all

func duplicate_set(ids:Dictionary)->Dictionary:
	var all:=_family(ids)
	if all.is_empty() or not _room(all.size()):return {}
	var page:Dictionary=data[screen]
	var mapping:={}
	_begin("")
	var index:=1
	for src in all:
		while page.has("widget_%d"%index):index+=1
		var next:="widget_%d"%index
		mapping[src]=next
		page[next]=page[src].duplicate(true)
	for src in all:
		var row:Dictionary=page[mapping[src]]
		row.erase("hotkey")
		if mapping.has(row.get("frame","")):row.frame=mapping[row.frame]
		else:
			row.x=clampf(row.x+16.,-schema.SIZE.x,schema.SIZE.x)
			row.y=clampf(row.y+16.,-schema.SIZE.y,schema.SIZE.y)
		if row.get("action")==src:row.action=mapping[src]
		_remap(row,mapping)
	select(screen,mapping[selected])
	return mapping

func _remap(row:Dictionary,mapping:Dictionary)->void:
	if mapping.has(row.get("link",{}).get("target","")):row.link.target=mapping[row.link.target]
	for key in RULE_SETS:
		for rule in row.get(key,[]):
			var target:String=rule.get("target","")
			if target!="" and mapping.has(target):rule.target=mapping[target]

func _erase(ids:Dictionary)->void:
	var page:Dictionary=data[screen]
	for id in ids:page.erase(id)
	for row in page.values():
		if ids.has(row.get("link",{}).get("target","")):row.erase("link")
		for key in RULE_SETS:
			if not row.has(key):continue
			row[key]=row[key].filter(func(item):return not ids.has(item.get("target","")))
			if row[key].is_empty():row.erase(key)

## Game-owned IDs are required by the schema. Remove them visually and
## preserve their bindings. A mixed selection is one atomic undo transaction.
func remove(ids:Dictionary={})->bool:
	var page:Dictionary=data[screen]
	var authored:={}
	var builtin:={}
	var changed:=false
	for id in (ids if not ids.is_empty() else {selected:true}):
		if not page.has(id) or schema.locked(page,id):return false
		if schema.is_custom(id):authored[id]=true
		else:
			builtin[id]=true
			if page[id].get("visible",true):changed=true
	var all:=_family(authored) if not authored.is_empty() else {}
	if not authored.is_empty() and all.is_empty():return false
	if not changed and all.is_empty():return false
	var parent:String=schema.container(page,selected)
	var current:=parent
	if not builtin.is_empty():
		current=selected if builtin.has(selected) else builtin.keys().back()
	else:
		var passed:=false
		for id in page:
			if id==selected:passed=true
			if all.has(id) or schema.container(page,id)!=parent:continue
			current=id
			if passed:break
	_begin("")
	if not all.is_empty():_erase(all)
	for id in builtin:
		var row:Dictionary=page[id].duplicate()
		row.visible=false
		page[id]=row
	selected=current
	return true

func reset(page: bool) -> void:
	if selected=="" and not page:return
	var base: Dictionary = schema.defaults()[screen]
	if page:
		if data[screen] == base: return
		_begin("")
		data[screen] = base
		select(screen,selected)
	else:
		var next:Dictionary=schema.initial(screen,selected)
		if schema.is_custom(selected):
			for k in ["kind","text","action","icon","value","alias","frame","fw","fh","home_x","home_y","link","binding","reactions"]:
				if entry.has(k):next[k]=entry[k]
		# Layout reset must leave both local handlers and other widgets' play targets intact.
		for k in ["events","effects","hotkey","motion"]:
			if entry.has(k):next[k]=entry[k]
		if next==entry:return
		_begin("")
		data[screen][selected]=next

func cancel_gesture()->void:
	if _coalesce=="gesture" and not history.is_empty():data=history.pop_back().data
	_coalesce=""

func end_gesture() -> void:
	if _coalesce=="gesture" and not history.is_empty():
		if data==history.back().data:history.pop_back()
		else:
			if history.size()>100:history.pop_front()
			future.clear()
	_coalesce=""

func step(forward: bool) -> void:
	var src := future if forward else history
	var dst := history if forward else future
	if src.is_empty(): return
	var state: Dictionary = src.pop_back()
	# Redo should return to the edited component even after browsing another page.
	var target:String=state.selected
	if not data[state.screen].has(target) or data[state.screen].size()!=state.data[state.screen].size():
		target=selected if screen==state.screen else ""
	dst.append({"data":data,"screen":state.screen,"selected":target,"selection":selection.duplicate() if screen==state.screen else {}})
	data = state.data
	select(state.screen,state.selected)
	selection=state.get("selection",{}).duplicate()
	if state.selected=="":selected=""

func save(force := false) -> String:
	if read_error != "": return read_error
	if not force and disk_hash != fingerprint(): return "conflict"
	var error:String = schema.save(data,path)
	if error != "": return error
	discard(draft)
	_saved = data.duplicate(true)
	_coalesce = ""
	disk_hash = fingerprint()
	_new_draft()
	return ""

func _new_draft() -> void:
	_live.erase(draft)
	draft = "user://%s%d_%d_%s.draft" % [_prefix,OS.get_process_id(),Time.get_ticks_usec(),disk_hash]
	_live[draft] = true

func autosave() -> Error:
	if not dirty:
		discard(draft)
		return OK
	return OK if schema.save(data,draft) == "" else ERR_CANT_CREATE

func previous_draft() -> String:
	var newest := ""
	var mtime := -1
	for name in DirAccess.get_files_at("user://"):
		if not name.begins_with(_prefix) or not name.ends_with(".draft"): continue
		var file := "user://" + name
		if _live.has(file): continue
		var pid := name.trim_prefix(_prefix).get_slice("_",0).to_int()
		if pid != OS.get_process_id() and OS.is_process_running(pid): continue
		var when := FileAccess.get_modified_time(file)
		if when > mtime:
			mtime = when
			newest = file
	return newest

func recover(file: String) -> bool:
	if not FileAccess.file_exists(file): return false
	var result:Dictionary = schema.read(file)
	if result.error != "": return false
	_begin("")
	data = result.data
	select(screen,selected)
	if not file.ends_with("_"+disk_hash+".draft"):
		disk_hash = "recovered"
		_new_draft()
	if autosave() == OK: discard(file)
	return true

func discard(file: String) -> void:
	if file.begins_with("user://"+_prefix) and FileAccess.file_exists(file):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(file))

func dispose() -> void:
	if draft == "": return
	autosave()
	_live.erase(draft)

## A missing or blank event target means the source itself.
static func has_external(row:Dictionary,scope:Dictionary)->bool:
	if row.has("frame") and not scope.has(row.frame):return true
	var link:Variant=row.get("link",{})
	if not link is Dictionary or (link.has("target") and not scope.has(link.target)):return true
	for key in RULE_SETS:
		if not row.get(key,[]) is Array:return true
		for rule in row.get(key,[]):
			if not rule is Dictionary:return true
			var target:Variant=rule.get("target","")
			if not target is String or (target!="" and not scope.has(target)):return true
	return false

func fragment(ids:Dictionary)->Dictionary:
	var area:=_family(ids)
	if area.is_empty():return {}
	var result:={}
	for id in data[screen]:
		if not area.has(id):continue
		var row:Dictionary=data[screen][id].duplicate(true)
		if has_external(row,area):return {}
		result[id]=row
	return result

func insert(rows:Dictionary,offset:=Vector2.ZERO,reuse_ids:=false,incoming:Dictionary={})->String:
	inserted.clear()
	if rows.is_empty() or not _room(rows.size()):return "请检查选择范围和可用图层数量"
	var page:Dictionary=data[screen]
	var clone:=data.duplicate(true)
	var next:Dictionary=clone[screen]
	var mapping:={}
	var used:={}
	for item in page.values():
		if item.has("hotkey"):used[item.hotkey]=true
	var scope:=page.duplicate()
	scope.merge(rows)
	var index:=1
	for source in rows:
		# Check references before allocating IDs. A deleted target's ID may be reused below.
		var item:Variant=rows[source]
		if typeof(source) not in [TYPE_STRING,TYPE_STRING_NAME] or not item is Dictionary or not item.has_all(["x","y","kind"]):return "组件格式无效"
		if typeof(item.x) not in [TYPE_INT,TYPE_FLOAT] or typeof(item.y) not in [TYPE_INT,TYPE_FLOAT]:return "组件坐标无效"
		if has_external(item,scope):return "联动目标或所属组合已不存在，请重新选择组件"
		while next.has("widget_%d"%index):index+=1
		var id:String=source if reuse_ids and not next.has(source) else "widget_%d"%index
		var copy:Dictionary=item.duplicate(true)
		if copy.has("hotkey"):
			if used.has(copy.hotkey):copy.erase("hotkey")
			else:used[copy.hotkey]=true
		next[id]=copy
		mapping[source]=id
	var first:=""
	for src in rows:
		var row:Dictionary=next[mapping[src]]
		if row.has("frame") and mapping.has(row.frame):row.frame=mapping[row.frame]
		else:
			if first=="" or row.kind=="frame":first=mapping[src]
			row.x=clampf(row.x+offset.x,-schema.SIZE.x,schema.SIZE.x)
			row.y=clampf(row.y+offset.y,-schema.SIZE.y,schema.SIZE.y)
		_remap(row,mapping)
		if row.get("action","")==src:row.action=mapping[src]
	# Restore incoming links from a cut in the same validated undo transaction.
	for id in incoming:
		var saved:Dictionary=incoming[id]
		if page.get(id)!=saved.after:continue
		var links:=saved.duplicate(true)
		links.erase("after")
		_remap(links,mapping)
		next[id].merge(links,true)
	var problem:String=schema.validate(clone)
	if not problem.is_empty():return problem
	_begin("")
	data[screen]=next
	inserted=mapping
	select(screen,first)
	return ""

## Move a selection as a stable block. On tied layers the original insertion
## index is the tie breaker, so a one-step move can require splitting the tie.
func stack(ids:Dictionary,action:String)->String:
	var page:Dictionary=data[screen]
	var parent:String=schema.container(page,selected)
	for id in ids:
		if schema.container(page,id)!=parent or schema.locked(page,id):return "请选择同一层级未锁定的图层"
	var ranks:Dictionary=schema.priorities(page)
	var original:={}
	var siblings:=[]
	for id in page:
		if schema.container(page,id)!=parent:continue
		original[id]=siblings.size()
		siblings.append(id)
	siblings.sort_custom(func(a,b):return ranks[a]<ranks[b])
	var forward:=action in ["front","up"]
	var target:=[]
	var block:=[]
	var start:=-1
	var end:=0
	for id in siblings:
		if ids.has(id):
			if start<0:start=target.size()
			end=target.size()
			block.append(id)
		else:target.append(id)
	var at:=mini(target.size(),end+1) if forward else maxi(0,start-1)
	if action=="front":at=target.size()
	if action=="back":at=0
	target=target.slice(0,at)+block+target.slice(at)
	if target==siblings:return ""
	var edits:={}
	# Keep siblings before the insertion point untouched where possible.
	if not forward:target.reverse()
	var direction:=1 if forward else -1
	var last:=""
	var level:=-100
	for id in target:
		if last!="" and (original[id]-original[last])*direction<0:level+=1
		var z:=int(page[id].get("order",0))*direction
		if not ids.has(id):level=maxi(level,z)
		elif last=="":level=clampi(int(page[siblings[0 if forward else -1]].get("order",0))*direction-1,-100,100)
		if level!=z:
			if level>100 or schema.locked(page,id):return "层级已达上限或受锁定图层限制"
			edits[id]={"order":level*direction}
		last=id
	apply_many(edits)
	return ""

func reparent(ids:Dictionary,target:String,zone:int,boxes:Dictionary,base:Dictionary,bounds:Rect2)->String:
	var page:Dictionary=data[screen]
	if ids.is_empty() or not ids.has(selected):return "请选择需要移动的组件"
	if target!="" and (not page.has(target) or not schema.is_custom(target) or schema.locked(page,target)):return "不能移入该图层"
	var owner:String=target if zone==0 else schema.container(page,target)
	if owner!="" and (page[owner].kind!="frame" or not boxes.has(owner)):return "请先显示目标组合"
	var moving:={}
	for id in page:
		if not ids.has(id):continue
		if not schema.is_custom(id) or schema.locked(page,id) or not boxes.has(id):return "请选择可见、可编辑的自定义组件"
		if id==target or schema.is_ancestor(page,id,target):return "不能把组合放入自身或子级"
		var row:Dictionary=page[id].duplicate()
		var prior:String=row.get("frame","")
		if target!="" and zone!=0:row.order=page[target].get("order",0.)
		if prior!=owner:
			# Convert between parent spaces while keeping the design-space rect.
			var root:String=id
			while page[root].has("frame"):root=page[root].frame
			var pixel:=Vector2.ONE
			if page[root].kind=="frame":
				pixel=base[root].size/Vector2(page[root].fw,page[root].fh)
			else:pixel=base[id].size/Vector2(preload("../runtime/composition.gd").SIZES[row.kind])
			var before:=pixel
			if prior!="":before=boxes[prior].size/Vector2(page[prior].fw,page[prior].fh)
			var after:=pixel
			var center:Vector2=boxes[id].get_center()
			for key in ["anchor","frame","home_x","home_y"]:row.erase(key)
			if owner=="":
				var offsets:Vector2=(center-bounds.get_center())*schema.SIZE/bounds.size
				row.x=float(offsets.x)
				row.y=float(offsets.y)
			else:
				after=boxes[owner].size/Vector2(page[owner].fw,page[owner].fh)
				var local:Vector2=(center-boxes[owner].position)/after
				row.merge({"frame":owner,"home_x":float(local.x),"home_y":float(local.y),"x":0.,"y":0.},true)
			var scale:=Vector2(row.get("sx",1.),row.get("sy",1.))*before/after
			row.sx=float(scale.x)
			row.sy=float(scale.y)
		moving[id]=row
	var result:={}
	for id in page:
		if ids.has(id):continue
		if id==target and zone<0:result.merge(moving)
		result[id]=page[id]
		if id==target and zone>0:result.merge(moving)
	if zone==0:result.merge(moving)
	var candidate:=data.duplicate()
	candidate[screen]=result
	var issue:String=schema.validate(candidate)
	if issue!="":return issue
	if result!=page or result.keys()!=page.keys():
		_begin("")
		data[screen]=result
	return ""
