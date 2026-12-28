@tool
extends RefCounted
const Cuts=preload("res://addons/ef_pcg/road_sections.gd")
const Heights = preload("res://addons/ef_pcg/height_tools.gd")
var axis_move := false
const Surface = preload("res://addons/ef_pcg/surface.gd")
const Focus = preload("res://addons/ef_pcg/floor_focus.gd")
const Objects = preload("res://addons/ef_pcg/object_edits.gd")
const ROAD := 3
const PAD := 4
const EDGE := 5
const PROP := 6
const HOUSE := 7
const DETAIL := 8
const AUTO := 9
const PART := 10
const ASSEMBLY:=11
const ISLAND:=12
const MARKER:=13
const CHILD:=14
const SCULPT:=15
const PLACE:=16
const RAIL:=17
const PEBBLE:=18
const Rail=preload("res://addons/ef_pcg/rail_path.gd")
var rotation_axis:=Vector3.UP
var focus = Focus.new()
var plugin: EditorPlugin
var town: Node3D
var eco
var items := {}
var candidates := []
var cursor_index := 0
var drawing := PackedVector3Array()
var control := -1
var _shapes := {}
var _rays := {}
var ignore_selection := false
var issue := ""

func attach(editor: EditorPlugin, root: Node3D, ecology) -> void:
	plugin=editor
	town=root
	eco=ecology
	focus.root=town

func discard() -> void:
	focus.clear()
	focus.sets.clear()
	_rays.clear()
	_shapes.clear()
	items.clear()
	drawing.clear()
	candidates.clear()
	control=-1
	town=null
	eco=null

func clear() -> void:
	items.clear()
	candidates.clear()
	control=-1
	drawing.clear()

func clean() -> void:
	for key in items.keys():
		var node = items[key].node
		if not is_instance_valid(node) or not node.is_inside_tree() or not is_instance_valid(items[key].get("child",node)) or not is_instance_valid(items[key].get("draw",node)):
			items.erase(key)
	if items.size()!=1:
		control=-1
	elif control>=0:
		var row:Dictionary=items.values()[0]
		if row.kind not in [PAD,ROAD] or not row.node.curve or control>=row.node.curve.point_count:
			control=-1

func primary() -> Dictionary:
	clean()
	return {} if items.is_empty() else items.values()[0]

func _id(row: Dictionary) -> String:
	if row.has("piece"):return str(row.draw.get_instance_id())+"|"+row.piece
	if row.has("child"):return "child|"+str(row.child.get_instance_id())
	return str(row.node.get_instance_id())+"|"+row.get("block",{}).get("id","")

func label(row: Dictionary) -> String:
	if not row.has("node") or not is_instance_valid(row.node):
		return ""
	if row.has("piece"):
		return str(row.node.name)+" / "+str(row.draw.name)+" · "+town.components.description(row.data,row.piece)
	if row.has("site"):return "搜寻点 · "+row.site+" · "+str(row.node.name)
	if row.has("child") and row.child.has_meta("pcg_deck"):return str(row.node.name)+" · 桥面与通行碰撞"
	if row.has("child"):
		return str(row.node.name)+" / "+str(row.node.get_path_to(row.child))+" · "+row.child.get_class()
	if row.kind==MARKER:return ("补给箱" if row.node.scene_file_path.contains("supply") else "怪潮入口")+" · "+str(row.node.name)
	if row.has("block"):
		return "%s · %s" % [row.node.name,["自动","路缘石","排水沟","路缘和排水"][row.block.style]]
	if row.node.has_meta("layout_key"):
		return row.node.editor_description
	var title: String = row.node.editor_description
	return str(row.node.name) if title=="" else title.get_slice("\n",0)+" · "+str(row.node.name)

func outline(path: Node3D) -> PackedVector2Array:
	if not path.is_plaza or not path.curve:
		return path.footprint
	var result:=PackedVector2Array()
	for p in path.curve.tessellate(5,6.):
		var pos := path.to_global(p)
		result.append(Vector2(pos.x,pos.z))
	return result

func height(node: Node3D, at: Vector2) -> Vector3:
	var y := node.global_position.y
	if node.follow_ground:
		var ground: float = eco.ground.data.get_surface_height(Vector3(at.x,y,at.y))
		if is_finite(ground):
			y = ground
	return Vector3(at.x,y+node.road_lift(),at.y)

func _screen_bounds(camera: Camera3D, box: AABB) -> Rect2:
	var have := false
	var rect := Rect2()
	for i in 8:
		var pt := box.get_endpoint(i)
		if camera.is_position_behind(pt):
			continue
		var pixel := camera.unproject_position(pt)
		rect=rect.expand(pixel) if have else Rect2(pixel,Vector2.ZERO)
		have = true
	return rect

func _collect(node: Node3D, target: Node3D) -> void:
	if node==target and node.has_node("AsphaltDeck/Asphalt"):
		_collect(node.get_node("AsphaltDeck/Asphalt"),target)
	if node is GeometryInstance3D and node.is_visible_in_tree() and focus.available(node):
		var box:AABB = town.components.mesh_of(node).get_aabb() if node is MeshInstance3D and node.mesh else node.get_aabb()
		if box.get_longest_axis_size()>.001:
			_shapes.get_or_add(target.get_instance_id(),[]).append([node,box])
	for sub in node.get_children():
		if sub is Node3D and sub.owner!=town:
			_collect(sub,target)

func _cache_target(node:Node3D) -> void:
	var key:=node.get_instance_id()
	if _shapes.has(key):
		return
	_shapes[key]=[]
	_collect(node,node)
	if not _shapes[key].is_empty() or node.get_children().any(func(c):return c.owner==town):
		return
	# Threshold aprons and gameplay triggers can have only a collision.
	# Keep group containers out of viewport hit tests at the map origin.
	for shape:CollisionShape3D in node.find_children("*","CollisionShape3D",true,false):
		if shape.shape and not shape.disabled and shape.owner!=town:
			_shapes[key].append([shape,shape.shape.get_debug_mesh().get_aabb()])
	if _shapes[key].is_empty():
		_shapes[key].append([node,AABB(Vector3(-.2,-.05,-.2),Vector3(.4,.45,.4))])

func invalidate() -> void:
	_shapes.clear()

