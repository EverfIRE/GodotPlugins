@tool
extends RefCounted
## Edit one stored UV polygon independently of the Path3D and its grading.
const HELP:="金色是 UV 分区，青色是铺面边界。可将分区延伸到铺面外，避免砖纹在末端被截断。"
const INK:=Color("132535")
const GOLD:=Color("ffcf58")
const CYAN:=Color("57e4db")
const RED:=Color("ff695d")
enum Drag { NONE, POINT, EDGE, ALL, BOX }

var p:EditorPlugin
var creation:VBoxContainer
var edit:Button
var actions:HBoxContainer
var slices:HBoxContainer
var tip:Label
var extend:CheckBox
var extrude:CheckBox
var box_edges:CheckBox
var batch:=preload("path_selection.gd").new()
var selected:=-1
var _zone:Dictionary
var _drag:=Drag.NONE
var _edge:=-1
var _start:Vector2
var _plane:Plane
var _draft:PackedVector2Array
var _preview:Path3D
var _invalid:=false

func build(editor:EditorPlugin) -> void:
	p=editor
	edit=p._buttons([["编辑 UV 分区轮廓",begin]])[0]
	actions=p._buttons([["插入中点",insert_after],["删除选点",delete_point]])[0].get_parent()
	slices=p._buttons([["从所选端边分段",strip],["沿两点切分",arm_cut]])[0].get_parent()
	box_edges=p._check("Shift 从外部框选整段（默认选点）",false)
	extend=p._check("沿邻边延伸（限制自由拖动）",false)
	extrude=p._check("挤出分区边",false)
	extrude.toggled.connect(p.edge_tool.enable)
	tip=p._label("选端边起点（按编号递增）自动分段。选点后 Ctrl 点对侧可直切。点分区内部换区，拖共享点联动。Shift 点选增减点和边，拖动选区批量移动。Shift 拖内部移动整区。")
	creation=p._section()

func _valid() -> bool:
	return p.toggle.button_pressed and is_instance_valid(p.tile_target) and p.tile_target==p._active_surface() \
		and p.zone_list.selected>0 and p.zone_list.selected<=p.tile_target.tile_zones.size()

func refresh() -> void:
	var active:bool=p.mode.selected==p.EDIT_ZONE and _valid()
	edit.visible=not active and is_instance_valid(p.tile_target) and not p.tile_target.tile_zones.is_empty()
	actions.visible=active
	slices.visible=active
	box_edges.visible=active
	extend.visible=active
	extrude.visible=active
	tip.visible=active
	creation.visible=not active
	var current:Dictionary=p.tile_target.tile_zones[p.zone_list.selected-1] if active else {}
	if not is_same(_zone,current):
		cancel()
		_cut=false
		selected=-1
		batch.clear()
		_zone=current

func begin() -> void:
	if not is_instance_valid(p.tile_target) or p.tile_target.tile_zones.is_empty():return
	if p.zone_list.selected<1:
		# The last zone is rendered on top.
		p.zone_list.select(p.tile_target.tile_zones.size())
		p._select_zone(p.zone_list.selected)
	if not _valid():return
	p.mode.select(p.EDIT_ZONE)
	p._switch_tool(p.EDIT_ZONE)
	p.status.text="编辑分区 %d · 每次松手后可用 Ctrl+Z 撤销"%p.zone_list.selected

func finish() -> void:
	p.mode.select(0)
	p._switch_tool(0)
	p.status.text="已退出轮廓编辑 · Ctrl+S 保存铺装"

func cancel() -> void:
	if is_instance_valid(_preview):_preview._update_tiles()
	_preview=null
	_draft=PackedVector2Array()
	_drag=Drag.NONE
	_invalid=false

# Validate closing edges, repeated vertices and retraced collinear sides too.
static func simple(poly:PackedVector2Array) -> bool:
	var n:=poly.size()
	if n<3:return false
	for i in n:
		var a:=poly[i]
		var b:=poly[(i+1)%n]
		if not a.is_finite() or a.distance_to(b)<.01:return false
		for j in n:
			if j==i or j==(i+1)%n:continue
			var c:=poly[j]
			if Geometry2D.get_closest_point_to_segment(c,a,b).distance_to(c)<.001:return false
			if j>i and (j+1)%n!=i and Geometry2D.segment_intersects_segment(a,b,c,poly[(j+1)%n])!=null:return false
	return not Geometry2D.triangulate_polygon(poly).is_empty()

