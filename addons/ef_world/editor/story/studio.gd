@tool
extends Control
const S=preload("../skin.gd")
const Layers=preload("../layers.gd")
const Doc=preload("document.gd")
const Lib=Doc.Lib
const Board=preload("board.gd")
const Inspector=preload("inspector.gd")
const Rehearsal=preload("rehearsal.gd")
const Story=preload("res://addons/ef_world/runtime/engine.gd")
const ClockPanel=preload("clock_panel.gd")
const PermissionPanel=preload("permission_panel.gd")
const Atlas=preload("atlas.gd")
const TABS:=["剧情图","步骤表","引用","试演","时钟","权限","地图"]
const ICONS:=["chain","phase","link","play","clock","shield","target"]
var doc:=Doc.new()
var ui:=Layers.new(self)
var sim:=Story.new()
var rehearsal:=Rehearsal.new()
var inspector:=Inspector.new()
var catalogs:={"item":{},"actor":{},"ability":{}}
## Optional host suggestions. Opening a story never creates or calls a handler.
var handler_ids:=PackedStringArray()
var sites:={}
var modal:ColorRect
var shade:ColorRect
var page:=0
var simulating:bool:
	get:return rehearsal.active
var graph:=Board.new()
var workspace:HBoxContainer
var aux:VBoxContainer
var manager
var sidebar:PanelContainer
var right:PanelContainer
var side_scroll:ScrollContainer
var controls:VBoxContainer
var search:LineEdit
var list:VBoxContainer
var facet:Button
var sheet:Button
var mode:="本图"
var only_stars:=false
var stars:=[]
var tabs:=[]
var count:Label
var state:Label
var notice:Label
var zoom_text:Label
var undo_btn:Button
var redo_btn:Button
var save_btn:Button
var center:VBoxContainer
var tools:HBoxContainer
var canvas:Control
var pages:ScrollContainer
var detail:VBoxContainer
var errors:={}
var diagnostics:=[]
var library_on:=true
var inspect_on:=true
var delay:=Timer.new()
var blink:=Timer.new()
var rootbar:HBoxContainer
var filters:Button
var start_path:=""
var empty:Control
var _last_width:=0

func _ready():
	name="StoryStudio"
	theme=S.palette()
	clip_contents=true
	mouse_filter=MOUSE_FILTER_STOP
	doc.open(start_path if start_path!="" else Lib.PATH)
	read_catalogs()
	if FileAccess.file_exists("user://story_favorites.json"):
		var v=JSON.parse_string(FileAccess.get_file_as_string("user://story_favorites.json"))
		if v is Dictionary and v.get("stars") is Array:stars=v.stars
	rehearsal.host=self
	inspector.host=self
	sim.configure(doc.data)
	add_child(delay)
	delay.one_shot=true
	delay.timeout.connect(autosave)
	add_child(blink)
	blink.one_shot=true
	blink.timeout.connect(_status)
	var frame:=S.panel(self,S.BG)
	frame.set_anchors_and_offsets_preset(PRESET_FULL_RECT)
	var layout:=S.col(frame,0)
	rootbar=S.row(S.panel(layout,S.PANE,10,7),4)
	S.btn(rootbar,"","library",toggle_library,"内容库   Ctrl+B")
	for i in TABS.size():
		tabs.append(S.btn(rootbar,TABS[i],ICONS[i],switch.bind(i),TABS[i],"quiet",S.ACCENT,34))
	S.gap(rootbar)
	state=S.label(rootbar,"",12,S.FAINT)
	undo_btn=S.btn(rootbar,"","undo",step.bind(false),"撤销   Ctrl+Z")
	redo_btn=S.btn(rootbar,"","redo",step.bind(true),"重做   Ctrl+Shift+Z")
	S.line(rootbar,true)
	S.btn(rootbar,"检查","ok",check,"检查引用、条件、权限和分支","ink",S.ACCENT)
	var more:=S.btn(rootbar,"","more",Callable(),"新建剧情、导入、导出与帮助")
	more.pressed.connect(file_menu.bind(more))
	save_btn=S.btn(rootbar,"保存","save",save,"写入项目   Ctrl+S","primary")
	S.line(layout)
	workspace=S.row(layout,0)
	workspace.size_flags_vertical=SIZE_EXPAND_FILL
	_library()
	_center()
	_right()
	aux=S.col(layout,0)
	aux.size_flags_vertical=SIZE_EXPAND_FILL
	aux.hide()
	S.line(layout)
	var foot:=S.row(S.panel(layout,S.PANE,12,4))
	S.icon(foot,"chain",S.ACCENT,16)
	notice=S.cut(S.label(foot,"",12,S.SUB))
	S.btn(foot,"操作指南","help",help,"F1","quiet",S.SUB,25)
	modal=_mask(.55)
	shade=_mask(.01)
	shade.gui_input.connect(func(e):
		if e is InputEventMouseButton and e.pressed:ui.hide_menu())
	resized.connect(_layout)
	visibility_changed.connect(_returned)
	activate.call_deferred()

