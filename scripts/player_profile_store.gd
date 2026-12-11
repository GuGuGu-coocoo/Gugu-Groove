class_name PlayerProfileStore
extends RefCounted
## Local archive persistence and recovery. Every mutation commits a complete
## file before changing the active player's in-memory data.

const EXTENSION := ".ggsave"
const Archive = preload("res://scripts/player_archive.gd")
const ProfileMerge = preload("res://scripts/player_profile_merge.gd")
const Locale = preload("res://scripts/ui_locale.gd")

var root_path: String = "user://players"
var recover_missing_profiles := true
var error: String = ""
var notices: PackedStringArray:
	get:
		var captions := PackedStringArray()
		for entry in _notice_entries: captions.append(Locale.message(entry[0], entry[1]))
		return captions
var _notice_entries: Array[Array] = []
# Treat this dictionary as read-only; callers receive snapshots through accessors.
var data: Dictionary = {}
var revision := 0
var _crypto := Crypto.new()
var _archive := Archive.new()
var _file_lock := preload("res://scripts/player_profile_lock.gd").new()
var _baselines: Dictionary = {}
var _conflicts: Dictionary = {}
var _pending_paths: Dictionary = {}


func load_profiles() -> bool:
	error = ""
	_notice_entries.clear()
	if not _ensure_root(): return false
	_load_conflicts()
	var directory := DirAccess.open(root_path)
	if directory == null:
		error = "无法读取玩家存档文件夹。"
		return false
	var filenames := directory.get_files()
	filenames.sort()
	var candidates := PackedStringArray()
	for filename in filenames:
		if filename.ends_with(EXTENSION): candidates.append(filename)
		elif recover_missing_profiles and filename.ends_with(EXTENSION + ".bak"):
			var primary := filename.trim_suffix(".bak")
			if not primary in filenames: candidates.append(primary)
	var loaded := {}
	var successful := true
	var refresh_error := ""
	for filename in candidates:
		var id := filename.trim_suffix(EXTENSION)
		if not Archive.valid_id(id):
			_notice_entries.append(["已保留无法识别的存档文件：%s", filename])
			successful = false
			continue
		var path := root_path.path_join(filename)
		var result := _archive.read(path)
		if not bool(result.get("ok", false)):
			# A future schema is not corruption: never replace it with an older save.
			if result.get("kind", "") == "version":
				_notice_entries.append(["存档版本较新，已保留原文件：%s", filename])
				successful = false
				continue
			var recovered := _recover_profile(path, id)
			if not bool(recovered.get("ok", false)):
				var message := "存档无法读取且没有有效备份，已保留原文件：%s"
				if recovered.get("write_failed", false):
					message = "无法恢复存档备份，原文件仍保留：%s"
				elif recovered.get("kind", "") == "version":
					message = "存档版本较新，已保留原文件：%s"
				_notice_entries.append([message, filename])
				successful = false
				if recovered.get("write_failed", false): refresh_error = error
				continue
			result = recovered
			if recovered.get("recovered", false):
				_notice_entries.append(["已恢复上一份有效备份；损坏原件已另存：%s", filename])
		var profile: Dictionary = result["profile"]
		if profile["id"] != id:
			_notice_entries.append(["存档名称与玩家身份不一致，已保留原文件：%s", filename])
			successful = false
			continue
		loaded[id] = profile
	# A running store must not silently forget its loaded branch on a refresh.
	for id: String in data:
		if _conflicts.has(id): continue
		var merged := ProfileMerge.reconcile(_baselines.get(id, data[id]), data[id], loaded[id]) if loaded.has(id) else {}
		if loaded.has(id) and bool(merged.ok):
			loaded[id] = merged.profile
		else:
			var path := _profile_path(id)
			var preserved := false
			if _acquire_lock(path):
				preserved = _stage_conflict(data[id])
				_file_lock.release(path)
			if not preserved:
				loaded[id] = data[id]
				successful = false
				refresh_error = error
	data = loaded
	_baselines = loaded.duplicate(true)
	_load_conflicts()
	revision += 1
	if not successful: error = refresh_error if not refresh_error.is_empty() else "部分玩家存档无法读取，请查看存档提示。"
	return successful


