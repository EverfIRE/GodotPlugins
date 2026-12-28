@tool
extends ScrollContainer

const Scene = preload("scene.gd")
const Surface = Scene.Surface
const Scatter = Scene.Scatter
const Kind = Scene.Kind

var _host:EditorPlugin
var _body:VBoxContainer
var _form:VBoxContainer
var _tools:Array[Button] = []
var _status:Label
var _tip:Label
var _message:Label
var _stop:Button
var _finish:Button
var _list:OptionButton
var _clock := 0.
var _scale := 1.

func _row(holder:Container) -> HBoxContainer:
	var r := HBoxContainer.new()
	holder.add_child(r)
	return r

func _label(holder:Container,title:String,wrap:=false) -> Label:
	var label := Label.new()
	label.text = title
	if wrap:
		label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		label.size_flags_horizontal = SIZE_EXPAND_FILL
	holder.add_child(label)
	return label

func _button(holder:Container,title:String,callback:Callable,icon:="" ) -> Button:
	var b := Button.new()
	b.text = title
	if not icon.is_empty(): b.icon = EditorInterface.get_base_control().get_theme_icon(icon,"EditorIcons")
	b.size_flags_horizontal = SIZE_EXPAND_FILL
	b.pressed.connect(callback)
	holder.add_child(b)
	return b

func _field(title:String) -> HBoxContainer:
	var holder := _row(_form)
	var label := _label(holder,title)
	label.custom_minimum_size.x = 74.*_scale
	return holder

func _number(title:String,value:float,lo:float,hi:float,step:float,callback:Callable):
	var spin := SpinBox.new()
	spin.min_value = lo
	spin.max_value = hi
	spin.step = step
	spin.value = value
	spin.size_flags_horizontal = SIZE_EXPAND_FILL
	spin.value_changed.connect(callback)
	_field(title).add_child(spin)

func _property(n:Node,title:String,key:StringName,lo:float,hi:float,step:=.05):
	_number(title,n.get(key),lo,hi,step,func(value:float):
		if _host.selected==n:
			_host.change(key,int(value) if typeof(n.get(key))==TYPE_INT else value,title,true))

func _choice(title:String,labels:Array,value:int,callback:Callable):
	var opt := OptionButton.new()
	opt.fit_to_longest_item = false
	opt.size_flags_horizontal = SIZE_EXPAND_FILL
	for label in labels: opt.add_item(label)
	opt.select(value)
	opt.item_selected.connect(callback)
	_field(title).add_child(opt)

func _mesh(n:Node,title:String,key:StringName):
	var picker := EditorResourcePicker.new()
	picker.base_type = "Mesh"
	picker.edited_resource = n.get(key)
	picker.size_flags_horizontal = SIZE_EXPAND_FILL
	picker.resource_changed.connect(func(mesh:Resource):
		if _host.selected==n:_host.change(key,mesh,title))
	picker.resource_selected.connect(func(mesh:Resource,_inspect:bool):
		EditorInterface.edit_resource(mesh))
	_field(title).add_child(picker)

func setup(host:EditorPlugin):
	_host = host
	_scale = EditorInterface.get_editor_scale()
	_size_setup()
	var head := _row(_body)
	_status = _label(head,"",true)
	_status.modulate = Color("89dcbd")
	_button(head,"新建示例",_host.new_example,"New")
	var actions := _row(_body)
	_button(actions,"重建",_host.rebuild,"Reload")
	_button(actions,"保存",_host.save,"Save")
	_button(actions,"运行",EditorInterface.play_current_scene,"PlayScene")
	_body.add_child(HSeparator.new())
	var line := _row(_body)
	for i in Scene.TYPES.size():
		if i==3:line=_row(_body)
		var b := _button(line,Scene.TYPES[i],_host.start.bind(i))
		b.toggle_mode = true
		_tools.append(b)
	_stop = _button(line,"退出",_host.cancel)
	_tip = _label(_body,"",true)
	_finish = _button(_body,"完成绘制   ↵",_host.finish)
	_message = _label(_body,"",true)
	_message.modulate = Color("edc585")
	_message.hide()
	_body.add_child(HSeparator.new())
	_list = OptionButton.new()
	_list.fit_to_longest_item = false
	_list.item_selected.connect(_select)
	_body.add_child(_list)
	_form = VBoxContainer.new()
	_body.add_child(_form)
	set_tool(_host.IDLE)
	sync()

