@tool
extends RefCounted
## The inspector owns only transient presentation state. Each style edit
## replaces one dictionary, so presets and independent edges undo atomically.
const S:=preload("skin.gd")
const K:=preload("../runtime/widgets.gd")
const SURFACES:={
	"深海":{"blend":"linear","end_color":"23689d","angle":32.,"corners":[10.,10.,10.,10.]},
	"微光":{"blend":"radial","end_color":"36536d","edges":[1.,1.,1.,1.]},
	"切角":{"blend":"linear","end_color":"11746a","angle":90.,"corners":[14.,2.,14.,2.],"edges":[0.,0.,0.,2.]}
}
const FONTS:={
	"标题":{"weight":10.,"tracking":2.},
	"正文":{"tracking":1.,"weight":2.},
	"宽排":{"tracking":5.,"weight":4.}
}
const SHADOW_KEYS:=["text_shade","text_x","text_y","soften"]
var host
var root:VBoxContainer
var details:VBoxContainer
var open:Button
var reset:Button
var surface:VBoxContainer
var words:VBoxContainer
var labels:VBoxContainer
var pills:=[]
var mode:Button
var shade_row:HBoxContainer
var shade_edit:VBoxContainer
var fade:HBoxContainer
var wrap:Button
var text_shadow:Button
var text_effect:VBoxContainer
var switches:={}
var swatches:={}
var fields:={}
var _id:=""
var _kind:=""
var _editable:=false
var _paint:={}
var _expanded:=false

func _init(owner,parent:Control):
	host=owner
	root=S.col(parent,6)
	# Keep duplicate/delete actions at the bottom of the existing inspector.
	if parent.get_child_count()>1:parent.move_child(root,parent.get_child_count()-2)
	var title:=S.row(root,4)
	open=S.btn(title,"高级外观","right",_fold,"设置渐变、独立圆角、阴影和排版","ink",S.ACCENT,29)
	open.alignment=HORIZONTAL_ALIGNMENT_LEFT
	S.fill(open)
	reset=S.btn(title,"","repeat",_clear,"清除高级外观，保留基础色和尺寸","quiet",S.SUB,27)
	details=S.col(root,7)
	var presets:=S.row(details,4)
	for i in 3:
		var pill:=S.btn(presets,"预设","",_preset.bind(i),"","outline",S.SUB,28)
		S.fill(pill)
		pills.append(pill)
	surface=S.col(details,6)
	var line:=S.row(surface,5)
	mode=S.btn(line,"纯色","down",_blend,"从当前底色过渡到终点色","outline",S.SUB,30)
	S.fill(mode)
	_number(line,"surface_alpha","填充 %")
	fade=S.row(surface,5)
	_color(fade,"end_color","终点色")
	_number(fade,"angle","方向 °")
	for key in ["corners","edges"]:
		var toggle:=S.btn(surface,"独立设置","",_toggle_quad.bind(key),"关闭后重新使用基础外观中的统一值","ink",S.ACCENT,27)
		toggle.alignment=HORIZONTAL_ALIGNMENT_LEFT
		var group:=S.col(surface,4)
		switches[key]=[toggle,group]
		var corners:=["左上","右上","左下","右下"]
		var edges:=["左","上","右","下"]
		for pair in [[0,1],[3,2] if key=="corners" else [2,3]]:
			var row:=S.row(group,5)
			for idx in pair:_number(row,key,corners[idx] if key=="corners" else edges[idx],idx)
	shade_row=S.row(surface,5)
	_color(shade_row,"shade","阴影色")
	S.cut(S.label(shade_row,"偏移量 · px",11,S.FAINT))
	shade_edit=S.col(surface,5)
	var offsets:=S.row(shade_edit,5)
	_number(offsets,"shade_x","偏移 X")
	_number(offsets,"shade_y","偏移 Y")
	words=S.col(details,6)
	var font:=S.row(words,5)
	_number(font,"tracking","字距")
	_number(font,"weight","加粗 %")
	labels=S.col(words,5)
	var lines:=S.row(labels,5)
	wrap=S.btn(lines,"自动换行","",_toggle_wrap,"在控件宽度内按词或字符换行","ink",S.ACCENT,27)
	_number(lines,"leading","行距")
	text_shadow=S.btn(labels,"文字投影","",_toggle_shadow,"给文字添加独立阴影","ink",S.ACCENT,27)
	text_shadow.alignment=HORIZONTAL_ALIGNMENT_LEFT
	text_effect=S.col(labels,5)
	var shade:=S.row(text_effect,5)
	_color(shade,"text_shade","阴影色")
	_number(shade,"soften","扩张")
	var shift:=S.row(text_effect,5)
	_number(shift,"text_x","偏移 X")
	_number(shift,"text_y","偏移 Y")

