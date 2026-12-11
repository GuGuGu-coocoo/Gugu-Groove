class_name GuitarChartLibrary
extends RefCounted
## One folder owns all supported score formats; import caches stay outside songs/.
const ExternalBacking = preload("res://scripts/external_backing.gd")
const ImportRuntime = preload("res://scripts/node_score_import.gd")
const ScoreIssue = preload("res://scripts/score_issue.gd")
const Midi = preload("res://scripts/midi_chart.gd")
const GuitarPro = preload("res://scripts/guitar_pro_chart.gd")
const MusicXML = preload("res://scripts/musicxml_chart.gd")
const MusicXMLWriter = preload("res://scripts/score_editor_musicxml.gd")
const GuitarProWriter = preload("res://scripts/score_editor_gp.gd")
const LegacyGuitarProWriter = preload("res://scripts/score_editor_legacy_gp_binary.gd")
const MidiWriter = preload("res://scripts/score_editor_midi.gd")
const BackingPreparation = preload("res://scripts/backing_preparation.gd")
const CollectionCatalog = preload("res://scripts/collection_catalog.gd")
const Locale = preload("res://scripts/ui_locale.gd")
const GUITAR_PRO_EXTENSIONS := ["gp3", "gp4", "gp5", "gpx", "gp"]
const GUITAR_PRO_EDIT_EXTENSIONS := ["gp"] + LegacyGuitarProWriter.EXTENSIONS
const MUSICXML_EXTENSIONS := ["xml", "musicxml", "mxl"]
const SCORE_EXTENSIONS := ["mid", "midi"] + GUITAR_PRO_EXTENSIONS + MUSICXML_EXTENSIONS
const COVER_EXTENSIONS := ["png", "jpg", "jpeg"]
const IMPORT_PENDING := ".song-importing"
const SINGLE_SCORE_BUNDLE := "single_score_bundle"
const TEXT_FIELDS := ["title", "subtitle", "author", "artist", "album", "genre", "description"]
const SCORE_INFO_FIELDS := ["bpm", "tuning", "duration_seconds", "note_count"]
const NOTATION_MODES := ["tab", "staff", "both"]
const BUNDLED_COLLECTION_ORDER := {"热身": 0, "Custom Collection": 1}
const LARGE_CATALOG_SIZE := 512
const FINGERPRINT_EXTENSIONS := SCORE_EXTENSIONS + COVER_EXTENSIONS + ["wav", "mp3", "ogg", "flac", "m4a", "json"]

class CatalogScan:
	var _lock := Mutex.new()
	var _canceled := false

	func cancel() -> void:
		_lock.lock()
		_canceled = true
		_lock.unlock()

	func canceled() -> bool:
		_lock.lock()
		var value := _canceled
		_lock.unlock()
		return value

static func _is_score(path: String) -> bool:
	return ExternalBacking.is_score(path)

static func load_song_for_playback(path: String, cache_root := "") -> Dictionary:
	var song := load_song(path, cache_root)
	if song.get("ok", false): BackingPreparation.capture_source_revision(song)
	return song


static func load_song(path: String, cache_root := "") -> Dictionary:
	var extension := path.get_extension().to_lower()
	if extension not in SCORE_EXTENSIONS: return ScoreIssue.failure("SCORE_FORMAT", "score.unsupported_format")
	var song: Dictionary
	if extension in ["mid", "midi"]:
		song = Midi.load_file(path, "user://midi_cache" if cache_root.is_empty() else cache_root.path_join("midi"))
	elif extension in MUSICXML_EXTENSIONS:
		song = MusicXML.load_file(path, "user://musicxml_cache" if cache_root.is_empty() else cache_root.path_join("musicxml"))
	else:
		song = GuitarPro.load_file(path, "user://guitar_pro_cache" if cache_root.is_empty() else cache_root.path_join("guitar_pro"))
	if bool(song.get("ok", false)):
		song["path"] = path
		var identity := _edited_identity(path)
		song["_record_song_id"] = _song_id(path, str(song.get("original_sha256", "")), str(identity.get("id", "")))
		if identity.has("origins"): song["_track_song_origins"] = identity.origins
		song["_record_track_keys"] = GuitarProWriter.read_track_record_keys(path) if extension == "gp" else identity.get("track_keys", {})
		if extension in ["mid", "midi"]: _keep_midi_unnamed_numbers(song)
		var sidecar := _metadata_path(path)
		if not sidecar.is_empty():
			var info := _read_metadata(sidecar)
			song["metadata"] = info
			_apply_track_translations(song, info.get("track_translations", {}))
			var continuous_tracks: Array = info.get("continuous_shift_slide_tracks", [])
			if not continuous_tracks.is_empty():
				for track: Dictionary in song.get("tracks", []):
					if continuous_tracks.has(track.get("id")):
						track["accept_continuous_shift_slides"] = true
			if info.has("notation_translations") or info.has("notation_occurrences"):
				for track: Dictionary in song.get("tracks", []):
					apply_score_labels(track, info)
		var entry := CollectionCatalog.score(path)
		if entry.has("numbered_title"):
			var info: Dictionary = song.get("metadata", {})
			info["title"] = entry.numbered_title
			song["metadata"] = info
	return song


