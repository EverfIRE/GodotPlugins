@tool
extends RefCounted
const S=preload("skin.gd")
const D=preload("document.gd")
const Formula=preload("res://addons/ef_ability/runtime/formula.gd")
var host
var doc:D
var pane:PanelContainer
var sc:ScrollContainer
var box:VBoxContainer
var field_nodes:Dictionary={}
var alert:Label
var incomplete:Dictionary={}

func _init(owner):
	host=owner
	doc=host.doc

func render(reset:=false):
	var pos:=0 if reset or not is_instance_valid(sc) else sc.scroll_vertical
	if not incomplete.is_empty():
		host.notify_user("未完成的数字已还原到上次有效值",S.GOLD)
		incomplete.clear()
	S.clear(pane)
	field_nodes.clear()
	var stack:=S.col(pane,0)
	var title:=S.row(S.panel(stack,S.PANE,15,11),6)
	S.icon(title,D.GLYPHS[doc.section],S.ACCENT,18)
	S.label(title,D.TITLES[doc.section]+"详情" if doc.section!="base" else "能力信息",15,S.INK,true)
	S.gap(title)
	if doc.section!="base":
		S.btn(title,"","more",host.item_menu,"更多操作","quiet",S.SUB,27)
	S.btn(title,"","cross",host.hide_inspector,"收起检查器","quiet",S.SUB,27)
	S.line(stack)
	sc=S.scroll(stack)
	var padded:=S.panel(sc,S.PANE,16,14)
	S.fill(padded)
	box=S.col(padded,11)
	if doc.item.is_empty():
		S.note(box,"选择左侧的能力或新建一项。")
		return
	alert=S.note(box,"",S.RED,12)
	update_alert()
	var a:=doc.ability
	var r:=doc.item
	match doc.section:
		"base":
			text_field("名称","name")
			identifier("能力 ID","id")
			text_field("分类","category")
			var colors:=S.row(field("标识颜色"),6)
			for swatch in [S.ORANGE,S.GOLD,S.GREEN,S.ACCENT,S.SKY,S.LILAC,S.RED]:
				var b:=S.btn(colors,"","check" if S.tint(a).to_html()==swatch.to_html() else "",set_choice.bind("#"+swatch.to_html(false),"color"),"使用这个颜色","primary",swatch,23)
				b.add_theme_stylebox_override("normal",S.box(swatch,12))
				b.add_theme_stylebox_override("hover",S.box(swatch,12,S.INK))
			var custom:=ColorPickerButton.new()
			custom.color=S.tint(a)
			custom.edit_alpha=false
			custom.custom_minimum_size=Vector2(26,24)
			custom.tooltip_text="自选颜色"
			colors.add_child(custom)
			custom.popup_closed.connect(func():set_choice("#"+custom.color.to_html(false),"color"))
			var t:=TextEdit.new()
			t.custom_minimum_size.y=97
			t.wrap_mode=TextEdit.LINE_WRAPPING_BOUNDARY
			t.placeholder_text="说明触发方式与预期表现…"
			t.text=a.description
			field("说明").add_child(t)
			t.text_changed.connect(func():edit("description",t.text))
			S.line(box)
			S.btn(box,"复制为新能力","copy",host.duplicate_ability,"Ctrl + D","outline")
			S.btn(box,"删除能力","trash",host.delete_ability,"同步检查引用","ink",S.RED)
		"phases":
			text_field("阶段名称","name")
			number_field(box,"持续时间","duration","秒",0.1)
			formula_field("进入条件","condition",true)
			identifier("阶段 ID","id")
			S.line(box)
			S.note(box,"阶段按列表顺序执行。时长为 0 时立即完成，条件不成立则跳过。")
			S.btn(box,"添加阶段效果","plus",host.add_row.bind("effects",r.id),"","tint")
			S.btn(box,"阶段开始时播放表现","effect",host.add_row.bind("cues",r.id,"phase_start"),"","tint")
		"effects":
			text_field("效果名称","name")
			var split:=S.row(box,10)
			choice("类型","type",D.TYPES,split)
			choice("目标","target",D.TARGETS,split)
			phase_choice(false)
			if r.type in ["tag","event","custom"]:
				identifier({"tag":"标签路径","event":"事件路径","custom":"外部处理器 ID"}[r.type],"key")
			else:
				var keys:={}
				for attr in a.attributes:keys[attr.key]=attr.name+"   ·   "+attr.key
				choice("作用属性","key",keys)
				if keys.is_empty(): S.btn(box,"新建属性","plus",host.add_row.bind("attributes"),"","tint")
			formula_field("数值公式","formula")
			S.line(box)
			var times:=S.row(box,8)
			number_field(times,"延迟","delay","秒",0.05)
			number_field(times,"持续","duration","秒",0.1)
			number_field(times,"间隔","interval","秒",0.1)
			S.note(box,"持续为 0 时瞬发，间隔为 0 时不重复。",S.FAINT,12)
			var stacking:=S.row(box,8)
			number_field(stacking,"层数上限","stacks","",1)
			choice("叠加策略","stacking",D.STACKING,stacking)
			formula_field("生效条件","condition",true)
			identifier("效果 ID","id")
			S.btn(box,"为此效果添加表现","effect",host.add_row.bind("cues",r.id,"effect"),"每次生效时触发","tint")
			if r.type=="event":S.btn(box,"从此事件建立连锁","chain",host.add_chain.bind(r.key),"","tint")
		"attributes":
			text_field("显示名称","name")
			identifier("公式变量","key")
			number_field(box,"默认值","value","",1)
			S.note(box,"更改变量名会同步本能力的公式、条件和效果引用。试算窗口可以临时覆盖默认值。")
			S.line(box)
			S.label(box,"引用此属性",13,S.SUB,true)
			var count:=0
			var re:=RegEx.create_from_string("\\b"+r.key+"\\b(?!\\s*\\()")
			for s in ["effects","phases","events","chains","costs","cues"]:
				for i in a[s].size():
					var other:Dictionary=a[s][i]
					var cost_ref:bool=s=="costs" and other.kind=="attribute" and other.key==r.key
					if cost_ref or (s=="effects" and other.key==r.key and other.type not in ["tag","event","custom"]) or re.search(other.get("condition","")+" "+other.get("formula","")):
						count+=1
						var link:=S.btn(box,D.TITLES[s]+"  ·  "+other.get("name",other.get("key",other.get("to",""))),D.GLYPHS[s],host.pick.bind(s,i),"编辑引用项","outline")
						link.clip_text=true
			if not count:S.note(box,"还没有使用这个属性。",S.FAINT)
		"tags":
			identifier("标签路径","key")
			choice("标签用途","mode",D.TAG_MODES)
			S.note(box,{"owned":"标识能力自身的分类，可供外部筛选。","require":"持有者需要具备此标签或子标签，才能激活。","block":"持有者具备此标签或子标签时禁止激活。","grant":"激活期间授予持有者，连锁中的后续能力可读取。","cancel":"返回要取消的已激活能力标签。","block_ability":"激活期间阻止带此标识的其他能力。"}.get(r.mode,"在激活前检查对象的标签，子标签也匹配。"))
			S.note(box,"用点号组织层级，例如 State.Control.Frozen。",S.FAINT,12)
		"events":
			identifier("事件路径","key")
			choice("传递方向","mode",D.EVENTS)
			phase_choice(true)
			formula_field("触发条件","condition",true)
			if r.mode=="emit":S.btn(box,"从此事件建立连锁","chain",host.add_chain.bind(r.key),"","tint")
			if r.mode=="emit":S.btn(box,"为此事件添加表现","effect",host.add_row.bind("cues",r.key,"event"),"","tint")
			S.note(box,"发出事件可以显式连接后续能力。" if r.mode=="emit" else "监听是外部激活入口。选择阶段后，将从该阶段开始。")
		"queries":
			choice("检查对象","scope",D.Tags.SCOPES)
			choice("组合方式","op",D.Tags.OPERATORS)
			choice("匹配范围","match",D.Tags.MATCHES)
			var list:=field("标签集合")
			for key in r.keys:
				var line:=S.row(list,4)
				S.cut(S.label(line,key,13,S.SKY,false,true))
				S.btn(line,"","cross",_drop_query_tag.bind(key),"移除标签","ink",S.RED,25)
			var add:=S.btn(list,"从字典添加","plus",Callable(),"","tint")
			add.name="AddQueryTag"
			add.pressed.connect(func():
				var options:Dictionary=host.tag_options()
				for tag in r.keys:options.erase(tag)
				host.choices(add,options,_append_query_tag,"",true))
			S.note(box,"所有条件组都要通过。包含子标签时，State.Stun.Heavy 可以满足 State.Stun。")
		"costs":
			choice("资源类型","kind",D.Rules.COSTS)
			if r.kind=="attribute":
				var attrs:={}
				for attr in a.attributes:attrs[attr.key]=attr.name+"   ·   "+attr.key
				choice("消耗属性","key",attrs)
				if attrs.is_empty():S.btn(box,"添加属性","plus",host.add_row.bind("attributes"),"","tint")
			else:
				identifier("状态标签" if r.kind=="stack" else "冷却标签","key")
			var timing:={"":"能力激活时"}
			for phase in a.phases:timing[phase.id]="进入  ·  "+phase.name
			choice("提交时机","phase",timing)
			formula_field({"attribute":"消耗量","stack":"消耗层数","cooldown":"冷却时长（秒）"}[r.kind],"formula")
			formula_field("生效条件","condition",true)
			S.note(box,"相同 Cooldown 路径共享计时。剩余时间大于零时阻止本次提交。" if r.kind=="cooldown" else "同一时机的任一资源不足时，整批消耗都不会提交。")
		"cues":
			identifier("Gameplay Cue 标签","key")
			choice("表现通道","channel",D.Rules.CHANNELS)
			text_field("资源或接收器标识","binding")
			choice("触发时机","trigger",D.Rules.TRIGGERS)
			if r.trigger in ["phase_start","phase_end","effect","event"]:
				var opts:={}
				if r.trigger=="event":
					for key in doc.emitted():opts[key]=key
				else:
					for entry in a.effects if r.trigger=="effect" else a.phases:
						opts[entry.id]=entry.name+"  ·  "+entry.id
				choice("触发来源","ref",opts)
				if opts.is_empty():S.note(box,"请先配置对应的阶段、效果或发出事件。",S.GOLD)
			choice("绑定对象","target",D.TARGETS)
			text_field("挂点（可选）","socket")
			var times:=S.row(box)
			number_field(times,"延迟","delay","秒",.05)
			number_field(times,"持续","duration","秒",.1)
			S.note(box,"瞬发时发送 Executed。" if r.duration==0 else "开始时发送 OnActive 和 WhileActive，结束时发送 Removed。",S.FAINT,12)
			formula_field("表现强度","formula")
			formula_field("触发条件","condition",true)
		"chains":
			var keys:={}
			for e in doc.emitted():keys[e]=e
			choice("收到本能力发出的事件","event",keys)
			if keys.is_empty():S.btn(box,"添加发出事件","plus",host.add_row.bind("events"),"","tint")
			var dest:=doc.find_ability(r.to)
			var b:=S.btn(field("触发能力"),dest.get("name",r.to),"chain",host.select_target,"搜索并替换目标能力","outline",S.SUB,37)
			field_nodes["to"]=b
			b.clip_text=true
			if not dest.is_empty():S.btn(box,"查看目标能力","next",host.open_node.bind(r.to),"","ink")
			var timing:=S.row(box,10)
			number_field(timing,"触发概率","chance","%",5,100.)
			number_field(timing,"延迟","delay","秒",.1)
			formula_field("触发条件","condition",true)
			S.note(box,"事件匹配后才计算条件与概率。延迟从事件发出时开始。")
	if doc.section in ["events","tags"] or (doc.section=="effects" and r.type in ["event","tag"]):
		_references(r.key,doc.section=="events" or r.get("type")=="event")
	if doc.section!="base":
		S.gap(box,1,2)
		S.line(box)
		var actions:=S.row(box,2)
		S.btn(actions,"上移","up",host.shift.bind(-1),"Alt + ↑").disabled=doc.adjacent(-1)<0
		S.btn(actions,"下移","down",host.shift.bind(1),"Alt + ↓").disabled=doc.adjacent(1)<0
		S.gap(actions)
		S.btn(actions,"删除","trash",host.delete_row,"删除当前条目","ink",S.RED)
	S.gap(box,1,10)
	if pos>0:sc.set_deferred("scroll_vertical",pos)

