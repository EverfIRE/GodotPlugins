@tool
extends Control
## Scroll coordinates are in row space. Even a large library only paints visible rows.
const Art=preload("../items/art.gd")
const S=Art.S
const API=preload("../../runtime/loot_api.gd")
const H:=56
var host
var sc:ScrollContainer
var rows:Array[Vector2i]=[]
var folded:={}
var hover:=-1
var _target:=-1
var _header:Control

func setup(owner_view,parent:Control):
	host=owner_view
	_header=Control.new()
	_header.custom_minimum_size.y=30
	_header.draw.connect(_head)
	parent.add_child(_header)
	sc=S.scroll(parent)
	S.add(sc,self,true)
	name="LootHierarchy"
	focus_mode=FOCUS_ALL
	texture_filter=TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
	mouse_default_cursor_shape=CURSOR_POINTING_HAND
	sc.get_v_scroll_bar().value_changed.connect(func(_v):queue_redraw())
	resized.connect(_header.queue_redraw)
	mouse_exited.connect(func():hover=-1;_target=-1;queue_redraw())

func rebuild(reveal:=false):
	rows.clear()
	var pool:Dictionary=host.doc.pool()
	if not pool.is_empty():
		rows.append(Vector2i(-1,-1))
		for g in pool.groups.size():
			rows.append(Vector2i(g,-1))
			if folded.has(g):continue
			for e in pool.groups[g].entries.size():rows.append(Vector2i(g,e))
	custom_minimum_size.y=H*rows.size()
	host._header()
	queue_redraw()
	if reveal:ensure.call_deferred()

func ensure():
	if not is_inside_tree():return
	var i:=rows.find(Vector2i(host.doc.g,host.doc.e))
	if i<0:return
	if i*H<sc.scroll_vertical:sc.scroll_vertical=i*H
	elif (i+1)*H>sc.scroll_vertical+sc.size.y:sc.scroll_vertical=ceili((i+1)*H-sc.size.y)

func _head():
	var labels:=["池 / 组 / 物品","权重","判定率","轮次 / 数量"]
	var xs:=[8,size.x-284,size.x-212,size.x-125]
	for i in labels.size():
		if i==1 and size.x<505:continue
		_header.draw_string(S.font(),Vector2(xs[i],20),labels[i],HORIZONTAL_ALIGNMENT_LEFT if i==0 else HORIZONTAL_ALIGNMENT_CENTER,76,12,S.FAINT)

func _draw():
	if rows.is_empty():return
	var pool:Dictionary=host.doc.pool()
	var first:=floori(sc.scroll_vertical/float(H))
	for i in range(first,mini(first+ceili(sc.size.y/H)+1,rows.size())):
		var g:=rows[i].x
		var e:=rows[i].y
		var y:=i*H
		var active:bool=host.doc.g==g and host.doc.e==e
		var parent:Dictionary=pool.groups[g] if e>=0 else pool
		var row:Dictionary=parent.entries[e] if e>=0 else (pool.groups[g] if g>=0 else pool)
		var item:Dictionary=host.item_index.get(row.item_id,{}) if e>=0 else {}
		var enabled:bool=row.get("enabled",true) and parent.get("enabled",true)
		var color:=S.ACCENT if g<0 else (S.SKY if e<0 else Art.COLORS.get(item.get("rarity",""),S.RED))
		var left:=0 if g<0 else (15 if e<0 else 42)
		var area:=Rect2(left,y+2,size.x-left-2,H-4)
		if g>=0:
			var tail:bool=e==parent.entries.size()-1 if e>=0 else g==pool.groups.size()-1
			draw_line(Vector2(left-9,y),Vector2(left-9,y+(H/2 if tail else H)),S.LINE)
			draw_line(Vector2(left-9,y+H/2),Vector2(left-1,y+H/2),S.LINE)
			if e>=0 and g<pool.groups.size()-1:draw_line(Vector2(6,y),Vector2(6,y+H),S.LINE)
		var bg:=S.CARD if e<0 else S.PANE
		if active:bg=bg.lerp(S.ACCENT,.11)
		elif i==hover:bg=S.HOVER
		draw_style_box(S.box(bg,7,S.ACCENT if i==_target else (Color(S.ACCENT,.58) if active else S.CLEAR)),area)
		if active:draw_style_box(S.box(S.ACCENT,2),Rect2(left+1,y+13,3,H-26))
		if not enabled:color=S.FAINT
		var x:=left+11
		if g>=0 and e<0:
			draw_texture(S.ic("right" if folded.has(g) else "down",S.SUB,15),Vector2(x-4,y+20))
			x+=15
		var tile:=Rect2(x,y+11,34,34)
		draw_style_box(S.box(Color(color,.11),7),tile)
		if not item.is_empty():
			var icon:=Art.texture(item.icon)
			var dim:=icon.get_size()
			dim*=29/maxf(dim.x,dim.y)
			draw_texture_rect(icon,Rect2(tile.get_center()-dim*.5,dim),false,Color(1,1,1,1 if enabled else .42))
		else:draw_texture(S.ic("warn" if e>=0 else ("brand" if g<0 else "box"),color,20),tile.position+Vector2(7,7))
		x+=43
		var available:=size.x-x-(284 if size.x>=505 else 212)
		var title:String=item.get("name","物品已丢失") if e>=0 else row.name
		var hint:String=row.item_id if e>=0 else API.MODES.get(row.mode,"未知")+"  ·  "+("%d 组"%pool.groups.size() if g<0 else "%d 项"%row.entries.size())
		var weighted:bool=g>=0 and parent.mode=="weighted"
		if size.x<505 and weighted:hint="权重 %d  ·  "%row.weight+hint
		var ink:=color if e>=0 or g<0 else S.INK
		draw_string(S.font(true),Vector2(x,y+24),title if title!="" else "未命名",HORIZONTAL_ALIGNMENT_LEFT,maxf(available,10),14,ink if enabled else S.FAINT)
		draw_string(S.font(false,e>=0),Vector2(x,y+42),hint if enabled else "已停用",HORIZONTAL_ALIGNMENT_LEFT,maxf(available,10),12,S.FAINT)
		if size.x>=505:
			draw_string(S.font(false,true),Vector2(size.x-284,y+33),str(int(row.weight)) if weighted else "—",HORIZONTAL_ALIGNMENT_CENTER,76,13,S.SUB if weighted and enabled else S.FAINT)
		var rate:float=clampf(row.chance,0,100)
		var tint:=S.FAINT if not enabled else (S.ACCENT if rate>=100 else S.GOLD)
		draw_string(S.font(true,true),Vector2(size.x-212,y+28),S.dec(row.chance,4)+"%",HORIZONTAL_ALIGNMENT_CENTER,76,13,tint)
		draw_style_box(S.box(S.LINE,2),Rect2(size.x-202,y+36,56,3))
		if enabled and rate>0:draw_style_box(S.box(tint,2),Rect2(size.x-202,y+36,maxf(2,rate*.56),3))
		var qty:="× %d"%row.rolls if e<0 else ("× %d"%row.min if row.min==row.max else "%d – %d"%[row.min,row.max])
		draw_string(S.font(false,true),Vector2(size.x-125,y+33),qty,HORIZONTAL_ALIGNMENT_CENTER,76,14,S.INK if enabled else S.FAINT)
		var key:="plus" if e<0 else ("more" if i==hover else "drag")
		draw_texture(S.ic(key,S.ACCENT if i==hover else S.SUB,17),Vector2(size.x-32,y+19))

