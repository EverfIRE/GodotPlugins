@tool
extends RefCounted
## Map facets are an index over effective objects, not a second authoring store.
const S = preload("../skin.gd")
const Lib = preload("res://addons/ef_world/runtime/library.gd")
const SITES := "res://workshop_data/sites.json"
const ALL := "全部地图"
const FILTERS := ["全部内容","未绑定地图","搜索点未指定","关联角色","关联物品","关联能力"]
const META := "story_atlas"
const RESOURCES := {"actor":"角色","item":"物品","ability":"能力"}

class PointMap extends Control:
	signal picked(key:String)
	var points := {}
	var labels := {}
	var linked := {}
	var selected := ""
	var hover := ""
	var bounds := Rect2()
	var zoom := 1.0
	var offset := Vector2.ZERO

	func setup(data:Dictionary,used:Dictionary,key:String):
		custom_minimum_size.y = 185
		size_flags_vertical = Control.SIZE_EXPAND_FILL
		mouse_filter = Control.MOUSE_FILTER_STOP
		clip_contents = true
		selected = key
		linked = used
		for id in data:
			if not data[id].has("point"): continue
			var p:Vector2 = data[id].point
			bounds = Rect2(p,Vector2.ZERO) if points.is_empty() else bounds.expand(p)
			points[id] = p
			labels[id] = data[id].title
		mouse_exited.connect(func():
			hover = ""
			queue_redraw()
		)

	func _scale() -> float:
		return zoom * minf((size.x-38)/maxf(1,bounds.size.x),(size.y-38)/maxf(1,bounds.size.y))

	func screen(id:String) -> Vector2:
		return size*0.5 + offset + (points[id]-bounds.get_center()) * _scale()

	func _draw():
		draw_rect(Rect2(Vector2.ZERO,size),S.BG)
		var step := _scale()*20
		if step>10:
			var origin := size*0.5 + offset - bounds.get_center()*_scale()
			var x := fposmod(origin.x,step)
			var y := fposmod(origin.y,step)
			while x<size.x:
				draw_line(Vector2(x,0),Vector2(x,size.y),S.PANE)
				x+=step
			while y<size.y:
				draw_line(Vector2(0,y),Vector2(size.x,y),S.PANE)
				y+=step
		for id in points:
			var p := screen(id)
			draw_circle(p,6,S.BG,true,-1,true)
			draw_circle(p,4,S.ACCENT if id in linked else S.SKY,true,-1,true)
		for id in [selected,hover]:
			if id in points:
				var p := screen(id)
				draw_circle(p,8,S.GOLD,false,2,true)
				draw_circle(p,4,S.GOLD,true,-1,true)
		if hover in points or selected in points:
			var active := hover if hover in points else selected
			var p := screen(active)
			var title:String = labels[active]
			var w := minf(size.x-10,S.font().get_string_size(title,HORIZONTAL_ALIGNMENT_LEFT,-1,12).x+16)
			var xy := Vector2(clampf(p.x-w*.5,4,size.x-w-4),p.y-33 if p.y>36 else p.y+10)
			draw_rect(Rect2(xy,Vector2(w,21)),S.HOVER)
			draw_string(S.font(),xy+Vector2(8,15),title,HORIZONTAL_ALIGNMENT_LEFT,w-12,12,S.INK)

	func _gui_input(event:InputEvent):
		if event is InputEventMouseMotion and (event.button_mask & MOUSE_BUTTON_MASK_MIDDLE):
			offset += event.relative
			queue_redraw()
			return
		if not event is InputEventMouse: return
		var nearest := 12.0
		hover = ""
		for id in points:
			var dist := screen(id).distance_to(event.position)
			if dist<nearest:
				hover = id
				nearest = dist
		mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND if hover!="" else Control.CURSOR_ARROW
		queue_redraw()
		if not event is InputEventMouseButton or not event.pressed: return
		if event.button_index==MOUSE_BUTTON_LEFT and hover!="":
			picked.emit(hover)
		elif event.button_index in [MOUSE_BUTTON_WHEEL_UP,MOUSE_BUTTON_WHEEL_DOWN]:
			var next := clampf(zoom*(1.3 if event.button_index==MOUSE_BUTTON_WHEEL_UP else 1/1.3),1,15)
			var pivot:Vector2 = event.position-size*.5
			offset = pivot - (pivot-offset)*next/zoom if next>1.0 else Vector2.ZERO
			zoom = next
			accept_event()
		elif event.button_index==MOUSE_BUTTON_LEFT and event.double_click:
			offset = Vector2.ZERO
			zoom = 1.0

