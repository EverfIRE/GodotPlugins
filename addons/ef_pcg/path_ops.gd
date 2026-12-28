@tool
extends RefCounted
const Backend = preload("backend.gd")
const Cuts=preload("res://addons/ef_pcg/road_sections.gd")
enum Falloff { HARD,SMOOTH,LINEAR,SHARP,ROUND }
const NAMES:=["关闭 · 只改选中","平滑","线性","尖锐","球形"]

static func falloff(t:float,shape:int) -> float:
	t=clampf(t,0.,1.)
	match shape:
		Falloff.SMOOTH:return 1.-smoothstep(0.,1.,t)
		Falloff.LINEAR:return 1.-t
		Falloff.SHARP:return (1.-t)*(1.-t)
		Falloff.ROUND:return sqrt(maxf(0.,1.-t*t))
	return 0.

## Measure world-space arc length instead of index distance or 3D proximity.
## A hairpin does not drag the other side of the road. Overlap never doubles a move.
static func weights(node:Path3D,selected:Dictionary,radius:float,shape:int) -> Dictionary:
	var c:=node.curve
	var out:={}
	for i in selected:
		if i>=0 and i<c.point_count:out[i]=1.
	if out.is_empty() or shape==0 or radius<=0.:return out
	var n:=c.point_count
	var count:=n if c.closed else n-1
	var lengths:=PackedFloat32Array()
	for i in count:
		var a:=c.get_point_position(i)
		var steps:=12 if c.get_point_out(i)!=Vector3.ZERO or c.get_point_in((i+1)%n)!=Vector3.ZERO else 1
		var d:=0.
		for step in range(1,steps+1):
			var b:=c.sample(i,step/float(steps))
			d+=(node.global_basis*(b-a)).length()
			a=b
		lengths.append(d)
	for dir in [-1,1]:
		var dist:=INF
		for k in (n*2 if c.closed else n):
			var i:=k%n if dir==1 else n-1-k%n
			if selected.has(i):dist=0.
			if dist<radius:out[i]=maxf(out.get(i,0.),falloff(dist/radius,shape))
			var edge:int=i if dir==1 else posmod(i-1,n)
			if edge<count:dist+=lengths[edge]
	return out

## Two passes with length-aware Laplacian correction. End anchors, authored
## elevations, banking, profile locks and unselected handles are retained.
static func smooth(c:Curve3D,weights_by_point:Dictionary,strength:float) -> Curve3D:
	var copy:=c.duplicate(true) as Curve3D
	var n:=c.point_count
	if n<3 or strength<=0.:return copy
	if Backend.core:
		var raw: Dictionary = c.get("_data")
		if raw.get("points") is PackedVector3Array and raw.points.size() == n * 3:
			raw.points = Backend.core.smooth_path(raw.points, c.closed, weights_by_point, strength)
			copy.set("_data", raw)
			return copy
	for pass_index in 2:
		var next:={}
		for i in weights_by_point:
			if not c.closed and (i==0 or i==n-1):continue
			var a:=copy.get_point_position(posmod(i-1,n))
			var p:=copy.get_point_position(i)
			var b:=copy.get_point_position((i+1)%n)
			var da:=(p-a).slide(Vector3.UP).length()
			var db:=(b-p).slide(Vector3.UP).length()
			var target:=a.lerp(b,da/maxf(.001,da+db))
			target.y=p.y
			next[i]=p.lerp(target,.46*strength*weights_by_point[i])
		for i in next:copy.set_point_position(i,next[i])
	for i in weights_by_point:
		var p:=copy.get_point_position(i)
		var before:bool=c.closed or i>0
		var after:bool=c.closed or i<n-1
		var a:Vector3=(p-copy.get_point_position(posmod(i-1,n))).slide(Vector3.UP) if before else Vector3.ZERO
		var b:Vector3=(copy.get_point_position((i+1)%n)-p).slide(Vector3.UP) if after else Vector3.ZERO
		var dir:=(a.normalized()+b.normalized()).normalized()
		if dir.is_zero_approx():continue
		var f:=minf(1.,strength*2.)*float(weights_by_point[i])
		if before:
			var v:=c.get_point_in(i)
			var length:=minf(a.length(),b.length()*1.5) if after else a.length()
			copy.set_point_in(i,v.lerp(-dir*length*.3+Vector3.UP*v.y,f))
		if after:
			var v:=c.get_point_out(i)
			var length:=minf(b.length(),a.length()*1.5) if before else b.length()
			copy.set_point_out(i,v.lerp(dir*length*.3+Vector3.UP*v.y,f))
	return copy

