@tool
extends EditorPlugin
## Editor-only bridge. Generated meshes have no scene owner and rebuild from the authored inputs.
const Scene = preload("studio/scene.gd")
const Workbench = preload("studio/workbench.gd")
const Curves = preload("studio/curves.gd")
const Surface = Scene.Surface
const Scatter = Scene.Scatter
const Cuts = Curves.Cuts
const Kind = Scene.Kind
const EDIT := 5
const IDLE := -1

var _menu:MenuButton
var _dock:EditorDock
var _board:Workbench
var _selection:EditorSelection
var _camera:Camera3D
var _dirty := false
var mode := IDLE
var selected:Node3D
var point := 0
var batch:=preload("path_selection.gd").new()
var _grab:Variant
var _marquee:=false
var _cursor:=Vector2.ZERO
var _points := PackedVector3Array()
var _drag := -1
var _press := Vector2.ZERO
var _hover:Variant

func _enter_tree():
	add_to_group(&"ef_pcg")
	_selection = EditorInterface.get_selection()
	_menu = MenuButton.new()
	_menu.text = "PCG 工坊"
	var popup := _menu.get_popup()
	for label in ["打开工作台","新建示例场景","重建路面与散布"]:
		popup.add_item(label)
	popup.add_separator("3D 视口绘制")
	for i in Scene.TYPES.size(): popup.add_item(Scene.TYPES[i],10+i)
	popup.id_pressed.connect(_command)
	add_control_to_container(CONTAINER_SPATIAL_EDITOR_MENU,_menu)
	_dock = EditorDock.new()
	_dock.name = "EFPCG"
	_dock.title = "PCG 工坊"
	_dock.layout_key = "ef_pcg"
	_dock.default_slot = EditorDock.DOCK_SLOT_RIGHT_BL
	_dock.available_layouts = EditorDock.DOCK_LAYOUT_VERTICAL | EditorDock.DOCK_LAYOUT_FLOATING
	_board = Workbench.new()
	_dock.add_child(_board)
	add_dock(_dock)
	_board.setup(self)
	_dock.visibility_changed.connect(_visibility)
	set_input_event_forwarding_always_enabled()
	set_force_draw_over_forwarding_enabled()
	scene_changed.connect(_scene_changed)
	_selection.selection_changed.connect(_selection_changed)
	get_undo_redo().version_changed.connect(refresh)
	_scene_changed(EditorInterface.get_edited_scene_root())

func _exit_tree():
	get_undo_redo().version_changed.disconnect(refresh)
	_selection.selection_changed.disconnect(_selection_changed)
	_dock.visibility_changed.disconnect(_visibility)
	remove_control_from_container(CONTAINER_SPATIAL_EDITOR_MENU,_menu)
	_menu.queue_free()
	remove_dock(_dock)
	_dock.queue_free()

func _visibility():
	if _dock.is_visible_in_tree():
		refresh()
	else:
		cancel()

func _command(id:int):
	_dock.open()
	_dock.make_visible()
	match id:
		0: refresh()
		1: new_example()
		2: rebuild()
		_: start(id-10)

func _scene_changed(_root:Node):
	cancel()
	selected = null
	point = 0
	_selection_changed()

func _selection_changed():
	var nodes := _selection.get_selected_nodes()
	var n := nodes[0] if nodes.size()==1 else null
	if n!=null and not editable(n): n = null
	if n!=selected:
		if mode==EDIT: cancel()
		batch.clear()
		selected = n
		point = 0
	refresh()

func edited_root() -> Node3D:
	return EditorInterface.get_edited_scene_root() as Node3D

func editable(n:Node) -> bool:
	return is_instance_valid(n) and n.is_inside_tree() and n.owner==edited_root() \
		and n.get_parent()==edited_root() and Scene.kind(n)>=0

func select(n:Node):
	if not editable(n): return
	_selection.clear()
	_selection.add_node(n)
	EditorInterface.edit_node(n)
	_selection_changed()

