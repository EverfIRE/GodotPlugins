@tool
extends VBoxContainer
## Authoring changes go through the document transaction. The rehearsal
## controls operate on the host simulator only, never on a live game save.
const S = preload("../skin.gd")
const Clock = preload("res://addons/ef_world/runtime/clock.gd")
const PAGES := ["时间域","暂停策略","时间源","计时推演"]
const ICONS := ["chain","pause","clock","play"]
const GROUPS := {0:"游戏运行",4:"界面操作",9:"剧情与叙事",14:"角色与玩法",18:"逻辑控制",22:"开发与扩展"}
const SOURCE_INFO := [
	"用于日历、天气和生产。倍率表示每个在线秒推进的世界秒数。游戏暂停时停止。",
	"用于战斗、场景和世界事件。游戏暂停时停止，模拟速度在这里设置一次。",
	"只累计在线游玩时间。游戏暂停、失焦及加载时停止。",
	"使用本次运行的未缩放秒数。可以在暂停菜单运行，退出后完全冻结。",
	"预留给服务器。接入前保持停止，服务端仅提供在线期间本次更新的有效秒数。",
	"由外部系统注册本次更新的时间增量。没有提供方时保持停止。"
]
const TEST_PREFIX := "@clock/"
var host
var clock:Clock
var page := 0
var domain := "任务"
var policy := "标准任务"
var source := "实际游玩时间"
var _left:ScrollContainer
var _right:ScrollContainer
var _selection_changed := false
var _building := false
var _test_duration := 60.0
var _test_rate := 1.0
var _test_owner := ""
var _test_instance := ""
var _origin := ""
var _sequence := 0
var _hint := ""
var _probe := 0.5
var _change_name := "临时修正"
var _change_target := "整个时间域"
var _change_value := ""
var _temporary_mode := "沿用继承"
const VIEW_FIELDS := ["page","domain","policy","source","_test_duration","_test_owner","_test_instance",
	"_test_rate","_origin","_sequence","_probe","_change_name","_change_target","_change_value","_temporary_mode"]

func setup(workspace):
	host = workspace
	if host is Object and host.has_meta("story_clock_view"):
		var previous:Dictionary = host.get_meta("story_clock_view")
		for key in VIEW_FIELDS:
			if key in previous: set(key,previous[key])
	add_theme_constant_override("separation", 8)
	size_flags_horizontal = SIZE_EXPAND_FILL
	size_flags_vertical = SIZE_EXPAND_FILL
	refresh()

func refresh():
	if _building or host == null: return
	_building = true
	clock = host.sim.clock
	clock.configure(host.doc.data)
	if domain not in clock.domain_names(): domain = "任务"
	if policy not in clock.policy_names(): policy = "标准任务"
	if source not in clock.source_names(): source = "实际游玩时间"
	var left_y := _left.scroll_vertical if is_instance_valid(_left) else 0
	var right_y := _right.scroll_vertical if is_instance_valid(_right) and not _selection_changed else 0
	_selection_changed = false
	S.clear(self)
	var header := S.row(self,5)
	var counts := [clock.domain_names().size(),clock.policy_names().size(),clock.source_names().size(),clock.timers.size()]
	for i in PAGES.size():
		S.btn(header,"%s  %s" % [PAGES[i],counts[i]],ICONS[i],_switch.bind(i),"","tint" if page==i else "quiet")
	S.gap(header)
	if clock.frozen: S.chip(header,"离线冻结",S.SKY,"snow")
	elif clock.restoring: S.chip(header,"等待上下文",S.GOLD,"pause")
	else: S.chip(header,"在线推演",S.GREEN,"event")
	var split := S.row(self,10)
	split.size_flags_vertical = SIZE_EXPAND_FILL
	var navigation := S.panel(split,S.PANE,8,8,8,S.EDGE)
	navigation.custom_minimum_size.x = 205
	_left = S.scroll(navigation)
	var left := S.col(_left,4)
	S.fill(left)
	_right = S.scroll(split)
	var right := S.col(_right,10)
	S.fill(right)
	var errors := clock.validate(false)
	if not errors.is_empty(): S.note(right,"  ·  ".join(errors),S.RED)
	match page:
		0: _domains(left,right)
		1: _policies(left,right)
		2: _sources(left,right)
		3: _simulation(left,right)
	_left.set_deferred("scroll_vertical",left_y)
	_right.set_deferred("scroll_vertical",right_y)
	_building = false
	_save_view()

