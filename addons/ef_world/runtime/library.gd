@tool
extends RefCounted
## A sheet stores positions, never copies of the underlying content. Edges use stable IDs.
const PATH := "res://workshop_data/world.json"
const KINDS := ["剧情线","篇章","任务","阶段","事件","条件","对话","选择","线索","演出","计时","奖励","结局","状态"]
const OWNERS := ["世界","玩家","队伍","基地","NPC","阵营","地区","其他实体"]
const LIFE := ["存档永久","游戏周目","当前篇章","当前剧情线","单次出击","当前地图实例","单次地图访问","场景区域","对象实例","当前任务","当前任务阶段","当前事件","当前对话","当前演出","限定时长","当前游戏日","当前游戏周","指定时间点","周期循环","时间窗口","条件持续成立","指定事件发生前","指定使用次数","指定对象存续期间","待结算状态","阶段性提交状态","自定义"]
const PORTS := {"next":"继续","true":"成立","false":"不成立","unknown":"未知","choice":"选项","failed":"失败"}
const EVENTS := {"search.completed":"搜索完成","enemy.defeated":"击败敌人","player.respawned":"玩家复起","encounter.reset":"遭遇重置","run.start":"开始出击","run.success":"成功撤离","run.failed":"出击失败","stage.commit":"提交阶段","map.enter":"进入地图","map.leave":"离开地图","area.enter":"进入区域","area.leave":"离开区域","npc.talk":"交谈","item.received":"获得物品","story.signal":"自定义信号"}
const BASE := {"version":1,"objects":[],"links":[],"boards":[{"id":"main","name":"主线","entry":"","pos":{}}]}

static func read(path:=PATH) -> Dictionary:
	if not FileAccess.file_exists(path):return {}
	var obj=JSON.parse_string(FileAccess.get_file_as_string(path))
	return obj if shape(obj) else {}

static func shape(data) -> bool:
	if not data is Dictionary or data.get("version")!=1:return false
	for group in ["context","permissions","time","life_presets"]:
		if data.has(group) and not data[group] is Dictionary:return false
	for k in ["objects","links","boards"]:
		if not data.get(k) is Array:return false
		var ids:={}
		for o in data[k]:
			if not o is Dictionary or not o.get("id") is String or o.id=="" or ids.has(o.id):return false
			ids[o.id]=true
			if k=="links":
				if not o.get("from") is String or not o.get("to") is String or not o.get("port") is String:return false
				if not o.get("label","") is String or (o.has("condition") and not valid_condition(o.condition)):return false
				continue
			if not o.get("name") is String:return false
			if k=="boards":
				if not o.get("pos") is Dictionary or not o.get("entry") is String:return false
				for point in o.pos.values():
					if not point is Array or point.size()!=2:return false
					for coord in point:
						if typeof(coord) not in [TYPE_INT,TYPE_FLOAT] or not is_finite(float(coord)):return false
			elif not o.get("kind") in KINDS:return false
			elif not valid_fields(o):return false
	return not data.boards.is_empty()

## Old v1 graphs used a cinematic cue or just the node ID.
static func handler_id(node:Dictionary)->String:
	for key in ["handler_id","cue","id"]:
		var value:Variant=node.get(key,"")
		if value is String and value!="":return value
	return ""

static var _handler_pattern:=RegEx.create_from_string(r"^[\p{L}\p{N}\p{M}._:/-]{1,128}\z")

static func valid_handler_id(id:String)->bool:
	return id.length()<=128 and _handler_pattern.search(id)!=null

static func external_issue(node:Dictionary)->String:
	if not node.get("external",false):return ""
	if node.get("kind") not in ["对话","演出"]:return "仅对话和演出支持外部回执"
	if not node.get("handler_id","") is String or not valid_handler_id(handler_id(node)):
		return "处理器 ID 请使用 1 至 128 个字母、汉字、数字或 . _ : / -"
	var seconds:Variant=node.get("timeout_seconds",0.0)
	if typeof(seconds) not in [TYPE_FLOAT,TYPE_INT] or not is_finite(seconds) or seconds<0 or seconds>86400:
		return "回执超时需在 0 至 86400 秒之间，0 表示不限时"
	return ""

static func external_ports_issue(edges:Array)->String:
	var seen:={}
	for e in edges:
		if e.port not in ["next","failed"] or e.has("condition"):return "外部回执只支持继续与失败两个无条件分支"
		if seen.has(e.port):return "重复的分支出口 · "+e.port
		seen[e.port]=true
	for port in ["next","failed"]:
		if not seen.has(port):return "未连接「"+PORTS[port]+"」分支"
	return ""

static func valid_external_pending(node:Dictionary,pending:Dictionary)->bool:
	if pending.get("kind")!=node.kind or pending.get("external")!=true:return false
	if external_issue(pending)!="" or handler_id(pending)!=handler_id(node):return false
	var timeout:float=node.get("timeout_seconds",0.0)
	if pending.get("timeout_seconds",0.0)!=timeout:return false
	if not pending.has("receipt_remaining"):return true
	var left:Variant=pending.receipt_remaining
	return typeof(left) in [TYPE_INT,TYPE_FLOAT] and is_finite(left) and left>0 and left<=timeout

