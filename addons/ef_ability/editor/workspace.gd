@tool
extends RefCounted
const S=preload("skin.gd")
const D=preload("document.gd")
const Row=preload("record.gd")
const Graph=preload("chain_graph.gd")
const Timeline=preload("timeline.gd")
const Formula=preload("res://addons/ef_ability/runtime/formula.gd")
const NAMES=["阶段与效果","属性与公式","标签与事件","连锁关系","消耗与冷却","表现通知"]
const SHORT_NAMES=["阶段","属性","标签","连锁","消耗","表现"]
const ICONS=["phase","formula","tag","chain","clock","effect"]
const COLORS={"damage":S.ORANGE,"heal":S.GREEN,"multiply":S.SKY,"tag":S.LILAC,"event":S.GOLD}
var host
var doc:D
var pane:VBoxContainer
var scroll:ScrollContainer
var content:VBoxContainer
var timeline
var graph
var play_button:Button
var play_time:Label
var playing:=false
var cursor:=-1.
var compact:=false
var folded:Dictionary={}
var row_nodes:Dictionary={}
var last_tab:=-1
var last_id:=""
var vars:Dictionary

func _init(owner):
	host=owner
	doc=host.doc

func render(reset:=false):
	var a:=doc.ability
	var same:bool=last_tab==doc.tab and last_id==a.get("id","")
	var pos:=scroll.scroll_vertical if same and is_instance_valid(scroll) else 0
	if not same:
		cursor=-1.
		playing=false
	last_tab=doc.tab
	last_id=a.get("id","")
	compact=host.mid_width()<680
	vars=doc.variables()
	if reset and doc.section=="effects":folded.erase(a.id+"/"+doc.item.phase)
	var old_graph=graph if same and is_instance_valid(graph) else null
	if old_graph:old_graph.get_parent().remove_child(old_graph)
	S.clear(pane)
	row_nodes.clear()
	timeline=null
	graph=null
	if a.is_empty():
		S.gap(pane)
		var empty:=S.col(S.panel(pane,S.BG,28,24),14)
		S.icon(empty,"brand",S.ACCENT,38)
		var title:=S.label(empty,"创建第一个能力",20,S.INK,true)
		title.horizontal_alignment=HORIZONTAL_ALIGNMENT_CENTER
		title=S.note(empty,"从空白定义、已有模板或标准 JSON 能力库开始。")
		title.horizontal_alignment=HORIZONTAL_ALIGNMENT_CENTER
		var bar:=S.row(empty)
		bar.alignment=BoxContainer.ALIGNMENT_CENTER
		S.btn(bar,"新建能力","plus",host.new_ability,"Ctrl + N","primary")
		S.btn(bar,"导入能力库","upload",host.import_catalog,"","outline")
		S.gap(pane)
		return
	_header(a)
	scroll=S.scroll(pane)
	var margin:=S.panel(scroll,S.BG,13 if compact else 20,14)
	margin.size_flags_vertical=Control.SIZE_EXPAND_FILL
	S.fill(margin)
	content=S.col(margin,10)
	match doc.tab:
		0:_flow(a)
		1:_values(a)
		2:_signals(a)
		3:_relations(a,old_graph)
		4:_costs(a)
		5:_cues(a)
	S.gap(content,1,8)
	if pos>0:scroll.set_deferred("scroll_vertical",pos)
	if reset:
		var id:=doc.section+str(doc.index)
		if row_nodes.has(id):_focus_later(scroll,row_nodes[id])

func _focus_later(view:ScrollContainer,node:Control):
	await host.get_tree().process_frame
	await host.get_tree().process_frame
	if is_instance_valid(view) and view.is_inside_tree() and is_instance_valid(node) and node.is_inside_tree():
		view.ensure_control_visible(node)

