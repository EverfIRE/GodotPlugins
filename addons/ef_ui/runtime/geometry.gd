@tool
extends RefCounted
## Native geometry service. The portable implementation uses the same input
## and output types on platforms without a prebuilt extension.
const MAX_DEPTH:=16
const Widgets:=preload("widgets.gd")
const Reactions:=preload("reactions.gd")
const EventBus:=preload("event_bus.gd")
const Effects:=preload("effects.gd")
const Surface:=preload("surface.gd")
const Keys:=preload("input_map.gd")
const Motion:=preload("motion.gd")
const FLOWS:={"0":"自由布局","1":"横向排列","2":"纵向排列","3":"网格排列"}
const LINKS:={"":"仅发送动作","toggle":"切换显隐","show":"显示","hide":"隐藏","play":"播放动效","enable":"启用","disable":"禁用"}
const FIELDS:={"text":"文本","value":"数值","visible":"是否可见","checked":"勾选","disabled":"禁用"}
const SIZE:=Vector2(1280,720)
const BASE:={"x":0.0,"y":0.0,"scale":1.0}
const OPTIONAL := {"visible":true,"locked":false,"anchor":-1,"sx":1.0,"sy":1.0,"tint":"ffffff","opacity":1.0,"icon":"","icon_scale":1.0,"badge":true,"order":0,
	"font_px":0,"justify":-1,"rounding":-1,"ink":"","fill":"","hover_fill":"","down_fill":"","edge":"","line":-1,"shadow":0,"outline":0,"fit":0,"alias":"","paint":{},"events":[],"effects":{},"hotkey":"","surface":{},"reactions":[],"motion":{},"binding":{},"link":{},"percent":true,"bar_base":"","bar_fill":""}

static var _solver
static var _tried:=false
static func backend(native:=true):
	if native and not _tried and not ClassDB.class_exists(&"EFUILayout"):
		_tried=true
		if OS.get_name() in ["Windows","Android"]:
			GDExtensionManager.load_extension("res://addons/ef_ui/ef_ui.gdextension")
	if native and ClassDB.class_exists(&"EFUILayout"):return ClassDB.instantiate(&"EFUILayout")
	return Portable.new()

static func native_ready()->bool:
	return ClassDB.class_exists(&"EFUILayout")

static func parent_id(id:String)->String:
	return id.get_slice(".",0) if id.contains(".") else ""

static func container(page:Dictionary,id:String)->String:
	return page.get(id,{}).get("frame",parent_id(id))

static func is_custom(id:String)->bool:
	return id.begins_with("widget_")

static func lineage(page:Dictionary,id:String)->Array:
	var result:=[]
	var parent:=container(page,id)
	while parent!="" and result.size()<MAX_DEPTH:
		result.append(parent)
		parent=container(page,parent)
	return result

static func is_ancestor(page:Dictionary,ancestor:String,child:String)->bool:
	if ancestor=="" or ancestor==child:return false
	for depth in MAX_DEPTH:
		child=container(page,child)
		if child=="":break
		if child==ancestor:return true
	return false

static func shown(page:Dictionary,id:String)->bool:
	for depth in MAX_DEPTH+1:
		if not page.get(id,{}).get("visible",true):return false
		id=container(page,id)
		if id=="":return true
	return false

static func locked(page:Dictionary,id:String)->bool:
	for depth in MAX_DEPTH+1:
		if page.get(id,{}).get("locked",false):return true
		id=container(page,id)
		if id=="":return false
	return true

static func children(page:Dictionary)->Dictionary:
	var result:={}
	for key in page:
		var owner:=container(page,key)
		result.get_or_add(owner if page.has(owner) else "",[]).append(key)
	return result

## Flatten the top-to-bottom draw hierarchy once. Descendants stay within
## their parent layer, including when a deep child has a high local order.
static func priorities(page:Dictionary)->Dictionary:
	if not _solver:_solver=backend()
	if _solver.has_method("priorities"):return _solver.priorities(page)
	return Portable.new().priorities(page)

static func pin(index:int)->Vector2:
	return Vector2(index%3,index/3)*.5

static func _number(value:Variant,low:float,high:float)->bool:
	return (value is float or value is int) and is_finite(value) and value>=low and value<=high

