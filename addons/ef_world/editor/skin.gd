@tool
extends RefCounted
## Common, self-contained design tokens for the docked and floating workspaces.
const BG := Color("11151d")
const PANE := Color("181d27")
const CARD := Color("1e2531")
const HOVER := Color("283241")
const EDGE := Color("2c3544")
const LINE := Color("374456")
const INK := Color("edf2fa")
const SUB := Color("acb8ca")
const FAINT := Color("8695aa")
const ACCENT := Color("69e4cd")
const SKY := Color("80baff")
const LILAC := Color("b6a1ff")
const GOLD := Color("f4c177")
const RED := Color("ff898b")
const GREEN := Color("8ddd9e")
const CLEAR := Color(0,0,0,0)
const ORANGE := Color("ffa67d")
const STAGE := [SKY,ORANGE,LILAC,ACCENT,GOLD,GREEN]
const ICONS := {
	"person":"M17 8a5 5 0 1 1-10 0 5 5 0 1 1 10 0M3 21q1-6 9-6t9 6",
	"box":"M3 7l9-5 9 5v10l-9 5-9-5ZM3 7l9 5 9-5M12 12v10M7 5l9 5v4",
	"brand":"M12 2 4 8l8 6 8-6-8-6z M3 12l9 7 9-7 M3 16l9 7 9-7 M12 5v6 M9 8h6",
	"plus":"M5 12h14M12 5v14",
	"cross":"M6 6l12 12M18 6 6 18",
	"minus":"M5 12h14",
	"search":"M18 10a7.5 7.5 0 1 1-15 0 7.5 7.5 0 1 1 15 0M16 16l5 5",
	"undo":"M9 4 3 10l6 6M4 10h10a6 6 0 0 1 6 6v3",
	"redo":"M15 4l6 6-6 6M20 10H10a6 6 0 0 0-6 6v3",
	"save":"M5 3h11l5 5v11q0 2-2 2H5q-2 0-2-2V5q0-2 2-2M8 3v6h8V3M7 21v-8h10v8",
	"play":"M6 4q0-1 1-1l14 9-14 9q-1 0-1-1z",
	"pause":"M8 4v16M16 4v16",
	"library":"M4 4v16M8 4v16M12 6v14M15 4l5 16",
	"star":"m12 3 2.9 6 6.6.9-4.8 4.6 1.2 6.5-5.9-3.1L6.1 21l1.2-6.5-4.8-4.6L9.1 9z",
	"copy":"M10 8h9q2 0 2 2v9q0 2-2 2h-9q-2 0-2-2v-9q0-2 2-2M15 5V4q0-1-1-1H4Q3 3 3 4v10q0 1 1 1h1",
	"check":"m4 12 5 5L20 6",
	"ok":"M21 12a9 9 0 1 1-18 0 9 9 0 1 1 18 0M8 12l3 3 5-6",
	"more":"M5 12h.1M12 12h.1M19 12h.1",
	"menu":"M4 6h16M4 12h16M4 18h16",
	"down":"m6 9 6 6 6-6",
	"up":"m6 15 6-6 6 6",
	"right":"m9 6 6 6-6 6",
	"next":"M3 12h17m-6-6 6 6-6 6",
	"link":"M9 15l6-6M8 10l-2 2a5 5 0 0 0 7 7l2-2M16 14l2-2a5 5 0 0 0-7-7l-2 2",
	"chain":"M3 9h6v6H3zM15 3h6v6h-6zM15 15h6v6h-6zM9 12h3M15 6h-3v12h3",
	"phase":"M3 5h13v4H3zM8 11h13v4H8zM4 17h8v3H4z",
	"effect":"M12 2l2.4 7.6L22 12l-7.6 2.4L12 22l-2.4-7.6L2 12l7.6-2.4zM19 2v5M17 4h5",
	"formula":"M15 4q-5-3-6 4l-2 9q-1 5-5 3M5 10h9M14 14l6 6M20 14l-6 6",
	"tag":"M3 4v8l9 9 9-9-9-9H4zM9 8a1 1 0 1 1-2 0 1 1 0 1 1 2 0",
	"event":"M3 12h5l3-9 4 18 2-9h4",
	"clock":"M21 12a9 9 0 1 1-18 0 9 9 0 1 1 18 0M12 7v5l3 2",
	"edit":"m4 16 12-12q1-1 2 0l2 2q1 1 0 2L8 20l-5 1zM14 6l4 4",
	"trash":"M3 6h18M9 6V3h6v3M6 6l1 15h10l1-15M10 10v7M14 10v7",
	"inspect":"M3 6h8M15 6h6M3 12h3M10 12h11M3 18h11M18 18h3M11 4h4v4h-4zm-5 6h4v4H6zm8 6h4v4h-4z",
	"warn":"M2 20h20L12 3zM12 9v5M12 17h.1",
	"fire":"M11 2c1 5-1 7-3 9-1-1-2-2-2-4-7 11 3 15 6 15 10 0 11-13-1-20zM11 21q-4-3 2-9 5 8 0 9",
	"bolt":"m14 2-11 12h8l-1 8 11-12h-8z",
	"snow":"M12 2v20M3 7l18 10M21 7 3 17M9 4l3 3 3-3M9 20l3-3 3 3M3 10l4-1-1-4M21 14l-4 1 1 4M6 19l1-4-4-1M18 5l-1 4 4 1",
	"shield":"M12 2Q7 5 4 5v6q0 7 8 11 8-4 8-11V5q-3 0-8-3zM8 12l3 3 5-6",
	"heal":"M12 21S2 15 2 9Q4 0 12 6q8-6 10 3 0 6-10 12zM8 12h8M12 8v8",
	"target":"M20 12a8 8 0 1 1-16 0 8 8 0 1 1 16 0M2 12h5M17 12h5M12 2v5M12 17v5M12 12h.1",
	"back":"M20 12H4m6-6-6 6 6 6",
	"repeat":"M20 8h-10a6 6 0 1 0 6 9M16 4l4 4-4 4",
	"help":"M21 12a9 9 0 1 1-18 0 9 9 0 1 1 18 0M9 9q0-4 5-3 4 3-1 6l-1 2M12 17h.1",
	"expand":"M4 10V4h6M14 4h6v6M20 14v6h-6M4 14v6h6",
	"grid":"M3 3h7v7H3zM14 3h7v7h-7zM3 14h7v7H3zM14 14h7v7h-7z",
	"drag":"M9 5h.1M15 5h.1M9 12h.1M15 12h.1M9 19h.1M15 19h.1",
	"filter":"M3 5h18M6 12h12M9 19h6",
	"upload":"M4 15v5h16v-5M12 16V3M7 8l5-5 5 5",
	"drop":"M4 15v5h16v-5M12 3v13M7 11l5 5 5-5",
}
static var _textures: Dictionary = {}
static var _fonts: Dictionary = {}
static var _number:=RegEx.create_from_string(r"^[+-]?(?:\d+(?:\.\d*)?|\.\d+)(?:[eE][+-]?\d+)?\z")

