@tool
extends RefCounted
## Small native Control factories shared by the preview and exported UI.
const STATES:={"normal":"fill","hover":"hover_fill","pressed":"down_fill"}
const COLORS:={"fill":"1b3037","hover_fill":"25505a","down_fill":"1b4048"}
const PANEL:="14282e"

# All visual overrides are data. Layouts cannot supply shader source or script paths.
const PAINT_BOUNDS:={
	"angle":[-360,360],"surface_alpha":[0,100],"shade_x":[-100,100],"shade_y":[-100,100],
	"tracking":[-4,36],"leading":[-8,60],"weight":[-10,35],"text_x":[-32,32],"text_y":[-32,32],"soften":[0,12]
}
const BLENDS:={"solid":"纯色","linear":"线性渐变","radial":"径向渐变"}
static var _ramp_shader:Shader

static func _whole(n:Variant,low:int,high:int)->bool:
	return typeof(n) in [TYPE_INT,TYPE_FLOAT] and is_finite(n) and n>=low and n<=high and roundf(n)==n

static func valid_paint(data:Variant)->bool:
	if not data is Dictionary:return false
	for key in data:
		var value:Variant=data[key]
		if PAINT_BOUNDS.has(key):
			var bounds:Array=PAINT_BOUNDS[key]
			if not _whole(value,bounds[0],bounds[1]):return false
		elif key in ["corners","edges"]:
			if not value is Array or value.size()!=4:return false
			for n in value:
				if not _whole(n,0,100 if key=="corners" else 32):return false
		elif key in ["end_color","shade","text_shade"]:
			if not value is String or value.length() not in [6,8] or not Color.html_is_valid(value):return false
		elif key=="blend":
			if not BLENDS.has(value):return false
		elif key=="wrap":
			if not value is bool:return false
		else:return false
	return true

# The fill alone uses a shader. Borders, shadows, icons and text remain native.
# No per-frame handlers or texture generation are needed for gradients.
static func _shader()->Shader:
	if not _ramp_shader:
		_ramp_shader=Shader.new()
		_ramp_shader.code="""
shader_type canvas_item;
uniform vec2 pixels;
uniform vec4 radii;
uniform vec4 start_color : source_color;
uniform vec4 end_color : source_color;
uniform vec2 direction;
uniform bool radial;
void fragment() {
	vec2 p=(UV-0.5)*pixels;
	// Evaluate corners individually. One radius can span past the midpoint.
	vec4 edge=vec4(UV,1.0-UV)*pixels.xyxy;
	vec4 r=max(radii,vec4(0.1));
	vec4 dx=max(r-edge.xzzx,vec4(0.0));
	vec4 dy=max(r-edge.yyww,vec4(0.0));
	vec4 dist=dx*dx+dy*dy-r*r;
	vec4 coverage=clamp(0.5-dist/max(fwidth(dist),vec4(0.001)),vec4(0.0),vec4(1.0));
	float mask=min(min(coverage.x,coverage.y),min(coverage.z,coverage.w));
	float t=radial ? length(UV*2.0-1.0) : 0.5+dot(p,direction)/max(dot(abs(direction),pixels),0.001);
	COLOR*=mix(start_color,end_color,clamp(t,0.0,1.0));
	COLOR.a*=mask;
}
"""
	return _ramp_shader

