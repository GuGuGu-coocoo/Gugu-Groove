extends RefCounted
## Stable score identities and printed titles. The collection order table owns the display order.

const COLLECTION := "res://songs/Custom Collection"
const ID_PREFIX := "collection:custom:"

static var _loaded := false
static var _entries := {}
static var _identities := {}
static var _original_paths := {}


static func _load() -> void:
	if _loaded: return
	_loaded = true
	var path := GuguGrooveIdentity.file_path(COLLECTION.path_join("collection.json"))
	if not FileAccess.file_exists(path): return
	var catalog: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	if not catalog is Dictionary or not catalog.get("scores") is Array: return
	for row: Dictionary in catalog.scores:
		var score_path := COLLECTION.path_join(str(row.path))
		var id := ID_PREFIX + str(row.id)
		var entry := {"id": id, "title": str(row.get("title", score_path.get_file().get_basename()))}
		if row.has("title"): entry["numbered_title"] = str(row.title)
		_entries[score_path] = entry
		_original_paths[score_path.get_file()] = score_path
		_identities[id] = entry
		for digest: String in row.get("previous_hashes", []):
			_identities["score:" + digest] = entry


static func score(path: String) -> Dictionary:
	var local := GuguGrooveIdentity.project_path(path)
	if not local.begins_with("res://songs/"): return {}
	_load()
	if _entries.has(local): return _entries[local]
	# This collection uses unique filenames. A transfer keeps both that filename
	# and the album, and removes the original. Copies keep their own records.
	var original: String = _original_paths.get(local.get_file(), "")
	if original.is_empty() or FileAccess.file_exists(GuguGrooveIdentity.file_path(original)): return {}
	var sidecar := GuguGrooveIdentity.file_path(local.get_base_dir().path_join("song.json"))
	if not FileAccess.file_exists(sidecar): return {}
	var metadata: Variant = JSON.parse_string(FileAccess.get_file_as_string(sidecar))
	if metadata is Dictionary and metadata.get("album") == COLLECTION.get_file(): return _entries[original]
	return {}


static func history_entry(song_id: String) -> Dictionary:
	_load()
	return _identities.get(song_id, {})