static func valid_number(raw:String)->bool:
	return _number.search(raw)!=null and is_finite(raw.to_float())

static func ic(key:String, color:Color=SUB, px:=17) -> Texture2D:
	var index := key + color.to_html() + str(px)
	if not _textures.has(index):
		var w := 3.8 if key in ["more","drag"] else 1.8
		var svg := '<svg xmlns="http://www.w3.org/2000/svg" width="%d" height="%d" viewBox="0 0 24 24"><path d="%s" stroke="#%s" stroke-width="%s" fill="none" stroke-linejoin="round" stroke-linecap="round"/></svg>' % [px,px,ICONS.get(key,ICONS.effect),color.to_html(false),w]
		var image := Image.new()
		image.load_svg_from_string(svg)
		_textures[index] = ImageTexture.create_from_image(image)
	return _textures[index]

static func font(bold:=false, mono:=false) -> Font:
	var key := str(bold,mono)
	if not _fonts.has(key):
		var f := SystemFont.new()
		f.font_names = PackedStringArray(["Consolas","DejaVu Sans Mono","Menlo"] if mono else ["Microsoft YaHei UI","PingFang SC","Noto Sans CJK SC","Microsoft YaHei","Segoe UI"])
		f.font_weight = 650 if bold else 400
		f.allow_system_fallback = true
		_fonts[key] = f
	return _fonts[key]

