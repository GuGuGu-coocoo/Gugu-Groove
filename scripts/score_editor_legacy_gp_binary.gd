extends "res://scripts/legacy_gp_record_reader.gd"
## Same-format edits for verified GP3–6 note and measure structures.

const SongMetadata := preload("res://scripts/song_metadata.gd")
const Runtime := preload("res://scripts/node_score_import.gd")
const AudioTimeline := preload("res://scripts/score_audio_timeline.gd")
const SourceTrackMetadata := preload("res://scripts/score_editor_track_metadata.gd")
const XML := preload("res://scripts/score_editor_musicxml.gd")
const TOOL := "res://tools/guitar_pro/edit_legacy_frets.mjs"
const MAX_FRET := 36
const PITCHES := ["C", "C♯", "D", "D♯", "E", "F", "F♯", "G", "G♯", "A", "A♯", "B"]
const UNSUPPORTED := "editor.gp.unsupported"
const PITCH_ERROR := "editor.gp.pitch_error"
const READ_ERROR := "editor.gp.read_error"
const CHANGED := "editor.metadata.changed"
const WRITE_ERROR := "editor.metadata.write_error"
const TEMPO_ERROR := "score_editor.midi_tempo_error"
const RHYTHM_ERROR := "editor.notes.structure_unavailable"


static func open_score(path: String) -> Dictionary:
	if path.get_extension().to_lower() not in EXTENSIONS: return _failure(UNSUPPORTED)
	var absolute := ProjectSettings.globalize_path(path)
	var source := _read_file(absolute, Runtime.MAX_FILE_BYTES)
	if source.is_empty(): return _failure(READ_ERROR)
	var probe := _run_node(PackedStringArray(["inspect", absolute]))
	if not probe.ok: return probe
	var document := _document(absolute, source, probe)
	if not document.ok: return document
	var receipt := _receipt(absolute, probe.hash, document.notes.size(), document._total)
	_stamp_track_keys(document, receipt.get("track_keys", {}))
	document["_track_record_ledger"] = TrackRevision.open(receipt.get("track_ledger", {}), document.notes, {}, 0, document._track_keys)
	TrackRevision.begin(document)
	if not receipt.is_empty(): _apply_receipt(document, receipt)
	return document


static func set_pitch(document: Dictionary, index: int, midi: int) -> Dictionary:
	var note := _note(document, index)
	if note.is_empty() or midi not in range(128): return _failure(PITCH_ERROR)
	var fret := int(note._fret) + midi - int(note._original_midi)
	if fret not in range(MAX_FRET + 1): return _failure(PITCH_ERROR)
	if midi == int(note.midi): return {"ok": true}
	if midi == int(note._original_midi): document._changes.erase(index)
	else: document._changes[index] = [index, fret, midi]
	note.midi = midi
	note.pitch = _pitch_name(midi)
	_refresh_dirty(document)
	return {"ok": true}


static func set_fingering(document: Dictionary, index: int, string_index: int, fret: int, target_midi := -1) -> Dictionary:
	var notes: Array = document.get("notes", [])
	if index not in range(notes.size()) or fret not in range(MAX_FRET + 1): return _failure(PITCH_ERROR)
	var note: Dictionary = notes[index]
	if string_index == int(note.paper_string):
		if target_midi >= 0 and target_midi != int(note._original_midi) + fret - int(note._fret): return _failure(PITCH_ERROR)
		if fret == int(note._fret) + int(note.midi) - int(note._original_midi): return {"ok": true, "note_index": index}
		var pitched := set_pitch(document, index, int(note._original_midi) + fret - int(note._fret))
		if pitched.ok: pitched["note_index"] = index
		return pitched
	if not fingering_options(note, target_midi).has({"string": string_index, "fret": fret}): return _failure(PITCH_ERROR)
	var temporary := _temporary_for(document.path)
	var midi := int(note.midi) if target_midi < 0 else target_midi
	var staged := _compile(document, temporary, [], {"action": "fingering", "index": index, "string": string_index, "fret": fret, "midi": midi})
	if not staged.ok: return staged
	DirAccess.remove_absolute(temporary)
	var changed: Dictionary = _written_changes(document)
	var selected := int(staged._inserted_index)
	if selected not in range(staged.notes.size()): return _failure(PITCH_ERROR)
	if midi != note.midi and not changed.has(_row_identity(note)): changed[_row_identity(note)] = _row_signature(note)
	var remapped := {}
	for movement: Array in staged._fingering_moves:
		var original := _row_identity(notes[int(movement[0])])
		if changed.has(original):
			remapped[_row_identity(staged.notes[int(movement[1])])] = changed[original]
			changed.erase(original)
	for destination: String in remapped:
		if changed.has(destination): return _failure(PITCH_ERROR)
	changed.merge(remapped)
	_trim_history(changed, staged.notes)
	_install_staged(document, staged, record_change(document).duration_changed, changed)
	return {"ok": true, "note_index": selected}


