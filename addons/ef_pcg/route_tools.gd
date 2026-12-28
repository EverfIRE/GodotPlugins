@tool
extends RefCounted
const Ops=preload("res://addons/ef_pcg/path_ops.gd")
const Layout=preload("res://addons/ef_pcg/layout_tools.gd")
const Cuts=Layout.Cuts
var p:EditorPlugin
var batch:=preload("path_selection.gd").new()
var points:Dictionary=batch.points
var spans:Dictionary=batch.spans
var box_kind:OptionButton
var box_from:=Vector2.INF
var box_to:=Vector2.ZERO
var sections:VBoxContainer
var node_id:=0
var point_count:=-1
var shape:OptionButton
var radius:SpinBox
var strength:SpinBox
var summary:Label
var consume:=0
var cache_key:=[]
var influence:={}
var local_buttons:=[]
var step_width:SpinBox
var step_angle:SpinBox

func build(editor:EditorPlugin) -> void:
	p=editor
	p.box=p.desk.section("route_edit","点与线段 · 批量编辑","Curve3D",true)
	summary=p._label("Shift 加减选点或线段，右键点移除。")
	box_kind=p._options("Shift 框选",["控制点","线段（框住两端）"])
	p._buttons([["全选点",select_all.bind(false)],["全选段",select_all.bind(true)]])
	p._buttons([["批量加中点",topology.bind(true)],["删除选中点",topology.bind(false)]])
	p.desk.label(p.box,"Shift 点选或从空白处拖框追加。共用端点只变换一次。",true)
	shape=p._options("衰减",Ops.NAMES)
	radius=p._spin("范围（米）",.1,500.,7.,.1)
	radius.editable=false
	shape.item_selected.connect(func(i):radius.editable=i>0;p.update_overlays())
	radius.value_changed.connect(func(_v):p.update_overlays())
	strength=p._spin("平滑强度",.05,1.,.55,.05)
	local_buttons=p._buttons([["平滑选中",apply.bind("smooth",false)],["平滑整线",apply.bind("smooth",true)]])
	sections=p._section()
	p.box=sections
	for pair in [["缩放","reset_width"],["旋转","reset_angle"]]:
		p._buttons([["选中复位"+pair[0],apply.bind(pair[1],false)],["整线复位"+pair[0],apply.bind(pair[1],true)]])
	p.desk.label(p.box,"复位缩放让点宽跟随整路。桥头需保留渐变时，先勾选「固定已设端宽」。",true)
	step_width=p._spin("宽度增量（米）",-8.,8.,.1,.01)
	step_angle=p._spin("转角增量 °",-89.,89.,5.,.5)
	p._buttons([["选中调宽",apply.bind("width",false)],["选中转向",apply.bind("angle",false)]])

func select_all(edges:bool) -> void:
	var n:=_current()
	if not n:return
	if p.mode.selected!=4:p._point_mode()
	_bind(n)
	p.edge_tool.cancel()
	batch.all(point_count,n.curve.closed or n.is_plaza,edges)
	p.layout.control=0
	_report(n)

func _box(cam:Camera3D,n:Path3D,pixel:Vector2) -> void:
	var projected:=PackedVector2Array()
	for i in n.curve.point_count:
		var at:Vector3=p.layout.vertex(n,i)
		projected.append(Vector2.INF if cam.is_position_behind(at) else cam.unproject_position(at))
	p.edge_tool.cancel()
	p.layout.control=-1
	batch.marquee(projected,Rect2(box_from,pixel-box_from).abs(),n.curve.closed or n.is_plaza,box_kind.selected==1,true)
	var ids:=hard(n)
	if not ids.is_empty():p.layout.control=ids.keys().back()
	_report(n)

func topology(insert:bool) -> bool:
	var n:=_current()
	if not n or p.mode.selected!=4:return false
	var ids:=hard(n)
	if ids.is_empty():return false
	var c:=n.curve.duplicate(true) as Curve3D
	if insert:
		var after:=spans.duplicate()
		for i in points:
			if i<Layout.span_count(n):after[i]=true
		if after.is_empty():return false
		var order:=after.keys()
		order.sort()
		order.reverse()
		for i in order:Layout.split_span(c,i,.5,n)
	elif not batch.remove(c,ids):
		p.status.text="删除后开放路线至少两点，闭合轮廓至少三点"
		return true
	if not _valid(n,c):
		p.status.text=p.layout.issue
		return true
	p.edge_tool.cancel()
	var title:="批量插入中点" if insert else "删除选中点"
	p.layout.commit_curve(n,c,-1,title,not insert)
	clear()
	p.status.text=title+" · Ctrl+Z 撤销"
	p.update_overlays()
	return true

