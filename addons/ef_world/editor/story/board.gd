@tool
extends Control
const S=preload("../skin.gd")
const Lib=preload("res://addons/ef_world/runtime/library.gd")
const CARD:=Vector2(192,106)
const STEP:=Vector2(260,152)
const COLORS:={"剧情线":S.ACCENT,"篇章":S.ACCENT,"任务":S.SKY,"阶段":S.SKY,"对话":S.LILAC,"选择":S.GOLD,"线索":S.ORANGE,"事件":S.ACCENT,"计时":S.ORANGE,"奖励":S.GOLD,"结局":S.GREEN,"状态":S.SKY,"条件":S.ORANGE,"演出":S.LILAC}
const GLYPHS:={"剧情线":"chain","篇章":"library","任务":"target","阶段":"phase","对话":"person","选择":"grid","线索":"search","事件":"event","计时":"clock","奖励":"box","结局":"ok","状态":"inspect","条件":"filter","演出":"play"}
const PORT_COLOR:={"true":S.GREEN,"false":S.RED,"failed":S.RED,"unknown":S.GOLD,"choice":S.GOLD}
var host
var zoom:=1.0
var shift:=Vector2(40,120)
var hover:=""
var moving:=""
var start:Vector2
var from_pos:Vector2
var offset:Vector2
var wiring:=""
var pointer:Vector2
var panning:=false
var mini:=Rect2()
var mini_scale:=1.0
var mini_zero:=Vector2.ZERO

func _ready():
	clip_contents=true
	focus_mode=FOCUS_CLICK
	mouse_filter=MOUSE_FILTER_STOP
	mouse_exited.connect(func():hover="";queue_redraw())

func point(id:String)->Vector2:
	if moving==id:return offset
	var v:Array=host.doc.board.pos[id]
	return Vector2(v[0],v[1])

func bounds()->Rect2:
	var r:=Rect2()
	for id in host.doc.board.pos:
		var box:=Rect2(point(id),CARD)
		r=box if not r.has_area() else r.merge(box)
	return r if r.has_area() else Rect2(Vector2.ZERO,CARD)

func fit():
	var r:=bounds()
	zoom=clampf(minf((size.x-64)/r.size.x,(size.y-90)/r.size.y),.24,1.1)
	shift=(size*.5-r.get_center()*zoom).round()
	queue_redraw()

func home():
	zoom=clampf((size.x-64)/960,.68,1.1)
	var id:String=host.doc.board.entry
	var origin:=point(id) if host.doc.board.pos.has(id) else Vector2.ZERO
	shift=(Vector2(38,size.y*.47)-(origin+Vector2(0,CARD.y*.5))*zoom).round()
	queue_redraw()

func reveal(id:String,force:=false):
	if not host.doc.board.pos.has(id):return
	var middle:=point(id)+CARD*.5
	var clip:=Rect2(Vector2(15,18),size-Vector2(30,82))
	if force or not clip.encloses(Rect2(point(id)*zoom+shift,CARD*zoom)):
		if zoom<.6:zoom=.85
		shift=(size*.47-middle*zoom).round()
	queue_redraw()

func scale_at(by:float,p:Vector2):
	var pos:=(p-shift)/zoom
	zoom=clampf(zoom*by,.24,2.0)
	shift=(p-pos*zoom).round()
	queue_redraw()

func auto_layout():
	var positions:Dictionary=host.doc.board.pos
	var done:={}
	var first:=0
	for root in [host.doc.board.entry]+positions.keys():
		if done.has(root) or not positions.has(root):continue
		var pending:=[[root,0]]
		var levels:={}
		var end:=first
		while not pending.is_empty():
			var pair:Array=pending.pop_front()
			var id:String=pair[0]
			var x:int=pair[1]
			if done.has(id) or not positions.has(id):continue
			done[id]=true
			var y:int=levels.get(x,first)
			levels[x]=y+1
			end=maxi(y,end)
			host.doc.place(id,Vector2(x,y)*STEP)
			for e in host.doc.edges.get(id,[]):pending.append([e.to,x+1])
		first=end+1

