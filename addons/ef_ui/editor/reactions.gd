@tool
extends RefCounted
## One document commit per accepted rule. Cancelling an edit leaves no partial entry.
const S:=preload("skin.gd")
const Rules:=preload("../runtime/reactions.gd")
var host
var panel:VBoxContainer
var count:Label
var add:Button
var items:VBoxContainer
var _rows:Array[Button]=[]
var _hint:Label
var _kind:=""
var _id:=""
var _editable:=false
var _last:=[]
var _draft:={}
var _index:=-1
var _editing:=""
var _when:Button
var _arg:LineEdit
var _trigger:Button
var _effect:Button
var _target:Button
var _action:LineEdit
var _options:HBoxContainer
var _feedback:Label

func _init(owner,parent:Control):
	host=owner
	panel=S.col(parent,6)
	S.line(panel)
	var heading:=S.row(panel,4)
	count=S.cut(S.label(heading,"事件响应",13,S.INK,true))
	add=S.btn(heading,"添加","plus",edit.bind(-1),"设置触发时机和要执行的动作","tint",S.ACCENT,27)
	items=S.col(panel,5)

func _name(id:String)->String:
	return host.canvas.labels.get(id,id)

func _summary(rule:Dictionary)->String:
	var event:String=Rules.triggers(_kind)[rule.on]
	if rule.get("when","")!="":
		var when:String=Rules.conditions(_kind,rule.on)[rule.when]
		event+=" · "+when
		if rule.has("arg"):event+=" "+str(rule.arg)
	return event

func _destination(rule:Dictionary)->String:
	return rule.action if rule.effect=="emit" else _name(rule.target)

func refresh(row:Dictionary,editable:bool)->void:
	var kind:String=row.get("kind","")
	panel.visible=host.schema.GROUP=="" and not Rules.triggers(kind).is_empty()
	if not panel.visible:
		_id=""
		_last.clear()
		return
	var rules:Array=row.get("reactions",[])
	var signature:=[host.doc.selected,kind,editable,rules]
	for rule in rules:
		if rule.has("target"):
			var destination:Dictionary=host.doc.data[host.doc.screen][rule.target]
			signature.append([_name(rule.target),destination.has("motion")])
	if _last==signature:return
	var focus:Control=panel.get_viewport().gui_get_focus_owner()
	var previous:=-1
	if _id==host.doc.selected and focus and items.is_ancestor_of(focus):
		previous=focus.get_meta(&"response_index",-1)
	_last=signature
	_id=host.doc.selected
	_kind=kind
	_editable=editable
	count.text="事件响应  ·  %d"%rules.size()
	add.disabled=not editable or rules.size()>=Rules.LIMIT
	_rows.clear()
	_hint=null
	S.clear(items)
	if rules.is_empty():
		var example:String={"button":"指针进入时显示提示，离开时隐藏。","check":"勾选时启用另一控件，取消时禁用。","slider":"数值达到指定门槛后显示提示。","input":"提交非空文本时发送动作。"}[kind]
		S.note(items,example,S.SUB,12)
		if previous>=0 and editable:add.grab_focus()
		return
	_hint=S.note(items,"",S.SUB,12)
	sync_shortcuts()
	for i in rules.size():
		var rule:Dictionary=rules[i]
		var line:=S.row(S.panel(items,S.CARD,5,4,6,S.EDGE),4)
		var left:=S.col(line,1)
		S.fill(left)
		var caption:="%02d   %s"%[i+1,_summary(rule)]
		var detail:String=Rules.EFFECTS[rule.effect]+"  →  "+_destination(rule)
		var disabled:bool=rule.effect=="play" and not host.doc.data[host.doc.screen][rule.target].has("motion")
		var title:=S.btn(left,caption,"",edit.bind(i),caption+"\n"+detail,"ink",S.ACCENT,23)
		title.alignment=HORIZONTAL_ALIGNMENT_LEFT
		title.clip_text=true
		title.disabled=not editable
		var action:=S.btn(left,detail,"",edit.bind(i),detail,"ink",S.GOLD if disabled else S.INK,25)
		action.alignment=HORIZONTAL_ALIGNMENT_LEFT
		action.clip_text=true
		action.disabled=not editable
		if disabled:S.note(left,"目标尚未设置动效",S.GOLD,11)
		var menu:=S.btn(line,"","more",Callable(),"移动、复制或删除此响应","quiet",S.SUB,25)
		menu.pressed.connect(_menu.bind(menu,i))
		menu.disabled=not editable
		for control in [title,action,menu]:control.set_meta(&"response_index",i)
		_rows.append(title)
	if previous>=0 and editable:_focus_row(previous)