func _save_view():
	if not host is Object: return
	var view := {}
	for key in VIEW_FIELDS: view[key] = get(key)
	host.set_meta("story_clock_view",view)

func _switch(index:int):
	if page != index:
		page = index
		_selection_changed = true
		_left.scroll_vertical = 0
	refresh()

func _select(key:String):
	match page:
		0: domain = key
		1: policy = key
		2: source = key
	_selection_changed = true
	refresh()

func _group(parent:Node, caption:String):
	S.gap(parent,1,4)
	S.label(parent,"  " + caption,12,S.FAINT,true)

func _nav(parent:Node, key:String, selected:String, info:String = ""):
	var row := S.row(parent,2)
	var color:Color = S.ACCENT if selected == key else S.SUB
	var b := S.btn(row,key,"right" if selected == key else "",_select.bind(key),key,"tint" if key==selected else "quiet",color,30)
	b.clip_text = true
	b.alignment = HORIZONTAL_ALIGNMENT_LEFT
	S.fill(b)
	if not info.is_empty():
		var indicator := S.label(row,info,12,color,false,true)
		indicator.custom_minimum_size.x = 48
		indicator.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		indicator.clip_text = true

func _card(parent:Node, title:String, icon:String, subtitle:String = "") -> VBoxContainer:
	var box := S.col(S.panel(parent,S.PANE,14,12,8,S.EDGE),9)
	var heading := S.row(box,7)
	S.icon(heading,icon,S.ACCENT)
	S.cut(S.label(heading,title,15,S.INK,true))
	if not subtitle.is_empty(): S.chip(heading,subtitle,S.SKY)
	return box

func _flow(parent:Node) -> HFlowContainer:
	var line := HFlowContainer.new()
	line.add_theme_constant_override("h_separation",6)
	line.add_theme_constant_override("v_separation",6)
	parent.add_child(line)
	return line

func _choice(parent:Node, options:Array, selected:String, fn:Callable, width:int = 135) -> OptionButton:
	var opt := OptionButton.new()
	opt.custom_minimum_size = Vector2(width,34)
	opt.fit_to_longest_item = false
	opt.clip_text = true
	for item in options: opt.add_item(str(item))
	opt.select(options.find(selected))
	opt.tooltip_text = selected
	opt.item_selected.connect(func(i): fn.call(options[i]))
	parent.add_child(opt)
	return opt

func _number(parent:Node, initial:float, fn:Callable, confirm:bool = false) -> LineEdit:
	var field := S.entry(parent,S.dec(initial,6),"",true)
	field.custom_minimum_size.x = 83
	field.size_flags_horizontal = SIZE_FILL
	field.tooltip_text = "输入数值，按回车确认"
	field.text_submitted.connect(func(raw):
		var valid := S.valid_number(raw) and float(raw) >= 0.0
		if not valid:
			host.notify("请填写非负数",S.GOLD)
			field.text = S.dec(initial,6)
		else:
			fn.call(float(raw))
			if is_instance_valid(field): field.release_focus()
	)
	if confirm:
		S.btn(parent,"","check",func(): field.text_submitted.emit(field.text),"确认倍率   Enter","outline")
	return field

func _write(group:String, name_key:String, patch:Dictionary, description:String):
	var next:Dictionary = clock.settings.duplicate(true)
	next[group][name_key] = patch
	_save_view()
	host.edit(description,func(): host.doc.data.time = next)

func _field(key:String, value, group:String = "domains"):
	var chosen:String = domain if group == "domains" else source
	var patched:Dictionary = clock.settings[group].get(chosen,{}).duplicate(true) if clock.settings[group].get(chosen) is Dictionary else {}
	patched[key] = value
	if key == "parent":
		if value == "无":
			patched.parent = ""
			patched.mode = "独立运行"
		elif clock.domain_config(domain).mode == "独立运行":
			patched.mode = "完全继承"
	if key == "mode" and value == "条件继承" and not patched.get("condition") in clock.context_names():
		patched.condition = "指定状态成立"
	_write(group,chosen,patched,"修改时间配置 · " + chosen)

