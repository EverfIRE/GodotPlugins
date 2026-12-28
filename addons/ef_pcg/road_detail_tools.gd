@tool
extends RefCounted
const Lids=preload("res://addons/ef_pcg/road_lids.gd")
const HELP:="单击车道加井盖，拖动圆点移位。红色表示无法放置。Delete 删除，Esc 完成。"
var p:EditorPlugin
var panel:VBoxContainer
var markings:OptionButton
var choice:OptionButton
var along:SpinBox
var across:SpinBox
var toggle:Button
var node:Path3D
var index:=-1
var _drag:=false
var _valid:=false
var _draft:=PackedVector2Array()

func build(plugin:EditorPlugin) -> void:
	p=plugin
	panel=p._section()
	p.box=panel
	markings=p._options("道路标线",["无标线","白色边线","黄色虚线","边线与中线"])
	markings.item_selected.connect(func(i:int): p._surface_values({"markings":i},"道路标线"))
	toggle=p._buttons([["在视口编辑井盖",begin]])[0]
	choice=p._options("检修井 · 最多 4 个",["＋ 新井盖"])
	choice.item_selected.connect(_select)
	along=p._spin("距起点（米）",Lids.RADIUS,5000.,1.,.01)
	across=p._spin("偏离中线（米）",-12.,12.,.85,.01)
	p._buttons([["放置 / 更新",apply],["删除井盖",remove]])

func refresh(target:Path3D) -> void:
	if not panel:return
	var show:bool=target!=null and not target.is_plaza and target.finish in [0,4] and not target.custom_finish
	if node!=target or not show:
		cancel()
		node=target if show else null
		index=-1
		if p.mode.selected==p.EDIT_LIDS:p.mode.select(0)
	panel.visible=show
	if not show:return
	markings.select(node.markings)
	toggle.text="完成井盖编辑" if p.mode.selected==p.EDIT_LIDS else "在视口编辑井盖"
	choice.clear()
	choice.add_item("＋ 新井盖")
	for i in node.service_covers.size():
		var label:="井盖 %d"%(i+1)
		if not node.resolved_covers.has(i):label+=" · 待调整"
		else:label+=" · %.2f m"%node.resolved_covers[i].slot.x
		choice.add_item(label)
	along.max_value=maxf(.48,node.curve.get_baked_length()-.48) if node.curve else 1.
	_select(index+1 if index<node.service_covers.size() else 0)

func _select(row:int) -> void:
	index=row-1
	choice.select(row)
	var slot:=Vector2(along.max_value*.5,minf(1.1,node.width*.25))
	if index>=0:slot=node.resolved_covers[index].slot if node.resolved_covers.has(index) else node.service_covers[index]
	along.value=slot.x
	across.value=slot.y
	p.update_overlays()

func begin() -> void:
	if not node:return
	var tool:int=0 if p.mode.selected==p.EDIT_LIDS else p.EDIT_LIDS
	p.mode.select(tool)
	p._switch_tool(tool)
	refresh(node)
	p.status.text=HELP if tool else "已退出井盖编辑"

func cancel() -> void:
	if _drag and is_instance_valid(node):node._update_covers()
	_drag=false
	_valid=false

func _prepare(slot:Vector2) -> bool:
	_draft=node.service_covers.duplicate()
	if index<0:
		if _draft.size()>=Lids.MAX_SLOTS:
			p.status.text="本路已有 4 个井盖，请先选择一个再调整"
			return false
		_draft.append(slot)
	else:_draft[index]=slot
	var key:=_draft.size()-1 if index<0 else index
	var safe:=Lids.resolve(node,_draft)
	if not safe.has(key):return false
	# A drag affects this lid only, never pushes another along its road.
	for i in node.resolved_covers:
		if i!=key and node.resolved_covers[i].point.distance_to(safe[key].point)<1.2:return false
	_draft[key]=safe[key].slot
	return true

func _commit() -> void:
	if index<0:index=_draft.size()-1
	p._surface_values({"service_covers":_draft},"定位检修井")

func apply() -> void:
	if _prepare(Vector2(along.value,across.value)):_commit()
	else:p.status.text="当前位置放不下井盖，请避开路口、路缘、斑马线及其他井盖"

func remove() -> void:
	if index<0:return
	cancel()
	var slots:PackedVector2Array=node.service_covers.duplicate()
	slots.remove_at(index)
	index=-1
	p._surface_values({"service_covers":slots},"删除检修井")

func _screen(at:Vector2) -> Vector2:
	var world:Vector3=p.layout.height(node,at)
	return Vector2.INF if p.camera.is_position_behind(world) else p.camera.unproject_position(world)

func handle(cam:Camera3D,event:InputEvent) -> bool:
	if not node:return false
	p.camera=cam
	if event is InputEventKey and event.pressed and not event.echo:
		if event.keycode==KEY_ESCAPE:
			if _drag:cancel()
			else:begin()
			return true
		if event.keycode in [KEY_DELETE,KEY_BACKSPACE]:
			remove()
			return true
	if event is InputEventMouseMotion:
		p.cursor=event.position
		if _drag:
			var point:Vector2=p.tools.hit(cam,p.cursor)
			_valid=point.is_finite() and Geometry2D.is_point_in_polygon(point,node.footprint) and _prepare(Lids.slot_at(node,p.layout.height(node,point)))
			if _valid:node._update_covers(_draft)
			p.update_overlays()
		return _drag
	if not event is InputEventMouseButton or event.button_index!=MOUSE_BUTTON_LEFT or event.alt_pressed:return false
	p.cursor=event.position
	if event.pressed:
		for i in node.resolved_covers:
			if p.cursor.distance_to(_screen(node.resolved_covers[i].point))<15.:
				_select(i+1)
				_drag=true
				return true
		var point:Vector2=p.tools.hit(cam,p.cursor)
		if point.is_finite() and Geometry2D.is_point_in_polygon(point,node.footprint):
			_select(0)
			if _prepare(Lids.slot_at(node,p.layout.height(node,point))):_commit()
			else:p.status.text="请在空闲车道上放置，最多四个井盖"
	elif _drag:
		var commit:=_valid
		cancel()
		if commit:_commit()
	p.update_overlays()
	return true

func draw(ui:Control) -> void:
	if not node:return
	for i in node.resolved_covers:
		var pixel:=_screen(node.resolved_covers[i].point)
		if pixel.is_finite():
			ui.draw_circle(pixel,12.,Color("19323b"))
			ui.draw_circle(pixel,10.,Color("ffc948") if i==index else Color("86eeed"),false,2.,true)
			ui.draw_string(ThemeDB.fallback_font,pixel+Vector2(-4,5),str(i+1),HORIZONTAL_ALIGNMENT_LEFT,-1,14)
	if _drag and not _valid:ui.draw_circle(p.cursor,12.,Color("ef5454"),false,2.,true)
