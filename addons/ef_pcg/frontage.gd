@tool
extends RefCounted
## Actual outside edges of the resolved road. One indexed mesh per road,
## no static colliders on shallow lips. Placement edits live on the source path.
const Profile = preload("profile.gd")
const CURB := 1
const CHANNEL := 2
const BOTH := 3
const OMIT := 4
const STEP := 1.14
var vertices := PackedVector3Array()
var normals := PackedVector3Array()
var colors := PackedColorArray()
var indices := PackedInt32Array()
var terrain: Node3D
var frame: Transform3D
var back: Transform3D
var lift: float
var local_cuts:=[]
var roadway: Node3D
var entries:=[]

func _near_entry(point:Vector2) -> bool:
	for lane in entries:
		if point.distance_squared_to(Geometry2D.get_closest_point_to_segment(point,lane[0],lane[1]))<lane[2]:
			return true
	return false

static func _bounds(poly: PackedVector2Array) -> Rect2:
	var box := Rect2(poly[0],Vector2.ZERO)
	for p in poly:
		box = box.expand(p)
	return box

static func update(town: Node3D) -> void:
	var shapes := []
	var network = town.get_node("RoadNetwork")
	for group in [network,town.get_node("Pavements")]:
		for path in group.get_children():
			if not path is Path3D or not path.has_method("set_frontage"):
				continue
			if path.footprint.size()<3 or not path.is_visible_in_tree() or not path.curve:
				path.set_frontage("",null,[])
				continue
			var poly: PackedVector2Array = path.footprint
			var item := {"box":_bounds(poly),"poly":poly,"node":path,"pad":path.is_plaza,
				"stamp":hash([poly, path.join_network, path.follow_ground, path.road_lift()])}
			shapes.append(item)
	# A rounded junction can extend past both source footprints.
	var caps := []
	var cached_roads:={}
	for zone in network.intersections:
		for poly in zone.patches:
			caps.append({"box":_bounds(poly),"poly":poly,"node":zone.owner,"stamp":hash([poly,zone.owner.road_lift()])})
	for item in shapes:
		if item.pad:continue
		var path: Node3D = item.node
		var neighbors := []
		var specs := [item.stamp,path.global_transform,path.width,path.finish,path.edge_style,path.edge_width,
			path.edge_height,path.verge_width,path.edge_edits,path.crosswalks,path.driveways,path.markings,path.curve.get_baked_points(),_deck_height(path),path.follow_ground]
		var box: Rect2 = item.box.grow(1.95)
		for other in shapes:
			if other==item or not box.intersects(other.box,true):
				continue
			neighbors.append(other)
			specs.append([other.stamp,other.pad,other.node.finish==3,other.node.rim_width])
		var cuts := []
		for zone in network.intersections:
			if zone.roads.has(path):
				cuts.append(zone)
				specs.append([zone.rect,zone.patches,zone.owner.name,_deck_height(zone.owner),zone.roads[path].seams])
		var stamp := str(hash(specs))
		if path.edge_stamp == stamp:
			# An incremental bake loads meshes without editable blocks.
			# Reconstruct the module list only when a changed sill needs it.
			if path.edge_mesh and not path.baked_part.is_empty() and path.edge_blocks.is_empty():
				cached_roads[path]=[neighbors,cuts,stamp]
			continue
		var builder = new()
		builder.generate(town,path,neighbors,cuts,stamp)
	# Resolve road modules first, including deleted, shifted and lowered stones.
	# The plaza must not infer a neighbour's kerb just from its default style.
	var curbs:={}
	for item in shapes:
		if item.pad:_pad_edge(town,item,shapes,caps,curbs,cached_roads)

# Only free edges get a sill. Do not build lips across entrances, between
# contiguous platforms, or across a clipped carriageway. The existing
# frontage cache also tracks neighbouring edits and stores the baked mesh.
static func _can_join(a: Node3D, b: Node3D) -> bool:
	return a.follow_ground and b.follow_ground and a.join_network and b.join_network \
			and absf(a.road_lift() - b.road_lift()) <= preload("res://addons/ef_pcg/road_network.gd").LEVEL_TOLERANCE