func _recover_profile(path: String, id: String) -> Dictionary:
	if not _acquire_lock(path): return {"ok": false, "write_failed": true}
	var result := _recover_locked(path, id)
	_file_lock.release(path)
	return result


func _recover_locked(path: String, id: String) -> Dictionary:
	# A writer may have committed since the failed read. Recheck under the same
	# lock used for ordinary saves before considering an older recovery copy.
	var current := _archive.read(path)
	if current.get("ok", false) or current.get("kind", "") == "version": return current
	if not recover_missing_profiles and not FileAccess.file_exists(path): return current
	var backup := _archive.read(path + ".bak")
	if not backup.get("ok", false) or str(backup.profile.get("id", "")) != id: return current
	if not _preserve_unreadable(path) or not _atomic_bytes(path, backup.bytes): return {"ok": false, "write_failed": true}
	backup["recovered"] = true
	return backup


func list_profiles() -> Array[Dictionary]:
	var profiles: Array[Dictionary] = []
	for profile: Dictionary in data.values(): profiles.append(profile.duplicate(true))
	profiles.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		if a["created_at"] == b["created_at"]: return str(a["id"]) < str(b["id"])
		return str(a["created_at"]) < str(b["created_at"]))
	return profiles


func get_profile(id: String) -> Dictionary:
	return data.get(id, {}).duplicate(true)


func has_profile(id: String) -> bool:
	return data.has(id)


func profile_header(id: String) -> Dictionary:
	var header: Dictionary = data.get(id, {}).duplicate()
	header.erase("records")
	return header


func _replace_profile(profile: Dictionary) -> void:
	if ProfileMerge.same(data.get(str(profile["id"]), {}), profile): return
	data[str(profile["id"])] = profile
	_baselines[str(profile["id"])] = profile.duplicate(true)
	revision += 1


func create_profile(name: String) -> String:
	error = ""
	name = name.strip_edges()
	if not Archive.valid_name(name):
		error = "玩家名称须为 1–40 个字符，不能包含换行或控制字符。"
		return ""
	var id := _new_id()
	if id.is_empty(): return ""
	var now := Time.get_datetime_string_from_system(true)
	var profile := {"schema_version": Archive.SCHEMA_VERSION, "id": id, "name": name,
		"created_at": now, "updated_at": now, "avatar_png": "", "records": []}
	if not _save_profile(profile): return ""
	_replace_profile(profile)
	return id


func rename_profile(id: String, name: String) -> bool:
	error = ""
	name = name.strip_edges()
	if not Archive.valid_name(name):
		error = "玩家名称须为 1–40 个字符，不能包含换行或控制字符。"
		return false
	if not data.has(id): return _missing_player()
	var profile := get_profile(id)
	profile["name"] = name
	profile["updated_at"] = Time.get_datetime_string_from_system(true)
	if not _save_profile(profile): return false
	_replace_profile(profile)
	return true


func set_avatar(id: String, png: PackedByteArray) -> bool:
	error = ""
	if not data.has(id): return _missing_player()
	if not png.is_empty() and not Archive.valid_avatar(png):
		error = "头像须为有效 PNG，最大 512×512 像素、1 MiB。"
		return false
	var profile := get_profile(id)
	profile["avatar_png"] = "" if png.is_empty() else Marshalls.raw_to_base64(png)
	profile["updated_at"] = Time.get_datetime_string_from_system(true)
	if not _save_profile(profile): return false
	_replace_profile(profile)
	return true


func delete_profile(id: String) -> bool:
	error = ""
	if not data.has(id): return _missing_player()
	var path := _profile_path(id)
	if not _acquire_lock(path): return false
	var removed := _delete_locked(id)
	_file_lock.release(path)
	return removed


