@tool
extends RefCounted
const Lib=preload("res://addons/ef_world/runtime/library.gd")
const Store=preload("res://addons/ef_world/runtime/store.gd")
const Permissions=preload("res://addons/ef_world/runtime/permissions.gd")
const Life=preload("life_fields.gd")
var data:Dictionary=Lib.BASE.duplicate(true)
var path:=Lib.PATH
var disk_hash:=""
var draft:=""
var prefix:=""
var read_error:=""
var selected:=""
var board_id:=""
var board:Dictionary
var raw:={}
var objects:={}
var effective:={}
var edges:={}
var back:={}
var history:=[]
var future:=[]
var stamp:=0
var saved:=0
var serial:=0
var dirty:bool:
	get:return stamp!=saved

func open(file:=Lib.PATH):
	path=file
	prefix="story_"+ProjectSettings.globalize_path(file).sha256_text().left(14)+"_"
	draft="user://%s%d_%d.draft"%[prefix,OS.get_process_id(),Time.get_ticks_usec()]
	reload_disk()

func reload_disk():
	var from_disk:=Lib.read(path)
	read_error=""
	if from_disk.is_empty():
		read_error="剧情库损坏或不可读，已禁止覆盖原文件。"
		reindex()
		return
	data=from_disk
	disk_hash=FileAccess.get_sha256(path)
	history.clear()
	future.clear()
	serial+=1
	saved=serial
	stamp=serial
	reindex()

func reindex():
	raw=Lib.index(data.objects)
	effective=Lib.resolve_all(raw)
	objects.clear()
	edges.clear()
	back.clear()
	for id in raw:
		var obj:Dictionary=effective.get(id,{})
		objects[id]=raw[id].duplicate() if obj.is_empty() else obj
		edges[id]=[]
		back[id]={}
	for e in data.links:
		if not edges.has(e.from):continue
		edges[e.from].append(e)
		if back.has(e.to):back[e.to][e.from]=true
	for id in objects:
		for target in references(id):
			if back.has(target):back[target][id]=true
	board=Lib.index(data.boards).get(board_id,data.boards[0])
	board_id=board.id
	if not objects.has(selected):
		selected=board.entry if objects.has(board.entry) else ""

func references(id:String)->Dictionary:
	var refs:=Lib.references(objects[id])
	for e in edges[id]:
		if e.has("condition"):
			for target in Lib.references(e):refs[target]="选项条件"
	return refs

func snapshot(label:String)->Dictionary:
	return {"label":label,"data":data.duplicate(true),"selected":selected,"board_id":board_id,"stamp":stamp}

func change(label:String,operation:Callable):
	var snap:=snapshot(label)
	operation.call()
	if snap.data==data:return
	history.append(snap)
	if history.size()>80:history.pop_front()
	future.clear()
	serial+=1
	stamp=serial
	reindex()

func step(redo:bool)->String:
	var src:=future if redo else history
	var dst:=history if redo else future
	if src.is_empty():return ""
	var snap:Dictionary=src.pop_back()
	dst.append(snapshot(snap.label))
	data=snap.data
	selected=snap.selected
	board_id=snap.board_id
	stamp=snap.stamp
	reindex()
	return snap.label

func save()->String:
	if read_error!="":return read_error
	if disk_hash!=FileAccess.get_sha256(path):return "磁盘内容已变化。请先导出副本，再重新加载，避免覆盖其他人的修改。"
	var result:=Store.write(data,path)
	if result!=OK:return "保存失败 · "+error_string(result)
	disk_hash=FileAccess.get_sha256(path)
	saved=stamp
	discard(draft)
	return ""

func autosave()->Error:
	if not dirty:
		discard(draft)
		return OK
	return Store.write({"disk":disk_hash,"data":data,"selected":selected,"board_id":board_id},draft)

func discard(file:String):
	if FileAccess.file_exists(file):DirAccess.remove_absolute(ProjectSettings.globalize_path(file))

func previous()->String:
	var newest:=""
	var time:=-1
	for name in DirAccess.get_files_at("user://"):
		if not name.begins_with(prefix) or not name.ends_with(".draft"):continue
		var file:="user://"+name
		var pid:=name.trim_prefix(prefix).get_slice("_",0).to_int()
		if file==draft or (pid!=OS.get_process_id() and OS.is_process_running(pid)):continue
		var t:=FileAccess.get_modified_time(file)
		if t>time:
			newest=file
			time=t
	return newest

