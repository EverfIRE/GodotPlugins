@tool
extends RefCounted
const S=preload("../skin.gd")
const Lib=preload("res://addons/ef_world/runtime/library.gd")
const Board=preload("board.gd")
const Permissions=preload("res://addons/ef_world/runtime/permissions.gd")
const Access=preload("access_fields.gd")
const Life=preload("life_fields.gd")
const TimeFields=preload("timer_fields.gd")
const OPS:={"set":"设置状态","add":"增减数值","toggle":"切换开关","max":"取较大值","min":"取较小值","union":"合并清单","item":"发放或扣除物品","signal":"发送事件"}
const GROUPS:={"all":"全部满足 AND","any":"任意满足 OR","none":"全部不成立 NOT"}
const SOURCES:={"state":"世界状态","item":"物品数量","completed":"已执行节点","context":"上下文参数"}
var host
var expanded:={}

func render(parent:VBoxContainer,o:Dictionary):
	var row:=S.row(parent,3)
	S.chip(row,o.kind,Board.COLORS[o.kind],Board.GLYPHS[o.kind])
	if host.doc.board.entry==o.id:S.chip(row,"入口",S.ACCENT)
	S.gap(row)
	S.btn(row,"","star",host.toggle_star.bind(o.id),"收藏","ink",S.GOLD if o.id in host.stars else S.FAINT,28)
	var ops:=S.btn(row,"","more",Callable(),"实例、复制、入口与删除","quiet",S.SUB,28)
	ops.pressed.connect(host.object_menu.bind(ops))
	line(parent,o,"name","名称")
	if o.has("template"):
		var base:Dictionary=host.doc.objects.get(o.template,{})
		var b:=S.btn(parent,"继承自  "+base.get("name","模板丢失"),"link",host.select.bind(o.template),"打开模板","tint",S.SKY)
		b.clip_text=true
		var local:=host.doc.raw[o.id].keys() as Array
		for key in ["name","kind","id","template"]:local.erase(key)
		if not local.is_empty():
			var reset:=S.btn(parent,"还原覆盖（%d）"%local.size(),"undo",Callable(),"选择还原属性","quiet")
			reset.pressed.connect(func():host.ui.choices(reset,as_options(local),func(k):put(o,k,null)))
	else:
		var id_btn:=S.btn(parent,o.id,"copy",func():DisplayServer.clipboard_set(o.id);host.notify("已复制对象 ID"),"复制稳定 ID","quiet",S.FAINT,24)
		id_btn.clip_text=true
		id_btn.alignment=HORIZONTAL_ALIGNMENT_LEFT
	match o.kind:
		"状态":
			line(parent,o,"initial","初始值","false",true)
			pick(parent,o,"owner","归属",as_options(Lib.OWNERS),"世界")
			if o.get("owner","世界")!="世界":line(parent,o,"owner_key","主体标识","",false,"默认跟随上下文，可用 $target")
			pick(parent,o,"scope","作用域",as_options(Permissions.SCOPES),"全局")
			pick(parent,o,"scope_id","范围对象",{"":"未指定"}.merged(objects(false)),"")
			Life.render(host,parent,o)
			Access.render(host,parent,o)
		"事件":event_fields(parent,o)
		"计时":TimeFields.render(host,parent,o)
		"奖励":
			resource(parent,o,"item","奖励物品")
			line(parent,o,"amount","发放数量",1,true)
			line(parent,o,"reward_id","去重标识",o.id)
		"条件":
			condition_editor(parent,o,"condition")
			var policies:={"unknown":"进入未知分支","true":"视为成立","false":"视为不成立","wait":"等待重判"}
			pick(parent,o,"unknown_port","未知时",policies,"unknown")
			if fold(parent,o,"routes","按未知原因单独处理"):
				var routes:Dictionary=o.get("unknown_routes",{}).duplicate()
				var codes:={"unbound":"未绑定","missing":"目标缺失","denied":"权限不足","type":"类型不符"}
				for code in codes:
					option(label_row(parent,codes[code]),{"":"跟随默认"}.merged(policies),routes.get(code,""),func(v):
						if v=="":routes.erase(code)
						else:routes[code]=v
						put(o,"unknown_routes",routes))
		"对话","演出","选择":
			if o.kind=="对话":
				resource(parent,o,"actor","角色")
				if o.get("actor","")=="":line(parent,o,"speaker","显示名","旁白")
			text_field(parent,o,"text",{"对话":"角色台词","选择":"选择提示","演出":"演出说明"}[o.kind])
			if o.kind!="选择":
				if o.kind=="演出":line(parent,o,"cue","演出标识")
				flag(parent,o,"external","等待游戏系统回执",false).name="ExternalReceipt"
				if o.get("external",false):receipt_fields(parent,o)
		_:text_field(parent,o,"text","目标描述" if o.kind=="任务" else "内容说明")
	if o.kind!="状态":
		outgoing(parent,o)
		actions(parent,o)
	if fold(parent,o,"meta","地图、角色与标签",true):
		line(parent,o,"map","地图")
		if o.kind!="对话":resource(parent,o,"actor","关联角色")
		line(parent,o,"tags","标签",[],false,"多个标签用逗号分隔")
		if o.kind!="状态":pick(parent,o,"scope_id","所属对象",{"":"未指定"}.merged(objects(false)),"")
		if o.kind!="状态":
			resource(parent,o,"ability","关联能力")
			if o.get("ability","")!="":S.note(parent,"可由游戏监听节点元数据调用此能力。",S.FAINT,12)
	if o.kind!="状态" and not host.doc.board.pos.has(o.id):
		S.btn(parent,"引用到此画布","plus",host.reuse.bind(o.id,"ref"),"","tint")
	var footer:=S.row(parent)
	S.fill(S.btn(footer,"引用  "+str(host.doc.back[o.id].size()),"link",host.switch.bind(2),"查找关联","outline"))
	S.fill(S.btn(footer,"原始字段","edit",raw.bind(o),"高级数据编辑","outline"))
	S.gap(parent,1,8)

