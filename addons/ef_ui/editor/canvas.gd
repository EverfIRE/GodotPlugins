@tool
extends Control
## The editor owns hit-testing. No gameplay input enters the preview.
signal boxed(ids:PackedStringArray,keep:bool)
signal context_requested(id:String,at:Vector2)
var _marquee:=Rect2()
var _append:=false
signal clear_requested
signal picked(id: String)
signal moved(delta: Vector2)
signal scaled(amount: float)
signal gesture_finished
signal gesture_canceled
signal zoomed(value: float)
signal changed_hint(text: String)

const S := preload("skin.gd")
const Layout:=preload("../runtime/geometry.gd")
var schema=preload("../runtime/design.gd")
signal extended(id:String)
signal stretched(axis:int,ratio:float)
signal art_dropped(id:String,path:String,point:Vector2)
const SAFE := Vector2(26,19)
const PAD := Vector2(14,14)
# Zoom is relative to fit. The toolbar shows the true projection factor.
const MIN_ZOOM := .10
const MAX_ZOOM := 24.
const DRAG_THRESHOLD := 4.
var preview
var engine=Layout.backend()
var chosen:={}
var orders:={}
var _locked:={}
var _edge:=-1
var _layout_page:={}
var viewport_size:=Layout.SIZE
var ink := Control.new()
var selected := ""
var labels := {}
var regions := {}
var bounds := Rect2(Vector2.ZERO,Layout.SIZE)
var guides := true
var snapping := true
var zoom := 1.0
var factor := 1.0
var hover := ""
var _pan := Vector2.ZERO
var _zoom_rate := 1.0
var _mode := ""
var _origin := Vector2.ZERO
var _start_rect := Rect2()
var _guides := Vector2.INF
var _frame := Rect2()
var _pan_origin:=Vector2.ZERO
var _space:=false
var _measure:=false
var _pending:=""
var _axis:=-1
var _snap_ready:=false
var _transformed:=false
var _button:=MOUSE_BUTTON_NONE
var _last_point:=Vector2.INF
var _hatch:=PackedVector2Array()
var _hatch_size:=Vector2.ZERO

func _ready() -> void:
	if not preview:preview=preload("../runtime/view.gd").new()
	clip_contents = true
	focus_mode = FOCUS_CLICK
	mouse_force_pass_scroll_events = false
	preview.set_meta(&"ef_designer",true)
	if not preview.has_method("active_visuals"):preview.visuals.designing=true
	preview.mouse_behavior_recursive = MOUSE_BEHAVIOR_DISABLED
	preview.focus_behavior_recursive = FOCUS_BEHAVIOR_DISABLED
	preview.clip_contents = true
	preview.size = viewport_size
	add_child(preview)
	ink.mouse_filter = MOUSE_FILTER_IGNORE
	add_child(ink)
	ink.set_anchors_and_offsets_preset(PRESET_FULL_RECT)
	ink.draw.connect(_paint)
	resized.connect(_fit)
	mouse_exited.connect(func():
		_hover("")
		if _measure:
			_measure=false
			ink.queue_redraw())
	visibility_changed.connect(func():
		if not is_visible_in_tree():_release_input())
	_fit()

func present(screen: String, data: Dictionary, id: String) -> void:
	if id == "" or not data[screen].has(hover):_hover("")
	_layout_page=data.get(screen,{})
	labels = schema.layers(screen,_layout_page)
	selected = id
	if preview.has_method("select_preview"):preview.select_preview(id)
	preview.present(screen,data)
	regions = preview.regions()
	bounds = preview.bounds()
	if _mode.is_empty():reindex()
	ink.queue_redraw()

func reindex()->void:
	_locked.clear()
	orders=Layout.priorities(_layout_page)
	for key in regions:
		if Layout.locked(_layout_page,key):_locked[key]=true
	engine.prepare(regions,_locked,orders)

func set_resolution(extent:Vector2)->void:
	finish()
	viewport_size=extent
	preview.size=extent
	reset_zoom()
	_fit()

func _can_drop_data(point:Vector2,value:Variant)->bool:
	return value is Dictionary and value.get("type")=="files" and value.files.size()==1 and Layout.valid_image(value.files[0]) and _project(bounds).has_point(point)

