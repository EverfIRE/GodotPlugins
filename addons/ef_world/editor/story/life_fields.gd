@tool
extends RefCounted
const S=preload("../skin.gd")
const Lib=preload("res://addons/ef_world/runtime/library.gd")
const State=preload("res://addons/ef_world/runtime/state_runtime.gd")
const P=preload("res://addons/ef_world/runtime/permissions.gd")
const Clock=preload("res://addons/ef_world/runtime/clock.gd")
const MERGES:={"set":"覆盖","add":"累加","min":"取较小值","max":"取较大值","union":"集合并集","toggle":"翻转目标开关"}
const FIELDS:=["life","duration","period","domain","policy","window_start","window_end","expires_at","uses","keep_if","until_event","commit_event","commit_to","merge"]
const SUBMIT:=["待结算状态","阶段性提交状态"]
const INFO:={
	"存档永久":"随存档保留，没有默认到期事件。",
	"单次出击":"开始新出击、撤离成功或失败时清回初值。",
	"待结算状态":"成功撤离时默认提交。出击失败时清回初值，不向目标提交。",
	"阶段性提交状态":"收到阶段提交事件或配置的提交事件时合并。出击失败清除未提交值。",
	"限定时长":"每次写入重启倒计时，到时恢复初值。",
	"周期循环":"本周期结束恢复初值。下一次写入开启新周期。",
	"指定时间点":"使用世界日历累计秒数，到期恢复初值并停止接受写入。",
	"时间窗口":"按世界日历累计秒数计。包含开始时刻，不包含结束时刻。结束后恢复初值。",
	"条件持续成立":"条件为假或未知时恢复初值。请检查状态自身的读取权限。",
	"指定使用次数":"每次写入重设可用次数。普通条件查询不扣次数，主动使用才扣除。",
	"指定事件发生前":"监听指定事件，发生时恢复初值。",
	"自定义":"可组合到期事件、提交事件与合并方式。同一事件先提交，成功后清回初值。"
}

static func _choose(host,parent:Control,label:String,options:Dictionary,selected:String,fn:Callable):
	var row:=S.row(parent,6)
	S.label(row,label,13,S.SUB).custom_minimum_size.x=66
	var btn:=S.btn(row,options.get(selected,selected if selected!="" else "请选择"),"down",Callable(),selected,"outline")
	S.fill(btn)
	btn.clip_text=true
	btn.alignment=HORIZONTAL_ALIGNMENT_LEFT
	btn.icon_alignment=HORIZONTAL_ALIGNMENT_RIGHT
	btn.pressed.connect(func():host.ui.choices(btn,options,fn,selected,true))

static func _set_field(host,state:Dictionary,key:String,value):
	host.edit("调整状态生命周期",func():host.doc.raw[state.id][key]=value)

static func _opts(names:Array)->Dictionary:
	var choices:={}
	for item in names:choices[item]=item
	return choices

static func _number(host,parent:Control,state:Dictionary,key:String,label:String,default_value):
	var row:=S.row(parent,5)
	S.label(row,label,13,S.SUB)
	var input:=S.entry(row,str(state.get(key,default_value)),"",true)
	var apply:=func():
		var value:=input.text.strip_edges()
		if not S.valid_number(value) or value.to_float()<0 or (value.to_float()==0 and key!="window_start"):
			host.notify("请输入有效的正数，开始时间可为 0",S.GOLD);return
		if key=="uses" and not value.is_valid_int():
			host.notify("使用次数须为正整数",S.GOLD);return
		if key=="uses":_set_field(host,state,key,value.to_int())
		else:_set_field(host,state,key,value.to_float())
	input.text_submitted.connect(func(_text):input.release_focus())
	input.focus_exited.connect(func():
		if input.is_inside_tree() and input.text!=str(state.get(key,default_value)):apply.call())

