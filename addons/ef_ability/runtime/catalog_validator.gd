@tool
extends RefCounted
## 每次校验使用独立实例。先按固定结构检查类型，再检查引用、公式和联动图。

const Formula = preload("res://addons/ef_ability/runtime/formula.gd")
const Tags = preload("gameplay_tags.gd")
const Rules = preload("ability_rules.gd")
const OPTIONAL := ["queries","costs","cues"]
const BASE := {
	"id": "path", "name": "text", "description": "string", "category": "text", "color": "color",
	"attributes": "array", "tags": "array", "events": "array", "phases": "array",
	"effects": "array", "chains": "array",
	"queries":"array", "costs":"array", "cues":"array",
}
## 按依赖顺序处理。事件和效果可以直接引用前面收集的阶段，链可引用两者发出的事件。
const SECTIONS := {
	"attributes": {"key": "word", "name": "text", "value": "number"},
	"tags": {"key":"tag", "mode":Tags.MODES},
	"queries": {"scope":Tags.SCOPES, "op":Tags.OPERATORS, "match":Tags.MATCHES, "keys":"tag_array"},
	"phases": {"id": "word", "name": "text", "duration": "time", "condition": "string"},
	"events": {"key": "path", "mode": ["listen", "emit"], "phase": "string", "condition": "string"},
	"effects": {
		"id": "word", "name": "text", "phase": "word",
		"type": ["damage", "heal", "add", "multiply", "set", "tag", "event", "custom"],
		"target": ["self", "target", "area"], "key": "path", "formula": "string",
		"delay": "time", "duration": "time", "interval": "time", "stacks": "positive_integer",
		"stacking": ["refresh", "add", "independent"], "condition": "string",
	},
	"chains": {"event": "path", "to": "path", "condition": "string", "delay": "time", "chance": "chance"},
	"costs":{"kind":Rules.COSTS,"key":"tag","phase":"string","formula":"string","condition":"string"},
	"cues":{"key":"tag","channel":Rules.CHANNELS,"binding":"text","trigger":Rules.TRIGGERS,"ref":"string",
		"target":["self","target","area"],"socket":"string","delay":"time","duration":"time","formula":"string","condition":"string"},
}
const LABELS := {
	"id": "标识", "name": "名称", "description": "说明", "category": "分类", "color": "颜色",
	"attributes": "属性", "tags": "标签", "events": "事件", "phases": "阶段", "effects": "效果",
	"chains": "联动", "key": "键名", "value": "属性值", "delay": "延迟", "duration": "持续时间",
	"interval": "间隔", "condition": "条件", "mode": "模式", "phase": "关联阶段", "type": "效果类型",
	"target": "施加目标", "formula": "公式", "stacks": "层数", "stacking": "叠加方式",
	"event": "触发事件", "to": "目标能力", "chance": "概率", "abilities": "能力列表",
	"queries":"组合条件","scope":"检查对象","op":"规则","match":"匹配方式","keys":"标签集合",
	"costs":"消耗","kind":"资源类型","cues":"表现","channel":"通道","binding":"表现资源",
	"trigger":"表现时机","ref":"触发来源","socket":"挂点",
}

var _identifier := RegEx.create_from_string(r"^[a-zA-Z_][a-zA-Z0-9_]*(?:\.[a-zA-Z_][a-zA-Z0-9_]*)*\z")
var _hex := RegEx.create_from_string(r"^#?[0-9a-fA-F]{6}(?:[0-9a-fA-F]{2})?\z")
var _issues: Array = []
var _ability := ""
var _section := "base"
var _index := -1
var _ids := {}
var _attributes := {}
var _attribute_names: Array = []
# One pass only. An expression is valid only for the same set of declared names.
var _verified_formulas := {}
var _phases := {}
var _effects := {}
var _tags := {}
var _emitted := {}
var _seen := {}
var _edges := {}
var _reverse := {}
var _links: Array = []

static func is_number(value: Variant) -> bool:
	return (value is float or value is int) and is_finite(value)

func _issue(field: String, message: String, severity := "error") -> void:
	_issues.append({"severity": severity, "ability": _ability, "section": _section,
		"index": _index, "field": field, "message": message})

