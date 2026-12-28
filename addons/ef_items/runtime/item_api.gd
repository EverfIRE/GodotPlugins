@tool
extends RefCounted
## Item data contains references only. Use the same configured AbilityAPI for all catalogs.
const API = preload("res://addons/ef_items/runtime/ability_api.gd")
const PATH := "res://workshop_data/items.json"
const KINDS := {"equipment":"装备","item":"道具","consumable":"消耗品","interaction":"环境交互道具"}
const SOURCES := {"equipment":"Source.Equipment","item":"Source.Item","consumable":"Source.Consumable","interaction":"Source.Interaction"}
const RARITY := {"common":"普通","fine":"优良","rare":"稀有","epic":"史诗","legend":"传说"}
const SLOTS := {"weapon":"主手","offhand":"副手","head":"头部","body":"身体","feet":"脚部","accessory":"饰品"}
const TYPES := {"material":"材料","key":"钥匙","quest":"任务物品","tool":"工具","collectible":"收藏品"}
const TARGETS := {"self":"自身","target":"选中目标","area":"范围"}
const INPUTS := {"press":"按键交互","hold":"长按交互","proximity":"接近触发"}
const TRIGGERS := {
	"equipment":{"equip":"装备时","unequip":"卸下时","hit":"命中时","damaged":"受击时","use":"主动使用"},
	"item":{"use":"主动使用","pickup":"拾取时","drop":"放下时"},
	"consumable":{"consume":"使用时","depleted":"最后一件用尽时","pickup":"拾取时"},
	"interaction":{"interact":"交互时","enter":"进入范围","leave":"离开范围","reset":"重置时"}
}
const DEFAULTS := {
	"equipment":{"slot":"weapon","level":1,"durability":100},
	"item":{"type":"tool","stack":99,"trade":true},
	"consumable":{"target":"self","stack":20,"units":1},
	"interaction":{"input":"press","prompt":"调查","radius":2.5,"hold":1.0,"one_shot":false}
}
const ICONS := {"sword":"长剑","shield":"盾牌","gem":"晶石","book":"手册","key":"钥匙","potion":"药剂","flask":"灵药","chest":"宝箱","lantern":"提灯","leaf":"叶片","ring":"戒指","rune":"符石"}
const BASIC_ICON := {"equipment":"sword","item":"gem","consumable":"potion","interaction":"lantern"}
const ENUMS := {"slot":SLOTS,"type":TYPES,"target":TARGETS,"input":INPUTS}
const LABELS := {"slot":"穿戴部位","level":"需求等级","durability":"耐久上限","type":"道具类型","stack":"堆叠上限","trade":"允许交易","target":"使用目标","units":"每次消耗","input":"交互方式","radius":"交互半径（米）","prompt":"交互提示","hold":"长按秒数","one_shot":"仅可交互一次","price":"基础价格","weight":"重量（千克）"}
var _api: RefCounted
var _native: RefCounted

func backend()->String:
	return "cpp" if _native else "gdscript"

var _items: Dictionary = {}

static func create(id:String, title:String, kind:String) -> Dictionary:
	if not KINDS.has(kind):return {}
	return {"id":id,"name":title,"kind":kind,"description":"","rarity":"common","icon":BASIC_ICON[kind],
		"scene":"","price":0,"weight":0,"tags":[],"properties":DEFAULTS[kind].duplicate(),"bindings":[]}

static func index_of(catalog:Dictionary) -> Dictionary:
	var index:={}
	for a in catalog.get("abilities",[]):index[a.id]=a
	return index

static func _number(value:Variant) -> bool:
	return API.Validator.is_number(value) and value>=0 and value<=1e9

static func _asset(path:String, types:Array) -> bool:
	return path.begins_with("res://") and path==path.simplify_path() and path.get_extension().to_lower() in types and ResourceLoader.exists(path)

