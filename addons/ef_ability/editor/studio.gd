@tool
extends Control
## Standalone workspace and EditorPlugin use the same document and controls.
const S=preload("skin.gd")
const D=preload("document.gd")
const API=preload("res://addons/ef_ability/runtime/ability_api.gd")
const Formula=preload("res://addons/ef_ability/runtime/formula.gd")
const Library=preload("library_list.gd")
const Inspector=preload("inspector.gd")
const Workspace=preload("workspace.gd")
const ParameterBrowser=preload("parameter_browser.gd")
const Layers=preload("layers.gd")
const TagBrowser=preload("tag_browser.gd")
const PREFS="user://ability_studio.cfg"
var doc:=D.new()
var inspector:=Inspector.new(self)
var workspace:=Workspace.new(self)
var parameters:=ParameterBrowser.new(self)
var ui:=Layers.new(self)
var catalog_path:String=API.DEFAULT_PATH
## Optional reference checks supplied by a host editor.
var check_item_links:Callable
var check_weapon_links:Callable
var check_character_links:Callable
var close_workspace:Callable
var start_id:=""
var start_tab:=0
var draft_path:=""
var standalone:=false
var favorites:Array=[]
var only_favorites:=false
var category:=""
var left:PanelContainer
var right:PanelContainer
var library:Library
var search:LineEdit
var star_button:Button
var filter_button:Button
var count_label:Label
var no_match:Label
var footer:HBoxContainer
var state:Label
var status:Button
var save_button:Button
var play_button:Button
var parameter_button:Button
var brand:Label
var undo_button:Button
var redo_button:Button
var check_button:Button
var panel_button:Button
var more_button:Button
var tips:Label
var modal:ColorRect
var shade:ColorRect
var drawer_mask:ColorRect
var toast:PanelContainer
var toast_text:Label
var content:Control
var want_left:=true
var want_right:=true
var drawer:=""
var pending:=false
var timer:Timer
var draft_timer:Timer
var toast_timer:Timer
var active_file:FileDialog
var _booted:=false
var _last_stamp:=-1
var _last_size:=Vector2.ZERO
var _back:Array=[]
var _draft_ready:=false
var _draft_prefix:=""
var _startup_pending:=true
var _draft_writer:=Thread.new()
var _search_index:={}
static var _active_drafts:={}

func _ready():
	name="AbilityStudio"
	if is_visible_in_tree():_boot()
	else:visibility_changed.connect(_boot)

func _boot():
	if not is_visible_in_tree() or _booted:return
	if visibility_changed.is_connected(_boot):visibility_changed.disconnect(_boot)
	theme=S.palette()
	clip_contents=true
	mouse_filter=Control.MOUSE_FILTER_STOP
	catalog_path=ProjectSettings.localize_path(catalog_path)
	_draft_prefix="abilities_"+ProjectSettings.globalize_path(catalog_path).sha256_text().left(16)+"_"
	draft_path="user://%s%d_%d.draft"%[_draft_prefix,OS.get_process_id(),Time.get_ticks_usec()]
	_active_drafts[draft_path]=true
	var prefs:=ConfigFile.new()
	if FileAccess.file_exists(PREFS) and prefs.load(PREFS)==OK:
		favorites=prefs.get_value("library","favorites",[])
	var ok:=doc.open_catalog(catalog_path)
	if ok:_last_stamp=doc.stamp
	if not ok and not FileAccess.file_exists(catalog_path):
		doc.read_error=""
		doc.disk_hash=""
	var backdrop:=_mask(self,S.BG)
	backdrop.mouse_filter=Control.MOUSE_FILTER_IGNORE
	backdrop.show()
	var shell:=S.col(self,0)
	shell.set_anchors_and_offsets_preset(PRESET_FULL_RECT)
	_toolbar(shell)
	S.line(shell)
	content=Control.new()
	content.size_flags_vertical=Control.SIZE_EXPAND_FILL
	shell.add_child(content)
	workspace.pane=S.col(content,0)
	workspace.pane.set_anchors_and_offsets_preset(PRESET_FULL_RECT)
	drawer_mask=_mask(content,Color(0,0,0,.46))
	drawer_mask.gui_input.connect(func(ev):
		if ev is InputEventMouseButton and ev.pressed:drawer="";_layout())
	left=S.panel(content,S.PANE)
	left.set_anchors_and_offsets_preset(PRESET_LEFT_WIDE)
	_library_panel()
	right=S.panel(content,S.PANE)
	right.set_anchors_and_offsets_preset(PRESET_RIGHT_WIDE)
	inspector.pane=right
	S.line(shell)
	_footer(shell)
	modal=_mask(self,Color(.015,.027,.045,.72))
	shade=_mask(self,Color(.01,.01,.015,.12))
	shade.gui_input.connect(func(e):
		if e is InputEventMouseButton and e.pressed:
			ui.hide_menu()
			get_viewport().set_input_as_handled())
	toast=S.panel(self,S.HOVER,14,9,8,S.LINE)
	toast_text=S.label(toast,"",13,S.INK)
	toast.hide()
	timer=_timer(.18,_update_edit)
	draft_timer=_timer(.85,_autosave)
	toast_timer=_timer(2.4,toast.hide)
	resized.connect(_layout)
	_booted=true
	_layout()
	var requested:=doc.find_id(start_id)
	if requested>=0:
		doc.select(requested)
		switch_tab(clampi(start_tab,0,Workspace.NAMES.size()-1))
	else:refresh()
	_draft_ready=true
	visibility_changed.connect(_first_show)
	call_deferred("_first_show")
	if standalone:
		get_tree().auto_accept_quit=false
		get_window().close_requested.connect(close_workspace if close_workspace.is_valid() else confirm_quit)

func _first_show():
	if not _startup_pending or not is_visible_in_tree():return
	_startup_pending=false
	if doc.read_error!="":load_failure()
	else:offer_recovery()

func _timer(wait:float,callback:Callable)->Timer:
	var t:=Timer.new()
	t.one_shot=true
	t.wait_time=wait
	t.timeout.connect(callback)
	add_child(t)
	return t

func _mask(parent:Control,tint:Color)->ColorRect:
	var c:=ColorRect.new()
	c.color=tint
	parent.add_child(c)
	c.set_anchors_and_offsets_preset(PRESET_FULL_RECT)
	c.hide()
	return c