func _problem(value: Variant, rule: Variant) -> String:
	if rule is Dictionary:
		return "" if value is String and rule.has(value) else "请选择有效选项"
	if rule is Array:
		if not value is String or value not in rule:
			return "必须是 " + "、".join(rule) + " 之一"
		return ""
	match rule:
		"tag":
			if not Tags.valid(value): return "须使用有效的层级路径"
		"tag_array":
			if not value is Array or value.is_empty(): return "至少选择一个标签"
			var seen := {}
			for tag in value:
				if not Tags.valid(tag) or seen.has(tag): return "包含无效或重复的标签"
				seen[tag] = true
		"string":
			if not value is String: return "必须是文本"
		"text":
			if not value is String or value.strip_edges().is_empty(): return "不能为空"
		"array":
			if not value is Array: return "必须是数组"
		"number":
			if not is_number(value): return "必须是有限数值"
		"time":
			if not is_number(value) or value < 0: return "必须是大于或等于零的秒数"
		"chance":
			if not is_number(value) or value < 0 or value > 1: return "必须在 0 到 1 之间"
		"positive_integer":
			if not is_number(value) or value < 1 or floor(value) != value or value > 9007199254740991:
				return "必须是可精确表示的正整数"
		"color":
			if not value is String or _hex.search(value) == null: return "请使用 #RRGGBB 或 #RRGGBBAA"
		"path", "word":
			if not value is String or _identifier.search(value) == null or (rule == "word" and "." in value):
				var desc := "每段须以英文字母或下划线开头，仅可用英文、数字和下划线"
				return "须为单个标识，" + desc if rule == "word" else "可用点分段，" + desc
	return ""

func _fields(row: Dictionary, schema: Dictionary) -> bool:
	var before := _issues.size()
	for key in row:
		if not key is String or not schema.has(key):
			_issue(key if key is String else "", "未知字段 %s" % (key if key is String else "（非文本）"))
	for key in schema:
		if not row.has(key):
			if key in OPTIONAL: continue
			_issue(key, "缺少字段「%s」" % LABELS.get(key, key))
		else:
			var problem := _problem(row[key], schema[key])
			if not problem.is_empty():
				_issue(key, LABELS.get(key, key) + problem)
	return before == _issues.size()

## 仅文档的实时检查传入上一轮缓存。加载、发布和公共 API 总是从头检查。
func check_catalog(catalog: Dictionary, version: int, cache: Variant = null, immutable := false) -> Array:
	if not is_number(catalog.get("version")) or catalog.version != version:
		_issue("version", "不支持此能力库版本，请使用版本 %d" % version)
	for key in catalog:
		if not key is String or key not in ["version", "abilities","tag_dictionary"]:
			_issue(key if key is String else "", "能力库包含未知字段")
	var definitions: Variant = catalog.get("tag_dictionary",{})
	if not definitions is Dictionary:
		_issue("tag_dictionary","标签字典格式无效")
	else:
		for key in definitions:
			if not Tags.valid(key) or not definitions[key] is String or definitions[key].strip_edges().is_empty():
				_issue("tag_dictionary","标签路径或名称无效 · " + str(key))
	if not catalog.get("abilities") is Array:
		_issue("abilities", "能力列表必须是数组")
		return _issues
	var abilities: Array = catalog.abilities
	for i in abilities.size():
		var ability: Variant = abilities[i]
		_ability = ""
		if not ability is Dictionary:
			_issue("abilities", "第 %d 个能力必须是对象" % (i + 1))
			continue
		if ability.get("id") is String:
			_ability = ability.id
			if _ids.has(_ability):
				_issue("id", "能力标识「%s」重复，首次出现于第 %d 项" % [_ability, _ids[_ability] + 1])
			_ids[_ability] = i
	var previous: Dictionary = cache.get("entries", {}) if cache != null else {}
	var entries := {}
	for ability in abilities:
		if not ability is Dictionary: continue
		_ability = ability.id if ability.get("id") is String else ""
		var record: Variant = previous.get(_ability)
		# 文档以写时复制更新定义。快照再做一次内容对比，避免原地改值遗漏。
		# 即使链的概率为零，也要重新确认目标没有被删掉或重命名。
		if record != null and is_same(record.source, ability) and (immutable or record.snapshot == ability) \
				and _ids.has_all(record.targets):
			_links.append_array(record.links)
			entries[_ability] = record
			continue
		var first_issue := _issues.size()
		var first_link := _links.size()
		_section = "base"
		_index = -1
		_fields(ability, BASE)
		_check_ability(ability)
		# 有错误或本地警告的行始终重新检查，含畸形数据时也不深拷贝不可信字段。
		if cache != null and _issues.size() == first_issue:
			var targets := []
			for chain in ability.chains: targets.append(chain.to)
			entries[_ability] = {"source": ability, "snapshot": ability.duplicate(true),
				"targets": targets, "links": _links.slice(first_link)}
	if cache != null:
		cache.entries = entries
		if cache.has("links") and cache.links == _links:
			_issues.append_array(cache.warnings.duplicate(true))
			return _issues
	var first_cycle := _issues.size()
	_check_cycles()
	if cache != null:
		# 边含起点、终点及字段位置。仅完整相同才可复用循环诊断。
		cache.links = _links
		cache.warnings = _issues.slice(first_cycle, _issues.size(), 1, true)
	return _issues

