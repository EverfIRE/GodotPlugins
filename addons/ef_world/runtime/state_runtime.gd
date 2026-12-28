@tool
extends RefCounted
## Runtime state belongs to one game save or an isolated rehearsal.
## No condition, including a diagnostic query, consumes a use or changes a fact.
const Permissions = preload("res://addons/ef_world/runtime/permissions.gd")
const Clock = preload("res://addons/ef_world/runtime/clock.gd")
const END_EVENTS := {
	"游戏周目":"campaign.end", "当前篇章":"chapter.end", "当前剧情线":"line.end",
	"当前地图实例":"map.unload", "单次地图访问":"map.leave", "场景区域":"area.leave",
	"对象实例":"object.removed", "当前任务":"task.end", "当前任务阶段":"stage.end",
	"当前事件":"event.end", "当前对话":"dialogue.end", "当前演出":"cinematic.end",
	"当前游戏日":"day.end", "当前游戏周":"week.end", "指定对象存续期间":"object.removed"
}
const RUN_LIVES := ["单次出击","待结算状态","阶段性提交状态"]
const OWNER_CONTEXT := {"玩家":"player","队伍":"team","基地":"base","NPC":"npc","阵营":"faction","地区":"region","其他实体":"entity"}
const TIMER_PREFIX := "@state/"
const MAX_HISTORY := 500
var clock = Clock.new()
var data:Dictionary = {}
var nodes:Dictionary = {}
var states:Dictionary = {}
var items:Dictionary = {}
var context:Dictionary = {}
var unknowns:Array = []
var history:Array = []
var completed:Dictionary = {}
var run_number := 0
var in_run := false
var _definitions:Dictionary = {}
var _dirty:Dictionary = {}
var _uses:Dictionary = {}
var _elapsed := 0.0
var _owners:Dictionary = {}
var _inactive:Dictionary = {}

static func _copy(value:Variant) -> Variant:
	return value.duplicate(true) if value is Array or value is Dictionary else value

static func _number(value:Variant) -> bool:
	return (value is float or value is int) and is_finite(value)

func _log(message:String) -> void:
	history.append(message)
	if history.size() > MAX_HISTORY: history.pop_front()

func _setup_state(source:Dictionary) -> void:
	data = source.duplicate(true)
	nodes = {}
	_definitions = {}
	states = {}
	items = {}
	history = []
	unknowns = []
	completed = {}
	_dirty = {}
	_uses = {}
	run_number = 0
	in_run = false
	_elapsed = 0.0
	_owners = {}
	_inactive = {}
	context = data.get("context",{}).duplicate(true)
	clock = Clock.new().configure(data)
	for node in data.get("objects",[]):
		if not node is Dictionary or str(node.get("id","")).is_empty(): continue
		nodes[node.id] = node
		if node.get("kind") in ["状态","线索"]:
			_definitions[node.id] = node
			states[node.id] = _copy(node.get("initial",false))
			_owners[node.id] = _owner_for(node)

func _owner_for(spec:Dictionary) -> String:
	var kind:String = spec.get("owner","世界")
	var path:String = spec.get("owner_key","")
	var id:Variant
	if path!="":
		id = resolve(path)
	elif OWNER_CONTEXT.has(kind):
		var alias:String = OWNER_CONTEXT[kind]
		id = context.get(alias,context.get(alias+"_id",context.get(kind,"@default")))
	else:
		return "世界"
	if id is Dictionary: id = id.get("id")
	if id==null or str(id).is_empty(): return ""
	return kind+"/"+str(id)

## Project one owner's states into the public dictionary. Other owners keep
## independent dirty markers, use counters and active clocks in the same save.
func _switch_owners() -> void:
	for key in _definitions:
		var spec:Dictionary = _definitions[key]
		var previous:String = _owners[key]
		var next := _owner_for(spec)
		if previous==next: continue
		if not _inactive.has(key): _inactive[key] = {}
		var owners:Dictionary = _inactive[key]
		if previous!="" and _dirty.has(key):
			owners[previous] = {"value":states[key],"uses":_uses.get(key,0)}
		_uses.erase(key)
		_dirty.erase(key)
		_owners[key] = next
		if owners.has(next):
			var slot:Dictionary = owners[next]
			states[key] = slot.value
			if slot.uses>0: _uses[key] = int(slot.uses)
			_dirty[key] = true
			owners.erase(next)
		else:
			states[key] = _copy(spec.get("initial",false))

func owner_of(id:String) -> String:
	return _owners.get(id,"")

func _timer_for(key:String) -> String:
	return TIMER_PREFIX+JSON.stringify([key,_owners[key]])

func _expire_timer(id:String) -> void:
	var pair:Variant = JSON.parse_string(id.trim_prefix(TIMER_PREFIX))
	if not pair is Array or pair.size()!=2 or not _owners.has(pair[0]): return
	var key:String = pair[0]
	if _owners[key]==pair[1]:
		if _dirty.has(key): _reset_fact(key)
	elif _inactive.has(key):
		_inactive[key].erase(pair[1])
		_log("到期 · %s · %s" % pair)

