extends RefCounted
## Per-song sections of the shared app settings. The caller owns the file
## and decides when to flush it (in particular, after a pinch gesture).

const AppIdentity = preload("res://scripts/app_identity.gd")
const ChartLibrary = preload("res://scripts/chart_library.gd")
const Instruments = preload("res://scripts/midi_instruments.gd")
const ScaleScore = preload("res://scripts/position_scale_score.gd")

var _manual_track_ids: Dictionary = {}


# Separate library entries may have identical content. Practice and reading
# choices stay with the entry even when its score or track changes.
static func entry_key(song: Dictionary) -> String:
	var path := str(song.get("path", ""))
	if path.is_empty(): return ""
	path = AppIdentity.project_path(ProjectSettings.globalize_path(path).replace("\\", "/")).simplify_path()
	if OS.get_name() == "Windows": path = path.to_lower()
	return path.sha256_text()


static func bpm(settings: ConfigFile, song: Dictionary, track: Dictionary) -> float:
	var key := entry_key(song)
	if not key.is_empty():
		var saved: Variant = settings.get_value("song_practice_bpm", key, 0.0)
		if saved is float or saved is int:
			var value := float(saved)
			if is_finite(value) and value >= 30.0 and value <= 999.0: return value
	return ChartLibrary.default_bpm(song, track)


static func set_bpm(settings: ConfigFile, key: String, value: Variant) -> bool:
	if key.is_empty(): return false
	if value == null:
		if not settings.has_section_key("song_practice_bpm", key): return false
		settings.erase_section_key("song_practice_bpm", key)
	else:
		if settings.get_value("song_practice_bpm", key, 0.0) == value: return false
		settings.set_value("song_practice_bpm", key, value)
	return true


static func wait_mode(settings: ConfigFile, song: Dictionary) -> bool:
	var key := entry_key(song)
	if not key.is_empty() and settings.has_section_key("song_wait_mode", key):
		var saved: Variant = settings.get_value("song_wait_mode", key)
		if saved is bool: return saved
	return song.get("metadata", {}).get("default_practice_mode", "") == "wait"


static func scale_key(settings: ConfigFile, player: String, song: Dictionary) -> int:
	var fallback := maxi(0, ScaleScore.default_key_index(song))
	var saved: Variant = settings.get_value("scale_key", player + ":" + entry_key(song), fallback)
	return saved if saved is int and saved >= 0 and saved < ScaleScore.KEYS.size() else fallback


static func set_scale_key(settings: ConfigFile, player: String, song: Dictionary, index: int) -> void:
	var key := player + ":" + entry_key(song)
	if index == ScaleScore.default_key_index(song):
		if settings.has_section_key("scale_key", key): settings.erase_section_key("scale_key", key)
	else:
		settings.set_value("scale_key", key, index)


static func set_wait_mode(settings: ConfigFile, key: String, enabled: bool) -> bool:
	if key.is_empty(): return false
	settings.set_value("song_wait_mode", key, enabled)
	return true


static func reading(settings: ConfigFile, key: String) -> Dictionary:
	if key.is_empty(): return {}
	var saved: Variant = settings.get_value("score_reading", key, {})
	return saved if saved is Dictionary else {}


static func update_reading(settings: ConfigFile, key: String, changes: Dictionary) -> void:
	var saved := reading(settings, key).duplicate()
	saved.merge(changes, true)
	settings.set_value("score_reading", key, saved)


static func mixer_links(settings: ConfigFile, song: Dictionary) -> PackedStringArray:
	var saved: Variant = settings.get_value("song_mixer_links", entry_key(song), PackedStringArray())
	return saved if saved is PackedStringArray else PackedStringArray()


static func set_mixer_links(settings: ConfigFile, song: Dictionary, ids: PackedStringArray) -> bool:
	var key := entry_key(song)
	if key.is_empty(): return false
	settings.set_value("song_mixer_links", key, ids)
	return true


# Track IDs and mix overrides belong to a particular edition of the score.
static func content_key(song: Dictionary) -> String:
	if song.has("original_sha256"): return str(song["original_sha256"])
	if song.has("source_sha256"): return str(song["source_sha256"])
	var path := str(song.get("path", ""))
	return FileAccess.get_sha256(path) if FileAccess.file_exists(path) else ""


func preferred_track_index(settings: ConfigFile, key: String, tracks: Array) -> int:
	var saved := str(settings.get_value("song_practice_track", key, "")) if not key.is_empty() else ""
	return Instruments.preferred_track_index(tracks, str(_manual_track_ids.get(key, "")), saved)


func remember_track(settings: ConfigFile, key: String, id: String) -> bool:
	if key.is_empty() or id.is_empty(): return false
	_manual_track_ids[key] = id
	settings.set_value("song_practice_track", key, id)
	return true


static func mix_overrides(settings: ConfigFile, key: String) -> Dictionary:
	if key.is_empty(): return {}
	return (settings.get_value("song_mix", key, {}) as Dictionary).duplicate(true)


static func set_mix_overrides(settings: ConfigFile, key: String, overrides: Dictionary) -> bool:
	if key.is_empty(): return false
	settings.set_value("song_mix", key, overrides.duplicate(true))
	return true
