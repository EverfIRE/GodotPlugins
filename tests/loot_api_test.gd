extends SceneTree
## Run with --headless --script res://tests/loot_api_test.gd
const Loot = preload("res://addons/ef_items/runtime/loot_api.gd")
const Item = Loot.ItemAPI
var checks := 0
var failed := 0
var items := {}


func _initialize():
	items = Loot.item_index({"items":[
		Item.create("item.red","红药","consumable"),
		Item.create("item.blue","蓝药","item"),
		Item.create("item.sword","剑","equipment"),
		Item.create("item.lantern","灯","interaction")
	]})
	_validation()
	_probabilities()
	for native in [false,true]:_runtime(native)
	_storage()
	print("Loot API: %d checks, %d failures"%[checks,failed])
	quit(1 if failed else 0)


func check(ok:bool, message:String):
	checks += 1
	if ok:return
	failed += 1
	push_error("Loot API · "+message)


func close(a:float, b:float, label:String, tolerance:=0.00000001):
	check(absf(a-b) < tolerance,"%s · %.10f vs %.10f"%[label,a,b])


func fixture() -> Dictionary:
	var pool := Loot.create_pool("pool.test","宝箱")
	var group := Loot.create_group("group.usual","常规")
	group.entries = [Loot.create_entry("item.red"),Loot.create_entry("item.blue")]
	pool.groups = [group]
	return {"version":1,"pools":[pool]}


func _validation():
	check(Loot.validate(fixture(),items).is_empty(),"default")
	check(Loot.shape({"version":1,"pools":[]}),"empty library")
	for invalid in [null,[],{},{"version":2,"pools":[]},{"version":1,"pools":[null]}]:
		check(not Loot.shape(invalid),"malformed library")
	for level in 3:
		var d := fixture()
		var nodes := [d.pools[0],d.pools[0].groups[0],d.pools[0].groups[0].entries[0]]
		for key in nodes[level].keys():
			var old:Variant = nodes[level][key]
			nodes[level][key] = null
			check(not Loot.shape(d),"missing field %d.%s"%[level,key])
			nodes[level][key] = old
		for value in [-1,100.0001,0.00123,1e-13,INF,NAN,true]:
			nodes[level].chance = value
			var err := Loot.validate(d,items)
			check(not err.is_empty() and err[0].pool == 0 and err[0].group == (0 if level>=1 else -1)
				and err[0].entry == (0 if level==2 else -1),"locate invalid chance")
		for value in [0,0.0001,99.9999,100]:
			nodes[level].chance = value
			check(Loot.validate(d,items).is_empty(),"valid chance")
		if level < 2:
			for patch in [{"id":"1 bad"},{"name":" "},{"rolls":0},{"rolls":1.5},{"rolls":101},{"mode":"other"}]:
				var key:String = patch.keys()[0]
				var old:Variant = nodes[level][key]
				nodes[level].merge(patch,true)
				check(not Loot.validate(d,items).is_empty(),"invalid "+str(patch))
				nodes[level][key] = old
		if level > 0:
			for value in [0,0.5,1_000_001]:
				nodes[level].weight = value
				check(not Loot.validate(d,items).is_empty(),"invalid weight")
	for level in 3:
		var d := fixture()
		var rows:Array = [d.pools,d.pools[0].groups,d.pools[0].groups[0].entries][level]
		rows.append(rows[0].duplicate(true))
		check(not Loot.validate(d,items).is_empty(),"duplicate IDs")
		if level>0:
			rows.clear()
			check(not Loot.validate(d,items).is_empty(),"empty branch")
	for patch in [{"item_id":"missing"},{"item_id":"item.lantern"},{"min":0},{"min":2},{"max":1.1},{"max":21},{"item_id":"item.sword","max":2}]:
		var d := fixture()
		d.pools[0].groups[0].entries[0].merge(patch,true)
		check(not Loot.validate(d,items).is_empty(),"bad grant "+str(patch))
	var data := fixture()
	data.pools[0].rolls = 100
	data.pools[0].groups[0].rolls = 100
	check(Loot.validate(data,items).is_empty(),"weighted visit budget")
	data.pools[0].groups[0].mode = "independent"
	check(not Loot.validate(data,items).is_empty(),"independent visit budget")