func _drop_query_tag(key:String):
	var tags:Array=doc.item.keys.duplicate()
	tags.erase(key)
	doc.change("keys",tags)
	host.refresh()

func _append_query_tag(key:String):
	doc.change("keys",doc.item.keys+[key])
	host.refresh()

func _references(key:String,is_event:bool):
	var section:="events" if is_event else "tags"
	var kind:="event" if is_event else "tag"
	var total:=0
	var matches:=[]
	for a in doc.catalog.abilities:
		for source in [section,"effects"]:
			for i in a[source].size():
				var row:Dictionary=a[source][i]
				if row.key!=key or row.get("type",kind)!=kind:continue
				if a.id==doc.ability.id and source==doc.section and i==doc.index:continue
				total+=1
				if matches.size()>=5:continue
				var action:String=D.TYPES[kind] if source=="effects" else D.EVENTS[row.mode] if is_event else D.TAG_MODES[row.mode]
				matches.append([a.id,source,i,action+"   ·   "+a.name])
	S.line(box)
	var header:=S.row(box)
	S.label(header,("同名事件" if is_event else "同名标签")+"  "+str(total),13,S.SUB,true)
	S.gap(header)
	S.btn(header,"查找全部","search",host.find_references.bind(key),"在能力库查找此路径","ink",S.ACCENT,25)
	for match0 in matches:
		var b:=S.btn(box,match0[3],D.GLYPHS[match0[1]],host.open_reference.bind(match0[0],match0[1],match0[2]),match0[0],"outline")
		b.name="Reference_"+str(match0[2])
		b.clip_text=true
		b.alignment=HORIZONTAL_ALIGNMENT_LEFT
	if is_event:S.note(box,"同名事件由外部系统分发。试算只跟踪显式连锁。",S.FAINT,12)

