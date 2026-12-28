@tool
extends RefCounted
## Published revisions capture their parent's effective rules. Updating a parent
## cannot silently grant permissions to its children or to pinned states.
const Library=preload("library.gd")
const SCOPES := ["全局","篇章","剧情线","地区","地图","场景区域","任务","事件","实例","任务阶段","对话","演出","自定义"]
const DEFAULTS := ["世界事实","共享信息","共享信息","共享信息","共享信息","共享信息","内部变量","内部变量","内部变量","内部变量","内部变量","内部变量",""]
const BUILTIN := {
	"内部变量":["内部","内部","基础","仅所属范围内的对象可读写"],
	"共享信息":["公开","内部","基础","公开读取，所属范围内可写"],
	"世界事实":["公开","指定来源","世界","公开读取，指定来源可写"],
	"受控状态":["指定范围","指定来源","世界","限制读取范围和写入来源"],
	"事件驱动":["公开","指定事件","世界","只允许指定事件写入"],
	"自由共享":["公开","公开","基础","所有对象均可读写"],
	"只读数据":["公开","禁止","系统","运行时禁止写入"],
	"系统托管":["指定范围","指定系统","系统","按配置读取，只允许指定系统写入"]
}
const MODES := {"read":["公开","内部","指定范围","禁止"],"write":["公开","内部","指定来源","指定事件","指定系统","禁止"]}
const LISTS := ["readers","writers","deny_readers","deny_writers"]
const POLICIES := ["自动跟随","确认后更新","锁定版本"]

static func _custom(data:Dictionary)->Dictionary:
	var p = data.get("permissions",{})
	if p is Dictionary and p.get("presets") is Dictionary:return p.presets
	return {}

static func options(data:Dictionary)->Dictionary:
	var out := {}
	for id in BUILTIN:out[id]=id
	for id in _custom(data):
		var preset = _custom(data)[id]
		if not BUILTIN.has(id) and preset is Dictionary and preset.get("name") is String:
			out[id]=preset.name
	return out

static func default_id(data:Dictionary,scope:String)->String:
	var idx:=SCOPES.find(scope)
	if idx<0:return ""
	var p = data.get("permissions",{})
	if p is Dictionary and p.get("defaults") is Dictionary:
		return str(p.defaults.get(scope,DEFAULTS[idx]))
	return DEFAULTS[idx]

static func detached(state:Dictionary)->bool:
	return state.get("access_snapshot") is Dictionary and not state.access_snapshot.is_empty()

static func preset_id(data:Dictionary,state:Dictionary)->String:
	if detached(state):return ""
	var named:=str(state.get("access",""))
	return named if named!="" else default_id(data,state.get("scope","全局"))

static func revisions(data:Dictionary,id:String)->Array:
	if BUILTIN.has(id):
		var b:Array=BUILTIN[id]
		return [{"version":1,"name":id,"category":b[2],"description":b[3],"base":"","rules":{"read":b[0],"write":b[1]},"overrides":{},"note":"内置预设"}]
	var item = _custom(data).get(id)
	if item is Dictionary and item.get("versions") is Array:return item.versions
	return []

static func revision(data:Dictionary,id:String,version:=0)->Dictionary:
	var versions:=revisions(data,id)
	var index:=versions.size()-1 if version==0 else version-1
	if index>=0 and index<versions.size() and versions[index] is Dictionary:return versions[index]
	return {}

static func rules(data:Dictionary,state:Dictionary)->Dictionary:
	var version=state.get("access_version",0)
	if typeof(version) not in [TYPE_INT,TYPE_FLOAT] or version<0 or int(version)!=version:return {}
	if not state.get("access_snapshot",{}) is Dictionary:return {}
	var base = state.get("access_snapshot")
	if not detached(state):
		base=revision(data,preset_id(data,state),int(version)).get("rules")
	if not base is Dictionary or not state.get("access_override",{}) is Dictionary:return {}
	var result:Dictionary=base.merged(state.get("access_override",{}),true)
	for key in MODES:
		if result.get(key) not in MODES[key]:return {}
	for key in LISTS:
		if not state.get(key,[]) is Array or not result.get(key,[]) is Array:return {}
		result[key]=result.get(key,[])+state.get(key,[])
	return result

