@tool
extends RefCounted
const S=preload("../skin.gd")
const Lib=preload("res://addons/ef_world/runtime/library.gd")
const F=preload("inspector.gd")
const MODES:={"choice":"等待选择","waiting":"等待中","external":"等待回执","finished":"已结束","error":"执行中断","idle":"待机"}
var host
var active:=false
var running:=false
var stack:=[]
var start:=""
var ticker:Label
var marker:={}
var sample_event:=""
var sample_input:={}
var debug_context:={}
var show_facts:=true

func begin(id:String):
	stack.clear()
	start=id
	running=false
	active=false
	var data:=Lib.expand(host.doc.data)
	if data.is_empty() or not host.doc.objects.has(id):return
	host.sim.configure(data)
	host.sim.set_context(debug_context)
	host.sim.begin_run()
	host.sim.enter(id)
	active=true
	host.doc.selected=host.sim.current
	host.graph.queue_redraw()

func focus_node():
	if active:
		var id:String=host.sim.current
		if not host.doc.board.pos.has(id):
			for sheet in host.doc.data.boards:
				if sheet.pos.has(id):
					host.doc.board_id=sheet.id
					host.doc.board=sheet
					break
		host.doc.selected=id
		host.graph.reveal(id)

func sync():
	focus_node()
	host.side_scroll.scroll_vertical=0
	host.refresh()

func act(op:Callable):
	running=false
	stack.append(host.sim.snapshot())
	if stack.size()>60:stack.pop_front()
	op.call()
	sync()

func undo():
	if stack.is_empty():return
	running=false
	host.sim.restore(stack.pop_back())
	sync()

func replay():
	begin(start)
	sync()

func update(delta):
	var id:String=host.sim.current
	host.sim.tick(delta)
	if id!=host.sim.current or host.sim.status in ["error","finished"]:
		running=false
		sync()
	elif is_instance_valid(ticker):ticker.text=timer_text()

func timer_text()->String:
	var clock=host.sim.clock
	if not clock.timers.has(host.sim.current):return ""
	var remaining:float=clock.timers[host.sim.current].remaining
	var reasons:Array=clock.reasons(host.sim.current)
	return ("%.2f 秒"%remaining)+(" · "+", ".join(reasons) if not reasons.is_empty() else "")

func toggle_running():
	running=not running
	if running:stack.append(host.sim.snapshot())
	host.panel()

func receipt_controls(box:VBoxContainer,node:Dictionary):
	var request_id:int=host.sim.pending.request_id
	var timeout:float=node.get("timeout_seconds",0.0)
	S.line(box)
	S.note(box,Lib.handler_id(node),S.ACCENT,14)
	var limit:="不限时" if timeout==0 else F.display(timeout)+" 秒后超时"
	S.note(box,limit+"。试演仅模拟回执，不调用游戏处理器。",S.SUB,12)
	var top:=S.row(box,6)
	var bottom:=S.row(box,6)
	S.fill(S.btn(top,"模拟成功","check",respond.bind(request_id,true,"成功"),"继续流程","primary")).name="ReceiptSuccess"
	S.fill(S.btn(top,"模拟失败","cross",respond.bind(request_id,false,"失败"),"进入失败分支","tint",S.RED)).name="ReceiptFailure"
	S.fill(S.btn(bottom,"模拟取消","back",respond.bind(request_id,false,"取消"),"进入失败分支","outline")).name="ReceiptCancel"
	var expire:=S.btn(bottom,"模拟超时","clock",respond.bind(request_id,false,"超时"),"立即进入失败分支" if timeout>0 else "当前节点不限时","outline")
	S.fill(expire)
	expire.name="ReceiptTimeout"
	expire.disabled=timeout==0

func respond(request_id:int,success:bool,result:String):
	var game=host.sim
	if game.status!="external" or game.pending.get("request_id")!=request_id:return
	act(game.ack.bind(success,request_id))
	host.notify("已模拟"+result+(" · 继续流程" if success else " · 进入失败分支"),S.ACCENT if success else S.GOLD)

