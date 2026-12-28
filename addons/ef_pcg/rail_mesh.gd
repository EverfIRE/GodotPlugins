@tool
extends RefCounted
## Shared profiles for editable fences. One coloured surface and a separate,
## low-poly swept collider per path. All geometry is local to the editable curve.
const Cuts=preload("res://addons/ef_pcg/road_sections.gd")
const Y:=Vector3.UP
const STONE:=Color("d2c4a2")
var vertices:=PackedVector3Array()
var normals:=PackedVector3Array()
var colors:=PackedColorArray()
var indices:=PackedInt32Array()
var solid:=PackedVector3Array()
var left:=PackedVector2Array()
var right:=PackedVector2Array()
var posts:=0
var pickets:=0
var piers:=0
var paint:Color
var brick:Color
var height:float

func _face(a:Vector3,b:Vector3,c:Vector3,d:Vector3,color:Color) -> void:
	var start:=vertices.size()
	var normal:=(c-a).cross(b-a).normalized()
	vertices.append(a)
	vertices.append(b)
	vertices.append(c)
	vertices.append(d)
	for k in 4:
		normals.append(normal)
		colors.append(color)
	for j in [0,1,2,0,2,3]:indices.append(start+j)

# Rectangle sections ordered clockwise looking from above. Z = X cross Y.
func _box(base:Vector3,x:Vector3,z:Vector3,h:float,col:Color,taper:=1.) -> void:
	var a:=base-x-z
	var b:=base+x-z
	var c:=base+x+z
	var d:=base-x+z
	var top:=base+Y*h
	var e:=top-(x+z)*taper
	var f:=top+(x-z)*taper
	var g:=top+(x+z)*taper
	var k:=top+(z-x)*taper
	_face(a,b,f,e,col)
	_face(b,c,g,f,col)
	_face(c,d,k,g,col)
	_face(d,a,e,k,col)
	_face(e,f,g,k,col)
	_face(d,c,b,a,col)

enum Style { IRON, JOINERY, FIELD, PLINTH, STEEL, BRIDGE, GATE, BARRIER, VIADUCT, CLOSURE }
const SafetyKit=preload("profile.gd").SafetyKit
var style:int
var _previous:Vector3
var _module:Array

# Fit a full warning sign to each interval instead of joining signs with beams.
func _barrier(a:Vector3,b:Vector3,depth:float) -> void:
	if _module.is_empty():
		var kit:=SafetyKit.new()
		kit.paint=paint
		_module=kit.barrier_mesh().surface_get_arrays(0)
		kit.free()
	var dir:=(b-a)/1.99
	var basis:=Basis(dir,Y*height/1.17,dir.cross(Y).normalized()*depth/.42)
	if absf(basis.determinant())<.00001:return
	var n:=basis.inverse().transposed()
	var offset:=vertices.size()
	for i in _module[Mesh.ARRAY_VERTEX].size():
		vertices.append((a+b)*.5+basis*_module[Mesh.ARRAY_VERTEX][i])
		normals.append((n*_module[Mesh.ARRAY_NORMAL][i]).normalized())
		colors.append(_module[Mesh.ARRAY_COLOR][i])
	for i in _module[Mesh.ARRAY_INDEX]:indices.append(offset+i)

func _closure(a:Vector3,b:Vector3,depth:float) -> void:
	var side:=(b-a).cross(Y).normalized()
	var x:=side*depth*.5
	var h:=height/1.21
	var m:=(a+b)*.5
	for pt in [a,b]:
		var inset:Vector3=(m-pt).normalized()*.04
		_band(pt+inset,m-inset,x,x,0.,.19*h,Color("525756"))
		_band(pt+inset,m-inset,x*.87,x*.87,.18*h,.33*h,Color("88857b"),.6)
		_band(pt+inset,m-inset,x*.44,x*.44,.49*h,.20*h,STONE)
		var post:Vector3=(pt+m)*.5
		_box(post+Y*.58*h,side*.041,side.cross(Y)*.041,.54*h,Color("4d5658"))
		_box(post+Y*1.03*h,side*.085,side.cross(Y)*.085,.18*h,Color("e08623"))
	a=a.lerp(m,.09)
	b=b.lerp(m,.09)
	_band(a,b,x*.2,x*.2,.72*h,.318*h,Color("dfcfa5"))
	var count:=maxi(2,roundi(a.distance_to(b)/.46))
	var step:=(b-a)/count
	for i in count:
		for sign_value in [-1.,1.]:
			var p:Vector3=a+step*i+x*.207*sign_value+Y*.727*h
			var across:Vector3=step*.55*sign_value
			if sign_value<0.:p+=step
			var lean:Vector3=step*.29*sign_value+Y*.304*h
			_face(p,p+lean,p+lean+across,p+across,paint)

