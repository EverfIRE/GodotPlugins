@tool
extends "res://addons/ef_world/runtime/state_runtime.gd"
## A graph cursor and its state share one snapshot. Incoming game events are
## matched even before their nodes are visited, without running future actions.
signal external_requested(packet:Dictionary)
signal effect_requested(packet:Dictionary)
signal changed

const Lib = preload("library.gd")
const PAUSE_CONTEXT := {"对话":"NPC 对话","演出":"剧情演出","选择":"剧情选择"}
const MAX_STEPS := 512
var current := ""
var status := "idle"
var choices:Array = []
var pending:Dictionary = {}
var rewards:Dictionary = {}
var observed:Dictionary = {}
var ambient_runs:Dictionary = {}
var _ambient_queue:Array = []
var _ambient_path:Array = []
var _draining_ambient := false
var _consumed:Dictionary = {}
var _payloads:Dictionary = {}
var _graph = ClassDB.instantiate(&"EFWorldGraph") if ClassDB.class_exists(&"EFWorldGraph") else null
var _outgoing:Dictionary = {}
var _listeners:Dictionary = {}
var _request_id := 0
var _entry := ""
var _sequence := 0
var _seen:Dictionary = {}

func configure(source:Dictionary):
	_setup_state(source)
	current = ""
	status = "idle"
	choices = []
	pending = {}
	rewards = {}
	observed = {}
	ambient_runs = {}
	_ambient_queue = []
	_ambient_path = []
	_draining_ambient = false
	_consumed = {}
	_payloads = {}
	_outgoing = {}
	_listeners = {}
	_request_id = 0
	_sequence = 0
	_entry = ""
	_seen = {}
	if _graph:
		_graph.prepare(nodes.values(),data.get("links",[]))
		return self
	for link in data.get("links",[]):
		if not link is Dictionary or not link.has("from"): continue
		if not _outgoing.has(link.from): _outgoing[link.from] = []
		_outgoing[link.from].append(link)
	for node in nodes.values():
		if node.get("kind") != "事件": continue
		var event:String = node.get("event","story.signal")
		if not _listeners.has(event): _listeners[event] = []
		_listeners[event].append(node)
	return self

func _fail(message:String) -> bool:
	status = "error"
	_log("中止 · "+message)
	changed.emit()
	return false

func _pause_node(active:bool) -> void:
	var kind:String = nodes.get(current,{}).get("kind","")
	if PAUSE_CONTEXT.has(kind):
		clock.set_context(PAUSE_CONTEXT[kind],active,"story/"+current)

func enter(id:String) -> bool:
	if clock.frozen: return false
	if not nodes.has(id): return _fail("找不到入口 "+id)
	_pause_node(false)
	if status=="waiting" and nodes.get(current,{}).get("kind")=="计时": clock.cancel(current)
	_entry = id
	choices = []
	pending = {}
	return _walk(id)

func _unknown_port(node:Dictionary) -> String:
	var routes:Variant = node.get("unknown_routes",{})
	if routes is Dictionary:
		for missing in unknowns:
			if routes.has(missing.code): return str(routes[missing.code])
	return str(node.get("unknown_port","unknown"))

func _waiting_condition() -> bool:
	return status=="waiting" and nodes.get(current,{}).get("kind")=="条件"

func recheck() -> bool:
	if not _waiting_condition() or clock.frozen: return false
	return _walk(current)

func set_context(values:Dictionary) -> void:
	super(values)
	if _waiting_condition(): recheck()
	else: changed.emit()

func write_state(key:String,value:Variant,actor:Dictionary,mode:String="set") -> bool:
	if clock.frozen or not _write_state(key,value,actor,mode): return false
	return _after_write()

## Explicit authoring override. The level bridge only exposes fire()/ack().
func preview_state(key:String,value:Variant) -> bool:
	if clock.frozen or not _write_state(key,value,{},"set",true): return false
	return _after_write()

func _after_write() -> bool:
	_check_continuous()
	if _waiting_condition(): return recheck()
	changed.emit()
	return true

