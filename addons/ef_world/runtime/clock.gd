@tool
extends RefCounted
## All inputs are seconds since the previous *online* update. No wall-clock
## timestamp enters a save or gets subtracted across a load boundary.

const DOMAINS := {
	"全局模拟":"", "世界日历":"", "环境":"世界日历", "世界事件":"全局模拟",
	"战斗":"全局模拟", "角色":"战斗", "出击":"", "撤离":"出击", "探索":"全局模拟",
	"任务":"出击", "剧情":"", "对话":"剧情", "演出":"剧情",
	"基地发展":"世界日历", "生产制造":"基地发展", "NPC 活动":"世界日历",
	"局部区域":"全局模拟", "界面":"", "调试":"", "自定义":""
}
const MODES := ["完全继承","独立运行","部分继承","仅继承减速","仅继承加速","条件继承"]
const SOURCES := ["游戏世界时间","游戏模拟时间","实际游玩时间","现实自然时间","服务器权威时间","自定义时间源"]
const POLICIES := ["跟随时间源","持续计时","手动控制","自定义策略",
	"标准任务","战斗计时","探索计时","剧情计时","出击计时","撤离计时","世界事件计时","基地发展计时"]
const CONTEXTS := ["游戏暂停","游戏失去焦点","场景加载","游戏流程切换",
	"背包界面","地图界面","任务界面","商店交易","基地管理",
	"NPC 对话","剧情选择","剧情演出","文本阅读","调查与解谜",
	"玩家倒地","玩家死亡","玩家失去控制","特殊交互",
	"指定事件控制","指定状态成立","指定任务阶段","自定义条件组合","调试暂停","自定义暂停来源"]
# One-based positions match the numbering of the 24 author-facing contexts.
const PAUSES := {
	"标准任务":[1,2,3,4,5,6,7,8,9,10,11,12,13,14,16,17],
	"战斗计时":[1,2,3,4,12,16,17],
	"探索计时":[1,2,3,4,5,6,7,8,9,10,11,12,13,15,16,17],
	"剧情计时":[1,2,3,4,5,6,7,8,9,15,16],
	"出击计时":[1,2,3,4,10,11,12,13,16,17],
	"撤离计时":[1,2,3,4,12,15,16,17],
	"世界事件计时":[1,2,3,4,12,17]
}
const READINESS := {
	"出击":"玩家操作", "任务":"玩家操作", "撤离":"撤离流程", "战斗":"战斗场景",
	"角色":"战斗场景", "探索":"探索能力", "剧情":"剧情环境", "对话":"对话界面",
	"演出":"剧情环境", "基地发展":"基地系统", "生产制造":"基地系统",
	"界面":"界面", "调试":"调试", "自定义":"自定义"
}
const SOURCE_DOMAINS := [
	["世界日历","环境","基地发展","生产制造","NPC 活动"],
	["全局模拟","世界事件","战斗","角色","探索","局部区域"],
	["任务","出击","撤离","剧情","对话","演出","自定义"],
	["界面","调试"]
]

var settings:Dictionary = {}
var timers:Dictionary = {}
var contexts:Dictionary = {}
var modifiers:Dictionary = {}
var elapsed:Dictionary = {}
var frozen := false
var restoring := false
var ready:Dictionary = {}
var _providers:Dictionary = {}
var _custom_contexts:Array = []
var _source_holds:Dictionary = {}
var _schema_errors:Array = []
var _nodes:Array = []
# The world calendar and the other domains advance even without a timer.
# Cache their scalar rates, avoiding a fresh trace for each domain every frame.
var _domain_rates:Dictionary = {}

func configure(data:Dictionary):
	_schema_errors.clear()
	_domain_rates.clear()
	_nodes = data.get("objects",[]) if data.get("objects") is Array else []
	var raw = data.get("time", {})
	if not raw is Dictionary: _schema_errors.append("时间配置需要对象")
	settings = raw.duplicate(true) if raw is Dictionary else {}
	for key in ["domains","policies","sources"]:
		if not settings.get(key) is Dictionary:
			if settings.has(key): _schema_errors.append("时间配置 %s 需要对象" % key)
			settings[key] = {}
	if not settings.get("contexts",[]) is Array:
		_schema_errors.append("自定义暂停场景需要数组")
		settings.contexts = []
	return self

func _init():
	configure({})

func domain_names() -> Array:
	return _merged_names(DOMAINS.keys(), settings.domains.keys())

func source_names() -> Array:
	return _merged_names(_merged_names(SOURCES, settings.sources.keys()), _providers.keys())