func transform_selected(angle:float,factor:float) -> bool:
	var n:=_current()
	if not n or p.mode.selected!=4:return false
	var ids:=hard(n)
	if ids.size()<2:return false
	var c:=n.curve.duplicate(true) as Curve3D
	var center:=batch.pivot(c,ids)
	var frame:=Basis(Vector3.UP,angle).scaled(Vector3(factor,1.,factor))
	batch.transform_curve(c,weights(n),Transform3D(frame,center-frame*center))
	_commit(n,c,"变换点段选区",true)
	return true

func clear() -> void:
	box_from=Vector2.INF
	node_id=0
	points.clear()
	spans.clear()
	cache_key.clear()
	consume=0
	if is_instance_valid(summary):summary.text="Shift 加减选点或线段，右键点移除。"

func _bind(n:Path3D) -> void:
	if node_id!=n.get_instance_id() or point_count!=n.curve.point_count:
		clear()
		node_id=n.get_instance_id()
		point_count=n.curve.point_count

func hard(n:Path3D) -> Dictionary:
	_bind(n)
	var ids:=batch.indices(point_count,n.curve.closed or n.is_plaza)
	if ids.is_empty() and p.layout.control>=0 and p.layout.control<point_count:
		ids[p.layout.control]=true
	return ids

func weights(n:Path3D) -> Dictionary:
	var ids:=hard(n)
	var key:=[n.curve.get_instance_id(),n.global_basis,ids,shape.selected,radius.value]
	if key!=cache_key:
		cache_key=key
		influence=Ops.weights(n,ids,radius.value,shape.selected)
	return influence

func _report(n:Path3D) -> void:
	var count:=hard(n).size()
	summary.text="%d 点 · %d 段   Shift 加减选，右键删点"%[count,spans.size()]
	p.desk.queue_sync()
	p.update_overlays()

func anchor(n:Path3D,index:int,is_span:bool,add:=false) -> void:
	if not n or index<0:
		clear()
		return
	_bind(n)
	batch.pick(index,is_span,add,point_count,n.curve.closed or n.is_plaza)
	_report(n)

func _current() -> Path3D:
	if not p.toggle.button_pressed or not p.tools or p.mode.selected not in [0,4]:return null
	var n:Path3D=p._active_surface()
	if not n or not n.curve or not n.is_visible_in_tree():return null
	return n

func handle(cam:Camera3D,event:InputEvent) -> bool:
	if box_from.is_finite():
		var current:=_current()
		if not current or (event is InputEventKey and event.pressed and event.keycode==KEY_ESCAPE):
			box_from=Vector2.INF
			p.update_overlays()
			return true
		if event is InputEventMouseMotion:
			box_to=event.position
			p.update_overlays()
			return true
		if event is InputEventMouseButton and not event.pressed and event.button_index==MOUSE_BUTTON_LEFT:
			_box(cam,current,event.position)
			box_from=Vector2.INF
			p.update_overlays()
			return true
	if not event is InputEventMouseButton:return false
	if not event.pressed and consume==event.button_index:
		consume=0
		return true
	if not event.pressed or event.alt_pressed or event.ctrl_pressed or p.dragging or p.road_angle.dragging or p.edge_tool.gesture!=p.edge_tool.Gesture.IDLE:return false
	var right:bool=event.button_index==MOUSE_BUTTON_RIGHT
	if not right and (event.button_index!=MOUSE_BUTTON_LEFT or not event.shift_pressed or p.edge_tool.enabled):return false
	var n:=_current()
	if not n:return false
	var at:int=p.layout.handle(cam,event.position)
	if right and (at<0 or p.mode.selected!=4):return false
	var edge:int=Layout.span_hit(n,cam,event.position).get("index",-1) if at<0 else -1
	if at<0 and edge<0:
		if p.mode.selected!=4 or right:return false
		_bind(n)
		if points.is_empty() and spans.is_empty() and p.layout.control>=0:points[p.layout.control]=true
		box_from=event.position
		box_to=box_from
		return true
	p.camera=cam
	p.cursor=event.position
	if p.mode.selected!=4:p._point_mode()
	p.edge_tool.cancel()
	if right:
		if hard(n).size()>1 and hard(n).has(at):
			topology(false)
			consume=event.button_index
			return true
		var prev:int=p.layout.control
		p.layout.control=at
		if p.layout.edit_vertex("delete",Vector3.ZERO):
			clear()
			p.status.text="已移除第 %d 点 · Ctrl+Z 撤销"%(at+1)
		else:
			p.layout.control=prev
			p.status.text=p.layout.issue
	else:
		_bind(n)
		if points.is_empty() and spans.is_empty() and p.layout.control>=0:points[p.layout.control]=true
		p.layout.control=-1
		anchor(n,maxi(edge,at),edge>=0,true)
		var ids:=hard(n)
		if not ids.is_empty():p.layout.control=ids.keys().back()
		p.status.text=summary.text
		if ids.size()>1:p.desk.expose("route_edit")
	consume=event.button_index
	p.update_overlays()
	return true