func _props(mode: int) -> Array:
	if mode==MARKER:return Objects._editable(town).filter(func(n):return n is Marker3D)
	if mode==PART:
		return focus.visible_parts.values().filter(func(n): return is_instance_valid(n) and n.has_meta("part"))
	if mode==HOUSE:
		return Focus.buildings(town)
	var result:=Objects._editable(town)
	for key in ["SouthExitRockfall","SelectedWildflowers","MatureWheatFields","LeafLitter","RiverGravel","BedrockShoulders"]:
		var n := town.get_node_or_null(key)
		if n is Node3D:
			result.append(n)
	return result

# Bridge rails live with their spans so moving the span also moves its
# editable curve. Limit the registry to the active edited scene.
func paths_in(group:String) -> Array:
	if group!="Railings":return town.get_node(group).get_children()
	var paths:=[]
	for path in town.get_tree().get_nodes_in_group(&"linyuan_rail_paths"):
		if path is Rail and town.is_ancestor_of(path):paths.append(path)
	return paths

func catalogue() -> Array:
	var list:=[]
	for group in ["RoadNetwork","Pavements","Railings"]:
		if group!="Railings" and not town.has_node(group):continue
		for path in paths_in(group):
			if path is Surface:
				list.append({"kind":_kind(path),"node":path})
	for node in _props(PROP):
		list.append({"kind":_kind(node),"node":node})
	list.append_array(town.components.marker_rows())
	for node in _props(PART):
		list.append({"kind":PART,"node":node})
	for road in town.get_node("RoadNetwork").get_children():
		if road is Surface:
			for edge in road.edge_blocks:
				list.append({"node":road,"kind":EDGE,"block":edge})
	return list

func _kind(node: Node3D) -> int:
	if node is Surface:
		return PAD if node.is_plaza else ROAD
	if node is Marker3D:return MARKER
	if node.has_meta("part") and Focus.is_house(node.get_parent()):
		return PART
	return HOUSE if Focus.is_house(node) or Focus.is_room(node) else PROP

func child_row(carrier:Node3D,node:Node3D) -> Dictionary:
	return {"node":carrier,"child":node,"kind":CHILD}

func children_of(carrier:Node3D) -> Array:
	var rows:=[]
	if carrier.has_node("AsphaltDeck"):rows.append(child_row(carrier,carrier.get_node("AsphaltDeck")))
	for node:Node3D in carrier.find_children("*","Node3D",true,false):
		if not (node is Light3D or node is CollisionShape3D or node is Marker3D or node is MeshInstance3D):continue
		if node.owner==town or node.has_meta("layout_key") or node.has_meta("pcg_proxy"):continue
		var parent:=node
		while parent!=carrier and parent.owner!=town:parent=parent.get_parent_node_3d()
		if parent!=carrier:continue
		if node.has_meta("part") and Focus.is_house(carrier):
			rows.append({"node":node,"kind":PART})
		elif node.name!=&"EditorPreview":
			rows.append(child_row(carrier,node))
	return rows

func subcatalogue(node:Node3D,mode:int,only:MeshInstance3D=null) -> Array:
	if mode==CHILD:return children_of(node)
	var rows:=[]
	if node.has_meta("part"):
		only=node
		node=node.get_parent_node_3d()
	if node.has_node("AsphaltDeck") and (not only or only.get_parent().has_meta("pcg_deck")):
		rows.append(child_row(node,node.get_node("AsphaltDeck")))
		if only:return rows
	var drawings:Array=[only] if only else node.find_children("*","MeshInstance3D",true,false)
	if not only and node is MeshInstance3D:drawings.push_front(node)
	for draw:MeshInstance3D in drawings:
		if not town.components.supports(draw):continue
		var parent:Node=draw
		while parent!=node and parent.owner!=town:parent=parent.get_parent()
		if parent!=node:continue
		if draw.has_meta("part") and mode==ASSEMBLY and Focus.is_house(node):
			rows.append({"node":draw,"kind":PART})
		else:
			rows.append_array(town.components.list_draw(town.components.batch(node,draw),mode==ISLAND))
	return rows

func target(row:Dictionary) -> Node3D:
	if row.kind==PART:return row.node.get_parent_node_3d()
	return row.node

# Use the editable scene instance, never the shared mesh resource or the
# editor folder containing all of its siblings. Keep scope on selection rows
# only, so clearing selection or changing layers cannot leave a hidden lock.
func group_root(row:Dictionary) -> Node3D:
	if row.is_empty() or row.kind not in [PROP,HOUSE,PART,ASSEMBLY,ISLAND,CHILD]:return null
	var root:Node3D=row.get("group_root",target(row))
	if not is_instance_valid(root) or not root.is_inside_tree():return null
	# Nested sets (e.g. the warehouse yard fixtures) are also marked as
	# editable groups. Do not move an entire building when one is hit.
	var cursor:=root
	while cursor and cursor!=town:
		if cursor.owner==town and cursor.get_meta("_edit_group_",false):
			root=cursor
			break
		cursor=cursor.get_parent_node_3d()
	if root==town or root.owner!=town or root is Surface or root is Marker3D:return null
	return root

func group_hits(cam:Camera3D,pixel:Vector2,root:Node3D,layer:int) -> Array:
	# In general selection pick the actual connected piece. Explicit assembly,
	# floor and child filters keep their own editing granularity.
	var detail:=layer if layer in [ASSEMBLY,CHILD] else (ASSEMBLY if layer==PART else ISLAND)
	var rows:=object_hits(cam,Rect2(pixel,Vector2.ZERO),detail,root)
	rows.sort_custom(func(a,b):return a.score<b.score)
	for row in rows:row.group_root=root
	return rows

func pivot(row:Dictionary) -> Vector3:
	if row.has("piece"):return town.components.pivot(row)
	if row.has("child"):return selection_box(row).get_center()
	if row.has("block"):return (row.block.a+row.block.b)*.5
	return _pivot(row.node)

