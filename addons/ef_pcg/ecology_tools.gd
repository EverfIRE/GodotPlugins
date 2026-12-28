@tool
extends RefCounted
## No edits until a complete gesture is committed. The same queries serve the
## viewport, conflict preview and regression tests.
const Ecology = preload("res://addons/ef_pcg/ecology_profile.gd")
const Layer = preload("res://addons/ef_pcg/ecology_layer.gd")
var town: Node3D
var meadow: Node3D
var forest: Node3D
var layer: Layer
var ground: Node3D
var selected := {}
var show_roots := false
var current := "tree"
var issue := ""
# Index tree crowns in map space, then intersect the eight corners of
# the screen rectangle at the lowest and highest selectable Y.
var _bins:={}
var _signature:=0
var _cache:={}
var _levels:={}
const CELL:=8.

func selectable(kind:String) -> Dictionary:
	var stamp:=hash([forest.instance_poses,forest._edits._items.size()])
	if stamp!=_signature:
		_cache.clear()
		_signature=stamp
	if _cache.has(kind):
		return _cache[kind]
	var all:Dictionary=forest.selectable_trees() if kind=="tree" else forest.selectable_details()
	if kind=="detail" and town.get("scatter_details"):
		all.merge(town.scatter_details.selectable())
	_cache[kind]=all
	var bins:={}
	var low:=INF
	var high:=-INF
	for id in all:
		var entry:Dictionary=all[id]
		var p:Vector3=entry.pose.origin
		var bounds:AABB
		if kind=="tree":
			bounds=entry.pose*forest._palette[entry.species].bounds
		else:
			bounds=detail_bounds(id,entry)
		var center:=bounds.get_center()
		low=minf(low,minf(p.y,bounds.position.y))
		high=maxf(high,maxf(bounds.end.y,p.y+bounds.size.y))
		if kind=="tree" or is_pebble(entry):
			for x in range(floori(bounds.position.x/CELL),floori(bounds.end.x/CELL)+1):
				for z in range(floori(bounds.position.z/CELL),floori(bounds.end.z/CELL)+1):
					bins.get_or_add(Vector2i(x,z),[]).append(id)
			continue
		var key:=Vector2i(floori(p.x/CELL),floori(p.z/CELL))
		bins.get_or_add(key,[]).append(id)
		var alt:=Vector2i(floori(center.x/CELL),floori(center.z/CELL))
		if alt!=key:
			bins.get_or_add(alt,[]).append(id)
	_bins[kind]=bins
	_levels[kind]=Vector2(low-1.,high+1.)
	return all

func nearby(cam:Camera3D,area:Rect2,kind:String) -> Dictionary:
	var all:=selectable(kind)
	if all.is_empty():
		return all
	var limits:Vector2=_levels[kind]
	var inv:=town.global_transform.affine_inverse()
	var bounds:=Rect2()
	var first:=true
	var sign_y:=0.
	for pixel in [area.position,area.end,Vector2(area.position.x,area.end.y),Vector2(area.end.x,area.position.y)]:
		var pos:Vector3=inv*cam.project_ray_origin(pixel)
		var ray:Vector3=inv.basis*cam.project_ray_normal(pixel)
		if absf(ray.y)<.02 or sign_y*ray.y<0.:
			return all
		sign_y=ray.y
		for y in [limits.x,limits.y]:
			var p:Vector3=pos+ray*((y-pos.y)/ray.y)
			var at:=Vector2(p.x,p.z)
			bounds=Rect2(at,Vector2.ZERO) if first else bounds.expand(at)
			first=false
	var bin:Dictionary=_bins[kind]
	var box:=bounds.grow(.2)
	if box.get_area()>CELL*CELL*bin.size():
		return all
	var result:={}
	for x in range(floori(box.position.x/CELL),floori(box.end.x/CELL)+1):
		for z in range(floori(box.position.y/CELL),floori(box.end.y/CELL)+1):
			for id in bin.get(Vector2i(x,z),[]):
				result[id]=all[id]
	return result

func attach(root: Node3D) -> void:
	_cache.clear()
	town = root
	layer = root.ecology
	meadow = root.get_node("MeadowSward")
	forest = root.get_node("Woodland")
	ground = root.get_node("EditableGround")
	selected.clear()
	layer.patched.connect(_reconcile)