func _walk(id:String) -> bool:
	for step in MAX_STEPS:
		if not nodes.has(id): return _fail("目标已丢失 "+id)
		current = id
		var node:Dictionary = nodes[id]
		var kind:String = node.get("kind","")
		var port := "next"
		status = "running"
		_log("%s · %s" % [kind,node.get("name",id)])
		match kind:
			"事件":
				if not node.get("retroactive",true):
					_consumed[id] = ambient_runs.get(id,0) if node.get("ambient",false) else observed.get(id,0)
				if _event_left(node)>0:
					status = "waiting"
					changed.emit()
					return true
				_consume(node)
			"计时":
				var issues:Array = clock.timer_errors(node)
				if not issues.is_empty(): return _fail(str(issues.front()))
				clock.start(id,node)
				status = "waiting"
				changed.emit()
				return true
			"对话","演出":
				_request_id += 1
				pending = node.duplicate(true)
				pending.request_id = _request_id
				status = "external" if node.get("external",false) else "waiting"
				_pause_node(true)
				changed.emit()
				if status=="external": external_requested.emit(pending.duplicate(true))
				return true
			"选择":
				choices = []
				for edge in _edges(id):
					if not edge.has("condition") or evaluate(edge.condition,node)=="true":
						choices.append(edge)
				if choices.is_empty(): return _fail("没有可用选项 "+id)
				status = "choice"
				_pause_node(true)
				changed.emit()
				return true
			"条件":
				port = evaluate(node.get("condition",{}),node)
				for missing in unknowns:
					_log("%s · %s · %s" % ["必需" if missing.required else "可选",missing.key,missing.reason])
				_log("结果 · "+port)
				if port=="unknown":
					port = _unknown_port(node)
					if port=="wait":
						status = "waiting"
						_log("等待条件重判")
						changed.emit()
						return true
		if not _finish_node(node): return false
		if kind=="结局": return _finish_graph()
		var edge := _edge(id,port)
		if edge.is_empty():
			if kind=="条件": return _fail("未连接条件出口 "+port)
			return _finish_graph()
		id = edge.get("to","")
	return _fail("连续执行超过 %d 步，请检查无等待的循环" % MAX_STEPS)

func backend() -> String:
	return "cpp" if _graph else "gdscript"

func _edges(id:String) -> Array:
	return _graph.edges(id) if _graph else _outgoing.get(id,[])

func _edge(id:String, port:String) -> Dictionary:
	if _graph: return _graph.edge(id,port)
	for edge in _edges(id):
		if edge.get("port","next")==port: return edge
	return {}

func _finish_graph() -> bool:
	status = "finished"
	_log("流程结束")
	changed.emit()
	return true

func _continue(port:String="next", selected:Dictionary={}) -> bool:
	var node:Dictionary = nodes[current]
	status = "running"
	_pause_node(false)
	choices = []
	pending = {}
	if port!="failed" and not _finish_node(node): return false
	var edge := selected if not selected.is_empty() else _edge(current,port)
	if edge.is_empty():
		if port=="failed": return _fail("外部执行失败 "+current)
		return _finish_graph()
	return _walk(edge.get("to",""))

func choose(index:int) -> bool:
	if clock.frozen or status!="choice" or index<0 or index>=choices.size(): return false
	var edge:Dictionary = choices[index]
	_log("选择 · "+str(edge.get("label",edge.get("id",""))))
	context["choice"] = edge.get("id","")
	return _continue("choice",edge)

func advance() -> bool:
	if status!="waiting" or pending.is_empty(): return false
	return ack()

func ack(success:bool=true,request_id:int=-1) -> bool:
	if clock.frozen or status not in ["external","waiting"] or pending.is_empty(): return false
	if request_id!=-1 and request_id!=pending.get("request_id"): return false
	_log("演出或对话"+("完成" if success else "失败"))
	return _continue("next" if success else "failed")

func _finish_node(node:Dictionary) -> bool:
	# An explicit graph reference waits for the background event's receipt.
	# Its action batch has already run, including when observed out of order.
	if node.get("kind")=="事件" and node.get("ambient",false): return true
	var reward:bool = node.get("kind")=="奖励"
	var token:String = node.get("reward_id",node.id)
	if reward and rewards.has(token):
		_log("奖励已领取 · "+token)
		completed[node.id] = true
		return true
	var actions:Array = node.get("actions",[]).duplicate(true)
	if node.get("kind") in ["状态","线索"] and node.get("key","")!="":
		actions.push_front({"op":"set","key":node.key,"value":node.get("value",true)})
	if reward and node.get("item","")!="":
		actions.append({"op":"item","key":node.item,"value":node.get("amount",1)})
	if reward: rewards[token] = true
	if not actions.is_empty() and not _apply_actions(node,actions):
		if reward: rewards.erase(token)
		return false
	completed[node.id] = true
	match node.get("kind"):
		"对话": _lifecycle("dialogue.end",{"scope_id":node.id})
		"演出": _lifecycle("cinematic.end",{"scope_id":node.id})
		"事件": _lifecycle("event.end",{"scope_id":node.id})
	return true

