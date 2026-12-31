@tool
extends RefCounted
## Delivery lives outside the graph. The owner supplies the committed cursor,
## and decides how to atomically store the outcome. Never retain a scene node
## in the serialized request or a strong reference to the submitting session.
const Lib=preload("library.gd")
signal changed
signal requested(packet:Dictionary)

# Compatibility for platforms without the GDExtension. See test_receipt_gate.
class ScriptGate:
	var sequence:=0
	var active:=0
	var consumed:=false
	func identity(run:int,task:String,node:String,request:int)->String:
		return "%d/%d/%d:%s%s"%[run,request,task.length(),task,node]
	func claim()->int:
		if consumed or active!=0:return 0
		sequence+=1
		active=sequence
		return active
	func withdraw():active=0
	func take(lease:int,result:String)->int:
		if consumed:return 0
		if lease==0:
			if result not in ["cancelled","timeout"]:return 0
		elif lease!=active or result not in ["success","failed","cancelled"]:return 0
		consumed=true
		active=0
		return 1 if result=="success" else -1
	func advance(remaining:float,delta:float,contexts:Dictionary)->float:
		if remaining<=0 or delta<=0 or not is_finite(delta):return remaining
		for key in ["游戏暂停","调试暂停","游戏失去焦点","场景加载"]:
			if contexts.has(key):return remaining
		return 0.0 if delta+1.e-9>=remaining else remaining-delta

var _handlers:={}
var _slots:={}
var _focus:=""
var _sending:=false
var _queued:=false
var can_submit:Callable

static func gate():
	return ClassDB.instantiate(&"EFWorldReceipt") if ClassDB.class_exists(&"EFWorldReceipt") else ScriptGate.new()

func register_handler(id:String,callback:Callable)->bool:
	if not Lib.valid_handler_id(id) or not callback.is_valid() or callback.get_argument_count()!=2:return false
	if _handlers.has(id):
		if _handlers[id].is_valid():return _handlers[id]==callback
		unregister_handler(id)
	_handlers[id]=callback
	if _focus!="" and _slots[_focus].handler_id==id:_dispatch()
	return true

func unregister_handler(id:String,callback:=Callable())->bool:
	if not _handlers.has(id) or (not callback.is_null() and _handlers[id]!=callback):return false
	_handlers.erase(id)
	for row in _slots.values():
		if row.handler_id==id:
			row.gate.withdraw()
			row.status="missing"
	if _focus!="" and _slots[_focus].handler_id==id:changed.emit()
	return true

func clear(clear_handlers:=false):
	_slots.clear()
	_focus=""
	if clear_handlers:_handlers.clear()

func forget(task:String):
	_slots.erase(task)
	if _focus==task:_focus=""

func focus(run:int,task:String,pending:Dictionary,submit:Callable):
	if pending.is_empty():
		_focus=""
		forget(task)
		return
	var slot:Dictionary=_slots.get(task,{})
	var switched:=_focus!=task
	_focus=task
	if not slot.is_empty() and slot.request_id==pending.request_id and slot.run_number==run and slot.node_id==pending.id:
		# A synchronous predecessor may have queued this delivery just
		# before the player switched tasks. Resume it when it regains focus.
		if slot.status=="waiting" or (slot.status=="missing" and _handlers.has(slot.handler_id)):_dispatch()
		elif switched:changed.emit()
		return
	var core=gate()
	var packet:=pending.duplicate(true)
	packet.task_id=task
	packet.node_id=pending.id
	packet.run_number=run
	packet.handler_id=Lib.handler_id(pending)
	packet.token=core.identity(run,task,pending.id,pending.request_id)
	_slots[task]={"gate":core,"packet":packet,"submit":submit,"status":"waiting",
		"request_id":pending.request_id,"run_number":run,"node_id":pending.id,
		"token":packet.token,"handler_id":packet.handler_id}
	requested.emit(packet.duplicate(true))
	if _slots.get(task,{}).get("token")==packet.token and _focus==task:_dispatch()

