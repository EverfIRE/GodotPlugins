@tool
extends Control
const Doc=preload("document.gd")
const API=Doc.API
const Art=preload("../items/art.gd")
const S=Art.S
const Layers=preload("../layers.gd")
const Hierarchy=preload("hierarchy.gd")
const Inspector=preload("inspector.gd")
const Simulation=preload("simulation.gd")
var start_path:=API.PATH
var item_path:=Doc.Items.PATH
var item_editor:Callable
var go_to_item:Callable
## Optional host callback for dependencies outside the item library.
var check_pool_links:Callable
var show_back:=true
var doc:=Doc.new()
var ui:=Layers.new(self)
var inspector:=Inspector.new()
var simulation:=Simulation.new()
var tree:=Hierarchy.new()
var item_index:={}
var issue:={}
var analysis:={}
var modal:ColorRect
var shade:ColorRect
var library:ItemList
var search:LineEdit
var matches:=[]
var count:Label
var left:PanelContainer
var middle:PanelContainer
var right:PanelContainer
var split_a:Control
var split_b:Control
var nav:HBoxContainer
var tabs:=[]
var body:VBoxContainer
var scroll:ScrollContainer
var title:Label
var subtitle:Button
var metrics:=[]
var blank:Label
var dirty:Label
var status:Button
var undo:Button
var redo:Button
var new_btn:Button
var save_btn:Button
var add:Button
var choose:Button
var folded:Button
var more_btn:Button
var external:Button
var back:Button
var _panes:=[]
var _page:=1
var _simulation:=false
var _draft:Timer
var _note:Timer
var _filter:Timer
var _analysis:Timer
var _item_hash:=""
var _item_stamp:=-1
var _source_error:=""
var _active:=false
var _pending_pool:={}

func _ready():
	name="LootStudio"
	theme=S.palette()
	clip_contents=true
	mouse_filter=MOUSE_FILTER_STOP
	set_process(false)
	doc.open(start_path)
	_sync_items()
	_draft=_timer(autosave)
	_note=_timer(_status)
	_filter=_timer(_list)
	_analysis=_timer(_recalculate)
	var bg:=S.panel(self,S.BG)
	bg.set_anchors_and_offsets_preset(PRESET_FULL_RECT)
	var outer:=S.col(bg,0)
	var top:=S.row(S.panel(outer,S.PANE,12,9),6)
	S.icon(top,"brand",S.ACCENT,22)
	S.cut(S.label(top,"掉落池",19,S.INK,true))
	back=S.btn(top,"物品工坊","box",open_item.bind(""),"返回物品工坊","ink",S.SUB,31)
	external=S.btn(top,"外部调用","link",usage,"复制池 ID 与调用示例","tint",S.ACCENT,31)
	dirty=S.label(top,"",13,S.FAINT)
	undo=S.btn(top,"","undo",step.bind(false),"撤销   Ctrl + Z")
	redo=S.btn(top,"","redo",step.bind(true),"重做   Ctrl + Shift + Z")
	S.line(top,true)
	new_btn=S.btn(top,"新建池","plus",create,"新建掉落池   Ctrl + N","outline")
	more_btn=S.btn(top,"","more",more,"复制池、删除池、重新加载")
	save_btn=S.btn(top,"保存","save",save,"校验并保存掉落池   Ctrl + S","primary",S.ACCENT,34)
	S.line(outer)
	nav=S.row(S.panel(outer,S.PANE,7,4),4)
	for i in 3:
		var b:=S.btn(nav,["掉落池库","掉落结构","设置与试算"][i],"",_show_page.bind(i))
		tabs.append(S.fill(b))
	var main:=S.row(outer,0)
	main.size_flags_vertical=SIZE_EXPAND_FILL
	_library(main)
	split_a=S.line(main,true)
	_content(main)
	split_b=S.line(main,true)
	_details(main)
	S.line(outer)
	var foot:=S.row(S.panel(outer,S.PANE,10,3),6)
	status=S.btn(foot,"","ok",locate_issue,"定位校验问题","quiet",S.SUB,26)
	status.clip_text=true
	status.alignment=HORIZONTAL_ALIGNMENT_LEFT
	S.fill(status)
	S.btn(foot,"操作说明","help",help,"F1","quiet",S.SUB,26)
	modal=_mask(.62)
	modal.visibility_changed.connect(_resume_pool_jump,CONNECT_DEFERRED)
	shade=_mask(.15)
	shade.gui_input.connect(func(event):
		if event is InputEventMouseButton and event.pressed:
			ui.hide_menu()
			shade.accept_event())
	resized.connect(layout)
	visibility_changed.connect(_activate)
	_active=true
	_refresh(true)
	_offer_draft()

