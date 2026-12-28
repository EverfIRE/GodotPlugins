@tool
extends PanelContainer
## One selectable row. Drop targets report structural edits to the shared document.
const S=preload("skin.gd")
var host
var section:String
var index:int
var tint:Color
var active:=false
var over:=false
var drop:=false

func setup(owner, s:String, i:int, fill:Color):
	host=owner
	section=s
	index=i
	tint=fill
	active=host.doc.section==section and host.doc.index==index
	mouse_default_cursor_shape=Control.CURSOR_POINTING_HAND
	focus_mode=Control.FOCUS_ALL
	mouse_entered.connect(func():over=true; paint())
	mouse_exited.connect(func():over=false; drop=false; paint())
	focus_entered.connect(paint)
	focus_exited.connect(paint)
	paint()

func paint():
	var line:=S.ACCENT if drop or has_focus() else Color(tint,.72) if active else S.LINE if over else S.EDGE
	var bg:=S.CARD.lerp(tint,.10) if active or drop else S.HOVER if over else S.CARD
	add_theme_stylebox_override("panel",S.box(bg,8,line,10,7))

func _gui_input(event):
	if event is InputEventMouseButton and event.pressed and event.button_index in [MOUSE_BUTTON_LEFT,MOUSE_BUTTON_RIGHT]:
		accept_event()
		if event.button_index==MOUSE_BUTTON_RIGHT:host.row_context(section,index)
	if event is InputEventMouseButton and event.button_index==MOUSE_BUTTON_LEFT and not event.pressed:
		if Rect2(Vector2.ZERO,size).has_point(event.position) and not get_viewport().gui_is_dragging():
			host.pick(section,index)
			accept_event()
	if event is InputEventKey and event.pressed and event.keycode in [KEY_SPACE,KEY_ENTER,KEY_KP_ENTER]:
		host.pick(section,index)
		accept_event()

func _get_drag_data(_pos:Vector2):
	var p:=PanelContainer.new()
	p.add_theme_stylebox_override("panel",S.box(S.HOVER,6,tint,14,8))
	var item:Dictionary=host.doc.ability[section][index]
	var title:String=item.get("name",item.get("key",item.get("event","")))
	if section=="queries":title=" · ".join(item.keys)
	S.label(p,title.left(50),14,tint,true)
	set_drag_preview(p)
	return {"owner":host.get_instance_id(),"section":section,"index":index}

func _can_drop_data(_pos:Vector2,data)->bool:
	drop=data is Dictionary and data.get("owner")==host.get_instance_id() and ((data.section==section and data.index!=index) or (data.section=="effects" and section=="phases"))
	if drop:paint()
	return drop

func _drop_data(_pos:Vector2,data):
	if data.section==section:host.doc.move(section,data.index,index,true)
	else:
		host.doc.pick("effects",data.index)
		host.doc.change("phase",host.doc.ability.phases[index].id)
	host.refresh(true)

func _notification(what):
	if what==NOTIFICATION_DRAG_END and drop:
		drop=false
		paint()