static func fingering_options(note: Dictionary, target_midi := -1) -> Array[Dictionary]:
	var options: Array[Dictionary] = []
	var midi := int(note.midi) if target_midi < 0 else target_midi
	var bases: Array = note.get("_pitch_bases", [])
	if midi != int(note._original_midi) and not bases.is_empty():
		for string_index in bases.size():
			var fret := midi - int(bases[string_index])
			if int(bases[string_index]) >= 0 and fret in range(MAX_FRET + 1):
				options.append({"string": string_index, "fret": fret})
		return options
	var offset := midi - int(note._original_midi)
	for choice: Dictionary in note.get("fingering", []):
		var fret := int(choice.fret) + offset
		if fret in range(MAX_FRET + 1): options.append({"string": int(choice.string), "fret": fret})
	return options


static func set_bpm(document: Dictionary, bpm: float) -> Dictionary:
	if not document.get("tempo_editable", false) or not is_finite(bpm) or bpm < 30.0 or bpm > 999.0:
		return _failure(TEMPO_ERROR)
	document.bpm = float(document._source_bpm) if is_equal_approx(bpm, float(document._source_bpm)) else roundf(bpm)
	_refresh_dirty(document)
	return {"ok": true, "bpm": document.bpm}


static func set_duration(document: Dictionary, index: int, beats: float) -> Dictionary:
	var notes: Array = document.get("notes", [])
	if index not in range(notes.size()): return _failure(RHYTHM_ERROR)
	var selected: Dictionary = notes[index]
	if is_equal_approx(float(selected.duration_beats), beats): return {"ok": true, "index": index}
	var choices: Array = selected.get("duration_values", [])
	if not choices.has(beats): return _failure(RHYTHM_ERROR)
	var first := index
	while first > 0 and _same_attack(notes[first - 1], selected): first -= 1
	var staged: Dictionary = document._rhythm_changes
	if is_equal_approx(float(selected._source_duration), beats): staged.erase(first)
	else: staged[first] = [first, beats]
	var row := first
	while row < notes.size() and _same_attack(notes[row], selected):
		notes[row].duration_beats = beats
		row += 1
	_refresh_dirty(document)
	return {"ok": true, "index": index}


static func guitar_technique_context(document: Dictionary, index: int) -> Dictionary:
	var notes: Array = document.get("notes", [])
	return notes[index].get("_technique", {}) if index in range(notes.size()) else {}


static func set_guitar_techniques(document: Dictionary, index: int, marks: Array) -> Dictionary:
	return _edit_technique(document, index, {"action": "marks", "marks": marks})


static func set_guitar_connection(document: Dictionary, index: int, mark: String) -> Dictionary:
	return _edit_technique(document, index, {"action": "connection", "mark": mark})


static func set_legacy_bend_points(document: Dictionary, index: int, points: Array) -> Dictionary:
	return _edit_technique(document, index, {"action": "curve", "points": points})


static func set_bend_curve(document: Dictionary, index: int, bends: Dictionary) -> Dictionary:
	return _edit_technique(document, index, {"action": "curve", "bends": bends})


static func set_native_harmonic(document: Dictionary, index: int, specification: Dictionary) -> Dictionary:
	return _edit_technique(document, index, {"action": "harmonic", "harmonic": specification})


static func _edit_technique(document: Dictionary, index: int, edit: Dictionary) -> Dictionary:
	if guitar_technique_context(document, index).is_empty(): return _failure("editor.technique.source_unavailable")
	var temporary := _temporary_for(document.path)
	var staged := _compile(document, temporary, [], {"action": "technique", "index": index, "edit": edit})
	if not staged.ok: return staged
	DirAccess.remove_absolute(temporary)
	var changes := _written_changes(document)
	var row: Dictionary = document.notes[index]
	var key := _row_identity(row)
	if not changes.has(key): changes[key] = _row_signature(row)
	if changes[key].size() == 2: changes[key].append(_technique_signature(row))
	_trim_history(changes, staged.notes)
	_install_staged(document, staged, record_change(document).duration_changed, changes)
	return {"ok": true, "note_index": index}


static func can_rename_track(document: Dictionary, track_id: String) -> bool:
	var index := _track_index(track_id)
	return document.get("ok", false) and index in range(document.get("track_names", []).size())


static func can_add_track(document: Dictionary) -> bool:
	return document.get("ok", false) and document.get("can_add_track", false)


static func can_remove_track(document: Dictionary, track_id: String) -> bool:
	return can_rename_track(document, track_id) and document.track_names.size() > 1


static func add_guitar_track(document: Dictionary, name: String) -> Dictionary:
	name = name.strip_edges()
	if not can_add_track(document) or name.is_empty(): return _failure(RHYTHM_ERROR)
	return _edit_track(document, {"action": "add", "name": name})


static func remove_track(document: Dictionary, track_id: String) -> Dictionary:
	if not can_remove_track(document, track_id): return _failure(RHYTHM_ERROR)
	return _edit_track(document, {"action": "remove", "track": _track_index(track_id)})


static func can_duplicate_track(document: Dictionary, track_id: String) -> bool:
	return can_add_track(document) and can_rename_track(document, track_id)


static func duplicate_track(document: Dictionary, track_id: String, name: String) -> Dictionary:
	name = name.strip_edges()
	if name.is_empty() or not can_duplicate_track(document, track_id): return _failure(RHYTHM_ERROR)
	return _edit_track(document, {"action": "duplicate", "track": _track_index(track_id), "name": name})