static func shape(item:Variant) -> bool:
	if not item is Dictionary or not KINDS.has(item.get("kind")):return false
	for key in ["name","id","description","icon","scene","rarity"]:
		if not item.get(key) is String:return false
	for key in ["weight","price"]:
		if not API.Validator.is_number(item.get(key)):return false
	if not item.get("tags") is Array or not item.get("bindings") is Array or not item.get("properties") is Dictionary:return false
	for t in item.tags:
		if not t is String:return false
	for key in DEFAULTS[item.kind]:
		var base:Variant=DEFAULTS[item.kind][key]
		var value:Variant=item.properties.get(key)
		if base is String or base is bool:
			if typeof(value)!=typeof(base):return false
		elif not API.Validator.is_number(value):return false
	for b in item.bindings:
		if not b is Dictionary or not b.get("ability_id") is String or not b.get("trigger") is String or not b.get("enabled") is bool or not b.get("overrides") is Dictionary:return false
		for key in b.overrides:
			if not key is String or not API.Validator.is_number(b.overrides[key]):return false
	return true

static func check_item(item:Dictionary,index:Dictionary) -> String:
	if not shape(item):return "物品结构不完整"
	return _check_fields(item,index)

static func _check_fields(item:Dictionary,index:Dictionary) -> String:
	if not API.Tags.valid(item.id):return "ID 需用英文、数字或下划线，以点分层"
	if item.name.strip_edges().is_empty():return "请输入物品名称"
	if not RARITY.has(item.rarity):return "请选择品质"
	if not ICONS.has(item.icon) and not _asset(item.icon,["webp","png","svg","jpg","jpeg","tres","res"]):return "图标路径无效"
	if item.icon.get_extension().to_lower() in ["tres","res"] and not load(item.icon) is Texture2D:return "图标需要 Texture2D 贴图"
	if item.scene!="" and not _asset(item.scene,["tscn","scn"]):return "场景路径无效"
	if not _number(item.price) or floor(item.price)!=item.price or not _number(item.weight):return "价格须为非负整数，重量不能为负"
	var seen:={}
	for tag in item.tags:
		if not API.Tags.valid(tag) or seen.has(tag):return "物品标签无效或重复"
		seen[tag]=true
	var props:Dictionary=item.properties
	for key in DEFAULTS[item.kind]:
		var n:Variant=props[key]
		if ENUMS.has(key) and not ENUMS[key].has(n):return "请选择"+LABELS[key]
		if n is int or n is float:
			var integer:bool=key not in ["radius","hold"]
			if not _number(n) or (integer and floor(n)!=n) or (key!="durability" and n<=0):
				return "请检查"+LABELS[key]+"，"+("需要正数" if not integer else ("需要非负整数" if key=="durability" else "需要正整数"))
	if item.kind=="interaction" and props.prompt.strip_edges().is_empty():return "请填写交互提示"
	if item.kind=="consumable" and props.units>props.stack:return "每次消耗不能超过堆叠上限"
	seen.clear()
	for b in item.bindings:
		if not TRIGGERS[item.kind].has(b.trigger):return "请选择触发时机"
		if not index.has(b.ability_id):return "能力已丢失 · "+b.ability_id
		var marker:String=b.trigger+":"+b.ability_id
		if seen.has(marker):return "同一时机重复绑定 · "+b.ability_id
		seen[marker]=true
		for key in b.overrides:
			if not index[b.ability_id].attributes.any(func(attr):return attr.key==key):return "能力已移除属性 · "+key
	return ""

static func validate(data:Dictionary,index:Dictionary) -> Array:
	var errors:=[]
	if data.get("version")!=1 or not data.get("items") is Array:return [{"row":-1,"message":"物品库格式或版本错误"}]
	var ids:={}
	for i in data.items.size():
		var item:Variant=data.items[i]
		if not shape(item):
			errors.append({"row":i,"message":"物品结构不完整"})
			continue
		var err:=_check_fields(item,index)
		if ids.has(item.id):err="ID 重复 · "+item.id
		ids[item.id]=true
		if not err.is_empty():errors.append({"row":i,"message":err})
	return errors

