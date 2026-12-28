@tool
extends RefCounted
## Control heights are world metres, independent of the pivot of a moved road.
static func median(sorted: PackedFloat32Array) -> float:
	var m := sorted.size() >> 1
	return sorted[m] if sorted.size()%2 else (sorted[m-1]+sorted[m])*.5

static func majority(values: PackedFloat32Array) -> float:
	if values.is_empty(): return 0.
	var sorted := values.duplicate()
	sorted.sort()
	var middle := median(sorted)
	var first := 0
	var best := 0
	var level := middle
	for i in sorted.size():
		while sorted[i]-sorted[first] > .180001:
			first += 1
		var n := i-first+1
		if n < best: continue
		var center := median(sorted.slice(first,i+1))
		if n>best or absf(center-middle)<absf(level-middle):
			level = center
			best = n
	return level if best*2>values.size() or best>=3 else middle

static func levels(node: Path3D) -> PackedFloat32Array:
	var y := PackedFloat32Array()
	for i in node.curve.point_count:
		y.append(node.to_global(node.curve.get_point_position(i)).y)
	return y

static func adjusted(node: Path3D, mode: String, selected := -1, value := 0.) -> Curve3D:
	var result := node.curve.duplicate(true) as Curve3D
	var y := levels(node)
	var n := y.size()
	if n == 0: return result
	var flat := majority(y)
	if mode=="selected" and selected>=0 and selected<n:
		flat = y[selected]
	elif mode=="level":
		flat = value
	var dist := PackedFloat32Array([0.])
	var points := PackedVector3Array()
	for i in n:
		var p := node.to_global(result.get_point_position(i))
		if i:
			var v := p-points[-1]
			dist.append(dist[-1]+Vector2(v.x,v.z).length())
		points.append(p)
	if mode=="smooth" and not node.is_plaza:
		# Reject a single spike before smoothing. Preserve both tie-ins.
		var raw := y.duplicate()
		for i in range(1,n-1):
			if (raw[i]-raw[i-1])*(raw[i]-raw[i+1])>0. and minf(absf(raw[i]-raw[i-1]),absf(raw[i]-raw[i+1]))>.18:
				y[i] = (raw[i-1]+raw[i+1])*.5
		for pass_id in 3:
			raw = y.duplicate()
			for i in range(1,n-1):
				var t := (dist[i]-dist[i-1])/maxf(.0001,dist[i+1]-dist[i-1])
				y[i] = lerpf(raw[i],lerpf(raw[i-1],raw[i+1],t),.65)
	elif mode=="slope" and not node.is_plaza:
		for i in n:
			y[i]=lerpf(y[0],y[-1],dist[i]/maxf(dist[-1],.001))
	else:
		y.fill(flat)
	for i in n:
		var p := points[i]
		p.y = y[i]
		result.set_point_position(i,node.to_local(p))
		var incoming := node.global_basis*result.get_point_in(i)
		var outgoing := node.global_basis*result.get_point_out(i)
		incoming.y=0.
		outgoing.y=0.
		result.set_point_in(i,node.global_basis.inverse()*incoming)
		result.set_point_out(i,node.global_basis.inverse()*outgoing)
	return result

# A raised boundary defines a slope across the interior. Cache each triangle's
# plane once per changed contour instead of fitting it at every terrain sample.
static func plaza_faces(contour:PackedVector3Array) -> Array:
	var xz:=PackedVector2Array()
	var vertices:=PackedVector3Array()
	for pt in contour:
		var flat:=Vector2(pt.x,pt.z)
		if xz.is_empty() or not xz[-1].is_equal_approx(flat):
			xz.append(flat)
			vertices.append(pt)
	if xz.size()>1 and xz[0].is_equal_approx(xz[-1]):xz.resize(xz.size()-1)
	var faces:=[]
	if xz.size()<3:return faces
	var indices:=Geometry2D.triangulate_polygon(xz)
	for i in range(0,indices.size(),3):
		var a:=indices[i]
		var b:=indices[i+1]
		var c:=indices[i+2]
		var plane:=Plane(vertices[a],vertices[b],vertices[c])
		if absf(plane.normal.y)<.00001:continue
		faces.append([xz[a],xz[b],xz[c],plane])
	return faces

static func plaza_height(faces:Array,point:Vector2) -> float:
	for face in faces:
		if Geometry2D.point_is_inside_triangle(point,face[0],face[1],face[2]):
			var plane:Plane=face[3]
			return (plane.d-plane.normal.x*point.x-plane.normal.z*point.y)/plane.normal.y
	return NAN
