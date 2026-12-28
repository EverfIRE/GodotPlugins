@tool
extends RefCounted
## Piece transforms are stored relative to their original draw. A mesh shared by
## two instances is never modified. Only affected draws need a private buffer.
const META:=&"linyuan_component_edits"
const ASSEMBLY:=11
const ISLAND:=12
const MARKER:=13
var town:Node3D
var batches:={}
var _topology:={}
var _ray_cache:={}
const CHILD:=&"linyuan_child_edits"
var _originals:={}

func attach(root:Node3D) -> void:
	town=root
	if Engine.is_editor_hint():_site_handles()
	for n in town.find_children("*","Node3D",true,false):
		if n.owner==town and (n.has_meta(META) or n.has_meta(CHILD)):
			restore(n)

func restore(carrier:Node3D) -> void:
	for path in carrier.get_meta(CHILD,{}):
		var n:=carrier.get_node_or_null(NodePath(path)) as Node3D
		if n:apply_child(carrier,n,carrier.get_meta(CHILD)[path])
	var records:Dictionary=carrier.get_meta(META,{})
	for path in records:
		var draw:=carrier.get_node_or_null(NodePath(path)) as MeshInstance3D
		if draw and supports(draw):
			apply(batch(carrier,draw),records[path])

static func supports(draw:MeshInstance3D) -> bool:
	return draw.mesh is ArrayMesh and not draw.mesh.has_meta("scatter_groups") and not draw.has_meta("layout_key")

func mesh_of(draw:MeshInstance3D) -> Mesh:
	var data:Dictionary=batches.get(draw.get_instance_id(),{})
	return data.get("mesh",draw.mesh)

func ray_mesh(draw:MeshInstance3D) -> TriangleMesh:
	var mesh:=mesh_of(draw)
	if not _ray_cache.has(mesh):
		_ray_cache[mesh]=mesh.generate_triangle_mesh()
	return _ray_cache[mesh]

static func _root(parent:PackedInt32Array,id:int) -> int:
	while parent[id]!=id:
		parent[id]=parent[parent[id]]
		id=parent[id]
	return id

# Join disconnected faces that share the same corners, including hard normal
# seams. Never use proximity between object centres to weld separate objects.
func _decode(source:ArrayMesh) -> Dictionary:
	if _topology.has(source):return _topology[source]
	var face_to_piece:=PackedInt32Array()
	var boxes:=[]
	var starts:=[]
	var slots:=[]
	var offset:=0
	for surf in source.get_surface_count():
		var arr:=source.surface_get_arrays(surf)
		var pos:PackedVector3Array=arr[Mesh.ARRAY_VERTEX]
		var indices:PackedInt32Array=arr[Mesh.ARRAY_INDEX] if arr[Mesh.ARRAY_INDEX]!=null else PackedInt32Array(range(pos.size()))
		var corners:={}
		var parent:=PackedInt32Array(range(pos.size()))
		for i in pos.size():
			var corner:=Vector3i((pos[i]*4000.).round())
			parent[i]=corners.get_or_add(corner,i)
		for j in range(0,indices.size(),3):
			var head:=_root(parent,indices[j])
			parent[_root(parent,indices[j+1])]=head
			parent[_root(parent,indices[j+2])]=head
		var ids:={}
		var tags:=PackedInt32Array()
		tags.resize(pos.size())
		tags.fill(-1)
		for j in range(0,indices.size(),3):
			var anchor:=_root(parent,indices[j])
			if not ids.has(anchor):
				ids[anchor]=boxes.size()
				boxes.append(AABB(pos[indices[j]],Vector3.ZERO))
				starts.append(Vector2i(surf,j/3))
			var id:int=ids[anchor]
			face_to_piece.append(id)
			for k in range(j,j+3):
				var index:=indices[k]
				if tags[index]<0:
					tags[index]=id
					boxes[id]=boxes[id].expand(pos[index])
		slots.append([tags,indices,offset])
		offset+=indices.size()/3
	var result:={"source":source,"faces":face_to_piece,"boxes":boxes,"starts":starts,"slots":slots}
	_topology[source]=result
	return result

