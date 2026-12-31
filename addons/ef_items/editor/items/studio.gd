@tool
extends Control
const S=preload("../skin.gd")
const Layers=preload("../layers.gd")
const Doc=preload("document.gd")
const Form=preload("form.gd")
const Library=preload("library.gd")
const Bindings=preload("bindings.gd")
const I=Doc.Items
const Art=Form.Art
const LootDoc=preload("../loot/document.gd")
var open_loot:Callable
var loot_path:=""
var source
var doc:=Doc.new()
var ui:=Layers.new(self)
var form:=Form.new(self)
var binds:=Bindings.new(self)
var library:=Library.new()
var index:={}
var search_terms:={}
var source_stamp:=-1
var modal:ColorRect
var shade:ColorRect
var search:LineEdit
var kind:=""
var favorites:=[]
var favs_only:=false
var prefs:String
var fav_btn:Button
var category:Button
var count:Label
var empty:Label
var dirty:Label
var status:Label
var state_icon:TextureRect
var undo:Button
var redo:Button
var save_btn:Button
var tools:Button
var bind_btn:Button
var bind_count:Label
var left:PanelContainer
var mid:ScrollContainer
var right:PanelContainer
var split_a:Control
var split_b:Control
var ability_scroll:ScrollContainer
var tabs:HBoxContainer
var page:=1
var nav:=[]
var draft_timer:Timer
var search_timer:Timer
var note_timer:Timer
var last_message:=""
var ready_to_edit:=false

func timer(fn:Callable)->Timer:
	var t:=Timer.new()
	t.one_shot=true
	t.timeout.connect(fn)
	add_child(t)
	return t

func _ready():
	name="ItemStudio"
	theme=S.palette()
	clip_contents=true
	mouse_filter=MOUSE_FILTER_STOP
	doc.open(item_path)
	prefs="user://items_"+ProjectSettings.globalize_path(doc.path).sha256_text().left(16)+".cfg"
	var cfg:=ConfigFile.new()
	if FileAccess.file_exists(prefs) and cfg.load(prefs)==OK:favorites=cfg.get_value("library","favorites",[])
	draft_timer=timer(autosave)
	search_timer=timer(func():refresh_list(false))
	note_timer=timer(func():last_message="";update_status())
	sync_source()
	sync_index()
	var bg:=S.panel(self,S.BG)
	bg.set_anchors_and_offsets_preset(PRESET_FULL_RECT)
	var outer:=S.col(bg,0)
	var top:=S.row(S.panel(outer,S.PANE,13,9),7)
	S.icon(top,"box",S.ACCENT,22)
	S.cut(S.label(top,"物品工坊",19,S.INK,true))
	if open_loot.is_valid():
		S.btn(top,"掉落池","brand",open_loot,"配置掉落组、物品和概率","tint",S.ACCENT,31).name="OpenLoot"
	dirty=S.label(top,"",13,S.FAINT)
	undo=S.btn(top,"","undo",step.bind(false),"撤销   Ctrl + Z")
	redo=S.btn(top,"","redo",step.bind(true),"重做   Ctrl + Shift + Z")
	S.line(top,true)
	S.btn(top,"新建","plus",create,"新建物品   Ctrl + N","outline")
	tools=S.btn(top,"","more",func():more(tools),"复制、删除、快捷键")
	save_btn=S.btn(top,"保存","save",save,"保存物品库   Ctrl + S","primary",S.ACCENT,34)
	S.line(outer)
	tabs=S.row(outer,4)
	for i in 3:
		var tab:=S.btn(tabs,["物品库","物品详情","绑定能力"][i],["library","box","link"][i],show_page.bind(i))
		nav.append(tab)
		S.fill(tab)
		S.center_contents(tab)
	var main:=S.row(outer,0)
	main.size_flags_vertical=SIZE_EXPAND_FILL
	build_library(main)
	split_a=S.line(main,true)
	mid=S.scroll(main)
	var pad:=S.panel(mid,S.BG,15,15)
	S.fill(pad)
	form.body=S.col(pad,12)
	split_b=S.line(main,true)
	right=S.panel(main,S.PANE,14,15)
	var col:=S.col(right,12)
	var bar:=S.row(col,8)
	S.icon(bar,"link",S.ACCENT,19)
	S.label(bar,"绑定能力",16,S.INK,true)
	bind_count=S.label(bar,"",15,S.SUB,true,true)
	S.gap(bar)
	bind_btn=S.btn(bar,"添加","plus",binds.pick,"添加能力   Ctrl + E","tint")
	ability_scroll=S.scroll(col)
	binds.body=S.col(ability_scroll,12)
	S.fill(binds.body)
	S.line(outer)
	var foot:=S.row(S.panel(outer,S.PANE,12,3),5)
	state_icon=S.icon(foot,"ok",S.ACCENT,15)
	status=S.cut(S.label(foot,"",13,S.FAINT))
	S.btn(foot,"快捷键","help",shortcuts,"F1","quiet",S.SUB,26)
	modal=mask(Color(0,0,0,.6))
	shade=mask(Color(0,0,0,.15))
	shade.gui_input.connect(func(e):
		if e is InputEventMouseButton and e.pressed:ui.hide_menu();shade.accept_event())
	resized.connect(layout)
	visibility_changed.connect(activate)
	ready_to_edit=true
	refresh()
	layout()
	var old:=doc.previous_draft()
	if old!="" and doc.read_error=="":
		ui.confirm("发现未保存的物品草稿","上次编辑的物品尚未写入项目，恢复后可撤销。","恢复草稿",func():
			if doc.recover(old):refresh();changed()
			else:notify("草稿损坏，已保留原文件",S.RED))
		ui.footer.move_child(S.btn(ui.footer,"丢弃草稿","trash",func():
			ui.confirm("丢弃草稿","删除这份本机草稿？项目文件保留。","丢弃",doc.remove_draft.bind(old),true),"","ink",S.RED),0)