func _new_row(parent:Node, label:String, fn:Callable):
	var row := S.row(parent)
	var edit := S.entry(row,"","输入名称")
	edit.max_length = 30
	var accept := func():
		var key := edit.text.strip_edges()
		if key in ["","无","普通批量暂停"] or key in clock.domain_names() or key in clock.policy_names() or key in clock.source_names() or key in clock.context_names():
			host.notify("请使用尚未占用的名称",S.GOLD)
			return
		fn.call(key)
	S.btn(row,label,"plus",accept,"","outline")
	edit.text_submitted.connect(func(_s): accept.call())

func _domains(left:Node, right:Node):
	var headers := {0:"世界系统",4:"战斗与探索",9:"剧情与任务",13:"基地与经营",16:"特殊与扩展",20:"项目时间域"}
	var names := clock.domain_names()
	for i in names.size():
		if i in headers: _group(left,headers[i])
		_nav(left,names[i],domain,"×" + S.dec(clock.explain(names[i]).rate))
	var config := clock.domain_config(domain)
	var card := _card(right,domain + " · 时间域","chain","就绪条件 · " + str(config.ready).left(12))
	var controls := _flow(card)
	S.label(controls,"时间源",13,S.SUB)
	_choice(controls,clock.source_names(),config.source,func(v): _field("source",v),160)
	S.label(controls,"自身倍率",13,S.SUB)
	_number(controls,config.rate,func(v): _field("rate",v),true)
	var inherits := _flow(card)
	var parents := ["无"]
	for key in names:
		if clock.valid_parent(domain,key): parents.append(key)
	S.label(inherits,"父级",13,S.SUB)
	_choice(inherits,parents,"无" if config.parent=="" else config.parent,func(v): _field("parent",v),150)
	var modes := Clock.MODES if config.parent != "" else ["独立运行"]
	_choice(inherits,modes,config.mode,func(v): _field("mode",v))
	if config.mode == "条件继承":
		_choice(inherits,clock.context_names(),config.condition,func(v): _field("condition",v),158)
	elif config.mode == "部分继承":
		var ratio := S.row(card)
		S.label(ratio,"继承比例",13,S.SUB)
		var slider := HSlider.new()
		slider.value = float(config.ratio) * 100.0
		S.add(ratio,slider,true)
		var readout := S.label(ratio,S.dec(slider.value) + "%",14,S.SKY)
		var commit := func(): _field("ratio",slider.value / 100.0)
		slider.value_changed.connect(func(v): readout.text = S.dec(v) + "%")
		slider.drag_ended.connect(func(changed):
			if changed: commit.call()
		)
		S.btn(ratio,"应用","check",commit,"应用键盘输入的比例","tint")
	var options := _flow(card)
	S.btn(options,"允许临时修正" if config.dynamic else "已锁定修正","check" if config.dynamic else "shield",_field.bind("dynamic",not config.dynamic),"控制能力、剧情和环境对本域的临时影响","tint" if config.dynamic else "outline")
	S.btn(options,"还原本域","undo",_write.bind("domains",domain,{},"还原时间域 · " + domain),"仅还原所选时间域的配置")
	S.btn(options,"推演此域","play",_switch.bind(3),"","ink")
	_trace(right,domain)
	_modifiers(right,config.dynamic)
	var add := _card(right,"新增独立时间域","plus")
	_new_row(add,"新建时间域",func(key):
		domain = key
		_write("domains",key,{},"新建时间域 · " + key)
	)

