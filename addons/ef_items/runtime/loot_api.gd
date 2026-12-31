@tool
extends RefCounted
## Authoring and runtime share the same ID references and validation rules.
## Store pool_id on the source. The host supplies a fresh seed per opening and
## commits the returned plan. Reusing a seed replays the same published pool.
const ItemAPI = preload("item_api.gd")
const Roller = preload("loot_roller.gd")
const Analysis = preload("loot_analysis.gd")
const PATH := "res://workshop_data/loot_pools.json"
const MODES := {"independent":"独立判定", "weighted":"加权抽取"}
const MAX_GROUPS := Roller.MAX_GROUPS
const MAX_ENTRIES := Roller.MAX_ENTRIES
const MAX_ROLLS := Roller.MAX_ROLLS
const MAX_WEIGHT := Roller.MAX_WEIGHT
const MAX_TRIALS := Roller.MAX_TRIALS
const MAX_VISITS := Roller.MAX_VISITS

var _roller: Roller
var _pools := {}


func _init(use_native := true):
	_roller = Roller.new(use_native)


static func create_pool(id:String, title:String) -> Dictionary:
	return {"id":id, "name":title, "description":"", "chance":100.0,
		"mode":"independent", "rolls":1, "groups":[]}


static func create_group(id:String, title:String) -> Dictionary:
	return {"id":id, "name":title, "enabled":true, "chance":100.0, "weight":1,
		"mode":"weighted", "rolls":1, "entries":[]}


static func create_entry(item_id:String) -> Dictionary:
	return {"item_id":item_id, "enabled":true, "chance":100.0, "weight":1, "min":1, "max":1}


static func _issue(message:String, p:=-1, g:=-1, e:=-1) -> Dictionary:
	return {"pool":p, "group":g, "entry":e, "message":message}


static func _number(value:Variant) -> bool:
	return ItemAPI.API.Validator.is_number(value)


static func _container(row:Variant) -> bool:
	return row is Dictionary and row.get("id") is String and row.get("name") is String \
		and row.get("mode") is String and _number(row.get("rolls")) and _number(row.get("chance"))


static func _candidate(row:Variant) -> bool:
	return row is Dictionary and row.get("enabled") is bool and _number(row.get("weight"))


# Invalid values may still be repaired in the editor. Malformed documents cannot
# be safely rewritten, and incomplete drafts must not replace an open catalog.
static func _structure(data:Variant) -> Dictionary:
	if not data is Dictionary or not _number(data.get("version")) or data.version != 1 or not data.get("pools") is Array:
		return _issue("掉落池文件格式或版本错误")
	for p in data.pools.size():
		var pool:Variant = data.pools[p]
		if not _container(pool) or not pool.get("description") is String or not pool.get("groups") is Array:
			return _issue("掉落池结构不完整",p)
		for g in pool.groups.size():
			var group:Variant = pool.groups[g]
			if not _container(group) or not _candidate(group) or not group.get("entries") is Array:
				return _issue("掉落组结构不完整",p,g)
			for e in group.entries.size():
				var row:Variant = group.entries[e]
				if not _candidate(row) or not row.get("item_id") is String or not _number(row.get("chance")) \
						or not _number(row.get("min")) or not _number(row.get("max")):
					return _issue("掉落物结构不完整",p,g,e)
	return {}


static func shape(data:Variant) -> bool:
	return _structure(data).is_empty()


static func read(path:=PATH) -> Dictionary:
	if not FileAccess.file_exists(path):return {"version":1, "pools":[]}
	var parser := JSON.new()
	if parser.parse(FileAccess.get_file_as_string(path)) != OK or not shape(parser.data):return {}
	return parser.data


static func item_index(catalog:Dictionary) -> Dictionary:
	var index := {}
	for item in catalog.get("items",[]):index[item.id] = item
	return index


## Quantity per hit. A merged drop may span multiple stacks or equipment instances.
static func quantity_limit(item:Dictionary) -> int:
	if item.get("kind") == "equipment":return 1
	if item.get("kind") not in ["item","consumable"] or not item.get("properties") is Dictionary:return 0
	var stack:Variant = item.properties.get("stack")
	return int(stack) if Roller.integer(stack,Roller.MAX_COUNT) else 0


static func valid_chance(n:float) -> bool:
	return Roller.valid_chance(n)


static func _settings(row:Dictionary, title:String) -> String:
	if not ItemAPI.API.Tags.valid(row.id):return title+" ID 无效，每段请以字母或下划线开头"
	if row.name.strip_edges().is_empty():return "请填写"+title+"名称"
	if not MODES.has(row.mode):return title+"抽取模式无效"
	if not Roller.integer(row.rolls,MAX_ROLLS):return title+"抽取次数应为 1 至 %d 的整数"%MAX_ROLLS
	if not valid_chance(row.chance):return title+"概率应为 0 至 100%，最多四位小数"
	return ""


