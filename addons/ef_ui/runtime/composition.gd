@tool
extends RefCounted
## Additional page-local visuals and shortcuts. Reuse nodes while dragging.
## Gameplay requests are routed through the same host as the built-in HUD.
signal requested(action:String)
signal edited(id:String,value:Variant)
var controls:={}
var events:=Layout.EventBus.new()
var motions:={}
var reactions:=Layout.Reactions.new()
var _state:={}
var _model:={}
var _listeners:={}
var _cache:={}
var _engine
var _members:={}
var _bases:={}
var _frames:={}
var designing:=false
const Layout := preload("geometry.gd")
var provider:Callable
const K := preload("widgets.gd")
const SIZES := {"label":Vector2(190,36),"panel":Vector2(230,86),"image":Vector2(64,64),"button":Vector2(120,38),"progress":Vector2(220,24),"slider":Vector2(210,28),"check":Vector2(150,38),"input":Vector2(220,42)}
var nodes := {}
var _page := ""

func _init()->void:
	events.requested.connect(requested.emit)

func activate_hotkey(action:String)->bool:
	return not designing and events.activate(action)

func emit_event(key:String)->void:
	if not designing:events.pulse(key)

func play_effect(id:String,fx:String)->bool:
	return controls.has(id) and Layout.Effects.play(controls[id],_model[id],fx)

static func texture(key:String,source:=Callable())->Texture2D:
	if key=="":return null
	if source.is_valid():return source.call(key)
	return load(key) as Texture2D if Layout.valid_image(key) else null

static func button_icon(button:Button,options:Dictionary,source:=Callable())->void:
	var key:String=options.get("icon","")
	if button.get_meta(&"ef_ui_icon","")!=key:
		button.set_meta(&"ef_ui_icon",key)
		button.expand_icon=true
		button.icon=texture(key,source)
	if key.is_empty():return
	var width:=roundi(22.*options.get("icon_scale",1.))
	if button.get_meta(&"ef_ui_width",0)!=width:
		button.set_meta(&"ef_ui_width",width)
		button.add_theme_constant_override("icon_max_width",width)

# Rendering and GUI hit order both follow sibling order. Don't use z_index
# alone, or an occluded button could still receive the pointer.
static func stack(controls:Dictionary,page:Dictionary)->void:
	var groups:={}
	for id in controls:
		var node:Control=controls[id]
		var order:=int(page.get(id,{}).get("order",0))
		var parent:=node.get_parent()
		if not groups.has(parent):groups[parent]=[]
		groups[parent].append([node,order,groups[parent].size()])
	for parent in groups:
		var rows:Array=groups[parent]
		# A non-editable sibling (for example a drag ghost or tooltip) keeps
		# its place even when sorting a sparse subset of the parent's children.
		var sorted:=true
		for i in range(1,rows.size()):
			if rows[i][1]!=0 or rows[i-1][1]!=0 or rows[i][0].get_index()<rows[i-1][0].get_index():
				sorted=false
				break
		if sorted:continue
		var slots:=[]
		for row in rows:slots.append(row[0].get_index())
		slots.sort()
		rows.sort_custom(func(a,b):return a[1]<b[1] or (a[1]==b[1] and a[2]<b[2]))
		var target:Array=parent.get_children()
		for i in rows.size():target[slots[i]]=rows[i][0]
		for i in target.size():
			if target[i].get_index()!=i:parent.move_child(target[i],i)

func _make(parent:Control,kind:String)->Control:
	var node:Control
	match kind:
		"label":
			node=K.text(parent,Rect2(),"",18,Color.WHITE,HORIZONTAL_ALIGNMENT_CENTER)
		"frame":
			node=Control.new()
			parent.add_child(node)
		"panel":
			node=K.card(parent,Rect2(),Color(K.PANEL+"e8"))
		"image":
			var image:=TextureRect.new()
			image.expand_mode=TextureRect.EXPAND_IGNORE_SIZE
			image.stretch_mode=TextureRect.STRETCH_KEEP_ASPECT_CENTERED
			parent.add_child(image)
			node=image
		"progress":
			node=ProgressBar.new()
			parent.add_child(node)
		"slider":
			node=HSlider.new()
			parent.add_child(node)
		"check":
			node=CheckBox.new()
			node.clip_text=true
			parent.add_child(node)
		"input":
			node=LineEdit.new()
			parent.add_child(node)
		"button":
			var button:=K.button(parent,Rect2(),"")
			button.clip_text=true
			button.focus_mode=Control.FOCUS_NONE
			node=button
	if kind in ["panel","label","image","progress","frame"]:node.mouse_filter=Control.MOUSE_FILTER_IGNORE
	return node