static func _event(host,parent:Control,state:Dictionary,key:String,label:String,default_value:String):
	var current:String=state.get(key,default_value)
	var events:=Lib.EVENTS.duplicate()
	for life in State.END_EVENTS:
		var id:String=State.END_EVENTS[life]
		if not events.has(id):events[id]=life+"结束"
	for obj in host.doc.objects.values():
		var id:String=obj.get("event","")
		if obj.kind=="事件" and id!="" and not events.has(id):events[id]=obj.name+" · "+id
	if key=="commit_event":events.erase("run.failed")
	_choose(host,parent,label,events,current,func(id):_set_field(host,state,key,id))
	var row:=S.row(parent,6)
	var field:=S.entry(row,current,"或输入自定义事件 ID",true)
	var apply:=func():
		var id:=field.text.strip_edges()
		if id=="" or (key=="commit_event" and id=="run.failed"):
			host.notify("请输入有效的事件 ID，出击失败不能提交",S.GOLD);return
		_set_field(host,state,key,id)
	field.text_submitted.connect(func(_text):field.release_focus())
	field.focus_exited.connect(func():
		if field.is_inside_tree() and field.text!=current:apply.call())

static func _set_life(host,state:Dictionary,life:String):
	if state.get("life","存档永久")==life:return
	host.edit("切换生命周期",func():
		var row:Dictionary=host.doc.raw[state.id]
		# The runtime also checks until_event for standard lifetimes.
		if life not in ["自定义","指定事件发生前"]:row.until_event=""
		match life:
			"限定时长":row.duration=state.get("duration",60)
			"周期循环":row.period=state.get("period",60)
			"时间窗口":
				row.window_start=state.get("window_start",0)
				row.window_end=state.get("window_end",3600)
			"指定时间点":row.expires_at=state.get("expires_at",3600)
			"指定使用次数":row.uses=state.get("uses",1)
			"条件持续成立":
				if not state.has("keep_if"):row.keep_if={"op":"all","children":[]}
			"指定事件发生前","自定义":
				if state.get("until_event","")=="":row.until_event="story.signal"
		row.life=life)

static func _config(state:Dictionary)->Dictionary:
	var keys:=["life","commit_to","commit_event","merge"]
	match state.get("life","存档永久"):
		"限定时长":keys.append_array(["duration","domain","policy"])
		"周期循环":keys.append_array(["period","domain","policy"])
		"时间窗口":keys.append_array(["window_start","window_end"])
		"指定时间点":keys.append("expires_at")
		"指定使用次数":keys.append("uses")
		"条件持续成立":keys.append("keep_if")
		"自定义","指定事件发生前":keys.append("until_event")
	var result:={"life":state.get("life","存档永久")}
	for key in keys:
		if state.has(key):result[key]=state[key]
	return result.duplicate(true)

static func _save(host,state:Dictionary):
	var errors:=validate(host.doc.data,state)
	if not errors.is_empty():host.notify(errors.front(),S.GOLD);return
	var form:={}
	host.ui.show("保存生命周期预设","save",450,290,"保存预设",func():
		var name:String=form.name.text.strip_edges()
		if name=="" or name in Lib.LIFE:host.ui.fail("请输入不同于内置项的名称");return
		if host.doc.data.get("life_presets",{}).has(name):host.ui.fail("已有同名预设，请更换名称");return
		host.ui.close()
		host.edit("保存生命周期预设",func():
			if not host.doc.data.has("life_presets"):host.doc.data.life_presets={}
			host.doc.data.life_presets[name]=_config(state)))
	form.name=host.ui.hint(host.ui.body,"预设名称","","例如 撤离提交线索")
	S.note(host.ui.body,"保存当前生命周期、到期条件与提交配置。应用后可独立修改，已有状态不会随预设变化。")
	host.ui.focus(form.name)