static func _keep_midi_unnamed_numbers(song: Dictionary) -> void:
	var remapped: Dictionary = song["_record_track_keys"]
	if remapped.is_empty(): return
	for track: Dictionary in song.get("tracks", []) + song.get("backing", {}).get("tracks", []):
		if int(track.get("unnamed_track_number", 0)) < 1: continue
		var original := str(remapped.get(str(track.get("id", "")), ""))
		if not original.begins_with("midi-track-"): continue
		# Keep the unnamed part's previous ordinal in every language. The
		# receipt already proves which physical part moved to the new slot.
		var number := original.get_slice("-", 2).to_int() + 1
		track["unnamed_track_number"] = number
		track["name"] = "音轨 %d" % number


static func _apply_track_translations(song: Dictionary, translations: Dictionary) -> void:
	if translations.is_empty(): return
	# Each format uses the same track ID for the notation and for its stem.
	for track: Dictionary in song.get("tracks", []) + song.get("backing", {}).get("tracks", []):
		var names: Dictionary = translations.get(str(track.get("id", "")), {})
		if not names.is_empty(): track["name_translations"] = names


## Keep the practice default separate from the imported score and backing tempo.
static func default_bpm(song: Dictionary, track: Dictionary = {}) -> float:
	var score_bpm: Variant = song.get("backing", {}).get("bpm", track.get("bpm", 60))
	return clampf(float(song.get("metadata", {}).get("bpm", score_bpm)), 30, 999)


static func history_id(path: String, content_hash := "") -> String:
	return _song_id(path, content_hash, str(_edited_identity(path).get("id", "")))


static func catalog_history(paths: Array[String], cache_root := "") -> Dictionary:
	var records := {}
	for path: String in paths:
		var identity := _edited_identity(path)
		var id := _song_id(path, "", str(identity.get("id", "")))
		var record := {"id": id}
		if identity.has("origins"):
			var song := load_song(path, cache_root)
			if song.get("ok", false):
				var tracks: Array[Dictionary] = []
				for track: Dictionary in song.get("tracks", []):
					var summary := track.duplicate()
					for key: String in ["notes", "score_bars", "score_marks", "score_spans"]: summary.erase(key)
					tracks.append(summary)
				record["song"] = {"format": song.format, "tracks": tracks, "_track_song_origins": song._track_song_origins,
					"_record_track_keys": song._record_track_keys,
					"metadata": {"musicxml_track_records": song.get("metadata", {}).get("musicxml_track_records", {})}}
		records[path] = record
	return records


static func _edited_identity(path: String) -> Dictionary:
	var extension := path.get_extension().to_lower()
	if extension in MUSICXML_EXTENSIONS: return MusicXMLWriter.read_record_identity(path)
	if extension in ["mid", "midi"]: return MidiWriter.Record.read_record_identity(path)
	if extension == "gp": return GuitarProWriter.read_record_identity(path)
	if extension in LegacyGuitarProWriter.EXTENSIONS: return LegacyGuitarProWriter.read_record_identity(path)
	return {}


static func _song_id(path: String, content_hash: String, edited_id: String) -> String:
	if not edited_id.is_empty(): return edited_id
	var book_score := CollectionCatalog.score(path)
	if not book_score.is_empty(): return book_score.id
	# A revised chart can keep its record ID by retaining the original score.
	var original := path + ".original"
	if FileAccess.file_exists(original): return "score:" + FileAccess.get_sha256(original)
	if not content_hash.is_empty(): return "score:" + content_hash
	return "score:" + FileAccess.get_sha256(path) if FileAccess.file_exists(path) else ""


