@tool
extends RefCounted
## Point and span IDs are independent. Their unique endpoint union is derived
## only when applying an operation, so toggling one edge preserves its neighbours.
const Backend=preload("backend.gd")
const Cuts=preload("road_sections.gd")
var points:={}
var spans:={}

func clear() -> void:
	points.clear()
	spans.clear()

func indices(count:int,closed:bool) -> Dictionary:
	var result:={}
	if count<2:return result
	if Backend.core:
		for i in Backend.core.path_indices(count,closed,PackedInt32Array(points.keys()),PackedInt32Array(spans.keys())):
			result[i]=1.
	else:
		for i in points:
			if i>=0 and i<count:result[i]=1.
		for i in spans:
			if i>=0 and i<(count if closed else count-1):
				result[i]=1.
				result[(i+1)%count]=1.
	return result

func pick(i:int,edge:bool,append:bool,count:int,closed:bool) -> void:
	var pool:=spans if edge else points
	if i<0 or i>=count-int(edge and not closed):return
	if append:
		if not pool.erase(i):pool[i]=true
	elif not (pool.has(i) or not edge and indices(count,closed).has(i)):
		clear()
		pool[i]=true

func all(count:int,closed:bool,edges:bool) -> void:
	clear()
	var pool:=spans if edges else points
	for i in (count-int(edges and not closed)):pool[i]=true

func marquee(pixels:PackedVector2Array,rect:Rect2,closed:bool,edges:bool,append:bool) -> void:
	if not append:clear()
	var pool:=spans if edges else points
	var n:=pixels.size()
	for i in (n-int(edges and not closed)):
		var a:=pixels[i]
		var b:=pixels[(i+1)%n] if edges else a
		if a.is_finite() and b.is_finite() and rect.has_point(a) and rect.has_point(b):pool[i]=true

static func transform_curve(c:Curve3D,weights:Dictionary,edit:Transform3D) -> void:
	if Backend.core:
		var raw:Dictionary=c.get("_data")
		raw.points=Backend.core.transform_path(raw.points,weights,edit)
		c.set("_data",raw)
		return
	for i in weights:
		if i<0 or i>=c.point_count:continue
		var w:=clampf(weights[i],0.,1.)
		var v:=c.get_point_position(i)
		c.set_point_position(i,v.lerp(edit*v,w))
		v=c.get_point_in(i)
		c.set_point_in(i,v.lerp(edit.basis*v,w))
		v=c.get_point_out(i)
		c.set_point_out(i,v.lerp(edit.basis*v,w))

static func pivot(c:Curve3D,ids:Dictionary) -> Vector3:
	var center:=Vector3.ZERO
	for i in ids:center+=c.get_point_position(i)
	return center/maxi(1,ids.size())

static func remove(c:Curve3D,ids:Dictionary) -> bool:
	if c.point_count-ids.size()<(3 if c.closed else 2):return false
	var order:=ids.keys()
	order.sort()
	order.reverse()
	for i in order:
		Cuts.reindex(c,i,-1)
		c.remove_point(i)
	return true