class Ramp extends ColorRect:
	var surface:=ShaderMaterial.new()
	var source:Control
	var colors:={}
	var state:=-1
	var radii:=Vector4.ZERO
	var shadow:Panel

	func _init(widget:Control,shader:Shader):
		source=widget
		name="EFGradientFill"
		show_behind_parent=true
		mouse_filter=MOUSE_FILTER_IGNORE
		focus_mode=FOCUS_NONE
		surface.shader=shader
		material=surface
		source.add_child(self,false,Node.INTERNAL_MODE_FRONT)
		set_anchors_and_offsets_preset(PRESET_FULL_RECT)
		resized.connect(_resize)
		if source is Button:source.draw.connect(_state)
		_resize()

	func _resize()->void:
		surface.set_shader_parameter("pixels",size)
		# Adjacent corners share only the space available on their edge.
		var top:=minf(1.,size.x/maxf(1.,radii.x+radii.y))
		var right:=minf(1.,size.y/maxf(1.,radii.y+radii.z))
		var bottom:=minf(1.,size.x/maxf(1.,radii.z+radii.w))
		var left:=minf(1.,size.y/maxf(1.,radii.w+radii.x))
		var scale_by:=Vector4(minf(top,left),minf(top,right),minf(bottom,right),minf(bottom,left))
		surface.set_shader_parameter("radii",radii*scale_by)

	# Keep the native offset shadow below the fill. Otherwise the panel draws
	# the displaced shadow across the gradient, especially on translucent cards.
	func _backdrop(skin:StyleBoxFlat)->void:
		if skin.shadow_size<=0:
			if shadow:
				shadow.free()
				shadow=null
			return
		if not shadow:
			shadow=Panel.new()
			shadow.show_behind_parent=true
			shadow.mouse_filter=MOUSE_FILTER_IGNORE
			add_child(shadow,false,Node.INTERNAL_MODE_FRONT)
			shadow.set_anchors_and_offsets_preset(PRESET_FULL_RECT)
			var blank:=StyleBoxFlat.new()
			blank.bg_color=Color.TRANSPARENT
			shadow.add_theme_stylebox_override("panel",blank)
		var back:=shadow.get_theme_stylebox("panel") as StyleBoxFlat
		for i in 4:back.set_corner_radius(i,skin.get_corner_radius(i))
		back.shadow_size=skin.shadow_size
		back.shadow_color=skin.shadow_color
		back.shadow_offset=skin.shadow_offset
		skin.shadow_size=0
		if source is Button:
			for key in ["hover","pressed"]:source.get_theme_stylebox(key).shadow_size=0

	func update_paint(paint:Dictionary,skin:StyleBoxFlat)->void:
		_backdrop(skin)
		var angle:=deg_to_rad(paint.get("angle",90.))
		surface.set_shader_parameter("direction",Vector2.from_angle(angle))
		surface.set_shader_parameter("radial",paint.blend=="radial")
		radii=Vector4(skin.corner_radius_top_left,skin.corner_radius_top_right,skin.corner_radius_bottom_right,skin.corner_radius_bottom_left)
		_resize()
		var to:=Color(paint.get("end_color","377f8d"))
		to.a*=paint.get("surface_alpha",100.)*.01
		surface.set_shader_parameter("end_color",to)
		colors[BaseButton.DRAW_NORMAL]=skin.bg_color
		if source is Button:
			colors[BaseButton.DRAW_HOVER]=source.get_theme_stylebox("hover").bg_color
			colors[BaseButton.DRAW_PRESSED]=source.get_theme_stylebox("pressed").bg_color
			colors[BaseButton.DRAW_HOVER_PRESSED]=colors[BaseButton.DRAW_PRESSED]
		state=-1
		_state()

	func _state()->void:
		var mode:int=source.get_draw_mode() if source is Button else BaseButton.DRAW_NORMAL
		if mode==state:return
		state=mode
		visible=mode!=BaseButton.DRAW_DISABLED
		surface.set_shader_parameter("start_color",colors.get(mode,Color.TRANSPARENT))

static func _fill(node:Control,skin:StyleBoxFlat,paint:Dictionary)->void:
	var gradient:=node.get_node_or_null("EFGradientFill") as Ramp
	if paint.get("blend","solid")=="solid":
		if gradient:gradient.free()
		return
	if not gradient:gradient=Ramp.new(node,_shader())
	gradient.update_paint(paint,skin)

static func _typography(node:Control,paint:Dictionary)->void:
	var weight:int=paint.get("weight",0)
	var tracking:int=paint.get("tracking",0)
	if weight!=0 or tracking!=0:
		var font:FontVariation
		if node.has_meta(&"ef_type"):font=node.get_theme_font("font") as FontVariation
		else:
			font=FontVariation.new()
			font.base_font=node.get_theme_font("font")
			node.add_theme_font_override("font",font)
			node.set_meta(&"ef_type",true)
		font.spacing_glyph=tracking
		font.variation_embolden=weight*.01
	elif node.has_meta(&"ef_type"):
		node.remove_theme_font_override("font")
		node.remove_meta(&"ef_type")
	if not node is Label:return
	node.autowrap_mode=TextServer.AUTOWRAP_WORD_SMART if paint.get("wrap",false) else TextServer.AUTOWRAP_OFF
	if paint.has("text_shade"):
		node.add_theme_color_override("font_shadow_color",Color(paint.text_shade))
		node.add_theme_constant_override("shadow_offset_x",int(paint.get("text_x",1)))
		node.add_theme_constant_override("shadow_offset_y",int(paint.get("text_y",2)))
		node.add_theme_constant_override("shadow_outline_size",int(paint.get("soften",0)))
	elif node.has_theme_color_override("font_shadow_color"):
		node.remove_theme_color_override("font_shadow_color")
		for key in ["shadow_offset_x","shadow_offset_y","shadow_outline_size"]:node.remove_theme_constant_override(key)
	if paint.has("leading"):node.add_theme_constant_override("line_spacing",int(paint.leading))
	elif node.has_theme_constant_override("line_spacing"):node.remove_theme_constant_override("line_spacing")

