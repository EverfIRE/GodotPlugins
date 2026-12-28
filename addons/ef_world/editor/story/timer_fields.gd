@tool
extends RefCounted
## Shared timer inspector. Values shown here come from the resolved object,
## whereas every explicit override belongs to the selected raw object.
const S = preload("../skin.gd")
const Clock = preload("res://addons/ef_world/runtime/clock.gd")

static func _write(host,o:Dictionary,key:String,value,label:String):
	if o.get(key) == value: return
	host.edit(label,func(): host.doc.raw[o.id][key] = value)

static func _options(names:Array) -> Dictionary:
	var result := {}
	for key in names: result[key] = key
	return result

static func _row(parent:Node,title:String) -> HBoxContainer:
	var row := S.row(parent,5)
	S.label(row,title,13,S.SUB).custom_minimum_size.x = 54
	return row

static func _picker(host,parent:Node,title:String,items:Dictionary,value:String,fn:Callable):
	var row := _row(parent,title)
	var caption:String = items.get(value,"缺失 · " + value)
	var button := S.btn(row,caption,"down",Callable(),caption,"outline")
	button.clip_text = true
	button.alignment = HORIZONTAL_ALIGNMENT_LEFT
	button.icon_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	S.fill(button)
	button.pressed.connect(func(): host.ui.choices(button,items,fn,value,true))

static func _numeric(host,parent:Node,o:Dictionary,title:String,key:String,initial:float):
	var row := _row(parent,title)
	var field := S.entry(row,S.dec(initial,6),"",true)
	field.tooltip_text = "回车或点确认应用"
	var apply := func():
		var raw := field.text.strip_edges()
		if not S.valid_number(raw) or float(raw)<0 or (key=="duration" and float(raw)==0):
			host.notify("时长应大于零，倍率不能为负",S.GOLD)
			return
		_write(host,o,key,float(raw),"修改计时" + title)
	field.text_submitted.connect(func(_text): apply.call())
	S.btn(row,"","check",apply,"确认" + title,"outline")

static func _text(host,parent:Node,o:Dictionary,title:String,key:String,placeholder:String):
	var row := _row(parent,title)
	var field := S.entry(row,str(o.get(key,"")),placeholder)
	var apply := func(): _write(host,o,key,field.text.strip_edges(),"修改计时" + title)
	field.text_submitted.connect(func(_text): apply.call())
	S.btn(row,"","check",apply,"确认" + title,"outline")

static func _toggle(host,parent:Node,o:Dictionary) -> VBoxContainer:
	var visible:bool = host.get_meta("story_clock_detail","")==o.id
	var button := S.btn(parent,"计时高级设置","up" if visible else "down",Callable(),"调整来源、倍率、所属者和暂停规则","outline")
	var body := S.col(parent,6)
	body.visible = visible
	button.pressed.connect(func():
		body.visible = not body.visible
		host.set_meta("story_clock_detail",o.id if body.visible else "")
		button.icon = S.ic("up" if body.visible else "down",S.INK,18)
	)
	return body

static func _overrides(host,parent:Node,o:Dictionary,clock:Clock):
	var values:Dictionary = o.get("overrides",{}) if o.get("overrides",{}) is Dictionary else {}
	var contexts := clock.context_names() + ["普通批量暂停"]
	var choices := {}
	var selected := str(o.get("policy","标准任务"))
	for key in contexts:
		if not values.has(key):
			choices[key] = "%s  ·  默认%s" % [key,"暂停" if clock.responds(selected,key,o) else "继续"]
	var top := S.row(parent,4)
	S.cut(S.label(top,"暂停覆盖 · %d" % values.size(),13,S.SUB,true))
	var add := S.btn(top,"添加","plus",Callable(),"选择场景并反转本计时器的默认规则","tint",S.ACCENT,28)
	add.disabled = choices.is_empty()
	var append := func(key):
		var next := values.duplicate()
		next[key] = not clock.responds(selected,key,o)
		_write(host,o,"overrides",next,"添加局部暂停规则")
	add.pressed.connect(func(): host.ui.choices(add,choices,append,"",true))
	for key in values:
		var active:bool = values[key] if values[key] is bool else false
		var row := S.row(parent,4)
		S.cut(S.label(row,str(key),13,S.INK))
		S.btn(row,"暂停" if active else "继续","pause" if active else "play",func():
			var next := values.duplicate()
			next[key] = not active
			_write(host,o,"overrides",next,"切换局部暂停规则")
		,"点击切换本计时器的行为","tint",S.GOLD if active else S.GREEN,28)
		S.btn(row,"","undo",func():
			var next := values.duplicate()
			next.erase(key)
			_write(host,o,"overrides",next,"恢复预设规则")
		,"恢复策略默认值","quiet",S.SUB,28)

static func render(host,parent:VBoxContainer,o:Dictionary):
	var clock:Clock = host.sim.clock
	var domain := str(o.get("domain","任务"))
	var policy := str(o.get("policy","标准任务"))
	var heading := S.row(parent)
	S.icon(heading,"clock",S.ACCENT)
	S.cut(S.label(heading,"计时规则",15,S.INK,true))
	var duration := float(o.duration) if o.get("duration") is float or o.get("duration") is int else 0.0
	var rate := float(o.rate) if o.get("rate") is float or o.get("rate") is int else 1.0
	_numeric(host,parent,o,"时长 / 秒","duration",duration)
	_picker(host,parent,"时间域",_options(clock.domain_names()),domain,func(key): _write(host,o,"domain",key,"选择时间域"))
	_picker(host,parent,"暂停策略",_options(clock.policy_names()),policy,func(key): _write(host,o,"policy",key,"选择暂停策略"))
	var config := clock.domain_config(domain)
	var detail := clock.explain(domain,"",o)
	var source := str(o.get("source",""))
	var resolved:String = config.source if source.is_empty() else source
	var block := clock.source_block(resolved)
	var lines := []
	for layer in detail.trace:
		lines.append("%s ×%s" % [layer.domain,S.dec(layer.rate)])
		if not layer.changes.is_empty(): lines.append("、".join(layer.changes))
	var preview := S.col(S.panel(parent,S.CARD,10,8,6,S.EDGE),5)
	var info := S.row(preview)
	S.cut(S.label(info,resolved,13,S.SUB))
	S.chip(info,"有效 ×" + S.dec(detail.rate),S.ACCENT)
	if detail.error!="": S.note(preview,detail.error,S.RED)
	elif not block.is_empty(): S.note(preview,block,S.GOLD)
	elif detail.rate>0.0 and duration>0.0:
		S.note(preview,"按当前倍率约需 %s 秒，不含暂停。" % S.dec(duration/detail.rate),S.SKY)
	else: S.note(preview,"检查时长和倍率，当前配置无法推进。",S.GOLD)
	var advanced := _toggle(host,parent,o)
	var sources := {"":"随时间域 · " + str(config.source)}
	sources.merge(_options(clock.source_names()))
	_picker(host,advanced,"时间源",sources,source,func(key): _write(host,o,"source",key,"选择计时来源"))
	_numeric(host,advanced,o,"独立倍率","rate",rate)
	S.note(advanced," → ".join(lines),S.SUB)
	_text(host,advanced,o,"所属剧情","owner","可选，剧情 ID")
	_text(host,advanced,o,"角色实例","instance","可选，角色 ID")
	_text(host,advanced,o,"局部区域","area","可选，区域 ID")
	_text(host,advanced,o,"恢复条件","ready","随时间域 · " + str(config.ready))
	_overrides(host,advanced,o,clock)