func _reconcile(batch: Dictionary, _previous: Dictionary) -> void:
	_cache.clear()
	for id in selected.keys():
		if not batch.has(id):
			continue
		if batch[id] == null:
			var kind:String=selected[id].kind
			if kind in ["tree","detail"] and selectable(kind).has(id):
				selected[id]=selectable(kind)[id]
			else:
				selected.erase(id)
		elif batch[id].get("deleted",false):
			selected.erase(id)
		else:
			selected[id] = batch[id]

func floor_y(p: Vector2) -> float:
	var pos := town.to_global(Vector3(p.x,0,p.y))
	var h: float = ground.data.get_height(pos)
	return h - town.global_position.y if is_finite(h) else NAN

func hit(camera: Camera3D, pixel: Vector2) -> Vector2:
	var ray := camera.project_ray_normal(pixel)
	if absf(ray.y) < .015:
		return Vector2.INF
	var start := camera.project_ray_origin(pixel)
	var distance := -start.y/ray.y
	for step in range(8):
		var pos := start + distance * ray
		var y: float = ground.data.get_height(pos)
		if not is_finite(y):
			return Vector2.INF
		distance += (y-pos.y)/ray.y
		if absf(y-pos.y)<.006:
			break
	if distance < 0.:
		return Vector2.INF
	var local := town.to_local(start+distance*ray)
	return Vector2(local.x,local.z)

func allowed(p: Vector2) -> bool:
	issue = ""
	if not p.is_finite() or not is_finite(floor_y(p)):
		issue = "地形外或空洞，已保留原位置"
	elif Layer.reserved(p,current=="tree"):
		issue = "战斗净空或受保护视线，已保留原记录"
	elif meadow.cells._growth(p)<.18:
		issue = "建筑地面或占地内不能种植"
	elif meadow.cells.on_paving(p,false) or meadow.cells.restricted(p):
		issue = "硬铺或通道内不能种植"
	return issue.is_empty()

func grass_in(box: Rect2) -> Dictionary:
	var result := {}
	for key in meadow.cells._keys(box):
		if not meadow._sectors.has(key):
			continue
		var cell: Dictionary = meadow.cells.page(key)
		for id in cell.extra:
			var r: Dictionary = layer.records[id]
			if box.has_point(Layer.point(r)):
				result[id] = r
		for i in cell.slots:
			var pose: Transform3D = meadow.cells.candidate_pose(key,i)
			var p := Vector2(pose.origin.x,pose.origin.z)
			if not box.has_point(p):
				continue
			var brush: Color = town.paint.sample(p)
			var base:float=meadow.cells._growth(p)
			var growth: float = minf(base,lerpf(base,brush.b*.8,brush.a))
			if growth <= .186364 or meadow.cells.on_paving(p,false):
				continue
			pose.origin.y = floor_y(p)
			if not is_finite(pose.origin.y):
				continue
			result[Layer.candidate(key,i)] = {"kind":"grass","source_cell":key,"index":i,"pose":pose}
	return result

func world(p: Vector2) -> Vector3:
	var h := floor_y(p)
	return town.to_global(Vector3(p.x, h if is_finite(h) else 0., p.y))

func detail_bounds(id:String,item:Dictionary) -> AABB:
	if forest._edits._items.has(id):
		var draw:MultiMeshInstance3D=forest._edits._items[id].draw
		return item.pose*draw.multimesh.mesh.get_aabb()
	return item.pose*town.scatter_details.boxes[id]

# Ray tests use one shared triangle BVH per model, never a collider per tree.
# A split batch has two draw calls, but only one ID per source slot.
var _crowns:={}
var closest_depth:=INF
var _portrait:Image