func objects(only_states:bool)->Dictionary:
	var opts:={}
	for obj in host.doc.objects.values():
		if only_states and obj.kind not in ["状态","线索"]:continue
		opts[obj.id]=obj.name+" · "+obj.get("scope",obj.kind)+"  "+obj.id.right(5)
	return opts

static func as_options(keys:Array)->Dictionary:
	var out:={}
	for key in keys:out[key]=key
	return out

func fold(p:Control,o:Dictionary,key:String,title:String,opened:=false)->bool:
	S.line(p)
	var k:String=o.id+"/"+key
	var show:bool=expanded.get(k,opened)
	var b:=S.btn(p,title,"down" if show else "right",func():expanded[k]=not show;host.panel(),"展开或收起","ink",S.SUB,26)
	b.alignment=HORIZONTAL_ALIGNMENT_LEFT
	return show

func put(o:Dictionary,k:String,v):
	if not host.doc.raw.has(o.id):return
	if v!=null and o.has(k) and typeof(v)==typeof(o[k]) and o[k]==v:return
	host.edit("修改 "+o.name,func():
		var r:Dictionary=host.doc.raw[o.id]
		if v==null:r.erase(k)
		else:r[k]=v
		if k=="scope" and r.get("access","")=="" and not r.has("access_snapshot"):r.access_version=0)

func label_row(p:Control,title:String)->HBoxContainer:
	var row:=S.row(p,6)
	var l:=S.label(row,title,13,S.SUB)
	l.custom_minimum_size.x=67
	return row

func option(p:Control,opts:Dictionary,current:String,callback:Callable,placeholder:="选择…")->Button:
	var label:String=opts.get(current,current)
	var b:=S.btn(p,placeholder if label=="" else label,"down",Callable(),current,"outline")
	b.alignment=HORIZONTAL_ALIGNMENT_LEFT
	b.clip_text=true
	S.fill(b)
	b.pressed.connect(func():host.ui.choices(b,opts,callback,current,opts.size()>7))
	return b

func pick(p:Control,o:Dictionary,k:String,title:String,opts:Dictionary,default_value:=""):
	option(label_row(p,title),opts,o.get(k,default_value),func(v):put(o,k,v))

func resource(p:Control,o:Dictionary,k:String,title:String):
	var row:=label_row(p,title)
	var curr:String=o.get(k,"")
	option(row,{"":"无"}.merged(host.catalogs[k]),curr,func(key):put(o,k,key))
	if curr!="":S.btn(row,"","next",host.jump.bind(k,curr),"跳转到来源工坊","tint",S.ACCENT,28)