func selection_box(row:Dictionary) -> AABB:
	if row.has("piece"):return row.draw.global_transform*town.components.bounds(row)
	if row.has("child"):
		var sub:Node3D=row.child
		if sub.has_meta("pcg_deck"):sub=sub.get_node("Asphalt")
		if sub is CollisionShape3D and sub.shape:return sub.global_transform*sub.shape.get_debug_mesh().get_aabb()
		if sub is GeometryInstance3D:return sub.global_transform*sub.get_aabb()
		return AABB(sub.global_position-Vector3.ONE*.22,Vector3.ONE*.44)
	var box:=AABB()
	var node:Node3D=row.node
	_cache_target(node)
	for entry in _shapes[node.get_instance_id()]:
		if is_instance_valid(entry[0]):
			var b:AABB=entry[0].global_transform*entry[1]
			box=box.merge(b) if box.has_surface() else b
	return box

func _surface_part(node:Node3D,draw:MeshInstance3D,mode:int,face:int) -> Dictionary:
	if draw.get_parent().has_meta("pcg_deck"):return child_row(node,draw.get_parent())
	if draw.has_meta("part") and Focus.is_house(node) and mode!=ISLAND:
		return {"node":draw,"kind":PART}
	if mode==CHILD:return child_row(node,draw) if draw!=node and not node is Marker3D else {}
	if not town.components.supports(draw) or node==draw and draw.owner!=town:return {}
	if mode==AUTO and (node.get_parent().name==&"TownLanterns" or node is Marker3D):return {}
	var data:Dictionary=town.components.batch(node,draw)
	if mode==AUTO and data.groups.size()==1 and node==draw:return {}
	return town.components.for_face(data,face,mode==ISLAND)

func object_hits(cam:Camera3D,screen:Rect2,mode:int,within:Node3D=null) -> Array:
	var result:=[]
	var pos := screen.get_center()
	var origin := cam.project_ray_origin(pos)
	var ray := cam.project_ray_normal(pos)
	var click := screen.size.length()<=5.
	if mode==MARKER:
		for guide in town.components.marker_rows():
			var point:Vector3=guide.child.global_position
			if not cam.is_position_behind(point) and screen.grow(11. if click else 0.).has_point(cam.unproject_position(point)):
				var match_row:Dictionary=guide.duplicate()
				match_row.score=origin.distance_to(point)
				result.append(match_row)
	var nodes:Array
	if within:
		nodes=[within]
		for descendant in within.find_children("*","Node3D",true,true):
			if descendant.owner==town and not descendant is Marker3D:nodes.append(descendant)
	else:nodes=_props(mode)
	for node: Node3D in nodes:
		if not node.is_visible_in_tree():
			continue
		var kind := _kind(node)
		if mode==PROP and kind==HOUSE:
			continue
		if focus.single and is_instance_valid(focus.house) and node!=focus.house and not focus.house.is_ancestor_of(node):
			continue
		var key:=node.get_instance_id()
		_cache_target(node)
		var best := INF
		var bounds := AABB()
		for entry in _shapes[key]:
			var draw:Node3D=entry[0]
			if not is_instance_valid(draw) or not draw.is_visible_in_tree() or not focus.available(draw):
				continue
			if mode==AUTO and (draw is MultiMeshInstance3D or (draw is MeshInstance3D and draw.mesh and draw.mesh.has_meta("scatter_groups"))):continue
			var box: AABB = entry[1]
			var frame := draw.global_transform
			if absf(frame.basis.determinant())<.0000001:
				continue
			var world := frame*box
			bounds=bounds.merge(world) if bounds.has_surface() else world
			if not click:
				if mode in [ISLAND,ASSEMBLY] and draw is MeshInstance3D and _screen_bounds(cam,world).intersects(screen):
					for sub in subcatalogue(node,mode,draw):
						var center:=pivot(sub)
						if not cam.is_position_behind(center) and screen.has_point(cam.unproject_position(center)):
							sub.score=0.
							result.append(sub)
					continue
				if not cam.is_position_behind(world.get_center()) and screen.has_point(cam.unproject_position(world.get_center())):
					best=0.
				continue
			var inv := frame.affine_inverse()
			var hit = box.grow(.04).intersects_ray(inv*origin,inv.basis*ray)
			if hit!=null:
				# A sparse scene-wide kit must never steal ordinary clicks.
				if mode==AUTO and world.get_longest_axis_size()>36. and kind!=HOUSE and (not draw is MeshInstance3D or not town.components.supports(draw)):
					continue
				if draw is MeshInstance3D and draw.mesh:
					var triangles:TriangleMesh=town.components.ray_mesh(draw)
					if triangles:
						var precise:=triangles.intersect_ray(inv*origin,(inv.basis*ray).normalized())
						if not precise.is_empty():
							hit=precise.position
							if mode in [ASSEMBLY,ISLAND,AUTO,CHILD]:
								var sub:=_surface_part(node,draw,mode,precise.face_index)
								if within and sub.is_empty() and draw.has_meta("part") and Focus.is_house(node):
									sub={"node":draw,"kind":PART}
								if within and sub.is_empty() and draw!=node and not draw.has_meta("pcg_proxy"):
									sub=child_row(node,draw)
								if within and sub.is_empty() and node!=within:
									sub={"node":node,"kind":kind}
								if not sub.is_empty():
									sub.score=origin.distance_to(frame*hit)-.004
									result.append(sub)
						elif mode in [AUTO,ASSEMBLY,ISLAND,CHILD]:
							continue
						else:
							best=minf(best,10000.+origin.distance_to(frame*hit)+box.get_longest_axis_size())
							continue
				best=minf(best,origin.distance_to(frame*hit)+minf(.35,box.get_longest_axis_size()*.008))
		if is_finite(best) and (mode not in [ASSEMBLY,ISLAND,CHILD] or kind==MARKER):
			result.append({"node":node,"kind":kind,"score":best,"bounds":bounds})
	return result

func _path_hit(cam:Camera3D,pos:Vector2,target:Vector2,node:Node3D,loop:PackedVector2Array) -> float:
	if loop.size()<3:
		return INF
	var foot:=target
	if not node.follow_ground or not foot.is_finite():
		var ray:=cam.project_ray_normal(pos)
		if absf(ray.y)<.00001:
			return INF
		var start:=cam.project_ray_origin(pos)
		var p:Vector3=start+ray*((node.global_position.y+node.road_lift()-start.y)/ray.y)
		foot=Vector2(p.x,p.z)
	var box:=Rect2(loop[0],Vector2.ZERO)
	for v in loop:
		box=box.expand(v)
	if not box.grow(3.).has_point(foot):
		return INF
	var inside:=Geometry2D.is_point_in_polygon(foot,loop)
	var distance:=INF
	if not inside:
		for i in loop.size():
			var near:=Geometry2D.get_closest_point_to_segment(foot,loop[i-1],loop[i])
			if near.distance_squared_to(foot)>9.:
				continue
			var world:=height(node,near)
			if not cam.is_position_behind(world):
				distance=minf(distance,pos.distance_to(cam.unproject_position(world)))
		if distance>12.:
			return INF
	# Prefer the actual cap at an intersection. Slight tolerance around
	# the perimeter lets a user select a narrow apron at overview zoom.
	return (0. if inside else 100.+distance)+minf(box.get_area()*.0001,1.)-node.road_lift()

