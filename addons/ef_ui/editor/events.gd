@tool
extends RefCounted
## Event recipes and the full rule editor share one undoable document transaction.
const S:=preload("skin.gd")
const Layout:=preload("../runtime/geometry.gd")
const Rules:=Layout.EventBus
var host
var root:VBoxContainer
var heading:Label
var add:Button
var recipes:HBoxContainer
var keyboard:Button
var list:VBoxContainer
var _id:=""
var _editable:=false
var _button:=false
var _generic:=false
var _stamp:=[]
var _rows:Array[Button]=[]
var _editing:=""
var _index:=-1
var _draft:={}
var _choices:={}
var _condition:HBoxContainer
var _value:LineEdit
var _custom:LineEdit
var _action:LineEdit
var _hint:Label

func _init(editor,parent:Control):
	host=editor
	_generic=host.schema.GROUP==""
	root=S.col(parent,7)
	keyboard=S.btn(root,"","down",_hotkeys,"将按钮关联到动作，玩家可在按键设置中更换实际按键","outline",S.INK,33)
	keyboard.clip_text=true
	var line:=S.row(root,6)
	heading=S.cut(S.label(line,"事件规则",13,S.INK,true))
	add=S.btn(line,"添加规则","plus",edit.bind(-1),"选择触发条件、目标和动作","tint",S.ACCENT,29)
	recipes=S.row(root,4)
	list=S.col(root,5)
	S.line(root)

func _page()->Dictionary:
	return host.doc.data[host.doc.screen]

func _rules()->Array:
	return host.doc.entry.get("events",[]).duplicate(true)

func _name(id:String)->String:
	return "自身" if id=="" or id==_id else host.canvas.labels.get(id,id)

func _summary(rule:Dictionary)->String:
	var label:String=Rules.TRIGGERS[rule.on]
	if rule.on=="event":return host.schema.PULSES.get(rule.key,rule.key)
	if Rules.SIGNALS.has(rule.on):return label
	var op:String=rule.get("op","is")
	var title:String=host.schema.STATES.get(rule.key,rule.key)
	if op=="not":title="非"+title
	elif op!="is":title+=" "+Rules.OPS[op]+" "+str(rule.value)
	if rule.on!="while":title+=" · "+("进入" if rule.on=="start" else "退出")
	return title

func _result(rule:Dictionary)->String:
	var target:String=rule.get("target","")
	if rule.effect=="emit":return "发送 · "+rule.action
	var verb:String=Rules.ACTIONS[rule.effect]
	if rule.effect=="play":
		var dest:Dictionary=_page().get(target if target else _id,{})
		verb="播放 "+dest.get("effects",{}).get(rule.get("fx",""),{}).get("name","默认动效")
	return _name(target)+"  ·  "+verb