var _cut:=false

func arm_cut() -> void:
	if selected<0:
		p.status.text="先选择切线的起点"
		return
	_cut=true
	p.status.text="点击对侧顶点完成切分 · Esc 取消"

# Indices in a piece follow the original winding. Preserve trim only on
# surviving boundary edges, never duplicate a course across a new cut.
static func piece(source:Dictionary,ids:Array,primary:int) -> Dictionary:
	var points:PackedVector2Array=source.points
	var poly:=PackedVector2Array()
	var courses:Dictionary={}
	var edge:=0
	for i in ids.size():
		var idx:int=ids[i]
		poly.append(points[idx])
		if (idx+1)%points.size()==ids[(i+1)%ids.size()]:
			if idx==primary:edge=i
			if source.get("courses",{}).has(idx):courses[i]=source.courses[idx]
		else:
			var mid:=points[idx].lerp(points[ids[(i+1)%ids.size()]],.5)
			if not Geometry2D.is_point_in_polygon(mid,points):return {}
	if not simple(poly) or Geometry2D.is_polygon_clockwise(poly)!=Geometry2D.is_polygon_clockwise(points):return {}
	var result:=source.duplicate()
	result.points=poly
	result.seam_edge=edge
	result.erase("courses")
	if not courses.is_empty():result.courses=courses
	return result

func strip() -> void:
	if not _valid() or _drag!=Drag.NONE:return
	var n:int=_zone.points.size()
	if n<6 or n%2!=0:
		p.status.text="带状分段需要两侧点数相等且共至少 6 点，可点 + 补点或改用两点切分"
		return
	var node:Path3D=p.tile_target
	var primary:int=node.primary_joint(_zone,node.tile_polygon(_zone))
	var start:=selected if selected>=0 else primary
	var parts:=[]
	for i in range(0,n-2,2):
		var j:=i>>1
		var part:=piece(_zone,[posmod(start-j,n),(start+j+1)%n,(start+j+2)%n,posmod(start-j-1,n)],primary)
		if part.is_empty():
			p.status.text="切线越界或交叉，请换一个端边起点，或逐段切分"
			return
		var w:PackedVector2Array=node.tile_polygon(part)
		var axis:=w[2]+w[3]-w[0]-w[1]
		part.angle=snappedf(wrapf(rad_to_deg(axis.angle()),-90.,90.),.1)
		parts.append(part)
	_replace(parts)

func cut(a:int,b:int) -> void:
	_cut=false
	var n:int=_zone.points.size()
	if a<0 or b<0 or absi(a-b) in [0,1,n-1]:
		p.status.text="请选择两个不相邻的顶点"
		return
	var lo:=mini(a,b)
	var hi:=maxi(a,b)
	var primary:int=p.tile_target.primary_joint(_zone,p.tile_target.tile_polygon(_zone))
	var first:=piece(_zone,range(lo,hi+1),primary)
	var second:=piece(_zone,range(hi,n)+range(0,lo+1),primary)
	if first.is_empty() or second.is_empty():
		p.status.text="切线离开了分区或与边界相交，已保留原轮廓"
		return
	_replace([first,second])

func _replace(parts:Array) -> void:
	var node:Path3D=p.tile_target
	var zones:Array=node.tile_zones.duplicate()
	var at:int=p.zone_list.selected-1
	zones.remove_at(at)
	var group:int=_zone.get("split_group",0)
	if not group:
		for zone in zones:group=maxi(group,zone.get("split_group",0))
		group+=1
	for i in parts.size():
		parts[i].split_group=group
		zones.insert(at+i,parts[i])
	var count:=0
	for zone in zones:count+=zone.points.size()
	if zones.size()>node.MAX_ZONES or count>node.MAX_EDGES:
		p.status.text="切分将超过 8 个分区或 64 个顶点，已保留原轮廓"
		return
	p.edge_tool.cancel()
	p._surface_values({"tile_zones":zones},"切分砖面方向")
	p.status.text="已切为 %d 段 · 选各区调整角度，Ctrl+Z 撤销"%parts.size()

