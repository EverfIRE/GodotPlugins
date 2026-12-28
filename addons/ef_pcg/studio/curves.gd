@tool
extends RefCounted
## Drafts are independent resources. Undo restores the original curve including authored metadata.
const Cuts = preload("../road_sections.gd")

static func valid(c:Curve3D) -> bool:
	if c.point_count<(3 if c.closed else 2):return false
	var previous := c.get_point_position(c.point_count-1)
	for i in c.point_count:
		var p := c.get_point_position(i)
		if (i>0 or c.closed) and previous.is_equal_approx(p):return false
		previous = p
	if not c.closed:return true
	var outline := PackedVector2Array()
	for p in c.tessellate(5,4.):outline.append(Vector2(p.x,p.z))
	if outline.size()>1 and outline[-1].is_equal_approx(outline[0]):outline.remove_at(outline.size()-1)
	return not Geometry2D.triangulate_polygon(outline).is_empty()

static func insert(source:Curve3D,after:int) -> Curve3D:
	var c := source.duplicate(true) as Curve3D
	var end := (after+1)%c.point_count
	var a := c.get_point_position(after)
	var d := c.get_point_position(end)
	if not c.closed and end==0:
		c.add_point(a+(a-c.get_point_position(after-1)).normalized()*2.)
		return c
	# Split both halves at t = .5 without changing the shape of the Bézier.
	var b := a+c.get_point_out(after)
	var v := d+c.get_point_in(end)
	var u := (a+b*2.+v)*.25
	var w := (b+v*2.+d)*.25
	var mid := (u+w)*.5
	var tilt := (c.get_point_tilt(after)+c.get_point_tilt(end))*.5
	c.set_point_out(after,(b-a)*.5)
	c.set_point_in(end,(v-d)*.5)
	c.add_point(mid,u-mid,w-mid,after+1)
	c.set_point_tilt(after+1,tilt)
	Cuts.reindex(c,after+1,1)
	return c

static func remove(source:Curve3D,index:int) -> Curve3D:
	if source.point_count <= (3 if source.closed else 2): return null
	var c := source.duplicate(true) as Curve3D
	c.remove_point(index)
	Cuts.reindex(c,index,-1)
	return c

static func moved(source:Curve3D,index:int,position:Vector3) -> Curve3D:
	var c := source.duplicate(true) as Curve3D
	c.set_point_position(index,position)
	return c
