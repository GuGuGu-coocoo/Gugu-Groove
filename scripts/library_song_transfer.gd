extends RefCounted
## Move a score and its companions together. The caller owns both order tables.

const Backing := preload("res://scripts/external_backing.gd")
const Order := preload("res://scripts/library_order.gd")


## Resolve twice, on opening the dialog and again on confirmation. A catalog
## row can outlive a move, a new sibling score, or a change to a symbolic link.
static func deletion_target(root: String, list: String, score: String) -> String:
	if not root.is_absolute_path() or not list.is_absolute_path() or not score.is_absolute_path(): return ""
	root = ProjectSettings.globalize_path(root).simplify_path().trim_suffix("/")
	list = ProjectSettings.globalize_path(list).simplify_path().trim_suffix("/")
	score = ProjectSettings.globalize_path(score).simplify_path()
	var parent := DirAccess.open(root.get_base_dir())
	if parent == null or parent.is_link(root.get_file()): return ""
	if list != root and (list.get_base_dir() != root or not _safe_child(root, list)): return ""
	if not _safe_child(list, score) or not FileAccess.file_exists(score) or not Backing.is_score(score): return ""
	var folder := score.get_base_dir()
	if FileAccess.file_exists(folder.path_join(".song-importing")): return ""
	# A loose score never owns the list that contains it.
	if folder == list or folder.get_base_dir() != list or FileAccess.file_exists(folder.path_join(Order.FILE)):
		return score
	if not _only_score(folder, score) or _shares_audio(list, folder): return score
	if list != root and _shares_audio(root, folder): return score
	return folder


## A loose score can explicitly borrow an audio file from a subdirectory.
static func _shares_audio(parent: String, folder: String) -> bool:
	var dir := DirAccess.open(parent)
	if dir == null: return true
	for name in dir.get_files():
		if not name.ends_with(".json"): continue
		if name != "song.json" and name.get_basename().get_extension().to_lower() not in Backing.SCORE_EXTENSIONS: continue
		if dir.is_link(name): return true
		var json := JSON.new()
		if json.parse(FileAccess.get_file_as_string(parent.path_join(name))) != OK or not json.data is Dictionary: continue
		var audio: Variant = json.data.get("backing_audio")
		if audio is String:
			var path := parent.path_join(audio.strip_edges().replace("\\", "/")).simplify_path()
			if path.to_lower().begins_with(folder.to_lower() + "/"): return true
	return false


static func move(root: String, source_folder: String, source_path: String, destination_folder: String,
		commit_order: Callable) -> Dictionary:
	if not commit_order.is_valid(): return {"ok": false, "path": source_path, "error": ERR_FILE_BAD_PATH}
	var commit := func(paths: Dictionary) -> Error: return commit_order.call(paths[source_path])
	var result := move_many(root, source_folder, [source_path], destination_folder, commit)
	result.path = result.paths.get(source_path, source_path)
	return result


## One undo list covers every bundle and the one order-table commit. Resolve
## companions up front so that removing an earlier loose score cannot turn
## the remaining score into a dedicated package or attach unrelated audio.
static func move_many(root: String, source_folder: String, sources: Array[String], destination_folder: String,
		commit_order: Callable) -> Dictionary:
	var result := {"ok": false, "paths": {}, "error": ERR_FILE_BAD_PATH}
	if sources.is_empty() or not commit_order.is_valid() or not root.is_absolute_path(): return result
	var output_folder := destination_folder
	root = ProjectSettings.globalize_path(root).simplify_path().trim_suffix("/")
	source_folder = ProjectSettings.globalize_path(source_folder).simplify_path().trim_suffix("/")
	destination_folder = ProjectSettings.globalize_path(destination_folder).simplify_path().trim_suffix("/")
	var parent := DirAccess.open(root.get_base_dir())
	if parent == null or parent.is_link(root.get_file()): return result
	if source_folder.nocasecmp_to(destination_folder) == 0: return result
	for folder: String in [source_folder, destination_folder]:
		if folder != root and (folder.get_base_dir() != root or not _safe_child(root, folder)): return result
		if not DirAccess.dir_exists_absolute(folder): return result
	var plans: Array[Dictionary] = []
	for source in sources:
		var path := ProjectSettings.globalize_path(source).simplify_path()
		if not _safe_child(source_folder, path) or not FileAccess.file_exists(path) or not Backing.is_score(path):
			return result
		var folder := path.get_base_dir()
		var packaged := folder != source_folder and _only_score(folder, path)
		if packaged and folder.nocasecmp_to(destination_folder) == 0: return result
		var name := folder.get_file() if packaged else path.get_file().get_basename()
		plans.append({"source": source, "path": path, "name": name, "packaged": packaged,
			"files": _companions(path) if not packaged else null})
	var undo: Array[Callable] = []
	var paths := {}
	var error := OK
	for plan in plans:
		var target := _available_folder(destination_folder, plan.name)
		if target.is_empty():
			error = ERR_FILE_BAD_PATH
			break
		if plan.packaged:
			var folder: String = plan.path.get_base_dir()
			error = _rename(folder, target)
			if error == OK: undo.append(_rename.bind(target, folder))
		else:
			error = _move_files(plan.path, plan.files, target, undo)
		if error != OK: break
		paths[plan.source] = output_folder.path_join(target.get_file()).path_join(plan.path.get_file())
	if error == OK: error = commit_order.call(paths)
	if error != OK:
		undo.reverse()
		for revert: Callable in undo:
			var status: Error = revert.call()
			if status != OK: error = status
		result.error = error
		return result
	return {"ok": true, "paths": paths, "error": OK}