func flag(p:Control,o:Dictionary,k:String,title:String,default_value:=true)->CheckBox:
	var ck:=CheckBox.new()
	ck.text=title
	ck.button_pressed=o.get(k,default_value)
	ck.toggled.connect(func(v):put(o,k,v))
	S.add(p,ck)
	return ck

func receipt_fields(parent:Control,o:Dictionary):
	var box:=S.col(S.panel(parent,S.CARD,10,8,7,S.EDGE),6)
	var heading:=S.row(box)
	S.cut(S.label(heading,"处理器 ID",13,S.INK,true))
	var pick_id:=S.btn(heading,"选择已有","down",Callable(),"查看工程和剧情库中的处理器 ID","tint",S.ACCENT,26)
	pick_id.name="ReceiptChoices"
	pick_id.pressed.connect(pick_handler.bind(pick_id,o))
	var current:String=o.get("handler_id","")
	var id:=input(box,current,func(value):
		var custom:String=value.strip_edges()
		if custom!="" and not Lib.valid_handler_id(custom):
			host.notify(Lib.external_issue(o.merged({"handler_id":custom},true)),S.RED)
			host.panel.call_deferred()
			return
		put(o,"handler_id",custom),"输入自定义 ID，如 scene.intro")
	id.name="ReceiptID"
	id.tooltip_text="输入 1 至 128 个字母、汉字、数字或 . _ : / -，不要使用空格。"
	var issue:=Lib.external_issue(o)
	if not issue.is_empty():S.note(box,issue,S.RED,12)
	elif current.is_empty():
		var source:="演出标识" if o.get("cue","")!="" else "节点 ID"
		S.note(box,"未填处理器 ID，沿用%s「%s」。"%[source,Lib.handler_id(o)],S.GOLD,12)
	elif not host.handler_ids.is_empty() and not host.handler_ids.has(current):
		S.note(box,"工程清单中没有此 ID，请确认运行时会注册。",S.GOLD,12)
	var row:=label_row(box,"超时（秒）")
	var timeout:=input(row,display(o.get("timeout_seconds",0)),func(value):
		var seconds=0 if value.strip_edges().is_empty() else parse_value(value)
		var error:=Lib.external_issue(o.merged({"timeout_seconds":seconds},true))
		if not error.is_empty():
			host.notify(error,S.RED)
			host.panel.call_deferred()
			return
		put(o,"timeout_seconds",seconds),"0")
	timeout.name="ReceiptTimeoutSeconds"
	timeout.tooltip_text="允许小数，最长 86400 秒。"
	S.note(box,"0 表示不限时。失败、取消和超时都走失败分支。",S.SUB,12)

func pick_handler(anchor:Button,o:Dictionary):
	var choices:={}
	for id in host.handler_ids:
		if Lib.valid_handler_id(id):choices[id]="工程 · "+id
	for node in host.doc.objects.values():
		if node.kind not in ["对话","演出"]:continue
		if not node.get("external",false) and node.get("handler_id","")=="":continue
		var id:=Lib.handler_id(node)
		if Lib.valid_handler_id(id) and not choices.has(id):choices[id]="剧情库 · "+id
	if choices.is_empty():
		host.notify("暂无已有处理器，请直接输入自定义 ID。",S.GOLD)
		return
	host.ui.choices(anchor,choices,func(key):put(o,"handler_id",key),o.get("handler_id",""),true)

static func parse_value(txt:String):
	var s:=txt.strip_edges()
	if s=="":return ""
	if s=="true" or s=="false":return s=="true"
	if S.valid_number(s):return s.to_float()
	if s.left(1) in ["[","{","\""]:
		var parser:=JSON.new()
		if parser.parse(s)==OK:return parser.data
	return s

static func display(value)->String:
	if value is String:return value
	if value is float or value is int:return S.dec(float(value),6)
	return JSON.stringify(value)

func input(p:Control,value:String,apply:Callable,hint:="")->LineEdit:
	var field:=S.entry(p,value,hint)
	field.text_submitted.connect(func(_v):field.release_focus())
	field.focus_exited.connect(func():
		if field.is_inside_tree() and field.text!=value:apply.call(field.text))
	return field