static func valid_fields(o:Dictionary) -> bool:
	if not o.get("handler_id","") is String:return false
	if typeof(o.get("timeout_seconds",0)) not in [TYPE_INT,TYPE_FLOAT] or not is_finite(o.get("timeout_seconds",0)):return false
	if not o.get("actions",[]) is Array:return false
	for k in ["tags","writers","readers","deny_writers","deny_readers"]:
		if not o.has(k):continue
		if not o[k] is Array:return false
		for val in o[k]:
			if not val is String:return false
	for k in ["amount","duration","period","count","rate","uses","access_version","expires_at","window_start","window_end"]:
		if o.has(k) and (typeof(o[k]) not in [TYPE_INT,TYPE_FLOAT] or not is_finite(float(o[k]))):return false
	for k in ["ambient","ambient_once","retroactive","external"]:
		if o.has(k) and not o[k] is bool:return false
	for a in o.get("actions",[]):
		if not a is Dictionary or not a.get("op") is String or not a.get("key") is String:return false
	for k in ["filter","condition","keep_if","overrides","unknown_routes","access_snapshot","access_override"]:
		if o.has(k) and not o[k] is Dictionary:return false
	for k in ["condition","keep_if"]:
		if o.has(k) and not valid_condition(o[k]):return false
	for k in ["text","map","actor","template","event","item","life","domain","policy","owner","scope","access","scope_id","commit_to","merge","key","ability","speaker","cue","reward_id","source","unknown_port","access_update","owner_key","until_event","commit_event"]:
		if o.has(k) and not o[k] is String:return false
	return true

static func valid_condition(c) -> bool:
	if not c is Dictionary or not c.get("children",[]) is Array:return false
	for sub in c.get("children",[]):
		if not valid_condition(sub):return false
	return c.get("key","") is String and c.get("op","") is String and c.get("source","") is String and c.get("required",true) is bool

static func uid(prefix:="obj") -> String:
	return prefix+"_"+Crypto.new().generate_random_bytes(9).hex_encode()

static func index(rows:Array) -> Dictionary:
	var out:={}
	for o in rows:out[o.id]=o
	return out

static func resolve(id:String, raw:Dictionary) -> Dictionary:
	var stack:=[]
	var seen:={}
	while id!="":
		if seen.has(id) or not raw.has(id):return {}
		seen[id]=true
		stack.push_front(raw[id])
		id=raw[id].get("template","")
	var out:={}
	for obj in stack:out.merge(obj,true)
	return out

static func resolve_all(raw:Dictionary) -> Dictionary:
	if ClassDB.class_exists(&"EFWorldGraph"):
		return ClassDB.instantiate(&"EFWorldGraph").resolve_all(raw)
	var result:={}
	for id in raw:
		var obj:=resolve(id,raw)
		if not obj.is_empty():result[id]=obj
	return result

static func expand(data:Dictionary) -> Dictionary:
	var copy:=data.duplicate(true)
	var effective:=resolve_all(index(copy.objects))
	for i in copy.objects.size():
		var obj:Dictionary=effective.get(copy.objects[i].id,{})
		if obj.is_empty():return {}
		copy.objects[i]=obj.duplicate(true)
	return copy

static func references(o:Dictionary) -> Dictionary:
	var refs:={}
	for k in ["template","commit_to","scope_id","key"]:
		if o.get(k,"")!="":refs[o[k]]=k
	for k in ["writers","readers","deny_readers","deny_writers"]:
		for id in o.get(k,[]):refs[id]=k
	for a in o.get("actions",[]):
		if a.op in ["set","add","toggle","union","max","min"] and a.key!="":refs[a.key]="写入"
	for k in ["condition","keep_if"]:
		if o.has(k):_condition_refs(o[k],refs)
	return refs

static func _condition_refs(c:Dictionary,refs:Dictionary):
	if c.get("key","")!="" and c.get("source","state") in ["state","completed"]:refs[c.key]="读取"
	for sub in c.get("children",[]):_condition_refs(sub,refs)

static func create(kind:String,title:String) -> Dictionary:
	var obj:={"id":uid(),"name":title,"kind":kind}
	match kind:
		"事件":obj.merge({"event":"story.signal","count":1,"retroactive":true})
		"状态":obj.merge({"owner":"世界","scope":"全局","initial":false,"life":"存档永久"})
		"条件":obj.condition={"op":"all","children":[{"key":"","op":"==","value":true}]}
		"奖励":obj.merge({"item":"","amount":1})
		"计时":obj.merge({"duration":30.0,"domain":"任务","policy":"标准任务"})
		"对话","演出","选择":obj.text=""
	return obj

static func ports(kind:String) -> Array:
	if kind=="条件":return ["true","false","unknown"]
	if kind in ["事件","演出","对话"]:return ["next","failed"]
	if kind=="选择":return ["choice"]
	if kind in ["结局","状态"]:return []
	return ["next"]

static func outputs(node:Dictionary) -> Array:
	if node.kind=="事件" and node.get("event","")!="run.success":return ["next"]
	if node.kind in ["对话","演出"] and not node.get("external",false):return ["next"]
	return ports(node.kind)
