extends RefCounted
## On disk every supported top-level key is visible to the author. In memory
## an unset key must behave exactly as it did in older, sparse song files.

const FIELDS := [
	"title", "subtitle", "author", "composer", "artist", "album", "genre", "description",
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


## Only used for private import copies, never for loading a player's library.
## A failed write must leave any copied author metadata intact.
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