func _hulls(carrier:Node3D,draw:MeshInstance3D) -> Array:
	var found:=[]
	var local:=draw.global_transform.affine_inverse()
	for col:CollisionShape3D in carrier.find_children("*","CollisionShape3D",true,false):
		if not col.shape or col.owner==town or col.has_meta("pcg_proxy"):continue
		var owner:=col.get_parent()
		while owner and owner!=carrier and owner!=draw and not owner is MeshInstance3D and owner.owner!=town:
			owner=owner.get_parent()
		if owner!=draw and owner!=carrier:continue
		if draw.has_meta("part") and str(col.name)!=str(draw.name):continue
		if draw!=carrier and carrier is MeshInstance3D and owner!=draw:continue
		var box:AABB=local*col.global_transform*col.shape.get_debug_mesh().get_aabb()
		found.append([col,box,col.transform,col.disabled,str(carrier.get_path_to(col))])
	return found

# Semantic groups for the packed loading yard. Ranges are triangle numbers
# within each source surface. The deck, paint, cargo and vehicle are distinct.
static func _yard(asset:String,surf:int,f:int) -> String:
	match asset:
		"E14":
			if f<48:return "短驳停车地台"
			if f<156:return "停车标线"
			if f<1088:return "短驳货车"
			return "车载木箱 1" if f<1172 else "车载木箱 2"
		"E15":
			if f<48:return "托盘地台"
			if f<588:return "木托盘 %d"%(1+(f-48)/108)
			return "红色油桶" if f<1048 else "蓝色油桶"
		"ShippingCases":
			if f<120:return "底托"
			if f<420:return "周转木箱 1"
			if f<720:return "周转木箱 2"
			return "上层木箱"
		"SouthWarehouseYardFixtures":
			if surf==0:
				if f<616:return "出货木箱 1"
				if f<1176:return "上层木箱"
				if f<1708:return "出货木箱 2"
				return "仓前手推车"
			if f<112:return "出货木箱 1"
			if f<224:return "上层木箱"
			if f<336:return "出货木箱 2"
			if f<920:return "仓前手推车"
			return "树池" if f<1140 else "仓前排水篦"
	return ""

static func _closest_hull(box:AABB,hulls:Array) -> int:
	var center:=box.get_center()
	var score:=INF
	var best:=-1
	for i in hulls.size():
		var b:AABB=hulls[i][1]
		var distance:=center.distance_to(center.clamp(b.position,b.end))
		if distance>maxf(.32,minf(.88,b.get_longest_axis_size()*.22)):continue
		var value:=distance*3.+center.distance_to(b.get_center())*.12+absf(box.get_longest_axis_size()-b.get_longest_axis_size())*.045
		if value<score:
			best=i
			score=value
	return best

static func _title(raw:String) -> String:
	for pair in [["IronRail","铁栏"],["Curb","墙基"],["MetalPost","栏杆柱"],["Chair","椅子"],["Bench","长凳"],["Crate","木箱"],["Table","工作台"],["RainButt","水桶"],["Sack","麻袋"],["Gate","大门"],["Light","灯"],["Fixture","设施"]]:
		raw=raw.replace(pair[0],pair[1])
	return raw

