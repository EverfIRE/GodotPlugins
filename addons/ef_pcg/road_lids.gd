@tool
extends RefCounted
## Placement is stored as metres along the curve and a signed cross offset.
## Resolve against the current deck, never edit the stored intent on rebuild.
const RADIUS:=.48
const MAX_SLOTS:=4

static func at(path:Path3D,station:float) -> Vector4:
	var curve:=path.curve
	var pos:=path.to_global(curve.sample_baked(station))
	var tangent:=path.global_basis*(curve.sample_baked(station+.12)-curve.sample_baked(station-.12))
	var axis:=Vector2(tangent.x,tangent.z).normalized()
	return Vector4(pos.x,pos.z,axis.x,axis.y)

static func slot_at(path:Path3D,world:Vector3) -> Vector2:
	var station:=path.curve.get_closest_offset(path.to_local(world))
	var frame:=at(path,station)
	var across:=Vector2(world.x-frame.x,world.z-frame.y).dot(Vector2(-frame.w,frame.z))
	return Vector2(station,across)

static func _fits(path:Path3D,point:Vector2,clearance:float,placed:Dictionary) -> bool:
	for rect:Rect2 in path.cover_windows:
		if rect.grow(RADIUS+.18).has_point(point):return false
	for other:Dictionary in placed.values():
		if other.point.distance_squared_to(point)<1.44:return false
	var poly:PackedVector2Array=path.footprint
	if not Geometry2D.is_point_in_polygon(point,poly):return false
	for i in poly.size():
		if point.distance_squared_to(Geometry2D.get_closest_point_to_segment(point,poly[i-1],poly[i]))<clearance*clearance:return false
	return true

static func resolve(path:Path3D,slots:PackedVector2Array) -> Dictionary:
	var result:={}
	if path.is_plaza or path.finish not in [0,4] or not path.curve or path.footprint.size()<3:return result
	var length:=path.curve.get_baked_length()
	var clearance:=.68 if path.markings in [1,3] else RADIUS
	for index in mini(MAX_SLOTS,slots.size()):
		var request:=slots[index]
		if not request.is_finite() or request.x<RADIUS or request.x>length-RADIUS:continue
		# Search both ways around a junction. Don't teleport a cover to the
		# other end of the road if there isn't room near the chosen station.
		for j in 65:
			var station:=request.x+ceili(j*.5)*.25*(1. if j%2 else -1.)
			if station<RADIUS or station>length-RADIUS:continue
			if path.markings!=0 and ((path.crosswalks.x>=0. and absf(path.crosswalks.x-station)<2.15) or (path.crosswalks.y>=0. and absf(path.crosswalks.y-station)<2.15)):continue
			var frame:=at(path,station)
			var side:=Vector2(-frame.w,frame.z)
			if side.is_zero_approx():continue
			var center:=Vector2(frame.x,frame.y)
			var sign_side:=signf(request.y) if request.y!=0. else 1.
			var min_side:=.51 if path.markings>=2 else 0.
			var offset:=clampf(absf(request.y),min_side,12.)
			while true:
				var point:=center+side*(offset*sign_side)
				if _fits(path,point,clearance,result):
					result[index]={"point":point,"slot":Vector2(station,offset*sign_side),"shader":Vector4(point.x,point.y,frame.z,frame.w)}
					break
				if offset<=min_side:break
				offset=maxf(min_side,offset-.08)
			if result.has(index):break
	return result