func info(pending:Dictionary)->Dictionary:
	if _focus=="" or pending.is_empty():return {}
	var row:Dictionary=_slots[_focus]
	if pending.get("request_id")!=row.request_id:return {}
	var timeout:=float(pending.get("timeout_seconds",0.0))
	return {"token":row.token,"handler_id":row.handler_id,"status":row.status,
		"remaining":float(pending.get("receipt_remaining",timeout)),"timeout_seconds":timeout}

func has_focus()->bool:return _focus!=""

func retry(token:String)->bool:
	if _focus=="":return false
	var row:Dictionary=_slots[_focus]
	if row.token!=token or row.status!="missing":return false
	return _dispatch()

func cancel(token:String)->bool:
	if _focus=="":return false
	return _finish("cancelled",_focus,token,0)

func _dispatch_later():
	_queued=false
	if _focus!="" and _slots[_focus].status=="waiting":_dispatch()

func _dispatch()->bool:
	if _focus=="":return false
	if can_submit.is_valid() and not can_submit.call():return false
	# An immediate response may enter a second external node before its
	# predecessor returns. Never grow the call stack along a chain of nodes.
	if _sending:
		if _slots[_focus].status=="missing" and _handlers.has(_slots[_focus].handler_id):
			_slots[_focus].status="waiting"
		if not _queued:
			_queued=true
			# Deferred calls drain in the same frame, including new calls
			# enqueued by handlers. Bound synchronous graph cycles to one
			# additional delivery per frame.
			var tree:=Engine.get_main_loop() as SceneTree
			if tree:tree.process_frame.connect(_dispatch_later,CONNECT_ONE_SHOT)
			else:_dispatch_later.call_deferred()
		return true
	var task:=_focus
	var row:Dictionary=_slots[task]
	var handler:Callable=_handlers.get(row.handler_id,Callable())
	if not handler.is_valid():
		row.status="missing"
		changed.emit()
		return false
	var lease:int=row.gate.claim()
	if lease==0:return false
	row.status="running"
	_sending=true
	var complete:=_reply.bind(weakref(self),task,row.token,lease,weakref(row.gate))
	handler.call(row.packet.duplicate(true),complete)
	_sending=false
	changed.emit()
	return true

static func _reply(result:Variant,owner:WeakRef,task:String,token:String,lease:int,gate_ref:WeakRef)->bool:
	var router=owner.get_ref()
	if router==null or not result is String:return false
	if gate_ref.get_ref()==null or router._slots.get(task,{}).get("gate")!=gate_ref.get_ref():return false
	return router._finish(result,task,token,lease)

func _finish(result:String,task:String,token:String,lease:int)->bool:
	var row:Dictionary=_slots.get(task,{})
	if row.is_empty() or row.token!=token or not row.submit.is_valid():return false
	if can_submit.is_valid() and not can_submit.call():return false
	if lease!=0 and not _handlers.get(row.handler_id,Callable()).is_valid():return false
	var decision:int=row.gate.take(lease,result)
	if decision==0:return false
	var accepted:bool=row.submit.call(task,row.node_id,row.request_id,row.run_number,decision>0)
	if accepted and _slots.get(task,{}).get("token")==token:forget(task)
	return accepted

## Only the foreground cursor has a running deadline. Its remaining duration
## is stored on that cursor, so task switches, rollback and restore agree.
func advance(pending:Dictionary,delta:float,contexts:Dictionary)->bool:
	if _focus=="":return false
	var row:Dictionary=_slots[_focus]
	if row.request_id!=pending.get("request_id"):return false
	if row.status=="running" and not _handlers.get(row.handler_id,Callable()).is_valid():
		unregister_handler(row.handler_id)
		if _focus=="" or _slots[_focus].token!=row.token:return false
	var limit:float=pending.get("timeout_seconds",0.0)
	if limit<=0:return false
	var before:float=pending.get("receipt_remaining",limit)
	var left:float=row.gate.advance(before,delta,contexts)
	if left==before:return false
	if left<=0:return true
	pending.receipt_remaining=left
	row.packet.receipt_remaining=left
	return false