func _mask(alpha:float)->ColorRect:
	var c:=ColorRect.new()
	c.color=Color(0,0,0,alpha)
	add_child(c)
	c.set_anchors_and_offsets_preset(PRESET_FULL_RECT)
	c.hide()
	return c

func _library():
	sidebar=S.panel(workspace,S.PANE,11,12)
	var body:=S.col(sidebar,9)
	var row:=S.row(body,6)
	S.label(row,"内容库",16,S.INK,true)
	count=S.label(row,"",12,S.FAINT,false,true)
	S.gap(row)
	filters=S.btn(row,"","star",toggle_stars,"仅显示收藏","quiet",S.GOLD,26)
	var make:=S.btn(row,"","plus",Callable(),"新建内容   Ctrl+N","tint",S.ACCENT,27)
	make.pressed.connect(create_menu.bind(make))
	search=S.entry(body,"","搜索名称、标签、ID…")
	search.size_flags_vertical=SIZE_SHRINK_CENTER
	search.clear_button_enabled=true
	search.text_changed.connect(func(_s):library())
	facet=S.btn(body,"","filter",Callable(),"按地图、角色、事件或类别查看","outline")
	facet.alignment=HORIZONTAL_ALIGNMENT_LEFT
	facet.pressed.connect(func():ui.choices(facet,{"本图":"当前剧情","全部":"全部内容","地图":"按地图","角色":"按角色","事件":"触发事件","任务":"任务与阶段","状态":"世界状态","标签":"按标签"},set_mode,mode))
	S.line(body)
	list=S.col(S.scroll(body),4)
	S.fill(list)
	S.line(body)
	var b:=S.btn(body,"新建剧情","plus",new_board,"建立独立的画布与流程入口","outline")
	S.center_contents(b)

func _center():
	center=S.col(workspace,0)
	S.fill(center)
	tools=S.row(S.panel(center,S.BG,10,9),4)
	sheet=S.btn(tools,"","down",Callable(),"切换剧情","ink",S.INK,32)
	sheet.clip_text=true
	sheet.alignment=HORIZONTAL_ALIGNMENT_LEFT
	S.fill(sheet)
	sheet.pressed.connect(choose_board)
	var sheet_options:=S.btn(tools,"","more",Callable(),"管理剧情")
	sheet_options.pressed.connect(func():ui.actions([["重命名剧情","edit",rename_board],["新建剧情","plus",new_board],["整理布局","grid",arrange],["移除画布","trash",remove_board,S.RED]],sheet_options))
	var add:=S.btn(tools,"添加","plus",Callable(),"新建节点或引用已有内容","outline")
	add.pressed.connect(create_menu.bind(add))
	S.btn(tools,"试演","play",play.bind(""),"从剧情入口开始   F6","tint")
	S.btn(tools,"","inspect",func():inspector_visible(not inspect_on),"显示或隐藏属性面板")
	S.line(center)
	canvas=Control.new()
	canvas.size_flags_vertical=SIZE_EXPAND_FILL
	center.add_child(canvas)
	graph.host=self
	canvas.add_child(graph)
	graph.set_anchors_and_offsets_preset(PRESET_FULL_RECT)
	empty=CenterContainer.new()
	empty.mouse_filter=MOUSE_FILTER_IGNORE
	canvas.add_child(empty)
	empty.set_anchors_and_offsets_preset(PRESET_FULL_RECT)
	var stack:=S.col(empty,16)
	S.label(stack,"从一个故事入口开始",18,S.INK,true)
	var b:=S.btn(stack,"新建剧情线","plus",create.bind("剧情线","",Vector2.ZERO),"","primary")
	S.center_contents(b)
	var pad:=S.panel(canvas,S.PANE,4,3,8,S.LINE)
	pad.set_anchors_and_offsets_preset(PRESET_BOTTOM_LEFT,PRESET_MODE_MINSIZE,12)
	pad.grow_vertical=GROW_DIRECTION_BEGIN
	var row:=S.row(pad,1)
	S.btn(row,"","minus",func():graph.scale_at(1/1.2,graph.size*.5),"缩小","quiet",S.SUB,26)
	zoom_text=S.label(row,"100%",12,S.SUB,false,true)
	zoom_text.custom_minimum_size.x=40
	zoom_text.horizontal_alignment=HORIZONTAL_ALIGNMENT_CENTER
	S.btn(row,"","plus",func():graph.scale_at(1.2,graph.size*.5),"放大","quiet",S.SUB,26)
	S.btn(row,"","expand",graph.fit,"显示全图   F","quiet",S.SUB,26)
	S.btn(row,"","target",focus_selected,"定位当前节点","quiet",S.SUB,26)
	S.btn(row,"","grid",arrange,"自动排列","quiet",S.SUB,26)
	pages=S.scroll(center)
	detail=S.col(pages,7)
	S.fill(detail)
	pages.hide()