func policy_names() -> Array:
	return _merged_names(POLICIES, settings.policies.keys())

func context_names() -> Array:
	var names = settings.get("contexts", [])
	return _merged_names(_merged_names(CONTEXTS, _custom_contexts), names if names is Array else [])

func _merged_names(base:Array, extras:Array) -> Array:
	var result := base.duplicate()
	for entry in extras:
		if entry is String and not entry.is_empty() and not entry in result:
			result.append(entry)
	return result

func _number(value, fallback:float = 1.0) -> float:
	if (value is float or value is int) and is_finite(value) and value >= 0:
		return value
	return fallback

func _entry(group:String, key:String) -> Dictionary:
	var entry = settings[group].get(key, {})
	return entry if entry is Dictionary else {}

func validate(include_timers:bool = true) -> Array:
	var errors := _schema_errors.duplicate()
	if include_timers:
		for node in _nodes:
			if node is Dictionary and node.get("kind")=="计时":
				for error in timer_errors(node):
					errors.append("%s · %s" % [node.get("name",node.get("id","计时")),error])
	for context in settings.get("contexts",[]):
		if not context is String or context.strip_edges().is_empty() or context in CONTEXTS:
			errors.append("自定义暂停场景无效或与内置场景重名")
	for group in ["domains","policies","sources"]:
		for key in settings[group]:
			if not key is String or key.strip_edges().is_empty() or not settings[group][key] is Dictionary:
				errors.append("时间配置 %s 存在无效记录" % group)
				continue
			var entry:Dictionary = settings[group][key]
			if _number(entry.get("rate",1),-1) < 0:
				errors.append("%s 的倍率须为非负数" % key)
			if group == "domains":
				for field in ["parent","mode","condition","source","ready"]:
					if entry.has(field) and not entry[field] is String:
						errors.append("%s 的 %s 应为文本" % [key,field])
				if not entry.get("dynamic",true) is bool:
					errors.append("%s 的动态修正应为开关" % key)
				var config := domain_config(key)
				if not valid_parent(key,str(config.parent)): errors.append("%s 循环继承或缺少父级" % key)
				if config.mode not in MODES: errors.append("%s 的继承模式无效" % key)
				if config.mode != "独立运行" and str(config.parent).is_empty():
					errors.append("%s 未选择父级" % key)
				if config.source not in source_names(): errors.append("%s 时间源未注册" % key)
				if _number(entry.get("ratio",1),2.0) > 1.0: errors.append("%s 继承比例应在 0–100%%" % key)
				if config.mode == "条件继承" and config.condition not in context_names():
					errors.append("%s 尚未配置继承条件" % key)
			if group == "policies":
				if entry.get("base","自定义策略") not in POLICIES:
					errors.append("%s 的基础策略无效" % key)
				if not entry.get("overrides",{}) is Dictionary:
					errors.append("%s 的暂停规则需要对象" % key)
				else:
					for context in entry.get("overrides",{}):
						if not entry.overrides[context] is bool:
							errors.append("%s · %s 的规则必须为开关" % [key,context])
	return errors

func timer_errors(timer:Dictionary) -> Array:
	var errors := []
	if _number(timer.get("duration"),0.0)<=0.0: errors.append("时长须大于零")
	if timer.get("domain","任务") not in domain_names(): errors.append("时间域不存在")
	if timer.get("policy","标准任务") not in policy_names(): errors.append("暂停策略不存在")
	if timer.get("source","")!="" and timer.source not in source_names(): errors.append("时间源未注册")
	if _number(timer.get("rate",1),-1)<0: errors.append("独立倍率须为非负数")
	for key in ["owner","ready","area","instance"]:
		if timer.has(key) and not timer[key] is String: errors.append("无效的计时参数 · " + key)
	var custom = timer.get("overrides",{})
	if not custom is Dictionary:
		errors.append("暂停覆盖需要对象")
	else:
		for key in custom:
			if not custom[key] is bool or (key!="普通批量暂停" and key not in context_names()):
				errors.append("无效的暂停覆盖 · " + str(key))
	return errors

