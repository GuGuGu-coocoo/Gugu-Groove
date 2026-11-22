class_name PlayerProfileStore
extends RefCounted
## Portable local saves. Application-shipped keys deter casual editing; a local
## attacker can recover those keys. This is not an anti-cheat or cloud identity.
## The authenticated envelope is verified before JSON decoding; objects are never
## deserialized. Every mutation commits a complete file before changing memory.

const SCHEMA_VERSION := 1
const EXTENSION := ".ggsave"
const MAGIC := "GGPLAY01"
const MAX_FILE_BYTES := 64 * 1024 * 1024
const MAX_AVATAR_BYTES := 1024 * 1024
const ENCRYPTION_LABEL := "Gugu Groove portable player archive encryption v1"
const AUTHENTICATION_LABEL := "Gugu Groove portable player archive integrity v1"

var root_path: String = "user://players"
var recover_missing_profiles := true
var error: String = ""
var notices: PackedStringArray = []
# Treat this dictionary as read-only; callers receive snapshots through accessors.
var data: Dictionary = {}
var revision := 0
var _crypto := Crypto.new()


func load_profiles() -> bool:
	error = ""
	notices.clear()
	if not _ensure_root(): return false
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
	for filename in candidates:
		var id := filename.trim_suffix(EXTENSION)
		if not _valid_id(id):
			notices.append(TranslationServer.translate("已保留无法识别的存档文件：%s") % filename)
			successful = false
			continue
		var path := root_path.path_join(filename)
		var result := _read_profile(path)
		if not bool(result.get("ok", false)):
			# A future schema is not corruption: never replace it with an older save.
			if result.get("kind", "") == "version":
				notices.append(TranslationServer.translate("存档版本较新，已保留原文件：%s") % filename)
				successful = false
				continue
			var backup := _read_profile(path + ".bak")
			if not bool(backup.get("ok", false)) or str(backup.get("profile", {}).get("id", "")) != id:
				notices.append(TranslationServer.translate("存档无法读取且没有有效备份，已保留原文件：%s") % filename)
				successful = false
				continue
			if not _preserve_unreadable(path) or not _atomic_bytes(path, backup["bytes"]):
				notices.append(TranslationServer.translate("无法恢复存档备份，原文件仍保留：%s") % filename)
				successful = false
				continue
			result = backup
			notices.append(TranslationServer.translate("已恢复上一份有效备份；损坏原件已另存：%s") % filename)
		var profile: Dictionary = result["profile"]
		if profile["id"] != id:
			notices.append(TranslationServer.translate("存档名称与玩家身份不一致，已保留原文件：%s") % filename)
			successful = false
			continue
		loaded[id] = profile
	data = loaded
	revision += 1
	if not successful: error = "部分玩家存档无法读取，请查看存档提示。"
	return successful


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
	data[str(profile["id"])] = profile
	revision += 1


func create_profile(name: String) -> String:
	error = ""
	name = name.strip_edges()
	if not _valid_name(name):
		error = "玩家名称须为 1–40 个字符，不能包含换行或控制字符。"
		return ""
	var id := _new_id()
	if id.is_empty(): return ""
	var now := Time.get_datetime_string_from_system(true)
	var profile := {"schema_version": SCHEMA_VERSION, "id": id, "name": name,
		"created_at": now, "updated_at": now, "avatar_png": "", "records": []}
	if not _save_profile(profile): return ""
	_replace_profile(profile)
	return id


func rename_profile(id: String, name: String) -> bool:
	error = ""
	name = name.strip_edges()
	if not _valid_name(name):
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
	if not png.is_empty() and not _valid_avatar(png):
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
	# Remove recovery data first; a failed final delete still leaves a valid primary.
	for candidate in [path + ".bak", path]:
		if FileAccess.file_exists(candidate) and DirAccess.remove_absolute(candidate) != OK:
			error = "无法删除玩家存档，原有记录仍保留。"
			return false
	data.erase(id)
	revision += 1
	return true


