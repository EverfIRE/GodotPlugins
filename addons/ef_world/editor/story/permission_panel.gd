@tool
extends VBoxContainer
## The host owns the document, history and draft persistence. Only navigation
## and the unpublished form live in the host's view metadata.
const S=preload("../skin.gd")
const P=preload("res://addons/ef_world/runtime/permissions.gd")
const TITLES := {"read":"读取","write":"写入","readers":"允许读取","writers":"允许写入","deny_readers":"拒绝读取","deny_writers":"拒绝写入"}
const NEW := "新建预设"
var host
var ui:Dictionary
var data:Dictionary:
	get:return host.doc.data
var body:VBoxContainer
var scroll:ScrollContainer
var list:VBoxContainer

func setup(workspace):
	host=workspace
	if not host.has_meta("story_permission_view"):
		host.set_meta("story_permission_view",{"page":"预设库","selected":"世界事实","query":"","category":"","scope":"","filter":"","picked":{},"target":"世界事实","update":"","draft":{},"compare":1,"state":"","actor":""})
	ui=host.get_meta("story_permission_view")
	size_flags_horizontal=SIZE_EXPAND_FILL
	size_flags_vertical=SIZE_EXPAND_FILL
	refresh()

func refresh():
	if host==null:return
	S.clear(self)
	var opts:=P.options(data)
	if not opts.has(ui.selected):ui.selected="世界事实"
	if not opts.has(ui.target) and ui.target!="":ui.target=ui.selected
	var bar:=_flow(self)
	for page in ["预设库","版本记录","状态授权","项目默认","权限试算"]:
		S.btn(bar,page,"",_go.bind(page),"","tint" if ui.page==page else "quiet")
	if not ui.draft.is_empty():S.btn(bar,"继续编辑","edit",_go.bind(NEW),"","ink",S.GOLD)
	S.line(self)
	scroll=S.scroll(self)
	body=S.col(scroll,10)
	S.fill(body)
	match ui.page:
		"预设库":_library()
		"版本记录":_history()
		"状态授权":_assignments()
		"项目默认":_defaults()
		"权限试算":_test()
		"预览发布":_preview()
		"确认授权":_confirm_batch()
		"确认导入":_import_preview()
		"局部覆盖":_overrides()
		"确认默认":_default_preview()
		_:_editor()
	S.gap(body,0,6)

func _go(page:String):
	ui.page=page
	refresh()

func _flow(parent:Control)->HFlowContainer:
	var row:=HFlowContainer.new()
	row.add_theme_constant_override("h_separation",6)
	parent.add_child(row)
	return row

func _section(title:String,glyph:="shield")->VBoxContainer:
	var col:=S.col(S.panel(body,S.CARD,13,10,8,S.EDGE),8)
	var row:=S.row(col)
	S.icon(row,glyph,S.ACCENT)
	var label:=S.cut(S.label(row,title,15,S.INK,true))
	label.tooltip_text=title
	return col

func _select(parent:Control,opts:Dictionary,current,fn:Callable)->OptionButton:
	var ctl:=OptionButton.new()
	ctl.fit_to_longest_item=false
	ctl.clip_text=true
	ctl.custom_minimum_size=Vector2(135,32)
	S.add(parent,ctl,true)
	for key in opts:
		ctl.add_item(str(opts[key]))
		ctl.set_item_metadata(ctl.item_count-1,key)
		if key==current:ctl.select(ctl.item_count-1)
	if not opts.has(current):ctl.select(-1)
	ctl.item_selected.connect(func(index):fn.call(ctl.get_item_metadata(index)))
	return ctl

func _opts(keys:Array,empty:="")->Dictionary:
	var opts:={}
	if empty!="":opts[""]=empty
	for key in keys:opts[key]=key
	return opts

func _row(parent:Control,title:String)->HBoxContainer:
	var r:=S.row(parent,8)
	S.label(r,title,13,S.SUB).custom_minimum_size.x=82
	return r

func _field(parent:Control,title:String,target:Dictionary,key:String,placeholder:=""):
	var field:=S.entry(_row(parent,title),target.get(key,""),placeholder)
	field.text_changed.connect(func(value):target[key]=value)