func _timer(fn:Callable)->Timer:
	var t:=Timer.new()
	t.one_shot=true
	t.timeout.connect(fn)
	add_child(t)
	return t

func _mask(alpha:float)->ColorRect:
	var layer:=ColorRect.new()
	layer.color=Color(0,0,0,alpha)
	add_child(layer)
	layer.set_anchors_and_offsets_preset(PRESET_FULL_RECT)
	layer.hide()
	return layer

func _library(main:Control):
	left=S.panel(main,S.PANE,11,13)
	var col:=S.col(left,11)
	var row:=S.row(col,7)
	S.label(row,"掉落池库",16,S.INK,true)
	count=S.cut(S.label(row,"",13,S.SUB,false,true))
	S.btn(row,"","copy",duplicate_pool,"复制当前池   Ctrl + D","quiet",S.SUB,27)
	search=S.entry(col,"","搜索池、组或物品")
	search.name="PoolSearch"
	search.clear_button_enabled=true
	search.right_icon=S.ic("search")
	search.text_changed.connect(func(_text):_filter.start(.07))
	blank=S.note(col,"没有匹配的掉落池。")
	library=ItemList.new()
	library.name="PoolLibrary"
	library.size_flags_vertical=SIZE_EXPAND_FILL
	library.fixed_icon_size=Vector2i(27,27)
	library.add_theme_stylebox_override("panel",S.box(S.CLEAR))
	library.add_theme_stylebox_override("cursor",S.box(S.CLEAR,6,Color(S.ACCENT,.3)))
	for key in ["selected","selected_focus","hovered_selected","hovered_selected_focus"]:
		library.add_theme_stylebox_override(key,S.box(S.PANE.lerp(S.ACCENT,.13),7))
	library.add_theme_stylebox_override("hovered",S.box(S.HOVER,7))
	library.add_theme_color_override("font_selected_color",S.ACCENT)
	library.add_theme_color_override("font_color",S.INK)
	library.add_theme_constant_override("v_separation",20)
	library.add_theme_constant_override("h_separation",10)
	library.item_selected.connect(func(i):select_pool(matches[i]))
	library.item_activated.connect(func(i):select_pool(matches[i]))
	library.mouse_default_cursor_shape=CURSOR_POINTING_HAND
	col.add_child(library)

func _content(main:Control):
	middle=S.panel(main,S.BG,14,13)
	S.fill(middle)
	var col:=S.col(middle,9)
	var row:=S.row(col,5)
	var names:=S.col(row,0)
	S.fill(names)
	title=S.cut(S.label(names,"",19,S.INK,true))
	subtitle=S.btn(names,"","copy",copy_id,"复制掉落池 ID","ink",S.FAINT,24)
	subtitle.clip_text=true
	subtitle.add_theme_font_override("font",S.font(false,true))
	subtitle.alignment=HORIZONTAL_ALIGNMENT_LEFT
	add=S.btn(row,"添加组","plus",add_group,"添加掉落组   Ctrl + G","outline")
	choose=S.btn(row,"添加物品","box",pick_items,"选择物品加入当前组   Ctrl + E","tint")
	var card:=S.row(S.panel(col,S.PANE,12,11,8,S.EDGE),10)
	for pair in [["空掉落率",S.GOLD],["期望件数",S.ACCENT],["物品种类",S.SKY]]:
		if metrics.size()>0:S.line(card,true)
		var slot:=S.col(card,3)
		S.fill(slot)
		S.cut(S.label(slot,pair[0],12,S.SUB))
		metrics.append(S.cut(S.label(slot,"—",18,pair[1],true,true)))
	var line:=S.row(col,5)
	S.icon(line,"chain",S.SUB,16)
	S.cut(S.label(line,"掉落结构",14,S.INK,true))
	folded=S.btn(line,"全部折叠","up",_collapse,"展开或折叠所有掉落组","ink",S.SUB,26)
	tree.setup(self,col)