func append_record(id: String, record: Dictionary) -> bool:
	error = ""
	if not data.has(id): return _missing_player()
	if not _valid_record(record):
		error = "演奏记录格式无效，未写入玩家存档。"
		return false
	var profile := get_profile(id)
	for existing: Dictionary in profile["records"]:
		if existing["id"] == record["id"]: return true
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
	var encoded := _encode_profile(data[id])
	return not encoded.is_empty() and _atomic_bytes(destination, encoded)


func import_profile(source: String, action: String = "") -> Dictionary:
	error = ""
	if action not in ["", "replace", "copy"]:
		error = "未知的存档导入方式。"
		return {"ok": false, "error": error}
	var result := _read_profile(source)
	if not bool(result.get("ok", false)):
		error = str(result.get("error", "无法读取存档文件。"))
		return {"ok": false, "error": error}
	var profile: Dictionary = result["profile"].duplicate(true)
	var id: String = profile["id"]
	var collision := data.has(id) or FileAccess.file_exists(_profile_path(id)) or FileAccess.file_exists(_profile_path(id) + ".bak")
	if collision and action.is_empty(): return {"ok": false, "conflict_id": id}
	if action == "copy":
		id = _new_id()
		if id.is_empty(): return {"ok": false, "error": error}
		profile["id"] = id
		profile["updated_at"] = Time.get_datetime_string_from_system(true)
	if not _save_profile(profile, action == "replace"):
		return {"ok": false, "error": error}
	_replace_profile(profile)
	return {"ok": true, "id": id}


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


func _save_profile(profile: Dictionary, replace_unreadable := false) -> bool:
	if not _ensure_root(): return false
	var encoded := _encode_profile(profile)
	if encoded.is_empty(): return false
	var path := _profile_path(profile["id"])
	if FileAccess.file_exists(path):
		var previous := _read_profile(path)
		if bool(previous.get("ok", false)):
			if not _atomic_bytes(path + ".bak", previous["bytes"]): return false
		elif not replace_unreadable:
			error = "现有存档无法读取，未覆盖原文件。"
			return false
		elif not _preserve_unreadable(path): return false
	return _atomic_bytes(path, encoded)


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
	if not _valid_profile(profile):
		error = "玩家存档格式无效，未保存。"
		return PackedByteArray()
	var plain := JSON.stringify(profile).to_utf8_buffer()
	var padding := 16 - plain.size() % 16
	for i in range(padding): plain.append(padding)
	if plain.size() + 56 > MAX_FILE_BYTES:
		error = "玩家存档超过当前版本支持的大小，未保存。"
		return PackedByteArray()
	var iv := _crypto.generate_random_bytes(16)
	var aes := AESContext.new()
	if iv.size() != 16 or aes.start(AESContext.MODE_CBC_ENCRYPT, ENCRYPTION_LABEL.sha256_buffer(), iv) != OK:
		error = "无法加密玩家存档。"
		return PackedByteArray()
	var cipher := aes.update(plain)
	aes.finish()
	if cipher.size() != plain.size():
		error = "无法加密玩家存档。"
		return PackedByteArray()
	var envelope := MAGIC.to_utf8_buffer()
	envelope.append_array(iv)
	envelope.append_array(cipher)
	envelope.append_array(_crypto.hmac_digest(HashingContext.HASH_SHA256, AUTHENTICATION_LABEL.sha256_buffer(), envelope))
	return envelope