func mask(c:Color)->ColorRect:
	var m:=ColorRect.new()
	m.color=c
	add_child(m)
	m.set_anchors_and_offsets_preset(PRESET_FULL_RECT)
	m.hide()
	return m

func build_library(main:Control):
	left=S.panel(main,S.PANE,10,12)
	var col:=S.col(left,9)
	var row:=S.row(col,7)
	S.label(row,"物品库",16,S.INK,true)
	count=S.label(row,"",13,S.SUB,false,true)
	S.gap(row)
	S.btn(row,"","filter",reset_filters,"重置筛选与搜索")
	search=S.entry(col,"","搜索物品、标签或能力")
	search.right_icon=S.ic("search")
	search.clear_button_enabled=true
	search.text_changed.connect(func(_t):search_timer.start(.08))
	var filters:=S.row(col,6)
	category=S.btn(filters,"全部类型","down",func():
		ui.choices(category,{"":"全部类型"}.merged(I.KINDS),func(k):kind=k;refresh_list(false),kind),"按类型筛选","outline")
	S.fill(category)
	category.alignment=HORIZONTAL_ALIGNMENT_LEFT
	category.icon_alignment=HORIZONTAL_ALIGNMENT_RIGHT
	fav_btn=S.btn(filters,"","star",func():favs_only=not favs_only;refresh_list(false),"仅显示收藏")
	empty=S.note(col,"没有匹配的物品。试试清空搜索或重置筛选。",S.SUB)
	library.setup(S.scroll(col),self)

func dropdown(parent:Control,options:Dictionary,value:String,fn:Callable,color:=S.INK)->Button:
	var b:=S.btn(parent,options.get(value,"请选择"),"down",Callable(),"","outline",S.SUB,35)
	S.fill(b)
	b.clip_text=true
	b.alignment=HORIZONTAL_ALIGNMENT_LEFT
	b.icon_alignment=HORIZONTAL_ALIGNMENT_RIGHT
	b.add_theme_color_override("font_color",color)
	b.set_meta("selected",value)
	b.pressed.connect(func():ui.choices(b,options,func(key):
		b.text=options[key]
		b.set_meta("selected",key)
		fn.call(key),b.get_meta("selected")))
	return b

func show_page(n:int):
	page=n
	layout()

func layout():
	if not ready_to_edit:return
	var wide:=size.x>=1060
	var dual:=size.x>=798
	tabs.visible=not wide
	left.visible=wide or page==0
	mid.visible=wide or page==1 or (dual and page==2)
	right.visible=wide or page==2 or (dual and page==1)
	split_a.visible=wide
	split_b.visible=mid.visible and right.visible
	left.custom_minimum_size.x=clampf(size.x*.20,224,318) if wide else 0
	left.size_flags_horizontal=SIZE_FILL if wide else SIZE_EXPAND_FILL
	right.custom_minimum_size.x=clampf(size.x*(.31 if wide else .43),342,560) if dual else 0
	right.size_flags_horizontal=SIZE_FILL if dual else SIZE_EXPAND_FILL
	nav[2].visible=not dual
	for i in nav.size():
		var active:bool=i==page or (dual and page==2 and i==1)
		nav[i].add_theme_stylebox_override("normal",S.box(Color(S.ACCENT,.13) if active else S.CLEAR,5))
	dirty.visible=size.x>550
	ui.resize_modal()
	if shade.visible:ui.position_menu()

