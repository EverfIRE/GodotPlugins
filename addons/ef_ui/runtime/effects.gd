@tool
extends RefCounted
## Named tracks are inert data until called. Existing default tracks are reused
## and components with only named tracks allocate no player while idle.
const Motion:=preload("motion.gd")
const ACTIVE:=Motion.ACTIVE
const LIMIT:=32
const NAME_MAX:=40

static func valid(data:Variant)->bool:
	if not data is Dictionary or data.size()>LIMIT:return false
	for id in data:
		if not id is String or id.strip_edges().is_empty() or id.length()>64:return false
		var entry:Variant=data[id]
		if not entry is Dictionary or not entry.get("name") is String:return false
		if entry.name.strip_edges().is_empty() or entry.name.length()>NAME_MAX:return false
		if not Motion.valid(entry.get("motion")) or entry.motion.is_empty():return false
	return true

static func unique_name(bank:Dictionary,title:String)->String:
	var occupied:={}
	for row in bank.values():occupied[row.name]=true
	var label:=title.left(NAME_MAX)
	var index:=2
	while occupied.has(label):
		var suffix:=" %d"%index
		label=title.left(NAME_MAX-suffix.length())+suffix
		index+=1
	return label

## Used by both the timeline and event editor. Only the ID is serialized into
## references, so a rename or reorder never invalidates other components.
static func create(bank:Dictionary,title:String,track:Dictionary)->String:
	title=title.strip_edges()
	if bank.size()>=LIMIT or title.is_empty() or track.is_empty() or not Motion.valid(track):return ""
	var n:=1
	while bank.has("fx_%d"%n):n+=1
	var id:="fx_%d"%n
	var motion:=track.duplicate(true)
	motion.trigger="manual"
	bank[id]={"name":unique_name(bank,title),"motion":motion}
	return id

static func _player(node:Control)->Motion:
	if node.has_meta(ACTIVE):return node.get_meta(ACTIVE)
	if node.has_meta(Motion.OWNER):return node.get_meta(Motion.OWNER)
	return Motion.new(node,true,true)

static func play(node:Control,row:Dictionary,effect:String)->bool:
	if not is_instance_valid(node) or not node.is_visible_in_tree():return false
	if effect=="":
		if not node.has_meta(Motion.OWNER):return false
		var primary:Motion=node.get_meta(Motion.OWNER)
		primary.play()
		return true
	var tracks:Variant=row.get("effects")
	if not tracks is Dictionary:return false
	var item:Variant=tracks.get(effect)
	if not item is Dictionary or not item.get("motion") is Dictionary or item.motion.is_empty():return false
	_player(node).activate(effect,item.motion,true)
	return true

static func preview(node:Control,id:String,track:Dictionary)->Motion:
	var player:=_player(node)
	player.activate(id,track,false)
	return player

static func stop(node:Control)->void:
	if not is_instance_valid(node):return
	if node.has_meta(ACTIVE):node.get_meta(ACTIVE).stop()
	elif node.has_meta(Motion.OWNER):node.get_meta(Motion.OWNER).stop()

## A relayout can occur mid-effect, for example when a HUD follows its actor.
## Capture the new base pose only once, then resample at the existing time.
static func prepare(node:Control,row:Dictionary)->void:
	var player:Motion=node.get_meta(ACTIVE)
	var track:Variant=row.get("effects",{}).get(player.effect_id,{}).get("motion")
	if player.transient!=row.get("motion",{}).is_empty() or (not is_same(track,player.override_track) and track!=player.override_track):player.stop()
	elif player.transient:player.prepare()

static func resume(node:Control)->void:
	var player:Motion=node.get_meta(ACTIVE)
	# Persistent players rebase when the owner binds its default motion.
	if player.transient:player.rebase()