func _read_profile(path: String) -> Dictionary:
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null: return {"ok": false, "error": "无法读取存档文件。"}
	var size := file.get_length()
	if size < 72 or size > MAX_FILE_BYTES:
		file.close()
		return {"ok": false, "error": "存档大小无效或超过当前版本限制。"}
	var bytes := file.get_buffer(size)
	file.close()
	if bytes.size() != size:
		return {"ok": false, "error": "存档读取不完整。"}
	var header := bytes.slice(0, 8).get_string_from_ascii()
	if header != MAGIC:
		if header.begins_with("GGPLAY"):
			return {"ok": false, "kind": "version", "error": "存档版本不受当前游戏支持。"}
		return {"ok": false, "error": "这不是当前版本支持的玩家存档。"}
	var authenticated := bytes.slice(0, bytes.size() - 32)
	var digest := _crypto.hmac_digest(HashingContext.HASH_SHA256, AUTHENTICATION_LABEL.sha256_buffer(), authenticated)
	if not _crypto.constant_time_compare(digest, bytes.slice(bytes.size() - 32)):
		return {"ok": false, "error": "存档完整性检查失败，文件可能已损坏或被修改。"}
	var cipher := authenticated.slice(24)
	if cipher.is_empty() or cipher.size() % 16 != 0:
		return {"ok": false, "error": "存档加密数据无效。"}
	var aes := AESContext.new()
	if aes.start(AESContext.MODE_CBC_DECRYPT, ENCRYPTION_LABEL.sha256_buffer(), bytes.slice(8, 24)) != OK:
		return {"ok": false, "error": "无法解密玩家存档。"}
	var plain := aes.update(cipher)
	aes.finish()
	if plain.is_empty(): return {"ok": false, "error": "存档内容为空。"}
	var padding := int(plain[-1])
	if padding < 1 or padding > 16 or padding > plain.size(): return {"ok": false, "error": "存档加密数据无效。"}
	for index in range(plain.size() - padding, plain.size()):
		if plain[index] != padding: return {"ok": false, "error": "存档加密数据无效。"}
	var parser := JSON.new()
	if parser.parse(plain.slice(0, plain.size() - padding).get_string_from_utf8()) != OK:
		return {"ok": false, "error": "存档内容无法解析。"}
	var profile: Variant = parser.data
	if profile is Dictionary and profile.get("schema_version", 0) != SCHEMA_VERSION:
		return {"ok": false, "kind": "version", "error": "存档版本不受当前游戏支持。"}
	if not _valid_profile(profile): return {"ok": false, "error": "玩家存档数据格式无效。"}
	var avatar: String = profile.get("avatar_png", "")
	if not avatar.is_empty() and not _valid_avatar(Marshalls.base64_to_raw(avatar)):
		return {"ok": false, "error": "存档头像无效，原文件未修改。"}
	profile["avatar_png"] = avatar
	return {"ok": true, "profile": profile, "bytes": bytes}


func _valid_profile(profile: Variant) -> bool:
	if not profile is Dictionary or profile.get("schema_version", 0) != SCHEMA_VERSION: return false
	if not _valid_id(profile.get("id", "")) or not _valid_name(profile.get("name", "")): return false
	for key in ["created_at", "updated_at"]:
		if not profile.get(key, null) is String or str(profile[key]).is_empty(): return false
	var avatar: Variant = profile.get("avatar_png", "")
	# Base64 size validation uses whole 3-byte groups, matching the stored format.
	@warning_ignore("integer_division")
	if not avatar is String or avatar.length() > 4 * (MAX_AVATAR_BYTES / 3 + 1): return false
	if not profile.get("records", null) is Array: return false
	var ids := {}
	for record: Variant in profile["records"]:
		if not record is Dictionary or not _valid_record(record) or ids.has(record["id"]): return false
		ids[record["id"]] = true
	return _json_value_ok(profile)


