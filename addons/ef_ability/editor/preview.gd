@tool
extends RefCounted
## 配置试算只读取输入。属性取本次激活的快照，效果数值不回写，也不模拟战斗结算。

const Formula = preload("res://addons/ef_ability/runtime/formula.gd")
const Rules = preload("res://addons/ef_ability/runtime/ability_rules.gd")
const Validator = preload("res://addons/ef_ability/runtime/catalog_validator.gd")
const MAX_ROWS := 256
const MAX_DEPTH := 16
const MAX_SECONDS := 3600.0
const MAX_ITEMS := 512


static func simulate(catalog: Dictionary, id: String, overrides: Dictionary = {}, context: Dictionary = {}) -> Dictionary:
	var run := _Run.new()
	run.start(catalog, id, overrides, context)
	return {"ok": run.error.is_empty(), "rows": run.rows, "duration": run.duration, "error": run.error}


class _Run:
	const TYPES := {"damage": "伤害", "heal": "治疗", "add": "增加", "multiply": "乘算", "set": "设为", "tag": "赋予标签", "event": "发送事件", "custom": "自定义"}
	const TARGETS := {"self": "自身", "target": "目标", "area": "范围"}
	const STACKS := {"refresh": "刷新", "add": "叠加", "independent": "独立"}
	var error := ""
	var rows: Array = []
	var duration := 0.0
	var _now := 0.0
	var _definitions := {}
	var _compiled := {}
	var _queue: Array = []
	var _rng := RandomNumberGenerator.new()
	var _stopped := false
	var _context := {}
	var _balances := {}
	var _expiry := {}
	var _casts := 0
	var _cue_serial := 0
	var _validator := Validator.new()

	func start(catalog: Dictionary, id: String, overrides: Dictionary, context: Dictionary) -> void:
		if not catalog.get("abilities") is Array or id.is_empty():
			_invalid(id, "请先选择有效的能力")
			return
		for item in catalog.abilities:
			if item is Dictionary and item.get("id") is String:
				_definitions[item.id] = {} if _definitions.has(item.id) else item
		var held: Variant = context.get("tags", [])
		var event: Variant = context.get("event", "")
		var seed_value: Variant = context.get("seed", 1)
		if not (held is Array or held is PackedStringArray) or not event is String or not _number(seed_value):
			_invalid(id, "请检查入口事件、持有标签和随机种子")
			return
		if held.size() > MAX_ITEMS or overrides.size() > MAX_ITEMS:
			_limit(id, "输入项超过 %d 条" % MAX_ITEMS)
			return
		var tags := {}
		for tag in held:
			if not tag is String or tag.length() > 1024:
				_invalid(id, "持有标签应为文本")
				return
			tags[tag] = true
		_context = context.duplicate(true)
		if not context.get("cooldowns",{}) is Dictionary:
			_invalid(id,"冷却输入应为字典")
			return
		_expiry = context.get("cooldowns",{}).duplicate()
		for key in _expiry:
			if not _number(_expiry[key]) or _expiry[key] < 0:
				_invalid(id,"冷却剩余秒数无效")
				return
		_rng.seed = int(seed_value)
		_activate(id, [], tags, event, overrides)
		while not _stopped and not _queue.is_empty():
			var job: Dictionary = _queue.pop_back()
			_now = job.time
			duration = maxf(duration, _now)
			job.action.call()
		_queue.clear()

	# 队尾最早。同一时刻先结算已排定的效果，再按入队顺序发事件、推进阶段。
	func _later(a: Dictionary, b: Dictionary) -> bool:
		return a.time > b.time if a.time != b.time else a.order > b.order

	func _schedule(id: String, time: float, action: Callable, order: int = 1, serial: int = 0) -> void:
		if _stopped:
			return
		if time > MAX_SECONDS or _queue.size() >= MAX_ITEMS:
			_limit(id, "超出 %d 秒或 %d 个待处理动作" % [MAX_SECONDS, MAX_ITEMS])
			return
		var job := {"time": snappedf(time, 1e-9), "action": action, "order": order,"serial":serial}
		_queue.insert(_queue.bsearch_custom(job, _later), job)

	func _row(id: String, kind: String, title: String, detail: String, index := -1, value := 0.0, section := "") -> void:
		if _stopped:
			return
		if rows.size() >= MAX_ROWS - 1:
			kind = "warning"
			title = "预览已截断"
			detail = "已达到 %d 行上限，请缩小试算范围" % MAX_ROWS
			index = -1
			value = 0.0
			_stopped = true
		if section.is_empty():
			section = {"phase": "phases", "event": "events", "effect": "effects", "chain": "chains"}.get(kind, "base")
		rows.append({"time": _now, "ability": id, "kind": kind, "title": title, "detail": detail,
			"value": value, "index": index, "section": section if index >= 0 else "base"})

	func _limit(id: String, reason: String) -> void:
		_row(id, "warning", "预览已截断", reason)
		_stopped = true

	func _invalid(id: String, reason: String, index := -1, section := "base") -> void:
		if error.is_empty():
			error = reason
		_row(id, "warning", "请检查配置", reason, index, 0.0, section)

	func _number(value: Variant) -> bool:
		return (value is float or value is int) and is_finite(float(value))

	func _commit(cast: Dictionary, phase: String) -> bool:
		var inputs := _context.duplicate()
		inputs.attributes = cast.vars.merged(_balances,true)
		inputs.tags = cast.tags
		inputs.cooldowns = {}
		for key in _expiry: inputs.cooldowns[key] = maxf(0,_expiry[key] - _now)
		var plan:Dictionary = cast.native.plan_activation(cast.id,inputs,phase) if cast.native else Rules.plan(cast.a,inputs,phase)
		if not plan.ok:
			_row(cast.id,"skip","未能激活" if phase=="" else "阶段中断",plan.error,plan.index,0.0,plan.section)
			if phase!="":
				cast.cancelled = true
				_queue = _queue.filter(func(job):return job.serial != cast.serial)
				for packet in cast.playing.values():
					var removal: Dictionary = packet.duplicate()
					removal.event = "Removed"
					_show_packet(cast,removal)
				_cues(cast,"cancel")
			return false
		for tag in plan.grant: cast.tags[tag] = true
		for tag in plan.cancel: _row(cast.id,"event","取消匹配的能力",tag)
		for tag in plan.block: _row(cast.id,"event","阻止匹配的能力",tag)
		_context.stacks = plan.state.stacks
		for change in plan.changes:
			if change.kind == "attribute":
				_balances[change.key] = change.after
				cast.vars[change.key] = change.after
			elif change.kind == "cooldown":
				_expiry[change.key] = _now + change.after
			var detail := "%s    %s → %s" % [change.key,change.before,change.after]
			_row(cast.id,"cost",Rules.COSTS[change.kind],detail,change.index,change.amount,"costs")
		return true

	func _cues(cast: Dictionary, trigger: String, ref := "") -> void:
		if cast.a.get("cues",[]).is_empty(): return
		var inputs := _context.duplicate()
		inputs.attributes = cast.vars
		inputs.instance = str(cast.serial)
		var result:Dictionary = cast.native.cue_packets(cast.id,trigger,ref,inputs) if cast.native else Rules.cues(cast.a,trigger,ref,inputs)
		if not result.ok:
			_invalid(cast.id,result.error,result.index,result.section)
			return
		_cue_serial += 1
		for packet in result.packets:
			packet.handle = "%s/%s" % [_cue_serial,packet.index]
			if packet.offset == 0: _show_packet(cast,packet)
			else: _schedule(cast.id,_now+packet.offset,_show_packet.bind(cast,packet),0,cast.serial)

	func _show_packet(cast: Dictionary, packet: Dictionary) -> void:
		if _stopped: return
		if cast.cancelled and packet.trigger!="cancel" and not cast.playing.has(packet.handle): return
		match packet.event:
			"OnActive","WhileActive": cast.playing[packet.handle] = packet
			"Removed": cast.playing.erase(packet.handle)
		var title := "%s · %s" % [Rules.CHANNELS[packet.channel],packet.event]
		var detail := "%s · %s · %s %s · 强度 %s" % [packet.key,packet.binding,TARGETS[packet.target],packet.socket,packet.magnitude]
		_row(cast.id,"cue",title,detail,packet.index,packet.magnitude,"cues")
		if not _stopped: rows.back().packet = packet

	# Compile only the definitions reached by this preview. Incomplete edits
	# retain the expression parser's original diagnostics.
	func _evaluate(cast:Dictionary, expression:String) -> Dictionary:
		if cast.native:
			var result:Dictionary = cast.native.evaluate(cast.id,expression,cast.vars)
			if result.get("ok",false): return result
		return Formula.evaluate(expression,cast.vars)

	func _allowed(cast: Dictionary, item: Dictionary, title: String, index: int, section: String) -> bool:
		var condition: String = item.get("condition", "")
		if condition.strip_edges().is_empty():
			return true
		var result := _evaluate(cast,condition)
		if not result.ok:
			_invalid(cast.id, "%s 的条件有误，%s" % [title, result.error], index, section)
			return false
		if result.value == 0.0:
			_row(cast.id, "skip", title, "条件不成立 · " + condition, index, 0.0, section)
			return false
		return true

	# 编辑过程中会遇到未填完的记录。这里只检查本次访问的定义，避免逐帧校验整个能力库。
	func _usable(a: Dictionary) -> bool:
		for section in Validator.OPTIONAL:
			if not a.has(section): continue
			if not a[section] is Array or a[section].size()>MAX_ITEMS:
				_invalid(a.id,"请检查扩展配置 · "+section)
				return false
			for i in a[section].size():
				var row: Variant = a[section][i]
				if not row is Dictionary or not _validator._fields(row,Validator.SECTIONS[section]):
					_invalid(a.id,"请检查扩展配置 · "+section,i,section)
					return false
		for section in ["phases", "effects", "events", "chains", "attributes", "tags"]:
			if not a.get(section) is Array or a[section].size() > MAX_ITEMS:
				_invalid(a.id, "%s 需要是最多 %d 项的列表" % [section, MAX_ITEMS])
				return false
			for item in a[section]:
				if not item is Dictionary:
					_invalid(a.id, "%s 中有未完成的配置" % section)
					return false
				for key in ["condition", "formula", "name", "phase", "key", "id", "mode", "event", "to", "type", "target", "stacking"]:
					if not item.get(key, "") is String or item.get(key, "").length() > Formula.MAX_LENGTH:
						_invalid(a.id, "%s 中的 %s 应为文本" % [section, key])
						return false
				for key in ["duration", "delay", "interval", "chance", "stacks"]:
					var n: Variant = item.get(key, 0.0)
					if not _number(n) or n < 0:
						_invalid(a.id, "%s 中的 %s 必须是非负数" % [section, key])
						return false
		return true

	func _activate(id: String, parents: Array, tags: Dictionary, event := "", overrides := {}) -> void:
		var a: Dictionary = _definitions.get(id, {})
		if a.is_empty():
			_invalid(id, "能力不存在或编号重复 · " + id)
			return
		if not _usable(a):
			return
		var variables := {}
		for i in a.attributes.size():
			var attr: Dictionary = a.attributes[i]
			var key: String = attr.get("key", "")
			var value: Variant = overrides.get(key, attr.get("value"))
			if key.is_empty() or variables.has(key) or not _number(value):
				_invalid(id, "请检查属性名和数值 · " + key, i, "attributes")
				return
			variables[key] = value
		for key in overrides:
			if not key is String or not variables.has(key):
				_invalid(id, "试算值包含未声明的属性")
				return
		if not _compiled.has(id) and ClassDB.class_exists(&"EFAbilityRuntime"):
			var native:RefCounted=ClassDB.instantiate(&"EFAbilityRuntime")
			_compiled[id]=native if native.prepare([a]) else null
		_casts += 1
		var cast := {"id": id, "path": parents + [id], "tags": tags, "vars": variables, "a": a,
			"native":_compiled.get(id),"serial":_casts,"cancelled":false,"playing":{}}
		var phases := {}
		for i in a.phases.size():
			var phase: String = a.phases[i].get("id", "")
			if phase.is_empty() or phases.has(phase):
				_invalid(id, "阶段编号为空或重复", i, "phases")
				return
			phases[phase] = i
		for i in a.effects.size():
			var item: Dictionary = a.effects[i]
			if not phases.has(item.get("phase", "")):
				_invalid(id, "请为效果选择有效阶段 · " + item.get("name", ""), i, "effects")
				return
		for i in a.events.size():
			var item: Dictionary = a.events[i]
			if item.get("key", "").is_empty() or item.get("mode") not in ["listen", "emit"] or (item.get("phase", "") != "" and not phases.has(item.phase)):
				_invalid(id, "请检查事件名称、方向和阶段", i, "events")
				return
		var first := 0
		if event != "":
			first = _entry(cast, event, phases)
			if first < 0:
				return
		for i in a.tags.size():
			var tag: Dictionary = a.tags[i]
			var key: String = tag.get("key", "")
			if key.is_empty() or not Rules.Tags.MODES.has(tag.get("mode")):
				_invalid(id, "请检查标签名称和用途", i, "tags")
				return
		if not _commit(cast,""): return
		_cues(cast,"activate")
		_next_phase(cast, first)

	func _entry(cast: Dictionary, event: String, phases: Dictionary) -> int:
		var found := false
		for i in cast.a.events.size():
			var item: Dictionary = cast.a.events[i]
			if item.mode != "listen" or item.key != event:
				continue
			found = true
			if _allowed(cast, item, "接收 " + event, i, "events"):
				_row(cast.id, "event", "收到入口事件", event, i)
				return phases.get(item.get("phase", ""), 0)
		if not found:
			_row(cast.id, "skip", "未监听入口事件", event)
		return -1

	func _next_phase(cast: Dictionary, index: int) -> void:
		for i in range(index, cast.a.phases.size()):
			var phase: Dictionary = cast.a.phases[i]
			var title: String = phase.get("name", phase.id)
			if not _allowed(cast, phase, title, i, "phases"):
				continue
			if not _commit(cast,phase.id): return
			var length: float = phase.get("duration", 0.0)
			_row(cast.id, "phase", title, "持续 %s 秒" % length, i)
			_cues(cast,"phase_start",phase.id)
			for j in cast.a.effects.size():
				var effect: Dictionary = cast.a.effects[j]
				if effect.phase == phase.id:
					_schedule(cast.id, _now + effect.get("delay", 0.0), _effect.bind(cast, j), 0,cast.serial)
			_schedule(cast.id, _now + length, _emit.bind(cast, phase.id))
			_schedule(cast.id, _now + length, _next_phase.bind(cast, i + 1))
			return
		_emit(cast, "")
		_cues(cast,"finish")

	func _effect(cast: Dictionary, index: int) -> void:
		if cast.cancelled: return
		var item: Dictionary = cast.a.effects[index]
		var title: String = item.get("name", "效果")
		if not _allowed(cast, item, title, index, "effects"):
			return
		var kind: String = item.get("type", "")
		var target: String = item.get("target", "target")
		var key: String = item.get("key", "")
		var stacks: float = item.get("stacks", 1)
		var stacking: String = item.get("stacking", "refresh")
		if not TYPES.has(kind) or not TARGETS.has(target) or key.is_empty() or not STACKS.has(stacking) or stacks < 1 or stacks != floorf(stacks):
			_invalid(cast.id, title + " 的类型、目标、作用键或层数无效", index, "effects")
			return
		if kind not in ["tag", "event", "custom"] and not cast.vars.has(key):
			_invalid(cast.id, title + " 缺少对应属性 · " + key, index, "effects")
			return
		var expression: String = item.get("formula", "")
		if expression.strip_edges().is_empty() and kind in ["tag", "event"]:
			expression = "1"
		var result := _evaluate(cast,expression)
		if not result.ok:
			_invalid(cast.id, "%s 的公式有误，%s" % [title, result.error], index, "effects")
			return
		var detail := "%s · %s %s · %s = %s" % [TARGETS[target], TYPES[kind], key, expression, result.value]
		var length: float = item.get("duration", 0)
		if length > 0:
			detail += " · 持续 %s 秒" % length
		if stacks > 1:
			detail += " · %s %d 层" % [STACKS[stacking], stacks]
		if _now + length > MAX_SECONDS:
			_limit(cast.id, "效果持续时间超出试算范围")
			return
		duration = maxf(duration, _now + length)
		_hit(cast, index, _now, 0, detail, result.value)

	# 每次只安排下一跳，极短周期也不会一次性展开海量记录。首跳立即生效，含终点。
	func _hit(cast: Dictionary, index: int, start_time: float, tick: int, detail: String, value: float) -> void:
		if cast.cancelled: return
		var effect: Dictionary = cast.a.effects[index]
		var interval: float = effect.get("interval", 0.0)
		var length: float = effect.get("duration", 0.0)
		var title: String = effect.get("name", "效果")
		if interval > 0 and length > 0:
			title += " · 第 %d 次" % (tick + 1)
		_row(cast.id, "effect", title, detail, index, value)
		_cues(cast,"effect",effect.id)
		if effect.type == "tag" and effect.get("target") == "self":
			cast.tags[effect.key] = true
		if effect.type == "event":
			_chains(cast, effect.key)
		var offset := (tick + 1) * interval
		if interval > 0 and length > 0 and offset <= length * (1.0 + 1e-10):
			_schedule(cast.id, start_time + offset, _hit.bind(cast, index, start_time, tick + 1, detail, value), 0,cast.serial)

	func _emit(cast: Dictionary, phase: String) -> void:
		if phase!="": _cues(cast,"phase_end",phase)
		for i in cast.a.events.size():
			var item: Dictionary = cast.a.events[i]
			if item.mode == "emit" and item.get("phase", "") == phase and _allowed(cast, item, "发出 " + item.key, i, "events"):
				_row(cast.id, "event", "发出事件", item.key, i)
				_chains(cast, item.key)

	func _chains(cast: Dictionary, event: String) -> void:
		_cues(cast,"event",event)
		for i in cast.a.chains.size():
			if _stopped:
				return
			var chain: Dictionary = cast.a.chains[i]
			if chain.get("event") != event:
				continue
			var to: String = chain.get("to", "")
			var chance: float = chain.get("chance", 1.0)
			var delay: float = chain.get("delay", 0.0)
			var target: Dictionary = _definitions.get(to, {})
			if target.is_empty() or to.is_empty() or chance > 1.0 or not target.get("name", to) is String:
				_invalid(cast.id, "请检查连锁目标及概率 · " + to, i, "chains")
				continue
			var title := "连锁至 %s" % target.get("name", to)
			if not _allowed(cast, chain, title, i, "chains"):
				continue
			var detail := "%s · 概率 %s%%" % [event, chance * 100.0]
			if chance < 1.0:
				var roll := _rng.randf()
				detail += " · 掷出 %.2f%%" % (roll * 100.0)
				if roll >= chance:
					_row(cast.id, "skip", title, detail + " · 未触发", i, 0.0, "chains")
					continue
			if cast.path.has(to) or cast.path.size() >= MAX_DEPTH:
				var reason := "已阻止循环" if cast.path.has(to) else "已达到连锁深度上限"
				_row(cast.id, "warning", reason, " → ".join(cast.path + [to]), i, 0.0, "chains")
				continue
			_row(cast.id, "chain", title, detail + " · %s 秒后激活" % delay, i)
			# 每条分支独立继承触发时的标签。显式连锁直接激活目标，不再广播给同名监听者。
			_schedule(cast.id, _now + delay, _activate.bind(to, cast.path, cast.tags.duplicate()))