static func _edit_track(document: Dictionary, edit: Dictionary) -> Dictionary:
	var temporary := _temporary_for(document.path)
	var staged := _compile(document, temporary, [], {}, edit)
	if not staged.ok: return staged
	DirAccess.remove_absolute(temporary)
	var changes := _written_changes(document)
	var slots: Array = document._source_slots.duplicate()
	var keys: Array = document._track_keys.values()
	var copied_slots: Dictionary = document.get("_copied_source_slots", {}).duplicate()
	var removed := int(edit.track) if edit.action == "remove" else -1
	if removed < 0:
		var new_key := "legacy-track:" + Revision.digest(staged._source)
		if edit.action == "duplicate":
			var source := int(edit.track)
			var original_slot: int = slots[source]
			copied_slots[new_key] = copied_slots.get(keys[source], original_slot)
		slots.append(-1)
		keys.append(new_key)
	else:
		for row: Dictionary in document.notes:
			if _track_index(row.part_id) != removed: continue
			var key := _row_identity(row)
			if not changes.has(key): changes[key] = _row_signature(row)
		slots.remove_at(removed)
		copied_slots.erase(keys[removed])
		keys.remove_at(removed)
	var next_keys := {}
	for i in keys.size(): next_keys["gp-track-%d" % i] = keys[i]
	_stamp_track_keys(staged, next_keys)
	if edit.action == "duplicate":
		var copied_id := "gp-track-%d" % (slots.size() - 1)
		for row: Dictionary in staged.notes:
			if row.part_id == copied_id: changes[_row_identity(row)] = []
	_trim_history(changes, staged.notes)
	var timing_changed: bool = record_change(document).duration_changed
	_install_staged(document, staged, timing_changed, changes)
	document["_source_slots"] = slots
	document["_copied_source_slots"] = copied_slots
	document["_staged_track_edit"] = document.dirty
	document["_track_list_edited"] = document.dirty
	var selected := mini(removed, slots.size() - 1) if removed >= 0 else slots.size() - 1
	return {"ok": true, "track_id": "gp-track-%d" % selected}


static func rename_track(document: Dictionary, track_id: String, name: String) -> Dictionary:
	name = name.strip_edges()
	var gpx := str(document.get("path", "")).get_extension().to_lower() == "gpx"
	var too_long := name.length() > 120 if gpx else name.to_utf8_buffer().size() > 40
	if not can_rename_track(document, track_id) or name.is_empty() or too_long:
		return _failure(RHYTHM_ERROR)
	for i in name.length():
		var character := name.unicode_at(i)
		if character < 32 or character == 127: return _failure(RHYTHM_ERROR)
	var index := _track_index(track_id)
	var names: Dictionary = document._renamed_tracks
	if name == document.track_names[index]: names.erase(index)
	else: names[index] = name
	document["_track_list_edited"] = not names.is_empty() or document.get("_staged_track_edit", false)
	_refresh_dirty(document)
	return {"ok": true, "track_id": track_id}


static func working_tracks(document: Dictionary, source_tracks: Array) -> Array:
	if not document.get("ok", false) or not document.get("_track_list_edited", false): return source_tracks
	var source_by_slot := {}
	for track: Dictionary in source_tracks:
		source_by_slot[_track_index(track.get("id", ""))] = track
	var tracks := []
	for slot in document._source_slots.size():
		var id := "gp-track-%d" % slot
		var original := int(document._source_slots[slot])
		if original < 0: original = int(document.get("_copied_source_slots", {}).get(document._track_keys[id], -1))
		var track: Dictionary = source_by_slot.get(original, {})
		if track.is_empty():
			if original >= 0: continue
			track = {"notes": [], "string_count": 6, "tuning": [40, 45, 50, 55, 59, 64], "playable": false}
		var name: String = document._renamed_tracks.get(slot, document.track_names[slot])
		tracks.append(track.merged({"id": id, "source_track_index": slot, "name": name}, true))
	return tracks


static func _stamp_track_keys(document: Dictionary, keys: Dictionary) -> void:
	var mapped := {}
	for slot in document.track_names.size():
		var id := "gp-track-%d" % slot
		mapped[id] = keys.get(id, id)
	document["_track_keys"] = mapped
	for row: Dictionary in document.notes:
		row["_history_part"] = mapped[row.part_id]


static func _same_attack(left: Dictionary, right: Dictionary) -> bool:
	return left.part_id == right.part_id and left.paper_address == right.paper_address


static func _refresh_dirty(document: Dictionary) -> void:
	document.dirty = document.has("_working_source") or not document._changes.is_empty() or not document._rhythm_changes.is_empty() \
		or not document._renamed_tracks.is_empty() \
		or not is_equal_approx(float(document.bpm), float(document._source_bpm))


static func record_change(document: Dictionary) -> Dictionary:
	var changed := _written_changes(document).size()
	var total := int(document.get("_history_total", document.get("_total", 0)))
	var timing := TrackRevision.duration_changed(document, document.get("_timing_edit", false))
	return {"changed": changed, "total": total, "duration_changed": timing,
		"will_inherit": not timing and Revision.inherits(changed, total)}


