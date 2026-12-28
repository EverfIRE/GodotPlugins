@tool
extends RefCounted

# Seed once, keeping project-owned data outside of versioned plugin files.
static func ensure() -> Error:
	var dir:=ProjectSettings.globalize_path("res://workshop_data")
	var error:=DirAccess.make_dir_recursive_absolute(dir)
	if error!=OK:return error
	for key in ["abilities", "items"]:
		var path:=dir.path_join(str(key)+".json")
		if FileAccess.file_exists(path):continue
		# Never assume the example ability exists in a user's existing library.
		if key=="items" and FileAccess.get_sha256(dir.path_join("abilities.json"))!=FileAccess.get_sha256("res://addons/ef_items/samples/abilities.json"):
			error=preload("runtime/item_api.gd").write({"version":1,"items":[]},path)
			if error!=OK:return error
			continue
		error=DirAccess.copy_absolute(ProjectSettings.globalize_path("res://addons/ef_items/samples/"+str(key)+".json"),path)
		if error!=OK:return error
	return OK