static func _pad_edge(town:Node3D,item:Dictionary,shapes:Array,caps:Array,curbs:Dictionary,cached_roads:Dictionary) -> void:
	var node:Path3D=item.node
	if node.finish==3 or not node.follow_ground or node.rim_width<=.001 or node.custom_finish:
		if node.edge_mesh:node.set_frontage("",null,[])
		return
	var nearby:=[]
	var area:Rect2=item.box.grow(node.rim_width+1.25)
	var specs:=[item.stamp,node.global_transform,node.rim_width,node.thickness,node.finish,node.road_lift()]
	for other in shapes + caps:
		if other.node==node or not area.intersects(other.box,true):continue
		if not _can_join(node, other.node):continue
		nearby.append(other)
		specs.append(other.stamp)
		if not other.node.is_plaza:specs.append(other.node.edge_stamp)
	var stamp:=str(hash(specs))
	if node.edge_stamp==stamp:return
	var builder=new()
	for other in nearby:
		if not other.node.is_plaza and not curbs.has(other.node):
			if cached_roads.has(other.node):
				var cached:Array=cached_roads[other.node]
				new().generate(town,other.node,cached[0],cached[1],cached[2])
			curbs[other.node]=_curb_index(other.node.edge_blocks)
	node.set_frontage(stamp,builder._sill(town,node,item.poly,nearby,curbs),[])

# Index the actual back faces, including bisectors on bends. Only build
# the index once per neighbouring road when a sill needs regeneration.
static func _curb_index(blocks:Array) -> Dictionary:
	var index:={}
	for block in blocks:
		if not block.has("back_a") or absf(block.rise)>.14:continue
		var bound:=Rect2(block.back_a,Vector2.ZERO).expand(block.back_b).grow(.25+.5*block.width)
		var lo:=Vector2i((bound.position/2.).floor())
		var hi:=Vector2i((bound.end/2.).floor())
		for x in range(lo.x,hi.x+1):
			for y in range(lo.y,hi.y+1):
				index.get_or_add(Vector2i(x,y),[]).append(block)
	return index

static func _curb_gap(center:Vector2,out:Vector2,nearby:Array,curbs:Dictionary) -> float:
	var cell:=Vector2i((center/2.).floor())
	var best:=INF
	for other in nearby:
		if other.node.is_plaza:continue
		for block in curbs[other.node].get(cell,[]):
			var side:=Vector2(block.side.x,block.side.z)
			var facing:=-out.dot(side)
			if facing<.55:continue
			var delta:=Geometry2D.get_closest_point_to_segment(center,block.back_a,block.back_b)-center
			var gap:=-delta.dot(side)/facing
			if gap<-.5*block.width-.15 or gap>.18 or absf(delta.cross(side))>.10:continue
			best=minf(best,gap)
	return best

static func _covered(p:Vector2,nearby:Array) -> bool:
	for other in nearby:
		if other.box.has_point(p) and Geometry2D.is_point_in_polygon(p,other.poly):return true
	return false

