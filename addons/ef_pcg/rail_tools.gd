@tool
extends RefCounted
const Rail=preload("res://addons/ef_pcg/rail_path.gd")
const Ops=preload("res://addons/ef_pcg/path_ops.gd")
const Cuts=preload("res://addons/ef_pcg/road_sections.gd")
var p:EditorPlugin
var fields:={}
var profile:OptionButton
var paint:ColorPickerButton
var brick:ColorPickerButton
var offset:SpinBox
var apply:Button
var stroke:=PackedVector3Array()
var first:Vector2
var drawing:=false
var freehand:=false

func build(editor:EditorPlugin) -> void:
	p=editor
	p.box=p.desk.section("rail","栏杆","Path3D",true)
	p._button("绘制新栏杆    D",func():p.desk.select_layer(17);p.desk.choose(2))
	p.desk.label(p.box,"按住左键拖出路线，松手生成。也可逐点点击，Enter 完成。",true)
	profile=p._options("栏杆样式",Rail.STYLES)
	profile.item_selected.connect(_preset)
	fields.fence_height=p._spin("栏高（米）",.7,4.,1.28,.01)
	fields.width=p._spin("栏体宽（米）",.25,24.,.38,.01)
	fields.post_spacing=p._spin("柱距（米）",.65,6.,2.45,.05)
	fields.bar_spacing=p._spin("竖杆间距（米）",.085,.45,.175,.005)
	fields.brick_every=p._spin("砖柱间隔（跨）",0.,16.,4.,1.)
	fields.brick_every.tooltip_text="0 关闭砖柱，1 每跨都放，默认每四跨放置"
	fields.brick_start=p._spin("首根砖柱（跨）",0.,16.,0.,1.)
	fields.brick_start.tooltip_text="对接已有砖柱时向后错开，0 从起点开始"
	fields.surface_offset=p._spin("离地（米）",-2.,6.,0.,.01)
	paint=ColorPickerButton.new()
	paint.color=Color("577665")
	paint.edit_alpha=false
	p._form("主色",paint)
	brick=ColorPickerButton.new()
	brick.color=Color("853f32")
	brick.edit_alpha=false
	p._form("砖柱",brick)
	apply=p.desk.button(p.box,"更新选中栏杆",update)
	p.box=p.desk.section("along_rail","沿道路生成栏杆","Path3D")
	offset=p._spin("距路边（米）",.05,20.,.52,.01)
	p._buttons([["左侧生成",along.bind(-1.)],["右侧生成",along.bind(1.)]])
	p.desk.label(p.box,"按起点往终点看。生成独立曲线，按栏杆面板参数建造。",true)

# Defaults apply only on an explicit style change. Selecting an existing
# path must keep its hand-edited dimensions and colours.
func _preset(index:int) -> void:
	var spec:Array=[
		[1.28,.38,2.45,"577665"],[.72,.28,1.55,"bc945e"],[1.05,.26,2.1,"967245"],
		[.94,.31,1.7,"495d5a"],[.84,.25,2.2,"4d5452"],[.9,.36,2.3,"b7a585"],
		[1.4,.25,3.8,"476554"],[1.17,.42,2.,"b9492d"],[.90,.38,1.68,"828d87"],
		[1.21,.53,4.8,"b02d19"]][index]
	fields.fence_height.value=spec[0]
	fields.width.value=spec[1]
	fields.post_spacing.value=spec[2]
	paint.color=Color(spec[3])
	_style_controls(index)

func _style_controls(index:int) -> void:
	fields.bar_spacing.editable=index in [0,3,6]
	fields.brick_every.editable=index==0
	fields.brick_start.editable=index==0
	brick.disabled=index!=0

func sync(path:Path3D) -> void:
	apply.visible=path is Rail
	if not path is Rail:return
	profile.select(path.rail_style)
	_style_controls(path.rail_style)
	for k in fields:fields[k].set_value_no_signal(path.get(k))
	paint.color=path.metal_color
	brick.color=path.brick_color

func _values() -> Dictionary:
	var values:={"rail_style":profile.selected,"metal_color":paint.color,"brick_color":brick.color}
	for k in fields:
		if fields[k].get_line_edit().has_focus():fields[k].apply()
		values[k]=fields[k].value
	values.brick_every=int(values.brick_every)
	values.brick_start=int(values.brick_start)
	return values

func update() -> void:
	if p._active_surface() is Rail:p._surface_values(_values(),"更新栏杆")