func field(title:String,parent=null)->VBoxContainer:
	var group:=S.col(parent if parent else box,5)
	S.fill(group)
	S.label(group,title,13,S.SUB)
	return group

func text_field(title:String,key:String):
	var e:=S.entry(field(title),doc.item[key])
	e.name="input_"+key
	e.text_changed.connect(func(value):edit(key,value))
	e.text_submitted.connect(func(_text):e.release_focus())
	field_nodes[key]=e

func identifier(title:String,key:String):
	var r:=S.row(field(title),4)
	var b:=S.btn(r,doc.item[key],"edit",host.rename_key.bind(key),"更改并同步相关引用","outline",S.SUB,35)
	b.name="rename_"+key
	b.clip_text=true
	b.alignment=HORIZONTAL_ALIGNMENT_LEFT
	b.icon_alignment=HORIZONTAL_ALIGNMENT_RIGHT
	b.add_theme_font_override("font",S.font(false,true))
	S.fill(b)
	field_nodes[key]=b
	S.btn(r,"","copy",host.copy_text.bind(doc.item[key]),"复制标识","quiet",S.SUB,29)

func phase_choice(optional:bool):
	var opts:={}
	if optional:opts[""]="能力结束" if doc.item.mode=="emit" else "从头开始"
	for p in doc.ability.phases:
		opts[p.id]=p.name+("  ·  阶段结束" if optional and doc.item.mode=="emit" else "")
	choice("生效阶段" if not optional else "关联阶段","phase",opts)