func batch(carrier:Node3D,draw:MeshInstance3D) -> Dictionary:
	var key:=draw.get_instance_id()
	if batches.has(key):return batches[key]
	var topology:=_decode(draw.mesh)
	var hulls:=_hulls(carrier,draw)
	var asset:=carrier.scene_file_path.get_file().get_basename()
	var path:=str(carrier.get_path_to(draw))
	var labels:={}
	var tag:=PackedStringArray()
	var groups:={}
	var bound:={}
	var special:=not _yard(asset,0,0).is_empty()
	for i in topology.boxes.size():
		var box:AABB=topology.boxes[i]
		var id:Vector2i=topology.starts[i]
		var semantic:=_yard(asset,id.x,id.y)
		var slug:=""
		var label:=""
		if special:
			label=semantic
			slug="g"+label
		elif draw.has_meta("part") or carrier.get_parent().name==&"TownLanterns":
			slug="node"
			label=str(draw.name)
		else:
			var match_id:=_closest_hull(box,hulls)
			if match_id>=0:
				var hull:Array=hulls[match_id]
				slug="c"+str(hull[4])
				label=_title(str(hull[0].name))
				bound[match_id]=slug
			else:
				# A disconnected unbound island is independently addressable.
				slug="i"+str(i)
				label=str(draw.name)+" · "+str(i+1)
		tag.append(slug)
		groups.get_or_add(slug,[]).append(i)
		labels[slug]=label
	var split:=[]
	if special:
		for i in hulls.size():
			var col:String=hulls[i][4]
			match asset:
				"E14":bound[i]="g短驳停车地台" if col.begins_with("Deck/") else "g短驳货车"
				"E15":
					if col.begins_with("Deck/"):bound[i]="g托盘地台"
					else:split.append(i)
				"ShippingCases":
					if col.ends_with("Hull2"):bound[i]="g上层木箱"
					else:split.append(i)
				"SouthWarehouseYardFixtures":
					if col.contains("CartFrame"):bound[i]="g仓前手推车"
					elif col.contains("UpperBox"):bound[i]="g上层木箱"
					else:split.append(i)
	elif groups.has("node"):
		for i in hulls.size():bound[i]="node"
	# Long continuous kerbs can be split into multiple narrow physics hulls.
	# Bind every overlapping slice of the same family to that member.
	if not special and not groups.has("node"):
		for i in hulls.size():
			if bound.has(i):continue
			var family:=str(hulls[i][0].name).rstrip("0123456789")
			if family not in ["Curb","IronRail","MetalPost"]:continue
			var best:=0.
			var subset:AABB=hulls[i][1]
			for j in bound.keys():
				if str(hulls[j][0].name).rstrip("0123456789")!=family:continue
				for k in groups[bound[j]]:
					var overlap:=subset.intersection(topology.boxes[k]).get_volume()
					if overlap>best:
						best=overlap
						bound[i]=bound[j]
	var data:={"draw":draw,"carrier":carrier,"path":path,"asset":asset,"topo":topology,"labels":labels,
		"tags":tag,"groups":groups,"hulls":hulls,"bound":bound,"split":split,"extras":{},
		"mesh":draw.mesh,"edits":{},"boxes":{}}
	batches[key]=data
	return data

func description(data:Dictionary,part:String) -> String:
	if part.begins_with("f"):
		var i:=int(part.substr(1))
		return str(data.labels[data.tags[i]])+" · 零件 "+str(i+1)
	return data.labels.get(part,part)

func row(data:Dictionary,id:String) -> Dictionary:
	return {"kind":ISLAND if id.begins_with("f") else ASSEMBLY,"node":data.carrier,"draw":data.draw,"piece":id,"data":data}

func for_face(data:Dictionary,face:int,detail:bool) -> Dictionary:
	if face<0 or face>=data.topo.faces.size():return {}
	var i:int=data.topo.faces[face]
	return row(data,"f"+str(i) if detail else data.tags[i])

func list_draw(data:Dictionary,detail:bool) -> Array:
	var rows:=[]
	for id in (data.tags.size() if detail else data.groups):
		var slug:String="f"+str(id) if detail else id
		if not data.edits.get(slug,Transform3D.IDENTITY) is Transform3D:continue
		if detail and data.edits.get(data.tags[id]) is bool:continue
		rows.append(row(data,slug))
	return rows

static func _pose(data:Dictionary,i:int,edits:Dictionary) -> Variant:
	var group=edits.get(data.tags[i],Transform3D.IDENTITY)
	var local=edits.get("f"+str(i),Transform3D.IDENTITY)
	if group is Transform3D and local is Transform3D:return group*local
	return false

func bounds(r:Dictionary) -> AABB:
	var data:Dictionary=r.data
	var slug:String=r.piece
	if data.boxes.has(slug):return data.boxes[slug]
	var box:=AABB()
	var first:=true
	var subset:Array=[int(slug.substr(1))] if slug.begins_with("f") else data.groups.get(slug,[])
	for i in subset:
		var transform=_pose(data,i,data.edits)
		if transform is Transform3D:
			var b:AABB=transform*data.topo.boxes[i]
			box=b if first else box.merge(b)
			first=false
	data.boxes[slug]=box
	return box