func refresh():
	if _dirty: return
	_dirty = true
	_sync.call_deferred()

func _sync():
	_dirty = false
	if not is_inside_tree() or not is_instance_valid(_board):return
	if not editable(selected):
		selected = null
		if mode==EDIT: cancel()
	elif selected is Surface and selected.curve:
		point = clampi(point,0,maxi(0,selected.curve.point_count-1))
	if _dock.is_visible_in_tree(): _board.sync()
	update_overlays()

func new_example():
	cancel()
	var folder := "res://pcg_examples"
	var error := DirAccess.make_dir_recursive_absolute(folder)
	var file := folder+"/PCG_Garden.tscn"
	var index := 2
	while FileAccess.file_exists(file):
		file = folder+"/PCG_Garden_%02d.tscn"%index
		index += 1
	if error==OK: error = Scene.create_example(file)
	if error!=OK:
		_board.tell("无法创建示例 · "+error_string(error))
		return
	EditorInterface.get_resource_filesystem().scan()
	EditorInterface.open_scene_from_path(file)
	_board.tell("新建场景 · "+file.get_file()+"，按 F6 预览全景。")

func save():
	if not edited_root(): return
	var error := EditorInterface.save_scene()
	_board.tell("场景已保存" if error==OK else "请先用 Ctrl+Shift+S 为场景指定保存路径。")

func rebuild():
	var root := edited_root()
	if not root:
		_board.tell("请打开 3D 场景或新建示例。")
		return
	for n in root.get_children():
		if n is Surface: n.rebuild()
	for n in root.get_children():
		if n is Scatter: n.rebuild()
	_board.tell("已按当前曲线、种子与避让范围重建。")
	refresh()

func change(key:StringName,value:Variant,label:String,merge:=false):
	if not editable(selected) or selected.get(key)==value: return
	var undo := get_undo_redo()
	undo.create_action("PCG · %s · %s"%[selected.name,label],UndoRedo.MERGE_ENDS if merge else UndoRedo.MERGE_DISABLE,selected)
	undo.add_do_property(selected,key,value)
	undo.add_undo_property(selected,key,selected.get(key))
	undo.commit_action()
	refresh()

func add_element(n:Node3D):
	var root := edited_root()
	if not root:
		n.free()
		return
	var undo := get_undo_redo()
	undo.create_action("PCG · 添加"+Scene.TYPES[Scene.kind(n)],UndoRedo.MERGE_DISABLE,root)
	undo.add_do_method(root,"add_child",n,true)
	undo.add_do_property(n,"owner",root)
	undo.add_do_reference(n)
	undo.add_undo_method(root,"remove_child",n)
	undo.commit_action()
	select(n)

func delete_selected():
	if not editable(selected): return
	if selected.get_child_count()>0 or not selected.scene_file_path.is_empty():
		_board.tell("包含子节点或场景实例，请从场景树中移除。")
		return
	cancel()
	var root := edited_root()
	var n := selected
	var undo := get_undo_redo()
	undo.create_action("PCG · 删除"+String(n.name),UndoRedo.MERGE_DISABLE,root)
	undo.add_do_method(root,"remove_child",n)
	undo.add_undo_method(root,"add_child",n,true)
	undo.add_undo_property(n,"owner",root)
	undo.add_undo_method(root,"move_child",n,n.get_index())
	undo.add_undo_reference(n)
	undo.commit_action()
	refresh()

func set_index(index:int):
	batch.clear()
	batch.points[index]=true
	point = index
	refresh()

func accept_curve(c:Curve3D,label:String,new_point:int):
	if not c or not Curves.valid(c) or not Cuts.allowed(selected,c):
		_board.tell("轮廓无效或截面相交，已保留原曲线。")
		return
	if c.point_count!=selected.curve.point_count:batch.clear()
	point = new_point
	change(&"curve",c,label)

func selection_ids() -> Dictionary:
	var c:Curve3D=selected.curve
	var ids:=batch.indices(c.point_count,c.closed)
	if ids.is_empty() and point>=0 and point<c.point_count:ids[point]=1.
	return ids