func _trace(parent:Node, key:String):
	var probe := {}
	if _change_target == "角色实例": probe.instance = _change_value
	if _change_target == "局部区域": probe.area = _change_value
	var details := clock.explain(key,"",probe)
	var box := _card(parent,"倍率追踪","formula","有效 ×" + S.dec(details.rate))
	if details.error != "":
		S.note(box,details.error,S.RED)
		return
	var block := clock.source_block(details.source)
	if not block.is_empty(): S.note(box,block,S.GOLD)
	var r := S.row(box)
	S.cut(S.label(r,details.source,13,S.SKY))
	S.label(r,"源倍率 ×" + S.dec(clock.source_rate(details.source)),13,S.SKY)
	for layer in details.trace:
		var line := S.row(box,6)
		S.cut(S.label(line,layer.domain,14,S.INK,true))
		S.label(line,layer.mode,12,S.FAINT)
		S.label(line,"继承 %s  ×  自身 %s  =  %s" % [S.dec(layer.inherited),S.dec(layer.own),S.dec(layer.rate)],13,S.SUB)
		if layer.changes.size(): S.note(box,"修正来源  " + "、".join(layer.changes),S.GOLD)
	if details.changes.size(): S.note(box,"附加倍率  " + "、".join(details.changes),S.GOLD)

func _modifiers(parent:Node, enabled:bool):
	var box := _card(parent,"倍率试验","effect","只影响推演")
	if enabled:
		var row := _flow(box)
		_choice(row,["整个时间域","角色实例","局部区域"],_change_target,func(v):
			_change_target = v
			refresh()
		)
		if _change_target != "整个时间域":
			var target := S.entry(row,_change_value,"目标 ID")
			target.custom_minimum_size.x = 105
			target.text_changed.connect(func(v): _change_value = v.strip_edges())
		var title := S.entry(row,_change_name,"修正来源")
		title.custom_minimum_size.x = 110
		title.max_length = 32
		title.text_changed.connect(func(v): _change_name = v.strip_edges())
		_choice(row,["沿用继承"]+Clock.MODES,_temporary_mode,func(v): _temporary_mode = v)
		S.label(row,"倍率",13,S.SUB)
		var multiplier := _number(row,_probe,func(v): _probe = v)
		S.btn(row,"叠加","plus",func():
			var raw := multiplier.text
			if not S.valid_number(raw) or float(raw)<0.0 or _change_name.is_empty() or (_change_target!="整个时间域" and _change_value.is_empty()):
				host.notify("检查修正来源、目标与倍率",S.GOLD)
				return
			_probe = float(raw)
			var change := {"domain":domain,"rate":_probe}
			if _temporary_mode!="沿用继承":
				change.mode = _temporary_mode
				if change.mode=="条件继承" and clock.domain_config(domain).condition=="":
					change.condition = "指定状态成立"
			if _change_target == "角色实例": change.instance = _change_value
			if _change_target == "局部区域": change.area = _change_value
			clock.add_modifier("推演 · " + domain + " · " + _change_name,change)
			refresh()
		,"同名修正替换旧值，不同来源相乘","tint")
	for key in clock.modifiers:
		var patch:Dictionary = clock.modifiers[key]
		if patch.get("domain","") != domain: continue
		var item := S.row(box)
		S.cut(S.label(item,"%s  %s  %s  ×%s" % [key,patch.get("instance",patch.get("area","")),patch.get("mode",""),S.dec(patch.get("rate",1.0))],13,S.GOLD))
		S.btn(item,"移除","cross",_remove_modifier.bind(key))
	if not enabled: S.note(box,"当前域未启用临时修正。")

func _remove_modifier(key:String):
	clock.remove_modifier(key)
	refresh()