func _select_preset(id:String):
	ui.selected=id
	ui.compare=maxi(1,P.revisions(data,id).size()-1)
	ui.target=id
	refresh()

func _library():
	var row:=_flow(body)
	S.btn(row,"新建预设","plus",_new.bind("新建"),"创建独立预设","primary")
	S.btn(row,"导入","drop",_file.bind(false),"校验后合并自定义预设","outline")
	S.btn(row,"导出","upload",_file.bind(true),"导出全部自定义预设和历史","outline")
	var search:=S.row(body)
	var field:=S.entry(search,ui.query,"搜索名称、分类、说明或 ID")
	field.clear_button_enabled=true
	field.right_icon=S.ic("search")
	field.text_changed.connect(func(text):ui.query=text;_list_presets())
	var cats:={"":"全部分类"}
	for id in P.options(data):
		var cat:String=P.revision(data,id).get("category","自定义")
		if cat!="":cats[cat]=cat
	if not cats.has(ui.category):ui.category=""
	var menu:=_select(search,cats,ui.category,func(key):ui.category=key;_list_presets())
	menu.size_flags_horizontal=SIZE_FILL
	var tray:=S.scroll(body)
	tray.custom_minimum_size.y=100
	tray.size_flags_vertical=SIZE_FILL
	list=S.col(tray,4)
	S.fill(list)
	_list_presets()
	var selected:String=ui.selected
	var rev:=P.revision(data,selected)
	var count:=P.uses(data,selected).size()
	var card:=_section("%s   ·   v%d   ·   %s"%[rev.name,rev.version,"内置只读" if selected in P.BUILTIN else "自定义"])
	S.note(card,"%s   ·   %s   ·   引用 %d 项状态"%[rev.category,selected,count],S.FAINT)
	if rev.description!="":S.note(card,rev.description,S.INK,14)
	if rev.base!="":
		var parent:=P.revision(data,rev.base)
		S.note(card,"继承 %s v%d%s"%[parent.name,rev.base_version,"   ·   父预设有更新，编辑时可预览" if parent.version>rev.base_version else ""],S.GOLD)
	_summary(card,rev.rules)
	var actions:=_flow(card)
	if not selected in P.BUILTIN:S.btn(actions,"编辑","edit",_new.bind("编辑"),"编辑并发布新版本","tint")
	S.btn(actions,"派生","chain",_new.bind("派生"),"继承当前预设并按需覆盖","outline")
	S.btn(actions,"复制","copy",_new.bind("复制"),"复制当前规则，解除继承","outline")
	S.btn(actions,"查看引用","link",_show_refs,"查看并更新状态引用","outline")
	S.btn(actions,"历史","clock",_go.bind("版本记录"))

func _list_presets():
	S.clear(list)
	var row:=_flow(list)
	for id in P.options(data):
		var rev:=P.revision(data,id)
		if ui.category!="" and rev.category!=ui.category:continue
		if ui.query.strip_edges()!="" and not ui.query.strip_edges().to_lower() in (id+" "+rev.name+" "+rev.category+" "+rev.description).to_lower():continue
		S.btn(row,rev.name,"shield" if id in P.BUILTIN else "tag",_select_preset.bind(id),rev.description+" · "+id,"tint" if ui.selected==id else "outline")
	if row.get_child_count()==0:S.note(list,"未找到匹配的预设，试试其他分类或关键词。")

func _summary(parent:Control,resolved:Dictionary):
	var pills:=_flow(parent)
	for key in ["read","write"]:S.chip(pills,TITLES[key]+" · "+str(resolved.get(key,"未配置")),S.SKY if key=="read" else S.ACCENT)
	for key in P.LISTS:
		if not resolved.get(key,[]).is_empty():S.note(parent,TITLES[key]+"   "+", ".join(resolved[key]),S.SUB)

func _show_refs():
	ui.picked={}
	ui.filter=""
	ui.scope=""
	ui.only=ui.selected
	ui.target=ui.selected
	_go("状态授权")