func _post(at:Vector3,side:Vector3,depth:float,masonry:bool,end:bool) -> void:
	var x:=side.normalized()
	var z:=x.cross(Y)
	var s:=clampf(depth/.28,.7,3.)
	var first:=posts==0
	posts+=1
	match style:
		Style.IRON:
			_iron(at,side,depth,masonry)
		Style.JOINERY,Style.FIELD:
			var field:=style==Style.FIELD
			var r:=(.087 if field else .071)*s
			var h:=height*(1.14 if not field and (end or first) else 1.)
			if not field:
				_box(at-Y*.08,x*.14*s,z*.14*s,.14,STONE.darkened(.14),.88)
			_box(at-Y*.16,x*r,z*r,h+.14,paint.darkened(.16))
			_box(at+Y*(h-.02),x*r,z*r,.034,paint.lightened(.26 if field else .06),.83)
			for y in [.37,.78]:
				for sign_value in [-1.,1.]:
					_box(at+Y*(height*y-.014)+x*(depth*.525 if field and sign_value>0. else r)*sign_value,x*.006,z*.017,.028,Color("51432f"))
		Style.PLINTH,Style.STEEL,Style.GATE:
			var r:=.045*s
			var base:=height*.27 if style==Style.PLINTH else (0. if style==Style.GATE else -.08)
			_box(at+Y*base,x*r,z*r,height-base,paint.darkened(.15))
			_box(at+Y*height,x*r*1.1,z*r*1.1,.02,paint.lightened(.18),.8)
			if style==Style.STEEL:_box(at-Y*.04,x*r*1.65,z*r*1.65,.095,STONE)
		Style.BRIDGE:
			var r:=depth*.46
			_box(at-Y*.18,x*r*1.23,z*r*1.23,.34,paint.darkened(.22))
			_box(at+Y*.14,x*r,z*r,height-.2,paint)
			_box(at+Y*(height-.13),x*r*1.09,z*r*1.09,.057,Color("555a58"))
			_box(at+Y*(height-.073),x*r*1.24,z*r*1.24,.091,paint.lightened(.22),.78)
			if not first:
				# Two balusters per ordinary bay, following the grade of the deck.
				var cuts:=maxi(2,roundi(_previous.distance_to(at)/.78))
				for j in range(1,cuts):
					var p:=_previous.lerp(at,j/float(cuts))
					_box(p+Y*height*.33,x*r*.41,z*r*.32,height*.36,paint.darkened(.10),.85)
					_box(p+Y*height*.60,x*r*.48,z*r*.4,height*.07,paint)
			_previous=at
			if first or end:
				for sign_value in [-1.,1.]:
					var tip:Vector3=at+Y*height*.5+x*(r+.003)*sign_value
					var u:=Y*r*.81
					var v:Vector3=z*r*.81*sign_value
					_face(tip-u,tip+v,tip+u,tip-v,Color("263f44"))
					tip+=x*.006*sign_value
					_face(tip-u*.58,tip+v*.58,tip+u*.58,tip-v*.58,Color("d29a55"))
				_box(at+Y*(height+.017),x*r*.78,z*r*.78,.062,Color("414c4f"),.77)
				_box(at+Y*(height+.079),x*r*.47,z*r*.47,.056,Color("c58d49"),.68)
		Style.VIADUCT:
			if end:return
			_box(at+Y*.11,x*.068*s,z*.067*s,height-.11,Color("4d5658"))
			_box(at+Y*.16,x*.105*s,z*.11*s,.092,Color("525756"))
			if posts%3==2:_box(at+Y*height*.74,x*.085*s,z*.082*s,.14,Color("e08623"))
		Style.BARRIER,Style.CLOSURE:
			if not first and _previous.distance_squared_to(at)>.0001:
				if style==Style.BARRIER:_barrier(_previous,at,depth)
				else:_closure(_previous,at,depth)
			_previous=at

func _iron(at:Vector3,side:Vector3,depth:float,masonry:bool) -> void:
	var x:=side.normalized()
	var z:=x.cross(Y)
	var s:=clampf(depth/.38,.65,2.4)
	if not masonry:
		_box(at+Y*.11,x*.095*s,z*.095*s,.072,STONE.darkened(.14),.86)
		_box(at+Y*.17,x*.056*s,z*.056*s,height-.13,paint.darkened(.13))
		_box(at+Y*(height+.025),x*.077*s,z*.077*s,.042,STONE)
		_box(at+Y*(height+.067),x*.077*s,z*.077*s,.045,STONE,.53)
		return
	piers+=1
	var r:=.224*s
	_box(at-Y*.115,x*r*1.22,z*r*1.22,.275,STONE.darkened(.11))
	_box(at+Y*.16,x*r*1.25,z*r*1.25,.085,STONE,.87)
	_box(at+Y*.245,x*r*.976,z*r*.976,height-.165,Color("99816d"))
	var rows:=maxi(4,roundi((height-.165)/.098))
	var step:=(height-.165)/rows
	for i in rows:
		var dir:=x if i%2==0 else z
		var across:=dir.cross(Y)
		for sign_value in [-1.,1.]:
			var tone:=brick.lightened(.035*((i*17+posts*3+int(sign_value)+2)%4))
			_box(at+Y*(.245+i*step)+dir*sign_value*(r*.5+.002),dir*(r*.5-.003),across*r,step-.008,tone)
	var head:=at+Y*(height+.08)
	_box(head,x*r*1.09,z*r*1.09,.047,STONE.darkened(.17))
	_box(head+Y*.047,x*r*1.25,z*r*1.25,.08,STONE)
	_box(head+Y*.127,x*r*1.25,z*r*1.25,.056,STONE,.81)