## A child's natural frame follows its parent. Offsets and pinned anchors use
## page space, so a 10px nudge is still 10px inside a scaled parent.
static func place(control:Control,base:Rect2,data:Dictionary,screen:String,id:String,extent:Vector2,
		frame:=Transform2D.IDENTITY,rest:Dictionary={},available:=true)->Rect2:
	var options:Dictionary=data.get(screen,{}).get(id,BASE)
	if control.has_meta(Effects.ACTIVE):Effects.prepare(control,options)
	var animation:Motion
	if control.has_meta(&"ef_track"):
		animation=control.get_meta(&"ef_track")
		if options.get("motion",{}).is_empty():
			animation.detach()
			animation=null
			control.remove_meta(&"ef_track")
		else:animation.prepare()
	var offset := Vector2(options.x,options.y)*extent/SIZE
	control.size=base.size
	var natural:=frame*base
	rest[id]=natural
	var dim := control.size.max(Vector2.ONE)*frame.get_scale()
	var stretch:=Vector2(options.get("sx",1.),options.get("sy",1.))
	var anchor:=int(options.get("anchor",-1))
	var rounded:=frame==Transform2D.IDENTITY or offset!=Vector2.ZERO or anchor>=0
	if not _solver:_solver=backend()
	var rect:Rect2=_solver.solve(natural,dim,extent,offset,stretch,options.scale,anchor,rounded)
	control.scale=rect.size/dim
	var origin:=rect.position
	control.position=frame.affine_inverse()*origin + control.pivot_offset*(control.scale-Vector2.ONE)
	EventBus.place(control,available and options.get("visible",true))
	var tint:=Color(options.get("tint","ffffff"))
	tint.a=options.get("opacity",1.)
	control.modulate=tint
	if options.has("motion") and not is_custom(id) and not options.motion.is_empty():
		if not animation:
			var ancestor:Node=control
			while ancestor and not ancestor.has_meta(&"ef_designer"):ancestor=ancestor.get_parent()
			animation=Motion.new(control,ancestor!=null)
			control.set_meta(&"ef_track",animation)
			control.set_meta(&"ef_track_id",id)
		animation.bind(options.motion)
	if control.has_meta(Effects.ACTIVE):Effects.resume(control)
	return rect