func _sill(town:Node3D,node:Path3D,poly:PackedVector2Array,nearby:Array,curbs:Dictionary) -> ArrayMesh:
	terrain=town.get_node("EditableGround")
	frame=node.global_transform
	back=frame.affine_inverse()
	lift=node.road_lift()
	# The surface cap and the ground keep their exact walkable elevation.
	# Shape a shallow stone bevel, a cut face and a soil contact band.
	var w:float=node.rim_width
	var h:=minf(.046,minf(node.thickness*.3,w*.40))
	var outer:=clampf(w*1.5,.09,.245)
	var shape:=PackedVector2Array([Vector2(-w,.018),Vector2(-.81*w,h+.017),
		Vector2(-.13*w,h+.017),Vector2(0.,h+.008),Vector2(.015,.014),
		Vector2(.05,.012),Vector2(outer,.007)])
	var dirs:=PackedVector2Array()
	var edges:=PackedVector2Array()
	var sign_out:=1. if Geometry2D.is_polygon_clockwise(poly) else -1.
	for i in poly.size():
		var e:=(poly[(i+1)%poly.size()]-poly[i]).normalized()
		edges.append(Vector2(-e.y,e.x)*sign_out)
	for i in poly.size():
		var m:=(edges[i-1]+edges[i]).normalized()
		var shift:=m/maxf(.56,m.dot(edges[i]))
		# Limit miters at short notches and narrow concave corners.
		var size:=minf(poly[i].distance_to(poly[i-1]),poly[i].distance_to(poly[(i+1)%poly.size()]))
		dirs.append(shift*minf(1.,size/maxf(.06,w)))
	var uv:=PackedVector2Array()
	var bands:=PackedVector2Array()
	var station:=0.
	var previous:=-1
	for i in poly.size():
		var j:=(i+1)%poly.size()
		var center:=(poly[i]+poly[j])*.5
		var gap:=poly[i].distance_to(poly[j])
		var out:=edges[i]
		if gap<.0001 or _covered(center+out*.055,nearby) or _covered(center-out*.035,nearby) or not Geometry2D.is_point_in_polygon(center-out*minf(w*.7,.12),poly):
			previous=-1
			station+=gap
			continue
		# One raised stone per boundary. Close any narrow grass slit with
		# a recessed, flat continuation of the paving under the road kerb.
		var shared:=_curb_gap(center,out,nearby,curbs)
		if is_finite(shared):
			if shared>-.025:
				var base:=vertices.size()
				for k in [i,j]:
					for d in [-.018,shared+.046]:
						var at:Vector2=poly[k]+dirs[k]*d
						var point:=Vector3(at.x,frame.origin.y,at.y)
						var y: float = terrain.data.get_surface_height(point)
						point.y=(y if is_finite(y) else frame.origin.y)+lift+.017
						vertices.append(back*point)
						uv.append(at)
						bands.append(Vector2(-1.,d))
				indices.append_array(PackedInt32Array([base,base+1,base+3,base+3,base+2,base]))
			previous=-1
			station+=gap
			continue
		for k in [i,j]:
			if k==i and previous>=0:continue
			var start:=vertices.size()
			for section in shape:
				var at:=poly[k]+dirs[k]*section.x
				var point:=Vector3(at.x,frame.origin.y,at.y)
				var y: float = terrain.data.get_surface_height(point)
				point.y=(y if is_finite(y) else frame.origin.y)+lift+section.y
				vertices.append(back*point)
				uv.append(at)
				bands.append(Vector2(station+(gap if k==j else 0.),section.x))
			if previous>=0:
				for n in range(1,shape.size()):
					var a:=previous+n
					var b:=start+n
					indices.append_array(PackedInt32Array([a-1,a,b,b,b-1,a-1]))
			previous=start
		station+=gap
	if indices.is_empty():return null
	var arrays:=[]
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX]=vertices
	arrays[Mesh.ARRAY_TEX_UV]=uv
	arrays[Mesh.ARRAY_TEX_UV2]=bands
	arrays[Mesh.ARRAY_INDEX]=indices
	var result:=ArrayMesh.new()
	result.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES,arrays)
	return result

func _inside(p: Vector2, neighbors: Array, cuts: Array) -> bool:
	for n in neighbors:
		if not n.pad and n.box.has_point(p) and Geometry2D.is_point_in_polygon(p,n.poly):
			return true
	for zone in cuts:
		if zone.rect.has_point(p):
			for loop in zone.patches:
				if Geometry2D.is_point_in_polygon(p,loop):
					return true
	return false

func _paved(p: Vector2, nearby: Array) -> bool:
	for n in nearby:
		if not n.pad or n.node.finish==3 or not n.box.grow(1.55).has_point(p):
			continue
		var poly: PackedVector2Array = n.poly
		if Geometry2D.is_point_in_polygon(p,poly):
			return true
		for j in poly.size():
			if p.distance_squared_to(Geometry2D.get_closest_point_to_segment(p,poly[j-1],poly[j]))<2.25:
				return true
	return false

# Include the same raster offset on the shared junction and on its arms.
# Omitting it left wedges of asphalt visible through the shallow channel.
static func _deck_height(path:Node3D) -> float:
	return path.deck_lift()+(.008 if path.finish==3 and path.control_grading and path.grade_terrain else 0.)