func _details(main:Control):
	right=S.panel(main,S.PANE)
	var col:=S.col(right,0)
	var bar:=S.row(S.panel(col,S.PANE,10,10),4)
	for i in 2:
		var b:=S.btn(bar,["参数设置","掉落试算"][i],["inspect","event"][i],switch_tab.bind(i==1),"","quiet",S.SUB,34)
		b.name="LootSettings" if i==0 else "LootSimulation"
		S.center_contents(b)
		_panes.append(S.fill(b))
	S.line(col)
	scroll=S.scroll(col)
	var pad:=S.panel(scroll,S.PANE,13,13)
	S.fill(pad)
	body=S.col(pad,12)

func _mark(button:Button,selected:bool):
	button.add_theme_stylebox_override("normal",S.box(Color(S.ACCENT,.12) if selected else S.CLEAR,6,S.CLEAR,8,2))
	button.add_theme_color_override("font_color",S.ACCENT if selected else S.SUB)
	button.add_theme_color_override("font_focus_color",S.ACCENT if selected else S.SUB)

func _show_page(n:int):
	_page=n
	layout()

func layout():
	if not _active:return
	var wide:=size.x>=1055
	var dual:=size.x>=794
	nav.get_parent().visible=not wide
	tabs[2].visible=not dual
	for i in tabs.size():_mark(tabs[i],i==_page or (dual and i==1 and _page==2))
	left.visible=wide or _page==0
	middle.visible=wide or _page==1 or (dual and _page==2)
	right.visible=wide or _page==2 or (dual and _page==1)
	left.custom_minimum_size.x=clampf(size.x*.18,205,300) if wide else 0
	left.size_flags_horizontal=SIZE_FILL if wide else SIZE_EXPAND_FILL
	right.custom_minimum_size.x=clampf(size.x*(.31 if wide else .45),356,540) if dual else 0
	right.size_flags_horizontal=SIZE_FILL if dual else SIZE_EXPAND_FILL
	split_a.visible=wide
	split_b.visible=middle.visible and right.visible
	dirty.visible=size.x>=710
	back.visible=show_back and go_to_item.is_valid()
	back.text="物品工坊" if size.x>=820 else ""
	external.visible=size.x>=595
	ui.resize_modal()
	if shade.visible:ui.position_menu()

func _list():
	matches.clear()
	library.clear()
	var q:=search.text.strip_edges().to_lower()
	for i in doc.data.pools.size():
		var pool:Dictionary=doc.data.pools[i]
		var n:=0
		var ok:bool=q=="" or (pool.name+" "+pool.id+" "+pool.description).to_lower().contains(q)
		for group in pool.groups:
			n+=group.entries.size()
			if ok:continue
			ok=(group.name+" "+group.id).to_lower().contains(q)
			if not ok:
				for ref in group.entries:
					if (ref.item_id+" "+item_index.get(ref.item_id,{}).get("name","")).to_lower().contains(q):
						ok=true
						break
		if not ok:continue
		matches.append(i)
		var icon:=S.ic("brand",S.SKY,23)
		if not pool.groups.is_empty() and not pool.groups[0].entries.is_empty():
			var ref:Dictionary=pool.groups[0].entries[0]
			icon=Art.texture(item_index.get(ref.item_id,{}).get("icon","chest"))
		var at:=library.add_item((pool.name if pool.name!="" else "未命名")+"    ·    %d 组"%pool.groups.size(),icon)
		library.set_item_tooltip(at,"%s  ·  %s\n%d 组  ·  %d 项\n%s"%[pool.name,pool.id,pool.groups.size(),n,pool.description])
		if i==doc.p:library.select(at)
	blank.visible=matches.is_empty()
	blank.text="新建掉落池开始配置。" if doc.data.pools.is_empty() else "没有匹配的掉落池。"
	count.text="%d / %d"%[matches.size(),doc.data.pools.size()]
	if not library.get_selected_items().is_empty():library.ensure_current_is_visible.call_deferred()

