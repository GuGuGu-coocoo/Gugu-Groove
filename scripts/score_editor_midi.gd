extends RefCounted
## Stages note, fingering and tempo edits against an existing standard MIDI file.

const Midi = preload("res://scripts/midi_chart.gd")
const Locale = preload("res://scripts/ui_locale.gd")
const ScoreIssue = preload("res://scripts/score_issue.gd")
const Revision = preload("res://scripts/score_editor_musicxml_revision.gd")
const TrackLayout := preload("res://scripts/score_editor_midi_tracks.gd")
const TrackMetadata := preload("res://scripts/score_editor_track_metadata.gd")
const TrackRevision := preload("res://scripts/score_track_revision.gd")
const Record = preload("res://scripts/score_editor_midi_revision.gd")
const PITCH_NAMES := ["C", "C♯", "D", "D♯", "E", "F", "F♯", "G", "G♯", "A", "A♯", "B"]
const OVERLAP := "score_editor.midi_pitch_overlap"
const READ_ONLY := "score_editor.midi_pitch_readonly"
const TEMPO_ERROR := "score_editor.midi_tempo_error"
const TRACK_ERROR := "editor.track.timeline_unsupported"
const MICROS_PER_MINUTE := 60_000_000.0
const MAX_DELTA := 0x0fffffff


static func open_score(path: String) -> Dictionary:
	if path.get_extension().to_lower() not in ["mid", "midi"]:
		return _failure("MIDI_EDIT_FORMAT", "score.unsupported_format")
	var absolute := ProjectSettings.globalize_path(path)
	var file := FileAccess.open(absolute, FileAccess.READ)
	if file == null: return _failure("SCORE_OPEN", "文件无法打开。")
	if file.get_length() > Midi.MAX_FILE_BYTES:
		return _failure("SCORE_SIZE", "文件超过 16 MB，请拆分曲谱。")
	return _parse_document(absolute, file.get_buffer(file.get_length()))


static func can_add_track(document: Dictionary) -> bool:
	return document.get("ok", false) and document._tracks.size() < 0xffff and document._tracks.size() > document._last_label_slot and _available_channel(document) >= 0


static func add_guitar_track(document: Dictionary, name: String) -> Dictionary:
	var payload := name.strip_edges().to_utf8_buffer()
	if not can_add_track(document) or payload.is_empty() or payload.size() > Midi.MAX_FILE_BYTES:
		return _failure("MIDI_EDIT_TRACK", TRACK_ERROR)
	var channel := _available_channel(document)
	var index: int = document._tracks.size()
	var name_event := PackedByteArray([0, 255, 3]) + Midi._vlq(payload.size()) + payload
	var tag := PackedByteArray([0, 255, 127, 5]) + Midi.EDITOR_TRACK_MAGIC.to_ascii_buffer() + PackedByteArray([channel])
	var program := PackedByteArray([0, 192 + channel, 24])
	var eot := PackedByteArray([0, 255, 47, 0])
	var raw := _patched_bytes(document)
	var last: int = document._tracks[-1].end
	# A Type 0 score becomes a synchronous Type 1 score when a second MTrk
	# is added. The original track and any extended header bytes are copied.
	var output := raw.slice(0, 8) + PackedByteArray([0, 1]) + Midi._be(index + 1, 2) + raw.slice(12, last) \
		+ Midi._track_chunk_bytes(name_event + tag + program + eot) + raw.slice(last)
	var id := "midi-track-%d-channel-%d" % [index, channel]
	var track := Midi.preview_track(output, document.path, id)
	if not track.get("editor_empty_track", false): return _failure("MIDI_EDIT_TRACK", TRACK_ERROR)
	var updated := _reparse_track_list(document, output)
	if not updated.ok: return updated
	var added: Dictionary = document.get("_added_tracks", {}).duplicate()
	added[id] = track
	updated["_added_tracks"] = added
	updated["_source_slots"] = document._source_slots + [-1]
	updated["_track_keys"] = document._track_keys.duplicate()
	updated._track_keys[id] = "midi-editor-track:" + Crypto.new().generate_random_bytes(16).hex_encode()
	document.clear()
	document.merge(updated)
	return {"ok": true, "track_id": id}


static func can_rename_track(document: Dictionary, track_id: String) -> bool:
	return document.get("ok", false) and _track_index(track_id) in range(document._tracks.size())


static func can_remove_track(document: Dictionary, track_id: String) -> bool:
	if not document.get("ok", false) or not document._removable_tracks.has(track_id): return false
	return document.notes.any(func(row: Dictionary) -> bool: return row.part_id != track_id)


static func remove_track(document: Dictionary, track_id: String) -> Dictionary:
	if not can_remove_track(document, track_id): return _failure("MIDI_EDIT_TRACK", TRACK_ERROR)
	var slot := _track_index(track_id)
	var raw := _patched_bytes(document)
	var plan: Dictionary = document._removable_tracks[track_id]
	var physical: bool = plan.physical
	var header := raw.slice(0, int(document._tracks[0].start) - 8)
	if physical:
		header = header.slice(0, 10) + Midi._be(document._tracks.size() - 1, 2) + header.slice(12)
	var output := header
	for index: int in document._tracks.size():
		if index == slot and physical: continue
		var layout: Dictionary = document._tracks[index]
		var offsets: Dictionary = plan.offsets.get(index, {})
		if index != slot and offsets.is_empty():
			output.append_array(raw.slice(int(layout.start) - 8, layout.end))
			continue
		# Controllers, opaque messages and unclaimed releases may still belong
		# to the remaining music. Only the proved part's events are removed.
		var stripped := TrackLayout.strip_part(raw.slice(layout.start, layout.end), index,
			int(plan.channel) if index == slot else -1, offsets)
		if stripped.is_empty(): return _failure("MIDI_EDIT_TRACK", TRACK_ERROR)
		output.append_array(Midi._track_chunk_bytes(stripped))
	output.append_array(raw.slice(document._tracks[-1].end))
	if output.size() > Midi.MAX_FILE_BYTES: return _failure("MIDI_EDIT_TRACK", TRACK_ERROR)
	var updated := _parse_document(document.path, output)
	if not updated.ok: return updated
	if (not is_equal_approx(float(updated.bpm), float(document.bpm))
			or (not physical and not is_equal_approx(updated._length_beats, document._length_beats))):
		return _failure("MIDI_EDIT_TRACK", TRACK_ERROR)
	var prior := _revision_changes(document)
	var baseline := {}
	var next := 0
	var removed := int(document._removed_count)
	for i in document.notes.size():
		var previous: Dictionary = document.notes[i]
		if previous.part_id == track_id:
			if not prior.has(i) or not prior[i].is_empty(): removed += 1
			continue
		var new_slot := int(previous._track) - int(physical and previous._track > slot)
		var release_slot := int(previous._release_track) - int(physical and previous._release_track > slot)
		if (next >= updated.notes.size() or updated.notes[next]._track != new_slot
				or not _valid_rewrite_note(updated.notes[next], previous)
				or updated.notes[next]._release_track != release_slot
				or updated.notes[next]._release_data != previous._release_data
				or updated.notes[next].get("_position", {}) != previous.get("_position", {})):
			return _failure("MIDI_EDIT_TRACK", TRACK_ERROR)
		if prior.has(i): baseline[next] = prior[i]
		next += 1
	if next != updated.notes.size(): return _failure("MIDI_EDIT_TRACK", TRACK_ERROR)
	_stage_document(document, updated, baseline, removed)
	updated["_track_list_edited"] = true
	var source_slots: Array = document._source_slots.duplicate()
	if physical:
		source_slots.remove_at(slot)
	updated["_source_slots"] = source_slots
	var keys := {}
	var added := {}
	for new_id: String in updated._part_ids:
		var new_slot := _track_index(new_id)
		var old_id := TrackLayout.id(new_slot + int(physical and new_slot >= slot), new_id.get_slice("-", 4).to_int())
		var key: String = document._track_keys.get(old_id, old_id)
		if key != new_id: keys[new_id] = key
		if document.get("_added_tracks", {}).has(old_id):
			added[new_id] = document._added_tracks[old_id].merged({"id": new_id, "source_track_index": new_slot}, true)
	updated["_track_keys"] = keys
	updated["_added_tracks"] = added
	document.clear()
	document.merge(updated)
	return {"ok": true}