func render(p:VBoxContainer):
	ticker=null
	var game=host.sim
	var header:=S.row(p)
	S.label(header,"剧情试演",17,S.INK,true)
	S.gap(header)
	S.btn(header,"返回编辑","back",host.switch.bind(0),"保留试演现场","ink")
	if not active:
		S.note(p,"尚未开始或内容已修改，请重新试演。")
		S.btn(p,"开始试演","play",host.play.bind(""),"","primary")
		return
	var o:Dictionary=game.nodes.get(game.current,{})
	var row:=S.row(p,4)
	S.chip(row,MODES.get(game.status,game.status),S.GOLD if game.status!="error" else S.RED)
	S.gap(row)
	S.btn(row,"","undo",undo,"后退一步").disabled=stack.is_empty()
	S.btn(row,"","repeat",replay,"重新开始")
	S.btn(row,"","target",focus_node,"定位执行节点")
	var box:=S.col(S.panel(p,S.CARD,12,11,8,S.LINE),8)
	S.note(box,o.get("name","未找到节点"),S.INK,17)
	if o.get("actor","")!="":S.note(box,host.catalogs.actor.get(o.actor,o.actor),S.LILAC)
	if o.get("text","")!="":S.note(box,o.text,S.INK,14)
	if game.status=="choice":
		for i in game.choices.size():
			var e:Dictionary=game.choices[i]
			var option:=S.btn(box,e.get("label","") if e.get("label","")!="" else game.nodes.get(e.to,{}).get("name","目标已移除"),"next",act.bind(game.choose.bind(i)),"","tint")
			option.clip_text=true
			option.tooltip_text=option.text
	elif game.status in ["waiting","external"]:
		match o.kind:
			"演出","对话":
				if game.status=="external":receipt_controls(box,o)
				else:S.btn(box,"继续","next",act.bind(game.ack),"","primary")
			"计时":
				ticker=S.note(box,timer_text(),S.GOLD,17)
				var controls:=S.row(box,4)
				S.btn(controls,"暂停" if running else "播放","pause" if running else "play",toggle_running,"","tint")
				for sec in [1,10]:S.btn(controls,"+%ds"%sec,"",act.bind(game.tick.bind(float(sec))),"快进","outline")
			"事件":
				S.note(box,host.describe(o)+"   ·   还需 %d 次"%game.remaining_events(),S.GOLD)
				var event:String=o.get("event","story.signal")
				var filter:Dictionary=o.get("filter",{})
				if not filter.is_empty():S.note(box,JSON.stringify(filter),S.SUB,12)
				var caption:String=Lib.EVENTS.get(event,event)
				S.btn(box,"模拟 · "+caption,"event",act.bind(game.fire.bind(event,filter)),"试演发送匹配参数","primary").clip_text=true
				if event=="run.success":S.btn(box,"模拟撤离失败","cross",act.bind(game.end_run.bind(false)),"","ink",S.RED)
			"条件":S.btn(box,"重新判断","repeat",act.bind(game.recheck),"","tint")
	elif game.status=="finished":
		S.btn(box,"新一趟 · 保留归档","repeat",act.bind(func():game.begin_run();game.enter(start)),"保留存档事实和已领取奖励","tint")
	elif game.status=="error":
		S.note(box,str(game.history.back()),S.RED)
		S.btn(box,"返回节点修正","edit",func():host.switch(0);host.select(game.current),"","outline")
	var actions:=S.row(p,5)
	S.btn(actions,"发事件","event",inject,"提前调查或任意输入","outline")
	S.btn(actions,"上下文","inspect",context,"调整角色、动态状态绑定","outline")
	S.btn(actions,"存点","save",store_marker,"记录当前试演快照","tint")
	if not marker.is_empty():S.btn(p,"恢复试演快照","undo",load_marker,"仅当前会话","tint")
	if not game.unknowns.is_empty():
		for item in game.unknowns:S.note(p,"%s · %s"%[item.key,item.reason],S.GOLD)
	S.line(p)
	S.btn(p,"世界状态和背包","down" if show_facts else "right",func():show_facts=not show_facts;host.panel(),"","ink",S.SUB)
	if show_facts:
		for id in game.states:
			var state:Dictionary=game.nodes[id]
			var fact:=S.row(p,4)
			S.cut(S.label(fact,state.name,13,S.SUB))
			var b:=S.btn(fact,F.display(game.states[id]),"edit",edit_state.bind(id),"手动设值，仅影响试演","tint",S.SKY,26)
			b.clip_text=true
			b.custom_minimum_size.x=85
		for item in game.items:S.note(p,host.catalogs.item.get(item,item)+"   × "+str(game.items[item]),S.GOLD)
	S.line(p)
	S.label(p,"执行记录",14,S.INK,true)
	for i in range(game.history.size()-1,maxi(-1,game.history.size()-61),-1):
		S.note(p,str(i+1).pad_zeros(2)+"   "+str(game.history[i]),S.ACCENT if i==game.history.size()-1 else S.SUB,12)

func store_marker():
	marker={"stamp":host.doc.stamp,"snap":host.sim.snapshot(),"start":start}
	host.panel()
	host.notify("已记录当前试演位置")

func load_marker():
	if marker.stamp!=host.doc.stamp:host.notify("内容已改变，无法应用旧快照",S.GOLD);return
	start=marker.start
	act(func():host.sim.restore(marker.snap))

func edit_state(id:String):
	host.ask_text("试演设值 · "+host.sim.nodes[id].name,F.display(host.sim.states[id]),func(text):act(func():
		if not host.sim.preview_state(id,F.parse_value(text)):host.notify("无法应用该试演值，请检查类型和时机",S.GOLD)))

func inject():
	var event:=LineEdit.new()
	var args:=LineEdit.new()
	host.ui.show("模拟游戏事件","event",490,350,"发送事件",func():
		var values=F.parse_value(args.text)
		if event.text.strip_edges()=="" or not values is Dictionary:host.ui.fail("请输入信号名和 JSON 参数对象");return
		sample_event=event.text.strip_edges()
		sample_input=values
		host.ui.close()
		act(host.sim.fire.bind(sample_event,sample_input)))
	var body=host.ui.body
	S.label(body,"信号名",13,S.SUB)
	S.add(body,event,true)
	event.text=sample_event
	var b:=S.btn(body,"从内容库选取事件","search",Callable(),"","tint")
	b.pressed.connect(func():
		var opts:={}
		for node in host.doc.objects.values():
			if node.kind=="事件":opts[node.id]=node.name+" · "+node.event
		host.ui.choices(b,opts,func(id):
			var node:Dictionary=host.doc.objects[id]
			event.text=node.event
			args.text=JSON.stringify(node.get("filter",{})),"",true))
	S.label(body,"事件参数 · JSON",13,S.SUB)
	S.add(body,args,true)
	args.text=JSON.stringify(sample_input)

func context():
	var text:=TextEdit.new()
	host.ui.show("试演上下文","inspect",495,370,"应用",func():
		var values=F.parse_value(text.text)
		if not values is Dictionary:host.ui.fail("请填写 JSON 对象");return
		debug_context=values
		host.ui.close()
		act(host.sim.set_context.bind(values)))
	S.note(host.ui.body,"例如 {\"player\":\"p1\", \"target\":\"archive\"}，动态引用 $target 将读取该 ID。")
	text.custom_minimum_size.y=150
	text.text=JSON.stringify(debug_context,"  ")
	S.add(host.ui.body,text,true)
