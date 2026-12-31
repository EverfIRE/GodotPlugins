@tool
extends RefCounted
## Compiled page subscriptions. State edges are evaluated only on changed keys.
## The host owns every condition and action. A rule cannot call methods by name.
const Effects:=preload("effects.gd")
const LIMIT:=32
const GATE:=&"ef_ui_visibility"
const TRIGGERS:={"while":"状态跟随","start":"条件成立时","end":"条件结束时","event":"收到事件","press":"按下","release":"松开","click":"点击","hover":"移入","leave":"移出","focus":"获得焦点","blur":"失去焦点"}
const SIGNALS:={"press":"button_down","release":"button_up","click":"pressed","hover":"mouse_entered","leave":"mouse_exited","focus":"focus_entered","blur":"focus_exited"}
const ACTIONS:={"play":"播放动效","stop":"停止动效","show":"显示","hide":"隐藏","toggle":"切换显隐","visible":"跟随显隐","emit":"发送动作"}
const OPS:={"is":"为是","not":"为否","lt":"小于","lte":"不大于","gte":"不小于","gt":"大于","eq":"等于"}
const STATES:={"visible":"界面可见","busy":"忙碌中","enabled":"可用","selected":"已选中","loading":"加载中","value":"当前值","progress":"进度"}
const NUMBERS:=["value","progress"]
const PULSES:={"open":"打开","close":"关闭","success":"成功","error":"错误","notify":"新通知"}
var snapshot:Callable
var watched:={}
var _pulses:={}
var _locals:={}
var _keys:={}
var _connections:=[]
var _targets:={}
var _page:={}
var _values:={}
var _gates:={}
var _depth:=0
signal requested(action:String)

static func valid_key(key:Variant)->bool:
	return key is String and not key.strip_edges().is_empty() and key.length()<=64 and key==key.strip_edges()

static func validate(page:Dictionary,screen:String,slots:Dictionary,can_press:Callable,states:Dictionary,numbers:Array,pulses:Dictionary,generic:=false)->String:
	var keys:={}
	for id in page:
		var row:Dictionary=page[id]
		var slot:Variant=row.get("hotkey","")
		var button:bool=can_press.call(screen,id,row)
		if not slot is String:return "无效按键绑定 · "+id
		if slot!="":
			if not button or not slots.has(slot):return "无效按键绑定 · "+id
			if keys.has(slot):return "按键动作已绑定 · "+keys[slot]
			keys[slot]=id
		var events:Variant=row.get("events",[])
		if not events is Array or events.size()>LIMIT:return "事件列表无效 · "+id
		for rule in events:
			var problem:="事件规则无效 · "+str(id)
			if not rule is Dictionary or not TRIGGERS.has(rule.get("on")) or not ACTIONS.has(rule.get("effect")):return problem
			if rule.on in ["press","release","click"] and not button:return problem
			if (rule.on=="while")!=(rule.effect=="visible"):return problem
			if rule.on=="event":
				if not valid_key(rule.get("key")) or (not generic and not pulses.has(rule.key)):return problem
			elif not SIGNALS.has(rule.on):
				if not valid_key(rule.get("key")) or (not generic and not states.has(rule.key)):return problem
				var op:Variant=rule.get("op","is")
				if not OPS.has(op):return problem
				var numeric:bool=op not in ["is","not"]
				if (not generic or states.has(rule.key)) and numeric!=(rule.key in numbers):return problem
				if numeric and (typeof(rule.get("value")) not in [TYPE_FLOAT,TYPE_INT] or not is_finite(rule.value)):return problem
			var target:Variant=rule.get("target","")
			if not target is String or (target!="" and not page.has(target)):return problem
			if rule.effect=="play":
				var dest:Dictionary=page[id if target=="" else target]
				var fx:Variant=rule.get("fx","")
				if not fx is String or (dest.get("motion",{}).is_empty() if fx=="" else not dest.get("effects",{}).has(fx)):return "请选择有效动效 · "+id
			if rule.effect=="emit" and (not generic or not valid_key(rule.get("action"))):return problem
	return ""

# Visibility is an intersection. Host availability (e.g. valid player projection)
# and authored visibility remain authoritative while a condition changes.
static func place(node:Control,available:bool)->void:
	if node.has_meta(GATE):
		var gate:Dictionary=node.get_meta(GATE)
		gate.available=available
		node.visible=available and gate.enabled and gate.failed==0
	else:node.visible=available

func _gate(id:String)->Dictionary:
	if not _gates.has(id):
		var node:Control=_targets[id]
		_gates[id]={"available":node.visible,"enabled":true,"failed":0}
		node.set_meta(GATE,_gates[id])
	return _gates[id]