func pivot(r:Dictionary) -> Vector3:
	return r.draw.to_global(bounds(r).get_center())

func edit(r:Dictionary,changes:Dictionary,operation:String,delta:Vector3,turn:Basis) -> void:
	var data:Dictionary=r.data
	var entry:Array=changes.get_or_add(data.draw.get_instance_id(),[data,data.edits.duplicate()])
	var current:Dictionary=entry[1]
	var slug:String=r.piece
	if operation=="reset":
		current.erase(slug)
		if data.groups.has(slug):
			for i in data.groups[slug]:current.erase("f"+str(i))
	elif operation=="delete":
		current[slug]=false
	else:
		var frame:Transform3D=data.draw.global_transform
		if slug.begins_with("f"):
			frame=frame*data.edits.get(data.tags[int(slug.substr(1))],Transform3D.IDENTITY)
		var origin:=pivot(r)
		var move:=Transform3D(turn,origin+delta-turn*origin)
		current[slug]=frame.affine_inverse()*move*frame*current.get(slug,Transform3D.IDENTITY)

func save_edit(data:Dictionary,edits:Dictionary) -> void:
	if not is_instance_valid(data.carrier) or not is_instance_valid(data.draw):return
	var carrier:Node3D=data.carrier
	var dict:Dictionary=carrier.get_meta(META,{}).duplicate()
	if edits.is_empty():dict.erase(data.path)
	else:dict[data.path]=edits
	if dict.is_empty():
		if carrier.has_meta(META):carrier.remove_meta(META)
	else:carrier.set_meta(META,dict)
	apply(data,edits)

func _resolve_mesh(data:Dictionary,edits:Dictionary) -> ArrayMesh:
	var source:ArrayMesh=data.topo.source
	if edits.is_empty():return source
	var poses:=[]
	var matrices:=[]
	for i in data.tags.size():
		var t=_pose(data,i,edits)
		poses.append(t)
		matrices.append(t.basis.inverse().transposed() if t is Transform3D else Basis.IDENTITY)
	var anchor:=Vector3.ZERO
	for i in poses.size():
		if poses[i] is Transform3D:
			anchor=poses[i]*data.topo.boxes[i].get_center()
			break
	var out:=ArrayMesh.new()
	for s in source.get_surface_count():
		var arr:=source.surface_get_arrays(s)
		var vertices:PackedVector3Array=arr[Mesh.ARRAY_VERTEX]
		var normals:PackedVector3Array=arr[Mesh.ARRAY_NORMAL] if arr[Mesh.ARRAY_NORMAL]!=null else PackedVector3Array()
		var tangents:PackedFloat32Array=arr[Mesh.ARRAY_TANGENT] if arr[Mesh.ARRAY_TANGENT]!=null else PackedFloat32Array()
		var tags:PackedInt32Array=data.topo.slots[s][0]
		for j in vertices.size():
			var id:=tags[j]
			if id<0:continue
			var t=poses[id]
			if t is bool:
				vertices[j]=anchor
				continue
			if t==Transform3D.IDENTITY:continue
			vertices[j]=t*vertices[j]
			if j<normals.size():normals[j]=(matrices[id]*normals[j]).normalized()
			if 4*j+3<tangents.size():
				var tangent:Vector3=t.basis*Vector3(tangents[j*4],tangents[j*4+1],tangents[j*4+2])
				tangent=tangent.normalized()
				for d in 3:tangents[j*4+d]=tangent[d]
		arr[Mesh.ARRAY_VERTEX]=vertices
		if not normals.is_empty():arr[Mesh.ARRAY_NORMAL]=normals
		if not tangents.is_empty():arr[Mesh.ARRAY_TANGENT]=tangents
		out.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES,arr)
		out.surface_set_material(s,source.surface_get_material(s))
		out.surface_set_name(s,source.surface_get_name(s))
	return out