func pick_all(edges:bool):
	var c:Curve3D=selected.curve
	batch.all(c.point_count,c.closed,edges)
	point=0
	refresh()
	update_overlays()

func move_point(p:Vector3):
	var c:=selected.curve.duplicate(true) as Curve3D
	batch.transform_curve(c,selection_ids(),Transform3D(Basis.IDENTITY,p-c.get_point_position(point)))
	accept_curve(c,"移动点与线段",point)

func insert_point():
	var c:Curve3D=selected.curve
	var indices:=batch.points.duplicate()
	indices.merge(batch.spans)
	if indices.is_empty():indices[point]=true
	var ids:=indices.keys()
	ids.sort()
	ids.reverse()
	for i in ids:c=Curves.insert(c,i)
	accept_curve(c,"插入控制点",ids.back()+1)

func remove_point():
	var c:=selected.curve.duplicate(true) as Curve3D
	if not batch.remove(c,selection_ids()):
		_board.tell("开放路径至少保留两点，闭合轮廓至少保留三点。")
		return
	accept_curve(c,"删除选中点",clampi(point-1,0,c.point_count-1))

func smooth():
	var path := selected as Surface
	var weights := batch.indices(path.curve.point_count,path.curve.closed)
	if weights.is_empty():
		for i in path.curve.point_count: weights[i] = 1.
	var draft := Scene.Ops.smooth(path.curve,weights,.65) if path.is_plaza or path is Scene.Rail \
		else Scene.Ops.safe_smooth(path,weights,.65)
	accept_curve(draft,"平滑曲线",point)

func cancel():
	mode = IDLE
	_drag = -1
	_marquee=false
	_grab=null
	batch.clear()
	_points.clear()
	_hover = null
	_camera = null
	if is_instance_valid(_board): _board.set_tool(IDLE)
	update_overlays()

func start(tool:int):
	var keep:=tool==EDIT and editable(selected) and selected is Surface
	var points:=batch.points.duplicate() if keep else {}
	var spans:=batch.spans.duplicate() if keep else {}
	cancel()
	batch.points.merge(points)
	batch.spans.merge(spans)
	if not edited_root():
		_board.tell("请打开以 Node3D 为根的场景，或新建示例。")
		return
	if tool==EDIT and not selected is Surface: return
	mode = tool
	_board.set_tool(mode)
	update_overlays()

func finish():
	var root := edited_root()
	if not root or mode<0 or mode>=EDIT:return
	var min_count:int = [2,3,2,2,1][mode]
	if _points.size()<min_count:
		_board.tell("%s至少需要 %d 个点。"%[Scene.TYPES[mode],min_count])
		return
	var points := PackedVector3Array()
	for p in _points: points.append(root.to_local(p))
	var n:Node3D
	match mode:
		Kind.PLOT:
			var span := (points[1]-points[0]).abs()
			if minf(span.x,span.z)<.25:
				_points.resize(1)
				_board.tell("长宽至少 0.25 m，请重新指定对角点。")
				return
			n = Scene.plot((points[1]+points[0])*.5,Vector2(span.x,span.z))
		Kind.PROP:
			n = Scene.prop(points[0])
		_:
			n = Scene.path(mode,points)
			if not Curves.valid(n.curve):
				n.free()
				_board.tell("轮廓无效，请回退后调整控制点。")
				return
	cancel()
	add_element(n)

func _nearest(camera:Camera3D,mouse:Vector2) -> int:
	var best := -1
	var radius := 16.*EditorInterface.get_editor_scale()
	for i in selected.curve.point_count:
		var p:Vector3 = selected.to_global(selected.curve.get_point_position(i))
		if camera.is_position_behind(p):continue
		var d := camera.unproject_position(p).distance_to(mouse)
		if d<radius:
			best = i
			radius = d
	return best