func _toolbar(parent:Control):
	var bar:=S.row(S.panel(parent,S.PANE,13,10),5)
	S.btn(bar,"","menu",toggle_library,"显示或隐藏能力库   Ctrl + B")
	if standalone:S.icon(bar,"brand",S.ACCENT,25)
	brand=S.label(bar,"能力工坊" if standalone else "能力编辑",16,S.INK,true)
	S.gap(bar,7,1)
	S.line(bar,true)
	undo_button=S.btn(bar,"","undo",undo,"撤销   Ctrl + Z")
	redo_button=S.btn(bar,"","redo",redo,"重做   Ctrl + Shift + Z")
	S.gap(bar)
	state=S.cut(S.label(bar,"",12,S.FAINT))
	state.horizontal_alignment=HORIZONTAL_ALIGNMENT_RIGHT
	check_button=S.btn(bar,"","help",help,"快捷键与接口")
	panel_button=S.btn(bar,"","inspect",toggle_inspector,"显示或隐藏检查器   Ctrl + I")
	S.gap(bar,3,1)
	parameter_button=S.btn(bar,"外部参数","link",external_parameters,"查找调用键、覆盖参数并试算   Ctrl + E","tint",S.ACCENT,35)
	parameter_button.name="ExternalParameters"
	save_button=S.btn(bar,"保存","save",save,"校验并保存能力库   Ctrl + S","outline",S.SUB,35)
	save_button.name="Save"
	play_button=S.btn(bar,"试算","play",simulate,"打开试算沙盒   Ctrl + Enter","primary",S.ACCENT,35)
	play_button.name="Simulate"
	more_button=S.btn(bar,"","more",file_menu,"文件与接口")

func _library_panel():
	var h:=S.row(left,0)
	var v:=S.col(h,0)
	S.fill(v)
	S.line(h,true)
	var tools:=S.col(S.panel(v,S.PANE,12,12),10)
	var heading:=S.row(tools,5)
	S.label(heading,"能力库",16,S.INK,true)
	count_label=S.label(heading,"",13,S.FAINT,false,true)
	S.gap(heading)
	star_button=S.btn(heading,"","star",toggle_favorites,"只看收藏","quiet",S.SUB,25)
	filter_button=S.btn(heading,"","filter",choose_category,"按分类筛选","quiet",S.SUB,25)
	search=S.entry(tools,"","搜索名称、ID、标签…")
	search.clear_button_enabled=true
	search.name="LibrarySearch"
	search.text_changed.connect(func(_text):refresh_library())
	search.text_submitted.connect(func(_text):
		var found:=_filtered()
		if not found.is_empty():
			choose(found.front().id)
			library.grab_focus())
	var b:=S.btn(tools,"新建能力","plus",new_ability,"Ctrl + N","tint",S.ACCENT,33)
	S.center_contents(b)
	b.name="NewAbility"
	S.line(v)
	no_match=S.note(S.panel(v,S.PANE,14,0),"",S.FAINT)
	no_match.hide()
	var wrap:=S.panel(v,S.PANE,6,3)
	wrap.size_flags_vertical=Control.SIZE_EXPAND_FILL
	var list_scroll:=S.scroll(wrap)
	library=Library.new()
	library.name="Library"
	list_scroll.add_child(library)
	library.chosen.connect(choose)
	library.favorite.connect(favorite)
	library.context.connect(_library_context)

func _footer(parent:Control):
	footer=S.row(S.panel(parent,S.PANE,10,3),8)
	status=S.btn(footer,"","ok",show_issues,"查看完整校验结果","ink",S.ACCENT,26)
	status.name="Issues"
	S.line(footer,true)
	tips=S.cut(S.label(footer,"拖动条目排序   ·   右键更多操作",12,S.FAINT))
	var schema:=S.btn(footer,"接口 v1","link",show_api,"查看数据契约与外部接口","quiet",S.SUB,25)
	schema.name="Interface"

func mid_width()->float:
	return size.x-workspace.pane.offset_left+workspace.pane.offset_right

func _layout():
	if not _booted:return
	var floating_left:=size.x<1020
	var floating_right:=size.x<755
	if drawer=="left" and not floating_left:drawer=""
	if drawer=="right" and not floating_right:drawer=""
	var lw:=clampf(size.x*.177,220,276)
	var rw:=clampf(size.x*.238,308,390)
	left.visible=(want_left and not floating_left) or drawer=="left"
	right.visible=(want_right and not floating_right) or drawer=="right"
	left.offset_right=lw
	right.offset_left=-rw
	workspace.pane.offset_left=lw if left.visible and not floating_left else 0.
	workspace.pane.offset_right=-rw if right.visible and not floating_right else 0.
	drawer_mask.visible=drawer!=""
	if drawer!="":
		content.move_child(drawer_mask,-1)
		content.move_child(left if drawer=="left" else right,-1)
	check_button.visible=size.x>=670
	brand.visible=size.x>=570
	state.visible=size.x>=815
	parameter_button.text="外部参数" if size.x>=620 else ("参数" if size.x>=495 else "")
	save_button.text="保存" if size.x>=602 else ""
	play_button.text="试算" if size.x>=602 else ""
	panel_button.icon=S.ic("inspect",S.ACCENT if right.visible else S.SUB)
	if shade.visible:ui.position_menu()
	if modal.visible:ui.resize_modal()
	var compact:=mid_width()<680
	if compact!=workspace.compact or _last_size==Vector2.ZERO:
		_render_soon()
	_last_size=size

func _render_soon():
	if not pending:
		pending=true
		call_deferred("_deferred_render")

func _deferred_render():
	pending=false
	if is_inside_tree() and _booted:workspace.render()

func toggle_library():
	if size.x<1020:drawer="" if drawer=="left" else "left"
	else:want_left=not want_left
	_layout()

func hide_inspector():
	want_right=false
	drawer=""
	_layout()

func toggle_inspector():
	if right.visible:hide_inspector()
	else:_show_inspector()

func _show_inspector():
	want_right=true
	drawer="right" if size.x<755 else ""
	_layout()

func _filtered()->Array:
	var result:=[]
	var query:=search.text.strip_edges().to_lower()
	if query=="" and not only_favorites and category=="":return doc.catalog.abilities
	for a in doc.catalog.abilities:
		if only_favorites and not a.id in favorites:continue
		if category!="" and a.category!=category:continue
		if query!="":
			if not _search_index.has(a.id) or not is_same(_search_index[a.id][0],a):
				var haystack:String=a.name+" "+a.id+" "+a.category+" "+a.description
				for s in D.SECTIONS:
					for r in a[s]:
						haystack+=" "+r.get("key",r.get("event",""))+" "+r.get("name",r.get("to",""))
						if s=="queries":haystack+=" "+" ".join(r.keys)
						if s=="cues":haystack+=" "+r.binding+" "+r.ref
				_search_index[a.id]=[a,haystack.to_lower()]
			if not _search_index[a.id][1].contains(query):continue
		result.append(a)
	return result

func refresh_library(reveal:=false):
	if _search_index.size()>doc.catalog.abilities.size()+32:_search_index.clear()
	var filtered:=_filtered()
	var errors:=[]
	for issue in doc.issues:
		if issue.severity=="error":errors.append(issue.ability)
	library.configure(filtered,doc.ability.get("id",""),favorites,errors)
	if reveal and doc.current>=0:library.reveal(doc.ability.id)
	count_label.text=str(filtered.size())
	star_button.icon=S.ic("star",S.GOLD if only_favorites else S.FAINT,16)
	filter_button.icon=S.ic("filter",S.ACCENT if category!="" else S.FAINT,16)
	filter_button.tooltip_text="当前分类 · "+category if category!="" else "按分类筛选"
	no_match.visible=filtered.is_empty()
	if filtered.is_empty():no_match.text="\n没有匹配项，试试其他关键词或清除筛选。" if doc.current>=0 else "\n还没有能力。"