static func rename_track(document: Dictionary, track_id: String, name: String) -> Dictionary:
	var payload := name.strip_edges().to_utf8_buffer()
	if not can_rename_track(document, track_id) or payload.is_empty() or payload.size() > Midi.MAX_FILE_BYTES:
		return _failure("MIDI_EDIT_TRACK", TRACK_ERROR)
	var index := _track_index(track_id)
	if document._track_names[index] == name.strip_edges(): return {"ok": true, "track_id": track_id}
	var raw := _patched_bytes(document)
	var layout: Dictionary = document._tracks[index]
	var old_track := raw.slice(layout.start, layout.end)
	var track := Midi._parse_track(old_track, index, true, true)
	if not track.ok: return track
	var name_body := Midi._vlq(payload.size()) + payload
	var from := 0
	var end := 0
	var replacement := PackedByteArray([0, 255, 3]) + name_body
	var events: Array = track.editor_events
	for i in range(events.size() - 1, -1, -1):
		var event: Dictionary = events[i]
		if event.status != 255 or old_track[event.body] != 3: continue
		from = int(event.body) + 1
		end = int(events[i + 1].offset) if i + 1 < events.size() else old_track.size()
		replacement = name_body
		break
	var rewritten := old_track.slice(0, from) + replacement + old_track.slice(end)
	if track.has("fingering_offsets"):
		var offsets: Dictionary = track.fingering_offsets
		# The preceding event length changed. Keep the existing GIL2 positions
		# and refresh only the SHA-256 covering the MIDI bytes of this track.
		var shift := replacement.size() - end + from
		var digest := Midi._sha256(rewritten.slice(0, int(offsets.start) + shift) + rewritten.slice(int(offsets.end) + shift))
		for i in digest.size(): rewritten[int(offsets.digest) + shift + i] = digest[i]
	var output := raw.slice(0, int(layout.start) - 8) + Midi._track_chunk_bytes(rewritten) + raw.slice(layout.end)
	if output.size() > Midi.MAX_FILE_BYTES: return _failure("SCORE_SIZE", "文件超过 16 MB，请拆分曲谱。")
	var updated := _reparse_track_list(document, output)
	if not updated.ok: return updated
	if updated._track_names[index] != name.strip_edges(): return _failure("MIDI_EDIT_TRACK", TRACK_ERROR)
	document.clear()
	document.merge(updated)
	return {"ok": true, "track_id": track_id}


static func working_tracks(document: Dictionary, source_tracks: Array) -> Array:
	var tracks := []
	for source: Dictionary in source_tracks:
		var slot: int = document._source_slots.find(int(source.get("source_track_index", -1)))
		if slot < 0: continue
		var channel: int = source.get("source_channel", source.get("channel", 0))
		var id := TrackLayout.id(slot, channel)
		if id not in document._part_ids: continue
		tracks.append(source.merged({"id": id, "source_track_index": slot}, true))
	tracks.append_array(document.get("_added_tracks", {}).values())
	for i in tracks.size():
		var track: Dictionary = tracks[i]
		var index := int(track.get("source_track_index", -1))
		if index not in range(document._track_names.size()) or str(document._track_names[index]).is_empty(): continue
		if track.name == document._track_names[index]: continue
		tracks[i] = track.merged({"name": document._track_names[index], "unnamed_track_number": 0}, true)
	return tracks


static func _track_index(id: String) -> int:
	var parts := id.split("-")
	if parts.size() != 5 or parts[0] != "midi" or parts[1] != "track" or parts[3] != "channel" \
			or not parts[2].is_valid_int() or not parts[4].is_valid_int(): return -1
	return parts[2].to_int()


static func metadata_track_map(document: Dictionary) -> Dictionary:
	var result := {}
	for part_id: String in document._part_ids:
		var slot: int = document._source_slots[_track_index(part_id)]
		if slot >= 0:
			result[TrackLayout.id(slot, part_id.get_slice("-", 4).to_int())] = part_id
	return result


static func original_metadata_track_ids(document: Dictionary) -> Array:
	return document._original_metadata_part_ids


static func _available_channel(document: Dictionary) -> int:
	for channel in range(16):
		if channel != 9 and not document._used_channels.has(channel): return channel
	return -1


static func _reparse_track_list(document: Dictionary, bytes: PackedByteArray) -> Dictionary:
	var updated := _parse_document(document.path, bytes)
	if not updated.ok: return updated
	if updated.notes.size() != document.notes.size() or not is_equal_approx(updated.bpm, document.bpm) \
			or not is_equal_approx(updated._length_beats, document._length_beats):
		return _failure("MIDI_EDIT_TRACK", TRACK_ERROR)
	for index in updated.notes.size():
		var previous: Dictionary = document.notes[index]
		if not _valid_rewrite_note(updated.notes[index], previous) or updated.notes[index].part_id != previous.part_id:
			return _failure("MIDI_EDIT_TRACK", TRACK_ERROR)
	_stage_document(document, updated, _revision_changes(document), document._removed_count)
	updated["_track_list_edited"] = true
	return updated


