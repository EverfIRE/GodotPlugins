extends SceneTree
## Standalone declarative UI events. No project data or player settings written.
const View:=preload("../runtime/view.gd")
const Design:=View.Design
const Bus:=Design.EventBus
const Effects:=Design.Effects
var checks:=0
var failures:=0
var calls:=[]

func _initialize()->void:run.call_deferred()

func check(ok:bool,detail:String)->void:
	checks+=1
	if not ok:
		failures+=1
		push_error("EVENTS "+detail)

func item(kind:String,rules:Array=[])->Dictionary:
	return {"kind":kind,"x":0.,"y":0.,"scale":1.,"text":kind,"events":rules}

func layout()->Dictionary:
	var status:=item("progress",[
		{"on":"start","key":"combat","effect":"play","fx":"enter"},
		{"on":"while","key":"combat","effect":"visible"},
		{"on":"while","key":"busy","op":"not","effect":"visible"},
		{"on":"start","key":"combat","effect":"emit","action":"in"},
		{"on":"end","key":"combat","effect":"emit","action":"out"},
		{"on":"event","key":"hit","effect":"play","fx":"warn"},
		{"on":"event","key":"rest","effect":"stop"},
		{"on":"start","key":"value","op":"lte","value":20,"effect":"emit","action":"low"},
		{"on":"end","key":"value","op":"lte","value":20,"effect":"emit","action":"safe"}])
	status.effects={"enter":{"name":"出现","motion":Design.Motion.preset("rise")},"warn":{"name":"警示","motion":Design.Motion.preset("shake")}}
	var button:=item("button",[
		{"on":"press","effect":"play"},
		{"on":"press","effect":"emit","action":"down"},
		{"on":"release","effect":"emit","action":"up"},
		{"on":"click","effect":"play","target":"widget_1","fx":"warn"},
		{"on":"click","effect":"emit","action":"first"},
		{"on":"click","effect":"emit","action":"second"},
		{"on":"hover","effect":"hide","target":"widget_1"},
		{"on":"leave","effect":"show","target":"widget_1"},
		{"on":"focus","effect":"emit","action":"focus"},
		{"on":"blur","effect":"emit","action":"blur"}])
	button.action="confirm"
	button.motion=Design.Motion.preset("tap")
	button.motion.trigger="manual"
	button.hotkey="ui_primary"
	var toggle:=item("check",[{"on":"click","effect":"toggle","target":"widget_1"}])
	toggle.hotkey="ui_secondary"
	return {"canvas":{"widget_1":status,"widget_2":button,"widget_3":toggle,"widget_4":item("input")}}

func validate()->void:
	var data:=layout()
	check(Design.validate(data)=="","standalone state, pulses and tracks")
	check(Design.validate(JSON.parse_string(JSON.stringify(data)))=="","JSON round trip")
	var page:Dictionary=data.canvas
	var rules:Array=page.widget_2.events
	for bad in [null,{},[null],[4],[{}],
		[{"on":"click","effect":"emit","action":" "}],
		[{"on":"click","effect":"hide","target":"missing"}],
		[{"on":"click","effect":"play","target":"widget_1"}],
		[{"on":"click","effect":"play","fx":"missing"}],
		[{"on":"click","effect":"play","fx":null}],
		[{"on":"click","effect":"visible"}],
		[{"on":"click","effect":"call"}],
		[{"on":"event","effect":"hide","key":" "}],
		[{"on":"while","key":"busy","effect":"hide"}],
		[{"on":"while","key":"busy","effect":"visible","op":"eq","value":1.}],
		[{"on":"while","key":"progress","effect":"visible","op":"is"}],
		[{"on":"start","key":"progress","effect":"show","op":"gt","value":INF}],
		[{"on":"end","key":"progress","effect":"show","op":"lte","value":null}],
		[{"on":"unknown","effect":"hide"}]]:
		page.widget_2.events=bad
		check(Design.validate(data)!="","reject malformed rule list "+str(bad))
	page.widget_2.events=[]
	for i in Bus.LIMIT+1:page.widget_2.events.append(rules[0])
	check(Design.validate(data)!="","enforce per-widget limit")
	page.widget_2.events=rules
	for value in [null,1,"ui_secondary","bad_id"]:
		page.widget_2.hotkey=value
		check(Design.validate(data)!="","reject invalid or duplicate hotkey")
	page.widget_2.hotkey="ui_primary"
	page.widget_1.hotkey="ui_accept"
	check(Design.validate(data)!="","nonbutton hotkey")
	page.widget_1.erase("hotkey")
	page.widget_1.events=[{"on":"press","effect":"hide"}]
	check(Design.validate(data)!="","nonbutton press")
	var strict:={"widget_1":item("button")}
	for rule in [{"on":"event","key":"unknown","effect":"hide"},{"on":"while","key":"unknown","effect":"visible"},{"on":"click","effect":"emit","action":"arbitrary"}]:
		strict.widget_1.events=[rule]
		check(Bus.validate(strict,Design.HOME,{},Design.can_press,Design.STATES,Design.NUMBERS,Design.PULSES)!="","host registry boundary")

func key(view:View,code:int,repeat:=false,down:=true)->void:
	var input:=InputEventKey.new()
	input.physical_keycode=code
	input.pressed=down
	input.echo=repeat
	view._unhandled_key_input(input)