func _solid_parts(data:Dictionary) -> Array:
	match data.asset:
		"E15":return ["g木托盘 1","g木托盘 2","g木托盘 3","g木托盘 4","g木托盘 5","g蓝色油桶","g红色油桶"]
		"ShippingCases":return ["g周转木箱 1","g周转木箱 2","g底托"]
		"SouthWarehouseYardFixtures":return ["g出货木箱 1","g出货木箱 2"]
	return []

func _relocate(data:Dictionary) -> void:
	var draw:MeshInstance3D=data.draw
	for i in data.bound:
		var h:Array=data.hulls[i]
		var col:CollisionShape3D=h[0]
		if not is_instance_valid(col):continue
		if data.carrier.get_meta(CHILD,{}).has(h[4]):continue
		var change=data.edits.get(data.bound[i],Transform3D.IDENTITY)
		var frame:=col.get_parent_node_3d().global_transform.affine_inverse()*draw.global_transform
		col.transform=frame*change*frame.affine_inverse()*h[2] if change is Transform3D and change!=Transform3D.IDENTITY else h[2]
		col.disabled=h[3] or change is bool
	# The original proxy for multiple barrels, crates or pallets spans all of
	# them. Replace it only when the designer separates the objects.
	var hull_groups:=_solid_parts(data)
	var separate:=hull_groups.any(func(k):return data.edits.has(k))
	for i in data.split:
		var h:Array=data.hulls[i]
		var col:CollisionShape3D=h[0]
		col.disabled=h[3] or separate
		if not separate:continue
		for slug in hull_groups:
			if not data.groups.has(slug):continue
			var shape:CollisionShape3D=data.extras.get(slug)
			if not is_instance_valid(shape):
				shape=CollisionShape3D.new()
				shape.set_meta("pcg_proxy",true)
				var hull:=BoxShape3D.new()
				shape.shape=hull
				col.get_parent().add_child(shape,false,Node.INTERNAL_MODE_BACK)
				data.extras[slug]=shape
			var box:=AABB()
			for index in data.groups[slug]:
				var local:AABB=data.topo.boxes[index]
				box=box.merge(local) if box.has_surface() else local
			shape.shape.size=box.size.max(Vector3(.01,.01,.01))
			var transform=data.edits.get(slug,Transform3D.IDENTITY)
			shape.disabled=transform is bool
			if transform is Transform3D:
				shape.transform=shape.get_parent_node_3d().global_transform.affine_inverse()*draw.global_transform*transform*Transform3D(Basis.IDENTITY,box.get_center())
	if not separate:
		for shape in data.extras.values():
			if is_instance_valid(shape):shape.free()
		data.extras.clear()

func apply(data:Dictionary,edits:Dictionary) -> void:
	var draw:=data.draw as MeshInstance3D
	var old:Mesh=data.mesh
	if old!=data.topo.source:_ray_cache.erase(old)
	data.edits=edits
	data.boxes.clear()
	data.mesh=_resolve_mesh(data,edits)
	if Engine.is_editor_hint():
		# Keep the inherited Mesh resource on the source so PackedScene cannot
		# accidentally serialize a duplicate or apply the same edit twice.
		RenderingServer.instance_set_base(draw.get_instance(),data.mesh.get_rid())
		if draw.material_override:
			RenderingServer.instance_geometry_set_material_override(draw.get_instance(),draw.material_override.get_rid())
		for s in draw.get_surface_override_material_count():
			var material:=draw.get_surface_override_material(s)
			if material:RenderingServer.instance_set_surface_override_material(draw.get_instance(),s,material.get_rid())
	else:
		draw.mesh=data.mesh
	_relocate(data)
	if Engine.is_editor_hint():_update_site(data.carrier)

# Non-rendering children (lamps, trigger hulls) have no mesh to hit.
func apply_child(carrier:Node3D,node:Node3D,change:Variant) -> void:
	if not is_instance_valid(node):return
	var key:=str(carrier.get_path_to(node))
	var old:Array=_originals.get_or_add(node.get_instance_id(),[node.transform,node.visible,node.disabled if node is CollisionShape3D else false])
	var overrides:Dictionary=carrier.get_meta(CHILD,{}).duplicate()
	if change==null:overrides.erase(key)
	else:overrides[key]=change
	if overrides.is_empty():
		if carrier.has_meta(CHILD):carrier.remove_meta(CHILD)
	else:carrier.set_meta(CHILD,overrides)
	node.transform=change if change is Transform3D else old[0]
	node.visible=old[1] and not change is bool
	if node is CollisionShape3D:node.disabled=old[2] or change is bool
	if node.has_meta("pcg_deck"):
		for shape in node.get_children():
			if shape is CollisionShape3D:shape.disabled=change is bool