func _new(op:String,version:=0):
	if not ui.draft.is_empty():
		host.notify("已有未发布的编辑，请先继续编辑或放弃该草案",S.GOLD)
		_go(NEW)
		return
	var selected:String=ui.selected
	var rev:=P.revision(data,selected,version)
	var current:=P.revisions(data,selected).size()
	var id:="preset_"+Crypto.new().generate_random_bytes(6).hex_encode()
	var draft:={"id":id,"name":"","category":"自定义","description":"","note":"","base":"","overrides":{"read":"公开","write":"指定来源"},"update":P.POLICIES[1],"start":0,"action":op}
	match op:
		"派生":
			draft.merge({"name":rev.name+" · 派生","base":selected,"overrides":{},"update":P.policy(data,{"access":selected})},true)
		"复制":
			draft.merge({"name":rev.name+" · 副本","overrides":rev.rules.duplicate(true),"description":rev.description},true)
		"编辑","回退":
			draft.merge(rev.duplicate(true),true)
			draft.id=selected
			draft.start=current
			draft.note=""
			if op=="回退":
				draft.note="恢复 v%d 的权限与继承关系"%version
				draft.restore_parent=int(rev.base_version)
	ui.draft=draft
	_go(NEW)

func _editor():
	var d:Dictionary=ui.draft
	if d.is_empty():_go("预设库");return
	var card:=_section("%s预设    ·    将发布 v%d"%[d.action,d.start+1],"edit")
	_field(card,"名称",d,"name","例如 线索保管人")
	_field(card,"分类",d,"category","自定义")
	_field(card,"说明",d,"description","适用的对象与场景")
	var bases:={"":"独立配置"}.merged(P.options(data))
	bases.erase(d.id)
	_select(_row(card,"父预设"),bases,d.base,func(key):
		if key=="":
			d.overrides=P.revision(data,d.base,int(d.get("restore_parent",0))).get("rules",{}).merged(d.overrides,true)
		d.erase("restore_parent")
		d.base=key
		refresh())
	_select(_row(card,"默认更新"),_opts(P.POLICIES),d.update,func(key):d.update=key)
	_rules_form(card,d.overrides,P.revision(data,d.base,int(d.get("restore_parent",0))).get("rules",{}))
	_field(card,"版本说明",d,"note","记录本次调整原因")
	var row:=_flow(card)
	S.btn(row,"预览发布","inspect",_go.bind("预览发布"),"检查版本差异与影响范围","primary")
	S.btn(row,"放弃草案","trash",func():ui.draft={};_go("预设库"),"放弃尚未发布的表单","ink",S.RED)
	S.note(card,"草案在本次工坊会话内保留。发布后通过工坊保存写入项目。")

func _rules_form(card:Control,changes:Dictionary,parent:Dictionary):
	var linked:=not parent.is_empty()
	for key in P.MODES:
		var modes:=_opts(P.MODES[key],"继承 · "+str(parent[key]) if linked else "")
		_select(_row(card,TITLES[key]),modes,changes.get(key,""),func(value):
			if value=="":changes.erase(key)
			else:changes[key]=value)
	S.note(card,"名单填入对象或范围 ID，用逗号分隔。事件与系统可填对应标识。拒绝名单优先。")
	for key in P.LISTS:
		var row:=_row(card,TITLES[key])
		var inherited:=linked and not changes.has(key)
		var field:=S.entry(row,", ".join(changes.get(key,parent.get(key,[]))),"名单为空")
		field.editable=not inherited
		field.text_changed.connect(func(value):
			var ids:=[]
			for part in value.replace("，",",").split(",",false):
				var trimmed:String=part.strip_edges()
				if trimmed!="" and not ids.has(trimmed):ids.append(trimmed)
			changes[key]=ids)
		if linked:
			S.btn(row,"覆盖" if inherited else "恢复","edit" if inherited else "undo",func():
				if inherited:changes[key]=parent.get(key,[]).duplicate()
				else:changes.erase(key)
				refresh(),"覆盖此项或恢复继承")

