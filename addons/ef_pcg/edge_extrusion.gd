@tool
extends RefCounted
## Common edge selection, movement and extrusion for native paths, PCG and UV outlines.
const Layout=preload("res://addons/ef_pcg/layout_tools.gd")
const MIN_DEPTH:=.04
const TINT:=Color("8aedff")
const WARNING:=Color("ff775f")
const TRIM_START:=1
const TRIM_END:=2
var p:EditorPlugin
var enabled:=false
var node:Path3D
var edge:=-1
var zone_index:=-1
var source:Variant
enum Gesture { IDLE, MOVE, AXIS, EXTRUDE }
var gesture:=Gesture.IDLE
var grab_pixel:Vector2
var midpoint:Vector3
var axis:=-1
var scale_on_screen:Vector2
var offset:=Vector3.ZERO
var pressed_plus:=false
var hover:=-1
var hover_pending:=false
var hover_target:Path3D
var release_pending:=false
const SELECTED:=Color("ffca52")
const INK:=Color("142939")
var normal:=Vector2.ZERO
var plane:Plane
var start:Vector3
var draft_zone:Dictionary
var draft_curve:Curve3D
var wires:=PackedVector3Array()
var depth:=0.
var valid:=false
var new_edge:=-1

func enable(on:bool) -> void:
	if gesture!=Gesture.IDLE:cancel()
	if enabled and not on:p.status.text="已退出挤出，拖动边线可移动边界"
	enabled=on
	p.path_extrude.set_pressed_no_signal(on and p.mode.selected==4)
	p.zone_tool.extrude.set_pressed_no_signal(on and p.mode.selected==p.EDIT_ZONE)
	if on:p.status.text="挤出边 · 拖动箭头或边线，松手应用，Esc 取消"
	p.update_overlays()

func cancel() -> void:
	if zone_index>=0 and is_instance_valid(node):node._update_tiles()
	node=null
	source=null
	edge=-1
	zone_index=-1
	draft_zone={}
	draft_curve=null
	wires.clear()
	valid=false
	depth=0.
	gesture=Gesture.IDLE
	axis=-1
	offset=Vector3.ZERO
	pressed_plus=false
	hover=-1
	hover_target=null

func has_selection() -> bool:
	return edge>=0 and _source_current(_target())

func _target() -> Path3D:
	if not p.toggle.button_pressed:
		return p._active_surface() if p.point_mode.visible else null
	if not p.tools or not is_instance_valid(p.tools.town):return null
	if p.mode.selected==p.EDIT_ZONE and p.zone_tool._valid():return p.tile_target
	if p.mode.selected in [0,4]:return p._active_surface()
	return null

func _zone(target:Path3D) -> Dictionary:
	if p.toggle.button_pressed and p.mode.selected==p.EDIT_ZONE:
		return target.tile_zones[p.zone_list.selected-1]
	return {}

static func _xz(points:PackedVector3Array) -> PackedVector2Array:
	var flat:=PackedVector2Array()
	for at in points:flat.append(Vector2(at.x,at.z))
	return flat

func _points(target:Path3D,zone:Dictionary) -> PackedVector3Array:
	var points:=PackedVector3Array()
	if zone.is_empty():
		for i in target.curve.point_count:
			if p.toggle.button_pressed:points.append(p.layout.vertex(target,i))
			else:points.append(target.to_global(target.curve.get_point_position(i)))
	else:
		for point in zone.points:points.append(p.zone_tool._world(point))
	return points

static func _normal(flat:PackedVector2Array,i:int,closed:bool) -> Vector2:
	var along:=(flat[(i+1)%flat.size()]-flat[i]).normalized()
	var left:=Vector2(-along.y,along.x)
	if closed and not Geometry2D.is_polygon_clockwise(flat):return -left
	return left

func _mid(target:Path3D,zone:Dictionary,points:PackedVector3Array,i:int) -> Vector3:
	if not zone.is_empty():return p.zone_tool._world(zone.points[i].lerp(zone.points[(i+1)%points.size()],.5))
	return target.to_global(Layout._sample(target.curve,i,.5))

func _screen_direction(cam:Camera3D,mid:Vector3,direction:Vector2) -> Vector2:
	return (cam.unproject_position(mid+Vector3(direction.x,0.,direction.y))-cam.unproject_position(mid)).normalized()

