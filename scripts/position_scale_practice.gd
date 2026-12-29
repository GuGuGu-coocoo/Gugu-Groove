extends RefCounted
## One catalog entry per position. A transposed paper, its notes and its backing
## are published together, only after the regular MusicXML importer succeeds.
const Score := preload("res://scripts/position_scale_score.gd")
const Library := preload("res://scripts/chart_library.gd")

# Keep the original file IDs for saved preferences and old result titles.
const CATALOG_IDS := ["00", "01", "02", "02a", "02b", "03", "03a", "04", "04a", "05",
	"05a", "05b", "06", "06a", "07", "07a", "07b", "08", "08a", "09"]
const NUMBERS := ["", "一", "二", "三", "四", "五", "六", "七", "八", "九",
	"十", "十一", "十二", "十三", "十四", "十五", "十六", "十七", "十八", "十九"]

var position := -1
# The template may be written in a different key from its playback default.
var source_index := 0
var default_index := 0
var current := 0
var requested := 0
var source: Dictionary = {}
var _worker: Thread
var _job := Vector2i(-1, -1)
var _cache_root := ""


## Before the catalog has read song.json, only the original file name or
## a saved result is available. Keep the file path and record ID stable.
static func legacy_caption(title: String, locale: String) -> String:
	if not title.begins_with("S01-0"): return title
	var parts := title.split(" ", false, 3)
	if parts.size() != 4: return title
	var hand := CATALOG_IDS.find(parts[0].trim_prefix("S01-"))
	if hand < 0: return title
	var key := parts[1]
	if parts[0].length() == 7:
		if parts[1] != "第%s把位音阶练习" % NUMBERS[hand] or parts[2] != "·" or parts[3] != "C 大调": return title
		key = "C"
	elif key not in Score.KEYS or parts[2] not in ["大调", "大調", "major"] or not parts[3].begins_with("· "):
		return title
	match Library.Locale.resolve(locale):
		"zh_CN":
			return ("全指板音阶连练" if hand == 0 else "第%s把位音阶练习" % NUMBERS[hand]) + " · %s 大调" % key
		"zh_TW":
			return ("全指板音階連練" if hand == 0 else "第%s把位音階練習" % NUMBERS[hand]) + " · %s 大調" % key
	return Score.english_title(hand, key)


func open(song: Dictionary, cache_root: String) -> void:
	source_index = 0
	default_index = 0
	current = 0
	requested = 0
	position = -1
	source = {}
	var info: Dictionary = song.get("metadata", {})
	if not info.get("allow_transpose", false): return
	var spec: Dictionary = info.get("position_scale", {})
	if spec.is_empty(): return
	var declared := Score.default_key_index(song)
	if declared < 0: return
	if spec.position != 0 and spec.position not in Score.POSITIONS: return
	# If someone edits the score in place, never substitute a generated exercise.
	if spec.source_sha256 != song.get("source_sha256", "") or spec.source_sha256.is_empty(): return
	if song.get("tracks", []).size() != 1 or song.get("backing", {}).has("external_audio"): return
	var bars: Array = song.tracks[0].get("score_bars", [])
	if bars.is_empty(): return
	var written := Score.FIFTHS.find(int(bars[0].get("key_fifths", 0)))
	if written < 0: return
	source_index = written
	default_index = declared
	current = written
	requested = declared
	position = spec.position
	source = song
	_cache_root = cache_root


func pending() -> bool:
	return current != requested


## A rapid series of +/- clicks only needs the last key. The worker never
## reads mutable UI state. A completed job from another position is discarded.
func poll() -> Dictionary:
	if not pending(): return {}
	if requested == source_index:
		current = source_index
		return source
	var wanted := Vector2i(position, requested)
	if _worker != null:
		if _worker.is_alive(): return {}
		var result: Dictionary = _worker.wait_to_finish()
		_worker = null
		if wanted == _job:
			if not result.get("ok", false):
				requested = current
				return result
			current = requested
			return _bind_source(result)
	_worker = Thread.new()
	_job = wanted
	if _worker.start(_generate.bind(position, requested, _cache_root)) != OK:
		_worker = null
		requested = current
		return {"ok": false}
	return {}


func finish() -> void:
	if _worker != null:
		_worker.wait_to_finish()
		_worker = null


static func _generate(hand: int, key: int, cache_root: String) -> Dictionary:
	var xml := Score.build(hand, key)
	if xml.is_empty(): return {"ok": false}
	var root := "user://" if cache_root.is_empty() else cache_root
	var directory := ProjectSettings.globalize_path(root.path_join("position_scales"))
	if DirAccess.make_dir_recursive_absolute(directory) != OK: return {"ok": false}
	var path := directory.path_join("position-%02d-key-%02d.musicxml" % [hand, key])
	if not FileAccess.file_exists(path) or FileAccess.get_sha256(path) != xml.sha256_text():
		var file := FileAccess.open(path, FileAccess.WRITE)
		if file == null: return {"ok": false}
		file.store_string(xml)
		file.close()
	var song := Library.load_song_for_playback(path, cache_root)
	var tracks: Array = song.get("tracks", [])
	if tracks.size() != 1 or not tracks[0].get("playable", false): return {"ok": false}
	return song


func _bind_source(song: Dictionary) -> Dictionary:
	# Keep the entry, progress, and mix identities. The imported variant keeps
	# its own source hash, notation and backing manifest.
	for field in ["path", "_record_song_id", "_record_track_keys", "_track_song_origins"]:
		if source.has(field): song[field] = source[field]
	song.original_sha256 = source.get("original_sha256", source.source_sha256)
	song.metadata = source.metadata.duplicate(true)
	_update_labels(song.metadata, "zh_CN")
	for locale: String in song.metadata.get("translations", {}):
		_update_labels(song.metadata.translations[locale], locale)
	Library.apply_track_translations(song, song.metadata.get("track_translations", {}))
	return song


func _update_labels(fields: Dictionary, locale: String) -> void:
	var title: String = fields.get("title", "")
	if title.is_empty(): return
	fields.title = title.replace(" · " + Score.KEYS[source_index] + " ", " · " + Score.KEYS[current] + " ")
	# Only the single-position descriptions contain key-specific stretches.
	if position == 0: return
	match locale:
		"en": fields.description = "Stay in position. Play the scale up and down, then in thirds from bar 6."
		"zh_TW": fields.description = "保持把位，先彈音階上下行，第 6 小節起練習三度音程。"
		_: fields.description = "保持把位，先弹音阶上下行，第 6 小节起练习三度音程。"
