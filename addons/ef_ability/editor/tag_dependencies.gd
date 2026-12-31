@tool
extends RefCounted
## The host supplies typed references. Only a previously valid reference that
## would break this edit is a conflict. Never rewrite external data here.
const Parameters = preload("../runtime/parameters.gd")
const Tags = preload("../runtime/gameplay_tags.gd")
var issues:Array[String] = []
var _paths := {}
var _before := {}
var _after := {}
var _lost := {}
var _reported := {}

func _init(before:Dictionary, after:Dictionary, removed:Array):
	for path in removed:_paths[path]=true
	for ability in before.abilities:_before[ability.id]=ability
	for ability in after.abilities:_after[ability.id]=ability

func block(reason:String):
	if _reported.has(reason):return
	_reported[reason]=true
	issues.append(reason)

func tag(path:String, location:String):
	if _paths.has(path):block(location+" · "+path)

func binding(ability_id:String, overrides:Dictionary, location:String):
	if overrides.is_empty() or not _before.has(ability_id):return
	if not _lost.has(ability_id):
		var lost:Dictionary={}
		var a:Dictionary=_before[ability_id]
		var b:Dictionary=_after.get(ability_id,{})
		if not is_same(a,b) and a!=b:
			lost=Parameters.describe(a)
			for key in Parameters.describe(b):lost.erase(key)
		_lost[ability_id]=lost
	for key in overrides:
		if _lost[ability_id].has(key):
			block("%s · %s · %s" % [location,ability_id,key])

## Renaming a path preserves row order. Match field identities from the
## authoritative parameter schema, including duplicate-row suffixes.
static func changed_addresses(a:Dictionary,b:Dictionary)->Array[String]:
	var changes:Array[String]=[]
	var mapping:=_changes(a,b)
	for key in mapping:changes.append("%s · %s → %s"%[a.id,key,mapping[key]])
	return changes

static func _changes(a:Dictionary,b:Dictionary)->Dictionary:
	var rows:={}
	var changes:={}
	var before:=Parameters.describe(a)
	var after:=Parameters.describe(b)
	for key in after:
		if before.has(key):continue
		var p:Dictionary=after[key]
		rows[[p.section,p.index,p.field]]=key
	for key in before:
		if after.has(key):continue
		var p:Dictionary=before[key]
		changes[key]=rows.get([p.section,p.index,p.field],"")
	return changes

static func address_map(before:Dictionary,after:Dictionary)->Dictionary:
	var result:={}
	var originals:={}
	for a in before.abilities:originals[a.id]=a
	for b in after.abilities:
		if not originals.has(b.id):continue
		var a:Dictionary=originals[b.id]
		if is_same(a,b) or a==b:continue
		var keys:=_changes(a,b)
		if not keys.is_empty():result[a.id]=keys
	return result

static func addresses_for_path(catalog:Dictionary,old:String)->Dictionary:
	var result:={}
	for ability in catalog.abilities:
		var rows:={}
		for loc in Tags.references(ability):
			if loc[0]==old and loc[1] in ["costs","cues","chains"]:rows[[loc[1],loc[2]]]=true
		if rows.is_empty():continue
		var schema:=Parameters.describe(ability)
		var keys:={}
		for address in schema:
			var info:Dictionary=schema[address]
			if rows.has([info.section,info.index]):keys[address]=true
		if not keys.is_empty():result[ability.id]=keys
	return result
