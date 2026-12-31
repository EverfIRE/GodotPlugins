@tool
extends RefCounted
## 数据契约 v1。编辑器和运行时使用同一套校验，查询仅返回独立副本。
## var api = preload("res://addons/ef_ability/runtime/ability_api.gd").new()
## var file = api.load_catalog()
## if file.ok:
##     api.configure(file.data)
##     for id in api.listeners_for("Hit.Fire"):
##         print(api.get_ability(id))
## 本接口提供定义、判定、消耗计划和表现通知。效果执行、计时与状态提交由宿主负责。

const Formula = preload("res://addons/ef_ability/runtime/formula.gd")
const Validator = preload("res://addons/ef_ability/runtime/catalog_validator.gd")
const DEFAULT_PATH := "res://workshop_data/abilities.json"
const VERSION := 1
const Tags = preload("gameplay_tags.gd")
const Rules = preload("ability_rules.gd")
const Parameters = preload("parameters.gd")
const EMPTY := {}
const CueRouter = preload("cue_router.gd")
const EXTENSIONS := Validator.OPTIONAL

var _catalog := {"version": VERSION, "abilities": []}
var _by_id := {}
var _listeners := {}
var _chains := {}
var _tag_ids := {}
var _defaults := {}
var _cue_index := {}
const NATIVE_CLASS := &"EFAbilityRuntime"
var _use_native: bool
var _runtime: RefCounted
var _tuned_native:=false
var _schemas:={}
var _recent:={}
var _bound:={}

## API.new(false) pins the GDScript reference implementation for parity tests and diagnostics.
func _init(use_native := true) -> void:
	_use_native = use_native

func backend() -> String:
	return "cpp" if _runtime != null else "gdscript"

static func empty_ability(id: String, title: String) -> Dictionary:
	return {
		"id": id, "name": title, "description": "", "category": "通用", "color": "#4EBCA5",
		"attributes": [], "tags": [], "events": [], "effects": [], "chains": [],
		"queries": [], "costs": [], "cues": [],
		"phases": [{"id": "main", "name": "执行", "duration": 0.0, "condition": ""}],
	}

static func validate(catalog: Dictionary) -> Array:
	return Validator.new().check_catalog(catalog, VERSION)

static func has_errors(issues: Array) -> bool:
	for issue in issues:
		if issue.severity == "error":
			return true
	return false

static func _error_message(issues: Array) -> String:
	for issue in issues:
		if issue.severity == "error":
			return ("%s %s" % [issue.ability, issue.message]).strip_edges()
	return ""

static func _read_error(message: String) -> Dictionary:
	return {"ok": false, "data": {}, "error": message, "issues": []}

## v1 文件有内容错误时，仍返回原始 data 与 issues，便于调用者定位并修订。
static func load_catalog(path: String = DEFAULT_PATH) -> Dictionary:
	return _load_checked(path, null)

## A document can request a fresh validation cache during its initial full read.
static func _load_checked(path: String, cache: Variant) -> Dictionary:
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		return _read_error("无法打开能力库 %s（%s）" % [path, error_string(FileAccess.get_open_error())])
	var raw := file.get_as_text()
	file.close()
	var json := JSON.new()
	if json.parse(raw) != OK:
		return _read_error("能力库 JSON 第 %d 行出错，%s" % [json.get_error_line(), json.get_error_message()])
	if not json.data is Dictionary:
		return _read_error("能力库根节点必须为对象")
	var data: Dictionary = json.data
	if cache != null: cache.clear()
	var issues := Validator.new().check_catalog(data, VERSION, cache)
	var message := _error_message(issues)
	return {"ok": message.is_empty(), "data": data, "error": message, "issues": issues}

