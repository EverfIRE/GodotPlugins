@tool
extends RefCounted
## Clip just the existing road triangles that straddle a material step.
## Keep the original XZ footprint and produce one top for drawing and collision.
const Backend=preload("backend.gd")
const Joint=preload("junction_profile.gd")
const LEVELS=[-.016,.022,.065,.28,.56]
var mesh:RefCounted
var profile:PackedVector2Array
var active:PackedInt32Array
var shared:={}

static func plan(vertices:PackedVector3Array,indices:PackedInt32Array,borders:PackedFloat32Array,frame:Transform3D,gate:Dictionary) -> Dictionary:
	if Backend.core:
		return Backend.core.joint_relief(vertices,indices,borders,frame,gate)
	var samples:=PackedVector2Array()
	var faces:=PackedInt32Array()
	var affected:=PackedInt32Array()
	for i in vertices.size():
		samples.append(Vector2(1. if gate.asphalt else -1.,0.))
		if gate.cap!=(borders[i]<0.):continue
		var p:=frame*vertices[i]
		var at:=Vector2(p.x,p.z)
		if not gate.cap and (at-gate.portal).dot(gate.outward)<-.001:continue
		var rect:Rect2=gate.rect
		if at.distance_to(at.clamp(rect.position,rect.end))>(.001 if gate.cap else gate.distance+.5):continue
		var d:=Joint.field(gate,at)*(-1. if gate.asphalt else 1.)
		samples[i]=Vector2(d,1.)
		if (samples[i].x<.56 if gate.asphalt else samples[i].x>-.016):affected.append(i)
	for i in range(0,indices.size(),3):
		var a:=samples[indices[i]]
		var b:=samples[indices[i+1]]
		var c:=samples[indices[i+2]]
		if maxf(a.y,maxf(b.y,c.y))<=0.:continue
		if maxf(a.x,maxf(b.x,c.x))>-.016 and minf(a.x,minf(b.x,c.x))<.56:faces.append(i)
	return {"profile":samples,"faces":faces,"active":affected}

func _intersect(i:int,j:int,level:int) -> int:
	var a:=mini(i,j)
	var b:=maxi(i,j)
	var key:=Vector3i(a,b,level)
	if shared.has(key):return shared[key]
	var d:float=LEVELS[level]
	var t:=inverse_lerp(profile[a].x,profile[b].x,d)
	if t<.00001:return a
	if t>.99999:return b
	var at:int=mesh._vertex(mesh.vertices[a].lerp(mesh.vertices[b],t),
		mesh.coordinates[a].lerp(mesh.coordinates[b],t),lerpf(mesh.borders[a],mesh.borders[b],t))
	shared[key]=at
	profile.append(Vector2(d,lerpf(profile[a].y,profile[b].y,t)))
	active.append(at)
	return at

func _fan(poly:Array,slot:int) -> int:
	for j in range(2,poly.size()):
		var a:int=poly[0]
		var b:int=poly[j-1]
		var c:int=poly[j]
		if a==b or b==c or a==c:continue
		if slot>=0:
			mesh.indices[slot]=a
			mesh.indices[slot+1]=b
			mesh.indices[slot+2]=c
			slot=-1
		else:
			mesh.indices.append(a)
			mesh.indices.append(b)
			mesh.indices.append(c)
	return slot

func apply(builder:RefCounted,gate:Dictionary) -> void:
	var result:=plan(builder.vertices,builder.indices,builder.borders,builder.frame,gate)
	if result.is_empty() or (result.faces.is_empty() and result.active.is_empty()):return
	mesh=builder
	profile=result.profile
	active=result.active
	shared.clear()
	var levels:=LEVELS.size() if not is_equal_approx(gate.lip,Joint.TAR) else 2
	for idx in result.faces:
		if gate.lip<.0001:break
		var slot:int=idx
		var poly:=[mesh.indices[idx],mesh.indices[idx+1],mesh.indices[idx+2]]
		for level in levels:
			var low:=[]
			var high:=[]
			var a:int=poly.back()
			for b in poly:
				var left:bool=profile[a].x<LEVELS[level]
				var right:bool=profile[b].x<LEVELS[level]
				if left!=right:
					var cut:=_intersect(a,b,level)
					low.append(cut)
					high.append(cut)
				if right:low.append(b)
				else:high.append(b)
				a=b
			slot=_fan(low,slot)
			poly=high
			if poly.size()<3:break
		_fan(poly,slot)
	var up:Vector3=mesh.inverse.basis*Vector3.UP
	for i in active:
		var d:=profile[i].x
		var rise:=Joint.step_delta(d,gate)
		mesh.vertices[i]+=up*(profile[i].y*rise)
	mesh.top_vertex_count=mesh.vertices.size()
	mesh=null