func _fold()->void:
	_expanded=not _expanded
	refresh(host.doc.entry,_editable)

func _header()->void:
	details.visible=_expanded
	open.icon=S.ic("down" if _expanded else "right",S.ACCENT,15)
	open.text="高级外观" if _paint.is_empty() else "高级外观 · 已设置"
	reset.disabled=not _editable or _paint.is_empty()

func _color(row:Control,key:String,caption:String)->void:
	S.label(row,caption,12,S.SUB)
	var swatch:=ColorPickerButton.new()
	swatch.custom_minimum_size=Vector2(36,27)
	swatch.edit_alpha=true
	swatch.tooltip_text=caption+"与透明度"
	swatch.color_changed.connect(_picked.bind(key))
	row.add_child(swatch)
	swatches[key]=swatch

func _number(row:Control,key:String,caption:String,index:=-1)->void:
	var frame:=S.panel(row,S.BG,5,1,5,S.EDGE)
	S.fill(frame)
	var line:=S.row(frame,2)
	S.label(line,caption,12,S.SUB)
	var input:=S.entry(line,"","",true)
	input.alignment=HORIZONTAL_ALIGNMENT_RIGHT
	input.custom_minimum_size=Vector2(24,27)
	input.add_theme_stylebox_override("normal",S.box(S.CLEAR,2,S.CLEAR,2,0))
	input.add_theme_stylebox_override("focus",S.box(S.CLEAR,2,S.ACCENT,2,0))
	var limits:Array=K.PAINT_BOUNDS.get(key,[0,100 if key=="corners" else 32])
	input.tooltip_text="%s · %d 到 %d"%[caption,limits[0],limits[1]]
	var name:=key+str(index) if index>=0 else key
	fields[name]=[input,limits,key,index,frame]
	input.text_submitted.connect(func(_text):input.release_focus())
	input.focus_exited.connect(_commit.bind(name))

func _active()->bool:
	return _editable and not host._restoring and host.doc.selected==_id

func _clear()->void:
	if _active():host._property({"paint":{}})

func _write(paint:Dictionary,edit_key:="")->void:
	if not _active() or not K.valid_paint(paint):return
	host._property({"paint":paint},edit_key)

func _preset(index:int)->void:
	var presets:=SURFACES if surface.visible else FONTS
	var paint:=_paint.duplicate(true)
	if surface.visible:
		for key in ["blend","angle","corners","edges","end_color"]:paint.erase(key)
	paint.merge(presets.values()[index].duplicate(true),true)
	_write(paint)

func _blend()->void:
	host.ui.choices(mode,K.BLENDS,_choose_mode,_paint.get("blend","solid"))

func _choose_mode(key:String)->void:
	var paint:=_paint.duplicate(true)
	if key=="solid":
		for field in ["blend","angle","end_color"]:paint.erase(field)
	else:paint.blend=key
	_write(paint)