func _linked(poly:PackedVector2Array) -> Array:
	var zones:Array=p.tile_target.tile_zones.duplicate()
	var group:int=_zone.get("split_group",0)
	for i in zones.size():
		var other:Dictionary=zones[i]
		if is_same(other,_zone):
			zones[i]=other.duplicate()
			zones[i].points=poly
		elif group and other.get("split_group",0)==group and _drag!=Drag.ALL:
			var points:PackedVector2Array=other.points.duplicate()
			for k in points.size():
				var match_index:int=_zone.points.find(points[k])
				if match_index>=0:points[k]=poly[match_index]
			if points==other.points:continue
			if not simple(points) or Geometry2D.is_polygon_clockwise(points)!=Geometry2D.is_polygon_clockwise(other.points):return []
			zones[i]=other.duplicate()
			zones[i].points=points
	return zones

func _save(zone:Dictionary,point:int) -> void:
	var zones:Array=p.tile_target.tile_zones.duplicate()
	zones[p.zone_list.selected-1]=zone
	p._surface_values({"tile_zones":zones})
	selected=point
	p.update_overlays()

func insert_after() -> void:
	if (not batch.spans.is_empty() or batch.points.size()>1) and topology(true):return
	if p.edge_tool.insert_selected():return
	if not _valid() or _zone.is_empty() or _drag!=Drag.NONE:return
	if selected<0:
		p.status.text="请先选顶点，或直接点击边上的 +"
		return
	var poly:PackedVector2Array=_zone.points
	_insert(selected,poly[selected].lerp(poly[(selected+1)%poly.size()],.5))

func _insert(i:int,at:Vector2) -> void:
	var total:=0
	for item in p.tile_target.tile_zones:total+=item.points.size()
	if total>=p.tile_target.MAX_EDGES:
		p.status.text="该铺面已达到分区顶点上限"
		return
	var result:=_inserted(_zone,i,at)
	if not result.is_empty():_save(result,i+1)

func _inserted(original:Dictionary,i:int,at:Vector2) -> Dictionary:
	var node:Path3D=p.tile_target
	var zone:=original.duplicate(true)
	var poly:PackedVector2Array=zone.points.duplicate()
	poly.insert(i+1,at)
	if not simple(poly):
		p.status.text="新点离原顶点太近，请换个位置"
		return {}
	var world:PackedVector2Array=node.tile_polygon(original)
	var primary:int=node.primary_joint(original,world)
	# Keep the same miter even if splitting the longest edge makes it shorter.
	zone.seam_edge=primary+int(primary>i)
	var old:Dictionary=original.get("courses",{})
	var courses:={}
	for k in old:courses[k+int(k>i)]=old[k]
	zone.points=poly
	# Preserve the along-edge brick origin on both halves, in world metres.
	var course:Vector2=old.get(i,Vector2(node.tile_border if primary==i else 0.,0.))
	if old.has(i) or course.x!=0.:
		var span:float=world[i].distance_to(node.tile_polygon(zone)[i+1])
		courses[i+1]=Vector2(course.x,course.y-span)
	if not courses.is_empty():zone.courses=courses
	return zone

func _removed(original:Dictionary,index:int) -> Dictionary:
	var zone:=original.duplicate(true)
	var poly:PackedVector2Array=zone.points.duplicate()
	var n:=poly.size()
	if n<=3:
		p.status.text="分区至少保留三个顶点"
		return {}
	poly.remove_at(index)
	if not simple(poly):
		p.status.text="删点后轮廓会交叉或折返，已保留原点"
		return {}
	var prev:=posmod(index-1,n)
	var merged:=posmod(index-1,n-1)
	var old:Dictionary=original.get("courses",{})
	var courses:={}
	for k in old:
		if k!=prev and k!=index:courses[k-int(k>index)]=old[k]
	var primary:int=p.tile_target.primary_joint(original,p.tile_target.tile_polygon(original))
	zone.seam_edge=merged if primary==index else primary-int(primary>index)
	# If both edges had trim, the primary edge wins, otherwise keep the incoming trim.
	var keep:=index if old.has(index) and (primary==index or not old.has(prev)) else prev
	if old.has(keep):courses[merged]=old[keep]
	if zone.has("courses"):zone.courses=courses
	zone.points=poly
	return zone

func delete_point() -> void:
	topology(false)

