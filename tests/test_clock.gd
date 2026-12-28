extends SceneTree
## Run with --headless --script res://tests/test_clock.gd
const Clock = preload("res://addons/ef_world/runtime/clock.gd")
const PanelScript = preload("res://addons/ef_world/editor/story/clock_panel.gd")
const Fields = preload("res://addons/ef_world/editor/story/timer_fields.gd")
const S = preload("res://addons/ef_world/editor/skin.gd")

class TestChoices extends RefCounted:
	var value := ""
	func choices(_anchor,_items:Dictionary,callback:Callable,_selected:String,_filterable:bool):
		callback.call(value)

class TestHost extends RefCounted:
	var doc := {"data":{"other":42},"raw":{}}
	var sim = preload("res://addons/ef_world/runtime/engine.gd").new()
	var ui := TestChoices.new()
	var panel
	var edits := 0

	func edit(_label:String, operation:Callable):
		edits += 1
		operation.call()
		panel.refresh()

	func notify(message:String,_color:Color = Color.WHITE):
		push_error(message)

var checks := 0
var errors := 0

func check(ok:bool, label:String):
	checks += 1
	if not ok:
		errors += 1
		push_error(label)

func _initialize():
	_run.call_deferred()

func _run():
	_matrices()
	_scales()
	_pauses()
	_sources()
	_load()
	await _panel()
	await _fields()
	print("story clock checks: %d, failed: %d" % [checks,errors])
	quit(1 if errors else 0)

func _matrices():
	var c := Clock.new()
	check(c.domain_names().size()==20 and c.source_names().size()==6,"20 domains, 6 sources")
	check(c.policy_names().size()==12 and c.context_names().size()==24,"12 presets, 24 reasons")
	check(c.validate().is_empty(),"default configuration")
	var rows := [
		[],[],[],[],
		range(1,15)+[16,17], [1,2,3,4,12,16,17], range(1,14)+[15,16,17], range(1,10)+[15,16],
		range(1,5)+[10,11,12,13,16,17], [1,2,3,4,12,15,16,17], [1,2,3,4,12,17], []
	]
	for i in rows.size():
		var preset:String = c.policy_names()[i]
		for j in 24:
			var context:String = c.context_names()[j]
			check(c.responds(preset,context) == (j+1 in rows[i]+[19,23]),preset+" · "+context)
	var parents := ["","","世界日历","全局模拟","全局模拟","战斗","","出击","全局模拟","出击",
		"","剧情","剧情","世界日历","基地发展","世界日历","全局模拟","","",""]
	for i in parents.size():
		var cfg := c.domain_config(c.domain_names()[i])
		check(cfg.parent==parents[i] and (cfg.mode=="独立运行")==parents[i].is_empty(),"parent "+str(i))

func _scales():
	var c := Clock.new()
	var data := {"time":{"domains":{"战斗":{"rate":0.2},"角色":{"mode":"部分继承","ratio":0.75}}}}
	c.configure(data)
	check(is_equal_approx(c.explain("角色").rate,0.4),"linear resistance")
	check(c.explain("撤离").rate==1,"evacuation isolated")
	check(not c.valid_parent("全局模拟","角色"),"cycle guard")
	check(not c.add_modifier("bad",{"domain":"全局模拟","parent":"角色"}),"patch cycle guard")
	c.add_modifier("immune",{"domain":"角色","instance":"boss","mode":"独立运行"})
	c.add_modifier("area",{"domain":"角色","area":"field","rate":2.0})
	c.start("npc",{"duration":10,"domain":"角色","area":"field"})
	c.start("boss",{"duration":10,"domain":"角色","instance":"boss"})
	c.tick(1.0)
	check(is_equal_approx(c.timers.npc.remaining,9.2),"region multiplier")
	check(c.timers.boss.remaining==9.0,"instance override")
	c.remove_modifier("immune")
	check(is_equal_approx(c.explain("角色","boss").rate,0.4),"temporary override removed")
	c.add_modifier("conditional",{"domain":"角色","mode":"条件继承","condition":"测试条件"})
	check(c.explain("角色").rate==1.0,"conditional inheritance off")
	c.set_context("测试条件",true)
	check(c.explain("角色").rate==0.2,"conditional inheritance on")
	for mode in ["仅继承减速","仅继承加速"]:
		c.add_modifier("conditional",{"domain":"角色","mode":mode})
		check(c.explain("角色").rate==(0.2 if mode=="仅继承减速" else 1.0),mode)
	c.configure({"time":{"domains":{"全局模拟":{"parent":"角色","mode":"完全继承"}}}})
	check(not c.validate().is_empty() and c.explain("战斗").rate==0.0,"bad imported graph")
	c.configure({"time":{"sources":{"游戏世界时间":{"rate":10}},"domains":{"世界日历":{"rate":2}}}})
	check(c.explain("生产制造").rate==20.0,"source not squared")
	var prior:float = c.elapsed.get("生产制造",0.0)
	c.tick(1)
	c.add_modifier("双倍生产",{"domain":"生产制造","rate":2.0})
	c.tick(1)
	c.remove_modifier("双倍生产")
	c.tick(1)
	check(c.elapsed.get("生产制造")==prior+80.0,"domain rates update when effects begin and end")