func _size_setup():
	size_flags_vertical = SIZE_EXPAND_FILL
	horizontal_scroll_mode = SCROLL_MODE_DISABLED
	_body = VBoxContainer.new()
	_body.size_flags_horizontal = SIZE_EXPAND_FILL
	_body.add_theme_constant_override("separation",roundi(7.*_scale))
	add_child(_body)

func _select(index:int):
	var id:int = _list.get_item_metadata(index)
	if is_instance_id_valid(id):
		_host.select(instance_from_id(id))

func set_tool(mode:int):
	_message.hide()
	for i in _tools.size():_tools[i].set_pressed_no_signal(i==mode)
	_stop.disabled = mode==_host.IDLE
	_finish.visible = mode in [Kind.ROAD,Kind.PLAZA,Kind.RAIL]
	match mode:
		Kind.PLOT:_tip.text = "在地面点选两个对角。Shift 吸附整米，Esc 退出。"
		Kind.PROP:_tip.text = "单击地面放置路灯，可替换模型。Esc 退出。"
		_host.EDIT:_tip.text = "Shift 加减选点或段，空白拖框选点，Ctrl 框选整段。拖动选区时 Ctrl 吸附，Esc 退出。"
		_host.IDLE:_tip.text = "选择工具后在 3D 视口绘制，或选中已有对象调整参数。"
		_:_tip.text = "左键加点，Shift 吸附整米。退格回退，右键完成，Esc 取消。"

func tell(message:String):
	_message.text = message
	_message.show()

func _process(delta:float):
	if not is_visible_in_tree() or not is_instance_valid(_host):return
	_clock -= delta
	if _clock>0:return
	_clock = .35
	var root:Node3D = _host.edited_root()
	var total := 0
	var count := 0
	var issue := ""
	if root:
		for n in root.get_children():
			if n is Scatter:
				count += 1
				total += n.count()
				if not n.issue.is_empty():issue = String(n.name)+" · "+n.issue
	if not ClassDB.class_exists(&"EFPCGCore"):issue = "EFPCGCore 未加载"
	_status.text = issue if not issue.is_empty() else ("%d 区 · %d 件"%[count,total] if count else "PCG · 原生")
	_status.modulate = Color("edc585") if not issue.is_empty() else Color("89dcbd")

func sync():
	_list.clear()
	for child in _form.get_children():
		_form.remove_child(child)
		child.queue_free()
	var root:Node3D = _host.edited_root()
	_list.add_item("选取场景对象…" if root else "请先打开 3D 场景")
	_list.set_item_disabled(0,true)
	_list.select(0)
	if not root:return
	for n in root.get_children():
		if not _host.editable(n):continue
		var i := _list.item_count
		_list.add_item("%s · %s"%[Scene.TYPES[Scene.kind(n)],n.name])
		_list.set_item_metadata(i,n.get_instance_id())
		if n==_host.selected:_list.select(i)
	var current:Node3D = _host.selected
	if not _host.editable(current):return
	if current is Surface:_path(current)
	elif current is Scatter:_plot(current)
	else:
		_mesh(current,"物件模型",&"mesh")
		_label(_form,"散布实例按这个模型的包围盒避让。",true)
	_form.add_child(HSeparator.new())
	_button(_form,"移除选中对象",_host.delete_selected,"Remove")