static func catalog(_host) -> Dictionary:
	var data:={}
	if not FileAccess.file_exists(SITES):return data
	var rows=JSON.parse_string(FileAccess.get_file_as_string(SITES))
	if not rows is Array:return data
	for row in rows:
		if not row is Dictionary or not row.get("id") is String:continue
		var record:={"map":str(row.get("map","")),"title":str(row.get("label",row.id))}
		var pos:Variant=row.get("anchor")
		if pos is Array and pos.size()==3 and (pos[0] is float or pos[0] is int) and (pos[2] is float or pos[2] is int):
			record.point=Vector2(pos[0],pos[2])
		data[row.id]=record
	return data

static func _site(o:Dictionary) -> String:
	if o.kind=="事件" and o.get("event")=="search.completed":
		return str(o.get("filter",{}).get("site_id",""))
	return ""

static func _items(term:Dictionary,keys:Array):
	if term.get("source")=="item" and term.get("key","")!="": keys.append(term.key)
	for child in term.get("children",[]): _items(child,keys)

static func associations(host,o:Dictionary,data:Dictionary) -> Dictionary:
	var result := {}
	for kind in RESOURCES:
		var ids := []
		if o.get(kind,"")!="": ids.append(o[kind])
		if kind=="item":
			for action in o.get("actions",[]):
				if action.get("op")=="item": ids.append(action.get("key",""))
			for field in ["condition","keep_if"]: _items(o.get(field,{}),ids)
		var titles := PackedStringArray()
		for id in ids:
			var title:String = host.catalogs[kind].get(id,id)
			if not title in titles: titles.append(title)
		if not titles.is_empty(): result[RESOURCES[kind]] = "、".join(titles)
	if not result.has("角色") and o.get("speaker","")!="": result["角色"] = o.speaker
	var id := _site(o)
	if id!="": result["搜索点"] = data.get(id,{}).get("title",id)
	return result

static func _jump(host,id:String):
	host.switch(0)
	host.select(id)

static func generate(host,id:String,record:Dictionary):
	var o := Lib.create("事件","搜索 · "+str(record.title))
	o.map = record.map
	o.event = "search.completed"
	o.filter = {"site_id":id}
	host.add_object(o,"",Vector2.INF)

static func bind_site(host,object_id:String,site_id:String,record:Dictionary):
	var o:Dictionary = host.doc.objects.get(object_id,{})
	if o.get("kind")!="事件" or o.get("event")!="search.completed": return
	var next:Dictionary = o.get("filter",{}).duplicate(true)
	next.site_id = site_id
	host.edit("关联搜索点 · " + record.title,func():
		host.doc.raw[object_id].filter = next
		host.doc.raw[object_id].map = record.map
	)
	host.notify("已将「%s」关联至%s" % [o.name,record.title])

static func _link(host,anchor:Button,key:String,record:Dictionary):
	var options := {}
	for o in host.doc.objects.values():
		if o.kind=="事件" and o.get("event")=="search.completed" and _site(o)!=key:
			options[o.id] = "%s · %s · %s" % [o.name,o.get("map","未绑定"),o.get("filter",{}).get("site_id","任意点")]
	if options.is_empty():
		host.notify("没有其他搜索完成事件，可直接新建。",S.GOLD)
		return
	host.ui.choices(anchor,options,func(id):
		var o:Dictionary = host.doc.objects[id]
		var apply := func(): bind_site(host,id,key,record)
		if _site(o)!="" or (o.get("map","")!="" and o.map!=record.map):
			host.ui.confirm("改绑搜索点","将「%s」改为 %s · %s，保留其他过滤条件。" % [o.name,record.map,record.title],"改绑",apply)
		else: apply.call()
	,"",true)

