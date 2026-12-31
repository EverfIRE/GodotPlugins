@tool
extends RefCounted

# Seed once, keeping project-owned data outside of versioned plugin files.
static func ensure() -> Error:
	var dir:=ProjectSettings.globalize_path("res://workshop_data")
	var error:=DirAccess.make_dir_recursive_absolute(dir)
	if error!=OK:return error
	var sources:={"items":"abilities", "loot_pools":"items"}
	for key in ["abilities", "items", "loot_pools"]:
		var path:=dir.path_join(str(key)+".json")
		if FileAccess.file_exists(path):continue
		# Only seed references into the exact sample library they were written for.
		if sources.has(key):
			var reference:String=sources[key]+".json"
			var hash_on_disk:=FileAccess.get_sha256(dir.path_join(reference))
			if hash_on_disk=="" or hash_on_disk!=FileAccess.get_sha256("res://addons/ef_items/samples/"+reference):
				var empty:={"version":1,"items":[]} if key=="items" else {"version":1,"pools":[]}
				error=preload("runtime/item_api.gd").write(empty,path)
				if error!=OK:return error
				continue
		error=DirAccess.copy_absolute(ProjectSettings.globalize_path("res://addons/ef_items/samples/"+str(key)+".json"),path)
		if error!=OK:return error
	return OK
