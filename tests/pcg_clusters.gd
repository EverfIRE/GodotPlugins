extends SceneTree
## Headless parity tests. Append -- --benchmark for steady-state camera timings.
const Clusters = preload("res://addons/ef_pcg/instances/cluster_tree.gd")
var native := Clusters.new()
var reference := Clusters.new(false)
var camera: Camera3D
var checks := 0
var failures := 0

func check(ok: bool, label: String) -> void:
	checks += 1
	if not ok:
		failures += 1
		push_error(label)

func _initialize() -> void:
	run.call_deferred()

func run() -> void:
	if not ClassDB.class_exists(&"EFPCGClusters"):
		push_error("Missing EFPCGClusters extension")
		quit(1)
		return
	var viewport := SubViewport.new()
	viewport.size = Vector2i(1440, 810)
	root.add_child(viewport)
	camera = Camera3D.new()
	viewport.add_child(camera)
	camera.make_current()
	test_snapshot()
	test_edges()
	test_cameras()
	if "--benchmark" in OS.get_cmdline_user_args(): benchmark()
	viewport.free()
	print("PCG clusters: %d checks, %d failures" % [checks, failures])
	quit(int(failures > 0))

func test_snapshot() -> void:
	var snapshot: RefCounted = ClassDB.instantiate(&"EFPCGClusters")
	var boxes := PackedVector3Array()
	for i in 4:
		boxes.append(Vector3(-1, -1, -1))
		boxes.append(Vector3(2, 2, 2))
	check(snapshot.prepare(boxes, PackedInt32Array([4, 4, 4, 4])), "valid tree")
	check(not snapshot.prepare(boxes, PackedInt32Array([4, 3, 4, 4])), "crossing subtrees")
	check(not snapshot.prepare(boxes, PackedInt32Array([4, 4, 4, 5])), "past end")
	check(not snapshot.prepare(boxes, PackedInt32Array([3, 3, 3])), "missing bounds")
	check(snapshot.query([], 0.0, Vector3.ZERO, INF) == PackedInt32Array([0, 0, 0, 0]),
		"invalid updates must keep the previous snapshot intact")
	check(snapshot.query([Plane(Vector3.RIGHT, 1)], 0.0, Vector3.ZERO, INF) ==
		PackedInt32Array([4, 0, 0, 0]), "plane touching an AABB")
	check(snapshot.query([Plane(Vector3.RIGHT, 2)], 0.0, Vector3.ZERO, INF) ==
		PackedInt32Array([1, 1, 1]), "rejection of a whole branch")

func aim(focus: Vector3, angle: float, distance: float) -> void:
	camera.rotation = Vector3(-0.94, angle, 0)
	camera.position = focus + camera.basis.z * distance
	camera.force_update_transform()
	camera.reset_physics_interpolation()

func put(id: Variant, box: AABB) -> void:
	native.put(id, box)
	reference.put(id, box)

func compare(label: String, padding := 0.0, anchor := Vector3.ZERO, radius := INF) -> Dictionary:
	var got := native.query(camera, padding, anchor, radius)
	var expected := reference.query(camera, padding, anchor, radius)
	if not native.leaves.is_empty():
		check(native.backend() == "cpp" and reference.backend() == "gdscript", label + " dispatch")
	check(got == expected and got.keys() == expected.keys(), label + " ordered keys")
	check(native.tests == reference.tests and native.rejected == reference.rejected and
		native.pruned == reference.pruned and native.accepted == reference.accepted, label + " stats")
	check(native.accepted == got.size() and native.accepted + native.rejected == native.leaves.size(),
		label + " accounting")
	return got

func test_edges() -> void:
	var focus := Vector3(-96, 0, -32)
	aim(focus, 0.2, 64)
	compare("empty")
	put(&"point", AABB(focus, Vector3.ZERO))
	put(-7, AABB(focus + Vector3(-15, -1, -1), Vector3(10, 2, 2)))
	put(Vector2i(-2, -3), AABB(focus + Vector3(5, 0, 0), Vector3(123, 4, 3)))
	check(native.root.children.has(Vector2i(-2, -1)), "floor division at a negative boundary")
	check(compare("zero radius", 0.0, focus, 0.0).keys() == [&"point"], "only the point")
	check(compare("touching radius", 0.0, focus + Vector3.UP * 100, 5.0).size() == 3,
		"distance uses XZ and whole bounds")
	put(-7, AABB(Vector3(2500, 0, 30), Vector3.ONE))
	check(not compare("replace").has(-7), "moved outside")
	# Keep the same leaf objects, and refit before query as callers can do.
	for tree: Clusters in [native, reference]:
		var leaf: Clusters.Branch = tree.leaves[-7]
		leaf.box = AABB(focus, Vector3.ONE)
		leaf.parent.invalidate()
		tree.root.refit()
	check(compare("external refit").has(-7), "moved inside")
	var object := RefCounted.new()
	var weak: WeakRef = weakref(object)
	put(object, AABB(focus, Vector3.ONE))
	check(compare("object key").has(object), "object identity")
	for tree: Clusters in [native, reference]:
		tree.erase(object)
		tree.erase(-7)
		tree.erase(-7)
	object = null
	check(weak.get_ref() == null, "erased object must not be kept by the snapshot")
	compare("erase")
	native.clear()
	reference.clear()
	compare("clear")

func test_cameras() -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 140784
	for i in 4096:
		var low := Vector3(rng.randf_range(-380, 380), rng.randf_range(-8, 12), rng.randf_range(-380, 380))
		var size := Vector3(rng.randf_range(0, 12), rng.randf_range(1, 21), rng.randf_range(0, 12))
		put(i, AABB(low, size))
	for ortho in [true, false]:
		if ortho: camera.set_orthogonal(275, 0.1, 550)
		else: camera.set_perspective(72, 0.1, 550)
		for i in 12:
			var focus := Vector3(-145 + i * 17, 0, 70 - i * 9)
			aim(focus, i * 0.53, 210)
			compare("unlimited %s %d" % [ortho, i], -0.3)
			compare("limited %s %d" % [ortho, i], 3.1, focus, 119.7)
			check(native.pruned > 0 and native.accepted > 0, "mixed visible and culled")

func benchmark() -> void:
	var totals: Array[int] = []
	var timings: Array[int] = []
	for tree: Clusters in [reference, native]:
		var total := 0
		var start := Time.get_ticks_usec()
		for i in 48:
			aim(Vector3.ZERO, i * 0.07, 210)
			total += tree.query(camera, 1.5, Vector3.ZERO, 170.0).size()
		timings.append(Time.get_ticks_usec() - start)
		totals.append(total)
	check(totals[0] == totals[1] and totals[0] > 0, "benchmark parity")
	print("4096 leaves x 48 queries, accepted %d, GDScript %d us, C++ %d us, %.2fx" %
		[totals[0], timings[0], timings[1], float(timings[0]) / maxi(1, timings[1])])