func _toggle_quad(key:String)->void:
	var paint:=_paint.duplicate(true)
	if paint.has(key):paint.erase(key)
	else:
		var button:=_kind=="button"
		var n:=float(host.doc.entry.get("rounding",6 if button else 8) if key=="corners" else host.doc.entry.get("line",1 if button else 0))
		paint[key]=[n,n,n,n]
	_write(paint)

func _toggle_wrap()->void:
	var paint:=_paint.duplicate(true)
	if paint.get("wrap",false):paint.erase("wrap")
	else:paint.wrap=true
	_write(paint)

func _toggle_shadow()->void:
	var paint:=_paint.duplicate(true)
	if paint.has("text_shade"):
		for key in SHADOW_KEYS:paint.erase(key)
	else:paint.text_shade="06101ad9"
	_write(paint)

func _picked(c:Color,key:String)->void:
	var paint:=_paint.duplicate(true)
	paint[key]=c.to_html(true)
	_write(paint,"paint_color_"+key)

func _commit(name:String)->void:
	if not _active():return
	var item:Array=fields[name]
	var input:LineEdit=item[0]
	var key:String=item[2]
	var index:int=item[3]
	if index>=0 and not _paint.has(key):return
	var old:=_value(key,index,host.doc.entry)
	if not input.text.strip_edges().is_valid_int():
		input.text=str(old)
		return
	var limits:Array=item[1]
	var n:=clampi(input.text.to_int(),limits[0],limits[1])
	input.text=str(n)
	if old==n:return
	var paint:=_paint.duplicate(true)
	if index>=0:paint[key][index]=float(n)
	else:paint[key]=float(n)
	_write(paint)

func _value(key:String,index:int,row:Dictionary)->int:
	if index>=0:return int(_paint[key][index]) if _paint.has(key) else 0
	var defaults:={"angle":90,"surface_alpha":100,"shade_y":roundi(row.get("shadow",0.)*.35),"text_x":1,"text_y":2,"leading":2}
	return int(_paint.get(key,defaults.get(key,0)))

func refresh(row:Dictionary,editable:bool)->void:
	_id=host.doc.selected
	_kind=row.get("kind","")
	_editable=editable
	root.visible=_kind in ["panel","button","label","check","input"]
	if not root.visible:return
	_paint=row.get("paint",{})
	_header()
	if not _expanded:return
	surface.visible=_kind in ["panel","button"]
	words.visible=_kind!="panel"
	labels.visible=_kind=="label"
	var names:=SURFACES.keys() if surface.visible else FONTS.keys()
	for i in pills.size():
		pills[i].text=names[i]
		pills[i].tooltip_text="套用“"+names[i]+"”样式，可撤销"
		pills[i].disabled=not editable
	mode.disabled=not editable
	var blend:String=_paint.get("blend","solid")
	mode.text=K.BLENDS[blend]
	fade.visible=blend!="solid"
	fields.angle[4].visible=blend=="linear"
	for key in switches:
		var enabled:=_paint.has(key)
		var b:Button=switches[key][0]
		b.text="独立圆角" if key=="corners" else "独立边宽"
		b.disabled=not editable
		switches[key][1].visible=enabled
		host._toggle_style(b,enabled,"check" if enabled else "plus")
	shade_row.visible=row.get("shadow",0)>0
	shade_edit.visible=shade_row.visible
	text_effect.visible=_paint.has("text_shade")
	for b in [wrap,text_shadow]:b.disabled=not editable
	host._toggle_style(wrap,_paint.get("wrap",false),"check")
	host._toggle_style(text_shadow,text_effect.visible,"check" if text_effect.visible else "plus")
	var colors:={"end_color":"377f8d","shade":"060a15a0","text_shade":"06101ad9"}
	for key in swatches:
		swatches[key].disabled=not editable
		swatches[key].color=Color(_paint.get(key,colors[key]))
	for item in fields.values():
		var input:LineEdit=item[0]
		input.editable=editable
		if not input.has_focus():input.text=str(_value(item[2],item[3],row))