func _preview():
	var d:Dictionary=ui.draft
	var plan:=P.preview(data,d.id,d)
	var card:=_section(d.name+"   ·   发布预览","inspect")
	S.btn(card,"返回编辑","back",_go.bind(NEW))
	if plan.error!="":S.note(card,plan.error,S.RED);return
	if d.start!=P.revisions(data,d.id).size():
		S.note(card,"版本已变化，请返回并放弃草案，再基于最新版本编辑。",S.RED);return
	_summary(card,plan.revision.rules)
	for text in plan.diff:S.note(card,text,S.GOLD)
	if not plan.children.is_empty():S.note(card,"派生预设保留原父版本   ·   "+"、".join(plan.children))
	S.note(card,"引用状态 %d 项。有效权限变化时将暂停自动跟随。"%plan.impact.size())
	for item in plan.impact:
		S.note(card,"%s   v%d   ·   %s    %s"%[item.name,item.version,item.status,"，".join(item.diff)],S.GREEN if item.auto else S.GOLD)
	S.btn(card,"发布 v%d"%plan.revision.version,"save",func():
		var latest:=P.preview(data,d.id,d)
		if latest!=plan:refresh();host.notify("内容已变化，请重新确认",S.GOLD);return
		ui.draft={}
		ui.page="版本记录"
		ui.selected=d.id
		ui.compare=maxi(1,d.start)
		host.edit("发布权限预设",func():P.publish(data,d.id,d)),"发布至当前文档，可撤销","primary")

func _history():
	_select(_row(body,"预设"),P.options(data),ui.selected,_select_preset)
	var current:=P.revision(data,ui.selected)
	var versions:={}
	for entry in P.revisions(data,ui.selected):
		versions[int(entry.version)]="v%d   %s"%[entry.version,entry.note]
	if not versions.has(ui.compare):ui.compare=current.version
	_select(_row(body,"历史版本"),versions,ui.compare,func(v):ui.compare=v;refresh())
	var old:=P.revision(data,ui.selected,ui.compare)
	var card:=_section("v%d   →   当前 v%d"%[old.version,current.version],"clock")
	_summary(card,old.rules)
	var lines:=P.difference(old.rules,current.rules)
	for key in ["name","category","description","base","base_version","update"]:
		if old.get(key)!=current.get(key):
			lines.append("%s   %s → %s"%[{"name":"名称","category":"分类","description":"说明","base":"父预设","base_version":"父版本","update":"更新策略"}[key],old.get(key,""),current.get(key,"")])
	if lines.is_empty():S.note(card,"与当前配置一致",S.GREEN)
	for text in lines:S.note(card,text,S.GOLD)
	if old.version!=current.version:
		S.btn(card,"以 v%d 的规则创建新版本"%old.version,"undo",_new.bind("回退",ui.compare),"保留历史并恢复当时的完整权限","outline")
	S.btn(card,"查看引用与待更新状态","link",_show_refs)

func _assignments():
	var box:=_section("批量授权   ·   保留各状态已有名单与局部覆盖","link")
	_select(_row(box,"改用预设"),{"":"按作用域默认"}.merged(P.options(data)),ui.target,func(v):ui.target=v)
	_select(_row(box,"更新策略"),_opts(P.POLICIES,"跟随项目配置"),ui.update,func(v):ui.update=v)
	var tools:=_flow(box)
	S.btn(tools,"预览替换","inspect",_batch.bind("替换"),"应用所选预设与更新策略","primary")
	S.btn(tools,"更新至最新","repeat",_batch.bind("更新"),"保留关联与策略，确认升级到最新版本","outline")
	S.btn(tools,"解除关联","minus",_batch.bind("解除"),"保留当前权限，停止后续跟随","outline")
	var row:=_flow(body)
	_select(row,_opts(P.SCOPES,"所有作用域"),ui.scope,func(v):ui.scope=v;_state_list())
	_select(row,{"":"所有预设"}.merged(P.options(data)),ui.get("only",""),func(v):ui.only=v;_state_list())
	var search:=S.entry(row,ui.filter,"按状态名或 ID 筛选")
	search.custom_minimum_size.x=165
	search.clear_button_enabled=true
	search.text_changed.connect(func(value):ui.filter=value;_state_list())
	S.btn(row,"全选筛选结果","check",func():
		for state in _filtered():ui.picked[state.id]=true
		_state_list())
	S.btn(row,"清空选择","cross",func():ui.picked={};_state_list())
	list=S.col(body,5)
	_state_list()

