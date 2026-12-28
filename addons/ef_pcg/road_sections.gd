@tool
extends RefCounted
## Store absolute section angles in the curve's local XZ plane. Curve3D's
## tilt is reserved for banking. Duplicating the curve keeps every lock undoable.
const KEY:=&"linyuan_cross_sections"
## Signed full-width deltas in metres, independent of the section angle.
## An absent value always follows the road's existing taper at that point.
const WIDTH_KEY := &"linyuan_width_offsets"
const MIN_WIDTH := .25
const MAX_WIDTH := 24.

static func offsets(curve: Curve3D) -> Dictionary:
	return curve.get_meta(WIDTH_KEY, {}) if curve else {}

static func save_offsets(curve: Curve3D, values: Dictionary) -> void:
	if not values.is_empty():
		curve.set_meta(WIDTH_KEY, values)
	elif curve.has_meta(WIDTH_KEY):
		curve.remove_meta(WIDTH_KEY)

static func set_offset(curve: Curve3D, index: int, delta: float) -> void:
	var values := offsets(curve).duplicate()
	if absf(delta) < .00001:
		values.erase(index)
	else:
		values[index] = delta
	save_offsets(curve, values)

## Evaluate terminal tapers only at authored sections. Interpolate the final
## widths, so the end of a blend cannot create an invisible extra control.
static func width_samples(curve: Curve3D, points: PackedVector3Array, width:=0., ends:=Vector2.ZERO, blend:=0.) -> PackedVector2Array:
	var samples := PackedVector2Array()
	var values := offsets(curve)
	if curve.closed:ends=Vector2.ZERO
	if (values.is_empty() and ends.is_zero_approx()) or points.size() < 2:
		return samples
	var distance := 0.
	var index := 0
	for i in points.size():
		if i:
			var d := points[i] - points[i-1]
			distance += Vector2(d.x,d.z).length()
		while index < curve.point_count and points[i].is_equal_approx(curve.get_point_position(index)):
			samples.append(Vector2(distance,values.get(index,0.)))
			index += 1
	if curve.closed:
		samples.append(Vector2(distance,values.get(0,0.)))
	if width>0.:
		for k in samples.size():
			var s:=samples[k]
			var base:=width_at(width,ends,blend,distance,s.x)
			samples[k].y=clampf(base+s.y,MIN_WIDTH,MAX_WIDTH)-width
	return samples

static func offset_at(samples: PackedVector2Array, station: float) -> float:
	if samples.is_empty():
		return 0.
	var lo := 0
	var hi := samples.size()-1
	while hi > lo+1:
		var mid := (lo+hi) >> 1
		if samples[mid].x < station:
			lo = mid
		else:
			hi = mid
	var a := samples[lo]
	var b := samples[hi]
	var weight := clampf((station-a.x)/maxf(b.x-a.x,.00001),0.,1.)
	return lerpf(a.y,b.y,weight)

## Streamed vegetation is indexed before the road meshes exist. Use the
## same width controls as the road, including the original bridge tapers.
static func clearance_radii(path: Path3D, points: PackedVector3Array) -> PackedFloat32Array:
	var radii:=PackedFloat32Array()
	if path.is_plaza:return radii
	var samples:=width_samples(path.curve,points,path.width,path.terminal_widths,path.width_blend)
	if samples.is_empty():return radii
	var station:=0.
	for i in points.size():
		if i>0:
			var d:=points[i]-points[i-1]
			station+=Vector2(d.x,d.z).length()
		radii.append(.5*(path.width+offset_at(samples,station)))
	return radii

static func radius_on(line:PackedVector2Array,radii:PackedFloat32Array,i:int,foot:Vector2) -> float:
	var span:=line[i].distance_to(line[i-1])
	var t:=foot.distance_to(line[i-1])/maxf(span,.00001)
	return lerpf(radii[i-1],radii[i],clampf(t,0.,1.))

static func point_width(path: Path3D, index: int, result: Dictionary = {}, draft:Curve3D=null) -> float:
	var base: float = path.width
	var curve: Curve3D = draft if draft else path.curve
	if not curve.closed and path.terminal_widths != Vector2.ZERO:
		var points: PackedVector3Array = curve.tessellate(5,4.)
		if (curve.has_meta(KEY) or curve.has_meta(WIDTH_KEY)) and result.get("valid",false):
			points = result.centers
		var total := 0.
		var station := 0.
		for i in range(1,points.size()):
			var d := points[i] - points[i-1]
			total += Vector2(d.x,d.z).length()
			if points[i].is_equal_approx(curve.get_point_position(index)):
				station = total
		base = width_at(base,path.terminal_widths,path.width_blend,total,station)
	return base

## Chainage is measured in the road's local XZ plane, including for sloped bridge ramps.
static func width_at(width: float, ends: Vector2, transition: float, length: float, station: float) -> float:
	var span := minf(length*.5, transition)
	if span > .001:
		if ends.x > .0 and station < span:
			return lerpf(maxf(.25, ends.x), width, smoothstep(0.,span,station))
		if ends.y > .0 and length - station < span:
			return lerpf(maxf(.25, ends.y), width, smoothstep(0.,span,length-station))
	return width

static func locks(curve:Curve3D) -> Dictionary:
	return curve.get_meta(KEY,{}) if curve else {}

static func save(curve:Curve3D,values:Dictionary) -> void:
	if values.is_empty():
		if curve.has_meta(KEY):curve.remove_meta(KEY)
	else:curve.set_meta(KEY,values)

static func reindex(curve:Curve3D,index:int,delta:int) -> void:
	for key in [KEY, WIDTH_KEY]:
		if not curve.has_meta(key):continue
		var out:={}
		var entries: Dictionary = curve.get_meta(key)
		for i in entries:
			if delta<0 and i==index:continue
			out[i+delta if i>=index else i]=entries[i]
		if key == KEY: save(curve,out)
		else: save_offsets(curve,out)

