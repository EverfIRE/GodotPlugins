extends SceneTree
const API=preload("res://addons/ef_ability/runtime/ability_api.gd")
const Suite=preload("native_suite.gd")
const SIZE=10000
var failed:=false

func measure(label:String,count:int,work:Callable):
	var samples:=[]
	for round in 6:
		var start:=Time.get_ticks_usec()
		var hits:=0
		for i in count:
			if work.call():hits+=1
		if hits!=count:failed=true
		if round>0:samples.append((Time.get_ticks_usec()-start)/1000.0)
	samples.sort()
	print(label," total ms (median of 5) ",samples[2]," / ",count," calls")

func _initialize():
	var suite:=Suite.new()
	var catalog:=suite.fixture()
	var ctx:={"attributes":{"mana":24},"tags":["State.Ready"],"stacks":{"Status.Stack.X":3},"source_tags":["Source.Skill"],"target_tags":["Target.Hostile"]}
	for native in [false,true]:
		var api:=API.new(native)
		api.configure(catalog)
		measure("Ability "+api.backend(),1500,func():return api.plan_activation("test.primary",ctx).ok)
	var items=ClassDB.instantiate(&"EFItemRuntime")
	var graph=ClassDB.instantiate(&"EFWorldGraph")
	var tags=ClassDB.instantiate(&"EFTagIndex")
	var paths:=[]
	var rows:=[]
	var links:=[]
	var nodes:=[]
	for i in SIZE:
		var id:="Row"+str(i)
		paths.append("Game."+id+".Child")
		rows.append({"id":id,"name":"Item "+str(i),"kind":"item","tags":[],"bindings":[]})
		links.append({"from":"start","to":id,"port":id})
		nodes.append({"id":id,"kind":"事件","event":id})
	items.index_rows(rows,{})
	graph.prepare(nodes,links)
	tags.prepare(paths)
	print("Index size ",SIZE,". Timings exclude setup.")
	measure("Item search",200,func():return items.search("item 9999","",[],false).size()==1)
	measure("Parent membership",100000,func():return tags.has("Game.Row9999",false))
	measure("World port lookup",100000,func():return graph.edge("start","Row9999").to=="Row9999")
	measure("Event routing",10000,func():return graph.matching("Row9999",{},{}).size()==1)
	quit(int(failed))