func _right():
	right=S.panel(workspace,S.PANE,13,11)
	side_scroll=S.scroll(right)
	controls=S.col(side_scroll,10)
	S.fill(controls)

func read_catalogs():
	for k in catalogs:
		var key:String={"item":"items","actor":"characters","ability":"abilities"}[k]
		catalogs[k].clear()
		var path:="res://workshop_data/"+key+".json"
		if not FileAccess.file_exists(path):continue
		var data=JSON.parse_string(FileAccess.get_file_as_string(path))
		if data is Dictionary and data.get(key) is Array:
			for obj in data[key]:
				if obj is Dictionary and obj.get("id") is String and obj.get("name") is String:
					catalogs[k][obj.id]=obj.name
	sites.clear()
	var points:=Atlas.catalog(self)
	for id in points:sites[id]=points[id].title

func activate():
	if not is_inside_tree():return
	_layout()
	switch(0)
	graph.home.call_deferred()
	var previous:=doc.previous()
	if previous!="":
		ui.show("发现未保存的本地草稿","save",475,265,"恢复草稿",func():
			if not doc.recover(previous):ui.fail("草稿无法读取");return
			ui.close()
			refresh()
			graph.home())
		S.note(ui.body,"上次退出时有未写入剧情库的编辑。恢复后仍需手动保存。")
		S.btn(ui.body,"放弃这份草稿","trash",func():doc.discard(previous);ui.close(),"","ink",S.RED)
	if doc.read_error!="":notify(doc.read_error,S.RED)

func _returned():
	if not is_visible_in_tree() or not is_instance_valid(modal):return
	read_catalogs()
	if not doc.dirty and not modal.visible and not shade.visible and FileAccess.get_sha256(doc.path)!=doc.disk_hash:
		doc.reload_disk()
		after_change()
		graph.home.call_deferred()
	else:refresh()
	_layout.call_deferred()

func _exit_tree():
	if doc.dirty:doc.autosave()

func _layout():
	if not is_instance_valid(modal):return
	ui.resize_modal()
	ui.position_menu()
	var narrow:=size.x<1040
	if _last_width==0 and narrow:library_on=false
	if narrow and library_on and inspect_on:library_on=false
	_last_width=roundi(size.x)
	sidebar.custom_minimum_size.x=clampf(size.x*.187,205,290)
	right.custom_minimum_size.x=clampf(size.x*.251,310,414)
	sidebar.visible=library_on
	right.visible=inspect_on
	state.visible=size.x>=940
	for i in tabs.size():tabs[i].text=TABS[i] if size.x>900 or i==page else ""

func toggle_library():
	library_on=not library_on
	if size.x<1040 and library_on:inspect_on=false
	if page>=4:switch(0)
	_layout()

func inspector_visible(on:bool):
	inspect_on=on
	if on and size.x<1040:library_on=false
	_layout()

func set_zoom(percent:int):
	if is_instance_valid(zoom_text):zoom_text.text=str(percent)+"%"

func switch(i:int):
	if i==3 and not simulating:
		if not validate():check();return
		if doc.board.entry=="":notify("先设置剧情入口",S.GOLD);return
	if page==6 and i!=6:S.clear(aux)
	if page==3 and i!=3:rehearsal.running=false
	page=i
	workspace.visible=i<4
	aux.visible=i>=4
	if is_instance_valid(manager):
		aux.remove_child(manager)
		manager.queue_free()
		manager=null
	for j in tabs.size():
		var active:=j==i
		tabs[j].add_theme_stylebox_override("normal",S.box(Color(S.ACCENT,.12) if active else S.CLEAR,6,S.CLEAR,8,2))
		tabs[j].add_theme_color_override("font_color",S.ACCENT if active else S.SUB)
		tabs[j].icon=S.ic(ICONS[j],S.ACCENT if active else S.SUB)
	if i==6:
		refresh()
	elif i>=4:
		manager=ClockPanel.new() if i==4 else PermissionPanel.new()
		manager.size_flags_vertical=SIZE_EXPAND_FILL
		aux.add_child(manager)
		manager.setup(self)
	else:
		if i==3:
			inspector_visible(true)
			if not simulating and doc.board.entry!="":rehearsal.begin(doc.board.entry)
		refresh()
	_layout()

func _status():
	notice.add_theme_color_override("font_color",S.SUB)
	notice.text=doc.read_error if doc.read_error!="" else "%d 个对象   ·   %d 条连线     /     "%[doc.raw.size(),doc.data.links.size()]+["拖动节点右侧圆点连线，双击空白添加，滚轮缩放","按流程顺序检查目标和分支","点击引用查看来源或去向","试演进度独立，修改剧情后需重新开始","时间域、暂停策略与模拟","预设、权限与版本管理","选择搜索点创建或关联事件"][page]

