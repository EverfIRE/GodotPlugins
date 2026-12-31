@tool
extends RefCounted
## Closed-form editor statistics for one opening. Probabilities are [0,1]
## internally. The chance of any award must respect the shared parent gate.


static func _weight(rows:Array) -> float:
	var total := 0.0
	for row in rows:
		if row.enabled:total += maxf(0,row.weight)
	return total


static func share(row:Dictionary, siblings:Array) -> float:
	if not row.enabled:return 0.0
	var total := _weight(siblings)
	return 100.0 * maxf(0,row.weight) / total if total > 0 else 0.0


# Equivalent to 1 - (1-p)^n. Doubling the number of draws avoids rounding
# unusually rare events down to zero when subtracting from one.
static func _at_least_once(p:float, n:int) -> float:
	var hit := 0.0
	while n > 0:
		if n & 1:hit += (1.0 - hit) * p
		p += (1.0 - p) * p
		n >>= 1
	return hit


# Independent siblings can both hit. Weighted siblings are mutually exclusive,
# so sum their weighted hits and normalize once all siblings have been visited.
static func _combine(current:float, p:float, weighted:bool) -> float:
	return current + p if weighted else current + (1.0 - current) * p


static func analyze(pool:Dictionary) -> Dictionary:
	var weighted:bool = pool.mode == "weighted"
	var divisor := maxf(1.0,_weight(pool.groups)) if weighted else 1.0
	var totals := {}
	var any_hit := 0.0
	for group in pool.groups:
		var choose_one:bool = group.mode == "weighted"
		var denom := maxf(1.0,_weight(group.entries)) if choose_one else 1.0
		var factor:float = group.chance / 100.0 if group.enabled else 0.0
		if weighted:factor *= group.weight
		var group_hit := 0.0
		for entry in group.entries:
			var id:String = entry.item_id
			if not totals.has(id):totals[id] = {"chance":0.0, "expected":0.0}
			if not entry.enabled or factor == 0.0:continue
			var p:float = entry.chance / 100.0
			if choose_one:p *= entry.weight
			group_hit = _combine(group_hit,p,choose_one)
			p /= denom
			var hit := factor * _at_least_once(p,group.rolls)
			var row:Dictionary = totals[id]
			row.chance = _combine(row.chance,hit,weighted)
			row.expected += factor * group.rolls * p * (entry.min + entry.max) * 0.5
		var success := factor * _at_least_once(group_hit / denom,group.rolls)
		any_hit = _combine(any_hit,success,weighted)
	for id in totals:
		var row:Dictionary = totals[id]
		row.chance = pool.chance * _at_least_once(row.chance / divisor,pool.rolls)
		row.expected *= pool.chance / 100.0 * pool.rolls / divisor
	return {"empty":100.0 - pool.chance * _at_least_once(any_hit / divisor,pool.rolls), "items":totals}