func _draw():
	if not host or not host.doc.board:return
	draw_rect(Rect2(Vector2.ZERO,size),Color("101620"))
	var spacing:=24.0*zoom
	while spacing<16:spacing*=2
	var dots:=Color("253140")
	for y in range(int(fposmod(shift.y,spacing)),int(size.y),int(spacing)):
		for x in range(int(fposmod(shift.x,spacing)),int(size.x),int(spacing)):
			draw_circle(Vector2(x,y),1.0,dots)
	draw_set_transform(shift,0,Vector2.ONE*zoom)
	var loc:Dictionary=host.doc.board.pos
	for id in loc:
		for e in host.doc.edges.get(id,[]):
			if not loc.has(e.to):continue
			var chosen:bool=host.doc.selected in [id,e.to]
			var line_col:Color=PORT_COLOR.get(e.port,S.ACCENT if chosen else Color("536982"))
			if host.simulating and host.sim.completed.has(id) and (host.sim.completed.has(e.to) or host.sim.current==e.to):line_col=S.GREEN
			var a:=point(id)+Vector2(CARD.x,53)
			var b:=point(e.to)+Vector2(0,53)
			var path_y:=INF
			if b.x-a.x>230:
				for middle in loc:
					if middle in [id,e.to]:continue
					var card_box:=Rect2(point(middle),CARD).grow(13)
					if card_box.has_point(Geometry2D.get_closest_point_to_segment(card_box.get_center(),a,b)):
						path_y=minf(path_y,card_box.position.y-22)
			wire(a,b,line_col,2.6 if chosen else 1.8,path_y)
			if zoom>=.57 and e.port!="next":
				var caption:String=e.get("label","")
				if caption=="":caption=Lib.PORTS.get(e.port,e.port)
				var marker:=Vector2(lerpf(a.x,b.x,.5),path_y-12 if path_y!=INF else minf(a.y,b.y)-26)
				if path_y==INF and b.y>a.y+28:marker.y=b.y+9
				var w:=minf(108,S.font().get_string_size(caption,HORIZONTAL_ALIGNMENT_LEFT,-1,13).x+16)
				draw_style_box(S.box(S.BG,6,Color(line_col,.45)),Rect2(marker-Vector2(w/2,11),Vector2(w,22)))
				text_at(caption,marker+Vector2(-w/2+8,5),w-14,13,line_col)
	if wiring!="":wire(point(wiring)+Vector2(CARD.x,53),(pointer-shift)/zoom,S.ACCENT,2.5)
	for id in loc:
		if not host.doc.objects.has(id):continue
		var rect:=Rect2(point(id),CARD)
		if Rect2(-shift/zoom,size/zoom).grow(25).intersects(rect):card(id,rect)
	if host.doc.selected in loc and host.doc.objects.has(host.doc.selected):
		card(host.doc.selected,Rect2(point(host.doc.selected),CARD))
	draw_set_transform(Vector2.ZERO,0,Vector2.ONE)
	mini=Rect2()
	if loc.size()>2 and size.x>390 and size.y>300:overview()
	host.set_zoom(roundi(zoom*100))

func wire(a:Vector2,b:Vector2,color:Color,width:float,path_y:=INF):
	var points:=PackedVector2Array()
	var d:=clampf(absf(b.x-a.x)*.55,35,155)
	if path_y!=INF:
		var p1:=Vector2(a.x+54,path_y)
		var p2:=Vector2(b.x-54,path_y)
		for i in 17:points.push_back(a.bezier_interpolate(a+Vector2(40,0),p1-Vector2(36,0),p1,i/16.0))
		for i in 17:points.push_back(p2.bezier_interpolate(p2+Vector2(36,0),b-Vector2(40,0),b,i/16.0))
	elif b.x<a.x+8:
		var mid:=Vector2(lerpf(a.x,b.x,.5),minf(a.y,b.y)-89)
		for i in 17:points.push_back(a.bezier_interpolate(a+Vector2(75,0),a+Vector2(60,mid.y-a.y),mid,i/16.0))
		for i in 17:points.push_back(mid.bezier_interpolate(b+Vector2(-60,mid.y-b.y),b-Vector2(75,0),b,i/16.0))
	else:
		for i in 25:points.push_back(a.bezier_interpolate(a+Vector2(d,0),b-Vector2(d,0),b,i/24.0))
	draw_polyline(points,color,width,true)
	draw_colored_polygon(PackedVector2Array([b+Vector2(-5,0),b+Vector2(-15,-4),b+Vector2(-15,4)]),color)

func text_at(txt:String,p:Vector2,width:float,px:int,col:Color,bold:=false):
	var f:=S.font(bold)
	var t:=txt.replace("\n"," ").left(48)
	if f.get_string_size(t,HORIZONTAL_ALIGNMENT_LEFT,-1,px).x>width:
		while not t.is_empty() and f.get_string_size(t+"…",HORIZONTAL_ALIGNMENT_LEFT,-1,px).x>width:t=t.left(-1)
		t+="…"
	draw_string(f,p,t,HORIZONTAL_ALIGNMENT_LEFT,width,px,col)