## 目标文件只在校验、临时文件写入及回读全部成功后才被同目录重命名替换。
static func save_catalog(catalog: Dictionary, path: String = DEFAULT_PATH) -> Dictionary:
	var issues := validate(catalog)
	var message := _error_message(issues)
	if not message.is_empty():
		return {"ok": false, "error": message, "issues": issues}
	if path.is_empty() or path.get_file() in ["", ".", ".."] or DirAccess.dir_exists_absolute(path):
		return {"ok": false, "error": "请选择能力库文件路径"}
	var destination := ProjectSettings.globalize_path(path)
	var directory := destination.get_base_dir()
	if not directory.is_empty() and not DirAccess.dir_exists_absolute(directory):
		var result := DirAccess.make_dir_recursive_absolute(directory)
		if result != OK:
			return {"ok": false, "error": "无法创建能力库目录，%s" % error_string(result)}
	var json_text := JSON.stringify(catalog, "\t", false, true) + "\n"
	var temp := "%s.%d-%d.tmp" % [destination, OS.get_process_id(), Time.get_ticks_usec()]
	var file := FileAccess.open(temp, FileAccess.WRITE)
	if file == null:
		return {"ok": false, "error": "无法创建临时文件，%s" % error_string(FileAccess.get_open_error())}
	file.store_string(json_text)
	file.flush()
	var status := file.get_error()
	file.close()
	if status != OK or FileAccess.get_file_as_string(temp) != json_text:
		DirAccess.remove_absolute(temp)
		return {"ok": false, "error": "能力库写入不完整，请检查磁盘空间和写入权限"}
	status = DirAccess.rename_absolute(temp, destination)
	if status != OK:
		DirAccess.remove_absolute(temp)
		return {"ok": false, "error": "无法替换能力库，%s" % error_string(status)}
	return {"ok": true, "error": "", "issues": issues}

## 失败时保留上一份可用索引。每次发布构建一次索引，事件查询无需遍历全库。
func configure(catalog: Dictionary) -> Array:
	var issues := validate(catalog)
	if has_errors(issues):
		return issues
	_catalog = catalog.duplicate(true)
	_runtime = null
	if _use_native and ClassDB.class_exists(NATIVE_CLASS):
		var candidate: RefCounted = ClassDB.instantiate(NATIVE_CLASS)
		if candidate != null and candidate.prepare(_catalog.abilities):
			_runtime = candidate
		else:
			push_warning("原生核心未接受此能力库，改由 GDScript 执行。")
	_by_id.clear()
	_schemas.clear()
	_recent.clear()
	_bound.clear()
	_tuned_native=_runtime!=null and _runtime.has_method("effect_tuned")
	_listeners.clear()
	_chains.clear()
	_tag_ids.clear()
	_cue_index.clear()
	_defaults.clear()
	for ability in _catalog.abilities:
		var id: String = ability.id
		_by_id[id] = ability
		var values := {}
		for attribute in ability.attributes:
			values[attribute.key] = attribute.value
		_defaults[id] = values
		if _runtime != null: continue
		var by_trigger := {}
		var cues: Array = ability.get("cues",[])
		for i in cues.size():
			var cue: Dictionary = cues[i]
			var dispatch_key: String = cue.trigger + ":" + cue.ref
			if not by_trigger.has(dispatch_key): by_trigger[dispatch_key] = []
			by_trigger[dispatch_key].append(i)
		_cue_index[id] = by_trigger
		for tag in ability.tags:
			var key: String = tag.mode + ":" + tag.key
			if not _tag_ids.has(key): _tag_ids[key] = {}
			_tag_ids[key][id] = true
			var parent: String = tag.key
			while not parent.is_empty():
				var group: String = tag.mode + ":*" + parent
				if not _tag_ids.has(group): _tag_ids[group] = {}
				_tag_ids[group][id] = true
				parent = parent.left(parent.rfind(".")) if parent.contains(".") else ""
		for event in ability.events:
			if event.mode == "listen":
				if not _listeners.has(event.key):
					_listeners[event.key] = {}
				_listeners[event.key][id] = true
		var by_event := {}
		for chain in ability.chains:
			if not by_event.has(chain.event):
				by_event[chain.event] = []
			by_event[chain.event].append(chain)
		_chains[id] = by_event
	return issues

func list_ids() -> Array:
	return _by_id.keys()

func get_ability(id: String) -> Dictionary:
	return _by_id.get(id, {}).duplicate(true)

func tag_dictionary() -> Dictionary:
	return Tags.dictionary(_catalog)

## Existing v1 abilities expose stable numeric keys without a migration. Editors
## can also call Parameters.describe on an unsaved definition.
func parameters_for(id:String)->Dictionary:
	if not _by_id.has(id):return {}
	return Parameters.describe(_by_id[id])