func _delete_locked(id: String) -> bool:
	var path := _profile_path(id)
	_load_conflicts()
	if has_conflict(id):
		error = "存档存在未处理的差异，两方数据均已保留，请在玩家页面选择。"
		return false
	if FileAccess.file_exists(path):
		var disk := _archive.read(path)
		if not disk.get("ok", false) or not ProfileMerge.same(disk.profile, _baselines.get(id, data[id])):
			_stage_conflict(data[id])
			return false
	# Remove recovery data first; a failed final delete still leaves a valid primary.
	for candidate in [path + ".bak", path]:
		if FileAccess.file_exists(candidate) and DirAccess.remove_absolute(candidate) != OK:
			error = "无法删除玩家存档，原有记录仍保留。"
			return false
	data.erase(id)
	_baselines.erase(id)
	revision += 1
	return true


func append_record(id: String, record: Dictionary) -> bool:
	error = ""
	if not data.has(id): return _missing_player()
	if not Archive.valid_record(record):
		error = "演奏记录格式无效，未写入玩家存档。"
		return false
	var profile := get_profile(id)
	for index in range(profile["records"].size()):
		var existing: Dictionary = profile["records"][index]
		if existing["id"] == record["id"]:
			if not ProfileMerge.same(existing, record): profile["records"][index] = record.duplicate(true)
			if not _save_profile(profile): return false
			_replace_profile(profile)
			return true
	profile["records"].append(record.duplicate(true))
	profile["updated_at"] = Time.get_datetime_string_from_system(true)
	if not _save_profile(profile): return false
	_replace_profile(profile)
	return true


func export_profile(id: String, destination: String) -> bool:
	error = ""
	if not data.has(id): return _missing_player()
	if not destination.is_absolute_path():
		error = "请选择完整的存档导出路径。"
		return false
	# Export must not overwrite a different managed player's primary or backup.
	for managed_id: String in data:
		for managed_path in [_profile_path(managed_id), _profile_path(managed_id) + ".bak"]:
			if ProjectSettings.globalize_path(destination).simplify_path() == ProjectSettings.globalize_path(managed_path).simplify_path():
				error = "请导出到玩家存档文件夹以外的位置。"
				return false
	var current := _export_snapshot(id)
	if current.is_empty(): return false
	var encoded := _encode_profile(current)
	return not encoded.is_empty() and _atomic_bytes(destination, encoded)


func import_profile(source: String, action: String = "") -> Dictionary:
	error = ""
	if action not in ["", "replace", "copy", "merge"]:
		error = "未知的存档导入方式。"
		return {"ok": false, "error": error}
	var result := _archive.read(source)
	if not bool(result.get("ok", false)):
		error = str(result.get("error", "无法读取存档文件。"))
		return {"ok": false, "error": error}
	var profile: Dictionary = result["profile"].duplicate(true)
	var id: String = profile["id"]
	var collision := data.has(id) or FileAccess.file_exists(_profile_path(id)) or FileAccess.file_exists(_profile_path(id) + ".bak")
	if collision and action.is_empty(): return {"ok": false, "conflict_id": id}
	if collision and action == "merge": return _import_merge(profile)
	if action == "copy":
		id = _new_id()
		if id.is_empty(): return {"ok": false, "error": error}
		profile["id"] = id
		profile["updated_at"] = Time.get_datetime_string_from_system(true)
	if not _save_profile(profile, "import_replace" if action == "replace" else "edit"):
		return {"ok": false, "error": error}
	_replace_profile(profile)
	return {"ok": true, "id": id}