func _hit(target:Path3D,zone:Dictionary,cam:Camera3D,pixel:Vector2) -> int:
	if not enabled and zone.is_empty():return Layout.span_hit(target,cam,pixel).get("index",-1)
	var points:=_points(target,zone)
	var closed:bool=not zone.is_empty() or target.is_plaza or target.curve.closed
	var flat:=_xz(points)
	var span_count:=points.size() if closed else points.size()-1
	var nearest:=11.
	var closest:=-1
	if enabled:
		for i in span_count:
			var anchor:=_mid(target,zone,points,i)
			if cam.is_position_behind(anchor):continue
			var mid:=cam.unproject_position(anchor)
			var arrow:=_screen_direction(cam,anchor,_normal(flat,i,closed))*17.
			var distance:=pixel.distance_to(mid+arrow)
			if not closed:distance=minf(distance,pixel.distance_to(mid-arrow))
			if distance<nearest:
				nearest=distance
				closest=i
		if closest>=0:return closest
	if zone.is_empty():return Layout.span_hit(target,cam,pixel).get("index",-1)
	for i in span_count:
		var a:=points[i]
		var b:=points[(i+1)%points.size()]
		if cam.is_position_behind(a) or cam.is_position_behind(b):continue
		var line_point:=Geometry2D.get_closest_point_to_segment(pixel,cam.unproject_position(a),cam.unproject_position(b))
		var distance:=pixel.distance_to(line_point)
		if distance<nearest:
			closest=i
			nearest=distance
	return closest

func _intersect(cam:Camera3D,pixel:Vector2) -> Variant:
	return plane.intersects_ray(cam.project_ray_origin(pixel),cam.project_ray_normal(pixel))

func _select(target:Path3D,zone:Dictionary,i:int) -> void:
	zone_index=p.zone_list.selected-1 if not zone.is_empty() else -1
	node=target
	edge=i
	source=zone if zone_index>=0 else target.curve
	var points:=_points(target,zone)
	var closed:bool=zone_index>=0 or target.is_plaza or target.curve.closed
	normal=_normal(_xz(points),i,closed)
	midpoint=_mid(target,zone,points,i)
	p.layout.control=-1
	if zone.is_empty():p.route_edit.anchor(target,i,true)
	else:p.zone_tool.batch.pick(i,true,false,points.size(),true)
	p.zone_tool.selected=-1
	p.status.text="已选边 %d · 拖动 %s 轴，或拖「挤出」创建新边"%[i+1,"X/Z" if zone_index>=0 else "X/Y/Z"]

func _begin(cam:Camera3D,pixel:Vector2,action:Gesture) -> void:
	grab_pixel=pixel
	plane=Plane(Vector3.UP,midpoint.y)
	var at=_intersect(cam,pixel)
	if at==null and action!=Gesture.AXIS:return
	if action==Gesture.EXTRUDE and zone_index>=0:
		var count:=2
		for item in node.tile_zones:count+=item.points.size()
		if count>node.MAX_EDGES:
			p.status.text="挤出需要新增两个顶点，本铺面已接近分区顶点上限"
			return
	if at!=null:start=at
	gesture=action
	if action==Gesture.EXTRUDE:p.status.text="向外拖动挤出新边 · 松手应用，Esc 取消"

func _source_current(target:Path3D) -> bool:
	if not is_instance_valid(node) or node!=target:return false
	if zone_index<0:return (not p.toggle.button_pressed or p.mode.selected!=p.EDIT_ZONE) and is_same(source,node.curve)
	return p.toggle.button_pressed and p.mode.selected==p.EDIT_ZONE and zone_index==p.zone_list.selected-1 and zone_index<node.tile_zones.size() and is_same(source,node.tile_zones[zone_index])

# At a square concave corner the connector retraces part of an adjacent edge.
# Trim that overlap when the connector ends strictly inside the adjacent edge.
static func _trim_corners(poly:PackedVector2Array,i:int,delta:Vector2,closed:bool) -> int:
	var end:=(i+1)%poly.size()
	var trim:=0
	if (closed or i>0) and _on_adjacent(poly[i],poly[i-1],delta):
		trim|=TRIM_START
	if (closed or end<poly.size()-1) and _on_adjacent(poly[end],poly[(end+1)%poly.size()],delta):
		trim|=TRIM_END
	return trim

static func _on_adjacent(origin:Vector2,neighbor:Vector2,delta:Vector2) -> bool:
	var along:=neighbor-origin
	var depth:=delta.dot(along.normalized())
	return depth>.01 and depth<along.length()-.01 and absf(delta.cross(along.normalized()))<.0001

