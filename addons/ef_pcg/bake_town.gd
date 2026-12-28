extends SceneTree
## Entry point shared by the editor, command line and export plugin.
const Bake = preload("res://addons/ef_pcg/bake_cache.gd")
const Baker = preload("res://addons/ef_pcg/region_baker.gd")


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	if not ResourceLoader.exists(Bake.MAP) or not ClassDB.class_exists(&"Terrain3DUtil"):
		push_error("Configure a Terrain3D source map in profile.gd before baking.")
		quit(1)
		return
	root.add_child(Camera3D.new())
	# The tour can preview a different level. Bake the same source as the cache index.
	var town := (load(Bake.MAP) as PackedScene).instantiate()
	var plan := Baker.new()
	plan.setup(town)
	town.set("baking", true)
	town.set("bake_plan", plan)
	root.add_child(town)
	await process_frame
	await process_frame
	var ok := plan.commit()
	town.free()
	quit(0 if ok else 1)
