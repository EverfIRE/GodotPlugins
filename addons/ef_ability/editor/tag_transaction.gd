@tool
extends RefCounted
## The caller validates schemas. This layer only handles a batch of existing JSON
## files whose source hashes were captured by the caller during its preview.
const BACKUPS := "user://tag_backups"

static func _result(error: String, backup := "") -> Dictionary:
	return {"ok": error.is_empty(), "error": error, "backup": backup}

static func _check_source(path: String, expected: String) -> String:
	if not FileAccess.file_exists(path):
		return "找不到原文件 · " + path
	if expected.is_empty() or FileAccess.get_sha256(path) != expected:
		return "文件已变更，请重新预览 · " + path
	if OS.get_name() == "Windows" and FileAccess.get_read_only_attribute(path):
		return "文件只读，无法提交 · " + path
	return ""

static func _plan(files: Array, token: String, rows: Array) -> String:
	if files.is_empty():
		return "没有待提交的文件"
	var seen := {}
	for file in files:
		if not file is Dictionary or not file.get("path") is String or not file.get("hash") is String or not file.get("data") is Dictionary:
			return "提交清单缺少文件路径、原始哈希或数据"
		var path := ProjectSettings.globalize_path(file.path).simplify_path()
		if file.path.is_empty() or not path.is_absolute_path() or path.get_file().is_empty():
			return "目标路径无效 · " + str(file.path)
		var key := path.to_lower() if OS.get_name() == "Windows" else path
		if seen.has(key):
			return "提交清单包含重复文件 · " + path
		seen[key] = true
		var error := _check_source(path, file.hash)
		if not error.is_empty():
			return error
		var temp := path + "." + token
		if FileAccess.file_exists(temp + ".tmp") or FileAccess.file_exists(temp + ".old.tmp"):
			return "临时文件已存在，请重试 · " + temp
		rows.append({"path": path, "hash": file.hash, "backup": "%03d.original" % rows.size(),
			"staged": temp + ".tmp", "previous": temp + ".old.tmp"})
	return ""

static func _write(path: String, data: Dictionary) -> String:
	var bytes := (JSON.stringify(data, "\t", false, true) + "\n").to_utf8_buffer()
	var file := FileAccess.open(path, FileAccess.WRITE)
	if not file:
		return "无法创建文件 · %s · %s" % [path, error_string(FileAccess.get_open_error())]
	file.store_buffer(bytes)
	file.flush()
	var status := file.get_error()
	file.close()
	if status != OK or FileAccess.get_file_as_bytes(path) != bytes:
		return "写入后回读不一致，请检查磁盘空间与权限 · " + path
	return ""

static func _prepare(files: Array, rows: Array, base: String) -> String:
	for i in rows.size():
		var row: Dictionary = rows[i]
		var error := _write(row.staged, files[i].data)
		if not error.is_empty():
			return error
		row.new_hash = FileAccess.get_sha256(row.staged)
		if row.new_hash.is_empty():
			return "无法校验预写文件 · " + row.staged
	# Preserve raw bytes, including original whitespace and line endings.
	for row in rows:
		var dest := base.path_join(row.backup)
		var status := DirAccess.copy_absolute(row.path, dest)
		if status != OK or FileAccess.get_sha256(dest) != row.hash:
			return "备份失败或原文件已变更 · " + row.path
	return _write(base.path_join("manifest.json"), {"version": 1, "files": rows})

static func _install(rows: Array, moved: Array, before_replace: Callable) -> String:
	for row in rows:
		var error := _check_source(row.path, row.hash)
		if not error.is_empty():
			return error
	for i in rows.size():
		var row: Dictionary = rows[i]
		if before_replace.is_valid():
			var injected: Error = before_replace.call(i, row.path)
			if injected != OK:
				return "无法替换文件 · %s · %s" % [row.path, error_string(injected)]
		if not FileAccess.file_exists(row.staged) or FileAccess.get_sha256(row.staged) != row.new_hash:
			return "预写文件已变更 · " + row.staged
		var error := _check_source(row.path, row.hash)
		if not error.is_empty():
			return error
		# Keep the actual original on the same volume. Rollback needs no new
		# allocation even if a later write fails because the disk is full.
		var status := DirAccess.rename_absolute(row.path, row.previous)
		if status != OK:
			return "无法移动原文件 · %s · %s" % [row.path, error_string(status)]
		moved.append(row)
		if FileAccess.get_sha256(row.previous) != row.hash or FileAccess.file_exists(row.path):
			return "提交期间文件已变更 · " + row.path
		status = DirAccess.rename_absolute(row.staged, row.path)
		if status != OK:
			return "无法替换文件 · %s · %s" % [row.path, error_string(status)]
	for row in rows:
		if not FileAccess.file_exists(row.path) or FileAccess.get_sha256(row.path) != row.new_hash:
			return "提交后校验失败 · " + row.path
	return ""

static func _rollback(moved: Array) -> String:
	var problems := PackedStringArray()
	moved.reverse()
	for row in moved:
		# Do not destroy a new version supplied by another editor.
		if FileAccess.file_exists(row.path) and FileAccess.get_sha256(row.path) != row.new_hash:
			problems.append("已保留并发修改 · " + row.path)
			# A matching original is already safe in the verified backup.
			if FileAccess.get_sha256(row.previous) == row.hash:
				_remove(row.previous)
		elif DirAccess.rename_absolute(row.previous, row.path) != OK:
			problems.append("无法自动还原 · " + row.path)
	return "\n".join(problems)

## before_replace(index, absolute_path) -> Error is an optional test fault hook.
static func commit(files: Array, before_replace := Callable()) -> Dictionary:
	var token := "%s_%d_%d" % [Time.get_datetime_string_from_system().replace(":", "-"), OS.get_process_id(), Time.get_ticks_usec()]
	var rows := []
	var error := _plan(files, token, rows)
	if not error.is_empty():
		return _result(error)
	var backup := BACKUPS.path_join(token)
	var base := ProjectSettings.globalize_path(backup)
	if DirAccess.make_dir_recursive_absolute(base.get_base_dir()) != OK or DirAccess.make_dir_absolute(base) != OK:
		return _result("无法创建备份目录 · " + backup)
	error = _prepare(files, rows, base)
	if not error.is_empty():
		for row in rows:
			_remove(row.staged)
			_remove(base.path_join(row.backup))
		_remove(base.path_join("manifest.json"))
		DirAccess.remove_absolute(base)
		return _result(error)
	var moved := []
	error = _install(rows, moved, before_replace)
	if error.is_empty():
		for row in rows:
			_remove(row.previous)
	else:
		var problems := _rollback(moved)
		for row in rows:
			_remove(row.staged)
		if not problems.is_empty():
			error += "\n%s\n请核对恢复清单 · %s" % [problems, backup.path_join("manifest.json")]
		elif not moved.is_empty():
			error += "\n已回滚本次修改"
	return _result(error, backup)

static func _remove(path: String):
	if FileAccess.file_exists(path) and DirAccess.remove_absolute(path) != OK:
		push_warning("无法清理临时文件 · " + path)