static func set_pitch(document: Dictionary, note_index: int, midi: int) -> Dictionary:
	var notes: Array = document.get("notes", [])
	if note_index < 0 or note_index >= notes.size() or midi < 0 or midi > 127:
		return _failure("MIDI_EDIT_PITCH", READ_ONLY)
	var note: Dictionary = notes[note_index]
	if midi == int(note.midi): return {"ok": true}
	if not note.editable: return _failure("MIDI_EDIT_PITCH", READ_ONLY)
	if note._reencode_pitch: return _rewrite(document, note._track, {"note_index": note_index, "pitch": midi})
	for other: Dictionary in notes:
		if other.index == note_index or other._channel != note._channel or other._port != note._port: continue
		if int(other.midi) in [int(note.midi), midi] and _overlaps(note, other):
			return _failure("MIDI_EDIT_OVERLAP", OVERLAP)
	for event: Dictionary in document["_key_events"].get((int(note._port) * 16 + int(note._channel)) * 128 + midi, []):
		if _contains_event(note, event): return _failure("MIDI_EDIT_OVERLAP", OVERLAP)
	var changes: Dictionary = document["_changes"]
	if midi == int(note._original_midi): changes.erase(note_index)
	else: changes[note_index] = midi
	note.midi = midi
	note.pitch = _pitch_name(midi)
	_refresh_dirty(document)
	return {"ok": true}


static func set_duration(document: Dictionary, note_index: int, beats: float) -> Dictionary:
	var note := _editable_note(document, note_index)
	var duration := _duration_ticks(document, beats)
	if note.is_empty() or duration <= 0: return _failure("MIDI_EDIT_DURATION", READ_ONLY)
	var end_tick: int = int(note._tick) + duration
	if end_tick == int(note._end_tick): return {"ok": true, "note_index": note_index}
	return _rewrite(document, note._track, {"note_index": note_index, "end_tick": end_tick})


static func insert_note(document: Dictionary, track_id: String, beat: float, midi: int, beats: float,
		string_index := -1, fret := -1, velocity := 90) -> Dictionary:
	var fields := track_id.split("-")
	if fields.size() != 5 or fields[0] != "midi" or fields[1] != "track" or fields[3] != "channel" \
			or not fields[2].is_valid_int() or not fields[4].is_valid_int():
		return _failure("MIDI_EDIT_INSERT", READ_ONLY)
	var track := fields[2].to_int()
	var channel := fields[4].to_int()
	var duration := _duration_ticks(document, beats)
	if duration <= 0 or not is_finite(beat) or beat < 0.0 or beat > float(MAX_DELTA) \
			or midi not in range(128) or velocity < 1 or velocity > 127 or channel not in range(16) or channel == 9 \
			or document.get("_unsafe_channels", {}).has(channel):
		return _failure("MIDI_EDIT_INSERT", READ_ONLY)
	var change := {"channel": channel, "tick": roundi(beat * int(document._division)), "pitch": midi, "duration": duration, "velocity": velocity}
	if string_index >= 0 or fret >= 0:
		if _fret_midi(string_index, fret) != midi: return _failure("MIDI_EDIT_INSERT", READ_ONLY)
		change["position"] = {"string": string_index, "fret": fret}
	return _rewrite(document, track, change)


static func set_fingering(document: Dictionary, note_index: int, string_index: int, fret: int) -> Dictionary:
	var note := _editable_note(document, note_index)
	var midi := _fret_midi(string_index, fret)
	if note.is_empty() or midi < 0: return _failure("MIDI_EDIT_FINGERING", READ_ONLY)
	return _rewrite(document, note._track, {"note_index": note_index, "pitch": midi,
		"position": {"string": string_index, "fret": fret}})


static func remove_note(document: Dictionary, note_index: int) -> Dictionary:
	var note := _editable_note(document, note_index)
	if note.is_empty(): return _failure("MIDI_EDIT_DELETE", READ_ONLY)
	return _rewrite(document, note._track, {"note_index": note_index, "remove": true})


static func move_note(document: Dictionary, note_index: int, beat: float, midi: int) -> Dictionary:
	var note := _editable_note(document, note_index)
	if note.is_empty() or not is_finite(beat) or beat < 0.0 or beat > float(MAX_DELTA) or midi not in range(128):
		return _failure("MIDI_EDIT_TIMING", READ_ONLY)
	var tick := roundi(beat * int(document._division))
	if tick == int(note._tick):
		var result := set_pitch(document, note_index, midi)
		if result.ok: result["note_index"] = note_index
		return result
	var change := {"note_index": note_index, "tick": tick, "end_tick": tick + int(note._end_tick) - int(note._tick)}
	if midi != int(note.midi): change["pitch"] = midi
	return _rewrite(document, note._track, change)


static func _editable_note(document: Dictionary, index: int) -> Dictionary:
	var notes: Array = document.get("notes", [])
	return notes[index] if index >= 0 and index < notes.size() and notes[index].structural_editable else {}


static func _duration_ticks(document: Dictionary, beats: float) -> int:
	if not is_finite(beats) or beats <= 0.0 or beats > float(MAX_DELTA): return 0
	return roundi(beats * int(document.get("_division", 0)))


static func _fret_midi(string_index: int, fret: int) -> int:
	if string_index not in range(Midi.OPEN_STRINGS.size()) or fret < 0 or fret > Midi.MAX_FRET: return -1
	return int(Midi.OPEN_STRINGS[string_index]) + fret


static func _refresh_dirty(document: Dictionary) -> void:
	document.dirty = bool(document.get("_staged", false)) or not document["_changes"].is_empty() \
		or not document["_tempo_edits"].is_empty()


