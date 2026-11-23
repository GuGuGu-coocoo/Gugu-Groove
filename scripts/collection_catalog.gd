extends RefCounted
## Optional collection order and revision identities.

const COLLECTION := "res://songs/Custom Collection"
const ID_PREFIX := "collection:custom:"

static var _loaded := false
static var _entries := {}
static var _identities := {}


static func _load() -> void:
	if _loaded: return
	_loaded = true
	var path := GuguGrooveIdentity.file_path(COLLECTION.path_join("collection.json"))
	if not FileAccess.file_exists(path): return
	var catalog: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	if not catalog is Dictionary or not catalog.get("scores") is Array: return
	for index in catalog.scores.size():
		var row: Dictionary = catalog.scores[index]
		var score_path := COLLECTION.path_join(str(row.path))
		var id := ID_PREFIX + str(row.id)
		var entry := {"order": index, "id": id, "title": str(row.get("title", score_path.get_file().get_basename()))}
		if row.has("title"): entry["numbered_title"] = str(row.title)
		_entries[score_path] = entry
		_identities[id] = entry
		for digest: String in row.get("previous_hashes", []):
			_identities["score:" + digest] = entry


static func score(path: String) -> Dictionary:
	var local := GuguGrooveIdentity.project_path(path)
	if not local.begins_with(COLLECTION + "/"): return {}
	_load()
	return _entries.get(local, {})


static func history_entry(song_id: String) -> Dictionary:
	_load()
	return _identities.get(song_id, {})