func _check_ability(ability: Dictionary) -> void:
	_attributes.clear()
	_attribute_names = []
	_phases.clear()
	_effects.clear()
	_tags.clear()
	_emitted.clear()
	for section in SECTIONS:
		if not ability.get(section) is Array: continue
		_section = section
		_seen.clear()
		var rows: Array = ability[section]
		for i in rows.size():
			_index = i
			if not rows[i] is Dictionary:
				_issue("", "%s第 %d 行必须是对象" % [LABELS[section], i + 1])
				continue
			var row: Dictionary = rows[i]
			if _fields(row, SECTIONS[section]):
				_check_row(row)

func _unique(field: String, value: String) -> void:
	if _seen.has(value):
		_issue(field, "%s与第 %d 行重复" % [LABELS[_section], _seen[value] + 1])
	else:
		_seen[value] = _index

func _check_row(row: Dictionary) -> void:
	if row.has("condition"):
		_formula("condition", row.condition, true)
	if row.has("phase") and row.phase != "" and not _phases.has(row.phase):
		_issue("phase", "找不到阶段「%s」" % row.phase)
	match _section:
		"attributes":
			_unique("key", row.key)
			if row.key in ["true", "false", "and", "or", "not"]:
				_issue("key", "属性不能使用公式保留字「%s」" % row.key)
			_attributes[row.key] = row.value
		"tags":
			_unique("key", row.mode + ":" + row.key)
			if row.mode.ends_with("require") or row.mode.ends_with("block"):
				var scope: String = row.mode.trim_suffix("require").trim_suffix("block")
				var scoped: String = scope + ":" + row.key
				if _tags.has(scoped) and _tags[scoped] != row.mode:
					_issue("mode", "标签「%s」不能同时要求存在和禁止存在" % row.key)
				_tags[scoped] = row.mode
		"phases":
			_unique("id", row.id)
			_phases[row.id] = row.duration
		"events":
			_unique("key", row.mode + ":" + row.key + ":" + row.phase)
			if row.mode == "emit":
				_emit_event(row.key)
			else:
				_link("@" + row.key, _ability)
		"effects":
			_unique("id", row.id)
			_effects[row.id] = true
			if row.type == "event":
				_emit_event(row.key)
			elif row.type not in ["tag", "custom"] and not _attributes.has(row.key):
				_issue("key", "找不到效果属性「%s」" % row.key)
			_formula("formula", row.formula, row.type in ["tag", "event"])
			if row.interval > 0 and row.duration == 0:
				_issue("interval", "周期效果需设置大于零的持续时间")
			elif row.interval > row.duration:
				_issue("interval", "间隔超过持续时间，无法完成一个周期", "warning")
			if _phases.has(row.phase) and row.delay > _phases[row.phase]:
				_issue("delay", "效果将在所属阶段结束后开始，请核对延迟", "warning")
		"costs":
			_formula("formula",row.formula,false)
			if row.kind == "attribute" and not _attributes.has(row.key):
				_issue("key","找不到消耗属性 · " + row.key)
			if row.kind == "cooldown":
				if not row.key.begins_with("Cooldown."): _issue("key","冷却使用 Cooldown 子标签")
				_unique("key",row.phase + ":" + row.key)
			if row.formula.is_valid_float():
				var amount: float = row.formula.to_float()
				if amount < 0 or (row.kind == "stack" and floor(amount) != amount):
					_issue("formula","消耗须非负，状态层数须为整数")
		"cues":
			_formula("formula",row.formula,false)
			if not row.key.begins_with("GameplayCue."): _issue("key","表现使用 GameplayCue 子标签")
			match row.trigger:
				"phase_start","phase_end":
					if not _phases.has(row.ref): _issue("ref","请指定有效阶段")
				"effect":
					if not _effects.has(row.ref): _issue("ref","请指定有效效果")
				"event":
					if not _emitted.has(row.ref): _issue("ref","请指定本能力发出的事件")
				_:
					if row.ref != "": _issue("ref","能力级表现不应指定触发来源")
		"chains":
			_unique("to", row.event + ":" + row.to + ":" + row.condition)
			if not _emitted.has(row.event):
				_issue("event", "本能力未发出「%s」，请添加发出事件或事件效果" % row.event)
			if not _ids.has(row.to):
				_issue("to", "找不到联动目标「%s」" % row.to)
			elif row.chance > 0 and _emitted.has(row.event):
				_link(_ability, row.to, "to")