func set_context(values:Dictionary) -> void:
	context.merge(values.duplicate(true),true)
	_switch_owners()
	_check_continuous()

## A fixed literal is never interpreted as a path. $payload.site_id, $player
## and similar paths are resolved just before each read, write or transition.
func resolve(value:Variant) -> Variant:
	if not value is String or not value.begins_with("$"): return value
	var result:Variant = context
	for part in value.substr(1).split("."):
		if not result is Dictionary or not result.has(part): return null
		result = result[part]
	return result

func _unknown(term:Dictionary, actor:Dictionary, key:String, reason:String) -> String:
	var required := bool(term.get("required",true))
	var code := "invalid"
	match reason:
		"上下文未绑定","状态归属未绑定","值未绑定": code = "unbound"
		"对象不存在","状态不存在": code = "missing"
		"无读取权限": code = "denied"
		"值类型或比较方式不匹配","无法比较": code = "type"
	unknowns.append({"key":key,"actor":actor.get("id",""),"required":required,"reason":reason,"code":code})
	return "unknown"

func evaluate(condition:Dictionary, actor:Dictionary={}) -> String:
	unknowns = []
	return _evaluate(condition,actor,0)

func _evaluate(term:Dictionary, actor:Dictionary, depth:int) -> String:
	if depth > 32: return _unknown(term,actor,"","条件嵌套超过 32 层")
	var op := str(term.get("op","==")).to_lower()
	if op in ["all","and","any","or","none","not"]:
		var children:Variant = term.get("children",term.get("groups",[]))
		if not children is Array or children.is_empty() or (op == "not" and children.size()!=1):
			return _unknown(term,actor,"","缺少有效子条件")
		var yes := false
		var no := false
		var unsure := false
		for child in children:
			if not child is Dictionary: return _unknown(term,actor,"","子条件格式不正确")
			match _evaluate(child,actor,depth+1):
				"true": yes = true
				"false": no = true
				_: unsure = true
		if op in ["all","and"]: return "false" if no else ("unknown" if unsure else "true")
		if op in ["none","not"]: return "false" if yes else ("unknown" if unsure else "true")
		return "true" if yes else ("unknown" if unsure else "false")
	var ref:Variant = resolve(term.get("key",""))
	if not ref is String or ref.is_empty():
		return _unknown(term,actor,str(term.get("key","")),"上下文未绑定")
	var value:Variant
	match term.get("source","state"):
		"item": value = items.get(ref,0)
		"completed":
			if not nodes.has(ref): return _unknown(term,actor,ref,"对象不存在")
			value = completed.has(ref)
		"context": value = resolve("$"+ref)
		"state":
			if not states.has(ref): return _unknown(term,actor,ref,"状态不存在")
			if _owners[ref]=="": return _unknown(term,actor,ref,"状态归属未绑定")
			if not Permissions.allowed(data,_definitions[ref],actor,false):
				return _unknown(term,actor,ref,"无读取权限")
			value = states[ref]
		_: return _unknown(term,actor,ref,"不支持的条件来源")
	var expected:Variant = resolve(term.get("value",true))
	if value == null or expected == null: return _unknown(term,actor,ref,"值未绑定")
	var result:bool
	if op == "has" and (value is Array or value is Dictionary):
		result = value.has(expected)
	elif op == "has" and value is String and expected is String:
		result = value.contains(expected)
	elif _number(value) and _number(expected):
		match op:
			"==","eq": result = value == expected
			"!=","ne": result = value != expected
			">": result = value > expected
			">=": result = value >= expected
			"<": result = value < expected
			"<=": result = value <= expected
			_: return _unknown(term,actor,ref,"无法比较")
	elif typeof(value) == typeof(expected) and op in ["==","!=","eq","ne"]:
		result = (value == expected) == (op in ["==","eq"])
	else: return _unknown(term,actor,ref,"值类型或比较方式不匹配")
	return "true" if result else "false"

static func _merge_value(previous:Variant, value:Variant, mode:String) -> Variant:
	match mode:
		"set": return _copy(value)
		"toggle": return not previous if previous is bool else null
		"union":
			if not previous is Array or not value is Array: return null
			var merged:Array = previous.duplicate(true)
			for v in value:
				if not merged.has(v): merged.append(_copy(v))
			return merged
	if not _number(previous) or not _number(value): return null
	match mode:
		"add": return previous + value
		"min": return min(previous,value)
		"max": return max(previous,value)
	return null