func _header(a:Dictionary):
	var top:=S.panel(pane,S.BG,14 if compact else 20,13)
	var line:=S.row(top,11)
	var tint:=S.tint(a)
	if not host._back.is_empty():S.btn(line,"","back",host.go_back,"返回上一个能力   Alt + ←")
	var badge:=S.panel(line,Color(tint,.11),10,10,11,Color(tint,.26))
	badge.size_flags_vertical=Control.SIZE_SHRINK_CENTER
	S.icon(badge,S.glyph(a),tint,26)
	var info:=S.col(line,1)
	S.fill(info)
	var namebar:=S.row(info,9)
	var title:=S.label(namebar,a.name if a.name!="" else "未命名",18 if compact else 21,S.INK,true)
	title.text_overrun_behavior=TextServer.OVERRUN_TRIM_ELLIPSIS
	title.clip_text=true
	title.size_flags_horizontal=Control.SIZE_EXPAND_FILL
	title.tooltip_text=a.name+"\n"+a.description
	title.mouse_filter=Control.MOUSE_FILTER_PASS
	if not compact and a.category.length()<=9:S.chip(namebar,a.category,tint)
	S.cut(S.label(info,a.id,13,S.FAINT,false,true))
	if not compact:
		S.btn(line,"","star",host.favorite.bind(a.id),"取消收藏" if a.id in host.favorites else "收藏能力","ink",S.GOLD if a.id in host.favorites else S.FAINT)
	S.btn(line,"信息" if not compact else "","edit",host.pick.bind("base",-1),"编辑名称、分类、说明与 ID","outline")
	S.btn(line,"","more",host.ability_menu,"能力操作")
	var tabs:=S.row(S.panel(pane,S.BG,13 if compact else 20,0),2)
	for i in NAMES.size():
		var group:=S.col(tabs,4)
		group.size_flags_horizontal=Control.SIZE_EXPAND_FILL
		var b:=S.btn(group,SHORT_NAMES[i] if compact else NAMES[i],"" if compact else ICONS[i],host.switch_tab.bind(i),NAMES[i]+"   Alt + "+str(i+1),"ink",S.ACCENT if i==doc.tab else S.SUB,30)
		b.name="tab_"+str(i)
		if compact:b.add_theme_font_size_override("font_size",12)
		if i==doc.tab:b.add_theme_font_override("font",S.font(true))
		S.center_contents(b)
		var active:=S.line(group,false,S.ACCENT if i==doc.tab else S.CLEAR)
		active.custom_minimum_size.y=2
	S.line(pane)

func _title(text:String,count:int,key:String,icon:String,fn:Callable,parent=null)->HBoxContainer:
	var head:=S.row(parent if parent!=null else content,7)
	S.label(head,text,15,S.INK,true)
	if count>=0:S.label(head,str(count),13,S.FAINT,false,true)
	S.gap(head)
	if key!="":
		var plus:=S.btn(head,key,icon,fn,"","ink",S.ACCENT,29)
		plus.name="add_"+text
	return head