func _import_merge(incoming: Dictionary) -> Dictionary:
	var path := _profile_path(incoming.id)
	if not _acquire_lock(path): return {"ok": false, "error": error}
	var current := _archive.read(path)
	var result: Dictionary
	if not current.get("ok", false):
		error = str(current.get("error", "无法读取存档文件。"))
		result = {"ok": false, "error": error}
	else:
		var merged := ProfileMerge.reconcile({}, incoming, current.profile)
		if not merged.ok:
			error = "同一演奏记录或玩家信息存在差异，无法直接合并。请选择覆盖或另存。"
			result = {"ok": false, "merge_conflict": true, "conflict_id": incoming.id, "error": error}
		elif not _save_locked(merged.profile, "import_merge"):
			result = {"ok": false, "error": error}
		else:
			_replace_profile(merged.profile)
			result = {"ok": true, "id": incoming.id}
	_file_lock.release(path)
	return result


func _profile_path(id: String) -> String:
	return root_path.path_join(id + EXTENSION)


func _ensure_root() -> bool:
	if root_path.is_empty() or not root_path.is_absolute_path() or FileAccess.file_exists(root_path):
		error = "玩家存档文件夹路径无效。"
		return false
	if DirAccess.make_dir_recursive_absolute(root_path) != OK:
		error = "无法创建玩家存档文件夹。"
		return false
	return true


func _new_id() -> String:
	var bytes := _crypto.generate_random_bytes(16)
	if bytes.size() != 16:
		error = "无法创建玩家身份，请重试。"
		return ""
	var id := bytes.hex_encode()
	if data.has(id) or FileAccess.file_exists(_profile_path(id)):
		error = "玩家身份重复，请重试。"
		return ""
	return id


func _missing_player() -> bool:
	error = "玩家档案不存在，请重新选择。"
	return false


func _save_profile(profile: Dictionary, intent := "edit") -> bool:
	if not _ensure_root(): return false
	var path := _profile_path(profile["id"])
	if not _acquire_lock(path): return false
	var saved := _save_locked(profile, intent)
	_file_lock.release(path)
	return saved


func _save_locked(profile: Dictionary, intent: String) -> bool:
	var id: String = profile["id"]
	var path := _profile_path(id)
	if intent != "resolve":
		_load_conflicts()
		if has_conflict(id):
			_stage_conflict(profile)
			return false
	var candidate := profile.duplicate(true)
	if FileAccess.file_exists(path):
		var previous := _archive.read(path)
		if bool(previous.get("ok", false)):
			if intent == "edit":
				if not _baselines.has(id):
					_stage_conflict(profile)
					return false
				var merged := ProfileMerge.reconcile(_baselines[id], profile, previous["profile"])
				if not bool(merged.ok):
					merged.profile["updated_at"] = profile["updated_at"]
					_stage_conflict(merged.profile)
					return false
				candidate = merged.profile
			if ProfileMerge.same(candidate, previous["profile"]):
				profile.clear()
				profile.merge(candidate, true)
				return true
			if not _atomic_bytes(path + ".bak", previous["bytes"]): return false
		elif intent == "edit":
			_stage_conflict(profile)
			return false
		elif not _preserve_unreadable(path): return false
	elif intent == "edit" and _baselines.has(id):
		_stage_conflict(profile)
		return false
	var encoded := _archive.encode(candidate)
	if not encoded["ok"]:
		error = encoded["error"]
		return false
	if not _atomic_bytes(path, encoded["bytes"]): return false
	profile.clear()
	profile.merge(encoded["stored_profile"], true)
	return true


func conflict_ids() -> PackedStringArray:
	var ids := PackedStringArray(_conflicts.keys())
	ids.sort()
	return ids


func conflict_save_times(id: String) -> Dictionary:
	var pending_path: String = _pending_paths.get(id, "")
	if pending_path.is_empty(): return {"disk": "", "pending": ""}
	# Show the exact snapshot this confirmation applies to. A changed primary
	# updates the snapshot only when the resolver asks for renewed confirmation.
	var reviewed := _archive.read(pending_path + ".disk")
	var disk: Dictionary = reviewed.get("profile", {})
	return {"disk": str(disk.get("updated_at", "")) if disk.get("id") == id else "",
		"pending": str(_conflicts[id].get("updated_at", ""))}