func _portrait_depth(quad:QuadMesh,origin:Vector3,ray:Vector3,view:Vector3,ortho:bool) -> float:
	# Same view quantisation and cutout as canopy_distance.gdshader. QuadMesh
	# itself is a unit square, expanded and rotated only on the GPU.
	var mat:=quad.material as ShaderMaterial
	var diameter:float=mat.get_shader_parameter("diameter")
	var center:=Vector3.UP*float(mat.get_shader_parameter("centre_height"))
	var local_view:=(-ray if ortho else view-center).normalized()
	var yaw:=posmod(roundi(atan2(local_view.x,local_view.z)*4./PI),8)
	var pitch:=clampi(roundi(asin(clampf(local_view.y,-1.,1.))*8./PI),0,4)
	var a:=yaw*PI*.25
	var e:=pitch*PI*.125
	var normal:=Vector3(sin(a)*cos(e),sin(e),cos(a)*cos(e))
	var right:=Vector3(cos(a),0.,-sin(a))
	var denom:=ray.dot(normal)
	if absf(denom)<.00001:return INF
	var t:float=(center-origin).dot(normal)/denom
	var delta:Vector3=(origin+t*ray-center)/diameter
	var uv:=Vector2(.5+delta.dot(right),.5-delta.dot(normal.cross(right)))
	if t<0. or not Rect2(0.,0.,1.,1.).has_point(uv):return INF
	if not _portrait:
		_portrait=forest.PORTRAITS.get_image()
		if _portrait and _portrait.is_compressed() and _portrait.decompress()!=OK:
			_portrait=null
	if not _portrait:return INF
	var tile:=Vector2(yaw,int(mat.get_shader_parameter("atlas_row"))*5+pitch)
	var pixel:=Vector2i((tile+uv)*Vector2(_portrait.get_size())/Vector2(8,40))
	return t if _portrait.get_pixelv(pixel).a>=.38 else INF

func tree_depth(id:String,item:Dictionary,origin:Vector3,ray:Vector3,cam:Camera3D) -> float:
	var frame:Transform3D=town.global_transform*item.pose
	if absf(frame.basis.determinant())<.00000001:return INF
	var inv:=frame.affine_inverse()
	var start:=inv*origin
	var dir:=inv.basis*ray
	var proto=forest._palette[item.species]
	if proto.bounds.grow(.065).intersects_ray(start,dir)==null:return INF
	var mesh:Mesh=proto.meshes[1]
	if not forest._overlay.has(id) and forest._edits._items.has(id):
		var obj:Dictionary=forest._edits._items[id]
		var batch=obj.batch
		if batch:
			mesh=proto.meshes[0] if batch.close_indices.has(obj.slot) else batch.draw.multimesh.mesh
	if mesh is QuadMesh:
		return _portrait_depth(mesh,start,dir,inv*cam.global_position,cam.projection==Camera3D.PROJECTION_ORTHOGONAL)
	if not _crowns.has(mesh):
		_crowns[mesh]=mesh.generate_triangle_mesh()
	var faces:TriangleMesh=_crowns[mesh]
	if not faces:return INF
	var cut:=faces.intersect_ray(start,dir.normalized())
	return INF if cut.is_empty() else origin.distance_to(frame*cut.position)

var precise_hit:=false
var hits:=[]
static func is_pebble(item:Dictionary) -> bool:
	var species:=str(item.get("species",""))
	return species in Ecology.PEBBLES or species.begins_with("river_stone")

func _touches_box(cam:Camera3D,screen:Rect2,bounds:AABB) -> bool:
	var corners:=PackedVector2Array()
	for i in 8:
		var pt:=town.to_global(bounds.get_endpoint(i))
		if cam.is_position_behind(pt):continue
		var pixel:=cam.unproject_position(pt)
		if screen.has_point(pixel):return true
		corners.append(pixel)
	if corners.size()<3:return false
	var hull:=Geometry2D.convex_hull(corners)
	if Geometry2D.is_point_in_polygon(screen.get_center(),hull):return true
	for i in range(1,hull.size()):
		var edge:=hull[i]-hull[i-1]
		var hit:=screen.position
		for offset in [Vector2(screen.size.x,0),Vector2(0,screen.size.y),Vector2(-screen.size.x,0),Vector2(0,-screen.size.y)]:
			if Geometry2D.segment_intersects_segment(hull[i-1],hull[i-1]+edge,hit,hit+offset)!=null:return true
			hit+=offset
	return false