func surface_hits(cam: Camera3D,screen: Rect2,mode: int) -> Array:
	var result := []
	var pos:=screen.get_center()
	var click:=screen.size.length()<=5.
	var p: Vector2 = eco.hit(cam,pos)
	var target:=p
	if p.is_finite():
		var global: Vector3=eco.world(p)
		target=Vector2(global.x,global.z)
	for group in ["RoadNetwork","Pavements","Railings"]:
		if group!="Railings" and not town.has_node(group):continue
		if group=="Railings" and mode not in [RAIL,AUTO] or mode==RAIL and group!="Railings":continue
		if mode==ROAD and group=="Pavements" or mode==PAD and group=="RoadNetwork":
			continue
		for node in paths_in(group):
			if not node is Surface or not node.is_visible_in_tree():
				continue
			if mode==EDGE or mode==AUTO:
				for block in node.edge_blocks:
					var offset:Vector3=block.side*block.width*.29+Vector3.UP*.044
					if cam.is_position_behind(block.a+offset):
						continue
					var a := cam.unproject_position(block.a+offset)
					var b := cam.unproject_position(block.b+offset)
					var gap := Geometry2D.get_closest_point_to_segment(pos,a,b).distance_to(pos)
					if (click and gap<=clampf(a.distance_to(b)*.24,6. if mode==AUTO else 13.,28.)) or (not click and screen.has_point((a+b)*.5)):
						result.append({"node":node,"kind":EDGE,"block":block,"score":-24.+gap*.12})
				if mode==EDGE:
					continue
			var loop:=outline(node)
			var score:=INF
			if click:
				score=_path_hit(cam,pos,target,node,loop)
				if node is Rail:
					var line:PackedVector3Array=node.curve.tessellate(5,6.)
					for i in range(1,line.size()):
						var a:Vector3=node.to_global(line[i-1])
						var b:Vector3=node.to_global(line[i])
						if cam.is_position_behind(a) or cam.is_position_behind(b):continue
						var lift:Vector3=Vector3.UP*node.fence_height
						var quad:=PackedVector2Array([cam.unproject_position(a),cam.unproject_position(b),cam.unproject_position(b+lift),cam.unproject_position(a+lift)])
						if Geometry2D.is_point_in_polygon(pos,quad):score=-4.;break
			elif loop.size()>2:
				var center:=Vector2.ZERO
				for v in loop:
					center+=v
				if screen.has_point(cam.unproject_position(height(node,center/loop.size()))):
					score=0.
			if is_finite(score):
				result.append({"node":node,"kind":_kind(node),"score":score})
	if click and mode in [ROAD,AUTO]:
		for zone in town.get_node("RoadNetwork").intersections:
			if not zone.rect.has_point(target):
				continue
			for patch in zone.patches:
				if Geometry2D.is_point_in_polygon(target,patch):
					var found:=false
					for row in result:
						if row.node==zone.owner and row.kind==ROAD:
							row.score=-2.
							found=true
					if not found:
						result.append({"node":zone.owner,"kind":ROAD,"score":-2.})
					break
	return result

func at(cam:Camera3D,screen:Rect2,mode:int) -> Array:
	var result := []
	if mode in [AUTO,HOUSE,PROP,PART,ASSEMBLY,ISLAND,MARKER,CHILD]:
		result = object_hits(cam,screen,mode)
		result.sort_custom(func(a,b):return a.score<b.score)
	if mode in [AUTO,ROAD,PAD,EDGE,RAIL]:
		var roads:=surface_hits(cam,screen,mode)
		roads.sort_custom(func(a,b):return a.score<b.score)
		result.append_array(roads)
	return result

# While PCG owns the viewport its pivot can be a component, not the node origin.
# Keep the inspector usable without giving a second gizmo to Node3DEditor.
func sync_selection() -> void:
	ignore_selection=true
	var selected:=EditorInterface.get_selection()
	selected.clear()
	ignore_selection=false
	# inspect_object() would reselect the node every frame. Edit the inspector
	# directly after the scene dock clears it on the deferred selection_changed
	# signal, ignoring stale requests.
	_inspect_pick.call_deferred()

func _inspect_pick() -> void:
	if not is_instance_valid(town) or EditorInterface.get_edited_scene_root()!=town:return
	if not EditorInterface.get_selection().get_selected_nodes().is_empty():return
	var row:=primary()
	if row.is_empty():
		EditorInterface.get_inspector().edit(null)
		return
	var pick:=target(row)
	if is_instance_valid(pick) and pick.is_inside_tree() and EditorInterface.get_inspector().get_edited_object()!=pick:
		EditorInterface.get_inspector().edit(pick)

func restore_selection() -> void:
	if not is_instance_valid(town) or EditorInterface.get_edited_scene_root()!=town:return
	var selected:=EditorInterface.get_selection()
	if not selected.get_selected_nodes().is_empty():return
	clean()
	var seen:={}
	for row in items.values():
		var node:=target(row)
		if is_instance_valid(node) and node.is_inside_tree() and not seen.has(node):
			seen[node]=true
			selected.add_node(node)

func use(row:Dictionary,add:=false) -> void:
	control=-1
	if not add:
		items.clear()
	if not row.is_empty():
		var k:=_id(row)
		if add and items.has(k):
			items.erase(k)
		else:
			items[k]=row
	sync_selection()