func _band(a:Vector3,b:Vector3,x:Vector3,z:Vector3,y:float,h:float,col:Color,ratio:=1.) -> void:
	var lo:=Y*y
	var hi:=Y*(y+h)
	_face(a+lo-x,a+lo+x,a+hi+x*ratio,a+hi-x*ratio,col)
	_face(b+lo+z,b+lo-z,b+hi-z*ratio,b+hi+z*ratio,col)
	_face(a+lo+x,b+lo+z,b+hi+z*ratio,a+hi+x*ratio,col)
	_face(b+lo-z,a+lo-x,a+hi-x*ratio,b+hi-z*ratio,col)
	_face(a+hi-x*ratio,a+hi+x*ratio,b+hi+z*ratio,b+hi-z*ratio,col)
	_face(a+lo-x,b+lo-z,b+lo+z,a+lo+x,col)

func _strip(a:Vector3,b:Vector3,x:Vector3,z:Vector3,remaining:float) -> void:
	match style:
		Style.IRON:
			_band(a,b,x*.90,z*.90,-.18,.25,STONE.darkened(.24))
			_band(a,b,x,z,.07,.057,STONE.darkened(.055))
			_band(a,b,x,z,.127,.033,STONE,.86)
			for y in [.268,height-.155]:
				_band(a,b,x*.152,z*.152,y,.062,paint)
		Style.JOINERY,Style.FIELD:
			for y in [.37,.78]:
				var h:=height*(.128 if style==Style.JOINERY else .138)
				if style==Style.FIELD:
					_band(a+x*.76,b+z*.76,x*.29,z*.29,height*y-h*.5,h,paint,.94)
				else:
					_band(a,b,x*.32,z*.32,height*y-h*.5,h,paint,.93)
		Style.PLINTH,Style.STEEL,Style.GATE:
			if style==Style.PLINTH:
				_band(a,b,x*.93,z*.93,-.14,height*.30+.14,STONE.darkened(.24))
				_band(a,b,x,z,height*.30,height*.046,STONE,.93)
			var bottom:=.39 if style==Style.PLINTH else (.32 if style==Style.STEEL else .045)
			for y in [bottom,.9]:_band(a,b,x*.23,z*.23,height*y,.054,paint)
		Style.BRIDGE:
			_band(a,b,x*.72,z*.72,-.19,.33,paint.darkened(.23))
			_band(a,b,x*.8,z*.8,.14,.056,paint.lightened(.13),.9)
			_band(a,b,x*.48,z*.48,height*.26,height*.135,paint)
			_band(a,b,x*.66,z*.66,height*.66,height*.094,paint.darkened(.14))
			_band(a,b,x*.77,z*.77,height*.754,height*.10,paint.lightened(.14),.86)
		Style.VIADUCT:
			_band(a,b,x,z,-.33,.484,Color("88857b"))
			_band(a,b,x,z,.154,.035,STONE)
			var p:=a-Y*.32*clampf(1.-(remaining+a.distance_to(b))/1.65,0.,1.)
			var q:=b-Y*.32*clampf(1.-remaining/1.65,0.,1.)
			for y in [.45,.87]:
				_band(p,q,x*.32,z*.32,height*y,.108,paint)
				if remaining<.001:
					_band(q,q+(b-a).normalized()*.34-Y*.26,z*.26,z*.26,height*y,.095,Color("673e28"))
	# One continuous collider behind the open bars. End it at the actual
	# fence height, including the raised base of swinging gate leaves.
	var lower:=0. if style==Style.GATE else -.16
	var bot:=[a-x+Y*lower,a+x+Y*lower,b+z+Y*lower,b-z+Y*lower]
	var up:=Y*(height-lower)
	for i in 4:
		var c:Vector3=bot[i]
		var d:Vector3=bot[(i+1)%4]
		solid.append_array([c,d,d+up,c,d+up,c+up])
	for i in [0,1,2,0,2,3]:solid.append(bot[i]+up)