func _export_snapshot(id: String) -> Dictionary:
	var path := _profile_path(id)
	if not _acquire_lock(path): return {}
	var result := _export_snapshot_locked(id)
	_file_lock.release(path)
	return result


func _export_snapshot_locked(id: String) -> Dictionary:
	_load_conflicts()
	if has_conflict(id):
		error = "存档存在未处理的差异，两方数据均已保留，请在玩家页面选择。"
		return {}
	var disk := _archive.read(_profile_path(id))
	if not disk.get("ok", false):
		_stage_conflict(data[id])
		return {}
	var merged := ProfileMerge.reconcile(_baselines.get(id, data[id]), data[id], disk.profile)
	if not merged.ok:
		merged.profile["updated_at"] = data[id]["updated_at"]
		_stage_conflict(merged.profile)
		return {}
	return merged.profile


func has_conflict(id: String) -> bool:
	return _conflicts.has(id)


func _load_conflicts() -> void:
	_conflicts.clear()
	var preferred := _pending_paths.duplicate()
	_pending_paths.clear()
	var files := DirAccess.get_files_at(root_path)
	files.sort()
	for filename in files:
		var id := filename.left(32)
		if not Archive.valid_id(id) or not _is_pending_file(filename, id): continue
		var path := root_path.path_join(filename)
		var saved := _archive.read(path)
		if saved.get("ok", false) and saved.profile.id == id:
			if not _conflicts.has(id) or preferred.get(id, "") == path:
				_conflicts[id] = saved.profile
				_pending_paths[id] = path
		else:
			_notice_entries.append(["未保存版本无法读取，已保留原文件：%s", filename])


func _stage_conflict(profile: Dictionary) -> bool:
	var id: String = profile["id"]
	var path := _profile_path(id)
	var encoded := _encode_profile(profile)
	if encoded.is_empty(): return false
	_load_conflicts()
	for filename in DirAccess.get_files_at(root_path):
		if not _is_pending_file(filename, id): continue
		var existing := _archive.read(root_path.path_join(filename))
		if existing.get("ok", false) and ProfileMerge.same(existing.profile, profile):
			_pending_paths[id] = root_path.path_join(filename)
			_conflicts[id] = profile.duplicate(true)
			error = "存档存在未处理的差异，两方数据均已保留，请在玩家页面选择。"
			return true
	var disk := FileAccess.get_file_as_bytes(path) if FileAccess.file_exists(path) else PackedByteArray()
	var pending := path + ".pending"
	if FileAccess.file_exists(pending): pending += "-" + _crypto.generate_random_bytes(8).hex_encode()
	if not _atomic_bytes(pending + ".disk", disk) or not _atomic_bytes(pending, encoded): return false
	_pending_paths[id] = pending
	_conflicts[id] = profile.duplicate(true)
	error = "存档存在未处理的差异，两方数据均已保留，请在玩家页面选择。"
	return true


func _is_pending_file(filename: String, id: String) -> bool:
	var prefix := id + EXTENSION + ".pending"
	if filename == prefix: return true
	if not filename.begins_with(prefix + "-"): return false
	var suffix := filename.trim_prefix(prefix + "-")
	if suffix.length() != 16: return false
	for index in range(suffix.length()):
		if not "0123456789abcdef".contains(suffix[index]): return false
	return true


func resolve_conflict(id: String, action: String) -> Dictionary:
	error = ""
	if action not in ["replace", "copy"] or not _conflicts.has(id):
		error = "没有可处理的存档差异。"
		return {"ok": false, "error": error}
	var path := _profile_path(id)
	if not _acquire_lock(path): return {"ok": false, "error": error}
	var result := _resolve_conflict_locked(id, action)
	_file_lock.release(path)
	return result