func line(parent:Control,o:Dictionary,k:String,title:String,default_value="",typed:=false,hint:=""):
	var value=o.get(k,default_value)
	var row:=label_row(parent,title)
	var txt:String=", ".join(value) if k=="tags" else display(value)
	input(row,txt,func(raw_text):
		var v=parse_value(raw_text) if typed else raw_text.strip_edges()
		if k=="tags":
			v=[]
			for part in raw_text.replace("，",",").split(",",false):
				var word:=str(part).strip_edges()
				if word!="" and not word in v:v.append(word)
		if k in ["amount","count"] and (typeof(v) not in [TYPE_INT,TYPE_FLOAT] or int(v)!=v or v<1):
			host.notify("请填写正整数",S.RED)
			host.panel.call_deferred()
			return
		if k=="reward_id" and v=="":v=o.id
		put(o,k,v),hint)

func text_field(parent:Control,o:Dictionary,k:String,title:String):
	S.label(parent,title,13,S.SUB)
	var t:=TextEdit.new()
	t.text=o.get(k,"")
	t.placeholder_text="输入"+title+"…"
	t.wrap_mode=TextEdit.LINE_WRAPPING_BOUNDARY
	t.custom_minimum_size.y=88
	S.add(parent,t)
	t.focus_exited.connect(func():
		if t.is_inside_tree() and t.text!=o.get(k,""):put(o,k,t.text))

func event_fields(p:Control,o:Dictionary):
	var event:String=o.get("event","")
	var opts:=Lib.EVENTS.duplicate()
	opts["*"]="自定义信号…"
	option(label_row(p,"等待事件"),opts,event,func(key):
		if key=="*":host.ask_text("信号名称",event,func(v):change_event(o,v))
		else:change_event(o,key))
	var filter:Dictionary=o.get("filter",{}).duplicate(true)
	if event=="search.completed":
		var sites:Dictionary={"":"任何搜索点"}.merged(host.sites)
		option(label_row(p,"搜索点"),sites,filter.get("site_id",""),func(v):
			if v=="":filter.erase("site_id")
			else:filter.site_id=v
			put(o,"filter",filter))
	if event=="item.received":
		option(label_row(p,"目标物品"),{"":"任意物品"}.merged(host.catalogs.item),filter.get("item",""),func(v):
			if v=="":filter.erase("item")
			else:filter.item=v
			put(o,"filter",filter))
	line(p,o,"count","次数",1,true)
	flag(p,o,"retroactive","承认提前完成的行为")
	flag(p,o,"ambient","独立监听世界事件",false)
	if o.get("ambient",false):
		flag(p,o,"ambient_once","每份存档仅触发一次",false)
		S.note(p,"独立监听时触发下方动作，不沿流程连线跳转。",S.GOLD,12)
	if fold(p,o,"filter","事件参数 · "+str(filter.size())):
		for k in filter.keys():
			var row:=label_row(p,k)
			input(row,display(filter[k]),func(txt):filter[k]=parse_value(txt);put(o,"filter",filter))
			S.btn(row,"","cross",func():filter.erase(k);put(o,"filter",filter),"删除参数")
		S.btn(p,"添加等值匹配","plus",func():host.ask_text("参数名称","",func(k):filter[k]="";put(o,"filter",filter)),"","outline")

func change_event(o:Dictionary,key:String):
	if o.get("event","")==key:return
	var apply:=func():host.edit("切换事件",func():host.doc.raw[o.id].event=key;host.doc.raw[o.id].filter={})
	if o.get("filter",{}).is_empty():apply.call()
	else:host.ui.confirm("切换监听事件","新的信号可能使用不同的参数。切换后将清空原来的匹配条件。","切换并清空",apply)