func pick(cam: Camera3D, screen: Rect2, append: bool, only_pebbles:=false) -> void:
	var point := screen.size.length() <= 5.
	var result := {}
	var best := INF
	precise_hit=false
	closest_depth=INF
	var pixel:=screen.get_center()
	var eye:=cam.project_ray_origin(pixel)
	var dir:=cam.project_ray_normal(pixel)
	hits.clear()
	var scored:=[]
	var target := hit(cam,screen.get_center())
	if current == "patch":
		for id in layer.strokes():
			var item: Dictionary = layer.records[id]
			for p: Vector2 in item.points:
				if (point and p.distance_to(target)<item.radius) or (not point and screen.has_point(cam.unproject_position(world(p)))):
					if point:
						result.clear()
					result[id] = item
					break
	else:
		var pool := {}
		if current in ["tree","detail"]:
			pool=nearby(cam,screen.grow(46. if point else .5),current)
		else:
			if not target.is_finite():
				return
			var box := Rect2(target,Vector2.ZERO).grow(.55)
			if not point:
				for corner in [screen.position,screen.end,Vector2(screen.position.x,screen.end.y),Vector2(screen.end.x,screen.position.y)]:
					var p := hit(cam,corner)
					if p.is_finite():
						box = box.expand(p)
				if box.get_area() > 1200:
					issue = "框选过大，大片草地请使用草皮笔刷"
					return
			pool = grass_in(box.grow(.3))
		for id in pool:
			var item: Dictionary = pool[id]
			if only_pebbles and not is_pebble(item):continue
			if not point and current=="detail" and is_pebble(item):
				if _touches_box(cam,screen,detail_bounds(id,item)):result[id]=item
				continue
			var pos: Vector3 = town.to_global(item.pose.origin)
			if current=="tree" and point:
				var depth:=tree_depth(id,item,eye,dir,cam)
				if is_finite(depth):
					scored.append([depth,id,item])
					closest_depth=minf(closest_depth,depth)
					continue
			if cam.is_position_behind(pos):
				continue
			var base := cam.unproject_position(pos)
			if not point:
				if screen.has_point(base):
					result[id] = item
				continue
			var height := .1
			if current == "tree":
				height = forest._palette[item.species].bounds.size.y * item.pose.basis.get_scale().y * .9
			elif current=="detail":
				var box:=detail_bounds(id,item)
				height=box.size.y
				pos=town.to_global(box.get_center()-Vector3.UP*height*.5)
				base=cam.unproject_position(pos)
			var top := cam.unproject_position(pos+Vector3.UP*height)
			var d := Geometry2D.get_closest_point_to_segment(screen.get_center(),base,top).distance_to(screen.get_center())
			if current=="tree":
				# Trunks, tiny silhouettes and gaps between branches have a small
				# screen-space tolerance, always behind a genuine canopy hit.
				if d<=clampf(top.distance_to(base)*.13,7.,19.):
					scored.append([100000.+d,id,item])
				continue
			if current=="detail":
				var bounds:=detail_bounds(id,item)
				var ray:=cam.project_ray_normal(screen.get_center())
				var origin:=cam.project_ray_origin(screen.get_center())
				var cut=(town.global_transform*bounds).grow(.024).intersects_ray(origin,ray)
				if cut!=null:
					closest_depth=minf(closest_depth,eye.distance_to(cut))
					d=-100.+minf(d*.28,26.)+minf(origin.distance_to(cut)*.003,4.)
				elif d>clampf(top.distance_to(base)*.18,6.,14.):
					continue
				if item.species=="落叶":
					if d>=0.:continue
					d+=95.
				if item.species=="卵石" and d>3.:continue
				scored.append([d,id,item])
			if d < best and d < clampf(top.distance_to(base)*.2,13.,45.):
				best = d
				precise_hit=d< -10.
				result = {id:item}
		if not scored.is_empty():
			scored.sort_custom(func(a,b):return a[0]<b[0])
			if current=="tree":
				var front:Array=scored[0]
				result={front[1]:front[2]}
				precise_hit=is_finite(closest_depth)
			# Tab must reach every overlapping part, even in dense crop batches.
			for hit_row in scored:
				hits.append({hit_row[1]:hit_row[2]})
	if not append:
		selected.clear()
	for id in result:
		if append and selected.has(id):
			selected.erase(id)
		else:
			selected[id] = result[id]

func plant(p: Vector2, species: String) -> Dictionary:
	if not allowed(p):
		return {}
	var record := {"kind":current,"pose":Transform3D(Basis.IDENTITY,Vector3(p.x,floor_y(p),p.y))}
	if current == "tree":
		record.species = species
	return {Layer.fresh(current): record}