func _valid(n:Path3D,c:Curve3D) -> bool:
	if not p.layout.valid_shape(c,n.is_plaza):return false
	if n.is_plaza or c.closed:
		var outline:=preload("edge_extrusion.gd")._samples(c,true)
		if not p.zone_tool.simple(outline):
			p.layout.issue="选区变换将使边界相交或重叠"
			return false
	if not Cuts.allowed(n,c):
		p.layout.issue="边界将跨过相邻截面，请减小调整量或恢复自动朝向"
		return false
	return true

func move_points(n:Path3D,c:Curve3D,local_delta:Vector3) -> void:
	var map:=weights(n)
	var rise:=Vector3.ZERO
	if n.is_plaza and n.control_grading and hard(n).size()==1:
		rise=n.global_basis.inverse()*(Vector3.UP*(n.global_basis*local_delta).y)
		if not rise.is_zero_approx():
			for i in c.point_count:c.set_point_position(i,c.get_point_position(i)+rise)
	batch.transform_curve(c,map,Transform3D(Basis.IDENTITY,local_delta-rise))

func move(delta:Vector3) -> bool:
	var n:=_current()
	if not n or p.mode.selected!=4 or p.layout.control<0:return false
	if hard(n).size()<2 and shape.selected==0:return false
	var c:=n.curve.duplicate(true) as Curve3D
	move_points(n,c,n.global_basis.inverse()*delta)
	_commit(n,c,"移动路线选区",true)
	return true

func _commit(n:Path3D,c:Curve3D,title:String,regrade:bool,ends:=Vector2.INF) -> void:
	if not _valid(n,c):
		p.status.text=p.layout.issue
		return
	var edge:int=p.edge_tool.edge if p.edge_tool.has_selection() else -1
	p.layout.commit_curve(n,c,p.layout.control,title,regrade,ends)
	if edge>=0:p.edge_tool._select(n,{},edge)
	p.road_angle.previous_curve=null
	cache_key.clear()
	p.status.text=title+" · Ctrl+Z 撤销"
	p.update_overlays()

func apply(action:String,whole:bool,amount:=NAN) -> void:
	var n:=_current()
	if not n:return
	var ids:={}
	if whole:
		for i in n.curve.point_count:ids[i]=1.
	else:
		if p.mode.selected!=4:p._point_mode()
		ids=hard(n) if action.begins_with("reset") else weights(n)
	if ids.is_empty():
		p.status.text="先点选控制点或线段，Shift 追加"
		return
	var c:Curve3D
	if action=="smooth":
		if n.curve.point_count<3:
			p.status.text="至少需要三个点才能平滑转弯"
			return
		c=Ops.smooth(n.curve,ids,strength.value) if n.is_plaza else Ops.safe_smooth(n,ids,strength.value)
		if not c:
			p.status.text="弯道内侧空间不足，已保留原曲线"
			return
		var sampled:=preload("res://addons/ef_pcg/edge_extrusion.gd")._samples(c,n.curve.closed)
		if not c.closed and not preload("res://addons/ef_pcg/edge_extrusion.gd")._open_valid(sampled):
			p.status.text="平滑后路线交叉，请减小强度"
			return
	else:
		if not is_finite(amount):amount=step_width.value if action=="width" else deg_to_rad(step_angle.value)
		c=Ops.adjusted(n,ids,action,amount)
	var title:String={"smooth":"平滑","reset":"复位宽度与朝向","reset_width":"复位局部缩放","reset_angle":"复位局部旋转","angle":"调整朝向","scale":"缩放截面","width":"调整宽度"}[action]
	var ends:=Vector2.INF
	if action in ["reset","reset_width"] and not p.fixed_terminals.button_pressed:
		ends=Ops.reset_tapers(n,c,ids)
	_commit(n,c,title+(" · 整线" if whole else " · 选中"),action not in ["width","scale","reset_width"],ends)

func draw(ui:Control,n:Path3D,delta:Vector3) -> void:
	if p.mode.selected!=4:return
	if box_from.is_finite():
		var box:=Rect2(box_from,box_to-box_from).abs()
		ui.draw_rect(box,Color(.1,.76,1.,.16))
		ui.draw_rect(box,Color("53d7ff"),false,1.5)
	var map:=weights(n)
	if map.is_empty():return
	var ids:=hard(n)
	var cam:Camera3D=p.camera
	for j in spans:
		var line:=PackedVector3Array()
		var steps:=12 if Layout._bent(n.curve,j) else 1
		for k in steps+1:line.append(n.to_global(Layout._sample(n.curve,j,float(k)/steps))+delta)
		p._screen_line(ui,line,Color("ffb542"),3.5)
	for i in map:
		var pos:Vector3=p.layout.vertex(n,i)+delta*map[i]
		if cam.is_position_behind(pos):continue
		var color:=Color("69c8ff").lerp(Color("ffc548"),map[i])
		ui.draw_arc(cam.unproject_position(pos),10. if ids.has(i) else 8.,0.,TAU,24,color,2.5,true)