func _formula(field: String, expression: String, optional: bool) -> void:
	if optional and expression.strip_edges().is_empty(): return
	if _attribute_names.size()!=_attributes.size(): _attribute_names = _attributes.keys()
	if _verified_formulas.has(expression) and _verified_formulas[expression]==_attribute_names: return
	var result := Formula.check(expression, _attribute_names)
	if not result.ok:
		_issue(field, "%s错误，%s" % [LABELS[field], result.error])
	elif _verified_formulas.size()<4096:
		_verified_formulas[expression]=_attribute_names

## 事件单独作为图节点，避免把每个发布者与每个订阅者两两展开。
func _emit_event(key: String) -> void:
	_emitted[key] = true
	_link(_ability, "@" + key, "key")

func _link(source: String, target: String, field := "") -> void:
	_links.append([source, target, _section, _index, field])

## 非递归 Kosaraju，长链也不会耗尽脚本栈。条件、概率和延迟可能阻止实际循环。
func _check_cycles() -> void:
	for link in _links:
		var source: String = link[0]
		var target: String = link[1]
		if not _edges.has(source): _edges[source] = []
		if not _reverse.has(target): _reverse[target] = []
		_edges[source].append(target)
		_reverse[target].append(source)
	var seen := {}
	var order := []
	for start in _edges:
		if seen.has(start): continue
		seen[start] = true
		var path := [start]
		var cursors := [0]
		while not path.is_empty():
			var node: String = path.back()
			var outgoing: Array = _edges.get(node, [])
			if cursors.back() == outgoing.size():
				order.append(path.pop_back())
				cursors.pop_back()
				continue
			var next: String = outgoing[cursors.back()]
			cursors[-1] += 1
			if not seen.has(next):
				seen[next] = true
				path.append(next)
				cursors.append(0)
	var groups := {}
	while not order.is_empty():
		var root: String = order.pop_back()
		if groups.has(root): continue
		var stack := [root]
		groups[root] = root
		while not stack.is_empty():
			var node: String = stack.pop_back()
			for prev in _reverse.get(node, []):
				if not groups.has(prev):
					groups[prev] = root
					stack.append(prev)
	for link in _links:
		if link[4].is_empty() or groups[link[0]] != groups[link[1]]: continue
		_ability = link[0]
		_section = link[2]
		_index = link[3]
		var dest: String = link[1]
		var label := "事件「%s」" % dest.substr(1) if dest.begins_with("@") else "能力「%s」" % dest
		_issue(link[4], "%s可能引发循环联动，请核对终止条件与触发次数" % label, "warning")
