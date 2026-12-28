@tool
extends RefCounted
## World-space angle controls for one road cross section. Dragging is a
## wire preview only. Rebuilding the network belongs to a single undo action.
const Cuts=preload("res://addons/ef_pcg/road_sections.gd")
const GOLD:=Color("ffcd59")
const CYAN:=Color("56e6fb")
const INK:=Color("172532")
var p:EditorPlugin
var panel:VBoxContainer
var field:SpinBox
var width_field:SpinBox
var width_drag:=false
var width_start:float
var width_axis:Vector2
var preview_width:float
var previous_base:float
var previous_offset:float
var tip:Label
var dragging:=false
var captured:Path3D
var source:Curve3D
var index:=-1
var previous:=-1
var previous_curve:Curve3D
var mouse_start:Vector2
var origin:Vector3
var angle_start:float
var mouse_angle:float
var preview:float
var hover:=-1
var consume_up:=false
var _profile_key:=[]
var _cached_profile:={}
var _tracked:Curve3D

func _invalidate() -> void:
	_profile_key.clear()
	previous_curve=null

func build(editor:EditorPlugin) -> void:
	p=editor
	var parent:VBoxContainer=p.box
	panel=p._section()
	p.box=panel
	tip=p._label("道路控制点")
	width_field=p._spin("点宽（米）",Cuts.MIN_WIDTH,Cuts.MAX_WIDTH,3.6,.01)
	p._buttons([["应用点宽",apply_width],["跟随整路",reset_width]])
	field=p._spin("横截面方向（世界 X 轴转向 Z 轴）",-180.,180.,0.,.1)
	field.suffix="°"
	p._buttons([["应用角度",apply],["自动方向",reset]])
	p.desk.label(p.box,"双击手柄复位，Shift 微调，Ctrl 吸附 0.1 米或 5°。",true)
	p.box=parent
	panel.hide()

func _road() -> Path3D:
	if p.toggle.button_pressed and p.mode.selected not in [0,4]:return null
	if not p.toggle.button_pressed and not p.point_mode.visible:return null
	var path:Path3D=p._active_surface()
	if not is_instance_valid(path) or path.is_plaza or not path.curve or not path.is_visible_in_tree():return null
	return path

func selected() -> int:
	if not p.toggle.button_pressed or p.mode.selected!=4:return -1
	var path:=_road()
	if not path or p.layout.control>=path.curve.point_count:return -1
	return p.layout.control

func cancel() -> void:
	dragging=false
	width_drag=false
	hover=-1
	captured=null
	source=null
	index=-1
	if is_instance_valid(panel):panel.hide()
	previous_curve=null

func _profile(path:Path3D,which:int,world_angle:float=NAN) -> Dictionary:
	if path.curve!=_tracked:
		if _tracked and _tracked.changed.is_connected(_invalidate):_tracked.changed.disconnect(_invalidate)
		_tracked=path.curve
		_tracked.changed.connect(_invalidate)
		_invalidate()
	var key:=[path.get_instance_id(),path.width,path.joints]
	if is_finite(world_angle):key.append_array([which,world_angle,path.global_basis])
	if key==_profile_key:return _cached_profile
	var locks:=Cuts.locks(path.curve)
	if is_finite(world_angle):
		locks=locks.duplicate()
		locks[which]=Cuts.angle(path.global_basis.inverse()*Cuts.axis(world_angle))
	_profile_key=key
	_cached_profile=Cuts.profile(path.curve,path.width,path.joints,locks)
	return _cached_profile

func _base(path:Path3D,which:int) -> float:
	return Cuts.point_width(path,which,_profile(path,which) if path.terminal_widths!=Vector2.ZERO and (path.curve.has_meta(Cuts.KEY) or path.curve.has_meta(Cuts.WIDTH_KEY)) else {})

func point_width(path:Path3D,which:int) -> float:
	return clampf(_base(path,which)+float(Cuts.offsets(path.curve).get(which,0.)),Cuts.MIN_WIDTH,Cuts.MAX_WIDTH)