func refresh(row:Dictionary,id:String,editable:bool)->void:
	_id=id
	_editable=editable
	root.visible=id!=""
	if id=="":return
	_button=host.schema.can_press(host.doc.screen,id,row)
	keyboard.visible=_button
	keyboard.disabled=not editable
	if _button:
		var action:String=row.get("hotkey","")
		keyboard.text="按键映射   ·   "+host.schema.hotkeys(host.doc.screen).get(action,"未绑定")
	var rules:Array=row.get("events",[])
	var stamp:=[id,host.doc.screen,editable,_button]
	for rule in rules:stamp.append([_summary(rule),_result(rule)])
	if _stamp==stamp:return
	_stamp=stamp
	heading.text="事件规则  %d"%rules.size()
	add.disabled=not editable or rules.size()>=Rules.LIMIT
	S.clear(recipes)
	recipes.visible=not _generic and not add.disabled
	if recipes.visible:
		for key in ["combat","hurt","press"]:
			if key=="press" and not _button:continue
			var b:=S.btn(recipes,{"combat":"仅战斗显示","hurt":"受击反馈","press":"按下反馈"}[key],"",recipe.bind(key),"一步添加规则，可在动效页继续调整","outline",S.SUB,28)
			S.fill(b)
			for rule in rules:
				if rule.get("target","") not in ["",id]:continue
				if (key=="combat" and rule.on=="while" and rule.key=="combat") or (rule.effect=="play" and (rule.on==key or (rule.on=="event" and rule.key==key))):b.disabled=true
	_rows.clear()
	S.clear(list)
	if rules.is_empty():S.note(list,"添加规则后，状态可以控制显隐，事件可以播放指定动效。",S.FAINT,12)
	for i in rules.size():
		var line:=S.row(S.panel(list,S.PANE,6,4,7,S.EDGE),3)
		var left:=S.col(line,0)
		S.fill(left)
		for j in 2:
			var title:String=stamp[i+4][j]
			var b:=S.btn(left,title,"",edit.bind(i),title+"  ·  编辑规则","ink",S.ACCENT if j==0 else S.INK,24)
			b.set_meta(&"rule_index",i)
			if j==0:_rows.append(b)
			b.alignment=HORIZONTAL_ALIGNMENT_LEFT
			b.clip_text=true
			b.disabled=not editable
		var more:=S.btn(line,"","more",Callable(),"移动、复制或删除","quiet",S.SUB,28)
		more.set_meta(&"rule_index",i)
		more.disabled=not editable
		more.pressed.connect(_menu.bind(more,i))

func handle_action(id:String,focus:Control)->bool:
	if not focus or id not in ["delete","duplicate","cut","add","up","down"]:return false
	if not root.is_visible_in_tree() or not root.is_ancestor_of(focus):return false
	if not _editable or _id!=host.doc.selected:return true
	var index:int=focus.get_meta(&"rule_index",-1)
	if id=="add":edit(-1)
	elif id=="delete" and focus==keyboard:_bind("")
	elif index<0 or index>=_rows.size():host._notify("请先选中一条事件规则",S.GOLD)
	elif id=="delete":_change(index,0)
	elif id=="cut":host._notify("请在图层或画布上剪切组件",S.GOLD)
	elif id=="duplicate":
		if not add.disabled:_change(index,2)
	else:
		var delta:=1 if id=="up" else -1
		if index+delta>=0 and index+delta<_rows.size():_change(index,delta)
	return true

func _hotkeys()->void:
	var options:={"":"解除绑定"}
	options.merge(host.schema.hotkeys(host.doc.screen))
	for id in _page():
		var key:String=_page()[id].get("hotkey","")
		if id!=_id and key!="":options[key]+="  ·  已绑定 "+_name(id)
	host.ui.choices(keyboard,options,_bind,host.doc.entry.get("hotkey",""),true)

func _bind(key:String)->void:
	if not _editable or _id!=host.doc.selected:return
	for id in _page():
		if id!=_id and key!="" and _page()[id].get("hotkey")==key:
			host._notify("已绑定「"+_name(id)+"」，请先解除绑定",S.GOLD)
			return
	host._property({"hotkey":key})

func _menu(anchor:Button,index:int)->void:
	var count:=_rules().size()
	var items:=[]
	if index>0:items.append(["向上移动","up",_change.bind(index,-1)])
	if index<count-1:items.append(["向下移动","down",_change.bind(index,1)])
	if count<Rules.LIMIT:items.append(["复制规则","copy",_change.bind(index,2)])
	items.append(["删除规则","trash",_change.bind(index,0),S.RED])
	host.ui.actions(items,anchor)

func _change(index:int,step:int)->void:
	if not _editable or _id!=host.doc.selected:return
	var rules:=_rules()
	if step==2:rules.insert(index+1,rules[index].duplicate(true))
	else:
		var item:Dictionary=rules.pop_at(index)
		if step!=0:rules.insert(index+step,item)
	host._property({"events":rules})
	if _rows.is_empty():add.grab_focus()
	else:_rows[clampi(index+mini(1,step),0,_rows.size()-1)].grab_focus()

