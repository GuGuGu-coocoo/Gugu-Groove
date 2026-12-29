extends RefCounted
## Match drawn noteheads to unambiguous source occurrences for direct editing.

const GuitarPro := preload("res://scripts/guitar_pro_chart.gd")
const ChartLibrary := preload("res://scripts/chart_library.gd")


static func preview_written_revision(path: String, writer: GDScript, source: Dictionary, track_id: String) -> Dictionary:
	if DirAccess.make_dir_recursive_absolute(path.get_base_dir()) != OK: return {}
	var document: Dictionary = writer.write_audition_copy(source, path)
	if document.is_empty(): return {}
	var song := ChartLibrary.load_song(path)
	var projection := {}
	for track: Dictionary in song.get("tracks", []):
		if track.get("id") != track_id: continue
		projection = revision_projection(song, track, document)
		break
	# Pitch-only operations keep a compact undo delta. Use the already
	# decoded revision for the inspector too, so a severed link disappears
	# from both the paper and the technique menu before the user saves.
	if not projection.is_empty() and (not source.get("_changes", {}).is_empty() or not source.get("_rhythm_changes", {}).is_empty()):
		projection["written"] = document
	DirAccess.remove_absolute(path)
	return projection


static func revision_projection(song: Dictionary, track: Dictionary, document: Dictionary) -> Dictionary:
	if not song.get("ok", false) or track.is_empty() or not document.get("ok", false): return {}
	var format := str(song.get("format", ""))
	if format not in ["guitar_pro", "musicxml"]: return {}
	var path := ProjectSettings.globalize_path(str(song.get("path", ""))).simplify_path()
	if path.is_empty() or path != str(document.get("path", "")).simplify_path(): return {}
	var source_hash := FileAccess.get_sha256(path)
	if source_hash.is_empty(): return {}
	var part_id := str(track.get("id", ""))
	if format == "musicxml":
		var parts: PackedStringArray = document.get("parts", PackedStringArray())
		var index := int(track.get("source_track_index", -1))
		part_id = str(track.get("editor_source_part_id", ""))
		if part_id.is_empty() and index >= 0 and index < parts.size(): part_id = parts[index]
		if not parts.has(part_id): return {}
	if part_id.is_empty(): return {}
	var notated := ChartLibrary.load_track_score(song, track)
	if notated.get("score_bars", []).is_empty(): return {}
	var rows: Array = document.get("notes", []).filter(func(note: Dictionary) -> bool:
		return note.get("part_id", "") == part_id)
	return {"track": notated, "mapping": match_notes(song, notated, rows, source_hash)}


static func match_notes(song: Dictionary, track: Dictionary, rows: Array, source_hash: String) -> Dictionary:
	var matched := {"heads": {}, "rows": {}, "beats": {}, "written_beats": {}}
	if rows.is_empty() or source_hash.is_empty(): return matched
	var musicxml: bool = song.get("format", "") == "musicxml"
	var gp_notes: Array = []
	if musicxml:
		if song.get("source_sha256", "") != source_hash: return matched
	else:
		var cache: String = song.get("cache_directory", "")
		var path := ProjectSettings.globalize_path(str(song.get("path", "")))
		if cache.is_empty() or path.is_empty() or FileAccess.get_sha256(path) != source_hash: return matched
		if GuitarPro._manifest_path(path, cache.get_base_dir()).get_base_dir() != cache: return matched
		gp_notes = GuitarPro.load_track_chart(song, track).get("notes", [])
	var rows_by_identity := {}
	var played: Array = track.get("notes", []) if musicxml else gp_notes
	for index in rows.size():
		var row: Dictionary = rows[index]
		var identity: Variant = int(row.get("paper_ordinal", -1)) if musicxml else _gp_identity(
			row.get("paper_address", Vector4i(-1, -1, -1, -1)), int(row.get("paper_string", -1)),
			int(row.get("_fret", -1)), int(row.get("_original_midi", -1)))
		rows_by_identity[identity] = -1 if rows_by_identity.has(identity) else index
	var bars: Array = track.get("score_bars", [])
	var written_start := 0.0
	for bar_index in bars.size():
		var bar: Dictionary = bars[bar_index]
		written_start = float(bar.get("beat", written_start))
		for event: Dictionary in bar.events:
			for note: Dictionary in event.notes:
				var head := int(note.get("note_index", -1))
				if head < 0: continue
				var identity: Variant = int(note.get("editor_source_ordinal", -1)) if musicxml else _gp_paper_identity(head, bar_index, gp_notes)
				if (musicxml and int(identity) < 0) or (not musicxml and String(identity).is_empty()): continue
				var row := int(rows_by_identity.get(identity, -1))
				if row < 0: continue
				var prior := int(matched.rows.get(row, head))
				if prior != head:
					# A generated or repeated drawing of the same source cannot select it.
					matched.heads.erase(prior)
					matched.rows[row] = -1
					matched.beats.erase(row)
					matched.written_beats.erase(row)
				else:
					matched.heads[head] = row
					matched.rows[row] = head
					matched.written_beats[row] = written_start + float(event.beat)
					if head < played.size() and played[head].has("beat"):
						matched.beats[row] = float(played[head].beat)
		written_start += float(bar.length_beats)
	return matched


static func _gp_paper_identity(head: int, bar: int, notes: Array) -> String:
	if head >= notes.size(): return ""
	var source: Dictionary = notes[head]
	if int(source.get("source_bar_index", -1)) != bar or not str(source.get("source_head_id", "")).is_empty(): return ""
	var address := Vector4i(bar, int(source.get("staff_id", -1)), int(source.get("source_voice_index", -1)), int(source.get("source_beat_index", -1)))
	return _gp_identity(address, int(source.get("string", -1)), int(source.get("fret", -1)), int(source.get("midi", -1)))


static func _gp_identity(address: Vector4i, string: int, fret: int, midi: int) -> String:
	if address.x < 0 or address.y < 0 or address.z < 0 or address.w < 0 or string < 0 or fret < 0 or midi < 0: return ""
	return "%d/%d/%d/%d/%d/%d/%d" % [address.x, address.y, address.z, address.w, string, fret, midi]
