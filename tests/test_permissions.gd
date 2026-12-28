extends SceneTree
const P=preload("res://addons/ef_world/runtime/permissions.gd")
var failures:=0
var checks:=0

class Harness extends Control:
	var doc:={"data":{}}
	var panel
	var ui
	var sim:={}
	var inspector
	var next_choice:=""
	func edit(_label:String,operation:Callable):
		operation.call()
		panel.refresh()
	func notify(message:String,_color:=Color.WHITE):
		print("notice ",message)
	func confirm(_title,_desc,_accept,fn):
		fn.call()
	func choices(_parent,options,fn,_selected,_filter):
		if options.has(next_choice):fn.call(next_choice)
	func condition_editor(_parent,_state,_field):
		pass

func expect(ok:bool,what:String):
	checks+=1
	if not ok:
		failures+=1
		push_error(what)

func _initialize():
	run.call_deferred()

func run():
	var data:={"objects":[]}
	var actor:={"kind":"任务","name":"巡查","id":"quest","scope_id":"line"}
	var state:={"kind":"状态","name":"巡查进度","id":"flag","scope":"任务","scope_id":"line"}
	data.objects=[actor,state]
	expect(P.SCOPES.size()==13 and P.options(data).size()==8,"count")
	for scope in P.SCOPES:
		expect(P.default_id(data,scope)==P.DEFAULTS[P.SCOPES.find(scope)],"default "+scope)
	expect(P.allowed(data,state,actor,true),"same non-empty scope")
	expect(not P.allowed(data,{"scope":"任务"},{"id":"unknown"},true),"missing scope cannot match")
	expect(P.allowed(data,{"scope":"地区"},{},false),"area is shared")
	expect(not P.allowed(data,{"scope":"全局"},actor,true),"world fact needs authorization")
	expect(P.allowed(data,{"scope":"全局","writers":["quest"]},actor,true),"named writer")
	expect(not P.allowed(data,{"access":"只读数据","writers":["quest"]},actor,true),"readonly")
	expect(not P.allowed(data,{"access":"事件驱动","writers":["quest"]},actor,true),"event gate")
	expect(P.allowed(data,{"access":"事件驱动","writers":["quest"]},{"kind":"事件","event":"search.completed","id":"quest"},true),"event actor id")
	expect(P.allowed(data,{"access":"系统托管","writers":["clock"]},{"system_id":"clock"},true),"system")
	expect(P.allowed(data,{"access":"受控状态","readers":["line"]},actor,false),"reader scope")
	expect(not P.allowed(data,{"access":"自由共享","deny_writers":["quest"]},actor,true),"denied writer")
	expect(not P.allowed(data,{"scope":"自定义"},actor,false),"undefined scope")
	var spec:={"name":"进度","base":"世界事实","overrides":{"writers":["quest"]},"update":"自动跟随"}
	expect(P.publish(data,"世界事实",spec)!="","immutable builtin")
	expect(P.publish(data,"parent",spec)=="","custom preset")
	expect(P.publish(data,"child",{"name":"派生预设","base":"parent","overrides":{"read":"内部"}})=="","inherit")
	expect(P.publish(data,"parent",{"name":"循环","base":"child"})!="","cycle")
	expect(P.assign(data,state,"parent")=="","assign")
	expect(P.allowed(data,state,actor,true),"custom writer")
	spec.note="only metadata"
	expect(P.publish(data,"parent",spec)=="" and state.access_version==2,"safe follow")
	spec.overrides={"write":"禁止"}
	var plan:=P.preview(data,"parent",spec)
	expect(not plan.impact[0].auto and plan.children==["派生预设"],"impact")
	expect(P.publish(data,"parent",spec)=="" and state.access_version==2,"pause risky change")
	expect(P.allowed(data,state,actor,true),"pinned before update")
	expect(P.allowed(data,{"access":"child"},actor,true),"derived version preserved")
	expect(P.assign(data,state,"parent","锁定版本")=="" and not P.allowed(data,state,actor,true),"explicit update")
	expect(P.publish(data,"parent",spec)=="" and state.access_version==3,"locked")
	state.access_override={"write":"公开"}
	expect(P.allowed(data,state,actor,true),"local override")
	expect(P.detach(data,state)=="" and P.allowed(data,state,actor,true),"snapshot")
	state.erase("access_override")
	expect(not P.allowed(data,state,actor,true),"restore inherited setting")
	expect(P.validate(data).is_empty(),"validation "+str(P.validate(data)))
	var payload=JSON.parse_string(JSON.stringify(P.export_presets(data)))
	expect(P.import_plan({},payload).get("added",[]).size()==2,"JSON import")
	expect(P.import_plan(data,payload).get("added",[1]).is_empty(),"dedup")
	payload.presets.child.versions[0].rules.read="公开"
	expect(P.import_plan({},payload).error!="","reject malformed history")
	expect(P.import_plan(data,payload).error!="","reject version collisions")
	var template_test:=data.duplicate(true)
	var root_state:Dictionary=template_test.objects[1]
	P.assign(template_test,root_state,"parent","自动跟随")
	var instance:={"name":"派生状态","id":"related","template":"flag","kind":"状态","access_update":"锁定版本"}
	template_test.objects.append(instance)
	expect(P.uses(template_test,"parent").size()==2,"inherited preset included in impact")
	expect(P.publish(template_test,"parent",spec)=="" and instance.access_version==4 and root_state.access_version==5,"pin instance without overwriting its template")
	expect(P.validate(template_test).is_empty(),"validate resolved instances")
	expect(await test_ui(data)==true,"all UI tests completed")
	print("STORY_PERMISSIONS checks=",checks," failures=",failures)
	quit(1 if failures else 0)