func pick(cam:Camera3D,screen:Rect2,mode:int,add:bool,cycle:bool) -> void:
	cursor_index=0
	candidates=at(cam,screen,mode)
	if screen.size.length()<=5.:
		if candidates.is_empty():
			if not add:
				use({})
			return
		for i in candidates.size():
			if items.has(_id(candidates[i])):
				if cycle:
					cursor_index=(i+1)%candidates.size()
				elif items.size()>1 and not add:
					return
				break
		use(candidates[cursor_index],add)
	else:
		if not add:
			items.clear()
		for row in candidates:
			var k:=_id(row)
			if add and items.has(k):
				items.erase(k)
			else:
				items[k]=row
		control=-1
		sync_selection()
		candidates.clear()

func next() -> void:
	candidates=candidates.filter(func(row):return is_instance_valid(row.node) and row.node.is_inside_tree())
	if candidates.is_empty():
		return
	cursor_index=(cursor_index+1)%candidates.size()
	use(candidates[cursor_index])

func vertex(node:Path3D,i:int) -> Vector3:
	var pos:=node.to_global(node.curve.get_point_position(i))
	return pos if node.control_grading else height(node,Vector2(pos.x,pos.z))

func handle(cam:Camera3D,screen:Vector2) -> int:
	var row:=primary()
	var best:=15.
	var found:=-1
	if items.size()!=1 or row.kind not in [PAD,ROAD]:
		return -1
	for i in row.node.curve.point_count:
		var pos:=vertex(row.node,i)
		if cam.is_position_behind(pos):
			continue
		var d:=screen.distance_to(cam.unproject_position(pos))
		if d<best:
			best=d
			found=i
	return found

func valid_shape(curve:Curve3D,pad:bool,changed:=-1,existing:=false) -> bool:
	if curve.point_count<(3 if pad else 2):
		issue="道路至少保留两点，铺面至少保留三点"
		return false
	var pts:=PackedVector2Array()
	for i in curve.point_count:
		var pos:=curve.get_point_position(i)
		var p:=Vector2(pos.x,pos.z)
		for q in pts:
			if q.distance_to(p)<(.005 if existing else .035) and (not existing or i==changed or (changed>=0 and pts.find(q)==changed)):
				issue="控制点太接近"
				return false
		pts.append(p)
	if not pad:
		return true
	if Geometry2D.triangulate_polygon(pts).is_empty():
		issue="铺面必须围成有效区域"
		return false
	for i in pts.size():
		for j in range(i+2,pts.size()):
			if i==0 and j==pts.size()-1:
				continue
			if Geometry2D.segment_intersects_segment(pts[i-1],pts[i],pts[j-1],pts[j])!=null:
				issue="铺面边缘不能交叉"
				return false
	return true

func _prioritize(undo:EditorUndoRedoManager,node:Path3D) -> void:
	if node is Rail:return
	var order:=0
	for root in [town.get_node("RoadNetwork"),town.get_node("Pavements")]:
		for path in root.get_children():
			if path is Surface:order=maxi(order,path.grade_order)
	undo.add_do_property(node,"grade_order",order+1)
	undo.add_undo_property(node,"grade_order",node.grade_order)

static func span_count(node:Path3D) -> int:
	if not node.curve or node.curve.point_count<2:return 0
	return node.curve.point_count if node.is_plaza or node.curve.closed else node.curve.point_count-1

static func _bent(curve:Curve3D,i:int) -> bool:
	return not (curve.get_point_out(i).is_zero_approx() and curve.get_point_in((i+1)%curve.point_count).is_zero_approx())

static func _sample(curve:Curve3D,i:int,t:float) -> Vector3:
	var j:=(i+1)%curve.point_count
	var a:=curve.get_point_position(i)
	var b:=curve.get_point_position(j)
	if not _bent(curve,i):return a.lerp(b,t)
	return a.bezier_interpolate(a+curve.get_point_out(i),b+curve.get_point_in(j),b,t)

# Return projected spans, including the implicit closing edge of a plaza.
# No terrain ray or object pick is needed, even over water or under a house.
static func span_hit(node:Path3D,cam:Camera3D,cursor:Vector2,markers_only:=false) -> Dictionary:
	var best:=INF
	var hit:={}
	for i in span_count(node):
		var mid:=node.to_global(_sample(node.curve,i,.5))
		if not cam.is_position_behind(mid):
			var d:=cursor.distance_to(cam.unproject_position(mid))
			if d<=10. and d-100.<best and marker_visible(node,cam,i):
				best=d-100.
				hit={"index":i,"t":.5,"marker":true}
		if markers_only or best<0.:continue
		var count:=24 if _bent(node.curve,i) else 1
		var a:=node.to_global(_sample(node.curve,i,0.))
		for step in range(1,count+1):
			var b:=node.to_global(_sample(node.curve,i,step/float(count)))
			if not cam.is_position_behind(a) and not cam.is_position_behind(b):
				var start:=cam.unproject_position(a)
				var line:=cam.unproject_position(b)-start
				var f:=clampf((cursor-start).dot(line)/maxf(.00001,line.length_squared()),0.,1.)
				var d:=cursor.distance_to(start+line*f)
				if d<best and d<=14.:
					if cam.projection!=Camera3D.PROJECTION_ORTHOGONAL:
						var za:=-cam.to_local(a).z
						var zb:=-cam.to_local(b).z
						f=f*za/maxf(.00001,(1.-f)*zb+f*za)
					best=d
					hit={"index":i,"t":(step-1+f)/count,"marker":false}
			a=b
	return hit

static func marker_visible(node:Path3D,cam:Camera3D,i:int) -> bool:
	var mid:=cam.unproject_position(node.to_global(_sample(node.curve,i,.5)))
	for t in [0.,1.]:
		var end:=node.to_global(_sample(node.curve,i,t))
		if not cam.is_position_behind(end) and cam.unproject_position(end).distance_to(mid)<18.:
			return false
	return true