func _drop_data(point:Vector2,value:Variant)->void:
	art_dropped.emit(_hit(point),value.files[0],(point-_frame.position)/factor)


func _fit() -> void:
	if size.x < 1 or size.y < 1: return
	var available := (size-PAD*2)/viewport_size
	_zoom_rate = clampf(minf(available.x,available.y),.05,8.)
	zoom = _limited(zoom)
	_arrange()

func _limited(value:float)->float:
	return clampf(value,maxf(MIN_ZOOM,.025/_zoom_rate),minf(MAX_ZOOM,8./_zoom_rate))

func can_zoom_out()->bool:
	return _limited(zoom*.5)<zoom

func can_zoom_in()->bool:
	return _limited(zoom*2.)>zoom

func _arrange() -> void:
	var old:=factor
	factor = _zoom_rate*zoom
	var span := viewport_size*factor
	# Keep a reachable sliver of the artboard. Empty workspace is intentional
	# when panning at fit or zooming out around a point near a corner.
	var limit := (span+size)*.5-span.min(size).min(Vector2.ONE*80.)*.5
	_pan = _pan.clamp(-limit,limit)
	_frame = Rect2((size-span)*.5+_pan,span)
	preview.position = _frame.position
	preview.scale = Vector2.ONE*factor
	if not is_equal_approx(factor,old) or _mode!="pan":zoomed.emit(factor)
	queue_redraw()
	ink.queue_redraw()

func zoom_at(step: float, point := Vector2.INF) -> void:
	if _mode!="":return
	if point == Vector2.INF: point = size*.5
	var before := zoom
	zoom = _limited(zoom*pow(1.19,step))
	if before==zoom:return
	_pan -= (point-size*.5-_pan)*(zoom/before-1.)
	_arrange()
	_hover(_hit(point) if is_inside_tree() and get_viewport().gui_get_hovered_control()==self else "")

func reset_zoom() -> void:
	zoom = 1.0
	_pan = Vector2.ZERO
	_arrange()

func selection_bounds()->Rect2:
	var box:=Rect2()
	for id in chosen:
		if not regions.has(id):continue
		box=regions[id] if not box.has_area() else box.merge(regions[id])
	if not box.has_area() and regions.has(selected):return regions[selected]
	return box

func _focus(point:Vector2,ratio:float)->void:
	zoom=_limited(ratio/_zoom_rate)
	_pan=(viewport_size*.5-point)*(_zoom_rate*zoom)
	if is_equal_approx(ratio,1.):
		var origin:=(size-viewport_size)*.5+_pan
		_pan+=origin.round()-origin
	_hover("")
	_arrange()

func focus_selection()->bool:
	if _mode!="":return false
	var box:=selection_bounds()
	if not box.has_area():return false
	var reach:=(size-Vector2(84,90)).max(Vector2.ONE)/box.size
	_focus(box.get_center(),minf(4.,minf(reach.x,reach.y)))
	return true

func actual_size()->void:
	if _mode!="":return
	var box:=selection_bounds()
	_focus(box.get_center() if box.has_area() else viewport_size*.5,1.)

func reveal() -> void:
	if not regions.has(selected): return
	var box := _project(regions[selected]).grow(10.)
	if Rect2(Vector2.ZERO,size).encloses(box): return
	if box.size.x>size.x or box.size.y>size.y:
		var reach:Vector2=(size-PAD*2).max(Vector2.ONE)/regions[selected].size
		_focus(regions[selected].get_center(),minf(reach.x,reach.y))
	else:
		_pan += size*.5-box.get_center()
		_arrange()

func _draw() -> void:
	var tone:=Color("0c1118")
	draw_rect(Rect2(Vector2.ZERO,size),tone)
	if _hatch_size!=size:
		_hatch_size=size
		_hatch.clear()
		for x in range(10,int(size.x),21):
			for y in range(10,int(size.y),21):
				_hatch.append(Vector2(x,y))
				_hatch.append(Vector2(x,y+1.25))
	if not _hatch.is_empty():draw_multiline(_hatch,Color("273345"),1.)
	draw_rect(_frame,tone)
	draw_rect(_frame.grow(1),S.LINE,false,1.)