func _surface(p: Vector2) -> Vector3:
	var v := Vector3(p.x,frame.origin.y,p.y)
	if terrain and terrain.data and roadway.follow_ground:
		var h: float = terrain.data.get_surface_height(v)
		if is_finite(h):
			v.y=h
	var offset:=lift
	for zone in local_cuts:
		var rect:Rect2=zone.rect
		var gap:=p.distance_to(p.clamp(rect.position,rect.end))
		if gap<.65:
			var cap:bool=gap<=.001
			var owner:Path3D=zone.owner if cap else roadway
			var seams:Array=zone.roads[owner].seams
			var y:=_deck_height(zone.owner)
			if not cap:
				for g in seams:
					if g.has("lip") and g.rect==rect and not g.cap and (p-g.portal).dot(g.outward)>=-.001:
						y=g.height
						break
			offset=lerpf(y,lift,smoothstep(0.,.65,gap))+preload("junction_profile.gd").adjustment(seams,p,cap)
			break
	v.y+=offset
	return v

func generate(town: Node3D, path: Node3D, nearby: Array, cuts: Array, stamp: String) -> void:
	terrain = town.get_node("EditableGround")
	frame = path.global_transform
	back = frame.affine_inverse()
	lift = _deck_height(path)
	roadway = path
	local_cuts=cuts
	var connected_pads := []
	for other in nearby:
		if other.pad and _can_join(path,other.node):
			connected_pads.append(other)
	var box:=_bounds(path.footprint).grow(4.)
	for gate in Profile.GATES:
		if box.has_point(gate[0]):
			entries.append([gate[1], gate[2], gate[3]])
	for line in Profile.routes():
		if not str(line.name).ends_with("门"):
			continue
		for i in range(1,line.points.size()):
			var a:=Vector2(line.points[i-1][0],line.points[i-1][2])
			if box.has_point(a):
				var b:=Vector2(line.points[i][0],line.points[i][2])
				entries.append([a,b,pow(line.w*.5+.35,2.)])
	# Keep the source IDs on the uncut portions. The window boundary is a
	# shared seam, never a road edge. Only the winner owns the corner arcs.
	var sections := []
	var spine := Curve2D.new()
	spine.bake_interval=.65
	for v in path.curve.tessellate(5,4.):
		var wp:=path.to_global(v)
		spine.add_point(Vector2(wp.x,wp.z))
	var bare:bool=path.finish in [0,4] and path.follow_ground and path.verge_width>.001 and absf(path.road_lift())<.14
	if spine.point_count<2 or (path.edge_style==OMIT and not bare and path.edge_edits.is_empty()):
		path.set_frontage(stamp,null,[])
		return
	var shoulders:=[]
	var obstacles:=[]
	if bare:
		for other in nearby:
			if _can_join(path,other.node):obstacles.append(other)
	var poly:PackedVector2Array=path.footprint
	var spans:=[]
	for i in poly.size():
		var a:=poly[i]
		var b:=poly[(i+1)%poly.size()]
		var count:=maxi(1,roundi(a.distance_to(b)/STEP))
		for j in count:
			var p:=a.lerp(b,j/float(count))
			var q:=a.lerp(b,(j+1.)/count)
			var pieces:=[[p,q]]
			for zone in cuts:
				var rect:Rect2=zone.rect
				if not rect.intersects(Rect2(p,q-p).abs().grow(.001)):
					continue
				var kept:=[]
				for pair in pieces:
					_clip(pair[0],pair[1],rect,kept)
				pieces=kept
			for pair in pieces:
				spans.append([pair[0],pair[1],"%d:%d"%[i,j],false])
	var occurrences:={}
	for zone in cuts:
		if zone.owner!=path:
			continue
		var members:PackedStringArray=[]
		for node in zone.roads:
			members.append(str(node.name))
		members.sort()
		var key:=hash(members)
		var number:int=occurrences.get(key,0)
		occurrences[key]=number+1
		for n in zone.patches.size():
			var cap:PackedVector2Array=zone.patches[n]
			for i in cap.size():
				var a:=cap[i-1]
				var b:=cap[i]
				var rect:Rect2=zone.rect
				var v:=b-a
				if absf(v.x)<.0002 and (absf(a.x-rect.position.x)<.0002 or absf(a.x-rect.end.x)<.0002): continue
				if absf(v.y)<.0002 and (absf(a.y-rect.position.y)<.0002 or absf(a.y-rect.end.y)<.0002): continue
				var count:=maxi(1,roundi(v.length()/STEP))
				for j in count:
					var p:=a.lerp(b,j/float(count))
					var q:=a.lerp(b,(j+1.)/count)
					spans.append([p,q,"J%d:%d:%d:%d:%d"%[key,number,n,i,j],true,cap])
	var length:=spine.get_baked_length()
	for span in spans:
		var p:Vector2=span[0]
		var q:Vector2=span[1]
		if p.distance_squared_to(q)<.000004:
			continue
		var mid:=(p+q)*.5
		var along:=(q-p).normalized()
		var outside:=Vector2(-along.y,along.x)
		var station:=spine.get_closest_offset(mid)
		var foot:=spine.sample_baked(station)
		var dir:=spine.sample_baked(minf(station+.1,length))-spine.sample_baked(maxf(station-.1,0.))
		var sx:=1 if dir.cross(mid-foot)>0. else -1
		var key:String=span[2]
		if span[3]:
			if Geometry2D.is_point_in_polygon(mid+outside*.001,span[4]):
				outside=-outside
		else:
			if absf(dir.normalized().dot(along))<.36 or station<.01 or length-station<.01:
				continue
			if (mid-foot).dot(outside)<0.:
				outside=-outside
			key="%s:"%sx+key
			if _inside(mid+outside*.025,nearby,[]):
				continue
		var override:Dictionary=path.edge_edits.get(key,{})
		var kind:int=override.get("style",path.edge_style)
		var auto:=kind==0
		if auto:
			# An apron overlapping the lane is an entrance. Keep explicit
			# modules and curbs running alongside an adjacent sidewalk.
			if override.is_empty() and _covered(mid-outside*.035,connected_pads) and _covered(mid+outside*.055,connected_pads):
				continue
			var pad:=_paved(mid,nearby)
			if path.finish==4 or (path.finish==0 and not str(path.name).contains("渡_")):
				kind=BOTH
			elif path.finish==3:
				# Dirt verges have no suspended gutters. Explicit styles and
				# hand-edited modules still take precedence over automatic trim.
				kind=OMIT
			elif path.finish==2 or str(path.name).contains("渡_"):
				kind=CHANNEL if pad else OMIT
			else:
				kind=BOTH if pad else OMIT
		if kind==OMIT or override.get("deleted",false):
			if bare:shoulders.append([p,q,outside,false])
			continue
		var flush:bool=kind==BOTH and auto and (_near_entry(mid) or path.is_opening(station))
		var local:Vector2=override.get("offset",Vector2.ZERO)
		var vec:=frame.basis*Vector3(local.x,0,local.y)
		var offset:=Vector2(vec.x,vec.z)
		var w:float=path.edge_width*override.get("scale",1.)
		if override.has("turn"):
			p=mid+(p-mid).rotated(override.turn)
			q=mid+(q-mid).rotated(override.turn)
			outside=outside.rotated(override.turn)
		var x:=_surface(p+offset)
		var y:=_surface(q+offset)
		if absf(x.y-y.y)>p.distance_to(q)*.62:
			continue
		var side:=Vector3(outside.x,0,outside.y)
		var tall:float=override.get("height",path.edge_height)
		# Lower the outside stone across a driveway or raised crossing.
		# The inlet is a separate, intermittent strip on its roadway side.
		if flush and not override.has("height"):tall=minf(tall,.036)
		var grate:bool=kind!=CURB and not span[3] and posmod(floori(station/STEP)+sx,6)==0
		sections.append({"id":key,"a":x,"b":y,"side":side,"style":kind,"width":w,"height":tall,"grate":grate,
			"rise":override.get("rise",0.),"spin":override.get("turn3",Basis.IDENTITY)})
	_join(sections)
	if bare:
		for block in sections:
			if block.style!=CHANNEL or block.spin!=Basis.IDENTITY or not is_zero_approx(block.rise):continue
			var side:=Vector2(block.side.x,block.side.z)
			shoulders.append([block.drain_a,block.drain_b,side,true])
	if not shoulders.is_empty():_shoulders(shoulders,obstacles,path.verge_width)
	var mesh: ArrayMesh
	if not indices.is_empty():
		var arrays := []
		arrays.resize(Mesh.ARRAY_MAX)
		arrays[Mesh.ARRAY_VERTEX] = vertices
		arrays[Mesh.ARRAY_NORMAL] = normals
		arrays[Mesh.ARRAY_COLOR] = colors
		arrays[Mesh.ARRAY_INDEX] = indices
		mesh=ArrayMesh.new()
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES,arrays)
		mesh.surface_set_name(0,"路缘、排水与路肩")
		if not shoulders.is_empty():mesh.set_meta("has_verge",true)
	path.set_frontage(stamp,mesh,sections)