func _pauses():
	var c := Clock.new()
	c.start("regular",{"duration":20,"tags":["A"]})
	c.start("reading",{"duration":20,"overrides":{"文本阅读":false}})
	c.start("always",{"duration":20,"policy":"持续计时","tags":["A"]})
	c.start("scene",{"duration":20,"policy":"剧情计时","owner":"A"})
	c.set_context("文本阅读",true,"A")
	c.tick(1.0)
	check(c.timers.scene.remaining==19 and c.timers.reading.remaining==19,"same story and local overrides")
	c.set_context("文本阅读",true,"B")
	c.set_context("背包界面",true)
	c.set_context("背包界面",false)
	c.tick(1.0)
	check(c.timers.scene.remaining==19 and c.timers.regular.remaining==20,"external interruption and stacked pauses")
	c.set_context("文本阅读",false,"B")
	c.set_context("文本阅读",false,"A")
	c.batch({"tag":"A"},"group",true)
	check(c.reasons("always").is_empty() and not c.reasons("regular").is_empty(),"batch exemptions")
	c.pause("regular","event")
	c.batch({"tag":"A"},"group",false)
	check(c.reasons("regular")==["event"],"resume by owner")
	c.resume("regular","event")
	c.create("manual",{"duration":3,"policy":"手动控制"})
	c.tick(1.0)
	c.start("manual")
	c.tick(1.0)
	c.stop("manual")
	c.tick(2.0)
	check(c.timers.manual.remaining==2,"stop preserves progress")
	c.restart("manual")
	check(c.tick(3.0)==["manual"] and c.tick(1.0).is_empty(),"one expiration only")
	c.register_context("custom")
	c.configure({"time":{"policies":{"预设":{"base":"探索计时","overrides":{"custom":true}}}}})
	check("custom" in c.context_names() and c.responds("预设","custom") and c.responds("预设","背包界面"),"custom contexts and presets")

func _sources():
	var c := Clock.new()
	var calls := [0]
	c.register_source("外部",func(delta):
		calls[0] += 1
		return delta*2
	)
	for key in ["a","b"]: c.start(key,{"source":"外部","duration":6,"policy":"跟随时间源"})
	c.start("server",{"source":"服务器权威时间","duration":6})
	c.start("ui",{"domain":"界面","policy":"跟随时间源","duration":6})
	c.start("sim",{"domain":"战斗","policy":"持续计时","duration":6})
	c.set_context("游戏暂停",true)
	c.tick(1.0)
	check(calls[0]==1 and c.timers.a.remaining==4 and c.timers.b.remaining==4,"sample provider once")
	check(c.timers.server.remaining==6,"never invent server time")
	check(c.timers.ui.remaining==5 and c.timers.sim.remaining==6,"UI clock independent of simulation pause")
	c.set_source_paused("外部",true)
	c.tick(1)
	check(calls[0]==1,"stopped source")
	c.register_source("服务器权威时间",func(_delta): return 0.25)
	c.set_context("游戏暂停",false)
	c.tick(1)
	check(c.timers.server.remaining==5.75,"server supplied online delta")

func _load():
	var c := Clock.new()
	c.start("a",{"duration":5,"domain":"任务"})
	c.start("b",{"duration":5,"domain":"基地发展","policy":"基地发展计时"})
	c.start("c",{"duration":5,"domain":"界面","policy":"持续计时"})
	c.set_context("剧情演出",true)
	var save:Dictionary = JSON.parse_string(JSON.stringify(c.snapshot()))
	c.restore(save,true)
	check(c.tick(36000).is_empty() and c.timers.c.remaining==5,"offline freeze, including real time")
	c.thaw({"基地系统":true})
	c.tick(2)
	check(c.timers.a.remaining==5 and c.timers.b.remaining==3 and c.timers.c.remaining==5,"context readiness")
	c.set_ready("玩家操作")
	c.tick(1)
	check(c.timers.a.remaining==5,"persisted pause survives loading")
	c.set_context("剧情演出",false)
	c.finish_restore()
	c.tick(1)
	check(c.timers.a.remaining==4 and save.timers.a.remaining==5,"resume after release and independent snapshot")
	save.timers.a.remaining = -1
	check(not c.restore(save,true) and c.timers.a.remaining==4 and not c.frozen,"invalid snapshot rejected atomically")
	c.configure({"objects":[{"name":"坏数据","kind":"计时","duration":1,"domain":"缺失","source":"缺失","rate":-1,"overrides":{"游戏暂停":4}}]})
	check(c.validate().size()==4,"invalid timer settings")

