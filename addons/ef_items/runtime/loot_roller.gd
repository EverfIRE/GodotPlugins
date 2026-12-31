@tool
extends RefCounted
## Low-level engine. Call the catalog API for validation before prepare().
## Definitions are flattened into enabled nodes, cumulative weights and dense
## item slots once, so both backends receive the same immutable input.
const NATIVE := &"EFLootRuntime"
const MAX_GROUPS := 256
const MAX_ENTRIES := 512
const MAX_ROLLS := 100
const MAX_WEIGHT := 1_000_000
const MAX_TRIALS := 100_000
const MAX_COUNT := 1_000_000_000
const MAX_VISITS := 10_000
const MAX_BATCH_VISITS := 10_000_000
var _native: RefCounted
var _pools := {}
var _limits := {}

func _init(use_native := true):
	if use_native and ClassDB.class_exists(NATIVE):
		_native = ClassDB.instantiate(NATIVE)

func backend() -> String:
	return "cpp" if _native else "gdscript"

static func valid_chance(n: float) -> bool:
	if n == 0.0 or n == 100.0: return true
	if not is_finite(n) or n < 0.0 or n > 100.0: return false
	var rounded := roundf(n * 10000.0)
	return rounded >= 1.0 and rounded < 1000000.0 and absf(n * 10000.0 - rounded) < 0.00000001

static func integer(n: Variant, limit: int) -> bool:
	return (n is int or n is float) and n >= 1 and n <= limit and floor(n) == n

# Worst case number of entry checks, counting empty group draws as one.
static func visits(pool: Dictionary) -> int:
	var count := 0
	for group in pool.groups:
		if not group.enabled: continue
		var candidates := 1
		if group.mode == "independent":
			candidates = 0
			for row in group.entries:
				if row.enabled: candidates += 1
		var cost := maxi(1, candidates) * int(group.rolls)
		count = maxi(count, cost) if pool.mode == "weighted" else count + cost
	return maxi(1, count) * int(pool.rolls)

func max_trials(pool_id: String) -> int:
	return _limits.get(pool_id, 0)

static func _compile(src: Dictionary, children: String, slots: Dictionary) -> Dictionary:
	# Never narrow invalid numeric inputs into the unsigned native representation.
	if not integer(src.rolls, MAX_ROLLS) or not valid_chance(src.chance): return {}
	if src[children].size() > (MAX_GROUPS if children == "groups" else MAX_ENTRIES): return {}
	var branch := {"id":src.id, "chance":roundi(float(src.chance) * 10000.0),
		"rolls":int(src.rolls), "nodes":[], "limits":PackedInt64Array()}
	var weight := 0
	for row in src[children]:
		if not integer(row.weight, MAX_WEIGHT) or not valid_chance(row.chance): return {}
		if not row.enabled:
			continue
		if src.mode == "weighted":
			weight += int(row.weight)
			branch.limits.append(weight)
		if children == "groups":
			var group := _compile(row, "entries", slots)
			if group.is_empty(): return {}
			branch.nodes.append(group)
		else:
			if not integer(row.min, MAX_COUNT) or not integer(row.max, MAX_COUNT) or row.min > row.max: return {}
			if not slots.has(row.item_id):
				slots[row.item_id] = slots.size()
			branch.nodes.append({"slot":slots[row.item_id], "chance":roundi(float(row.chance) * 10000.0),
				"min":int(row.min), "span":int(row.max) - int(row.min) + 1})
	return branch

func prepare(pools: Array) -> bool:
	var compiled := {}
	var limits := {}
	for pool in pools:
		if compiled.has(pool.id): return false
		var slots := {}
		var branch := _compile(pool, "groups", slots)
		if branch.is_empty(): return false
		var cost := visits(pool)
		if cost > MAX_VISITS: return false
		limits[pool.id] = mini(MAX_TRIALS, floori(float(MAX_BATCH_VISITS) / cost))
		branch.ids = slots.keys()
		compiled[pool.id] = branch
	if _native and not _native.prepare(compiled.values()): return false
	if not _native: _pools = compiled
	_limits = limits
	return true

