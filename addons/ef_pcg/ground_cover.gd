@tool
extends RefCounted
## Occupancy under actual structures, in the same 25 cm local grid as paint.
## Paths are handled by the live region pages. The old landscape survey
## also contained deleted roads, yards and circular clearings around props.
const Ecology = preload("res://addons/ef_pcg/ecology_profile.gd")
const Masks=preload("res://addons/ef_pcg/region_masks.gd")
const ORIGIN:=Vector2(-192.,-128.)
const SIZE:=Vector2i(1536,1024)
const STEP:=.25
var mask:Image
var texture:ImageTexture
var _stamp:=0

func refresh(meadow:Node3D) -> bool:
	var town:=meadow.get_parent()
	var sources:=[]
	var stamp:=[meadow.global_transform]
	# The prototype renderer hides the original floor after batching it.
	# Its authored triangles are still authoritative, even in floor isolation.
	for slab:MeshInstance3D in town.find_children("*","MeshInstance3D",true,false):
		if not slab.mesh or not slab.get_parent_node_3d():continue
		var first_floor:bool=slab.get_meta("part","")=="floor" and slab.get_meta("level",-1)==0
		if not first_floor and slab.name not in Ecology.SHELLS:continue
		if not slab.get_parent_node_3d().is_visible_in_tree():continue
		stamp.append([slab.mesh,slab.global_transform])
		sources.append(slab)
	var slabs:=sources.size()
	for path in Ecology.OBSTACLES:
		var mode: String = Ecology.OBSTACLES[path]
		var root:=town.get_node_or_null(path)
		if not root:continue
		for n in root.find_children("*","GeometryInstance3D",true,false):
			if not n.is_visible_in_tree():continue
			if n is MeshInstance3D and n.mesh:
				if mode=="foundations" and not ("Foundation" in n.name or "Threshold" in n.name):continue
				if mode=="deck" and n.get_parent().name!=&"AsphaltDeck":continue
				if mode=="instances":continue
				stamp.append([n.mesh,n.global_transform])
			elif n is MultiMeshInstance3D and mode=="instances" and n.multimesh:
				stamp.append([n.multimesh,n.global_transform,n.multimesh.instance_count])
			else:continue
			sources.append(n)
	var next:=hash(stamp)
	if mask and next==_stamp:return false
	_stamp=next
	var polys:=[]
	var floor_polys:=[]
	var inv:=meadow.global_transform.affine_inverse()
	for index in sources.size():
		var n:GeometryInstance3D=sources[index]
		var frame:Transform3D=inv*n.global_transform
		if n is MultiMeshInstance3D:
			var mm:MultiMesh=n.multimesh
			var buf:=mm.buffer
			var stride:=12+4*int(mm.use_colors)+4*int(mm.use_custom_data)
			for i in range(0,buf.size(),stride):
				var point:=frame*Vector3(buf[i+3],buf[i+7],buf[i+11])
				if point.y < -80.:continue
				var p:=Vector2(point.x,point.z)-ORIGIN
				polys.append(PackedVector2Array([p+Vector2(-.46,-.46),p+Vector2(.46,-.46),p+Vector2(.46,.46),p+Vector2(-.46,.46)]))
		else:
			# Project real triangles rather than a combined world AABB.
			# A rotated tent, door recess or courtyard retains its open ground.
			var faces:PackedVector3Array=n.mesh.get_faces()
			var shell:bool=n.name in Ecology.SHELLS
			var base_y:float=(inv*n.get_parent_node_3d().global_transform).origin.y if shell else 0.
			for i in range(0,faces.size(),3):
				var a:=frame*faces[i]
				var b:=frame*faces[i+1]
				var c:=frame*faces[i+2]
				# Combined annex shells include the canopy. Only project the
				# actual ground slab, never the roof over an open courtyard.
				if shell and (maxf(a.y,maxf(b.y,c.y))>base_y+.48 or minf(a.y,minf(b.y,c.y))<base_y-.45):continue
				if absf((b-a).cross(c-a).y)<.003:continue
				var dest:=floor_polys if index<slabs else polys
				dest.append(PackedVector2Array([Vector2(a.x,a.z)-ORIGIN,Vector2(b.x,b.z)-ORIGIN,Vector2(c.x,c.z)-ORIGIN]))
	mask=Image.create(SIZE.x,SIZE.y,false,Image.FORMAT_R8)
	Masks.fill_polygons(mask,polys,Vector2i.ZERO,STEP)
	# A bilinear tap at a threshold also sees the outdoor texel. Keep a
	# single guarded texel around slabs only, leaving outdoor masks intact.
	Masks.fill_polygons(mask,floor_polys,Vector2i.ZERO,STEP,1)
	if texture:texture.update(mask)
	else:texture=ImageTexture.create_from_image(mask)
	for mat in [meadow._leaf_material,meadow._petal_material]:
		mat.set_shader_parameter("ly_live_ground",true)
		mat.set_shader_parameter("ly_obstacles",texture)
	return true

func growth(at:Vector2) -> float:
	var pixel:=(at-ORIGIN)/STEP-Vector2(.5,.5)
	var i:=Vector2i(pixel.floor())
	if i.x<0 or i.y<0 or i.x+1>=SIZE.x or i.y+1>=SIZE.y:return .78
	var f:=pixel-Vector2(i)
	var a:=lerpf(mask.get_pixelv(i).r,mask.get_pixel(i.x+1,i.y).r,f.x)
	var b:=lerpf(mask.get_pixel(i.x,i.y+1).r,mask.get_pixel(i.x+1,i.y+1).r,f.x)
	return .78*(1.-lerpf(a,b,f.y))