func _span(camera:Camera3D,pixel:Vector2) -> int:
	var c:Curve3D=selected.curve
	var best:=-1
	var gap:=9.*EditorInterface.get_editor_scale()
	for i in (c.point_count-int(not c.closed)):
		var a:Vector3=selected.to_global(c.get_point_position(i))
		for j in range(1,13):
			var b:Vector3=selected.to_global(c.sample(i,j/12.))
			if not camera.is_position_behind(a) and not camera.is_position_behind(b):
				var d:=pixel.distance_to(Geometry2D.get_closest_point_to_segment(pixel,camera.unproject_position(a),camera.unproject_position(b)))
				if d<gap:
					best=i
					gap=d
			a=b
	return best

func _project(camera:Camera3D,mouse:Vector2,snap:bool):
	var frame := edited_root()
	var y := 0.
	if _drag>=0:
		frame = selected
		y = frame.curve.get_point_position(_drag).y
	var plane := Plane(frame.global_basis.y.normalized(),frame.to_global(Vector3.UP*y))
	_hover = plane.intersects_ray(camera.project_ray_origin(mouse),camera.project_ray_normal(mouse))
	if _hover!=null and snap:
		var p := frame.to_local(_hover)
		_hover = frame.to_global(Vector3(roundf(p.x),y,roundf(p.z)))

func _forward_3d_gui_input(camera:Camera3D,event:InputEvent) -> int:
	if mode==IDLE:
		if selected is Scatter and _dock.is_visible_in_tree(): _camera = camera
		return AFTER_GUI_INPUT_PASS
	if not edited_root():return AFTER_GUI_INPUT_PASS
	_camera = camera
	if event is InputEventKey and event.pressed and not event.is_echo():
		if event.ctrl_pressed or event.meta_pressed:return AFTER_GUI_INPUT_PASS
		match event.keycode:
			KEY_ESCAPE: cancel()
			KEY_ENTER,KEY_KP_ENTER:
				if mode==EDIT:cancel()
				else:finish()
			KEY_DELETE,KEY_BACKSPACE:
				if mode==EDIT:remove_point()
				elif not _points.is_empty():_points.remove_at(_points.size()-1)
			KEY_INSERT:
				if mode==EDIT:insert_point()
			_:return AFTER_GUI_INPUT_PASS
		update_overlays()
		return AFTER_GUI_INPUT_STOP
	if not event is InputEventMouse or event.alt_pressed:return AFTER_GUI_INPUT_PASS
	if mode==EDIT and not editable(selected):
		cancel()
		return AFTER_GUI_INPUT_PASS
	_cursor=event.position
	_project(camera,event.position,event.shift_pressed and mode!=EDIT or mode==EDIT and event.ctrl_pressed)
	update_overlays()
	if event is InputEventMouseMotion:
		return AFTER_GUI_INPUT_STOP if _drag>=0 or _marquee else AFTER_GUI_INPUT_PASS
	if not event is InputEventMouseButton:return AFTER_GUI_INPUT_PASS
	if event.button_index==MOUSE_BUTTON_RIGHT:
		if event.pressed:
			if mode==EDIT or _points.is_empty():cancel()
			else:finish()
		return AFTER_GUI_INPUT_STOP
	if event.button_index!=MOUSE_BUTTON_LEFT:return AFTER_GUI_INPUT_PASS
	if mode==EDIT:
		if event.pressed:
			_press=event.position
			var id:=_nearest(camera,event.position)
			var edge:=id<0
			if edge:id=_span(camera,event.position)
			if id<0:
				_marquee=true
				if not event.shift_pressed:batch.clear()
			else:
				batch.pick(id,edge,event.shift_pressed,selected.curve.point_count,selected.curve.closed)
				var chosen:=batch.indices(selected.curve.point_count,selected.curve.closed)
				if not chosen.is_empty():point=id if chosen.has(id) else chosen.keys().back()
				if not event.shift_pressed:
					_drag=point
					_project(camera,event.position,event.ctrl_pressed)
					_grab=_hover
			refresh()
		elif _marquee:
			var pixels:=PackedVector2Array()
			for i in selected.curve.point_count:
				var v:Vector3=selected.to_global(selected.curve.get_point_position(i))
				pixels.append(Vector2.INF if camera.is_position_behind(v) else camera.unproject_position(v))
			batch.marquee(pixels,Rect2(_press,event.position-_press).abs(),selected.curve.closed,event.ctrl_pressed,event.shift_pressed)
			_marquee=false
			if not batch.points.is_empty():point=batch.points.keys().back()
			elif not batch.spans.is_empty():point=batch.spans.keys().back()
			refresh()
		elif _drag>=0:
			if _hover!=null and _grab!=null and event.position.distance_to(_press)>2.:
				move_point(selected.curve.get_point_position(point)+selected.global_basis.inverse()*(_hover-_grab))
			_drag=-1
			_grab=null
	elif event.pressed and _hover!=null:
		if _points.is_empty() or _points[-1].distance_to(_hover)>.05:
			_points.append(_hover)
		if mode==Kind.PROP or mode==Kind.PLOT and _points.size()==2:finish()
	return AFTER_GUI_INPUT_STOP