func choice(title:String,key:String,options:Dictionary,parent=null):
	var current:String=doc.item[key]
	var b:=S.btn(field(title,parent),options.get(current,current),"down",Callable(),"选择"+title,"outline",S.SUB,35)
	b.name="pick_"+key
	b.clip_text=true
	b.alignment=HORIZONTAL_ALIGNMENT_LEFT
	b.icon_alignment=HORIZONTAL_ALIGNMENT_RIGHT
	b.pressed.connect(func():host.choices(b,options,set_choice.bind(key),current))
	if options.is_empty():b.disabled=true
	field_nodes[key]=b

func set_choice(value:String,key:String):
	doc.change(key,value)
	host.refresh()

func edit(key:String,value):
	doc.change(key,value,true)
	host.queue_edit()

func number_field(parent:Container,title:String,key:String,suffix:String,step:float,scale:=1.0):
	var g:=field(title,parent)
	var row:=S.row(S.panel(g,S.BG,5,1,6,S.EDGE),1)
	var initial:float=doc.item[key]*scale
	var e:=S.entry(row,S.dec(initial,6),"",true)
	e.name="input_"+key
	e.custom_minimum_size.y=32
	e.add_theme_stylebox_override("normal",S.box(S.CLEAR,4,S.CLEAR,4,2))
	e.add_theme_constant_override("minimum_character_width",1)
	field_nodes[key]=e
	if suffix!="":S.label(row,suffix,11,S.FAINT)
	var last:=[initial]
	var start:=[initial]
	e.focus_entered.connect(func():
		if not incomplete.has(key):start[0]=last[0])
	var compute:=func(value:String):
		var number:=value.strip_edges().replace("，",".").replace(",",".")
		if S.valid_number(number):
			incomplete.erase(key)
			last[0]=number.to_float()
			e.add_theme_color_override("font_color",S.INK)
			edit(key,last[0]/scale)
		else:
			incomplete[key]=e
			last[0]=start[0]
			edit(key,start[0]/scale)
			e.add_theme_color_override("font_color",S.RED)
	var change:=func(delta:float):
		var out:float=last[0]+delta
		if key!="value":out=maxf(1.0 if key=="stacks" else 0.0,out)
		if key=="chance":out=minf(scale,out)
		e.text=S.dec(out,6)
		compute.call(e.text)
	e.text_changed.connect(compute)
	e.text_submitted.connect(func(_t):e.release_focus())
	e.focus_exited.connect(func():
		if incomplete.has(key):return
		e.text=S.dec(last[0],6)
		e.add_theme_color_override("font_color",S.INK))
	e.gui_input.connect(func(ev):
		if ev is InputEventKey and ev.pressed and ev.keycode in [KEY_UP,KEY_DOWN]:
			change.call(step*(10 if ev.shift_pressed else 1)*(1 if ev.keycode==KEY_UP else -1))
			e.accept_event())
	e.tooltip_text="↑ ↓ 微调，按住 Shift 加速"
	var arrows:=S.col(row,0)
	for v in [1,-1]:
		var b:=S.btn(arrows,"","up" if v>0 else "down",change.bind(step*v),"微调","quiet",S.SUB,14)
		b.icon=S.ic("up" if v>0 else "down",S.FAINT,12)
		b.custom_minimum_size=Vector2(15,15)
		b.add_theme_stylebox_override("normal",S.box(S.CLEAR,3))
		b.add_theme_stylebox_override("hover",S.box(S.HOVER,3))
		b.add_theme_stylebox_override("pressed",S.box(S.LINE,3))
		b.focus_mode=Control.FOCUS_NONE
		b.process_mode=Node.PROCESS_MODE_INHERIT