func ends(path:Path3D,which:int,world_angle:float=NAN,override_width:float=NAN) -> PackedVector3Array:
	var out:=PackedVector3Array()
	var result:=_profile(path,which,world_angle)
	if result.is_empty() or not result.controls.has(which):return out
	var i:int=result.controls[which]
	var side:Vector3 = result.side[i]
	side *= (override_width if is_finite(override_width) else point_width(path,which))/path.width
	for sign_value in [-1.,1.]:
		var at:=path.to_global(result.centers[i]+side*sign_value)
		out.append(at)
	return out

func angle(path:Path3D,which:int) -> float:
	var pts:=ends(path,which)
	return Cuts.angle(pts[1]-pts[0]) if pts.size()==2 else 0.

func _sync(path:Path3D,which:int) -> void:
	panel.visible=which>=0
	if which<0:
		previous=-1
		return
	if dragging:return
	if previous!=which:p._show_widths.call_deferred()
	var base:=_base(path,which)
	var offset:=float(Cuts.offsets(path.curve).get(which,0.))
	if previous_curve==path.curve and previous==which and previous_base==base and previous_offset==offset:return
	previous_curve=path.curve
	previous=which
	previous_base=base
	previous_offset=offset
	var manual:=Cuts.locks(path.curve).has(which)
	width_field.set_value_no_signal(base+offset)
	field.set_value_no_signal(rad_to_deg(angle(path,which)))
	var source:="跟随整路" if is_equal_approx(base,path.width) else "端宽渐变"
	tip.text="第 %d 点 · %s · %s方向"%[which+1,source if is_zero_approx(offset) else "宽度 %+.2f 米"%offset,"独立" if manual else "自动"]

func apply_width() -> void:
	if width_field.get_line_edit().has_focus():width_field.apply()
	commit_width(width_field.value)

func reset_width() -> void:
	commit_width(NAN)

func commit_width(wanted:float) -> void:
	var i:=selected()
	if i<0:return
	var path:=_road()
	if not is_finite(wanted):
		p.route_edit.apply("reset_width",false)
		return
	if p.route_edit.weights(path).size()>1:
		p.route_edit.apply("width",false,wanted-point_width(path,i))
		return
	var delta:=clampf(wanted,Cuts.MIN_WIDTH,Cuts.MAX_WIDTH)-_base(path,i)
	if not is_equal_approx(delta,float(Cuts.offsets(path.curve).get(i,0.))):
		var curve:=path.curve.duplicate(true) as Curve3D
		Cuts.set_offset(curve,i,delta)
		p.layout.commit_curve(path,curve,i,"微调道路点宽",false)
	p.status.text="第 %d 点 · 净宽 %.2f 米"%[i+1,point_width(path,i)]
	previous_curve=null
	_sync(path,i)
	p.update_overlays()

func apply() -> void:
	if field.get_line_edit().has_focus():field.apply()
	commit(deg_to_rad(field.value))

func reset() -> void:
	commit(NAN)

func commit(value:float) -> void:
	var i:=selected()
	if i<0:return
	var path:=_road()
	if p.route_edit.weights(path).size()>1:
		if is_finite(value):p.route_edit.apply("angle",false,Cuts.normalize_angle(value-angle(path,i)))
		else:p.route_edit.apply("reset_angle",false)
		return
	var curve:=path.curve.duplicate(true) as Curve3D
	var entries:=Cuts.locks(curve).duplicate()
	if is_finite(value):
		entries[i]=Cuts.angle(path.global_basis.inverse()*Cuts.axis(value))
	elif not entries.erase(i):return
	Cuts.save(curve,entries)
	if not Cuts.allowed(path,curve):
		p.status.text="边界将跨过相邻截面，已保留原方向。请减小旋转角度。"
		previous_curve=null
	else:
		p.layout.commit_curve(path,curve,i,"调整道路边界方向" if is_finite(value) else "恢复道路自动方向",true)
		p.status.text="第 %d 点 · 独立朝向 %.1f°"%[i+1,rad_to_deg(angle(path,i))] if is_finite(value) else "第 %d 点 · 已恢复自动方向"%(i+1)
	_sync(path,i)
	p.update_overlays()