func _policies(left:Node,right:Node):
	var sections := {0:"基础规则",4:"常规玩法",8:"出击与经营",12:"项目预设"}
	var names := clock.policy_names()
	for i in names.size():
		if i in sections: _group(left,sections[i])
		_nav(left,names[i],policy)
	var custom:Dictionary = clock.settings.policies.get(policy) if clock.settings.policies.get(policy) is Dictionary else {}
	var overrides:Dictionary = custom.get("overrides",{}) if custom.get("overrides") is Dictionary else {}
	var box := _card(right,policy,"pause","%s 项覆盖" % overrides.size())
	var actions := _flow(box)
	if policy not in Clock.POLICIES:
		S.label(actions,"基础策略",13,S.SUB)
		_choice(actions,Clock.POLICIES,clock.policy_base(policy),func(base):
			_write("policies",policy,{"base":base,"overrides":overrides},"修改基础策略")
		)
	S.btn(actions,"还原规则","undo",_write.bind("policies",policy,{"base":clock.policy_base(policy)},"还原暂停规则"),"清除本策略全部覆盖")
	S.btn(actions,"试验此策略","play",_switch.bind(3),"","tint")
	S.note(box,"黄色表示暂停，绿色表示继续。点击切换，带星号的规则再次点击即还原。时间源停止时始终暂停。")
	if clock.policy_base(policy) == "剧情计时":
		S.note(box,"剧情所属者相同的对话和演出可以继续，其他剧情接管时暂停。",S.SKY)
	var contexts := clock.context_names() + ["普通批量暂停"]
	var group:HFlowContainer
	for i in contexts.size():
		if i in GROUPS:
			_group(box,GROUPS[i])
			group = _flow(box)
		var key:String = contexts[i]
		var flag := clock.responds(policy,key)
		var b := S.btn(group,key + (" *" if overrides.has(key) else ""),"pause" if flag else "play",_flip.bind(key,flag),"该场景" + ("暂停" if flag else "继续") + " · " + ("点击还原" if overrides.has(key) else "点击覆盖"),"tint",S.GOLD if flag else S.GREEN,30)
		b.custom_minimum_size.x = 124
	var save := _card(right,"复用与扩展","copy")
	_new_row(save,"另存为新策略",func(key):
		var base := clock.policy_base(policy)
		policy = key
		_write("policies",key,{"base":base,"overrides":overrides.duplicate()},"新建暂停策略 · " + key)
	)
	_new_row(save,"注册暂停场景",func(key):
		var next:Dictionary = clock.settings.duplicate(true)
		next.contexts = next.get("contexts",[]) + [key]
		host.edit("注册暂停场景 · " + key,func(): host.doc.data.time = next)
	)

func _flip(key:String, flag:bool):
	var patch:Dictionary = clock.settings.policies[policy].duplicate(true) if clock.settings.policies.get(policy) is Dictionary else {}
	if not patch.get("overrides") is Dictionary: patch.overrides = {}
	if patch.overrides.has(key): patch.overrides.erase(key)
	else: patch.overrides[key] = not flag
	_write("policies",policy,patch,"修改暂停规则 · " + key)

func _sources(left:Node,right:Node):
	var names := clock.source_names()
	for i in names.size():
		if i == 0: _group(left,"内置来源")
		if i == 6: _group(left,"项目来源")
		_nav(left,names[i],source)
	var block := clock.source_block(source)
	var box := _card(right,source,"clock","就绪" if block.is_empty() else "停止")
	var idx := Clock.SOURCES.find(source)
	S.note(box,SOURCE_INFO[idx if idx>=0 else 5])
	if not block.is_empty(): S.note(box,block,S.GOLD)
	var row := _flow(box)
	S.label(row,"源倍率",13,S.SUB)
	_number(row,clock.source_rate(source),func(v): _field("rate",v,"sources"),true)
	S.btn(row,"模拟停源","pause",_hold_source.bind(true),"仅影响推演","tint",S.GOLD)
	S.btn(row,"解除停源","play",_hold_source.bind(false),"仅影响推演","tint")
	var linked := _card(right,"使用此时间源的时间域","link")
	var options := _flow(linked)
	for key in clock.domain_names():
		if clock.domain_config(key).source == source:
			S.btn(options,key,"right",_go_domain.bind(key),"查看时间域","outline")
	if not options.get_child_count(): S.note(linked,"暂无绑定。可在时间域页将基础来源设为此项。")
	var add := _card(right,"声明外部时间源","plus")
	S.note(add,"声明后可在时间域页选择。提供方通过 register_source 注册增量函数，未接入时不会自行推进。")
	_new_row(add,"添加来源",func(key):
		source = key
		_write("sources",key,{"rate":1.0},"添加时间源 · " + key)
	)

func _go_domain(key:String):
	domain = key
	_switch(0)

func _hold_source(active:bool):
	clock.set_source_paused(source,active)
	refresh()