# A rolled pavement edge, fractured cut and compacted gravel bed. Stations
# share one cross section, including on the clipped arcs of a junction.
func _shoulders(spans:Array,obstacles:Array,width:float) -> void:
	var sides:={}
	var rows:={}
	for span in spans:
		for p:Vector2 in [span[0],span[1]]:
			var key:=Vector2i((p*500.).round())
			sides[key]=sides.get(key,Vector2.ZERO)+span[2]
	for span in spans:
		var p:Vector2=span[0]
		var q:Vector2=span[1]
		var steps:=maxi(1,ceili(p.distance_to(q)/.255))
		var prev:PackedVector3Array
		for i in steps+1:
			var point:=p.lerp(q,float(i)/steps)
			var key:=Vector2i((point*500.).round())
			if not rows.has(key):
				var side:Vector2=sides.get(key,span[2]).normalized()
				side/=maxf(.74,side.dot(span[2]))
				rows[key]=_shoulder_row(point,side,width,obstacles,span[3])
			var row:PackedVector3Array=rows[key]
			if not prev.is_empty() and not row.is_empty():
				for k in range(1,row.size()):
					var start:=vertices.size()
					_quad(prev[k-1],row[k-1],row[k],prev[k],Vector3.UP,Color.WHITE)
					if vertices.size()==start:continue
					# Alpha encodes distance across the bed, not transparency.
					# Kerb colours are all >= .94, never in this interval.
					var band:int=k+(3 if span[3] else 0)
					colors[start]=Color(1.,1.,1.,.16*(band-1))
					colors[start+1]=colors[start]
					colors[start+2]=Color(1.,1.,1.,.16*band)
					colors[start+3]=colors[start+2]
			prev=row