func _schema(id:String,requested:Dictionary)->Dictionary:
	# Most sources set only one or two fields. Keep only their routes, not a
	# full editor table for every ability in a large catalog.
	var routes:Dictionary=_schemas.get(id,EMPTY)
	for key in requested:
		if routes.has(key):continue
		var full:=Parameters.describe(_by_id[id])
		var added:=routes.duplicate()
		for name in requested:
			if full.has(name):added[name]=full[name]
		_schemas[id]=added
		return added
	return routes

## One immutable snapshot per used definition. Never cache actor context, balances
## or formula results. Comparing values also detects edits to reused dictionaries.
func _inputs(id:String,overrides:Variant)->Dictionary:
	if not _by_id.has(id):return {"error":"找不到能力 · "+id}
	if not overrides is Dictionary:return {"error":"能力参数须为字典"}
	var last:Dictionary=_recent.get(id,EMPTY)
	if not last.is_empty() and last.raw==overrides:return last
	var extended:=false
	for key in overrides:
		if not key is String:return {"error":"能力参数名须为字符串"}
		if key.contains("."):
			extended=true
			break
		elif not _defaults[id].has(key):return {"error":"未知能力参数 · "+key}
		if not Validator.is_number(overrides[key]):return {"error":key+" · 须为有限数值"}
	var p:Dictionary
	if extended:
		p=Parameters.compile_inputs(_by_id[id],overrides,_schema(id,overrides))
		if p.has("error"):return p
	else:
		p={"values":overrides.duplicate(),"locals":EMPTY,"scoped":EMPTY,"times":EMPTY,
			"effects":EMPTY,"costs":EMPTY,"cues":EMPTY,"chains":EMPTY}
	p.raw=overrides.duplicate() if extended else p.values
	_recent[id]=p
	_bound.erase(id)
	return p

## Repeated casts from the same item reuse one scheduling template. Cache only
## data owned by the definition and the binding, never actor-specific inputs.
func _definition(id:String,p:Dictionary,live:Dictionary)->Dictionary:
	if p.locals.is_empty():return Parameters.materialize(_by_id[id],p)
	for local in p.locals.values():
		for key in local:
			if live.has(key):return Parameters.materialize(_by_id[id],p,live)
	var entry:Dictionary=_bound.get(id,EMPTY)
	if entry.is_empty() or not is_same(entry.inputs,p):
		entry={"inputs":p,"definition":Parameters.materialize(_by_id[id],p)}
		_bound[id]=entry
	return entry.definition.duplicate(true)

func resolve_definition(id:String,overrides:Dictionary={})->Dictionary:
	if overrides.is_empty():return get_ability(id)
	var p:=_inputs(id,overrides)
	return {} if p.has("error") else _definition(id,p,EMPTY)

## Read just one phase with its effective formula inputs, with no actor mutation.
func phase_spec(id:String,phase:String,context:Dictionary={})->Dictionary:
	var p:=_inputs(id,context.get("overrides",EMPTY))
	if p.has("error"):return Rules._failure(p.error)
	if not context.get("attributes",EMPTY) is Dictionary:return Rules._failure("无效的资源集合 · attributes")
	var a:Dictionary=_by_id[id]
	for i in a.phases.size():
		if a.phases[i].id!=phase:continue
		var row:Dictionary=a.phases[i].duplicate()
		row.duration=p.times.get(i,row.duration)
		var values:=Rules.variables(a,context,p.scoped.get(phase,p.values))
		for key in values:
			if not Validator.is_number(values[key]):return Rules._failure("属性无效 · "+key)
		var enabled:=true
		if row.condition.strip_edges()!="":
			var result:=evaluate(id,row.condition,values)
			if not result.ok:return Rules._failure(result.error,"phases",i)
			enabled=result.value!=0
		return {"ok":true,"error":"","enabled":enabled,"phase":row,"attributes":values}
	return Rules._failure("未知阶段 · "+phase)

## For a loadout or other external source, bind only stable IDs and numeric inputs.
## The returned handle can be serialized as JSON and resolved against an updated catalog.
func make_reference(id: String, source_type: String, source_id: String, overrides := {}) -> Dictionary:
	if not _by_id.has(id) or not Tags.valid(source_type) or source_id.is_empty(): return {}
	if not overrides.is_empty() and _inputs(id,overrides).has("error"):return {}
	return {"ability_id":id,"source_type":source_type,"source_id":source_id,"overrides":overrides.duplicate()}

