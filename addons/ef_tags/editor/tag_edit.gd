@tool
extends RefCounted
## Edit only exact gameplay paths. An implied parent is not a declaration.
const Tags = preload("../runtime/gameplay_tags.gd")
const Dependencies = preload("tag_dependencies.gd")

static func _index(catalog:Dictionary)->Dictionary:
	if Tags._native!=null:
		return Tags._native.index_catalog(catalog,Tags.FAMILIES.merged(Tags.STANDARD))
	var refs:={}
	for a in catalog.abilities:
		for loc in Tags.references(a):
			if not refs.has(loc[0]):refs[loc[0]]=[]
			refs[loc[0]].append([a,loc[1],loc[2]])
	return {"names":Tags.dictionary(catalog),"refs":refs}

static func _paths(catalog:Dictionary)->Dictionary:
	var exact:Dictionary=_index(catalog).refs
	for key in catalog.get("tag_dictionary",{}):exact[key]=true
	return exact

## Recompute the diff against the last saved snapshot. This also covers
## imported catalogs, draft recovery and undo across a successful save.
static func removed_paths(before:Dictionary,after:Dictionary)->Array:
	var removed:=_paths(before)
	for key in _paths(after):removed.erase(key)
	for key in Tags.STANDARD:removed.erase(key)
	for key in Tags.FAMILIES:removed.erase(key)
	return removed.keys()

static func prepare(catalog:Dictionary,old:String,key:String,title:String,remove:bool,titles:Dictionary)->Dictionary:
	var result:={"error":"","references":[],"parameters":[],"external":[],"children":0,"updated":{}}
	var definitions:Dictionary=catalog.get("tag_dictionary",{}).duplicate()
	if remove and (old=="" or not definitions.has(old)):
		result.error="只能移除已登记的项目标签"
		return result
	if not remove and (not Tags.valid(key) or title.strip_edges().is_empty()):
		result.error="请填写有效路径与中文名称"
		return result
	if (remove or old!=key) and (Tags.STANDARD.has(old) or Tags.FAMILIES.has(old)):
		result.error="通用标签可修改显示名称，路径由标准库维护"
		return result
	var index:=_index(catalog)
	if old!="" and not index.names.has(old):
		result.error="原路径已不存在，请刷新标签字典"
		return result
	if not remove and key!=old and index.names.has(key):
		result.error="目录中已存在该路径 · "+key
		return result
	var updated:=catalog.duplicate()
	if old!="" and (old!=key or remove):
		for path in index.names:
			if path!=old and Tags.matches(path,old):result.children+=1
		var affected:={}
		for ref in index.refs.get(old,[]):
			var a:Dictionary=ref[0]
			affected[a.id]=true
			result.references.append("%s (%s) · %s %d"%[a.name,a.id,titles[ref[1]],ref[2]+1])
		if not definitions.has(old) and affected.is_empty():
			result.error="这是自动生成的父路径，无法仅对它改名"
			return result
		if remove and not affected.is_empty():
			result.error="仍有能力引用此标签，无法移除"
			return result
		definitions.erase(old)
		if not affected.is_empty():
			updated.abilities=catalog.abilities.duplicate()
			for i in catalog.abilities.size():
				var source:Dictionary=catalog.abilities[i]
				if not affected.has(source.id):continue
				var copy:=source.duplicate(true)
				for ref in Tags.references(source):
					if ref[0]!=old:continue
					var row:Dictionary=copy[ref[1]][ref[2]]
					if ref[4]<0:row[ref[3]]=key
					else:row[ref[3]][ref[4]]=key
				updated.abilities[i]=copy
				result.parameters.append_array(Dependencies.changed_addresses(source,copy))
	if not remove:definitions[key]=title.strip_edges()
	# A dotted assignment creates a StringName when an old v1 catalog
	# doesn't have this optional field. Catalog keys must stay Strings.
	updated["tag_dictionary"]=definitions
	result.updated=updated
	return result
