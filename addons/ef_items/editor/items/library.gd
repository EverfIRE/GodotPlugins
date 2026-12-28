@tool
extends Control
## Only draw rows inside the visible scroll range, regardless of catalog size.
const Art=preload("art.gd")
const S=Art.S
const Items=preload("res://addons/ef_items/runtime/item_api.gd")
const H:=62
var host
var rows:=[]
var hover:=-1
var sc:ScrollContainer
var native = ClassDB.instantiate(&"EFItemRuntime") if ClassDB.class_exists(&"EFItemRuntime") else null
var indexed:=false
var terms:={}

func update_row(index:int):
	terms.erase(index)
	if native and indexed:native.update_row(index,host.doc.data.items[index],host.index)

var _next:=0

func invalidate():
	indexed=false
	terms.clear()
	_next=0
	set_process(native==null)

func _process(_delta):
	# Build the search index over several idle frames. Searching sooner fills missing rows.
	if native or not is_visible_in_tree():return
	var items:Array=host.doc.data.items
	var start:=Time.get_ticks_usec()
	while _next<items.size():
		search_text(_next,items[_next])
		_next+=1
		if Time.get_ticks_usec()-start>900:return
	set_process(false)

func search_text(i:int,a:Dictionary)->String:
	if not terms.has(i):
		var text:String=a.name+" "+a.id+" "+" ".join(a.tags)
		for b in a.bindings:
			text+=" "+b.ability_id+" "+host.index.get(b.ability_id,{}).get("name","")
		terms[i]=text.to_lower()
	return terms[i]

func setup(parent,owner_view):
	host=owner_view
	sc=parent
	S.add(sc,self,true)
	texture_filter=TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
	mouse_default_cursor_shape=CURSOR_POINTING_HAND
	sc.get_v_scroll_bar().value_changed.connect(func(_v):queue_redraw())
	sc.resized.connect(queue_redraw)
	mouse_exited.connect(func():hover=-1;queue_redraw())

func refresh(reveal:bool):
	rows.clear()
	var q:String=host.search.text.strip_edges().to_lower()
	var items:Array=host.doc.data.items
	if native:
		if not indexed:
			native.index_rows(items,host.index)
			indexed=true
		rows=native.search(q,host.kind,host.favorites,host.favs_only)
	else:
		for i in items.size():
			var a:Dictionary=items[i]
			if host.kind!="" and host.kind!=a.kind:continue
			if host.favs_only and not host.favorites.has(a.id):continue
			if q!="" and not search_text(i,a).contains(q):continue
			rows.append(i)
	custom_minimum_size.y=rows.size()*H
	queue_redraw()
	if reveal:call_deferred("ensure")

func ensure():
	if not is_inside_tree():return
	var n:=rows.find(host.doc.current)
	if n<0:return
	if sc.scroll_vertical>n*H:sc.scroll_vertical=n*H
	elif sc.scroll_vertical+sc.size.y<(n+1)*H:sc.scroll_vertical=ceili((n+1)*H-sc.size.y)

func adjacent(diff:int):
	if rows.is_empty():return
	var i:=rows.find(host.doc.current)
	host.choose(rows[clampi(i+diff,0,rows.size()-1)])

func _draw():
	if sc==null:return
	var first:=floori(sc.scroll_vertical/float(H))
	for i in range(first,mini(first+ceili(sc.size.y/H)+1,rows.size())):
		var row:int=rows[i]
		var a:Dictionary=host.doc.data.items[row]
		var y:=i*H
		var selected:bool=row==host.doc.current
		var c:Color=Art.COLORS.get(a.rarity,S.SUB)
		if selected or i==hover:
			draw_style_box(S.box(S.PANE.lerp(S.ACCENT,.12) if selected else S.HOVER,8),Rect2(0,y+1,size.x,H-3))
		if selected:draw_style_box(S.box(S.ACCENT,2),Rect2(0,y+16,3,30))
		draw_style_box(S.box(S.BG.lerp(c,.15),8,Color(c,.3)),Rect2(12,y+10,41,41))
		var tex:=Art.texture(a.icon)
		var dims:=tex.get_size()
		dims*=35.0/maxf(dims.x,dims.y)
		draw_texture_rect(tex,Rect2(Vector2(32.5,y+30.5)-dims/2,dims),false)
		var x:=size.x-94
		draw_string(S.font(true),Vector2(64,y+26),a.name if a.name!="" else "未命名",HORIZONTAL_ALIGNMENT_LEFT,x,15,S.ACCENT if selected else S.INK)
		draw_string(S.font(),Vector2(64,y+46),Items.KINDS[a.kind]+"  ·  "+Items.RARITY.get(a.rarity,"未知"),HORIZONTAL_ALIGNMENT_LEFT,x+12,12,c)
		if host.favorites.has(a.id) or i==hover:
			draw_texture(S.ic("star",S.GOLD if host.favorites.has(a.id) else S.SUB,16),Vector2(size.x-26,y+13))
		elif not a.bindings.is_empty():
			draw_texture(S.ic("link",S.FAINT,13),Vector2(size.x-35,y+24))
			draw_string(S.font(false,true),Vector2(size.x-22,y+35),str(a.bindings.size()),HORIZONTAL_ALIGNMENT_CENTER,18,12,S.FAINT)

func _gui_input(event):
	if event is InputEventMouseMotion:
		var n:=floori(event.position.y/H)
		if n!=hover:hover=n;queue_redraw()
	if event is InputEventMouseButton and event.pressed:
		if event.button_index not in [MOUSE_BUTTON_LEFT,MOUSE_BUTTON_RIGHT]:return
		var n:=floori(event.position.y/H)
		if n<0 or n>=rows.size():return
		accept_event()
		if event.button_index==MOUSE_BUTTON_LEFT and event.position.x>=size.x-32:
			host.favorite(host.doc.data.items[rows[n]].id)
		else:
			host.choose(rows[n],event.button_index==MOUSE_BUTTON_LEFT)
			if event.button_index==MOUSE_BUTTON_RIGHT:host.more()