func _simulation(left:Node,right:Node):
	S.label(left,"叠加暂停场景",14,S.INK,true)
	var origin := S.entry(left,_origin,"触发剧情 ID（可选）")
	origin.text_changed.connect(func(v): _origin = v.strip_edges())
	origin.tooltip_text = "填写剧情 ID 可模拟外部剧情打断。留空表示当前剧情。"
	var names := clock.context_names()
	for i in names.size():
		if i in GROUPS: _group(left,GROUPS[i])
		var context:String = names[i]
		var active := clock.contexts.has(context)
		var button := S.btn(left,context,"pause" if active else "plus",_toggle_context.bind(context),"选择多个场景以检查叠加暂停","tint" if active else "quiet",S.GOLD,28)
		button.alignment = HORIZONTAL_ALIGNMENT_LEFT
		button.clip_text = true
	var play := _card(right,"时间推演","play","世界日历 %s 秒" % S.dec(clock.elapsed.get("世界日历",0)))
	var toolbar := _flow(play)
	for step in [1,10,60,300]:
		S.btn(toolbar,"+%s 秒" % step,"next",_advance.bind(step),"推进当前模拟器中的全部运行内容","tint")
	if clock.frozen:
		S.btn(toolbar,"加载存档","drop",_load_contexts,"进入分阶段恢复","outline")
	else:
		S.btn(toolbar,"离线冻结","snow",_freeze,"冻结全部内容，包括现实与服务器来源","outline",S.SKY)
	if clock.restoring and not clock.frozen:
		S.btn(toolbar,"全部就绪","check",_finish_restore,"保留原有暂停关系","tint")
		var gates := _flow(play)
		var waits := []
		for key in clock.domain_names():
			var wait:String = clock.domain_config(key).ready
			if wait not in waits: waits.append(wait)
		for timer in clock.timers.values():
			if timer.has("ready") and timer.ready not in waits: waits.append(timer.ready)
		for key in waits:
			var active:bool = clock.ready.get(key,false)
			S.btn(gates,key,"check" if active else "pause",_set_ready.bind(key,not active),"点击切换就绪状态","tint",S.GREEN if active else S.GOLD,29)
	if _hint != "": S.note(play,_hint,S.SKY)
	S.note(play,"本页与剧情推演共用时钟。退出期间所有来源冻结。加载后可逐个恢复上下文，原有暂停仍生效。")
	var test := _card(right,"添加试验计时器","plus","仅当前推演")
	var selectors := _flow(test)
	_choice(selectors,clock.domain_names(),domain,func(v): domain = v,137)
	_choice(selectors,clock.policy_names(),policy,func(v): policy = v,144)
	S.label(selectors,"秒数",13,S.SUB)
	var seconds := _number(selectors,_test_duration,func(v): _test_duration = v)
	S.label(selectors,"倍率",13,S.SUB)
	var rate := _number(selectors,_test_rate,func(v): _test_rate = v)
	var fields := S.row(test)
	var owner := S.entry(fields,_test_owner,"所属剧情 ID（可选）")
	owner.text_changed.connect(func(v): _test_owner = v.strip_edges())
	var instance := S.entry(fields,_test_instance,"角色或区域 ID（可选）")
	instance.text_changed.connect(func(v): _test_instance = v.strip_edges())
	S.btn(fields,"开始","play",_start_probe.bind(seconds,rate),"添加一条独立计时器，可与其他策略并排比较","primary")
	if clock.timers.is_empty():
		S.note(test,"试试同时添加「标准任务」和「撤离计时」，打开背包再推进 10 秒。")
	else:
		var bulk := _flow(test)
		S.btn(bulk,"批量暂停","pause",_batch.bind(true),"持续和手动计时默认忽略普通批量请求","tint",S.GOLD)
		S.btn(bulk,"批量恢复","play",_batch.bind(false),"只移除本页添加的批量暂停","tint")
		for id in clock.timers:
			_timer_card(right,id)

