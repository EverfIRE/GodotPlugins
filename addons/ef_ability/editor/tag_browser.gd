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
var _hint: Label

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
	_rebuild()
	host.ui.focus(search)

func _rebuild():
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
			item.set_custom_color(0,S.INK if parent=="" else S.SUB)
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

func _selected():
	if not tree.get_selected():return
	chosen = tree.get_selected().get_metadata(0)
	S.clear(details)
	var heading := S.row(details)
	S.icon(heading,"tag",S.ACCENT,20)
	S.cut(S.label(heading,names[chosen] if names[chosen]!="" else "已引用标签",17,S.INK,true))
	S.btn(heading,"","copy",host.copy_text.bind(chosen),"复制完整路径")
	S.note(details,chosen,S.ACCENT,14).add_theme_font_override("font",S.font(false,true))
	var bar := S.row(details,4)
	S.btn(bar,"编辑","edit",_form.bind(chosen,false),"同步此路径的精确引用","outline",S.SUB,29)
	S.btn(bar,"子标签","plus",_form.bind(chosen,true),"在此路径下新建","ink",S.ACCENT,29)
	var usage: Array = refs.get(chosen,[])
	if host.doc.catalog.get("tag_dictionary",{}).has(chosen) and usage.is_empty():
		S.btn(bar,"","trash",_remove,"移除未使用的自定义条目","ink",S.RED,28)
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

func _find_all():
	host.ui.close()
	host.find_references(chosen)

func _remove():
	var key:=chosen
	host.ui.confirm("移除标签","仅移除字典中「"+key+"」的项目定义。","移除",func():
		host.doc.remove_tag(key)
		host.refresh()
		host.open_dictionary(),true)

func _new_tag():
	_form("",false)

func _form(key:String,child:bool):
	S.clear(details)
	var old := "" if child else key
	var path := key + "." if child else key
	if path.is_empty() and Tags.valid(search.text.strip_edges()):path=search.text.strip_edges()
	S.label(details,"新增标签" if old=="" else "编辑标签",16,S.INK,true)
	var input:LineEdit=host.ui.hint(details,"标签路径",path,"State.Control.Frozen",true)
	input.name="TagPath"
	input.editable=not (Tags.FAMILIES.has(old) or Tags.STANDARD.has(old))
	var title:LineEdit=host.ui.hint(details,"显示名称",names.get(old,""),"例如  冻结")
	title.name="TagTitle"
	if old!="":
		S.note(details,"只同步库内完全相同的引用。子路径与外部引用保留原名。",S.FAINT,12)
	_hint=S.note(details,"",S.RED)
	var buttons:=S.row(details)
	S.btn(buttons,"取消","",_selected,"","outline")
	S.btn(buttons,"应用","check",func():
		var updated:=input.text.strip_edges()
		var failure:String=host.doc.edit_tag(old,updated,title.text)
		if not failure.is_empty():
			_hint.text=failure
			return
		chosen=updated
		host.refresh()
		search.clear()
		_rebuild()
		host.notify_user("已应用到草稿，保存能力库后生效",S.ACCENT),"","primary").name="ApplyTag"
	host.ui.focus(input if input.editable else title)
