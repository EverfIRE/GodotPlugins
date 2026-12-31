@tool
extends RefCounted
## Use the same resource, parameters and rendering path as the authored widget.
const S:=preload("skin.gd")
const Surface:=preload("../runtime/surface.gd")
const SAMPLE:="res://addons/ef_ui/runtime/accent.gdshader"
const NAMES:={"tint":"主色","depth":"暗部","strength":"强度 %","radius":"圆角 px","width":"边宽 px","speed":"每秒周期"}
const SAMPLE_NAMES:={"accent":"高光颜色","strength":"混合强度","speed":"每秒周期","bands":"光带数量","animate":"动态播放"}
var host
var root:VBoxContainer
var menu:Button
var reset:Button
var sample:Button
var project:VBoxContainer
var file:Button
var placement:Button
var controls:VBoxContainer
var fields:={}
var _surface:={}
var _editable:=false
var _id:=""
var _page:=""
var _recipe:=""
var _program:Shader

func _init(owner,parent:Control):
	host=owner
	root=S.col(parent,5)
	var header:=S.row(root,4)
	S.cut(S.label(header,"组件样式",13,S.INK,true))
	reset=S.btn(header,"还原","repeat",_choose.bind(""),"移除样式，保留基础外观与交互","quiet",S.SUB,26)
	menu=S.btn(root,"原始样式","down",_menu,"可选静态、动态和项目内 Shader，支持拖入 .gdshader","outline",S.SUB,31)
	menu.set_drag_forwarding(Callable(),_can_drop,_drop)
	sample=S.btn(root,"预览  ·  按住看原样","",Callable(),"对比预览，不修改组件","ink",S.INK,34)
	sample.add_theme_stylebox_override("normal",S.box(S.CARD,6,S.EDGE))
	sample.button_down.connect(func():Surface.apply(sample,{}))
	sample.button_up.connect(func():Surface.apply(sample,_surface))
	project=S.col(root,5)
	file=S.btn(project,"选择项目 Shader","library",_browse,"仅接受项目内的 canvas_item 着色器","outline",S.SUB,30)
	file.clip_text=true
	file.set_drag_forwarding(Callable(),_can_drop,_drop)
	placement=S.btn(project,"","down",_placement,"透明容器可选叠加在前方或后方","outline",S.SUB,30)
	controls=S.col(root,4)

func _active()->bool:
	return _editable and not host._restoring and _page==host.doc.screen and _id==host.doc.selected

func _write(data:Dictionary,key:="")->void:
	if not _active():return
	if not Surface.valid(data):
		host._notify("请检查样式参数和项目中的 Shader 资源",S.GOLD)
		return
	host._property({"surface":data},key)

func _menu()->void:
	host.ui.choices(menu,Surface.MODES,_choose,_surface.get("mode",""))

func _choose(mode:String)->void:
	if mode==_surface.get("mode",""):return
	if mode=="":
		_write({})
	elif mode=="shader":
		_select_file(SAMPLE)
	else:
		var next:={"mode":mode}
		for key in Surface.DEFAULTS:
			if _surface.has(key):next[key]=_surface[key]
		_write(next)

func _placement()->void:
	host.ui.choices(placement,Surface.TARGETS,func(key):
		var next:=_surface.duplicate()
		next.placement=key
		_write(next),_surface.get("placement","content"))

func _browse()->void:
	if not _active():return
	var dialog:=FileDialog.new()
	dialog.access=FileDialog.ACCESS_RESOURCES
	dialog.file_mode=FileDialog.FILE_MODE_OPEN_FILE
	dialog.filters=PackedStringArray(["*.gdshader ; CanvasItem Shader"])
	dialog.current_path=_surface.get("path",SAMPLE)
	var target:=_page+"/"+_id
	host.add_child(dialog)
	dialog.file_selected.connect(func(path):
		dialog.queue_free()
		if target==_page+"/"+_id:_select_file(path))
	dialog.canceled.connect(dialog.queue_free)
	dialog.popup_centered_clamped(Vector2i(740,520))

func _can_drop(_pt:Vector2,value:Variant)->bool:
	return _active() and value is Dictionary and value.get("type")=="files" and value.files.size()==1 and value.files[0].ends_with(".gdshader")

func _drop(pt:Vector2,value:Variant)->void:
	if _can_drop(pt,value):_select_file(value.files[0])

func _select_file(path:String)->void:
	if not Surface.project_shader(path):
		host._notify("请选择项目内已导入的 canvas_item 着色器（.gdshader）",S.GOLD)
		return
	if _surface.get("path","")==path:return
	_write({"mode":"shader","path":path,"placement":_surface.get("placement","content")})

func _value(key:String)->Variant:
	var entry:Dictionary=fields[key]
	var values:Dictionary=_surface.get("params",{}) if _program else _surface
	return values.get(key,entry.base)

func _change(value:Variant,key:String)->void:
	if not _active() or not fields.has(key):return
	var next:=_surface.duplicate(true)
	var values:=next
	if _program:values=next.get_or_add("params",{})
	if value==null or value==fields[key].base:values.erase(key)
	else:values[key]=value
	if _program and values.is_empty():next.erase("params")
	_write(next,"surface_color_"+key if fields[key].type==TYPE_COLOR else "")