func _sync_items()->bool:
	var editor=item_editor.call() if item_editor.is_valid() else null
	var editing:bool=is_instance_valid(editor) and editor.doc.dirty
	var next_stamp:int=editor.doc.stamp if editing else -1
	var hash_now:=Doc.Files.hash_of(item_path)
	if next_stamp==_item_stamp and hash_now==_item_hash and not item_index.is_empty():return false
	_item_stamp=next_stamp
	_item_hash=hash_now
	var data:Dictionary=editor.doc.data if editing else Doc.Items.read(item_path)
	item_index=API.item_index(data)
	_source_error="物品文件格式错误，请先在物品工坊修复。" if data.is_empty() else ""
	if not data.is_empty() and item_index.size()!=data.items.size():
		_source_error="物品库存在重复 ID，请先在物品工坊修复。"
		item_index={}
	return true

func _activate():
	if not _active or not is_visible_in_tree():return
	var changed:=_sync_items()
	if not doc.dirty and not modal.visible and Doc.Files.hash_of(doc.path)!=doc.disk_hash:
		_reload()
	elif changed:
		if modal.visible and is_instance_valid(inspector.picker.list) and modal.is_ancestor_of(inspector.picker.list):ui.close()
		_refresh()
	else:layout()

func _refresh(reset:=false):
	if reset:
		tree.folded.clear()
		scroll.scroll_vertical=0
		tree.sc.scroll_vertical=0
	if doc.e>=0:tree.folded.erase(doc.g)
	_list()
	tree.rebuild(true)
	simulation.invalidate()
	_recalculate()
	_build()
	layout()

func _recalculate():
	_analysis.stop()
	analysis={}
	issue={}
	var pool:=doc.pool()
	if _source_error!="":
		issue={"message":_source_error,"group":-1,"entry":-1}
	elif not pool.is_empty():
		var problems:=API.validate({"version":1,"pools":[pool]},item_index)
		if not problems.is_empty():issue=problems.front()
		elif doc.data.pools.any(func(other):return not is_same(other,pool) and other.id==pool.id):
			issue={"message":"掉落池 ID 重复 · "+pool.id,"group":-1,"entry":-1}
		else:analysis=API.analyze(pool)
	if analysis.is_empty():
		for label in metrics:label.text="—"
	else:
		var total:=0.0
		for info in analysis.items.values():total+=info.expected
		metrics[0].text=Simulation.percent(analysis.empty)
		metrics[1].text=Simulation.expected_count(total)
		metrics[2].text=str(analysis.items.size())
	_estimate()
	_status()

func _estimate():
	var label:=inspector.estimate
	if _simulation or doc.e<0 or not is_instance_valid(label):return
	var info:Dictionary=analysis.get("items",{}).get(doc.entry().item_id,{})
	label.visible=not info.is_empty()
	if label.visible:
		label.text="整池获得率  %s    ·    期望  %s 件"%[Simulation.percent(info.chance),Simulation.expected_count(info.expected)]

func _build():
	S.clear(body)
	_mark(_panes[0],not _simulation)
	_mark(_panes[1],_simulation)
	if doc.p<0:
		S.note(body,doc.read_error if doc.read_error!="" else "新建掉落池，添加掉落组，再从物品工坊选择物品。")
		if doc.read_error=="":S.btn(body,"新建掉落池","plus",create,"","tint")
	elif _simulation:simulation.build(self,body)
	else:
		inspector.build(self,body)
		_estimate()
	_header()

func _header():
	var pool:=doc.pool()
	title.text=pool.get("name","选择或新建掉落池")
	subtitle.text=pool.get("id","")
	subtitle.visible=doc.p>=0
	add.disabled=doc.p<0
	folded.disabled=doc.p<0 or pool.groups.is_empty()
	choose.disabled=folded.disabled or _source_error!=""
	folded.text="全部展开" if not tree.folded.is_empty() else "全部折叠"
	folded.icon=S.ic("down" if not tree.folded.is_empty() else "up",S.SUB,14)

func switch_tab(trial:bool):
	if _analysis.time_left>0:_recalculate()
	_simulation=trial
	scroll.scroll_vertical=0
	_build()
	_show_page(2)

func _collapse():
	if doc.p<0:return
	if tree.folded.is_empty():
		for i in doc.pool().groups.size():tree.folded[i]=true
		if doc.e>=0:select_node(doc.g,-1)
	else:tree.folded.clear()
	tree.rebuild()
	_header()

func select_pool(i:int):
	if i<0 or i>=doc.data.pools.size():return
	if doc.p!=i:
		doc.select(i)
		_refresh(true)
	_show_page(1)