## The GP cache stores only compact per-track payloads; other formats still
## return their in-memory track unchanged.
static func load_track_chart(song: Dictionary, track: Dictionary) -> Dictionary:
	if str(song.get("format", "")) == "guitar_pro": return GuitarPro.load_track_chart(song, track)
	return track.duplicate()


static func load_track_score(song: Dictionary, track: Dictionary) -> Dictionary:
	if str(song.get("format", "")) == "guitar_pro":
		var loaded := GuitarPro.load_track_score(song, track)
		if not track.has("score_marks"):
			apply_score_labels(loaded, song.get("metadata", {}))
		return loaded
	return track.duplicate()


static func record_track_id(song: Dictionary, track: Dictionary) -> String:
	var current_id: String = str(track.get("id", ""))
	if song.get("_record_track_keys", {}).has(current_id): return song._record_track_keys[current_id]
	var ids: Dictionary = song.get("metadata", {}).get("musicxml_track_records", {})
	return str(ids.get(track.get("editor_source_part_id", ""), track.get("id", "")))


static func track_song_id(song: Dictionary, track: Dictionary, song_id: String) -> String:
	var key := str(track.get("editor_source_part_id", "")) if song.get("format") == "musicxml" else record_track_id(song, track)
	return str(song.get("_track_song_origins", {}).get(key, song_id))


## Attach display labels to the written directions. Playback still reads the
## original kind, position and text, including for navigation markers.
static func notation_key(mark: Dictionary) -> String:
	if mark.get("kind", "") not in ["text", "rehearsal", "marker", "jump", "lyric", "tempo"] or str(mark.get("text", "")).is_empty(): return ""
	return JSON.stringify([int(mark.get("bar", 0)), roundi(float(mark.get("beat", 0.0)) * 960),
		int(mark.get("staff", 0)), int(mark.get("voice", 0)), str(mark.get("placement", "")), mark.kind,
		int(mark.get("verse", 0)), mark.text])


static func apply_score_labels(track: Dictionary, info: Dictionary) -> void:
	var id := str(track.get("id", ""))
	var names: Dictionary = info.get("track_translations", {}).get(id, {})
	if not names.is_empty(): track["name_translations"] = names
	var by_text: Dictionary = info.get("notation_translations", {})
	var by_position: Dictionary = info.get("notation_occurrences", {}).get(id, {})
	if by_text.is_empty() and by_position.is_empty(): return
	for mark: Dictionary in track.get("score_marks", []):
		var key := notation_key(mark)
		if key.is_empty(): continue
		var labels: Dictionary = by_text.get(str(mark.get("text", "")), {})
		var particular: Dictionary = by_position.get(key, {})
		if labels.is_empty() and particular.is_empty(): continue
		if not mark.has("_source_translations"): mark["_source_translations"] = mark.get("translations", {}).duplicate()
		var merged := {}
		for values: Dictionary in [mark._source_translations, labels, particular]:
			for language: String in values: merged[_locale_tag(language)] = values[language]
		mark["translations"] = merged


## Descriptive metadata can override the chart's credits. Known properties of
## the selected score/track (including zero notes) always come from the chart.
static func song_info(song: Dictionary, source: Dictionary = {}, locale := "") -> Dictionary:
	var info := localized_metadata(song, locale)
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


## An empty locale keeps canonical metadata for storage and legacy consumers.
static func localized_metadata(song: Dictionary, locale: String) -> Dictionary:
	var info: Dictionary = song.get("metadata", {}).duplicate()
	info.erase("translations")
	info.erase("track_translations")
	info.erase("notation_translations")
	info.erase("notation_occurrences")
	info.erase("musicxml_track_records")
	info.merge(translated_fields(song, locale), true)
	return info


## Returns only the text explicitly supplied in `translations`.
static func translated_fields(song: Dictionary, locale: String) -> Dictionary:
	return _translated_fields(song.get("metadata", {}).get("translations", {}), locale)


static func _translated_fields(translations: Dictionary, locale: String) -> Dictionary:
	if locale.is_empty() or translations.is_empty(): return {}
	var selected_tag := _locale_tag(locale)
	var selected_language := _metadata_language(selected_tag)
	var exact := {}
	var equivalent := {}
	var english := {}
	var english_variants := {}
	var other := {}
	# Dictionary insertion order reflects the JSON. Merging without overwrite
	# picks the first value for each field among equally preferred locales.
	for language: String in translations:
		var fields: Dictionary = translations[language]
		var tag := _locale_tag(language)
		var candidate := _metadata_language(tag)
		if tag == selected_tag: exact.merge(fields)
		elif tag == "en": english.merge(fields)
		elif candidate == "en": english_variants.merge(fields)
		elif candidate == selected_language: equivalent.merge(fields)
		else: other.merge(fields)
	for fields: Dictionary in [english_variants, english, equivalent, exact]:
		other.merge(fields, true)
	return other