func clear()->void:
	for pair in _connections:
		var sig:Signal=pair[0]
		if not sig.is_null() and sig.is_connected(pair[1]):sig.disconnect(pair[1])
	for id in _gates:
		var node:Control=_targets.get(id)
		if is_instance_valid(node):
			node.remove_meta(GATE)
			node.visible=_gates[id].available
	_connections.clear()
	_gates.clear()
	_locals.clear()
	watched.clear()
	_values.clear()
	_pulses.clear()
	_keys.clear()
	_page={}
	_targets={}

func bind(page:Dictionary,targets:Dictionary,cache:Dictionary)->void:
	if is_same(_page,page) and _targets==targets:return
	clear()
	_page=page
	_targets=targets.duplicate()
	for id in page:
		if not targets.has(id):continue
		var row:Dictionary=page[id]
		if row.get("hotkey","")!="":_keys[row.hotkey]=id
		if not row.has("events"):continue
		for rule in row.events:
			var target:String=rule.get("target","")
			if target=="":target=id
			if not targets.has(target):continue
			var entry:={"rule":rule,"target":target,"matched":false}
			if rule.on=="event":_pulses.get_or_add(rule.key,[]).append(entry)
			elif SIGNALS.has(rule.on):
				var table:Dictionary=_locals.get_or_add(id,{})
				var node:Control=targets[id]
				if not table.has(rule.on) and node.has_signal(SIGNALS[rule.on]):
					var sig:=Signal(node,SIGNALS[rule.on])
					var callback:=local.bind(id,rule.on)
					sig.connect(callback)
					_connections.append([sig,callback])
				table.get_or_add(rule.on,[]).append(entry)
			else:
				var bucket:Array=watched.get_or_add(rule.key,[])
				if rule.on=="while":
					# Apply all gates before dispatching a transition on this key.
					bucket.push_front(entry)
					var gate:=_gate(target)
					gate.failed+=1
					place(targets[target],gate.available)
				else:bucket.append(entry)
	for key in watched:
		if snapshot.is_valid():update(key,snapshot.call(key))
		elif cache.has(key):update(key,cache[key])

func update(key:String,value:Variant)->void:
	if not watched.has(key):return
	var known:=_values.has(key)
	if known and is_same(_values[key],value):return
	_values[key]=value
	var page:=_page
	for entry in watched[key]:
		if not is_same(page,_page):break
		var rule:Dictionary=entry.rule
		var op:String=rule.get("op","is")
		var yes:=false
		if op in ["is","not"]:yes=value is bool and value==(op=="is")
		elif typeof(value) in [TYPE_INT,TYPE_FLOAT]:
			match op:
				"lt":yes=value<rule.value
				"lte":yes=value<=rule.value
				"gt":yes=value>rule.value
				"gte":yes=value>=rule.value
				"eq":yes=value==rule.value
		if yes==entry.matched:continue
		entry.matched=yes
		if rule.on=="while":
			var gate:Dictionary=_gates[entry.target]
			gate.failed+=-1 if yes else 1
			place(_targets[entry.target],gate.available)
		elif known and yes==(rule.on=="start"):_run(entry)

func pulse(key:String)->void:
	if _pulses.has(key):_dispatch(_pulses[key])

func local(id:String,trigger:String)->void:
	if _locals.has(id) and _locals[id].has(trigger):_dispatch(_locals[id][trigger])

func _dispatch(entries:Array)->void:
	var page:=_page
	for entry in entries:
		if not is_same(page,_page):break
		_run(entry)

func _run(entry:Dictionary)->void:
	var id:String=entry.target
	var rule:Dictionary=entry.rule
	var node:Control=_targets.get(id)
	if not is_instance_valid(node) or _depth>=8:return
	_depth+=1
	match rule.effect:
		"play":Effects.play(node,_page[id],rule.get("fx",""))
		"stop":Effects.stop(node)
		"show","hide","toggle":
			var gate:=_gate(id)
			gate.enabled=not gate.enabled if rule.effect=="toggle" else rule.effect=="show"
			place(node,gate.available)
		"emit":requested.emit(rule.action)
	_depth-=1

func activate(action:String)->bool:
	if not _keys.has(action):return false
	var node:BaseButton=_targets.get(_keys[action]) as BaseButton
	if not is_instance_valid(node) or node.disabled or not node.is_visible_in_tree():return false
	var page:=_page
	node.button_down.emit()
	if not is_same(page,_page) or not is_instance_valid(node):return true
	node.button_up.emit()
	if not is_same(page,_page) or not is_instance_valid(node) or node.disabled or not node.is_visible_in_tree():return true
	if node.toggle_mode:node.button_pressed=not node.button_pressed
	if is_same(page,_page) and is_instance_valid(node):node.pressed.emit()
	return true