func notify(message:String,color:=S.ACCENT):
	notice.text=message
	notice.tooltip_text=message
	notice.add_theme_color_override("font_color",color)
	blink.start(5.0)

func autosave():
	if doc.autosave()!=OK:notify("本机草稿写入失败",S.RED)

func edit(label:String,operation:Callable):
	doc.change(label,operation)
	after_change()

func after_change():
	delay.start(.7)
	rehearsal.active=false
	rehearsal.running=false
	sim.clock.configure(doc.data)
	errors.clear()
	refresh()
	if is_instance_valid(manager):manager.refresh()

func step(forward:bool):
	var label:=doc.step(forward)
	if label=="":return
	after_change()
	notify(("重做 · " if forward else "撤销 · ")+label)

func refresh():
	sheet.text=doc.board.name
	sheet.tooltip_text="切换剧情 · "+doc.board.name
	undo_btn.disabled=doc.history.is_empty()
	redo_btn.disabled=doc.future.is_empty()
	state.text="未保存" if doc.dirty else "已保存"
	state.add_theme_color_override("font_color",S.GOLD if doc.dirty else S.FAINT)
	if page==6:Atlas.render(self,aux)
	if page<4:
		canvas.visible=page in [0,3]
		pages.visible=not canvas.visible
		empty.visible=doc.board.pos.is_empty()
		library()
		graph.queue_redraw()
		if pages.visible:render_page()
		panel()
	if blink.is_stopped():_status()

func panel():
	var scroll:=side_scroll.scroll_vertical
	S.clear(controls)
	if page==3:rehearsal.render(controls)
	elif doc.objects.has(doc.selected):inspector.render(controls,doc.objects[doc.selected])
	else:S.note(controls,"选择内容查看属性。可从左侧内容库添加已有对象，或用顶部「添加」创建节点。")
	side_scroll.set_deferred("scroll_vertical",scroll)

func set_mode(key:String):
	mode=key
	library()

func toggle_stars():
	only_stars=not only_stars
	library()

func toggle_star(id:String):
	if stars.has(id):stars.erase(id)
	else:stars.append(id)
	Doc.Store.write({"stars":stars},"user://story_favorites.json")
	library()
	panel()

func describe(o:Dictionary)->String:
	match o.kind:
		"事件":
			var info:=str(o.get("filter",{}).get("site_id",""))
			return str(Lib.EVENTS.get(o.get("event",""),o.get("event","")))+(" · "+info if info!="" else " × "+str(int(o.get("count",1))))
		"对话":return catalogs.actor.get(o.get("actor",""),o.get("speaker","旁白"))
		"选择":return "%d 个选项"%doc.edges.get(o.id,[]).size()
		"条件":return "判断 · "+str(o.get("condition",{}).get("op","")).to_upper()
		"状态":return o.get("scope","全局")+" · "+o.get("life","存档永久")
		"计时":return o.get("domain","任务")+" · "+S.dec(o.get("duration",0))+" 秒"
		"奖励":return catalogs.item.get(o.get("item",""),"未选择物品")+" × "+str(int(o.get("amount",1)))
	if o.get("text","")!="":return o.text
	return o.get("map","") if o.get("map","")!="" else "未填写说明"

func library():
	S.clear(list)
	facet.text={"本图":"当前剧情","全部":"全部内容","地图":"按地图","角色":"按角色","事件":"触发事件","任务":"任务与阶段","状态":"世界状态","标签":"按标签"}[mode]
	filters.icon=S.ic("star",S.GOLD if only_stars else S.SUB)
	var groups:={}
	var n:=0
	var query:=search.text.strip_edges().to_lower()
	for o in doc.objects.values():
		if only_stars and not o.id in stars:continue
		if query!="" and not (JSON.stringify(o)+" "+describe(o)).to_lower().contains(query):continue
		if mode=="本图" and not doc.board.pos.has(o.id):continue
		if mode=="状态" and o.kind!="状态":continue
		if mode=="事件" and o.kind!="事件":continue
		if mode=="任务" and not o.kind in ["任务","阶段"]:continue
		var groups_for:Array=[o.kind]
		match mode:
			"本图":groups_for=[""]
			"地图":groups_for=[o.get("map","")]
			"角色":groups_for=[catalogs.actor.get(o.get("actor",""),o.get("speaker",""))]
			"事件":groups_for=[Lib.EVENTS.get(o.get("event",""),o.get("event",""))]
			"标签":groups_for=o.get("tags",[]) if not o.get("tags",[]).is_empty() else [""]
			"状态":groups_for=[o.get("scope","全局")]
		n+=1
		for g in groups_for:
			if not groups.has(g):groups[g]=[]
			groups[g].append(o)
	count.text=str(n)
	for g in groups:
		if mode!="本图":S.cut(S.label(list,("未分类" if g=="" else g)+"   "+str(groups[g].size()),12,S.FAINT,true))
		for o in groups[g]:
			var b:=S.btn(list,o.name,"",select.bind(o.id),o.kind+" · "+describe(o)+"\n"+o.id,"tint" if o.id==doc.selected else "quiet",S.ACCENT,35)
			b.icon=S.ic(Board.GLYPHS[o.kind],Board.COLORS[o.kind],16)
			b.alignment=HORIZONTAL_ALIGNMENT_LEFT
			b.clip_text=true
	if n==0:S.note(list,"没有匹配的内容。试试「全部内容」或清空筛选。",S.FAINT)


