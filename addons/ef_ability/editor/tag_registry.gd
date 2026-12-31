@tool
extends RefCounted
## v1 keeps names in tag_dictionary. The role of an event is determined by
## the field which uses it, including legacy events without an Event prefix.
const Tags=preload("../runtime/gameplay_tags.gd")

static func index(catalog:Dictionary,native:=true)->Dictionary:
	if native and Tags._native!=null and Tags._native.has_method(&"registry"):
		return Tags._native.registry(catalog)
	var used:={}
	var events:={}
	for a in catalog.get("abilities",[]):
		for ref in Tags.references(a):
			var path:String=ref[0]
			used[path]=used.get(path,0)+1
			if ref[1] in ["events","chains"] or (ref[1]=="cues" and ref[3]=="ref") or \
					(ref[1]=="effects" and a.effects[ref[2]].type=="event"):
				events[path]=true
	return {"used":used,"events":events}

static func declared(path:String,defs:Dictionary)->bool:
	return Tags.STANDARD.has(path) or Tags.FAMILIES.has(path) or defs.has(path)

static func event_error(path:String,is_event:bool,prior:Dictionary)->String:
	if not is_event and (path=="Event" or path.get_slice(".",0)!="Event"):return ""
	if prior.get("events",{}).has(path):return ""
	if path.get_slice(".",0)=="Event" and Tags.STANDARD.has(path):return ""
	if path.get_slice(".",0)=="Event" and path.get_slice_count(".")==3 and Tags.valid(path):return ""
	return "新事件请使用 Event.系统.动作，例如 Event.Combat.Hit  ·  "+path

static func report(catalog:Dictionary,prior:Dictionary,original:Dictionary)->Dictionary:
	var current:=index(catalog)
	var defs:Dictionary=catalog.get("tag_dictionary",{})
	var missing:={}
	var required:={}
	var invalid:={}
	for key in current.used:
		var event:bool=current.events.has(key)
		if not declared(key,defs):
			var label:=String(key).rsplit(".",true,1)[-1].capitalize()
			missing[key]=label
			# An older file may already contain undeclared keys. Opening and
			# saving unrelated edits must not force a catalog-wide migration.
			if not prior.get("used",{}).has(key) or original.has(key):required[key]=label
		if event:
			var error:=event_error(key,true,prior)
			if not error.is_empty():invalid[key]=error
	for key in defs:
		if not original.has(key):
			var error:=event_error(key,false,prior)
			if not error.is_empty():invalid[key]=error
	return {"missing":missing,"required":required,"invalid":invalid,"events":current.events}