func _project(r: Rect2) -> Rect2:
	return Rect2(_frame.position+r.position*factor,r.size*factor)

func _paint() -> void:
	if guides:
		var safety := _project(Rect2(SAFE,viewport_size-SAFE*2).intersection(bounds))
		for side in [0,1]:
			var p := safety.position if side==0 else safety.end
			var d := 1.0 if side==0 else -1.0
			ink.draw_dashed_line(p,p+Vector2.RIGHT*d*safety.size.x,Color(S.INK,.33),1.,5.)
			ink.draw_dashed_line(p,p+Vector2.DOWN*d*safety.size.y,Color(S.INK,.33),1.,5.)
	if _mode=="box":
		ink.draw_rect(_marquee,Color(S.ACCENT,.10))
		ink.draw_rect(_marquee,S.ACCENT,false,1.)
	if not guides and _mode == "": return
	for axis in 2:
		if is_inf(_guides[axis]): continue
		var p := _frame.position
		p[axis] += _guides[axis]*factor
		var q := p
		q[1-axis] += _frame.size[1-axis]
		ink.draw_line(p,q,S.GOLD,1.)
	if hover != selected and regions.has(hover):
		var box := _project(regions[hover]).grow(2)
		ink.draw_rect(box,Color(S.SKY,.08))
		ink.draw_rect(box,S.SKY,false,1.)
	for key in chosen:
		if key!=selected and regions.has(key):ink.draw_rect(_project(regions[key]).grow(2),S.SKY,false,1.5)
	if not regions.has(selected): return
	var combined:Rect2=selection_bounds() if chosen.size()>1 or _measure else regions[selected]
	if chosen.size()>1:
		ink.draw_rect(_project(combined).grow(4.),Color(S.SKY,.6),false,1.)
	if _measure and _mode=="":
		_distances(combined)
	var rect := _project(regions[selected]).grow(2)
	ink.draw_rect(rect,Color(S.ACCENT,.045))
	ink.draw_rect(rect,Color("04110e93"),false,3.)
	ink.draw_rect(rect,S.ACCENT,false,1.)
	if _locked.has(selected):return
	for corner in [rect.position,rect.end,Vector2(rect.position.x,rect.end.y),Vector2(rect.end.x,rect.position.y),
			Vector2(rect.position.x,rect.get_center().y),Vector2(rect.end.x,rect.get_center().y),
			Vector2(rect.get_center().x,rect.position.y),Vector2(rect.get_center().x,rect.end.y)]:
		ink.draw_rect(Rect2(corner-Vector2(3.,3.),Vector2(6.,6.)),Color("082019"))
		ink.draw_rect(Rect2(corner-Vector2(2.,2.),Vector2(4.,4.)),S.ACCENT)
	if _mode in ["move","size","edge"] or hover == selected:
		var r:Rect2=combined if _mode=="move" else regions[selected]
		var title:String=labels.get(selected,selected)
		if _mode=="move":
			rect=_project(r).grow(2.)
			var offset:=r.position-_start_rect.position
			title="ΔX %d   ΔY %d"%[roundi(offset.x),roundi(offset.y)]
		title+="   %d × %d"%[roundi(r.size.x),roundi(r.size.y)]
		var font := S.font(true)
		var w := font.get_string_size(title,HORIZONTAL_ALIGNMENT_LEFT,-1,12).x+18.
		var pos := Vector2(clampf(rect.position.x,1.,maxf(1.,size.x-w)),rect.position.y-27.)
		if pos.y < 1.: pos.y = rect.end.y+5.
		if pos.y+23.0 <= size.y:
			ink.draw_rect(Rect2(pos,Vector2(w,22)),S.ACCENT)
			ink.draw_string(font,pos+Vector2(9.,15.),title,HORIZONTAL_ALIGNMENT_LEFT,-1,12,S.BG)