func select(id:String,follow:=true):
	if not doc.objects.has(id):return
	doc.selected=id
	if follow and not doc.board.pos.has(id) and doc.objects[id].kind!="状态" and page!=3:
		for b in doc.data.boards:
			if b.pos.has(id):
				doc.board_id=b.id
				doc.board=b
				break
	if page==3 and follow:switch(0)
	if follow:inspector_visible(true)
	side_scroll.scroll_vertical=0
	refresh()
	if follow:graph.reveal(id)

func focus_selected():
	graph.reveal(doc.selected,true)

func choose_board():
	var names:={}
	for b in doc.data.boards:names[b.id]=b.name
	ui.choices(sheet,names,open_board,doc.board_id)

func open_board(id:String):
	doc.board_id=id
	doc.selected=""
	doc.reindex()
	rehearsal.active=false
	mode="本图"
	search.clear()
	only_stars=false
	switch(0)
	graph.home.call_deferred()

func ask_text(title:String,value:String,action:Callable):
	var input:=LineEdit.new()
	ui.show(title,"edit",435,210,"确定",func():
		if input.text.strip_edges()=="":ui.fail("请输入名称");return
		ui.close()
		action.call(input.text.strip_edges()))
	S.add(ui.body,input,true)
	input.text=value
	ui.focus(input)

func new_board():
	ask_text("新建剧情","未命名剧情",func(title):
		var id:=Lib.uid("board")
		var o:=Lib.create("剧情线",title)
		edit("新建剧情",func():
			doc.data.boards.append({"id":id,"name":title,"pos":{o.id:[0,0]},"entry":o.id})
			doc.data.objects.append(o)
			doc.board_id=id
			doc.selected=o.id)
		open_board(id))

func rename_board():
	ask_text("重命名画布",doc.board.name,func(title):edit("重命名画布",func():doc.board.name=title))

func remove_board():
	if doc.data.boards.size()==1:notify("至少保留一张画布",S.GOLD);return
	ui.confirm("移除「"+doc.board.name+"」","画布布局将移除。所有对象和连线仍留在内容库中。","移除",func():
		edit("移除画布",func():doc.data.boards.erase(doc.board))
		open_board(doc.board_id),true)

func arrange():
	edit("整理布局",graph.auto_layout)
	graph.fit()

func free_point()->Vector2:
	var p:=Vector2.ZERO
	if doc.board.pos.has(doc.selected):p=graph.point(doc.selected)+Vector2(Board.STEP.x,0)
	elif not doc.board.pos.is_empty():p=(graph.size*.5-graph.shift)/graph.zoom-Board.CARD*.5
	for i in doc.board.pos.size()+1:
		var free:=true
		for id in doc.board.pos:
			if Rect2(graph.point(id),Board.CARD).grow(8).intersects(Rect2(p,Board.CARD)):
				free=false
				break
		if free:return p
		p.y+=Board.STEP.y
	return p

func create_menu(anchor=null,source:="",point:=Vector2.INF):
	var opts:={}
	for kind in Lib.KINDS:
		if source!="" and kind=="状态":continue
		opts[kind]=kind+"    "+{"剧情线":"故事入口","篇章":"大型叙事阶段","任务":"目标与日志","阶段":"进度节点","事件":"等待游戏信号","条件":"判断与分流","对话":"角色台词","选择":"玩家决策","线索":"发现记录","演出":"镜头或外部回执","计时":"等待与倒数","奖励":"发放物品","结局":"结束流程","状态":"独立世界事实"}[kind]
	opts["ref"]="引用已有对象…"
	opts["instance"]="创建模板实例…"
	opts["copy"]="复制已有内容…"
	ui.choices(anchor,opts,func(key):
		if key in ["ref","instance","copy"]:pick_existing(key,source,point)
		else:create(key,source,point),"",true)

func create(kind:String,source:="",point:=Vector2.INF):
	ask_text("新建"+kind,"新的"+kind,func(title):
		var o:=Lib.create(kind,title)
		if doc.objects.has(doc.selected) and doc.objects[doc.selected].has("map"):o.map=doc.objects[doc.selected].map
		add_object(o,source,point))