func outgoing(parent:Control,o:Dictionary):
	if Lib.outputs(o).is_empty():return
	var edges:Array=host.doc.edges[o.id]
	var receipt:bool=o.kind in ["对话","演出"] and o.get("external",false)
	if receipt:
		var issue:=Lib.external_ports_issue(edges)
		if not issue.is_empty():S.note(parent,issue,S.RED,13)
	if not fold(parent,o,"out","后续流程   "+str(edges.size()),true):return
	for e in edges:
		var target:Dictionary=host.doc.objects.get(e.to,{})
		var row:=S.row(parent,4)
		var color:Color=Board.PORT_COLOR.get(e.port,S.ACCENT)
		S.label(row,"成功" if receipt and e.port=="next" else Lib.PORTS.get(e.port,e.port),12,color)
		var b:=S.btn(row,target.get("name","目标失效"),"next",host.select.bind(e.to),"前往目标","tint",color,28)
		S.fill(b)
		b.clip_text=true
		if e.port=="choice":
			S.btn(row,"","edit",func():host.ask_text("修改选项",e.label,func(txt):host.edit("修改选项",func():e.label=txt)),"修改选项文本","quiet",S.SUB,26)
		S.btn(row,"","cross",func():host.edit("移除连线",func():host.doc.data.links.erase(e)),"移除连线","ink",S.RED,26)
		if e.get("label","")!="":S.note(parent,e.label,S.SUB,12)
		if e.port=="choice":
			if e.has("condition"):
				if fold(parent,o,"gate/"+e.id,"选项出现条件",true):
					var root:Dictionary=e.condition.duplicate(true)
					if not root.has("children"):root={"op":"all","children":[root]}
					_group(parent,root,func():set_gate(e,root),0)
					S.btn(parent,"移除条件，始终显示","cross",set_gate.bind(e,{}),"","quiet",S.GOLD,26)
			else:
				S.btn(parent,"添加选项出现条件","filter",set_gate.bind(e,Lib.create("条件","").condition),"只在条件成立时显示此选项","quiet",S.SUB,25)
	if receipt:
		for port in Lib.outputs(o):
			if edges.any(func(e):return e.port==port):continue
			var label:="成功" if port=="next" else "失败"
			var connect_btn:=S.btn(parent,"连接"+label+"分支","link",Callable(),"选择已有目标","tint",Board.PORT_COLOR.get(port,S.ACCENT),29)
			connect_btn.name="ReceiptConnect"+port.capitalize()
			connect_btn.pressed.connect(host.pick_dest.bind(connect_btn,o.id,port))
	if edges.size()<Lib.outputs(o).size() or o.kind=="选择":
		var row:=S.row(parent,5)
		var create:=S.btn(row,"接新节点","plus",Callable(),"创建并连接","outline")
		create.pressed.connect(func():host.create_menu(create,o.id))
		if not receipt:
			var pick_btn:=S.btn(row,"连接已有","link",Callable(),"引用已存在对象","tint")
			pick_btn.pressed.connect(host.pick_dest.bind(pick_btn,o.id))

func set_gate(edge:Dictionary,condition:Dictionary):
	host.edit("修改选项出现条件",func():
		if condition.is_empty():edge.erase("condition")
		else:edge.condition=condition.duplicate(true))

func condition_editor(parent:Control,o:Dictionary,key:String):
	var root:Dictionary=o.get(key,{"op":"all","children":[]}).duplicate(true)
	var changed:=func():put(o,key,root)
	if not root.has("children"):
		root={"op":"all","children":[root]}
		changed=func():put(o,key,root)
	_group(parent,root,changed,0)

func _group(p:Control,c:Dictionary,changed:Callable,depth:int):
	var box:=S.col(S.panel(p,S.BG,7,7,7,S.LINE),6)
	option(box,GROUPS,c.get("op","all"),func(v):c.op=v;changed.call())
	for i in c.children.size():
		var term:Dictionary=c.children[i]
		var t:=S.row(box)
		S.cut(S.label(t,("条件组 " if term.has("children") else "条件 ")+str(i+1),12,S.FAINT))
		S.btn(t,"","trash",func():c.children.remove_at(i);changed.call(),"移除条件","ink",S.RED,24)
		if term.has("children"):_group(box,term,changed,depth+1)
		else:_term(box,term,changed)
	var row:=S.row(box,3)
	S.btn(row,"条件","plus",func():c.children.append({"key":"","op":"==","value":true});changed.call(),"添加条件","tint")
	if depth<3:S.btn(row,"组","plus",func():c.children.append({"op":"any","children":[]});changed.call(),"嵌套条件","tint",S.LILAC)