class Portable:
	func priorities(page:Dictionary)->Dictionary:
		var tree:={}
		for key in page:
			var owner:String=page[key].get("frame",key.get_slice(".",0) if key.contains(".") else "")
			tree.get_or_add(owner if page.has(owner) else "",[]).append(key)
		var rank:={}
		var seq:=0
		var groups:={}
		for id in page:
			groups[id]=seq
			seq+=1
		for group in tree.values():
			group.sort_custom(func(a,b):
				var left:int=page[a].get("order",0)
				var right:int=page[b].get("order",0)
				return left<right or (left==right and groups[a]<groups[b]))
			group.reverse()
		var pending:Array=tree.get("",[]).duplicate()
		while not pending.is_empty():
			var key:String=pending.pop_back()
			if rank.has(key):continue
			rank[key]=rank.size()+1
			if tree.has(key):pending.append_array(tree[key])
		return rank

	var _boxes:={}
	var _locks:={}
	var _orders:={}
	var _lines:=[[],[]]

	func solve(base:Rect2,content:Vector2,extent:Vector2,offset:Vector2,stretch:Vector2,factor:float,anchor:int,rounded:bool)->Rect2:
		var raw:=content.max(Vector2(.001,.001))*stretch.max(Vector2(.001,.001))
		var span:=raw*minf(factor,minf(extent.x/raw.x,extent.y/raw.y))
		var center:=base.get_center() if anchor<0 else extent*Vector2(anchor%3,anchor/3)*.5
		var origin:=center+offset-span*.5
		if rounded:origin=origin.round()
		return Rect2(origin.clamp(Vector2.ZERO,(extent-span).max(Vector2.ZERO)),span)

	func prepare(boxes:Dictionary,locks:Dictionary,orders:Dictionary)->void:
		_boxes=boxes.duplicate()
		_locks=locks.duplicate()
		_orders=orders.duplicate()

	func pick(point:Vector2)->String:
		var found:=""
		for id in _boxes:
			if _locks.has(id) or not _boxes[id].has_area() or not _boxes[id].has_point(point):continue
			var diff:int=_orders.get(id,0)-_orders.get(found,0)
			if found=="" or diff>0 or (diff==0 and _boxes[id].get_area()<=_boxes[found].get_area()):found=id
		return found

	func begin_drag(exclude:Dictionary,safe:Rect2)->void:
		for i in 2:
			_lines[i]=[safe.position[i],safe.get_center()[i],safe.end[i]]
			for id in _boxes:
				if exclude.has(id) or not _boxes[id].has_area():continue
				var r:Rect2=_boxes[id]
				_lines[i].append_array([r.position[i],r.get_center()[i],r.end[i]])
			_lines[i].sort()

	func snap(box:Rect2,delta:Vector2,tolerance:float)->Vector4:
		var result:=Vector4(delta.x,delta.y,INF,INF)
		for i in 2:
			if absf(delta[i])<tolerance/5.:
				result[i]=0.
				continue
			var nearest:=tolerance
			for at in [box.position[i],box.get_center()[i],box.end[i]]:
				for line in _lines[i]:
					var d:=absf(line-(at+delta[i]))
					if d<nearest:
						nearest=d
						result[i]=line-at
						result[i+2]=line
		return result

	func enclosed(box:Rect2)->PackedStringArray:
		var ids:=PackedStringArray()
		for id in _boxes:
			if not _locks.has(id) and _boxes[id].has_area() and box.encloses(_boxes[id]):ids.append(id)
		return ids

	func flow(sizes:PackedVector2Array,extent:Vector2,mode:int,gap:float,padding:float,columns:int,align:int)->PackedVector2Array:
		var points:=PackedVector2Array()
		if sizes.is_empty():return points
		var cols:=sizes.size() if mode==1 else (1 if mode==2 else clampi(columns,1,sizes.size()))
		var row_count:=ceili(float(sizes.size())/cols)
		var tracks:=[[],[]]
		tracks[0].resize(cols)
		tracks[1].resize(row_count)
		for widths in tracks:widths.fill(0.)
		for i in sizes.size():
			tracks[0][i%cols]=maxf(tracks[0][i%cols],sizes[i].x)
			tracks[1][i/cols]=maxf(tracks[1][i/cols],sizes[i].y)
		for axis in 2:
			var track:Array=tracks[axis]
			var length:=gap*(track.size()-1)
			for span in track:length+=span
			var cursor:=padding+maxf(0.,extent[axis]-padding*2.-length)*align*.5
			for i in track.size():
				var span:float=track[i]
				track[i]=cursor+span*.5
				cursor+=span+gap
		for i in sizes.size():points.append(Vector2(tracks[0][i%cols],tracks[1][i/cols]))
		return points

	func arrange(ids:Dictionary,axis:int,mode:int)->Dictionary:
		var rows:=[]
		var result:={}
		var bounds:=Rect2()
		var length:=0.
		for id in _boxes:
			if _locks.has(id) or not ids.has(id) or not _boxes[id].has_area():continue
			bounds=_boxes[id] if rows.is_empty() else bounds.merge(_boxes[id])
			rows.append(id)
			length+=_boxes[id].size[axis]
		if rows.size()<2:return result
		rows.sort_custom(func(a,b):return _boxes[a].position[axis]<_boxes[b].position[axis])
		var cursor:=bounds.position[axis]
		var gap:=(bounds.size[axis]-length)/(rows.size()-1)
		for id in rows:
			var r:Rect2=_boxes[id]
			var target:=cursor if mode==3 else bounds.position[axis]+(bounds.size[axis]-r.size[axis])*(mode*.5)
			result[id]=target-r.position[axis]
			cursor+=r.size[axis]+gap
		return result

static func publish(data:Dictionary,path:String,version:int,validator:Callable,reader:Callable)->String:
	var issue:String = validator.call(data)
	if not issue.is_empty():return issue
	var dest := ProjectSettings.globalize_path(path)
	var temp := "%s.%d-%d.tmp"%[dest,OS.get_process_id(),Time.get_ticks_usec()]
	var output := FileAccess.open(temp,FileAccess.WRITE)
	if not output:return "无法创建临时布局 · "+error_string(FileAccess.get_open_error())
	var raw := JSON.stringify({"version":version,"pages":data},"  ",false,true)+"\n"
	output.store_string(raw)
	output.flush()
	var error := output.get_error()
	output.close()
	if error!=OK or FileAccess.get_file_as_string(temp)!=raw or not reader.call(temp).error.is_empty():
		DirAccess.remove_absolute(temp)
		return "写入校验失败，原布局已保留"
	var status := DirAccess.rename_absolute(temp,dest)
	if status!=OK:
		DirAccess.remove_absolute(temp)
		return "无法保存界面 · "+error_string(status)
	return ""