func _grips(cam:Camera3D,pts:PackedVector3Array) -> PackedVector2Array:
	var result:=PackedVector2Array()
	if pts.size()!=2:return result
	var mid:=cam.unproject_position(pts[0].lerp(pts[1],.5))
	for pt in pts:
		if cam.is_position_behind(pt):return PackedVector2Array()
		var screen:=cam.unproject_position(pt)
		var dir:=screen-mid
		if dir.length()<36.:screen=mid+dir.normalized()*36.
		result.append(screen)
	return result

func _square(grips:PackedVector2Array,i:int) -> Vector2:
	return grips[i]+(grips[i]-grips[1-i]).normalized()*25.

func _bearing(cam:Camera3D,pixel:Vector2) -> float:
	var hit=Plane(Vector3.UP,origin.y).intersects_ray(cam.project_ray_origin(pixel),cam.project_ray_normal(pixel))
	if hit==null or origin.distance_squared_to(hit)<.00001:return NAN
	return Cuts.angle(hit-origin)

func _update(cam:Camera3D,event:InputEventMouse) -> void:
	if width_drag:
		var change:float=(event.position-mouse_start).dot(width_axis)
		preview_width=width_start+change*(.1 if event.shift_pressed else 1.)
		preview_width=clampf(snappedf(preview_width,.1 if event.ctrl_pressed else .01),Cuts.MIN_WIDTH,Cuts.MAX_WIDTH)
		width_field.set_value_no_signal(preview_width)
		p.update_overlays()
		return
	var bearing:=_bearing(cam,event.position)
	if not is_finite(bearing):return
	var delta:=Cuts.normalize_angle(bearing-mouse_angle)
	preview=angle_start+delta*(.1 if event.shift_pressed else 1.)
	if event.ctrl_pressed:preview=snappedf(preview,deg_to_rad(5.))
	preview=Cuts.normalize_angle(preview)
	field.set_value_no_signal(rad_to_deg(preview))
	p.update_overlays()

func _point_at(path:Path3D,cam:Camera3D,pixel:Vector2) -> int:
	var nearest:=11.
	var k:=-1
	for i in path.curve.point_count:
		var pos:=path.to_global(path.curve.get_point_position(i))
		if cam.is_position_behind(pos):continue
		var d:=cam.unproject_position(pos).distance_to(pixel)
		if d<nearest:
			k=i
			nearest=d
	return k

func handle(cam:Camera3D,event:InputEvent) -> bool:
	var left:bool=event is InputEventMouseButton and event.button_index==MOUSE_BUTTON_LEFT
	if left and not event.pressed and consume_up:
		consume_up=false
		return true
	if left and event.pressed:consume_up=false
	if p.dragging or p.edge_tool.gesture!=p.edge_tool.Gesture.IDLE:return false
	var path:=_road()
	if dragging:
		if not is_instance_valid(captured) or captured!=path or source!=path.curve or selected()!=index or (event is InputEventKey and event.keycode==KEY_ESCAPE):
			cancel()
			consume_up=true
			p.update_overlays()
		elif event is InputEventMouseMotion:_update(cam,event)
		elif left and not event.pressed:
			_update(cam,event)
			var changed:=mouse_start.distance_to(event.position)>2.
			var was_width:=width_drag
			cancel()
			if changed:
				if was_width:commit_width(preview_width)
				else:commit(preview)
			p.update_overlays()
		return true
	if not path or p.edge_tool.enabled:return false
	if event is InputEventMouseMotion:
		var k:=_point_at(path,cam,event.position)
		if k!=hover:
			hover=k
			p.update_overlays()
		return false
	if not left or not event.pressed or event.alt_pressed:return false
	var pick:=selected()
	var grip:=-1
	if pick>=0 and p.axis<0:
		var pts:=ends(path,pick)
		var grips:=_grips(cam,pts)
		for i in grips.size():
			if _square(grips,i).distance_to(event.position)<11.:
				grip=pick
				width_drag=true
				width_start=point_width(path,pick)
				preview_width=width_start
				# Scale by actual projected half-width, even when the grips have a minimum spacing.
				var half:=cam.unproject_position(pts[i])-cam.unproject_position(pts[i].lerp(pts[1-i],.5))
				width_axis=half.normalized()*width_start/maxf(half.length(),6.)
				break
			if not p.rotating and grips[i].distance_to(event.position)<11.:grip=pick
	if grip>=0:
		if event.double_click:
			if width_drag:reset_width()
			else:reset()
			width_drag=false
			consume_up=true
			return true
		origin=path.to_global(path.curve.get_point_position(grip))
		mouse_angle=_bearing(cam,event.position)
		if not width_drag and not is_finite(mouse_angle):return false
		angle_start=angle(path,grip)
		preview=angle_start
		index=grip
		mouse_start=event.position
		source=path.curve
		captured=path
		dragging=true
		return true
	if event.ctrl_pressed or event.shift_pressed:return false
	if (not p.toggle.button_pressed or p.mode.selected==0) and _point_at(path,cam,event.position)>=0:
		p._point_mode()
		p.camera=cam
	return false