## context supports tags, source_tags, target_tags, active_tags, blocked_tags, attributes,
## stacks and cooldowns (remaining seconds). The caller commits result.state on success.
func plan_activation(id: String, context := {}, phase := "") -> Dictionary:
	if context.has("overrides"):
		var p:=_inputs(id,context.overrides)
		if p.has("error"):return Rules._failure(p.error)
		var values:Dictionary=p.scoped.get(phase,p.values)
		if _tuned_native:return _runtime.plan_tuned(id,context,phase,values,p.costs)
		return Rules.plan(_by_id[id],context,phase,values,p.costs)
	if _runtime != null: return _runtime.plan_activation(id,context,phase)
	if not _by_id.has(id): return Rules._failure("找不到能力 · " + id)
	return Rules.plan(_by_id[id],context,phase)

func resolve_reference(reference: Dictionary, context := {}) -> Dictionary:
	for field in ["ability_id","source_type","source_id"]:
		if not reference.get(field) is String: return Rules._failure("能力引用缺少 " + field)
	if not reference.get("overrides",{}) is Dictionary or not context.get("attributes",{}) is Dictionary:
		return Rules._failure("无效的属性覆盖")
	if not Rules._valid_tags(context.get("source_tags",[])): return Rules._failure("无效的来源标签")
	var id:String=reference.ability_id
	if not _by_id.has(id) or not Tags.valid(reference.source_type) or reference.source_id.is_empty():
		return Rules._failure("能力引用失效，检查 ID 和属性")
	if not context.get("overrides",EMPTY) is Dictionary:return Rules._failure("能力参数须为字典")
	var inputs := context.duplicate(true)
	var overrides:Dictionary=reference.get("overrides",EMPTY)
	if inputs.has("overrides"):
		if not overrides.is_empty() and _inputs(id,overrides).has("error"):return Rules._failure("能力引用失效，检查 ID 和属性")
		overrides=overrides.merged(inputs.overrides,true)
	if not overrides.is_empty():inputs.overrides=overrides.duplicate(true)
	if not inputs.has("attributes"):inputs.attributes={}
	inputs.source_id = reference.source_id
	inputs.source_type = reference.source_type
	inputs.source_tags = Tags.container(context.get("source_tags",[]))
	inputs.source_tags[reference.source_type] = true
	var plan := plan_activation(id,inputs)
	if plan.ok:
		plan.definition = get_ability(id) if overrides.is_empty() else _definition(id,_inputs(id,overrides),inputs.attributes)
		plan.context = inputs
	return plan

## trigger is an entry from Rules.TRIGGERS. ref is a phase/effect ID or an emitted event.
func cue_packets(id: String, trigger: String, ref := "", context := {}) -> Dictionary:
	if context.has("overrides"):
		var p:=_inputs(id,context.overrides)
		if p.has("error"):return Rules._failure(p.error)
		var phase:=""
		if not p.scoped.is_empty():
			if trigger=="event" and context.has("phase_id"):
				if not context.phase_id is String:return Rules._failure("无效的事件阶段")
				phase=context.phase_id
			else:phase=Parameters.cue_phase(_by_id[id],trigger,ref)
		var values:Dictionary=p.scoped.get(phase,p.values)
		if _tuned_native:return _runtime.cues_tuned(id,trigger,ref,context,values,p.cues)
		var rows:Variant=_cue_index[id].get(trigger+":"+ref,[]) if _cue_index.has(id) else null
		return Rules.cues(_by_id[id],trigger,ref,context,rows,values,p.cues)
	if _runtime != null: return _runtime.cue_packets(id,trigger,ref,context)
	if not _by_id.has(id): return Rules._failure("找不到能力 · " + id)
	var indices: Array = _cue_index[id].get(trigger + ":" + ref,[])
	return Rules.cues(_by_id[id],trigger,ref,context,indices)

