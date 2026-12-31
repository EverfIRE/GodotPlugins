@tool
extends RefCounted
## Tags in a container are explicit. Parents participate in non-exact queries only.
const MODES := {
	"owned":"能力标识", "require":"持有者需要", "block":"持有者禁止", "grant":"激活时授予",
	"source_require":"来源需要", "source_block":"来源禁止", "target_require":"目标需要",
	"target_block":"目标禁止", "cancel":"按标签取消能力", "block_ability":"按标签阻止能力"
}
const SCOPES := {"owner":"持有者", "source":"来源", "target":"目标"}
const OPERATORS := {"all":"全部满足", "any":"任一满足", "none":"全部排除"}
const MATCHES := {"tree":"包含子标签", "exact":"精确匹配"}
const FAMILIES := {
	"Ability":"能力分类", "State":"角色状态", "Status":"持续状态", "Effect":"效果类型",
	"Event":"游戏事件", "GameplayCue":"表现通知", "Cooldown":"共享冷却", "Cost":"消耗类型",
	"Resource":"可用资源", "Attribute":"属性", "Damage":"伤害", "Element":"元素",
	"Target":"选择目标", "Input":"输入", "Data":"运行时参数", "Action":"动作阶段",
	"Source":"来源类型", "Immunity":"免疫",
	"Item":"物品分类", "Character":"角色分类", "World":"世界状态",
	"Story":"剧情", "Environment":"环境条件"
}
const STANDARD := {
	"Ability.Active":"主动", "Ability.Passive":"被动", "Ability.Channel":"持续引导",
	"Ability.Movement":"位移", "Ability.Reaction":"响应", "Ability.Defense":"防御",
	"State.Casting":"施放中", "State.Moving":"移动中", "State.Dead":"死亡",
	"State.Stun":"眩晕", "State.Silence":"沉默", "State.Invulnerable":"无敌",
	"State.Control":"受控", "State.Control.Frozen":"冻结", "State.Control.Rooted":"定身",
	"State.Channeling":"引导中", "State.Recovery":"恢复中",
	"Status.Stack":"可消耗层数", "Status.Stack.Combo":"连击", "Status.Stack.Mark":"印记",
	"Status.Buff":"增益", "Status.Debuff":"减益", "Status.Stack.Charge":"蓄能层数",
	"Effect.Damage":"伤害效果", "Effect.Heal":"恢复效果", "Effect.Shield":"护盾",
	"Event.Hit":"命中", "Event.Interrupted":"被打断", "Event.Cast.Complete":"施放结束",
	"Event.Cast.Start":"开始施放", "Event.Damage.Received":"受到伤害", "Event.Status.Removed":"状态移除",
	"GameplayCue.FX":"视觉特效", "GameplayCue.Sound":"音效", "GameplayCue.Animation":"动画",
	"GameplayCue.Camera":"镜头", "GameplayCue.UI":"界面", "GameplayCue.Custom":"自定义表现",
	"GameplayCue.FX.Cast":"起手特效", "GameplayCue.FX.Impact":"命中特效",
	"GameplayCue.FX.Loop":"循环特效", "GameplayCue.Sound.Hit":"命中音效",
	"GameplayCue.Animation.Cast":"施放动画", "GameplayCue.Camera.Shake":"镜头震动",
	"GameplayCue.UI.Feedback":"界面反馈", "Cooldown.Global":"公共冷却",
	"Cooldown.Group.Fire":"火系冷却", "Cost.Attribute":"属性消耗", "Cost.Stack":"层数消耗",
	"Resource.Mana":"法力", "Resource.Stamina":"体力", "Resource.Energy":"能量",
	"Attribute.Health":"生命值", "Attribute.Attack":"攻击力", "Damage.Physical":"物理",
	"Damage.Magical":"魔法", "Element.Fire":"火", "Element.Ice":"冰",
	"Target.Hostile":"敌对", "Target.Ally":"友方", "Target.Self":"自身",
	"Input.Pressed":"按下", "Input.Released":"松开", "Data.Magnitude":"外部强度",
	"Data.Duration":"持续时长", "Data.StackCount":"层数", "Data.Cost":"消耗量",
	"Source.Skill":"技能来源", "Source.Item":"道具来源", "Source.Equipment":"装备来源",
	"Source.Modification":"改造来源", "Source.Consumable":"消耗品来源", "Source.Interaction":"交互来源",
	"Action.Start":"起手", "Action.Recovery":"收招", "Source.Environment":"环境",
	"Immunity.Control":"免疫控制", "Immunity.Damage":"伤害免疫"
}
static var _native = ClassDB.instantiate(&"EFTagIndex") if ClassDB.class_exists(&"EFTagIndex") else null