func select_node(g:int,e:int):
	doc.select(doc.p,g,e)
	if e>=0 and tree.folded.has(g):
		tree.folded.erase(g)
		tree.rebuild()
	if _simulation and size.x>=794:_simulation=false
	tree.queue_redraw()
	tree.ensure()
	scroll.scroll_vertical=0
	_build()

func show_details():
	switch_tab(false)

func _changed():
	_note.stop()
	_draft.start(1.1)
	_refresh()

func edit(key:String,value:Variant,rebuild:=false,merge_key:=""):
	doc.edit(key,value,merge_key)
	_note.stop()
	_draft.start(1.1)
	simulation.invalidate()
	tree.queue_redraw()
	if key in ["name","id","description"]:
		_header()
		_filter.start(.10)
	if rebuild:_build()
	_buttons()
	_analysis.start(.055)

func _buttons():
	undo.disabled=doc.history.is_empty()
	redo.disabled=doc.future.is_empty()
	new_btn.disabled=doc.read_error!=""
	save_btn.disabled=doc.read_error!=""
	external.disabled=doc.p<0
	dirty.text="●  未保存" if doc.dirty else "已保存"
	dirty.add_theme_color_override("font_color",S.GOLD if doc.dirty else S.FAINT)

func _status():
	_buttons()
	if not _note.is_stopped():return
	var text:=doc.read_error if doc.read_error!="" else _source_error
	if text=="":text=issue.get("message","")
	if text!="":_message(text,S.RED);return
	var info:="物品库有未保存的修改" if _item_stamp>=0 else "已连接物品工坊"
	_message("%d 个掉落池    ·    %d 件物品    ·    %s"%[doc.data.pools.size(),item_index.size(),info],S.SUB)

func _message(text:String,tint:Color):
	status.text=text
	status.tooltip_text=text
	status.icon=S.ic("warn" if tint in [S.RED,S.GOLD] else "ok",S.ACCENT if tint==S.SUB else tint,15)
	status.add_theme_color_override("font_color",tint)

func notify_user(text:String,tint:=S.SUB):
	_message(text,tint)
	_note.start(3.8)

func locate_issue():
	if _source_error!="":open_item("");return
	if issue.is_empty():return
	select_node(issue.group,issue.entry)
	show_details()

func step(forward:bool):
	doc.step(forward)
	tree.folded.clear()
	_changed()
	if library.get_selected_items().size():library.ensure_current_is_visible()

func _fresh_filters():
	search.clear()
	_filter.stop()
	_simulation=false
	_page=1
	tree.folded.clear()

func create(clone:=false):
	if doc.read_error!="" or (clone and doc.p<0):return
	var base:=doc.pool()
	var fields:={}
	var submit:=func():
		var id:String=fields.id.text.strip_edges()
		var label:String=fields.title.text.strip_edges()
		if label=="":ui.fail("请填写掉落池名称");return
		if not Doc.Items.API.Tags.valid(id):ui.fail("ID 需为英文、数字、下划线或点，每段不能以数字开头");return
		if doc.data.pools.any(func(item):return item.id==id):ui.fail("掉落池 ID 重复");return
		var row:=base.duplicate(true) if clone else API.create_pool(id,label)
		row.id=id
		row.name=label
		ui.close()
		doc.append_pool(row)
		_fresh_filters()
		_changed()
		library.ensure_current_is_visible.call_deferred()
	ui.show("复制掉落池" if clone else "新建掉落池","brand",475,351,"创建",submit)
	fields.title=ui.hint(ui.body,"掉落池名称",base.name+" 副本" if clone else "","如 遗迹宝藏")
	fields.id=ui.hint(ui.body,"唯一 ID",Doc.unique(doc.data.pools,base.id+"_copy_" if clone else "loot.pool_"),"如 loot.vault",true)
	S.note(ui.body,"复制全部组和概率设置，引用同一物品库。" if clone else "宝箱、怪物或抽奖配置可以保存这个 ID。创建后请添加掉落组。")
	ui.focus(fields.title)

func duplicate_pool():
	create(true)

func duplicate_selected():
	if doc.g<0:duplicate_pool();return
	if doc.e>=0:return
	if doc.pool().groups.size()>=API.MAX_GROUPS:notify_user("组数已达上限",S.GOLD);return
	var copy:=doc.group().duplicate(true)
	copy.id=Doc.unique(doc.pool().groups,"group_")
	copy.name+=" 副本"
	doc.append_group(copy)
	_changed()