func stroke(points: PackedVector2Array,radius: float,dry: float,density: float,strength: float,erase: bool) -> Dictionary:
	if points.is_empty():
		return {}
	for key in layer.strokes():
		var old: Dictionary = layer.records[key]
		if not old.get("locked",false):
			continue
		for p: Vector2 in points:
			for q: Vector2 in old.points:
				if p.distance_to(q) < old.radius+radius:
					issue = "笔触与锁定草皮相交"
					return {}
	return {Layer.fresh("patch"): {"kind":"patch","points":points,"order":layer.next_order,"erase":erase,
			"radius":radius,"dry":dry,"density":density,"strength":strength}}

# A selection on untouched ground is only a preview. No resource is dirtied
# until the first real edit. A moved patch leaves a local density exclusion.
func select_ground(at: Vector2, radius: float) -> void:
	if not at.is_finite() or not is_finite(floor_y(at)) or meadow.cells.on_paving(at,false):
		return
	var density := clampf(float(meadow.cells._growth(at))/.8,0.,1.)
	var draft := stroke(PackedVector2Array([at]),radius,-1.,density,1.,false)
	for id in draft:
		draft[id].draft = true
		selected[id] = draft[id]

func set_patch(dry: float, density: float, strength: float) -> Dictionary:
	var batch := {}
	for id in selected:
		var item: Dictionary = selected[id].duplicate(true)
		if item.kind != "patch" or item.get("locked",false):
			continue
		item.erase("draft")
		item["erase"]=false
		item.strength = strength
		if dry>=0.:
			item.dry = dry
		if density>=0.:
			item.density = density
		batch[id] = item
	return batch

func change(action: String, offset := Vector2.ZERO, angle := 0., scale := 1., rise := 0., rotation_axis:=Vector3.UP) -> Dictionary:
	issue=""
	var batch := {}
	for id in selected:
		var item: Dictionary = selected[id].duplicate(true)
		var draft := item.has("draft")
		item.erase("draft")
		if draft and action=="delete":
			item.density = 0.
			batch[id] = item
			continue
		if draft and action=="reset":
			continue
		if action == "lock":
			item.locked = not item.get("locked",false)
		elif item.get("locked",false):
			issue="对象已锁定，可在草木面板解锁"
			continue
		elif action == "reset":
			batch[id] = null
			continue
		elif action == "delete":
			if id.contains("/"):
				batch[id] = null
				continue
			item.deleted = true
		elif item.kind == "patch":
			if draft and action=="move" and offset.length()>.01:
				var cut := item.duplicate(true)
				cut.density = 0.
				cut.order = layer.next_order+batch.size()
				batch[Layer.fresh("patch")] = cut
				item.order = cut.order+1
			var points: PackedVector2Array = item.points
			var center := Layer.bounds(item).get_center()
			for i in points.size():
				points[i] = center+(points[i]-center).rotated(angle)*scale+offset
				if not is_finite(floor_y(points[i])):
					issue = "草皮超出地形"
					return {}
			item.points = points
			item.radius = clampf(item.radius*scale,.12,24.)
			if stroke(points,item.radius,item.dry,item.density,item.strength,item.get("erase",false)).is_empty():
				return {}
		else:
			var dest := Layer.point(item)+offset
			var y:=floor_y(dest)
			if item.kind in ["tree","detail"] and dest.is_finite() and not is_finite(y):
				# Distant trees and rocky outcrops extend beyond the Terrain3D tiles.
				y=item.pose.origin.y
			elif not is_finite(y):
				issue="超出有效地形"
				return {}
			if item.kind=="grass" and not allowed(dest):
				return {}
			var pose: Transform3D = item.pose
			if item.kind in ["tree","detail"]:
				var old_y:=floor_y(Layer.point(item))
				if is_finite(old_y) and is_finite(floor_y(dest)):
					y+=pose.origin.y-old_y
			if action=="axis" or (offset.is_zero_approx() and action in ["rotate","larger","smaller"]):
				y=pose.origin.y+rise
			if item.kind=="grass":
				item.height_bias=y-floor_y(dest)
			pose.origin = Vector3(dest.x,y,dest.y)
			pose.basis = Basis(rotation_axis,angle) * pose.basis * scale
			if scale!=1. and (pose.basis.get_scale().y < .02 or pose.basis.get_scale().y > 18.):
				issue = "缩放超出范围"
				return {}
			item.pose = pose
		if item.kind=="tree" and not item.get("deleted",false):
			# Plant/scatter rules never erase a deliberate gesture.
			item.manual_placement=true
		batch[id] = item
	return batch
