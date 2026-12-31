@tool
extends RefCounted
## Pure evaluation for both external callers and the editor. Caller owns the actor state.
const Tags = preload("gameplay_tags.gd")
const Formula = preload("formula.gd")
const COSTS := {"attribute":"属性消耗", "stack":"状态层数", "cooldown":"共享冷却"}
const CHANNELS := {"vfx":"视觉特效", "animation":"动画", "audio":"音效", "camera":"镜头", "ui":"界面", "custom":"自定义"}
const TRIGGERS := {
	"activate":"能力激活", "phase_start":"阶段开始", "phase_end":"阶段结束",
	"effect":"效果生效", "event":"事件发出", "finish":"能力结束", "cancel":"中断取消"
}
const LIFECYCLE := ["OnActive","WhileActive","Executed","Removed"]
const POOLS := {"attribute":"attributes", "stack":"stacks", "cooldown":"cooldowns"}

static func _failure(reason: String, section := "base", index := -1) -> Dictionary:
	return {"ok":false, "error":reason, "section":section, "index":index, "changes":[], "packets":[]}

static func _number(value: Variant) -> bool:
	return (value is int or value is float) and is_finite(value)

static func _valid_tags(values: Variant) -> bool:
	if not (values is Array or values is PackedStringArray or values is Dictionary): return false
	for tag in values:
		if not Tags.valid(tag): return false
	return true

static func variables(ability: Dictionary, context: Dictionary, defaults:Dictionary={}) -> Dictionary:
	var result := {}
	var attrs: Dictionary = context.get("attributes", {})
	for attr in ability.attributes:
		result[attr.key] = attrs.get(attr.key, defaults.get(attr.key,attr.value))
	return result

static func requirements(ability: Dictionary, context: Dictionary) -> Dictionary:
	var scopes := {}
	for scope in Tags.SCOPES:
		var key: String = "tags" if scope == "owner" else scope + "_tags"
		var values: Variant = context.get(key, [])
		if not _valid_tags(values): return _failure("无效的标签集合 · " + key)
		scopes[scope] = Tags.container(values)
	for field in ["active_tags","blocked_tags"]:
		if not _valid_tags(context.get(field, [])): return _failure("无效的标签集合 · " + field)
	var stacks: Variant = context.get("stacks", {})
	if not stacks is Dictionary: return _failure("状态层数需要使用字典")
	for tag in stacks:
		if not Tags.valid(tag) or not _number(stacks[tag]) or stacks[tag] < 0 or floor(stacks[tag]) != stacks[tag]:
			return _failure("状态层数无效 · " + str(tag))
		if stacks[tag] > 0: scopes.owner[tag] = true
	var blocked := Tags.container(context.get("blocked_tags", []))
	var active := Tags.container(context.get("active_tags", []))
	var grants := []
	var cancels := []
	var blocks := []
	for i in ability.tags.size():
		var rule: Dictionary = ability.tags[i]
		var mode: String = rule.mode
		var key: String = rule.key
		match mode:
			"owned":
				for tag in blocked:
					if Tags.matches(key,tag): return _failure("被其他能力阻止 · " + tag,"tags",i)
			"grant": grants.append(key)
			"block_ability": blocks.append(key)
			"cancel":
				for tag in active:
					if Tags.matches(tag,key) and not tag in cancels: cancels.append(tag)
			_:
				var scope := "owner"
				if mode.begins_with("source_"): scope = "source"
				if mode.begins_with("target_"): scope = "target"
				var found := Tags.has(scopes[scope], key)
				if mode.ends_with("require") and not found:
					return _failure(Tags.SCOPES[scope] + "缺少必要标签 · " + key, "tags",i)
				if mode.ends_with("block") and found:
					return _failure(Tags.SCOPES[scope] + "命中阻止标签 · " + key, "tags",i)
	var groups: Array = ability.get("queries", [])
	for i in groups.size():
		var group: Dictionary = groups[i]
		if not Tags.query_container(scopes[group.scope],group):
			return _failure("%s需%s · %s" % [Tags.SCOPES[group.scope], Tags.OPERATORS[group.op], ", ".join(group.keys)],"queries",i)
	return {"ok":true,"error":"","grant":grants,"cancel":cancels,"block":blocks}