func _click(panel:Control,title:String):
	for btn in panel.find_children("*","Button",true,false):
		if btn.text==title:
			btn.pressed.emit()
			return
	expect(false,"missing button "+title)

func test_ui(data:Dictionary):
	var host:=Harness.new()
	root.add_child(host)
	host.doc.data=data
	var panel=load("res://addons/ef_world/editor/story/permission_panel.gd").new()
	host.panel=panel
	host.add_child(panel)
	panel.size=Vector2(630,660)
	panel.setup(host)
	await process_frame
	for page in ["预设库","版本记录","状态授权","项目默认","权限试算"]:
		panel._go(page)
		await process_frame
		expect(panel.body.get_child_count()>1,"mounted "+page)
	panel._go("预设库")
	panel._select_preset("child")
	_click(panel,"派生")
	panel.ui.draft.name="新预设"
	var id:String=panel.ui.draft.id
	_click(panel,"预览发布")
	_click(panel,"发布 v1")
	expect(P.options(data).has(id),"UI publication")
	panel._go("状态授权")
	panel.ui.target=id
	_click(panel,"全选筛选结果")
	_click(panel,"预览替换")
	_click(panel,"确认替换 1 项")
	expect(data.objects[1].access==id,"UI assignment")
	_click(panel,"覆盖")
	panel.ui.local={"read":"禁止"}
	_click(panel,"应用覆盖")
	expect(not P.allowed(data,data.objects[1],data.objects[0],false),"UI override")
	panel._go("项目默认")
	panel.ui.pending_scope="任务"
	panel.ui.pending_id="共享信息"
	panel._go("确认默认")
	_click(panel,"确认调整")
	expect(P.default_id(data,"任务")=="共享信息","project defaults")
	panel._go("版本记录")
	panel._select_preset("parent")
	panel.ui.compare=1
	panel.refresh()
	_click(panel,"以 v1 的规则创建新版本")
	_click(panel,"预览发布")
	_click(panel,"发布 v5")
	expect(P.revision(data,"parent").rules==P.revision(data,"parent",1).rules,"historical restore")
	expect(P.validate(data).is_empty(),"UI validation "+str(P.validate(data)))
	expect(await test_fields(host)==true,"all field tests completed")
	host.queue_free()
	await process_frame
	return true

func test_fields(host):
	var Access=load("res://addons/ef_world/editor/story/access_fields.gd")
	var Life=load("res://addons/ef_world/editor/story/life_fields.gd")
	var Lib=load("res://addons/ef_world/runtime/library.gd")
	host.ui=host
	host.inspector=host
	host.sim.clock=load("res://addons/ef_world/runtime/clock.gd").new()
	var dest:={"kind":"状态","id":"saved","name":"存档进度","initial":0,"writers":["progress"],"life":"存档永久"}
	var source:={"kind":"状态","id":"progress","name":"进度","scope_id":"quest","initial":0,"life":"存档永久","access":"世界事实"}
	host.doc.data={"objects":[dest,source]}
	host.doc.raw=Lib.index(host.doc.data.objects)
	host.doc.objects=host.doc.raw
	var col:=VBoxContainer.new()
	col.size=Vector2(300,620)
	host.add_child(col)
	Access.render(host,col,source.duplicate(true))
	host.next_choice="quest"
	var entry=col.find_children("*","LineEdit",true,false)[1]
	entry.text_submitted.emit("quest, another, quest")
	expect(source.get("writers")==["quest","another"],"typed writer list")
	_click(col,"解除关联，保留当前规则")
	expect(P.detached(source),"detached through inspector")
	Access._preset(host,source.duplicate(true),"只读数据")
	expect(not P.detached(source) and not P.allowed(host.doc.data,source,{"id":"quest"},true),"rebind through inspector")
	source.commit_to="saved"
	source.merge="add"
	source.keep_if={"op":"==","key":"saved","value":0}
	for life in Lib.LIFE:
		for control in col.get_children():control.free()
		Life._set_life(host,source.duplicate(true),life)
		Life.render(host,col,source.duplicate(true))
		var errors=Life.validate(host.doc.data,source)
		expect(errors.is_empty(),life+" "+str(errors))
		await process_frame
		expect(col.get_combined_minimum_size().x<=300,"field overflow "+life)
	host.doc.data.life_presets={"样例":Life._config(source)}
	Life._set_life(host,source.duplicate(true),"限定时长")
	expect(source.until_event=="","clear old trigger")
	Life._apply(host,source.duplicate(true),"样例")
	expect(source.life=="自定义" and source.until_event=="story.signal" and source.commit_to=="saved" and source.merge=="add","lifetime copy")
	source.life="时间窗口"
	source.window_start=2
	source.window_end=1
	expect(not Life.validate(host.doc.data,source).is_empty(),"invalid time interval")
	return true
