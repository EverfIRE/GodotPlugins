extends SceneTree
## Run headless with --script res://tests/test_engine.gd.
const Story = preload("res://addons/ef_world/runtime/engine.gd")
const Bridge = preload("res://addons/ef_world/runtime/bridge.gd")
const Library = preload("res://addons/ef_world/runtime/library.gd")
const AUTHOR := {"id":"director","kind":"系统"}
var failures := 0
var checks := 0

func check(condition:bool,title:String) -> void:
	checks += 1
	if not condition:
		failures += 1
		push_error(title)

func _initialize() -> void:
	_test_conditions()
	_test_recheck()
	_test_owners()
	_test_scope()
	_test_commit()
	_test_effects()
	_test_ambient()
	_test_graph()
	print("STORY_ENGINE ",checks," checks, failures=",failures)
	quit(1 if failures else 0)

func _fixture(objs:Array,links:Array=[]) -> Dictionary:
	return {"version":1,"objects":objs,"links":links}

func _link(start:String,end:String,port:String="next") -> Dictionary:
	return {"id":start+"/"+end,"from":start,"to":end,"port":port,"label":end}

func _state(id:String, life:String="存档永久", extra:Dictionary={}) -> Dictionary:
	return {"id":id,"name":id,"kind":"状态","life":life,"initial":0,"access":"世界事实",
		"writers":["director"]}.merged(extra,true)

func _test_conditions() -> void:
	var game = Story.new().configure(_fixture([_state("score"),_state("secret","存档永久",{"access":"受控状态"})]))
	game.set_context({"target":"score","payload":{"amount":3}})
	check(game.write_state("$target","$payload.amount",AUTHOR),"dynamic write")
	check(not game.write_state("score",8,{"id":"rogue"}),"writer denied")
	check(game.preview_state("secret",4) and game.states.secret==4,"sandbox preview override")
	var good := {"key":"$target","op":">=","value":3}
	var missing := {"key":"absent","required":false}
	var bad := {"op":"not","children":[good]}
	check(game.evaluate(good)=="true" and game.evaluate(bad)=="false","nested resolution")
	check(game.evaluate({"op":"OR","children":[good,missing]})=="true","known true dominates unknown")
	check(game.evaluate({"op":"AND","children":[missing,bad]})=="false","known false dominates unknown")
	check(game.evaluate({"op":"none","children":[missing,bad]})=="unknown" and not game.unknowns[0].required,"optional unknown")
	check(game.evaluate({"key":"secret"})=="unknown" and game.unknowns[0].reason=="无读取权限","private state")
	check(game.evaluate({"op":"==","key":"score","value":true})=="unknown","mismatched value type")
	check(game.evaluate({"key":"$unknown"})=="unknown","missing binding")
	var diagnostic := {"id":"test","kind":"条件","condition":missing,"unknown_port":"inspect"}
	game.configure(_fixture([diagnostic,{"id":"end","kind":"结局"}],[_link("test","end","inspect")]))
	check(game.enter("test") and game.current=="end" and game.unknowns[0].actor=="test","custom unknown route")

func _test_recheck() -> void:
	var test := {"id":"gate","kind":"条件","condition":{"key":"$target","op":">=","value":2},
		"unknown_routes":{"unbound":"wait","missing":"absent","denied":"blocked"}}
	var objects := [test,_state("base"),_state("secret","存档永久",{"access":"受控状态"})]
	var edges := []
	for id in ["absent","blocked","true","false"]:
		objects.append({"id":id,"kind":"结局"})
		edges.append(_link("gate",id,id))
	var game = Story.new().configure(_fixture(objects,edges))
	check(game.enter("gate") and game.status=="waiting" and game.unknowns[0].code=="unbound","unknown waits")
	var saved:Dictionary = game.snapshot()
	game.set_context({"target":"base"})
	check(game.current=="false" and game.status=="finished","binding resumes evaluation")
	game.restore(saved)
	game.set_context({"target":"secret"})
	check(game.current=="blocked","denied route")
	game.restore(saved)
	game.set_context({"target":"removed"})
	check(game.current=="absent","missing route")
	test.condition.key = "base"
	test.unknown_port = "wait"
	game.configure(_fixture(objects,edges))
	game.states.base = null
	check(game.enter("gate") and game.recheck() and game.status=="waiting","pending fact")
	check(game.write_state("base",3,AUTHOR) and game.current=="true","write resumes evaluation")
	test.condition.key = "$payload.key"
	game.configure(_fixture(objects,edges))
	game.enter("gate")
	game.fire("ready",{"key":"base"})
	check(game.current=="false","event resumes evaluation")

