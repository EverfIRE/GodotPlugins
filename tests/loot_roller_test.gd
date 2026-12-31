extends SceneTree
## Compare both backends directly on the same published rows, including id order,
## exact event traces, 64-bit seeds and batch tallies.
const Roller = preload("res://addons/ef_items/runtime/loot_roller.gd")
var cpp := Roller.new()
var gd := Roller.new(false)
var checks := 0
var failures := 0

func check(ok: bool, message: String):
	checks += 1
	if not ok:
		failures += 1
		if failures <= 10: push_error("Loot roller · "+message)

func entry(id: String, chance: float, weight: int, low: int, high: int, enabled := true) -> Dictionary:
	return {"item_id":id,"chance":chance,"weight":weight,"min":low,"max":high,"enabled":enabled}

func group(id: String, weighted: bool, chance: float, weight: int, rolls: int, entries: Array) -> Dictionary:
	return {"id":id,"enabled":true,"mode":"weighted" if weighted else "independent",
		"chance":chance,"weight":weight,"rolls":rolls,"entries":entries}

func pool(id: String, weighted: bool, chance: float, rolls: int, groups: Array) -> Dictionary:
	return {"id":id,"mode":"weighted" if weighted else "independent","chance":chance,"rolls":rolls,"groups":groups}

func fixtures() -> Array:
	var a := group("first",true,71.0123,2,4,[
		entry("blocked",100,1000000,1,1,false),entry("gem",40,1,1,2),entry("ore",100,2,7,11),
		entry("empty",0,2,1,1)])
	var b := group("second",false,56.99,5,2,[
		entry("gem",100,2,1,1),entry("coin",25.125,1,10,1000000000)])
	var disabled := group("off",true,100,1000000,1,[entry("disabled",100,1,1,1)])
	disabled.enabled = false
	var guaranteed := group("supply",false,100,1,3,[entry("coin",100,1,3,3),entry("food",100,1,1,1)])
	var disabled_entries := group("silent",true,100,1,1,[entry("skip",100,1,1,1,false)])
	var no_drop := group("miss",false,0,1,2,[entry("skip",100,1,1,1)])
	var high := group("high",true,100,1,20,[entry("coin",100,1,1000000000,1000000000)])
	return [pool("multiple",false,86.4,3,[a,disabled,b]),pool("choice",true,95,4,[a,disabled,b]),
		pool("blocked",false,0,1,[guaranteed]),pool("silent",true,100,2,[disabled_entries]),
		pool("disabled",true,100,2,[disabled]),pool("empty",true,100,1,[no_drop]),
		pool("always",false,100,2,[guaranteed,high]),pool("uniform",true,100,1,[
			group("x",true,100,1,1,[entry("x",100,1,1,4),entry("miss",0,3,1,1)]),
			group("y",true,100,3,1,[entry("y",100,1,1,1)])])]

func bounds():
	var e := entry("coin",0.0001,1_000_000,1,1_000_000_000)
	var g := group("group",true,99.9999,1_000_000,100,[e])
	var p := pool("extreme",true,100,100,[g])
	for engine in [cpp,gd]:
		check(engine.prepare([p]) and engine.max_trials("extreme")==1000,"max cost")
		check(not engine.simulate("extreme",42,1001).ok,"batch work limit")
		check(not engine.prepare([p,p]),"duplicate pool IDs")
	check(cpp.plan("extreme",-9223372036854775807)==gd.plan("extreme",-9223372036854775807),"boundary precision")
	var rejected := [
		[p,"rolls",0],[g,"rolls",101],[p,"rolls",2.01],[p,"rolls",1<<33],
		[p,"chance",-0.0001],[g,"chance",100.0001],[e,"chance",1e-13],
		[p,"chance",NAN],[e,"chance",INF],[g,"chance",99.12345],
		[e,"weight",0],[g,"weight",1_000_001],[e,"weight",1.5],[g,"weight",1<<34],
		[e,"min",0],[e,"max",1_000_000_001],[e,"max",0],[e,"min",INF],
		[e,"max",1<<33],[e,"max",1.01]]
	for patch in rejected:
		var previous: Variant = patch[0][patch[1]]
		patch[0][patch[1]] = patch[2]
		check(not cpp.prepare([p]) and not gd.prepare([p]),"reject "+patch[1]+" = "+str(patch[2]))
		patch[0][patch[1]] = previous
	p.mode = "independent"
	p.groups.append(g.duplicate(true))
	p.groups[1].id = "other"
	check(not cpp.prepare([p]) and not gd.prepare([p]),"single-plan work limit")
	check(cpp.plan("extreme",42).ok and gd.plan("extreme",42).ok,"failed reload preserves old snapshot")
	if cpp.backend()=="cpp":
		var native: RefCounted = ClassDB.instantiate(Roller.NATIVE)
		var slots := {}
		var compiled := Roller._compile(p,"groups",slots)
		compiled.ids = slots.keys()
		check(not native.prepare([compiled]),"native direct cost guard")
		compiled.rolls = 1
		check(native.prepare([compiled]),"native accepts compiled table")
		check(not native.prepare([compiled,compiled]),"native direct duplicate keys")
		check(not native.simulate("extreme",0,(1<<32)+1).ok,"no 32-bit truncation")
		compiled.nodes[0].nodes[0].span = 0
		check(not native.prepare([compiled]),"native rejects zero RNG bound")
		compiled.nodes[0].nodes[0].span = 1
		compiled.nodes[0].nodes[0].slot = -1
		check(not native.prepare([compiled]),"native rejects out-of-range item slot")