func _rectangle(frame:Node3D,a:Vector3,b:Vector3) -> PackedVector3Array:
	var corners := PackedVector3Array()
	for p in [a,Vector3(a.x,a.y,b.z),b,Vector3(b.x,b.y,a.z)]:
		corners.append(frame.to_global(p))
	return corners

func _forward_3d_force_draw_over_viewport(overlay:Control):
	if not is_instance_valid(_camera) or not edited_root():return
	var line := _points.duplicate()
	var ids:={}
	if _marquee:overlay.draw_rect(Rect2(_press,_cursor-_press).abs(),Color("50ccee"),false,2.)
	if mode==IDLE:
		if not _dock.is_visible_in_tree() or not editable(selected) or not selected is Scatter: return
		var half := Vector3(selected.extent.x,0,selected.extent.y)*.5
		line = _rectangle(selected,-half,half)
	elif mode==EDIT:
		if not editable(selected):return
		ids=batch.indices(selected.curve.point_count,selected.curve.closed)
		for i in selected.curve.point_count:
			var pos:Vector3=selected.to_global(selected.curve.get_point_position(i))
			if _drag>=0 and ids.has(i) and _hover!=null and _grab!=null:pos+=_hover-_grab
			line.append(pos)
	elif _hover!=null:
		line.append(_hover)
	if mode==Kind.PLOT and line.size()==2:
		var root := edited_root()
		line = _rectangle(root,root.to_local(line[0]),root.to_local(line[1]))
	var closed:bool = mode in [IDLE,Kind.PLOT,Kind.PLAZA] or (mode==EDIT and selected.curve.closed)
	var tint := Color("55dec3")
	var scale := EditorInterface.get_editor_scale()
	for i in line.size():
		if _camera.is_position_behind(line[i]):continue
		var p := _camera.unproject_position(line[i])
		if (i>0 or closed) and not _camera.is_position_behind(line[i-1]):
			var prev := _camera.unproject_position(line[i-1])
			var span:=posmod(i-1,line.size())
			var ink:=Color("ffb542") if mode==EDIT and batch.spans.has(span) else tint
			var steps:=12 if mode==EDIT else 1
			for k in range(1,steps+1):
				var next:=p
				if k<steps:
					var a:Vector3=line[span]+selected.global_basis*selected.curve.get_point_out(span)
					var b:Vector3=line[i]+selected.global_basis*selected.curve.get_point_in(i)
					next=_camera.unproject_position(line[span].bezier_interpolate(a,b,line[i],float(k)/steps))
				overlay.draw_line(prev,next,Color(0,0,0,.65),4.*scale,true)
				overlay.draw_line(prev,next,ink,2.*scale,true)
				prev=next
		overlay.draw_circle(p,6.*scale,Color("162c3e"))
		overlay.draw_circle(p,4.*scale,Color("ffcb67") if mode==EDIT and (ids.has(i) or ids.is_empty() and i==point) else tint)