func sync_shortcuts()->void:
	if not is_instance_valid(_hint):return
	var keys=host.commands
	_hint.text="点击编辑。选中后 %s 复制，%s 删除，%s / %s 调整顺序。"%[keys.shortcut("duplicate"),keys.shortcut("delete"),keys.shortcut("down"),keys.shortcut("up")]

func _focus_row(index:int)->void:
	if not panel.is_visible_in_tree():return
	if _rows.is_empty():add.grab_focus()
	else:_rows[clampi(index,0,_rows.size()-1)].grab_focus()

func handle_action(id:String,focus:Control)->bool:
	if not focus or id not in ["delete","add","up","down","duplicate","cut"]:return false
	if not panel.is_visible_in_tree() or not panel.is_ancestor_of(focus):return false
	if _id!=host.doc.selected or not _editable:return true
	var index:int=focus.get_meta(&"response_index",-1)
	if id=="add":
		if add.disabled:host._notify("事件响应数量已达上限",S.GOLD)
		else:edit(-1)
	elif index<0 or index>=_rows.size():host._notify("请先选中一条事件响应",S.GOLD)
	elif id=="delete":_remove(index)
	elif id=="duplicate":
		if add.disabled:host._notify("事件响应数量已达上限",S.GOLD)
		else:_duplicate(index)
	elif id=="cut":host._notify("要剪切组件，请先在画布或图层中选择它",S.GOLD)
	else:
		var delta:=-1 if id=="down" else 1
		if index+delta>=0 and index+delta<_rows.size():_move(index,delta)
	return true

func _rules()->Array:
	return host.doc.entry.get("reactions",[]).duplicate(true)

func _menu(anchor:Button,index:int)->void:
	var n:=_rules().size()
	var actions:=[]
	if index>0:actions.append(["上移","up",_move.bind(index,-1)])
	if index<n-1:actions.append(["下移","down",_move.bind(index,1)])
	if n<Rules.LIMIT:actions.append(["复制此响应","copy",_duplicate.bind(index)])
	actions.append(["删除此响应","trash",_remove.bind(index),S.RED])
	host.ui.actions(actions,anchor)

func _commit(list:Array)->void:
	if _id!=host.doc.selected or not _editable:return
	host._property({"reactions":list})

func _move(index:int,delta:int)->void:
	var rules:=_rules()
	var item:Dictionary=rules.pop_at(index)
	rules.insert(index+delta,item)
	_commit(rules)
	_focus_row(index+delta)

func _duplicate(index:int)->void:
	var rules:=_rules()
	rules.insert(index+1,rules[index].duplicate(true))
	_commit(rules)
	_focus_row(index+1)

func _remove(index:int)->void:
	var rules:=_rules()
	rules.remove_at(index)
	_commit(rules)
	_focus_row(index)

func _choice(parent:Control,method:Callable)->Button:
	var button:=S.btn(parent,"","down",method,"","outline",S.INK,36)
	button.clip_text=true
	button.alignment=HORIZONTAL_ALIGNMENT_LEFT
	S.fill(button)
	return button

func edit(index:int)->void:
	if _id!=host.doc.selected or not _editable:return
	var list:=_rules()
	if index<0 and list.size()>=Rules.LIMIT:return
	_editing=_id
	_index=index
	_draft=list[index] if index>=0 else {"on":str(Rules.triggers(_kind).keys().front()),"effect":"emit"}
	var ui=host.ui
	ui.show("编辑事件响应" if index>=0 else "添加事件响应","bolt",484,465,"应用",_apply)
	S.cut(S.label(ui.body,"来源   "+_name(_id)+"   ·   "+_id,13,S.SUB))
	S.label(ui.body,"触发时机",13,S.INK,true)
	_trigger=_choice(ui.body,_pick_event)
	_options=S.row(ui.body,6)
	_when=_choice(_options,_pick_condition)
	_arg=S.entry(_options,"","",true)
	_arg.max_length=128
	_arg.text_changed.connect(ui.error.hide.unbind(1))
	_arg.text=str(_draft.get("arg",""))
	S.line(ui.body)
	S.label(ui.body,"执行动作",13,S.INK,true)
	_effect=_choice(ui.body,_pick_effect)
	_target=_choice(ui.body,_pick_target)
	_action=S.entry(ui.body,_draft.get("action",""),"动作 ID，例如 menu.confirm",true)
	_action.max_length=80
	_action.text_changed.connect(ui.error.hide.unbind(1))
	_feedback=S.note(ui.body,"",S.SUB,12)
	_update()
	ui.focus(_trigger)