func sync_index():
	if source_stamp==source.doc.stamp:return
	source_stamp=source.doc.stamp
	library.invalidate()
	index=I.index_of(source.doc.catalog)
	search_terms.clear()
	for a in index.values():
		var tags:=PackedStringArray()
		for t in a.tags:tags.append(t.key)
		search_terms[a.id]=(a.name+" "+a.id+" "+a.category+" "+" ".join(tags)).to_lower()

func activate():
	if not ready_to_edit or not is_visible_in_tree():return
	sync_source()
	if not source.doc.dirty and not source.modal.visible and Doc.hash_of(source.doc.path)!=source.doc.disk_hash:source.reload_data()
	var changed_source:bool=source_stamp!=source.doc.stamp
	sync_index()
	if not doc.dirty and not modal.visible and Doc.hash_of(doc.path)!=doc.disk_hash:
		var id:String=doc.item.get("id","")
		doc.open(doc.path)
		doc.select(doc.find(id))
		refresh()
	elif changed_source:
		if modal.visible:ui.close()
		last_message=""
		refresh_list(false)
		render_bindings()
		update_status()
	layout()

func refresh_list(reveal:bool):
	library.refresh(reveal)
	category.text=I.KINDS.get(kind,"全部类型")
	fav_btn.icon=S.ic("star",S.GOLD if favs_only else S.SUB,18)
	count.text=str(library.rows.size())+" / "+str(doc.data.items.size())
	empty.visible=library.rows.is_empty()

func reset_filters():
	kind=""
	favs_only=false
	search.clear()
	refresh_list(true)

func favorite(id:String):
	if favorites.has(id):favorites.erase(id)
	else:favorites.append(id)
	var cfg:=ConfigFile.new()
	cfg.set_value("library","favorites",favorites)
	cfg.save(prefs)
	refresh_list(false)

func choose(i:int,close_library:=true):
	var same:=doc.current==i
	doc.select(i)
	if close_library:show_page(1)
	last_message=""
	if same:
		update_status()
		return
	mid.scroll_vertical=0
	ability_scroll.scroll_vertical=0
	library.ensure()
	library.queue_redraw()
	form.build()
	render_bindings()
	update_status()

func reveal(i:int):
	last_message=""
	if modal.visible:ui.close()
	ui.hide_menu()
	reset_filters()
	doc.select(i)
	show_page(1)
	refresh(true)

func refresh(reset:=false):
	library.invalidate()
	if reset:
		mid.scroll_vertical=0
		ability_scroll.scroll_vertical=0
	refresh_list(true)
	form.build()
	render_bindings()
	update_status()

func render_bindings():
	bind_count.text=str(doc.item.get("bindings",[]).size())
	bind_btn.disabled=doc.item.is_empty()
	binds.build()

func change(key:String,value,rebuild:=false,typing:=false):
	doc.edit(key,value,typing)
	if rebuild:form.build()
	if key in ["name","tags","id","rarity","icon"]:
		library.update_row(doc.current)
		library.queue_redraw()
		if search.text!="":search_timer.start(.12)
	changed()

func binding_changed():
	library.update_row(doc.current)
	render_bindings()
	library.queue_redraw()
	if search.text!="":refresh_list(false)
	changed()

func reveal_last():
	await get_tree().process_frame
	if is_inside_tree():ability_scroll.scroll_vertical=ceili(ability_scroll.get_v_scroll_bar().max_value)

func changed():
	draft_timer.start(1.2)
	last_message=""
	update_status()

func update_status():
	undo.disabled=doc.history.is_empty()
	redo.disabled=doc.future.is_empty()
	dirty.text="●  未保存" if doc.dirty else "已保存"
	dirty.add_theme_color_override("font_color",S.GOLD if doc.dirty else S.FAINT)
	save_btn.disabled=doc.read_error!=""
	if last_message!="":return
	var issue:=doc.read_error
	if issue.is_empty() and not doc.item.is_empty():issue=I.check_item(doc.item,index)
	state_icon.texture=S.ic("warn",S.RED,15) if issue!="" else S.ic("ok",S.ACCENT,15)
	status.text=issue if issue!="" else "%d 件物品    ·    %d 项可用能力    ·    %s"%[doc.data.items.size(),index.size(),"能力库有未保存修改" if source.doc.dirty else ("已连接能力工坊" if linked() else "本地能力库")]
	status.tooltip_text=status.text
	status.add_theme_color_override("font_color",S.RED if issue!="" else S.SUB)