# Split cubic handles with de Casteljau so adding a point does not change
# the silhouette, grade, or the two existing control positions.
static func split_span(curve:Curve3D,i:int,t:float,path:Path3D=null) -> int:
	var j:=(i+1)%curve.point_count
	var a:=curve.get_point_position(i)
	var b:=curve.get_point_position(j)
	var mid:=_sample(curve,i,t)
	var incoming:=Vector3.ZERO
	var outgoing:=Vector3.ZERO
	var tilt:=lerpf(curve.get_point_tilt(i),curve.get_point_tilt(j),t)
	var offsets:=Cuts.offsets(curve)
	var tapered:bool=path!=null and not path.is_plaza and not curve.closed and path.terminal_widths!=Vector2.ZERO
	var left:=float(offsets.get(i,0.))
	var right:=float(offsets.get(j,0.))
	if tapered:
		left=clampf(left+Cuts.point_width(path,i,{},curve),Cuts.MIN_WIDTH,Cuts.MAX_WIDTH)
		right=clampf(right+Cuts.point_width(path,j,{},curve),Cuts.MIN_WIDTH,Cuts.MAX_WIDTH)
	var amount:=t
	if (tapered or not offsets.is_empty()) and _bent(curve,i):
		# Width is interpolated by horizontal distance, not by Bézier parameter.
		var distance:=0.
		var station:=0.
		var last:=a
		for step in range(1,33):
			var ratio:=t*step/16. if step<=16 else lerpf(t,1.,(step-16)/16.)
			var point:=_sample(curve,i,ratio)
			distance+=Vector2(point.x-last.x,point.z-last.z).length()
			last=point
			if step==16:station=distance
		amount=station/maxf(distance,.00001)
	if _bent(curve,i):
		var c:=a+curve.get_point_out(i)
		var d:=b+curve.get_point_in(j)
		var handle:=c.lerp(d,t)
		incoming=a.lerp(c,t).lerp(handle,t)-mid
		outgoing=handle.lerp(d.lerp(b,t),t)-mid
		curve.set_point_out(i,(c-a)*t)
		curve.set_point_in(j,(d-b)*(1.-t))
	curve.add_point(mid,incoming,outgoing,i+1 if j!=0 else -1)
	Cuts.reindex(curve,i+1,1)
	if tapered or not offsets.is_empty():
		var base:=Cuts.point_width(path,i+1,{},curve) if tapered else 0.
		Cuts.set_offset(curve,i+1,lerpf(left,right,amount)-base)
	curve.set_point_tilt(i+1,tilt)
	return i+1

func _restore_control(node:Path3D,index:int) -> void:
	var row:=primary()
	if not row.is_empty() and row.node==node and row.kind in [ROAD,PAD] and plugin.mode.selected==4:
		control=index if index<node.curve.point_count else -1

func edit_vertex(action:String,value:Vector3,span:=-1,ratio:=.5) -> bool:
	var row:=primary()
	if row.is_empty() or row.kind not in [PAD,ROAD] or items.size()!=1:
		issue="先点选一条道路或一块铺面"
		return false
	var node:Path3D=row.node
	var curve:=node.curve.duplicate(true) as Curve3D
	var index:=control
	if action=="insert":
		if span<0:
			var p:=node.to_local(value)
			var best:=INF
			for i in span_count(node):
				var a:=_sample(curve,i,0.)
				var steps:=24 if _bent(curve,i) else 1
				for step in range(1,steps+1):
					var b:=_sample(curve,i,step/float(steps))
					var v:=Vector2(b.x-a.x,b.z-a.z)
					var u:=Vector2(p.x-a.x,p.z-a.z)
					var f:=clampf(u.dot(v)/maxf(.000001,v.length_squared()),0.,1.)
					var dist:=(u-v*f).length_squared()
					if dist<best:
						best=dist
						span=i
						ratio=(step-1+f)/steps
					a=b
		if span<0 or span>=span_count(node):
			issue="请选择要加点的边段"
			return false
		index=split_span(curve,span,clampf(ratio,0.,1.),node)
	elif index<0 or index>=curve.point_count:
		issue="点击高亮的控制点后再操作"
		return false
	elif action=="delete":
		Cuts.reindex(curve,index,-1)
		curve.remove_point(index)
		index=-1
	else:
		var v:=node.global_basis.inverse()*value
		if node.is_plaza and node.control_grading and not is_zero_approx(value.y):
			var vertical := node.global_basis.inverse()*(Vector3.UP*value.y)
			for j in curve.point_count:
				if j!=index:
					curve.set_point_position(j,curve.get_point_position(j)+vertical)
		curve.set_point_position(index,curve.get_point_position(index)+v)
	if not Cuts.allowed(node,curve):
		issue="此处端面会交叉，请先调整边界朝向或恢复自动方向"
		return false
	if not valid_shape(curve,node.is_plaza,index,true):
		return false
	commit_curve(node,curve,index,"插入控制点" if action=="insert" else "调整边界",action!="insert")
	return true

func commit_curve(node:Path3D,curve:Curve3D,index:int,action:String,regrade:bool,ends:=Vector2.INF) -> void:
	var undo:=plugin.get_undo_redo()
	undo.create_action(preload("profile.gd").EDITOR_LABEL+" · "+action,UndoRedo.MERGE_DISABLE,town)
	if regrade:_prioritize(undo,node)
	if ends.is_finite() and ends!=node.terminal_widths:
		undo.add_do_property(node,"terminal_widths",ends)
		undo.add_undo_property(node,"terminal_widths",node.terminal_widths)
	undo.add_do_property(node,"curve",curve)
	undo.add_undo_property(node,"curve",node.curve)
	undo.add_do_method(self,"_restore_control",node,index)
	undo.add_undo_method(self,"_restore_control",node,control)
	undo.commit_action()
	control=index

# Preserve ownership in both directions, including any map-owned attachments.
func _links(node:Node) -> Array:
	var list:=[node]
	for n in node.find_children("*","",true,false):
		if n.owner==town:
			list.append(n)
	return list

func _restore(parent:Node,node:Node,index:int,links:Array,owner:Node) -> void:
	parent.add_child(node,true)
	parent.move_child(node,clampi(index,0,parent.get_child_count()-1))
	for child in links:
		child.owner=owner
	if node is Surface:
		node.queue_rebuild()

