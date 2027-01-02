extends RefCounted
## On disk every supported top-level key is visible to the author. In memory
## an unset key must behave exactly as it did in older, sparse song files.

const ExternalBacking := preload("res://scripts/external_backing.gd")

const FIELDS := [
	"title", "subtitle", "author", "composer", "artist", "album", "genre", "description", "memo",
	"cover", "backing_audio", "bpm", "tuning", "duration_seconds", "note_count",
	"default_notation", "default_practice_mode", "allow_transpose", "default_key", "position_scale",
	"chord_diagrams", "continuous_shift_slide_tracks", "musicxml_track_records",
	"translations", "track_translations", "notation_translations", "notation_occurrences",
	"single_score_bundle"
]


static func complete(data: Dictionary) -> Dictionary:
	var result := {}
	for field: String in FIELDS: result[field] = data.get(field)
	result.merge(data)
	return result


static func encode(data: Dictionary) -> String:
	# Language fallback depends on insertion order within translations.
	return JSON.stringify(complete(data), "  ", false, true) + "\n"


static func decode(text: String) -> Variant:
	var json := JSON.new()
	if json.parse(text) != OK or not json.data is Dictionary: return null
	var data: Dictionary = json.data
	for field: String in FIELDS:
		if data.get(field) == null: data.erase(field)
	return data


## Complete only a freshly imported copy. Do not replace corrupt user text
## with a blank document or reformat an already complete file.
static func fill_copy(path: String) -> Error:
	if not FileAccess.file_exists(path): return write(path, {})
	var json := JSON.new()
	if json.parse(FileAccess.get_file_as_string(path)) != OK or not json.data is Dictionary: return OK
	var data: Dictionary = json.data
	return OK if data.has_all(FIELDS) else write(path, data)


## Use the same target for the score editor and the preparation page.
static func path_for_score(score_path: String) -> String:
	if not FileAccess.file_exists(score_path) or not ExternalBacking.is_score(score_path): return ""
	var existing := ExternalBacking.metadata_path(score_path)
	if not existing.is_empty(): return existing
	var folder := score_path.get_base_dir()
	for filename: String in DirAccess.get_files_at(folder):
		if filename != score_path.get_file() and ExternalBacking.is_score(folder.path_join(filename)):
			return score_path + ".json"
	return folder.path_join("song.json")


static func read_memo(score: String) -> String:
	var path := ExternalBacking.metadata_path(score)
	if path.is_empty(): return ""
	var data: Variant = decode(FileAccess.get_file_as_string(path))
	return data.memo if data is Dictionary and data.get("memo") is String else ""


static func save_memo(score: String, value: String) -> Error:
	var path := path_for_score(score)
	if path.is_empty(): return ERR_FILE_NOT_FOUND
	# Read the unfiltered document at commit time. The catalog only contains
	# display fields and may predate a rename or a metadata edit.
	var data: Variant = decode(FileAccess.get_file_as_string(path)) if FileAccess.file_exists(path) else {}
	if not data is Dictionary: return ERR_FILE_CORRUPT
	data["memo"] = null if value.is_empty() else value
	return write(path, data)


## Replace only after the complete document has been flushed.
static func write(path: String, data: Dictionary) -> Error:
	var temporary := path + ".%d.tmp" % Time.get_ticks_usec()
	var file := FileAccess.open(temporary, FileAccess.WRITE)
	if file == null: return FileAccess.get_open_error()
	file.store_string(encode(data))
	file.flush()
	var status := file.get_error()
	file.close()
	if status == OK: status = DirAccess.rename_absolute(temporary, path)
	if status != OK: DirAccess.remove_absolute(temporary)
	return status
