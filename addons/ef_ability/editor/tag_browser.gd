@tool
extends HBoxContainer
## Project-wide directory. Changes go through Document so undo, draft and save are shared.
const S = preload("skin.gd")
const D = preload("document.gd")
const Tags = D.Tags
var native = ClassDB.instantiate(&"EFTagIndex") if ClassDB.class_exists(&"EFTagIndex") else null
var host
var tree := Tree.new()
var search: LineEdit
var details: VBoxContainer
var chosen := ""
var names := {}
var refs := {}
var items := {}
var _count: Label
var _registry: Button
var _missing := {}

func setup(editor):
	host = editor
	size_flags_vertical = SIZE_EXPAND_FILL
	add_theme_constant_override("separation",16)
	custom_minimum_size.y = 315
	var left := S.col(self,9)
	S.fill(left)
	left.size_flags_stretch_ratio = 1.15
	search = S.entry(left,"","搜索路径、中文名…")
	search.name = "TagSearch"
	search.clear_button_enabled = true
	tree.hide_root = true
	tree.name = "TagHierarchy"
	tree.size_flags_vertical = SIZE_EXPAND_FILL
	tree.add_theme_stylebox_override("panel",S.box(S.BG,8,S.EDGE,6,6))
	tree.add_theme_color_override("font_selected_color",S.ACCENT)
	tree.add_theme_stylebox_override("selected",S.box(S.HOVER,5))
	tree.add_theme_stylebox_override("selected_focus",S.box(S.HOVER,5))
	tree.add_theme_constant_override("v_separation",7)
	left.add_child(tree)
	var tools := S.row(left)
	_count = S.cut(S.label(tools,"",12,S.FAINT))
	_registry = S.btn(tools,"未登记","warn",show_unregistered,"查看缺少登记的路径并批量补登","tint",S.GOLD,30)
	_registry.name="UnregisteredTags"
	S.btn(tools,"新建标签","plus",_new_tag,"新建任意层级的标签","tint",S.ACCENT,30).name="NewTag"
	S.line(self,true)
	var right := S.scroll(self)
	details = S.col(right,10)
	S.fill(details)
	tree.item_selected.connect(_selected)
	search.text_changed.connect(_search)
	chosen = "GameplayCue.FX.Cast"
	if host.doc.current >= 0:
		for ref in Tags.references(host.doc.ability):
			if ref[1]==host.doc.section and ref[2]==host.doc.index:
				chosen=ref[0]
				break
	host.doc.reset_tag_refs()
	_rebuild()
	host.ui.focus(search)

func _rebuild():
	_missing=host.doc.unregistered_tags()
	_registry.text="未登记  %d" % _missing.size()
	_registry.visible=not _missing.is_empty()
	if native != null:
		var result:Dictionary = native.index_catalog(host.doc.catalog,Tags.FAMILIES.merged(Tags.STANDARD))
		names = result.names
		refs = result.refs
		_search(search.text)
		return
	names = Tags.dictionary(host.doc.catalog)
	refs.clear()
	for a in host.doc.catalog.abilities:
		for ref in Tags.references(a):
			if not refs.has(ref[0]): refs[ref[0]]=[]
			refs[ref[0]].append([a,ref[1],ref[2]])
	_search(search.text)

func _search(value: String):
	tree.clear()
	items.clear()
	var root := tree.create_item()
	var keys:Array = native.search(value) if native != null else names.keys()
	if native == null: keys.sort()
	var query := value.strip_edges().to_lower()
	var first := ""
	var count := 0
	var keep_choice := false
	for key in keys:
		if native == null and query!="" and not (key+" "+names[key]).to_lower().contains(query):continue
		if key==chosen:keep_choice=true
		if first.is_empty():first=key
		count += 1
		var chain := []
		var path: String = key
		while not path.is_empty() and not items.has(path):
			chain.push_front(path)
			path = Tags.parent(path)
		for entry in chain:
			var parent := Tags.parent(entry)
			var item := tree.create_item(items.get(parent,root))
			items[entry]=item
			var leaf: String = entry.get_slice(".",entry.count("."))
			item.set_text(0,leaf + ("   "+names[entry] if names[entry]!="" else ""))
			item.set_metadata(0,entry)
			item.set_tooltip_text(0,entry)
			item.set_icon(0,S.ic("tag",S.SKY if parent=="" else S.FAINT,15))
			item.set_custom_color(0,S.GOLD if _missing.has(entry) else (S.INK if parent=="" else S.SUB))
			item.collapsed = query=="" and not Tags.matches(chosen,entry)
	_count.text = "%d 个匹配项" % count
	if not keep_choice:chosen=first
	if items.has(chosen):
		items[chosen].select(0)
		_scroll_selected.call_deferred()
	else:
		S.clear(details)
		S.note(details,"没有匹配的标签，可以直接新建。")

