@tool
extends RefCounted
## Each mesh keeps the original batch and one stable component number per
## vertex. An edit rebuilds just that batch, always from the immutable source.
const PREFIX := "piece_"
var town: Node3D
var layer: Resource
var batches := {}
var items := {}
var boxes := {}
var manual:={}

# Gameplay trims inherited batches after loading the map. Retain the indices
# of touched slots so those clearances cannot remove a designer's work.
func preserved_indices(draw:MeshInstance3D,ids:PackedInt32Array,ranges:Array) -> PackedInt32Array:
	var tags:Dictionary=manual.get(draw.get_instance_id(),{})
	if tags.is_empty() or not draw.mesh.has_meta("scatter_groups"):return PackedInt32Array()
	var slots:PackedInt32Array=draw.mesh.get_meta("scatter_groups")[0][1]
	var result:=PackedInt32Array()
	var cur:=0
	for index in range(0,ids.size(),3):
		while cur<ranges.size() and index>=ranges[cur+1]:cur+=2
		if cur<ranges.size() and index>=ranges[cur]:continue
		if tags.has(slots[ids[index]]):result.append_array(ids.slice(index,index+3))
	return result

func keep_manual_instances(draw:MultiMeshInstance3D) -> bool:
	var slots:Dictionary=manual.get(draw.get_instance_id(),{})
	if slots.is_empty():return false
	var mm:=draw.multimesh
	var hidden:=Transform3D(Basis.from_scale(Vector3.ONE*.00001),Vector3.DOWN*1000.)
	for i in mm.instance_count:
		if not slots.has(i):mm.set_instance_transform(i,hidden)
	return true

func attach(root:Node3D) -> void:
	town=root
	layer=root.ecology
	var editor:=Engine.is_editor_hint()
	var needed:={}
	for id:String in layer.records:
		if id.begins_with(PREFIX):needed[id.get_slice("_",1)]=true
	if not editor and needed.is_empty():return
	for group in ["RiverGravel","BedrockShoulders","SelectedWildflowers","LeafLitter","SouthExitRockfall","StreetPlots/River","MatureWheatFields","Woodland/SeatedSeamStones"]:
		var parent:=town.get_node_or_null(group)
		if not parent:continue
		for node in parent.find_children("*","GeometryInstance3D",true,false):
			var code:=str(town.get_path_to(node)).md5_text().left(16)
			if not editor and not needed.has(code):continue
			var prefix:=PREFIX+code+"_"
			if node is MeshInstance3D and node.mesh and node.mesh.has_meta("scatter_groups"):
				_index_mesh(node,prefix)
			elif node is MultiMeshInstance3D and node.multimesh:
				_index_instances(node,prefix)
	if editor:layer.patched.connect(_patch)
	_patch(layer.records,{})

func _record(id:String,group:String,name:String,pose:Transform3D,bounds:AABB,slot:int) -> void:
	items[id]={"kind":"detail","species":name,"pose":pose}
	boxes[id]=bounds
	batches[group].ids.append(id)
	batches[group].slots[id]=slot

func _index_mesh(draw:MeshInstance3D,key:String) -> void:
	var mesh:=draw.mesh
	var groups:Array=mesh.get_meta("scatter_groups")
	var frame:=town.global_transform.affine_inverse()*draw.global_transform
	var batch:={"node":draw,"source":mesh,"ids":[],"slots":{},"frame":frame}
	batches[key]=batch
	for i in groups.size():
		if groups[i].is_empty():continue
		var v:PackedVector3Array=mesh.surface_get_arrays(i)[Mesh.ARRAY_VERTEX]
		var tags:PackedInt32Array=groups[i][1]
		if v.size()!=tags.size():continue
		var bounds:={}
		for j in v.size():
			var tag:=tags[j]
			var p:=v[j]
			if bounds.has(tag):
				var b:AABB=bounds[tag]
				bounds[tag]=b.expand(p)
			else:bounds[tag]=AABB(p,Vector3.ZERO)
		for tag in bounds:
			var box:AABB=frame*bounds[tag]
			var c:=box.get_center()
			var local:=AABB(box.position-c,box.size)
			_record(key+str(i)+"_"+str(tag),key,groups[i][0],Transform3D(Basis.IDENTITY,c),local,tag)

func _index_instances(draw:MultiMeshInstance3D,key:String) -> void:
	var mm:=draw.multimesh
	var frame:=town.global_transform.affine_inverse()*draw.global_transform
	var batch:={"node":draw,"source":mm,"ids":[],"slots":{},"frame":frame,"solids":{}}
	batches[key]=batch
	var spall:=draw.has_meta("piece_colliders")
	var poses:PackedVector3Array=draw.get_meta("piece_centers",PackedVector3Array())
	var basis_list:Array=draw.get_meta("piece_bases",[])
	for i in mm.instance_count:
		var t:=Transform3D(basis_list[i],poses[i]) if i<poses.size() else mm.get_instance_transform(i)
		if absf(t.basis.determinant())<.00000001:continue
		var id:=key+str(i)
		_record(id,key,"岩石" if spall else "麦丛",frame*t,mm.mesh.get_aabb(),i)
		if spall:
			var col:=draw.get_node_or_null(draw.get_meta("piece_colliders")[i]) as CollisionShape3D
			if col:batch.solids[id]=[col,col.transform]