static func style(node:Control,row:Dictionary)->void:
	var kind:String=row.kind
	var paint:Dictionary=row.get("paint",{})
	if kind in ["label","button","input","check"]:
		_typography(node,paint)
		var px:=int(row.get("font_px",0))
		if px>0:node.add_theme_font_size_override("font_size",px)
		elif kind=="label":node.add_theme_font_size_override("font_size",18)
		elif node.has_theme_font_size_override("font_size"):node.remove_theme_font_size_override("font_size")
		for property in ["font_color","font_hover_color","font_pressed_color","font_focus_color","font_placeholder_color"]:
			if row.has("ink"):node.add_theme_color_override(property,Color(row.ink))
			elif kind=="label" and property=="font_color":node.add_theme_color_override(property,Color.WHITE)
			elif node.has_theme_color_override(property):node.remove_theme_color_override(property)
		var align:=int(row.get("justify",1 if kind in ["label","button"] else 0))
		if node is Label:node.horizontal_alignment=align
		else:node.alignment=align
	if node is Label:
		node.add_theme_constant_override("outline_size",int(row.get("outline",0)))
		node.add_theme_color_override("font_outline_color",Color(row.get("edge","08101b")))
	if node is TextureRect:
		node.stretch_mode=[TextureRect.STRETCH_KEEP_ASPECT_CENTERED,TextureRect.STRETCH_SCALE,TextureRect.STRETCH_KEEP_ASPECT_COVERED][int(row.get("fit",0))]
		node.clip_contents=true
	if kind in ["progress","slider"]:
		for part in 2:
			var style:=StyleBoxFlat.new()
			style.bg_color=Color(row.get("bar_fill","57d6bf") if part else row.get("bar_base","203444"))
			style.set_corner_radius_all(int(row.get("rounding",4)))
			if kind=="slider":
				style.content_margin_top=3
				style.content_margin_bottom=3
				node.add_theme_stylebox_override("grabber_area" if part else "slider",style)
				if part:node.add_theme_stylebox_override("grabber_area_highlight",style)
			else:node.add_theme_stylebox_override("fill" if part else "background",style)
		if node is ProgressBar:
			node.show_percentage=row.get("percent",true)
			node.add_theme_color_override("font_color",Color(row.get("ink","ffffff")))
	if kind=="button":
		for state in STATES:
			var skin:=node.get_theme_stylebox(state) as StyleBoxFlat
			var key:String=STATES[state]
			skin.bg_color=Color(row.get(key,COLORS[key]))
			_decorate(skin,row,true)
		_fill(node,node.get_theme_stylebox("normal"),paint)
	elif kind=="panel":
		var panel:=node.get_theme_stylebox("panel") as StyleBoxFlat
		panel.bg_color=Color(row.get("fill",PANEL+"e8"))
		_decorate(panel,row,false)
		_fill(node,panel,paint)

static func _decorate(style:StyleBoxFlat,row:Dictionary,button:bool)->void:
	style.set_corner_radius_all(int(row.get("rounding",6 if button else 8)))
	style.set_border_width_all(int(row.get("line",1 if button else 0)))
	style.border_color=Color(row.get("edge","60bfb8"))
	style.shadow_size=int(row.get("shadow",0))
	var paint:Dictionary=row.get("paint",{})
	style.draw_center=paint.get("blend","solid")=="solid"
	style.bg_color.a*=paint.get("surface_alpha",100.)*.01
	style.shadow_color=Color(paint.get("shade","060a15a0"))
	style.shadow_offset=Vector2(paint.get("shade_x",0),paint.get("shade_y",style.shadow_size*.35))
	if paint.has("corners"):
		for i in 4:style.set_corner_radius(i,int(paint.corners[i]))
	if paint.has("edges"):
		for i in 4:style.set_border_width(i,int(paint.edges[i]))

static func text(parent:Control,_rect:Rect2,content:String,px:int,tone:Color,alignment:int)->Label:
	var label:=Label.new()
	label.clip_text=true
	label.text=content
	label.horizontal_alignment=alignment
	label.vertical_alignment=VERTICAL_ALIGNMENT_CENTER
	label.add_theme_font_size_override("font_size",px)
	label.add_theme_color_override("font_color",tone)
	parent.add_child(label)
	return label

static func card(parent:Control,_rect:Rect2,tone:Color)->Panel:
	var panel:=Panel.new()
	var skin:=StyleBoxFlat.new()
	skin.set_corner_radius_all(8)
	skin.bg_color=tone
	panel.add_theme_stylebox_override("panel",skin)
	parent.add_child(panel)
	return panel

static func button(parent:Control,_rect:Rect2,caption:String)->Button:
	var button:=Button.new()
	button.text=caption
	button.mouse_default_cursor_shape=Control.CURSOR_POINTING_HAND
	for mode in STATES:
		var skin:=StyleBoxFlat.new()
		skin.bg_color=Color(COLORS[STATES[mode]])
		skin.border_color=Color("60bfb8")
		skin.set_border_width_all(1)
		skin.set_corner_radius_all(6)
		button.add_theme_stylebox_override(mode,skin)
	parent.add_child(button)
	return button