func _write_state(key:String, value:Variant, actor:Dictionary, mode:String="set", preview:bool=false) -> bool:
	var ref:Variant = resolve(key)
	var v:Variant = resolve(value)
	if not states.has(ref) or v == null or _owners[ref]=="":
		_log("写入失败 · 未绑定 "+key)
		return false
	var spec:Dictionary = _definitions[ref]
	if not preview and not Permissions.allowed(data,spec,actor,true):
		_log("无写入权限 · %s → %s" % [actor.get("id",""),ref])
		return false
	var life := str(spec.get("life","存档永久"))
	if life=="时间窗口" and (_elapsed < float(spec.get("window_start",0)) or _elapsed >= float(spec.get("window_end",INF))):
		_log("不在生效窗口 · "+ref)
		return false
	if life=="指定时间点" and _elapsed >= float(spec.get("expires_at",INF)):
		_log("已超过截止时间 · "+ref)
		return false
	var after:Variant = _merge_value(states[ref],v,mode)
	if after == null or (after is float and not is_finite(after)):
		_log("状态类型不支持 "+mode+" · "+ref)
		return false
	if life in ["限定时长","周期循环"]:
		var duration := float(spec.get("period" if life=="周期循环" else "duration",0))
		if duration <= 0.0: return false
		var timer := spec.duplicate(true)
		timer.duration = duration
		if not clock.timer_errors(timer).is_empty() or clock.start(_timer_for(ref),timer).is_empty(): return false
	states[ref] = after
	_dirty[ref] = true
	if life == "指定使用次数": _uses[ref] = maxi(1,int(spec.get("uses",1)))
	_log("%s · %s = %s" % ["试演设值" if preview else "写入",ref,after])
	return true

func use_state(key:String, actor:Dictionary) -> Variant:
	var ref:Variant = resolve(key)
	if not _definitions.has(ref) or _owners[ref]=="" or not Permissions.allowed(data,_definitions[ref],actor,false): return null
	var result:Variant = _copy(states[ref])
	if _uses.has(ref):
		_uses[ref] -= 1
		if _uses[ref] <= 0: _reset_fact(ref)
	return result

func _reset_fact(key:String) -> void:
	states[key] = _copy(_definitions[key].get("initial",false))
	_dirty.erase(key)
	_uses.erase(key)
	if clock.timers.has(_timer_for(key)): clock.cancel(_timer_for(key))
	_log("到期 · "+key)

func _check_continuous() -> void:
	for key in _dirty.keys():
		var spec:Dictionary = _definitions[key]
		match spec.get("life"):
			"指定时间点":
				if _elapsed >= float(spec.get("expires_at",INF)): _reset_fact(key)
			"时间窗口":
				if _elapsed >= float(spec.get("window_end",INF)): _reset_fact(key)
			"条件持续成立":
				var previous := unknowns
				var result := evaluate(spec.get("keep_if",{}),spec)
				unknowns = previous
				if result != "true": _reset_fact(key)

## Submit all pending values as one transaction. A denied destination leaves
## every source intact, so a corrected save/configuration can retry safely.
func _lifecycle(event:String, payload:Dictionary) -> bool:
	var reset:Array = []
	var commits:Array = []
	for key in _dirty:
		var spec:Dictionary = _definitions[key]
		var life := str(spec.get("life","存档永久"))
		var owner := str(spec.get("scope_id",""))
		var caller := str(payload.get("scope_id",payload.get("object_id","")))
		var same_target := owner.is_empty() or caller.is_empty() or caller==owner
		var expires:bool = END_EVENTS.get(life,"")==event or spec.get("until_event","")==event
		var commit_event := str(spec.get("commit_event","run.success"))
		var submit := event==commit_event or (life=="阶段性提交状态" and event=="stage.commit")
		if submit and not str(spec.get("commit_to","")).is_empty() and same_target and event!="run.failed":
			commits.append(spec)
			reset.append(key)
		elif (expires and same_target) or (life in RUN_LIVES and event in ["run.start","run.failed","run.success"]):
			reset.append(key)
	if not commits.is_empty():
		var before := _state_snapshot()
		for spec in commits:
			var target:Variant = resolve(spec.commit_to)
			if target in reset or not _write_state(spec.commit_to,before.states[spec.id],spec,spec.get("merge","set")):
				_restore_state(before,false)
				_log("提交失败，已回滚 · "+spec.id)
				return false
	for key in reset: _reset_fact(key)
	if event == "run.start":
		run_number += 1
		in_run = true
	if event in ["run.success","run.failed"]: in_run = false
	_check_continuous()
	return true

func _state_snapshot() -> Dictionary:
	return {"states":states,"items":items,"completed":completed,"context":context,
		"uses":_uses,"dirty":_dirty,"elapsed":_elapsed,"in_run":in_run,"run_number":run_number,
		"inactive":_inactive,"clock":clock.snapshot()}.duplicate(true)

func _restore_state(snap:Dictionary,freeze:bool) -> void:
	states = snap.states.duplicate(true)
	for key in _definitions:
		if not states.has(key): states[key] = _copy(_definitions[key].get("initial",false))
	items = snap.items.duplicate(true)
	completed = snap.completed.duplicate(true)
	context = snap.context.duplicate(true)
	_inactive = snap.get("inactive",{}).duplicate(true)
	for key in _definitions: _owners[key] = _owner_for(_definitions[key])
	_uses = snap.uses.duplicate()
	_dirty = snap.dirty.duplicate()
	_elapsed = snap.elapsed
	in_run = snap.in_run
	run_number = int(snap.run_number)
	clock.restore(snap.clock,freeze)