static func normalize_angle(a:float) -> float:
	return wrapf(a+PI*.5,0.,PI)-PI*.5

static func axis(angle:float) -> Vector3:
	return Vector3(cos(angle),0.,sin(angle))

static func angle(v:Vector3) -> float:
	return normalize_angle(atan2(v.z,v.x))

static func _auto(a:Vector3,b:Vector3) -> Vector3:
	var incoming:=Vector3(-a.z,0.,a.x).normalized()
	var outgoing:=Vector3(-b.z,0.,b.x).normalized()
	var lateral:=(incoming+outgoing).normalized()
	if lateral.is_zero_approx():lateral=outgoing
	return lateral/maxf(.6,lateral.dot(outgoing))

# Sparse cross sections at curve samples. Changing a cut shears the two
# adjoining spans continuously; dense mesh rows are interpolated later.
static func profile(curve:Curve3D,width:float,joints:PackedVector3Array,angles:Dictionary) -> Dictionary:
	if not curve or curve.point_count<2:return {}
	var nodes:={}
	for i in curve.point_count:nodes[curve.get_point_position(i)]=i
	var centers:=PackedVector3Array()
	var controls:={}
	for pt in curve.tessellate(5,4.):
		if not centers.is_empty() and pt.distance_squared_to(centers[-1])<.000025:continue
		if nodes.has(pt):controls[nodes[pt]]=centers.size()
		centers.append(pt)
	if centers.size()<2:return {}
	var side:=PackedVector3Array()
	for i in centers.size():
		var a:=centers[i]-centers[i-1] if i>0 else centers[1]-centers[0]
		var b:=centers[i+1]-centers[i] if i+1<centers.size() else a
		if joints.size()==2:
			if i==0 and not joints[0].is_zero_approx():a=-joints[0]
			if i==centers.size()-1 and not joints[1].is_zero_approx():b=joints[1]
		side.append(_auto(a,b)*width*.5)
	var valid:=true
	# A short inner kerb can turn back on itself even before the user
	# rotates a section. Correct only the automatic frame of the affected
	# span. Manual directions are applied afterwards and still validated.
	var repaired:=false
	var left:=-1
	for k in controls:
		var right:int=controls[k]
		if left>=0 and _folded(centers,side,left,right):
			var chord:=centers[right]-centers[left]
			var normal:=Vector3(-chord.z,0.,chord.x).normalized()
			# An overshooting Bézier handle can reverse the endpoint tangent.
			if left==0 and normal.dot(side[left])<0.:
				side[left]=normal*width*.5
				repaired=true
			if right==centers.size()-1 and normal.dot(side[right])<0.:
				side[right]=normal*width*.5
				repaired=true
			if right==left+1 and _folded(centers,side,left,right):
				for idx in [left,right]:
					var auto_side:=side[idx]
					if auto_side.dot(normal)>0.:
						side[idx]=auto_side.normalized().lerp(normal,.15).normalized()*auto_side.length()
						repaired=true
		left=right
	var shifts:={}
	for k in controls:
		var j:int=controls[k]
		var delta:=Vector3.ZERO
		if angles.has(k):
			var dir:=axis(angles[k])
			var automatic:=side[j]
			if dir.dot(automatic)<0.:dir=-dir
			# Keep the projected road width unchanged on a diagonal cut.
			var alignment:=dir.dot(automatic.normalized())
			if alignment<.16:valid=false
			delta=dir*automatic.length()/maxf(.16,alignment)-automatic
		shifts[j]=delta
	var previous:=-1
	for j:int in shifts:
		if previous>=0 and (not shifts[j].is_zero_approx() or not shifts[previous].is_zero_approx()):
			var dist:=0.
			for i in range(previous+1,j+1):dist+=centers[i].distance_to(centers[i-1])
			var travel:=0.
			for i in range(previous+1,j+1):
				travel+=centers[i].distance_to(centers[i-1])
				if i<j:side[i]+=shifts[previous].lerp(shifts[j],travel/dist)
		side[j]+=shifts[j]
		previous=j
	# Very tight Bézier bends can produce a tiny loop on their inside shoulder.
	# Skip folded subdivision rows, never a control point or a locked section.
	var keep:=PackedInt32Array()
	var anchors:={}
	for k in controls:anchors[controls[k]]=k
	for i in centers.size():
		while not keep.is_empty() and _folded(centers,side,keep[-1],i):
			if anchors.has(keep[-1]):break
			keep.resize(keep.size()-1)
		if not keep.is_empty() and _folded(centers,side,keep[-1],i):
			if not anchors.has(i):continue
			valid=false
		keep.append(i)
	if keep.size()!=centers.size():
		for i in keep.size():
			if anchors.has(keep[i]):controls[anchors[keep[i]]]=i
			centers[i]=centers[keep[i]]
			side[i]=side[keep[i]]
		centers.resize(keep.size())
		side.resize(keep.size())
	return {"centers":centers,"side":side,"controls":controls,"valid":valid,"repaired":repaired}

static func _folded(centers:PackedVector3Array,side:PackedVector3Array,a:int,b:int) -> bool:
	for sign_value in [-1.,1.]:
		var segment:Vector3=centers[b]-centers[a]+(side[b]-side[a])*sign_value
		for r in [a,b]:
			if segment.x*side[r].z-segment.z*side[r].x<.000001:return true
	return false

static func allowed(path:Path3D,curve:Curve3D) -> bool:
	if path.is_plaza or not curve.has_meta(KEY):return true
	return profile(curve,path.width,path.joints,locks(curve)).get("valid",false)