func _scroll_selected():
	if is_inside_tree() and tree.get_selected():tree.scroll_to_item(tree.get_selected(),true)

func _reset_details():
	S.clear(details)
	details.get_parent().set_deferred("scroll_vertical",0)

func _selected():
	if not tree.get_selected():return
	chosen = tree.get_selected().get_metadata(0)
	_reset_details()
	var heading := S.row(details)
	S.icon(heading,"tag",S.ACCENT,20)
	var heading_text:String=names[chosen] if names[chosen]!="" else "已引用标签"
	if _missing.has(chosen):heading_text="未登记  ·  "+_missing[chosen]
	S.cut(S.label(heading,heading_text,17,S.INK,true))
	S.btn(heading,"","copy",host.copy_text.bind(chosen),"复制完整路径")
	S.note(details,chosen,S.ACCENT,14).add_theme_font_override("font",S.font(false,true))
	var bar := S.row(details,4)
	S.btn(bar,"编辑","edit",_form.bind(chosen,false),"同步此路径的精确引用","outline",S.SUB,29).name="EditTag"
	S.btn(bar,"子标签","plus",_form.bind(chosen,true),"在此路径下新建","ink",S.ACCENT,29)
	if _missing.has(chosen):
		S.btn(bar,"补登","check",show_unregistered,"查看待补登的路径","tint",S.GOLD,29)
	var usage: Array = refs.get(chosen,[])
	if host.doc.catalog.get("tag_dictionary",{}).has(chosen) and not _built_in(chosen):
		S.btn(bar,"","trash",_remove,"查看影响并移除自定义条目","ink",S.RED,28).name="RemoveTag"
	var links:Array=host.doc.external_tag_refs(chosen)
	if not links.is_empty():
		S.line(details)
		S.label(details,"外部引用   "+str(links.size()),14,S.SUB,true)
		_external_rows(S.col(details),links,0)
	S.line(details)
	S.label(details,"直接引用   "+str(usage.size()),14,S.SUB,true)
	if usage.is_empty():S.note(details,"当前能力库没有直接引用此路径。",S.FAINT)
	for ref in usage.slice(0,40):
		var callback: Callable = host.open_reference.bind(ref[0].id,ref[1],ref[2])
		var b:=S.btn(details,ref[0].name+"   ·   "+D.TITLES[ref[1]],D.GLYPHS[ref[1]],callback,ref[0].id,"outline")
		b.clip_text=true
		b.alignment=HORIZONTAL_ALIGNMENT_LEFT
	if usage.size()>40:
		S.btn(details,"在能力库查看全部","search",_find_all,"","tint")

func _external_rows(group:VBoxContainer,links:Array,start:int):
	var end:=mini(start+10,links.size())
	for i in range(start,end):
		var jump:Callable=links[i].get("open",Callable())
		var text:String=links[i].label
		if not jump.is_valid():
			S.note(group,text)
			continue
		var button:=S.btn(group,text,"link",_open_external.bind(jump),text,"outline")
		button.name="OpenExternalTag%d"%i
		button.clip_text=true
		button.alignment=HORIZONTAL_ALIGNMENT_LEFT
	_more_button(group,links.size()-end,_external_rows.bind(group,links,end))

func _open_external(jump:Callable):
	if jump.is_valid():
		host.ui.close()
		jump.call()

func show_unregistered():
	_reset_details()
	var paths:=_missing.keys()
	paths.sort()
	if paths.has(chosen):
		paths.erase(chosen)
		paths.push_front(chosen)
	S.label(details,"未登记路径   %d"%paths.size(),16,S.INK,true)
	if paths.is_empty():
		S.note(details,"所有已引用路径均已登记。",S.ACCENT)
		return
	S.note(details,"可修改显示名。补登会保留原路径和引用。")
	var fields:={}
	var buttons:=S.row(details)
	var hint:=S.note(details,"",S.RED)
	hint.hide()
	S.btn(buttons,"返回","back",_search.bind(search.text),"","outline")
	S.btn(buttons,"一键补登 %d 项"%paths.size(),"check",func():
		var entries:=_missing.duplicate()
		for path in fields:entries[path]=fields[path].text.strip_edges()
		var error:String=host.doc.register_tags(entries)
		if not error.is_empty():
			hint.text=error
			hint.show()
			return
		_applied(paths[0]),"","primary").name="RegisterTags"
	S.line(details)
	_registration_rows(paths,fields,0)