static var _path := RegEx.create_from_string(r"^[A-Za-z_][A-Za-z_0-9]*(?:\.[A-Za-z_][A-Za-z_0-9]*)*\z")

static func valid(value: Variant) -> bool:
	if _native != null: return value is String and _native.valid(value)
	return value is String and value.length() <= 256 and _path.search(value) != null

static func matches(tag: String, requested: String, exact := false) -> bool:
	return tag == requested or (not exact and tag.begins_with(requested + "."))

static func parent(tag: String) -> String:
	var dot := tag.rfind(".")
	return tag.left(dot) if dot >= 0 else ""

static func container(explicit: Variant) -> Dictionary:
	var result := {}
	if explicit is Array or explicit is PackedStringArray or explicit is Dictionary:
		for tag in explicit:
			if valid(tag):
				result[tag] = true
	return result

static func has(tags: Dictionary, requested: String, exact := false) -> bool:
	if tags.has(requested):
		return true
	if not exact:
		for tag in tags:
			if tag.begins_with(requested + "."):
				return true
	return false

## Each group accepts tags and nested groups. An invalid child fails the entire query.
static func query(tags: Variant, expression: Dictionary) -> bool:
	return query_container(container(tags), expression)

static func query_container(tags: Dictionary, expression: Dictionary) -> bool:
	if _native != null:
		var index:RefCounted=ClassDB.instantiate(&"EFTagIndex")
		index.prepare(tags.keys())
		return index.query(expression)
	return _test(tags,expression,0)==1

static func _test(tags: Dictionary, group: Dictionary, depth: int) -> int:
	var op: Variant = group.get("op")
	var match_mode: Variant = group.get("match", "tree")
	if depth > 32 or not OPERATORS.has(op) or not MATCHES.has(match_mode):
		return -1
	var keys: Variant = group.get("keys", [])
	var children: Variant = group.get("groups", [])
	if not keys is Array or not children is Array:
		return -1
	var hits := 0
	for key in keys:
		if not valid(key): return -1
		hits += int(has(tags, key, match_mode == "exact"))
	for child in children:
		if not child is Dictionary: return -1
		var hit := _test(tags, child, depth + 1)
		if hit < 0: return -1
		hits += hit
	match op:
		"all": return int(hits == keys.size() + children.size())
		"any": return int(hits > 0)
		_: return int(hits == 0)

## A reference carries the field and optional array index so the editor can rename it atomically.
static func references(ability: Dictionary) -> Array:
	if _native != null: return _native.references(ability)
	var refs := []
	for section in ["tags", "events", "effects", "chains", "queries", "costs", "cues"]:
		var rows: Array = ability.get(section, [])
		for i in rows.size():
			var row: Dictionary = rows[i]
			if section == "effects" and row.type not in ["tag","event"]: continue
			if section == "costs" and row.kind == "attribute": continue
			var field := "event" if section == "chains" else "key"
			if section == "queries":
				for j in row.keys.size():
					refs.append([row.keys[j],section,i,"keys",j])
				continue
			refs.append([row[field],section,i,field,-1])
			if section == "cues" and row.trigger == "event":
				refs.append([row.ref,section,i,"ref",-1])
	return refs

static func dictionary(catalog: Dictionary) -> Dictionary:
	var result := FAMILIES.duplicate()
	result.merge(STANDARD)
	result.merge(catalog.get("tag_dictionary", {}), true)
	for ability in catalog.abilities:
		for ref in references(ability):
			if not result.has(ref[0]): result[ref[0]] = ""
	for key in result.keys():
		var ancestor := parent(key)
		while not ancestor.is_empty() and not result.has(ancestor):
			result[ancestor] = ""
			ancestor = parent(ancestor)
	return result