## Commit a node's effects together. The host receives no partial inventory or
## signal notifications on an invalid transition.
func _apply_actions(node:Dictionary, actions:Array, ambient:bool=false) -> bool:
	var before := _state_snapshot()
	var outputs:Array = []
	for action in actions:
		var op:String = action.get("op","set")
		var key:Variant = resolve(action.get("key",""))
		var value:Variant = resolve(action.get("value",true))
		var ok:bool = key is String and not key.is_empty() and value!=null
		if ok:
			match op:
				"set","add","toggle","union","max","min":
					ok = _write_state(key,value,node,op)
				"item":
					ok = _number(value) and int(value)==value and items.get(key,0)+value>=0
					if ok:
						items[key] = int(items.get(key,0))+int(value)
						outputs.append({"op":op,"key":key,"value":value,"actor":node.id})
				"signal":
					outputs.append({"op":op,"key":key,"value":value,"actor":node.id})
				_: ok = false
		if not ok:
			_restore_state(before,false)
			if ambient:
				_log("世界事件动作已回滚 · %s · %s · %s" % [node.id,op,key])
				return false
			return _fail("动作未提交 · %s · %s" % [op,key])
	_check_continuous()
	for packet in outputs:
		var emitted:String = packet.key if packet.op=="signal" else "item.received"
		var body:Dictionary = packet.value if packet.value is Dictionary else {"value":packet.value}
		if packet.op=="item":
			if packet.value<=0: continue
			body = {"item":packet.key,"amount":packet.value}
		if not _lifecycle(emitted,body):
			_restore_state(before,false)
			if ambient:
				_log("世界事件状态提交失败 · "+node.id)
				return false
			return _fail("动作的状态提交失败 · "+emitted)
	if ambient and not _lifecycle("event.end",{"scope_id":node.id}):
		_restore_state(before,false)
		_log("世界事件结束时提交失败 · "+node.id)
		return false
	for packet in outputs:
		if packet.op=="signal":
			var body:Dictionary = packet.value if packet.value is Dictionary else {"value":packet.value}
			_observe(packet.key,body)
		elif packet.op=="item" and packet.value>0:
			_observe("item.received",{"item":packet.key,"amount":packet.value})
		_log("动作 · %s %s × %s" % [packet.op,packet.key,packet.value])
		effect_requested.emit(packet.duplicate(true))
	if not ambient: _drain_ambient()
	return true

func _event_left(node:Dictionary) -> int:
	if node.get("ambient",false):
		if node.get("ambient_once",false) and ambient_runs.has(node.id): return 0
		if int(ambient_runs.get(node.id,0))>int(_consumed.get(node.id,0)): return 0
		return ambient_remaining(node.id)
	return maxi(0,maxi(1,int(node.get("count",1)))-int(observed.get(node.id,0))+int(_consumed.get(node.id,0)))

func remaining_events() -> int:
	var node:Dictionary = nodes.get(current,{})
	return _event_left(node) if node.get("kind")=="事件" else 0

func _observe(event:String,payload:Dictionary) -> void:
	var candidates:Array = _graph.matching(event,payload,context) if _graph else _listeners.get(event,[])
	for candidate in candidates:
		var node:Dictionary = nodes[candidate] if _graph else candidate
		if node.get("ambient",false):
			if _ambient_path.has(node.id): continue
			if node.get("ambient_once",false) and ambient_runs.has(node.id): continue
		if not _graph:
			var matches := true
			for key in node.get("filter",{}):
				var expected:Variant = resolve(node.filter[key])
				var actual:Variant = payload.get(key)
				var compatible:bool = typeof(expected)==typeof(actual) or (_number(expected) and _number(actual))
				if expected==null or not compatible or actual!=expected:
					matches = false
					break
			if not matches: continue
		observed[node.id] = observed.get(node.id,0)+1
		if node.get("ambient",false):
			if int(observed[node.id]) % maxi(1,int(node.get("count",1))) == 0:
				_ambient_queue.append({"id":node.id,"payload":payload.duplicate(true),"path":_ambient_path+[node.id]})
			continue
		_payloads[node.id] = payload.duplicate(true)