static func box(fill:Color, r:=7, border:Color=CLEAR, x:=0, y:=0) -> StyleBoxFlat:
	var b := StyleBoxFlat.new()
	b.bg_color = fill
	b.set_corner_radius_all(r)
	if border.a>0:
		b.set_border_width_all(1)
		b.border_color = border
	b.content_margin_left=x
	b.content_margin_right=x
	b.content_margin_top=y
	b.content_margin_bottom=y
	return b

static func palette() -> Theme:
	var t := Theme.new()
	t.default_font = font()
	t.default_font_size = 14
	for type in ["Button","OptionButton","LineEdit","TextEdit","PopupMenu","CheckBox","Label","MenuButton"]:
		t.set_color("font_color",type,INK)
		t.set_color("font_hover_color",type,INK)
		t.set_color("font_pressed_color",type,ACCENT)
		t.set_color("font_focus_color",type,INK)
		t.set_color("font_disabled_color",type,FAINT)
		t.set_color("font_placeholder_color",type,FAINT)
		t.set_stylebox("focus",type,box(CLEAR,6,Color(ACCENT,.7)))
	for type in ["LineEdit","TextEdit","OptionButton","MenuButton"]:
		t.set_stylebox("normal",type,box(BG,6,EDGE,10,6))
		t.set_stylebox("hover",type,box(CARD,6,LINE,10,6))
		t.set_stylebox("pressed",type,box(HOVER,6,ACCENT,10,6))
		t.set_color("selection_color",type,Color(ACCENT,.27))
		t.set_color("caret_color",type,ACCENT)
		t.set_color("caret_background_color",type,BG)
		t.set_color("clear_button_color",type,FAINT)
		t.set_color("clear_button_color_pressed",type,INK)
		t.set_icon("clear",type,ic("cross",FAINT))
		t.set_icon("arrow",type,ic("down"))
	for type in ["VScrollBar","HScrollBar"]:
		t.set_stylebox("scroll",type,box(CLEAR,3,CLEAR,3,3))
		for state in ["grabber","grabber_highlight","grabber_pressed"]:
			t.set_stylebox(state,type,box(LINE if state=="grabber" else FAINT,4,CLEAR,3,3))
	t.set_stylebox("panel","PopupMenu",box(CARD,9,LINE,8,8))
	t.set_stylebox("hover","PopupMenu",box(LINE,5))
	t.set_stylebox("panel","PopupPanel",box(PANE,8,LINE,10,8))
	t.set_constant("v_separation","PopupMenu",11)
	t.set_constant("h_separation","PopupMenu",10)
	t.set_constant("outline_size","Label",0)
	t.set_constant("line_spacing","Label",2)
	t.set_constant("shadow_offset_x","Label",0)
	t.set_color("font_shadow_color","Label",CLEAR)
	t.set_constant("border_width","Button",0)
	t.set_stylebox("panel","TooltipPanel",box(HOVER,5,LINE,10,7))
	t.set_color("font_color","TooltipLabel",INK)
	t.set_font_size("font_size","TooltipLabel",13)
	return t

static func add(parent:Node, c:Control, expand:=false) -> Control:
	if expand: c.size_flags_horizontal=Control.SIZE_EXPAND_FILL
	parent.add_child(c)
	return c

static func panel(parent:Node, fill:Color, x:=0, y:=0, r:=0, border:=CLEAR) -> PanelContainer:
	var p:=PanelContainer.new()
	p.add_theme_stylebox_override("panel",box(fill,r,border,x,y))
	parent.add_child(p)
	return p

static func col(parent:Node, gap:=8) -> VBoxContainer:
	var c:=VBoxContainer.new()
	c.add_theme_constant_override("separation",gap)
	parent.add_child(c)
	return c