static func _removed_indices(size:int,i:int,trim:int) -> PackedInt32Array:
	var removed:=PackedInt32Array()
	if (trim & TRIM_START)!=0:removed.append(i)
	if (trim & TRIM_END)!=0:removed.append((i+3)%(size+2))
	removed.sort()
	removed.reverse()
	return removed

static func _reindex(index:int,removed:PackedInt32Array) -> int:
	for i in removed:
		if i<index:index-=1
	return index

static func _curve_extruded(curve:Curve3D,i:int,delta:Vector3,removed:PackedInt32Array) -> Curve3D:
	var result:=curve.duplicate() as Curve3D
	var j:=(i+1)%curve.point_count
	var first:=curve.get_point_position(i)+delta
	var last:=curve.get_point_position(j)+delta
	result.set_point_out(i,Vector3.ZERO)
	result.set_point_in(j,Vector3.ZERO)
	result.add_point(first,Vector3.ZERO,curve.get_point_out(i),i+1)
	result.add_point(last,curve.get_point_in(j),Vector3.ZERO,i+2)
	result.set_point_tilt(i+1,curve.get_point_tilt(i))
	result.set_point_tilt(i+2,curve.get_point_tilt(j))
	Layout.Cuts.reindex(result,i+1,2)
	var offsets:=Layout.Cuts.offsets(curve)
	if offsets.has(i):Layout.Cuts.set_offset(result,i+1,offsets[i])
	if offsets.has(j):Layout.Cuts.set_offset(result,i+2,offsets[j])
	for index in removed:
		Layout.Cuts.reindex(result,index,-1)
		result.remove_point(index)
	return result

static func _samples(curve:Curve3D,closed:bool) -> PackedVector2Array:
	var points:=PackedVector3Array()
	for i in curve.point_count:
		points.append(curve.get_point_position(i))
		if (closed or i<curve.point_count-1) and Layout._bent(curve,i):
			for step in range(1,12):points.append(Layout._sample(curve,i,step/12.))
	return _xz(points)

static func _open_valid(points:PackedVector2Array) -> bool:
	for i in points.size()-1:
		var a:=points[i]
		var b:=points[i+1]
		if a.distance_to(b)<.003:return false
		for j in range(i+2,points.size()):
			if Geometry2D.get_closest_point_to_segment(points[j],a,b).distance_to(points[j])<.001:return false
			if j<points.size()-1 and Geometry2D.segment_intersects_segment(a,b,points[j],points[j+1])!=null:return false
	return true

func _zone_edge_index(old:int,next:int,removed:PackedInt32Array) -> int:
	var index:=old+int(old==edge)+2*int(old>edge)
	if old==next and removed.has(index):index=edge+2
	return _reindex(index,removed)

func _zone_extruded(delta:Vector2,removed:PackedInt32Array,trim:int) -> Dictionary:
	var zone:Dictionary=source.duplicate(true)
	var poly:PackedVector2Array=source.points.duplicate()
	var next:=(edge+1)%poly.size()
	var end:=poly[next]+delta
	poly.insert(edge+1,poly[edge]+delta)
	poly.insert(edge+2,end)
	for index in removed:poly.remove_at(index)
	zone.points=poly
	var primary:int=node.primary_joint(source,node.tile_polygon(source))
	zone.seam_edge=_zone_edge_index(primary,next,removed)
	if source.has("courses"):
		var courses:={}
		for i in source.courses:
			var course:Vector2=source.courses[i]
			if i==next and (trim & TRIM_END)!=0:course.y-=absf(depth)
			courses[_zone_edge_index(i,next,removed)]=course
		zone.courses=courses
	return zone

