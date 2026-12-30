@tool
extends RefCounted
## Tree drag handles only authored components. Game-owned controls keep their
## action, owner, and hierarchy. Drop in the middle of a frame to nest.
const S:=preload("skin.gd")
const Layout:=preload("../runtime/geometry.gd")
var host
var marker:ColorRect
var owner_id:=""

func _init(owner):
	host=owner

func ready(head:Control)->void:
	marker=ColorRect.new()
	marker.mouse_filter=Control.MOUSE_FILTER_IGNORE
	marker.color=S.ACCENT
	host.add_child(marker)
	marker.hide()
	head.tooltip_text="拖到这里移出组合，放回画布顶层"
	head.set_drag_forwarding(Callable(),_allow.bind("",head),_drop.bind("",head))

func attach(b:Button,id:String)->void:
	b.gui_input.connect(_input.bind(id))
	if not Layout.is_custom(id):return
	b.set_drag_forwarding(_start_drag.bind(id,b),_allow.bind(id,b),_drop.bind(id,b))
	b.mouse_exited.connect(_clear.bind(id))

func _input(event:InputEvent,id:String)->void:
	if event is InputEventMouseButton and event.pressed:
		if event.button_index==MOUSE_BUTTON_RIGHT:host._context(id,Vector2.ZERO)
		elif event.button_index==MOUSE_BUTTON_LEFT and event.double_click:host._rename.call_deferred()

func _start_drag(_pt:Vector2,id:String,b:Button)->Variant:
	var page:Dictionary=host.doc.data[host.doc.screen]
	if not host.canvas.regions.has(id) or Layout.locked(page,id):return null
	if not host.canvas.chosen.has(id):host._pick(id,true)
	var ids:Dictionary=host.canvas.chosen.duplicate()
	for key in ids:
		if not Layout.is_custom(key) or Layout.locked(page,key) or not host.canvas.regions.has(key):return null
	var tag:=PanelContainer.new()
	tag.add_theme_stylebox_override("panel",S.box(S.CARD,6,S.ACCENT,12,6))
	S.label(tag,b.text if ids.size()==1 else "%d 个组件"%ids.size(),13,S.ACCENT,true)
	b.set_drag_preview(tag)
	host._notify("拖到组合中间加入组合，拖到行间排序，拖到「图层」标题移出组合")
	return {"type":"ef_ui_layers","owner":host.get_instance_id(),"ids":ids}

func _clear(id:String)->void:
	if owner_id==id:marker.hide()

func _zone(pt:Vector2,id:String,b:Control)->int:
	if id=="":return 0
	var y:=pt.y/b.size.y
	var row:Dictionary=host.doc.data[host.doc.screen][id]
	if row.kind=="frame" and y>.24 and y<.76:return 0
	return -1 if y<.5 else 1

func _allow(pt:Vector2,value:Variant,id:String,b:Control)->bool:
	marker.hide()
	if not value is Dictionary or value.get("type")!="ef_ui_layers" or value.get("owner")!=host.get_instance_id():return false
	var page:Dictionary=host.doc.data[host.doc.screen]
	if id!="" and (Layout.locked(page,id) or not host.canvas.regions.has(id)):return false
	for key in value.ids:
		if key==id or Layout.is_ancestor(page,key,id):return false
	var zone:=_zone(pt,id,b)
	owner_id=id
	marker.position=host.get_global_transform().affine_inverse()*b.get_global_rect().position
	if zone>0:marker.position.y+=b.size.y-2
	marker.size=Vector2(b.size.x,b.size.y if zone==0 else 2.)
	marker.color=Color(S.ACCENT,.23 if zone==0 else 1.)
	marker.show()
	return true

func _drop(pt:Vector2,value:Variant,id:String,b:Control)->void:
	if not _allow(pt,value,id,b):return
	marker.hide()
	move(value.ids,id,_zone(pt,id,b))

func move(ids:Dictionary,id:String,zone:int)->void:
	host.finish_edit()
	var issue:String=host.doc.reparent(ids,id,zone,host.canvas.regions,host._base,host.canvas.bounds)
	if issue!="":
		host._notify(issue,S.GOLD)
		return
	var page:Dictionary=host.doc.data[host.doc.screen]
	for ancestor in Layout.lineage(page,host.doc.selected):host._folded[host.doc.screen+ancestor]=false
	host._build_rows()
	host._changed()
	host.scroller.ensure_control_visible.call_deferred(host.rows[host.doc.selected])
	host.canvas.grab_focus()
	host._notify("已更新层级与布局顺序，可撤销")