func states(view:View)->void:
	var bar:=view.widget("widget_1")
	check(not bar.visible,"missing state defaults to hidden")
	view.set_data({"busy":false,"combat":false,"value":50.})
	check(not bar.visible and calls.is_empty(),"initial values do not fire edges")
	view.set_data({"combat":true})
	check(bar.visible and calls==["in"],"enter edge and condition")
	check(bar.has_meta(Effects.ACTIVE) and bar.get_meta(Effects.ACTIVE).effect_id=="enter","apply visibility before edge effects")
	view.emit_event("hit")
	check(bar.has_meta(Effects.ACTIVE) and bar.get_meta(Effects.ACTIVE).effect_id=="warn","damage pulse overrides entrance")
	view.emit_event("rest")
	check(not bar.has_meta(Effects.ACTIVE),"stop by pulse")
	for i in 20:view.set_data({"combat":true,"unwatched":i})
	check(calls==["in"],"repeated and unrelated changes are inert")
	view.set_data({"busy":true})
	view.emit_event("hit")
	check(not bar.visible and not bar.has_meta(Effects.ACTIVE),"multiple conditions and hidden pulse")
	Bus.place(bar,false)
	view.set_data({"busy":false})
	check(not bar.visible,"host availability wins over passing conditions")
	Bus.place(bar,true)
	check(bar.visible,"availability restored")
	view.set_data({"combat":false})
	view.set_data({"combat":false})
	check(not bar.visible and calls==["in","out"],"exit triggered once")
	view.set_data({"combat":true})
	calls.clear()
	for value in [20.,20,17,18.,21,45,20]:view.set_data({"value":value})
	check(calls==["low","safe","low"],"threshold crossing including equality")
	calls.clear()

func inputs(view:View)->void:
	var button:=view.widget("widget_2") as Button
	var toggle:=view.widget("widget_3") as CheckBox
	var bar:=view.widget("widget_1")
	for i in 8:view.size+=Vector2(1.,1.)
	check(calls.is_empty() and button.mouse_entered.get_connections().size()==2,"resize preserves previous state and one event subscription")
	button.mouse_entered.emit()
	check(not bar.visible,"hover hides")
	button.mouse_exited.emit()
	check(bar.visible,"leave shows")
	button.focus_entered.emit()
	button.focus_exited.emit()
	check(calls==["focus","blur"],"focus transitions")
	calls.clear()
	key(view,KEY_1)
	check(calls==["down","up","confirm","first","second"],"one keyboard activation retains button behavior and rule order")
	check(button.get_meta(Design.Motion.OWNER).tween!=null and bar.has_meta(Effects.ACTIVE),"primary and cross-control named playback")
	calls.clear()
	check(view.player_keys.rebind("ui_primary",KEY_F)=="" and view.player_keys.rebind("ui_secondary",KEY_F)!="","rebind action and reject conflict")
	key(view,KEY_1)
	key(view,KEY_F,true)
	key(view,KEY_F,false,false)
	button.disabled=true
	key(view,KEY_F)
	button.disabled=false
	button.hide()
	key(view,KEY_F)
	button.show()
	view.widget("widget_4").grab_focus()
	key(view,KEY_F)
	view.widget("widget_4").release_focus()
	check(calls.is_empty(),"ignore old key, repeats, keyup, disabled, hidden or typing")
	key(view,KEY_F)
	check(calls.count("confirm")==1 and calls.size()==5,"remap works without rebinding layout")
	key(view,KEY_2)
	check(toggle.button_pressed and not bar.visible,"check toggle by hotkey")
	key(view,KEY_2)
	check(not toggle.button_pressed and bar.visible,"check toggle back")
	calls.clear()

func rebind(view:View)->void:
	var original:=view.layout
	var button:=view.widget("widget_2")
	var clean:={"canvas":{"widget_1":item("progress"),"widget_2":item("button")}}
	view.present(Design.HOME,clean)
	check(button==view.widget("widget_2") and button.mouse_entered.get_connections().is_empty(),"unwire reused control")
	check(not view.widget("widget_1").has_meta(Bus.GATE),"remove prior visibility conditions")
	view.emit_event("hit")
	key(view,KEY_F)
	view.set_data({"combat":false})
	check(calls.is_empty() and view.widget("widget_1").visible,"no stale state, key or pulse subscriptions")
	view.present(Design.HOME,original)
	check(not view.widget("widget_1").visible and calls.is_empty(),"restore cached state without replay")
	var swap:={"canvas":{"widget_2":item("button",[
		{"on":"start","key":"active","effect":"emit","action":"switch"},
		{"on":"start","key":"active","effect":"emit","action":"stale"}])}}
	view.present(Design.HOME,swap)
	view.action.connect(func(id):
		if id=="switch":view.present(Design.HOME,clean))
	view.set_data({"active":false})
	view.set_data({"active":true})
	check(calls==["switch"],"discard old page after a synchronous scene change")
	calls.clear()

func sparse()->void:
	var bus:=Bus.new()
	var node:=Control.new()
	var page:={}
	var controls:={}
	for i in 500:
		var id:="widget_%d"%i
		var name:="flag_%d"%i
		page[id]=item("label",[{"on":"start","key":name,"effect":"emit","action":name}])
		controls[id]=node
	bus.requested.connect(calls.append)
	bus.bind(page,controls,{})
	check(bus.watched.size()==500 and bus.watched.flag_9.size()==1,"one subscriber bucket per key")
	for i in 1000:bus.update("unknown",i)
	bus.update("flag_9",false)
	bus.update("flag_9",true)
	check(calls==["flag_9"] and bus._values.keys()==["flag_9"],"sparse dispatch only caches watched keys")
	bus.clear()
	check(bus.watched.is_empty(),"release subscription index")
	node.free()

func run()->void:
	validate()
	var view:=View.new()
	view.size=Vector2(980,680)
	view.layout=layout()
	view.action.connect(calls.append)
	root.add_child(view)
	states(view)
	inputs(view)
	rebind(view)
	view.queue_free()
	await process_frame
	sparse()
	print("EF_UI EVENTS checks=",checks," failures=",failures)
	quit(int(failures>0))
