@tool
extends RefCounted
## Percent, X, Y, opacity percent, scale percent, rotation degrees.
## Only running tracks own a tween. Layout remains the single rest pose.
const TRIGGERS:={"enter":"显示时","hover":"悬停时","press":"按下时","manual":"由动作播放"}
const EASING:={"smooth":"平滑","out":"减速","in":"加速","linear":"匀速"}
const PRESETS:={"fade":"淡入","rise":"上滑淡入","pop":"弹性出现","tap":"按压反馈","shake":"左右晃动","turn":"旋转出现"}
const LIMITS:=[[0,100],[-4096,4096],[-4096,4096],[0,100],[1,500],[-1080,1080]]
const OWNER:=&"_ef_default_motion"
const ACTIVE:=&"_ef_active_effect"
var node:Control
var config:Dictionary
var tween:Tween
var origin:Vector2
var stretch:Vector2
var opacity:float
var preview:=false
var progress:=-1.
var rest_angle:=0.
var transient:=false
var effect_id:=""
var override_track:={}

static func preset(id:String)->Dictionary:
	var frames:Array=[[0.,0.,0.,0.,100.,0.],[100.,0.,0.,100.,100.,0.]]
	match id:
		"rise":frames[0][2]=36.
		"turn":frames[0][5]=-35.;frames[0][4]=70.
		"pop":
			frames[0][4]=55.
			frames.insert(1,[68.,0.,0.,100.,111.,0.])
		"tap":
			frames[0][3]=100.
			frames.insert(1,[38.,0.,2.,85.,89.,0.])
		"shake":
			frames[0][3]=100.
			for i in range(1,5):frames.insert(i,[i*20.,(1. if i%2 else -1.)*(12.-i*2),0.,100.,100.,0.])
	return {"keys":frames,"ms":180. if id=="tap" else 400.,"ease":"smooth","trigger":"press" if id=="tap" else "enter"}

static func valid(data:Variant)->bool:
	if not data is Dictionary:return false
	if data.is_empty():return true
	if not TRIGGERS.has(data.get("trigger")) or not EASING.has(data.get("ease")):return false
	if typeof(data.get("ms")) not in [TYPE_FLOAT,TYPE_INT] or not (data.ms>=40 and data.ms<=10000):return false
	var points:Variant=data.get("keys")
	if not points is Array or points.size()<2 or points.size()>101:return false
	var last:=-1.
	for point in points:
		if not point is Array or point.size()!=6:return false
		for j in 6:
			if typeof(point[j]) not in [TYPE_FLOAT,TYPE_INT] or not is_finite(point[j]) or point[j]<LIMITS[j][0] or point[j]>LIMITS[j][1]:return false
		if point[0]<=last or point[0]!=roundf(point[0]):return false
		last=point[0]
	return points[0][0]==0 and last==100.

static func sample(track:Dictionary,percent:float)->Array:
	var frames:Array=track["keys"]
	var i:=1
	while i+1<frames.size() and frames[i][0]<percent:i+=1
	var a:Array=frames[i-1]
	var b:Array=frames[i]
	var t:=clampf((percent-a[0])/float(b[0]-a[0]),0.,1.)
	match track.ease:
		"smooth":t=t*t*(3.-2.*t)
		"out":t=1.-(1.-t)*(1.-t)
		"in":t*=t
	var result:=[percent]
	for k in range(1,6):result.append(lerpf(a[k],b[k],t))
	return result

func _init(widget:Control,design:bool,temporary:=false)->void:
	node=widget
	preview=design
	transient=temporary
	if transient:
		rebase()
		return
	node.set_meta(OWNER,self)
	node.mouse_entered.connect(_trigger.bind("hover"))
	node.visibility_changed.connect(_visible)
	if node is BaseButton:node.button_down.connect(_trigger.bind("press"))

func _visible()->void:
	if node.is_visible_in_tree():_trigger("enter")
	else:stop()

func _trigger(reason:String)->void:
	if not preview and override_track.is_empty() and config.get("trigger")==reason:play()

func prepare()->void:
	node.rotation=rest_angle
	node.position=origin
	node.scale=stretch
	node.modulate.a=opacity

func bind(track:Dictionary)->void:
	var first:=config.is_empty()
	if not first and config!=track:stop(false)
	config=track
	rebase()
	if first and node.is_visible_in_tree():_trigger("enter")

func rebase()->void:
	origin=node.position
	stretch=node.scale
	opacity=node.modulate.a
	rest_angle=node.rotation
	if progress>=0.:seek(progress)

func seek(percent:float)->void:
	progress=percent
	var pose:=sample(config if override_track.is_empty() else override_track,percent)
	var center:=node.size*.5-node.pivot_offset
	node.scale=stretch*(pose[4]*.01)
	node.rotation=rest_angle+deg_to_rad(pose[5])
	node.position=origin+(center*stretch).rotated(rest_angle)-(center*node.scale).rotated(node.rotation)+Vector2(pose[1],pose[2])
	node.modulate.a=opacity*pose[3]*.01

func play()->void:
	stop()
	if config.is_empty() or not node.is_inside_tree():return
	_start(config.ms)

## Only one track owns the transform at any time. An event has priority over
## automatic triggers such as the same button's default down animation.
func activate(id:String,track:Dictionary,autoplay:bool)->void:
	stop()
	effect_id=id
	override_track=track
	node.set_meta(ACTIVE,self)
	if transient:node.visibility_changed.connect(_visible)
	if autoplay:
		_start(track.ms)
		tween.finished.connect(stop,CONNECT_ONE_SHOT)

func _start(ms:float)->void:
	seek(0.)
	tween=node.create_tween()
	tween.tween_method(seek,0.,100.,ms*.001)

func stop(restore:=true)->void:
	if tween:tween.kill();tween=null
	progress=-1.
	if not override_track.is_empty():
		override_track={}
		effect_id=""
		if is_instance_valid(node):
			if node.has_meta(ACTIVE) and node.get_meta(ACTIVE)==self:node.remove_meta(ACTIVE)
			if transient and node.visibility_changed.is_connected(_visible):node.visibility_changed.disconnect(_visible)
	if restore and is_instance_valid(node):prepare()

func detach()->void:
	stop()
	if transient or not is_instance_valid(node):return
	if node.has_meta(OWNER) and node.get_meta(OWNER)==self:node.remove_meta(OWNER)
	node.mouse_entered.disconnect(_trigger)
	node.visibility_changed.disconnect(_visible)
	if node is BaseButton:node.button_down.disconnect(_trigger)
