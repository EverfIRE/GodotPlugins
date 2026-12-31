@tool
extends Control
## Bind gameplay in the host via the action signal or widget(stable_id).
signal action(id:String)
signal edited(id:String,value:Variant)
const Design:=preload("design.gd")
var visuals:=preload("composition.gd").new()
var player_keys:=Design.Keys.new()
var rest:={}
var _boxes:={}
@export var layout:Dictionary={"canvas":{}}
# Keep texture references visible to Godot's selected-scene dependency scanner.
@export_storage var surface_dependencies:Array[Resource]=[]
@export_storage var image_dependencies:Array[Texture2D]=[]
@export_storage var runtime_dependencies:Array[Script]=[]

func _ready()->void:
	visuals.requested.connect(action.emit)
	visuals.edited.connect(edited.emit)
	resized.connect(_refresh)
	_refresh()

func present(_screen:String,data:Dictionary)->void:
	layout=data
	if is_node_ready():_refresh()

func _refresh()->void:
	if size.x<=0 or size.y<=0:return
	rest.clear()
	_boxes.clear()
	visuals.apply(self,layout,Design.HOME,_boxes,rest,{})

func regions()->Dictionary:
	return _boxes.duplicate()

func bounds()->Rect2:
	return Rect2(Vector2.ZERO,size)

func widget(id:String)->Control:
	return visuals.nodes.get(id)

func set_data(values:Dictionary)->void:
	visuals.set_data(values)

func emit_event(key:String)->void:
	visuals.emit_event(key)

func play_effect(id:String,fx:String)->bool:
	return visuals.play_effect(id,fx)

func _unhandled_key_input(event:InputEvent)->void:
	if Engine.is_editor_hint() or visuals.designing or not is_visible_in_tree():return
	if not event is InputEventKey or not event.pressed or event.echo:return
	var focus:=get_viewport().gui_get_focus_owner()
	if focus is LineEdit or focus is TextEdit:return
	if visuals.activate_hotkey(player_keys.action(event)):get_viewport().set_input_as_handled()

func play(id:String)->bool:
	return visuals.play(id)

func load_design(path:String)->String:
	var result:=Design.read(path)
	if result.error=="":present(Design.HOME,result.data)
	return result.error

func move_layers(ids:Dictionary,output:Dictionary)->void:
	for id in ids:
		if not rest.has(id) or not visuals.nodes.has(id):continue
		var node:Control=visuals.nodes[id]
		var frame:=Transform2D.IDENTITY
		if visuals._bases.has(id):frame=visuals._frames[layout.canvas[id].frame]
		var rect:=Design.place(node,visuals._bases.get(id,rest[id]),layout,Design.HOME,id,size,frame)
		_boxes[id]=rect
		output[id]=rect
		if visuals._members.has(id):_move_pins(id,frame*node.get_transform())

func _move_pins(id:String,transform:Transform2D)->void:
	for child in visuals._members[id]:
		var control:Control=visuals.nodes[child]
		if layout.canvas[child].get("anchor",-1)>=0:
			Design.place(control,visuals._bases[child],layout,Design.HOME,child,size,transform)
		if visuals._members.has(child):_move_pins(child,transform*control.get_transform())
