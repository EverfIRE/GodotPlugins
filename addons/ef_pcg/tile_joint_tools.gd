@tool
extends RefCounted
## A joint is one edge of a brick zone, never a road control point.
## All persisted coordinates stay local to the Path3D.
var p:EditorPlugin
var panel:VBoxContainer
var edge:OptionButton
var angle:SpinBox
var shift:SpinBox
var width:SpinBox
var offset:SpinBox
var direction:OptionButton
var first:=Vector2.INF
var segment:=PackedVector2Array()
var _last_edge:=-1
var _selected_zone:Dictionary
var _keep_edge:=-1

func build(editor:EditorPlugin) -> void:
	p=editor
	panel=p._section()
	p.box=panel
	edge=p._options("分区接缝 · 高亮选中边",[])
	edge.item_selected.connect(select_edge)
	p._button("在视口点两点定位接缝",begin)
	angle=p._spin("接缝方向（°）",-180.,180.,0.,.01)
	shift=p._spin("沿法线平移（米）",-50.,50.,0.,.01)
	p._buttons([["按角平分线对缝",bisect],["应用接缝",apply]])
	width=p._spin("压边砖宽（米）· 0 只留灰缝",0.,.45,0.,.005)
	direction=p._options("压边砖长边",["顺接缝铺","横跨接缝铺"])
	offset=p._spin("沿缝错位（米）",-5.,5.,0.,.005)
	p._button("应用压边砖设置",apply_course)
	panel.hide()
	p.box=p.bricks

func _valid() -> bool:
	return p.toggle.button_pressed and is_instance_valid(p.tile_target) and p.tile_target==p._active_surface() \
		and p.zone_list.selected>0 and p.zone_list.selected<=p.tile_target.tile_zones.size()

func _zone() -> Dictionary:
	return p.tile_target.tile_zones[p.zone_list.selected-1]

func refresh() -> void:
	panel.visible=_valid() and p.mode.selected!=p.EDIT_ZONE
	segment.clear()
	if not panel.visible:return
	var node:Path3D=p.tile_target
	var zone:=_zone()
	var poly:PackedVector2Array=node.tile_polygon(zone)
	edge.clear()
	for i in poly.size():
		var span:PackedVector2Array=node.visible_joint(poly,i)
		var label:="边 %d"%[i+1]
		label+="  ·  %.2f 米"%span[0].distance_to(span[1]) if span.size()==2 else "  ·  铺面外"
		edge.add_item(label)
	var index:int=node.primary_joint(zone,poly)
	if _keep_edge>=0 and _keep_edge<poly.size():
		index=_keep_edge
	elif is_same(_selected_zone,zone) and _last_edge<poly.size() and _last_edge>=0:
		index=_last_edge
	_selected_zone=zone
	_keep_edge=-1
	edge.select(index)
	select_edge(index)

func select_edge(i:int) -> void:
	if not _valid():return
	first=Vector2.INF
	_last_edge=i
	var node:Path3D=p.tile_target
	var zone:=_zone()
	var poly:PackedVector2Array=node.tile_polygon(zone)
	var tangent:=poly[(i+1)%poly.size()]-poly[i]
	angle.value=rad_to_deg(tangent.angle())
	shift.value=0.
	var fallback:float=node.tile_border if node.primary_joint(zone,poly)==i else 0.
	var course:Vector2=zone.get("courses",{}).get(i,Vector2(fallback,0.))
	width.value=absf(course.x)
	direction.select(1 if course.x<0. else 0)
	offset.value=course.y
	segment=node.visible_joint(poly,i)
	if segment.is_empty():segment=PackedVector2Array([poly[i],poly[(i+1)%poly.size()]])
	p.update_overlays()

func begin() -> void:
	if not _valid():return
	p.mode.select(p.PLACE_JOINT)
	p._switch_tool(p.PLACE_JOINT)
	p.status.text=p.instructions.text

func bisect() -> void:
	if not _valid():return
	var mid:float=(p.tile_target.tile_angle+_zone().angle)*.5
	angle.value=wrapf(mid+90.*roundf((angle.value-mid)/90.),-180.,180.)
	apply()

# Changing a trim on another side must not reorient the brick field or
# silently commit a pending shift or rotation of the boundary itself.
func apply_course() -> void:
	if not _valid():return
	var zones:Array=p.tile_target.tile_zones.duplicate(true)
	var zone:Dictionary=zones[p.zone_list.selected-1]
	var courses:Dictionary=zone.get("courses",{})
	courses[edge.selected]=Vector2(-width.value if direction.selected==1 else width.value,offset.value)
	zone.courses=courses
	_keep_edge=edge.selected
	p._surface_values({"tile_zones":zones})

func apply() -> void:
	if not _valid() or segment.size()!=2:return
	var dir:=Vector2.from_angle(deg_to_rad(angle.value))
	var pivot:=(segment[0]+segment[1])*.5
	_place(pivot+Vector2(-dir.y,dir.x)*shift.value,dir)