func _shoulder_row(point:Vector2,side:Vector2,width:float,obstacles:Array,drain:bool) -> PackedVector3Array:
	var row:=PackedVector3Array()
	var base:=_surface(point)
	var ripple:=.12*sin(4.7*point.x+2.9*point.y)+.08*sin(7.3*point.y-5.9*point.x)
	var reach:=width*(1.+ripple)
	for other in obstacles:
		if not other.box.grow(reach+.3).has_point(point):continue
		var inset:float=minf(.245,other.node.rim_width*1.5) if other.pad else .025
		if Geometry2D.is_point_in_polygon(point,other.poly):return row
		for i in range(1,6):
			var d:=reach*i*.2
			if Geometry2D.is_point_in_polygon(point+side*(d+inset),other.poly):
				reach=d-reach*.2
				break
	if reach<.007:return row
	var lip:=minf(.054,reach*.23)*(1.+ripple)
	var tip:=_surface(point+side*reach)
	if absf(tip.y-base.y)>.65*reach+.06:return row
	var up:=Vector3.UP
	var out:=Vector3(side.x,0.,side.y)
	var h:=maxf(.008,lift)
	if drain:
		row.append(base-out*.012+up*.009)
	else:
		row.append(base-out*.028+up*.003)
		row.append(base+out*lip*.47+up*.005)
		row.append(base+out*lip-up*.002)
		row.append(base+out*(lip+minf(.012,.12*reach))-up*(h-.012))
	for f in [.47,1.]:
		var pt:=_surface(point+side*reach*f)
		row.append(pt-up*(h-(.014 if f<1. else .008)))
	return row