func _extrude(cam:Camera3D,pixel:Vector2) -> void:
	valid=false
	wires.clear()
	var at=_intersect(cam,pixel)
	if at==null:
		if zone_index>=0:node._update_tiles()
		return
	var drag:Vector3=at-start
	var closed:bool=zone_index>=0 or node.is_plaza or node.curve.closed
	depth=Vector2(drag.x,drag.z).dot(normal)
	if closed:depth=maxf(depth,0.)
	if absf(depth)<MIN_DEPTH:
		if zone_index>=0:node._update_tiles()
		p.status.text="向外拖出新边" if closed else "向道路两侧拖出新边"
		return
	# Free lateral displacement lets a new side follow a skewed extension.
	var shift:=Vector3(drag.x,0.,drag.z)
	offset=shift
	var delta:=node.global_basis.inverse()*shift
	var zone:Dictionary=source if zone_index>=0 else {}
	var points:=_points(node,zone)
	var end:=(edge+1)%points.size()
	var trim:=_trim_corners(_xz(points),edge,Vector2(shift.x,shift.z),closed)
	if zone_index<0:
		if (trim & TRIM_START)!=0 and Layout._bent(source,posmod(edge-1,points.size())):trim^=TRIM_START
		if (trim & TRIM_END)!=0 and Layout._bent(source,end):trim^=TRIM_END
	var removed:=_removed_indices(points.size(),edge,trim)
	new_edge=_reindex(edge+1,removed)
	if (trim & TRIM_START)==0:wires.append(points[edge])
	wires.append(points[edge]+shift)
	if zone_index<0 and Layout._bent(source,edge):
		for step in range(1,12):wires.append(node.to_global(Layout._sample(source,edge,step/12.))+shift)
	wires.append(points[(edge+1)%points.size()]+shift)
	if (trim & TRIM_END)==0:wires.append(points[end])
	if zone_index>=0:
		draft_zone=_zone_extruded(Vector2(delta.x,delta.z),removed,trim)
		valid=p.zone_tool.simple(draft_zone.points)
		if valid:node._update_tiles(_zones(draft_zone))
		else:node._update_tiles()
	else:
		draft_curve=_curve_extruded(source,edge,delta,removed)
		var flat:=_samples(draft_curve,closed)
		valid=(p.zone_tool.simple(flat) if closed else _open_valid(flat)) and Layout.Cuts.allowed(node,draft_curve)
	p.status.text="挤出 %.2f 米 · 松手应用"%absf(depth) if valid else "新边与轮廓相交或重叠，请缩短距离，或先在这条边上加点"

func _zones(zone:Dictionary) -> Array:
	if gesture!=Gesture.EXTRUDE and zone.has("split_group"):
		return p.zone_tool._linked(zone.points)
	var zones:Array=node.tile_zones.duplicate()
	zones[zone_index]=zone
	return zones

func _can_commit(poly:PackedVector2Array,closed:bool) -> bool:
	if not closed:return _open_valid(poly)
	if not p.zone_tool.simple(poly):return false
	var old:PackedVector2Array=source.points if zone_index>=0 else _samples(source,true)
	return Geometry2D.is_polygon_clockwise(poly)==Geometry2D.is_polygon_clockwise(old)

func _translate(shift:Vector3) -> void:
	valid=false
	wires.clear()
	offset=shift
	if shift.length_squared()<.00000001:
		if zone_index>=0:node._update_tiles()
		return
	var delta:=node.global_basis.inverse()*shift
	new_edge=edge
	if zone_index>=0:
		draft_zone=source.duplicate()
		var poly:PackedVector2Array=source.points.duplicate()
		var next:=(edge+1)%poly.size()
		var move:=Vector2(delta.x,delta.z)
		if p.zone_tool.batch.spans.size()+p.zone_tool.batch.points.size()>1:
			for j in p.zone_tool.batch.indices(poly.size(),true):poly[j]+=move
		elif gesture==Gesture.MOVE and p.zone_tool.extend.button_pressed:
			poly=p.zone_tool.slide(poly,edge,move)
		else:
			poly[edge]+=move
			poly[next]+=move
		valid=_can_commit(poly,true) and poly!=source.points
		if valid:
			draft_zone.points=poly
			var linked:=_zones(draft_zone)
			valid=not linked.is_empty()
			if valid:node._update_tiles(linked)
			else:node._update_tiles()
			for i in [edge-1,edge,next,(next+1)%poly.size()]:
				wires.append(p.zone_tool._world(poly[i]))
		else:node._update_tiles()
	else:
		draft_curve=source.duplicate(true)
		var count:=draft_curve.point_count
		var closed:bool=node.is_plaza or draft_curve.closed
		p.route_edit.move_points(node,draft_curve,delta)
		valid=_can_commit(_samples(draft_curve,closed),closed) and Layout.Cuts.allowed(node,draft_curve)
		var multiple:bool=p.route_edit.weights(node).size()>2
		for i in (range(count if closed else count-1) if multiple else range(edge-1,edge+2)):
			if closed or (i>=0 and i<count-1):
				_append_span(wires,node,draft_curve,posmod(i,count))
	if not valid:
		p.status.text="新轮廓会交叉、折返或重叠，松手恢复原形"
	elif zone_index>=0:
		p.status.text="移动 UV 边 · X %+.2f  Z %+.2f 米"%[shift.x,shift.z]
	else:
		p.status.text="移动边 · X %+.2f  Y %+.2f  Z %+.2f 米"%[shift.x,shift.y,shift.z]

