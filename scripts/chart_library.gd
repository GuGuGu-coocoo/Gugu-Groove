class_name GuitarChartLibrary
extends RefCounted
## One folder owns all supported score formats; import caches stay outside songs/.
const ExternalBacking = preload("res://scripts/external_backing.gd")
const Midi = preload("res://scripts/midi_chart.gd")
const GuitarPro = preload("res://scripts/guitar_pro_chart.gd")
const MusicXML = preload("res://scripts/musicxml_chart.gd")
const CollectionCatalog = preload("res://scripts/collection_catalog.gd")
const GUITAR_PRO_EXTENSIONS := ["gp3", "gp4", "gp5", "gpx", "gp"]
const MUSICXML_EXTENSIONS := ["xml", "musicxml", "mxl"]
const SCORE_EXTENSIONS := ["mid", "midi"] + GUITAR_PRO_EXTENSIONS + MUSICXML_EXTENSIONS
const COVER_EXTENSIONS := ["png", "jpg", "jpeg"]
const TEXT_FIELDS := ["title", "author", "artist", "album", "genre", "description"]
const SCORE_INFO_FIELDS := ["bpm", "tuning", "duration_seconds", "note_count"]
const NOTATION_MODES := ["tab", "staff", "both"]
const BUNDLED_COLLECTION_ORDER := {"热身": 0, "Custom Collection": 1}

static func _is_score(path: String) -> bool:
	return ExternalBacking.is_score(path)

static func load_song(path: String) -> Dictionary:
	var extension := path.get_extension().to_lower()
	var song := Midi.load_file(path) if extension in ["mid", "midi"] else (MusicXML.load_file(path) if extension in MUSICXML_EXTENSIONS else GuitarPro.load_file(path))
	if bool(song.get("ok", false)):
		song["path"] = path
		var sidecar := _metadata_path(path)
		if not sidecar.is_empty(): song["metadata"] = _read_metadata(sidecar)
		var entry := CollectionCatalog.score(path)
		if entry.has("numbered_title"):
			var info: Dictionary = song.get("metadata", {})
			info["title"] = entry.numbered_title
			song["metadata"] = info
	return song


static func history_id(path: String) -> String:
	var book_score := CollectionCatalog.score(path)
	if not book_score.is_empty(): return book_score.id
	return "score:" + FileAccess.get_sha256(path) if FileAccess.file_exists(path) else ""


## The GP cache stores only compact per-track payloads; other formats still
## return their in-memory track unchanged.
static func load_track_chart(song: Dictionary, track: Dictionary) -> Dictionary:
	if str(song.get("format", "")) == "guitar_pro": return GuitarPro.load_track_chart(song, track)
	return track.duplicate()


static func load_track_score(song: Dictionary, track: Dictionary) -> Dictionary:
	if str(song.get("format", "")) == "guitar_pro": return GuitarPro.load_track_score(song, track)
	return track.duplicate()


## Descriptive metadata can override the chart's credits. Known properties of
## the selected score/track (including zero notes) always come from the chart.
static func song_info(song: Dictionary, source: Dictionary = {}) -> Dictionary:
	var info: Dictionary = song.get("metadata", {}).duplicate()
	for field: String in source:
		if field in SCORE_INFO_FIELDS or not info.has(field):
			info[field] = source[field]
	for field: String in TEXT_FIELDS:
		if info.has(field): continue
		var value := str(song.get(field, "")).strip_edges()
		if field == "author" and value.is_empty():
			value = str(song.get("composer", "")).strip_edges()
			if value.is_empty(): value = str(song.get("artist", "")).strip_edges()
		elif field == "description" and value.is_empty():
			value = str(song.get("subtitle", "")).strip_edges()
		if not value.is_empty(): info[field] = value
	return info


static func _metadata_path(score: String) -> String:
	return ExternalBacking.metadata_path(score)

static func _read_metadata(path: String) -> Dictionary:
	var json := JSON.new()
	if json.parse(FileAccess.get_file_as_string(path)) != OK or not json.data is Dictionary:
		push_warning("Ignoring invalid song metadata: " + path)
		return {}
	var data: Dictionary = json.data
	var info := {}
	for field in TEXT_FIELDS:
		var value: Variant = data.get(field)
		if value is String and (field == "description" or not value.strip_edges().is_empty()):
			# An explicit empty introduction clears source prose and hides the group.
			info[field] = value.strip_edges()
	var notation: Variant = data.get("default_notation")
	if notation is String and notation in NOTATION_MODES:
		info["default_notation"] = notation
	for field in ["bpm", "duration_seconds", "note_count"]:
		var value: Variant = data.get(field)
		if not (value is float or value is int) or not is_finite(value): continue
		if field == "note_count":
			if value >= 0 and int(value) == value: info[field] = int(value)
		elif value > 0:
			info[field] = value
	var tuning: Variant = data.get("tuning")
	if tuning is Array and not tuning.is_empty():
		var note_name := RegEx.create_from_string("^[A-Ga-g][#b♯♭]?(-1|[0-9])$")
		var names: Array[String] = []
		for pitch: Variant in tuning:
			if not pitch is String or not note_name.search(pitch.strip_edges()): break
			names.append(pitch.strip_edges())
		if names.size() == tuning.size(): info["tuning"] = names
	var cover: Variant = data.get("cover")
	if cover is String and cover.is_valid_filename() and cover.get_extension().to_lower() in COVER_EXTENSIONS:
		var image_path := path.get_base_dir().path_join(cover)
		var image := Image.new()
		if FileAccess.file_exists(image_path) and image.load(image_path) == OK:
			var size := image.get_size()
			var longest := maxi(size.x, size.y)
			if longest > 512:
				image.resize(maxi(1, roundi(size.x * 512.0 / longest)), maxi(1, roundi(size.y * 512.0 / longest)))
			info["cover"] = image
	var invalid: PackedStringArray = []
	for field in TEXT_FIELDS + ["cover", "default_notation"] + SCORE_INFO_FIELDS:
		if data.has(field) and not info.has(field): invalid.append(field)
	if not invalid.is_empty(): push_warning("Ignoring invalid fields in %s: %s" % [path, ", ".join(invalid)])
	return info


