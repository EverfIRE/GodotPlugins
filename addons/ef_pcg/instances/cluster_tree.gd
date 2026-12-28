@tool
extends RefCounted
## Sparse 96 / 32 / 10.67 m hierarchy. Bounds include whole instances, even
## across cell boundaries. Keys only partition the tree, never determine visibility.
const Backend = preload("res://addons/ef_pcg/backend.gd")
class Branch:
	var box:AABB
	var children:Dictionary = {}
	var _parent:WeakRef
	var parent:Branch:
		get:return _parent.get_ref() if _parent else null
		set(value):_parent=weakref(value)
	var key:Vector2i
	var dirty:=false
	var count:=0
	var revision:=0

	func invalidate() -> void:
		if dirty:return
		dirty=true
		if parent:parent.invalidate()

	func refit() -> void:
		if not dirty:return
		var first:=true
		count=0
		for child:Branch in children.values():
			child.refit()
			box=child.box if first else box.merge(child.box)
			first=false
			count+=child.count
		dirty=false
		revision+=1

var root:=Branch.new()
var leaves:={}
var tests:=0
var rejected:=0
var pruned:=0
var accepted:=0
var _planes:Array[Plane]=[]
var _abs_normals:=PackedVector3Array()
var _padding:=0.
var _anchor:=Vector3.ZERO
var _range_squared:=INF

# Keep Variant keys and the mutable hierarchy here. The native snapshot only
# stores compact geometry and leaf slots and can be reused across cameras.
var _use_native:bool
var _native:RefCounted
var _snapshot_revision:=-1
var _keys:=[]

func _init(use_native:=true) -> void:
	_use_native=use_native

func backend() -> String:
	return "cpp" if Backend.enabled and _native and _snapshot_revision>=0 else "gdscript"

func clear() -> void:
	root=Branch.new()
	leaves.clear()
	_keys.clear()
	_snapshot_revision=-1
	_native=null

func erase(id:Variant) -> void:
	var node:Branch=leaves.get(id)
	if not node:return
	leaves.erase(id)
	# Do not keep erased RefCounted keys alive until a camera moves.
	if _snapshot_revision>=0:
		_keys.clear()
		_snapshot_revision=-1
	var owner:=node.parent
	owner.children.erase(id)
	while owner!=root and owner.children.is_empty():
		owner.parent.children.erase(owner.key)
		owner=owner.parent
	owner.invalidate()

func put(id:Variant,box:AABB) -> void:
	if leaves.has(id):erase(id)
	var p:=box.get_center()
	var branch:=root
	for size:float in [96.,32.,32./3.]:
		var key:=Vector2i(floori(p.x/size),floori(p.z/size))
		var next:Branch=branch.children.get(key)
		if not next:
			next=Branch.new()
			next.key=key
			next.parent=branch
			branch.children[key]=next
		branch=next
	var leaf:=Branch.new()
	leaf.box=box
	leaf.count=1
	leaf.parent=branch
	branch.children[id]=leaf
	leaves[id]=leaf
	branch.invalidate()

func _pack(node:Branch,depth:int,boxes:PackedVector3Array,ends:PackedInt32Array) -> void:
	for key in node.children:
		var child:Branch=node.children[key]
		var start:=ends.size()
		ends.append(0)
		boxes.append(child.box.position)
		boxes.append(child.box.size)
		if depth==3:
			_keys.append(key)
		else:
			_pack(child,depth+1,boxes,ends)
		ends[start]=ends.size()

func _prepare() -> bool:
	if not _use_native or not Backend.enabled:return false
	if not _native:
		if not ClassDB.class_exists(&"EFPCGClusters"):return false
		_native=ClassDB.instantiate(&"EFPCGClusters")
	if _snapshot_revision!=root.revision:
		_keys.clear()
		var boxes:=PackedVector3Array()
		var ends:=PackedInt32Array()
		_pack(root,0,boxes,ends)
		if not _native.prepare(boxes,ends):
			_snapshot_revision=-1
			_keys.clear()
			return false
		_snapshot_revision=root.revision
	return true

func query(camera:Camera3D,padding:=0.,anchor:=Vector3.ZERO,radius:=INF) -> Dictionary:
	root.refit()
	_padding=padding
	_anchor=anchor
	_range_squared=radius*radius
	tests=0
	rejected=0
	pruned=0
	accepted=0
	_planes=camera.get_frustum()
	_abs_normals.resize(_planes.size())
	var inside:=camera.project_position(camera.get_viewport().get_visible_rect().size*.5,(camera.near+camera.far)*.5)
	for i in _planes.size():
		if _planes[i].distance_to(inside)<0.:_planes[i]=-_planes[i]
		_abs_normals[i]=_planes[i].normal.abs()
	var output:={}
	if root.count==0:return output
	if _prepare():
		var hits:PackedInt32Array=_native.query(_planes,padding,anchor,_range_squared)
		if hits.size()>=3:
			tests=hits[0]
			rejected=hits[1]
			pruned=hits[2]
			accepted=hits.size()-3
			for i in range(3,hits.size()):
				output[_keys[hits[i]]]=true
			return output
	_walk(root,output,(1<<_planes.size())-1,0)
	return output

# Pass only the planes intersecting a parent to its children.
func _walk(node:Branch,output:Dictionary,mask:int,depth:int) -> void:
	for key in node.children:
		var child:Branch=node.children[key]
		var box:=child.box
		var remaining:=mask
		if mask or is_finite(_range_squared):
			tests+=1
			var outside:=false
			if is_finite(_range_squared):
				var delta:=_anchor-_anchor.clamp(box.position,box.end)
				outside=delta.x*delta.x+delta.z*delta.z>_range_squared
			if not outside and mask:
				var center:=box.get_center()
				var half:=box.size*.5
				for i in _planes.size():
					if not (mask & (1<<i)):continue
					var dist:=_planes[i].distance_to(center)+_padding
					var extent:=_abs_normals[i].dot(half)
					if dist < -extent:
						outside=true
						break
					if dist>=extent:remaining &= ~(1<<i)
			if outside:
				rejected+=child.count
				if depth<3:pruned+=1
				continue
		if depth==3:
			output[key]=true
			accepted+=1
		else:
			_walk(child,output,remaining,depth+1)