static func set_bpm(document: Dictionary, bpm: float) -> Dictionary:
	if not document.get("tempo_editable", false) or not is_finite(bpm) or bpm < 30.0 or bpm > 999.0:
		return _failure("MIDI_EDIT_TEMPO", TEMPO_ERROR)
	var base_micros: int = document["_base_micros"]
	var target_micros := roundi(MICROS_PER_MINUTE / bpm)
	var ratio := float(target_micros) / float(base_micros)
	var changes := {}
	for event: Dictionary in document["_tempos"]:
		var value := roundi(float(event.micros) * ratio)
		if value < 1 or value > 0xffffff: return _failure("MIDI_EDIT_TEMPO", TEMPO_ERROR)
		if value != event.micros: changes[event.offset] = value
	document["_tempo_edits"] = changes
	document.bpm = MICROS_PER_MINUTE / target_micros
	_refresh_dirty(document)
	return {"ok": true, "bpm": document.bpm}


static func record_change(document: Dictionary) -> Dictionary:
	var changed := _revision_changes(document).size() + int(document.get("_removed_count", 0))
	var total := int(document.get("_baseline_note_total", 0))
	var duration_changed := not is_equal_approx(float(document.get("bpm", 0.0)), float(document.get("_baseline_bpm", 0.0))) \
		or not is_equal_approx(float(document.get("_length_beats", 0.0)), float(document.get("_baseline_length_beats", 0.0)))
	return {"changed": changed, "total": total, "duration_changed": duration_changed,
		"will_inherit": not duration_changed and Revision.inherits(changed, total)}


static func _revision_changes(document: Dictionary) -> Dictionary:
	var original: Dictionary = document.get("_revision", {}).duplicate()
	for index: int in document.get("_changes", {}):
		var note: Dictionary = document.notes[index]
		var baseline: Array = original.get(index, [note._original_midi, note._tick, note._end_tick])
		if _note_signature(note) == baseline: original.erase(index)
		else: original[index] = baseline
	return original


static func _note_signature(note: Dictionary) -> Array:
	return [note.midi, note._tick, note._end_tick]


static func read_history_id(path: String) -> String:
	if path.get_extension().to_lower() not in ["mid", "midi"]: return ""
	return Record.read_history_id(path)


static func save(document: Dictionary, history_id: String = "", confirm_new_record := false, pin_history := false) -> Dictionary:
	if not document.get("ok", false): return _failure("MIDI_EDIT_WRITE", "editor.metadata.write_error")
	var path: String = document.path
	var id := str(document.get("history_id", history_id))
	# A copy may move away from the catalog path or .original companion that supplied its ID.
	var pin_copy: bool = pin_history and not id.is_empty() and not document.notes.is_empty()
	if not document.get("dirty", false) and not pin_copy: return {"ok": true, "path": path, "history_id": id}
	var change := record_change(document)
	if (change.duration_changed or document.get("_staged", false)) and id.is_empty(): id = "score:" + str(document["_source_hash"])
	var policy := {}
	if not id.is_empty():
		if not Revision.valid_id(id): return _failure("MIDI_EDIT_HISTORY", "editor.metadata.write_error")
		if not change.will_inherit and not confirm_new_record:
			return _failure("MIDI_EDIT_HISTORY", "editor.musicxml.record_confirmation")
		policy = {"id": id, "inherits": change.will_inherit, "notes": _revision_changes(document),
			"baseline_total": change.total, "removed": document["_removed_count"], "duration_changed": change.duration_changed}
	var result := _save_to(document, path, true, policy, not pin_history)
	if result.ok:
		document.clear()
		document.merge(result.document)
	return result


static func save_copy(document: Dictionary, path: String, replace_confirmed := false) -> Dictionary:
	var destination := ProjectSettings.globalize_path(path).simplify_path()
	if destination == str(document.get("path", "")).simplify_path():
		return _failure("MIDI_EDIT_EXISTS", "library.file_exists")
	return _save_to(document, destination, replace_confirmed)


static func preview_input(document: Dictionary) -> PackedByteArray:
	return _patched_bytes(document) if document.get("ok", false) else PackedByteArray()


static func preview_track(bytes: PackedByteArray, path: String, track_id: String) -> Dictionary:
	return Midi.preview_track(bytes, path, track_id)


static func _parse_document(path: String, input: PackedByteArray) -> Dictionary:
	var receipt := Record.split(input)
	var reader := Midi.Reader.new(receipt.music)
	var header := Midi._read_header(reader)
	if not header.ok: return header
	var tracks: Array[Dictionary] = []
	var meters: Array[Dictionary] = []
	var track_layout: Array[Dictionary] = []
	var track_names := PackedStringArray()
	var used_channels := {}
	var end_tick := 0
	var track_count: int = header.track_count
	for track_index in track_count:
		var chunk_start := reader.position + 8
		var chunk := Midi._read_track_chunk(reader, track_index)
		if not chunk.ok: return chunk
		var track := Midi._parse_track(chunk.bytes, track_index, true)
		if not track.ok: return track
		track["file_offset"] = chunk_start
		track["file_end"] = reader.position
		tracks.append(track)
		track_layout.append({"start": chunk_start, "end": reader.position})
		track_names.append(track.name)
		if track.editor_track_channel >= 0: used_channels[track.editor_track_channel] = true
		for event: Dictionary in track.events:
			if event.channel >= 0: used_channels[event.channel] = true
		end_tick = maxi(end_tick, int(track.end_tick))
		for meter: Dictionary in track.meters:
			meter["order"] = meters.size()
			meters.append(meter)
	Midi.NoteOwnership.resolve(tracks)
	var meter_info := Midi._read_meter(meters, int(header.division))
	if not str(meter_info.reason).is_empty(): return _failure("MIDI_METER", str(meter_info.reason))
	var meter_map: Array = meter_info.map
	var measure := 1
	for index in meter_map.size():
		if index > 0:
			var previous: Dictionary = meter_map[index - 1]
			var beats_per_measure: float = previous.numerator * 4.0 / previous.denominator
			measure += ceili(float(meter_map[index].beat - previous.beat) / beats_per_measure - 0.000001)
		meter_map[index]["measure"] = measure
	var unsafe_channels := _unsafe_channels(tracks)
	var notes := _make_notes(tracks, int(header.division), meter_map, unsafe_channels)
	var key_events := _unpaired_key_events(tracks, notes)
	for note: Dictionary in notes:
		if not note.editable: continue
		for event: Dictionary in key_events.get((int(note._port) * 16 + int(note._channel)) * 128 + int(note.midi), []):
			if _contains_event(note, event):
				note.editable = false
				note.structural_editable = false
				break
	var digest := Revision.digest(input)
	var length := Midi._song_length(float(end_tick) / int(header.division), meter_map)
	var result := {"ok": true, "path": path, "notes": notes, "dirty": false, "_source": input,
		"_source_hash": digest, "_changes": {}, "_key_events": key_events, "_revision": {}, "_tracks": track_layout,
		"_track_names": track_names, "_used_channels": used_channels,
		"_division": int(header.division), "_unsafe_channels": unsafe_channels, "_staged": false,
		"_length_beats": length, "_baseline_length_beats": length, "_baseline_note_total": notes.size(), "_removed_count": 0}
	result["_removable_tracks"] = TrackLayout.removable(tracks)
	result["_part_ids"] = TrackLayout.part_ids(tracks)
	result["_original_metadata_part_ids"] = result["_part_ids"]
	result["_source_slots"] = range(tracks.size())
	result["_track_keys"] = TrackLayout.stored_keys(receipt.get("track_ledger")) if receipt.get("total", -1) == notes.size() else {}
	result["_last_label_slot"] = TrackLayout.last_label_slot(path)
	result.merge(_tempo_data(tracks, not notes.is_empty()))
	result["_baseline_bpm"] = result.bpm
	if receipt.has("id") and receipt.total == notes.size():
		result["history_id"] = receipt.id
		if receipt.has("notes"):
			result["_revision"] = receipt.notes
			result["_baseline_note_total"] = receipt.baseline_total
			result["_removed_count"] = receipt.removed
		else:
			for index: int in receipt.pitches:
				result["_revision"][index] = [receipt.pitches[index], notes[index]._tick, notes[index]._end_tick]
	elif receipt.found: result["history_id"] = "score:" + digest
	result["_track_record_ledger"] = TrackRevision.open(receipt.get("track_ledger", {}) if receipt.get("total", -1) == notes.size() else {}, notes, TrackRevision.added_rows(result._revision), result._removed_count, result._track_keys)
	return result