func notify(msg:String,color:=S.SUB):
	last_message=msg
	state_icon.texture=S.ic("warn",color,15) if color in [S.RED,S.GOLD] else S.ic("ok",S.ACCENT,15)
	status.text=msg
	status.tooltip_text=msg
	status.add_theme_color_override("font_color",color)
	note_timer.start(3.5)

func step(forward:bool):
	doc.step(forward)
	changed()
	refresh()

func copy_id():
	if doc.item.is_empty():return
	DisplayServer.clipboard_set(doc.item.id)
	notify("已复制 "+doc.item.id,S.ACCENT)

func create(clone:=false):
	if clone and doc.item.is_empty():return
	var state:={"kind":doc.item.kind if clone else (kind if kind!="" else "equipment")}
	var base:Dictionary=doc.item if clone else {}
	var fields:={}
	var confirm:=func():
		var id:String=fields.id.text.strip_edges()
		var title:String=fields.title.text.strip_edges()
		if not I.API.Tags.valid(id):ui.fail("ID 需用英文、数字或下划线，以点分层");return
		if doc.find(id)!=-1:ui.fail("ID 已存在，请更换 ID");return
		if title.is_empty():ui.fail("请填写物品名称");return
		var item:=base.duplicate(true) if clone else I.create(id,title,state.kind)
		item.id=id
		item.name=title
		ui.close()
		doc.append(item)
		changed()
		reveal(doc.current)
	ui.show("复制物品" if clone else "新建物品","copy" if clone else "box",540,450,"创建",confirm)
	if not clone:
		var row:=S.row(ui.body,7)
		var opts:={}
		for k in I.KINDS:
			var c:=S.col(row,6)
			S.fill(c)
			var b:=Art.tile(c,I.BASIC_ICON[k],S.SUB,70,func():
				state.kind=k
				fields.id.text=doc.unique(k+".new_")
				for key in opts:opts[key].button_pressed=key==k)
			b.toggle_mode=true
			b.button_pressed=k==state.kind
			b.size_flags_horizontal=SIZE_SHRINK_CENTER
			b.add_theme_stylebox_override("pressed",S.box(S.PANE.lerp(S.ACCENT,.18),9,S.ACCENT,6,6))
			opts[k]=b
			S.label(c,I.KINDS[k],13,S.INK,true).horizontal_alignment=HORIZONTAL_ALIGNMENT_CENTER
	else:S.note(ui.body,"复制全部属性和能力引用。源能力仍由两件物品共享。")
	fields.title=ui.hint(ui.body,"物品名称",base.name+" 副本" if clone else "","在游戏中显示的名称")
	fields.id=ui.hint(ui.body,"唯一 ID",doc.unique(base.id+"_copy_" if clone else state.kind+".new_"),"如 equip.iron_sword",true)
	ui.focus(fields.title)

func remove():
	if doc.item.is_empty():return
	ui.confirm("删除物品","删除「"+doc.item.name+"」及其绑定？源能力会保留。","删除",func():
		doc.delete()
		changed()
		refresh(true),true)

func more(anchor=null):
	var opts:=[]
	if not doc.item.is_empty():
		opts=[["复制物品    Ctrl + D","copy",create.bind(true)],["复制 ID","link",copy_id],["取消收藏" if favorites.has(doc.item.id) else "收藏物品","star",favorite.bind(doc.item.id)],["删除物品","trash",remove,S.RED]]
	if open_loot.is_valid() and not doc.item.is_empty():
		opts.append(["查看掉落引用","link",open_loot.bind(doc.item.id)])
	opts.append(["重新加载物品库","repeat",reload_items])
	opts.append(["快捷键","help",shortcuts])
	ui.actions(opts,anchor)

func reload_items():
	var reload:=func():
		if I.read(doc.path).is_empty():notify("物品文件已损坏，未加载",S.RED);return
		doc.open(doc.path)
		autosave()
		refresh(true)
	if doc.dirty:ui.confirm("重新加载","丢弃未保存的物品修改？","重新加载",reload,true)
	else:reload.call()