func _probabilities():
	var pool:Dictionary = fixture().pools[0]
	var g:Dictionary = pool.groups[0]
	var red:Dictionary = g.entries[0]
	var blue:Dictionary = g.entries[1]
	pool.chance = 80
	pool.rolls = 2
	g.chance = 50
	g.rolls = 2
	red.chance = 50
	red.max = 3
	blue.weight = 3
	close(Loot.share(red,g.entries),25,"weight share")
	var a := Loot.analyze(pool)
	# One pass of the group gives red at 1/8 and any hit at 7/8. Both
	# passes share the group gate. Both pool passes share the pool gate.
	close(a.items["item.red"].chance,80 * (1 - pow(1-0.5*(1-pow(0.875,2)),2)),"three chance gates")
	close(a.items["item.red"].expected,0.4,"quantity and repeated passes")
	close(a.empty,20 + 80 * pow(0.5+0.5/64,2),"shared gates")
	blue.enabled = false
	close(Loot.share(red,g.entries),100,"exclude disabled")
	close(Loot.share(blue,g.entries),0,"disabled share")
	g.enabled = false
	close(Loot.analyze(pool).empty,100,"all disabled")
	g.enabled = true
	pool.rolls = 1
	pool.chance = 100
	g.rolls = 1
	g.mode = "independent"
	g.chance = 100
	red.max = 1
	var second := g.duplicate(true)
	second.id = "group.bonus"
	second.weight = 3
	second.entries[0].chance = 100
	pool.groups.append(second)
	a = Loot.analyze(pool)
	close(a.empty,0,"guaranteed bonus")
	close(a.items["item.red"].chance,100,"same item across independent groups")
	close(a.items["item.red"].expected,1.5,"merge expected counts")
	pool.mode = "weighted"
	a = Loot.analyze(pool)
	close(a.items["item.red"].chance,87.5,"weighted groups")
	close(a.items["item.red"].expected,0.875,"mutually exclusive")
	close(a.empty,12.5,"no reroll on miss")
	pool.groups.pop_back()
	pool.chance = 0.0001
	g.chance = 0.0001
	red.chance = 0.0001
	close(Loot.analyze(pool).items["item.red"].chance,1e-16,"rare path",1e-22)
	check(Loot.analyze({}).is_empty(),"malformed analysis")


func _runtime(native:bool):
	var api := Loot.new(native)
	var data := fixture()
	data.pools[0].groups[0].mode = "independent"
	check(api.configure(data,items).is_empty(),"configure")
	var id := "pool.test"
	var context := {"source_id":"box.01","metadata":{"run":1}}
	var plan := api.plan_drop(id,100,context)
	check(plan.ok and plan.pool_id == id and plan.seed == 100 and plan.context == context,"source metadata")
	check(plan.drops.size() == 2 and plan.events[0].group_id == "group.usual","per-hit events")
	plan.context.metadata.run = 4
	plan.drops.clear()
	data.pools[0].groups.clear()
	api.get_pool(id).groups.clear()
	api.list_pools()[0].name = "changed"
	check(not api.configure(data,items).is_empty(),"reject incomplete reconfiguration")
	check(api.has_pool(id) and api.get_pool(id).name == "宝箱" and api.get_pool(id).groups.size() == 1,"retain last configuration")
	check(api.plan_drop(id,100).drops.size() == 2 and context.metadata.run == 1,"isolate copies")
	check(not api.has_pool("missing") and not api.plan_drop("missing",100).ok,"unknown source")
	check(not api.simulate(id,20,0).ok and not api.simulate(id,20,100001).ok,"batch limits")
	data = fixture()
	data.pools[0].rolls = 100
	data.pools[0].groups[0].rolls = 100
	check(api.configure(data,items).is_empty() and api.max_trials(id)==1000,"batch work budget")
	check(not api.simulate(id,20,1001).ok,"reject excessive work")
	data = fixture()
	var p:Dictionary = data.pools[0]
	p.chance = 80
	p.rolls = 2
	p.groups[0].chance = 50
	p.groups[0].rolls = 2
	p.groups[0].entries[0].chance = 50
	p.groups[0].entries[0].max = 3
	p.groups[0].entries[1].weight = 3
	check(api.configure(data,items).is_empty(),"configure probabilistic fixture")
	var results := api.simulate(id,369,12000)
	var stats := Loot.analyze(p)
	close(100.0*results.empty/results.trials,stats.empty,"empty frequency",2.0)
	for key in stats.items:
		close(100.0*results.items[key].hits/results.trials,stats.items[key].chance,"observed chance",2.0)
		close(float(results.items[key].total)/results.trials,stats.items[key].expected,"observed mean",0.04)


func _storage():
	var api := Loot.new()
	var path := "user://loot_api_%d_%d.json"%[OS.get_process_id(),Time.get_ticks_usec()]
	var source := path+".items.json"
	check(Loot.read(path).pools==[] and not api.load_project(path,source).is_empty(),"missing editor vs runtime source")
	check(Item.write(fixture(),path)==OK and Item.write({"version":1,"items":items.values()},source)==OK,"write temporary catalogs")
	check(api.load_project(path,source).is_empty() and api.has_pool("pool.test"),"load from disk")
	Item.write({"version":2,"pools":[]},path)
	check(Loot.read(path).is_empty() and not api.load_project(path,source).is_empty() and api.has_pool("pool.test"),"malformed disk data")
	for file in [path,source]:DirAccess.remove_absolute(ProjectSettings.globalize_path(file))