func topology(insert:bool) -> bool:
	if not _valid() or _zone.is_empty() or _drag!=Drag.NONE:return false
	var ids:=batch.indices(_zone.points.size(),true)
	if insert:
		ids=batch.spans.duplicate()
		ids.merge(batch.points)
	if ids.is_empty() and selected>=0:ids[selected]=true
	if ids.is_empty():
		p.status.text="先选择分区点或边"
		return false
	var total:=0
	for item in p.tile_target.tile_zones:total+=item.points.size()
	if insert and total+ids.size()>p.tile_target.MAX_EDGES or not insert and _zone.points.size()-ids.size()<3:
		p.status.text="分区至少保留三点，总顶点数不能超过 %d"%p.tile_target.MAX_EDGES
		return true
	var order:=ids.keys()
	order.sort()
	order.reverse()
	var draft:=_zone
	for i in order:
		var poly:PackedVector2Array=draft.points
		draft=_inserted(draft,i,poly[i].lerp(poly[(i+1)%poly.size()],.5)) if insert else _removed(draft,i)
		if draft.is_empty():return true
	p.edge_tool.cancel()
	_save(draft,order.back()+1 if insert else -1)
	return true

func _world(pt:Vector2) -> Vector3:
	var at:Vector3=p.tile_target.to_global(Vector3(pt.x,0.,pt.y))
	return p.layout.height(p.tile_target,Vector2(at.x,at.z))

func _local(pixel:Vector2) -> Vector2:
	var cam:Camera3D=p.camera
	var hit=_plane.intersects_ray(cam.project_ray_origin(pixel),cam.project_ray_normal(pixel))
	if hit==null:return Vector2.INF
	var local:Vector3=p.tile_target.to_local(hit)
	return Vector2(local.x,local.z)

func _screen(pt:Vector2) -> Vector2:
	var at:=_world(pt)
	return Vector2.INF if p.camera.is_position_behind(at) else p.camera.unproject_position(at)

func _pixels(poly:PackedVector2Array) -> PackedVector2Array:
	var result:=PackedVector2Array()
	for pt in poly:result.append(_screen(pt))
	return result

func _plus(poly:PackedVector2Array,screen:PackedVector2Array,i:int) -> Vector2:
	var j:=(i+1)%poly.size()
	if not screen[i].is_finite() or not screen[j].is_finite():return Vector2.INF
	if screen[i].distance_to(screen[j])<46.:return Vector2.INF
	return _screen(poly[i].lerp(poly[j],.5))

func _press(event:InputEventMouseButton) -> void:
	var poly:PackedVector2Array=_zone.points
	var screen:=_pixels(poly)
	var cursor:Vector2=event.position
	var nearest:=11.
	var previous:=selected
	selected=-1
	_edge=-1
	for i in poly.size():
		var d:=cursor.distance_to(screen[i])
		if d<nearest:
			selected=i
			nearest=d
	if selected>=0 and (_cut or (event.ctrl_pressed and previous>=0)):
		cut(previous,selected)
		return
	if selected>=0:
		_drag=Drag.POINT
	else:
		nearest=8.
		for i in poly.size():
			var j:=(i+1)%poly.size()
			if not screen[i].is_finite() or not screen[j].is_finite():continue
			if not event.shift_pressed and cursor.distance_to(_plus(poly,screen,i))<11.:
				_insert(i,poly[i].lerp(poly[j],.5))
				return
			var d:=cursor.distance_to(Geometry2D.get_closest_point_to_segment(cursor,screen[i],screen[j]))
			if d<nearest:
				nearest=d
				_edge=i
		if _edge>=0:_drag=Drag.EDGE
	if _drag!=Drag.NONE:
		var is_edge:=_drag==Drag.EDGE
		batch.pick(_edge if is_edge else selected,is_edge,event.shift_pressed,poly.size(),true)
		if event.shift_pressed:
			var active:=batch.indices(poly.size(),true)
			selected=active.keys().back() if not active.is_empty() else -1
			# Shift-click toggles membership. Shift-drag still translates the entire zone.
			_drag=Drag.ALL
			p.status.text="UV 选区 · %d 点，%d 段"%[active.size(),batch.spans.size()]
	elif event.shift_pressed and not screen.has(Vector2.INF) and Geometry2D.is_point_in_polygon(cursor,screen):
		batch.clear()
		_drag=Drag.ALL
	if _drag==Drag.NONE and event.shift_pressed:
		_drag=Drag.BOX
		_start=cursor
		return
	if _drag==Drag.NONE:
		for i in range(p.tile_target.tile_zones.size()-1,-1,-1):
			var shape:=_pixels(p.tile_target.tile_zones[i].points)
			if not shape.has(Vector2.INF) and Geometry2D.is_point_in_polygon(cursor,shape):
				p.zone_list.select(i+1)
				p._select_zone(i+1)
				break
		return
	# Intersect a fixed horizontal plane, including beyond the current footprint.
	var anchor:=selected if selected>=0 else maxi(_edge,0)
	_plane=Plane(Vector3.UP,_world(poly[anchor]).y)
	_start=_local(cursor)
	if not _start.is_finite():
		cancel()
		return
	if _drag==Drag.EDGE and (event.ctrl_pressed or event.double_click):
		_insert(_edge,Geometry2D.get_closest_point_to_segment(_start,poly[_edge],poly[(_edge+1)%poly.size()]))
		cancel()