func _picked(c:Color,key:String)->void:
	_change(c.to_html(true),key)

func _toggle(key:String)->void:
	_change(_value(key)!=true,key)

func _format(value:Variant)->String:
	return S.dec(value,6) if value!=null else ""

func _number(key:String)->void:
	if not _active() or not fields.has(key):return
	var entry:Dictionary=fields[key]
	var field:LineEdit=entry.field
	var text:=field.text.strip_edges()
	var old:Variant=_value(key)
	if text==_format(old):return
	if S.valid_number(text):
		var x:=clampf(text.to_float(),entry.limits.x,entry.limits.y)
		if entry.type==TYPE_INT:x=roundf(x)
		if old==null or not is_equal_approx(x,old):
			_change(x,key)
			return
	field.text=_format(old)

func _field(key:String,label:String,base:Variant,kind:int,limits:=Vector2.ZERO)->void:
	var row:=S.row(controls,4)
	var caption:=S.cut(S.label(row,label,12,S.SUB))
	var entry:={"type":kind,"base":base,"limits":limits}
	fields[key]=entry
	var c:Control
	match kind:
		TYPE_BOOL:
			c=S.btn(row,"开","",_toggle.bind(key),"切换开关","outline",S.ACCENT,28)
		TYPE_COLOR:
			var picker:=ColorPickerButton.new()
			picker.edit_alpha=true
			row.add_child(picker)
			picker.color_changed.connect(_picked.bind(key))
			c=picker
		_:
			var input:=S.entry(row,"","默认",true)
			input.alignment=HORIZONTAL_ALIGNMENT_RIGHT
			input.text_submitted.connect(func(_s):input.release_focus())
			input.focus_exited.connect(_number.bind(key))
			c=input
	c.custom_minimum_size=Vector2(78,27)
	c.size_flags_horizontal=Control.SIZE_SHRINK_END
	c.tooltip_text=key if _program else label
	if kind in [TYPE_INT,TYPE_FLOAT]:c.tooltip_text+="  ·  %s 到 %s"%[limits.x,limits.y]
	entry.field=c
	entry.reset=S.btn(row,"","repeat",_change.bind(null,key),"恢复该参数的默认值","quiet",S.SUB,24)
	caption.tooltip_text=c.tooltip_text
	caption.mouse_filter=Control.MOUSE_FILTER_PASS

func _build(mode:String)->void:
	_recipe=mode+_surface.get("path","")
	fields.clear()
	S.clear(controls)
	_program=null
	if mode=="":return
	if mode=="shader":
		_program=Surface.project_shader(_surface.path)
		if not _program:return
		var specs:=Surface.parameters(_program)
		if specs.is_empty():S.note(controls,"此着色器没有可调的颜色、数值或开关。",S.SUB,12)
		for key in specs:
			var desc:Dictionary=specs[key]
			var value:Variant=RenderingServer.shader_get_parameter_default(_program.get_rid(),key)
			if value is Color:value=value.to_html(true)
			var label:String=SAMPLE_NAMES.get(key,key) if _surface.path==SAMPLE else key
			_field(key,label,value,desc.type,desc.limits)
		return
	var keys:=["tint","strength"]
	if mode=="duotone":keys.insert(1,"depth")
	else:
		if mode in Surface.DYNAMIC:keys.append("speed")
		keys.append_array(["width","radius"])
	for key in keys:
		var limits:Array=Surface.BOUNDS.get(key,[0,0])
		_field(key,NAMES[key],Surface.DEFAULTS[key],TYPE_FLOAT if Surface.BOUNDS.has(key) else TYPE_COLOR,Vector2(limits[0],limits[1]))

func refresh(row:Dictionary,editable:bool)->void:
	_page=host.doc.screen
	_id=host.doc.selected
	_editable=editable
	root.visible=_id!=""
	_surface=row.get("surface",{})
	var mode:String=_surface.get("mode","")
	menu.text=Surface.MODES[mode]
	menu.disabled=not editable
	reset.disabled=not editable or mode==""
	sample.visible=mode!=""
	Surface.apply(sample,_surface)
	project.visible=mode=="shader"
	if project.visible:
		file.disabled=not editable
		file.text=_surface.path.get_file()
		file.tooltip_text=_surface.path+"\n选择或拖入项目中的 .gdshader 文件"
		placement.text=Surface.TARGETS[_surface.get("placement","content")]
		placement.disabled=not editable
	if _recipe!=mode+_surface.get("path",""):_build(mode)
	controls.visible=mode!=""
	var properties:Dictionary=_surface.get("params",{}) if _program else _surface
	for key in fields:
		var entry:Dictionary=fields[key]
		var field:Control=entry.field
		var value:Variant=_value(key)
		entry.reset.disabled=not editable or not properties.has(key)
		if field is LineEdit:
			field.editable=editable
			if not field.has_focus():field.text=_format(value)
		else:
			field.disabled=not editable
			if entry.type==TYPE_COLOR:field.color=Color(value) if value!=null else Color.WHITE
			else:host._toggle_style(field,value==true,"check")
			if entry.type==TYPE_BOOL:field.text="开" if value else "关"