func _get_tooltip(at:Vector2)->String:
	var i:=floori(at.y/H)
	if i<0 or i>=rows.size():return ""
	var loc:=rows[i]
	if at.x>size.x-46:return ("添加掉落组" if loc.x<0 else "添加掉落物") if loc.y<0 else "替换、排序、移除"
	if loc.x>=0 and loc.y<0 and at.x<43:return "展开或折叠本组"
	var row:Dictionary=host.doc.pool()
	if loc.x>=0:row=row.groups[loc.x]
	if loc.y>=0:row=row.entries[loc.y]
	if loc.y>=0:return row.item_id+"  ·  拖动调整组内顺序"
	return row.name+"  ·  "+row.id

func _choose(i:int):
	var loc:=rows[i]
	host.select_node(loc.x,loc.y)

func _gui_input(event):
	if event is InputEventKey and event.pressed:
		var i:=rows.find(Vector2i(host.doc.g,host.doc.e))
		if i<0:return
		if event.keycode in [KEY_UP,KEY_DOWN]:
			_choose(clampi(i+(-1 if event.keycode==KEY_UP else 1),0,rows.size()-1))
		elif event.keycode==KEY_RIGHT and host.doc.g>=0:
			folded.erase(host.doc.g)
			rebuild()
		elif event.keycode==KEY_LEFT and host.doc.g>=0:
			if host.doc.e>=0:host.select_node(host.doc.g,-1)
			else:folded[host.doc.g]=true;rebuild()
		else:return
		accept_event()
	elif event is InputEventMouseMotion:
		var next:=floori(event.position.y/H)
		if next!=hover:hover=next;queue_redraw()
	elif event is InputEventMouseButton and event.pressed and event.button_index in [MOUSE_BUTTON_LEFT,MOUSE_BUTTON_RIGHT]:
		var i:=floori(event.position.y/H)
		if i<0 or i>=rows.size():return
		accept_event()
		grab_focus()
		var loc:=rows[i]
		if event.position.x<43 and loc.x>=0 and loc.y<0:
			if folded.has(loc.x):folded.erase(loc.x)
			else:folded[loc.x]=true
			if host.doc.g==loc.x and host.doc.e>=0:host.select_node(loc.x,-1)
			rebuild()
			return
		_choose(i)
		if event.button_index==MOUSE_BUTTON_RIGHT:host.node_actions()
		elif event.position.x>size.x-46:
			if loc.x<0:host.add_group()
			elif loc.y<0:host.pick_items()
			else:host.node_actions()
		elif event.double_click:host.show_details()

func _get_drag_data(at:Vector2)->Variant:
	var i:=floori(at.y/H)
	if i<1 or i>=rows.size() or at.x>=size.x-46:return null
	var box:=PanelContainer.new()
	box.add_theme_stylebox_override("panel",S.box(S.CARD,6,S.ACCENT,12,8))
	S.label(box,_get_tooltip(Vector2(60,at.y)),13,S.INK)
	set_drag_preview(box)
	return {"owner":get_instance_id(),"from":rows[i]}

func _can_drop_data(at:Vector2,data:Variant)->bool:
	var i:=floori(at.y/H)
	_target=-1
	queue_redraw()
	if not data is Dictionary or data.get("owner")!=get_instance_id() or i<1 or i>=rows.size():return false
	var src:Vector2i=data.from
	var dest:=rows[i]
	if src==dest or (src.y<0)!=(dest.y<0) or (src.y>=0 and src.x!=dest.x):return false
	_target=i
	return true

func _drop_data(at:Vector2,data:Variant):
	if not _can_drop_data(at,data):return
	var dest:=rows[_target]
	host.select_node(data.from.x,data.from.y)
	host.move_selected(dest.y-data.from.y if dest.y>=0 else dest.x-data.from.x)

func _notification(what):
	if what==NOTIFICATION_DRAG_END or what==NOTIFICATION_MOUSE_EXIT:
		_target=-1
		queue_redraw()
