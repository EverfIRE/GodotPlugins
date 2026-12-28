@tool
extends RefCounted
const Ops=preload("res://addons/ef_pcg/path_ops.gd")
const Layout=preload("res://addons/ef_pcg/layout_tools.gd")
const Cuts=Layout.Cuts
var p:EditorPlugin
var points:={}
var spans:={}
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
	p.box=p.desk.section("route_edit","路线与软选择","Curve3D",true)
	summary=p._label("Shift 加减选点或线段，右键点移除。")
	shape=p._options("衰减",Ops.NAMES)
	radius=p._spin("范围（米）",.1,500.,7.,.1)
	radius.editable=false
	shape.item_selected.connect(func(i):radius.editable=i>0;p.update_overlays())
	radius.value_changed.connect(func(_v):p.update_overlays())
	strength=p._spin("平滑强度",.05,1.,.55,.05)
	local_buttons=p._buttons([["平滑选中",apply.bind("smooth",false)],["平滑整线",apply.bind("smooth",true)]])
	for pair in [["缩放","reset_width"],["旋转","reset_angle"]]:
		p._buttons([["选中复位"+pair[0],apply.bind(pair[1],false)],["整线复位"+pair[0],apply.bind(pair[1],true)]])
	p.desk.label(p.box,"复位缩放让点宽跟随整路。桥头需保留渐变时，先勾选「固定已设端宽」。",true)
	step_width=p._spin("宽度增量（米）",-8.,8.,.1,.01)
	step_angle=p._spin("转角增量 °",-89.,89.,5.,.5)
	p._buttons([["选中调宽",apply.bind("width",false)],["选中转向",apply.bind("angle",false)]])

func clear() -> void:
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
	var ids:=points.duplicate()
	for j in spans:
		ids[j]=true
		ids[(j+1)%point_count]=true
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
	if not n or n.is_plaza or index<0:
		clear()
		return
	_bind(n)
	var group:=spans if is_span else points
	if not add:
		if (is_span and not spans.has(index)) or (not is_span and not hard(n).has(index)):
			points.clear()
			spans.clear()
		if is_span or spans.is_empty() or not hard(n).has(index):group[index]=true
	elif not group.erase(index):group[index]=true
	_report(n)

func _current() -> Path3D:
	if not p.toggle.button_pressed or not p.tools or p.mode.selected not in [0,4]:return null
	var n:Path3D=p._active_surface()
	if not n or n.is_plaza or not n.curve or not n.is_visible_in_tree():return null
	return n

func handle(cam:Camera3D,event:InputEvent) -> bool:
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
	if at<0 and edge<0:return false
	p.camera=cam
	p.cursor=event.position
	if p.mode.selected!=4:p._point_mode()
	p.edge_tool.cancel()
	if right:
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
	if not p.layout.valid_shape(c,false):return false
	if not Cuts.allowed(n,c):
		p.layout.issue="边界将跨过相邻截面，请减小调整量或恢复自动朝向"
		return false
	return true

func move_points(n:Path3D,c:Curve3D,local_delta:Vector3) -> void:
	var map:=weights(n)
	for i in map:c.set_point_position(i,c.get_point_position(i)+local_delta*map[i])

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
		c=Ops.safe_smooth(n,ids,strength.value)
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
	if n.is_plaza or p.mode.selected!=4:return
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