static func _locale_tag(locale: String) -> String:
	return locale.strip_edges().to_lower().replace("-", "_")


static func _metadata_language(tag: String) -> String:
	return Locale.resolve(tag, tag.get_slice("_", 0))


static func _metadata_path(score: String) -> String:
	return ExternalBacking.metadata_path(score)


static func _metadata_text(data: Dictionary, allow_empty_description := false, fields: Array = TEXT_FIELDS) -> Dictionary:
	var text := {}
	for field: String in fields:
		var value: Variant = data.get(field)
		if not value is String: continue
		var stripped: String = value.strip_edges()
		if not stripped.is_empty() or (allow_empty_description and field == "description"):
			text[field] = stripped
	var composer: Variant = data.get("composer")
	if "author" in fields and not text.has("author") and composer is String and not composer.strip_edges().is_empty():
		text["author"] = composer.strip_edges()
	return text


static func _metadata_translations(value: Variant, fields: Array = TEXT_FIELDS) -> Dictionary:
	var result := {}
	if not value is Dictionary: return result
	for language: String in value:
		var entry: Variant = value[language]
		if not entry is Dictionary or _metadata_language(_locale_tag(language)).is_empty(): continue
		var text := _metadata_text(entry, false, fields)
		if not text.is_empty(): result[language] = text
	return result


static func chord_diagram_name(shape: Dictionary, locale: String) -> String:
	var source := str(shape.get("name", ""))
	var language := Locale.resolve(locale)
	var authored := _metadata_translations(shape.get("translations"), ["name"])
	if authored.is_empty():
		var key := "name_zh_TW" if language == "zh_TW" else "name_en"
		var legacy: Variant = shape.get(key)
		return legacy.strip_edges() if language != "zh_CN" and legacy is String and not legacy.strip_edges().is_empty() else source
	for legacy_language: String in ["en", "zh_TW"]:
		var legacy: Variant = shape.get("name_" + legacy_language)
		if not authored.has(legacy_language) and legacy is String and not legacy.strip_edges().is_empty():
			authored[legacy_language] = {"name": legacy.strip_edges()}
	return str(_translated_fields(authored, locale).get("name", source))


static func _whole_number(value: Variant, minimum: int, maximum: int) -> bool:
	return (value is int or value is float) and is_finite(value) and value == int(value) and value >= minimum and value <= maximum


static func _chord_diagrams(value: Variant) -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	if not value is Array: return result
	for shape: Variant in value:
		if not shape is Dictionary or not shape.get("name") is String or shape.name.strip_edges().is_empty(): continue
		var frets: Variant = shape.get("frets")
		var fingers: Variant = shape.get("fingers")
		if not frets is Array or frets.size() != 6 or not fingers is Array or fingers.size() != 6: continue
		if not _whole_number(shape.get("start_fret"), 1, 36): continue
		if not frets.all(func(f): return _whole_number(f, -1, 36) and (f <= 0 or f >= shape.start_fret)): continue
		if not fingers.all(func(f): return _whole_number(f, 0, 4)): continue
		var unplayed: Variant = shape.get("unplayed", [])
		if not unplayed is Array or not unplayed.all(func(i): return _whole_number(i, 1, 6)): continue
		var barres: Variant = shape.get("barres", [])
		if not barres is Array or not barres.all(func(b): return b is Array and b.size() == 3 \
				and _whole_number(b[0], int(shape.start_fret), 36) and _whole_number(b[1], 1, 6) and _whole_number(b[2], 1, int(b[1]))): continue
		result.append(shape)
	return result


static func _label_translations(value: Variant) -> Dictionary:
	var result := {}
	if not value is Dictionary: return result
	for id: String in value:
		var labels: Variant = value[id]
		if id.is_empty() or not labels is Dictionary: continue
		var names := {}
		for language: String in labels:
			var label: Variant = labels[language]
			if not label is String: continue
			var tag := _locale_tag(language)
			var name: String = label.strip_edges()
			if not tag.is_empty() and not name.is_empty(): names[tag] = name
		if not names.is_empty(): result[id] = names
	return result