static func _apply(host,state:Dictionary,name:String):
	var config=host.doc.data.get("life_presets",{}).get(name)
	if not config is Dictionary or config.get("life") not in Lib.LIFE:
		host.notify("生命周期预设损坏",S.RED);return
	var value:=_config(config)
	if value.get("commit_to","")==state.id:host.notify("预设的提交目标正是当前状态，无法应用",S.RED);return
	var summary:String=value.life
	if value.get("commit_to","")!="":
		summary+=" · 提交至 "+host.doc.objects.get(value.commit_to,{}).get("name",value.commit_to)
	host.ui.confirm("应用「"+name+"」",summary+"。将替换当前生命周期及提交配置，保留状态值与权限。","应用",func():
		host.edit("应用生命周期预设",func():
			var row:Dictionary=host.doc.raw[state.id]
			for field in FIELDS:row.erase(field)
			row.merge({"until_event":"","commit_to":"","commit_event":"run.success","merge":"set","domain":"任务","policy":"标准任务"},true)
			row.merge(value,true)))

static func _templates(host,parent:Control,state:Dictionary):
	var presets=host.doc.data.get("life_presets",{})
	var row:=S.row(parent,4)
	S.btn(row,"存为预设","save",_save.bind(host,state),"保存可复用的生命周期配置","tint")
	if not presets is Dictionary or presets.is_empty():return
	var choices:=_opts(presets.keys())
	var apply:=S.btn(row,"应用","library",Callable(),"应用已保存的配置","outline")
	apply.pressed.connect(func():host.ui.choices(apply,choices,func(name):_apply(host,state,name),"",true))
	var remove:=S.btn(row,"","trash",Callable(),"删除自定义预设","ink",S.RED)
	remove.pressed.connect(func():
		var choose:=func(name):
			host.ui.confirm("删除生命周期预设","移除「"+name+"」？已应用此配置的状态将保留。","删除",func():
				host.edit("删除生命周期预设",func():host.doc.data.life_presets.erase(name)),true)
		host.ui.choices(remove,choices,choose,"",true))

static func _commit(host,parent:Control,state:Dictionary):
	var opts:={"":"不提交"}
	var target:String=state.get("commit_to","")
	for obj in host.doc.objects.values():
		if obj.kind=="状态" and obj.id!=state.id:opts[obj.id]=obj.name
	_choose(host,parent,"提交至",opts,target,func(id):_set_field(host,state,"commit_to",id))
	if target=="":return
	_event(host,parent,state,"commit_event","提交事件","run.success")
	_choose(host,parent,"合并方式",MERGES,state.get("merge","set"),func(mode):_set_field(host,state,"merge",mode))
	var dest:Dictionary=host.doc.objects.get(target,{})
	if not dest.is_empty() and not P.allowed(host.doc.data,dest,state,true):
		S.note(parent,"目标未授权本状态写入。请在目标权限中添加来源。",S.GOLD)
		if P.rules(host.doc.data,dest).get("write") in ["内部","指定来源"] and not state.id in dest.get("writers",[]):
			S.btn(parent,"向目标添加本状态","link",func():
				host.ui.confirm("添加写入来源","允许「"+state.name+"」向「"+dest.name+"」提交？","授权",func():
					_set_field(host,dest,"writers",dest.get("writers",[])+[state.id])),"调整目标的写入名单","outline")
	S.note(parent,"提交成功后清回初值。同次提交任一写入失败会回滚，保留来源值。")