static func _append_span(line:PackedVector3Array,target:Path3D,curve:Curve3D,i:int) -> void:
	if line.is_empty():line.append(target.to_global(curve.get_point_position(i)))
	if Layout._bent(curve,i):
		for k in range(1,17):line.append(target.to_global(Layout._sample(curve,i,k/16.)))
	else:line.append(target.to_global(curve.get_point_position((i+1)%curve.point_count)))

func _move(cam:Camera3D,event:InputEventMouse) -> void:
	var pixel:=event.position
	if gesture==Gesture.EXTRUDE:
		_extrude(cam,pixel)
		return
	var shift:=Vector3.ZERO
	if gesture==Gesture.AXIS:
		var amount:=(pixel-grab_pixel).dot(scale_on_screen)/scale_on_screen.length_squared()
		if event.shift_pressed:amount*=.1
		if event.ctrl_pressed:amount=snappedf(amount,p.nudge.value)
		shift[axis]=amount
	elif pixel.distance_to(grab_pixel)>=3.:
		var at=_intersect(cam,pixel)
		if at!=null:shift=at-start
		shift.y=0.
	_translate(shift)

func move_exact(shift:Vector3) -> bool:
	if not has_selection():return false
	if zone_index>=0 and not is_zero_approx(shift.y):
		p.status.text="UV 边使用 X 和 Z 轴"
		return true
	_translate(shift)
	_apply()
	return true

func insert_selected() -> bool:
	if not has_selection() or gesture!=Gesture.IDLE:return false
	if zone_index<0 and p.route_edit.spans.size()+p.route_edit.points.size()>1:return p.route_edit.topology(true)
	if zone_index>=0 and p.zone_tool.batch.spans.size()+p.zone_tool.batch.points.size()>1:return p.zone_tool.topology(true)
	var i:=edge
	if zone_index>=0:
		var poly:PackedVector2Array=source.points
		cancel()
		p.zone_tool._insert(i,poly[i].lerp(poly[(i+1)%poly.size()],.5))
	else:
		cancel()
		p._insert_at({"index":i,"t":.5})
	return true

func _apply() -> void:
	var extrusion:=gesture==Gesture.EXTRUDE
	var target:=node
	var keep:=edge
	var zone_mode:=zone_index>=0
	var changed:=valid
	var rejected:=not valid and (absf(depth)>=MIN_DEPTH if extrusion else not offset.is_zero_approx())
	if valid:
		keep=new_edge
		var action:="挤出边" if extrusion else "移动边"
		if zone_mode:p._surface_values({"tile_zones":_zones(draft_zone)},action+" · UV 分区")
		else:p.layout.commit_curve(node,draft_curve,-1,action,true)
	cancel()
	if is_instance_valid(target) and target==_target():
		_select(target,_zone(target),keep)
	if changed:p.status.text="已%s · Ctrl+Z 撤销，Ctrl+S 保存"%("挤出新边" if extrusion else "移动选中边")
	if rejected:p.status.text="轮廓相交或重叠，已恢复原形"
	p.update_overlays()

func _arrow(ui:Control,pos:Vector2,dir:Vector2) -> void:
	if dir.is_zero_approx():return
	var tip:=pos+dir*24.
	var base:=pos+dir*13.
	var wing:=Vector2(-dir.y,dir.x)*5.
	ui.draw_line(pos+dir*4.,tip,Color("142b38"),5.,true)
	ui.draw_line(pos+dir*4.,base,TINT,2.,true)
	ui.draw_colored_polygon(PackedVector2Array([tip,base+wing,base-wing]),TINT)

func _dimensions() -> Array:
	return [0,2] if zone_index>=0 else [0,1,2]

func _arms() -> Array:
	if not has_selection() or not p.axes.button_pressed:return []
	return p._project_arms(midpoint,_dimensions())

