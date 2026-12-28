@tool
extends RefCounted
## Decode the same prepared interior used by the game. Keep the unedited
## storey as one draw in game. Only the editor needs selectable submeshes.
const Profile = preload("profile.gd")
static var KIT: Resource = Profile.ROOM_KIT
static var SHADER: Shader = Profile.ROOM_SHADER
const PREFIX := "Room_"
var source:Dictionary
var step:float
var bodies:={}
var groups:={}
var seats:={}
var cuts:=[]
var memo:={}
static var _fingerprint:=""

static func signature(height:float) -> String:
	if not KIT: return ""
	if _fingerprint.is_empty():
		_fingerprint=FileAccess.get_md5(KIT.resource_path)+FileAccess.get_md5("res://addons/ef_pcg/room_parts.gd")
	return _fingerprint+str(height)

static func library(house:Node3D) -> String:
	return Profile.PARTS+"%s.res"%str(house.get_meta("linyuan_prototype",house.name)).rstrip("0123456789")

static func supported(house:Node3D) -> bool:
	return KIT != null and KIT.has_meta(str(house.get_meta("linyuan_prototype",house.name)).rstrip("0123456789"))

static func shell_changed(edits:Dictionary) -> bool:
	for k:String in edits:
		if not k.begins_with(PREFIX):
			return true
	return false

static func set_contacts(material:ShaderMaterial,data:Dictionary,edits:Dictionary)->void:
	# Never leave stale baked contact shadows where a fixture used to stand.
	# Keep the other storeys and all object-local AO, even on edited floors.
	var decks:=Vector3.ZERO
	for i in data.meshes.size():
		decks[i]=1.
		if edits.is_empty():continue
		for span in data.meshes[i].get_meta("part_ranges"):
			if not edits.has(span[0]):continue
			var pose=edits[span[0]]
			if not pose is Transform3D or pose!=Transform3D.IDENTITY:
				decks[i]=0.
				break
	material.set_shader_parameter("contact_map",data.contact_map)
	material.set_shader_parameter("decks",Vector4(decks.x,decks.y,decks.z,data.storey_height))

static func fitted(kind:String,level:int,cut:String,has_partition:bool) -> bool:
	if kind=="stairs" or kind=="floor" and level>0:
		return true
	return has_partition and cut=="" and kind in ["wall","trim"]

func setup(house:Node3D,kit:Resource=null) -> void:
	if not kit:
		kit = KIT
	if not kit:
		return
	source=kit.get_meta(str(house.get_meta("linyuan_prototype",house.name)).rstrip("0123456789"))
	step=house.play_data.get_meta("plan").height
	cuts=source.cuts
	if kit==KIT and Engine.is_editor_hint() and ResourceLoader.exists(library(house)):
		var cache:=load(library(house))
		if cache and cache.get_meta("digest","")==signature(step):
			memo=cache.get_meta("parts").duplicate()
	for row in source.solids:
		var shape:Shape3D=row[1]
		var box:=AABB()
		if shape is BoxShape3D:
			box=AABB(-shape.size*.5,shape.size)
		elif shape is ConvexPolygonShape3D:
			box=AABB(shape.points[0],Vector3.ZERO)
			for v in shape.points:
				box=box.expand(v)
		else:
			box=shape.get_debug_mesh().get_aabb()
		box.position+=row[2]
		var level:=clampi(roundi((box.position.y-.14)/step),0,source.meshes.size()-1)
		var name:=str(row[0])
		var type:=name.get_slice("_",0)
		var key:=PREFIX+name
		if type in ["ContinuousWalk","SideString","VoidSide","VoidEnd"]:
			if type in ["VoidSide","VoidEnd"]:
				level=maxi(0,level-1)
			key="stairs_F%d"%(level+1)
		elif type in ["NewSlab","SillRise"]:
			key="floor_F%d"%(level+1)
		else:
			seats.get_or_add(level,{})[key]=box
		bodies[name]=key
		groups[key]=groups[key].merge(box) if groups.has(key) else box

static func _distance(box:AABB,pos:Vector3) -> float:
	var diff:=pos-pos.clamp(box.position,box.end)
	diff.y*=.65
	return diff.length_squared()

func nearest(level:int,point:Vector3,limit:=.68) -> String:
	var best:=limit*limit
	var found:=""
	for id in seats.get(level,{}):
		var box:AABB=groups[id]
		var d:=_distance(box,point)+.00001*box.get_volume()
		if d<best:
			found=id
			best=d
	return found

func _assign(level:int,point:Vector3,kind:int) -> String:
	var floor_id:="floor_F%d"%(level+1)
	var stairs:="stairs_F%d"%(level+1)
	if kind in [79,130] or point.y<level*step+.178 and level>0:
		return floor_id
	if kind==31 or (groups.has(stairs) and groups[stairs].grow(.14).has_point(point)):
		return stairs
	if kind==8:
		return "wall_F%d_inside"%(level+1) if cuts.has(level) else PREFIX+"墙饰_F%d"%(level+1)
	var target:=nearest(level,point,.74)
	if not target.is_empty():
		return target
	return PREFIX+"细部_F%d"%(level+1)