func domain_config(domain:String) -> Dictionary:
	var parent := str(DOMAINS.get(domain, ""))
	var source:String = SOURCES[2]
	for i in SOURCE_DOMAINS.size():
		if domain in SOURCE_DOMAINS[i]:
			source = SOURCES[i]
	var result := {"parent":parent, "source":source, "rate":1.0, "ratio":0.5,
		"mode":"独立运行" if parent.is_empty() else "完全继承", "condition":"", "dynamic":true,
		"ready":READINESS.get(domain,"世界模拟" if domain in DOMAINS else domain)}
	var entry := _entry("domains",domain)
	for field in ["parent","source","mode","condition","ready"]:
		if entry.get(field) is String: result[field] = entry[field]
	for field in ["rate","ratio"]: result[field] = _number(entry.get(field),result[field])
	if entry.get("dynamic") is bool: result.dynamic = entry.dynamic
	return result

func source_rate(source:String) -> float:
	return _number(_entry("sources", source).get("rate",1.0))

# A provider supplies the delta for a single online frame. Sample once even
# when several domains and multiple timers use the same external source.
func register_source(source:String, provider:Callable) -> bool:
	if source.strip_edges().is_empty() or not provider.is_valid():
		return false
	_providers[source] = provider
	return true

func register_context(context:String):
	if not context.is_empty() and not context in context_names():
		_custom_contexts.append(context)

func set_source_paused(source:String, paused:bool):
	if paused: _source_holds[source] = true
	else: _source_holds.erase(source)

func source_block(source:String) -> String:
	if _source_holds.has(source) or source_rate(source) == 0.0:
		return source + "已停止"
	if source in [SOURCES[0],SOURCES[1],SOURCES[2]] and contexts.has("游戏暂停"):
		return source + "已暂停"
	if source == SOURCES[2] and (contexts.has("游戏失去焦点") or contexts.has("场景加载")):
		return "未处于实际游玩中"
	if source not in [SOURCES[0],SOURCES[1],SOURCES[2],SOURCES[3]]:
		if not _providers.has(source) or not _providers[source].is_valid():
			return "等待接入 · " + source
	return ""

# provider_scope may be an event id or the current narrative owner. Closing one
# dialogue must not prematurely resume a different, nested dialogue.
func set_context(context:String, active:bool, provider_scope:String = ""):
	if active:
		if not contexts.has(context): contexts[context] = []
		if not contexts[context].has(provider_scope):
			contexts[context].append(provider_scope)
			_domain_rates.clear()
	elif contexts.has(context) and contexts[context].has(provider_scope):
		contexts[context].erase(provider_scope)
		_domain_rates.clear()
		if contexts[context].is_empty(): contexts.erase(context)

func policy_base(policy:String) -> String:
	var base := str(_entry("policies",policy).get("base",policy))
	return base if base in POLICIES else "自定义策略"

func responds(policy:String, context:String, timer:Dictionary = {}) -> bool:
	var overrides = timer.get("overrides",{})
	if overrides is Dictionary and overrides.get(context) is bool: return overrides[context]
	var custom = _entry("policies",policy).get("overrides",{})
	if custom is Dictionary and custom.get(context) is bool: return custom[context]
	var base := policy_base(policy)
	if context == "普通批量暂停": return base not in ["持续计时","手动控制"]
	if context in ["指定事件控制","调试暂停"]: return true
	if base == "剧情计时" and context in ["NPC 对话","剧情选择","剧情演出","文本阅读","调查与解谜","玩家失去控制"]:
		for owner in contexts.get(context, []):
			if owner != "" and owner != timer.get("owner",""):
				return true
	return CONTEXTS.find(context) + 1 in PAUSES.get(base,[])

func create(id:String, config:Dictionary) -> Dictionary:
	if id.strip_edges().is_empty(): return {}
	var timer := config.duplicate(true)
	timer.merge({"domain":"任务","policy":"标准任务","owner":"","rate":1.0,"tags":[]})
	if timer.get("source","")=="": timer.erase("source")
	if timer.get("ready","")=="": timer.erase("ready")
	timer.duration = _number(timer.get("duration",0.0),0.0)
	timer.remaining = timer.duration
	timer.running = false
	timer.holds = {}
	timers[id] = timer
	return timer

func start(id:String, config:Dictionary = {}) -> Dictionary:
	if not config.is_empty() or not timers.has(id): create(id,config)
	if not timers.has(id): return {}
	timers[id].running = true
	return timers[id]

func stop(id:String):
	if timers.has(id): timers[id].running = false

func reset(id:String):
	if timers.has(id): timers[id].remaining = timers[id].duration

func restart(id:String):
	if timers.has(id):
		reset(id)
		start(id)

func cancel(id:String):
	timers.erase(id)
	for key in modifiers.keys():
		if modifiers[key].get("timer","") == id: remove_modifier(key)

func pause(id:String, reason:String = "手动"):
	if timers.has(id): timers[id].holds[reason] = true