static func _contains(ids:Array,id)->bool:
	return id is String and not id.is_empty() and id in ids

static func allowed(data:Dictionary,state:Dictionary,actor:Dictionary,write:bool)->bool:
	var resolved:=rules(data,state)
	var mode=resolved.get("write" if write else "read","禁止")
	if mode=="禁止":return false
	var members:Array=resolved.get("writers" if write else "readers",[])
	var denied:Array=resolved.get("deny_writers" if write else "deny_readers",[])
	var id=actor.get("id","")
	var scope=actor.get("scope_id","")
	var event=actor.get("event_id",actor.get("event",id if actor.get("kind")=="事件" else ""))
	var system=actor.get("system_id",actor.get("system",id if actor.get("kind")=="系统" else ""))
	for source in [id,scope,event,system]:
		if _contains(denied,source):return false
	match mode:
		"公开":return true
		"指定事件":return _contains(members,event) or (actor.get("kind")=="事件" and _contains(members,id))
		"指定系统":return _contains(members,system) or (actor.get("kind")=="系统" and _contains(members,id))
		"指定来源":return _contains(members,id)
		"指定范围":return _contains(members,id) or _contains(members,scope)
		"内部":
			var branch=state.get("scope_id","")
			var owner=state.get("owner","")
			return _contains(members,id) or _contains([branch,owner],id) or _contains([branch],scope)
	return false

static func policy(data:Dictionary,state:Dictionary)->String:
	if detached(state):return "独立配置"
	if state.get("access_update") in POLICIES:return state.access_update
	var p=data.get("permissions",{})
	if p is Dictionary and p.get("update") in POLICIES:return p.update
	var id:=preset_id(data,state)
	var rev:=revision(data,id)
	if rev.get("update") in POLICIES:return rev.update
	return POLICIES[0] if id in ["内部变量","共享信息","自由共享"] else POLICIES[1]

static func states(data:Dictionary,resolved:=false)->Array:
	var result:=[]
	var raw:={}
	for obj in data.get("objects",[]):
		if not obj is Dictionary or obj.get("kind")!="状态":continue
		if resolved and obj.get("template","")!="":
			if raw.is_empty():raw=Library.index(data.objects)
			var instance:=Library.resolve(obj.id,raw)
			if not instance.is_empty():
				result.append(instance)
				continue
		result.append(obj)
	return result

static func uses(data:Dictionary,id:String)->Array:
	return states(data,true).filter(func(state):return preset_id(data,state)==id)

static func _check_rules(value,partial:=false)->String:
	if not value is Dictionary:return "规则格式错误"
	for key in MODES:
		if partial and not value.has(key):continue
		if value.get(key) not in MODES[key]:return "未知的%s权限"%("读取" if key=="read" else "写入")
	for key in value:
		if key in MODES:continue
		if key not in LISTS or not value[key] is Array:return "名单格式错误 · "+str(key)
		for source in value[key]:
			if not source is String or source.strip_edges().is_empty():return "名单中需要有效 ID"
	return ""

static func _check_base(data:Dictionary,id:String,base:String)->String:
	var seen:={id:true}
	while not base.is_empty():
		if seen.has(base):return "不能循环继承 · "+base
		seen[base]=true
		var parent:=revision(data,base)
		if parent.is_empty() or not parent.get("base") is String:return "找不到父预设 · "+base
		base=parent.base
	return ""

static func _check_spec(data:Dictionary,id:String,spec:Dictionary,historical:=false)->String:
	if id in BUILTIN:return "内置预设只能复制或派生"
	if id.is_empty() or id.length()>96 or id.contains(" "):return "请输入不含空格的预设 ID"
	for field in ["name","category","description","note","base"]:
		if not spec.get(field,"") is String:return "预设字段格式错误 · "+field
	if str(spec.get("name","")).strip_edges().is_empty():return "请填写预设名称"
	if spec.get("update",POLICIES[1]) not in POLICIES:return "无效的更新方式"
	var parent:=str(spec.get("base",""))
	var error:="" if historical else _check_base(data,id,parent)
	if error!="":return error
	return _check_rules(spec.get("overrides",{}),not parent.is_empty())