func choose_category():
	var opts:={"":"全部分类"}
	for a in doc.catalog.abilities:opts[a.category]=a.category
	choices(filter_button,opts,func(value):category=value;refresh_library(),category)

func _reset_search():
	search.clear()
	only_favorites=false
	category=""

func find_references(key:String):
	_reset_search()
	search.text=key
	if not left.visible:toggle_library()
	refresh_library()
	ui.focus(search)

func favorite(id:String):
	if favorites.has(id):favorites.erase(id)
	else:favorites.append(id)
	var prefs:=ConfigFile.new()
	prefs.set_value("library","favorites",favorites)
	prefs.save(PREFS)
	refresh_library()
	workspace.render()

func toggle_favorites():
	only_favorites=not only_favorites
	refresh_library()

func choose(id:String):
	_back.clear()
	drawer=""
	_layout()
	doc.select(doc.find_id(id))
	refresh(false,true)

func _library_context(id:String):
	_back.clear()
	doc.select(doc.find_id(id))
	refresh(false,true)
	ability_menu()

func open_node(id:String):
	if doc.find_id(id)<0:return
	_remember(id)
	_reset_search()
	doc.select(doc.find_id(id))
	doc.pick("chains",0)
	doc.tab=3
	refresh(false,true)

func open_source_chain(id:String,i:int):
	_remember(id)
	_reset_search()
	doc.select(doc.find_id(id))
	pick("chains",i)

func _remember(id:String):
	if doc.current>=0 and doc.ability.id!=id:
		_back.append([doc.ability.id,doc.section,doc.index,doc.tab])
		if _back.size()>64:_back.pop_front()

func open_reference(id:String,section:String,index:int):
	_remember(id)
	locate(id,section,index)

func go_back():
	while not _back.is_empty():
		var target:Array=_back.pop_back()
		var index:=doc.find_id(target[0])
		if index<0:continue
		doc.select(index)
		doc.pick(target[1],target[2])
		doc.tab=target[3]
		break
	refresh(false,true)

func pick(s:String,i:int):
	doc.pick(s,i)
	_show_inspector()
	refresh(true)

func switch_tab(n:int):
	if doc.current<0:return
	var s:String=["phases","attributes","tags","chains","costs","cues"][n]
	if doc.ability[s].is_empty() and n==2:s="events"
	if doc.ability[s].is_empty() and n==2:s="queries"
	if n==0 and not doc.ability.effects.is_empty():s="effects"
	doc.pick(s,0)
	doc.tab=n
	refresh(false,true)

func refresh(reveal:=false,reset:=false):
	if not _booted:return
	timer.stop()
	if doc.stamp!=_last_stamp:
		doc.check(true)
		_last_stamp=doc.stamp
		if _draft_ready:draft_timer.start()
	refresh_library(reveal or reset)
	workspace.render(reveal)
	inspector.render(reveal or reset)
	_status()

func queue_edit():
	timer.start()
	draft_timer.start()
	_status()

func _update_edit():
	# Inspector edits always use Document.change and its copy-on-write snapshots.
	doc.check(true)
	_last_stamp=doc.stamp
	refresh_library()
	workspace.render()
	inspector.update_alert()
	_status()

func _status():
	undo_button.disabled=doc.history.is_empty()
	redo_button.disabled=doc.future.is_empty()
	play_button.disabled=doc.current<0
	parameter_button.disabled=doc.current<0
	state.text="有未保存的修改" if doc.dirty else ("读取失败" if doc.read_error!="" else "已保存")
	if not inspector.incomplete.is_empty():state.text="数字未填完"
	state.add_theme_color_override("font_color",S.GOLD if doc.dirty else S.FAINT)
	var errors:=0
	for issue in doc.issues:
		if issue.severity=="error":errors+=1
	var warnings:=doc.issues.size()-errors
	var col:=S.RED if errors else (S.GOLD if warnings else S.ACCENT)
	status.text=str(errors)+" 个错误" if errors else (str(warnings)+" 条提醒" if warnings else "校验通过")
	status.icon=S.ic("warn" if errors or warnings else "ok",col,15)
	status.add_theme_color_override("font_color",col)
	if doc.read_error!="":
		status.text="读取失败"
		status.icon=S.ic("warn",S.RED,16)
	if doc.current>=0:
		tips.text=["拖动条目排序  ·  效果可移入其他阶段","公式使用属性键名  ·  点击行编辑","选择检查对象与匹配方式  ·  各组条件同时成立","滚轮缩放  ·  拖动画布  ·  点击节点跳转","同一时机的消耗一起检查  ·  试算可调整初始资源","点击条目调整触发来源与挂点  ·  试算查看通知顺序"][doc.tab]

func notify_user(text:String,color:=S.INK):
	toast_text.text=text
	toast_text.add_theme_color_override("font_color",color)
	toast.reset_size()
	toast.position=Vector2((size.x-toast.size.x)/2,size.y-toast.size.y-44)
	toast.show()
	toast_timer.start()

func copy_text(text:String):
	DisplayServer.clipboard_set(text)
	notify_user("已复制到剪贴板",S.ACCENT)

func add_row(s:String,phase:="",mode:=""):
	doc.add(s,phase,"",mode)
	_show_inspector()
	refresh(true)
	var name_field=inspector.field_nodes.get("name")
	if is_instance_valid(name_field):ui.focus(name_field)

func retime(i:int,seconds:float):
	doc.pick("phases",i)
	doc.change("duration",seconds)
	refresh(false,true)

func shift(direction:int):
	if doc.section=="base":return
	doc.move(doc.section,doc.index,doc.adjacent(direction))
	refresh(true)

func clone_row():
	if doc.section=="base":duplicate_ability();return
	doc.clone_row()
	refresh(true)

func delete_row():
	if doc.section=="base":return
	var s:=doc.section
	if s=="phases" and doc.ability.phases.size()==1 and not doc.ability.effects.is_empty():
		notify_user("仍有关联效果，需至少保留一个阶段",S.GOLD)
		return
	var msg:="删除后可以撤销。"
	if s=="phases":msg="效果、消耗与表现会移到相邻阶段。没有其他阶段时，消耗和表现改为激活时触发。关联事件改为能力级触发。"
	if s in ["attributes","events","effects"]:msg="删除后请检查相关公式、连锁、消耗与表现通知。可撤销。"
	ui.confirm("删除"+D.TITLES[s],msg,"删除",func():doc.remove_row();refresh(true),true)

func row_context(s:String,i:int):
	doc.pick(s,i)
	refresh(false,true)
	item_menu()

func item_menu():
	var menu:=[]
	if doc.adjacent(-1)>=0:menu.append(["向上移动","up",shift.bind(-1)])
	if doc.adjacent(1)>=0:menu.append(["向下移动","down",shift.bind(1)])
	menu.append(["生成副本","copy",clone_row])
	menu.append(["删除"+D.TITLES[doc.section],"trash",delete_row,S.RED])
	ui.actions(menu)