func tag_choices()->Dictionary:
	sync_source()
	var options:Dictionary=source.tag_options()
	if doc.tag_source!=null:
		var defs:Dictionary=source.doc.catalog.get("tag_dictionary",{})
		for path in options.keys():
			if not doc.tag_source.Registry.declared(path,defs):options.erase(path)
	return options

func _register_tags():
	var entries:=doc.required_tags.duplicate()
	var fields:={}
	ui.show("补登物品标签 · %d 项"%entries.size(),"tag",540,420,"加入能力草稿",func():
		for path in fields:entries[path]=fields[path].text.strip_edges()
		var error:String=doc.tag_source.register_tags(entries)
		if error!="":ui.fail(error);return
		ui.close()
		source.refresh()
		sync_index()
		notify("已补登到能力草稿。再次保存物品时可确认保存两个库。",S.ACCENT))
	S.note(ui.body,"请核对下列新增标签的显示名称。补登只修改能力草稿，可在能力工坊撤销。")
	_tag_fields(entries.keys(),entries,fields,0)
	ui.focus(fields.values().front())

func _tag_fields(paths:Array,entries:Dictionary,fields:Dictionary,start:int):
	var end:=mini(start+12,paths.size())
	for i in range(start,end):
		var path:String=paths[i]
		var row:=S.row(ui.body)
		S.note(row,path,S.SKY)
		var field:=S.entry(row,entries[path],"显示名称")
		field.set_meta("tag_path",path)
		fields[path]=field
	if end<paths.size():
		var more_btn:=S.btn(ui.body,"展开更多（剩余 %d 项）"%(paths.size()-end),"",Callable(),"","tint")
		more_btn.pressed.connect(func():
			more_btn.queue_free()
			_tag_fields(paths,entries,fields,end))

func save(force:=false):
	var focus:=get_viewport().gui_get_focus_owner()
	if focus and is_ancestor_of(focus):focus.release_focus()
	sync_source()
	sync_index()
	if source.doc.dirty:
		var errors:=I.validate(doc.data,index)
		if not errors.is_empty():
			reveal(errors[0].row)
			notify(errors[0].message,S.RED)
			return
		ui.confirm("先保存能力库","有未保存的能力修改。保存能力库并校验成功后，再保存物品库。","保存能力并继续",func():
			source.save()
			if source.doc.dirty:open_tool("ability")
			else:save())
		return
	if source.doc.read_error!="" or Doc.hash_of(source.doc.path)!=source.doc.disk_hash:
		notify("能力库文件有变化，请先在能力工坊重新加载",S.RED)
		return
	var loot_problem:=LootDoc.check_links(loot_path,doc.data)
	if not loot_problem.is_empty():
		var previous:Dictionary=LootDoc.API.item_index(I.read(doc.path)).get(loot_problem.get("missing",""),{})
		ui.show("请检查掉落池引用","warn",490,308)
		S.note(ui.body,loot_problem.message,S.RED)
		if loot_problem.has("missing") and not previous.is_empty():
			S.note(ui.body,"更换 ID 时可以先恢复旧物品，保留新旧两项并保存物品库。切换掉落引用并保存后，再删除旧物品。")
			S.btn(ui.body,"恢复旧物品到草稿","undo",func():
				ui.close()
				doc.append(previous)
				changed()
				refresh(true),"","tint").name="RestoreLootItem"
		return
	var err:=doc.save(index,force)
	if err=="conflict":
		ui.confirm("物品文件已在外部更改","覆盖磁盘上的改动？也可取消后从更多菜单重新加载。","覆盖并保存",save.bind(true),true)
		return
	if err!="":
		if doc.current>=0:reveal(doc.current)
		if not doc.required_tags.is_empty():
			_register_tags()
			return
		notify(err,S.RED)
		return
	update_status()
	notify("已保存 %d 件物品"%doc.data.items.size(),S.ACCENT)

func autosave():
	var err:=doc.schedule_draft()
	if err==ERR_BUSY:draft_timer.start(.5)
	elif err!=OK:notify("本机草稿写入失败，请手动保存",S.RED)

func _exit_tree():
	doc.dispose()