func _activate(id:String)->void:
	if not nodes.has(id) or not nodes[id].is_visible_in_tree() or designing:return
	var row:Dictionary=_model[id]
	reactions.dispatch(self,id,"click")
	if not is_same(row,_model.get(id)):return
	apply_link(row.get("link",{}))
	if row.kind=="button":requested.emit(row.get("action",id))
func apply_link(link:Dictionary)->void:
	if not link.is_empty() and nodes.has(link.target):
		var node:Control=nodes[link.target]
		var state:Dictionary=_state.get_or_add(link.target,{})
		match link.effect:
			"toggle":state.visible=not node.visible
			"show","hide":state.visible=link.effect=="show"
			"enable","disable":state.disabled=link.effect=="disable"
			"play":play(link.target)
		_patch(node,state)


func play(id:String)->bool:
	if not motions.has(id):return false
	motions[id].play()
	return true

func _patch(node:Control,values:Dictionary)->void:
	for key in values:
		var value:Variant=values[key]
		match key:
			"text":
				if node is LineEdit and node.text!=str(value):
					var cursor:int=node.caret_column
					node.text=str(value)
					node.caret_column=mini(cursor,node.text.length())
				elif not node is LineEdit:node.text=str(value)
			"value":
				if typeof(value) in [TYPE_INT,TYPE_FLOAT] and is_finite(value):node.set_value_no_signal(value)
			"checked":
				if value is bool:node.set_pressed_no_signal(value)
			"visible":
				if value is bool:Layout.EventBus.place(node,value)
			"disabled":
				if value is bool:node.disabled=value

func set_data(changes:Dictionary)->void:
	for key in changes:
		_cache[key]=changes[key]
		if not designing:events.update(key,changes[key])
		for id in _listeners.get(key,[]):
			if nodes.has(id):_patch(nodes[id],{_model[id].binding.prop:changes[key]})

func _change(value:Variant,id:String)->void:
	if designing or not _model.has(id):return
	var row:Dictionary=_model[id]
	var b:Dictionary=row.get("binding",{})
	if b.get("prop") in ["checked","value","text"]:set_data({b.key:value})
	reactions.dispatch(self,id,"checked" if value is bool and value else ("unchecked" if value is bool else "change"))
	if is_same(row,_model.get(id)):edited.emit(id,value)

func _ensure(parent:Control,key:String,row:Dictionary)->Control:
	if not nodes.has(key):
		var fresh:=_make(parent,row.kind)
		fresh.set_meta(&"kind",row.kind)
		nodes[key]=fresh
		if fresh is Button:fresh.pressed.connect(_activate.bind(key))
		if fresh is CheckBox:fresh.toggled.connect(_change.bind(key))
		if fresh is HSlider:fresh.value_changed.connect(_change.bind(key))
		if fresh is LineEdit:fresh.text_changed.connect(_change.bind(key))
	var node:Control=nodes[key]
	if node.get_parent()!=parent:node.reparent(parent,false)
	if motions.has(key):
		if row.get("motion",{}).is_empty():
			motions[key].detach()
			motions.erase(key)
		else:motions[key].prepare()
	if node is Button:
		node.text=row.text
		button_icon(node,row,provider)
	elif node is Label:node.text=row.text
	elif node is LineEdit:node.placeholder_text=row.text
	elif node is Range and node.get_meta(&"initial",-1)!=row.get("value",50):
		node.set_meta(&"initial",row.get("value",50))
		node.set_value_no_signal(row.get("value",50))
	elif node is TextureRect and node.get_meta(&"source","")!=row.get("icon",""):
		node.set_meta(&"source",row.get("icon",""))
		node.texture=texture(row.get("icon",""),provider)
	var style_key:=[row.get("font_px"),row.get("justify"),row.get("rounding"),row.get("ink"),row.get("fill"),row.get("hover_fill"),row.get("down_fill"),row.get("edge"),row.get("shadow"),row.get("outline"),row.get("line"),row.get("fit"),row.get("bar_base"),row.get("bar_fill"),row.get("percent"),row.get("paint")]
	if node.get_meta(&"appearance",[])!=style_key:
		K.style(node,row)
		node.set_meta(&"appearance",style_key)
	if not designing and (row.has("reactions") or node.has_meta(Layout.Reactions.META)):reactions.wire(self,key,node)
	return node