func slide(poly:PackedVector2Array,i:int,delta:Vector2) -> PackedVector2Array:
	var end:=(i+1)%poly.size()
	var dir:=(poly[end]-poly[i]).normalized()
	var before:=(poly[i]-poly[i-1]).normalized()
	var after:=(poly[(end+1)%poly.size()]-poly[end]).normalized()
	if extend.button_pressed and absf(before.cross(dir))>.02 and absf(after.cross(dir))>.02:
		if absf(delta.cross(dir))<.00001:return poly
		return p.joint_tool.recut(poly,i,poly[i]+delta,dir)
	poly[i]+=delta
	poly[end]+=delta
	return poly

func _move(pixel:Vector2) -> void:
	if _drag==Drag.BOX:return
	var at:=_local(pixel)
	if not at.is_finite():
		_invalid=true
		_draft=PackedVector2Array()
		return
	var poly:PackedVector2Array=_zone.points.duplicate()
	var delta:=at-_start
	if _drag==Drag.ALL and delta.length_squared()<.000001:
		_draft=PackedVector2Array()
		return
	match _drag:
		Drag.POINT:
			for i in batch.indices(poly.size(),true):poly[i]+=delta
		Drag.ALL:
			for i in poly.size():poly[i]+=delta
		Drag.EDGE:
			if batch.points.size()+batch.spans.size()>1:
				for i in batch.indices(poly.size(),true):poly[i]+=delta
			else:poly=slide(poly,_edge,delta)
	if poly==_draft:return
	_draft=poly
	_invalid=not simple(poly) or Geometry2D.is_polygon_clockwise(poly)!=Geometry2D.is_polygon_clockwise(_zone.points)
	var zones:=[] if _invalid else _linked(poly)
	_invalid=zones.is_empty()
	if _invalid:
		if is_instance_valid(_preview):_preview._update_tiles()
		_preview=null
		p.status.text="轮廓交叉或顶点太近，松手将恢复原形"
		return
	_preview=p.tile_target
	_preview._update_tiles(zones)
	p.status.text="正在预览 · 松手应用，Esc 取消"

func _release(pixel:Vector2) -> void:
	if _drag==Drag.BOX:
		batch.marquee(_pixels(_zone.points),Rect2(_start,pixel-_start).abs(),true,box_edges.button_pressed,true)
		var ids:=batch.indices(_zone.points.size(),true)
		selected=-1 if ids.is_empty() else ids.keys().back()
		p.status.text="UV 选区 · %d 点，%d 段"%[ids.size(),batch.spans.size()]
		cancel()
		return
	_move(pixel)
	var commit:bool=not _invalid and not _draft.is_empty() and _draft!=_zone.points
	var changes:=_linked(_draft) if commit else []
	var keep:=selected
	var invalid:=_invalid
	cancel()
	if commit:
		var points:=batch.points.duplicate()
		var spans:=batch.spans.duplicate()
		p._surface_values({"tile_zones":changes})
		batch.points.merge(points)
		batch.spans.merge(spans)
		selected=keep
	elif invalid:p.status.text="轮廓无效，已恢复原形"
	else:p.status.text="已选顶点 %d · Delete 删点，Insert 加点"%(selected+1) if selected>=0 else HELP

