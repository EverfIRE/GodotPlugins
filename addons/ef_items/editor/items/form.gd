@tool
extends RefCounted
const Art=preload("art.gd")
const S=Art.S
const I=preload("res://addons/ef_items/runtime/item_api.gd")
var h
var body:VBoxContainer
var title:LineEdit
var identity:LineEdit
var file:FileDialog
var _fields:={}
var _buttons:={}
var _description:TextEdit
var _tag_bar:HFlowContainer
var _tags:=[]
var _pic:Button
var _layout:=""
var _syncing:=false

func _init(view):
	h=view

func section(parent,icon:String,caption:String)->VBoxContainer:
	var panel:=S.panel(parent,S.PANE,16,15,10,S.EDGE)
	var content:=S.col(panel,12)
	var row:=S.row(content)
	S.icon(row,icon,S.ACCENT,18)
	S.label(row,caption,15,S.INK,true)
	return content

func build():
	var a:Dictionary=h.doc.item
	# Most adjacent rows share the same controls. Move values into them without
	# destroying the tree or reattaching signals on every selection.
	var key_layout:String=a.get("kind","")
	if key_layout=="interaction" and a.properties.input=="hold":key_layout+=".hold"
	if key_layout!="" and key_layout==_layout:
		update_fields(a)
		return
	_layout=key_layout
	_fields.clear()
	_buttons.clear()
	S.clear(body)
	if a.is_empty():
		S.note(body,"从物品库中选择物品，或新建一件物品。")
		S.btn(body,"新建物品","plus",h.create,"Ctrl + N","tint")
		return
	var accent:Color=Art.COLORS.get(a.rarity,S.SUB)
	var hero:=S.panel(body,S.PANE,16,15,10,S.EDGE)
	var v:=S.col(hero,13)
	var row:=S.row(v,15)
	var pic:=Art.tile(row,a.icon,accent,96,icons)
	_pic=pic
	pic.size_flags_vertical=Control.SIZE_SHRINK_CENTER
	pic.tooltip_text="更换图标 · 内置图案或项目贴图"
	var right:=S.col(row,8)
	S.fill(right)
	var top:=S.row(right)
	S.chip(top,I.KINDS[a.kind],S.SKY,"box")
	var rarity=h.dropdown(top,I.RARITY,a.rarity,func(value):h.change("rarity",value,true),accent)
	_buttons.rarity=rarity
	rarity.custom_minimum_size.x=78
	title=S.entry(right,a.name,"物品名称")
	title.name="ItemName"
	_fields.name=title
	title.add_theme_font_size_override("font_size",18)
	title.add_theme_font_override("font",S.font(true))
	title.text_changed.connect(func(value):h.change("name",value,false,true))
	var idrow:=S.row(v,8)
	S.label(idrow,"ID",13,S.FAINT,true,true)
	identity=S.entry(idrow,a.id,"唯一 ID",true)
	identity.name="ItemID"
	_fields.id=identity
	identity.text_changed.connect(func(value):h.change("id",value,false,true))
	S.btn(idrow,"","copy",h.copy_id,"复制物品 ID")
	var desc:=TextEdit.new()
	_description=desc
	desc.placeholder_text="填写玩家看到的物品说明…"
	desc.wrap_mode=TextEdit.LINE_WRAPPING_BOUNDARY
	desc.custom_minimum_size.y=65
	desc.text=a.description
	desc.text_changed.connect(func():
		if not _syncing and desc.text!=h.doc.item.description:h.change("description",desc.text,false,true))
	v.add_child(desc)
	var fields=section(body,"inspect",{"equipment":"装备属性","item":"道具属性","consumable":"消耗设置","interaction":"交互设置"}[a.kind])
	var props:Dictionary=a.properties
	var keys:Array=I.DEFAULTS[a.kind].keys()
	if a.kind=="interaction" and props.input!="hold":keys.erase("hold")
	if a.kind!="interaction":keys.append_array(["price","weight"])
	var line:HBoxContainer
	for i in keys.size():
		if i%2==0:line=S.row(fields,14)
		var key:String=keys[i]
		var c:=S.col(line,5)
		S.fill(c)
		var n:Variant=props.get(key,a.get(key))
		S.label(c,I.LABELS[key],13,S.SUB)
		if I.ENUMS.has(key):
			_buttons[key]=h.dropdown(c,I.ENUMS[key],n,func(value):h.change(key,value,true))
		elif n is bool:
			_buttons[key]=S.btn(c,"是" if n else "否","check" if n else "minus",func():h.change(key,not h.doc.item.properties[key],true),"切换","outline",S.ACCENT,35)
		elif n is String:
			var t:=S.entry(c,n,I.LABELS[key])
			_fields[key]=t
			t.text_changed.connect(func(value):h.change(key,value,false,true))
		else:number(c,key,n)
	if keys.size()%2:S.fill(S.col(line))
	var extra:=section(body,"tag","来源标签与资源")
	_tag_bar=HFlowContainer.new()
	extra.add_child(_tag_bar)
	tags_for(a)
	var path:=S.row(extra,6)
	var scene:=S.entry(path,a.scene,"场景路径（可选）",true)
	_fields.scene=scene
	scene.text_changed.connect(func(value):h.change("scene",value,false,true))
	scene.clear_button_enabled=true
	S.btn(path,"浏览","upload",browse.bind(false),"选择项目中的场景","outline")
	S.note(extra,"触发能力时会自动加入 "+I.SOURCES[a.kind]+" 和以上标签。",S.FAINT,12)

