extends SceneTree
const I=preload("res://addons/ef_items/runtime/item_api.gd")
const D=preload("res://addons/ef_items/editor/items/document.gd")
const API=I.API
var path:="user://items_%d_%d.json"%[OS.get_process_id(),Time.get_ticks_usec()]
var abilities:=path+".abilities.json"
var checks:=0
var failed:=0

func _initialize():
	run.call_deferred()

func check(ok:bool,reason:String):
	checks+=1
	if not ok:
		failed+=1
		push_error("Items test failed · "+reason)

func fixture()->Dictionary:
	var data:={"version":1,"abilities":[]}
	for id in ["pulse","spark","stone"]:
		var a:=API.empty_ability("test."+id,id)
		a.attributes=[{"key":"energy","name":"能量","value":60},{"key":"power","name":"威力","value":1}]
		a.costs=[{"phase":"","kind":"attribute","key":"energy","formula":"power*5","condition":""}]
		a.tags=[{"key":"Element.Fire","mode":"owned"}]
		data.abilities.append(a)
	return data

func items()->Dictionary:
	var data:={"version":1,"items":[]}
	for k in I.KINDS:
		var a:=I.create("test."+k,I.KINDS[k],k)
		a.tags=["Element.Fire"]
		for id in ["test.pulse","test.spark"]:
			a.bindings.append({"ability_id":id,"enabled":true,"trigger":I.TRIGGERS[k].keys()[0],"overrides":{"power":2}})
		data.items.append(a)
	return data

func runtime():
	var data:=items()
	var index:=I.index_of(fixture())
	check(I.validate(data,index).is_empty(),"four kinds")
	var sample:=API.load_catalog()
	check(sample.ok and I.validate(I.read(),I.index_of(sample.data)).is_empty(),"shipped catalog")
	for backend in [true,false]:
		var api:=API.new(backend)
		check(not API.has_errors(api.configure(fixture())),"abilities configured")
		var lib:=I.new()
		check(lib.configure(data,api).is_empty(),"items configured")
		check(lib.backend()=="cpp","native item trigger planner")
		for row in data.items:
			var context:={"attributes":{"energy":30},"source_tags":["World.Test"]}
			var before:=context.duplicate(true)
			var trigger:String=row.bindings[0].trigger
			var plan:=lib.plan_trigger(row.id,trigger,context)
			check(plan.ok and plan.plans.size()==2 and plan.state.attributes.energy==10,"group consumes in order")
			check(context==before and not plan.state.attributes.has("power"),"no override leak")
			var c:Dictionary=plan.plans[0].context
			check(c.source_id==row.id and c.source_tags.has(I.SOURCES[row.kind]) and c.source_tags.has("Element.Fire") and c.source_tags.has("World.Test"),"source context")
			context.attributes.energy=15
			var fail:=lib.plan_trigger(row.id,trigger,context)
			check(not fail.ok and fail.plans==[] and context.attributes.energy==15,"no partial changes")
			check(not lib.plan_trigger(row.id,"invalid").ok,"invalid trigger")
		var bad:=items()
		bad.items[0].bindings[1].ability_id="bad.link"
		check(not lib.configure(bad,api).is_empty() and lib.get_item("test.equipment").bindings[1].ability_id=="test.spark","broken reference preserves index")
		bad=items()
		bad.items[0].bindings[0].enabled=false
		check(lib.configure(bad,api).is_empty() and lib.plan_trigger("test.equipment","equip").plans.size()==1,"disabled")
	for issue in ["attribute","duplicate","id","count","shape","radius","trigger"]:
		var bad:=items()
		var binding:Dictionary=bad.items[0].bindings[0]
		match issue:
			"attribute":binding.overrides["missing"]=4
			"duplicate":binding.ability_id="test.spark"
			"id":bad.items[0].id=bad.items[1].id
			"count":bad.items[2].properties.units=50
			"shape":bad.items[1].price=null
			"radius":bad.items[3].properties.radius=0
			"trigger":binding.trigger="consume"
		check(not I.validate(bad,index).is_empty(),"reject "+issue)

func storage():
	var d:=D.new()
	d.open(path)
	d.edit("name","A",true)
	d.edit("name","AB",true)
	check(d.history.size()==1 and d.dirty,"coalescing")
	d.step(false)
	check(not d.dirty and d.item.name=="装备","undo")
	d.step(true)
	check(d.dirty and d.item.name=="AB","redo")
	d.edit("name","in progress",true)
	check(d.schedule_draft()==OK,"start background draft")
	d.edit("name","AB",true)
	check(d.finish_draft()==OK,"join background draft")
	var snapshot=JSON.parse_string(FileAccess.get_file_as_string(d.draft))
	check(snapshot.data.items[0].name=="in progress" and d.item.name=="AB","immutable threaded draft")
	d.dispose()
	var recovery:=D.new()
	recovery.open(path)
	var old:=recovery.previous_draft()
	check(old==d.draft and recovery.recover(old) and recovery.item.name=="AB","draft recovery")
	check(I.write({"version":1,"items":[]},path)==OK and recovery.save(I.index_of(fixture()))=="conflict","external write")
	check(recovery.save(I.index_of(fixture()),true)=="" and I.read(path).items[0].name=="AB","explicit overwrite")
	recovery.dispose()
	I.write({"version":10,"items":[]},path)
	var broken:=D.new()
	broken.open(path)
	check(broken.read_error!="" and broken.save({},true)!="","protect malformed file")
	broken.dispose()

func run():
	runtime()
	check(I.write(items(),path)==OK and API.save_catalog(fixture(),abilities).ok,"fixture")
	storage()
	for file in [path,abilities]:
		if FileAccess.file_exists(file):DirAccess.remove_absolute(ProjectSettings.globalize_path(file))
	print("ITEMS ",checks," checks, failed=",failed)
	quit(1 if failed else 0)
