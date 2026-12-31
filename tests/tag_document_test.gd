extends SceneTree
## Only this test's v1 fixture is written. No project catalog is modified.
const Doc = preload("res://addons/ef_ability/editor/document.gd")
const API = Doc.API
const Tags = Doc.Tags
var checks := 0
var failures := 0
var path := "user://tag_document_%s_%s.json" % [OS.get_process_id(),Time.get_ticks_usec()]

func check(ok:bool, label:String):
	checks += 1
	if not ok:
		failures += 1
		push_error(label)

func fixture()->Dictionary:
	var a := API.empty_ability("test.source","起点")
	var b := API.empty_ability("test.target","终点")
	a.events = [{"key":"Hit.Flame","mode":"emit","phase":"main","condition":""}]
	a.chains = [{"event":"Hit.Flame","to":b.id,"delay":0.0,"chance":0.5,"condition":""}]
	a.cues = [{"trigger":"event","ref":"Hit.Flame","key":"GameplayCue.FX.Ash","channel":"vfx",
		"binding":"fx.ash","target":"target","socket":"Center","delay":0.0,"duration":1.0,"formula":"2","condition":""}]
	a.costs = [{"phase":"","key":"Cooldown.Test","kind":"cooldown","condition":"","formula":"4"}]
	b.queries = [{"scope":"owner","match":"tree","op":"any","keys":["Hit.Flame","Hit.Flame.After"]}]
	b.tags = [{"key":"Hit.Flame","mode":"owned"},{"key":"Hit.FlameExtra","mode":"owned"}]
	return {"version":1,"abilities":[a,b]}

func _initialize():
	var d := Doc.new()
	var data := fixture()
	check(API.save_catalog(data,path).ok and d.open_catalog(path),"read old format without dictionary")
	var original := FileAccess.get_sha256(path)
	check(d.edit_tag("","State.MyTag"," 自定义 ")=="","add first definition")
	check(not API.has_errors(d.check()),"first dictionary uses a String key")
	check(FileAccess.get_sha256(path)==original and d.dirty,"draft only")
	d.undo()
	check(not d.dirty and not d.catalog.has("tag_dictionary"),"undo to unmodified v1")
	d.redo()
	check(d.save()=="" and d.open_catalog(path) and d.catalog.get("tag_dictionary",{}).get("State.MyTag")=="自定义","save and reopen")
	if d.has_method("preview_tag"):
		_exercise(d)
	else:
		check(false,"preview before write")
	DirAccess.remove_absolute(ProjectSettings.globalize_path(path))
	print("Tag document: %d checks, %d failures" % [checks,failures])
	quit(1 if failures else 0)

func _exercise(d):
	var before:Dictionary = d.catalog.duplicate(true)
	var stamp:int = d.stamp
	var p:Dictionary = d.preview_tag("Hit.Flame","Event.Hit.Heat","命中")
	check(p.error=="" and p.references.size()==5 and p.children==1,"preview exact locations and descendants")
	var another:Dictionary=d.preview_tag("State.MyTag","State.Safe","下一步")
	check(not d.confirm_tag("State.MyTag","State.Other","下一步",false,another).is_empty() and d.stamp==stamp,"confirmation applies only to the reviewed path")
	check(p.parameters.size()==5 and str(p.parameters).contains("chain.Hit.Flame:test.target.chance") and str(p.parameters).contains("chain.Event.Hit.Heat:test.target.chance"),"show actual changed cue and chain keys")
	check(d.catalog==before and d.stamp==stamp and not d.dirty,"preview is read only")
	check(d.preview_tag("Cooldown.Test","Cooldown.Shared","公用").parameters.size()==1,"cooldown cost address")
	check(d.edit_tag("Hit.Flame","Event.Hit.Heat","命中")=="","exact rename")
	check(d.catalog.abilities[1].queries[0].keys==["Event.Hit.Heat","Hit.Flame.After"] and d.catalog.abilities[1].tags[1].key=="Hit.FlameExtra","children and similar prefixes unchanged")
	check(d.catalog.abilities[0].cues[0].ref=="Event.Hit.Heat" and d.catalog.abilities[0].chains[0].event=="Event.Hit.Heat","event links updated")
	check(not d.remove_tag("Event.Hit.Heat"),"can't delete in-use path")
	d.tag_guard=func(_old,_new,_removed):return ["外部物品"]
	var protection:Dictionary=d.preview_tag("Event.Hit.Heat","","",true)
	check(protection.references.size()==5 and protection.external==["外部物品"] and protection.error!="","blocked deletion reports both local and external references")
	d.tag_guard=Callable()
	d.undo()
	check(d.catalog==before and not d.dirty,"one undo restores all sections")
	d.redo()
	check(d.save()=="" and d.open_catalog(path) and d.catalog.abilities[0].events[0].key=="Event.Hit.Heat","rename survives reopen")
	for row in [["State.MyTag","Event.Hit.Heat"],["State.MyTag","A..B"],["State.MyTag","State"],["State.NotFound","State.New"],["State.FrozenUnknown",""],["State","NewFamily"]]:
		stamp=d.stamp
		check(d.edit_tag(row[0],row[1],"无效")!="" and d.stamp==stamp,"reject invalid edit "+str(row))
	check(d.edit_tag("Element.Fire","Element.Fire","火系")=="","standard label may be customized")
	check(d.edit_tag("Element.Fire","State.Foo","不允许")!="" and not d.remove_tag("Element.Fire"),"standard paths protected")
	check(d.remove_tag("State.MyTag") and not d.catalog.tag_dictionary.has("State.MyTag"),"remove unused")
	d.undo()
	check(d.catalog.tag_dictionary.has("State.MyTag"),"undo removal")
	d.redo()
	check(d.save()=="" and d.open_catalog(path) and not d.catalog.tag_dictionary.has("State.MyTag"),"persist removal")
	var stale:=FileAccess.get_sha256(path)
	check(d.edit_tag("Event.Hit.Heat","Event.Hit.Changed","更名")=="","prepare stale preview")
	d.tag_guard=func(_old,_new,removed):return ["新物品引用 Event.Hit.Heat"] if "Event.Hit.Heat" in removed else []
	check(d.save()!="" and d.save(true)!="" and FileAccess.get_sha256(path)==stale and d.dirty,"late reference blocks normal and forced save")
	d.undo()
	check(d.save()=="" and not d.dirty,"undo removes orphaned pending guard")
	var copy:Dictionary=d.catalog.duplicate(true)
	copy.tag_dictionary.erase("Event.Hit.Heat")
	for a in copy.abilities:
		for loc in Tags.references(a):
			if loc[0]!="Event.Hit.Heat":continue
			var row:Dictionary=a[loc[1]][loc[2]]
			if loc[4]<0:row[loc[3]]="Event.Hit.Changed"
			else:row[loc[3]][loc[4]]="Event.Hit.Changed"
	d.replace(copy)
	check(d.save()!="" and FileAccess.get_sha256(path)==stale,"restored draft cannot bypass late guard")
