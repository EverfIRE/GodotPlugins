@tool
extends RefCounted
## Inspector fields receive resolved template data. Only explicit changes
## belong on the selected instance in doc.raw.
const S=preload("../skin.gd")
const P=preload("res://addons/ef_world/runtime/permissions.gd")
const TITLES:={"read":"读取","write":"写入","readers":"附加读者","writers":"附加写入来源","deny_readers":"拒绝读取","deny_writers":"拒绝写入"}

static func _picker(host,parent:Control,caption:String,options:Dictionary,key:String,fn:Callable)->Button:
	var row:=S.row(parent,6)
	S.label(row,caption,13,S.SUB).custom_minimum_size.x=54
	var button:=S.btn(row,options.get(key,"请选择"),"down",Callable(),options.get(key,key),"outline")
	S.fill(button)
	button.clip_text=true
	button.alignment=HORIZONTAL_ALIGNMENT_LEFT
	button.icon_alignment=HORIZONTAL_ALIGNMENT_RIGHT
	button.pressed.connect(func():host.ui.choices(button,options,fn,key,true))
	return button

static func _write(host,state:Dictionary,key:String,value,label:String):
	host.edit(label,func():host.doc.raw[state.id][key]=value)

static func _preset(host,state:Dictionary,id:String,version:=0):
	var next:=state.duplicate(true)
	var error:=P.assign(host.doc.data,next,id,next.get("access_update",""),version)
	if error!="":host.notify(error,S.RED);return
	var diff:=P.difference(P.rules(host.doc.data,state),P.rules(host.doc.data,next))
	var apply:=func():
		host.edit("调整状态权限预设",func():
			var row:Dictionary=host.doc.raw[state.id]
			for key in ["access","access_version","access_update"]:row[key]=next[key]
			row.erase("access_snapshot")
			if row.get("template","")!="":row.access_snapshot={})
	if diff.is_empty():apply.call()
	else:host.ui.confirm("确认权限调整","\n".join(diff),"应用调整",apply)

static func _override(host,state:Dictionary,key:String,value:String):
	var changes:Dictionary=state.get("access_override",{}).duplicate(true)
	if value=="":changes.erase(key)
	else:changes[key]=value
	_write(host,state,"access_override",changes,"调整状态"+TITLES[key]+"权限")

static func _list(host,parent:VBoxContainer,state:Dictionary,key:String,opts:Dictionary):
	var entries:Array=state.get(key,[])
	var top:=S.row(parent,4)
	S.cut(S.label(top,"%s  ·  %d"%[TITLES[key],entries.size()],13,S.INK,true))
	var available:=opts.duplicate()
	for id in entries:available.erase(id)
	var add:=func(value:String):
		var next:=entries.duplicate()
		for entry in value.replace("，",",").split(",",false):
			var trimmed:=entry.strip_edges()
			if trimmed!="" and trimmed not in next:next.append(trimmed)
		if entries==next:host.notify("请输入新的来源 ID",S.GOLD);return
		_write(host,state,key,next,"添加"+TITLES[key])
	var pick:=S.btn(top,"选取","plus",Callable(),"从内容库选择对象","tint",S.ACCENT,26)
	pick.disabled=available.is_empty()
	pick.pressed.connect(func():host.ui.choices(pick,available,add,"",true))
	for id in entries:
		var row:=S.row(parent,4)
		var label:=S.cut(S.label(row,opts.get(id,str(id)),13,S.SUB))
		label.tooltip_text=str(id)
		label.mouse_filter=Control.MOUSE_FILTER_PASS
		S.btn(row,"","minus",func():
			var next:=entries.duplicate()
			next.erase(id)
			_write(host,state,key,next,"移除"+TITLES[key]),"从"+TITLES[key]+"中移除 "+str(id),"quiet",S.SUB,24)
	var input:=S.row(parent,4)
	var field:=S.entry(input,"","输入 ID，可用逗号分隔",true)
	field.text_submitted.connect(add)
	S.btn(input,"","check",func():add.call(field.text),"添加 ID   Enter","outline")

