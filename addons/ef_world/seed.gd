@tool
extends RefCounted

# Seed once, keeping project-owned data outside of versioned plugin files.
static func ensure() -> Error:
	var dir:=ProjectSettings.globalize_path("res://workshop_data")
	var error:=DirAccess.make_dir_recursive_absolute(dir)
	if error!=OK:return error
	for key in ["world", "sites"]:
		var path:=dir.path_join(str(key)+".json")
		if FileAccess.file_exists(path):continue
		error=DirAccess.copy_absolute(ProjectSettings.globalize_path("res://addons/ef_world/samples/"+str(key)+".json"),path)
		if error!=OK:return error
	return OK