func _edge(path:Path3D,p:Vector3,v:Vector3) -> void:
	var a:=path.to_global(p-v)
	var b:=path.to_global(p+v)
	left.append(Vector2(a.x,a.z))
	right.append(Vector2(b.x,b.z))

func build(path:Path3D,land: Node3D) -> ArrayMesh:
	var c:=path.curve
	if not c or c.point_count<2:return null
	var samples:=Cuts.profile(c,path.width,path.joints,Cuts.locks(c))
	if samples.is_empty():return null
	var pts:PackedVector3Array=samples.centers
	var widths:PackedVector3Array=samples.side
	var dist:=PackedFloat32Array([0.])
	for i in range(1,pts.size()):dist.append(dist[-1]+pts[i-1].distance_to(pts[i]))
	var ws:=Cuts.width_samples(c,pts)
	var last:=0.
	var control:Dictionary={}
	for i in samples.controls:control[samples.controls[i]]=i
	control[pts.size()-1]=0
	style=path.rail_style
	paint=path.metal_color
	brick=path.brick_color
	height=path.fence_height
	var next_post:=0.
	var next_bar:=0.
	var step:=.25
	var bay:=2.5
	for i in pts.size():
		if not ws.is_empty():widths[i]*=clampf(path.width+Cuts.offset_at(ws,dist[i]),Cuts.MIN_WIDTH,Cuts.MAX_WIDTH)/path.width
		if i==0:continue
		var a:=pts[i-1]
		var b:=pts[i]
		var length:=dist[i]-dist[i-1]
		if length<.001:continue
		if control.has(i-1):
			var end:=i
			while not control.has(end):end+=1
			var run:=dist[end]-dist[i-1]
			bay=run/maxi(1,roundi(run/path.post_spacing))
			step=bay
			if style in [Style.IRON,Style.PLINTH,Style.GATE]:
				step=bay/maxi(1,roundi(bay/path.bar_spacing))
			next_post=dist[i-1]
			next_bar=next_post
		var pieces:=maxi(1,ceili(length/.8)) if land and land.data and path.follow_ground else 1
		var start_h:=_ground(land,path,a) if pieces>1 else 0.
		var end_h:=_ground(land,path,b) if pieces>1 else 0.
		var p:Vector3=a+Y*path.surface_offset
		var x:=widths[i-1]
		if i==1:_edge(path,p,x)
		for j in range(1,pieces+1):
			var t:=j/float(pieces)
			var q:=a.lerp(b,t)
			if j<pieces:q.y+=_ground(land,path,q)-lerpf(start_h,end_h,t)
			q+=Y*path.surface_offset
			var z:=widths[i-1].lerp(widths[i],t)
			_strip(p,q,x,z,0. if i==pts.size()-1 and j==pieces else dist[-1]-dist[i-1]-length*t)
			_edge(path,q,z)
			var end_s:=dist[i-1]+length*t
			while next_bar<end_s-.0001:
				var r:=clampf((next_bar-last)/maxf(.00001,end_s-last),0.,1.)
				var at:=p.lerp(q,r)
				var side:=x.lerp(z,r)
				if next_bar>=next_post-.0005:
					_post(at,side,side.length()*2.,path.brick_every>0 and posts>=path.brick_start and (posts-path.brick_start)%path.brick_every==0,false)
					next_post+=bay
				else:
					var axis:=side.normalized()*.019*clampf(side.length()/.19,.65,1.7)
					var forward:=axis.cross(Y)
					var bottom:=.145 if style==Style.IRON else (height*.32 if style==Style.PLINTH else height*.04)
					_box(at+Y*bottom,axis,forward,height-bottom-.037,paint)
					_box(at+Y*(height-.037),axis,forward,.048,paint.lightened(.075),.4)
					pickets+=1
				next_bar+=step
			p=q
			x=z
			last=end_s
	if not c.closed or style in [Style.BARRIER,Style.CLOSURE]:
		_post(pts[-1]+Y*path.surface_offset,widths[-1],widths[-1].length()*2.,path.brick_every>0,true)
	right.reverse()
	path.footprint=left+right
	if vertices.is_empty():return null
	var arrays:=[]
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX]=vertices
	arrays[Mesh.ARRAY_NORMAL]=normals
	arrays[Mesh.ARRAY_COLOR]=colors
	arrays[Mesh.ARRAY_INDEX]=indices
	var mesh:=ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES,arrays)
	var mat:=StandardMaterial3D.new()
	mat.vertex_color_use_as_albedo=true
	mat.vertex_color_is_srgb=true
	mat.roughness=.8
	mesh.surface_set_material(0,mat)
	return mesh

func _ground(land: Node3D,path:Path3D,at:Vector3) -> float:
	var pos:=path.to_global(at)
	var h:float=land.data.get_surface_height(pos)
	return h if is_finite(h) else pos.y