func resume(id:String, reason:String = "手动"):
	if timers.has(id): timers[id].holds.erase(reason)

func batch(filter:Dictionary, reason:String, paused:bool, authorized:bool = false):
	for id in timers:
		var timer:Dictionary = timers[id]
		var match_filter := true
		for key in filter:
			if key == "tag":
				if filter[key] not in timer.tags: match_filter = false
			elif timer.get(key) != filter[key]:
				match_filter = false
		if not match_filter: continue
		var token := "批量 · " + reason
		if not paused: resume(id,token)
		elif responds(timer.policy, "指定事件控制" if authorized else "普通批量暂停", timer):
			pause(id,token)

func reasons(id:String) -> Array:
	if not timers.has(id): return ["未创建"]
	var timer:Dictionary = timers[id]
	var result:Array = timer.holds.keys()
	if not timer.running: result.append("未启动")
	for item in contexts:
		if responds(timer.policy,item,timer): result.append(item)
	var config := domain_config(timer.domain)
	var wait := str(timer.get("ready",config.ready))
	if frozen: result.append("离线冻结")
	elif restoring and not ready.get(wait,false): result.append("等待恢复 · " + wait)
	var source := str(timer.get("source",config.source))
	var block := source_block(source)
	if not block.is_empty(): result.append(block)
	return result

# Modifier values compose multiplicatively. Temporary inheritance changes use
# the last active patch and restore naturally when that patch is removed.
func add_modifier(key:String, change:Dictionary) -> bool:
	if key.is_empty() or (change.has("rate") and _number(change.rate,-1) < 0): return false
	if _number(change.get("ratio",1),2.0) > 1.0 or change.get("mode","完全继承") not in MODES: return false
	var domain := str(change.get("domain",""))
	if domain != "" and domain not in domain_names(): return false
	if change.has("parent") and (domain == "" or not change.parent is String or not valid_parent(domain,change.parent)): return false
	_domain_rates.clear()
	modifiers.erase(key)
	modifiers[key] = change.duplicate(true)
	return true

func remove_modifier(key:String):
	_domain_rates.clear()
	modifiers.erase(key)

func valid_parent(domain:String, parent:String) -> bool:
	var pending := [parent]
	var seen := {}
	var names := domain_names()
	while not pending.is_empty():
		var current:String = pending.pop_back()
		if current.is_empty() or seen.has(current): continue
		if current == domain or current not in names: return false
		seen[current] = true
		pending.append(str(domain_config(current).parent))
		for change in modifiers.values():
			if change.get("domain","") == current and change.has("parent"):
				pending.append(str(change.parent))
	return true

func _matches(change:Dictionary, id:String, timer:Dictionary) -> bool:
	if change.has("timer") and change.timer != id: return false
	for key in ["instance","area","owner"]:
		if change.has(key) and change[key] != timer.get(key): return false
	if change.has("tag") and change.tag not in timer.get("tags",[]): return false
	var condition := str(change.get("when",""))
	return condition.is_empty() or contexts.has(condition)

func _inherit(parent:float, config:Dictionary) -> float:
	match config.mode:
		"完全继承": return parent
		"部分继承": return lerpf(1.0,parent,clampf(_number(config.ratio),0.0,1.0))
		"仅继承减速": return minf(parent,1.0)
		"仅继承加速": return maxf(parent,1.0)
		"条件继承": return parent if contexts.has(config.condition) else 1.0
	return 1.0

func explain(domain:String, id:String = "", overrides:Dictionary = {}) -> Dictionary:
	var timer:Dictionary = timers.get(id,overrides)
	var names := domain_names()
	var chain := []
	var trace := []
	var visited := {}
	var current := domain
	while not current.is_empty():
		if current in visited or current not in names:
			return {"rate":0.0,"trace":trace,"error":"循环或未知时间域 · " + current}
		visited[current] = true
		var config := domain_config(current)
		var changes := []
		var own_rate := _number(config.rate)
		if config.dynamic:
			for key in modifiers:
				var change:Dictionary = modifiers[key]
				if change.get("domain","") != current or not _matches(change,id,timer): continue
				for field in ["parent","mode","ratio","condition"]:
					if change.has(field): config[field] = change[field]
				own_rate *= _number(change.get("rate",1.0))
				changes.append(key)
		chain.push_front({"domain":current, "config":config, "own":own_rate, "changes":changes})
		current = "" if config.mode == "独立运行" else str(config.parent)
	var rate := 1.0
	for layer in chain:
		var inherited := _inherit(rate,layer.config)
		rate = inherited * layer.own
		trace.append({"domain":layer.domain, "inherited":inherited,"own":layer.own,
			"rate":rate,"changes":layer.changes,"mode":layer.config.mode})
	var local := _number(timer.get("rate",1.0))
	var changes := []
	for key in modifiers:
		var change:Dictionary = modifiers[key]
		if change.get("domain","") != "" or not _matches(change,id,timer): continue
		local *= _number(change.get("rate",1.0))
		changes.append(key)
	# The source scale is applied exactly once, outside the parent-domain chain.
	var source := str(timer.get("source",""))
	if source.is_empty(): source = domain_config(domain).source
	var final_rate := rate * local * source_rate(source)
	return {"rate":final_rate if is_finite(final_rate) else 0.0,"domain_rate":rate,
		"local":local,"changes":changes,"trace":trace,"source":source,"error":""}