# Reference implementation for hosts without GDExtension. Match the SFC32
# stream and integer rejection sampling in native/src/loot.hpp bit for bit.
class Trial:
	const MASK := 0xffffffff
	var a: int
	var b: int
	var c := 0x9e3779b9
	var counter := 1
	var ids: Array
	var trace: bool
	var events := []
	var ordered := []
	var totals := PackedInt64Array()
	var hits := PackedInt64Array()
	var last := PackedInt64Array()
	var trial := 0
	var received := false

	func _init(seed_value: int, items: Array, keep_events: bool):
		a = seed_value & MASK
		b = (seed_value >> 32) & MASK
		for i in 16: _next()
		ids = items
		trace = keep_events
		totals.resize(items.size())
		hits.resize(items.size())
		last.resize(items.size())
		last.fill(-1)

	func _next() -> int:
		var value := (a + b + counter) & MASK
		counter = (counter + 1) & MASK
		a = b ^ (b >> 9)
		b = (c + (c << 3)) & MASK
		c = (((c << 21) | (c >> 11)) + value) & MASK
		return value

	func below(bound: int) -> int:
		var threshold := 0x100000000 % bound
		var v := _next()
		while v < threshold: v = _next()
		return v % bound

	func passes(chance: int) -> bool:
		return chance == 1000000 or (chance != 0 and below(1000000) < chance)

	func grant(group_id: String, entry: Dictionary):
		var count: int = entry.min
		if entry.span != 1: count += below(entry.span)
		var slot: int = entry.slot
		if trace:
			events.append({"item_id":ids[slot], "count":count, "group_id":group_id})
			if totals[slot] == 0: ordered.append(slot)
		received = true
		totals[slot] += count
		if last[slot] != trial:
			last[slot] = trial
			hits[slot] += 1

	func visit(branch: Dictionary):
		var nodes: Array = branch.nodes
		if nodes.is_empty(): return
		var limits: PackedInt64Array = branch.limits
		for pass_index in branch.rolls:
			var first := 0
			var end := nodes.size()
			if not limits.is_empty():
				first = limits.bsearch(below(limits[-1]), false)
				end = first + 1
			for i in range(first, end):
				var child: Dictionary = nodes[i]
				if not passes(child.chance): continue
				if child.has("slot"): grant(branch.id, child)
				else: visit(child)

	func roll(pool: Dictionary) -> bool:
		received = false
		trial += 1
		if not passes(pool.chance): return false
		visit(pool)
		return true

static func _missing(id: String) -> Dictionary:
	return {"ok":false, "error":"掉落池不存在 · "+id, "drops":[]}

func plan(pool_id: String, seed_value: int) -> Dictionary:
	if _native: return _native.plan(pool_id, seed_value)
	if not _pools.has(pool_id): return _missing(pool_id)
	var pool: Dictionary = _pools[pool_id]
	var run := Trial.new(seed_value, pool.ids, true)
	var triggered := run.roll(pool)
	var drops := []
	for slot in run.ordered:
		drops.append({"item_id":run.ids[slot], "count":run.totals[slot]})
	return {"ok":true, "drops":drops, "events":run.events, "triggered":triggered}

func simulate(pool_id: String, seed_value: int, trials: int) -> Dictionary:
	var limit := max_trials(pool_id)
	if limit == 0: return _missing(pool_id)
	if trials < 1 or trials > limit:
		return {"ok":false, "error":"当前掉落池单批可模拟 1 至 %d 次"%limit, "drops":[]}
	if _native: return _native.simulate(pool_id, seed_value, trials)
	var pool: Dictionary = _pools[pool_id]
	var run := Trial.new(seed_value, pool.ids, false)
	var empty := 0
	for i in trials:
		run.roll(pool)
		if not run.received: empty += 1
	var items := {}
	for i in run.ids.size():
		items[run.ids[i]] = {"hits":run.hits[i], "total":run.totals[i]}
	return {"ok":true, "trials":trials, "empty":empty, "items":items}