func _drop(key:String)->void:
	var old:Control=nodes[key]
	if motions.has(key):
		motions[key].detach()
		motions.erase(key)
	_state.erase(key)
	reactions.unwire(old)
	old.hide()
	old.get_parent().remove_child(old)
	old.queue_free()
	nodes.erase(key)

func _place(key:String,base:Rect2,frame:Transform2D,parent:Control,data:Dictionary,areas:Dictionary,rest:Dictionary)->void:
	var row:Dictionary=_model[key]
	var node:Control=nodes[key]
	var box:=Layout.place(node,base,data,_page,key,parent.size,frame,rest)
	if not designing:
		if _state.has(key):_patch(node,_state[key])
		if row.has("binding"):
			var b:Dictionary=row.binding
			_listeners.get_or_add(b.key,[]).append(key)
			if _cache.has(b.key):_patch(node,{b.prop:_cache[b.key]})
	if node.visible and Layout.shown(_model,key):areas[key]=box
	else:areas.erase(key)

func apply(parent:Control,data:Dictionary,screen:String,areas:Dictionary,rest:Dictionary,roots:Dictionary,leaves:Dictionary={})->void:
	var page:Dictionary=data.get(screen,{})
	if designing or not is_same(_model,page):events.clear()
	reactions.suspended=true
	_listeners.clear()
	# Release children before a removed frame, preserving surviving controls.
	var obsolete:=[]
	for key in nodes:
		if _page!=screen or not page.has(key) or page[key].kind!=nodes[key].get_meta(&"kind"):
			if nodes[key].get_meta(&"kind")=="frame":
				for child in nodes[key].get_children():child.reparent(parent,false)
			obsolete.append(key)
	for key in obsolete:
		_drop(key)
		areas.erase(key)
	_page=screen
	_model=page
	_frames.clear()
	_members.clear()
	_bases.clear()
	var groups:=_members
	var pending:=[]
	var ordering:={}
	for key in page:
		if not Layout.is_custom(key):continue
		var row:Dictionary=page[key]
		ordering[key]=null
		if row.has("frame"):
			groups.get_or_add(row.frame,[]).append(key)
			continue
		var dim:=_dimensions(row)
		if row.kind=="frame":pending.append(key)
		_ensure(parent,key,row)
		_place(key,Rect2((parent.size-dim)*.5,dim),Transform2D.IDENTITY,parent,data,areas,rest)
	var next:=0
	while next<pending.size():
		var id:String=pending[next]
		next+=1
		if not groups.has(id):continue
		var group:Control=nodes[id]
		var frame:Transform2D=_frames.get(page[id].get("frame",""),Transform2D.IDENTITY)*group.get_transform()
		_frames[id]=frame
		var config:Dictionary=page[id]
		var sizes:=PackedVector2Array()
		var children:Array=groups[id]
		for key in children:
			var row:Dictionary=page[key]
			var node:=_ensure(group,key,row)
			node.size=_dimensions(row)
			if row.kind=="frame":pending.append(key)
			sizes.append(node.size*Vector2(row.get("sx",1.),row.get("sy",1.))*row.scale)
		var points:=PackedVector2Array()
		if config.get("flow",0)>0:
			if not _engine:_engine=Layout.backend()
			points=_engine.flow(sizes,group.size,config.flow,config.get("gap",12),config.get("padding",12),config.get("columns",3),config.get("align",1))
		for i in children.size():
			var key:String=children[i]
			var row:Dictionary=page[key]
			var dim:=_dimensions(row)
			var center:=Vector2(row.home_x,row.home_y) if points.is_empty() else points[i]
			_bases[key]=Rect2(center-dim*.5,dim)
			_place(key,_bases[key],frame,parent,data,areas,rest)
	for key in ordering:roots[key]=nodes[key]
	stack(roots,page)
	controls=roots.duplicate()
	controls.merge(leaves)
	for id in controls:
		if page.has(id):Layout.Surface.apply(controls[id],page[id].get("surface",{}))
	# Start animation only after all child frames have been resolved.
	for key in nodes:
		if page[key].get("motion",{}).is_empty():continue
		if not motions.has(key):motions[key]=Layout.Motion.new(nodes[key],designing)
		motions[key].bind(page[key].motion)
	reactions.suspended=false
	if not designing:events.bind(page,controls,_cache)


static func _dimensions(row:Dictionary)->Vector2:
	return Vector2(row.fw,row.fh) if row.kind=="frame" else Vector2(SIZES[row.kind])