# Split an original module at a junction window. Never quantize a cut
# to a module centre or snap a filleted arc back onto the original strip.
static func _clip(a:Vector2,b:Vector2,box:Rect2,out:Array) -> void:
	var lo:=0.
	var hi:=1.
	var d:=b-a
	for i in 2:
		if absf(d[i])<.000001:
			if a[i]<box.position[i] or a[i]>box.end[i]:
				out.append([a,b])
				return
		else:
			var u:float=(box.position[i]-a[i])/d[i]
			var v:float=(box.end[i]-a[i])/d[i]
			lo=maxf(lo,minf(u,v))
			hi=minf(hi,maxf(u,v))
	if hi<=lo:
		out.append([a,b])
		return
	if lo>0.: out.append([a,a+d*lo])
	if hi<1.: out.append([a+d*hi,b])

var first:Vector3
var last:Vector3
var drop_a:float
var drop_b:float

static func _socket(p:Vector3) -> Vector2i:
	return Vector2i(roundi(p.x*500.),roundi(p.z*500.))

func _join(blocks:Array) -> void:
	var sockets:={}
	for block in blocks:
		for point in [block.a,block.b]:
			sockets.get_or_add(_socket(point),[]).append(block)
	for block in blocks:
		first=block.side
		last=block.side
		drop_a=0.
		drop_b=0.
		for i in 2:
			var pos:Vector3=block.a if i==0 else block.b
			for neighbor in sockets[_socket(pos)]:
				if is_same(block,neighbor):
					continue
				var cosine:float=block.side.dot(neighbor.side)
				if cosine<-.25:continue
				# Bisector scaled so both offsets remain the given width.
				var miter:Vector3=(block.side+neighbor.side)/(1.+cosine)
				var drop:float=maxf(0.,block.height-(.026 if neighbor.style==CHANNEL else neighbor.height)) if block.style!=CHANNEL else 0.
				if i==0:
					first=miter
					drop_a=drop
				else:
					last=miter
					drop_b=drop
				break
		var start:=vertices.size()
		_block(block.a,block.b,block.side,block.width,block.height,block.style,block.grate,hash(block.id))
		if block.style!=CHANNEL:
			var end:float=_curb_start(block.style,block.width)+block.width*.5
			var mid:Vector3=(block.a+block.b)*.5
			var a:Vector3=mid+block.spin*(block.a+first*end-mid)
			var b:Vector3=mid+block.spin*(block.b+last*end-mid)
			block.back_a=Vector2(a.x,a.z)
			block.back_b=Vector2(b.x,b.z)
		else:
			var end:float=_curb_start(CHANNEL,block.width)+.036
			var a:Vector3=block.a+first*end
			var b:Vector3=block.b+last*end
			block.drain_a=Vector2(a.x,a.z)
			block.drain_b=Vector2(b.x,b.z)
		if block.rise or block.spin!=Basis.IDENTITY:
			var mid:Vector3=(block.a+block.b)*.5
			var spin:Basis=block.spin
			var change:=Transform3D(spin,mid+Vector3.UP*block.rise-spin*mid)
			var local:=back*change*frame
			for j in range(start,vertices.size()):
				vertices[j]=local*vertices[j]
				normals[j]=(local.basis*normals[j]).normalized()
			block.a=change*block.a
			block.b=change*block.b
			block.side=spin*block.side

func _quad(a: Vector3,b: Vector3,c: Vector3,d: Vector3,face: Vector3,color: Color) -> void:
	var v := vertices.size()
	var n := (b-a).cross(d-a)
	if n.length_squared()<.0000000000001:
		return
	var flip := n.dot(face)>0.
	if not flip:
		n = -n
	n = (frame.basis.transposed()*n).normalized()
	for p: Vector3 in [a,b,c,d]:
		vertices.append(back*p)
		normals.append(n)
		colors.append(color)
	if flip:
		indices.append_array(PackedInt32Array([v,v+2,v+1,v,v+3,v+2]))
	else:
		indices.append_array(PackedInt32Array([v,v+1,v+2,v,v+2,v+3]))

func _band(a:Vector3,b:Vector3,s:Vector3,lo:float,hi:float,y0:float,y1:float,color:Color,cap:=false) -> void:
	var start:=Vector3.UP*(drop_a if cap else 0.)
	var finish:=Vector3.UP*(drop_b if cap else 0.)
	var u:=Vector3.UP*y0
	var v:=Vector3.UP*y1
	_quad(a+first*lo+u-start,b+last*lo+u-finish,b+last*hi+v-finish,a+first*hi+v-start,Vector3.UP*(hi-lo)-s*(y1-y0),color)

