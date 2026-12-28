@tool
extends RefCounted
const Backend = preload("backend.gd")
const UNSET := Vector2i(2147483647, 2147483647)

## Distance to the nearest edge. Preserve request order and active-page hysteresis.
static func select(cells: Dictionary, active: Dictionary, at: Vector2, span: float,
		radius: float, margin: float, overview: bool, limit: int) -> Dictionary:
	if span <= 0.0 or limit < 1:
		return {}
	radius = maxf(0.0, radius)
	margin = maxf(0.0, margin)
	if Backend.core:
		return Backend.core.select_regions(cells, active, at, span, radius, margin, overview, limit)
	var keep := radius + margin
	var distances := {}
	var closest := UNSET
	var minimum := INF
	for cell: Vector2i in cells:
		var lo := Vector2(cell) * span
		var distance := at.distance_to(at.clamp(lo, lo + Vector2.ONE * span))
		if distance < minimum:
			minimum = distance
			closest = cell
		if overview or distance <= (keep if active.has(cell) else radius):
			distances[cell] = distance
	if distances.is_empty() and closest != UNSET:
		distances[closest] = minimum
	if distances.size() > limit:
		var keys := distances.keys()
		keys.sort_custom(func(a, b): return distances[a] < distances[b])
		for i in range(limit, keys.size()):
			distances.erase(keys[i])
	return distances