func recipe(key:String)->void:
	if not _editable or _id!=host.doc.selected or add.disabled:return
	var rules:=_rules()
	var props:={"events":rules}
	if key=="combat":rules.append({"on":"while","key":"combat","effect":"visible"})
	else:
		var bank:Dictionary=host.doc.entry.get("effects",{}).duplicate(true)
		var fx:=_create(bank,"shake" if key=="hurt" else "tap")
		if fx=="":return
		props.effects=bank
		rules.append({"on":"event","key":"hurt","effect":"play","fx":fx} if key=="hurt" else {"on":"press","effect":"play","fx":fx})
	host._property(props)

func _create(bank:Dictionary,preset:String)->String:
	if bank.size()>=Layout.Effects.LIMIT:
		host._notify("动效已满，请复用已有动效",S.GOLD)
		return ""
	return Layout.Effects.create(bank,Layout.Motion.PRESETS[preset],Layout.Motion.preset(preset))

func bind_effect(fx:String)->void:
	edit(-1,fx)

func edit(index:int,fx:="")->void:
	if _id!=host.doc.selected or not _editable:return
	if index<0 and add.disabled:
		host._notify("单个组件最多可配置 %d 条规则"%Rules.LIMIT,S.GOLD)
		return
	_editing=_id
	_index=index
	_draft=_rules()[index] if index>=0 else {"on":"press" if _button else "event","effect":"play","fx":fx}
	var ui=host.ui
	ui.show("编辑事件规则" if index>=0 else "添加事件规则","bolt",500,532,"应用",_apply)
	S.cut(S.label(ui.body,"来源   "+host.canvas.labels.get(_id,_id)+"   ·   "+_id,12,S.SUB))
	S.label(ui.body,"何时触发",13,S.INK,true)
	_choices={}
	_picker(ui.body,"on")
	_picker(ui.body,"key")
	_custom=S.entry(ui.body,"","自定义键名，例如 player.hp",true)
	_custom.max_length=64
	_condition=S.row(ui.body,8)
	_picker(_condition,"op")
	_value=S.entry(_condition,str(_draft.get("value",30)),"阈值",true)
	S.line(ui.body)
	S.label(ui.body,"执行动作",13,S.INK,true)
	var line:=S.row(ui.body,8)
	_picker(line,"effect")
	_picker(line,"target")
	_picker(ui.body,"fx")
	_action=S.entry(ui.body,_draft.get("action",""),"发送给宿主的动作 ID",true)
	_action.max_length=64
	_hint=S.note(ui.body,"",S.SUB,12)
	_refresh()
	ui.focus(_choices.on)

func _picker(parent:Control,field:String)->void:
	var b:=S.btn(parent,"","down",_pick.bind(field),"","outline",S.INK,34)
	b.clip_text=true
	b.alignment=HORIZONTAL_ALIGNMENT_LEFT
	S.fill(b)
	_choices[field]=b

func _options(field:String)->Dictionary:
	match field:
		"on":
			var options:=Rules.TRIGGERS.duplicate()
			if not _button:
				for trigger in ["press","release","click"]:options.erase(trigger)
			var control:Control=host.canvas.preview.active_visuals().controls.get(_id) if not _generic else host.canvas.preview.visuals.controls.get(_id)
			if control and control.mouse_filter==Control.MOUSE_FILTER_IGNORE:
				options.erase("hover")
				options.erase("leave")
			if control and control.focus_mode==Control.FOCUS_NONE:
				options.erase("focus")
				options.erase("blur")
			return options
		"key":
			var options:Dictionary=(host.schema.PULSES if _draft.on=="event" else host.schema.STATES).duplicate()
			if _generic:options[""]="自定义键名…"
			return options
		"op":
			var options:={}
			var key:String=_draft.get("key","")
			for op in Rules.OPS:
				if key=="" or (op not in ["is","not"])==(key in host.schema.NUMBERS):options[op]=Rules.OPS[op]
			return options
		"effect":
			if _draft.on=="while":return {"visible":Rules.ACTIONS.visible}
			var options:=Rules.ACTIONS.duplicate()
			options.erase("visible")
			if not _generic:options.erase("emit")
			return options
		"target":
			var options:={"":"自身"}
			for id in _page():
				if id!=_id:options[id]=_name(id)+"  ·  "+id
			return options
		"fx":
			var target:String=_draft.get("target","")
			var row:Dictionary=_page()[target if target else _id]
			var options:={}
			if not row.get("motion",{}).is_empty():options[""]="默认动效"
			var bank:Dictionary=row.get("effects",{})
			for id in bank:options[id]=bank[id].name
			if target=="" and bank.size()<Layout.Effects.LIMIT:
				for preset in Layout.Motion.PRESETS:options["+"+preset]="新建 · "+Layout.Motion.PRESETS[preset]
			return options
	return {}