func _filtered()->Array:
	var results:=[]
	for state in P.states(data,true):
		if ui.scope!="" and state.get("scope","全局")!=ui.scope:continue
		if ui.get("only","")!="" and ui.only!=P.preset_id(data,state):continue
		if ui.filter.strip_edges()!="" and not ui.filter.strip_edges().to_lower() in (state.name+" "+state.id).to_lower():continue
		results.append(state)
	return results

func _state_list():
	S.clear(list)
	var entries:=_filtered()
	var header:=S.note(list,"")
	var count:=func():header.text="匹配 %d 项    已选 %d 项（含筛选外）"%[entries.size(),ui.picked.size()]
	count.call()
	var opts:=P.options(data)
	for state in entries:
		var row:=S.row(S.panel(list,S.CARD,8,5,6))
		var check:=CheckBox.new()
		row.add_child(check)
		check.button_pressed=ui.picked.has(state.id)
		check.toggled.connect(func(on):
			if on:ui.picked[state.id]=true
			else:ui.picked.erase(state.id)
			count.call())
		var col:=S.col(row,2)
		S.fill(col)
		var id:=P.preset_id(data,state)
		var rev:=P.revision(data,id,int(state.get("access_version",0)))
		var latest:=P.revisions(data,id).size()
		var pending:bool=rev.get("version",0)<latest
		var text:String=opts.get(id,"独立配置" if P.detached(state) else "未配置")
		if not rev.is_empty():text+=" v%d"%rev.version
		if pending:text+="  →  v%d"%latest
		var title:=S.cut(S.label(col,"%s   ·   %s"%[state.name,text],14,S.INK,true))
		title.tooltip_text=state.id
		var policy:=P.policy(data,state)
		if pending and policy=="自动跟随":policy="权限变化，暂停跟随"
		S.note(col,"%s   ·   %s%s"%[state.get("scope","全局"),policy,"   ·   有覆盖" if not state.get("access_override",{}).is_empty() else ""],S.GOLD if pending else S.SUB)
		S.btn(row,"覆盖","edit",func():
			ui.state=state.id
			ui.local=state.get("access_override",{}).duplicate(true)
			_go("局部覆盖"),"查看或覆盖此状态的权限")

func _overrides():
	var raw:=P.Library.index(data.objects)
	var state:=P.Library.resolve(ui.state,raw)
	if state.is_empty():_go("状态授权");return
	var base:Dictionary=state.access_snapshot if P.detached(state) else P.revision(data,P.preset_id(data,state),int(state.get("access_version",0))).get("rules",{})
	var card:=_section(state.name+"   ·   局部覆盖","edit")
	S.note(card,"覆盖只对本状态生效。状态详情中的附加名单保留，恢复继承后仍参与权限判定。")
	if not base.is_empty():
		_rules_form(card,ui.local,base)
		var actions:=_flow(card)
		S.btn(actions,"应用覆盖","check",func():
			ui.page="状态授权"
			host.edit("覆盖状态权限",func():
				if ui.local.is_empty() and not state.has("template"):raw[state.id].erase("access_override")
				else:raw[state.id].access_override=ui.local.duplicate(true)),"保留预设关联","primary")
		S.btn(actions,"全部恢复继承","undo",func():ui.local={};refresh())
	else:S.note(card,"请先选用有效的预设。",S.GOLD)
	S.btn(card,"返回授权列表","back",_go.bind("状态授权"))

func _batch(action:String):
	if ui.picked.is_empty():host.notify("请勾选需要调整的状态",S.GOLD);return
	ui.batch=action
	_go("确认授权")

