extends SceneTree
const Tags=preload("res://addons/ef_tags/runtime/gameplay_tags.gd")
const Doc=preload("res://addons/ef_tags/editor/document.gd")
const Lib=preload("res://addons/ef_world/runtime/library.gd")
const World=preload("res://addons/ef_world/runtime/engine.gd")
const I=preload("res://addons/ef_items/runtime/item_api.gd")
var checks:=0
var failures:=0

func check(condition:bool,detail:String):
	checks+=1
	if not condition:
		failures+=1
		push_error(detail)

func _initialize():
	tags()
	graph()
	items()
	print("Indexes ",checks," checks, failures=",failures)
	quit(int(failures>0))

func tags():
	var index=ClassDB.instantiate(&"EFTagIndex")
	for path in ["a","_","中","A.b","a..","A.1","A._2.b1","A..b",".X","A.1.C","A\n","a".repeat(256),"a".repeat(257),""]:
		check(index.valid(path)==(path.length()<=256 and Tags._path.search(path)!=null),path)
	var data:={"A.a":true,"A.b.c":true,"B":true}
	index.prepare(data.keys())
	for path in ["A","A.a","A.b","A.b.c","A.b.c.d","B","B.c","C"]:
		for exact in [true,false]:
			check(index.has(path,exact)==Tags.has(data,path,exact),path)
	for op in ["all","none","any","invalid"]:
		for mode in ["tree","exact","invalid"]:
			for child in [[],[{"op":"any","keys":["B"]}],[{"op":"none","keys":["a..c"]}],[false]]:
				var q:={"op":op,"keys":["A.b","B"],"match":mode,"groups":child}
				check(index.query(q)==(Tags._test(data,q,0)==1),str(q))
	var too_deep={"op":"none"}
	for i in 34:too_deep={"op":"none","groups":[too_deep]}
	check(not index.query(too_deep),"nested groups")
	index.prepare(["X"])
	check(not index.has("A",false),"replace index")
	var doc:=Doc.new()
	check(doc.open_catalog(),"tag catalog")
	var directory:Dictionary=index.index_catalog(doc.catalog,Tags.FAMILIES.merged(Tags.STANDARD))
	check(directory.names==Tags.dictionary(doc.catalog),"same directory")
	check(index.search(" 脉冲 ")==["Demo.Pulse"],"localized name")
	check(directory.refs["Demo.Pulse"][0][1]=="tags","reference location")
	check(doc.edit_tag("Demo.Pulse","Demo.New","新名称")=="","custom rename")
	check(doc.ability.tags[1].key=="Demo.New","exact rename")
	doc.undo()
	check(doc.ability.tags[1].key=="Demo.Pulse","undo rename")
	check(not doc.remove_tag("Demo.Pulse"),"in-use tag")
	check(doc.edit_tag("Ability.Active","Elsewhere","禁止")!="","reserved path")

func graph():
	var raw={"a":{"id":"a","name":"A","values":[1]},"b":{"id":"b","template":"a","name":"B"},"c":{"id":"c","template":"b"},"x":{"id":"x","template":"y"},"y":{"id":"y","template":"x"},"bad":{"id":"bad","template":"missing"}}
	var effective:=Lib.resolve_all(raw)
	for id in raw:check(effective.get(id,{})==Lib.resolve(id,raw),"resolve "+id)
	var copy:=Lib.expand({"objects":[raw.c,raw.b,raw.a]})
	copy.objects[0].values.append(3)
	check(raw.a.values==[1] and copy.objects[1].values==[1],"template isolation")
	var nodes:=[{"kind":"事件","id":"a","event":"pulse","filter":{"place":"$map.id"}},{"kind":"事件","id":"b","event":"pulse","filter":{"value":3.0}},{"kind":"事件","id":"c","event":"pulse","filter":{"test":true}}]
	var graph=ClassDB.instantiate(&"EFWorldGraph")
	graph.prepare(nodes,[{"from":"a","to":"b"},{"from":"a","to":"c"}])
	check(graph.edge("a","next").to=="b" and graph.edges("a").size()==2,"first edge and ordering")
	var hits=graph.matching("pulse",{"place":"S","value":3,"test":1},{"map":{"id":"S"}})
	check(hits==["a","b"],"dynamic bindings and numeric equality "+str(hits))
	check(graph.matching("pulse",{},{}).is_empty(),"missing filter")
	check(World.new().backend()=="cpp","native world")

func items():
	var index=ClassDB.instantiate(&"EFItemRuntime")
	var data:=I.read()
	var abilities:=I.index_of(I.API.load_catalog().data)
	var row:Dictionary=data.items[0]
	index.index_rows(data.items,abilities)
	check(index.search("Demo.PULSE","item",[],false)==[0],"ability linked")
	check(index.search("","equipment",[],false)==[],"kind filter")
	check(index.search("","",[],true)==[],"empty favorites")
	check(index.search("","",[row.id],true)==[0],"favorites")
	row.name="新的名称"
	index.update_row(0,row,abilities)
	check(index.search("新的名称","",[],false)==[0],"incremental edit")
	var api:=I.API.new()
	api.configure(I.API.load_catalog().data)
	var lib:=I.new()
	lib.configure(data,api)
	row.bindings.clear()
	check(lib.plan_trigger("demo.crystal","use").plans.size()==1,"binding isolation")
	check(lib.plan_trigger("demo.crystal","use",{"source_tags":[2]}).error=="无效的来源标签","tag validation")
	check(lib.plan_trigger("demo.crystal","bad").error=="未知触发时机","trigger diagnostic")