func _flow(a:Dictionary):
	var block:=S.col(S.panel(content,S.PANE,12,9,10,S.EDGE),4)
	var t:=S.row(block,6)
	S.label(t,"时间轴",14,S.INK,true)
	play_time=S.label(t,"",13,S.SUB,false,true)
	S.gap(t)
	if not compact:S.label(t,"拖动分界调整时长",12,S.FAINT)
	S.btn(t,"","repeat",rewind,"回到起点","quiet",S.SUB,25)
	play_button=S.btn(t,"","play",toggle,"播放时间轴   Space","tint",S.ACCENT,27)
	timeline=Timeline.new()
	timeline.name="Timeline"
	block.add_child(timeline)
	timeline.configure(a,doc.section,doc.index)
	timeline.picked.connect(host.pick)
	timeline.retimed.connect(host.retime)
	timeline.scrubbed.connect(scrub)
	_update_clock()
	var actions:=_title("阶段编排",a.phases.size(),"新增阶段","plus",host.add_row.bind("phases"))
	S.btn(actions,"添加效果","effect",host.add_row.bind("effects"),"在选中的阶段添加效果","outline",S.ACCENT,29)
	var grouped:={}
	for i in a.effects.size():
		var id:String=a.effects[i].phase
		if not grouped.has(id):grouped[id]=[]
		grouped[id].append(i)
	var position:=0.
	for i in a.phases.size():
		var p:Dictionary=a.phases[i]
		var tone:Color=S.STAGE[i%S.STAGE.size()]
		var parent:=S.col(content,5)
		var row:=_card(parent,"phases",i,tone)
		var key:String=a.id+"/"+p.id
		var count:int=grouped.get(p.id,[]).size()
		var closed:=folded.has(key) and count>0
		if count:
			S.btn(row,"","right" if closed else "down",fold.bind(key),"展开或收起效果","quiet",S.SUB,22)
		else:S.gap(row,22,1)
		S.label(row,"%02d" % [i+1],13,tone,true,true)
		var title:=S.cut(S.label(row,p.name,14,S.INK,true))
		if p.condition!="":S.icon(row,"formula",S.GOLD,15).tooltip_text=p.condition
		if not compact:S.label(row,S.dec(position)+" s 起",12,S.FAINT)
		S.chip(row,S.dec(p.duration)+" s",tone,"clock")
		S.btn(row,"","plus",host.add_row.bind("effects",p.id),"在「%s」添加效果"%p.name,"quiet",S.ACCENT,24)
		if not closed:
			for j in grouped.get(p.id,[]):_effect_row(parent,j,true,tone)
		position+=maxf(0,p.duration)
		grouped.erase(p.id)
	for unknown in grouped.values():
		for j in unknown:_effect_row(content,j,false,S.RED)
	if a.phases.is_empty():_empty("暂无阶段。先添加一个执行阶段，再安排效果。")

func _card(parent:Node,s:String,i:int,tint:Color)->HBoxContainer:
	var card:=Row.new()
	card.name=s+"_"+str(i)
	parent.add_child(card)
	card.setup(host,s,i,tint)
	row_nodes[s+str(i)]=card
	card.tooltip_text="点击编辑 · 可拖动排序"+("或移入其他阶段" if s=="effects" else "")
	var row:=S.row(card,7)
	S.icon(row,"drag",S.FAINT,14)
	for issue in doc.issues:
		if issue.ability==doc.ability.id and issue.section==s and issue.index==i:
			S.icon(row,"warn",S.RED if issue.severity=="error" else S.GOLD,16)
			card.tooltip_text=issue.message
			break
	return row

func _effect_row(parent:Node,i:int,nested:bool,tint:Color):
	var fx:Dictionary=doc.ability.effects[i]
	var holder:Node=parent
	if nested:
		var line:=S.row(parent,10)
		S.gap(line,10,1)
		S.line(line,true,Color(tint,.4))
		holder=S.col(line,0)
		S.fill(holder)
	var tone:Color=COLORS.get(fx.type,S.ACCENT)
	var row:=_card(holder,"effects",i,tone)
	S.icon(row,{"damage":"bolt","heal":"heal","event":"event","tag":"tag"}.get(fx.type,"effect"),tone,17)
	var detail:=S.col(row,2)
	S.fill(detail)
	var info:=S.row(detail,6)
	S.cut(S.label(info,fx.name,14,S.INK,true))
	var line0:String=fx.formula
	if nested:
		line0=D.TARGETS[fx.target]+"  ·  "+fx.key
		if fx.interval>0:line0+="  ·  每 "+S.dec(fx.interval)+" 秒"
	else:line0=fx.formula if fx.formula!="" else fx.key
	S.cut(S.label(detail,line0,12,S.SUB,false,not nested))
	if not compact and nested:S.chip(row,D.TYPES[fx.type],tone)
	var result:=Formula.evaluate(fx.formula,vars)
	if result.ok:
		var out:=S.dec(result.value,3)
		if out.length()>12:out=out.left(11)+"…"
		S.label(row,("= " if not nested else "")+out,15,tone,true,true)
	elif fx.formula!="":S.icon(row,"warn",S.RED)
	S.icon(row,"right",S.FAINT,14)