func draw(ui:Control) -> void:
	var path:=_road()
	var pick:=selected()
	_sync(path,pick)
	if not path or p.edge_tool.enabled or p.edge_tool.has_selection():return
	var k:=pick if pick>=0 else hover
	if k<0 or k>=path.curve.point_count:return
	var value:=preview if dragging and not width_drag else NAN
	if pick>=0 and p.rotating and p.axis==1:value=angle(path,pick)-p.turn_amount
	var pts:=ends(path,k,value,preview_width if width_drag else NAN)
	if pts.size()!=2:return
	var cam:Camera3D=p.camera
	if cam.is_position_behind(pts[0]) or cam.is_position_behind(pts[1]):return
	var col:=GOLD if pick>=0 else Color("89e5ed")
	if is_finite(value) and not _profile(path,k,value).valid:col=Color("ff7662")
	p._screen_line(ui,pts,INK,5.)
	p._screen_line(ui,pts,col,2.)
	if pick<0 or (p.rotating and p.axis>=0):return
	var grips:=_grips(cam,pts)
	if grips.size()!=2:return
	if width_drag:
		for j in [k-1,k+1]:
			if not path.curve.closed and (j<0 or j>=path.curve.point_count):continue
			var pair:=ends(path,posmod(j,path.curve.point_count))
			if pair.size()==2:
				for side in 2:p._screen_line(ui,PackedVector3Array([pair[side],pts[side]]),CYAN,1.5)
	for i in grips.size():
		var at:=grips[i]
		var box:=_square(grips,i)
		ui.draw_line(at,box,CYAN,1.5,true)
		ui.draw_rect(Rect2(box-Vector2.ONE*8.,Vector2.ONE*16.),INK)
		ui.draw_rect(Rect2(box-Vector2.ONE*6.,Vector2.ONE*12.),CYAN)
		var shoulder:=cam.unproject_position(pts[i])
		if at.distance_to(shoulder)>2.:ui.draw_line(shoulder,at,col,1.5,true)
		if p.rotating:continue
		for size in [10.,7.]:
			var diamond:=PackedVector2Array([at+Vector2.UP*size,at+Vector2.RIGHT*size,at+Vector2.DOWN*size,at+Vector2.LEFT*size])
			ui.draw_colored_polygon(diamond,INK if size==10. else col)
	var pixel:=_square(grips,1)
	var title:="%.2f m   /   %.1f°"%[preview_width if width_drag else point_width(path,k),rad_to_deg(value if is_finite(value) else Cuts.angle(pts[1]-pts[0]))]
	var rect:=Rect2(pixel+Vector2(13.,-14.),Vector2(145.,27.))
	if rect.end.x>ui.size.x or pixel.x<grips[1].x:rect.position.x-=171.
	ui.draw_rect(rect,INK)
	ui.draw_string(ui.get_theme_default_font(),rect.position+Vector2(0,19),title,HORIZONTAL_ALIGNMENT_CENTER,rect.size.x,14,CYAN if width_drag else col)