func undo():
	if doc.history.is_empty():return
	doc.undo()
	refresh(true)

func redo():
	if doc.future.is_empty():return
	doc.redo()
	refresh(true)

func _process(delta:float):
	if not _booted:return
	if _draft_writer.is_started() and not _draft_writer.is_alive():_finish_draft()
	if is_visible_in_tree():workspace.tick(delta)

func choices(anchor,options:Dictionary,callback:Callable,selected:="",filterable:=false):
	ui.choices(anchor,options,callback,selected,filterable)

func _valid_id(value:String,path:=true)->bool:
	return RegEx.create_from_string("^[A-Za-z_][A-Za-z0-9_]*"+("(?:\\.[A-Za-z_][A-Za-z0-9_]*)*" if path else "")+"$").search(value)!=null

func new_ability():
	_create(false)

func duplicate_ability():
	if doc.current>=0:_create(true)

func _create(duplicate:bool):
	var template:=doc.ability if duplicate else {}
	var prefix:String=template.id+"_copy" if duplicate else "ability.new"
	var id:=doc.unique(prefix,doc.catalog.abilities,"id")
	var fields:={}
	var confirm:=func():
		var key:String=fields.id.text.strip_edges()
		var title:String=fields.title.text.strip_edges()
		if title=="":ui.fail("请填写能力名称");return
		if not _valid_id(key):ui.fail("ID 须以字母或下划线开头，可用数字和点号分层。");return
		if doc.find_id(key)>=0:ui.fail("此 ID 正在使用，请换一个。");return
		var source:Dictionary=fields.template
		ui.close()
		_reset_search()
		drawer=""
		doc.create(key,title,source)
		_show_inspector()
		refresh(false,true)
		notify_user("已创建「"+title+"」",S.ACCENT)
	ui.show("复制能力" if duplicate else "新建能力","copy" if duplicate else "plus",475,382,"创建",confirm)
	fields.template=template
	fields.title=ui.hint(ui.body,"能力名称",template.name+" 副本" if duplicate else "","例如  静电传导")
	fields.title.name="NewName"
	fields.id=ui.hint(ui.body,"能力 ID",id,"ability.example",true)
	fields.id.name="NewId"
	if not duplicate:
		var group:=S.col(ui.body,5)
		S.label(group,"起点",13,S.SUB)
		var b:=S.btn(group,"空白能力 · 一个执行阶段","down",Callable(),"可选用已有能力作为模板","outline")
		b.icon_alignment=HORIZONTAL_ALIGNMENT_RIGHT
		b.alignment=HORIZONTAL_ALIGNMENT_LEFT
		b.clip_text=true
		b.pressed.connect(func():
			var options:={"":"空白能力 · 一个执行阶段"}
			for a in doc.catalog.abilities:options[a.id]=a.name+"   ·   "+a.id
			choices(b,options,func(key):
				fields.template=doc.find_ability(key)
				b.text=options[key],fields.template.get("id",""),true))
	S.note(ui.body,"ID 是外部引用的稳定标识。复制后可独立编辑，连锁仍指向原目标。",S.FAINT,12)
	ui.focus(fields.title)

func open_dictionary(show_missing:=false):
	if not _booted:return
	ui.show("标签字典","tag",858,610)
	var browser:=TagBrowser.new()
	ui.body.add_child(browser)
	browser.setup(self)
	if show_missing:browser.show_unregistered()

func tag_options(prefix:="")->Dictionary:
	var tags:=D.Tags.dictionary(doc.catalog)
	var result:={}
	var keys:=tags.keys()
	keys.sort()
	for key in keys:
		if prefix!="" and not key.begins_with(prefix+"."):continue
		result[key]=key+("   ·   "+tags[key] if tags[key]!="" else "")
	return result

func rename_key(field:String):
	var old:String=doc.item[field]
	var is_base:=doc.section=="base"
	var is_word:=doc.section in ["phases","attributes"] or (doc.section=="effects" and field=="id")
	var controls:={}
	var confirm:=func():
		var key:String=controls.input.text.strip_edges()
		if not _valid_id(key,not is_word):
			ui.fail("请使用字母或下划线开头的英文标识"+("，不可含点号。" if is_word else "，可用点号分层。"));return
		if doc.section=="cues" and not key.begins_with("GameplayCue."):
			ui.fail("表现标签需要以 GameplayCue. 开头");return
		if doc.section=="costs" and doc.item.kind=="cooldown" and not key.begins_with("Cooldown."):
			ui.fail("共享冷却需要以 Cooldown. 开头");return
		if doc.section=="attributes" and key in ["true","false","and","or","not"]:
			ui.fail("这是公式保留字，请换一个。");return
		if key!=old:
			if (is_base and doc.find_id(key)>=0) or (is_word and doc.unique(key,doc.ability[doc.section],field)!=key):
				ui.fail("这个标识已经存在。");return
			doc.change(field,key)
		ui.close()
		refresh()
	ui.show("更改标识","edit",466,265,"确认修改",confirm)
	controls.input=ui.hint(ui.body,"新标识",old,"",true)
	if not is_word and not is_base:
		var prefix:=""
		if doc.section=="cues":prefix="GameplayCue"
		if doc.section=="costs" and doc.item.kind=="cooldown":prefix="Cooldown"
		var options:=tag_options(prefix)
		if not options.is_empty() and doc.item.get("type")!="custom":
			var b:=S.btn(ui.body,"从标签字典选择","search",Callable(),"","ink")
			b.pressed.connect(func():choices(b,options,func(key):controls.input.text=key,old,true))
	if doc.section=="events" or (doc.section=="effects" and doc.item.type=="event" and field=="key"):
		S.note(ui.body,"新事件请用 Event.系统.动作，例如 Event.Combat.Hit。只更改当前能力内的引用。")
	else:
		S.note(ui.body,"将更新此库中指向它的连锁。外部系统中的 ID 需另行迁移。" if is_base else "同步本能力内的相关引用。其他能力独立定义的同名标识不变。")
	ui.focus(controls.input)

func delete_ability():
	if doc.current<0:return
	var refs:=doc.refs_to(doc.ability.id)
	var danger:="同时删除其他能力中指向它的 %d 条连锁。"%refs if refs else "库内没有指向它的连锁。"
	ui.confirm("删除「"+doc.ability.name+"」",danger+"保存前请确认外部引用。此操作可撤销。","删除",func():
		doc.remove_ability()
		drawer=""
		_layout()
		refresh(false,true),true)

func ability_menu():
	var a:=doc.ability
	if a.is_empty():return
	ui.actions([["编辑能力信息","edit",pick.bind("base",-1)],["复制能力 ID","copy",copy_text.bind(a.id)],["生成副本","copy",duplicate_ability],["复制 JSON 定义","link",copy_text.bind(JSON.stringify(a,"  ",false))],["删除能力","trash",delete_ability,S.RED]])