## An empty phase commits activation costs. Phase commits run only on entry to that phase.
## Each batch is atomic. A failed check returns zero changes, including when a later row fails.
static func plan(ability: Dictionary, context: Dictionary, phase := "", values:Dictionary={}, amounts:Dictionary={}) -> Dictionary:
	if not phase.is_empty() and not ability.phases.any(func(row): return row.id == phase):
		return _failure("未知阶段 · " + phase)
	for field in POOLS.values():
		if not context.get(field,{}) is Dictionary: return _failure("无效的资源集合 · " + field)
	for key in context.get("cooldowns",{}):
		var remaining: Variant = context.cooldowns[key]
		if not Tags.valid(key) or not _number(remaining) or remaining<0: return _failure("剩余冷却无效 · " + str(key))
	var result := {"ok":true, "error":"","grant":[], "cancel":[], "block":[]}
	if phase.is_empty():
		result = requirements(ability,context)
		if not result.ok: return result
	var vars := variables(ability, context, values)
	for key in vars:
		if not _number(vars[key]): return _failure("属性无效 · " + key)
	var next := {}
	for field in POOLS.values(): next[field] = context.get(field,{}).duplicate()
	var changes := []
	var costs: Array = ability.get("costs",[])
	for i in costs.size():
		var cost: Dictionary = costs[i]
		if cost.phase != phase: continue
		if not cost.condition.strip_edges().is_empty():
			var condition := Formula.evaluate(cost.condition,vars)
			if not condition.ok: return _failure(condition.error,"costs",i)
			if condition.value == 0: continue
		var amount := {"ok":true,"value":amounts[i]} if amounts.has(i) else Formula.evaluate(cost.formula,vars)
		if not amount.ok: return _failure(amount.error,"costs",i)
		var value: float = amount.value
		if value < 0 or (cost.kind == "stack" and floor(value) != value):
			return _failure("消耗量须非负，层数须为整数","costs",i)
		var key: String = cost.key
		var pool: Dictionary = next[POOLS[cost.kind]]
		var before: Variant = pool.get(key, vars.get(key,0.0) if cost.kind == "attribute" else 0.0)
		if not _number(before) or before < 0 or (cost.kind == "stack" and before != floor(before)):
			return _failure("资源值无效 · " + key, "costs",i)
		var after: float = float(before) - value
		if cost.kind == "cooldown":
			if before > 0: return _failure("%s 冷却中 · 剩余 %s 秒" % [key,before],"costs",i)
			after = value
		elif after < 0:
			return _failure("%s 不足 · 需要 %s，当前 %s" % [key,value,before],"costs",i)
		pool[key] = after
		changes.append({"index":i,"kind":cost.kind,"key":key,"amount":value,"before":before,"after":after})
	result.changes = changes
	result.state = next
	return result

## Cue packets carry data only. The receiver chooses a renderer by channel and binding.
static func cues(ability: Dictionary, trigger: String, ref: String, context: Dictionary, indices: Variant = null,
		values:Dictionary={}, patches:Dictionary={}) -> Dictionary:
	if not TRIGGERS.has(trigger): return _failure("未知表现时机 · " + trigger)
	if not context.get("attributes",{}) is Dictionary or not context.get("payload",{}) is Dictionary:
		return _failure("属性和表现参数须为字典")
	var packets := []
	var rows: Array = ability.get("cues",[])
	if indices == null: indices = range(rows.size())
	if indices.is_empty(): return {"ok":true,"error":"","packets":packets}
	var vars := variables(ability,context,values)
	for key in vars:
		if not _number(vars[key]): return _failure("属性无效 · " + key)
	for i in indices:
		var cue: Dictionary = rows[i]
		if cue.trigger != trigger or cue.ref != ref: continue
		if not cue.condition.strip_edges().is_empty():
			var condition := Formula.evaluate(cue.condition,vars)
			if not condition.ok: return _failure(condition.error,"cues",i)
			if condition.value == 0: continue
		var patch:Dictionary=patches.get(i,{})
		if not patch.is_empty():cue=cue.merged(patch,true)
		var result := {"ok":true,"value":patch.magnitude} if patch.has("magnitude") else Formula.evaluate(cue.formula,vars)
		if not result.ok: return _failure(result.error,"cues",i)
		var events := ["Executed"] if cue.duration == 0 else ["OnActive","WhileActive","Removed"]
		for event in events:
			var offset: float = cue.delay + (cue.duration if event == "Removed" else 0.0)
			packets.append({
				"ability":ability.id, "index":i, "key":cue.key, "channel":cue.channel,
				"binding":cue.binding, "target":cue.target, "socket":cue.socket,
				"trigger":trigger, "ref":ref, "event":event, "offset":offset,
				"duration":cue.duration, "magnitude":result.value,
				"instance":context.get("instance",""), "source_id":context.get("source_id",""),
				"source_type":context.get("source_type",""),
				"target_id":context.get("target_id",""), "payload":context.get("payload",{}).duplicate(true)
			})
	packets.sort_custom(func(a,b):
		if a.offset != b.offset: return a.offset < b.offset
		if a.index != b.index: return a.index < b.index
		return LIFECYCLE.find(a.event) < LIFECYCLE.find(b.event))
	return {"ok":true,"error":"","packets":packets}