static func insert_note(document: Dictionary, track_id: String, beat: float, midi: int, beats: float,
		string_index := -1, fret := -1) -> Dictionary:
	if not document.get("ok", false) or not can_rename_track(document, track_id) \
			or not is_finite(beat) or beat < 0.0 or not is_finite(beats) or beats <= 0.0 or midi not in range(128):
		return _failure(RHYTHM_ERROR)
	var edit := {"action": "insert", "track": _track_index(track_id), "beat": beat,
		"midi": midi, "duration": beats, "string": string_index, "fret": fret}
	return _edit_note_structure(document, edit)


static func remove_note(document: Dictionary, index: int) -> Dictionary:
	var row := _note(document, index)
	if row.is_empty(): return _failure(RHYTHM_ERROR)
	return _edit_note_structure(document, {"action": "remove", "index": index})


static func move_note(document: Dictionary, index: int, beat: float, midi: int) -> Dictionary:
	var row := _note(document, index)
	if row.is_empty() or not is_finite(beat) or beat < 0.0 or midi not in range(128): return _failure(RHYTHM_ERROR)
	if is_equal_approx(beat, float(row.beat)):
		var edit := set_pitch(document, index, midi)
		if not edit.ok:
			for choice: Dictionary in fingering_options(row, midi):
				if choice.string != row.paper_string: return set_fingering(document, index, choice.string, choice.fret, midi)
		if edit.ok: edit["note_index"] = index
		return edit
	# Resolve a playable string at the destination, which can be a chord.
	# _compile edits a private copy and installs it only on successful reread.
	return _edit_note_structure(document, {"action": "move", "index": index, "beat": beat, "midi": midi})


static func _edit_note_structure(document: Dictionary, edit: Dictionary) -> Dictionary:
	var path: String = document.path
	var temporary := _temporary_for(path)
	var staged := _compile(document, temporary, [], edit)
	if not staged.ok: return staged
	DirAccess.remove_absolute(temporary)
	var changes := _written_changes(document)
	var original: Array = []
	if edit.action == "move":
		var source: Dictionary = document.notes[edit.index]
		var key := _row_identity(source)
		original = changes.get(key, _row_signature(source))
		changes.erase(key)
		# A relocation is one edited note, including after save and reopen.
		if original.size() == 2: original.append(_technique_signature(source))
		if original.size() == 3: original.append(float(source.beat))
	if not staged._moved_beats.is_empty():
		changes = _shift_note_history(changes, staged._moved_beats, document._track_keys)
	var inserted := int(staged.get("_inserted_index", -1))
	if inserted >= 0:
		var key := _row_identity(staged.notes[inserted])
		if not changes.has(key): changes[key] = original
	else:
		var note: Dictionary = document.notes[int(edit.index)]
		var key := _row_identity(note)
		if not changes.has(key): changes[key] = _row_signature(note)
	_trim_history(changes, staged.notes)
	var timing_changed: bool = record_change(document).duration_changed
	_install_staged(document, staged, timing_changed, changes)
	return {"ok": true, "index": inserted, "note_index": inserted}


static func edit_measure(document: Dictionary, bar: int, insert: bool, backing: Dictionary) -> Dictionary:
	var count := int(document.get("measures", 0))
	if not document.get("ok", false) or bar < 0 or bar >= count or (not insert and count < 2):
		return _failure(RHYTHM_ERROR)
	var location: String = document.path
	var labels := SourceTrackMetadata.measure_labels(document, bar, insert)
	if labels.is_empty(): return _failure(RHYTHM_ERROR)
	var temporary := _temporary_for(location)
	var staged := _compile(document, temporary, [bar, insert])
	if not staged.ok: return staged
	DirAccess.remove_absolute(temporary)
	# Rows are addressed by written bar, voice, beat and string. Preserve
	# previous changes and compare the shifted suffix at its original slots.
	var changes := _written_changes(document)
	for row: Dictionary in document.notes:
		if row.paper_address.x < bar: continue
		var key := _row_identity(row)
		if not changes.has(key): changes[key] = _row_signature(row)
	for row: Dictionary in staged.notes:
		if row.paper_address.x < bar: continue
		var key := _row_identity(row)
		if not changes.has(key): changes[key] = []
	_trim_history(changes, staged.notes)
	_install_staged(document, staged, true, changes)
	document["_measure_labels"] = labels
	AudioTimeline.stage(document, backing, bar, insert, count)
	return {"ok": true, "index": -1}