func _ruler(start:Vector2,end:Vector2,axis:int)->void:
	var length:=roundi(absf(end[axis]-start[axis]))
	if length<=0:return
	var a:=_frame.position+start*factor
	var b:=_frame.position+end*factor
	var tick:=Vector2(0,4) if axis==0 else Vector2(4,0)
	for p in [a,b]:ink.draw_line(p-tick,p+tick,S.GOLD,1.)
	ink.draw_line(a,b,S.GOLD,1.)
	var label:=str(length)+" px"
	var font:=S.font(true)
	var w:=font.get_string_size(label,HORIZONTAL_ALIGNMENT_LEFT,-1,11).x+10.
	var anchor:=(a+b)*.5+(Vector2(-w*.5,-23.) if axis==0 else Vector2(5.,-9.))
	if not Rect2(Vector2.ZERO,size).has_point((a+b)*.5):return
	anchor=anchor.clamp(Vector2.ZERO,(size-Vector2(w,19)).max(Vector2.ZERO))
	ink.draw_rect(Rect2(anchor,Vector2(w,19)),S.GOLD)
	ink.draw_string(font,anchor+Vector2(5,13),label,HORIZONTAL_ALIGNMENT_LEFT,-1,11,S.BG)

# Alt measures the gaps to a hovered peer or the margins to a parent/artboard.
func _distances(box:Rect2)->void:
	var peer:Rect2=regions[hover] if regions.has(hover) and not chosen.has(hover) else bounds
	var margins:=peer.encloses(box)
	for axis in 2:
		var cross:=1-axis
		var low:=maxf(box.position[cross],peer.position[cross])
		var high:=minf(box.end[cross],peer.end[cross])
		var a:=box.get_center()
		if low<high:a[cross]=(low+high)*.5
		var b:=a
		if margins:
			a[axis]=peer.position[axis]
			b[axis]=box.position[axis]
			_ruler(a,b,axis)
			a[axis]=box.end[axis]
			b[axis]=peer.end[axis]
		elif box.end[axis]<peer.position[axis]:
			a[axis]=box.end[axis]
			b[axis]=peer.position[axis]
		elif peer.end[axis]<box.position[axis]:
			a[axis]=peer.end[axis]
			b[axis]=box.position[axis]
		else:continue
		_ruler(a,b,axis)

func _hit(p: Vector2) -> String:
	if not _frame.has_point(p): return ""
	return engine.pick((p-_frame.position)/factor)

func _on_edge(p:Vector2)->int:
	if not guides or not regions.has(selected) or _locked.has(selected):return -1
	var rect:=_project(regions[selected]).grow(2)
	if rect.get_center().distance_to(p)<4.:return -1
	for axis in 2:
		if rect.size[1-axis]<22.:continue
		if absf(p[1-axis]-rect.get_center()[1-axis])<=6. and minf(absf(p[axis]-rect.position[axis]),absf(p[axis]-rect.end[axis]))<6.:return axis
	return -1

func _on_corner(p: Vector2) -> int:
	if not guides or not regions.has(selected) or _locked.has(selected): return 0
	var rect := _project(regions[selected]).grow(2)
	if rect.get_center().distance_to(p)<4.:return 0
	if rect.position.distance_to(p)<7. or rect.end.distance_to(p)<7.: return 1
	if Vector2(rect.position.x,rect.end.y).distance_to(p)<7. or Vector2(rect.end.x,rect.position.y).distance_to(p)<7.: return 2
	return 0

func _hover(id: String) -> void:
	if id == hover: return
	hover = id
	changed_hint.emit(labels.get(id,""))
	ink.queue_redraw()

func _begin(p: Vector2, pan: bool, extend:=false, force_box:=false) -> void:
	grab_focus()
	_origin=p
	_axis=-1
	if pan:
		_mode="pan"
		_hover("")
		_pan_origin=_pan
		mouse_default_cursor_shape=CURSOR_DRAG
		return
	var corner:=not force_box and _on_corner(p)!=0
	_edge=-1 if force_box else _on_edge(p)
	var id:=selected if corner or _edge>=0 else _hit(p)
	if force_box or id=="":
		# Ctrl can start a marquee over a panel covering the entire screen.
		_mode="box"
		_pending=id
		_append=extend
		_marquee=Rect2(p,Vector2.ZERO)
		return
	if extend and not corner and _edge<0:
		# Release toggles this layer. Crossing the threshold starts an ordinary
		# drag so Shift can be held either before or during a constrained move.
		_mode="extend"
		_pending=id
		return
	_start_transform(id,corner)