func tick(delta:float) -> Array:
	var expired := []
	if frozen or not is_finite(delta) or delta <= 0.0: return expired
	var samples := {}
	for source in source_names():
		if not source_block(source).is_empty(): continue
		var sample := delta
		if _providers.has(source):
			if not _providers[source].is_valid(): continue
			sample = _number(_providers[source].call(delta),0.0)
		samples[source] = sample
	for domain in domain_names():
		var config := domain_config(domain)
		if restoring and not ready.get(config.ready,false): continue
		if contexts.has("调试暂停") and domain not in ["界面","调试"]: continue
		if not samples.has(config.source): continue
		if not _domain_rates.has(domain): _domain_rates[domain] = explain(domain).rate
		var total:float = elapsed.get(domain,0.0) + samples[config.source] * _domain_rates[domain]
		if is_finite(total): elapsed[domain] = total
	for id in timers.keys():
		if not reasons(id).is_empty(): continue
		var timer:Dictionary = timers[id]
		var detail := explain(timer.domain,id)
		var advance:float = samples.get(detail.get("source",""),0.0) * detail.rate
		if advance <= 0.0 or not is_finite(advance): continue
		timer.remaining = maxf(0.0,timer.remaining - advance)
		if timer.remaining <= 0.000000001:
			expired.append(id)
			cancel(id)
	return expired

func freeze():
	frozen = true

func thaw(ready_contexts:Dictionary = {}):
	frozen = false
	restoring = true
	ready = ready_contexts.duplicate()

func set_ready(context:String, value:bool = true):
	ready[context] = value

func finish_restore():
	frozen = false
	restoring = false
	ready.clear()

func snapshot() -> Dictionary:
	return {"timers":timers,"contexts":contexts,"modifiers":modifiers,"elapsed":elapsed,
		"frozen":frozen,"restoring":restoring,"ready":ready,"source_holds":_source_holds}.duplicate(true)

func valid_snapshot(snap:Dictionary) -> bool:
	for field in ["timers","contexts","modifiers","elapsed","ready","source_holds"]:
		if not snap.get(field) is Dictionary: return false
	for field in ["frozen","restoring"]:
		if not snap.get(field) is bool: return false
	for id in snap.timers:
		var timer = snap.timers[id]
		if not id is String or not timer is Dictionary or not timer_errors(timer).is_empty(): return false
		if not timer.has_all(["domain","policy","tags","duration"]): return false
		if not timer.get("holds") is Dictionary or not timer.get("running") is bool: return false
		if not timer.tags is Array: return false
		var left := _number(timer.get("remaining"),-1.0)
		if left<0.0 or left>timer.duration: return false
	for value in snap.elapsed.values():
		if _number(value,-1.0)<0: return false
	for context in snap.contexts:
		if not context is String or not snap.contexts[context] is Array: return false
		for provider in snap.contexts[context]:
			if not provider is String: return false
	for value in snap.ready.values():
		if not value is bool: return false
	for patch in snap.modifiers.values():
		if not patch is Dictionary: return false
	return true

func restore(snap:Dictionary, freeze_on_load:bool = false) -> bool:
	if not valid_snapshot(snap): return false
	_domain_rates.clear()
	var state := snap.duplicate(true)
	timers = state.get("timers",{})
	contexts = state.get("contexts",{})
	modifiers = state.get("modifiers",{})
	elapsed = state.get("elapsed",{})
	_source_holds = state.get("source_holds",{})
	frozen = freeze_on_load or state.get("frozen",false)
	restoring = state.get("restoring",false)
	ready = state.get("ready",{})
	return true