func _test_owners() -> void:
	var game = Story.new().configure(_fixture([
		_state("world"),_state("shared","存档永久",{"owner":"队伍"}),
		_state("buff","限定时长",{"duration":5,"owner":"玩家"}),
		_state("token","指定使用次数",{"uses":2,"owner":"玩家"}),
		_state("trust","存档永久",{"owner":"NPC","owner_key":"$target"})
	]))
	game.set_context({"player":"a","team":"red"})
	check(not game.write_state("trust",3,AUTHOR) and game.evaluate({"key":"trust","value":3})=="unknown","owner unbound")
	game.set_context({"target":"bird"})
	game.write_state("trust",3,AUTHOR)
	game.write_state("world",9,AUTHOR)
	game.write_state("shared",7,AUTHOR)
	game.write_state("buff",5,AUTHOR)
	game.write_state("token",4,AUTHOR)
	game.use_state("token",AUTHOR)
	game.tick(3)
	game.set_context({"player":"b","target":"wolf"})
	check(game.states.shared==7 and game.states.world==9 and game.states.buff==0 and game.states.token==0 and game.states.trust==0,"same team, independent owners")
	check(game.owner_of("buff")=="玩家/b","active owner")
	game.write_state("buff",8,AUTHOR)
	game.write_state("token",11,AUTHOR)
	var saved:Dictionary = JSON.parse_string(JSON.stringify(game.snapshot()))
	game.set_context({"player":"a","team":"blue","target":"bird"})
	check(game.states.token==4 and game.states.trust==3 and game.states.buff==5 and game.states.shared==0,"owner switched back")
	check(game.restore(saved) and game.states.token==11 and game.clock.timers.size()==2,"owner save round trip")
	game.tick(2.5)
	check(game.states.buff==8,"inactive owner expiration isolated")
	game.set_context({"player":"a"})
	check(game.states.buff==0 and game.use_state("token",AUTHOR)==4 and game.states.token==0,"inactive clock and use counters")
	game.set_context({"player":"b"})
	check(game.use_state("token",AUTHOR)==11 and game.states.token==11,"independent remaining uses")
	saved.clock.timers.values().front().remaining = -1
	check(not game.restore(saved) and game.states.token==11,"reject malformed clock atomically")

func _test_scope() -> void:
	var objects:Array = [_state("flag"),_state("ttl","限定时长",{"duration":2.0}),
		_state("deadline","指定时间点",{"expires_at":2.0}),_state("period","周期循环",{"period":2.0}),
		_state("uses","指定使用次数",{"uses":2}),_state("window","时间窗口",{"window_start":1,"window_end":3}),
		_state("effect","条件持续成立",{"keep_if":{"key":"flag","value":1}}),
		_state("custom","自定义",{"until_event":"boss.end"}),_state("until","指定事件发生前",{"until_event":"boss.end"})]
	for life in Story.END_EVENTS:
		objects.append(_state(life,life,{"scope_id":"A"}))
	var game = Story.new().configure(_fixture(objects))
	for item in objects:
		if item.id!="window": check(game.write_state(item.id,1,AUTHOR),"write "+item.id)
	for event in Story.END_EVENTS.values():
		game.fire(event,{"scope_id":"B"})
	for life in Story.END_EVENTS: check(game.states[life]==1,"other scope "+life)
	for event in Story.END_EVENTS.values(): game.fire(event,{"scope_id":"A"})
	for life in Story.END_EVENTS: check(game.states[life]==0,"expiry "+life)
	check(game.use_state("uses",AUTHOR)==1 and game.states.uses==1,"first use")
	check(game.use_state("uses",AUTHOR)==1 and game.states.uses==0,"last use")
	game.fire("boss.end")
	check(game.states.until==0 and game.states.custom==0,"custom lifetime")
	check(not game.write_state("window",1,AUTHOR),"window not open")
	game.tick(1.2)
	check(game.write_state("window",1,AUTHOR),"window active")
	game.write_state("flag",0,AUTHOR)
	game.tick(1.0)
	check(game.states.effect==0,"condition no longer holds")
	check(game.states.ttl==0 and game.states.period==0 and game.states.deadline==0,"time expiry")
	game.tick(1.0)
	check(game.states.window==0,"window closed")