func add_group():
	if doc.p<0:return
	if doc.pool().groups.size()>=API.MAX_GROUPS:notify_user("组数已达上限",S.GOLD);return
	var fields:={}
	var submit:=func():
		var label:String=fields.title.text.strip_edges()
		var id:String=fields.id.text.strip_edges()
		if label=="":ui.fail("请填写组名");return
		if not Doc.Items.API.Tags.valid(id):ui.fail("请使用有效的组 ID");return
		if doc.pool().groups.any(func(row):return row.id==id):ui.fail("池内组 ID 重复");return
		ui.close()
		doc.append_group(API.create_group(id,label))
		_simulation=false
		_changed()
		pick_items()
	ui.show("添加掉落组","grid",470,347,"创建并选物品",submit)
	fields.title=ui.hint(ui.body,"组名","","如 基础补给")
	fields.id=ui.hint(ui.body,"池内唯一 ID",Doc.unique(doc.pool().groups,"group_"),"",true)
	S.note(ui.body,"默认按权重抽一项，可在参数中切换为独立判定。")
	ui.focus(fields.title)

func pick_items():
	if _source_error!="":notify_user(_source_error,S.RED);return
	if doc.p<0:return
	if doc.pool().groups.is_empty():add_group();return
	if doc.g>=0:inspector.pick(self);return
	if doc.pool().groups.size()==1:
		select_node(0,-1)
		inspector.pick(self)
		return
	var options:={}
	for i in doc.pool().groups.size():
		var row:Dictionary=doc.pool().groups[i]
		options[str(i)]=row.name+"   ·   "+row.id
	ui.choices(choose,options,func(k):
		select_node(k.to_int(),-1)
		inspector.pick(self))

func add_entries(ids:Array,replace:=false):
	var limit:=API.quantity_limit(item_index.get(ids.front(),{})) if replace and not ids.is_empty() else 0
	doc.add_entries(ids,replace,limit)
	_simulation=false
	_changed()
	_show_page(1)

func move_selected(dir:int):
	var i:=doc.e if doc.e>=0 else doc.g
	doc.move_to(i+dir)
	tree.folded.clear()
	_changed()

func remove_selected():
	if doc.p<0:return
	var key:="掉落物" if doc.e>=0 else ("掉落组" if doc.g>=0 else "掉落池")
	var label:String=doc.entry().item_id if doc.e>=0 else doc.selected().name
	ui.confirm("移除"+key,"确认移除「"+label+"」？物品源定义会保留。","移除",func():
		doc.remove()
		tree.folded.clear()
		_changed(),true)

func _remove_pool():
	select_node(-1,-1)
	remove_selected()

func node_actions():
	if doc.p<0:return
	var opts:=[]
	if doc.e>=0:opts.append(["更换物品","repeat",inspector.pick.bind(self,true)])
	elif doc.g>=0:opts.append_array([["添加掉落物","plus",pick_items],["复制掉落组","copy",duplicate_selected]])
	else:opts.append_array([["添加掉落组","plus",add_group],["复制掉落池","copy",duplicate_pool]])
	if doc.g>=0:
		var i:=doc.e if doc.e>=0 else doc.g
		var n:int=doc.group().entries.size() if doc.e>=0 else doc.pool().groups.size()
		if i>0:opts.append(["上移","up",move_selected.bind(-1)])
		if i<n-1:opts.append(["下移","down",move_selected.bind(1)])
	opts.append(["移除","trash",remove_selected,S.RED])
	ui.actions(opts)

func more():
	var opts:=[]
	if doc.p>=0:opts=[["复制掉落池","copy",duplicate_pool],["复制池 ID","link",copy_id],["外部调用","chain",usage],["删除掉落池","trash",_remove_pool,S.RED]]
	opts.append(["重新加载","repeat",reload_data])
	ui.actions(opts,more_btn)

func open_item(id:String):
	if go_to_item.is_valid():go_to_item.call(id)

## Navigate by stable ID even when the library is filtered or already open.
func reveal_pool(id:String,trial:=false):
	if modal.visible:
		_pending_pool={"id":id,"trial":trial}
		return
	_pending_pool={}
	ui.hide_menu()
	_fresh_filters()
	if id!="":
		for i in doc.data.pools.size():
			if doc.data.pools[i].id!=id:continue
			doc.select(i)
			_simulation=trial
			_refresh(true)
			_show_page(2)
			return
		notify_user("找不到掉落池 · "+id,S.GOLD)
	_refresh()
	_show_page(0)