static func _tempo_data(tracks: Array[Dictionary], has_notes: bool) -> Dictionary:
	var tempos: Array[Dictionary] = []
	var initial := 500000
	var has_initial := false
	var fingerings: Array[Dictionary] = []
	for track: Dictionary in tracks:
		if track.tempos.is_empty(): continue
		for tempo: Dictionary in track.tempos:
			if int(tempo.tick) == 0:
				initial = int(tempo.micros)
				has_initial = true
			tempos.append({"micros": int(tempo.micros), "offset": int(track.file_offset + tempo.payload_offset)})
		if not track.has("fingering_offsets"): continue
		var metadata: Dictionary = track.fingering_offsets
		fingerings.append({"start": int(track.file_offset), "end": int(track.file_end), "marker_start": int(track.file_offset + metadata.start),
			"marker_end": int(track.file_offset + metadata.end), "digest": int(track.file_offset + metadata.digest)})
	return {"bpm": MICROS_PER_MINUTE / initial, "tempo_editable": has_initial and has_notes,
		"_base_micros": initial, "_tempos": tempos, "_tempo_edits": {}, "_tempo_fingerings": fingerings}


static func _unsafe_channels(tracks: Array[Dictionary]) -> Dictionary:
	var unsafe := {}
	var checked := {}
	for track: Dictionary in tracks:
		for channel: int in track.channels:
			var part: Dictionary = track.channels[channel]
			for port: int in part.get("ports", {}):
				var route := port * 16 + channel
				if not str(part.reason).is_empty(): unsafe[route] = true
				if checked.has(route): continue
				checked[route] = true
				if Midi._channel_pitch_changes(tracks, channel, [port]).any(func(change: Dictionary) -> bool: return int(change.coarse) != 0):
					unsafe[route] = true
	return unsafe


static func _make_notes(tracks: Array[Dictionary], division: int, meters: Array, unsafe: Dictionary) -> Array[Dictionary]:
	var notes: Array[Dictionary] = []
	for track: Dictionary in tracks:
		var part_name := str(track.name)
		if part_name.is_empty(): part_name = Locale.message("音轨 %d", int(track.index) + 1)
		for channel: int in track.channels:
			var part: Dictionary = track.channels[channel]
			var part_id := "midi-track-%d-channel-%d" % [track.index, channel]
			for source: Dictionary in part.notes:
				var route := int(source.port) * 16 + channel
				var paired: bool = channel != 9 and not unsafe.has(route) and (not track.has_gil2 or track.has("fingering_offsets"))
				var midi := int(source.midi)
				var off := int(source.get("off_offset", -1))
				var release_track := int(source.get("release_track", track.index))
				var beat := float(source.tick) / division
				var fingering: Dictionary = track.get("fingering_edits", {}).get(source.midi_source_note_id, {})
				if source.has("string"): fingering = {"string": source.string, "fret": source.fret}
				notes.append({"part_id": part_id, "part_name": part_name, "measure": str(_measure_at(beat, meters)),
					"midi": midi, "pitch": _pitch_name(midi), "editable": paired and off >= 0,
					"structural_editable": paired and off >= 0,
					"_reencode_pitch": track.has_gil2 or release_track != track.index or source.has("string"),
					"source_note_id": int(source.midi_source_note_id), "beat": beat,
					"_position": fingering, "_velocity": int(source.get("velocity", 90)),
					"duration_beats": float(source.end_tick - source.tick) / division,
					"_original_midi": midi, "_port": int(source.port), "_channel": channel, "_track": track.index,
					"_tick": int(source.tick), "_end_tick": int(source.end_tick),
					"_gil1_offset": int(source.get("gil1_offset", -1)),
					"_on": int(track.file_offset) + int(source.on_offset),
					"_off": int(tracks[release_track].file_offset) + off if off >= 0 else -1,
					"_release_track": release_track, "_release_data": source.get("release_data", PackedByteArray())})
	notes.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return a._on < b._on)
	for index in notes.size(): notes[index]["index"] = index
	return notes


static func _measure_at(beat: float, meters: Array) -> int:
	var active: Dictionary = meters[0]
	for meter: Dictionary in meters:
		if float(meter.beat) > beat: break
		active = meter
	var beats_per_measure: float = active.numerator * 4.0 / active.denominator
	return int(active.measure) + floori((beat - float(active.beat)) / beats_per_measure)


static func _unpaired_key_events(tracks: Array[Dictionary], notes: Array[Dictionary]) -> Dictionary:
	var paired := {}
	for note: Dictionary in notes:
		paired[note._on] = true
		if int(note._off) >= 0: paired[note._off] = true
	var result := {}
	for track: Dictionary in tracks:
		for event: Dictionary in track.events:
			if not event.has("key_offset"): continue
			var offset := int(track.file_offset) + int(event.key_offset)
			if paired.has(offset): continue
			var key := (int(event.port) * 16 + int(event.channel)) * 128 + int(event.data[1])
			if not result.has(key): result[key] = []
			result[key].append({"tick": int(event.tick), "offset": offset})
	return result


