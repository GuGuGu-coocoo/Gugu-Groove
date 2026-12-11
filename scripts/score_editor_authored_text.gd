extends RefCounted
## Projects the current manuscript and its unsaved translations onto the same paper used by the game.

const Library := preload("res://scripts/chart_library.gd")
const Locale := preload("res://scripts/ui_locale.gd")


## Never replace an unrecognized translation container with empty data on save.
static func can_edit_labels(raw: Dictionary) -> bool:
	if not raw.get("translations", {}) is Dictionary: return false
	for field: String in ["track_translations", "notation_translations", "notation_occurrences"]:
		var groups: Variant = raw.get(field, {})
		if not groups is Dictionary: return false
		for labels: Variant in groups.values():
			if not labels is Dictionary: return false
			if field == "notation_occurrences":
				for values: Variant in labels.values():
					if not values is Dictionary: return false
	if raw.get("chord_diagrams") is Array:
		for shape: Variant in raw.chord_diagrams:
			if not shape is Dictionary: continue
			var translations: Variant = shape.get("translations", {})
			if not translations is Dictionary: return false
			for values: Variant in translations.values():
				if not values is Dictionary: return false
	return true


static func targets(track: Dictionary, metadata: Dictionary) -> Array[Dictionary]:
	var entries: Array[Dictionary] = []
	var id := str(track.get("id", ""))
	if not id.is_empty():
		entries.append({"kind": "track", "key": id, "source": str(track.get("name", id))})
	for mark: Dictionary in track.get("score_marks", []):
		var key := Library.notation_key(mark)
		if key.is_empty(): continue
		entries.append({"kind": "mark", "key": key, "id": id, "source": str(mark.text), "mark": mark})
	var diagrams: Variant = metadata.get("chord_diagrams", [])
	if diagrams is Array:
		for index in diagrams.size():
			var shape: Variant = diagrams[index]
			if shape is Dictionary and shape.get("name") is String:
				entries.append({"kind": "diagram", "index": index, "source": shape.name})
	return entries


static func language_key(labels: Dictionary, language: String) -> String:
	if labels.has(language): return language
	for key: String in labels:
		if key.to_lower().replace("-", "_") == language.to_lower().replace("-", "_"): return key
	return language


static func read(metadata: Dictionary, entry: Dictionary, language: String) -> String:
	if language.is_empty(): return entry.source
	var labels: Variant
	match entry.kind:
		"track": labels = metadata.get("track_translations", {}).get(entry.key, {})
		"mark": labels = metadata.get("notation_occurrences", {}).get(entry.id, {}).get(entry.key, {})
		"diagram":
			labels = metadata.chord_diagrams[entry.index].get("translations", {})
			if labels is Dictionary:
				var fields: Variant = labels.get(language_key(labels, language), {})
				if fields is Dictionary: return str(fields.get("name", ""))
			return ""
	if not labels is Dictionary: return ""
	return str(labels.get(language_key(labels, language), ""))


static func placeholder(metadata: Dictionary, entry: Dictionary, language: String) -> String:
	if entry.kind != "mark" or language.is_empty(): return entry.source
	var inherited: Dictionary = entry.mark.get("_source_translations", entry.mark.get("translations", {})).duplicate()
	inherited.merge(metadata.get("notation_translations", {}).get(entry.source, {}), true)
	return Locale.authored_label(inherited, language, entry.source)


static func write(metadata: Dictionary, entry: Dictionary, language: String, text: String) -> void:
	if language.is_empty(): return
	var path: Array
	match entry.kind:
		"track": path = ["track_translations", entry.key]
		"mark": path = ["notation_occurrences", entry.id, entry.key]
		"diagram":
			var shape: Dictionary = metadata.chord_diagrams[entry.index]
			var translations: Dictionary = shape.get("translations", {})
			_set_text(shape, ["translations", language_key(translations, language), "name"], text.strip_edges())
			return
	var labels: Dictionary = metadata
	for key: String in path: labels = labels.get(key, {})
	path.append(language_key(labels, language))
	_set_text(metadata, path, text.strip_edges())


static func _set_text(values: Dictionary, path: Array, text: String) -> void:
	var key: String = path.front()
	if path.size() == 1:
		if text.is_empty(): values.erase(key)
		else: values[key] = text
		return
	var children: Dictionary = values.get(key, {})
	_set_text(children, path.slice(1), text)
	if children.is_empty(): values.erase(key)
	else: values[key] = children


static func preview(source: Dictionary, track: Dictionary, metadata: Dictionary, language: String) -> Dictionary:
	var song := source.duplicate()
	# The live form holds authored JSON (including a cover filename). The info
	# card expects the loaded image and validated diagram models.
	var fields: Dictionary = source.get("metadata", {}).duplicate()
	for key: String in Library.TEXT_FIELDS:
		fields.erase(key)
	fields.merge(Library._metadata_text(metadata, true))
	fields.translations = Library._metadata_translations(metadata.get("translations"))
	fields.chord_diagrams = Library._chord_diagrams(metadata.get("chord_diagrams"))
	if language.is_empty():
		# The default-language proof shows the diagram's authored original.
		fields.chord_diagrams = fields.chord_diagrams.duplicate(true)
		for shape: Dictionary in fields.chord_diagrams:
			shape.erase("translations")
			shape.erase("name_zh_TW")
			shape.erase("name_en")
	song.metadata = fields
	var info := Library.song_info(song, {}, language)
	for field: String in ["title", "subtitle", "album", "artist"]:
		if info.has(field): song[field] = info[field]
	if info.has("author"): song.composer = info.author
	var paper_track := track.duplicate()
	paper_track.erase("name_translations")
	var marks: Array = track.get("score_marks", []).duplicate(true)
	for mark: Dictionary in marks:
		if mark.has("_source_translations"): mark.translations = mark._source_translations.duplicate()
	paper_track.score_marks = marks
	Library.apply_score_labels(paper_track, metadata)
	var original_name := str(track.get("name", ""))
	paper_track["editor_display_name"] = Locale.authored_label(paper_track.get("name_translations", {}), language, original_name) if not language.is_empty() else original_name
	for mark: Dictionary in marks: mark["editor_preview_locale"] = language
	return {"song": song, "track": paper_track, "info": info}