# Outdoor latch locations are defined in the gameplay catalogue. Editor guides
# use the same parent-relative point and never get packed with the scene.
var sites:={}
const SOCKET:="PCG_SearchSite"
const HANDLE:="PCG_SearchSite/Handle"

func _site_handles() -> void:
	var file: String = preload("profile.gd").SITES
	if file.is_empty(): return
	if not town.has_node("StreetPlots") or not FileAccess.file_exists(file):return
	var locations=JSON.parse_string(FileAccess.get_file_as_string(file))
	if not locations is Array:return
	for entry in locations:
		var n:=town.get_node("StreetPlots").find_child(str(entry.site).replace("W","WestLot"),true,false) as Node3D
		if not n or not n.has_node("Fixtures"):continue
		var pivot:=Node3D.new()
		pivot.name=SOCKET
		n.add_child(pivot,false,Node.INTERNAL_MODE_BACK)
		var handle:=Marker3D.new()
		handle.name="Handle"
		var a:Array=entry.anchor
		handle.position=Vector3(a[0],a[1],a[2])
		pivot.add_child(handle)
		sites[n]={"kind":MARKER,"child":handle,"node":n,"site":entry.label,"anchor":handle.position}
		if n.has_meta(CHILD) or n.has_meta(META):_update_site(n)

func _support_transform(carrier:Node3D,position:Vector3) -> Variant:
	if not carrier.has_meta(META):return Transform3D.IDENTITY
	var best:=.55
	var change:Variant=Transform3D.IDENTITY
	for path in carrier.get_meta(META):
		var mesh:=carrier.get_node_or_null(NodePath(path)) as MeshInstance3D
		if not mesh or not batches.has(mesh.get_instance_id()):continue
		var data:Dictionary=batches[mesh.get_instance_id()]
		var frame:=carrier.global_transform.affine_inverse()*mesh.global_transform
		var point:=frame.affine_inverse()*position
		for i in data.topo.boxes.size():
			var box:AABB=data.topo.boxes[i]
			var d:=point.distance_to(point.clamp(box.position,box.end))+.015*point.distance_to(box.get_center())
			if d>=best:continue
			best=d
			var pose=_pose(data,i,data.edits)
			if pose is Transform3D:change=frame*pose*frame.affine_inverse()
			else:change=false
	return change

func _update_site(n:Node3D) -> void:
	var guide:Dictionary=sites.get(n,{})
	if guide.is_empty() or not is_instance_valid(guide.child):return
	var pivot:Node3D=guide.child.get_parent_node_3d()
	var xform=_support_transform(n,guide.anchor)
	pivot.visible=xform is Transform3D
	if xform is Transform3D:pivot.transform=xform

func site_transform(n:Node3D,pos:Vector3) -> Variant:
	var t=_support_transform(n,pos)
	var offset=n.get_meta(CHILD,{}).get(HANDLE,Transform3D(Basis.IDENTITY,pos))
	if not t is Transform3D or not offset is Transform3D:return false
	return t*offset*Transform3D(Basis.IDENTITY,-pos)

func marker_rows() -> Array:
	return sites.values().filter(func(r):return is_instance_valid(r.node) and r.node.is_inside_tree() and is_instance_valid(r.child) and r.child.is_visible_in_tree())

func release() -> void:
	for guide in sites.values():
		if is_instance_valid(guide.child):guide.child.get_parent().free()
	sites.clear()
	_originals.clear()
	for data in batches.values():
		if is_instance_valid(data.draw) and data.mesh!=data.topo.source and Engine.is_editor_hint():
			RenderingServer.instance_set_base(data.draw.get_instance(),data.topo.source.get_rid())
	batches.clear()
	_topology.clear()
	_ray_cache.clear()