static func _overlaps(a: Dictionary, b: Dictionary) -> bool:
	return _before(a._tick, a._on, b._end_tick, b._off) and _before(b._tick, b._on, a._end_tick, a._off)


static func _contains_event(note: Dictionary, event: Dictionary) -> bool:
	return _before(note._tick, note._on, event.tick, event.offset) and _before(event.tick, event.offset, note._end_tick, note._off)


static func _before(a_tick: int, a_offset: int, b_tick: int, b_offset: int) -> bool:
	return a_tick < b_tick or (a_tick == b_tick and a_offset < b_offset)


static func _pitch_name(midi: int) -> String:
	return PITCH_NAMES[midi % 12] + str(floori(float(midi) / 12.0) - 1)


static func _rewrite(document: Dictionary, track_index: int, change: Dictionary) -> Dictionary:
	var layouts: Array = document.get("_tracks", [])
	if track_index < 0 or track_index >= layouts.size(): return _failure("MIDI_EDIT_TRACK", READ_ONLY)
	var layout: Dictionary = layouts[track_index]
	var raw := _patched_bytes(document)
	var track_bytes := raw.slice(layout.start, layout.end)
	var track := Midi._parse_track(track_bytes, track_index, true, true)
	if not track.ok: return track
	if (track.has_gil2 and not track.has("fingering_offsets")) or track.editor_events.is_empty() \
			or not track.editor_events[-1].has("eot_end"):
		return _failure("MIDI_EDIT_TRACK", READ_ONLY)
	var index := int(change.get("note_index", -1))
	var note: Dictionary = document.notes[index] if index >= 0 else {}
	var inserting := note.is_empty()
	var removing := bool(change.get("remove", false))
	var candidate := note.duplicate()
	if inserting:
		candidate = {"midi": change.pitch, "_channel": change.channel, "_track": track_index,
			"_tick": change.tick, "_end_tick": int(change.tick) + int(change.duration)}
	else:
		if change.has("pitch"): candidate.midi = change.pitch
		if change.has("tick"): candidate._tick = change.tick
		if change.has("end_tick"): candidate._end_tick = change.end_tick
	if not removing and _conflicts(document, candidate, index): return _failure("MIDI_EDIT_OVERLAP", OVERLAP)
	var release_track := int(note.get("_release_track", track_index))
	var remote := release_track != track_index
	var local_edit := not remote or removing or change.has("pitch") or change.has("tick") or change.has("position")
	var replacement: Dictionary
	if local_edit:
		replacement = _rewrite_track(track_bytes, track, note, candidate, change, int(layout.start))
	else:
		var ids := {}
		for event: Dictionary in track.editor_events:
			if event.has("note_id"): ids[event.note_id] = event.note_id
		replacement = {"ok": true, "bytes": track_bytes, "ids": ids}
	if not replacement.ok: return replacement
	var chunks := {track_index: replacement.bytes}
	if remote and (removing or change.has("pitch") or change.has("end_tick")):
		var release_layout: Dictionary = layouts[release_track]
		var release_bytes := raw.slice(release_layout.start, release_layout.end)
		var release := Midi._parse_track(release_bytes, release_track, true, true)
		if not release.ok: return release
		if (release.has_gil2 and not release.has("fingering_offsets")) or release.editor_events.is_empty() \
				or not release.editor_events[-1].has("eot_end"):
			return _failure("MIDI_EDIT_TRACK", READ_ONLY)
		var release_note := {"_off": note._off}
		var release_change := {}
		for field: String in ["pitch", "end_tick", "remove"]:
			if change.has(field): release_change[field] = change[field]
		var rewritten := _rewrite_track(release_bytes, release, release_note, candidate, release_change, int(release_layout.start))
		if not rewritten.ok: return rewritten
		chunks[release_track] = rewritten.bytes
	var output := PackedByteArray()
	var next_byte := 0
	var edited_slots := chunks.keys()
	edited_slots.sort()
	for edited_slot: int in edited_slots:
		var chunk: Dictionary = layouts[edited_slot]
		output.append_array(raw.slice(next_byte, int(chunk.start) - 8))
		output.append_array(Midi._track_chunk_bytes(chunks[edited_slot]))
		next_byte = int(chunk.end)
	output.append_array(raw.slice(next_byte))
	if output.size() > Midi.MAX_FILE_BYTES: return _failure("SCORE_SIZE", "文件超过 16 MB，请拆分曲谱。")
	var updated := _parse_document(document.path, output)
	if not updated.ok: return updated
	var selection := _stage_revision(document, updated, replacement, track_index, index, candidate, removing)
	if not selection.ok: return selection
	if change.has("position") and not _verified_position(output, document.path, updated.notes[selection.note_index], change.position):
		return _failure("MIDI_EDIT_FINGERING", "此弦品无法用于所选音符。")
	document.clear()
	document.merge(updated)
	return selection


static func _conflicts(document: Dictionary, candidate: Dictionary, note_index: int) -> bool:
	for other: Dictionary in document.notes:
		if int(other.index) == note_index or other._channel != candidate._channel or other.midi != candidate.midi \
				or other._port != candidate.get("_port", 0): continue
		if int(candidate._tick) < int(other._end_tick) and int(other._tick) < int(candidate._end_tick): return true
	var key := (int(candidate.get("_port", 0)) * 16 + int(candidate._channel)) * 128 + int(candidate.midi)
	for event: Dictionary in document["_key_events"].get(key, []):
		if int(event.tick) >= int(candidate._tick) and int(event.tick) <= int(candidate._end_tick): return true
	return false