func _test_commit() -> void:
	var stage := _state("stage","阶段性提交状态",{"commit_to":"total","merge":"add"})
	var progress := _state("progress","待结算状态",{"commit_to":"total","merge":"add"})
	var total := _state("total","存档永久",{"writers":["stage","progress"]})
	var game = Story.new().configure(_fixture([stage,progress,total]))
	for i in 3:
		game.begin_run()
		game.write_state("stage",1,AUTHOR)
		game.fire("stage.commit")
		game.write_state("progress",3,AUTHOR)
		game.end_run(i!=1)
		check(game.states.progress==0 and game.states.stage==0,"clear run "+str(i))
	check(game.states.total==9,"partial checkpoints and two extractions")
	game.end_run(true)
	check(game.states.total==9,"duplicate extraction is safe")
	total.writers = ["stage"]
	game.configure(_fixture([stage,progress,total]))
	game.write_state("stage",1,AUTHOR)
	game.write_state("progress",3,AUTHOR)
	check(not game.end_run(true) and game.states.total==0 and game.states.stage==1 and game.states.progress==3,"all-or-none commit")

func _test_effects() -> void:
	var a := {"id":"director","kind":"事件","event":"go","count":2,"actions":[{"op":"add","key":"sum","value":"$payload.delta"},
		{"op":"signal","key":"continue","value":{"a":1}},{"op":"item","key":"reward","value":4}]}
	var b := {"id":"effect","kind":"事件","event":"continue","filter":{"a":1}}
	var game = Story.new().configure(_fixture([a,b,_state("sum")],[_link("director","effect")]))
	var outputs := []
	game.effect_requested.connect(func(packet): outputs.append(packet))
	game.enter("director")
	game.fire("go",{"event_id":"id1","delta":2})
	check(not game.fire("go",{"event_id":"id1","delta":2}) and game.remaining_events()==1,"deduplicate event")
	game.fire("go",{"event_id":"id2","delta":3})
	check(game.status=="finished" and game.states.sum==3 and game.items.reward==4 and outputs.size()==2,"actions and signals")
	a.actions.append({"op":"set","key":"missing","value":true})
	game.configure(_fixture([a,b,_state("sum")]))
	game.enter("director")
	game.fire("go",{"delta":1})
	check(not game.fire("go",{"delta":2}) and game.states.sum==0 and game.items.is_empty() and outputs.size()==2,"abort partial action batch")