func handle(cam:Camera3D,event:InputEvent) -> bool:
	if not _valid():
		finish()
		return true
	if not is_same(_zone,p.tile_target.tile_zones[p.zone_list.selected-1]):refresh()
	p.camera=cam
	if event is InputEventKey and event.pressed:
		match event.keycode:
			KEY_ESCAPE:
				if _cut:
					_cut=false
					p.status.text=HELP
				elif _drag==Drag.NONE:finish()
				else:
					cancel()
					p.status.text="已取消拖动"
			KEY_ENTER,KEY_KP_ENTER:finish()
			KEY_DELETE,KEY_BACKSPACE:
				if not event.echo:delete_point()
			KEY_INSERT:
				if not event.echo and _drag==Drag.NONE:insert_after()
			_:return false
		p.update_overlays()
		return true
	if event is InputEventMouseMotion:
		p.cursor=event.position
		if _drag!=Drag.NONE:_move(event.position)
		p.update_overlays()
		return _drag!=Drag.NONE
	if not event is InputEventMouseButton or event.button_index!=MOUSE_BUTTON_LEFT:return false
	if event.alt_pressed and _drag==Drag.NONE:return false
	p.cursor=event.position
	if event.pressed:
		cancel()
		_press(event)
	elif _drag!=Drag.NONE:_release(event.position)
	p.update_overlays()
	return true

func draw(ui:Control) -> void:
	if not _valid() or _zone.is_empty():return
	var node:Path3D=p.tile_target
	if _drag==Drag.BOX:
		var rect:=Rect2(_start,p.cursor-_start).abs()
		ui.draw_rect(rect,Color(CYAN,.14))
		ui.draw_rect(rect,CYAN,false,1.5)
	var boundary:=PackedVector3Array()
	for pt in node.footprint:boundary.append(p.layout.height(node,pt))
	if not boundary.is_empty():
		boundary.append(boundary[0])
		p._screen_line(ui,boundary,Color(CYAN,.86),2.)
	var poly:PackedVector2Array=_zone.points if _draft.is_empty() else _draft
	var all:Array=node.tile_zones if _draft.is_empty() or _invalid else _linked(poly)
	for i in all.size():
		if i+1==p.zone_list.selected:continue
		var outline:=PackedVector3Array()
		for pt in all[i].points:outline.append(_world(pt))
		if outline.is_empty():continue
		outline.append(outline[0])
		p._screen_line(ui,outline,Color(GOLD,.72),1.6)
	var screen:=_pixels(poly)
	if _cut and selected>=0 and screen[selected].is_finite():
		ui.draw_dashed_line(screen[selected],p.cursor,GOLD,2.)
	var color:=RED if _invalid else GOLD
	for i in poly.size():
		var a:=screen[i]
		var b:=screen[(i+1)%screen.size()]
		if not a.is_finite() or not b.is_finite():continue
		var hover:=Geometry2D.get_closest_point_to_segment(p.cursor,a,b).distance_to(p.cursor)<8.
		var hot:=batch.spans.has(i) or (_drag==Drag.EDGE and _edge==i) or _drag==Drag.ALL or (_drag==Drag.NONE and hover)
		ui.draw_line(a,b,Color(INK,.8),4.,true)
		ui.draw_line(a,b,Color.WHITE if hot and not _invalid else color,2.5 if hot else 1.8,true)
		var mid:=_plus(poly,screen,i)
		if p.edge_tool.enabled or p.edge_tool.edge==i or _drag!=Drag.NONE or not mid.is_finite():continue
		ui.draw_circle(mid,9.,INK,true,-1.,true)
		for axis in [Vector2.RIGHT,Vector2.UP]:
			ui.draw_line(mid-axis*5.,mid+axis*5.,Color.WHITE if mid.distance_to(p.cursor)<11. else color,2.,true)
	for i in screen.size():
		var at:=screen[i]
		if not at.is_finite():continue
		var active:=batch.points.has(i) or batch.spans.has(i) or batch.spans.has(posmod(i-1,screen.size())) or selected==i or (_drag==Drag.EDGE and i in [_edge,(_edge+1)%screen.size()]) or _drag==Drag.ALL
		var hot:=active or at.distance_to(p.cursor)<11.
		ui.draw_circle(at,10. if hot else 8.,INK,true,-1.,true)
		ui.draw_circle(at,7. if hot else 5.5,Color.WHITE if hot and not _invalid else color,true,-1.,true)
		if active:ui.draw_arc(at,12.,0.,TAU,32,color,2.,true)
		var pos:=at+Vector2(12.,-8.)
		ui.draw_string_outline(ThemeDB.fallback_font,pos,str(i+1),0,-1,14,4,INK)
		ui.draw_string(ThemeDB.fallback_font,pos,str(i+1),0,-1,14,Color.WHITE)
