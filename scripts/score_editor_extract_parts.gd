extends RefCounted
## Extracts complete MusicXML parts by removing whole sibling elements.
## Kept notation, namespaces, credits and measure contents retain their source bytes.

const XML := preload("res://scripts/score_editor_musicxml.gd")
const Revision := preload("res://scripts/score_editor_musicxml_revision.gd")
const Backing := preload("res://scripts/external_backing.gd")
const INVALID := "editor.parts.invalid"


static func open_score(path: String, working_xml: Variant = null) -> Dictionary:
	var absolute := ProjectSettings.globalize_path(path)
	match path.get_extension().to_lower():
		"xml", "musicxml":
			return from_xml(XML._read_bytes(absolute) if working_xml == null else working_xml)
		"mxl":
			var archive := XML._read_mxl(absolute, XML._read_bytes(absolute))
			if archive.is_empty(): return {}
			var score := from_xml(archive.files[archive.root] if working_xml == null else working_xml)
			if not score.is_empty(): score.archive = archive
			return score
	return {}


static func from_xml(source: PackedByteArray) -> Dictionary:
	if source.is_empty(): return {}
	var bytes: PackedByteArray = Revision.split(source).xml
	var parser := XMLParser.new()
	if parser.open_buffer(bytes) != OK: return {}
	var stack: Array[String] = []
	var names := {}
	var name_fields := {}
	var bodies := {}
	var spans: Array[Dictionary] = []
	var groups := {}
	var active := {}
	var has_list := false
	var ended := false
	var result := parser.read()
	while result == OK:
		var type := parser.get_node_type()
		var offset := parser.get_node_offset()
		if type == XMLParser.NODE_ELEMENT:
			var name := parser.get_node_name().get_slice(":", parser.get_node_name().count(":"))
			if stack.is_empty():
				if ended or name != "score-partwise": return {}
			if stack == ["score-partwise"] and name == "part-list":
				if has_list: return {}
				has_list = true
			var definition := stack == ["score-partwise", "part-list"] and name == "score-part"
			var body := stack == ["score-partwise"] and name == "part"
			var grouping := stack == ["score-partwise", "part-list"] and name == "part-group"
			if definition or body:
				var id := parser.get_named_attribute_value_safe("id")
				if id.is_empty() or (names.has(id) if definition else bodies.has(id)): return {}
				active = {"level": stack.size(), "from": offset, "parts": [id]}
				if definition:
					names[id] = ""
					for group: Dictionary in groups.values(): group.parts.append(id)
				else: bodies[id] = true
			elif grouping:
				var number := parser.get_named_attribute_value_safe("number")
				if number.is_empty(): number = "1"
				var kind := parser.get_named_attribute_value_safe("type")
				var members: Array
				if kind == "start" and not groups.has(number):
					members = []
					groups[number] = {"parts": members}
				elif kind == "stop" and groups.has(number):
					members = groups[number].parts
					groups.erase(number)
				else: return {}
				active = {"level": stack.size(), "from": offset, "parts": members}
			elif name == "part-name" and stack == ["score-partwise", "part-list", "score-part"]:
				var end := XML._tag_end(bytes, offset)
				var field := {"from": end, "to": end}
				if parser.is_empty():
					field.from = end - 2
					field["empty_tag"] = parser.get_node_name()
				name_fields[active.parts[0]] = field
			if parser.is_empty():
				if active.get("from", -1) == offset:
					active.to = XML._tag_end(bytes, offset)
					spans.append(active)
					active = {}
			else: stack.append(name)
		elif type == XMLParser.NODE_ELEMENT_END:
			var name := parser.get_node_name().get_slice(":", parser.get_node_name().count(":"))
			if stack.is_empty() or stack.pop_back() != name: return {}
			if name == "part-name" and stack == ["score-partwise", "part-list", "score-part"]:
				name_fields[active.parts[0]].to = offset
			if stack.size() == int(active.get("level", -1)):
				active.to = XML._tag_end(bytes, offset)
				spans.append(active)
				active = {}
			if stack.is_empty(): ended = true
		elif type in [XMLParser.NODE_TEXT, XMLParser.NODE_CDATA] and stack == ["score-partwise", "part-list", "score-part", "part-name"]:
			names[active.parts[0]] += parser.get_node_data()
		elif type == XMLParser.NODE_UNKNOWN and bytes.slice(offset, offset + 9).get_string_from_ascii().to_upper() == "<!DOCTYPE":
			if XML._has_internal_subset(bytes, offset): return {}
		result = parser.read()
	if result != ERR_FILE_EOF or not ended or not stack.is_empty() or not groups.is_empty() or names.is_empty() or bodies.size() != names.size(): return {}
	for id: String in names:
		if not bodies.has(id): return {}
		names[id] = str(names[id]).strip_edges()
	return {"bytes": bytes, "spans": spans, "names": names, "name_fields": name_fields}