static func row(parent:Node, gap:=8) -> HBoxContainer:
	var c:=HBoxContainer.new()
	c.add_theme_constant_override("separation",gap)
	parent.add_child(c)
	return c

static func scroll(parent:Node) -> ScrollContainer:
	var c:=ScrollContainer.new()
	c.horizontal_scroll_mode=ScrollContainer.SCROLL_MODE_DISABLED
	c.size_flags_vertical=Control.SIZE_EXPAND_FILL
	c.size_flags_horizontal=Control.SIZE_EXPAND_FILL
	c.follow_focus=true
	parent.add_child(c)
	return c

static func fill(c:Control) -> Control:
	c.size_flags_horizontal=Control.SIZE_EXPAND_FILL
	return c

static func gap(parent:Node, x:=0, y:=0) -> Control:
	var g:=Control.new()
	g.mouse_filter=Control.MOUSE_FILTER_IGNORE
	g.custom_minimum_size=Vector2(x,y)
	if x==0 and y==0:
		if parent is VBoxContainer: g.size_flags_vertical=Control.SIZE_EXPAND_FILL
		else: fill(g)
	parent.add_child(g)
	return g

static func line(parent:Node, vertical:=false, color:=EDGE) -> ColorRect:
	var c:=ColorRect.new()
	c.color=color
	c.custom_minimum_size=Vector2(1,0) if vertical else Vector2(0,1)
	c.mouse_filter=Control.MOUSE_FILTER_IGNORE
	parent.add_child(c)
	return c

static func label(parent:Node, value:String, px:=14, color:=INK, bold:=false, mono:=false) -> Label:
	var l:=Label.new()
	l.text=value
	l.add_theme_color_override("font_color",color)
	l.add_theme_font_size_override("font_size",px)
	l.add_theme_font_override("font",font(bold,mono))
	l.vertical_alignment=VERTICAL_ALIGNMENT_CENTER
	l.mouse_filter=Control.MOUSE_FILTER_IGNORE
	parent.add_child(l)
	return l

static func cut(l:Label) -> Label:
	l.clip_text=true
	l.text_overrun_behavior=TextServer.OVERRUN_TRIM_ELLIPSIS
	fill(l)
	return l

static func note(parent:Node, value:String, color:=SUB, px:=13) -> Label:
	var l:=label(parent,value,px,color)
	l.autowrap_mode=TextServer.AUTOWRAP_WORD_SMART
	fill(l)
	return l

static func icon(parent:Node, key:String, color:=SUB, px:=17) -> TextureRect:
	var t:=TextureRect.new()
	t.texture=ic(key,color,px)
	t.stretch_mode=TextureRect.STRETCH_KEEP_CENTERED
	t.mouse_filter=Control.MOUSE_FILTER_IGNORE
	parent.add_child(t)
	return t

static func btn(parent:Node, caption:String, key:String, fn:Callable, tip:="", mode:="quiet", accent:=ACCENT, h:=32) -> Button:
	var b:=Button.new()
	b.text=caption
	b.tooltip_text=tip
	b.focus_mode=Control.FOCUS_ALL
	b.mouse_default_cursor_shape=Control.CURSOR_POINTING_HAND
	b.custom_minimum_size=Vector2(h if caption.is_empty() else 0,h)
	b.add_theme_constant_override("h_separation",6)
	b.add_theme_font_size_override("font_size",14 if mode=="primary" else 13)
	if mode=="primary": b.add_theme_font_override("font",font(true))
	var fg:=SUB
	var normal:=CLEAR
	var edge:=CLEAR
	var hover:=HOVER
	if mode=="primary":
		normal=accent
		hover=accent.lightened(.13)
		fg=BG
	elif mode=="outline":
		normal=CARD
		fg=INK
		edge=LINE
	elif mode=="tint":
		normal=Color(accent,.11)
		hover=Color(accent,.19)
		fg=accent
	elif mode=="ink": fg=accent
	if not key.is_empty(): b.icon=ic(key,fg,16 if h<32 else 18)
	var pad:=2 if caption.is_empty() else (12 if mode in ["outline","primary"] else 8)
	b.add_theme_stylebox_override("normal",box(normal,6,edge,pad,2))
	b.add_theme_stylebox_override("hover",box(hover,6,edge,pad,2))
	b.add_theme_stylebox_override("pressed",box(hover.darkened(.08),6,edge,pad,2))
	b.add_theme_stylebox_override("disabled",box(Color(normal,.22) if normal.a else CLEAR,6,CLEAR,pad,2))
	b.add_theme_color_override("font_color",fg)
	b.add_theme_color_override("font_focus_color",fg)
	b.add_theme_color_override("font_hover_color",fg if mode=="primary" else INK)
	b.add_theme_color_override("font_pressed_color",fg)
	if fn.is_valid(): b.pressed.connect(fn)
	parent.add_child(b)
	return b