func references():
	var id:String=doc.ability.get("id","")
	var options:={}
	var items=get_tree().get_first_node_in_group("ef_items")
	var world=get_tree().get_first_node_in_group("ef_world")
	if items:
		for item in items.screen.doc.data.items:
			if item.bindings.any(func(b):return b.ability_id==id):
				options["item:"+item.id]="物品   ·   "+item.name
	if world:
		for o in world.screen.doc.objects.values():
			if o.get("ability","")==id:options["world:"+o.id]="任务   ·   "+o.name
	if options.is_empty():
		notify_user("已启用的工坊中没有直接引用")
		return
	ui.choices(more_button,options,func(key):
		if key.begins_with("item:"):items.reveal_record(key.trim_prefix("item:"))
		else:world.reveal_record(key.trim_prefix("world:")),"",true)

func attach():
	var items=get_tree().get_first_node_in_group("ef_items")
	if items:items.attach_ability(doc.ability.id)

func file_menu():
	var entries:=[["导入能力库…","upload",import_catalog],["导出能力库…","drop",export_catalog],["重新从磁盘加载","repeat",reload_data],["外部接口","link",show_api],["使用帮助与快捷键","help",help]]
	if not doc.ability.is_empty() and not standalone:
		if get_tree().get_first_node_in_group("ef_items"):
			entries.push_front(["绑定到当前物品","box",attach])
		if get_tree().get_first_node_in_group("ef_items") or get_tree().get_first_node_in_group("ef_world"):
			entries.push_front(["查看引用","link",references])
	if _previous_draft()!="":entries.insert(2,["恢复本机草稿","repeat",offer_recovery])
	if not standalone:entries.append(["在独立窗口打开","expand",pop_out])
	ui.actions(entries,more_button)

func pop_out():
	if doc.dirty:
		notify_user("请先保存当前能力库",S.GOLD)
		return
	var args:=PackedStringArray(["--path",ProjectSettings.globalize_path("res://"),"--audio-driver","Dummy","--script","res://addons/ef_ability/open.gd"])
	if doc.current>=0:args.append_array(["--","--ability="+doc.ability.id,"--tab="+str(doc.tab)])
	var pid:=OS.create_instance(args)
	if pid<0:notify_user("未能启动窗口，请检查 Godot 可执行文件",S.RED)

func _target_options()->Dictionary:
	var opts:={}
	for a in doc.catalog.abilities:
		opts[a.id]=a.name+"   ·   "+a.id
	return opts

func add_chain(event:=""):
	if doc.current<0:return
	var opts:=_target_options()
	var state0:={"event":event if event!="" else (doc.emitted().front() if doc.emitted().size() else ""),"target":""}
	var used:={}
	for rule in doc.ability.chains:
		if rule.event==state0.event and rule.condition=="":used[rule.to]=true
	for key in opts:
		if key!=doc.ability.id and not used.has(key):
			state0.target=key
			break
	var confirm:=func():
		if state0.target=="":ui.fail("请选择要触发的目标能力。");return
		for rule in doc.ability.chains:
			if rule.event==state0.event and rule.to==state0.target and rule.condition=="":
				ui.fail("已有相同的无条件连锁。请选择其他事件或目标。")
				return
		ui.close()
		doc.add("chains","",state0.target,state0.event)
		_show_inspector()
		refresh(true)
	ui.show("新建连锁","chain",500,345,"建立连锁",confirm)
	S.label(ui.body,"来源  ·  "+doc.ability.name,14,S.ACCENT,true).clip_text=true
	var events:={}
	for e in doc.emitted():events[e]=e
	if events.size()>0:_dialog_choice("发出事件",state0,"event",events)
	else:S.note(ui.body,"将自动在能力结束时发出 Event.Ability.Complete。",S.GOLD)
	_dialog_choice("触发目标",state0,"target",opts)
	S.note(ui.body,"创建后可在详情中设置概率、延迟和成立条件。",S.FAINT,12)

func _dialog_choice(title:String,data:Dictionary,field:String,opts:Dictionary):
	var group:=S.col(ui.body,5)
	S.label(group,title,13,S.SUB)
	var b:=S.btn(group,opts.get(data[field],"选择目标…"),"down",Callable(),"","outline",S.SUB,36)
	b.icon_alignment=HORIZONTAL_ALIGNMENT_RIGHT
	b.alignment=HORIZONTAL_ALIGNMENT_LEFT
	b.clip_text=true
	b.name="pick_"+field
	b.pressed.connect(func():
		choices(b,opts,func(id):
			data[field]=id
			b.text=opts[id],data[field],field=="target"))

func select_target():
	choices(inspector.field_nodes.get("to",null),_target_options(),func(id):
		doc.change("to",id)
		refresh(),doc.item.to,true)

func formula_insert(anchor:Control,area:TextEdit):
	var opts:={}
	for a in doc.ability.attributes:opts[a.key]="变量   "+a.key+"  ·  "+a.name
	for fn in Formula.FUNCTIONS:opts[fn+"("]="函数   "+Formula.FUNCTIONS[fn]
	choices(anchor,opts,func(value):
		area.grab_focus()
		area.insert_text_at_caret(value),"",true)

func formula_dialog(key:String):
	var state0:={}
	var optional:=key=="condition"
	var confirm:=func():
		var expression:String=state0.editor.text.strip_edges()
		if not (optional and expression==""):
			var result:=Formula.check(expression,doc.variables().keys())
			if not result.ok:ui.fail(result.error);return
		doc.change(key,expression)
		ui.close()
		refresh()
	ui.show("编辑条件" if optional else "公式编辑器","formula",680,475,"应用",confirm)
	var top:=S.row(ui.body)
	S.cut(S.label(top,doc.item.get("name",D.TITLES[doc.section]),14,S.SUB,true))
	var insert:=S.btn(top,"函数与变量","plus",Callable(),"","tint")
	var editor:=TextEdit.new()
	state0.editor=editor
	editor.name="Expression"
	editor.wrap_mode=TextEdit.LINE_WRAPPING_BOUNDARY
	editor.custom_minimum_size.y=109
	editor.add_theme_font_override("font",S.font(false,true))
	editor.add_theme_font_size_override("font_size",17)
	editor.text=doc.item[key]
	S.highlight(editor,doc.variables().keys(),Formula.FUNCTIONS.keys())
	ui.body.add_child(editor)
	insert.pressed.connect(func():formula_insert(insert,editor))
	var result:=S.note(S.panel(ui.body,S.BG,12,10,7,S.EDGE),"",S.ACCENT,15)
	var check_formula:=func():
		var r:=Formula.evaluate(editor.text,doc.variables())
		if optional and editor.text.strip_edges()=="":result.text="条件留空 · 始终成立"
		elif not r.ok:result.text=r.error
		elif optional:result.text="当前条件成立" if r.value!=0 else "当前条件不成立"
		else:result.text="当前结果     "+S.dec(r.value,6)
		result.add_theme_color_override("font_color",S.ACCENT if r.ok or (optional and editor.text.strip_edges()=="") else S.RED)
		ui.error.hide()
	editor.text_changed.connect(check_formula)
	check_formula.call()
	if not doc.ability.attributes.is_empty():
		var flow:=HFlowContainer.new()
		ui.body.add_child(flow)
		for a in doc.ability.attributes:
			var b:=S.btn(flow,a.key+"  "+S.dec(a.value,4),"",_insert_text.bind(editor,a.key),a.name,"tint",S.SKY,28)
			b.custom_minimum_size.x=minf(190,S.font().get_string_size(b.text).x+24)
			b.clip_text=true
	S.note(ui.body,"可用运算符    "+Formula.OPERATORS,S.FAINT,12)
	S.note(ui.body,"使用 if(条件, 成立值, 否则值) 编写分支。Ctrl + Enter 应用。",S.SUB,13)
	ui.focus(editor)

