@tool
extends RefCounted
## The PCG source mesh stays intact for ray picks, sculpting, undo and collisions.
## Each instance selects a range in a static vertex palette. Repeated topology
## (leaf fans, pebbles, reeds, verge grass) uses a shared indexed mesh directly.
## For mixed flower/rock topology an instance selects a short index list instead.
const Ecology = preload("res://addons/ef_pcg/ecology_profile.gd")
const WIDTH:=256
const REGULAR := Ecology.REGULAR
const FETCH:="""
uniform sampler2D ly_position : filter_nearest, repeat_disable;
uniform sampler2D ly_normal : filter_nearest, repeat_disable;
uniform sampler2D ly_color : filter_nearest, repeat_disable;
uniform sampler2D ly_uv : filter_nearest, repeat_disable;
uniform sampler2D ly_uv2 : filter_nearest, repeat_disable;
uniform sampler2D ly_index : filter_nearest, repeat_disable;

ivec2 ly_coord(int offset) {
	return ivec2(offset % 256, offset / 256);
}
"""
const DECODE:="""
	int ly_start = int(INSTANCE_CUSTOM.x) + 256 * int(INSTANCE_CUSTOM.y);
	int ly_id = ly_start + VERTEX_ID;
	if (INSTANCE_CUSTOM.z > 0.) {
		// The unused end of a partial instance collapses to its last vertex.
		int ref = min(ly_id, ly_start + int(INSTANCE_CUSTOM.z) - 1);
		ly_id = int(texelFetch(ly_index, ly_coord(ref), 0).r);
		ly_start = int(texelFetch(ly_index, ly_coord(ly_start), 0).r);
	}
	ivec2 ly_at = ly_coord(ly_id);
	vec3 ly_authored = texelFetch(ly_position, ly_at, 0).xyz;
	VERTEX = ly_authored - texelFetch(ly_position, ly_coord(ly_start), 0).xyz;
	NORMAL = texelFetch(ly_normal, ly_at, 0).xyz;
	COLOR = texelFetch(ly_color, ly_at, 0);
	UV = texelFetch(ly_uv, ly_at, 0).xy;
	UV2 = texelFetch(ly_uv2, ly_at, 0).xy;
"""
var _meshes:={}
var _shaders:={}

func _texture(bytes:PackedByteArray,stride:int,format:Image.Format,compact:=-1) -> ImageTexture:
	var rows:=ceili(float(bytes.size())/(stride*WIDTH))
	bytes.resize(WIDTH*rows*stride)
	var image:=Image.create_from_data(WIDTH,rows,false,format,bytes)
	if compact>=0:image.convert(compact)
	return ImageTexture.create_from_image(image)