static func _read_metadata(path: String) -> Dictionary:
	var json := JSON.new()
	if json.parse(FileAccess.get_file_as_string(path)) != OK or not json.data is Dictionary:
		push_warning("Ignoring invalid song metadata: " + path)
		return {}
	var data: Dictionary = json.data
	# A legacy empty introduction explicitly clears source prose. Blank
	# translated entries are missing values and participate in fallback.
	var info := _metadata_text(data, true)
	var record_ids: Variant = data.get("musicxml_track_records")
	if record_ids is Dictionary:
		var ids := {}
		var valid := RegEx.create_from_string("^(gp-track-[0-9]+|xml-track:[0-9a-f]{64})$")
		for part: String in record_ids:
			if record_ids[part] is String and valid.search(record_ids[part]): ids[part] = record_ids[part]
		if not ids.is_empty(): info["musicxml_track_records"] = ids
	var translations := _metadata_translations(data.get("translations"))
	if not translations.is_empty(): info["translations"] = translations
	for key: String in ["track_translations", "notation_translations"]:
		var labels := _label_translations(data.get(key))
		if not labels.is_empty(): info[key] = labels
	var locations: Variant = data.get("notation_occurrences")
	if locations is Dictionary:
		var tracks := {}
		for id: String in locations:
			var labels := _label_translations(locations[id])
			if not labels.is_empty(): tracks[id] = labels
		if not tracks.is_empty(): info["notation_occurrences"] = tracks
	if data.has("chord_diagrams"):
		var diagrams := _chord_diagrams(data.chord_diagrams)
		if not diagrams.is_empty(): info["chord_diagrams"] = diagrams
	var notation: Variant = data.get("default_notation")
	if notation is String and notation in NOTATION_MODES:
		info["default_notation"] = notation
	var slide_tracks: Variant = data.get("continuous_shift_slide_tracks")
	if slide_tracks is Array and slide_tracks.all(func(id: Variant) -> bool: return id is String and not id.is_empty()):
		info["continuous_shift_slide_tracks"] = slide_tracks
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
	for field in TEXT_FIELDS + ["cover", "default_notation", "continuous_shift_slide_tracks"] + SCORE_INFO_FIELDS:
		if data.has(field) and not info.has(field): invalid.append(field)
	if not invalid.is_empty(): push_warning("Ignoring invalid fields in %s: %s" % [path, ", ".join(invalid)])
	return info


static func score_paths(path: String, depth := 0) -> Array[String]:
	var result: Array[String] = []
	if depth > 16 or FileAccess.file_exists(path.path_join(IMPORT_PENDING)): return result
	var directory := DirAccess.open(path)
	if directory == null: return result
	for folder in directory.get_directories():
		if not folder.begins_with("."): result.append_array(score_paths(path.path_join(folder), depth + 1))
	for filename in directory.get_files():
		if _is_score(path.path_join(filename)):
			result.append(path.path_join(filename))
	if depth == 0: result.sort_custom(func(a: String, b: String) -> bool: return a.naturalnocasecmp_to(b) < 0)
	return result


static func can_read_small_catalog(path: String) -> bool:
	# Preserve an immediate response for a few local scores. A deep or large
	# tree is discovered entirely off the main thread.
	var folders := PackedStringArray([path])
	var remaining := 256
	var deadline := Time.get_ticks_usec() + 6000
	while not folders.is_empty():
		var folder := folders[-1]
		folders.remove_at(folders.size() - 1)
		var directory := DirAccess.open(folder)
		if directory == null or directory.list_dir_begin() != OK: continue
		var name := directory.get_next()
		while not name.is_empty():
			remaining -= 1
			if remaining == 0 or Time.get_ticks_usec() > deadline: return false
			if not name.begins_with(".") and directory.current_is_dir(): folders.append(folder.path_join(name))
			name = directory.get_next()
	return true


static func list_entries(root: String, collection := "") -> Array[Dictionary]:
	if not collection.is_empty(): return collection_entries(collection, score_paths(collection))
	var entries: Array[Dictionary] = []
	var directory := DirAccess.open(root)
	if directory == null: return entries
	for folder in directory.get_directories():
		if folder.begins_with("."): continue
		var path := root.path_join(folder)
		var files := score_paths(path)
		if files.is_empty(): continue
		if files.size() == 1 and files[0].get_base_dir() == path and _is_single_score_bundle(path):
			var score: String = files[0]
			entries.append({"kind": "song", "path": score, "title": score.get_file().get_basename()})
		else:
			entries.append({"kind": "collection", "path": path, "title": folder, "files": files,
				"metadata": collection_metadata(path)})
	for filename in directory.get_files():
		if _is_score(root.path_join(filename)):
			entries.append({"kind": "song", "path": root.path_join(filename), "title": filename.get_basename()})
	_sort_catalog_entries(entries, root)
	return entries