func pick_existing(how:String,source:="",point:=Vector2.INF):
	var opts:={}
	for o in doc.objects.values():
		if (source!="" or how=="ref") and o.kind=="状态":continue
		opts[o.id]=o.name+"  ·  "+o.kind+"  "+o.id.right(5)
	ui.choices(null,opts,func(id):reuse(id,how,source,point),"",true)

func reuse(id:String,how:String,source:="",point:=Vector2.INF):
	var src:Dictionary=doc.objects[id]
	if how=="ref":
		if not doc.board.pos.has(id):
			var p:=free_point() if point==Vector2.INF else point
			edit("引用内容",func():
				doc.place(id,p)
				if doc.board.entry=="":doc.board.entry=id)
		select(id)
		if source!="":connect_nodes(source,id)
		return
	var o:Dictionary={"id":Lib.uid(),"kind":src.kind,"name":src.name+" · 实例","template":id}
	if how=="copy":
		o=src.duplicate(true)
		o.id=Lib.uid()
		o.name=src.name+" · 副本"
		o.erase("template")
	add_object(o,source,point)

func add_object(o:Dictionary,source:String,point:Vector2):
	if page!=0:switch(0)
	if o.kind=="状态":mode="状态"
	else:mode="本图"
	search.clear()
	only_stars=false
	var p:=free_point() if point==Vector2.INF else point
	edit("新建"+o.kind,func():doc.add(o,p))
	inspector_visible(true)
	side_scroll.scroll_vertical=0
	graph.reveal(o.id)
	if source!="":connect_nodes(source,o.id)

func connect_nodes(src:String,dest:String,port:=""):
	var o:Dictionary=doc.objects[src]
	var available:=Lib.outputs(o)
	for e in doc.edges[src]:
		if e.port!="choice":available.erase(e.port)
	if available.is_empty():notify("出口已连接，请先在属性面板移除原连线",S.GOLD);return
	if port=="" and available.size()>1:
		var opts:={}
		for key in available:opts[key]=Lib.PORTS[key]
		ui.choices(null,opts,func(k):connect_nodes(src,dest,k))
		return
	var k:String=available[0] if port=="" else port
	if k not in available:return
	if k=="choice":
		ask_text("填写选项文本",doc.objects[dest].name,func(txt):edit("添加选项",func():doc.link(src,dest,k,txt)))
	else:edit("连接节点",func():doc.link(src,dest,k,""))

func pick_dest(button:Button,id:String,port:=""):
	var opts:={}
	for o in doc.objects.values():
		if o.id!=id and o.kind!="状态":opts[o.id]=o.name+" · "+o.kind
	ui.choices(button,opts,func(target):
		if not doc.board.pos.has(target):
			var p:=free_point()
			edit("加入画布",func():doc.place(target,p))
		connect_nodes(id,target,port),"",true)

func object_menu(anchor=null):
	var id:=doc.selected
	if not doc.raw.has(id):return
	var ops:=[]
	if doc.board.pos.has(id):
		ops.append(["设为剧情入口","target",func():edit("设置入口",func():doc.board.entry=id)])
		ops.append(["从这里试演","play",play.bind(id)])
		if doc.board.entry!=id:ops.append(["移出当前画布","minus",func():edit("移出画布",func():doc.board.pos.erase(id))])
	elif doc.objects[id].kind!="状态":ops.append(["引用到当前画布","link",reuse.bind(id,"ref")])
	ops.append_array([["创建实例","chain",reuse.bind(id,"instance")],["独立复制","copy",reuse.bind(id,"copy")],["查看引用","link",switch.bind(2)]])
	if doc.raw[id].has("template"):
		ops.append(["解除模板关联","edit",func():edit("解除关联",func():
			doc.raw[id].merge(doc.objects[id].duplicate(true),true)
			doc.raw[id].erase("template"))])
	ops.append(["删除对象","trash",erase.bind(id),S.RED])
	ui.actions(ops,anchor)

func erase(id:String):
	if not doc.raw.has(id):return
	var uses:=[]
	for obj in doc.objects.values():
		if obj.id!=id and doc.references(obj.id).has(id):uses.append(obj.name)
	if not uses.is_empty():
		ui.show("暂时无法删除","warn",445,290)
		S.note(ui.body,"仍被以下内容引用，请先解除模板、权限或状态引用。")
		for other in uses:S.note(ui.body,other,S.GOLD)
		return
	var n:int=doc.edges[id].size()+doc.back[id].size()
	ui.confirm("删除「"+doc.objects[id].name+"」","所有画布将移除此对象及 %d 条关联连线。可用 Ctrl+Z 撤销。"%n,"删除",func():edit("删除对象",func():doc.erase(id)),true)