func _confirm_batch():
	var card:=_section("批量%s    ·    核对实际权限差异"%ui.batch,"inspect")
	var planned:=[]
	var failed:=false
	var raw:=P.Library.index(data.objects)
	for state in P.states(data,true):
		if not ui.picked.has(state.id):continue
		var next:Dictionary=state.duplicate(true)
		var error:=""
		match ui.batch:
			"替换":error=P.assign(data,next,ui.target,ui.update)
			"解除":error=P.detach(data,next)
			"更新":
				if P.detached(next):error="已解除关联，请先选择预设"
				else:error=P.assign(data,next,next.get("access",""),next.get("access_update",""))
		if error!="":
			failed=true
			S.note(card,state.name+"   ·   "+error,S.RED)
			continue
		var diff:=P.difference(P.rules(data,state),P.rules(data,next))
		var target:=P.revision(data,P.preset_id(data,next))
		var text:="独立配置" if target.is_empty() else "%s v%d   ·   %s"%[target.name,target.version,P.policy(data,next)]
		S.note(card,state.name+"   →   "+text,S.INK)
		S.note(card,"权限不变" if diff.is_empty() else "，".join(diff),S.GREEN if diff.is_empty() else S.GOLD)
		planned.append([raw[state.id],next])
	var actions:=_flow(card)
	S.btn(actions,"返回","back",_go.bind("状态授权"))
	if planned.is_empty() or failed:return
	S.btn(actions,"确认%s %d 项"%[ui.batch,planned.size()],"check",func():
		ui.picked={}
		ui.page="状态授权"
		ui.only=""
		host.edit("批量"+ui.batch+"权限",func():
			for pair in planned:
				for key in ["access","access_version","access_update","access_snapshot"]:
					if pair[1].has(key):pair[0][key]=pair[1][key]
					elif pair[0].has("template"):pair[0][key]={"access":"","access_version":0,"access_update":"","access_snapshot":{}}[key]
					else:pair[0].erase(key)),"作为一次操作写入，可撤销","primary")

func _defaults():
	var card:=_section("作用域默认预设","grid")
	S.note(card,"仅影响跟随作用域的状态。已明确关联预设或已解除关联的状态不会切换。")
	for scope in P.SCOPES:
		var opts:=P.options(data)
		if scope=="自定义":opts={"":"创建时指定"}.merged(opts)
		_select(_row(card,scope),opts,P.default_id(data,scope),func(value):
			ui.pending_scope=scope
			ui.pending_id=value
			_go("确认默认"))
	var cfg:=_section("项目更新策略","repeat")
	var current:String=data.get("permissions",{}).get("update","")
	_select(_row(cfg,"项目默认"),_opts(P.POLICIES,"按各预设默认"),current,func(key):
		host.edit("修改预设更新策略",func():
			if not data.has("permissions"):data.permissions={}
			data.permissions.update=key))
	S.note(cfg,"内部变量、共享信息、自由共享默认自动跟随，其他内置预设默认确认后更新。各状态可单独指定策略。权限变化将暂停自动跟随。")

func _default_preview():
	var scope:String=ui.pending_scope
	var target:String=ui.pending_id
	var card:=_section(scope+"   →   "+P.options(data).get(target,"创建时指定"),"inspect")
	var affected:=[]
	var blocked:=false
	var raw:=P.Library.index(data.objects)
	for state in P.states(data,true):
		if state.get("scope","全局")!=scope or state.get("access","")!="" or P.detached(state):continue
		var old:=P.preset_id(data,state)
		if P.policy(data,state)=="锁定版本":
			S.note(card,state.name+"   ·   保留已锁定的预设",S.SUB)
			affected.append([raw[state.id],old])
			continue
		if target=="":
			S.note(card,state.name+"   ·   请先为该状态指定预设",S.RED)
			blocked=true
			continue
		var next:Dictionary=state.duplicate()
		P.assign(data,next,target)
		var diff:=P.difference(P.rules(data,state),P.rules(data,next))
		S.note(card,state.name+"   ·   "+("权限不变" if diff.is_empty() else "，".join(diff)),S.GOLD)
		affected.append([raw[state.id],""])
	var actions:=_flow(card)
	S.btn(actions,"返回","back",_go.bind("项目默认"))
	if blocked:return
	S.btn(actions,"确认调整","check",func():
		ui.page="项目默认"
		host.edit("调整作用域默认预设",func():
			if not data.has("permissions"):data.permissions={}
			if not data.permissions.has("defaults"):data.permissions.defaults={}
			if target=="":data.permissions.defaults.erase(scope)
			else:data.permissions.defaults[scope]=target
			for pair in affected:
				if pair[1]!="":pair[0].access=pair[1]
				else:pair[0].access_version=0),"确认预览中的权限变化","primary")

