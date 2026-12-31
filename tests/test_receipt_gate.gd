extends SceneTree
const Bridge=preload("res://addons/ef_world/runtime/bridge.gd")
const Requests=preload("res://addons/ef_world/runtime/external_requests.gd")
const Lib=preload("res://addons/ef_world/runtime/library.gd")
const Story=preload("res://addons/ef_world/runtime/engine.gd")
var count:=0
var failures:=0
var calls:=[]
var reports:=[]

func check(ok:bool,label:String):
	count+=1
	if ok:return
	failures+=1
	push_error(label)

func record(packet:Dictionary,finish:Callable):
	calls.append(finish)
	packet.id="private_copy"

func _initialize():
	var candidate=Requests.gate()
	var script=Requests.ScriptGate.new()
	var native:=ClassDB.class_exists(&"EFWorldReceipt")
	if native:check(candidate.get_class()=="EFWorldReceipt","native gate loaded")
	for core in [candidate,script]:
		check(core.identity(3,"邮/局","演出",42)=="3/42/3:邮/局演出","stable unicode identity")
		check(core.identity(1,"ab","c",2)!=core.identity(1,"a","bc",2),"boundaries")
		check(core.claim()==1 and core.claim()==0,"one active delivery")
		core.withdraw()
		check(core.take(1,"success")==0 and core.claim()==2,"stale lease")
		check(core.take(2,"ok")==0 and core.take(2,"timeout")==0,"only owner may time out")
		check(core.take(2,"success")==1 and core.take(2,"success")==0 and core.claim()==0,"consume once")
		for key in ["游戏失去焦点","游戏暂停","调试暂停","场景加载"]:
			var contexts:={}
			contexts[key]=["test"]
			check(core.advance(1.5,3,contexts)==1.5,"paused "+key)
		check(core.advance(1.5,2,{"剧情演出":["story/a"]})==0.0,"own context cannot deadlock")
		check(core.advance(1.0,NAN,{})==1.0 and core.advance(2.0,-1.0,{})==2.0,"invalid deltas")
	for outcome in ["failed","success","cancelled","timeout","bad"]:
		for lease in [0,1,4]:
			var a=Requests.gate()
			var b=Requests.ScriptGate.new()
			a.claim()
			b.claim()
			check(a.take(lease,outcome)==b.take(lease,outcome),"result parity")
	for i in 100:
		var left:float=0.02*i
		var delta:float=float(i%13)*0.1
		check(candidate.advance(left,delta,{})==script.advance(left,delta,{}),"fractional remaining parity")
	var ext:={"id":"test","name":"样例","kind":"演出","external":true,"handler_id":"demo.video","timeout_seconds":1.5}
	for seconds in [-0.01,86401,INF,NAN,"3",null]:
		check(Lib.external_issue(ext.merged({"timeout_seconds":seconds},true))!="","reject unsafe timeout")
	for id in [" ", "bad\nkey", "invalid key","a".repeat(129)]:
		check(not Lib.valid_handler_id(id),"reject handler ID")
	check(Lib.valid_handler_id("对白.旅人_1/接取:第二幕-3"),"namespaced Unicode ID")
	var data:={"version":1,"objects":[ext,{"id":"done","kind":"结局"},{"id":"fallback","kind":"结局"}],
		"links":[{"id":"a","from":"test","port":"next","to":"done"},{"id":"b","from":"test","port":"failed","to":"fallback"}]}
	var game=Story.new().configure(data)
	var bridge=Bridge.new().setup(game)
	bridge.external_requested.connect(func(p):reports.append(p))
	check(game.enter("test") and reports.size()==1 and bridge.external_info().status=="missing","unhandled on bridge")
	check(bridge.register_handler("demo.video",record) and calls.size()==1,"late registration")
	check(game.pending.id=="test" and reports.front().node_id=="test","isolated packet")
	check(bridge.tick(0.5) and bridge.external_info().remaining==1.0,"online timeout")
	var snap:Dictionary=game.snapshot()
	var damaged:Dictionary=snap.duplicate(true)
	damaged.pending.receipt_remaining=100.0
	check(not game.restore(damaged),"reject corrupt remaining")
	damaged=snap.duplicate(true)
	damaged.pending.handler_id="demo.unexpected"
	check(not game.restore(damaged),"reject corrupt handler")
	check(bridge.tick(1.0) and game.current=="fallback" and not calls[0].call("success"),"timeout and late completion")
	check(game.restore(snap),"restore pending")
	bridge.setup(game)
	check(bridge.register_handler("demo.video",record) and calls.size()==2,"rebind after restore")
	check(reports.front().token==reports.back().token and not calls.front().call("success"),"old lease cannot resolve same token")
	check(calls[1].call("success") and not calls[1].call("cancelled") and game.current=="done","success once")
	check(game.enter("test") and calls.size()==3,"new request")
	var token:String=bridge.external_info().token
	check(not bridge.retry_external(token) and bridge.cancel_external(token) and game.current=="fallback","cancel while running")
	bridge.free()
	check(not calls[2].call("success"),"disconnected completion")
	print("STORY_RECEIPT_GATE checks=",count," failures=",failures," native=",native)
	quit(int(failures!=0))