func _registration_rows(paths:Array,fields:Dictionary,start:int):
	var end:=mini(start+12,paths.size())
	for i in range(start,end):
		var path:String=paths[i]
		var row:=S.row(details)
		S.note(row,path,S.SKY)
		var field:=S.entry(row,_missing[path],"显示名称")
		field.set_meta("tag_path",path)
		fields[path]=field
	_more_button(details,paths.size()-end,_registration_rows.bind(paths,fields,end))

func _find_all():
	host.ui.close()
	host.find_references(chosen)

func _remove():
	_preview(chosen,"","",true)

func _built_in(key:String)->bool:
	return Tags.FAMILIES.has(key) or Tags.STANDARD.has(key)

func _impact(parent:VBoxContainer,caption:String,lines:Array):
	var group:=S.col(parent,4)
	S.label(group,"%s   %d" % [caption,lines.size()],13,S.FAINT if lines.is_empty() else S.SUB,true)
	if not lines.is_empty():_more(group,lines,0)

func _more(group:VBoxContainer,lines:Array,start:int):
	var end:=mini(start+20,lines.size())
	S.note(group,"\n".join(lines.slice(start,end)),S.INK,13)
	_more_button(group,lines.size()-end,_more.bind(group,lines,end))

func _more_button(group:VBoxContainer,left:int,more:Callable):
	if left<=0:return
	var button:=S.btn(group,"展开更多（剩余 %d 条）" % left,"",Callable(),"","tint",S.ACCENT,28)
	button.pressed.connect(func():
		group.remove_child(button)
		button.queue_free()
		more.call())

func _preview(old:String,key:String,title:String,remove:bool,previous:Dictionary={}):
	var plan:Dictionary
	if previous.is_empty():
		plan=host.doc.preview_tag(old,key,title,remove)
	else:
		plan=host.doc.confirm_tag(old,key,title,remove,previous)
		if plan.is_empty():
			_applied(Tags.parent(old) if remove else key)
			return
	var blocked:bool=not plan.error.is_empty()
	var migrate:bool=not remove and plan.get("migration",false)
	_reset_details()
	S.label(details,"移除标签" if remove else "更改路径",16,S.INK,true)
	var summary:=S.col(S.panel(details,S.CARD,12,9,7),4)
	S.note(summary,old,S.RED if remove else S.SUB,14)
	if not remove:
		S.note(summary,"→  "+key,S.ACCENT,14)
		S.note(summary,title,S.INK)
	if plan.children:
		S.note(summary,"保留 %d 条子路径及其引用。" % plan.children,S.GOLD,12)
	if blocked:
		S.note(details,plan.error,S.RED)
	elif migrate:
		S.note(details,"涉及 %d 个文件，预览差异后再确认保存。"%plan.files.size(),S.GOLD)
	elif not previous.is_empty():
		S.note(details,"引用已变化，请核对后再次确认。",S.GOLD)
	var buttons:=S.row(details)
	var back:=_selected if remove else _form.bind(old,false,{"path":key,"title":title})
	S.btn(buttons,"返回" if remove else "返回修改","back",back,"","outline").name="BackTag"
	var confirm:Button
	if migrate:
		confirm=S.btn(buttons,"预览跨库迁移","next",_migration.bind(old,key,title,plan),"","primary",S.GOLD)
	else:
		confirm=S.btn(buttons,"确认移除" if remove else "确认改名","trash" if remove else "check",
			_preview.bind(old,key,title,remove,plan),"","primary",S.RED if remove else S.ACCENT)
	confirm.name="ConfirmTag"
	confirm.disabled=blocked
	if blocked and migrate:
		_impact(details,"涉及文件",plan.files)
		_impact(details,"逐项差异",plan.diff)
	if blocked and plan.external.is_empty() and plan.references.is_empty() and plan.parameters.is_empty():return
	S.line(details)
	if not plan.external_checked:
		S.label(details,"外部引用   未检查",13,S.GOLD,true)
	else:
		_impact(details,"外部引用",plan.external)
	_impact(details,"精确引用",plan.references)
	if not remove:_impact(details,"参数键变化",plan.parameters)