func _press(parent:Node,text:String):
	for node in parent.find_children("*","Button",true,false):
		if node.text==text:
			node.pressed.emit()
			check(true,"press "+text)
			return
	check(false,"missing button "+text)

func _panel():
	var host := TestHost.new()
	var panel := PanelScript.new()
	host.panel = panel
	panel.theme = S.palette()
	root.add_child(panel)
	panel.size = Vector2(802,370)
	panel.setup(host)
	await process_frame
	await process_frame
	check(panel.get_combined_minimum_size().x<=802,"panel minimum width")
	_press(panel,"战斗")
	panel._field("rate",0.5)
	check(host.doc.data.other==42 and host.edits==1 and panel.domain=="战斗","transaction and selection")
	_press(panel,"叠加")
	check(host.sim.clock.explain("战斗").rate==0.25,"modifier via button")
	panel._switch(1)
	_press(panel,"地图界面")
	check(not host.sim.clock.responds("标准任务","地图界面"),"policy override")
	_press(panel,"地图界面 *")
	check(host.sim.clock.responds("标准任务","地图界面"),"policy restored")
	await process_frame
	await process_frame
	check(panel._right.get_child(0).size.x<=panel._right.size.x,"pause rules fit narrow view")
	panel._switch(2)
	_press(panel,"模拟停源")
	_press(panel,"解除停源")
	panel._switch(3)
	_press(panel,"开始")
	_press(panel,"背包界面")
	_press(panel,"+10 秒")
	check(host.sim.clock.timers["@clock/1"].remaining==60,"context pause via panel")
	_press(panel,"背包界面")
	_press(panel,"+10 秒")
	check(host.sim.clock.timers["@clock/1"].remaining==57.5,"panel advances active simulation")
	_press(panel,"离线冻结")
	_press(panel,"加载存档")
	_press(panel,"战斗场景")
	_press(panel,"全部就绪")
	await process_frame
	await process_frame
	check(host.edits==3 and panel.get_combined_minimum_size().x<=802,"simulation did not edit data")
	check(panel._right.get_child(0).size.x<=panel._right.size.x,"simulation fits narrow view")
	panel._switch(0)
	panel._select("角色")
	panel._field("mode","部分继承")
	await process_frame
	await process_frame
	check(panel._right.get_child(0).size.x<=panel._right.size.x,"inheritance settings fit narrow view")
	var replacement := PanelScript.new()
	root.add_child(replacement)
	replacement.setup(host)
	check(replacement.page==0 and replacement.domain=="角色","retain selection after page reload")
	replacement.free()
	panel.free()
	await process_frame

func _fields():
	var host := TestHost.new()
	var panel := PanelScript.new()
	host.panel = panel
	panel.setup(host)
	var box := VBoxContainer.new()
	box.theme = S.palette()
	root.add_child(box)
	var data := {"id":"timer_a","domain":"战斗","policy":"战斗计时","duration":8,"source":"","rate":1.0}
	host.doc.raw.timer_a = {"id":"timer_a","template":"timer_base"}
	Fields.render(host,box,data)
	_press(box,"计时高级设置")
	var inputs := box.find_children("*","LineEdit",true,false)
	inputs[0].text = "11.2"
	inputs[0].text_submitted.emit("11.2")
	check(host.doc.raw.timer_a.get("duration")==11.2 and data.duration==8,"write raw instance only")
	host.ui.value = "撤离"
	_press(box,"战斗")
	check(host.doc.raw.timer_a.get("domain")=="撤离","timer domain choice")
	host.ui.value = "背包界面"
	_press(box,"添加")
	check(host.doc.raw.timer_a.get("overrides",{}).get("背包界面")==true,"local pause override")
	await process_frame
	await process_frame
	check(box.get_combined_minimum_size().x<=280,"fits inspector")
	box.free()
	panel.free()
	await process_frame