static func edit_part(document: Dictionary, id: String, name: String, remove: bool) -> Dictionary:
	var written := XML._working_xml(document)
	if not written.ok: return written
	var parts := from_xml(written.xml)
	if parts.is_empty() or not parts.names.has(id): return XML._failure(INVALID)
	var retained: Array = parts.names.keys()
	var bytes: PackedByteArray
	if remove:
		retained.erase(id)
		if retained.is_empty(): return XML._failure(INVALID)
		bytes = _retain_parts(parts, retained)
	else:
		name = name.strip_edges()
		if name.is_empty() or not parts.name_fields.has(id): return XML._failure(INVALID)
		var field: Dictionary = parts.name_fields[id].duplicate()
		field.text = name.xml_escape()
		if field.has("empty_tag"): field.text = ">%s</%s>" % [field.text, field.empty_tag]
		bytes = XML._patched_xml(written.xml, [field])
	var parsed := XML._parse_score(bytes)
	if not parsed.get("ok", false) or parsed.parts.size() != retained.size(): return XML._failure(INVALID)
	var revisions := XML._revision_data(document)
	if remove:
		# A short or silent part may carry the only tempo mark, or extend past
		# every other part. Both can change duration independently of note count.
		if not document.has("_before_part_length"):
			document["_before_part_length"] = _written_length(written.xml)
			document["_before_part_tempos"] = written.parsed._playback_tempos
		document["_part_duration_changed"] = not is_equal_approx(float(document._before_part_length), _written_length(bytes)) \
			or document._before_part_tempos != parsed._playback_tempos
		# Source rows are in written order, so each surviving note maps to one
		# new index. A deleted newly inserted note cancels its insertion.
		var indices := {}
		for note: Dictionary in document.notes:
			if note.part_id != id: indices[note.index] = indices.size()
			elif not revisions.inserts.has(note.index): revisions.deleted += 1
		if indices.size() != parsed.notes.size(): return XML._failure(INVALID)
		for key: String in ["pitches", "rhythms", "bindings", "inserts", "moves", "techniques"]:
			var remapped := {}
			for old_index: int in revisions[key]:
				if indices.has(old_index): remapped[indices[old_index]] = revisions[key][old_index]
			revisions[key] = remapped
		document["_revision_deleted"] = revisions.deleted
		for key: String in ["rhythms", "inserts", "moves", "techniques"]: document["_revision_" + key] = revisions[key]
	elif parsed.part_names.get(id) != name:
		return XML._failure(INVALID)
	document["_revision_bindings"] = revisions.bindings
	document["_track_list_edited"] = true
	XML._accept_working_xml(document, bytes, parsed, revisions.pitches)
	return {"ok": true}


static func _written_length(bytes: PackedByteArray) -> float:
	var reader := XML.Rhythm.new(bytes)
	reader.scan()
	var length := 0.0
	for measure: Dictionary in reader._measures: length = maxf(length, float(measure.end_beat))
	return length


static func _retain_parts(document: Dictionary, selected: Array) -> PackedByteArray:
	var removals: Array[Dictionary] = []
	for span: Dictionary in document.spans:
		if span.parts.any(func(id: String) -> bool: return selected.has(id)): continue
		removals.append({"from": span.from, "to": span.to, "text": ""})
	return XML._patched_xml(document.bytes, removals)


## Translation dictionaries use importer track indices. Preserve each label's
## underlying part identity when structural edits shift those indices.
static func remap_track_metadata(metadata: Dictionary, original_ids: Variant, current_ids: Variant) -> Dictionary:
	var result := metadata.duplicate()
	for field: String in ["track_translations", "notation_occurrences"]:
		if not metadata.get(field) is Dictionary: continue
		var values: Dictionary = metadata[field].duplicate()
		for i in original_ids.size(): values.erase("gp-track-%d" % i)
		for i in current_ids.size():
			var old_index: int = original_ids.find(current_ids[i])
			var old_key := "gp-track-%d" % old_index
			if old_index >= 0 and metadata[field].has(old_key): values["gp-track-%d" % i] = metadata[field][old_key]
		result[field] = values
	return result


static func working_metadata(document: Dictionary, disk: Dictionary) -> Dictionary:
	var staged: Dictionary = document.get("_working_metadata", {})
	var result := remap_track_metadata(staged.get("data", disk), staged.get("parts", document._original_parts), document.parts)
	if document.parts == document._original_parts: return result
	# The importer numbers tracks by their current place in part-list. Keep
	# the record key that belonged to the original written part across deletion.
	var record_keys := {}
	var saved_keys: Dictionary = disk.musicxml_track_records if disk.get("musicxml_track_records") is Dictionary else {}
	for id: String in document.parts:
		var old_index: int = document._original_parts.find(id)
		if old_index >= 0: record_keys[id] = saved_keys.get(id, "gp-track-%d" % old_index)
		else:
			if not document.has("_track_source_hash"): document["_track_source_hash"] = Revision.digest(document._input)
			record_keys[id] = "xml-track:" + (str(document._track_source_hash) + "/" + id).sha256_text()
	result["musicxml_track_records"] = record_keys
	return result