static func _sort_catalog_entries(entries: Array[Dictionary], root: String) -> void:
	var bundled_root := GuguGrooveIdentity.project_path(root).trim_suffix("/") == "res://songs"
	entries.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		if a.kind != b.kind: return a.kind == "collection"
		if bundled_root and a.kind == "collection":
			var a_order: int = BUNDLED_COLLECTION_ORDER.get(a.title, BUNDLED_COLLECTION_ORDER.size())
			var b_order: int = BUNDLED_COLLECTION_ORDER.get(b.title, BUNDLED_COLLECTION_ORDER.size())
			if a_order != b_order: return a_order < b_order
		return str(a.title).naturalnocasecmp_to(str(b.title)) < 0)


## Discover candidate scores and their change stamp without walking the tree twice.
static func catalog_snapshot(root: String, previous_stamp: String, force: bool, locale: String, scan: CatalogScan,
		publish_entries := Callable()) -> Dictionary:
	var scores: Array[String] = []
	var signatures := PackedStringArray()
	_catalog_scan_folder(root, "", scores, signatures, scan, 0)
	if scan.canceled(): return {"canceled": true, "force": force}
	signatures.sort()
	var stamp := "|".join(signatures).sha256_text()
	var result := {"folder": root, "stamp": stamp, "force": force}
	if not force and stamp == previous_stamp: return result
	var collections := {}
	var entries: Array[Dictionary] = []
	for score: String in scores:
		if not _is_score(root.path_join(score)): continue
		var path := root.path_join(score)
		if not score.contains("/"):
			entries.append({"kind": "song", "path": path, "title": score.get_basename()})
			continue
		var folder := root.path_join(score.get_slice("/", 0))
		if not collections.has(folder):
			var group: Array[String] = []
			collections[folder] = group
		collections[folder].append(path)
	for folder: String in collections:
		var files: Array[String] = collections[folder]
		files.sort_custom(func(a: String, b: String) -> bool: return a.naturalnocasecmp_to(b) < 0)
		if files.size() == 1 and files[0].get_base_dir() == folder and _is_single_score_bundle(folder):
			entries.append({"kind": "song", "path": files[0], "title": files[0].get_file().get_basename()})
		else:
			entries.append({"kind": "collection", "path": folder, "title": folder.get_file(), "files": files,
				"metadata": collection_metadata(folder)})
	if scan.canceled(): return {"canceled": true, "force": force}
	_sort_catalog_entries(entries, root)
	result["entries"] = entries
	# Captions enrich the index in the background. Browsing can use filenames immediately.
	if publish_entries.is_valid(): publish_entries.call(entries)
	result.merge(catalog_captions(entries, locale, scan))
	return {"canceled": true, "force": force} if scan.canceled() else result


static func _catalog_scan_folder(root: String, relative: String, scores: Array[String], signatures: PackedStringArray, scan: CatalogScan, depth: int) -> void:
	if depth > 16 or scan.canceled(): return
	var path := root.path_join(relative) if not relative.is_empty() else root
	var directory := DirAccess.open(path)
	if directory == null or directory.list_dir_begin() != OK: return
	var folders := PackedStringArray()
	var files := PackedStringArray()
	var name := directory.get_next()
	while not name.is_empty():
		if scan.canceled(): return
		if name == IMPORT_PENDING: return
		if directory.current_is_dir():
			if not name.begins_with("."): folders.append(name)
		elif name.get_extension().to_lower() in FINGERPRINT_EXTENSIONS:
			files.append(name)
		name = directory.get_next()
	for file: String in files:
		if scan.canceled(): return
		var local := relative.path_join(file) if not relative.is_empty() else file
		var full := root.path_join(local)
		var extension := file.get_extension().to_lower()
		if extension in SCORE_EXTENSIONS: scores.append(local)
		var content_fingerprint := file in ["song.json", "collection.json"] or file.to_lower().ends_with(".backing.json") \
			or (extension == "json" and file.get_basename().get_extension().to_lower() in SCORE_EXTENSIONS)
		var signature := FileAccess.get_sha256(full) if content_fingerprint else str(FileAccess.get_modified_time(full))
		signatures.append(local + "\n" + signature)
	for folder: String in folders:
		if scan.canceled(): break
		var child := relative.path_join(folder) if not relative.is_empty() else folder
		_catalog_scan_folder(root, child, scores, signatures, scan, depth + 1)


