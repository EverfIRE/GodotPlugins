@tool
extends RefCounted
## Only the small index is mutable. Cells and shared surface payloads have
## content-addressed names, so a half-finished bake never replaces a working set.
const Profile = preload("profile.gd")
const MAP = Profile.MAP
const PREVIEW = Profile.PREVIEW
const REGIONS = Profile.REGIONS
const LOCAL = Profile.LOCAL
const PACKED = Profile.PACKED
const INDEX := "index.res"
const FORMAT := 3
const GROUPS := ["RoadNetwork", "Pavements"]


static func digest(value: Variant) -> String:
	var ctx := HashingContext.new()
	ctx.start(HashingContext.HASH_SHA256)
	ctx.update(var_to_bytes(value))
	return ctx.finish().hex_encode()


static func directory() -> String:
	return LOCAL if OS.has_feature("editor") else PACKED


static func pipeline() -> String:
	var key := str(FORMAT, "/", Engine.get_version_info().hex)
	for script in ["surface", "frontage", "road_network", "junction_profile", "junction_relief", "road_sections", "surface_builder", "region_masks", "bake_cache", "bake_town", "region_baker"]:
		key += FileAccess.get_sha256("res://addons/ef_pcg/" + script + ".gd")
	for file in Profile.PIPELINE_INPUTS:
		key += FileAccess.get_sha256(file)
	# Increment on incompatible changes to native mesh or mask output.
	return (key + "/ef-pcg-channels-v3").sha256_text()


static func sources() -> Dictionary:
	var entries := {}
	var names := DirAccess.get_files_at(REGIONS)
	names.sort()
	for name in names:
		if name.begins_with("terrain3d") and name.ends_with(".res"):
			var key: Vector2i = ClassDB.class_call_static(&"Terrain3DUtil", &"filename_to_location", name)
			entries[key] = FileAccess.get_sha256(REGIONS + name)
	return entries


static func signature() -> String:
	return digest([pipeline(), FileAccess.get_sha256(MAP), FileAccess.get_sha256(PREVIEW), sources()])


static func read_file(name: String, base := "") -> Resource:
	var path := (directory() if base.is_empty() else base) + name
	if name.is_empty() or not FileAccess.file_exists(path):
		return null
	return ResourceLoader.load(path, "Resource", ResourceLoader.CACHE_MODE_IGNORE)


static func index(base := "") -> Dictionary:
	var data := read_file(INDEX, base)
	if data and data.get_meta("format", -1) == FORMAT:
		return data.get_meta("catalog", {})
	return {}


static func files(catalog: Dictionary) -> Array[String]:
	var result: Array[String] = []
	for group in ["cells", "parts"]:
		for item in catalog[group].values():
			if not result.has(item.file):
				result.append(item.file)
	return result


static func intact(path: String, sha: String) -> bool:
	return not sha.is_empty() and FileAccess.file_exists(path) and FileAccess.get_sha256(path) == sha


static func is_current() -> bool:
	var catalog := load_current()
	if catalog.is_empty() or catalog.signature != signature():
		return false
	# Only the build/export hook verifies all payload bytes. Play only opens
	# the nearby pages. A failed check is repaired in isolation by the baker.
	var hashes: Dictionary = read_file(INDEX).get_meta("checksums", {})
	for name in files(catalog):
		if not intact(LOCAL + name, hashes.get(name, "")):
			return false
	return true


static func load_current() -> Dictionary:
	var catalog := index()
	if catalog.is_empty():
		return {}
	# F5 verifies source hashes before launching. A direct --path run should
	# not read every distant region or deserialize any unrequested cells.
	if OS.has_feature("editor"):
		if catalog.map != FileAccess.get_sha256(MAP) or catalog.preview != FileAccess.get_sha256(PREVIEW) or catalog.code != pipeline():
			return {}
		var paths := DirAccess.get_files_at(REGIONS)
		var count := 0
		for file in paths:
			if file.begins_with("terrain3d") and file.ends_with(".res"):
				count += 1
				var loc: Vector2i = ClassDB.class_call_static(&"Terrain3DUtil", &"filename_to_location", file)
				if not catalog.cells.has(loc) or catalog.cells[loc].mtime != FileAccess.get_modified_time(REGIONS + file):
					return {}
		if count != catalog.cells.size():
			return {}
		for name in files(catalog):
			if not FileAccess.file_exists(LOCAL + name):
				return {}
	return catalog


## Only collect files owned by this writer and only after an atomic commit.
## Keep one previous generation for a running editor preview.
static func retire(catalog: Dictionary, previous: Dictionary) -> void:
	var keep := {}
	for manifest in [catalog, previous]:
		if not manifest.is_empty():
			for name in files(manifest):
				keep[name] = true
	var generated := RegEx.create_from_string("^(surface|cell_-?[0-9]+_-?[0-9]+)_[0-9a-f]{64}[.]res$")
	for name in DirAccess.get_files_at(LOCAL):
		if not keep.has(name) and generated.search(name):
			DirAccess.remove_absolute(ProjectSettings.globalize_path(LOCAL + name))


static func publish(data: Resource, name: String, base := LOCAL) -> bool:
	var target := ProjectSettings.globalize_path(base + name)
	if DirAccess.make_dir_recursive_absolute(target.get_base_dir()) != OK:
		return false
	var temp := target.get_basename() + "." + str(OS.get_process_id()) + ".tmp.res"
	if ResourceSaver.save(data, temp, ResourceSaver.FLAG_COMPRESS) != OK:
		return false
	if DirAccess.rename_absolute(temp, target) != OK:
		DirAccess.remove_absolute(temp)
		return false
	return true


static func ensure_bake(force := false) -> bool:
	if not ClassDB.class_exists(&"Terrain3DUtil") or not ResourceLoader.exists(MAP):
		return false
	if not force and is_current():
		return true
	var output := []
	var code := OS.execute(OS.get_executable_path(), PackedStringArray([
		"--headless", "--path", ProjectSettings.globalize_path("res://"),
		"--script", "res://addons/ef_pcg/bake_town.gd", "--quit-after", "120", "--", "--live-pcg"
	]), output, true)
	if code != 0 or not is_current():
		push_error(preload("profile.gd").EDITOR_TOWN+"分区烘焙失败。", "\n".join(output))
		return false
	print(preload("profile.gd").EDITOR_TOWN+" PCG 分区烘焙完成。")
	return true