func formula_field(title:String,key:String,optional:=false):
	var g:=field(title)
	var area:=TextEdit.new()
	area.name="input_"+key
	area.custom_minimum_size.y=64 if optional else 73
	area.wrap_mode=TextEdit.LINE_WRAPPING_BOUNDARY
	area.text=doc.item[key]
	area.placeholder_text="留空表示始终成立" if optional else "例如  attack * 1.2 + 8"
	area.add_theme_font_override("font",S.font(false,true))
	area.add_theme_font_size_override("font_size",15)
	area.add_theme_color_override("font_color",S.INK)
	S.highlight(area,doc.variables().keys(),Formula.FUNCTIONS.keys())
	g.add_child(area)
	field_nodes[key]=area
	var bar:=S.row(g,4)
	var result:=S.cut(S.label(bar,"",13,S.ACCENT,true))
	var help:=S.btn(bar,"插入","plus",Callable(),"选择变量和函数","tint",S.ACCENT,26)
	var expand:=S.btn(bar,"","expand",Callable(),"打开公式编辑器","quiet",S.SUB,26)
	var update:=func():
		var empty:=area.text.strip_edges().is_empty()
		var evaluation:=Formula.evaluate(area.text,doc.variables())
		if optional and empty:result.text="始终成立"
		elif not evaluation.ok:result.text=evaluation.error
		elif optional:result.text="当前满足" if evaluation.value!=0 else "当前不满足"
		else:result.text="当前结果   "+S.dec(evaluation.value,5)
		result.add_theme_color_override("font_color",S.ACCENT if evaluation.ok or (empty and optional) else S.RED)
		result.tooltip_text=result.text
		result.mouse_filter=Control.MOUSE_FILTER_PASS
	area.text_changed.connect(func():edit(key,area.text);update.call())
	help.pressed.connect(func():host.formula_insert(help,area))
	expand.pressed.connect(func():host.formula_dialog(key))
	update.call()

func update_alert():
	if not is_instance_valid(alert):return
	alert.visible=false
	for issue in doc.issues:
		if issue.ability==doc.ability.get("id","") and issue.section==doc.section and issue.index==doc.index:
			alert.text=issue.message
			alert.add_theme_color_override("font_color",S.RED if issue.severity=="error" else S.GOLD)
			alert.visible=true
			return