func _update()->void:
	host.ui.error.hide()
	_trigger.text=Rules.triggers(_kind)[_draft.on]
	var options:=Rules.conditions(_kind,_draft.on)
	_options.visible=options.size()>1
	var condition:String=_draft.get("when","")
	_when.text=options[condition]
	_arg.visible=condition in ["gte","lt","eq","text"]
	_arg.placeholder_text="匹配的文本" if condition=="text" else "0 到 100"
	_effect.text=Rules.EFFECTS[_draft.effect]
	_action.visible=_draft.effect=="emit"
	_target.visible=not _action.visible
	var id:String=_draft.get("target","")
	_target.text=_name(id)+"   ·   "+id if not id.is_empty() else "选择目标组件"
	_target.tooltip_text=_target.text
	if _action.visible:
		_feedback.text="通过根节点的 action 信号发送动作 ID。"
		if _kind=="button" and _draft.on=="click":_feedback.text+=" 已有的点击动作随后执行。"
	elif _draft.effect=="play":
		_feedback.text="选择已设置动效的组件。触发后从头播放。"
	else:
		_feedback.text="响应只修改试用或运行中的界面，不会写回布局文件。"

func _pick_event()->void:
	host.ui.choices(_trigger,Rules.triggers(_kind),_select_event,_draft.on)

func _select_event(event:String)->void:
	if _draft.on!=event:
		_draft.on=event
		_draft.erase("when")
		_arg.text=""
	_update()

func _pick_condition()->void:
	host.ui.choices(_when,Rules.conditions(_kind,_draft.on),_select_condition,_draft.get("when",""))

func _select_condition(key:String)->void:
	_draft.when=key
	_update()
	if _arg.visible:host.ui.focus(_arg)

func _pick_effect()->void:
	host.ui.choices(_effect,Rules.EFFECTS,_select_effect,_draft.effect)

func _select_effect(key:String)->void:
	_draft.effect=key
	if not _targets().has(_draft.get("target","")):_draft.erase("target")
	_update()
	if key=="emit":host.ui.focus(_action)
	elif not _draft.has("target"):_pick_target()

func _targets()->Dictionary:
	var result:={}
	if _draft.effect=="emit":return result
	var page:Dictionary=host.doc.data[host.doc.screen]
	for id in page:
		var row:Dictionary=page[id]
		if not Rules.accepts(_draft.effect,row):continue
		if _draft.effect=="play" and not row.has("motion"):continue
		result[id]=_name(id)+"   ·   "+id
	return result

func _pick_target()->void:
	var targets:=_targets()
	if targets.is_empty():
		host.ui.fail("请先在动效页添加动效。" if _draft.effect=="play" else "请先添加按钮或复选框。")
		return
	host.ui.choices(_target,targets,_select_target,_draft.get("target",""),true)

func _select_target(id:String)->void:
	_draft.target=id
	_update()

func _apply()->void:
	if _editing!=host.doc.selected or not _editable:
		host.ui.fail("当前选择已更改，请关闭后重新选择组件。")
		return
	var rule:={"on":str(_draft.on),"effect":str(_draft.effect)}
	var condition:String=_draft.get("when","")
	if condition!="":rule.when=condition
	if condition in ["gte","lt","eq"]:
		if not S.valid_number(_arg.text) or _arg.text.to_float()<0. or _arg.text.to_float()>100.:
			host.ui.fail("请输入 0 到 100 之间的数值。")
			return
		rule.arg=_arg.text.to_float()
	elif condition=="text":
		if _arg.text.is_empty():
			host.ui.fail("请输入要匹配的文本，也可以选择“文本为空”。")
			return
		rule.arg=_arg.text
	if rule.effect=="emit":
		rule.action=_action.text.strip_edges()
		if rule.action.is_empty():
			host.ui.fail("请填写动作 ID，供宿主识别。")
			return
	else:
		if not _targets().has(_draft.get("target","")):
			host.ui.fail("请先选择一个可用的目标组件。")
			return
		rule.target=str(_draft.target)
	var list:=_rules()
	if _index>=0:list[_index]=rule
	else:list.append(rule)
	host.ui.close()
	_commit(list)
	_focus_row(_index if _index>=0 else list.size()-1)