func _extrude_rect(cam:Camera3D) -> Rect2:
	var center:=cam.unproject_position(midpoint)
	var size:=Vector2(58,26)
	var box:=cam.get_viewport().get_visible_rect()
	var arms:=_arms()
	var best:=Rect2()
	var score:=-INF
	for dir in [Vector2(1,-1),Vector2(-1,-1),Vector2(1,1),Vector2(-1,1)]:
		var pos:Vector2=center+dir*Vector2(58.,42.)
		var room:=100.
		for arm in arms:
			room=minf(room,pos.distance_to(Geometry2D.get_closest_point_to_segment(pos,arm[0],arm[1])))
		var rect:=Rect2(pos-size*.5,size)
		if not box.encloses(rect):room-=200.
		if room>score:
			score=room
			best=rect
	return best

func _grip(cam:Camera3D,event:InputEventMouseButton) -> bool:
	if not has_selection() or cam.is_position_behind(midpoint):return false
	if _extrude_rect(cam).has_point(event.position):
		_begin(cam,event.position,Gesture.EXTRUDE)
		return true
	# Keep the centre free even when a projected axis runs along the selected edge.
	if event.position.distance_to(cam.unproject_position(midpoint))<28.:return false
	var arms:=_arms()
	var k:int=p._axis_hit(arms,event.position)
	if k<0:return false
	axis=_dimensions()[k]
	scale_on_screen=arms[k][2]
	_begin(cam,event.position,Gesture.AXIS)
	return true

func _press(target:Path3D,cam:Camera3D,event:InputEventMouseButton) -> bool:
	var pixel:=event.position
	var forced:=event.ctrl_pressed and event.shift_pressed
	if event.alt_pressed:return false
	if not forced and (event.ctrl_pressed or event.shift_pressed or event.double_click) and not enabled:
		cancel()
		return false
	if not forced and _grip(cam,event):return true
	var zone:=_zone(target)
	var extruding:=enabled or forced
	if not extruding:
		if p.toggle.button_pressed and zone.is_empty() and not has_selection():
			if not p.rotating and p._axis_hit(p._arms(),pixel)>=0:return false
		for point in _points(target,zone):
			if not cam.is_position_behind(point) and pixel.distance_to(cam.unproject_position(point))<10.:
				cancel()
				return false
	var i:=_hit(target,zone,cam,pixel)
	if i<0:
		cancel()
		return enabled
	var use_plus:=false
	if not extruding and (target!=node or i!=edge):
		if zone.is_empty():
			use_plus=Layout.span_hit(target,cam,pixel,true).get("index",-1)==i
		else:
			var plus:Vector2=p.zone_tool._plus(zone.points,p.zone_tool._pixels(zone.points),i)
			use_plus=pixel.distance_to(plus)<11.
	if zone.is_empty() and (not p.toggle.button_pressed or p.mode.selected!=4):
		p._point_mode()
		if not p.toggle.button_pressed or target!=_target():return false
	cancel()
	_select(target,zone,i)
	pressed_plus=use_plus
	_begin(cam,pixel,Gesture.EXTRUDE if extruding else Gesture.MOVE)
	return true

func handle(cam:Camera3D,event:InputEvent) -> bool:
	var left:bool=event is InputEventMouseButton and event.button_index==MOUSE_BUTTON_LEFT
	if left and not event.pressed and release_pending:
		release_pending=false
		return true
	if p.dragging or p.zone_tool._drag!=p.zone_tool.Drag.NONE:return false
	var target:=_target()
	if edge>=0 and not _source_current(target):cancel()
	if not is_instance_valid(target) or not target.curve or not target.is_visible_in_tree():return false
	if p.toggle.button_pressed and p.mode.selected==p.EDIT_ZONE and not is_same(_zone(target),p.zone_tool._zone):
		p.zone_tool.refresh()
	p.camera=cam
	if event is InputEventKey and event.pressed:
		if event.keycode==KEY_ESCAPE and (edge>=0 or enabled):
			if edge>=0:
				release_pending=gesture!=Gesture.IDLE
				cancel()
				p.route_edit.clear()
				p.status.text="已取消边界编辑"
			else:enable(false)
			p.update_overlays()
			return true
		if event.keycode==KEY_INSERT and has_selection():return event.echo or gesture!=Gesture.IDLE or insert_selected()
		if edge>=0 and event.keycode in [KEY_DELETE,KEY_BACKSPACE]:
			if not event.echo and gesture==Gesture.IDLE:
				if zone_index>=0:p.zone_tool.topology(false)
				else:p.route_edit.topology(false)
			return true
		if gesture!=Gesture.IDLE and event.keycode in [KEY_ENTER,KEY_KP_ENTER,KEY_W,KEY_E]:return true
		return false
	if event is InputEventMouseMotion:
		p.cursor=event.position
		if gesture!=Gesture.IDLE:
			_move(cam,event)
			p.update_overlays()
			return true
		# Coalesce pointer samples. Clicks and drags always hit-test synchronously.
		if not hover_pending:
			hover_pending=true
			p.get_tree().process_frame.connect(_hover_update,CONNECT_ONE_SHOT)
		return false
	if not left:return false
	p.cursor=event.position
	if event.pressed:
		release_pending=false
		var claimed:=_press(target,cam,event)
		p.update_overlays()
		return claimed
	if gesture==Gesture.IDLE:return false
	if pressed_plus and event.position.distance_to(grab_pixel)<3.:
		gesture=Gesture.IDLE
		return insert_selected()
	_move(cam,event)
	_apply()
	return true