static func read(path:=PATH) -> Dictionary:
	if not FileAccess.file_exists(path):return {"version":1,"items":[]}
	var raw:Variant=JSON.parse_string(FileAccess.get_file_as_string(path))
	if not raw is Dictionary or raw.get("version")!=1 or not raw.get("items") is Array:return {}
	for entry in raw.items:
		if not shape(entry):return {}
	return raw

static func write(data:Dictionary,path:String) -> Error:
	var temp:=path+".%d.%d.tmp"%[OS.get_process_id(),Time.get_ticks_usec()]
	var f:=FileAccess.open(temp,FileAccess.WRITE)
	if not f:return FileAccess.get_open_error()
	var text:=JSON.stringify(data,"\t",false,true)
	f.store_string(text)
	f.flush()
	var err:=f.get_error()
	f.close()
	if err==OK and FileAccess.get_file_as_string(temp)!=text:err=ERR_FILE_CORRUPT
	if err==OK:err=DirAccess.rename_absolute(ProjectSettings.globalize_path(temp),ProjectSettings.globalize_path(path))
	if err!=OK:DirAccess.remove_absolute(ProjectSettings.globalize_path(temp))
	return err

## Reconfigure when publishing a new item catalog. A failed validation keeps the last usable index.
func configure(data:Dictionary, abilities:RefCounted) -> Array:
	var defs:={}
	for entry in data.get("items",[]) if data.get("items") is Array else []:
		if not shape(entry):continue
		for b in entry.bindings:
			if defs.has(b.ability_id):continue
			var a:Dictionary=abilities.get_ability(b.ability_id)
			if not a.is_empty():defs[b.ability_id]=a
	var errors:=validate(data,defs)
	if errors.is_empty():
		_api=abilities
		_items.clear()
		if ClassDB.class_exists(&"EFItemRuntime"):
			_native=ClassDB.instantiate(&"EFItemRuntime")
			_native.prepare(data.items,TRIGGERS)
		else:
			for entry in data.items:_items[entry.id]=entry.duplicate(true)
	return errors

func get_item(id:String)->Dictionary:
	if _native:return _native.get_item(id)
	return _items.get(id,{}).duplicate(true)

## Each binding only names an existing ability. Balance changes stay private until the
## caller accepts the entire group. Inventory and world state belong to the game.
func plan_trigger(id:String, trigger:String, context:={}) -> Dictionary:
	if _native:
		var tags:Variant=context.get("source_tags",[])
		var source:Variant=API.Tags.container(tags) if API.Rules._valid_tags(tags) else null
		return _native.plan_trigger(id,trigger,context,source,SOURCES,_api.resolve_reference)
	if not _items.has(id):return {"ok":false,"error":"物品不存在 · "+id,"plans":[]}
	var item:Dictionary=_items[id]
	if not TRIGGERS[item.kind].has(trigger):return {"ok":false,"error":"未知触发时机","plans":[]}
	if not API.Rules._valid_tags(context.get("source_tags",[])):return {"ok":false,"error":"无效的来源标签","plans":[]}
	var inputs:=context.duplicate(true)
	inputs.source_tags=API.Tags.container(context.get("source_tags",[]))
	for tag in item.tags:inputs.source_tags[tag]=true
	var plans:=[]
	for b in item.bindings:
		if not b.enabled or b.trigger!=trigger:continue
		var ref:Dictionary=_api.make_reference(b.ability_id,SOURCES[item.kind],id,b.overrides)
		var result:Dictionary=_api.resolve_reference(ref,inputs)
		if not result.ok:return {"ok":false,"error":result.error,"ability_id":b.ability_id,"plans":[]}
		plans.append(result)
		for pool in API.Rules.POOLS.values():
			if not inputs.has(pool):inputs[pool]={}
		for change in result.changes:
			inputs[API.Rules.POOLS[change.kind]][change.key]=change.after
	return {"ok":true,"error":"","plans":plans,"state":{"attributes":inputs.get("attributes",{}),"stacks":inputs.get("stacks",{}),"cooldowns":inputs.get("cooldowns",{})}}