# Preserve complete sets of shared vertices (box faces, rails and rounded
# profiles) when assigning triangles to the nearest authored collision.
func units(level:int) -> Dictionary:
	if memo.has(level):
		return memo[level]
	var mesh:ArrayMesh=source.meshes[level]
	var arrays:=mesh.surface_get_arrays(0)
	# The finished kit records exact chart ownership, including landing guards
	# and worktop tools extending beyond their parent collider.
	if mesh.has_meta("part_ranges"):
		var pieces:={}
		for span in mesh.get_meta("part_ranges"):
			var streams:=[]
			streams.resize(Mesh.ARRAY_MAX)
			for channel in [Mesh.ARRAY_VERTEX,Mesh.ARRAY_NORMAL,Mesh.ARRAY_COLOR,Mesh.ARRAY_TEX_UV,Mesh.ARRAY_TEX_UV2]:
				streams[channel]=arrays[channel].slice(span[1],span[2])
			var ids:PackedInt32Array=arrays[Mesh.ARRAY_INDEX].slice(span[3],span[4])
			for j in ids.size():
				ids[j]-=int(span[1])
			streams[Mesh.ARRAY_INDEX]=ids
			var part:=ArrayMesh.new()
			part.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES,streams)
			pieces[span[0]]=part
		memo[level]=pieces
		return pieces
	var positions:PackedVector3Array=arrays[Mesh.ARRAY_VERTEX]
	var indices:PackedInt32Array=arrays[Mesh.ARRAY_INDEX]
	var colors:PackedColorArray=arrays[Mesh.ARRAY_COLOR]
	var normals:PackedVector3Array=arrays[Mesh.ARRAY_NORMAL]
	if indices.is_empty():
		indices=PackedInt32Array(range(positions.size()))
	var parents:=PackedInt32Array(range(positions.size()))
	for i in range(0,indices.size(),3):
		var first:=_root(parents,indices[i])
		parents[_root(parents,indices[i+1])]=first
		parents[_root(parents,indices[i+2])]=first
	var boxes:={}
	for i in positions.size():
		var root:=_root(parents,i)
		boxes[root]=boxes.get(root,AABB(positions[i],Vector3.ZERO)).expand(positions[i])
	var keys:={}
	for root in boxes:
		keys[root]=_assign(level,boxes[root].get_center(),roundi(colors[root].a*255.))
	var parts:={}
	for i in indices:
		var name:String=keys[parents[i]]
		if not parts.has(name):
			parts[name]=[{},PackedVector3Array(),PackedVector3Array(),PackedColorArray(),PackedInt32Array()]
		var chunk:Array=parts[name]
		if not chunk[0].has(i):
			chunk[0][i]=chunk[1].size()
			chunk[1].append(positions[i])
			chunk[2].append(normals[i])
			chunk[3].append(colors[i])
		chunk[4].append(chunk[0][i])
	var result:={}
	for name in parts:
		var chunk:Array=parts[name]
		var content:=[]
		content.resize(Mesh.ARRAY_MAX)
		content[Mesh.ARRAY_VERTEX]=chunk[1]
		content[Mesh.ARRAY_NORMAL]=chunk[2]
		content[Mesh.ARRAY_COLOR]=chunk[3]
		content[Mesh.ARRAY_INDEX]=chunk[4]
		var piece:=ArrayMesh.new()
		piece.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES,content)
		result[name]=piece
	memo[level]=result
	return result

static func _root(ids:PackedInt32Array,i:int) -> int:
	var head:=i
	while ids[head]!=head:
		head=ids[head]
	while i!=head:
		var prev:=ids[i]
		ids[i]=head
		i=prev
	return head

func rebuild(level:int,edits:Dictionary) -> ArrayMesh:
	var parts:=units(level)
	if not parts.keys().any(func(k):return edits.has(k)):
		return source.meshes[level]
	var points:=PackedVector3Array()
	var uv:=PackedVector2Array()
	var finish:=PackedVector2Array()
	var colors:=PackedColorArray()
	var normals:=PackedVector3Array()
	var indices:=PackedInt32Array()
	for name in parts:
		var pose=edits.get(name,Transform3D.IDENTITY)
		if not pose is Transform3D:
			continue
		var arrays:Array=parts[name].surface_get_arrays(0)
		var offset:=points.size()
		for idx in arrays[Mesh.ARRAY_INDEX]:
			indices.append(idx+offset)
		points.append_array(pose*arrays[Mesh.ARRAY_VERTEX])
		colors.append_array(arrays[Mesh.ARRAY_COLOR])
		if arrays[Mesh.ARRAY_TEX_UV]!=null:
			uv.append_array(arrays[Mesh.ARRAY_TEX_UV])
			finish.append_array(arrays[Mesh.ARRAY_TEX_UV2])
		var basis:Basis=pose.basis.inverse().transposed()
		for n:Vector3 in arrays[Mesh.ARRAY_NORMAL]:
			normals.append((basis*n).normalized())
	if indices.is_empty():
		return null
	var result:=[]
	result.resize(Mesh.ARRAY_MAX)
	result[Mesh.ARRAY_VERTEX]=points
	result[Mesh.ARRAY_NORMAL]=normals
	result[Mesh.ARRAY_COLOR]=colors
	if uv.size()==points.size():
		result[Mesh.ARRAY_TEX_UV]=uv
		result[Mesh.ARRAY_TEX_UV2]=finish
	result[Mesh.ARRAY_INDEX]=indices
	var mesh:=ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES,result)
	return mesh