static func collection_metadata(folder: String) -> Dictionary:
	var path := folder.path_join("collection.json")
	if not FileAccess.file_exists(path): return {}
	var data: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	if not data is Dictionary: return {}
	var metadata := _metadata_text(data, false, ["title"])
	var translations := _metadata_translations(data.get("translations"), ["title"])
	if not translations.is_empty(): metadata["translations"] = translations
	return metadata


static func _is_single_score_bundle(folder: String) -> bool:
	var path := folder.path_join("song.json")
	if not FileAccess.file_exists(path): return false
	var json := JSON.new()
	if json.parse(FileAccess.get_file_as_string(path)) != OK or not json.data is Dictionary: return false
	var bundled: Variant = json.data.get(SINGLE_SCORE_BUNDLE)
	return bundled is bool and bundled


static func collection_entries(collection: String, paths: Array[String]) -> Array[Dictionary]:
	var entries: Array[Dictionary] = []
	var book_collection := GuguGrooveIdentity.project_path(collection) == CollectionCatalog.COLLECTION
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


## The catalog worker reads captions without preparing notes, images or stems.
static func catalog_captions(entries: Array[Dictionary], locale := "", scan: CatalogScan = null) -> Dictionary:
	var captions := {}
	var titles := {}
	var gpx_paths: Array[String] = []
	var single_folders := {}
	var collection_lists := {}
	for entry: Dictionary in entries:
		var paths: Array = entry.files if entry.kind == "collection" else [str(entry.path)]
		if entry.kind == "collection": collection_lists[entry.path] = collection_entries(entry.path, entry.files)
		for path: String in paths:
			var folder := path.get_base_dir()
			single_folders[folder] = not single_folders.has(folder)
	for entry: Dictionary in entries:
		var paths: Array = entry.files if entry.kind == "collection" else [str(entry.path)]
		for path: String in paths:
			if scan != null and scan.canceled(): return {}
			var sidecar := path + ".json"
			if not FileAccess.file_exists(sidecar) and single_folders[path.get_base_dir()]:
				sidecar = path.get_base_dir().path_join("song.json")
			var metadata := {}
			if FileAccess.file_exists(sidecar):
				var data: Variant = JSON.parse_string(FileAccess.get_file_as_string(sidecar))
				if data is Dictionary:
					metadata = _metadata_text(data, false, ["title", "author"])
					var translations := _metadata_translations(data.get("translations"), ["title", "author"])
					if not translations.is_empty(): metadata["translations"] = translations
			var book := CollectionCatalog.score(path)
			if book.has("numbered_title"): metadata["title"] = book.numbered_title
			var title := path.get_file().get_basename()
			if not metadata.has("title"):
				var source_title := _catalog_source_title(path)
				if not source_title.is_empty(): title = source_title
				elif path.get_extension().to_lower() == "gpx": gpx_paths.append(path)
			captions[path] = {"path": path, "title": title, "metadata": metadata}
			var localized := _translated_fields(metadata.get("translations", {}), locale)
			titles[path] = str(localized.get("title", metadata.get("title", title))).to_lower()
	for start in range(0, gpx_paths.size(), 128):
		if scan != null and scan.canceled(): return {}
		var batch := gpx_paths.slice(start, start + 128)
		var source_titles := _gpx_catalog_titles(batch)
		for index in source_titles.size():
			if source_titles[index].is_empty(): continue
			var path: String = batch[index]
			var song: Dictionary = captions[path]
			song.title = source_titles[index]
			titles[path] = str(_translated_fields(song.metadata.get("translations", {}), locale).get("title", song.title)).to_lower()
	return {"captions": captions, "collections": collection_lists, "titles": titles, "locale": locale}