func _values(a:Dictionary):
	_title("属性",a.attributes.size(),"添加属性","plus",host.add_row.bind("attributes"))
	for i in a.attributes.size():
		var attr:Dictionary=a.attributes[i]
		var row:=_card(content,"attributes",i,S.ACCENT)
		S.icon(row,"inspect",S.ACCENT)
		S.cut(S.label(row,attr.name,14,S.INK,true))
		S.cut(S.label(row,attr.key,14,S.SKY,false,true))
		S.label(row,S.dec(attr.value,5).left(15),15,S.ACCENT,true,true)
		S.icon(row,"right",S.FAINT,14)
	if a.attributes.is_empty():_empty("属性是公式可引用的数值变量。例如 attack 代表攻击力。")
	S.gap(content,1,5)
	_title("效果公式",a.effects.size(),"添加效果","plus",host.add_row.bind("effects"))
	for i in a.effects.size():_effect_row(content,i,false,S.LILAC)
	if a.effects.is_empty():_empty("添加效果后可编辑数值公式，结果随上方属性实时变化。")
	S.note(content,"数值按当前默认值计算。点击公式行可修改表达式，试算时可临时覆盖属性。",S.FAINT,12)

func _signals(a:Dictionary):
	var tags:=_title("标签规则",a.tags.size(),"添加标签","plus",host.add_row.bind("tags"))
	S.btn(tags,"标签字典","library",host.open_dictionary,"项目共享标签与引用","outline",S.ACCENT,29).name="TagDictionary"
	for i in a.tags.size():
		var t:Dictionary=a.tags[i]
		var tint:Color={"owned":S.SKY,"grant":S.LILAC}.get(t.mode,S.ACCENT if t.mode.ends_with("require") else S.RED)
		var row:=_card(content,"tags",i,tint)
		S.icon(row,"tag",tint)
		S.cut(S.label(row,t.key,14,S.INK,false,true))
		S.chip(row,D.TAG_MODES[t.mode],tint)
		S.icon(row,"right",S.FAINT,14)
	if a.tags.is_empty():_empty("使用层级标签标识能力，设定激活门槛或授予状态。")
	S.gap(content,1,5)
	_title("组合条件",a.queries.size(),"添加条件","plus",host.add_row.bind("queries"))
	for i in a.queries.size():
		var query:Dictionary=a.queries[i]
		var row:=_card(content,"queries",i,S.SKY)
		S.chip(row,D.Tags.SCOPES[query.scope],S.SKY)
		var col:=S.col(row,3)
		S.fill(col)
		S.cut(S.label(col,D.Tags.OPERATORS[query.op]+"  ·  "+D.Tags.MATCHES[query.match],13,S.INK,true))
		S.cut(S.label(col,", ".join(query.keys),13,S.SUB,false,true))
		S.icon(row,"right",S.FAINT)
	if a.queries.is_empty():_empty("可按持有者、来源或目标，组合任意、全部和排除条件。")
	S.gap(content,1,5)
	var actions:=_title("事件",a.events.size(),"监听","plus",host.add_row.bind("events","","listen"))
	S.btn(actions,"发出","plus",host.add_row.bind("events","","emit"),"添加发出事件","outline",S.ACCENT,28)
	for i in a.events.size():
		var ev:Dictionary=a.events[i]
		var out:bool=ev.mode=="emit"
		var tone:=S.GOLD if out else S.SKY
		var row:=_card(content,"events",i,tone)
		S.chip(row,D.EVENTS[ev.mode],tone)
		var desc:=S.col(row,1)
		S.fill(desc)
		S.cut(S.label(desc,ev.key,14,S.INK,false,true))
		var phase_text:String=doc.phase_name(ev.phase)+("结束" if out else "开始") if ev.phase!="" else ("能力结束" if out else "能力入口")
		S.cut(S.label(desc,phase_text+("  ·  "+ev.condition if ev.condition!="" else ""),12,S.SUB))
		if out:S.btn(row,"连锁","chain",host.add_chain.bind(ev.key),"从该事件添加连锁","ink",S.ACCENT,27)
	if a.events.is_empty():_empty("监听外部事件来激活能力，或在指定阶段结束时发出事件。")