static func difference(before:Dictionary,after:Dictionary)->Array:
	var changes:=[]
	var names:={"read":"读取","write":"写入","readers":"允许读取","writers":"允许写入","deny_readers":"拒绝读取","deny_writers":"拒绝写入"}
	for key in names:
		var old=before.get(key,[] if key in LISTS else "")
		var new=after.get(key,[] if key in LISTS else "")
		if old!=new:changes.append("%s   %s → %s"%[names[key],old,new])
	return changes

## Preview and publication share one plan. Rule changes that affect a state's
## effective access in either direction require explicit review.
static func preview(data:Dictionary,id:String,spec:Dictionary)->Dictionary:
	var error:=_check_spec(data,id,spec)
	if error!="":return {"error":error}
	var base:=str(spec.get("base",""))
	var parent:=revision(data,base,int(spec.get("restore_parent",0)))
	if base!="" and parent.is_empty():return {"error":"指定父版本不存在"}
	var changes:Dictionary=spec.get("overrides",{}).duplicate(true)
	var resolved:Dictionary=parent.get("rules",{}).merged(changes,true)
	error=_check_rules(resolved)
	if error!="":return {"error":error}
	var next:={"version":revisions(data,id).size()+1,"name":spec.name.strip_edges(),
		"category":str(spec.get("category","自定义")).strip_edges(),"description":spec.get("description",""),
		"base":base,"base_version":int(parent.get("version",0)),"overrides":changes,
		"rules":resolved,"update":spec.get("update",POLICIES[1]),"note":spec.get("note","")}
	var impact:=[]
	for state in uses(data,id):
		var old:=int(state.get("access_version",0))
		if old==0:old=next.version-1
		var future:Dictionary=state.duplicate()
		future.access_snapshot=resolved
		var diff:=difference(rules(data,state),rules(data,future))
		var mode:=policy(data,state)
		var auto:=mode==POLICIES[0] and diff.is_empty()
		var status:="自动更新" if auto else ("锁定版本" if mode==POLICIES[2] else ("权限变化，暂停跟随" if mode==POLICIES[0] else "等待确认"))
		impact.append({"id":state.id,"name":state.get("name",state.id),"version":old,"diff":diff,"auto":auto,"status":status})
	var children:=[]
	for child in _custom(data):
		if revision(data,child).get("base")==id:children.append(revision(data,child).name)
	return {"error":"","revision":next,"impact":impact,"children":children,"diff":difference(revision(data,id).get("rules",{}),resolved)}

static func publish(data:Dictionary,id:String,spec:Dictionary)->String:
	var plan:=preview(data,id,spec)
	if plan.error!="":return plan.error
	if not data.has("permissions"):data.permissions={}
	if not data.permissions.has("presets"):data.permissions.presets={}
	var versions:=revisions(data,id).duplicate()
	versions.append(plan.revision)
	data.permissions.presets[id]={"name":plan.revision.name,"versions":versions}
	var by_id:={}
	for row in plan.impact:by_id[row.id]=row
	for state in states(data):
		if by_id.has(state.id):
			var row:Dictionary=by_id[state.id]
			var version:int=versions.size() if row.auto else row.version
			# A template instance needs only an explicit version pin when its
			# policy actually differs from that of its parent.
			if state.get("template","")!="" and not state.has("access_version"):
				var inherited=by_id.get(state.template)
				if inherited!=null and (versions.size() if inherited.auto else inherited.version)==version:continue
			state.access_version=version
	return ""

static func assign(data:Dictionary,state:Dictionary,id:String,update:="",version:=0)->String:
	var target:=id if id!="" else default_id(data,state.get("scope","全局"))
	var rev:=revision(data,target,version)
	if rev.is_empty():return "请为作用域指定有效预设"
	if update!="" and update not in POLICIES:return "无效的更新方式"
	state.erase("access_snapshot")
	state.access=id
	state.access_version=int(rev.version)
	state.access_update=update
	return ""