static func _install_staged(document: Dictionary, staged: Dictionary, timing_changed: bool, changes: Dictionary) -> void:
	var location: String = document.path
	staged.path = location
	var previous_timeline: Dictionary = document._track_record_ledger.get("audio_timeline", {})
	if staged._source == document._source:
		var receipt := _receipt(location, Revision.digest(document._source), staged.notes.size(), staged._total)
		_stamp_track_keys(staged, receipt.get("track_keys", {}))
		staged["_track_record_ledger"] = TrackRevision.open(receipt.get("track_ledger", {}), staged.notes, {}, 0, staged._track_keys)
		TrackRevision.begin(staged)
		if not receipt.is_empty(): _apply_receipt(staged, receipt)
	else:
		staged["_working_source"] = staged._source
		staged["_source"] = document._source
		staged["_track_record_ledger"] = document._track_record_ledger
		staged["history_id"] = document.get("history_id", "")
		staged["_timing_edit"] = timing_changed
		staged["_history_total"] = int(document.get("_history_total", document._total))
		staged["_note_structure"] = changes
		if not staged.has("_track_keys"): _stamp_track_keys(staged, document._track_keys)
		staged["_source_slots"] = document._source_slots.duplicate()
		if document.has("_copied_source_slots"): staged["_copied_source_slots"] = document._copied_source_slots
		staged["_source_track_count"] = document._source_track_count
		staged["_staged_track_edit"] = document.get("_track_list_edited", false)
		staged["_track_list_edited"] = staged._staged_track_edit
		staged.dirty = true
	if document.has("_measure_labels"): staged["_measure_labels"] = document._measure_labels
	if not previous_timeline.is_empty(): staged._track_record_ledger["audio_timeline"] = previous_timeline
	document.clear()
	document.merge(staged)


static func _shift_note_history(changes: Dictionary, positions: Array, track_keys: Dictionary) -> Dictionary:
	var part: String = track_keys.get("gp-track-%d" % int(positions[0]), "")
	var onset := int(positions[4])
	var moved := int(positions[5])
	var updated := {}
	for key: String in changes:
		var address := key.split("/")
		if address[0] == part and int(address[1]) == int(positions[1]) and int(address[2]) == int(positions[2]) \
				and int(address[3]) == int(positions[3]) and int(address[4]) > onset:
			address[4] = str(int(address[4]) + moved)
		updated["/".join(address)] = changes[key]
	return updated


static func write_audition_copy(document: Dictionary, path: String) -> Dictionary:
	if not _same_extension(document, path): return {}
	var target := ProjectSettings.globalize_path(path).simplify_path()
	if target == str(document.path).simplify_path() or _path_taken(target): return {}
	var prepared := _compile(document, target)
	return prepared if prepared.ok else {}


static func save(document: Dictionary, history_id := "", confirm_new_record := false, pin_history := false) -> Dictionary:
	if not document.get("ok", false): return _failure(READ_ERROR)
	var path: String = document.path
	var directory := DirAccess.open(path.get_base_dir())
	if directory == null or directory.is_link(path.get_file()): return _failure(WRITE_ERROR)
	var current_hash := Revision.digest(document._source)
	var id := str(document.get("history_id", ""))
	if id.is_empty(): id = history_id
	if not document.dirty and not pin_history: return {"ok": true, "history_id": id}
	if id.is_empty(): id = "score:" + current_hash
	if not Revision.valid_id(id): return _failure(READ_ERROR)
	if FileAccess.get_sha256(path) != current_hash: return _failure(CHANGED)
	var changes := _written_changes(document)
	var outcome := record_change(document)
	var slots: Array = document._source_slots.duplicate()
	var source_tracks := int(document._source_track_count)
	if slots.count(-1) + source_tracks == slots.size(): slots.clear()
	var inherited: bool = outcome.will_inherit
	if not inherited and not confirm_new_record: return _failure("editor.musicxml.record_confirmation")
	var scratch := _temporary_for(path)
	var saved := _compile(document, scratch)
	if not saved.ok: return saved
	var shifted_beats := false
	if not document._rhythm_changes.is_empty():
		_stamp_track_keys(saved, document._track_keys)
		var moved_changes := changes.duplicate()
		var remapped := {}
		for index in document.notes.size():
			var old := _row_identity(document.notes[index])
			var updated := _row_identity(saved.notes[index])
			if old == updated: continue
			shifted_beats = true
			if changes.has(old):
				moved_changes.erase(old)
				remapped[updated] = changes[old]
		for updated: String in remapped:
			if moved_changes.has(updated):
				DirAccess.remove_absolute(scratch)
				return _failure(RHYTHM_ERROR)
		moved_changes.merge(remapped)
		changes = moved_changes
	var next_hash := Revision.digest(saved._source)
	var active := {}
	for row: Dictionary in (saved.notes if shifted_beats else document.notes):
		if changes.has(_row_identity(row)): active[int(row.index)] = true
	var ledger := TrackRevision.for_save(document, active, id, not inherited, outcome.duration_changed, document._track_keys)
	id = TrackRevision.record_id(ledger, inherited, next_hash)
	var structural: bool = shifted_beats or document.has("_working_source") or not document.get("_note_structure", {}).is_empty()
	var current := {"sha256": next_hash, "id": id, "total": saved._total, "track_ledger": ledger, "track_keys": document._track_keys,
		"pitches": _pairs(_revision(document)) if not structural else [],
		"rhythms": _pairs(_rhythm_revision(document)) if not structural else [],
		"baseline_total": outcome.total,
		"note_structure": changes if structural else {}}
	var metadata := {"format": 1, "revisions": [current]}
	var publication := {}
	if not pin_history:
		var prior := _receipt(path, current_hash, document.notes.size(), document._total)
		if not prior.is_empty() and prior.get("sha256", "") != next_hash: metadata.revisions.append(prior)
		publication = _publish_receipt(path, metadata, current_hash, slots, source_tracks, document.get("_measure_labels", {}))
		if not publication.ok:
			DirAccess.remove_absolute(scratch)
			return publication
	if FileAccess.get_sha256(path) != current_hash or DirAccess.rename_absolute(scratch, path) != OK:
		DirAccess.remove_absolute(scratch)
		if not publication.is_empty(): _restore_receipt(publication)
		return _failure(CHANGED if FileAccess.get_sha256(path) != current_hash else WRITE_ERROR)
	saved.path = path
	_stamp_track_keys(saved, current.track_keys)
	saved["_track_record_ledger"] = ledger
	_apply_receipt(saved, current)
	document.clear()
	document.merge(saved)
	return {"ok": true, "history_id": id, "history_receipt": metadata, "track_slots": slots, "source_track_count": source_tracks}