static func _curb_start(kind:int,w:float) -> float:
	return .025 if kind==CURB else -.081+w*.54

func _block(a: Vector3,b: Vector3,s: Vector3,w: float,h: float,kind: int,grate: bool,seed_value: int) -> void:
	var light := .94+.018*posmod(seed_value,7)
	var top := Color(.57,.535,.45)*light
	var shade := Color(.35,.319,.275)*light
	var metal := Color(.202,.228,.227)
	var seam := Color(.195,.188,.17)
	var inner := -.081
	var outer := _curb_start(kind,w)
	var along := (b-a).normalized()
	if kind!=CURB:
		# A rolled lip, sloping apron and recessed wet joint share the miter
		# at every module. Widths scale together on hand-edited narrow blocks.
		var span:=w*.54
		var rail:=span*.12
		var apron:=Color(.388,.38,.338)*light
		var wet:=Color(.181,.205,.2)*light
		_band(a,b,s,inner,inner+rail*.4,.005,.022,shade)
		_band(a,b,s,inner+rail*.4,inner+rail,.022,.024,top.lightened(.12))
		if grate:
			_band(a,b,s,inner+rail,inner+rail,.024,.006,metal)
			_band(a,b,s,inner+rail,outer-rail,.006,.006,wet.darkened(.51))
			_band(a,b,s,outer-rail,outer-rail,.006,.024,metal)
			var bars:=maxi(1,roundi(a.distance_to(b)*12.))
			for i in bars:
				# Interpolate both ends of each slat, including on curved roads.
				var t:float=(i+.5)/bars
				var l:float=t-.24/bars
				var r:float=t+.24/bars
				var left:=a.lerp(b,l)+Vector3.UP*.026
				var right:=a.lerp(b,r)+Vector3.UP*.026
				var dl:=first.lerp(last,l)
				var dr:=first.lerp(last,r)
				var x:=left+dl*(inner+rail)
				var y:=left+dl*(outer-rail)
				_quad(x,right+dr*(inner+rail),right+dr*(outer-rail),y,Vector3.UP,Color(.348,.379,.361))
				_quad(x,y,y-Vector3.UP*.019,x-Vector3.UP*.019,-along,metal)
		else:
			_band(a,b,s,inner+rail,inner+span*.25,.024,.014,apron.darkened(.12))
			_band(a,b,s,inner+span*.25,inner+span*.58,.014,.008,apron)
			_band(a,b,s,inner+span*.58,inner+span*.66,.008,.007,wet.lightened(.14))
			_band(a,b,s,inner+span*.66,inner+span*.79,.007,.007,wet)
			_band(a,b,s,inner+span*.79,outer-rail,.007,.024,shade)
		_band(a,b,s,outer-rail,outer,.024,.021,metal if grate else apron.lightened(.14))
		if kind==CHANNEL:
			_band(a,b,s,outer,outer+.036,.021,.006,shade)
			return
	var end := outer+w*.5
	var gap:=minf(.005,a.distance_to(b)*.04)
	var x:=a+along*gap
	var y:=b-along*gap
	_band(a,b,s,outer,end,.018,.018,seam)
	_band(x,y,s,outer,outer,-.085,h-.012,shade,true)
	_band(x,y,s,outer,outer+.016,h-.012,h,top.lightened(.12),true)
	_band(x,y,s,outer+.016,end-.016,h,h,top,true)
	_band(x,y,s,end-.016,end,h,h-.013,shade.lightened(.22),true)
	_band(x,y,s,end,end,h-.013,-.11,shade,true)
	for i in 2:
		var point:=x if i==0 else y
		var axis:=first if i==0 else last
		var lo:=point+axis*outer
		var hi:=point+axis*end
		var up:=Vector3.UP*(h-.012-(drop_a if i==0 else drop_b))
		_quad(lo-Vector3.UP*.085,hi-Vector3.UP*.085,hi+up,lo+up,-along if i==0 else along,shade.darkened(.23))