func shortcuts():
	ui.show("物品工坊快捷键","help",470,535)
	var entries:={"Ctrl + N":"新建物品","Ctrl + D":"复制当前物品","Ctrl + K / F":"搜索物品或绑定的能力","Ctrl + E":"从能力工坊添加","↑ ↓   /   Enter":"在搜索结果中选择并确认","Alt + ↑ ↓":"切换到上一件或下一件","Ctrl + S":"校验并保存","Ctrl + Z / Y":"撤销或重做","Delete":"删除当前物品","Esc":"关闭弹层或清空搜索"}
	for key in entries:
		var row:=S.row(ui.body)
		S.cut(S.label(row,entries[key]))
		S.chip(row,key,S.SKY)

func _input(e):
	if not ready_to_edit or not is_visible_in_tree() or not e is InputEventKey or not e.pressed or e.echo:return
	var focus:=get_viewport().gui_get_focus_owner()
	if focus and not is_ancestor_of(focus) and focus!=self:return
	if modal.visible or shade.visible:
		if not shade.visible and is_instance_valid(binds.filter) and focus==binds.filter and e.keycode in [KEY_UP,KEY_DOWN]:
			binds.navigate(1 if e.keycode==KEY_DOWN else -1)
		elif not ui.handle(e):return
	elif e.is_command_or_control_pressed():
		match e.keycode:
			KEY_N:create()
			KEY_S:save()
			KEY_D:create(true)
			KEY_E:binds.pick()
			KEY_F,KEY_K:show_page(0);ui.focus(search)
			KEY_Z,KEY_Y:
				if focus is LineEdit or focus is TextEdit:return
				step(e.shift_pressed or e.keycode==KEY_Y)
			_:return
	elif e.alt_pressed and e.keycode in [KEY_UP,KEY_DOWN]:library.adjacent(1 if e.keycode==KEY_DOWN else -1)
	elif focus==search and e.keycode in [KEY_ENTER,KEY_KP_ENTER,KEY_DOWN,KEY_UP,KEY_ESCAPE]:
		refresh_list(false)
		if e.keycode==KEY_ESCAPE:reset_filters();search.release_focus();show_page(1)
		elif not library.rows.is_empty():
			if e.keycode in [KEY_ENTER,KEY_KP_ENTER]:
				search.release_focus()
				choose(doc.current if library.rows.has(doc.current) else library.rows.front())
			else:
				var n:=library.rows.find(doc.current)
				choose(library.rows[posmod(n+(1 if e.keycode==KEY_DOWN else -1),library.rows.size())],false)
	elif e.keycode==KEY_F1:shortcuts()
	elif e.keycode==KEY_DELETE and not (focus is LineEdit or focus is TextEdit):remove()
	else:return
	get_viewport().set_input_as_handled()

# Read-only ability source for projects without the ability editor.
class CatalogSource extends RefCounted:
	const Document=preload("../document.gd")
	var doc:=Document.new()
	var modal:={"visible":false}
	func reload_data():
		doc.open_catalog()

	func tag_options()->Dictionary:
		var names:=Document.Tags.dictionary(doc.catalog)
		var keys:=names.keys()
		keys.sort()
		var options:={}
		for key in keys:
			options[key]=key+("   ·   "+names[key] if names[key]!="" else "")
		return options

var local_source:=CatalogSource.new()
var item_path:=I.PATH

func linked()->bool:
	return is_instance_valid(source) and source!=local_source

func sync_source():
	var editor=get_tree().get_first_node_in_group("ef_ability")
	var next=editor.screen if editor and editor.screen._booted else local_source
	if not is_instance_valid(source) or next!=source:
		if linked() and source.tree_exiting.is_connected(_detach):source.tree_exiting.disconnect(_detach)
		source=next
		source_stamp=-1
		if linked() and not source.tree_exiting.is_connected(_detach):
			source.tree_exiting.connect(_detach,CONNECT_ONE_SHOT)
	_sync_registration()

func _sync_registration():
	var provider=source.doc if source.doc is Object and source.doc.has_method("register_tags") else null
	if doc.tag_source==provider:return
	if is_instance_valid(modal) and modal.visible and not doc.required_tags.is_empty():ui.close()
	doc.required_tags={}
	doc.tag_source=provider

func _detach():
	source=local_source
	source_stamp=-1
	_sync_registration()
	if is_inside_tree():activate.call_deferred()

func open_tool(_id:String):
	to_source("")

func to_source(id:String,create:=false,section:="base",index:=-1):
	var editor=get_tree().get_first_node_in_group("ef_ability")
	if editor:editor.reveal_record(id,section,index,create)
	else:notify("编辑源定义需要启用能力工坊。当前可绑定、覆盖和试算本地能力。",S.GOLD)