func render_page():
	S.clear(detail)
	var body:=S.col(S.panel(detail,S.BG,15,11),8)
	if page==1:
		S.label(body,"流程步骤",17,S.INK,true)
		S.note(body,"从入口沿分支展开。汇合节点只显示一次，点击步骤编辑。",S.FAINT)
		var visited:={}
		var n:=0
		for id in [doc.board.entry]+doc.board.pos.keys():
			if visited.has(id) or not doc.board.pos.has(id):continue
			var queue:=[[id,"入口" if id==doc.board.entry else "未连到入口"]]
			while not queue.is_empty():
				var pair:Array=queue.pop_front()
				if visited.has(pair[0]) or not doc.objects.has(pair[0]):continue
				visited[pair[0]]=true
				n+=1
				var o:Dictionary=doc.objects[pair[0]]
				_ref_row(body,o.id,"%02d   %s"%[n,pair[1]],describe(o))
				for e in doc.edges[o.id]:
					queue.append([e.to,o.name+"  →  "+(e.label if e.get("label","")!="" else Lib.PORTS.get(e.port,e.port))])
	else:
		var current:=doc.selected
		if not doc.objects.has(current):S.note(body,"选择一个对象查看引用");return
		var o:Dictionary=doc.objects[current]
		S.note(body,o.name,S.INK,18)
		for before in [true,false]:
			var rel:Dictionary={}
			if before:
				for other in doc.back[current]:rel[other]=doc.references(other).get(current,"流入")
			else:
				rel=doc.references(current)
				for e in doc.edges[current]:rel[e.to]=Lib.PORTS.get(e.port,e.port)
			S.label(body,("引用它的内容" if before else "它引用的内容")+"    "+str(rel.size()),14,S.SUB,true)
			for id in rel:
				if doc.objects.has(id):_ref_row(body,id,str(rel[id]),id)
				else:S.note(body,"外部引用 · "+id,S.GOLD)
			if rel.is_empty():S.note(body,"暂无关联",S.FAINT)
		S.label(body,"所在画布",14,S.SUB,true)
		for b in doc.data.boards:
			if b.pos.has(current):S.btn(body,b.name,"chain",func():open_board(b.id);select(current),"","outline")
		for k in catalogs:
			if o.get(k,"")!="":S.btn(body,catalogs[k].get(o[k],o[k]),"link",jump.bind(k,o[k]),"打开关联资源","tint")

func _ref_row(body:Control,id:String,why:String,desc:String):
	var o:Dictionary=doc.objects[id]
	var v:=S.col(S.panel(body,S.CARD,10,8,8,S.ACCENT if doc.selected==id else S.EDGE),3)
	S.cut(S.label(v,why,12,S.FAINT))
	var b:=S.btn(v,o.kind+"   "+o.name,Board.GLYPHS[o.kind],select.bind(id),"","ink",Board.COLORS[o.kind])
	b.alignment=HORIZONTAL_ALIGNMENT_LEFT
	b.clip_text=true
	S.cut(S.label(v,desc,12,S.SUB))

func jump(k:String,id:String):
	var target=get_tree().get_first_node_in_group("ef_"+{"actor":"characters","ability":"ability","item":"items"}[k])
	if target and target.has_method("reveal_record"):target.reveal_record(id)
	else:notify("资源 ID · "+id+"（对应编辑器未启用）",S.GOLD)

func play(id:=""):
	if not validate():check();return
	var start:String=id if id!="" else doc.board.entry
	if start=="":notify("先设置剧情入口",S.GOLD);return
	rehearsal.begin(start)
	switch(3)
	rehearsal.focus_node.call_deferred()

func validate()->bool:
	read_catalogs()
	diagnostics=doc.issues(catalogs)
	for fault in Story.Clock.new().configure(Lib.expand(doc.data)).validate():diagnostics.append({"id":"","text":str(fault),"blocking":true})
	errors.clear()
	var ok:=true
	for issue in diagnostics:
		if issue.blocking:
			ok=false
			errors[issue.id]=true
	graph.queue_redraw()
	return ok

func check():
	validate()
	ui.show("剧情检查  ·  %d 项"%diagnostics.size(),"ok",580,435)
	if diagnostics.is_empty():S.note(ui.body,"检查通过，流程、状态和资源引用均有效。",S.ACCENT)
	for d in diagnostics:
		var name0:String=doc.objects.get(d.id,{}).get("name","整个内容库")
		var b:=S.btn(ui.body,name0+"   ·   "+d.text,"warn",func():
			ui.close()
			if doc.objects.has(d.id):
				switch(0)
				select(d.id),d.text,"tint",S.RED if d.blocking else S.GOLD)
		b.clip_text=true
		b.alignment=HORIZONTAL_ALIGNMENT_LEFT
	S.note(ui.body,"红色错误会阻止保存，黄色提示允许保存。点击条目可定位对象。",S.SUB)

func save():
	if not validate():check();return
	var err:=doc.save()
	if err!="":notify(err,S.RED);return
	refresh()
	notify("已保存 · "+doc.path)

func file_menu(b:Button):
	ui.actions([["新建剧情","plus",new_board],["重新加载","repeat",reload_library],["导入内容库","upload",transfer.bind(true)],["导出副本","drop",transfer.bind(false)],["实战联调","target",run_level],["操作指南","help",help]],b)