func recover(file:String)->bool:
	var snap=JSON.parse_string(FileAccess.get_file_as_string(file))
	if not snap is Dictionary or not Lib.shape(snap.get("data")):return false
	change("恢复草稿",func():
		data=snap.data
		selected=snap.get("selected","")
		board_id=snap.get("board_id",""))
	if snap.get("disk")!=disk_hash:disk_hash="conflict"
	if autosave()==OK:discard(file)
	return true

func add(o:Dictionary,point:Vector2):
	data.objects.append(o)
	selected=o.id
	if o.kind!="状态":
		place(o.id,point)
		if board.entry=="":board.entry=o.id

func place(id:String,p:Vector2):
	board.pos[id]=[roundi(p.x),roundi(p.y)]

func link(a:String,b:String,port:String,label:String):
	data.links.append({"id":Lib.uid("edge"),"from":a,"to":b,"port":port,"label":label})

func erase(id:String):
	for sheet in data.boards:
		sheet.pos.erase(id)
		if sheet.entry==id:sheet.entry=""
	data.objects.erase(raw[id])
	data.links=data.links.filter(func(e):return e.from!=id and e.to!=id)
	selected=""

func issues(catalogs:Dictionary)->Array:
	var out:=[]
	var problem:=func(id,text,blocking=true):out.append({"id":id,"text":text,"blocking":blocking})
	for b in data.boards:
		if not b.pos.is_empty() and not b.pos.has(b.entry):problem.call("","「"+b.name+"」缺少入口")
		for id in b.pos:
			if not raw.has(id):problem.call("","「"+b.name+"」包含失效的节点")
	for e in data.links:
		if not objects.has(e.from) or not objects.has(e.to):problem.call(e.from,"流程连线已失效")
	for id in objects:
		var o:Dictionary=objects[id]
		if o.name.strip_edges().is_empty():problem.call(id,"请填写名称")
		if not effective.has(id):problem.call(id,"模板丢失或循环继承")
		for k in ["actor","item","ability"]:
			if o.get(k,"")!="" and not catalogs[k].has(o[k]):problem.call(id,"外部资源已失效 · "+o[k])
		if o.kind=="事件":
			if o.get("event","").strip_edges()=="":problem.call(id,"未指定监听事件")
			if not _positive_integer(o.get("count",1)):problem.call(id,"事件次数必须为正整数")
			var item_filter=o.get("filter",{}).get("item","")
			if o.get("event")=="item.received" and item_filter!="" and not str(item_filter).begins_with("$") and not catalogs.item.has(item_filter):
				problem.call(id,"事件监听的物品不存在")
		if o.kind=="计时" and o.get("duration",0)<=0:problem.call(id,"计时长度必须大于零")
		if o.kind=="奖励":
			if o.get("item","")=="":problem.call(id,"请指定奖励物品")
			if not _positive_integer(o.get("amount",1)):problem.call(id,"奖励数量必须为正整数")
		if o.kind=="状态":
			for err in Life.validate(data,o):problem.call(id,err)
			if o.get("life","")=="条件持续成立":_check_condition(o.get("keep_if",{}),o,problem,catalogs)
		if o.kind=="状态" and o.get("commit_to","")!="":
			var target:Dictionary=objects.get(o.commit_to,{})
			if target.get("kind")!="状态" or o.commit_to==id:problem.call(id,"请选择另一条状态作为提交目标")
			elif not Permissions.allowed(data,target,o,true):problem.call(id,"目标状态未授权本状态提交")
		if o.kind=="条件":
			_check_condition(o.get("condition",{}),o,problem,catalogs)
		for a in o.get("actions",[]):
			if a.key.strip_edges() in ["","$"]:
				problem.call(id,"动作缺少目标或信号名")
				continue
			if a.op in ["set","add","toggle","min","max","union"]:
				var t:Dictionary=objects.get(a.key,{})
				if a.key.begins_with("$"):continue
				if t.get("kind") not in ["状态","线索"]:problem.call(id,"动作引用了不存在的状态")
				elif not Permissions.allowed(data,t,o,true):problem.call(id,"没有写入权限 · "+t.name)
			elif a.op=="item":
				if not a.key.begins_with("$") and not catalogs.item.has(a.key):problem.call(id,"动作引用了不存在的物品")
				var amount=a.get("value")
				if not (amount is String and amount.begins_with("$")) and (typeof(amount) not in [TYPE_FLOAT,TYPE_INT] or amount!=int(amount)):
					problem.call(id,"物品数量必须是整数或动态绑定")
			elif a.op!="signal":problem.call(id,"不支持的动作 · "+a.op)
		if o.get("external",false):
			var issue:=Lib.external_issue(o)
			if not issue.is_empty():problem.call(id,issue)
			if o.kind in ["对话","演出"]:
				var branch_issue:=Lib.external_ports_issue(edges[id])
				if not branch_issue.is_empty():problem.call(id,branch_issue)
				continue
		var used:=[]
		var fallback:=false
		for e in edges[id]:
			if not e.port in Lib.outputs(o):problem.call(id,"分支类型不匹配 · "+Lib.PORTS.get(e.port,e.port))
			if e.has("condition"):
				if e.port!="choice":problem.call(id,"只有选项连线可直接设置条件")
				_check_condition(e.condition,o,problem,catalogs)
			elif e.port=="choice":fallback=true
			if e.port!="choice" and used.has(e.port):problem.call(id,"重复的分支出口 · "+e.port)
			used.append(e.port)
		if o.kind=="条件":
			var required:=["true","false"]
			var routes:Array=o.get("unknown_routes",{}).values()
			routes.append(o.get("unknown_port","unknown"))
			for route in routes:
				if route=="unknown" and not required.has(route):required.append(route)
				if route not in ["unknown","true","false","wait"]:problem.call(id,"未知结果处理方式无效")
			for p in required:
				if not used.has(p):problem.call(id,"未连接「"+Lib.PORTS[p]+"」分支")
		if o.kind=="选择" and not used.is_empty() and not fallback:problem.call(id,"所有选项都有限制，建议保留一个无条件选项",false)
		if o.kind=="选择" and used.size()<2:problem.call(id,"没有可用的选择" if used.is_empty() else "建议为选择提供至少两个选项",used.is_empty())
		if o.kind not in ["状态","结局","条件"] and used.is_empty() and not o.get("ambient",false):problem.call(id,"没有后续节点，流程将在这里结束",false)
	for warning in Permissions.validate(data):problem.call("",warning)
	return out