static func _picker(host,row:Node,items:Dictionary,view:Dictionary,field:String):
	var b := S.btn(row,items.get(view[field],view[field]),"down",Callable(),"选择筛选条件","outline")
	b.clip_text = true
	b.custom_minimum_size.x = 140
	b.pressed.connect(func(): host.ui.choices(b,items,func(key):
		view[field] = key
		if field=="filter" and key==FILTERS[1]: view.map = ALL
		if field=="map" and key!=ALL and view.filter==FILTERS[1]: view.filter = FILTERS[0]
		view.site = ""
		view.erase("zoom")
		view.erase("offset")
		host.refresh()
	,view[field],true))

static func render(host,parent:VBoxContainer):
	S.clear(parent)
	if not host.has_meta(META): host.set_meta(META,{"map":ALL,"filter":FILTERS[0],"query":"","site":""})
	var view:Dictionary = host.get_meta(META)
	var data := catalog(host)
	var maps := {ALL:host.doc.objects.size()}
	for site in data.values():
		if site.map!="":maps[site.map]=0
	var linked := {}
	var rows := []
	for o in host.doc.objects.values():
		var region := str(o.get("map",""))
		if region!="": maps[region] = maps.get(region,0)+1
		var site := _site(o)
		if site!="":
			linked[site] = linked.get(site,0)+1
			if not site in data: data[site] = {"map":region,"title":site + " · 未收录"}
		var refs := associations(host,o,data)
		rows.append({"o":o,"region":region,"site":site,"refs":refs,"query":(JSON.stringify(o)+str(refs)).to_lower()})
	if not maps.has(view.map): view.map = ALL
	if not data.has(view.site): view.site = ""
	for key in maps: maps[key] = "%s  ·  %d" % [key,maps[key]]
	var wrap := S.panel(parent,S.BG,12,10)
	wrap.size_flags_vertical = Control.SIZE_EXPAND_FILL
	var body := S.col(wrap,9)
	var toolbar := S.row(body,7)
	S.icon(toolbar,"target",S.ACCENT,19)
	S.label(toolbar,"地点与关联",16,S.INK,true)
	_picker(host,toolbar,maps,view,"map")
	var filters := {}
	for key in FILTERS: filters[key] = key
	_picker(host,toolbar,filters,view,"filter")
	var search := S.entry(toolbar,view.query,"搜索内容、角色、物品或地点…")
	search.clear_button_enabled = true
	S.btn(toolbar,"重置","undo",func():
		host.remove_meta(META)
		host.refresh()
	)
	var split := S.row(body,10)
	split.size_flags_vertical = Control.SIZE_EXPAND_FILL
	var map_panel := S.panel(split,S.PANE,10,10,7,S.EDGE)
	S.fill(map_panel)
	map_panel.size_flags_stretch_ratio = 1.1
	var area := S.col(map_panel,7)
	var top := S.row(area)
	var visible := {}
	var pins := 0
	for id in data:
		if view.map==ALL or data[id].map==view.map:
			visible[id] = data[id]
			if data[id].has("point"): pins+=1
	S.cut(S.label(top,"搜索点  ·  %d" % visible.size(),14,S.INK,true))
	var pick_site := func(key):
		view.site = "" if key==view.site else key
		view.filter = FILTERS[0]
		view.query = ""
		host.refresh()
	if view.site!="": S.btn(top,"全部地点","cross",pick_site.bind(""),"清除选中地点","tint",S.ACCENT,26)
	if pins>=2:
		var map := PointMap.new()
		area.add_child(map)
		map.setup(visible,linked,view.site)
		map.zoom = view.get("zoom",1.0)
		map.offset = view.get("offset",Vector2.ZERO)
		map.picked.connect(func(key):
			view.zoom = map.zoom
			view.offset = map.offset
			pick_site.call(key)
		)
		S.note(area,"%s · %d 个设计点位   绿点已关联，滚轮缩放，中键平移。未计运行时偏移。" % [view.map,pins],S.FAINT,12)
	else: S.note(area,"当前地图缺少可对照的坐标，仅显示列表。")
	var sites_scroll := S.scroll(area)
	sites_scroll.custom_minimum_size.y = 80
	var site_list := S.col(sites_scroll,3)
	S.fill(site_list)
	var result := S.panel(split,S.PANE,10,10,7,S.EDGE)
	S.fill(result)
	var right := S.col(result,7)
	if view.site!="":
		var record:Dictionary = data[view.site]
		S.note(right,record.title,S.ACCENT,15)
		var subtitle:String = record.map + "   ·   " + view.site
		if record.has("point"): subtitle += "   ·   X %.1f   Z %.1f" % [record.point.x,record.point.y]
		S.note(right,subtitle,S.SUB)
		var actions := S.row(right)
		S.btn(actions,"生成搜索事件","plus",generate.bind(host,view.site,record),"添加到当前剧情图，之后可连线","primary")
		var link := S.btn(actions,"关联已有事件","link",Callable(),"仅显示搜索完成事件","outline")
		link.pressed.connect(_link.bind(host,link,view.site,record))
		S.line(right)
	var heading := S.label(right,"",14,S.INK,true)
	var results := S.col(S.scroll(right),5)
	S.fill(results)
	var update := func(text:String):
		view.query = text
		var query := text.strip_edges().to_lower()
		S.clear(site_list)
		S.clear(results)
		for id in visible:
			var record:Dictionary = visible[id]
			if query!="" and not (str(record.title)+id+str(record.get("mount",""))).to_lower().contains(query): continue
			var caption := str(record.title) + ("   ·   %d" % linked[id] if linked.has(id) else "")
			var b := S.btn(site_list,caption,"link" if id in linked else "target",pick_site.bind(id),record.map+"  ·  "+id,"tint" if id==view.site else "quiet",S.ACCENT,29)
			b.alignment = HORIZONTAL_ALIGNMENT_LEFT
			b.clip_text = true
			if id==view.site: sites_scroll.ensure_control_visible.call_deferred(b)
		if not site_list.get_child_count(): S.note(site_list,"暂无匹配的搜索点。",S.FAINT)
		var count := 0
		for row in rows:
			if (query!="" and not row.query.contains(query)) or (view.map!=ALL and row.region!=view.map): continue
			if view.site!="" and row.site!=view.site: continue
			if view.filter==FILTERS[1] and row.region!="": continue
			if view.filter==FILTERS[2] and (row.o.get("event")!="search.completed" or row.site!=""): continue
			if view.filter.begins_with("关联") and not row.refs.has(view.filter.substr(2)): continue
			var panel := S.col(S.panel(results,S.CARD,9,7,6),3)
			var title := S.row(panel,5)
			S.chip(title,row.o.kind,S.SKY)
			var b := S.btn(title,row.o.name,"",_jump.bind(host,row.o.id),row.o.id+"  ·  定位到剧情图","ink",S.INK,27)
			b.clip_text = true
			b.alignment = HORIZONTAL_ALIGNMENT_LEFT
			S.fill(b)
			S.btn(title,"","next",_jump.bind(host,row.o.id),"跳转对象","quiet",S.SUB,27)
			var line := [row.region if row.region!="" else "未绑定地图"]
			for kind in row.refs: line.append(kind+"  "+row.refs[kind])
			S.note(panel,"   ·   ".join(line),S.SUB,12)
			count += 1
		heading.text = "关联内容  ·  %d" % count
		if count==0: S.note(results,"没有匹配的内容。可更换地图或清除筛选。",S.FAINT)
	search.text_changed.connect(update)
	update.call(view.query)
