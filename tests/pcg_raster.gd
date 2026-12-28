extends SceneTree
## CPU-only regression checks, including non-unit spacing and negative tile coordinates.
const Brush = preload("res://addons/ef_pcg/terrain_brush.gd")
const Backend = preload("res://addons/ef_pcg/backend.gd")
const Masks = preload("res://addons/ef_pcg/region_masks.gd")
const Grading = preload("res://addons/ef_pcg/terrain_grading.gd")
var checks := 0
var failures := 0
var raster: RefCounted

func check(ok: bool, label: String):
	checks += 1
	if not ok:
		failures += 1
		push_error(label)

func _initialize():
	if not ClassDB.class_exists(&"EFPCGRaster"):
		push_error("Missing EFPCGRaster extension")
		quit(1)
		return
	raster = Backend.raster
	test_coverage()
	test_grading()
	test_wrappers()
	test_brush()
	if "--benchmark" in OS.get_cmdline_user_args(): benchmark()
	print("PCG raster: %d checks, %d failures" % [checks, failures])
	quit(int(failures > 0))

# Reference scan converter. Compute intersections at pixel centres in the same
# global grid before rounding spans, so splitting a tile never changes them.
func reference(data: PackedByteArray, size: Vector2i, polygons: Array, origin: Vector2i, step: float, margin: int) -> PackedByteArray:
	var image := Image.create_from_data(size.x, size.y, false, Image.FORMAT_R8, data)
	for polygon: PackedVector2Array in polygons:
		if polygon.size() < 3: continue
		var scan := {}
		var a := polygon[-1] / step
		for point in polygon:
			var b := point / step
			var first := maxi(origin.y, ceili(minf(a.y, b.y) - 0.5))
			var end := mini(origin.y + size.y, ceili(maxf(a.y, b.y) - 0.5))
			for row in range(first, end):
				if not scan.has(row): scan[row] = []
				scan[row].append(a.x + (row + 0.5 - a.y) * (b.x - a.x) / (b.y - a.y))
			a = b
		for row in scan:
			var spans: Array = scan[row]
			spans.sort()
			for i in range(1, spans.size(), 2):
				var left := maxi(0, floori(spans[i - 1]) - origin.x - margin)
				var right := mini(size.x, ceili(spans[i]) - origin.x + margin)
				if left < right:
					var top := maxi(0, row - origin.y - margin)
					var bottom := mini(size.y, row - origin.y + 1 + margin)
					image.fill_rect(Rect2i(left, top, right - left, bottom - top), Color.WHITE)
	return image.get_data()

func test_coverage():
	var size := Vector2i(97, 63)
	var origin := Vector2i(-64, -32)
	var mask := PackedByteArray()
	mask.resize(size.x * size.y)
	mask.fill(37)
	var before := mask.duplicate()
	var rng := RandomNumberGenerator.new()
	rng.seed = 9281
	for step: float in [0.25, 0.31, 1.0]:
		for margin in [0, 1, 3]:
			for i in 12:
				var shape := PackedVector2Array()
				for j in range(i + 1):
					shape.append(Vector2(rng.randf_range(-80, 45), rng.randf_range(-45, 50)) * step)
				var polygons := [shape, PackedVector2Array([Vector2(0,0), Vector2(-2,0), Vector2(-1,4), Vector2(-1,4)])]
				var expected := reference(mask, size, polygons, origin, step, margin)
				var actual: PackedByteArray = raster.fill_polygons(mask, size, polygons, origin, step, margin)
				check(actual == expected, "Coverage differs for size=%d step=%f margin=%d" % [shape.size(), step, margin])
	check(mask == before, "Coverage mutated the source layer")
	check(raster.fill_polygons(mask, size, [], origin, 0.0).is_empty(), "Reject zero spacing")
	check(raster.fill_polygons(mask, size + Vector2i.ONE, [], origin, 1.0).is_empty(), "Reject a mismatched byte count")
	var outline := PackedVector2Array([Vector2(-5.25,-3), Vector2(2,-3), Vector2(2,1), Vector2(5,6.25), Vector2(-7,4)])
	var full: PackedByteArray = raster.fill_polygons(PackedByteArray(), Vector2i(64,64), [outline], Vector2i(-32,-32), 0.25)
	for offset in [Vector2i.ZERO, Vector2i(32,0), Vector2i(0,32), Vector2i(32,32)]:
		var part: PackedByteArray = raster.fill_polygons(PackedByteArray(), Vector2i(32,32), [outline], offset - Vector2i(32,32), 0.25)
		var same := full.size() == 4096 and part.size() == 1024
		for row in 32:
			var i: int = (row + offset.y) * 64 + offset.x
			same = same and part.slice(row * 32, (row+1)*32) == full.slice(i, i+32)
		check(same, "Tile seams must share the same grid")