func ambient_remaining(id:String) -> int:
	var node:Dictionary = nodes.get(id,{})
	if not node.get("ambient",false) or (node.get("ambient_once",false) and ambient_runs.has(id)): return 0
	var threshold := maxi(1,int(node.get("count",1)))
	return threshold - int(observed.get(id,0)) % threshold

## Breadth-first deliveries keep sibling events in catalog order. A causal
## path never visits an ambient event twice. Independent roots may retry it.
func _drain_ambient() -> void:
	if _draining_ambient or _ambient_queue.is_empty(): return
	_draining_ambient = true
	var previous := context.duplicate()
	var steps := 0
	while not _ambient_queue.is_empty():
		if steps>=MAX_STEPS:
			_log("世界事件连锁过长，已停止本次分发")
			_ambient_queue.clear()
			break
		steps += 1
		var delivery:Dictionary = _ambient_queue.pop_front()
		var node:Dictionary = nodes[delivery.id]
		if node.get("ambient_once",false) and ambient_runs.has(node.id): continue
		_ambient_path = delivery.path
		context["event"] = node.get("event","story.signal")
		context["payload"] = delivery.payload
		_switch_owners()
		if not _apply_actions(node,node.get("actions",[]),true): continue
		ambient_runs[node.id] = int(ambient_runs.get(node.id,0))+1
		completed[node.id] = true
		_payloads[node.id] = delivery.payload
		_log("世界事件 · %s · 第 %d 次" % [node.get("name",node.id),ambient_runs[node.id]])
	context = previous
	_switch_owners()
	_ambient_path = []
	_draining_ambient = false

func _consume(node:Dictionary) -> void:
	_consumed[node.id] = ambient_runs.get(node.id,0) if node.get("ambient",false) else observed.get(node.id,0)
	context["payload"] = _payloads.get(node.id,{})
	context["event"] = node.get("event","story.signal")
	_switch_owners()

func begin_run() -> bool:
	return fire("run.start")

func end_run(success:bool) -> bool:
	return fire("run.success" if success else "run.failed")

func fire(event:String,payload:Dictionary={}) -> bool:
	if event.is_empty() or clock.frozen: return false
	var token:String = str(payload.get("event_id",""))
	if token!="" and _seen.has(token): return false
	context["event"] = event
	context["payload"] = payload.duplicate(true)
	_switch_owners()
	if not _lifecycle(event,payload):
		changed.emit()
		return false
	if token!="": _seen[token] = true
	if event in ["run.start","run.failed","run.success"]:
		for id in observed.keys():
			var default_life := "存档永久" if nodes[id].get("ambient",false) or nodes[id].get("event","").begins_with("run.") else "单次出击"
			if nodes[id].get("life",default_life) in RUN_LIVES:
				observed.erase(id)
				if nodes[id].get("ambient",false):
					_consumed[id] = ambient_runs.get(id,0)
				else:
					_consumed.erase(id)
					_payloads.erase(id)
	_sequence += 1
	_log("事件 · "+event)
	_observe(event,payload)
	if _draining_ambient: return true
	_drain_ambient()
	if _waiting_condition(): return recheck()
	if event=="run.failed" and status=="waiting" and nodes[current].get("event")=="run.success" and not _edge(current,"failed").is_empty():
		return _continue("failed")
	if status=="waiting" and nodes[current].get("kind")=="事件" and remaining_events()==0:
		_consume(nodes[current])
		return _continue()
	changed.emit()
	return true

func tick(delta:float) -> bool:
	if not is_finite(delta) or delta<=0 or clock.frozen: return false
	var expired:Array = clock.tick(delta)
	_elapsed = clock.elapsed.get("世界日历",0.0)
	var prior := _dirty.size()
	_check_continuous()
	for id in expired:
		if id.begins_with(TIMER_PREFIX): _expire_timer(id)
	if prior!=_dirty.size() and _waiting_condition(): return recheck()
	if status=="waiting" and expired.has(current):
		_log("计时结束 · "+current)
		return _continue()
	if not expired.is_empty(): changed.emit()
	return true

func snapshot() -> Dictionary:
	var snap := _state_snapshot()
	snap.merge({"version":1,"entry":_entry,"current":current,"status":status,"choices":choices,
		"pending":pending,"history":history,"unknowns":unknowns,"rewards":rewards,
		"observed":observed,"ambient_runs":ambient_runs,"consumed":_consumed,"payloads":_payloads,"request_id":_request_id,
		"seen":_seen,"sequence":_sequence}.duplicate(true))
	return snap

