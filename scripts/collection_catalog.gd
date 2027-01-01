extends RefCounted
## Stable score identities and printed titles. The collection order table owns the display order.

const COLLECTION := "res://songs/Custom Collection"
const ID_PREFIX := "collection:custom:"

static var _load_lock := Mutex.new()
static var _loaded := false
static var _entries := {}
static var _identities := {}
static var _original_paths := {}


static func _load() -> void:
	_load_lock.lock()
	if _loaded:
		_load_lock.unlock()
		return
	_load_collection(COLLECTION, ID_PREFIX)
	var root := "res://songs"
	for folder in DirAccess.get_directories_at(GuguGrooveIdentity.file_path(root)):
		var collection := root.path_join(folder)
		if collection != COLLECTION and not folder.begins_with("."):
			_load_collection(collection, "")
	_loaded = true
	_load_lock.unlock()


static func _load_collection(collection: String, fallback: String) -> void:
	var path := GuguGrooveIdentity.file_path(collection.path_join("collection.json"))
	if not FileAccess.file_exists(path): return
	var catalog: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	if not catalog is Dictionary or not catalog.get("scores") is Array: return
	# Order-only collections keep their content-based IDs.
	var prefix: Variant = catalog.get("history_id_prefix", fallback)
	if not prefix is String or prefix.is_empty(): return
	if RegEx.create_from_string("^(book|collection):[A-Za-z0-9_-]+:$").search(prefix) == null: return
	var hash_pattern := RegEx.create_from_string("^[0-9a-f]{64}$")
	for row in catalog.scores:
		if not row is Dictionary or not row.get("path") is String or not row.get("id") is String: continue
		var relative: String = row.path
		if relative.is_empty() or relative.is_absolute_path() or ".." in relative.split("/"): continue
		if relative != relative.simplify_path(): continue
		var score_path := collection.path_join(relative)
		var id := str(prefix) + str(row.id)
		if id == prefix or _identities.has(id) or _entries.has(score_path): continue
		var entry := {"id": id, "title": str(row.get("title", score_path.get_file().get_basename()))}
		if row.has("title"): entry["numbered_title"] = str(row.title)
		_entries[score_path] = entry
		var originals: Dictionary = _original_paths.get_or_add(score_path.get_file(), {})
		var album := collection.get_file()
		originals[album] = "" if originals.has(album) else score_path
		_identities[id] = entry
		if not row.get("previous_hashes") is Array: continue
		for digest in row.previous_hashes:
			if not digest is String or hash_pattern.search(digest) == null: continue
			var alias := "score:" + str(digest)
			_identities[alias] = entry if _identities.get(alias, entry) == entry else {}


static func score(path: String) -> Dictionary:
	var local := GuguGrooveIdentity.project_path(path)
	if not local.begins_with("res://songs/"): return {}
	_load()
	if _entries.has(local): return _entries[local]
	# Only a move keeps the original album and leaves the old path vacant.
	var originals: Dictionary = _original_paths.get(local.get_file(), {})
	if originals.is_empty(): return {}
	var sidecar := GuguGrooveIdentity.file_path(local.get_base_dir().path_join("song.json"))
	if not FileAccess.file_exists(sidecar): return {}
	var metadata: Variant = JSON.parse_string(FileAccess.get_file_as_string(sidecar))
	if not metadata is Dictionary: return {}
	var original: String = originals.get(metadata.get("album"), "")
	if original.is_empty() or FileAccess.file_exists(GuguGrooveIdentity.file_path(original)): return {}
	return _entries[original]


static func history_entry(song_id: String) -> Dictionary:
	_load()
	return _identities.get(song_id, {})