static func stage_measure_metadata(document: Dictionary, bar: int, insert: bool) -> Dictionary:
	var snapshot: Dictionary = document.get("_metadata_snapshot", {})
	var path := str(snapshot.get("path", Backing.metadata_path(document.path)))
	if path.is_empty(): path = str(document.path) + ".json"
	var existed := FileAccess.file_exists(path)
	var bytes := FileAccess.get_file_as_bytes(path) if existed else PackedByteArray()
	if not snapshot.is_empty() and (existed != snapshot.exists or bytes != snapshot.bytes):
		return XML._failure("editor.metadata.changed")
	var disk: Variant = JSON.parse_string(bytes.get_string_from_utf8()) if existed else {}
	if not disk is Dictionary: return XML._failure("editor.metadata.read_error")
	var current := working_metadata(document, disk)
	if not current.has("notation_occurrences"): return {"ok": true}
	if not current.notation_occurrences is Dictionary: return XML._failure("editor.metadata.read_error")
	var shifted := XML.shift_measure_occurrences(current, bar, insert)
	if shifted != current:
		if snapshot.is_empty(): document["_metadata_snapshot"] = {"path": path, "exists": existed, "bytes": bytes}
		document["_working_metadata"] = {"data": shifted, "parts": document.parts.duplicate()}
	return {"ok": true}


static func save_track_changes(document: Dictionary, history_id: String, confirm: bool) -> Dictionary:
	var snapshot: Dictionary = document.get("_metadata_snapshot", {})
	if snapshot.is_empty() and document.parts == document._original_parts:
		return XML.save(document, history_id, confirm)
	var path := str(snapshot.get("path", Backing.metadata_path(document.path)))
	if path.is_empty(): path = str(document.path) + ".json"
	var existed := FileAccess.file_exists(path)
	var previous := FileAccess.get_file_as_bytes(path) if existed else PackedByteArray()
	if not snapshot.is_empty() and (existed != snapshot.exists or previous != snapshot.bytes):
		return XML._failure("editor.metadata.changed")
	var metadata: Variant = JSON.parse_string(previous.get_string_from_utf8()) if existed else {}
	if not metadata is Dictionary: return XML._failure("editor.metadata.read_error")
	var mapped := working_metadata(document, metadata)
	if mapped == metadata: return XML.save(document, history_id, confirm)
	var updated := (JSON.stringify(mapped, "\t", false) + "\n").to_utf8_buffer()
	var temporary := path + ".%d.tmp" % Time.get_ticks_usec()
	var error := XML._write_bytes(temporary, updated)
	if error == OK and existed == FileAccess.file_exists(path) and (not existed or FileAccess.get_file_as_bytes(path) == previous):
		error = DirAccess.rename_absolute(temporary, path)
	else: error = ERR_CANT_CREATE
	if error != OK:
		if FileAccess.file_exists(temporary): DirAccess.remove_absolute(temporary)
		return XML._failure("editor.metadata.write_error")
	var result := XML.save(document, history_id, confirm)
	if not result.ok and FileAccess.get_file_as_bytes(path) == updated:
		if not existed:
			DirAccess.remove_absolute(path)
			return result
		if XML._write_bytes(temporary, previous) != OK or DirAccess.rename_absolute(temporary, path) != OK:
			return XML._failure("editor.metadata.write_error")
	return result


static func save(document: Dictionary, selected: Array[String], path: String) -> String:
	if document.is_empty() or selected.is_empty(): return INVALID
	for id: String in selected:
		if not document.names.has(id): return INVALID
	var target := ProjectSettings.globalize_path(path)
	var directory := DirAccess.open(target.get_base_dir())
	var archive: Dictionary = document.get("archive", {})
	var extension := "musicxml" if archive.is_empty() else "mxl"
	if directory == null or target.get_extension().to_lower() != extension: return "score_editor.draft_write_failed"
	if FileAccess.file_exists(target) or directory.is_link(target.get_file()) or directory.dir_exists(target.get_file()): return "library.file_exists"
	var bytes := _retain_parts(document, selected)
	var stage := target.get_base_dir().path_join(".parts-%d-%d.tmp" % [OS.get_process_id(), Time.get_ticks_usec()])
	var error := XML._write_bytes(stage, bytes) if archive.is_empty() else XML._write_mxl(stage, archive, bytes)
	if error == OK and not archive.is_empty():
		var written := XML._read_mxl(stage, XML._read_bytes(stage))
		if written.is_empty() or written.files[written.root] != bytes: error = ERR_FILE_CORRUPT
	if error == OK:
		if FileAccess.file_exists(target) or directory.is_link(target.get_file()) or directory.dir_exists(target.get_file()): error = ERR_ALREADY_EXISTS
		else: error = DirAccess.rename_absolute(stage, target)
	if FileAccess.file_exists(stage): DirAccess.remove_absolute(stage)
	if error == ERR_ALREADY_EXISTS: return "library.file_exists"
	return "" if error == OK else "score_editor.draft_write_failed"