func _test_ambient() -> void:
	var watch := {"id":"watch","kind":"事件","ambient":true,"event":"footprint",
		"filter":{"zone":"ridge"},"count":2,"actions":[{"op":"add","key":"alarm","value":"$payload.strength"},
		{"op":"signal","key":"echo","value":{"zone":"ridge"}}]}
	var echo := {"id":"echo","kind":"事件","ambient":true,"event":"echo",
		"actions":[{"op":"signal","key":"footprint","value":{"zone":"ridge","strength":60}},
		{"op":"signal","key":"echo","value":true}]}
	var once := {"id":"once","kind":"事件","ambient":true,"ambient_once":true,"event":"echo",
		"actions":[{"op":"item","key":"proof","value":1}]}
	var invalid := {"id":"invalid","kind":"事件","ambient":true,"event":"fault",
		"actions":[{"op":"item","key":"leak","value":2},{"op":"set","key":"alarm","value":99}]}
	var timer := {"id":"timer","kind":"计时","duration":10.0}
	var modal := {"id":"talk","kind":"对话","external":true}
	var objects := [watch,echo,once,invalid,timer,modal,_state("alarm","存档永久",{"writers":["watch"]}),
		{"id":"door","kind":"事件","event":"echo"},{"id":"done","kind":"结局"},
		{"id":"send","kind":"任务","actions":[{"op":"signal","key":"footprint","value":{"zone":"ridge","strength":2}}]}]
	var game = Story.new().configure(_fixture(objects,[_link("door","done"),_link("watch","done")]))
	game.enter("timer")
	game.tick(1)
	game.fire("footprint",{"zone":"valley","strength":1})
	check(not game.observed.has("watch"),"ambient filter ignored")
	game.fire("footprint",{"zone":"ridge","strength":2})
	check(game.ambient_remaining("watch")==1 and game.states.alarm==0,"ambient partial count")
	var saved:Dictionary = JSON.parse_string(JSON.stringify(game.snapshot()))
	game.begin_run()
	check(game.restore(saved),"ambient partial save")
	game.fire("footprint",{"zone":"ridge","strength":3})
	check(game.current=="timer" and game.status=="waiting" and game.clock.timers.timer.remaining==9,"ambient leaves timer alone")
	check(game.states.alarm==3 and game.ambient_runs.get("watch")==1 and game.completed.has("watch"),"ambient uses triggering payload")
	check(game.ambient_runs.get("echo")==1 and game.observed.watch==2 and game.observed.echo==1,"self and mutual feedback blocked")
	check(game.items.get("proof")==1 and game.ambient_remaining("once")==0,"ambient once")
	game.enter("talk")
	var receipt:Dictionary = game.pending.duplicate()
	saved = JSON.parse_string(JSON.stringify(game.snapshot()))
	check(game.restore(saved),"ambient completed save")
	game.end_run(false)
	game.begin_run()
	for i in 2: game.fire("footprint",{"zone":"ridge","strength":4})
	check(game.ambient_runs.watch==2 and game.items.proof==1 and game.ambient_runs.once==1,"once survives save and failed extraction")
	check(game.pending==receipt and game.status=="external" and game.current=="talk","dialogue receipt unchanged")
	game.fire("fault")
	check(game.status=="external" and game.states.alarm==7 and not game.items.has("leak") and not game.completed.has("invalid"),"ambient error isolated")
	game.ack()
	game.enter("watch")
	check(game.status=="finished" and game.current=="done" and game.states.alarm==7,"ambient graph reference never double applies")
	game.enter("send")
	game.enter("send")
	check(game.ambient_runs.watch==3 and game.states.alarm==9 and game.status=="finished","graph signal triggers background event")
	game.enter("door")
	check(game.current=="done","ambient signal can satisfy a graph listener")
	saved = game.snapshot()
	saved.erase("ambient_runs")
	check(game.restore(saved),"pre-ambient save can load")

func _test_graph() -> void:
	var ext := {"id":"video","kind":"演出","external":true}
	var game = Story.new().configure(_fixture([ext,{"id":"fallback","kind":"结局"}],[_link("video","fallback","failed")]))
	var requests := []
	game.external_requested.connect(func(packet): requests.append(packet))
	game.enter("video")
	check(game.status=="external" and requests.size()==1 and not game.ack(true,97),"ignore stale receipt")
	check(game.ack(false,requests[0].request_id) and game.current=="fallback","external failed branch")
	check(not game.ack() and not game.choose(2) and not game.restore({}),"reject invalid operations")
	game.configure(_fixture([{"id":"loop","kind":"任务"}],[_link("loop","loop")]))
	check(not game.enter("loop") and game.status=="error","unbounded cycle guarded")