func _migration(old:String,key:String,title:String,plan:Dictionary):
	_reset_details()
	var bar:=S.row(details)
	S.cut(S.label(bar,"跨库迁移",16,S.INK,true))
	S.btn(bar,"返回预览","back",_preview.bind(old,key,title,false),"","outline").name="BackTag"
	S.note(details,old+"  →  "+key,S.ACCENT,14)
	S.note(details,"确认后将备份并直接保存以下文件。无法撤销。",S.GOLD)
	_impact(details,"涉及文件",plan.files)
	_impact(details,"逐项差异",plan.diff)
	S.line(details)
	var status:=S.note(details,"",S.RED)
	status.hide()
	var commit:=S.btn(details,"确认迁移并保存","save",Callable(),"","primary",S.GOLD)
	commit.size_flags_horizontal=SIZE_SHRINK_END
	commit.name="CommitTagMigration"
	commit.pressed.connect(func():
		if commit.disabled:return
		commit.disabled=true
		var result:Dictionary=host.doc.commit_tag_migration(old,key,title,plan)
		if not result.ok:
			status.text=result.error
			if not result.backup.is_empty():status.text+="\n备份位置  "+result.backup
			status.show()
			return
		_migrated(old,key,result.backup))

func _migrated(old:String,key:String,backup:String):
	_reload(key)
	_reset_details()
	S.label(details,"迁移已保存",16,S.ACCENT,true)
	S.note(details,old+"  →  "+key,S.INK)
	var bar:=S.row(details)
	S.cut(S.label(bar,"备份位置",14,S.SUB,true))
	S.btn(bar,"复制路径","copy",host.copy_text.bind(ProjectSettings.globalize_path(backup)),"复制备份目录的绝对路径","outline")
	S.note(details,backup,S.SKY)
	S.btn(details,"查看标签","tag",_selected,"","tint").size_flags_horizontal=SIZE_SHRINK_BEGIN

func _reload(key:String):
	chosen=key
	host.refresh()
	search.text=""
	_rebuild()

func _applied(key:String):
	_reload(key)
	host.notify_user("已应用到草稿，保存能力库后生效",S.ACCENT)

func _new_tag():
	_form("",false)

func _form(key:String,child:bool,draft:Dictionary={}):
	_reset_details()
	var old := "" if child else key
	var path := key + "." if child else key
	if path.is_empty() and Tags.valid(search.text.strip_edges()):path=search.text.strip_edges()
	S.label(details,"新增标签" if old=="" else "编辑标签",16,S.INK,true)
	var input:LineEdit=host.ui.hint(details,"标签路径",draft.get("path",path),"State.Control.Frozen",true)
	input.name="TagPath"
	input.editable=not _built_in(old)
	var title:LineEdit=host.ui.hint(details,"显示名称",draft.get("title",_missing.get(old,names.get(old,""))),"例如  冻结")
	title.name="TagTitle"
	if old!="" and input.editable:
		S.note(details,"更改路径前可预览影响。仅同步精确引用，保留所有子路径。",S.FAINT,12)
	if input.editable:
		S.note(details,"新事件请用 Event.<系统>.<动作>，如 Event.Combat.Hit。旧事件可保留原路径。",S.SUB,12)
	var hint:=S.note(details,"",S.RED)
	hint.hide()
	var buttons:=S.row(details)
	S.btn(buttons,"取消","",_selected,"","outline")
	var apply:=S.btn(buttons,"应用","check",func():
		var updated:=input.text.strip_edges()
		if old!="" and updated!=old:
			_preview(old,updated,title.text,false)
			return
		var failure:String=host.doc.edit_tag(old,updated,title.text)
		if not failure.is_empty():
			hint.text=failure
			hint.show()
			return
		_applied(updated),"","primary")
	apply.name="ApplyTag"
	if old!="" and input.editable:
		var update_caption:=func(value:String):apply.text="应用" if value.strip_edges()==old else "预览改名"
		input.text_changed.connect(update_caption)
		update_caption.call(input.text)
	host.ui.focus(input if input.editable else title)