func _material(source:Material,arr:Array,indirect:bool) -> ShaderMaterial:
	var code:String
	var result:=ShaderMaterial.new()
	if source is ShaderMaterial:
		if not source.shader:return null
		code=source.shader.code
		for path in Ecology.SHADER_INCLUDES:
			code=code.replace('#include "'+path+'"',Ecology.SHADER_INCLUDES[path].code)
		code=code.replace('#include "slope_fold.gdshaderinc"','#include "'+source.shader.resource_path.get_base_dir()+'/slope_fold.gdshaderinc"')
		# Source MeshInstance3D had no instance custom values. Keep the old tone.
		code=code.replace("INSTANCE_CUSTOM.x","0.0")
		code=code.replace("lpos=VERTEX","lpos=ly_authored").replace("local_position = VERTEX","local_position = ly_authored")
	elif source is StandardMaterial3D:
		code="shader_type spatial;\nvoid fragment() { ALBEDO = COLOR.rgb; ROUGHNESS = 1.; }"
	else:
		return null
	var key:=[code,indirect,arr[Mesh.ARRAY_COLOR]!=null,arr[Mesh.ARRAY_TEX_UV]!=null,arr[Mesh.ARRAY_TEX_UV2]!=null]
	if not _shaders.has(key):
		var vertex:=code.find("void vertex(")
		if vertex<0:
			vertex=code.find("void fragment(")
			if vertex<0:return null
			code=code.insert(vertex,"void vertex() {}\n")
		var body:=DECODE
		if not indirect:
			body=body.left(body.find("if (INSTANCE_CUSTOM"))+body.substr(body.find("ivec2 ly_at"))
		if not key[2]:body=body.replace("texelFetch(ly_color, ly_at, 0)","vec4(1.)")
		if not key[3]:body=body.replace("texelFetch(ly_uv, ly_at, 0).xy","vec2(0.)")
		if not key[4]:body=body.replace("texelFetch(ly_uv2, ly_at, 0).xy","vec2(0.)")
		var shader:=Shader.new()
		shader.code=code.insert(code.find("{",vertex)+1,body).insert(vertex,FETCH)
		_shaders[key]=shader
	result.shader=_shaders[key]
	if source is ShaderMaterial:
		for uniform in source.shader.get_shader_uniform_list():
			var value:Variant=source.get_shader_parameter(uniform.name)
			if value!=null:result.set_shader_parameter(uniform.name,value)
	result.set_shader_parameter("ly_position",_texture(arr[Mesh.ARRAY_VERTEX].to_byte_array(),12,Image.FORMAT_RGBF))
	result.set_shader_parameter("ly_normal",_texture(arr[Mesh.ARRAY_NORMAL].to_byte_array(),12,Image.FORMAT_RGBF,Image.FORMAT_RGBH))
	if key[2]:result.set_shader_parameter("ly_color",_texture(arr[Mesh.ARRAY_COLOR].to_byte_array(),16,Image.FORMAT_RGBAF,Image.FORMAT_RGBA8))
	if key[3]:result.set_shader_parameter("ly_uv",_texture(arr[Mesh.ARRAY_TEX_UV].to_byte_array(),8,Image.FORMAT_RGF))
	if key[4]:result.set_shader_parameter("ly_uv2",_texture(arr[Mesh.ARRAY_TEX_UV2].to_byte_array(),8,Image.FORMAT_RGF))
	if indirect:
		result.set_shader_parameter("ly_index",_texture(PackedFloat32Array(Array(arr[Mesh.ARRAY_INDEX])).to_byte_array(),4,Image.FORMAT_RF))
	return result

func _template(size:int,indices:PackedInt32Array) -> ArrayMesh:
	var key:=[size,indices]
	if _meshes.has(key):return _meshes[key]
	var arr:=[]
	arr.resize(Mesh.ARRAY_MAX)
	var v:=PackedVector3Array()
	v.resize(size)
	arr[Mesh.ARRAY_VERTEX]=v
	if not indices.is_empty():arr[Mesh.ARRAY_INDEX]=indices
	var mesh:=ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES,arr)
	_meshes[key]=mesh
	return mesh

## Faces of one PCG key need not be consecutive. Reorder indices only, so
## each visible key maps to exactly one transform, even on a mixed flower bed.
func _by_piece(arr:Array,tags:PackedInt32Array) -> PackedInt32Array:
	var src:PackedInt32Array=arr[Mesh.ARRAY_INDEX]
	var pieces:={}
	var start:=0
	while start<src.size():
		var tag:=tags[src[start]]
		var end:=start+3
		while end<src.size() and tags[src[end]]==tag:end+=3
		if not pieces.has(tag):pieces[tag]=PackedInt32Array()
		pieces[tag].append_array(src.slice(start,end))
		start=end
	var sorted:=PackedInt32Array()
	var lengths:=PackedInt32Array()
	for part:PackedInt32Array in pieces.values():
		sorted.append_array(part)
		lengths.append(part.size())
	arr[Mesh.ARRAY_INDEX]=sorted
	return lengths