func _pick(field:String)->void:
	var options:=_options(field)
	host.ui.choices(_choices[field],options,_select.bind(field),_draft.get(field,""),field in ["key","target","fx"])

func _select(value:String,field:String)->void:
	_draft[field]=value
	if field=="target":_draft.erase("fx")
	if field=="on":_draft.erase("key")
	_refresh()

func _refresh()->void:
	host.ui.error.hide()
	var local:=Rules.SIGNALS.has(_draft.on)
	var state:bool=not local and _draft.on!="event"
	_choices.key.visible=not local
	_condition.visible=state
	for field in ["on","key","op","effect","target","fx"]:
		if field=="target":_choices.target.visible=_draft.effect!="emit"
		if field=="fx":_choices.fx.visible=_draft.effect=="play"
		if not _choices[field].visible or (field=="op" and not state):continue
		var options:=_options(field)
		var current:String=_draft.get(field,"")
		if field=="key" and _generic and current!="" and not options.has(current):
			_custom.text=current
			current=""
		if not options.has(current) or not _draft.has(field):current=options.keys()[0] if not options.is_empty() else ""
		_draft[field]=current
		var b:Button=_choices[field]
		b.text=options.get(current,"目标没有动效，请先在动效页添加")
		b.disabled=options.size()<2
		b.tooltip_text=b.text
	_custom.visible=not local and _draft.key==""
	_value.visible=state and _draft.op not in ["is","not"]
	_action.visible=_draft.effect=="emit"
	_hint.text="持续跟随当前状态。多条跟随条件需全部满足才会显示。" if _draft.on=="while" else "只在条件变化时执行一次。首次读取状态不会触发。" if state else "按列表顺序执行。同一组件播放新动效会替换上一个动效。"

func _apply()->void:
	if not _editable or _editing!=host.doc.selected:return
	var rule:={"on":_draft.on,"effect":_draft.effect}
	if _choices.key.visible:rule.key=_custom.text.strip_edges() if _custom.visible else _draft.key
	if _condition.visible:
		rule.op=_draft.op
		if _value.visible:
			if not S.valid_number(_value.text):
				host.ui.fail("请填写有效的数值阈值")
				return
			rule.value=_value.text.to_float()
	if _action.visible:rule.action=_action.text.strip_edges()
	elif _draft.target!="":rule.target=_draft.target
	var props:={}
	if _choices.fx.visible:
		var fx:String=_draft.fx
		if fx.begins_with("+") and not rule.has("target") and not host.doc.entry.get("effects",{}).has(fx):
			var bank:Dictionary=host.doc.entry.get("effects",{}).duplicate(true)
			fx=_create(bank,fx.substr(1))
			props.effects=bank
		rule.fx=fx
	var rules:=_rules()
	if _index<0:rules.append(rule)
	else:rules[_index]=rule
	props.events=rules
	var page:=_page().duplicate()
	page[_id]=page[_id].duplicate()
	page[_id].merge(props,true)
	var schema=host.schema
	var issue:=Rules.validate(page,host.doc.screen,schema.hotkeys(host.doc.screen),schema.can_press,schema.STATES,schema.NUMBERS,schema.PULSES,_generic)
	if issue!="":
		host.ui.fail(issue)
		return
	host.ui.close()
	host._property(props)