func _costs(a:Dictionary):
	var bar:=_title("消耗与冷却",a.costs.size(),"属性","plus",host.add_row.bind("costs","","attribute"))
	S.btn(bar,"层数","plus",host.add_row.bind("costs","","stack"),"消耗指定状态的层数","ink",S.ACCENT,29)
	S.btn(bar,"冷却","plus",host.add_row.bind("costs","","cooldown"),"共享冷却标签","outline",S.ACCENT,29)
	var order:=[""]
	for phase in a.phases:order.append(phase.id)
	for cost in a.costs:
		if cost.phase not in order:order.append(cost.phase)
	for key in order:
		var first:=true
		for i in a.costs.size():
			var cost:Dictionary=a.costs[i]
			if cost.phase!=key:continue
			if first:
				var head:=S.row(content)
				S.icon(head,"clock",S.FAINT,15)
				S.cut(S.label(head,"激活时" if key=="" else "进入阶段  ·  "+doc.phase_name(key),13,S.SUB,true))
				first=false
			var tone:Color={"attribute":S.SKY,"stack":S.ORANGE,"cooldown":S.LILAC}[cost.kind]
			var row:=_card(content,"costs",i,tone)
			S.chip(row,D.Rules.COSTS[cost.kind],tone)
			var detail:=S.col(row,3)
			S.fill(detail)
			S.cut(S.label(detail,cost.key,14,S.INK,true,true))
			var desc:String=cost.formula
			if cost.condition!="":desc+="   ·   当 "+cost.condition
			S.cut(S.label(detail,desc,13,S.SUB,false,true))
			var result:=Formula.evaluate(cost.formula,vars)
			if result.ok:
				var unit:String={"attribute":"","stack":" 层","cooldown":" 秒"}[cost.kind]
				S.label(row,S.dec(result.value).left(12)+unit,15,tone,true)
			else:S.icon(row,"warn",S.RED)
			S.icon(row,"right",S.FAINT)
	if a.costs.is_empty():_empty("添加属性消耗、状态层数或共享冷却。可选择激活时或进入具体阶段时结算。")
	else:S.note(content,"在试算中调整初始余额、层数和剩余冷却，查看每次提交的结果。",S.FAINT)

func _cues(a:Dictionary):
	_title("表现通知",a.cues.size(),"添加表现","plus",host.add_row.bind("cues"))
	for i in a.cues.size():
		var cue:Dictionary=a.cues[i]
		var tone:Color={"vfx":S.LILAC,"animation":S.SKY,"camera":S.ORANGE,"audio":S.GOLD}.get(cue.channel,S.ACCENT)
		var row:=_card(content,"cues",i,tone)
		S.chip(row,D.Rules.CHANNELS[cue.channel],tone)
		var detail:=S.col(row,4)
		S.fill(detail)
		S.cut(S.label(detail,cue.key,14,S.INK,true,true))
		var binding:String=D.Rules.TRIGGERS[cue.trigger]
		if cue.ref!="":binding+="  "+cue.ref
		S.cut(S.label(detail,binding+"   ·   "+cue.binding+"   ·   "+D.TARGETS[cue.target],13,S.SUB))
		if not compact and cue.delay>0:S.label(row,"延迟 "+S.dec(cue.delay)+" s",12,S.SUB)
		S.chip(row,"瞬发" if cue.duration==0 else S.dec(cue.duration)+" s",tone)
		S.icon(row,"right",S.FAINT)
	if a.cues.is_empty():_empty("选择阶段、效果或事件添加表现，向特效、动画、音效、镜头或界面发送通知。")
	else:
		var flow:=S.row(S.panel(content,S.PANE,12,12,8,S.EDGE))
		S.icon(flow,"event",S.ACCENT)
		S.cut(S.label(flow,"OnActive  →  WhileActive  →  Removed",13,S.ACCENT,false,true))
		S.btn(flow,"试算","play",host.simulate,"查看派发顺序","tint",S.ACCENT,28)