func _initialize():
	check(cpp.backend()=="cpp" and gd.backend()=="gdscript","native extension and fallback available")
	bounds()
	var rows: Array = JSON.parse_string(JSON.stringify(fixtures()))
	check(cpp.prepare(rows) and gd.prepare(rows),"prepare")
	for p in rows:
		for value in [0,1,2,-1,98765,98765+(1<<32),9223372036854775807,-9223372036854775807]:
			var plan := cpp.plan(p.id,value)
			check(plan==gd.plan(p.id,value),"%s event parity seed %d"%[p.id,value])
			var trial := cpp.simulate(p.id,value,1)
			check(trial.empty==int(plan.drops.is_empty()),"first trial matches plan")
			for d in plan.drops:
				check(trial.items[d.item_id]=={"hits":1,"total":d.count},"first trial totals")
			check(cpp.simulate(p.id,value,137)==gd.simulate(p.id,value,137),"%s batch parity seed %d"%[p.id,value])
	var fixed := cpp.plan("always",0)
	check(fixed.drops==[{"item_id":"coin","count":40000000018},{"item_id":"food","count":6}],"merged order and 64-bit counts")
	check(fixed.events.size()==52 and fixed.events[0].group_id=="supply" and fixed.events[6].group_id=="high","event group provenance")
	var aggregate := cpp.simulate("always",0,200)
	check(aggregate.items.coin.hits==200 and aggregate.items.coin.total==8000000003600,"count trials rather than event frequency")
	check(not cpp.plan("blocked",0).triggered and cpp.plan("blocked",0).events.is_empty(),"pool gate")
	for id in ["silent","disabled","empty"]:
		var result := cpp.plan(id,12)
		check(result.triggered and result.drops.is_empty(),"disabled candidates and failed group gates "+id)
	for runner in [gd,cpp]:
		check(not runner.plan("missing",0).ok and runner.plan("missing",0).drops.is_empty(),"missing pool")
		for n in [0,-1,100001,1<<33]:
			check(not runner.simulate("choice",1,n).ok,"reject trial count")
	var before := cpp.plan("choice",98765)
	rows[1].groups.clear()
	check(gd.plan("choice",98765)==before and cpp.plan("choice",98765)==before,"catalog snapshot")
	var result := cpp.simulate("uniform",3881,100000)
	check(result.empty==18830 and result.items.x=={"hits":6199,"total":15605} and result.items.y.hits==74971,"stable batch vector")
	check(abs(result.empty-18750)<600 and abs(result.items.x.hits-6250)<400 and abs(result.items.y.hits-75000)<800,"weighted rates without redraw")
	check(abs(float(result.items.x.total)/result.items.x.hits-2.5)<.08,"inclusive quantity distribution")
	check(result.items.miss=={"hits":0,"total":0},"zero chance")
	check(cpp.prepare([]) and gd.prepare([]) and not cpp.plan("choice",1).ok and not gd.plan("choice",1).ok,"replace whole index")
	print("Loot roller: %d checks, %d failures"%[checks,failures])
	quit(1 if failures else 0)