func _insert_text(editor:TextEdit,value:String):
	editor.grab_focus()
	editor.insert_text_at_caret(value)

func _inputs_ready()->bool:
	if inspector.incomplete.is_empty():return true
	_show_inspector()
	ui.focus(inspector.incomplete.values().front())
	notify_user("请先填完标红的数字",S.RED)
	return false

func external_parameters():
	if doc.current<0 or not _inputs_ready():return
	if doc.stamp!=_last_stamp:
		timer.stop()
		_update_edit()
	for issue in doc.issues:
		if issue.ability==doc.ability.id and issue.severity=="error":
			show_issues()
			return
	workspace.playing=false
	parameters.open()

func simulate():
	if doc.current<0 or not _inputs_ready():return
	if API.has_errors(doc.check()):
		show_issues()
		return
	show_simulation(doc.catalog)

func show_simulation(catalog:Dictionary,title:="能力试算"):
	workspace.playing=false
	ui.show(title+"  ·  "+doc.ability.name,"play",940,650)
	var sim=load("res://addons/ef_ability/editor/simulator.gd").new()
	sim.name="AbilitySimulation"
	ui.body.add_child(sim)
	sim.size_flags_vertical=Control.SIZE_EXPAND_FILL
	sim.configure(catalog,doc.ability.id)
	sim.locate.connect(locate)

func locate(id:String,s:String,i:int):
	ui.close()
	_reset_search()
	doc.select(doc.find_id(id))
	if s in D.TABS:doc.tab=D.TABS[s]
	pick(s,i)

func show_issues():
	if doc.read_error!="":load_failure();return
	doc.check()
	_status()
	if not API.has_errors(doc.issues) and _registration_prompt():return
	ui.show("能力库校验","ok",620,400)
	if doc.issues.is_empty():
		S.gap(ui.body)
		S.icon(ui.body,"ok",S.ACCENT,36)
		var notice:=S.label(ui.body,"全部 %d 项能力通过校验"%doc.catalog.abilities.size(),16,S.INK,true)
		notice.horizontal_alignment=HORIZONTAL_ALIGNMENT_CENTER
		var sub:=S.note(ui.body,"已检查数据结构、公式、引用、时间范围和潜在循环。")
		sub.horizontal_alignment=HORIZONTAL_ALIGNMENT_CENTER
		S.gap(ui.body)
		return
	S.note(ui.body,"点击一项定位到对应条目。错误需在保存前修复，提醒可保留。")
	for issue in doc.issues.slice(0,120):
		var col:=S.RED if issue.severity=="error" else S.GOLD
		var a:=doc.find_ability(issue.ability)
		var title:String=a.get("name","能力库")+"  /  "+D.TITLES.get(issue.section,"")+"    "+issue.message
		var b:=S.btn(ui.body,title,"warn",locate.bind(issue.ability,issue.section,issue.index),title,"tint",col,39)
		b.clip_text=true
		b.alignment=HORIZONTAL_ALIGNMENT_LEFT
	if doc.issues.size()>120:S.note(ui.body,"先显示前 120 项。")

func help():
	ui.show("使用能力工坊","help",555,534)
	for pair in [["新建能力","Ctrl + N"],["快速搜索","Ctrl + K"],["保存能力库","Ctrl + S"],["撤销 / 重做","Ctrl + Z  /  Ctrl + Shift + Z"],["生成当前条目的副本","Ctrl + D"],["切换六个编辑页","Alt + 1 … 6"],["调整当前条目顺序","Alt + ↑ / ↓"],["收起能力库 / 详情","Ctrl + B / Ctrl + I"],["查看外部参数和调用键","Ctrl + E"],["能力试算","Ctrl + Enter"],["播放或暂停时间轴","Space"]]:
		var r:=S.row(ui.body)
		S.label(r,pair[0],14,S.SUB)
		S.gap(r)
		S.label(r,pair[1],14,S.ACCENT,false,true)
	S.note(ui.body,"点击条目在右侧编辑。拖动以排序，也可以将效果拖到其他阶段。改标识会检查引用，命中循环会在底部提示。",S.FAINT)

func show_api():
	ui.show("外部接口  ·  v1","link",688,518)
	if doc.current>=0:S.btn(ui.body,"查看当前能力的外部参数","link",external_parameters,"查找参数键与试算覆盖值","tint")
	S.note(ui.body,"上层系统只保存能力 ID、来源和覆盖值。调用方在检查成功后提交状态，表现接收器自行管理渲染资源。")
	S.note(ui.body,"parameters_for(id) 返回可覆盖的参数。将调用键和数值放入 overrides，作为 make_reference 的第 4 个参数。调用 effect_spec 或阶段计划时，沿用 plan.context 中的覆盖值。")
	var code:='var api = preload("res://addons/ef_ability/runtime/ability_api.gd").new()\nvar file = api.load_catalog()\nif file.ok:\n    api.configure(file.data)\n    var id = "%s"\n    var ref = api.make_reference(id, "Source.Environment", "demo")\n    var plan = api.resolve_reference(ref, {"tags": []})\n    if plan.ok:\n        var ctx = plan.context.merged(plan.state, true)\n        var cues = api.cue_packets(id, "activate", "", ctx)\n        print(plan.changes, cues.packets)\n    else:\n        print(plan.error)'%doc.ability.get("id","ability.id")
	var snippet:=S.note(S.panel(ui.body,S.BG,14,12,7,S.EDGE),code,S.ACCENT,14)
	snippet.add_theme_font_override("font",S.font(false,true))
	S.note(ui.body,"list_ids()  全部标识    ·    get_ability(id)  独立定义副本\nids_with_tag(path, mode, include_children)  按标签及其层级检索\nlisteners_for(event)  入口候选    ·    chains_for(id, event)  显式连锁\nevaluate(id, expression, overrides)  公式求值\nsnapshot()  导出完整字典    ·    validate(data)  获取校验问题")
	S.note(ui.body,"tag_dictionary()  标签路径与名称    ·    Tags.query(tags, expression)  组合匹配\nplan_activation(id, context, phase)  阶段留空时检查激活，否则只结算该阶段。传入 attributes、stacks 和 cooldowns（剩余秒数），成功后提交 state。grant、block、cancel 由宿主管理。")
	S.note(ui.body,'cue_packets(id, trigger, ref, context)  生成表现通知。ref 为阶段 ID、效果 ID 或发出事件。持有 CueRouter 实例，调用 bind_channel("vfx", 回调, "GameplayCue.FX") 注册，enqueue(packets, 实例编号) 投递，advance(秒数) 推进，cancel(实例编号) 中断。')
	S.note(ui.body,doc.path,S.FAINT,13)
	var bar:=S.row(ui.body)
	S.btn(bar,"复制调用示例","copy",copy_text.bind(code),"","outline")
	S.btn(bar,"复制库路径","copy",copy_text.bind(doc.path),"","outline")
	if doc.current>=0:S.btn(bar,"复制当前定义","copy",copy_text.bind(JSON.stringify(doc.ability,"  ",false)),"","outline")


