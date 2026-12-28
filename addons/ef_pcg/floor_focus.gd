@tool
extends RefCounted
## Isolation is a viewport filter. It never writes Node.visible into the map,
## including saving, switching tabs or temporarily opening a prototype.
const Rooms = preload("res://addons/ef_pcg/room_parts.gd")
var rooms: Rooms
var nodes:={}
var sets:={}

var house: Node3D
var index := -1
var single := false
var open_front := false
var muted := {}
var visible_parts := {}
var root: Node3D

static func is_house(node: Node) -> bool:
	return "floor_count" in node and node.has_method("authored_part_in_view")

static func is_room(node: Node) -> bool:
	return node.has_node("UpperShell") or node.has_node("Enclosure") or node.has_node("PorchRoof")

static func buildings(town: Node3D) -> Array:
	var found := []
	if is_house(town):
		return [town]
	for node in town.find_children("*","Node3D",true,false):
		if node.owner == town and (is_house(node) or is_room(node)):
			found.append(node)
	return found

func restore() -> void:
	for link in muted.values():
		var node = link.get_ref()
		if is_instance_valid(node) and node.is_inside_tree():
			RenderingServer.instance_set_visible(node.get_instance(),node.is_visible_in_tree())
	muted.clear()
	visible_parts.clear()

func clear() -> void:
	if is_instance_valid(house) and is_house(house) and house.layout_changed.is_connected(refresh):
		house.layout_changed.disconnect(refresh)
	restore()
	for n in nodes.values():
		if is_instance_valid(n):
			n.free()
	nodes.clear()
	rooms=null
	house = null
	index = -1
	single=false
	open_front=false

func _mute(node: GeometryInstance3D) -> void:
	muted[node.get_instance_id()] = weakref(node)
	RenderingServer.instance_set_visible(node.get_instance(),false)

func select(building: Node3D, floor_index: int, isolate := false, cut := false) -> void:
	clear()
	if not is_instance_valid(building) or not building.is_inside_tree() or floor_index<0:
		return
	house = building
	index = clampi(floor_index,0,int(house.floor_count) if is_house(house) else 0)
	single = isolate
	open_front = cut
	if is_house(house):
		house.layout_changed.connect(refresh)
	if is_house(house) and index<house.floor_count and Rooms.supported(house):
		if not sets.has(house.name):
			var catalog:=Rooms.new()
			catalog.setup(house)
			sets[house.name]=catalog
		rooms=sets[house.name]
		var material:=ShaderMaterial.new()
		material.shader=Rooms.SHADER
		material.set_shader_parameter("visible_deck",rooms.step*index+1.55)
		# Both views address the same flight, including its edit key and collider.
		# Never insert the landing into the lower floor's cached mesh dictionary.
		var pieces:=rooms.units(index).duplicate()
		var incoming:="stairs_F%d"%index
		if index>0 and rooms.units(index-1).has(incoming):
			pieces[incoming]=rooms.units(index-1)[incoming]
		for key:String in pieces:
			var proxy:=MeshInstance3D.new()
			proxy.name="Preview_"+key
			proxy.set_meta("part","interior")
			proxy.set_meta("level",index)
			proxy.set_meta("layout_key",key)
			proxy.editor_description=key.trim_prefix("Room_").trim_prefix("Fit")
			if key.begins_with("stairs_F"):
				var origin:=index-1 if key==incoming else index
				proxy.set_meta("source_level",origin)
				proxy.editor_description="%s楼梯 · %d ↔ %d 层"%["下行" if key==incoming else "上行",origin+1,origin+2]
			proxy.mesh=pieces[key]
			proxy.material_override=material
			house.add_child(proxy,false,Node.INTERNAL_MODE_BACK)
			nodes[key]=proxy
			if key==incoming and rooms.groups.has(key):
				_reveal(proxy,rooms.groups[key])
	refresh()

func _reveal(proxy:MeshInstance3D,extent:AABB) -> void:
	# Only the inside faces of the cut well. With the floor below hidden
	# the treads otherwise look straight through to grass or the sky.
	var cut:=BoxMesh.new()
	cut.flip_faces=true
	cut.size=Vector3(extent.size.x+.38,rooms.step-.25,extent.size.z+.38)
	var liner:=MeshInstance3D.new()
	liner.set_meta("layout_key",proxy.get_meta("layout_key"))
	liner.mesh=cut
	liner.position=extent.get_center()
	liner.position.y=(index-.5)*rooms.step+.025
	liner.cast_shadow=GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var lining:=StandardMaterial3D.new()
	lining.albedo_color=Color(.25,.215,.18)
	lining.roughness=.92
	liner.material_override=lining
	proxy.add_child(liner,false,Node.INTERNAL_MODE_BACK)

func refresh() -> void:
	restore()
	if not is_instance_valid(house) or not house.is_inside_tree():
		clear()
		return
	var prototype := is_house(house)
	if rooms and not nodes.is_empty():
		Rooms.set_contacts(nodes.values()[0].material_override,rooms.source,house.layout_edits)
	for key in nodes:
		var proxy:MeshInstance3D=nodes[key]
		var pose=house.layout_edits.get(key,Transform3D.IDENTITY)
		proxy.visible=pose is Transform3D
		if proxy.visible:
			proxy.transform=pose
			visible_parts[proxy.get_instance_id()]=proxy
	for draw: GeometryInstance3D in house.find_children("*","GeometryInstance3D",true,false):
		if draw.has_meta("layout_key"):
			continue
		var keep := false
		if prototype and draw.has_meta("part"):
			var role := str(draw.get_meta("part"))
			var n := int(draw.get_meta("level",0))
			var cut := str(draw.get_meta("cut",""))
			keep = n==index and role in ["floor","structure","stairs","wall","window","trim","porch","base"]
			if index==house.floor_count:
				keep=role in ["frame","high_window","gable","truss","roof","drain"]
			if rooms and Rooms.fitted(role,n,cut,rooms.cuts.has(n)):
				keep=false
			if open_front and role in ["wall","trim","window"] and cut in ["S","E"]:
				keep = false
			var record = house.layout_edits.get(str(draw.name))
			if record is bool and not record:
				keep = false
		elif not prototype:
			keep = draw.name not in ["UpperShell","Enclosure","PorchRoof"]
		elif draw.owner==root or draw.get_parent()!=house:
			var y := house.to_local(draw.global_position).y
			var step := float(house.play_data.get_meta("plan").height) if house.play_data else 3.2
			keep = maxi(0,floori((y+.15)/step))==index and not single
		if keep:
			visible_parts[draw.get_instance_id()] = draw
		else:
			_mute(draw)
	if single and is_instance_valid(root) and root!=house:
		for draw: GeometryInstance3D in root.find_children("*","GeometryInstance3D",true,false):
			if draw!=house and not house.is_ancestor_of(draw):
				_mute(draw)

func available(node: Node) -> bool:
	return not muted.has(node.get_instance_id())