func grid(n: int, value: float) -> PackedFloat32Array:
	var array := PackedFloat32Array()
	array.resize(n)
	array.fill(value)
	return array

func test_grading():
	var patch := Rect2i(-4,-2,9,5)
	var n := patch.get_area()
	var heights := grid(n, 10)
	var previous := grid(n, 0)
	var fields := {
		"src":grid(n, 10), "apron":grid(n, 0), "protect":grid(n, INF),
		"influence":grid(n, 0), "ceiling":grid(n, INF), "priority":PackedInt32Array(),
		"tie_in":grid(n, 0), "tie_weight":grid(n, 0), "bank_support":grid(n, 0),
		"sums":grid(n, 4), "total":grid(n, 2),
	}
	fields.priority.resize(n)
	var shore := {"position":Vector3.ZERO,"step":1.0,"row_start":-1.0,"bank_step":1.0,
		"banks": PackedVector2Array([Vector2.ZERO,Vector2.ZERO,Vector2.ZERO])}
	for sample in [10, 13]:
		heights[sample] = 12
		previous[sample] = 2
	for sample in [4, 12, 13, 15, 21, 22, 31, 32]:
		fields.influence[sample] = 1
	fields.priority[12] = 2
	fields.ceiling[12] = 8.25
	fields.protect[15] = 12
	fields.apron[15] = 0.75
	fields.tie_in[15] = 16
	fields.tie_weight[15] = 2
	fields.priority[22] = 7
	fields.bank_support[31] = 0.25
	fields.sums[32] = NAN
	var result: Dictionary = raster.resolve_grading(heights, previous, patch, 1, fields, shore)
	var expected := grid(n, 10)
	expected[12] = 8.25
	expected[15] = 9
	expected[21] = lerpf(10.0, 12.0, smoothstep(0.0, 1.95, 1.0))
	expected[22] = 12
	expected[31] = 10.5
	var deltas := grid(n, 0)
	for i in n: deltas[i] = expected[i] - fields.src[i]
	check(result.original == expected, "Retraction, crossing, apron and seam grades")
	check(result.edits == deltas, "Deltas reflect the stored float32 heights")
	check(result.changed == Rect2i(1, 1, 6, 3) and result.count == 7, "Minimal local dirty rectangle and count")
	check(heights[13] == 12 and previous[13] == 2, "Grading mutated the source buffers")
	var again: Dictionary = raster.resolve_grading(expected, deltas, patch, 1, fields, shore)
	check(again.count == 0 and again.changed == Rect2i(), "Second pass is idempotent")
	fields.priority.resize(1)
	check(raster.resolve_grading(heights, previous, patch, 1, fields, shore).is_empty(), "Reject invalid fields")

# Count successfully handled calls to distinguish parity from a fallback.
class Probe:
	var kernel: RefCounted
	var dense := 0
	var sparse := 0
	var masks := 0
	var resolved := 0
	func fill_polygons(data, size, polygons, origin, step, margin):
		var result: PackedByteArray = kernel.fill_polygons(data, size, polygons, origin, step, margin)
		if not result.is_empty(): masks += 1
		return result
	func resolve_grading(raw, edits, patch, radius, fields, shore):
		var result: Dictionary = kernel.resolve_grading(raw, edits, patch, radius, fields, shore)
		if not result.is_empty(): resolved += 1
		return result
	func paint_region(raw, correction, weights, bounds, area, a, b, half, step, options):
		var result: Dictionary = kernel.paint_region(raw, correction, weights, bounds, area, a, b, half, step, options)
		if result.has("pixels"): dense += 1
		if result.has("indices"): sparse += 1
		return result

class Page extends Resource:
	var height_map: Image

class Ground extends Node3D:
	var page := Page.new()
	var data: Object:
		get: return self
	func get_region(_key: Vector2i) -> Resource:
		return page