## If the inner shoulder of a tight curve folds back, ease only the offending
## controls towards their original positions. Do not unlock authored cuts.
static func safe_smooth(path:Path3D,selection:Dictionary,strength:float) -> Curve3D:
	var c:=path.curve
	var draft:=smooth(c,selection,strength)
	var target:=draft.duplicate(true) as Curve3D
	var weights:={}
	for iteration in 16:
		var profile:=Cuts.profile(draft,path.width,path.joints,Cuts.locks(draft))
		if profile.get("valid",false):return draft
		if profile.is_empty():break
		var trouble:={}
		for j in range(1,profile.centers.size()):
			if Cuts._folded(profile.centers,profile.side,j-1,j):
				for idx in [j-1,j]:
					var anchor:Variant=profile.controls.find_key(idx)
					if anchor==null:continue
					for k in range(maxi(0,anchor-1),mini(c.point_count,anchor+2)):
						if selection.has(k):trouble[k]=true
		if trouble.is_empty():break
		for i in trouble:
			var w:float=weights.get(i,1.)*.60
			if w<.015:w=0.
			weights[i]=w
			draft.set_point_position(i,c.get_point_position(i).lerp(target.get_point_position(i),w))
			draft.set_point_in(i,c.get_point_in(i).lerp(target.get_point_in(i),w))
			draft.set_point_out(i,c.get_point_out(i).lerp(target.get_point_out(i),w))
	# Also cover a locked cut that has become almost parallel to the route.
	for attempt in range(1,9):
		draft=smooth(c,selection,strength*pow(.5,attempt))
		if Cuts.profile(draft,path.width,path.joints,Cuts.locks(draft)).get("valid",false):return draft
	return null

static func adjusted(path:Path3D,weights_by_point:Dictionary,field:String,delta:float=0.) -> Curve3D:
	var c:=path.curve.duplicate(true) as Curve3D
	var locks:=Cuts.locks(c).duplicate()
	var offsets:=Cuts.offsets(c).duplicate()
	var profile:={}
	if field=="angle" or path.terminal_widths!=Vector2.ZERO:profile=Cuts.profile(c,path.width,path.joints,locks)
	for i in weights_by_point:
		var weight:float=weights_by_point[i]
		if field in ["reset","reset_width"]:offsets.erase(i)
		if field in ["reset","reset_angle"]:locks.erase(i)
		if field in ["width","scale"]:
			var base:=Cuts.point_width(path,i,profile)
			var old:=base+float(offsets.get(i,0.))
			var change:=delta if field=="width" else old*(delta-1.)
			var value:=clampf(old+weight*change,Cuts.MIN_WIDTH,Cuts.MAX_WIDTH)-base
			if absf(value)<.00001:offsets.erase(i)
			else:offsets[i]=value
		if field=="angle" and profile.get("controls",{}).has(i):
			var side:Vector3=profile.side[profile.controls[i]]
			var angle:=Cuts.angle(path.global_basis*side)+delta*weight
			locks[i]=Cuts.angle(path.global_basis.inverse()*Cuts.axis(angle))
	Cuts.save(c,locks)
	Cuts.save_offsets(c,offsets)
	return c

## A legacy end taper is independent of point offsets. When only part of
## that taper is reset, retain the other authored sections as metre offsets.
## The reset points then follow any future change of the road's base width.
static func reset_tapers(path:Path3D, draft:Curve3D, selected:Dictionary) -> Vector2:
	var ends:Vector2=path.terminal_widths
	if selected.size()==draft.point_count:return Vector2.ZERO
	if ends==Vector2.ZERO or draft.closed:return ends
	var curve:Curve3D=path.curve
	var centers:=curve.tessellate(5,4.)
	if curve.has_meta(Cuts.KEY) or curve.has_meta(Cuts.WIDTH_KEY):
		var profile:=Cuts.profile(curve,path.width,path.joints,Cuts.locks(curve))
		if profile.get("valid",false):centers=profile.centers
	var samples:=Cuts.width_samples(curve,centers,path.width,ends,path.width_blend)
	if samples.size()!=curve.point_count:return ends
	var length:=samples[-1].x
	var span:=minf(length*.5,path.width_blend)
	for i in selected:
		if samples[i].x<span:ends.x=0.
		if length-samples[i].x<span:ends.y=0.
	if ends==path.terminal_widths:return ends
	var values:=Cuts.offsets(draft).duplicate()
	for i in samples.size():
		if selected.has(i):continue
		var s:=samples[i]
		if (ends.x!=path.terminal_widths.x and s.x<span) or (ends.y!=path.terminal_widths.y and length-s.x<span):
			if is_zero_approx(s.y):values.erase(i)
			else:values[i]=s.y
	Cuts.save_offsets(draft,values)
	return ends

## Iterative Ramer–Douglas–Peucker on the ground plane. Preserve both ends.
static func simplify(points:PackedVector3Array,error:float) -> PackedVector3Array:
	if points.size()<3:return points.duplicate()
	var stack:=[Vector2i(0,points.size()-1)]
	var keep:={0:true,points.size()-1:true}
	while not stack.is_empty():
		var r:Vector2i=stack.pop_back()
		var a:=points[r.x].slide(Vector3.UP)
		var b:=points[r.y].slide(Vector3.UP)
		var best:=error*error
		var index:=-1
		for j in range(r.x+1,r.y):
			var p:=points[j].slide(Vector3.UP)
			var d:=p.distance_squared_to(Geometry3D.get_closest_point_to_segment(p,a,b))
			if d>best:
				best=d
				index=j
		if index>=0:
			keep[index]=true
			stack.append(Vector2i(r.x,index))
			stack.append(Vector2i(index,r.y))
	var result:=PackedVector3Array()
	for i in points.size():
		if keep.has(i):result.append(points[i])
	return result