func run_level():
	if doc.dirty:notify("实战读取项目中的剧情，请先保存",S.GOLD);return
	if not validate():check();return
	var args:=PackedStringArray(["--path",ProjectSettings.globalize_path("res://"),"--script","res://addons/ef_world/runtime/play.gd","--","--board="+doc.board_id])
	var pid:=OS.create_process(OS.get_executable_path(),args)
	notify("单独启动联调 · "+doc.board.name if pid>0 else "无法启动实战")

func reload_library():
	ui.confirm("重新加载","放弃当前未保存的编辑并读取磁盘版本。","重新加载",func():
		doc.reload_disk()
		after_change()
		if doc.read_error=="":open_board(doc.board_id)
		else:notify(doc.read_error,S.RED),true)

func transfer(importing:bool):
	var picker:=FileDialog.new()
	picker.access=FileDialog.ACCESS_FILESYSTEM
	picker.file_mode=FileDialog.FILE_MODE_OPEN_FILE if importing else FileDialog.FILE_MODE_SAVE_FILE
	picker.filters=PackedStringArray(["*.json ; 剧情库"])
	picker.current_dir=OS.get_system_dir(OS.SYSTEM_DIR_DOCUMENTS)
	if not importing:picker.current_file="story.json"
	add_child(picker)
	picker.canceled.connect(picker.queue_free)
	picker.file_selected.connect(func(file):
		picker.queue_free()
		if not importing:
			if ProjectSettings.globalize_path(doc.path).to_lower()==file.to_lower():notify("请使用保存按钮写入项目",S.RED);return
			var err:=Doc.Store.write(doc.data,file)
			notify("副本已导出" if err==OK else error_string(err))
			return
		var src:=Lib.read(file)
		if src.is_empty():notify("无法导入，文件格式或版本不兼容",S.RED);return
		ui.confirm("导入剧情库","将替换工作区，并保留一步撤销。保存之前不会写入项目。","导入",func():
			edit("导入内容库",func():doc.data=src)
			open_board(doc.board_id)))
	picker.popup_centered_ratio(.75)

func help():
	ui.show("剧情与任务工坊","chain",590,525)
	for entry in [
		["搭建流程","在内容库新建剧情。拖动节点改变位置，从右侧圆点拖到目标节点创建连线。拖到空白处可接着创建，右键节点管理入口、实例和副本。"],
		["跨图复用","通过「添加」引用已有对象。相同 ID 共用内容和出口，实例独立执行并继承属性，副本完全独立。属性旁的还原按钮可取消覆盖。"],
		["编辑与调试","属性失去焦点或按回车后提交。值支持 true、数字、普通文字和 JSON。试演中点击事件、切换选项或快进时间，查看状态与日志。"],
		["连接游戏","从更多菜单启动联调。可模拟事件，或在项目设置 everfire/world/rehearsal_scene 中指定联调场景。"],
		["快捷键","Ctrl+S 保存    Ctrl+Z 撤销    Ctrl+Shift+Z 重做\nCtrl+N 添加    Ctrl+D 复制    Ctrl+F 搜索    Ctrl+B 内容库\nF 显示全图    F6 试演    Delete 删除    Esc 返回"]]:
		S.label(ui.body,entry[0],15,S.ACCENT,true)
		S.note(ui.body,entry[1],S.SUB,14)

func _input(e):
	if not is_visible_in_tree() or not e is InputEventKey or not e.pressed or e.echo:return
	var focus:=get_viewport().gui_get_focus_owner()
	if focus and not is_ancestor_of(focus) and focus!=self:return
	if modal.visible or shade.visible:
		if ui.handle(e):get_viewport().set_input_as_handled()
		return
	var typing:=focus is LineEdit or focus is TextEdit
	if e.is_command_or_control_pressed():
		match e.keycode:
			KEY_S:
				if typing:focus.release_focus()
				save()
			KEY_F:
				if page>=4:switch(0)
				if not sidebar.visible:toggle_library()
				search.grab_focus()
				search.select_all()
			KEY_B:toggle_library()
			KEY_N:create_menu()
			KEY_D:
				if typing or doc.selected=="":return
				reuse(doc.selected,"copy")
			KEY_Z,KEY_Y:
				if typing:return
				step(e.shift_pressed or e.keycode==KEY_Y)
			_:return
	elif not typing:
		match e.keycode:
			KEY_DELETE:
				if page!=0:return
				erase(doc.selected)
			KEY_F:graph.fit()
			KEY_F6:play()
			KEY_F1:help()
			KEY_ESCAPE:switch(0)
			_:return
	else:return
	get_viewport().set_input_as_handled()

func _process(delta):
	if page==3 and rehearsal.running and is_visible_in_tree() and not modal.visible and not shade.visible:rehearsal.update(delta)