static func _entry_error(row:Dictionary, items:Dictionary) -> String:
	if not ItemAPI.API.Tags.valid(row.item_id) or not items.get(row.item_id) is Dictionary:
		return "找不到物品 · "+row.item_id
	var item:Dictionary = items[row.item_id]
	if item.get("id") != row.item_id:return "物品索引与 ID 不符 · "+row.item_id
	var limit := quantity_limit(item)
	if limit == 0:return "请选择可放入背包的有效物品 · "+row.item_id
	if not valid_chance(row.chance):return "掉落物概率应为 0 至 100%，最多四位小数"
	if not Roller.integer(row.weight,MAX_WEIGHT):return "掉落物权重应为 1 至 %d 的整数"%MAX_WEIGHT
	if not Roller.integer(row.min,limit) or not Roller.integer(row.max,limit) or row.min > row.max:
		return "数量应为 1 至 %d 的整数，最小值不能超过最大值 · %s"%[limit,row.item_id]
	return ""


static func validate(data:Dictionary, items:Dictionary) -> Array:
	var malformed := _structure(data)
	if not malformed.is_empty():return [malformed]
	var issues := []
	var ids := {}
	for p in data.pools.size():
		var pool:Dictionary = data.pools[p]
		var before := issues.size()
		var err := _settings(pool,"掉落池")
		if ids.has(pool.id):err = "掉落池 ID 重复 · "+pool.id
		ids[pool.id] = true
		if err != "":issues.append(_issue(err,p))
		if pool.groups.is_empty() or pool.groups.size() > MAX_GROUPS:
			issues.append(_issue("每个掉落池应包含 1 至 %d 个掉落组"%MAX_GROUPS,p))
			continue
		var groups := {}
		for g in pool.groups.size():
			var group:Dictionary = pool.groups[g]
			err = _settings(group,"掉落组")
			if groups.has(group.id):err = "池内掉落组 ID 重复 · "+group.id
			groups[group.id] = true
			if not Roller.integer(group.weight,MAX_WEIGHT):err = "掉落组权重应为 1 至 %d 的整数"%MAX_WEIGHT
			if err != "":issues.append(_issue(err,p,g))
			if group.entries.is_empty() or group.entries.size() > MAX_ENTRIES:
				issues.append(_issue("每组应包含 1 至 %d 个掉落物"%MAX_ENTRIES,p,g))
				continue
			var entries := {}
			for e in group.entries.size():
				var row:Dictionary = group.entries[e]
				err = _entry_error(row,items)
				if entries.has(row.item_id):err = "组内物品重复 · "+row.item_id
				entries[row.item_id] = true
				if err != "":issues.append(_issue(err,p,g,e))
		if issues.size() == before and Roller.visits(pool) > MAX_VISITS:
			issues.append(_issue("单次掉落最多进行 %d 次物品判定，请减少抽取次数"%MAX_VISITS,p))
	return issues


## Selection share before the chance gate, as a percentage.
static func share(row:Dictionary, siblings:Array) -> float:
	return Analysis.share(row,siblings)


## Percent chance of at least one copy, expected units per opening and empty rate.
static func analyze(pool:Dictionary) -> Dictionary:
	if not shape({"version":1,"pools":[pool]}):return {}
	return Analysis.analyze(pool)


## Only publish a complete validated snapshot. An unsuccessful reload leaves the
## old plans usable and never modifies the caller's catalog or item definitions.
func configure(data:Dictionary, items:Dictionary) -> Array:
	var errors := validate(data,items)
	if not errors.is_empty():return errors
	var rows:Array = data.pools.duplicate(true)
	if not _roller.prepare(rows):return [_issue("掉落池抽取规则初始化失败")]
	_pools.clear()
	for pool in rows:_pools[pool.id] = pool
	return []


func load_project(path:=PATH, item_path:=ItemAPI.PATH) -> Array:
	if not FileAccess.file_exists(path):return [_issue("找不到掉落池文件 · "+path)]
	if not FileAccess.file_exists(item_path):return [_issue("找不到物品库 · "+item_path)]
	var source := ItemAPI.read(item_path)
	if source.is_empty():return [_issue("物品库格式错误")]
	var index := item_index(source)
	if index.size() != source.items.size():return [_issue("物品库中存在重复 ID")]
	return configure(read(path),index)


func backend() -> String:
	return _roller.backend()


func list_pools() -> Array:
	var result := []
	for id in _pools:result.append({"id":id,"name":_pools[id].name})
	return result


func has_pool(pool_id:String) -> bool:
	return _pools.has(pool_id)


func get_pool(pool_id:String) -> Dictionary:
	return _pools.get(pool_id,{}).duplicate(true)


## Source metadata is echoed only and never changes the odds. The per-hit events
## preserve group IDs; drops aggregates counts by item ID in first-hit order.
func plan_drop(pool_id:String, seed_value:int, context:Dictionary={}) -> Dictionary:
	var result := _roller.plan(pool_id,seed_value)
	result.pool_id = pool_id
	result.seed = seed_value
	result.context = context.duplicate(true)
	return result


func max_trials(pool_id:String) -> int:
	return _roller.max_trials(pool_id)


func simulate(pool_id:String, seed_value:int, trials:int) -> Dictionary:
	return _roller.simulate(pool_id,seed_value,trials)