static func _safe_child(folder: String, path: String) -> bool:
	if not path.begins_with(folder + "/"): return false
	for name: String in path.trim_prefix(folder + "/").split("/"):
		if name.is_empty() or name in [".", ".."]: return false
		var dir := DirAccess.open(folder)
		if dir == null or dir.is_link(name): return false
		folder = folder.path_join(name)
	return true


## A dedicated folder can move without guessing which extra assets belong to it.
## Never walk through a link while looking for a second score.
static func _only_score(folder: String, score: String, depth := 0) -> bool:
	var dir := DirAccess.open(folder)
	if dir == null or depth > 16: return false
	dir.include_hidden = true
	if dir.list_dir_begin() != OK: return false
	var name := dir.get_next()
	while not name.is_empty():
		if name == ".song-importing" or dir.is_link(name): return false
		var path := folder.path_join(name)
		if dir.current_is_dir():
			if not _only_score(path, score, depth + 1): return false
		elif path != score and Backing.is_score(path): return false
		name = dir.get_next()
	return true


static func _exists(dir: DirAccess, name: String) -> bool:
	return dir.is_link(name) or dir.dir_exists(name) or dir.file_exists(name)


static func _available_folder(folder: String, base: String) -> String:
	var dir := DirAccess.open(folder)
	if dir == null or base.is_empty() or base.begins_with("."): return ""
	var name := base
	var index := 1
	while _exists(dir, name):
		index += 1
		var suffix := " (%d)" % index
		while (base + suffix).to_utf8_buffer().size() > 255: base = base.left(-1)
		name = base + suffix
	return folder.path_join(name)


static func _rename(source: String, target: String) -> Error:
	var dir := DirAccess.open(target.get_base_dir())
	if dir == null: return ERR_FILE_BAD_PATH
	if _exists(dir, target.get_file()): return ERR_ALREADY_EXISTS
	return DirAccess.rename_absolute(source, target)


static func _companions(score: String) -> Array[String]:
	return Backing.bundle_companions(score, func(name: String) -> bool:
		return name.get_extension().to_lower() in ["png", "jpg", "jpeg"])


## bundle_companions scans the directory. Only resolve a sibling if its stem
## or explicit metadata could match one of the files we are about to move.
static func _may_share(score: String, remaining: Dictionary) -> bool:
	var stem := score.get_file().get_basename().to_lower()
	for name: String in remaining:
		if name.begins_with(stem): return true
	if not FileAccess.file_exists(score + ".json"): return false
	var info: Variant = JSON.parse_string(FileAccess.get_file_as_string(score + ".json"))
	if not info is Dictionary: return false
	for field: String in ["cover", "backing_audio"]:
		var value: Variant = info.get(field)
		if value is String and remaining.has(value.strip_edges().simplify_path().to_lower()): return true
	return false


static func _move_files(score: String, files: Array[String], target: String, undo: Array[Callable]) -> Error:
	var folder := score.get_base_dir()
	var dir := DirAccess.open(folder)
	if dir == null: return ERR_FILE_BAD_PATH
	var siblings: Array[String] = []
	for name: String in dir.get_files():
		if dir.is_link(name): return ERR_FILE_BAD_PATH
		var path := folder.path_join(name)
		if path != score and Backing.is_score(path): siblings.append(path)

	var shared := {}
	var remaining := {}
	for name in files:
		if name != score.get_file() + ".json" and name != "song.json": remaining[name.to_lower()] = name
	for sibling in siblings:
		if remaining.is_empty(): break
		if not _may_share(sibling, remaining): continue
		for name in _companions(sibling):
			var key := name.to_lower()
			if remaining.has(key):
				shared[remaining[key]] = true
				remaining.erase(key)
	if dir.file_exists(score.get_file() + ".original"): files.append(score.get_file() + ".original")
	files.append(score.get_file())
	for name in files:
		if not _safe_child(folder, folder.path_join(name)): return ERR_FILE_BAD_PATH

	var error := _make_folder(target, undo)
	if error != OK: return error
	for name in files:
		var source := folder.path_join(name)
		var destination := target.path_join(name)
		var parent := target
		for segment: String in name.get_base_dir().split("/", false):
			parent = parent.path_join(segment)
			if not DirAccess.dir_exists_absolute(parent):
				error = _make_folder(parent, undo)
				if error != OK: return error
		if shared.has(name):
			var destination_dir := DirAccess.open(parent)
			if destination_dir == null: return ERR_FILE_BAD_PATH
			if _exists(destination_dir, destination.get_file()): return ERR_ALREADY_EXISTS
			error = DirAccess.copy_absolute(source, destination)
			if FileAccess.file_exists(destination): undo.append(func() -> Error: return DirAccess.remove_absolute(destination))
		else:
			error = _rename(source, destination)
			if error == OK: undo.append(_rename.bind(destination, source))
		if error != OK: return error
	return OK


static func _make_folder(path: String, undo: Array[Callable]) -> Error:
	var error := DirAccess.make_dir_absolute(path)
	if error == OK: undo.append(func() -> Error: return DirAccess.remove_absolute(path))
	return error