static func detach(data:Dictionary,state:Dictionary)->String:
	var current:=revision(data,preset_id(data,state),int(state.get("access_version",0)))
	if current.is_empty():return "没有可解除的预设"
	state.access_snapshot=current.rules.duplicate(true)
	state.access=""
	state.erase("access_version")
	state.erase("access_update")
	return ""

static func validate(data:Dictionary)->Array[String]:
	var errors:Array[String]=[]
	var p=data.get("permissions",{})
	if not p is Dictionary or not p.get("presets",{}) is Dictionary or not p.get("defaults",{}) is Dictionary:
		errors.append("权限配置格式错误")
		return errors
	if p.get("update","")!="" and p.update not in POLICIES:errors.append("项目默认更新方式无效")
	for id in _custom(data):
		var item=_custom(data)[id]
		if not id is String or not item is Dictionary or not item.get("name") is String or revisions(data,id).is_empty():
			errors.append("权限预设格式错误 · "+str(id))
			continue
		for i in revisions(data,id).size():
			var rev:=revision(data,id,i+1)
			var issue:=_check_spec(data,id,rev,i+1<revisions(data,id).size())
			if issue=="" and not rev.has_all(["name","category","description","base","overrides","note","update","base_version"]):
				issue="版本字段不完整"
			if issue=="" and not rev.overrides is Dictionary:issue="覆盖规则格式有误"
			if issue=="" and rev.get("version")!=i+1:issue="版本序号错误"
			if issue=="" and i+1==revisions(data,id).size() and rev.name!=item.name:issue="当前名称与最新版本不一致"
			if issue=="":issue=_check_rules(rev.get("rules"))
			if issue=="" and not rev.get("base","").is_empty():
				if typeof(rev.get("base_version")) not in [TYPE_INT,TYPE_FLOAT]:issue="父版本号无效"
				else:
					var parent:=revision(data,rev.base,int(rev.base_version))
					if parent.is_empty() or not parent.get("rules") is Dictionary or rev.base_version!=parent.get("version"):
						issue="父版本不存在"
					elif parent.rules.merged(rev.overrides,true)!=rev.rules:issue="继承规则与版本不一致"
			elif issue=="" and rev.rules!=rev.overrides:issue="版本规则与覆盖不一致"
			if issue!="":errors.append("%s v%d · %s"%[id,i+1,issue])
	for scope in p.get("defaults",{}):
		if not scope in SCOPES or revision(data,str(p.defaults[scope])).is_empty():errors.append("作用域默认预设无效 · "+str(scope))
	for state in states(data,true):
		var issue:=""
		if not state.get("scope","全局") in SCOPES:issue="作用域无效"
		elif state.get("access_update","")!="" and state.access_update not in POLICIES:issue="更新方式无效"
		elif rules(data,state).is_empty():issue="缺少有效权限预设或版本"
		else:issue=_check_rules(rules(data,state))
		if issue!="":errors.append("%s · %s"%[state.get("name",state.get("id","状态")),issue])
	return errors

static func export_presets(data:Dictionary)->Dictionary:
	return {"format":"story.permissions","version":1,"presets":_custom(data).duplicate(true)}

## Imports are additive. Existing histories cannot be truncated or replaced by
## an imported file. Equivalent presets are reused as dependencies.
static func import_plan(data:Dictionary,payload)->Dictionary:
	if not payload is Dictionary or payload.get("format")!="story.permissions" or payload.get("version")!=1 or not payload.get("presets") is Dictionary:
		return {"error":"请使用版本 1 的剧情权限预设文件"}
	var merged:=_custom(data).duplicate()
	var added:=[]
	for id in payload.presets:
		if id in BUILTIN:return {"error":"导入不能替换内置预设"}
		if merged.has(id):
			if JSON.parse_string(JSON.stringify(merged[id]))!=JSON.parse_string(JSON.stringify(payload.presets[id])):
				return {"error":"同名预设存在不同历史，已取消导入 · "+str(id)}
			continue
		merged[id]=payload.presets[id]
		added.append(id)
	var issues:=validate({"permissions":{"presets":merged}})
	if not issues.is_empty():return {"error":issues.front()}
	return {"error":"","added":added,"presets":merged}
