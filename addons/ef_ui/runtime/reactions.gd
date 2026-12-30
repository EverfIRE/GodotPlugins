@tool
extends RefCounted
## A response is an ordered list of declarative UI actions. This module
## subscribes only to the extra input signals required by each widget.
const LIMIT:=32
const EFFECTS:={"show":"显示","hide":"隐藏","toggle":"切换显隐","enable":"启用","disable":"禁用","play":"播放动效","emit":"发送动作"}
const EVENTS:={"click":"点击","checked":"勾选","unchecked":"取消勾选","change":"数值变化","submit":"提交文本","hover":"指针进入","leave":"指针离开"}
const WIRES:={"hover":&"mouse_entered","leave":&"mouse_exited","submit":&"text_submitted"}
const META:=&"_ef_ui_reactions"

var suspended:=false
var _running:=false

static func triggers(kind:String)->Dictionary:
	var result:={}
	match kind:
		"button":result.click=EVENTS.click
		"check":
			result.checked=EVENTS.checked
			result.unchecked=EVENTS.unchecked
			result.click=EVENTS.click
		"input":
			result.submit=EVENTS.submit
			result.change="输入变化"
		"slider":result.change=EVENTS.change
		_:return {}
	result.hover=EVENTS.hover
	result.leave=EVENTS.leave
	return result

static func conditions(kind:String,event:String)->Dictionary:
	var result:={"":"始终执行"}
	if kind=="input" and event in ["change","submit"]:
		result.merge({"empty":"文本为空","filled":"文本非空","text":"文本等于"})
	if kind=="slider" and event=="change":
		result.merge({"gte":"数值不小于","lt":"数值小于","eq":"数值等于"})
	return result

static func accepts(effect:String,row:Variant)->bool:
	if not row is Dictionary or not row.has("kind"):return false
	if effect in ["enable","disable"]:return row.kind in ["button","check"]
	return true

static func valid(page:Dictionary,id:String,standalone:bool)->bool:
	var row:Dictionary=page[id]
	if not row.has("reactions"):return true
	var list:Variant=row.reactions
	if not list is Array or list.size()>LIMIT:return false
	if list.is_empty():return true
	if not standalone or not row.get("kind") is String:return false
	var events:=triggers(row.kind)
	for item in list:
		if not item is Dictionary or not events.has(item.get("on")) or not EFFECTS.has(item.get("effect")):return false
		if item.effect=="emit":
			var action:Variant=item.get("action")
			if item.has("target") or not action is String or action.length()>80 or action.strip_edges().is_empty():return false
		elif item.has("action") or not item.get("target") is String or not accepts(item.effect,page.get(item.target)):return false
		var condition:Variant=item.get("when","")
		if not conditions(row.kind,item.on).has(condition):return false
		var arg:Variant=item.get("arg")
		match condition:
			"gte","lt","eq":
				if typeof(arg) not in [TYPE_INT,TYPE_FLOAT] or not is_finite(arg) or arg<0 or arg>100:return false
			"text":
				if not arg is String or arg.length()>128:return false
			_:
				if item.has("arg"):return false
	return true

func wire(host,id:String,node:Control)->void:
	var events:={}
	for item in host._model[id].get("reactions",[]):
		if WIRES.has(item.on):events[item.on]=true
	var listeners:Dictionary=node.get_meta(META,{})
	if listeners.size()==events.size() and listeners.has_all(events.keys()):return
	unwire(node)
	if events.is_empty():return
	var owner:=weakref(host)
	var callbacks:={}
	for event in events:
		var callback:=_relay.bind(owner,id,event)
		if event=="submit":callback=callback.unbind(1)
		node.connect(WIRES[event],callback)
		callbacks[event]=callback
	node.set_meta(META,callbacks)

func unwire(node:Control)->void:
	if not node.has_meta(META):return
	var callbacks:Dictionary=node.get_meta(META)
	for event in callbacks:
		if node.is_connected(WIRES[event],callbacks[event]):node.disconnect(WIRES[event],callbacks[event])
	node.remove_meta(META)

func _relay(owner:WeakRef,id:String,event:String)->void:
	var host=owner.get_ref()
	if host:dispatch(host,id,event)

func _matches(item:Dictionary,value:Variant)->bool:
	match item.get("when",""):
		"gte":return value>=item.arg
		"lt":return value<item.arg
		"eq":return is_equal_approx(value,item.arg)
		"empty":return value.is_empty()
		"filled":return not value.is_empty()
		"text":return value==item.arg
	return true

func dispatch(host,id:String,event:String)->void:
	if suspended or _running or host.designing or not host._model.has(id):return
	var row:Dictionary=host._model[id]
	if not row.has("reactions"):return
	var node:Control=host.nodes.get(id)
	if not is_instance_valid(node) or not node.is_visible_in_tree():return
	var value:Variant
	if node is HSlider:value=node.value
	elif node is LineEdit:value=node.text
	_running=true
	for item in row.reactions:
		if item.on!=event or not _matches(item,value):continue
		if item.effect=="emit":host.requested.emit(item.action)
		else:host.apply_link(item)
		# A handler can open a new layout. Never replay remaining actions
		# against a different widget that happens to have the same ID.
		if not is_same(row,host._model.get(id)) or not is_instance_valid(node) or node.is_queued_for_deletion():break
	_running=false
