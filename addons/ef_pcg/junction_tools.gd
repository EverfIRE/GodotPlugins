@tool
extends RefCounted
## Host adapter. State lives on the road, not in the transient network cache.
var p:EditorPlugin
var scope:OptionButton
var mode:OptionButton
var offset:SpinBox
var angle:SpinBox
var left:SpinBox
var right:SpinBox
var radius:SpinBox
var tension:SpinBox
var slab:VBoxContainer
var depth:SpinBox
var section_note:Label
var lip:SpinBox
var wear:SpinBox
var note:Label

func build(host:EditorPlugin) -> void:
	p=host
	slab=p._section()
	p.box=slab
	depth=p._spin("路面结构厚度 cm",2.5,500.,16.,.1)
	section_note=p.desk.label(p.box,"",true)
	p._buttons([["应用结构厚度",apply_depth]])
	p.box=p.desk.section("junction","路口与材质接缝","Curve3D")
	p.joins=p._section()
	p.box=p.joins
	p.reach=p._spin("路口延伸 m",-1.,6.,-1.,.05)
	radius=p._spin("圆角半径 m",-1.,6.,-1.,.05)
	tension=p._spin("圆角切线",.1,1.5,1.,.05)
	p.desk.label(p.box,"延伸与圆角作用于整条路，−1 继承路网。",true)
	scope=p._options("材质范围",["整路默认","仅起点侧","仅终点侧"])
	scope.item_selected.connect(func(_i):sync(p._active_surface(),false))
	mode=p._options("材质衔接",["自动","硬接缝","接缝羽化","旧版渐变"])
	offset=p._spin("退让 m",-6.,6.,0.,.01)
	angle=p._spin("角度 °",-75.,75.,0.,.5)
	left=p._spin("左切线 m",-6.,6.,0.,.01)
	right=p._spin("右切线 m",-6.,6.,0.,.01)
	lip=p._spin("沥青高差 cm",0.,4.5,2.2,.1)
	wear=p._spin("碎边与积灰",0.,1.5,1.,.05)
	p.blend=p._spin("羽化长度 m",0.,6.,.9,.01)
	p._buttons([["应用路口衔接",apply],["恢复继承",reset]])
	note=p.desk.label(p.box,"",true)
	p.desk.label(p.box,"水泥接沥青时，自动和硬接缝启用高差与碎边。正退让向支路内收，起点与终点可分别调整。",true)

func apply_depth() -> void:
	var n:Path3D=p._active_surface()
	if not n or n.finish==3:return
	if depth.get_line_edit().has_focus():depth.apply()
	p._surface_values({"thickness":depth.value*.01},"调整路面结构厚度")

func sync(n:Path3D,changed:bool) -> void:
	slab.visible=n!=null and n.finish!=3
	if slab.visible:
		depth.min_value=(n.course_height()+.025)*100.
		depth.set_value_no_signal(n.body_depth()*100.)
		section_note.text="面层高出基层 %.1f cm。结构厚度向下延伸，不改变控制点标高。"%(n.course_height()*100.)
	if not n or n.is_plaza:return
	if changed:scope.select(0)
	p.reach.set_value_no_signal(n.junction_reach)
	radius.set_value_no_signal(n.junction_radius)
	tension.set_value_no_signal(n.junction_tension)
	var data:Dictionary=n.junction_ends.get(scope.selected-1,{})
	mode.select(data.get("mode",n.junction_mode))
	offset.set_value_no_signal(data.get("offset",n.junction_offset))
	angle.set_value_no_signal(data.get("angle",n.junction_angle))
	var controls:Vector2=data.get("tangents",n.junction_tangents)
	left.set_value_no_signal(controls.x)
	right.set_value_no_signal(controls.y)
	lip.set_value_no_signal(data.get("lip",n.junction_lip)*100.)
	wear.set_value_no_signal(data.get("wear",n.junction_wear))
	p.blend.set_value_no_signal(data.get("blend",n.junction_blend))
	note.text="端部覆盖 · 起点 %s，终点 %s"%["已设" if n.junction_ends.has(0) else "继承","已设" if n.junction_ends.has(1) else "继承"]

func apply() -> void:
	var n:Path3D=p._active_surface()
	if not n:return
	for field in [p.reach,radius,tension,offset,angle,left,right,lip,wear,p.blend]:
		if field.get_line_edit().has_focus():field.apply()
	var values:={"junction_reach":p.reach.value,"junction_radius":radius.value,"junction_tension":tension.value}
	var params:={"mode":mode.selected,"angle":angle.value,"offset":offset.value,"tangents":Vector2(left.value,right.value),"blend":p.blend.value,"lip":lip.value*.01,"wear":wear.value}
	if scope.selected==0:
		for key in params:values["junction_"+key]=params[key]
	else:
		var ends:Dictionary=n.junction_ends.duplicate(true)
		ends[scope.selected-1]=params
		values.junction_ends=ends
	p._surface_values(values,"调整路口衔接")

func reset() -> void:
	var n:Path3D=p._active_surface()
	if not n:return
	if scope.selected==0:
		p._surface_values({"junction_reach":-1.,"junction_radius":-1.,"junction_tension":1.,
			"junction_mode":0,"junction_offset":0.,"junction_angle":0.,"junction_tangents":Vector2.ZERO,"junction_blend":.9,"junction_lip":.022,"junction_wear":1.},"恢复路网默认")
	else:
		var ends:Dictionary=n.junction_ends.duplicate(true)
		ends.erase(scope.selected-1)
		p._surface_values({"junction_ends":ends},"恢复端部继承")