func create(pad:bool,width:float,finish:int) -> bool:
	if drawing.size()<(3 if pad else 2):
		issue="继续点取位置，Enter 完成"
		return false
	var parent:=town.get_node("Pavements" if pad else "RoadNetwork") as Node3D
	var curve:=Curve3D.new()
	curve.resource_local_to_scene=true
	curve.closed=pad
	var center:=Vector3.ZERO
	for p in drawing:
		center+=parent.to_local(p)
	center/=drawing.size()
	if pad:
		var levels:=PackedFloat32Array()
		for pos in drawing:levels.append(parent.to_local(pos).y)
		center.y=Heights.majority(levels)
	for i in drawing.size():
		var v:=parent.to_local(drawing[i])-center
		curve.add_point(Vector3(v.x,0. if pad else v.y,v.z))
	if not valid_shape(curve,pad):
		return false
	var node:=Surface.new()
	node.name="C_新铺面" if pad else "R_新道路"
	node.is_plaza=pad
	node.width=width
	node.finish=finish
	node.curve=curve
	node.position=center
	node.datum=center.y
	node.control_grading=true
	node.surface_offset=0.
	var undo:=plugin.get_undo_redo()
	undo.create_action(preload("profile.gd").EDITOR_LABEL+" · 绘制铺面" if pad else preload("profile.gd").EDITOR_LABEL+" · 绘制道路",UndoRedo.MERGE_DISABLE,town)
	undo.add_do_method(self,"_restore",parent,node,parent.get_child_count(),[node],town)
	undo.add_do_reference(node)
	undo.add_undo_method(parent,"remove_child",node)
	undo.commit_action()
	clear()
	use({"node":node,"kind":PAD if pad else ROAD})
	return true

func _pivot(node:Node3D) -> Vector3:
	if node.has_meta("pcg_deck"):return _pivot(node.get_node("Asphalt"))
	if Focus.is_house(node) or Focus.is_room(node):
		var envelope:=selection_box({"node":node})
		if envelope.has_surface():return envelope.get_center()
	if node is CollisionShape3D and node.shape:return node.to_global(node.shape.get_debug_mesh().get_aabb().get_center())
	if node is GeometryInstance3D:
		var box:AABB=town.components.mesh_of(node).get_aabb() if node is MeshInstance3D and node.mesh else node.get_aabb()
		return node.to_global(box.get_center())
	if not node is Surface or not node.curve:
		return node.global_position
	var result:=Vector3.ZERO
	for i in node.curve.point_count:
		result+=node.to_global(node.curve.get_point_position(i))
	return result/maxi(node.curve.point_count,1)

func _transform(node:Node3D,delta:Vector3,angle:float,factor:float,part:bool) -> Transform3D:
	var basis:=Basis(Vector3.UP if node is Surface else rotation_axis,angle).scaled(Vector3(factor,1. if node is Surface else factor,factor))
	var pivot:=_pivot(node)
	var pose:=node.global_transform
	pose.origin=pivot+basis*(pose.origin-pivot)+delta
	pose.basis=basis*pose.basis
	if not axis_move and not part and not node is Surface and delta.y==0. and delta.length_squared()>.000001:
		var a:float=eco.ground.data.get_height(pivot)
		var b:float=eco.ground.data.get_height(pivot+delta)
		if is_finite(a) and is_finite(b):
			pose.origin.y+=b-a
	return node.get_parent_node_3d().global_transform.affine_inverse()*pose

func _edit_edge(row:Dictionary,dict:Dictionary,action:String,delta:Vector3,angle:float,factor:float,style:int) -> void:
	var id:String=row.block.id
	var edit:Dictionary=dict.get(id,{})
	if action=="reset":
		dict.erase(id)
		return
	if action=="delete":
		edit.deleted=true
	elif action=="style":
		edit.style=style
	else:
		var local:Vector3=row.node.global_basis.inverse()*delta
		edit.offset=edit.get("offset",Vector2.ZERO)+Vector2(local.x,local.z)
		if not is_zero_approx(angle):edit.turn3=Basis(rotation_axis,angle)*edit.get("turn3",Basis.IDENTITY)
		edit.scale=clampf(edit.get("scale",1.)*factor,.48,2.2)
		if delta.y!=0.:
			edit.rise=edit.get("rise",0.)+delta.y
	dict[id]=edit