static func _gpx_catalog_titles(paths: Array[String]) -> Array[String]:
	var node := ImportRuntime.find_node()
	if node.is_empty(): return []
	var temp := OS.get_temp_dir().path_join("gugu-catalog-gpx-%d-%d.json" % [OS.get_process_id(), Time.get_ticks_usec()])
	var request := FileAccess.open(temp, FileAccess.WRITE)
	if request == null: return []
	request.store_string(JSON.stringify(paths.map(func(path: String) -> String: return ProjectSettings.globalize_path(path))))
	request.close()
	var script := GuguGrooveIdentity.file_path("res://tools/guitar_pro/catalog_titles.mjs")
	var output: Array = []
	var status := OS.execute(node, PackedStringArray([script, temp]), output, true)
	DirAccess.remove_absolute(temp)
	if status != 0 or output.is_empty(): return []
	var fragments: Variant = JSON.parse_string(str(output[0]))
	if not fragments is Array or fragments.size() != paths.size(): return []
	var result: Array[String] = []
	for fragment: Variant in fragments:
		var parser := XMLParser.new()
		result.append(_xml_catalog_title(parser, true) if fragment is String and not fragment.is_empty() \
			and parser.open_buffer(fragment.to_utf8_buffer()) == OK else "")
	return result


static func _catalog_source_title(path: String) -> String:
	var extension := path.get_extension().to_lower()
	if extension in ["mid", "midi"]: return Midi.catalog_title(path)
	if extension in ["xml", "musicxml"]:
		var parser := XMLParser.new()
		if parser.open(path) == OK: return _xml_catalog_title(parser, false)
	if extension in ["gp", "mxl"]:
		var content := _read_catalog_archive(path, extension)
		var parser := XMLParser.new()
		if not content.is_empty() and parser.open_buffer(content) == OK:
			return _xml_catalog_title(parser, extension == "gp")
	if extension in ["gp3", "gp4", "gp5"]:
		var file := FileAccess.open(path, FileAccess.READ)
		if file != null and file.get_length() >= 36:
			var header := file.get_buffer(31)
			if header.slice(1, 20).get_string_from_ascii() == "FICHIER GUITAR PRO ":
				file.get_32()
				var length := file.get_8()
				if length <= file.get_length() - file.get_position():
					return file.get_buffer(length).get_string_from_utf8().strip_edges()
	return ""


static func _read_catalog_archive(path: String, extension: String) -> PackedByteArray:
	if extension == "mxl":
		var input := FileAccess.open(path, FileAccess.READ)
		if input == null or input.get_length() > MusicXMLWriter.MAX_SOURCE_BYTES: return []
		return MusicXMLWriter._read_archive_score(path, input.get_buffer(input.get_length()))
	var sizes := GuitarProWriter._zip_entry_sizes(path)
	if sizes.is_empty(): return []
	var zip := ZIPReader.new()
	if zip.open(path) != OK: return []
	var members := zip.get_files()
	var index := members.find(GuitarProWriter.GPIF)
	if index < 0 or members.size() != sizes.size() or members.rfind(GuitarProWriter.GPIF) != index: return []
	var data := zip.read_file(GuitarProWriter.GPIF, true)
	return data if data.size() == sizes[index] else PackedByteArray()


static func _xml_catalog_title(parser: XMLParser, gpif: bool) -> String:
	var title := ""
	var reading_title := false
	while parser.read() == OK:
		var type := parser.get_node_type()
		if type == XMLParser.NODE_ELEMENT:
			var name := parser.get_node_name().get_slice(":", parser.get_node_name().get_slice_count(":") - 1)
			if name in ["part", "measure", "MasterTrack"]: break
			reading_title = name == "Title" if gpif else name in ["movement-title", "work-title"]
			if reading_title and parser.is_empty(): reading_title = false
		elif reading_title and type in [XMLParser.NODE_TEXT, XMLParser.NODE_CDATA]:
			title = (parser.get_node_data() if type == XMLParser.NODE_TEXT else parser.get_node_name()).strip_edges()
			if gpif: return title
		elif type == XMLParser.NODE_ELEMENT_END: reading_title = false
	return title


static func fingerprint(path: String, depth := 0) -> String:
	if depth > 16 or FileAccess.file_exists(path.path_join(IMPORT_PENDING)): return ""
	var directory := DirAccess.open(path)
	if directory == null: return ""
	var parts: PackedStringArray = []
	for folder in directory.get_directories():
		if not folder.begins_with("."): parts.append(folder + fingerprint(path.path_join(folder), depth + 1))
	for filename in directory.get_files():
		var filepath := path.path_join(filename)
		var extension := filename.get_extension().to_lower()
		if filename in ["song.json", "collection.json"] or filename.to_lower().ends_with(".backing.json") \
				or (extension == "json" and filename.get_basename().get_extension().to_lower() in SCORE_EXTENSIONS):
			# Metadata and alignment controls can be edited twice in one timestamp.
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
	if FileAccess.file_exists(path.path_join(IMPORT_PENDING)): return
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