func card(id:String,r:Rect2):
	var o:Dictionary=host.doc.objects[id]
	var p:=r.position
	var c:Color=COLORS[o.kind]
	var selected:bool=id==host.doc.selected
	var active:bool=host.simulating and host.sim.current==id
	var lit:bool=selected or active or hover==id
	var line:Color=S.ACCENT if selected else (c if lit else Color("39485f"))
	if active:line=S.GOLD
	if lit:draw_style_box(S.box(Color(line,.11),13),r.grow(4))
	draw_style_box(S.box(Color("202c3b") if lit else Color("1a2331"),10,line),r)
	draw_style_box(S.box(Color(c,.13),5),Rect2(p+Vector2(12,10),Vector2(23,23)))
	draw_texture(S.ic(GLYPHS[o.kind],c,16),p+Vector2(15,13))
	text_at(o.kind,p+Vector2(41,27),80,13,c,true)
	if host.doc.board.entry==id:text_at("入口",p+Vector2(149,27),35,12,S.ACCENT,true)
	elif active:text_at("执行中",p+Vector2(139,27),50,12,S.GOLD,true)
	elif host.simulating and host.sim.completed.has(id):draw_texture(S.ic("ok",S.GREEN,16),p+Vector2(159,13))
	elif o.has("template"):draw_texture(S.ic("link",S.SKY,16),p+Vector2(158,13))
	elif host.errors.has(id):draw_texture(S.ic("warn",S.RED,16),p+Vector2(158,13))
	text_at(o.name,p+Vector2(13,58),164,16,S.INK,true)
	draw_line(p+Vector2(13,71),p+Vector2(179,71),S.LINE,1)
	text_at(host.describe(o),p+Vector2(13,93),165,13,S.SUB)
	for side in [0,1]:
		if side==1 and Lib.ports(o.kind).is_empty():continue
		var pos:=p+Vector2(CARD.x*side,53)
		draw_circle(pos,6,S.BG,true,-1,true)
		draw_circle(pos,5,c,false,2,true)
		if lit or wiring!="":draw_circle(pos,2.5,c)

func overview():
	var b:=bounds().grow(28)
	mini=Rect2(size-Vector2(172,88),Vector2(158,74))
	mini_scale=minf((mini.size.x-8)/b.size.x,(mini.size.y-8)/b.size.y)
	mini_zero=mini.get_center()-b.get_center()*mini_scale
	draw_style_box(S.box(Color("131c29"),6,S.LINE),mini)
	for id in host.doc.board.pos:
		if not host.doc.objects.has(id):continue
		var col:Color=COLORS[host.doc.objects[id].kind] if id!=host.doc.selected else S.INK
		draw_rect(Rect2(mini_zero+point(id)*mini_scale,CARD*mini_scale),col)
	var view:=Rect2(mini_zero-shift/zoom*mini_scale,size/zoom*mini_scale).intersection(mini.grow(-3))
	if view.has_area():
		draw_rect(view,Color(S.ACCENT,.12))
		draw_rect(view,S.ACCENT,false,1)

func hit(p:Vector2)->String:
	var q:=(p-shift)/zoom
	for id in host.doc.board.pos:
		if Rect2(point(id),CARD).grow(9/zoom).has_point(q):return id
	return ""

func _gui_input(e):
	if e is InputEventMouseMotion:
		pointer=e.position
		if panning:shift+=e.relative
		elif moving!="":offset=from_pos+(pointer-start)/zoom
		var h:=hit(pointer)
		if hover!=h or panning or moving!="" or wiring!="":
			hover=h
			mouse_default_cursor_shape=CURSOR_POINTING_HAND if h!="" else CURSOR_MOVE
			queue_redraw()
		return
	if not e is InputEventMouseButton:return
	accept_event()
	pointer=e.position
	if e.pressed and e.button_index in [MOUSE_BUTTON_WHEEL_UP,MOUSE_BUTTON_WHEEL_DOWN]:
		scale_at(1.12 if e.button_index==MOUSE_BUTTON_WHEEL_UP else 1/1.12,pointer)
		return
	if not e.pressed:
		panning=false
		var target:=hit(pointer)
		var src:=wiring
		var id:=moving
		moving=""
		wiring=""
		if src!="":
			if target!="" and target!=src:host.connect_nodes(src,target)
			elif target=="":host.create_menu(null,src,(pointer-shift)/zoom)
		elif id!="" and start.distance_to(pointer)>3:
			host.edit("移动节点",func():host.doc.place(id,offset.snapped(Vector2(8,8))))
		queue_redraw()
		return
	grab_focus()
	if mini.has_point(pointer):
		shift=size*.5-(pointer-mini_zero)*zoom/mini_scale
		queue_redraw()
		return
	var id:=hit(pointer)
	if e.button_index==MOUSE_BUTTON_MIDDLE:
		panning=true
	elif e.button_index==MOUSE_BUTTON_RIGHT:
		if id=="":host.create_menu(null,"",(pointer-shift)/zoom)
		else:
			host.select(id,false)
			host.object_menu()
	elif e.button_index==MOUSE_BUTTON_LEFT:
		if id=="":
			if e.double_click:host.create_menu(null,"",(pointer-shift)/zoom)
			else:panning=true
			return
		if not host.doc.objects.has(id):return
		host.select(id,false)
		var dist:=((pointer-shift)/zoom).distance_to(point(id)+Vector2(CARD.x,53))
		if dist<14 and not Lib.ports(host.doc.objects[id].kind).is_empty():
			wiring=id
		elif e.double_click:host.inspector_visible(true)
		else:
			start=pointer
			from_pos=point(id)
			offset=from_pos
			moving=id
	queue_redraw()