func change(action:String,delta:=Vector3.ZERO,angle:=0.,factor:=1.,style:=0) -> bool:
	issue=""
	clean()
	if control>=0 and action in ["move","delete"]:
		return edit_vertex(action,delta)
	var changes:=[]
	var edges:={}
	var pieces:={}
	var deletes:=[]
	var roots:={}
	var units:={}
	var children:=[]
	for row in items.values():
		if not row.has("child") and row.kind not in [PART,EDGE,ASSEMBLY,ISLAND,CHILD]:
			roots[row.node]=true
	for row in items.values():
		var node:Node3D=row.node
		if row.kind in [PART,ASSEMBLY,ISLAND,CHILD] or row.has("child"):
			var owner_node:Node=target(row)
			var covered:=false
			while owner_node and owner_node!=town:
				if roots.has(owner_node):
					covered=true
					break
				owner_node=owner_node.get_parent()
			if covered:continue
		if row.has("piece"):
			if action!="style":
				town.components.edit(row,units,action,delta,Basis(rotation_axis,angle).scaled(Vector3.ONE*factor))
			continue
		if row.has("child"):
			var orig=node.get_meta("linyuan_child_edits",{}).get(str(node.get_path_to(row.child)))
			var op:Variant=null
			if action=="delete":op=false
			elif action!="reset":op=_transform(row.child,delta,angle,factor,true)
			children.append([node,row.child,op,orig])
			continue
		if row.kind==EDGE:
			if roots.has(node) and action!="style" and action!="reset":
				continue
			if not edges.has(node):
				edges[node]=node.edge_edits.duplicate(true)
			_edit_edge(row,edges[node],action,delta,angle,factor,style)
			continue
		if row.kind==PART:
			var house:=node.get_parent()
			if not pieces.has(house):
				pieces[house]=house.layout_edits.duplicate(true)
			var key:=str(node.get_meta("layout_key",node.name))
			if action=="reset":
				pieces[house].erase(key)
			elif action=="delete":
				pieces[house][key]=false
			else:
				pieces[house][key]=_transform(node,delta,angle,factor,true)
			continue
		if action=="style" and row.kind==ROAD:
			changes.append([node,"edge_style",style])
			continue
		if action=="reset" and node.has_meta("linyuan_component_edits"):
			for path in node.get_meta("linyuan_component_edits"):
				var target_draw:=node.get_node_or_null(NodePath(path)) as MeshInstance3D
				if target_draw:units[target_draw.get_instance_id()]=[town.components.batch(node,target_draw),{}]
		if action=="reset" and node.has_meta("linyuan_child_edits"):
			for path in node.get_meta("linyuan_child_edits"):
				var sub:=node.get_node_or_null(NodePath(path))
				if sub:children.append([node,sub,null,node.get_meta("linyuan_child_edits")[path]])
		if action=="reset" and row.kind in [ROAD,HOUSE]:
			if row.kind==ROAD:
				edges[node]={}
			elif Focus.is_house(node):
				pieces[node]={}
			continue
		if action in ["style","reset"]:
			continue
		var parent:=node.get_parent()
		var skip:=false
		while parent!=town and parent:
			if roots.has(parent):
				skip=true
			parent=parent.get_parent()
		if skip:
			continue
		if action=="delete":
			deletes.append(node)
		elif node is Surface and factor!=1.:
			var curve:=node.curve.duplicate(true) as Curve3D
			var center:=node.to_local(_pivot(node))
			for i in curve.point_count:
				var v:Vector3=curve.get_point_position(i)
				curve.set_point_position(i,center+(v-center)*Vector3(factor,1.,factor))
				curve.set_point_in(i,curve.get_point_in(i)*factor)
				curve.set_point_out(i,curve.get_point_out(i)*factor)
			changes.append([node,"curve",curve])
			if row.kind==ROAD:
				var offsets:=Cuts.offsets(curve).duplicate()
				for k in offsets:offsets[k]*=factor
				Cuts.save_offsets(curve,offsets)
				if node.terminal_widths!=Vector2.ZERO:
					changes.append([node,"terminal_widths",node.terminal_widths*factor])
				changes.append([node,"width",clampf(node.width*factor,.25,24.)])
		else:
			changes.append([node,"transform",_transform(node,delta,angle,factor,false)])
	for node in edges:
		changes.append([node,"edge_edits",edges[node]])
	for node in pieces:
		changes.append([node,"layout_edits",pieces[node]])
	if changes.is_empty() and deletes.is_empty() and units.is_empty() and children.is_empty():
		issue="请先选中对象"
		return false
	var undo:=plugin.get_undo_redo()
	undo.create_action(preload("profile.gd").EDITOR_LABEL+" · "+action,UndoRedo.MERGE_DISABLE,town)
	for edit in changes:
		if edit[0] is Surface and edit[1]=="transform":
			_prioritize(undo,edit[0])
		undo.add_do_property(edit[0],edit[1],edit[2])
		undo.add_undo_property(edit[0],edit[1],edit[0].get(edit[1]))
	for pair in units.values():
		undo.add_do_method(town.components,"save_edit",pair[0],pair[1])
		undo.add_undo_method(town.components,"save_edit",pair[0],pair[0].edits)
	for pair in children:
		undo.add_do_method(town.components,"apply_child",pair[0],pair[1],pair[2])
		undo.add_undo_method(town.components,"apply_child",pair[0],pair[1],pair[3])
	undo.add_do_method(self,"invalidate")
	undo.add_undo_method(self,"invalidate")
	deletes.sort_custom(func(a,b):return a.get_index()>b.get_index())
	for n in deletes:
		undo.add_do_method(n.get_parent(),"remove_child",n)
		undo.add_undo_reference(n)
	for i in range(deletes.size()-1,-1,-1):
		var n:Node3D=deletes[i]
		undo.add_undo_method(self,"_restore",n.get_parent(),n,n.get_index(),_links(n),town)
	undo.commit_action()
	if action=="delete":
		clear()
		sync_selection()
	return true

func apply_field(key:String,value:Variant,fixed_terminals:=false) -> bool:
	clean()
	var targets:=[]
	for row in items.values():
		if row.kind in [ROAD,PAD] and (key in ["finish","grade_blend"] or (key=="rim_width" and row.kind==PAD) or (key=="width" and row.kind==ROAD)):
			if key=="width" and row.node.curve and row.node.curve.has_meta(Cuts.KEY):
				var path:Path3D=row.node
				if not Cuts.profile(path.curve,value,path.joints,Cuts.locks(path.curve)).get("valid",false):
					issue="%s 的转角过紧，请减小宽度或调整截面方向"%path.name
					return false
			targets.append(row.node)
	if targets.is_empty():
		issue="请先选中对应道路或铺面"
		return false
	var undo:=plugin.get_undo_redo()
	undo.create_action(preload("profile.gd").EDITOR_LABEL+" · 调整整路宽度" if key=="width" else preload("profile.gd").EDITOR_LABEL+" · 修改铺装",UndoRedo.MERGE_DISABLE,town)
	for n in targets:
		if key=="width" and not fixed_terminals and n.terminal_widths!=Vector2.ZERO and not n.curve.closed:
			undo.add_do_property(n,"terminal_widths",Vector2.ZERO)
			undo.add_undo_property(n,"terminal_widths",n.terminal_widths)
		undo.add_do_property(n,key,value)
		undo.add_undo_property(n,key,n.get(key))
	undo.commit_action()
	return true

func refresh() -> void:
	invalidate()
	clean()
	if is_instance_valid(focus.house):
		focus.refresh()
	for row in items.values():
		if row.kind==EDGE:
			row.block=row.node.edge_by_id.get(row.block.id,row.block)

func grade(mode:String,value:=0.) -> bool:
	clean()
	var paths: Array[Path3D]=[]
	for row in items.values():
		if row.kind in [ROAD,PAD] and row.node.curve:
			paths.append(row.node)
	if paths.is_empty() or (mode=="selected" and (paths.size()!=1 or control<0 or control>=paths[0].curve.point_count)):
		issue="请先选中控制点" if mode=="selected" else "请先点选道路或地台"
		return false
	var undo:=plugin.get_undo_redo()
	undo.create_action(preload("profile.gd").EDITOR_LABEL+" · 调整路径与地台标高",UndoRedo.MERGE_DISABLE,town)
	for node in paths:
		var curve:=Heights.adjusted(node,mode,control,value)
		_prioritize(undo,node)
		undo.add_do_property(node,"curve",curve)
		undo.add_undo_property(node,"curve",node.curve)
		for key in ["grade_terrain","control_grading","follow_ground"]:
			if not node.get(key):
				undo.add_do_property(node,key,true)
				undo.add_undo_property(node,key,false)
	undo.commit_action()
	return true