func _hover_update() -> void:
	hover_pending=false
	if not is_instance_valid(p) or not is_instance_valid(p.camera) or p.dragging or gesture!=Gesture.IDLE:return
	var target:=_target()
	if not is_instance_valid(target) or not target.curve or not target.is_visible_in_tree():return
	var nearest:=_hit(target,_zone(target),p.camera,p.cursor)
	if nearest!=hover or hover_target!=target:
		hover=nearest
		hover_target=target
		p.update_overlays()

func _highlight(ui:Control,target:Path3D,zone:Dictionary,i:int,color:Color) -> void:
	var line:=PackedVector3Array()
	if zone.is_empty():
		if i>=Layout.span_count(target):return
		_append_span(line,target,target.curve,i)
	else:
		if i>=zone.points.size():return
		line.append(p.zone_tool._world(zone.points[i]))
		line.append(p.zone_tool._world(zone.points[(i+1)%zone.points.size()]))
	p._screen_line(ui,line,INK,6.)
	p._screen_line(ui,line,color,3.)

func draw(ui:Control) -> void:
	var target:=_target()
	if not is_instance_valid(target) or not target.curve or not target.is_visible_in_tree():return
	var cam:Camera3D=p.camera
	var zone:=_zone(target)
	if edge>=0 and not _source_current(target):cancel()
	if gesture!=Gesture.IDLE and not wires.is_empty():
		p._screen_line(ui,wires,INK,6.)
		p._screen_line(ui,wires,TINT if valid else WARNING,3.5)
	if hover>=0 and hover_target==target and gesture==Gesture.IDLE and hover!=edge:
		_highlight(ui,target,zone,hover,TINT)
	if enabled and gesture==Gesture.IDLE:
		var points:=_points(target,zone)
		var flat:=_xz(points)
		var closed:bool=not zone.is_empty() or target.is_plaza or target.curve.closed
		for i in (points.size() if closed else points.size()-1):
			var mid:=_mid(target,zone,points,i)
			if cam.is_position_behind(mid):continue
			var pos:=cam.unproject_position(mid)
			var dir:=_screen_direction(cam,mid,_normal(flat,i,closed))
			_arrow(ui,pos,dir)
			if not closed:_arrow(ui,pos,-dir)
	if not has_selection() or cam.is_position_behind(midpoint):return
	_highlight(ui,target,zone,edge,SELECTED)
	if gesture==Gesture.EXTRUDE:return
	var center:=cam.unproject_position(midpoint)
	var shift:=cam.unproject_position(midpoint+offset)-center
	if axis>=0:shift=scale_on_screen*offset[axis]
	p._draw_move_axes(ui,_arms(),_dimensions(),axis,shift)
	ui.draw_circle(center+shift,5.,INK,true,-1.,true)
	ui.draw_circle(center+shift,3.,SELECTED,true,-1.,true)
	if gesture!=Gesture.IDLE:return
	var rect:=_extrude_rect(cam)
	var color:=Color.WHITE if rect.has_point(p.cursor) else SELECTED
	ui.draw_line(center,rect.get_center(),Color(color,.65),1.5,true)
	ui.draw_rect(rect,INK)
	ui.draw_rect(rect,color,false,1.5,true)
	ui.draw_string(ui.get_theme_default_font(),rect.position+Vector2(0.,18.),"挤出",HORIZONTAL_ALIGNMENT_CENTER,rect.size.x,14,color)