static func read_history_id(path: String) -> String:
	return str(read_record_identity(path).get("id", ""))


static func _same_extension(document: Dictionary, path: String) -> bool:
	return document.get("ok", false) and path.get_extension().to_lower() == str(document.path).get_extension().to_lower()


static func _note(document: Dictionary, index: int) -> Dictionary:
	var notes: Array = document.get("notes", [])
	return notes[index] if index in range(notes.size()) and notes[index].editable else {}


static func _compile(document: Dictionary, path: String, measure := [], note := {}, track := {}) -> Dictionary:
	var request_path := _temporary_for(path)
	if FileAccess.get_sha256(document.path) != Revision.digest(document._source): return _failure(CHANGED)
	var working: PackedByteArray = document.get("_working_source", document._source)
	var source_path: String = document.path
	if document.has("_working_source"):
		source_path = _temporary_for(path) + "." + str(document.path).get_extension()
		if XML._write_bytes(source_path, working) != OK:
			if FileAccess.file_exists(source_path): DirAccess.remove_absolute(source_path)
			return _failure(WRITE_ERROR)
	var request := {"hash": Revision.digest(working), "edits": document._changes.values(), "rhythms": document._rhythm_changes.values()}
	if not is_equal_approx(float(document.bpm), float(document._source_bpm)): request.bpm = roundi(float(document.bpm))
	if not measure.is_empty(): request.measure = measure
	if not note.is_empty(): request.note = note
	if not track.is_empty(): request.track = track
	if not document._renamed_tracks.is_empty(): request.trackNames = _pairs(document._renamed_tracks)
	if XML._write_bytes(request_path, JSON.stringify(request).to_utf8_buffer()) != OK:
		if FileAccess.file_exists(request_path): DirAccess.remove_absolute(request_path)
		if source_path != document.path: DirAccess.remove_absolute(source_path)
		return _failure(WRITE_ERROR)
	var probe := _run_node(PackedStringArray(["compile", source_path, path, request_path]))
	DirAccess.remove_absolute(request_path)
	if source_path != document.path: DirAccess.remove_absolute(source_path)
	if not probe.ok: return probe
	if FileAccess.get_sha256(document.path) != Revision.digest(document._source):
		DirAccess.remove_absolute(path)
		return _failure(CHANGED)
	var source := _read_file(path, Runtime.MAX_FILE_BYTES)
	var prepared := _document(path, source, probe)
	if not prepared.ok: DirAccess.remove_absolute(path)
	elif track.is_empty(): _stamp_track_keys(prepared, document._track_keys)
	return prepared


static func _document(path: String, source: PackedByteArray, probe: Dictionary) -> Dictionary:
	if source.is_empty() or probe.get("hash", "") != Revision.digest(source): return _failure(CHANGED)
	if not probe.get("rows", null) is Array or not Revision._integer(probe.get("total")): return _failure(READ_ERROR)
	var total := int(probe.total)
	if total < 0 or total > MAX_NOTE_ROWS or probe.rows.size() > total: return _failure(READ_ERROR)
	var notes: Array[Dictionary] = []
	for raw: Dictionary in probe.rows:
		var address: Array = raw.address
		var midi := int(raw.midi)
		var fret := int(raw.fret)
		notes.append({"index": notes.size(), "part_id": "gp-track-%d" % int(raw.track),
			"paper_address": Vector4i(int(address[0]), int(address[1]), int(address[2]), int(address[3])),
			"paper_string": int(raw.string), "paper_fret": fret, "_fret": fret, "_original_midi": midi,
			"measure": str(int(address[0]) + 1), "duration_beats": float(raw.duration), "midi": midi, "beat": float(raw.beat),
			"_source_duration": float(raw.duration), "duration_values": raw.get("durationValues", []),
			"_technique": raw.get("technique", {}), "_linked": raw.get("linked", false),
			"fingering": raw.get("fingering", []), "_pitch_bases": raw.get("pitchBases", []),
			"fingering_group_size": int(raw.get("fingeringGroupSize", 1)),
			"pitch": _pitch_name(midi), "editable": bool(raw.editable), "structural_editable": bool(raw.structuralEditable)})
	var names := PackedStringArray(probe.get("trackNames", []))
	if names.is_empty(): return _failure(READ_ERROR)
	return {"ok": true, "path": path, "notes": notes, "_total": total, "_source": source, "_changes": {},
		"_revision": {}, "_revision_rhythms": {}, "_rhythm_changes": {}, "_renamed_tracks": {},
		"_inserted_index": int(probe.get("editIndex", -1)),
		"_moved_beats": probe.get("movedBeats", []),
		"_fingering_moves": probe.get("fingeringMoves", []),
		"track_names": names, "_source_slots": range(names.size()), "_source_track_count": names.size(),
		"can_add_track": bool(probe.get("canAddTrack", false)),
		"_source_bpm": float(probe.bpm), "bpm": float(probe.bpm),
		"_length_beats": float(probe.lengthBeats),
		"measures": int(probe.get("measures", 0)), "tempo_editable": bool(probe.get("tempoEditable", false)), "dirty": false}