func _term(p:Control,t:Dictionary,changed:Callable):
	var src:String=t.get("source","state")
	option(p,SOURCES,src,func(v):t.source=v;t.key="";changed.call())
	var opts:=objects(true)
	if src=="item":opts=host.catalogs.item.duplicate()
	if src=="completed":opts=objects(false)
	opts["$"]="动态上下文…"
	if src=="context":input(p,t.get("key",""),func(v):t.key=v;changed.call(),"如 payload.kind")
	else:option(p,opts,t.get("key",""),func(v):
		if v=="$":host.ask_text("动态绑定 · 输入上下文键名","target",func(key):t.key="$"+key.trim_prefix("$");changed.call())
		else:t.key=v;changed.call(),"选择目标…")
	var row:=S.row(p,5)
	var op:=option(row,as_options(["==","!=",">",">=","<","<=","has"]),t.get("op","=="),func(v):t.op=v;changed.call())
	op.custom_minimum_size.x=64
	input(row,display(t.get("value",true)),func(v):t.value=parse_value(v);changed.call())
	var ck:=CheckBox.new()
	ck.text="必需引用"
	ck.button_pressed=t.get("required",true)
	ck.toggled.connect(func(v):t.required=v;changed.call())
	S.add(p,ck)

func actions(p:Control,o:Dictionary):
	var acts:Array=o.get("actions",[]).duplicate(true)
	if not fold(p,o,"actions","完成时执行   "+str(acts.size()),not acts.is_empty()):return
	var changed:=func():put(o,"actions",acts)
	for i in acts.size():
		var a:Dictionary=acts[i]
		var body:=S.col(S.panel(p,S.BG,8,8,7,S.EDGE),6)
		var row:=S.row(body,4)
		option(row,OPS,a.op,func(v):a.op=v;a.key="";a.value=1 if v in ["add","item"] else true;changed.call())
		if i>0:S.btn(row,"","up",func():acts.remove_at(i);acts.insert(i-1,a);changed.call(),"上移","quiet",S.SUB,25)
		S.btn(row,"","trash",func():acts.remove_at(i);changed.call(),"移除动作","ink",S.RED,25)
		if a.op=="signal":input(body,a.key,func(v):a.key=v.strip_edges();changed.call(),"信号名")
		else:
			var opts:=objects(true)
			if a.op=="item":opts=host.catalogs.item
			option(body,opts,a.key,func(v):a.key=v;changed.call(),"选择目标…")
		if a.op!="toggle":input(body,display(a.get("value",true)),func(v):a.value=parse_value(v);changed.call(),"值或 $payload.amount")
		if a.key in host.doc.objects and a.op not in ["item","signal"] and not Permissions.allowed(host.doc.data,host.doc.objects[a.key],o,true):
			S.note(body,"此节点还没有写入权限。",S.GOLD,12)
			S.btn(body,"查看目标授权","shield",host.select.bind(a.key),"","tint",S.GOLD)
	S.btn(p,"添加动作","plus",func():acts.append({"op":"set","key":"","value":true});changed.call(),"","outline")

func raw(o:Dictionary):
	var text:=TextEdit.new()
	host.ui.show("高级字段 · "+o.name,"edit",615,550,"应用",func():
		var json:=JSON.new()
		if json.parse(text.text)!=OK:host.ui.fail("第 %d 行 · "%json.get_error_line()+json.get_error_message());return
		var r=json.data
		if not r is Dictionary or r.get("id")!=o.id or r.get("kind")!=o.kind or not r.get("name") is String or not Lib.valid_fields(r):
			host.ui.fail("字段无效。请保持原 ID 和对象类型。");return
		var test:Dictionary=host.doc.raw.duplicate()
		test[o.id]=r
		if Lib.resolve(o.id,test).is_empty():host.ui.fail("无效模板或循环继承");return
		host.ui.close()
		host.edit("编辑原始字段",func():host.doc.raw[o.id].clear();host.doc.raw[o.id].merge(r)))
	text.text=JSON.stringify(host.doc.raw[o.id],"\t",false,true)
	text.custom_minimum_size.y=310
	text.wrap_mode=TextEdit.LINE_WRAPPING_BOUNDARY
	S.add(host.ui.body,text,true)
	S.note(host.ui.body,"这是当前对象的本地配置。实例中未出现的字段由模板提供。")