func _path(n:Surface):
	if n is Scene.Rail:
		_choice("样式",Scene.Rail.STYLES,n.rail_style,func(i):_host.change(&"rail_style",i,"样式"))
		_property(n,"护栏高度",&"fence_height",.7,4.,.01)
		_property(n,"立柱间隔",&"post_spacing",.65,6.)
	else:
		_choice("铺装",["混凝土","方砖","小块路砖","砂砾土路","沥青"],n.finish,
			func(i):_host.change(&"finish",i,"铺装"))
		if not n.is_plaza:
			_property(n,"道路宽度",&"width",.25,24.,.01)
			_choice("标线",["无","白边线","黄虚线","边线与虚线"],n.markings,
				func(i):_host.change(&"markings",i,"标线"))
			_choice("路口材质",["自动","硬接缝","接缝羽化","旧版渐变"],n.junction_mode,
				func(i):_host.change(&"junction_mode",i,"路口材质"))
			_property(n,"衔接范围 (m)",&"junction_reach",-1.,6.)
			_property(n,"圆角半径 (m)",&"junction_radius",-1.,6.)
			_property(n,"转角切线",&"junction_tension",.1,1.5,.01)
			_property(n,"接缝退让 (m)",&"junction_offset",-6.,6.,.01)
			_property(n,"接缝角度 (°)",&"junction_angle",-75.,75.,.5)
			for axis in 2:
				_number(["左切线 (m)","右切线 (m)"][axis],n.junction_tangents[axis],-6.,6.,.01,func(v):
					if _host.selected==n:
						var handles:=n.junction_tangents
						handles[axis]=v
						_host.change(&"junction_tangents",handles,"接缝切线",true))
			_property(n,"沥青高差 (m)",&"junction_lip",0.,.045,.001)
			_property(n,"碎边与积灰",&"junction_wear",0.,1.5,.05)
			_property(n,"羽化宽度 (m)",&"junction_blend",0.,6.,.01)
			_label(_form,"范围与半径填 -1 继承路网。水泥路接沥青默认硬接缝，接缝参数在支路调整。",true)
	if not n is Scene.Rail and n.finish!=3:
		_property(n,"结构厚度 (m)",&"thickness",n.course_height()+.025,5.,.001)
	_property(n,"表面抬高",&"surface_offset",-2.,6.,.005)
	if not n.curve or n.curve.point_count<2:return
	_form.add_child(HSeparator.new())
	var line := _row(_form)
	_button(line,"拖动控制点",_host.start.bind(_host.EDIT))
	_button(line,"平滑",_host.smooth)
	line = _row(_form)
	_button(line,"全选点",_host.pick_all.bind(false))
	_button(line,"全选段",_host.pick_all.bind(true))
	_label(line,"%d 点 · %d 段"%[_host.batch.points.size(),_host.batch.spans.size()])
	var index:int = _host.point
	_number("控制点",index+1,1,n.curve.point_count,1,func(value):_host.set_index(int(value)-1))
	for axis in 3:
		var p := n.curve.get_point_position(index)
		_number(["局部 X","局部 Y","局部 Z"][axis],p[axis],-100000.,100000.,.01,func(v):
			if _host.selected==n and index==_host.point:
				var position3d := n.curve.get_point_position(index)
				position3d[axis] = v
				_host.move_point(position3d))
	line = _row(_form)
	_button(line,"选区后插点",_host.insert_point)
	var remove := _button(line,"删除选中点",_host.remove_point)
	remove.disabled = n.curve.point_count<=(3 if n.curve.closed else 2)

func _plot(n:Scatter):
	for axis in 2:
		_number(["区域宽度","区域深度"][axis],n.extent[axis],.25,10000.,.05,func(v):
			var span := n.extent
			span[axis] = v
			_host.change(&"extent",span,"区域大小",true))
	_property(n,"种子",&"seed_value",-2147483648,2147483647,1.)
	_property(n,"密度",&"density",0.,1.,.01)
	_property(n,"网格间距",&"spacing",.1,30.)
	_property(n,"避让距离",&"clearance",0.,20.)
	_property(n,"缩放",&"scale_factor",.05,8.)
	if not n.prototype:
		_choice("内建物种",Scene.Shapes.LABELS,n.species,func(i):_host.change(&"species",i,"内建物种"))
	_mesh(n,"自定模型",&"prototype")
	_label(_form,"移动区域节点可调整中心。自定模型优先，清空后恢复内建物种。",true)