func _registration_prompt()->bool:
	var report:=doc.tag_report()
	if report.invalid.is_empty() and report.required.is_empty():return false
	if not report.invalid.is_empty():
		ui.show("请修改新事件的路径","warn",535,326)
		S.note(ui.body,"原有事件仍可使用。新增事件请使用 Event.系统.动作，例如 Event.Combat.Hit。",S.GOLD)
		for key in report.invalid.keys().slice(0,32):
			S.btn(ui.body,key,"search",func():ui.close();find_references(key),"查看引用","outline")
	else:
		ui.show("保存前请登记新增路径","tag",545,332,"打开补登",open_dictionary.bind(true))
		S.note(ui.body,"补登先更新草稿。核对显示名称后，再保存能力库。")
		S.note(ui.body,"\n".join(report.required.keys()),S.SKY)
	return true

func save(force:=false,accept_broken_links:=false,accept_tag_conflict:=false):
	if not _inputs_ready():return
	if doc.read_error!="":load_failure();return
	if not doc.dirty:
		if FileAccess.get_sha256(doc.path)!=doc.disk_hash:reload_data()
		else:notify_user("当前已是最新版本")
		return
	if _registration_prompt():return
	var dictionary=get_tree().get_first_node_in_group("ef_tags")
	if dictionary and dictionary.screen.doc.dirty and not accept_tag_conflict:
		ui.confirm("标签字典有未保存的修改","保存能力库会使字典草稿基于旧版本。请先核对修改，或保留草稿并继续。","继续保存",save.bind(force,accept_broken_links,true),true)
		return
	if check_character_links.is_valid():
		var issue:String=check_character_links.call()
		if issue!="":
			ui.show("请检查角色能力引用","warn",490,255)
			S.note(ui.body,issue,S.RED)
			return
	if check_weapon_links.is_valid():
		var problem:String=check_weapon_links.call()
		if problem!="":
			ui.show("请检查武器能力引用","warn",490,270)
			S.note(ui.body,problem,S.RED)
			S.note(ui.body,"当前草稿已保留，项目能力库未写入。")
			return
	if not accept_broken_links and check_item_links.is_valid():
		var warning:String=check_item_links.call()
		if not warning.is_empty():
			ui.confirm("物品引用将失效",warning+"。可以取消并在物品工坊调整绑定。","仍然保存能力",save.bind(force,true,accept_tag_conflict),true)
			return
	var err:=doc.save(force)
	if err=="conflict":
		ui.confirm("磁盘文件已变化","其他窗口已写入此能力库。可先取消并导出副本，再重新加载。覆盖会替换磁盘版本。","覆盖磁盘版本",save.bind(true,accept_broken_links,accept_tag_conflict),true)
		return
	if err!="":
		write_draft()
		if API.has_errors(doc.issues):show_issues()
		else:notify_user(err,S.RED)
		return
	_clear_draft()
	_status()
	notify_user("已保存 %d 项能力"%doc.catalog.abilities.size(),S.ACCENT)

func _clear_draft():
	_finish_draft()
	if _draft_ready and FileAccess.file_exists(draft_path):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(draft_path))

func _draft_data()->Dictionary:
	return {"catalog":doc.catalog,"base":doc.disk_hash,"session":str(OS.get_process_id()),"selected":doc.ability.get("id","")}

func _autosave():
	if not doc.dirty:
		_clear_draft()
		return
	if _draft_writer.is_alive():
		draft_timer.start()
		return
	_finish_draft()
	# Published document snapshots are never modified in place. The worker only
	# encodes this version, without touching UI nodes or the active document.
	if _draft_writer.start(_persist_draft.bind(_draft_data(),ProjectSettings.globalize_path(draft_path)))!=OK:
		write_draft()

func _finish_draft():
	if _draft_writer.is_started() and not _draft_writer.wait_to_finish():
		notify_user("自动草稿未能写入，请及时保存或导出",S.RED)

func write_draft()->bool:
	if not _draft_ready:return false
	_finish_draft()
	if not doc.dirty:
		_clear_draft()
		return true
	if _persist_draft(_draft_data(),ProjectSettings.globalize_path(draft_path)):return true
	notify_user("草稿未能写入，请及时保存或导出",S.RED)
	return false

static func _persist_draft(draft:Dictionary,path:String)->bool:
	var file:=FileAccess.open(path+".tmp",FileAccess.WRITE)
	if file:
		file.store_string(JSON.stringify(draft,"",false,true))
		file.flush()
		var status_code:=file.get_error()
		file.close()
		if status_code==OK:
			var err:=DirAccess.rename_absolute(path+".tmp",path)
			if err==OK:return true
	return false

func _previous_draft()->String:
	var previous:=""
	var latest:=0
	for filename in DirAccess.get_files_at("user://"):
		if not filename.begins_with(_draft_prefix) or not filename.ends_with(".draft"):continue
		var path:="user://"+filename
		if _active_drafts.has(path):continue
		var pid:=filename.trim_prefix(_draft_prefix).get_slice("_",0).to_int()
		if pid>0 and pid!=OS.get_process_id() and OS.is_process_running(pid):continue
		var modified:=FileAccess.get_modified_time(path)
		if modified>=latest:
			latest=modified
			previous=path
	return previous

func offer_recovery():
	var previous:=_previous_draft()
	if previous=="":return
	var d=JSON.parse_string(FileAccess.get_file_as_string(previous))
	if not d is Dictionary or not d.get("catalog") is Dictionary or not _editable_shape(d.catalog):
		notify_user("草稿内容不完整，已保留本机文件",S.GOLD)
		return
	var draft:Dictionary=d.catalog
	if draft==doc.catalog:
		DirAccess.remove_absolute(ProjectSettings.globalize_path(previous))
		return
	var modified:bool=d.get("base")!=doc.disk_hash
	ui.show("发现未保存的草稿","repeat",465,237,"恢复草稿",func():
		ui.close()
		doc.replace(draft)
		if modified:doc.disk_hash=d.get("base","")
		doc.select(doc.find_id(d.get("selected","")))
		_reset_search()
		refresh(false,true)
		if write_draft():DirAccess.remove_absolute(ProjectSettings.globalize_path(previous)))
	S.note(ui.body,"原文件已变化。恢复后可导出副本，保存时会再询问。" if modified else "发现上次未完成的编辑。恢复仅替换内存中的内容，不会立即写入正式能力库。")
	var discard:=S.btn(ui.footer,"丢弃草稿","trash",func():
		ui.close()
		ui.confirm("丢弃草稿","确认永久删除上次的本机草稿？","丢弃",func():DirAccess.remove_absolute(ProjectSettings.globalize_path(previous)),true),"","ink",S.RED)
	ui.footer.move_child(discard,0)