static func render(host,parent:VBoxContainer,state:Dictionary):
	var data:Dictionary=host.doc.data
	var selected:=P.preset_id(data,state)
	var profile:=P.revision(data,selected,int(state.get("access_version",0)))
	var detached:=P.detached(state)
	var base:Dictionary=state.access_snapshot if detached else profile.get("rules",{})
	var resolved:=P.rules(data,state)
	var opts:=P.options(data)
	var default:=P.default_id(data,state.get("scope","全局"))
	var choices:={"":"默认 · "+str(opts.get(default,"需指定"))}.merged(opts)
	var title:=S.row(parent,6)
	S.icon(title,"shield",S.ACCENT)
	S.cut(S.label(title,"状态权限",15,S.INK,true))
	var pick:=_picker(host,parent,"预设",choices,state.get("access",""),func(key):_preset(host,state,key))
	if detached:pick.text="独立配置 · 重新关联"
	if resolved.is_empty():
		S.note(parent,"请指定有效的预设。未配置时拒绝读取与写入。",S.RED)
		return
	var folds:bool=host.inspector.has_method("fold")
	var latest:=P.revisions(data,selected).size()
	var pending:bool=not detached and profile.get("version",0)<latest
	if not detached and (not folds or host.inspector.fold(parent,state,"permission_version","v%d   ·   %s%s"%[profile.version,P.policy(data,state),"   有更新" if pending else ""],pending)):
		var versions:={}
		for entry in P.revisions(data,selected):
			versions[str(int(entry.version))]="v%d    %s"%[entry.version,entry.note]
		if versions.size()>1:
			_picker(host,parent,"版本",versions,str(int(profile.version)),func(key):_preset(host,state,state.get("access",""),int(key)))
			if profile.version<versions.size():S.note(parent,"有新版本 v%d，可从版本菜单预览差异后更新。"%versions.size(),S.GOLD)
		var inherit:=state.duplicate()
		inherit.erase("access_update")
		var policies:={"":"默认 · "+P.policy(data,inherit)}
		for policy in P.POLICIES:policies[policy]=policy
		_picker(host,parent,"更新",policies,state.get("access_update",""),func(key):
			host.edit("调整预设更新策略",func():
				host.doc.raw[state.id].access_update=key
				host.doc.raw[state.id].access_version=int(profile.version)))
		S.btn(parent,"解除关联，保留当前规则","minus",func():
			host.edit("解除预设关联",func():
				var row:Dictionary=host.doc.raw[state.id]
				row.access_snapshot=base.duplicate(true)
				row.access=""
				row.access_version=0
				row.access_update=""),"独立配置不再跟随预设更新","ink",S.SUB,27)
	S.note(parent,"读取 · %s      写入 · %s"%[resolved.read,resolved.write],S.ACCENT)
	if resolved.write in ["指定来源","指定系统","指定事件"] and resolved.writers.is_empty():
		S.note(parent,"还没有获准写入的来源，请在下方添加。",S.GOLD)
	if "内部" in [resolved.read,resolved.write] and state.get("scope_id","")=="":
		S.note(parent,"尚未指定所属范围，空范围不会互相授权。",S.GOLD)
	var changes:Dictionary=state.get("access_override",{})
	if not folds or host.inspector.fold(parent,state,"permission_override","单独覆盖   ·   %d 项"%changes.size(),not changes.is_empty()):
		for key in P.MODES:
			var modes:={"":"继承 · "+base[key]}
			for mode in P.MODES[key]:modes[mode]=mode
			_picker(host,parent,TITLES[key]+"覆盖",modes,changes.get(key,""),func(value):_override(host,state,key,value))
		if not changes.is_empty():
			S.btn(parent,"恢复全部继承","undo",_write.bind(host,state,"access_override",{},"恢复继承权限"),"移除本状态的规则覆盖，保留附加名单")
	S.note(parent,"附加名单与预设一起生效。拒绝优先，运行时禁止的操作不能由名单放行。")
	var objects:={}
	for obj in host.doc.objects.values():objects[obj.id]=obj.name+" · "+obj.kind
	for key in P.LISTS:
		var open:bool=not resolved[key].is_empty() or (key=="readers" and resolved.read=="指定范围") or (key=="writers" and resolved.write in ["指定来源","指定事件","指定系统"])
		if folds and not host.inspector.fold(parent,state,"permission_"+key,"%s   ·   %d 项"%[TITLES[key],resolved[key].size()],open):continue
		var inherited:Array=changes.get(key,base.get(key,[]))
		if not inherited.is_empty():S.note(parent,TITLES[key]+"规则内已有   "+"、".join(inherited),S.FAINT)
		_list(host,parent,state,key,objects)