func _resume_pool_jump():
	if _active and not modal.visible and not _pending_pool.is_empty():
		reveal_pool(_pending_pool.id,_pending_pool.trial)

func reveal_item(id:String):
	if modal.visible:return
	ui.hide_menu()
	var refs:={}
	var fields:={}
	for p in doc.data.pools.size():
		var pool:Dictionary=doc.data.pools[p]
		for g in pool.groups.size():
			var group:Dictionary=pool.groups[g]
			for e in group.entries.size():
				if group.entries[e].item_id!=id:continue
				var key:=str(fields.size())
				refs[key]=pool.name+"  /  "+group.name
				fields[key]=[p,g,e]
	if refs.is_empty():notify_user("尚无掉落池引用 "+id);return
	var reveal:=func(k):
		_fresh_filters()
		doc.select.callv(fields[k])
		_refresh(true)
		show_details()
	if fields.size()==1:reveal.call("0")
	else:ui.choices(title,refs,reveal,"",true)

func reload_data():
	if doc.dirty:ui.confirm("重新加载掉落池","将放弃当前未保存的修改。","重新加载",_reload,true)
	else:_reload()

func _reload():
	var id:String=doc.pool().get("id","")
	if doc.open(doc.path):
		for i in doc.data.pools.size():
			if doc.data.pools[i].id==id:doc.select(i);break
		autosave()
		_refresh(true)
	else:_status()

func _problem(problem:Dictionary):
	if problem.get("pool",-1)>=0:
		_fresh_filters()
		doc.select(problem.pool,problem.group,problem.entry)
		_refresh(true)
		show_details()
	notify_user(problem.message,S.RED)

func save(force:=false):
	var focus:=get_viewport().gui_get_focus_owner()
	if focus is LineEdit and body.is_ancestor_of(focus) and focus.has_meta("committed") and focus.text.strip_edges()!=focus.get_meta("committed"):
		notify_user(focus.tooltip_text,S.RED)
		focus.select_all()
		return
	if focus and is_ancestor_of(focus):focus.release_focus()
	if _sync_items():_refresh()
	if _source_error!="":notify_user(_source_error,S.RED);return
	if _item_stamp>=0:
		var issues:=API.validate(doc.data,item_index)
		if not issues.is_empty():_problem(issues[0]);return
		var published:=Doc.Items.read(item_path)
		if published.is_empty():notify_user("请先检查磁盘物品文件",S.RED);return
		# An edit removing an old reference can be saved before an item rename.
		var index:=API.item_index(published)
		if index.size()!=published.items.size() or not API.validate(doc.data,index).is_empty():
			ui.confirm("先保存物品库","掉落池依赖尚未保存的物品修改。保存物品库后继续？","保存并继续",func():
				var editor=item_editor.call()
				if not is_instance_valid(editor):return
				editor.save()
				if editor.doc.dirty:open_item("")
				else:save(force))
			return
	var result:=doc.save(item_index,force,check_pool_links)
	if result.has("conflict"):
		ui.confirm("磁盘文件已更改","覆盖会替换其他窗口的修改。可取消后重新加载。","覆盖并保存",save.bind(true),true)
	elif result.has("links"):
		ui.show("请检查掉落池引用","warn",485,255)
		S.note(ui.body,result.message,S.RED)
	elif not result.is_empty():_problem(result)
	else:
		_status()
		notify_user("已保存 %d 个掉落池"%doc.data.pools.size(),S.ACCENT)

func autosave():
	var result:=doc.autosave(true)
	if result==ERR_BUSY:_draft.start(.4)
	elif result!=OK:notify_user("本机草稿写入失败，请及时手动保存",S.RED)

func _offer_draft():
	var file:=doc.previous_draft()
	if file=="" or doc.read_error!="":return
	ui.confirm("发现掉落池草稿","上次修改尚未写入项目，恢复后可以撤销。","恢复草稿",func():
		if doc.recover(file):_changed()
		else:notify_user("草稿格式错误，已保留原文件",S.RED))
	ui.footer.move_child(S.btn(ui.footer,"丢弃草稿","trash",func():
		ui.confirm("丢弃草稿","只删除本机草稿，项目文件会保留。","丢弃",doc.discard.bind(file),true),"","ink",S.RED),0)