static func _positive_integer(value)->bool:
	return typeof(value) in [TYPE_INT,TYPE_FLOAT] and value>0 and value==int(value)

func _check_condition(c:Dictionary,o:Dictionary,report:Callable,catalogs:Dictionary):
	if c.get("op","") in ["all","any","none","and","or","not"]:
		if c.get("children",[]).is_empty():report.call(o.id,"条件组为空")
		if c.op=="not" and c.get("children",[]).size()!=1:report.call(o.id,"NOT 需要一个子条件")
		for sub in c.get("children",[]):_check_condition(sub,o,report,catalogs)
	else:
		var key:String=c.get("key","")
		if c.get("source","state") not in ["completed","context","state","item"]:report.call(o.id,"无效的条件来源")
		if c.get("op","==") not in ["==","!=","<",">","<=",">=","has","eq","ne"]:report.call(o.id,"无效的比较方式")
		if key.strip_edges() in ["","$"]:report.call(o.id,"条件未指定目标");return
		if key.begins_with("$"):return
		var target:Dictionary=objects.get(key,{})
		if c.get("source","state")=="completed":
			if target.is_empty():report.call(o.id,"目标已移除",c.get("required",true))
			return
		if c.get("source","state") in ["item","context"]:
			if c.source=="item" and not catalogs.item.has(key):report.call(o.id,"条件引用了不存在的物品",c.get("required",true))
			return
		if target.get("kind") not in ["状态","线索"]:report.call(o.id,"条件缺少状态引用",c.get("required",true))
		elif not Permissions.allowed(data,target,o,false):report.call(o.id,"没有读取权限 · "+target.name)