func _relations(a:Dictionary,existing):
	var bar:=_title("连锁图",-1,"","",Callable())
	graph=existing if existing else Graph.new()
	S.btn(bar,"","minus",graph.zoom_by.bind(.85),"缩小","quiet",S.SUB,26)
	S.btn(bar,"","plus",graph.zoom_by.bind(1.18),"放大","quiet",S.SUB,26)
	S.btn(bar,"","expand",graph.fit,"适应画布","quiet",S.SUB,26)
	S.btn(bar,"新建连锁","plus",host.add_chain,"","tint")
	var layer:=S.panel(content,S.PANE,0,0,8,S.EDGE)
	layer.custom_minimum_size.y=clampf(pane.size.y*.47,260,520)
	layer.size_flags_vertical=Control.SIZE_EXPAND_FILL
	layer.add_child(graph)
	graph.configure(doc.catalog,a.id,doc.index if doc.section=="chains" else -1)
	if not existing:
		graph.open_ability.connect(host.open_node)
		graph.open_source_chain.connect(host.open_source_chain)
		graph.select_chain.connect(func(i):host.pick("chains",i))
		graph.add_chain.connect(host.add_chain)
	_title("触发规则",a.chains.size(),"","",Callable())
	for i in a.chains.size():
		var c:Dictionary=a.chains[i]
		var target:=doc.find_ability(c.to)
		var row:=_card(content,"chains",i,S.LILAC)
		var info:=S.col(row,2)
		S.fill(info)
		S.cut(S.label(info,c.event+"  →  "+target.get("name",c.to),14,S.INK,true))
		S.cut(S.label(info,("始终" if c.condition.is_empty() else c.condition)+"  ·  延迟 "+S.dec(c.delay)+" 秒",12,S.SUB))
		S.chip(row,S.dec(c.chance*100)+"%",S.LILAC)
		if not target.is_empty():S.btn(row,"","next",host.open_node.bind(c.to),"打开目标","quiet",S.SUB,26)
	if a.chains.is_empty():_empty("点击新建连锁，选择事件触发的目标能力。")

func _empty(text:String):
	S.note(S.panel(content,S.PANE,16,16,8,S.EDGE),text,S.FAINT)

func fold(key:String):
	if folded.has(key):folded.erase(key)
	else:folded[key]=true
	render()

func scrub(t:float):
	playing=false
	cursor=t
	_update_clock()

func rewind():
	scrub(0)

func toggle():
	if not is_instance_valid(timeline):return
	if cursor<0 or cursor>=timeline.span():cursor=0
	playing=not playing
	_update_clock()

func tick(dt:float):
	if not playing or not is_instance_valid(timeline):return
	cursor+=dt
	if cursor>=timeline.span():
		cursor=timeline.span()
		playing=false
	_update_clock()

func _update_clock():
	if not is_instance_valid(timeline):return
	cursor=minf(cursor,timeline.span())
	timeline.set_playhead(cursor)
	play_time.text="%.2f / %.2f s"%[maxf(cursor,0.),timeline.span()]
	play_button.icon=S.ic("pause" if playing else "play",S.ACCENT,15)