# The original artists' pivots are not necessarily near the geometry.
# Use the first referenced point as the instance origin and real vertex
# extents as the batch AABB. A moved piece can enter a different spatial bin.
func build(source:MeshInstance3D,surface:int,kind:String,tags:PackedInt32Array) -> Array[MultiMeshInstance3D]:
	var arr:=source.mesh.surface_get_arrays(surface)
	var positions:PackedVector3Array=arr[Mesh.ARRAY_VERTEX]
	var indices:PackedInt32Array=arr[Mesh.ARRAY_INDEX]
	var result:Array[MultiMeshInstance3D]=[]
	if indices.is_empty() or arr[Mesh.ARRAY_NORMAL]==null:return result
	var indirect:=not REGULAR.has(kind) and kind!=Ecology.FAN
	var lengths:=PackedInt32Array()
	if indirect and not tags.is_empty():
		lengths=_by_piece(arr,tags)
		indices=arr[Mesh.ARRAY_INDEX]
	var material:=_material(source.get_active_material(surface),arr,indirect)
	if not material:return result
	var span:=source.mesh.get_aabb().size
	var partition:=maxf(span.x,span.z)>28.
	var batches:={}
	var forms:={}
	var j:=0
	var piece:=0
	while j<indices.size():
		var start:=j
		var first:=indices[j]
		var count:=0
		var size:=0
		if kind==Ecology.FAN:
			# Two authored leaf fans (8 and 13 triangles).
			j+=3
			while j<indices.size() and indices[j]==first:j+=3
			size=j-start
		elif not indirect:
			size=3*int(REGULAR[kind])
			if size<=0:return result
			j+=size
			if j>indices.size():return result
		else:
			if lengths.is_empty():
				# Architectural flower beds have no keys. The source has
				# repeated double-sided foliage in consecutive face groups.
				size=180
				j=mini(start+size,indices.size())
			else:
				j+=lengths[piece]
				piece+=1
				# Bucket by complexity. Padding collapses in the vertex stage.
				# Smaller variants share a draw with the most common sizes.
				size=3*(112 if kind==Ecology.FLOWER else 60)
				while size<j-start:size*=2
			count=j-start
		if not forms.has(size):
			var layout:=PackedInt32Array()
			var vertices:=size if indirect else 0
			if not indirect:
				layout=indices.slice(start,j)
				for k in layout.size():
					layout[k]-=first
					vertices=maxi(vertices,layout[k]+1)
			forms[size]=_template(vertices,layout)
		var pivot:=positions[first]
		if pivot==Vector3(0,-100.,0):continue # scatter_details deletion sentinel
		var cell:=Vector2i(floori(pivot.x/20.),floori(pivot.z/20.)) if partition else Vector2i.ZERO
		var key:=Vector3i(cell.x,cell.y,size)
		if not batches.has(key):batches[key]={"box":AABB(pivot,Vector3.ZERO),"data":PackedFloat32Array()}
		var group:Dictionary=batches[key]
		var box:AABB=group.box
		for k in range(start,j):box=box.expand(positions[indices[k]])
		group.box=box
		var offset:=start if indirect else first
		group.data.append_array(PackedFloat32Array([1,0,0,pivot.x,0,1,0,pivot.y,0,0,1,pivot.z,offset%WIDTH,offset/WIDTH,count,0]))
	for key:Vector3i in batches:
		var group:Dictionary=batches[key]
		var mm:=MultiMesh.new()
		mm.transform_format=MultiMesh.TRANSFORM_3D
		mm.use_custom_data=true
		mm.mesh=forms[key.z]
		mm.instance_count=group.data.size()/16
		mm.buffer=group.data
		mm.custom_aabb=group.box.grow(.16)
		var draw:=MultiMeshInstance3D.new()
		draw.multimesh=mm
		draw.material_override=material
		draw.layers=source.layers
		draw.cast_shadow=source.cast_shadow
		draw.visibility_range_end=source.visibility_range_end
		draw.visibility_range_end_margin=source.visibility_range_end_margin
		draw.name="GPU_"+kind+"_"+str(surface)+"_"+str(result.size())
		draw.set_meta("scatter_kind",kind)
		result.append(draw)
	return result