static func _publish_receipt(path: String, metadata: Dictionary, source_hash: String, track_slots: Array, source_tracks: int, measures: Dictionary) -> Dictionary:
	var sidecar := path + ".json"
	var directory := DirAccess.open(sidecar.get_base_dir())
	if directory == null or directory.is_link(sidecar.get_file()) or directory.dir_exists(sidecar.get_file()): return _failure(WRITE_ERROR)
	var existed := FileAccess.file_exists(sidecar)
	var previous := _read_file(sidecar, MAX_METADATA_BYTES) if existed else PackedByteArray()
	var decoded: Variant = JSON.parse_string(previous.get_string_from_utf8()) if existed and not previous.is_empty() else {}
	if existed and (previous.is_empty() or not decoded is Dictionary): return _failure("editor.metadata.read_error")
	# A score-specific sidecar takes priority over song.json. Preserve the
	# inherited fields if this is the first write beside this score.
	if not existed:
		var inherited := Runtime.ExternalBacking.metadata_path(path)
		if not inherited.is_empty():
			decoded = JSON.parse_string(_read_file(inherited, MAX_METADATA_BYTES).get_string_from_utf8())
			if not decoded is Dictionary: return _failure("editor.metadata.read_error")
	if not measures.is_empty() and measures.before != decoded.get("notation_occurrences"): return _failure(CHANGED)
	decoded = remap_track_metadata(decoded, track_slots, source_tracks, measures)
	decoded[METADATA_FIELD] = metadata
	var contents := SongMetadata.encode(decoded).to_utf8_buffer()
	if contents.size() > MAX_METADATA_BYTES: return _failure(WRITE_ERROR)
	var temporary := _temporary_for(sidecar)
	var error := XML._write_bytes(temporary, contents)
	var unchanged := FileAccess.get_sha256(path) == source_hash and existed == FileAccess.file_exists(sidecar) \
		and (not existed or previous == _read_file(sidecar, MAX_METADATA_BYTES))
	if error == OK and unchanged: error = DirAccess.rename_absolute(temporary, sidecar)
	if FileAccess.file_exists(temporary): DirAccess.remove_absolute(temporary)
	if not unchanged: return _failure(CHANGED)
	if error != OK: return _failure(WRITE_ERROR)
	return {"ok": true, "sidecar": sidecar, "before": previous, "after": contents}


static func _restore_receipt(publication: Dictionary) -> void:
	var sidecar: String = publication.sidecar
	if _read_file(sidecar, MAX_METADATA_BYTES) != publication.after: return
	var original: PackedByteArray = publication.before
	if original.is_empty():
		DirAccess.remove_absolute(sidecar)
		return
	var temporary := _temporary_for(sidecar)
	if XML._write_bytes(temporary, original) == OK and _read_file(sidecar, MAX_METADATA_BYTES) == publication.after:
		DirAccess.rename_absolute(temporary, sidecar)
	if FileAccess.file_exists(temporary): DirAccess.remove_absolute(temporary)


static func remap_track_metadata(data: Dictionary, source_slots: Array, source_tracks: int, measures := {}) -> Dictionary:
	if source_slots.is_empty(): return SourceTrackMetadata.remap_parts(data, [], {}, measures)
	var labels := {}
	for slot in source_slots.size():
		var old := int(source_slots[slot])
		if old >= 0: labels["gp-track-%d" % old] = "gp-track-%d" % slot
	var original_ids := range(source_tracks).map(func(slot: int) -> String: return "gp-track-%d" % slot)
	return SourceTrackMetadata.remap_parts(data, original_ids, labels, measures)


static func _apply_receipt(document: Dictionary, receipt: Dictionary) -> void:
	document["history_id"] = receipt.id
	document["_note_structure"] = receipt.get("note_structure", {})
	document["_history_total"] = int(receipt.get("baseline_total", receipt.total))
	for pair: Array in receipt.pitches: document._revision[int(pair[0])] = int(pair[1])
	for pair: Array in receipt.get("rhythms", []): document._revision_rhythms[int(pair[0])] = float(pair[1])