## Godot normally pins the icon to the leading edge of a stretched button.
## Keep this pair together while leaving the entire button clickable.
static func center_contents(b:Button):
	if not b.icon:return
	var pair:=row(b,7)
	pair.mouse_filter=Control.MOUSE_FILTER_IGNORE
	pair.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	pair.alignment=BoxContainer.ALIGNMENT_CENTER
	var icon_view:=TextureRect.new()
	icon_view.texture=b.icon
	icon_view.mouse_filter=Control.MOUSE_FILTER_IGNORE
	icon_view.stretch_mode=TextureRect.STRETCH_KEEP_CENTERED
	pair.add_child(icon_view)
	var caption:=label(pair,b.text,b.get_theme_font_size("font_size"),b.get_theme_color("font_color"))
	caption.add_theme_font_override("font",b.get_theme_font("font"))
	b.accessibility_name=b.text
	b.icon=null
	b.text=""

static func chip(parent:Node, caption:String, color:=SUB, key:="") -> PanelContainer:
	var p:=panel(parent,Color(color,.11),8,3,5)
	p.size_flags_vertical=Control.SIZE_SHRINK_CENTER
	p.mouse_filter=Control.MOUSE_FILTER_IGNORE
	var line0:=row(p,4)
	line0.mouse_filter=Control.MOUSE_FILTER_IGNORE
	if key!="": icon(line0,key,color,14)
	label(line0,caption,12,color,true)
	return p

static func entry(parent:Node, value:String, place:="", mono:=false) -> LineEdit:
	var t:=LineEdit.new()
	t.placeholder_text=place
	t.text=value
	t.custom_minimum_size=Vector2(0,35)
	t.select_all_on_focus=true
	t.expand_to_text_length=false
	t.add_theme_constant_override("minimum_character_width",2)
	t.add_theme_font_override("font",font(false,mono))
	add(parent,t,true)
	return t

static func clear(parent:Node):
	for c in parent.get_children():
		parent.remove_child(c)
		c.queue_free()

static func dec(n:float, digits:=3) -> String:
	return String.num(n,digits).trim_suffix(".0")

static func highlight(editor:TextEdit,variables:Array,functions:Array):
	var colors:=CodeHighlighter.new()
	colors.number_color=GOLD
	colors.symbol_color=SUB
	colors.function_color=LILAC
	colors.member_variable_color=SKY
	for word in variables:colors.add_keyword_color(word,SKY)
	for word in functions:colors.add_keyword_color(word,LILAC)
	for word in ["true","false","and","or","not"]:colors.add_keyword_color(word,ACCENT)
	editor.syntax_highlighter=colors

static func glyph(a:Dictionary) -> String:
	return {"demo.flare":"fire","demo.echo":"event","demo.frost":"snow","demo.aegis":"shield","demo.renew":"heal","demo.current":"bolt","demo.focus":"target"}.get(a.id,{"伤害":"bolt","防护":"shield","恢复":"heal","控制":"snow"}.get(a.category,"effect"))

static func tint(a:Dictionary) -> Color:
	return Color.from_string(a.color,ACCENT)