func _start_transform(id:String,corner:bool)->void:
	picked.emit(id)
	if not regions.has(id) or _locked.has(id):return
	_hover(id)
	_mode="size" if corner else ("edge" if _edge>=0 else "move")
	_start_rect=regions[id]
	_transformed=false
	if _mode=="move":
		_snap_ready=false
		for key in chosen:
			if regions.has(key) and not _locked.has(key):
				_start_rect=_start_rect.merge(regions[key])
	ink.queue_redraw()

# Prepare once per snapped drag. A click or a free drag needs no guide index.
func _prepare_snap()->void:
	var exclude:=chosen.duplicate()
	if selected!="":exclude[selected]=true
	for key in chosen:
		for ancestor in Layout.lineage(_layout_page,key):exclude[ancestor]=true
	# Never snap a moving container to its own descendants or vice versa.
	for key in regions:
		if exclude.has(key):continue
		if chosen.size()<=1:
			if Layout.is_ancestor(_layout_page,selected,key):exclude[key]=true
		else:
			for parent in Layout.lineage(_layout_page,key):
				if chosen.has(parent):
					exclude[key]=true
					break
	engine.begin_drag(exclude,Rect2(SAFE,viewport_size-SAFE*2).intersection(bounds))
	_snap_ready=true

func _cursor(p:Vector2)->void:
	if _space:
		mouse_default_cursor_shape=CURSOR_DRAG
		return
	var corner:=_on_corner(p)
	var edge:=_on_edge(p)
	if edge>=0:mouse_default_cursor_shape=CURSOR_HSIZE if edge==0 else CURSOR_VSIZE
	elif corner>0:mouse_default_cursor_shape=CURSOR_FDIAGSIZE if corner==1 else CURSOR_BDIAGSIZE
	else:mouse_default_cursor_shape=CURSOR_MOVE if hover else CURSOR_ARROW

func _move(p: Vector2, bypass: bool, constrain:=false) -> void:
	_last_point=p
	if _mode=="":
		_hover(_hit(p))
		if _measure!=bypass:
			_measure=bypass
			ink.queue_redraw()
		_cursor(p)
		return
	if _mode=="extend":
		if p.distance_to(_origin)<DRAG_THRESHOLD:return
		_mode=""
		_start_transform(_pending,false)
		_pending=""
		if _mode=="":return
	if _mode=="box":
		_marquee=Rect2(_origin,p-_origin).abs()
		ink.queue_redraw()
		return
	if _mode=="pan":
		_pan=_pan_origin+p-_origin
		_arrange()
		return
	if _mode=="edge":
		_transformed=true
		var mid:=_project(_start_rect).get_center()
		stretched.emit(_edge,absf(p[_edge]-mid[_edge])/maxf(1.,absf(_origin[_edge]-mid[_edge])))
		return
	if _mode=="size":
		_transformed=true
		var center:=_project(_start_rect).get_center()
		scaled.emit(center.distance_to(p)/maxf(1.,center.distance_to(_origin)))
		return
	var delta:=(p-_origin)/factor
	if constrain:
		if _axis<0:
			if p.distance_to(_origin)<DRAG_THRESHOLD:return
			_axis=0 if absf(delta.x)>=absf(delta.y) else 1
		delta[1-_axis]=0.
	else:_axis=-1
	_guides=Vector2.INF
	if snapping and not bypass:
		if not _snap_ready:_prepare_snap()
		var result:Vector4=engine.snap(_start_rect,delta,5./factor)
		delta=Vector2(result.x,result.y)
		_guides=Vector2(result.z,result.w)
	var allowed:=delta.clamp(bounds.position-_start_rect.position,bounds.end-_start_rect.end)
	for axis in 2:
		if allowed[axis]!=delta[axis]:_guides[axis]=INF
	_transformed=true
	moved.emit(allowed)
	ink.queue_redraw()