## Evaluate a single effect without writing actor state. The host applies the returned
## spec using its own damage, timing, stacking and target policies.
func effect_spec(id: String, index: int, context := {}) -> Dictionary:
	if _runtime != null and not context.has("overrides"):return _runtime.effect_spec(id,index,context)
	if not _by_id.has(id): return Rules._failure("找不到能力 · " + id)
	var a: Dictionary = _by_id[id]
	if index < 0 or index >= a.effects.size(): return Rules._failure("未知效果","effects",index)
	if not context.get("attributes",{}) is Dictionary: return Rules._failure("无效的资源集合 · attributes")
	var values:Dictionary=EMPTY
	var fields:Dictionary=EMPTY
	if context.has("overrides"):
		var p:=_inputs(id,context.overrides)
		if p.has("error"):return Rules._failure(p.error)
		values=p.scoped.get(a.effects[index].phase,p.values)
		fields=p.effects.get(index,EMPTY)
		if _tuned_native:return _runtime.effect_tuned(id,index,context,values,fields)
	var vars := Rules.variables(a,context,values)
	for key in vars:
		if not Validator.is_number(vars[key]): return Rules._failure("属性无效 · " + key)
	var fx: Dictionary = a.effects[index]
	var active := true
	if not fx.condition.strip_edges().is_empty():
		var gate := Formula.evaluate(fx.condition,vars)
		if not gate.ok: return Rules._failure(gate.error,"effects",index)
		active = gate.value != 0
	var magnitude := 0.0
	if active and fields.has("magnitude"):
		magnitude=fields.magnitude
	elif active:
		var result := Formula.evaluate(fx.formula if not fx.formula.strip_edges().is_empty() else "1",vars)
		if not result.ok: return Rules._failure(result.error,"effects",index)
		magnitude = result.value
	var spec:=fx.duplicate(true)
	for field in fields:
		if field!="magnitude":spec[field]=fields[field]
	return {"ok":true,"error":"","enabled":active,"magnitude":magnitude,"effect":spec}

## 默认按自身标签及其子标签查找。mode 也可为 require、block 或 grant。
## 例如 ids_with_tag("Element") 会匹配 Element.Fire，不会匹配 Elemental。
func ids_with_tag(path: String, mode := "owned", include_children := true) -> Array:
	if _runtime != null: return _runtime.ids_with_tag(path,mode,include_children)
	return _tag_ids.get(mode + (":*" if include_children else ":") + path, {}).keys()

## 同一能力可能在多个阶段监听同一事件。返回按配置顺序去重的能力 ID。
func listeners_for(event: String) -> Array:
	if _runtime != null: return _runtime.listeners_for(event)
	return _listeners.get(event, {}).keys()

## 返回候选链。调用方负责在实际战斗上下文中判定条件、延迟和概率。
func chains_for(id: String, event: String, context:Dictionary={}) -> Array:
	if context.has("overrides"):
		var p:=_inputs(id,context.overrides)
		if p.has("error"):return []
		if not p.chains.is_empty():
			var rows:=[]
			var chains:Array=_by_id[id].chains
			for i in chains.size():
				if chains[i].event==event:rows.append(chains[i].merged(p.chains.get(i,EMPTY),true))
			return rows
	if _runtime != null: return _runtime.chains_for(id,event)
	return _chains.get(id, {}).get(event, []).duplicate(true)

func snapshot() -> Dictionary:
	return _catalog.duplicate(true)

## 只覆盖已声明的属性，避免调用端拼写错误时不知情地使用默认值。
func evaluate(id: String, expression: String, overrides: Dictionary = {}, phase:="") -> Dictionary:
	var scoped:=phase!=""
	for key in overrides:
		if key is String and key.contains("."):
			scoped=true
			break
	if scoped:
		var p:=_inputs(id,overrides)
		if p.has("error"):return {"ok":false,"value":0.0,"error":p.error}
		if phase!="" and not _by_id[id].phases.any(func(r):return r.id==phase):
			return {"ok":false,"value":0.0,"error":"未知阶段 · "+phase}
		overrides=p.scoped.get(phase,p.values)
	if _runtime != null:
		var computed: Dictionary = _runtime.evaluate(id,expression,overrides)
		# Invalid dynamic input uses the editor's original localized syntax diagnostics.
		if not computed.is_empty(): return computed
	if not _defaults.has(id):
		return {"ok": false, "value": 0.0, "error": "找不到能力 %s" % id}
	var values: Dictionary = _defaults[id].duplicate()
	for key in overrides:
		if not key is String or not values.has(key):
			return {"ok": false, "value": 0.0, "error": "覆盖值包含未声明的属性"}
		if not Validator.is_number(overrides[key]):
			return {"ok": false, "value": 0.0, "error": "属性 %s 必须是有限数值" % key}
		values[key] = overrides[key]
	return Formula.evaluate(expression, values)