func test_wrappers():
	var probe := Probe.new()
	probe.kernel = raster
	Backend._raster = probe
	var ground := Ground.new()
	var key := Vector2i(-1, -2)
	var grade := Grading.new()
	grade.terrain = ground
	grade._side = 16
	grade._step = 0.25
	grade._radius = 2
	grade._layout[key] = ground.page.get_instance_id()
	ground.page.height_map = Image.create(16, 16, false, Image.FORMAT_RF)
	ground.page.height_map.fill(Color(14, 0, 0))
	ground.page.set_meta(Grading.DELTA, grid(256, 2).to_byte_array())
	var outline := PackedVector2Array([Vector2(-2.2,-6.1),Vector2(-3,-4),Vector2(-1,-5)])
	var outputs := []
	for enabled in [false, true]:
		Backend.enabled = enabled
		var result := grade._compute_tile(key, grade._bounds(key))
		var mask := Masks.rasterize([outline], key, 16, 0.25)
		Masks.fill_polygons(mask, [outline], key * 16, 0.25, 1)
		outputs.append([result.area, result.height.get_data(), result.correction.get_data(), mask.get_data()])
		check(result.area == grade._bounds(key) and result.height.get_pixel(0, 0).r == 12
			and result.correction.get_pixel(15, 15).r == 0, "Restore former road on a negative region")
	check(outputs[0] == outputs[1], "R8 and RF wrapper parity")
	check(probe.resolved == 1 and probe.masks == 2, "Wrappers must enter the native kernels")
	Backend._raster = raster
	ground.free()

func make_tile(side: int) -> Brush.Tile:
	var tile := Brush.Tile.new()
	tile.size = side
	tile.origin = Vector2i(-side / 2, -side / 2)
	tile.raw = grid(side * side, 0)
	tile.correction = grid(side * side, 0)
	tile.weights = grid(side * side, 0)
	for i in tile.raw.size():
		tile.raw[i] = sin(i * 0.017) * 0.25
		tile.correction[i] = cos(i * 0.177) * 0.032
	tile.raw[side * (side >> 1) + (side >> 1)] = NAN
	tile.height = Image.create_from_data(side, side, false, Image.FORMAT_RF, tile.raw.to_byte_array())
	return tile

func test_brush():
	var probe := Probe.new()
	probe.kernel = raster
	Backend._raster = probe
	for mode in [Brush.RAISE, Brush.LOWER, Brush.PICK_LEVEL, Brush.FIXED_LEVEL]:
		for shape in [Brush.SPHERE, Brush.BOX, Brush.DRAG_BOX]:
			for curve in 4:
				var fast := Brush.new()
				var reference_brush := Brush.new()
				for brush in [fast, reference_brush]:
					brush.step = 0.31
					brush.mode = mode
					brush.shape = shape
					brush.profile = curve
					brush.feather = 0.83
					brush.power = 0.9
					brush.target = 0.42
				var a := make_tile(48)
				var b := make_tile(48)
				var start := Vector3(0.22,0.2,-0.37)
				var end := Vector3(-3.77,-0.15,1.77)
				for rect: Rect2i in [Rect2i(-5,-4,9,8), Rect2i(-23,-21,45,40), Rect2i(-23,-21,45,40)]:
					var half := Vector3(2.58,0.62,3.0)
					var last := start if rect.size.x < 10 else end
					Backend.enabled = true
					fast._paint_region(a, rect, start, last, half)
					Backend.enabled = false
					reference_brush._paint_region(b, rect, start, last, half)
					check(a.height.get_data() == b.height.get_data() and a.used == b.used and a.weights == b.weights
						and fast.count == reference_brush.count and a.pending == b.pending,
						"Brush mode %d, shape %d, profile %d, width %d" % [mode, shape, curve, rect.size.x])
	check(probe.dense > 0 and probe.sparse > 0, "Exercise both native update paths")
	Backend._raster = raster
	Backend.enabled = true

func benchmark():
	var side := 160
	var times := []
	for native in [false, true]:
		var tile := make_tile(side)
		var brush := Brush.new()
		brush.step = 0.25
		brush.mode = Brush.RAISE
		brush.shape = Brush.SPHERE
		brush.feather = 0.84
		brush.power = 0.75
		Backend.enabled = native
		var samples := []
		for i in 7:
			tile.used.clear()
			tile.weights.fill(0)
			brush.count = 0
			var start := Time.get_ticks_usec()
			brush._paint_region(tile, Rect2i(tile.origin, Vector2i.ONE * side),
				Vector3(-2,0,-2), Vector3(1,0,3), Vector3(19,2,19))
			samples.append(Time.get_ticks_usec() - start)
		samples.sort()
		times.append(samples[3])
		print("PCG stamp %s median %d us, %d changed samples" % ["cpp" if native else "gdscript", samples[3], brush.count])
	print("PCG stamp speedup %.2fx" % (float(times[0]) / maxi(times[1], 1)))
