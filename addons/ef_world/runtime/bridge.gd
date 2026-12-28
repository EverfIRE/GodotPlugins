@tool
extends Node
## A level can own this bridge, or the game can rebind one bridge between maps.
## The host advances the engine once per online frame via tick().
signal external_requested(packet:Dictionary)
signal effect_requested(packet:Dictionary)
signal changed

var engine
var _connections:Array = []
var _sources:Array = []

func setup(runtime):
	_disconnect(_connections)
	engine = runtime
	if is_instance_valid(engine):
		_bind(_connections,engine,&"changed",changed.emit)
		_bind(_connections,engine,&"external_requested",external_requested.emit)
		_bind(_connections,engine,&"effect_requested",effect_requested.emit)
	return self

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
	return is_instance_valid(engine) and engine.tick(delta)

func _exit_tree() -> void:
	unbind_level()
	setup(null)