func restore(snap:Dictionary,freeze:bool=false) -> bool:
	if snap.get("version")!=1 or snap.get("status") not in ["idle","waiting","choice","external","finished","error"]: return false
	if snap.get("current","")!="" and not nodes.has(snap.current): return false
	for key in ["clock","states","items","completed","context","uses","dirty","pending","rewards","observed","consumed","payloads","seen"]:
		if not snap.get(key) is Dictionary: return false
	if not clock.valid_snapshot(snap.clock) or not snap.get("inactive",{}) is Dictionary: return false
	for key in snap.get("inactive",{}):
		if not _definitions.has(key) or not snap.inactive[key] is Dictionary: return false
		for slot in snap.inactive[key].values():
			if not slot is Dictionary or not slot.has("value") or not _number(slot.get("uses")): return false
	for key in ["choices","unknowns","history"]:
		if not snap.get(key) is Array: return false
	for key in ["entry","current"]:
		if not snap.get(key) is String: return false
	for key in ["request_id","sequence","elapsed","run_number"]:
		if not _number(snap.get(key)) or snap[key]<0: return false
	if not snap.get("in_run") is bool: return false
	if snap.status in ["waiting","choice","external","finished"] and not nodes.has(snap.current): return false
	var current_kind:String = nodes.get(snap.current,{}).get("kind","")
	if snap.status=="choice" and (current_kind!="选择" or snap.choices.is_empty()): return false
	if snap.status=="waiting" and current_kind=="计时" and not snap.clock.timers.has(snap.current): return false
	if snap.status=="external" or (snap.status=="waiting" and current_kind in ["对话","演出"]):
		if current_kind not in ["对话","演出"] or snap.pending.get("id")!=snap.current: return false
		if not _number(snap.pending.get("request_id")) or snap.pending.request_id!=snap.request_id: return false
		if int(snap.pending.request_id)!=snap.pending.request_id:return false
		if (snap.status=="external")!=nodes[snap.current].get("external",false):return false
		if snap.status=="external" and not Lib.valid_external_pending(nodes[snap.current],snap.pending):return false
	for entry in snap.history:
		if not entry is String: return false
	for entry in snap.unknowns:
		if not entry is Dictionary or not entry.has_all(["key","reason","code","required","actor"]): return false
	for count in snap.items.values():
		if not _number(count) or count<0 or int(count)!=count: return false
	for key in snap.states:
		if not _definitions.has(key): return false
	for key in snap.dirty:
		if not _definitions.has(key): return false
	for key in snap.uses:
		if not _definitions.has(key) or not _number(snap.uses[key]) or snap.uses[key]<1: return false
	for key in snap.consumed:
		if not nodes.has(key) or not _number(snap.consumed[key]) or snap.consumed[key]<0: return false
	for key in snap.observed:
		if not nodes.has(key) or not _number(snap.observed[key]) or snap.observed[key]<0: return false
	if not snap.get("ambient_runs",{}) is Dictionary: return false
	for key in snap.get("ambient_runs",{}):
		var count:Variant = snap.ambient_runs[key]
		if not nodes.get(key,{}).get("ambient",false) or not _number(count) or count<=0 or int(count)!=count: return false
	for edge in snap.choices:
		if not edge is Dictionary or not nodes.has(edge.get("to")) or edge.get("from")!=snap.current: return false
		if not _edges(snap.current).any(func(e):return e.get("id")==edge.get("id") and e.get("to")==edge.to): return false
	_restore_state(snap,freeze)
	current = snap.current
	status = snap.status
	choices = snap.choices.duplicate(true)
	pending = snap.pending.duplicate(true)
	history = snap.history.duplicate(true)
	unknowns = snap.unknowns.duplicate(true)
	rewards = snap.rewards.duplicate(true)
	observed = snap.observed.duplicate(true)
	ambient_runs = snap.get("ambient_runs",{}).duplicate()
	_consumed = snap.consumed.duplicate(true)
	_payloads = snap.payloads.duplicate(true)
	_entry = snap.entry
	_request_id = int(snap.request_id)
	if pending.has("request_id"): pending.request_id = _request_id
	_sequence = int(snap.sequence)
	_seen = snap.seen.duplicate()
	changed.emit()
	return true
