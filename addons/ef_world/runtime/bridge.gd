@tool
extends Node
## A level can own this bridge, or the game can rebind one bridge between maps.
## The host advances the engine once per online frame via tick().
signal external_requested(packet:Dictionary)
signal external_changed
signal effect_requested(packet:Dictionary)
signal changed

const Requests=preload("external_requests.gd")
const SINGLE="@story"
var _requests:=Requests.new()
var _managed:=false
var engine
var _connections:Array = []
var _sources:Array = []

func _init():
	_requests.requested.connect(external_requested.emit)
	_requests.changed.connect(external_changed.emit)

func setup(runtime):
	_disconnect(_connections)
	_requests.clear(engine!=null)
	engine = runtime
	_managed=is_instance_valid(engine) and engine.has_method("external_info")
	if is_instance_valid(engine):
		_bind(_connections,engine,&"effect_requested",effect_requested.emit)
		if _managed:
			# A campaign already owns its deliveries and its transactional clock.
			_bind(_connections,engine,&"changed",changed.emit)
			_bind(_connections,engine,&"external_requested",external_requested.emit)
			_bind(_connections,engine,&"external_changed",external_changed.emit)
		else:
			_bind(_connections,engine,&"changed",_sync)
			_bind(_connections,engine,&"external_requested",_offered)
			if engine.status=="external":_offered(engine.pending)
	return self

func _sync():
	if engine.status!="external":_requests.forget(SINGLE)
	else:
		# Restore emits changed without re-emitting the original request.
		# Defer until _walk has delivered its own notification.
		_resume.call_deferred()
	changed.emit()

func _resume():
	if not _managed and is_instance_valid(engine) and engine.status=="external":
		_offered(engine.pending)

func _offered(packet:Dictionary):
	if engine.status=="external" and not engine.clock.frozen:
		_requests.focus(engine.run_number,SINGLE,packet,_receive)

func _receive(_task:String,node:String,request:int,run:int,success:bool)->bool:
	return is_instance_valid(engine) and not _managed and engine.run_number==run and engine.current==node and engine.status=="external" and engine.ack(success,request)

func register_handler(id:String,callback:Callable)->bool:
	return engine.register_handler(id,callback) if _managed else _requests.register_handler(id,callback)

func unregister_handler(id:String,callback:=Callable())->bool:
	return engine.unregister_handler(id,callback) if _managed else _requests.unregister_handler(id,callback)

func external_info()->Dictionary:
	if not is_instance_valid(engine):return {}
	return engine.external_info() if _managed else _requests.info(engine.pending)

func retry_external(token:String)->bool:
	return engine.retry_external(token) if _managed else _requests.retry(token)

func cancel_external(token:String)->bool:
	return engine.cancel_external(token) if _managed else _requests.cancel(token)

func _bind(list:Array, object:Object, event:StringName, callback:Callable) -> void:
	if not is_instance_valid(object) or not object.has_signal(event): return
	if object.is_connected(event,callback): return
	if object.connect(event,callback)==OK: list.append([weakref(object),event,callback])

func _disconnect(list:Array) -> void:
	for entry in list:
		var obj:Object = entry[0].get_ref()
		if is_instance_valid(obj) and obj.is_connected(entry[1],entry[2]):
			obj.disconnect(entry[1],entry[2])
	list.clear()

func bind_level(level:Node) -> bool:
	_disconnect(_sources)
	if not is_instance_valid(level): return false
	var arena := level.get_node_or_null("Arena")
	var player := level.get_node_or_null("Player")
	var searches := level.get_node_or_null("District/MapSearch")
	if not searches: searches = level.get_node_or_null("MapSearch")
	_bind(_sources,searches,&"searched",_searched)
	_bind(_sources,arena,&"enemy_defeated",_defeated)
	_bind(_sources,arena,&"encounter_reset",_reset)
	_bind(_sources,player,&"respawned",_respawned)
	return not _sources.is_empty()

func unbind_level() -> void:
	_disconnect(_sources)

func _searched(site_id:String, contents:Array) -> void:
	fire("search.completed",{"site_id":site_id,"contents":contents})

func _defeated(enemy:Node) -> void:
	if not is_instance_valid(enemy) or enemy.get("dummy")==true: return
	# Capture semantic data while the defeated node still exists.
	fire("enemy.defeated",{"kind":str(enemy.get("kind")),"boss":enemy.get("is_boss")==true})

func _reset() -> void:
	fire("encounter.reset")

func _respawned() -> void:
	fire("player.respawned")

func fire(event:String,payload:Dictionary={}) -> bool:
	return is_instance_valid(engine) and engine.fire(event,payload)

func ack(success:bool=true,request_id:int=-1) -> bool:
	return is_instance_valid(engine) and engine.ack(success,request_id)

func tick(delta:float) -> bool:
	if not _managed and is_instance_valid(engine) and engine.status=="external" and not engine.clock.frozen:
		if not _requests.has_focus():_offered(engine.pending)
		if engine.status=="external" and _requests.advance(engine.pending,delta,engine.clock.contexts):
			if not engine.ack(false,engine.pending.request_id):return false
	return is_instance_valid(engine) and engine.tick(delta)

func _exit_tree() -> void:
	unbind_level()
	setup(null)