func selectable() -> Dictionary:
	var found:=items.duplicate()
	for id in layer.records:
		if not items.has(id):continue
		var edit:Dictionary=layer.records[id]
		if edit.get("deleted",false): found.erase(id)
		else:found[id]=edit
	return found

func _patch(changes:Dictionary,_previous:Dictionary) -> void:
	var affected:={}
	for id:String in changes:
		if items.has(id):
			affected[PREFIX+id.get_slice("_",1)+"_"]=true
	for key in affected:
		var batch:Dictionary=batches[key]
		if not is_instance_valid(batch.node):continue
		var touched:={}
		for id in batch.ids:
			if layer.records.has(id):touched[batch.slots[id]]=true
		var instance:int=batch.node.get_instance_id()
		if touched.is_empty():manual.erase(instance)
		else:manual[instance]=touched
		if batch.node is MeshInstance3D:
			_rebuild(batch,key)
		else:
			_instances(batch)

func _instances(batch:Dictionary) -> void:
	var mm:MultiMesh=batch.node.multimesh
	if mm==batch.source:
		mm=mm.duplicate()
		batch.node.multimesh=mm
	var inverse:Transform3D=batch.frame.affine_inverse()
	var extent:=batch.source.custom_aabb as AABB
	for id in batch.ids:
		var entry:Dictionary=layer.records.get(id,items[id])
		var pose:Transform3D=entry.pose
		var deleted:bool=entry.get("deleted",false)
		if batch.solids.has(id):
			var link:Array=batch.solids[id]
			link[0].disabled=deleted
			link[0].transform=inverse*pose*items[id].pose.affine_inverse()*batch.frame*link[1]
		if deleted:
			pose.basis=Basis.IDENTITY.scaled(Vector3.ONE*.00001)
			pose.origin.y-=1000.
		else:
			extent=extent.merge(inverse*pose*boxes[id])
		mm.set_instance_transform(batch.slots[id],inverse*pose)
	mm.custom_aabb=extent

func _rebuild(batch:Dictionary,key:String) -> void:
	var mesh:ArrayMesh=batch.source
	var draw:MeshInstance3D=batch.node
	var output:=ArrayMesh.new()
	var groups:Array=mesh.get_meta("scatter_groups")
	var frame:Transform3D=batch.frame
	for i in mesh.get_surface_count():
		var arrays:=mesh.surface_get_arrays(i)
		var tags:PackedInt32Array=groups[i][1]
		var v:PackedVector3Array=arrays[Mesh.ARRAY_VERTEX]
		var normals:PackedVector3Array=arrays[Mesh.ARRAY_NORMAL] if arrays[Mesh.ARRAY_NORMAL]!=null else PackedVector3Array()
		var edits:={}
		var prefix:=key+str(i)+"_"
		for id:String in layer.records:
			if not id.begins_with(prefix) or not items.has(id):continue
			var record:Dictionary=layer.records[id]
			var tr:Transform3D=frame.affine_inverse()*record.pose*items[id].pose.affine_inverse()*frame
			edits[batch.slots[id]]=null if record.get("deleted",false) else tr
		for j in v.size():
			var tag:=tags[j]
			if not edits.has(tag):continue
			if edits[tag]==null:
				v[j]=Vector3(0,-100.,0)
			else:
				var delta:Transform3D=edits[tag]
				v[j]=delta*v[j]
				if not normals.is_empty():normals[j]=(delta.basis*normals[j]).normalized()
		arrays[Mesh.ARRAY_VERTEX]=v
		if not normals.is_empty():arrays[Mesh.ARRAY_NORMAL]=normals
		output.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES,arrays,[],{},mesh.surface_get_format(i))
		output.surface_set_material(i,mesh.surface_get_material(i))
		for col:CollisionShape3D in draw.find_children("*","CollisionShape3D",true,false):
			if col.shape is ConcavePolygonShape3D:
				col.shape=output.create_trimesh_shape()
			elif col.name.begins_with("Deposit") and i==1:
				var tag:=int(str(col.name).right(2))
				col.disabled=edits.has(tag) and edits[tag]==null
				col.transform=Transform3D.IDENTITY if col.disabled else edits.get(tag,Transform3D.IDENTITY)
	output.set_meta("scatter_groups",groups)
	draw.mesh=output