static func valid_image(key:String)->bool:
	return key.begins_with("res://") and key.simplify_path()==key and not key.contains("..") and key.get_extension().to_lower() in ["png","jpg","jpeg","svg","webp","ctex"] and ResourceLoader.exists(key,"Texture2D")

static func valid_transform(o:Dictionary)->bool:
	if not o.get("alias","") is String or o.get("alias","").length()>64:return false
	if not Effects.valid(o.get("effects",{})) or not Surface.valid(o.get("surface",{})):return false
	if not Widgets.valid_paint(o.get("paint",{})):return false
	for key in ["visible","locked","badge","percent"]:
		if not o.get(key,true) is bool:return false
	if not _number(o.get("x"),-SIZE.x,SIZE.x) or not _number(o.get("y"),-SIZE.y,SIZE.y):return false
	if not _number(o.get("scale"),.15,5.):return false
	for key in ["sx","sy"]:
		if not _number(o.get(key,1.),.05,20.):return false
	if not _number(o.get("opacity",1.),.05,1.) or not _number(o.get("icon_scale",1.),.2,2.):return false
	var anchor:Variant=o.get("anchor",-1)
	var order:Variant=o.get("order",0)
	if not _number(anchor,-1,8) or int(anchor)!=anchor or not _number(order,-100,100) or int(order)!=order:return false
	for key in ["tint","ink","fill","hover_fill","down_fill","edge","bar_base","bar_fill"]:
		var value:Variant=o.get(key,"ffffff")
		if not value is String or value.length()!=6 or not Color.html_is_valid(value):return false
	for key in ["font_px","justify","rounding","line","shadow","outline","fit"]:
		var value:Variant=o.get(key,OPTIONAL[key])
		var limit:int={"font_px":160,"justify":2,"rounding":100,"line":32,"shadow":64,"outline":20,"fit":2}[key]
		if not _number(value,OPTIONAL[key],limit) or int(value)!=value:return false
	return true

static func binding_choices(kind:String)->Dictionary:
	var opts:={"visible":FIELDS.visible}
	if kind in ["label","button","check","input"]:opts.text=FIELDS.text
	if kind in ["progress","slider"]:opts.value=FIELDS.value
	if kind in ["check","button"]:opts.disabled=FIELDS.disabled
	if kind=="check":opts.checked=FIELDS.checked
	return opts

static func valid_widget(page:Dictionary,id:String,standalone:bool)->bool:
	var row:Dictionary=page[id]
	if not Reactions.valid(page,id,standalone):return false
	if row.has("frame"):
		var parent:Variant=row.frame
		var depth:=0
		while parent!="":
			depth+=1
			if not parent is String or parent==id or depth>MAX_DEPTH:return false
			var frame:Variant=page.get(parent)
			if not frame is Dictionary or frame.get("kind")!="frame":return false
			parent=frame.get("frame","")
		if row.frame=="":return false
		if not _number(row.get("home_x"),-8192,8192) or not _number(row.get("home_y"),-8192,8192):return false
	if row.kind=="frame":
		for key in ["fw","fh"]:
			if not _number(row.get(key),1.,8192.):return false
		for key in ["flow","gap","padding","columns","align"]:
			var n:Variant=row.get(key,1 if key=="columns" else 0)
			var maximum:int={"flow":3,"gap":300,"padding":400,"columns":128,"align":2}[key]
			if not _number(n,1. if key=="columns" else 0.,maximum) or int(n)!=n:return false
	if not Motion.valid(row.get("motion",{})):return false
	var binding:Variant=row.get("binding",{})
	if not binding is Dictionary:return false
	if not binding.is_empty():
		if not standalone or not binding_choices(row.kind).has(binding.get("prop")):return false
		var name:Variant=binding.get("key")
		if not name is String or name.is_empty() or name.length()>64:return false
	var link:Variant=row.get("link",{})
	if not link is Dictionary:return false
	if not link.is_empty():
		if row.kind not in ["button","check"] or not LINKS.has(link.get("effect")) or link.effect=="":return false
		var dest:Variant=page.get(link.get("target"))
		if not dest is Dictionary or not dest.has("kind"):return false
		if link.effect in ["disable","enable"] and dest.kind not in ["button","check"]:return false
	return true