func cancel_gesture()->bool:
	if _mode=="":return false
	if _mode=="pan":
		_pan=_pan_origin
		_arrange()
	finish(false,true)
	return true

func _rollback(mode:String)->void:
	# A document can restore its exact snapshot, including unrounded offsets.
	# Standalone controls can fall back to the original transform.
	if not gesture_canceled.get_connections().is_empty():
		gesture_canceled.emit()
		return
	match mode:
		"move":moved.emit(Vector2.ZERO)
		"size":scaled.emit(1.)
		"edge":stretched.emit(_edge,1.)

func finish(commit_selection:=true,rollback:=false) -> void:
	if _mode.is_empty():return
	var mode:=_mode
	_mode=""
	_axis=-1
	_button=MOUSE_BUTTON_NONE
	if mode=="extend" and commit_selection:
		extended.emit(_pending)
	elif mode=="box" and commit_selection:
		if _marquee.size.length()<DRAG_THRESHOLD:
			if _pending!="":extended.emit(_pending)
			elif not _append:clear_requested.emit()
		else:
			var box:=Rect2((_marquee.position-_frame.position)/factor,_marquee.size/factor)
			var ids:PackedStringArray=engine.enclosed(box)
			if not ids.is_empty():boxed.emit(ids,_append)
			elif not _append:clear_requested.emit()
	elif mode in ["move","size","edge"]:
		if _transformed:
			if rollback:_rollback(mode)
			reindex()
		gesture_finished.emit()
	_pending=""
	_guides=Vector2.INF
	if _last_point.is_finite():
		_hover(_hit(_last_point))
		_cursor(_last_point)
	ink.queue_redraw()

func _release_input()->void:
	_space=false
	_measure=false
	_last_point=Vector2.INF
	mouse_default_cursor_shape=CURSOR_ARROW
	_hover("")
	finish(false)

func _notification(what:int)->void:
	if what in [NOTIFICATION_APPLICATION_FOCUS_OUT,NOTIFICATION_WM_WINDOW_FOCUS_OUT] and is_node_ready():
		_release_input()

func _input(event:InputEvent)->void:
	if not is_visible_in_tree() or not event is InputEventKey or event.echo:return
	if event.keycode not in [KEY_SPACE,KEY_ALT]:return
	if event.pressed:
		var owner_control:=get_viewport().gui_get_focus_owner()
		if owner_control is LineEdit or owner_control is TextEdit:return
		if not has_focus() and get_viewport().gui_get_hovered_control()!=self:return
	if event.keycode==KEY_ALT:
		_measure=event.pressed
		ink.queue_redraw()
	else:
		_space=event.pressed
		if _last_point.is_finite() and _mode=="":_cursor(_last_point)
		if _space and has_focus():get_viewport().set_input_as_handled()

func _gui_input(event: InputEvent) -> void:
	if event is InputEventMouseButton:
		_last_point=event.position
		if event.button_index==MOUSE_BUTTON_RIGHT:
			if event.pressed and _mode=="":context_requested.emit(_hit(event.position),event.global_position)
		elif event.button_index in [MOUSE_BUTTON_WHEEL_UP,MOUSE_BUTTON_WHEEL_DOWN]:
			if event.pressed and _mode=="":
				zoom_at(event.factor*(1 if event.button_index==MOUSE_BUTTON_WHEEL_UP else -1),event.position)
		elif event.button_index in [MOUSE_BUTTON_LEFT,MOUSE_BUTTON_MIDDLE]:
			if event.pressed and _mode=="":
				_button=event.button_index
				_begin(event.position,event.button_index==MOUSE_BUTTON_MIDDLE or _space,event.shift_pressed,event.is_command_or_control_pressed())
			elif not event.pressed and _button==event.button_index:
				finish()
		else:return
		accept_event()
	elif event is InputEventMouseMotion:
		_move(event.position,event.alt_pressed,event.shift_pressed)
	elif event is InputEventMagnifyGesture:
		if event.factor>0.:zoom_at(log(event.factor)/log(1.19),event.position)
		accept_event()