static func _rewrite_track(bytes: PackedByteArray, track: Dictionary, note: Dictionary, candidate: Dictionary,
		change: Dictionary, file_offset: int) -> Dictionary:
	var source: Array = track.editor_events
	var eot: Dictionary = source[-1]
	var events: Array[Dictionary] = []
	var on_offset := int(note.get("_on", -1)) - file_offset
	var off_offset := int(note.get("_off", -1)) - file_offset
	var gil1_offset := int(note.get("_gil1_offset", -1))
	var note_id := int(note.get("source_note_id", 0))
	var edits: Dictionary = track.fingering_edits.duplicate()
	var removing := bool(change.get("remove", false))
	var previous_original_tick := 0
	for i in range(source.size() - 1):
		var event: Dictionary = source[i]
		event["original_delta"] = int(event.tick) - previous_original_tick
		previous_original_tick = int(event.tick)
		if track.has_gil2 and event.offset == track.edits_offset: continue
		var is_note_event: bool = event.body == on_offset or event.body == off_offset
		if event.offset == gil1_offset and (removing or change.has("pitch")): continue
		if is_note_event and removing: continue
		var data := bytes.slice(event.body, int(source[i + 1].offset))
		if is_note_event and change.has("pitch"): data[0] = int(change.pitch)
		if not note.is_empty() and change.has("tick"):
			if event.offset == gil1_offset:
				event.tick = change.tick
				event.order = Midi.MAX_EVENTS + 1
			elif event.body == on_offset:
				event.tick = change.tick
				event.order = Midi.MAX_EVENTS + 2
		if event.body == off_offset and change.has("end_tick"):
			event.tick = change.end_tick
			event.order = -1
		event["data"] = data
		events.append(event)
	if note.is_empty():
		events.append({"tick": candidate._tick, "order": Midi.MAX_EVENTS + 1, "status": 0x90 | int(candidate._channel),
			"data": PackedByteArray([candidate.midi, change.velocity]), "note_id": 0})
		events.append({"tick": candidate._end_tick, "order": -1, "status": 0x80 | int(candidate._channel),
			"data": PackedByteArray([candidate.midi, 0])})
	if removing or change.has("pitch"): edits.erase(note_id)
	if change.has("position"): edits[note_id] = change.position
	events.sort_custom(Midi._event_before)
	var last_tick := 0
	var running_status := 0
	var written := PackedByteArray()
	var remapped := {}
	for event: Dictionary in events:
		var delta := int(event.tick) - last_tick
		if delta > MAX_DELTA: return _failure("MIDI_EDIT_TIMING", READ_ONLY)
		var status := int(event.status)
		if delta == int(event.get("original_delta", -1)):
			written.append_array(bytes.slice(event.offset, event.status_offset))
		else: written.append_array(Midi._vlq(delta))
		if running_status != status or int(event.get("status_offset", -1)) < int(event.get("body", 0)):
			written.append(status)
		written.append_array(event.data)
		running_status = status if status < 240 else 0
		last_tick = int(event.tick)
		if event.has("note_id"): remapped[int(event.note_id)] = remapped.size() + 1
	var final_tick := maxi(last_tick, int(eot.tick))
	if final_tick - last_tick > MAX_DELTA: return _failure("MIDI_EDIT_TIMING", READ_ONLY)
	var trailer := bytes.slice(eot.offset, eot.status_offset) if last_tick == previous_original_tick else Midi._vlq(final_tick - last_tick)
	trailer.append(eot.status)
	trailer.append_array(bytes.slice(eot.body))
	if not edits.is_empty():
		var payload := Midi.FINGERING_EDITS_MAGIC.to_ascii_buffer() + Midi._sha256(written + trailer)
		var sorted_ids := edits.keys()
		sorted_ids.sort_custom(func(a: int, b: int) -> bool: return int(remapped.get(a, 0)) < int(remapped.get(b, 0)))
		for old_id: int in sorted_ids:
			if not remapped.has(old_id): return _failure("MIDI_EDIT_FINGERING", READ_ONLY)
			var position: Dictionary = edits[old_id]
			payload.append_array(Midi._be(int(remapped[old_id]), 3))
			payload.append_array(PackedByteArray([position.string, position.fret]))
		written.append_array(PackedByteArray([0, 255, 127]) + Midi._vlq(payload.size()) + payload)
	return {"ok": true, "bytes": written + trailer, "ids": remapped}


static func _stage_revision(document: Dictionary, updated: Dictionary, replacement: Dictionary, track_index: int,
		index: int, candidate: Dictionary, removing: bool) -> Dictionary:
	var inserting := index < 0
	var lookup := {}
	for note: Dictionary in updated.notes: lookup[Vector2i(note._track, note.source_note_id)] = note
	var expected_total: int = document.notes.size() + (1 if inserting else (-1 if removing else 0))
	if lookup.size() != expected_total: return _failure("MIDI_EDIT_OVERLAP", OVERLAP)
	var selected := -1
	var old_revision := _revision_changes(document)
	var baseline := {}
	var removed: int = document["_removed_count"]
	for old: Dictionary in document.notes:
		var is_selected: bool = old.index == index
		var original: Array = old_revision.get(old.index, _note_signature(old))
		if is_selected and removing:
			if not original.is_empty(): removed += 1
			continue
		var ordinal: int = old.source_note_id if int(old._track) != track_index else int(replacement.ids.get(old.source_note_id, -1))
		var next: Dictionary = lookup.get(Vector2i(old._track, ordinal), {})
		if not _valid_rewrite_note(next, candidate if is_selected else old): return _failure("MIDI_EDIT_OVERLAP", OVERLAP)
		if next._release_track != old._release_track: return _failure("MIDI_EDIT_OVERLAP", OVERLAP)
		if not is_selected and (next._release_data != old._release_data or next._position != old._position):
			return _failure("MIDI_EDIT_OVERLAP", OVERLAP)
		if _note_signature(next) != original: baseline[next.index] = original
		if is_selected: selected = next.index
	if inserting:
		var next: Dictionary = lookup.get(Vector2i(track_index, int(replacement.ids.get(0, -1))), {})
		if not _valid_rewrite_note(next, candidate) or int(next._off) < 0: return _failure("MIDI_EDIT_OVERLAP", OVERLAP)
		baseline[next.index] = []
		selected = next.index
	_stage_document(document, updated, baseline, removed)
	return {"ok": true, "note_index": selected}


static func _stage_document(document: Dictionary, updated: Dictionary, baseline: Dictionary, removed: int) -> void:
	updated["_source_hash"] = document["_source_hash"]
	updated["_baseline_length_beats"] = document["_baseline_length_beats"]
	updated["_baseline_bpm"] = document["_baseline_bpm"]
	updated["_baseline_note_total"] = document["_baseline_note_total"]
	updated["_removed_count"] = removed
	updated["_revision"] = baseline
	updated["_staged"] = true
	updated.dirty = true
	for field: String in ["history_id", "_track_list_edited", "_added_tracks", "_track_record_ledger", "_source_slots",
			"_track_keys", "_original_metadata_part_ids"]:
		if document.has(field): updated[field] = document[field]


static func _valid_rewrite_note(next: Dictionary, expected: Dictionary) -> bool:
	return not next.is_empty() and next._channel == expected._channel and next._port == expected.get("_port", 0) \
		and _note_signature(next) == _note_signature(expected)


