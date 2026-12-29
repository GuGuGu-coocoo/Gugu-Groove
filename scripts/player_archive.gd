extends RefCounted
## Portable .ggsave envelope and payload schema. The application-shipped keys
## deter casual editing. Verify the envelope before decoding its plain JSON.

const SCHEMA_VERSION := 1
const MAGIC := "GGPLAY01"
const MAX_FILE_BYTES := 64 * 1024 * 1024
const MAX_AVATAR_BYTES := 1024 * 1024
const ENCRYPTION_LABEL := "Gugu Groove portable player archive encryption v1"
const AUTHENTICATION_LABEL := "Gugu Groove portable player archive integrity v1"

var _crypto := Crypto.new()


func encode(profile: Dictionary) -> Dictionary:
	if not _valid_profile(profile):
		return {"ok": false, "error": "玩家存档格式无效，未保存。"}
	var serialized := JSON.stringify(profile)
	var plain := serialized.to_utf8_buffer()
	var padding := 16 - plain.size() % 16
	for i in range(padding): plain.append(padding)
	if plain.size() + 56 > MAX_FILE_BYTES:
		return {"ok": false, "error": "玩家存档超过当前版本支持的大小，未保存。"}
	var iv := _crypto.generate_random_bytes(16)
	var aes := AESContext.new()
	if iv.size() != 16 or aes.start(AESContext.MODE_CBC_ENCRYPT, ENCRYPTION_LABEL.sha256_buffer(), iv) != OK:
		return {"ok": false, "error": "无法加密玩家存档。"}
	var cipher := aes.update(plain)
	aes.finish()
	if cipher.size() != plain.size():
		return {"ok": false, "error": "无法加密玩家存档。"}
	var envelope := MAGIC.to_utf8_buffer()
	envelope.append_array(iv)
	envelope.append_array(cipher)
	envelope.append_array(_crypto.hmac_digest(HashingContext.HASH_SHA256, AUTHENTICATION_LABEL.sha256_buffer(), envelope))
	# Match read()'s numbers when callers retain a copy of the committed profile.
	return {"ok": true, "bytes": envelope, "stored_profile": JSON.parse_string(serialized)}


func read(path: String) -> Dictionary:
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
	if not avatar.is_empty() and not valid_avatar(Marshalls.base64_to_raw(avatar)):
		return {"ok": false, "error": "存档头像无效，原文件未修改。"}
	profile["avatar_png"] = avatar
	return {"ok": true, "profile": profile, "bytes": bytes}


static func _valid_profile(profile: Variant) -> bool:
	if not profile is Dictionary or profile.get("schema_version", 0) != SCHEMA_VERSION: return false
	if not valid_id(profile.get("id", "")) or not valid_name(profile.get("name", "")): return false
	for key in ["created_at", "updated_at"]:
		if not profile.get(key, null) is String or str(profile[key]).is_empty(): return false
	var avatar: Variant = profile.get("avatar_png", "")
	# Base64 size validation uses whole 3-byte groups, matching the stored format.
	@warning_ignore("integer_division")
	if not avatar is String or avatar.length() > 4 * (MAX_AVATAR_BYTES / 3 + 1): return false
	if not profile.get("records", null) is Array: return false
	var ids := {}
	for record: Variant in profile["records"]:
		if not record is Dictionary or not valid_record(record) or ids.has(record["id"]): return false
		ids[record["id"]] = true
	return _json_value_ok(profile)


static func valid_record(record: Dictionary) -> bool:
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
	for key in ["session_id", "player_id", "song_author", "track_id", "track_name", "track_song_id", "started_at", "ended_at", "reason", "score_version"]:
		if record.has(key) and not record[key] is String: return false
	for key in ["score_max", "score_exact", "score_good_reference", "performance_percent", "hit_percent", "held_seconds", "required_seconds", "technique_points"]:
		if record.has(key) and (not _finite_number(record[key]) or float(record[key]) < 0): return false
	if record.has("played_seconds") and (not _finite_number(record.played_seconds) or record.played_seconds < 0): return false
	if record.has("round_bpm_start") and (not _finite_number(record.round_bpm_start) or record.round_bpm_start <= 0): return false
	if record.has("round_tempo_changed") and not record.round_tempo_changed is bool: return false
	for key in ["technique_completed", "technique_opportunities", "track_note_count"]:
		if record.has(key) and (not _finite_number(record[key]) or int(record[key]) != record[key] or record[key] < 0): return false
	if record.has("sustain_percent"):
		if not _finite_number(record["sustain_percent"]): return false
		var sustain := float(record["sustain_percent"])
		if sustain < 0 and not (sustain == -1 and record["mode"] == "wait" and record.get("required_seconds", 0) == 0): return false
	for key in ["fluency_percent", "accuracy_percent"]:
		if record.has(key) and (not _finite_number(record[key]) or not (0 <= record[key] and record[key] <= 100)): return false
	for key in ["loop_enabled", "partial_song"]:
		if record.has(key) and not record[key] is bool: return false
	for key in ["loop_round", "start_bar", "end_bar", "track_number", "track_channel"]:
		if record.has(key) and (not _finite_number(record[key]) or int(record[key]) != record[key] or record[key] < 1): return false
	if record.has("start_bar") and record.has("end_bar") and record["start_bar"] > record["end_bar"]: return false
	if record.has("timing_scale") and (not _finite_number(record["timing_scale"]) or float(record["timing_scale"]) <= 0): return false
	if record.has("end_beat") and not _finite_number(record["end_beat"]): return false
	if record.has("simulation") and not record["simulation"] is bool: return false
	return _json_value_ok(record)


static func _finite_number(value: Variant) -> bool:
	return (value is int or value is float) and is_finite(float(value))


static func valid_id(id: Variant) -> bool:
	if not id is String or id.length() != 32: return false
	for index in range(id.length()):
		if not "0123456789abcdef".contains(id[index]): return false
	return true


static func valid_name(name: Variant) -> bool:
	if not name is String or name.strip_edges().is_empty() or name.length() > 40: return false
	for index in range(name.length()):
		if name.unicode_at(index) < 32 or name.unicode_at(index) == 127: return false
	return true


static func _json_value_ok(value: Variant, depth := 0) -> bool:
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


static func valid_avatar(png: PackedByteArray) -> bool:
	if png.size() < 24 or png.size() > MAX_AVATAR_BYTES: return false
	if png.slice(0, 8).hex_encode() != "89504e470d0a1a0a" or png.slice(12, 16).get_string_from_ascii() != "IHDR": return false
	# PNG dimensions are big-endian. Inspect them before allowing image decoding
	# so imported saves cannot request an oversized allocation through the IHDR.
	var width := (int(png[16]) << 24) | (int(png[17]) << 16) | (int(png[18]) << 8) | int(png[19])
	var height := (int(png[20]) << 24) | (int(png[21]) << 16) | (int(png[22]) << 8) | int(png[23])
	if width < 1 or height < 1 or width > 512 or height > 512: return false
	var image := Image.new()
	return image.load_png_from_buffer(png) == OK and image.get_width() == width and image.get_height() == height