func along(sign_value:float) -> void:
	var path:Path3D=p._active_surface()
	if not path or path is Rail or path.is_plaza:return
	var c:=path.curve
	var result:=Cuts.profile(c,path.width,path.joints,Cuts.locks(c))
	if result.is_empty():return
	var pts:PackedVector3Array=result.centers
	var side:PackedVector3Array=result.side
	var samples:=Cuts.width_samples(c,pts,path.width,path.terminal_widths,path.width_blend)
	var positions:=PackedVector3Array()
	var d:=0.
	for i in pts.size():
		if i:d+=pts[i].distance_to(pts[i-1])
		var reach:float=(path.width+Cuts.offset_at(samples,d))*.5+offset.value
		var pos:=path.to_global(pts[i]+side[i]*sign_value*reach*2./path.width)
		var ground:float=p.tools.ground.data.get_surface_height(pos)
		if is_finite(ground):pos.y=ground
		positions.append(pos)
	create(Ops.simplify(positions,.085),true)

func cancel() -> void:
	drawing=false
	freehand=false
	stroke.clear()

func handle(cam:Camera3D,event:InputEvent) -> bool:
	if not p.toggle.button_pressed or p.typ.selected!=17 or p.mode.selected!=2:return false
	p.camera=cam
	if event is InputEventKey:
		if event.keycode==KEY_ESCAPE and event.pressed:
			cancel()
			p.layout.drawing.clear()
			p.desk.choose(0)
			return true
		return false
	if not event is InputEventMouse or event.alt_pressed:return false
	if event is InputEventMouseButton and event.button_index!=MOUSE_BUTTON_LEFT:return false
	p.cursor=event.position
	var hit:Vector2=p.tools.hit(cam,p.cursor)
	if event is InputEventMouseButton and event.pressed:
		cancel()
		if not hit.is_finite():return true
		first=p.cursor
		drawing=true
		stroke.append(p.tools.world(hit))
	elif drawing:
		if first.distance_to(p.cursor)>=5.:freehand=true
		if hit.is_finite():
			var point:Vector3=p.tools.world(hit)
			if point.distance_to(stroke[-1])>.16:stroke.append(point)
			elif stroke.size()>1:stroke[-1]=point
		if event is InputEventMouseButton:
			if freehand and stroke.size()>1:
				var line:PackedVector3Array=p.layout.drawing.duplicate()
				for pt in Ops.simplify(stroke,.115):
					if line.is_empty() or pt.distance_to(line[-1])>.12:line.append(pt)
				create(line,true)
			elif p.layout.drawing.is_empty() or p.layout.drawing[-1].distance_to(stroke[0])>.05:
				p.layout.drawing.append(stroke[0])
				p.status.text="栏杆 · %d 个点，Enter 完成"%p.layout.drawing.size()
			cancel()
	p.update_overlays()
	return drawing or event is InputEventMouseButton

func draw(ui:Control) -> void:
	if stroke.is_empty():return
	var cap:=PackedVector3Array()
	for pt in stroke:cap.append(pt+Vector3.UP*fields.fence_height.value)
	p._screen_line(ui,stroke,Color("53e0d2"),3.)
	p._screen_line(ui,cap,Color("f6d07e"),2.)
	for i in [0,stroke.size()-1]:
		p._screen_line(ui,PackedVector3Array([stroke[i],cap[i]]),Color.WHITE,2.)

func create(line:PackedVector3Array,curved:=false) -> void:
	if line.size()<2:
		p.status.text="再画一点，至少需要两个点"
		return
	var town:Node3D=p.tools.town
	var layer:=town.get_node_or_null("Railings") as Node3D
	var fresh:=not layer
	if fresh:
		layer=Node3D.new()
		layer.name="Railings"
	var frame:=town.global_transform if fresh else layer.global_transform
	var c:=Curve3D.new()
	c.resource_local_to_scene=true
	var pivot:=frame.affine_inverse()*line[0]
	var all:={}
	for pt in line:
		all[c.point_count]=1.
		c.add_point(frame.affine_inverse()*pt-pivot)
	if curved and c.point_count>2:c=Ops.smooth(c,all,.22)
	if not p.layout.valid_shape(c,false):
		if fresh:layer.free()
		p.status.text=p.layout.issue
		return
	var path:=Rail.new()
	path.position=pivot
	path.name="F_"+Rail.STYLES[profile.selected]
	path.curve=c
	var values:=_values()
	for k in values:path.set(k,values[k])
	var undo:=p.get_undo_redo()
	undo.create_action(preload("profile.gd").RAIL_LABEL+" · 绘制栏杆",UndoRedo.MERGE_DISABLE,town)
	if fresh:
		undo.add_do_method(p.layout,"_restore",town,layer,town.get_child_count(),[layer],town)
		undo.add_do_reference(layer)
	undo.add_do_method(p.layout,"_restore",layer,path,layer.get_child_count(),[path],town)
	undo.add_do_reference(path)
	undo.add_undo_method(layer,"remove_child",path)
	if fresh:undo.add_undo_method(town,"remove_child",layer)
	undo.commit_action()
	p._choose_layer(17)
	p.layout.use({"kind":3,"node":path})
	p._point_mode()
	p.status.text="已生成栏杆 · Shift 多选，右键删点，D 继续绘制"