func _process(_delta):
	if not simulation.poll():set_process(false)

func _exit_tree():
	_active=false
	simulation.dispose()
	doc.dispose()

func copy_id():
	if doc.p<0:return
	DisplayServer.clipboard_set(doc.pool().id)
	notify_user("已复制 "+doc.pool().id,S.ACCENT)

func usage():
	if doc.p<0:return
	var code:='var loot = preload("res://addons/ef_items/runtime/loot_api.gd").new()\nvar errors = loot.load_project()\nif errors.is_empty():\n    var plan = loot.plan_drop(%s, 12345, {"source_id": "example"})\n    if plan.ok:\n        print(plan.drops, plan.events)'%JSON.stringify(doc.pool().id)
	ui.show("外部调用 · "+doc.pool().name,"link",660,428)
	S.note(ui.body,"在宝箱、怪物或抽奖配置中保存池 ID。初始化时加载一次已保存的库。每次发奖传入新的整数种子，同一种子与配置可以重放结果。")
	var codebox:=TextEdit.new()
	codebox.text=code
	codebox.editable=false
	codebox.custom_minimum_size.y=159
	codebox.add_theme_font_override("font",S.font(false,true))
	ui.body.add_child(codebox)
	S.note(ui.body,"drops 按物品 ID 汇总数量，events 保留各次命中的组 ID。空掉落是有效结果，调用方负责实际发奖。",S.SUB)
	var line:=S.row(ui.body)
	S.btn(line,"复制池 ID","copy",copy_id,"","outline")
	S.btn(line,"复制调用示例","copy",func():
		DisplayServer.clipboard_set(code)
		notify_user("已复制调用示例",S.ACCENT),"","tint")

func help():
	ui.show("掉落规则与操作","help",530,480)
	S.note(ui.body,"每次开启先判定一次整池触发率。池内每轮选择掉落组，组通过触发判定后再按组内轮次选择物品。每件物品还会单独判定掉落率。")
	S.note(ui.body,"独立判定会逐一尝试所有启用项。加权抽取每轮先按权重选一项，再进行概率判定。未命中不补抽，不同轮次可以重复获得。")
	S.note(ui.body,"点击结构中的行可编辑参数。拖动同级行调整顺序，右键查看更多操作。试算不消耗也不发放物品。")
	for pair in [["新建 / 复制掉落池","Ctrl + N / D"],["添加组 / 添加物品","Ctrl + G / E"],["搜索","Ctrl + F"],["切换试算","Ctrl + T"],["撤销 / 重做","Ctrl + Z / Y"],["校验并保存","Ctrl + S"]]:
		var line:=S.row(ui.body)
		S.cut(S.label(line,pair[0]))
		S.chip(line,pair[1],S.SKY)

func _input(event):
	if not _active or not is_visible_in_tree() or not event is InputEventKey or not event.pressed or event.echo:return
	var focus:=get_viewport().gui_get_focus_owner()
	if focus and focus!=self and not is_ancestor_of(focus) and not get_parent().is_ancestor_of(focus):return
	if modal.visible or shade.visible:
		if not ui.handle(event):return
	elif event.is_command_or_control_pressed():
		match event.keycode:
			KEY_S:save()
			KEY_N:create()
			KEY_D:duplicate_pool()
			KEY_F,KEY_K:_show_page(0);ui.focus(search)
			KEY_T:switch_tab(not _simulation)
			KEY_G:add_group()
			KEY_E:pick_items()
			KEY_Z,KEY_Y:
				if focus is LineEdit or focus is TextEdit:return
				step(event.keycode==KEY_Y or event.shift_pressed)
			_:return
	elif focus==search and event.keycode in [KEY_ENTER,KEY_KP_ENTER,KEY_ESCAPE]:
		_filter.stop()
		if event.keycode==KEY_ESCAPE:search.clear()
		_list()
		if event.keycode!=KEY_ESCAPE and not matches.is_empty():select_pool(matches[0])
		search.release_focus()
	elif event.keycode==KEY_F1:help()
	elif event.keycode==KEY_DELETE and not (focus is LineEdit or focus is TextEdit):remove_selected()
	else:return
	get_viewport().set_input_as_handled()
