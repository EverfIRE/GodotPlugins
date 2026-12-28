extends SceneTree
## Exercise the real page builder. No terrain extension or map is required.
const Backend = preload("res://addons/ef_pcg/backend.gd")
const Layer = preload("res://addons/ef_pcg/ecology_layer.gd")
const Cells = preload("res://addons/ef_pcg/meadow_cells.gd")
const SIDE := 64
const STEP := 0.25
var checks := 0
var failures := 0
var cells := Cells.new()
var rng := RandomNumberGenerator.new()
var center := Layer.cell(Vector2.ZERO)

func check(ok: bool, label: String) -> void:
	checks += 1
	if not ok:
		failures += 1
		push_error(label)

func _initialize() -> void:
	run.call_deferred()

func run() -> void:
	if not Backend.meadow:
		push_error("Missing EFPCGMeadow extension")
		quit(1)
		return
	rng.seed = 9037
	cells.meadow = Node3D.new()
	root.add_child(cells.meadow)
	cells.data = Layer.new()
	cells.patterns.append(pattern())
	check(Backend.meadow.compact(PackedFloat32Array(), 1, Vector2.ZERO, {}, {}).is_empty(),
		"short buffer requests fallback")
	check(Backend.meadow.compact(cells.patterns[0], Cells.LIMIT, Vector2.ZERO, {},
		{"cover": PackedByteArray([255]), "cover_origin": Vector2.ZERO,
		"cover_size": Vector2i(8, 8), "cover_step": STEP}).is_empty(), "reject truncated mask")
	test_negative_edge()
	compare(center, "no terrain")
	cells.cover.mask = Image.create(cells.cover.SIZE.x, cells.cover.SIZE.y, false, Image.FORMAT_R8)
	cells.cover.mask.fill_rect(Rect2i(Vector2i(-cells.cover.ORIGIN / STEP), Vector2i(9, 24)), Color.WHITE)
	cells.removed[center] = {0: true, 3: true, 177: true, 703: true}
	cells.inserted[center] = ["grass/edited"]
	cells.data.records["grass/edited"] = {"kind": "grass", "pose": Transform3D(Basis.IDENTITY,
		Vector3(-0.5, 0, -0.5)), "height_bias": 0.25}
	var edited := compare(center, "growth, overrides and exclusions")
	check(edited.extra == ["grass/edited"] and edited.values[7] == 0.25, "edited transform kept first")
	check(edited.slots.size() < Cells.LIMIT and not edited.slots.has(177), "exclusion")
	make_masks()
	for i in 5:
		cells.meadow.rotation.y = 0.17 * i
		cells.meadow.position = Vector3(-2.01 * i, 17, 1.12 * i)
		for x in range(-1, 2):
			for z in range(-1, 2):
				compare(center + Vector2i(x, z), "transform %d cell %d/%d" % [i, x, z])
	cells.meadow.transform = Transform3D.IDENTITY
	var tile: Dictionary = cells.masks.tiles[Vector2i.ZERO]
	tile.coverage.fill(Color.BLACK)
	var key := Layer.cell(Vector2(10, 10))
	var before := compare(key, "before paving")
	tile.coverage.fill(Color.WHITE)
	var after := compare(key, "after paving", false)
	check(before.slots.size() > after.slots.size(), "changed image is read on the next build")
	tile.coverage.fill(Color.BLACK)
	if "--benchmark" in OS.get_cmdline_user_args(): benchmark()
	cells.meadow.free()
	print("PCG meadow: %d checks, %d failures" % [checks, failures])
	quit(int(failures > 0))

# Translating before taking the fraction rounds 0.43999958 up to 0.44000244.
# The two foliage candidates straddle the 0.44 paving rejection threshold.
func test_negative_edge() -> void:
	var pixels := PackedByteArray()
	pixels.resize(256 * 256)
	pixels[256 + 248] = 255
	var layers := {"side": 256, "step": 1.0,
		"tiles": [[Vector2i(-256, 0), pixels, PackedByteArray()]]}
	var samples := PackedFloat32Array()
	samples.resize(32)
	samples[3] = -8.06
	samples[19] = -8.05999
	samples[11] = 1.5
	samples[27] = 1.5
	var result: Dictionary = Backend.meadow.compact(samples, 2, Vector2.ZERO, {}, layers)
	check(result.slots == PackedInt32Array([0]), "global fractions near a negative tile seam")

func pattern() -> PackedFloat32Array:
	var result := PackedFloat32Array()
	for i in 960:
		var x := rng.randf_range(-0.25, 8.25)
		var z := rng.randf_range(-0.25, 8.25)
		if i < 48:
			# Includes negative tile seams, half texels and ambiguous control taps.
			x = (i % 5 - 2) * STEP
			z = [-0.5, -0.486, 0.486, 0.5, 0.0, 1.0][i % 6] * STEP
		result.append_array(PackedFloat32Array([1, 0, 0, x, 0, 1, 0, 0, 0, 0, 1, z, i, 0.5, 1, 0]))
	return result

func make_masks() -> void:
	cells.masks = {"_step": STEP, "_size": SIDE, "tiles": {}}
	for x in range(-2, 2):
		for z in range(-2, 2):
			if x == -2 and z == 0: continue
			var pixels := PackedByteArray()
			var bits := PackedInt32Array()
			for i in SIDE * SIDE:
				pixels.append(rng.randi() % 256)
				bits.append([0, 0, 4, 2 << 27, 3 << 22 | 255 << 14, 2 << 27 | 1 << 14][rng.randi() % 6])
			cells.masks.tiles[Vector2i(x, z)] = {
				"coverage": Image.create_from_data(SIDE, SIDE, false, Image.FORMAT_R8, pixels),
				"control": Image.create_from_data(SIDE, SIDE, false, Image.FORMAT_RF, bits.to_byte_array())}

func compare(key: Vector2i, label: String, require_native := true) -> Dictionary:
	Backend.enabled = false
	var expected := cells._build(key)
	Backend.enabled = true
	var previous := cells.compacted
	var actual := cells._build(key)
	if require_native: check(cells.compacted == previous + 1, label + " native dispatch")
	check(actual.slots == expected.slots, label + " ordered slots")
	check(actual.values.to_byte_array() == expected.values.to_byte_array(), label + " instance bytes")
	check(actual.extra == expected.extra and actual.tiers == expected.tiers, label + " metadata")
	return actual

func benchmark() -> void:
	var timings: Array[int] = []
	var counts: Array[int] = []
	for enabled in [false, true]:
		Backend.enabled = enabled
		var start := Time.get_ticks_usec()
		var count := 0
		for i in 96:
			var key := center + Vector2i(i % 4 - 2, i / 4 % 4 - 2)
			count += cells._build(key).slots.size()
		timings.append(Time.get_ticks_usec() - start)
		counts.append(count)
	check(counts[0] == counts[1] and counts[0] > 0, "benchmark parity")
	print("768 candidates x 96 pages, accepted %d, GDScript %d us, C++ %d us, %.2fx" %
		[counts[0], timings[0], timings[1], float(timings[0]) / maxi(1, timings[1])])