static func _row_identity(row: Dictionary) -> String:
	var address: Vector4i = row.paper_address
	return "%s/%d/%d/%d/%d/%d" % [row.get("_history_part", row.part_id), address.x, address.y, address.z, address.w, row.paper_string]


static func _row_signature(row: Dictionary) -> Array:
	return [int(row.midi), float(row.duration_beats)]


static func _technique_signature(row: Dictionary) -> String:
	var technique: Dictionary = row.get("_technique", {})
	return JSON.stringify([technique.get("marks", []), technique.get("points", []), technique.get("bends", {}),
		technique.get("harmonic", {}), technique.get("connection", {}).get("active", "")]).sha256_text()


static func _written_changes(document: Dictionary) -> Dictionary:
	var changes: Dictionary = document.get("_note_structure", {}).duplicate(true)
	var pitches := _revision(document)
	var rhythms := _rhythm_revision(document)
	for index: int in pitches.merged(rhythms):
		var row: Dictionary = document.notes[index]
		var key := _row_identity(row)
		if not changes.has(key):
			changes[key] = [pitches.get(index, row.midi), rhythms.get(index, row.duration_beats)]
	_trim_history(changes, document.get("notes", []))
	return changes


static func _trim_history(changes: Dictionary, notes: Array) -> void:
	if changes.is_empty(): return
	var found := {}
	for row: Dictionary in notes:
		var key := _row_identity(row)
		if not changes.has(key): continue
		found[key] = true
		var signature: Array = changes[key]
		if not signature.is_empty() and int(signature[0]) == int(row.midi) \
				and is_equal_approx(float(signature[1]), float(row.duration_beats)) \
				and (signature.size() < 3 or str(signature[2]) == _technique_signature(row)) \
				and (signature.size() < 4 or is_equal_approx(float(signature[3]), float(row.beat))):
			changes.erase(key)
	for key: String in changes.keys():
		if changes[key].is_empty() and not found.has(key): changes.erase(key)


static func _revision(document: Dictionary) -> Dictionary:
	var revision: Dictionary = document.get("_revision", {}).duplicate()
	for index: int in document.get("_changes", {}):
		var note: Dictionary = document.notes[index]
		var original: int = revision.get(index, note._original_midi)
		if int(note.midi) == original: revision.erase(index)
		else: revision[index] = original
	return revision


static func _rhythm_revision(document: Dictionary) -> Dictionary:
	var changes: Dictionary = document._revision_rhythms.duplicate()
	for first: int in document._rhythm_changes:
		var selected: Dictionary = document.notes[first]
		var index := first
		while index < document.notes.size() and _same_attack(document.notes[index], selected):
			var row: Dictionary = document.notes[index]
			var original := float(changes.get(index, row._source_duration))
			if is_equal_approx(float(row.duration_beats), original): changes.erase(index)
			else: changes[index] = original
			index += 1
	return changes


static func _pairs(changes: Dictionary) -> Array:
	var indices := changes.keys()
	indices.sort()
	return indices.map(func(index: int) -> Array: return [index, changes[index]])


static func _run_node(args: PackedStringArray) -> Dictionary:
	var executable := Runtime.find_node()
	if executable.is_empty(): return _failure(UNSUPPORTED)
	var script := GuguGrooveIdentity.file_path(TOOL)
	var output: Array = []
	var exit_code := OS.execute(executable, PackedStringArray([script]) + args, output, false)
	var lines := "\n".join(output).strip_edges().split("\n", false)
	var last := "" if lines.is_empty() else lines[-1]
	var result: Variant = JSON.parse_string(last) if not last.is_empty() else null
	if exit_code == 0 and result is Dictionary and result.get("ok", false): return result
	if result is Dictionary:
		match str(result.get("error", "")):
			"LEGACY_GP_SOURCE_CHANGED": return _failure(CHANGED)
			"LEGACY_GP_TEMPO": return _failure(TEMPO_ERROR)
			"LEGACY_GP_RHYTHM", "LEGACY_GP_STRUCTURE": return _failure(RHYTHM_ERROR)
			"LEGACY_GP_TECHNIQUE": return _failure("editor.technique.source_unavailable")
			"LEGACY_GP_PITCH", "LEGACY_GP_ROUNDTRIP", "LEGACY_GPX_CAPACITY": return _failure(PITCH_ERROR)
			"LEGACY_GP_UNSUPPORTED": return _failure(UNSUPPORTED)
			"EEXIST": return _failure("library.file_exists")
	return _failure(READ_ERROR if args[0] == "inspect" else WRITE_ERROR)


static func _temporary_for(path: String) -> String:
	return path.get_base_dir().path_join(".gg-legacy-%d-%d.tmp" % [OS.get_process_id(), Time.get_ticks_usec()])


static func _path_taken(path: String) -> bool:
	var directory := DirAccess.open(path.get_base_dir())
	return directory == null or directory.file_exists(path.get_file()) or directory.dir_exists(path.get_file()) \
		or directory.is_link(path.get_file())


static func _pitch_name(midi: int) -> String:
	return PITCHES[posmod(midi, 12)] + str(floori(float(midi) / 12.0) - 1)


static func _failure(message: String) -> Dictionary:
	return {"ok": false, "error": message}