func _timer_card(parent:Node,id:String):
	var timer:Dictionary = clock.timers[id]
	var box := _card(parent,timer.get("name",id),"clock",timer.domain + "  ·  " + timer.policy)
	var row := S.row(box)
	var detail := clock.explain(timer.domain,id)
	var reasons := clock.reasons(id)
	if detail.error != "": reasons.append(detail.error)
	if detail.rate == 0.0: reasons.append("倍率为零")
	var color:Color = S.GREEN if reasons.is_empty() else S.GOLD
	S.label(row,"%s / %s 秒" % [S.dec(timer.remaining),S.dec(timer.duration)],16,color,true,true)
	var progress := ProgressBar.new()
	progress.show_percentage = false
	progress.custom_minimum_size.y = 7
	progress.size_flags_vertical = SIZE_SHRINK_CENTER
	progress.add_theme_stylebox_override("background",S.box(S.LINE,4))
	progress.add_theme_stylebox_override("fill",S.box(color,4))
	progress.value = 100.0 * timer.remaining / maxf(timer.duration,0.001)
	S.add(row,progress,true)
	S.chip(row,"×" + S.dec(detail.rate),color)
	var status := "运行中" if reasons.is_empty() else "暂停  ·  " + "、".join(reasons)
	S.note(box,status,color)
	var commands := _flow(box)
	var held:bool = timer.holds.has("面板")
	S.btn(commands,"恢复" if held else "暂停","play" if held else "pause",_manual.bind(id,not held),"只控制本面板手动添加的暂停原因","tint")
	S.btn(commands,"查看时间域","chain",_go_domain.bind(timer.domain))
	if id.begins_with(TEST_PREFIX):
		S.btn(commands,"停止" if timer.running else "继续","pause" if timer.running else "play",_stop.bind(id,timer.running),"停止后保留进度")
		S.btn(commands,"重新开始","repeat",_restart.bind(id),"重置数值并保留原有暂停原因")
		S.btn(commands,"移除","trash",_cancel.bind(id),"移除试验计时器","ink",S.RED)

func _start_probe(seconds:LineEdit,rate:LineEdit):
	if not S.valid_number(seconds.text) or not S.valid_number(rate.text) or float(seconds.text)<=0 or float(rate.text)<0:
		host.notify("时长应大于零，倍率不能为负",S.GOLD)
		return
	_test_duration = float(seconds.text)
	_test_rate = float(rate.text)
	_sequence += 1
	while clock.timers.has(TEST_PREFIX+str(_sequence)): _sequence += 1
	clock.start(TEST_PREFIX+str(_sequence),{"duration":_test_duration,"domain":domain,"policy":policy,
		"name":"试验 %d · %s" % [_sequence,policy],"owner":_test_owner,"instance":_test_instance,
		"area":_test_instance,"rate":_test_rate})
	refresh()

func _toggle_context(context:String):
	clock.set_context(context,not _origin in clock.contexts.get(context,[]),_origin)
	refresh()

func _advance(seconds:int):
	var previous := {}
	for id in clock.timers: previous[id] = clock.timers[id].get("name",id)
	host.sim.tick(float(seconds))
	_hint = "已推进 %s 秒" % seconds if not clock.frozen else "离线冻结中，未推进任何计时器。"
	var ended := []
	for id in previous:
		if not id in clock.timers: ended.append(previous[id])
	if ended.size(): _hint += "  ·  已结束  " + "、".join(ended)
	if not is_queued_for_deletion(): refresh()

func _freeze():
	clock.freeze()
	_hint = "已模拟退出。"
	refresh()

func _load_contexts():
	clock.thaw()
	_hint = "选中下方已恢复的系统后再推进时间。"
	refresh()

func _set_ready(key:String, active:bool):
	clock.set_ready(key,active)
	refresh()

func _finish_restore():
	clock.finish_restore()
	_hint = "加载完成。"
	refresh()

func _manual(id:String, held:bool):
	if held: clock.pause(id,"面板")
	else: clock.resume(id,"面板")
	refresh()

func _batch(active:bool):
	clock.batch({},"面板",active)
	refresh()

func _stop(id:String, stopping:bool):
	if stopping: clock.stop(id)
	else: clock.start(id)
	refresh()

func _restart(id:String):
	clock.restart(id)
	refresh()

func _cancel(id:String):
	clock.cancel(id)
	refresh()
