@tool
extends RefCounted
## A document-local clipboard. Keep text editing and the OS clipboard independent.
const S:=preload("skin.gd")
var host
var payload:={}
var _roots:={}
var _primary:=""
var _source:=""
var _screen:=""
var _count:=0
var _cut:=false
var _incoming:={}

func _init(owner):
	host=owner

func capture(cut:bool)->void:
	host.finish_edit()
	var doc=host.doc
	if doc.selected=="":return
	var family:Dictionary=doc._family(host.canvas.chosen)
	if family.is_empty():
		if not cut and host.canvas.chosen.size()==1 and not doc.schema.is_custom(doc.selected):
			payload.clear()
			host._copy()
		else:host._notify("请选择未锁定的自定义组件。内置控件可复制样式。",S.GOLD)
		return
	payload.clear()
	_incoming.clear()
	_source=doc.path
	_screen=doc.screen
	_primary=doc.selected
	_roots=host.canvas.chosen.duplicate()
	_count=0
	_cut=cut
	var page:Dictionary=doc.data[_screen]
	for id in family:payload[id]=page[id].duplicate(true)
	if cut:
		# Restore incoming connections on paste only if these rules are still unchanged.
		for id in page:
			if family.has(id):continue
			var row:Dictionary=page[id]
			if family.has(row.get("link",{}).get("target","")):_incoming[id]={"link":row.link.duplicate(true)}
			for rule in row.get("reactions",[]):
				if family.has(rule.get("target","")):
					_incoming.get_or_add(id,{}).reactions=row.reactions.duplicate(true)
					break
		doc.remove(_roots)
		for id in _incoming:_incoming[id].after=page[id].duplicate(true)
		host.canvas.chosen.clear()
		host._changed()
	host._notify(("已剪切 %d 个组件" if cut else "已复制 %d 个组件")%payload.size())

func _external(row:Dictionary)->bool:
	if row.has("frame") and not payload.has(row.frame):return true
	if row.get("link",{}).has("target") and not payload.has(row.link.target):return true
	for rule in row.get("reactions",[]):
		if rule.has("target") and not payload.has(rule.target):return true
	return false

func paste(inplace:bool)->void:
	host.finish_edit()
	if payload.is_empty():
		if not host._clipboard.is_empty():host._paste()
		else:host._notify("先复制要粘贴的组件",S.GOLD)
		return
	var doc=host.doc
	var same:bool=doc.path==_source and doc.screen==_screen
	if not same:
		for row in payload.values():
			if _external(row):
				host._notify("跨页面复制时，请连同所属组合和联动目标一起选择",S.GOLD)
				return
	var move:bool=_cut and same
	var delta:=Vector2.ZERO if move or inplace else Vector2(16.,16.)*(_count+1)
	var error:String=doc.insert(payload,delta,move)
	if error!="":
		host._notify(error,S.GOLD)
		return
	var map:Dictionary=doc.inserted
	if move:
		var page:Dictionary=doc.data[doc.screen]
		for id in _incoming:
			var saved:Dictionary=_incoming[id]
			if page.get(id)!=saved.after:continue
			var links:Dictionary=saved.duplicate(true)
			links.erase("after")
			doc._remap(links,map)
			page[id].merge(links,true)
	if not inplace and not move:_count+=1
	_cut=false
	_incoming.clear()
	host.canvas.chosen.clear()
	for id in _roots:host.canvas.chosen[map[id]]=true
	doc.select(doc.screen,map[_primary])
	host._changed()
	host.canvas.reveal()
	host.canvas.grab_focus()
	host._notify("已粘贴 %d 个组件"%payload.size())