func _resolve_conflict_locked(id: String, action: String) -> Dictionary:
	var path := _profile_path(id)
	var pending_path: String = _pending_paths[id]
	var disk := FileAccess.get_file_as_bytes(path) if FileAccess.file_exists(path) else PackedByteArray()
	var reviewed := FileAccess.get_file_as_bytes(pending_path + ".disk")
	if disk != reviewed:
		if not reviewed.is_empty() and _archive_conflict(id, reviewed).is_empty(): return {"ok": false, "error": error}
		if not _atomic_bytes(pending_path + ".disk", disk): return {"ok": false, "error": error}
		error = "磁盘存档再次变化，两方均已保留，请重新确认。"
		return {"ok": false, "changed": true, "error": error}
	var pending := _archive.read(pending_path)
	if not pending.get("ok", false):
		error = str(pending.get("error", "无法读取存档文件。"))
		return {"ok": false, "error": error}
	var profile: Dictionary = pending.profile.duplicate(true)
	var current := _archive.read(path) if not disk.is_empty() else {}
	if current.get("ok", false): profile = ProfileMerge.reconcile({}, profile, current.profile).profile
	var archive := ""
	if action == "copy":
		var new_id := _new_id()
		if new_id.is_empty(): return {"ok": false, "error": error}
		profile["id"] = new_id
		if not _save_profile(profile): return {"ok": false, "error": error}
		if current.get("ok", false): _replace_profile(current.profile)
		else:
			data.erase(id)
			_baselines.erase(id)
	else:
		if not disk.is_empty():
			archive = _archive_conflict(id, disk)
			if archive.is_empty(): return {"ok": false, "error": error}
		if not _save_locked(profile, "resolve"): return {"ok": false, "error": error}
	_replace_profile(profile)
	for candidate in [pending_path, pending_path + ".disk"]:
		if FileAccess.file_exists(candidate) and DirAccess.remove_absolute(candidate) != OK:
			_notice_entries.append(["已保存处理结果，待处理副本仍保留：%s", candidate])
	_load_conflicts()
	return {"ok": true, "id": profile.id, "archive_path": archive}


func _archive_conflict(id: String, bytes: PackedByteArray) -> String:
	var folder := root_path.path_join("conflicts")
	if DirAccess.make_dir_recursive_absolute(folder) != OK:
		error = "无法保留另一份存档，未替换原文件。"
		return ""
	var filename := "%s-%d-%s.ggsave" % [id, int(Time.get_unix_time_from_system()), _crypto.generate_random_bytes(4).hex_encode()]
	var path := folder.path_join(filename)
	return path if _atomic_bytes(path, bytes) else ""


func _acquire_lock(path: String) -> bool:
	var lock_error := _file_lock.acquire(path)
	if lock_error.is_empty(): return true
	error = lock_error
	return false


func _atomic_bytes(path: String, bytes: PackedByteArray) -> bool:
	var temporary := path + ".tmp"
	var file := FileAccess.open(temporary, FileAccess.WRITE)
	if file == null:
		error = "无法写入存档，请检查目标位置是否可写。"
		return false
	file.store_buffer(bytes)
	file.flush()
	var status := file.get_error()
	file.close()
	if status == OK: status = DirAccess.rename_absolute(temporary, path)
	if status != OK:
		DirAccess.remove_absolute(temporary)
		error = "存档保存失败，现有记录未被替换。"
		return false
	return true


func _preserve_unreadable(path: String) -> bool:
	if not FileAccess.file_exists(path): return true
	var suffix := "%d-%s" % [int(Time.get_unix_time_from_system()), _crypto.generate_random_bytes(4).hex_encode()]
	if DirAccess.copy_absolute(path, path + ".damaged-" + suffix) != OK:
		error = "无法保留损坏存档，未替换原文件。"
		return false
	return true


func _encode_profile(profile: Dictionary) -> PackedByteArray:
	var result := _archive.encode(profile)
	if not result["ok"]:
		error = result["error"]
		return PackedByteArray()
	return result["bytes"]