static func render(host,parent:VBoxContainer,state:Dictionary):
	var life:String=state.get("life","存档永久")
	_choose(host,parent,"生命周期",_opts(Lib.LIFE),life,func(value):_set_life(host,state,value))
	if INFO.has(life):S.note(parent,INFO[life])
	elif State.END_EVENTS.has(life):S.note(parent,"收到 "+State.END_EVENTS[life]+" 时恢复初值。")
	match life:
		"限定时长","周期循环":
			var clock=host.sim.clock
			if life=="限定时长":_number(host,parent,state,"duration","时长（秒）",60)
			else:_number(host,parent,state,"period","周期（秒）",60)
			_choose(host,parent,"时间域",_opts(clock.domain_names()),state.get("domain","任务"),func(v):_set_field(host,state,"domain",v))
			_choose(host,parent,"暂停策略",_opts(clock.policy_names()),state.get("policy","标准任务"),func(v):_set_field(host,state,"policy",v))
		"指定时间点":_number(host,parent,state,"expires_at","截止（秒）",3600)
		"时间窗口":
			_number(host,parent,state,"window_start","开始（秒）",0)
			_number(host,parent,state,"window_end","结束（秒）",3600)
		"指定使用次数":_number(host,parent,state,"uses","可用次数",1)
		"条件持续成立":host.inspector.condition_editor(parent,state,"keep_if")
		"自定义","指定事件发生前":_event(host,parent,state,"until_event","到期事件","")
	_commit(host,parent,state)
	for issue in validate(host.doc.data,state):S.note(parent,issue,S.RED)
	_templates(host,parent,state)

static func _number_ok(v)->bool:
	return (v is int or v is float) and is_finite(v)

static func validate(data:Dictionary,state:Dictionary)->Array[String]:
	var errors:Array[String]=[]
	var life=state.get("life","存档永久")
	if life not in Lib.LIFE:errors.append("生命周期不存在")
	match life:
		"限定时长","周期循环":
			var period=state.get("duration" if life=="限定时长" else "period")
			if not _number_ok(period) or period<=0:errors.append("生命周期时长必须大于零")
			var clock:=Clock.new()
			clock.configure(data)
			if state.get("domain","任务") not in clock.domain_names():errors.append("请选择有效的时间域")
			if state.get("policy","标准任务") not in clock.policy_names():errors.append("请选择有效的暂停策略")
		"指定时间点":
			if not _number_ok(state.get("expires_at")) or state.expires_at<=0:errors.append("截止时间必须大于零")
		"时间窗口":
			var start=state.get("window_start",0)
			var end=state.get("window_end")
			if not _number_ok(start) or not _number_ok(end) or start<0 or end<=start:errors.append("时间窗口须从非负秒数开始，结束晚于开始")
		"指定使用次数":
			var count=state.get("uses",1)
			if not _number_ok(count) or int(count)!=count or count<=0:errors.append("使用次数必须为正整数")
		"指定对象存续期间":
			if state.get("scope_id","")=="":errors.append("请选择要跟随的对象范围")
		"自定义","指定事件发生前":
			if not state.get("until_event") is String or state.until_event.strip_edges()=="":errors.append("请指定到期事件")
		"条件持续成立":
			if not Lib.valid_condition(state.get("keep_if")) or state.keep_if.is_empty():errors.append("请配置持续成立的条件")
	var target=state.get("commit_to","")
	if target=="":
		if life in SUBMIT:errors.append("请指定提交目标状态")
		return errors
	var event=state.get("commit_event","run.success")
	if not event is String or event.strip_edges()=="" or event=="run.failed":errors.append("请选择有效的提交事件，出击失败不能提交")
	var mode=state.get("merge","set")
	if mode not in MERGES:errors.append("合并方式无效")
	var items:=Lib.index(data.get("objects",[]))
	var dest:=Lib.resolve(target,items)
	if dest.get("kind")!="状态" or target==state.get("id"):return errors
	var source=state.get("initial",false)
	var saved=dest.get("initial",false)
	if mode in ["add","min","max"] and (not _number_ok(source) or not _number_ok(saved)):errors.append("数值合并要求来源和目标初值都是数值")
	if mode=="union" and (not source is Array or not saved is Array):errors.append("集合并集要求来源和目标初值都是数组")
	if mode=="toggle" and not saved is bool:errors.append("翻转要求目标初值为开关")
	if event in ["run.start","run.success"] and dest.get("life") in State.RUN_LIVES:errors.append("提交目标会随出击重置，请改用更长的生命周期")
	return errors