static func _verified_position(bytes: PackedByteArray, path: String, note: Dictionary, position: Dictionary) -> bool:
	var track := Midi.preview_track(bytes, path, note.part_id)
	for item: Dictionary in track.get("notes", []):
		if int(item.midi_source_note_id) == int(note.source_note_id):
			return item.string == position.string and item.fret == position.fret
	return false


static func _save_to(document: Dictionary, path: String, replace_confirmed: bool, policy := {}, remap_companion := false) -> Dictionary:
	if not document.get("ok", false): return _failure("MIDI_EDIT_WRITE", "editor.metadata.write_error")
	if path.get_extension().to_lower() not in ["mid", "midi"]: return _failure("MIDI_EDIT_FORMAT", "score.unsupported_format")
	var directory := DirAccess.open(path.get_base_dir())
	if directory == null or directory.is_link(path.get_file()) or directory.dir_exists(path.get_file()):
		return _failure("MIDI_EDIT_WRITE", "editor.metadata.write_error")
	var exists := FileAccess.file_exists(path)
	if exists and not replace_confirmed: return _failure("MIDI_EDIT_EXISTS", "library.file_exists")
	var source: String = document.path
	if FileAccess.get_sha256(source) != document["_source_hash"]: return _failure("MIDI_EDIT_CHANGED", "editor.metadata.changed")
	var previous_hash := FileAccess.get_sha256(path) if exists else ""
	var notes: Array = document.notes
	var output := _patched_bytes(document)
	var parsed := _parse_document(path, output)
	if not parsed.ok: return parsed
	var new_notes: Array = parsed.notes
	if new_notes.size() != notes.size(): return _failure("MIDI_EDIT_OVERLAP", OVERLAP)
	for index in notes.size():
		if not _same_interval(notes[index], new_notes[index]): return _failure("MIDI_EDIT_OVERLAP", OVERLAP)
	if not is_equal_approx(float(document.bpm), float(parsed.bpm)):
		return _failure("MIDI_EDIT_TEMPO", TEMPO_ERROR)
	var history_id := ""
	if not policy.is_empty():
		history_id = policy.id
		var baseline: Dictionary = policy.notes
		var baseline_total: int = policy.baseline_total
		var removed: int = policy.removed
		var ledger := TrackRevision.for_save(document, baseline, history_id, not policy.inherits, policy.duration_changed, document._track_keys)
		var receipt_ledger := ledger.duplicate()
		var keys: Dictionary = document._track_keys
		if not keys.is_empty(): receipt_ledger["track_keys"] = keys
		parsed["_track_keys"] = keys
		if not policy.inherits:
			history_id = "score:" + ("gugu-groove-midi-revision\n" + history_id + "\n" + Revision.digest(output)).sha256_text()
			baseline = {}
			baseline_total = notes.size()
			removed = 0
		output = Record.attach(output, history_id, notes.size(), baseline, baseline_total, removed, receipt_ledger)
		if output.is_empty() or output.size() > Midi.MAX_FILE_BYTES:
			return _failure("MIDI_EDIT_WRITE", "editor.metadata.write_error")
		parsed["_track_record_ledger"] = ledger
		parsed["_source"] = output
		parsed["_source_hash"] = Revision.digest(output)
		parsed["_revision"] = baseline
		parsed["_baseline_note_total"] = baseline_total
		parsed["_removed_count"] = removed
		parsed["history_id"] = history_id
	var temporary := path.get_base_dir().path_join(".score-midi-%d-%d.tmp" % [OS.get_process_id(), Time.get_ticks_usec()])
	var companion := document if remap_companion and document.get("_track_list_edited", false) else {}
	var result := _publish(temporary, path, output, exists, previous_hash, companion)
	if result.ok:
		result["document"] = parsed
		result["history_id"] = history_id
	return result


static func _patched_bytes(document: Dictionary) -> PackedByteArray:
	var raw: PackedByteArray = Record.split(document["_source"]).music
	var output := raw.duplicate()
	var notes: Array = document.notes
	for index: int in document["_changes"]:
		var note: Dictionary = notes[index]
		output[note._on] = int(note.midi)
		output[note._off] = int(note.midi)
	if not document["_tempo_edits"].is_empty(): _write_tempos(output, document)
	return output


static func _write_tempos(output: PackedByteArray, document: Dictionary) -> void:
	var edits: Dictionary = document["_tempo_edits"]
	for offset: int in edits:
		var payload := Midi._be(int(edits[offset]), 3)
		for byte in payload.size(): output[offset + byte] = payload[byte]
	for marker: Dictionary in document["_tempo_fingerings"]:
		var clean := output.slice(marker.start, marker.marker_start) + output.slice(marker.marker_end, marker.end)
		var digest := Midi._sha256(clean)
		for byte in digest.size(): output[int(marker.digest) + byte] = digest[byte]


static func _same_interval(old: Dictionary, updated: Dictionary) -> bool:
	return old.midi == updated.midi and old._on == updated._on and old._off == updated._off \
		and old._tick == updated._tick and old._end_tick == updated._end_tick


static func _publish(temporary: String, path: String, output: PackedByteArray, existed: bool, previous_hash: String,
		companion: Dictionary) -> Dictionary:
	var file := FileAccess.open(temporary, FileAccess.WRITE)
	if file == null: return _failure("MIDI_EDIT_WRITE", "editor.metadata.write_error")
	file.store_buffer(output)
	file.flush()
	var status := file.get_error()
	file.close()
	if status == OK:
		var current_exists := FileAccess.file_exists(path)
		if current_exists != existed or (existed and FileAccess.get_sha256(path) != previous_hash):
			DirAccess.remove_absolute(temporary)
			return _failure("MIDI_EDIT_CHANGED", "editor.metadata.changed")
		if companion.is_empty(): status = DirAccess.rename_absolute(temporary, path)
		else:
			var issue := TrackMetadata.publish(temporary, path, original_metadata_track_ids(companion), metadata_track_map(companion))
			if not issue.is_empty():
				DirAccess.remove_absolute(temporary)
				return _failure("MIDI_EDIT_TRACK", issue)
	if status != OK:
		DirAccess.remove_absolute(temporary)
		return _failure("MIDI_EDIT_WRITE", "editor.metadata.write_error")
	return {"ok": true, "path": path}


static func _failure(code: String, key: String) -> Dictionary:
	return ScoreIssue.failure(code, key)