# Move only the cut. The two adjacent sides are extended/trimmed along their
# original lines, so the rest of the paving and its collision do not move.
static func recut(poly:PackedVector2Array,i:int,at:Vector2,dir:Vector2) -> PackedVector2Array:
	var result:=poly.duplicate()
	var j:=(i+1)%poly.size()
	for pair in [[i,(i-1+poly.size())%poly.size()],[j,(j+1)%poly.size()]]:
		var start:=poly[pair[0]]
		var side:=poly[pair[1]]-start
		var hit=Geometry2D.line_intersects_line(at,dir,start,side)
		if hit==null or not hit.is_finite() or (hit-start).dot(side)>=side.length_squared():
			return PackedVector2Array()
		result[pair[0]]=hit
	if Geometry2D.is_polygon_clockwise(result)!=Geometry2D.is_polygon_clockwise(poly):
		return PackedVector2Array()
	for k in result.size():
		if result[k].distance_to(result[k-1])<.01:return PackedVector2Array()
	for k in result.size():
		if k==i or k==(i-1+result.size())%result.size() or k==j:continue
		if Geometry2D.segment_intersects_segment(result[i],result[j],result[k],result[(k+1)%result.size()])!=null:
			return PackedVector2Array()
	if Geometry2D.triangulate_polygon(result).size()!=3*(result.size()-2):return PackedVector2Array()
	return result

func _place(at:Vector2,dir:Vector2) -> void:
	var node:Path3D=p.tile_target
	var zones:Array=node.tile_zones.duplicate(true)
	var zone:Dictionary=zones[p.zone_list.selected-1]
	var poly:PackedVector2Array=node.tile_polygon(zone)
	var i:=edge.selected
	var old:=(poly[(i+1)%poly.size()]-poly[i]).normalized()
	# Keep the vertices byte-identical when only the optional course changes.
	if absf(dir.cross(old))>.0001 or absf((at-poly[i]).cross(old))>.0001:
		var cut:=recut(poly,i,at,dir)
		if cut.is_empty() or node.visible_joint(cut,i).is_empty():
			p.status.text="接缝需穿过铺面，且不能越过相邻顶点。请减小偏移或换一条边。"
			return
		var local:PackedVector2Array=zone.points
		for k in [i,(i+1)%poly.size()]:
			var point:=node.to_local(Vector3(cut[k].x,node.global_position.y,cut[k].y))
			local[k]=Vector2(point.x,point.z)
		zone.points=local
	zone.seam_edge=i
	_keep_edge=i
	if p.mode.selected==p.PLACE_JOINT:
		p.mode.select(0)
		p._switch_tool(0)
	p._surface_values({"tile_zones":zones})

func handle(cam:Camera3D,event:InputEvent) -> bool:
	if not _valid():
		p.mode.select(0)
		p._switch_tool(0)
		return false
	p.camera=cam
	if event is InputEventKey and event.pressed:
		if event.keycode==KEY_ESCAPE:
			p.mode.select(0)
			p._switch_tool(0)
			return true
		if event.keycode==KEY_BACKSPACE:first=Vector2.INF
		return event.keycode in [KEY_DELETE,KEY_BACKSPACE,KEY_INSERT,KEY_TAB,KEY_ENTER]
	if event is InputEventMouseMotion:
		p.cursor=event.position
		p.update_overlays()
		return false
	if not event is InputEventMouseButton or event.button_index!=MOUSE_BUTTON_LEFT or event.alt_pressed:return false
	if not event.pressed:return true
	p.cursor=event.position
	var point:Vector2=p.tools.hit(cam,p.cursor)
	if not point.is_finite():return true
	var world:Vector3=p.tools.world(point)
	var here:=Vector2(world.x,world.z)
	if not first.is_finite():
		first=here
		p.status.text="再点一次确定接缝方向 · Esc 取消"
	elif first.distance_to(here)>.05:
		var dir:=(here-first).normalized()
		var anchor:=first
		first=Vector2.INF
		_place(anchor,dir)
	p.update_overlays()
	return true

func draw(ui:Control,cursor_hit:Vector2) -> void:
	if not panel.visible or not _valid() or segment.size()!=2:return
	var line:=PackedVector3Array()
	for pt in segment:line.append(p.layout.height(p.tile_target,pt))
	p._screen_line(ui,line,Color("43d6ff"),3.)
	if p.mode.selected!=p.PLACE_JOINT or not cursor_hit.is_finite():return
	var tip:Vector3=p.tools.world(cursor_hit)
	if first.is_finite():
		var origin:Vector3=p.layout.height(p.tile_target,first)
		p._screen_line(ui,PackedVector3Array([origin,tip]),Color.GOLD,3.)
		ui.draw_circle(p.camera.unproject_position(origin),5.,Color.GOLD)
	ui.draw_circle(p.camera.unproject_position(tip),5.,Color.GOLD)
