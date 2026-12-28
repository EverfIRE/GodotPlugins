@tool
extends RefCounted
## Feed packets from AbilityAPI.cue_packets(). Call advance(seconds) from the host's clock.
## Release an interrupted cast with cancel(instance). Each receiver owns its visual nodes.
signal dispatched(packet: Dictionary)

const Rules = preload("ability_rules.gd")
const Tags = preload("gameplay_tags.gd")
var _handlers := {}
# Keep a single sorted timestamp per frame of work. A cast can cancel only its own
# tickets without filtering every other actor's timers.
var _times: Array[float] = []
var _buckets := {}
var _waiting := {}
var _ticket := 0
var _active := {}
var _clock := 0.0
var _sequence := 0

func bind_channel(channel: String, handler: Callable, branch := "GameplayCue") -> bool:
	if not Rules.CHANNELS.has(channel) or not handler.is_valid(): return false
	if not Tags.valid(branch) or not Tags.matches(branch,"GameplayCue"): return false
	_handlers[channel + ":" + branch] = handler
	return true

func unbind_channel(channel: String, branch := "GameplayCue") -> void:
	_handlers.erase(channel + ":" + branch)

func _send(packet: Dictionary) -> void:
	var key: String = packet.key
	while not _handlers.is_empty() and not key.is_empty():
		var handler: Callable = _handlers.get(packet.channel + ":" + key,Callable())
		if handler.is_valid():
			handler.call(packet.duplicate(true))
			break
		key = Tags.parent(key)
	if dispatched.has_connections(): dispatched.emit(packet.duplicate(true))

func enqueue(packets: Array, instance: String) -> bool:
	if instance.is_empty(): return false
	for packet in packets:
		if not packet is Dictionary or not Rules.LIFECYCLE.has(packet.get("event")): return false
		if not Tags.valid(packet.get("key")) or not packet.key.begins_with("GameplayCue."): return false
		if not Rules.CHANNELS.has(packet.get("channel")) or not Rules._number(packet.get("offset")): return false
		if packet.offset < 0 or not packet.has("index"): return false
	_sequence += 1
	for source in packets:
		var packet: Dictionary = source.duplicate(true)
		packet.instance = instance
		packet.handle = "%d/%s" % [_sequence,packet.index]
		var time:float=_clock+packet.offset
		if not _buckets.has(time):
			_buckets[time]={"jobs":[],"head":0,"live":0}
			_times.insert(_times.bsearch(-time),-time)
		var bucket:Dictionary=_buckets[time]
		_ticket+=1
		var job:={"time":time,"packet":packet,"ticket":_ticket}
		bucket.jobs.append(job)
		bucket.live+=1
		if not _waiting.has(instance):_waiting[instance]={}
		_waiting[instance][_ticket]=job
	advance(0.0)
	return true

func advance(delta: float) -> void:
	if delta < 0 or not is_finite(delta): return
	_clock += delta
	while not _times.is_empty() and -_times.back() <= _clock:
		var time:float=-_times.back()
		var bucket:Dictionary=_buckets[time]
		var job:Dictionary=bucket.jobs[bucket.head]
		bucket.head+=1
		if job.is_empty():continue
		var packet:Dictionary=job.packet
		var cast:String=packet.instance
		_waiting[cast].erase(job.ticket)
		if _waiting[cast].is_empty():_waiting.erase(cast)
		bucket.live-=1
		if bucket.live==0:
			_buckets.erase(time)
			_times.pop_back()
		job.clear()
		match packet.event:
			"OnActive","WhileActive":
				if not _active.has(cast):_active[cast]={}
				_active[cast][packet.handle]=packet
			"Removed":
				if _active.has(cast):
					_active[cast].erase(packet.handle)
					if _active[cast].is_empty():_active.erase(cast)
		_send(packet)

func cancel(instance: String) -> void:
	if _waiting.has(instance):
		for job in _waiting[instance].values():
			var bucket:Dictionary=_buckets[job.time]
			bucket.live-=1
			if bucket.live==0:
				_times.remove_at(_times.bsearch(-job.time))
				_buckets.erase(job.time)
			job.clear()
		_waiting.erase(instance)
	if not _active.has(instance):return
	var playing:Dictionary=_active[instance]
	_active.erase(instance)
	for packet in playing.values():
		packet.event="Removed"
		_send(packet)