func update_fields(a:Dictionary):
	_syncing=true
	for key in _fields:
		var t:LineEdit=_fields[key]
		var value:Variant=a.properties.get(key,a.get(key))
		t.text=value if value is String else str(value).trim_suffix(".0")
		t.add_theme_color_override("font_color",S.INK)
	if _description.text!=a.description:_description.text=a.description
	_description.clear_undo_history()
	var color:Color=Art.COLORS.get(a.rarity,S.SUB)
	Art.style(_pic,a.icon,color,96)
	for key in _buttons:
		var b:Button=_buttons[key]
		var value:Variant=a.properties.get(key,a.get(key))
		if value is bool:
			b.text="是" if value else "否"
			b.icon=S.ic("check" if value else "minus",S.ACCENT if value else S.SUB)
		else:
			var opts:Dictionary=I.RARITY if key=="rarity" else I.ENUMS[key]
			b.set_meta("selected",value)
			b.text=opts.get(value,"请选择")
			if key=="rarity":b.add_theme_color_override("font_color",color)
	if _tags!=a.tags:tags_for(a)
	_syncing=false

func tags_for(a:Dictionary):
	var tags:=_tag_bar
	_tags=a.tags
	S.clear(tags)
	for t in a.tags:
		S.btn(tags,t,"cross",func():var arr:Array=a.tags.duplicate();arr.erase(t);h.change("tags",arr,true),"移除标签","tint",S.SKY,29)
	var add:=S.btn(tags,"添加标签","plus",Callable(),"从能力工坊的共享标签字典选择","ink",S.ACCENT,29)
	add.pressed.connect(func():
		var opts:Dictionary=h.source.tag_options()
		for tag in a.tags:opts.erase(tag)
		if opts.is_empty():h.notify("请先在标签字典中新建标签",S.GOLD);return
		h.ui.choices(add,opts,func(t):h.change("tags",a.tags+[t],true),"",true))

func number(parent:Control,key:String,value:float):
	var line:=S.row(parent,2)
	var field:=S.entry(line,str(value).trim_suffix(".0"),"0",true)
	_fields[key]=field
	field.name="Value_"+key
	field.text_changed.connect(func(raw):
		var valid:=S.valid_number(raw)
		field.add_theme_color_override("font_color",S.INK if valid else S.RED)
		if valid:h.change(key,raw.to_float(),false,true))
	field.focus_exited.connect(func():
		if not S.valid_number(field.text) and is_instance_valid(field) and field.is_inside_tree():
			field.text=str(h.doc.item.get("properties",{}).get(key,h.doc.item.get(key,0)))
			field.add_theme_color_override("font_color",S.INK)
			h.notify("已恢复上一个有效数值",S.GOLD))
	for dir in [-1,1]:
		var delta:float=dir*(.1 if key in ["weight","hold","radius"] else 1.0)
		S.btn(line,"","minus" if dir<0 else "plus",func():
			var n:=maxf(0,snappedf(field.text.to_float()+delta,.000001))
			field.text=S.dec(n,6)
			field.text_changed.emit(field.text),str(delta)+"  ·  "+I.LABELS[key],"quiet",S.SUB,26)

func icons():
	h.ui.show("选择物品图标","grid",506,445)
	var grid:=HFlowContainer.new()
	grid.add_theme_constant_override("h_separation",10)
	grid.add_theme_constant_override("v_separation",10)
	h.ui.body.add_child(grid)
	for k in I.ICONS:
		var b:=Art.tile(grid,k,S.ACCENT if h.doc.item.icon==k else S.SUB,68,func():h.ui.close();h.change("icon",k,true))
		b.tooltip_text=I.ICONS[k]
	S.btn(h.ui.body,"从项目中选择贴图","upload",func():h.ui.close();browse(true),"选择图片文件","outline")
	S.note(h.ui.body,"当前图标  ·  "+I.ICONS.get(h.doc.item.icon,h.doc.item.icon),S.FAINT)

func browse(icon:bool):
	if is_instance_valid(file):file.queue_free()
	file=FileDialog.new()
	file.file_mode=FileDialog.FILE_MODE_OPEN_FILE
	file.access=FileDialog.ACCESS_RESOURCES
	file.title="选择图标" if icon else "选择场景"
	file.filters=PackedStringArray(["*.png,*.webp,*.jpg,*.jpeg,*.svg,*.tres,*.res ; 贴图"]) if icon else PackedStringArray(["*.tscn,*.scn ; 场景"])
	h.add_child(file)
	file.file_selected.connect(func(path):
		if icon and not load(path) is Texture2D:h.notify("请使用 Texture2D 贴图",S.RED);return
		h.change("icon" if icon else "scene",path,true))
	file.popup_centered_ratio(.67)