func _valid_record(record: Dictionary) -> bool:
	var id: Variant = record.get("id", "")
	if not id is String or id.strip_edges().is_empty() or id.length() > 128: return false
	if record.get("kind", "") not in ["song", "open_strings"]: return false
	if record.get("status", "") not in ["complete", "unfinished"]: return false
	if not record.get("song_id", null) is String or record["song_id"].is_empty(): return false
	if not record.get("title", null) is String: return false
	if not record.get("mode", null) is String or record["mode"].is_empty(): return false
	for key in ["score", "best_combo"]:
		if not _finite_number(record.get(key)) or float(record[key]) < 0: return false
	for key in ["bpm_start", "bpm_end"]:
		if not _finite_number(record.get(key)) or float(record[key]) <= 0: return false
	var changes: Variant = record.get("tempo_changes")
	if not changes is Array: return false
	for change: Variant in changes:
		if not change is Dictionary or not _finite_number(change.get("beat")) \
				or not _finite_number(change.get("bpm")) or float(change["bpm"]) <= 0: return false
	for key in ["session_id", "player_id", "track_name", "started_at", "ended_at", "reason", "score_version"]:
		if record.has(key) and not record[key] is String: return false
	for key in ["score_max", "score_exact", "score_good_reference", "performance_percent", "hit_percent", "held_seconds", "required_seconds", "technique_points"]:
		if record.has(key) and (not _finite_number(record[key]) or float(record[key]) < 0): return false
	for key in ["technique_completed", "technique_opportunities"]:
		if record.has(key) and (not _finite_number(record[key]) or int(record[key]) != record[key] or record[key] < 0): return false
	if record.has("sustain_percent"):
		if not _finite_number(record["sustain_percent"]): return false
		var sustain := float(record["sustain_percent"])
		if sustain < 0 and not (sustain == -1 and record["mode"] == "wait" and record.get("required_seconds", 0) == 0): return false
	for key in ["fluency_percent", "accuracy_percent"]:
		if record.has(key) and (not _finite_number(record[key]) or not (0 <= record[key] and record[key] <= 100)): return false
	for key in ["loop_enabled", "partial_song"]:
		if record.has(key) and not record[key] is bool: return false
	for key in ["loop_round", "start_bar", "end_bar"]:
		if record.has(key) and (not _finite_number(record[key]) or int(record[key]) != record[key] or record[key] < 1): return false
	if record.has("start_bar") and record.has("end_bar") and record["start_bar"] > record["end_bar"]: return false
	if record.has("timing_scale") and (not _finite_number(record["timing_scale"]) or float(record["timing_scale"]) <= 0): return false
	if record.has("end_beat") and not _finite_number(record["end_beat"]): return false
	if record.has("simulation") and not record["simulation"] is bool: return false
	return _json_value_ok(record)


func _finite_number(value: Variant) -> bool:
	return (value is int or value is float) and is_finite(float(value))


func _valid_id(id: Variant) -> bool:
	if not id is String or id.length() != 32: return false
	for index in range(id.length()):
		if not "0123456789abcdef".contains(id[index]): return false
	return true


func _valid_name(name: Variant) -> bool:
	if not name is String or name.strip_edges().is_empty() or name.length() > 40: return false
	for index in range(name.length()):
		if name.unicode_at(index) < 32 or name.unicode_at(index) == 127: return false
	return true


func _json_value_ok(value: Variant, depth := 0) -> bool:
	if depth > 24: return false
	match typeof(value):
		TYPE_NIL, TYPE_BOOL, TYPE_INT, TYPE_STRING: return true
		TYPE_FLOAT: return is_finite(value)
		TYPE_ARRAY:
			for item: Variant in value:
				if not _json_value_ok(item, depth + 1): return false
			return true
		TYPE_DICTIONARY:
			for key: Variant in value:
				if not key is String or not _json_value_ok(value[key], depth + 1): return false
			return true
	return false


func _valid_avatar(png: PackedByteArray) -> bool:
	if png.size() < 24 or png.size() > MAX_AVATAR_BYTES: return false
	if png.slice(0, 8).hex_encode() != "89504e470d0a1a0a" or png.slice(12, 16).get_string_from_ascii() != "IHDR": return false
	# PNG dimensions are big-endian. Inspect them before allowing image decoding
	# so imported saves cannot request an oversized allocation through the IHDR.
	var width := (int(png[16]) << 24) | (int(png[17]) << 16) | (int(png[18]) << 8) | int(png[19])
	var height := (int(png[20]) << 24) | (int(png[21]) << 16) | (int(png[22]) << 8) | int(png[23])
	if width < 1 or height < 1 or width > 512 or height > 512: return false
	var image := Image.new()
	return image.load_png_from_buffer(png) == OK and image.get_width() == width and image.get_height() == height