func _editable_shape(data:Dictionary)->bool:
	if data.get("version")!=1 or not data.get("abilities") is Array:return false
	if not data.get("tag_dictionary",{}) is Dictionary:return false
	for key in data.get("tag_dictionary",{}):
		if not D.Tags.valid(key) or not data.tag_dictionary[key] is String:return false
	for a in data.abilities:
		if not a is Dictionary:return false
		for field in API.Validator.BASE:
			if field in API.EXTENSIONS and not a.has(field):continue
			if not a.get(field) is Array and field in D.SECTIONS:return false
			if field not in D.SECTIONS and not a.get(field) is String:return false
		for s in D.SECTIONS:
			for row in a.get(s,[]):
				if not row is Dictionary:return false
				for k in API.Validator.SECTIONS[s]:
					var kind=API.Validator.SECTIONS[s][k]
					if kind is Array or kind is Dictionary:
						if row.get(k) not in kind:return false
					elif kind=="tag_array":
						if not row.get(k) is Array:return false
						for tag in row[k]:
							if not tag is String:return false
					elif kind in ["time","number","chance","positive_integer"]:
						if not API.Validator.is_number(row.get(k)):return false
					elif not row.get(k) is String:return false
	return true

func reload_data():
	if doc.dirty:ui.confirm("从磁盘重新加载","将放弃当前未保存的修改及撤销记录。","重新加载",_reload,true)
	else:_reload()

func _reload():
	var id:String=doc.ability.get("id","")
	if not doc.open_catalog(doc.path):
		load_failure()
		return
	_clear_draft()
	doc.select(doc.find_id(id))
	_reset_search()
	refresh(false,true)
	notify_user("已重新加载")

func load_failure():
	ui.show("无法打开能力库","warn",540,270,"重新加载",func():ui.close();_reload(),true)
	S.note(ui.body,doc.read_error,S.RED)
	S.note(ui.body,"原文件已受到保护。请修复文件后重新加载，或导出当前副本。")
	S.note(ui.body,doc.path,S.FAINT)

func import_catalog():
	_file_dialog(false)

func export_catalog():
	if not _inputs_ready():return
	if API.has_errors(doc.check()):show_issues();return
	_file_dialog(true)

func _file_dialog(output:bool):
	if is_instance_valid(active_file):active_file.queue_free()
	active_file=FileDialog.new()
	var dialog:=active_file
	dialog.access=FileDialog.ACCESS_FILESYSTEM
	dialog.file_mode=FileDialog.FILE_MODE_SAVE_FILE if output else FileDialog.FILE_MODE_OPEN_FILE
	dialog.filters=PackedStringArray(["*.json ; 能力库 JSON"])
	dialog.title="导出能力库副本" if output else "导入能力库"
	dialog.use_native_dialog=false
	add_child(dialog)
	dialog.current_dir=ProjectSettings.globalize_path(doc.path.get_base_dir())
	if output:dialog.current_file="abilities_export.json"
	dialog.file_selected.connect(_selected_file.bind(output))
	dialog.popup_centered_clamped(Vector2i(850,560),.85)

func _selected_file(path:String,output:bool):
	if output:
		if path.get_extension().to_lower()!="json":path+=".json"
		if ProjectSettings.globalize_path(path).simplify_path().to_lower()==ProjectSettings.globalize_path(doc.path).simplify_path().to_lower():
			notify_user("这是当前能力库，请使用保存操作。",S.GOLD);return
		var res:=API.save_catalog(doc.catalog,path)
		notify_user("导出成功" if res.ok else res.error,S.ACCENT if res.ok else S.RED)
		return
	var res:=API.load_catalog(path)
	if not res.ok:
		ui.show("导入失败","warn",492,220)
		S.note(ui.body,res.error,S.RED)
		return
	ui.confirm("导入 %d 项能力"%res.data.abilities.size(),"将替换当前编辑内容。可以撤销，保存前不会更改磁盘上的能力库。","导入",func():
		doc.replace(res.data)
		_reset_search()
		refresh(false,true))

func _exit_tree():
	if _booted:write_draft()
	_active_drafts.erase(draft_path)

func confirm_quit():
	if not doc.dirty:get_tree().quit();return
	ui.show("保存当前修改？","save",470,216,"保存并关闭",func():
		ui.close()
		save()
		if not doc.dirty:get_tree().quit())
	S.note(ui.body,"也可以仅保留草稿，下次打开工坊时继续。")
	var quit_btn:=S.btn(ui.footer,"保留草稿并关闭","",func():
		if write_draft():get_tree().quit()
		else:ui.fail("无法保存草稿，请取消关闭并导出副本。"),"","ink")
	ui.footer.move_child(quit_btn,0)

func _input(event):
	if not _booted or not is_visible_in_tree() or not event is InputEventKey or not event.pressed or event.echo:return
	var focus:=get_viewport().gui_get_focus_owner()
	if focus and not is_ancestor_of(focus) and focus!=self:return
	if modal.visible or shade.visible:
		if ui.handle(event):get_viewport().set_input_as_handled()
		return
	var text_input:bool=focus is LineEdit or focus is TextEdit
	var command:bool=event.is_command_or_control_pressed()
	if command:
		match event.keycode:
			KEY_S:save()
			KEY_E:external_parameters()
			KEY_N:new_ability()
			KEY_K,KEY_F:
				if not left.visible:toggle_library()
				ui.focus(search)
			KEY_B:toggle_library()
			KEY_I:toggle_inspector()
			KEY_ENTER,KEY_KP_ENTER:simulate()
			KEY_D:clone_row()
			KEY_Z:
				if text_input:return
				if event.shift_pressed:redo()
				else:undo()
			KEY_Y:
				if text_input:return
				redo()
			_:return
	elif event.alt_pressed:
		if event.keycode>=KEY_1 and event.keycode<=KEY_6:switch_tab(event.keycode-KEY_1)
		elif event.keycode==KEY_UP:shift(-1)
		elif event.keycode==KEY_DOWN:shift(1)
		elif event.keycode==KEY_LEFT and not _back.is_empty():go_back()
		else:return
	elif event.keycode==KEY_ESCAPE:
		if drawer!="":drawer="";_layout()
		elif text_input:focus.release_focus()
		else:return
	elif not text_input:
		match event.keycode:
			KEY_SPACE:workspace.toggle()
			KEY_DELETE:
				if focus==library:delete_ability()
				elif doc.section!="base":delete_row()
				else:return
			KEY_F1:help()
			_:return
	else:return
	get_viewport().set_input_as_handled()