static func score_paths(path: String, depth := 0) -> Array[String]:
	var result: Array[String] = []
	if depth > 16: return result
	var directory := DirAccess.open(path)
	if directory == null: return result
	for folder in directory.get_directories():
		if not folder.begins_with("."): result.append_array(score_paths(path.path_join(folder), depth + 1))
	for filename in directory.get_files():
		if _is_score(path.path_join(filename)):
			result.append(path.path_join(filename))
	result.sort_custom(func(a: String, b: String) -> bool: return a.naturalnocasecmp_to(b) < 0)
	return result


static func list_entries(root: String, collection := "") -> Array[Dictionary]:
	if not collection.is_empty(): return collection_entries(collection, score_paths(collection))
	var entries: Array[Dictionary] = []
	var directory := DirAccess.open(root)
	if directory == null: return entries
	for folder in directory.get_directories():
		if folder.begins_with("."): continue
		var path := root.path_join(folder)
		var files := score_paths(path)
		if not files.is_empty(): entries.append({"kind": "collection", "path": path, "title": folder, "files": files})
	for filename in directory.get_files():
		if _is_score(root.path_join(filename)):
			entries.append({"kind": "song", "path": root.path_join(filename), "title": filename.get_basename()})
	var bundled_root := ProjectSettings.localize_path(root).simplify_path().trim_suffix("/") == "res://songs"
	entries.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		if a.kind != b.kind: return a.kind == "collection"
		if bundled_root and a.kind == "collection":
			var a_order: int = BUNDLED_COLLECTION_ORDER.get(a.title, BUNDLED_COLLECTION_ORDER.size())
			var b_order: int = BUNDLED_COLLECTION_ORDER.get(b.title, BUNDLED_COLLECTION_ORDER.size())
			if a_order != b_order: return a_order < b_order
		return str(a.title).naturalnocasecmp_to(str(b.title)) < 0)
	return entries


static func collection_entries(collection: String, paths: Array[String]) -> Array[Dictionary]:
	var entries: Array[Dictionary] = []
	var book_collection := ProjectSettings.localize_path(collection).simplify_path() == CollectionCatalog.COLLECTION
	for path in paths:
		var book_score := CollectionCatalog.score(path) if book_collection else {}
		var entry := {"kind": "song", "path": path, "title": book_score.get("title", path.get_file().get_basename())}
		if book_collection: entry["order"] = int(book_score.get("order", 2147483647))
		entries.append(entry)
	if book_collection:
		entries.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
			if a.order != b.order: return int(a.order) < int(b.order)
			return str(a.path).naturalnocasecmp_to(str(b.path)) < 0)
	return entries


static func fingerprint(path: String, depth := 0) -> String:
	if depth > 16: return ""
	var directory := DirAccess.open(path)
	if directory == null: return ""
	var parts: PackedStringArray = []
	for folder in directory.get_directories():
		if not folder.begins_with("."): parts.append(folder + fingerprint(path.path_join(folder), depth + 1))
	for filename in directory.get_files():
		var filepath := path.path_join(filename)
		var extension := filename.get_extension().to_lower()
		if filename == "song.json" or (extension == "json" and filename.get_basename().get_extension().to_lower() in SCORE_EXTENSIONS):
			# Metadata is small and editors can save it twice within one timestamp.
			parts.append(filename + FileAccess.get_sha256(filepath))
		elif extension in SCORE_EXTENSIONS + COVER_EXTENSIONS + ["wav", "mp3", "ogg", "flac", "m4a", "json"]:
			parts.append(filename + str(FileAccess.get_modified_time(filepath)))
	return "|".join(parts).sha256_text()


static func scan_folder(path: String) -> Dictionary:
	var result := {"songs": [], "errors": []}
	_scan(path, result, 0)
	result.songs.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return str(a["path"]).naturalnocasecmp_to(str(b["path"])) < 0)
	return result


static func _scan(path: String, result: Dictionary, depth: int) -> void:
	if depth > 16:
		result.errors.append(TranslationServer.translate("目录层级过深：") + path)
		return
	var directory := DirAccess.open(path)
	if directory == null:
		result.errors.append(TranslationServer.translate("无法读取曲谱文件夹：") + path)
		return
	for folder in directory.get_directories():
		if not folder.begins_with("."): _scan(path.path_join(folder), result, depth + 1)
	for filename in directory.get_files():
		if not _is_score(path.path_join(filename)): continue
		var filepath := path.path_join(filename)
		var song := load_song(filepath)
		if bool(song.get("ok", false)):
			song["path"] = filepath
			result.songs.append(song)
		else:
			result.errors.append("%s：%s" % [filename, song.get("error", TranslationServer.translate("无法解析"))])