func _test():
	var card:=_section("权限试算","play")
	var actors:={}
	var states:={}
	var raw:=P.Library.index(data.objects)
	for obj in data.objects:
		actors[obj.id]=obj
		if obj.has("template"):
			var resolved:=P.Library.resolve(obj.id,raw)
			if not resolved.is_empty():actors[obj.id]=resolved
		if obj.kind=="状态":states[obj.id]=obj.name
	if states.is_empty():S.note(card,"添加状态后，可在这里验证谁能读取或写入。");return
	if not states.has(ui.state):ui.state=states.keys()[0]
	if not actors.has(ui.actor):ui.actor=actors.keys()[0]
	var choices:={}
	for obj in actors.values():choices[obj.id]=obj.name+"   ·   "+obj.kind
	_select(_row(card,"目标状态"),states,ui.state,func(v):ui.state=v;refresh())
	_select(_row(card,"操作对象"),choices,ui.actor,func(v):ui.actor=v;refresh())
	var state:Dictionary=actors[ui.state]
	var actor:Dictionary=actors[ui.actor]
	S.note(card,"对象 ID   "+actor.id,S.FAINT)
	_summary(card,P.rules(data,state))
	var results:=_flow(card)
	for write in [false,true]:
		var ok:=P.allowed(data,state,actor,write)
		S.chip(results,("写入" if write else "读取")+("允许" if ok else "拒绝"),S.GREEN if ok else S.RED,"check" if ok else "cross")

func _file(save:bool):
	var dialog:=FileDialog.new()
	dialog.access=FileDialog.ACCESS_FILESYSTEM
	dialog.file_mode=FileDialog.FILE_MODE_SAVE_FILE if save else FileDialog.FILE_MODE_OPEN_FILE
	dialog.title="导出自定义权限预设" if save else "导入权限预设"
	dialog.filters=PackedStringArray(["*.json ; JSON"])
	add_child(dialog)
	if save:dialog.current_file="story_permissions.json"
	dialog.canceled.connect(dialog.queue_free)
	dialog.file_selected.connect(func(path):
		dialog.queue_free()
		if save:
			if path.get_extension().to_lower()!="json":path+=".json"
			if path==ProjectSettings.globalize_path(host.doc.path):host.notify("不能覆盖剧情库",S.RED);return
			var out:=FileAccess.open(path,FileAccess.WRITE)
			if not out:host.notify("导出失败，请检查目录与写入权限",S.RED);return
			out.store_string(JSON.stringify(P.export_presets(data),"\t"))
			out.flush()
			var ok:=out.get_error()==OK
			out.close()
			host.notify("已导出权限预设" if ok else "写入失败",S.GREEN if ok else S.RED)
		else:
			var input:=FileAccess.open(path,FileAccess.READ)
			if not input or input.get_length()>16777216:host.notify("文件不可读或超过 16 MB",S.RED);return
			var payload=JSON.parse_string(input.get_as_text())
			var plan:=P.import_plan(data,payload)
			if plan.error!="":host.notify(plan.error,S.RED);return
			ui.payload=payload
			_go("确认导入"))
	dialog.popup_centered_clamped(Vector2i(760,510))

func _import_preview():
	var plan:=P.import_plan(data,ui.payload)
	var card:=_section("导入预览","drop")
	S.btn(card,"取消","back",_go.bind("预设库"))
	if plan.error!="":S.note(card,plan.error,S.RED);return
	if plan.added.is_empty():S.note(card,"没有新增预设。重复且相同的版本已忽略。");return
	for id in plan.added:
		var entry:Dictionary=plan.presets[id]
		S.note(card,"%s    ·    %s    ·    %d 个版本"%[entry.name,id,entry.versions.size()])
	S.btn(card,"导入 %d 个预设"%plan.added.size(),"check",func():
		ui.page="预设库"
		ui.selected=plan.added.front()
		ui.erase("payload")
		host.edit("导入权限预设",func():
			if not data.has("permissions"):data.permissions={}
			data.permissions.presets=plan.presets.duplicate(true)),"合并预设，保留项目默认配置","primary")
