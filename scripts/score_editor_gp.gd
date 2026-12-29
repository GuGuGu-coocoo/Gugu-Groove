extends "res://scripts/gp_record_reader.gd"
## A GP7/8 archive stores reusable written-note, beat, voice and bar records.
## Fork the records referenced by a changed occurrence, leaving the other
## occurrences and all opaque archive members intact.

const SongMetadata := preload("res://scripts/song_metadata.gd")
const Tempo := preload("res://scripts/score_editor_gp_tempo.gd")
const Rhythm := preload("res://scripts/score_editor_gp_rhythm.gd")
const GuitarTechniques := preload("res://scripts/score_editor_gp_techniques.gd")
const Links := preload("res://scripts/score_editor_gp_links.gd")
const TrackLayout := preload("res://scripts/score_editor_gp_track_layout.gd")
const TrackMetadata := preload("res://scripts/score_editor_track_metadata.gd")
const Backing := preload("res://scripts/external_backing.gd")
const RepeatEditor := preload("res://scripts/score_editor_gp_repeats.gd")
const RepeatMarks := preload("res://scripts/score_editor_repeats.gd")
const MeasureEditor := preload("res://scripts/score_editor_gp_measure_edit.gd")
const Tuplets := preload("res://scripts/score_editor_tuplets.gd")
const UNSUPPORTED := "editor.gp.unsupported"
const READ_ERROR := "editor.gp.read_error"
const PITCH_ERROR := "editor.gp.pitch_error"
const TEMPO_ERROR := "score_editor.midi_tempo_error"
const CHANGED := "editor.metadata.changed"
const WRITE_ERROR := "editor.metadata.write_error"
const COLLECTIONS := {"Tracks": "Track", "MasterBars": "MasterBar", "Bars": "Bar", "Voices": "Voice", "Beats": "Beat",
	"Notes": "Note", "Rhythms": "Rhythm"}
const REFERENCES := {"MasterTrack": "Tracks", "MasterBars": "Bars", "Bars": "Voices", "Voices": "Beats", "Beats": "Notes"}
const PITCH_FIELDS := ["ConcertPitch", "TransposedPitch"]
const NOTE_PROPERTIES := ["Midi", "String", "Fret"] + PITCH_FIELDS
const PITCH_CLASSES := {"C": 0, "D": 2, "E": 4, "F": 5, "G": 7, "A": 9, "B": 11}
const SHARP_STEPS := ["C", "C", "D", "D", "E", "F", "F", "G", "G", "A", "A", "B"]
const FLAT_STEPS := ["C", "D", "D", "E", "E", "F", "G", "G", "A", "A", "B", "B"]
const ALTERED := [1, 3, 6, 8, 10]
const ACCIDENTALS := {"": 0, "#": 1, "b": -1, "x": 2, "##": 2, "bb": -2}
const OCCUPIED := "editor.notes.occupied"
const STRUCTURE := "editor.notes.structure_unavailable"


static func open_score(path: String) -> Dictionary:
	if path.get_extension().to_lower() != "gp": return _failure(UNSUPPORTED)
	var absolute := ProjectSettings.globalize_path(path)
	var source := _read_source(absolute)
	if source.is_empty(): return _failure(READ_ERROR)
	var archive := _read_archive(absolute)
	if not archive.has(GPIF): return _failure(UNSUPPORTED)
	var parsed := _parse(archive[GPIF])
	if not parsed.get("ok", false): return parsed
	parsed.merge({"path": absolute, "dirty": false, "_source": source, "_archive": archive}, true)
	if archive.has(AudioTimeline.MEMBER):
		var timeline := AudioTimeline.decode(archive[AudioTimeline.MEMBER], archive[GPIF])
		if not timeline.is_empty(): parsed["_audio_timeline"] = timeline
	parsed["_original_track_refs"] = _track_refs(parsed)
	parsed["_track_record_keys"] = _record_keys_for_open(parsed, archive, archive[GPIF])
	var ledger := {}
	if archive.has(HISTORY_MEMBER):
		var revision := _decode_history(archive[HISTORY_MEMBER], archive[GPIF])
		if revision.get("total", -1) == parsed["notes"].size():
			parsed["history_id"] = revision["id"]
			ledger = revision.get("track_ledger", {})
			if revision.has("changed"):
				parsed["_revision"] = revision.changed
				parsed["_baseline_note_total"] = revision.baseline_total
				parsed["_removed_count"] = revision.removed
			else:
				for index: int in revision.pitches:
					parsed["_revision"][index] = [revision.pitches[index], parsed.notes[index].duration_beats, parsed.notes[index]._offset_units]
		else:
			parsed["history_id"] = "score:" + Revision.digest(source)
	parsed["_track_record_ledger"] = TrackRevision.open(ledger, parsed.notes, TrackRevision.added_rows(parsed._revision), parsed._removed_count, track_record_keys(parsed))
	TrackRevision.begin(parsed)
	return parsed


static func can_rename_track(document: Dictionary, track_id: String) -> bool:
	return not _track_name_field(document, track_id).is_empty()


static func rename_track(document: Dictionary, track_id: String, name: String) -> Dictionary:
	name = name.strip_edges()
	if name.is_empty(): return _failure(STRUCTURE)
	var serialized := _serialize_edits(document) if document.get("ok", false) else {}
	if not serialized.get("ok", false): return _failure(STRUCTURE)
	var field := _track_name_field(serialized.parsed, track_id)
	if field.is_empty(): return _failure(STRUCTURE)
	if field.text == name: return {"ok": true, "track_id": track_id}
	var xml := _replace(serialized.xml, 0, serialized.xml.size(), [_replacement(field, name.xml_escape())])
	var updated := _parse(xml)
	if not updated.get("ok", false) or updated.notes.size() != document.notes.size() \
			or _track_name_field(updated, track_id).get("text", "") != name: return _failure(STRUCTURE)
	for i in updated.notes.size():
		var old: Dictionary = serialized.parsed.notes[i]
		var row: Dictionary = updated.notes[i]
		if row.part_id != old.part_id or not _same_signature(_signature(row), _signature(old)) \
				or int(row.paper_string) != int(old.get("_assigned_string", old.paper_string)):
			return _failure(STRUCTURE)
	_stage_document(document, updated, xml, _revision_changes(document), document._removed_count)
	document["_track_list_edited"] = true
	return {"ok": true, "track_id": track_id}


static func working_tracks(document: Dictionary, source_tracks: Array) -> Array:
	if not document.get("ok", false): return source_tracks
	var original: PackedInt32Array = document._original_track_refs
	var previous := {}
	for track: Dictionary in source_tracks: previous[track.get("id", "")] = track
	var tracks := []
	var current := _track_refs(document)
	for slot in current.size():
		var id := "gp-track-%d" % slot
		var source: int = document.get("_copied_track_refs", {}).get(current[slot], current[slot])
		var old_slot := original.find(source)
		var track: Dictionary = previous.get("gp-track-%d" % old_slot, {})
		var name := _field(document._index.groups.Tracks[current[slot]], "Name")
		if track.is_empty():
			track = {"notes": [], "playable": false, "editor_empty_track": true,
				"tuning": PackedInt32Array([40, 45, 50, 55, 59, 64]), "string_count": 6, "program": 24}
		tracks.append(track.merged({"id": id, "name": name if not name.is_empty() else track.get("name", id),
			"source_track_index": slot, "editor_gp_track_ref": current[slot]}, true))
	return tracks


static func repeat_context(document: Dictionary, _backing: Dictionary = {}) -> Dictionary:
	if not document.get("ok", false): return {}
	var xml: PackedByteArray = document.get("_staged_xml", document._archive[GPIF])
	var layout := RepeatEditor.read(xml, document._index.groups.MasterBars)
	return {"count": layout.bars.size(), "marks": layout.marks} if not layout.is_empty() else {}


static func set_repeat_marks(document: Dictionary, marks: Dictionary, original_backing: Dictionary) -> Dictionary:
	if not document.get("ok", false) or not RepeatMarks.valid(marks):
		return _failure(STRUCTURE)
	var written := _serialize_edits(document)
	if not written.ok: return written
	var layout := RepeatEditor.read(written.xml, written.parsed._index.groups.MasterBars)
	var normalized := RepeatEditor.normalize(marks)
	var patches: Variant = RepeatEditor.patches(layout, normalized)
	if patches == null: return _failure(STRUCTURE)
	if patches.is_empty(): return {"ok": true, "index": -1}
	var xml := _replace(written.xml, 0, written.xml.size(), patches)
	var changed := _parse(xml)
	if not changed.ok or not _same_written_notes(written.parsed, changed) \
			or RepeatEditor.read(xml, changed._index.groups.MasterBars).get("marks", {}) != normalized:
		return _failure(STRUCTURE)
	var timing := _project_timing(document, xml, {}, original_backing)
	var initial := _duration_seconds(original_backing)
	if timing.is_empty() or initial <= 0.0: return _failure(STRUCTURE)
	_stage_timing_change(document, written.parsed, changed, xml, float(timing.seconds), initial)
	AudioTimeline.stage(document, original_backing)
	return {"ok": true, "index": -1}


static func measure_settings(document: Dictionary, bar: int, _part: String, _backing: Dictionary) -> Dictionary:
	if not document.get("ok", false): return {}
	var written := _serialize_edits(document)
	if not written.ok: return {}
	var context := _measure_options(written, bar)
	if context.is_empty(): return {}
	var selected: Dictionary = context.tempo.get("selected", {})
	var meter: Vector2i = context.meter.get("current", Vector2i(4, 4))
	var key: Vector2i = context.key.get("current", Vector2i.ZERO)
	var display := {"bpm": context.tempo.get("inherited", document.bpm),
		"numerator": meter.x, "denominator": meter.y, "key_fifths": key.x, "key_minor": key.y == 1}
	var change := {}
	for field: String in ["meter", "key"]:
		var record: Dictionary = context[field]
		if not record.is_empty() and record.current != record.previous: change[field] = record.current
	if not selected.is_empty(): change.bpm = float(selected.value) * float(selected.unit)
	return {"change": change, "display": display,
		"options": {"meter": not context.meter.is_empty(), "key": not context.key.is_empty(),
			"bpm": not context.tempo.is_empty(), "clear_bpm": selected.get("removable", true)}}


static func set_measure_settings(document: Dictionary, bar: int, _part: String, chosen: Dictionary, backing: Dictionary) -> Dictionary:
	if not document.get("ok", false): return _failure(STRUCTURE)
	var written := _serialize_edits(document)
	if not written.ok: return written
	var context := _measure_options(written, bar)
	if context.is_empty(): return _failure(STRUCTURE)
	for field: String in chosen:
		var option := "tempo" if field == "bpm" else field
		if not context.has(option) or context[option].is_empty(): return _failure(STRUCTURE)
	var groups: Dictionary = written.parsed._index.groups
	var state := _fork_state(written.xml, written.parsed._index)
	var patches: Array[Dictionary] = []
	var target_meter: Variant = chosen.get("meter", context.meter.get("previous"))
	var meter_changed := false
	if not context.meter.is_empty():
		if not target_meter is Vector2i: return _failure(STRUCTURE)
		if target_meter != context.meter.current:
			var meter_edits: Variant = _patch_meter(state, written.parsed, context.meter, target_meter)
			if meter_edits == null: return _failure(STRUCTURE)
			patches.append_array(meter_edits)
			meter_changed = true
	var target_key: Variant = chosen.get("key", context.key.get("previous"))
	if not context.key.is_empty():
		if not target_key is Vector2i or target_key.x not in range(-7, 8) or target_key.y not in [0, 1]: return _failure(STRUCTURE)
		if target_key != context.key.current:
			for measure: int in context.key.measures: patches.append_array(_patch_key(groups.MasterBars[measure], target_key))
	var value: Variant = chosen.get("bpm", 0.0)
	if not value is float and not value is int: return _failure(TEMPO_ERROR)
	var bpm := float(value)
	var tempo_changed := false
	if not context.tempo.is_empty():
		var patch: Variant = Tempo.measure_patch(context.tempo, bpm)
		if patch == null: return _failure(TEMPO_ERROR)
		if not patch.is_empty():
			patches.append(patch)
			tempo_changed = true
	if patches.is_empty(): return {"ok": true, "index": -1}
	var xml := _finish_forks(state, written.parsed._index, patches)
	var changed := _parse(xml)
	if not changed.ok or not _same_written_notes(written.parsed, changed): return _failure(STRUCTURE)
	if not context.key.is_empty() and _bar_key(changed._index.groups.MasterBars[bar]) != target_key: return _failure(STRUCTURE)
	if not context.meter.is_empty() and _bar_meter(changed._index.groups.MasterBars[bar]) != target_meter: return _failure(STRUCTURE)
	if tempo_changed and not _tempo_matches(xml, changed, bar, bpm): return _failure(TEMPO_ERROR)
	if meter_changed or tempo_changed:
		var timing := _project_timing(document, xml, {}, backing)
		var initial := _duration_seconds(backing)
		if timing.is_empty() or initial <= 0.0: return _failure(TEMPO_ERROR)
		_stage_timing_change(document, written.parsed, changed, xml, float(timing.seconds), initial)
		AudioTimeline.stage(document, backing)
	else: _stage_document(document, changed, xml, _revision_changes(document), document._removed_count)
	return {"ok": true, "index": -1}


static func edit_measure(document: Dictionary, bar: int, insert: bool, backing: Dictionary) -> Dictionary:
	if not document.get("ok", false) or bar < 0: return _failure(STRUCTURE)
	var boundary := Links.insert_bar.bind(bar, "") if insert else Links.measure_range.bind(bar, bar + 1, "", false)
	var written := _serialize_edits(document, -1, {}, boundary)
	if not written.ok: return written
	var parsed: Dictionary = written.parsed
	var index: Dictionary = parsed._index
	var masters: Dictionary = index.groups.MasterBars
	if not masters.has(bar) or (not insert and masters.size() == 1): return _failure(STRUCTURE)
	var labels := TrackMetadata.measure_labels(document, bar, insert)
	if labels.is_empty(): return _failure(STRUCTURE)
	var current: Dictionary = masters[bar]
	var repeats := RepeatEditor.read(written.xml, masters, true)
	var navigation := RepeatEditor.measure_plan(repeats, written.xml, bar, insert)
	if navigation.is_empty(): return _failure(STRUCTURE)
	var archive := TrackLayout.with_members(document._archive, document.get("_staged_members", {}))
	var layout := TrackLayout.measure_members(archive, written.xml, masters.size(), bar, insert)
	if layout.is_empty(): return _failure(STRUCTURE)
	var plan := MeasureEditor.patches(written.xml, masters.size(), bar, insert)
	if plan.is_empty(): return _failure(STRUCTURE)
	var state := _fork_state(written.xml, index)
	var edits: Array[Dictionary] = plan.edits
	edits.append_array(navigation.edits)
	if insert:
		var payload := _blank_measure_xml(state, parsed, masters[maxi(0, bar - 1)])
		if payload.is_empty(): return _failure(STRUCTURE)
		# GP's global pickup flag can describe only the first measure. Once
		# moved inside the score the short bar needs its own exact meter.
		if current.has("pickup_units"):
			var meter := _short_meter(current.pickup_units)
			if meter.is_empty(): return _failure(STRUCTURE)
			edits.append(_replacement(current.fields.Time, meter))
		edits.append({"from": current.begin, "to": current.begin, "bytes": payload.to_utf8_buffer()})
	else:
		edits.append({"from": current.begin, "to": current.end, "bytes": PackedByteArray()})
	var xml := _finish_forks(state, index, edits)
	var updated := _parse(xml)
	var delta := 1 if insert else -1
	if (not updated.ok or _track_refs(updated) != _track_refs(parsed)
			or updated._index.groups.MasterBars.size() != masters.size() + delta):
		return _failure(STRUCTURE)
	var ledger := _remap_measure_rows(document, parsed, updated, bar, insert)
	if ledger.is_empty(): return _failure(STRUCTURE)
	var projection := document.duplicate()
	AudioTimeline.stage(projection, backing, bar, insert, masters.size())
	var timing := _project_timing(projection, xml, layout.members)
	var initial := _duration_seconds(backing)
	if timing.is_empty() or initial <= 0.0: return _failure(STRUCTURE)
	if navigation.check_route:
		var previous := _project_timing(document, written.xml)
		if not RepeatEditor.same_route(previous.get("route", []), timing.route, bar, insert): return _failure(STRUCTURE)
	var scale := float(document.bpm) / maxf(float(document._baseline_bpm), 1.0)
	_stage_document(document, updated, xml, ledger.baseline, ledger.removed)
	if projection.has("_audio_timeline"): document["_audio_timeline"] = projection._audio_timeline
	document["_measure_labels"] = labels
	if not layout.members.is_empty():
		document["_staged_members"] = document.get("_staged_members", {}).merged(layout.members, true)
	document["_timeline_duration_changed"] = TrackRevision.compare_timeline(document, initial, float(timing.seconds) * scale)
	return {"ok": true, "index": -1}


static func _short_meter(units: int) -> String:
	for denominator: int in [4, 8, 16, 32]:
		var unit := roundi(float(Rhythm.UNITS * 4) / denominator)
		if units > 0 and units % unit == 0 and units <= unit * 64:
			return "%d/%d" % [roundi(float(units) / unit), denominator]
	return ""


static func _blank_measure_xml(state: Dictionary, document: Dictionary, previous: Dictionary) -> String:
	var time := _field(previous, "Time")
	var width := Rhythm.measure_units(time)
	var key: Variant = _bar_key(previous)
	if width <= 0 or key == null: return ""
	var bars := _references(previous, "Bars")
	if bars.size() != document._staves.size(): return ""
	for slot in bars.size():
		if bars[slot] < 0: continue
		var staff_bar: Dictionary = state.groups.Bars.get(bars[slot], {})
		var clef := _field(staff_bar, "Clef")
		if clef.is_empty(): clef = "G2"
		if clef not in ["G2", "F4", "C3", "C4", "Neutral"]: return ""
		var voices := _references(staff_bar, "Voices")
		if voices.is_empty(): return ""
		for lane in voices.size():
			if voices[lane] < 0: continue
			voices[lane] = _new_rest_voice(state, width)
			if voices[lane] < 0: return ""
		bars[slot] = _new_record(state, "Bars", "<Clef>%s</Clef><Voices>%s</Voices>" % [clef, _join_ids(voices)])
		if bars[slot] < 0: return ""
	return ("<MasterBar><Key><AccidentalCount>%d</AccidentalCount><Mode>%s</Mode><TransposeAs>%s</TransposeAs></Key>"
		+ "<Time>%s</Time><Bars>%s</Bars></MasterBar>\n") % [key.x, "Minor" if key.y else "Major",
			"Flats" if key.x < 0 else "Sharps", time, _join_ids(bars)]


static func _remap_measure_rows(document: Dictionary, written: Dictionary, changed: Dictionary, bar: int, insert: bool) -> Dictionary:
	var prior := _revision_changes(document)
	var baseline := {}
	var removed: int = document._removed_count
	var next := 0
	var delta := 1 if insert else -1
	for before: Dictionary in written.notes:
		var original: Array = prior.get(before.index, _signature(before))
		var measure: int = before._measure
		if not insert and measure == bar:
			if not original.is_empty(): removed += 1
			continue
		if next >= changed.notes.size(): return {}
		var after: Dictionary = changed.notes[next]
		var address: Vector4i = before.paper_address
		if measure >= bar: address.x += delta
		if (after.paper_address != address or before.part_id != after.part_id or before._route != after._route
				or not _same_signature(_signature(before), _signature(after), false)
				or int(after.paper_string) != int(before.get("_assigned_string", before.paper_string))): return {}
		if not _same_signature(original, _signature(after)): baseline[next] = original
		next += 1
	return {"baseline": baseline, "removed": removed} if next == changed.notes.size() else {}


static func _measure_options(written: Dictionary, bar: int) -> Dictionary:
	var groups: Dictionary = written.parsed._index.groups
	var bars: Dictionary = groups.MasterBars
	if bar < 1 or not bars.has(bar): return {}
	return {"meter": _run_of_bars(bars, bar, _bar_meter),
		"key": _run_of_bars(bars, bar, _bar_key),
		"tempo": Tempo.measure(written.xml, groups.MasterTrack[0], bars.size(), bar)}


static func _run_of_bars(bars: Dictionary, first: int, read: Callable) -> Dictionary:
	var current: Variant = read.call(bars[first])
	var previous: Variant = read.call(bars[first - 1])
	if current == null or previous == null: return {}
	var measures: Array[int] = [first]
	for ordinal in range(first + 1, bars.size()):
		if read.call(bars[ordinal]) != current: break
		measures.append(ordinal)
	return {"current": current, "previous": previous, "measures": measures}


static func _bar_key(bar: Dictionary) -> Variant:
	var fifths := _field(bar, "Key.AccidentalCount")
	var mode := _field(bar, "Key.Mode").to_lower()
	if not fifths.is_valid_int() or fifths.to_int() not in range(-7, 8) or mode not in ["major", "minor"]: return null
	return Vector2i(fifths.to_int(), int(mode == "minor"))


static func _patch_key(bar: Dictionary, key: Vector2i) -> Array[Dictionary]:
	var changes: Array[Dictionary] = [
		_replacement(bar.fields["Key.AccidentalCount"], str(key.x)),
		_replacement(bar.fields["Key.Mode"], "Minor" if key.y else "Major")]
	if key.x != 0 and _field(bar, "Key.TransposeAs") in ["Sharps", "Flats"]:
		changes.append(_replacement(bar.fields["Key.TransposeAs"], "Flats" if key.x < 0 else "Sharps"))
	return changes


static func _bar_meter(bar: Dictionary) -> Variant:
	var value := _field(bar, "Time")
	if Rhythm.measure_units(value) <= 0 or bar.get("irregular", false): return null
	var pieces := value.split("/")
	return Vector2i(pieces[0].to_int(), pieces[1].to_int())


static func _patch_meter(state: Dictionary, document: Dictionary, context: Dictionary, meter: Vector2i) -> Variant:
	var signature := "%d/%d" % [meter.x, meter.y]
	var new_width := Rhythm.measure_units(signature)
	if new_width <= 0: return null
	var changes: Array[Dictionary] = []
	var groups: Dictionary = state.groups
	for ordinal: int in context.measures:
		var master: Dictionary = groups.MasterBars[ordinal]
		var old_width := _measure_units(master)
		if old_width != new_width:
			if not _can_resize_meter(document, master, ordinal): return null
			var replacements := _resize_meter_voices(state, master, old_width, new_width)
			if replacements.is_empty(): return null
			changes.append(_replacement(master.fields.Bars, _join_ids(replacements)))
		changes.append(_replacement(master.fields.Time, signature))
	return changes


static func _can_resize_meter(document: Dictionary, master: Dictionary, ordinal: int) -> bool:
	if master.get("meter_landmarks", false) or master.has("pickup_units"): return false
	for record: Dictionary in document._index.groups.Tracks.values():
		if record.get("has_timed_automation", false) or record.get("timed_bars", {}).has(ordinal): return false
	for row: Dictionary in document._tempo_fields:
		if int(row.bar) == ordinal and not is_zero_approx(float(row.position)): return false
	return true


static func _resize_meter_voices(state: Dictionary, master: Dictionary, old_width: int, new_width: int) -> PackedInt32Array:
	var bars := _references(master, "Bars")
	for staff in bars.size():
		if bars[staff] < 0: continue
		var record: Dictionary = state.groups.Bars[bars[staff]]
		var voices := _references(record, "Voices")
		for slot in voices.size():
			if voices[slot] < 0: continue
			var resized := _resize_meter_voice(state, voices[slot], old_width, new_width)
			if resized < 0: return []
			voices[slot] = resized
		bars[staff] = _clone_record(state, "Bars", record, [_replacement(record.fields.Voices, _join_ids(voices))])
		if bars[staff] < 0: return []
	return bars


static func _resize_meter_voice(state: Dictionary, voice_id: int, old_width: int, new_width: int) -> int:
	var voice: Dictionary = state.groups.Voices[voice_id]
	var beats := _references(voice, "Beats")
	@warning_ignore("integer_division")
	var old_ticks := old_width * Rhythm.TICKS / Rhythm.UNITS
	@warning_ignore("integer_division")
	var new_ticks := new_width * Rhythm.TICKS / Rhythm.UNITS
	var width_ticks := 0
	var written_ticks := 0
	var keep := 0
	for i in beats.size():
		var beat: Dictionary = state.groups.Beats.get(beats[i], {})
		if beat.is_empty(): return -1
		var rhythm: Dictionary = state.groups.Rhythms.get(_source_id(_field(beat, "Rhythm")), {})
		var ticks := Rhythm.native_ticks(rhythm)
		if ticks <= 0 or rhythm.get("rhythm", {}).get("complex", false): return -1
		if beat.get("grace", false): ticks = 0
		width_ticks += ticks
		if (not beat.get("structural_beat", true) or not Rhythm.is_plain(rhythm)
				or not _references(beat, "Notes").is_empty()):
			written_ticks = width_ticks
			keep = i + 1
	if width_ticks != old_ticks or written_ticks > new_ticks: return -1
	beats.resize(keep)
	var rest_length := new_ticks - written_ticks
	var rests := Rhythm.native_rest(rest_length, "MF")
	if rest_length > 0 and rests.is_empty(): return -1
	for rest: Dictionary in rests:
		var beat := _write_beat(state, [], 0, Vector2i.ZERO, rest)
		if beat < 0: return -1
		beats.append(beat)
	return _clone_record(state, "Voices", voice, [_replacement(voice.fields.Beats, _join_ids(beats))])


static func _tempo_matches(xml: PackedByteArray, document: Dictionary, bar: int, bpm: float) -> bool:
	var groups: Dictionary = document._index.groups
	var verified := Tempo.measure(xml, groups.MasterTrack[0], groups.MasterBars.size(), bar)
	if verified.is_empty(): return false
	var selected: Dictionary = verified.selected
	if is_zero_approx(bpm): return selected.is_empty()
	return not selected.is_empty() and is_equal_approx(float(selected.value) * float(selected.unit), bpm)


static func _stage_timing_change(document: Dictionary, written: Dictionary, changed: Dictionary, xml: PackedByteArray, seconds: float, original: float) -> void:
	var scale := float(document.bpm) / maxf(float(document._baseline_bpm), 1.0)
	var baseline := _revision_changes(document)
	for i in written.notes.size():
		var before: Dictionary = written.notes[i]
		var original_note: Array = baseline.get(i, _signature(before))
		if _same_signature(original_note, _signature(changed.notes[i])): baseline.erase(i)
		else: baseline[i] = original_note
	_stage_document(document, changed, xml, baseline, document._removed_count)
	document["_timeline_duration_changed"] = TrackRevision.compare_timeline(document, original, seconds * scale)


static func _same_written_notes(document: Dictionary, parsed: Dictionary) -> bool:
	if document.notes.size() != parsed.notes.size(): return false
	for i in document.notes.size():
		var left: Dictionary = document.notes[i]
		var right: Dictionary = parsed.notes[i]
		if (left.part_id != right.part_id or left.paper_address != right.paper_address
				or not _same_signature(_signature(left), _signature(right), false)
				or int(right.paper_string) != int(left.get("_assigned_string", left.paper_string))): return false
	return true


static func _project_timing(document: Dictionary, xml: PackedByteArray, view_members := {}, backing := {}) -> Dictionary:
	var path := ProjectSettings.globalize_path("user://gg-gp-timing-%d-%d" % [OS.get_process_id(), Time.get_ticks_usec()])
	if DirAccess.make_dir_recursive_absolute(path) != OK: return {}
	var source := path.path_join("timing.gp")
	var projection := document
	if document._index.embedded_backing and not document.has("_audio_timeline") and not backing.is_empty():
		projection = document.duplicate()
		AudioTimeline.stage(projection, backing)
	var archive := TrackLayout.with_members(_archive_members_for_write(projection, xml), view_members)
	archive[GPIF] = xml
	archive.erase(HISTORY_MEMBER)
	var data := {}
	if _write_archive(source, archive) == OK:
		var chart: Dictionary = GuitarProChart.load_file(source, path.path_join("import"))
		var result: Dictionary = chart.get("backing", {})
		var seconds := _duration_seconds(result)
		if chart.get("ok", false) and seconds > 0.0:
			data = {"seconds": seconds, "beats": result.length_beats, "bars": result.get("expanded_bar_count", 0),
				"route": chart.tracks[0].get("playback_bar_sources", []) if not chart.tracks.is_empty() else []}
	_remove_timing_scratch(path)
	return data


static func _remove_timing_scratch(path: String) -> void:
	for directory: String in DirAccess.get_directories_at(path):
		_remove_timing_scratch(path.path_join(directory))
	for file: String in DirAccess.get_files_at(path):
		DirAccess.remove_absolute(path.path_join(file))
	DirAccess.remove_absolute(path)


static func _duration_seconds(backing: Dictionary) -> float:
	var end := float(backing.get("length_beats", 0.0))
	var bpm := float(backing.get("bpm", 0.0))
	if end <= 0.0 or bpm <= 0.0: return 0.0
	var prior := 0.0
	var seconds := 0.0
	for event: Dictionary in backing.get("tempo_map", []):
		var beat: float = event.beat
		if beat >= end: break
		if beat < prior or float(event.bpm) <= 0.0: return 0.0
		seconds += (beat - prior) * 60.0 / bpm
		prior = beat
		bpm = float(event.bpm)
	return seconds + (end - prior) * 60.0 / bpm


static func can_add_track(document: Dictionary) -> bool:
	return document.get("ok", false) and _free_track_channel(document) >= 0 \
		and _track_labels_can_shift(document, _track_refs(document).size()) and not _track_layout(document, -1).is_empty()


static func can_remove_track(document: Dictionary, track_id: String) -> bool:
	if not document.get("ok", false): return false
	var refs := _track_refs(document)
	var slot := _track_slot(track_id)
	if refs.size() < 2 or slot not in range(refs.size()): return false
	if not document.notes.any(func(row: Dictionary) -> bool: return row.part_id != track_id): return false
	return not _track_layout(document, slot).is_empty()


static func add_guitar_track(document: Dictionary, name: String) -> Dictionary:
	name = name.strip_edges()
	if name.is_empty() or not can_add_track(document): return _failure(STRUCTURE)
	return _edit_track_list(document, -1, name)


static func remove_track(document: Dictionary, track_id: String) -> Dictionary:
	if not can_remove_track(document, track_id): return _failure(STRUCTURE)
	return _edit_track_list(document, _track_slot(track_id), "")


static func can_duplicate_track(document: Dictionary, track_id: String) -> bool:
	if not can_rename_track(document, track_id): return false
	var refs := _track_refs(document)
	return refs.size() < 256 and not _staff_slots(document, track_id).is_empty() \
		and not _duplicate_channels(document, refs[_track_slot(track_id)]).is_empty() \
		and _track_labels_can_shift(document, refs.size()) and not _track_layout(document, -1).is_empty()


static func duplicate_track(document: Dictionary, track_id: String, name: String) -> Dictionary:
	name = name.strip_edges()
	if name.is_empty() or not can_duplicate_track(document, track_id): return _failure(STRUCTURE)
	return _edit_track_list(document, -1, name, _track_slot(track_id))


static func _edit_track_list(document: Dictionary, remove: int, name: String, copy := -1) -> Dictionary:
	var prepared := _serialize_edits(document)
	if not prepared.ok: return prepared
	var parsed: Dictionary = prepared.parsed
	var layout := _track_layout(document, remove, prepared.xml, name)
	if layout.is_empty(): return _failure(STRUCTURE)
	var index: Dictionary = parsed._index
	var groups: Dictionary = index.groups
	var refs := _track_refs(parsed)
	var old_staves: int = parsed._staves.size()
	var removed_staff: Array[int] = []
	if remove >= 0: removed_staff = _staff_slots(parsed, "gp-track-%d" % remove)
	var copied_staff: Array[int] = []
	if copy >= 0: copied_staff = _staff_slots(parsed, "gp-track-%d" % copy)
	var copied_refs: Dictionary = document.get("_copied_track_refs", {}).duplicate()
	var track_keys: Dictionary = document._track_record_keys.duplicate()
	var state := _fork_state(prepared.xml, index)
	var patches: Array[Dictionary] = []
	patches.assign(layout.patches)
	var root: Dictionary = groups.MasterTrack[0]
	if remove >= 0:
		var removed_ref: int = refs[remove]
		var removed_track: Dictionary = groups.Tracks[removed_ref]
		patches.append({"from": removed_track.begin, "to": removed_track.end, "bytes": PackedByteArray()})
		for slot in range(remove + 1, refs.size()):
			var pinned := _pin_unnamed_track(prepared.xml, parsed, slot)
			if not pinned.is_empty(): patches.append(pinned)
		refs.remove_at(remove)
		track_keys.erase(removed_ref)
		copied_refs.erase(removed_ref)
	else:
		var added: int
		if copy >= 0:
			var source_ref := refs[copy]
			var track: Dictionary = groups.Tracks[source_ref]
			var channels := _duplicate_channels(parsed, source_ref)
			if channels.is_empty(): return _failure(STRUCTURE)
			var fields := _track_channel_fields(track)
			added = _clone_record(state, "Tracks", track, [_replacement(track.fields.Name, name.xml_escape()),
				_replacement(fields[0], str(channels[0])), _replacement(fields[1], str(channels[1]))])
			copied_refs[added] = copied_refs.get(source_ref, source_ref)
		else:
			added = _new_record(state, "Tracks", _guitar_track_xml(name, _free_track_channel(document)))
		if added < 0: return _failure(STRUCTURE)
		refs.append(added)
		track_keys[added] = "gp-editor-track:" + (Revision.digest(document._source) + "/" + str(added)).sha256_text()
	patches.append(_replacement(root.fields.Tracks, _join_ids(refs)))
	for bar: Dictionary in groups.MasterBars.values():
		var bars := _references(bar, "Bars")
		if bars.size() != old_staves: return _failure(STRUCTURE)
		if remove >= 0:
			for staff in range(removed_staff.size() - 1, -1, -1): bars.remove_at(removed_staff[staff])
		elif copy >= 0:
			for staff in copied_staff:
				var target := bars[staff]
				if target >= 0:
					# Bars and voices are tied to occurrences in the GP importer.
					# Fork the graph for each copied staff measure.
					var transfer := {"groups": groups, "xml": prepared.xml, "portable": false}
					target = _transfer_clipboard_record(state, transfer, {"mapped": {}}, "Bars", target)
					if target < 0: return _failure(STRUCTURE)
				bars.append(target)
		else:
			var width := _measure_units(bar)
			if width <= 0 or bar.get("irregular", false): return _failure(STRUCTURE)
			var voice := _new_rest_voice(state, width)
			if voice < 0: return _failure(STRUCTURE)
			var new_bar := _new_record(state, "Bars", "<Clef>G2</Clef><Voices>%d -1 -1 -1</Voices>" % voice)
			if new_bar < 0: return _failure(STRUCTURE)
			bars.append(new_bar)
		patches.append(_replacement(bar.fields.Bars, _join_ids(bars)))
	var xml := _finish_forks(state, index, patches)
	var updated := _parse(xml)
	if not updated.ok or _track_refs(updated) != refs: return _failure(STRUCTURE)
	if not _stage_track_list(document, parsed, updated, xml, remove, copy): return _failure(STRUCTURE)
	document["_track_record_keys"] = track_keys
	document["_copied_track_refs"] = copied_refs
	document["_staged_members"] = document.get("_staged_members", {}).merged(layout.members, true)
	document["_track_list_edited"] = true
	return {"ok": true, "track_id": "gp-track-%d" % (refs.size() - 1 if remove < 0 else mini(remove, refs.size() - 1))}


static func _pin_unnamed_track(xml: PackedByteArray, document: Dictionary, slot: int) -> Dictionary:
	var field := _track_name_field(document, "gp-track-%d" % slot)
	if field.is_empty() or not field.text.is_empty(): return {}
	# A default name is displayed using the source part's position. Persist
	# it when deleting an earlier part, leaving authored names untouched.
	var label := "Track %d" % (slot + 1)
	var original := xml.slice(field.from, field.to).get_string_from_utf8()
	if original == "<![CDATA[]]>": return _replacement(field, "<![CDATA[%s]]>" % label)
	if field.has("tag") or original.is_empty(): return _replacement(field, label)
	return {}


static func _stage_track_list(document: Dictionary, written: Dictionary, updated: Dictionary, xml: PackedByteArray, remove: int, copy := -1) -> bool:
	var previous := _revision_changes(document)
	var baseline := {}
	var removed: int = document._removed_count
	var source_notes: Array = []
	if copy >= 0:
		var source_track := "gp-track-%d" % copy
		source_notes = written.notes.filter(func(row: Dictionary) -> bool: return row.part_id == source_track)
	var new_id := "gp-track-%d" % _track_refs(document).size() if copy >= 0 else ""
	var original_index := 0
	var copy_index := 0
	for candidate: Dictionary in updated.notes:
		if candidate.part_id == new_id:
			if copy_index >= source_notes.size() or not _same_track_note(source_notes[copy_index], candidate): return false
			baseline[candidate.index] = []
			copy_index += 1
			continue
		while original_index < written.notes.size() and _track_slot(written.notes[original_index].part_id) == remove:
			var deleted: Dictionary = written.notes[original_index]
			if not previous.get(deleted.index, _signature(deleted)).is_empty(): removed += 1
			original_index += 1
		if original_index >= written.notes.size(): return false
		var row: Dictionary = written.notes[original_index]
		var slot := _track_slot(row.part_id)
		var original: Array = previous.get(row.index, _signature(row))
		var expected := "gp-track-%d" % (slot - int(remove >= 0 and slot > remove))
		if candidate.part_id != expected or not _same_track_note(row, candidate): return false
		if not _same_signature(original, _signature(candidate)): baseline[candidate.index] = original
		original_index += 1
	while original_index < written.notes.size():
		var deleted: Dictionary = written.notes[original_index]
		if _track_slot(deleted.part_id) != remove: return false
		if not previous.get(deleted.index, _signature(deleted)).is_empty(): removed += 1
		original_index += 1
	if copy_index != source_notes.size(): return false
	var prior: Dictionary = document._index.groups.MasterBars[0]
	var after: Dictionary = updated._index.groups.MasterBars[0]
	var changed_time: bool = (document.get("_track_duration_changed", false)
		or prior.get("pickup_units", -1) != after.get("pickup_units", -1))
	_stage_document(document, updated, xml, baseline, removed)
	document["_track_duration_changed"] = changed_time
	return true


static func _same_track_note(source: Dictionary, candidate: Dictionary) -> bool:
	return _same_signature(_signature(source), _signature(candidate), false) \
		and int(candidate.paper_string) == int(source.get("_assigned_string", source.paper_string)) \
		and candidate.paper_address == source.paper_address


static func _track_refs(document: Dictionary) -> PackedInt32Array:
	return _references(document._index.groups.MasterTrack[0], "Tracks")


static func track_record_keys(document: Dictionary) -> Dictionary:
	if not document.get("ok", false): return {}
	var refs := _track_refs(document)
	var keys: Dictionary = document.get("_track_record_keys", {})
	var result := {}
	for slot in refs.size():
		var id := "gp-track-%d" % slot
		result[id] = keys.get(refs[slot], id)
	return result


static func _record_keys_for_open(document: Dictionary, archive: Dictionary, xml: PackedByteArray) -> Dictionary:
	var refs := _track_refs(document)
	var keys := _decode_track_keys(archive.get(TRACK_ID_MEMBER, PackedByteArray()), xml)
	if keys.size() != refs.size(): keys.clear()
	var result := {}
	for slot in refs.size():
		var id := "gp-track-%d" % slot
		result[refs[slot]] = keys.get(id, id)
	return result


static func _archive_members_for_write(document: Dictionary, xml: PackedByteArray) -> Dictionary:
	var archive := TrackLayout.with_members(document._archive, document.get("_staged_members", {}))
	if document.has("_audio_timeline") and AudioTimeline.restored(document._audio_timeline, xml):
		archive.erase(AudioTimeline.MEMBER)
	elif document.has("_audio_timeline"):
		archive[AudioTimeline.MEMBER.get_base_dir() + "/"] = PackedByteArray()
		archive[AudioTimeline.MEMBER] = AudioTimeline.encode(document._audio_timeline, xml)
	if document.get("_track_list_edited", false) or archive.has(TRACK_ID_MEMBER):
		archive[TRACK_ID_MEMBER] = JSON.stringify({"sha256": Revision.digest(xml), "keys": track_record_keys(document)}).to_utf8_buffer()
	return archive


static func _track_slot(id: String) -> int:
	var suffix := id.trim_prefix("gp-track-")
	return suffix.to_int() if id.begins_with("gp-track-") and suffix.is_valid_int() else -1


static func _track_layout(document: Dictionary, remove: int, xml := PackedByteArray(), name := "") -> Dictionary:
	var refs := _track_refs(document)
	var seen := {}
	for id: int in refs:
		if seen.has(id): return {}
		seen[id] = true
	var archive := TrackLayout.with_members(document._archive, document.get("_staged_members", {}))
	var custom_xml := PackedByteArray()
	if document._index.get("custom_views", false):
		custom_xml = document.get("_staged_xml", archive[GPIF]) if xml.is_empty() else xml
	return TrackLayout.plan(archive, refs.size(), remove, custom_xml, name, refs)


static func _track_labels_can_shift(document: Dictionary, remove: int) -> bool:
	var path := Backing.metadata_path(document.path)
	if path.is_empty(): return true
	var metadata: Variant = SongMetadata.decode(FileAccess.get_file_as_string(path))
	if not metadata is Dictionary: return false
	for field: String in ["track_translations", "notation_occurrences"]:
		var labels: Variant = metadata.get(field, {})
		if not labels is Dictionary: return false
		for key: String in labels:
			if _track_slot(key) >= remove: return false
	return true


static func metadata_track_map(document: Dictionary) -> Dictionary:
	var initial: PackedInt32Array = document._original_track_refs
	var retained := _track_refs(document)
	var result := {}
	for slot in initial.size():
		var other := retained.find(initial[slot])
		if other >= 0: result["gp-track-%d" % slot] = "gp-track-%d" % other
	return result


static func working_metadata(document: Dictionary, disk: Dictionary) -> Dictionary:
	return TrackMetadata.remap_parts(disk, original_metadata_track_ids(document),
		metadata_track_map(document), document.get("_measure_labels", {}))


static func original_metadata_track_ids(document: Dictionary) -> PackedStringArray:
	var ids := PackedStringArray()
	for index in document._original_track_refs.size(): ids.append("gp-track-%d" % index)
	return ids


static func _free_track_channel(document: Dictionary) -> int:
	var available := _available_track_channels(document)
	return -1 if available.is_empty() else available[0]


static func _track_channel_fields(track: Dictionary) -> Array[Dictionary]:
	for element: String in ["MidiConnection", "GeneralMidi", "MIDISettings"]:
		if track.fields.has(element + ".PrimaryChannel") and track.fields.has(element + ".SecondaryChannel"):
			return [track.fields[element + ".PrimaryChannel"], track.fields[element + ".SecondaryChannel"]]
	return []


static func _available_track_channels(document: Dictionary) -> Array[int]:
	var used := {}
	for id: int in _track_refs(document):
		var record: Dictionary = document._index.groups.Tracks[id]
		var fields := _track_channel_fields(record)
		if fields.is_empty(): return []
		for field: Dictionary in fields:
			if not str(field.text).is_valid_int(): return []
			used[int(field.text)] = true
	var channels: Array[int] = []
	for channel in 16:
		if channel != 9 and not used.has(channel): channels.append(channel)
	return channels


static func _duplicate_channels(document: Dictionary, track_ref: int) -> PackedInt32Array:
	var fields := _track_channel_fields(document._index.groups.Tracks[track_ref])
	if fields.is_empty(): return PackedInt32Array()
	var available := _available_track_channels(document)
	var mapping := {9: 9} # Channel ten retains the GM drum instruments.
	var result := PackedInt32Array()
	for field: Dictionary in fields:
		if not str(field.text).is_valid_int(): return PackedInt32Array()
		var source := int(field.text)
		if not mapping.has(source):
			if available.is_empty(): return PackedInt32Array()
			mapping[source] = available.pop_front()
		result.append(mapping[source])
	return result


static func _guitar_track_xml(name: String, channel: int) -> String:
	return ("<Name>%s</Name><ShortName>Gtr</ShortName><Color>200 85 40</Color><PlayingStyle>StringedPick</PlayingStyle>"
		+ "<Transpose><Chromatic>0</Chromatic><Octave>0</Octave></Transpose><MidiConnection><Port>0</Port>"
		+ "<PrimaryChannel>%d</PrimaryChannel><SecondaryChannel>%d</SecondaryChannel></MidiConnection>"
		+ "<AudioEngineState>MIDI</AudioEngineState><Staves><Staff><Properties>"
		+ "<Property name=\"CapoFret\"><Fret>0</Fret></Property><Property name=\"FretCount\"><Number>24</Number></Property>"
		+ "<Property name=\"Tuning\"><Pitches>40 45 50 55 59 64</Pitches><Instrument>Guitar</Instrument></Property>"
		+ "</Properties></Staff></Staves><Sounds><Sound><Name>Acoustic Guitar</Name><Label>Acoustic Guitar</Label>"
		+ "<Path>Midi/24</Path><Role>Factory</Role><MIDI><LSB>0</LSB><MSB>0</MSB><Program>24</Program></MIDI>"
		+ "</Sound></Sounds>") % [name.xml_escape(), channel, channel]


static func copy_measures(document: Dictionary, track_id: String, first: int, last: int) -> Dictionary:
	if not document.get("ok", false): return {}
	var prepared := _serialize_edits(document)
	if not prepared.ok: return {}
	var slots := _staff_slots(prepared.parsed, track_id)
	var original_groups: Dictionary = prepared.parsed._index.groups
	if slots.is_empty() or first < 0 or last < first or last >= original_groups.MasterBars.size(): return {}
	var detached := _split_links(prepared, Links.measure_range.bind(first, last + 1, track_id, true))
	if not detached.ok: return {}
	var parsed: Dictionary = detached.parsed
	var groups: Dictionary = parsed._index.groups
	var measures: Array[Dictionary] = []
	for index in range(first, last + 1):
		var master: Dictionary = groups.MasterBars[index]
		var width := _measure_units(master)
		if width <= 0 or master.get("irregular", false): return {}
		var bars := _references(master, "Bars")
		var original_bars := _references(original_groups.MasterBars[index], "Bars")
		var voices: Array[PackedInt32Array] = []
		var original_voices: Array[PackedInt32Array] = []
		for slot: int in slots:
			if not groups.Bars.has(bars[slot]): return {}
			voices.append(_references(groups.Bars[bars[slot]], "Voices"))
			original_voices.append(_references(original_groups.Bars[original_bars[slot]], "Voices"))
		measures.append({"width": width, "time": _field(master, "Time"), "voices": voices, "original_voices": original_voices})
	var count: int = parsed.notes.filter(func(row: Dictionary) -> bool: return _in_measure_range(row, track_id, first, last + 1)).size()
	return {"path": document.path, "source": Revision.digest(document._source), "track_id": track_id,
		"first": first, "measures": measures, "notes": count, "xml": detached.xml}


static func paste_measures(document: Dictionary, track_id: String, first: int, clip: Dictionary, cut := false) -> Dictionary:
	if not document.get("ok", false) or clip.is_empty(): return _failure(STRUCTURE)
	var same_part: bool = document.path == clip.path and track_id == clip.track_id
	if cut and (not same_part or Revision.digest(document._source) != clip.source or first != clip.first):
		return _failure(STRUCTURE)
	var prepared := _serialize_edits(document)
	if not prepared.ok: return prepared
	var count: int = clip.measures.size()
	var stop := first + count
	if first < 0 or count == 0 or stop > prepared.parsed._index.groups.MasterBars.size(): return _failure(STRUCTURE)
	var boundary := Links.measure_range.bind(first, stop, track_id, false) if cut else Links.insert_bar.bind(first, track_id)
	prepared = _split_links(prepared, boundary)
	if not prepared.ok: return prepared
	var parsed: Dictionary = prepared.parsed
	var index: Dictionary = parsed._index
	var groups: Dictionary = index.groups
	var slots := _staff_slots(parsed, track_id)
	var state := _fork_state(prepared.xml, index)
	var transfer := {}
	if not cut:
		var captured: Dictionary = parsed if same_part and prepared.xml == clip.xml else _parse(clip.xml)
		if not captured.ok: return _failure(STRUCTURE)
		var layouts := _clipboard_stave_layouts(captured, clip.track_id, parsed, track_id, same_part)
		if layouts.is_empty(): return _failure(STRUCTURE)
		transfer = {"xml": clip.xml, "groups": captured._index.groups, "layouts": layouts, "portable": not same_part}
	var changes: Array[Dictionary] = []
	var rest_voices := {}
	var required_voices := PackedInt32Array()
	required_voices.resize(slots.size())
	if not cut:
		for entry: Dictionary in clip.measures:
			if entry.voices.size() != slots.size(): return _failure(STRUCTURE)
			for staff_index in slots.size():
				var references: PackedInt32Array = entry.voices[staff_index]
				for voice_slot in references.size():
					if references[voice_slot] >= 0:
						required_voices[staff_index] = maxi(required_voices[staff_index], voice_slot + 1)
	for i in count:
		var master: Dictionary = groups.MasterBars[first + i]
		var entry: Dictionary = clip.measures[i]
		var width := _measure_units(master)
		if slots.is_empty() or slots.size() != entry.voices.size() or width != entry.width or _field(master, "Time") != entry.time \
				or master.get("irregular", false): return _failure(STRUCTURE)
		var bars := _references(master, "Bars")
		for staff_index in slots.size():
			var slot: int = slots[staff_index]
			var bar: Dictionary = groups.Bars.get(bars[slot], {})
			if bar.is_empty() or not bar.fields.has("Voices"): return _failure(STRUCTURE)
			var previous := _references(bar, "Voices")
			var voices: PackedInt32Array = entry.voices[staff_index]
			if cut:
				if previous != entry.original_voices[staff_index]: return _failure(STRUCTURE)
				if not rest_voices.has(width): rest_voices[width] = _new_rest_voice(state, width)
				if int(rest_voices[width]) < 0: return _failure(STRUCTURE)
				voices = previous.duplicate()
				for voice_slot in voices.size():
					if voices[voice_slot] >= 0: voices[voice_slot] = int(rest_voices[width])
			else:
				if not _voices_are_blank(groups, previous): return _failure(OCCUPIED)
				voices = _with_voice_count(voices, maxi(previous.size(), required_voices[staff_index]))
				# The GP importer associates each voice with a single written bar.
				# Reusing the original ID redirects earlier noteheads to the last copy.
				var layout: Dictionary = transfer.layouts[staff_index]
				layout.mapped.clear()
				for voice_slot in voices.size():
					if voices[voice_slot] < 0: continue
					voices[voice_slot] = _transfer_clipboard_record(state, transfer, layout, "Voices", voices[voice_slot])
					if voices[voice_slot] < 0: return _failure(STRUCTURE)
			bars[slot] = _clone_record(state, "Bars", bar, [_replacement(bar.fields.Voices, _join_ids(voices))])
			if bars[slot] < 0: return _failure(STRUCTURE)
		changes.append(_replacement(master.fields.Bars, _join_ids(bars)))
	if not cut and not _extend_clipboard_voices(state, slots, required_voices, first, stop, changes):
		return _failure(STRUCTURE)
	var xml := _finish_forks(state, index, changes)
	var updated := _parse(xml)
	if not updated.ok or updated.notes.size() != document.notes.size() + int(clip.notes) * (-1 if cut else 1): return _failure(STRUCTURE)
	return _adopt_measure_clip(document, parsed, updated, xml, track_id, first, stop, cut)


static func _with_voice_count(voices: PackedInt32Array, count: int) -> PackedInt32Array:
	var result := voices.duplicate()
	result.resize(count)
	for slot in range(voices.size(), count): result[slot] = -1
	return result


static func _extend_clipboard_voices(state: Dictionary, slots: Array[int], required: PackedInt32Array, first: int,
		stop: int, changes: Array[Dictionary]) -> bool:
	var groups: Dictionary = state.groups
	for ordinal in groups.MasterBars.size():
		if ordinal >= first and ordinal < stop: continue
		var master: Dictionary = groups.MasterBars[ordinal]
		var bars := _references(master, "Bars")
		var changed := false
		for staff_index in slots.size():
			var slot: int = slots[staff_index]
			var bar: Dictionary = groups.Bars.get(bars[slot], {})
			var voices := _references(bar, "Voices")
			if voices.size() >= required[staff_index]: continue
			if not bar.get("fields", {}).has("Voices"): return false
			var extended := _with_voice_count(voices, required[staff_index])
			bars[slot] = _clone_record(state, "Bars", bar, [_replacement(bar.fields.Voices, _join_ids(extended))])
			if bars[slot] < 0: return false
			changed = true
		if changed: changes.append(_replacement(master.fields.Bars, _join_ids(bars)))
	return true


static func _clipboard_stave_layouts(source: Dictionary, source_track: String, target: Dictionary, target_track: String,
		same_part: bool) -> Array[Dictionary]:
	var from := _staff_slots(source, source_track)
	var to := _staff_slots(target, target_track)
	var result: Array[Dictionary] = []
	if from.is_empty() or from.size() != to.size(): return result
	for i in from.size():
		var a: Dictionary = source._staves[from[i]]
		var b: Dictionary = target._staves[to[i]]
		if not same_part and (a.tuning.is_empty() or a.tuning != b.tuning or a.transpose.x != b.transpose.x
				or a.capo != b.capo or a.partial_capo != b.partial_capo): return []
		result.append({"octaves": int(a.transpose.y) - int(b.transpose.y), "frets": b.frets, "mapped": {}})
	return result


static func _transfer_clipboard_record(state: Dictionary, transfer: Dictionary, layout: Dictionary, section: String, id: int) -> int:
	var mapped := _child(layout.mapped, section)
	if mapped.has(id): return mapped[id]
	var record: Dictionary = transfer.groups[section].get(id, {})
	if record.is_empty() or (transfer.portable and record.get("clipboard_external_reference", false)): return -1
	var changes: Array[Dictionary] = []
	if section == "Notes" and transfer.portable:
		var fret := _field(record, "Fret")
		if not fret.is_empty() and _source_id(fret) not in range(int(layout.frets) + 1): return -1
		if int(layout.octaves) != 0:
			var octave := _source_id(_field(record, "TransposedPitch.Octave"))
			var shifted := octave + int(layout.octaves)
			if octave < 0 or shifted not in range(13): return -1
			changes.append(_replacement(record.fields["TransposedPitch.Octave"], str(shifted)))
	if section == "Beats":
		if not record.fields.has("Rhythm"): return -1
		var rhythm := _transfer_clipboard_record(state, transfer, layout, "Rhythms", _source_id(_field(record, "Rhythm")))
		if rhythm < 0: return -1
		changes.append(_replacement(record.fields.Rhythm, str(rhythm)))
	if REFERENCES.has(section):
		var child: String = REFERENCES[section]
		var ids := _references(record, child)
		for slot in ids.size():
			if ids[slot] < 0: continue
			ids[slot] = _transfer_clipboard_record(state, transfer, layout, child, ids[slot])
			if ids[slot] < 0: return -1
		if record.fields.has(child): changes.append(_replacement(record.fields[child], _join_ids(ids)))
	var new_id := _clone_record(state, section, record, changes, transfer.xml)
	if new_id >= 0: mapped[id] = new_id
	return new_id


static func _staff_slots(document: Dictionary, track_id: String) -> Array[int]:
	var slots: Array[int] = []
	for i in document._staves.size():
		if document._staves[i].part_id == track_id: slots.append(i)
	return slots


static func _in_measure_range(row: Dictionary, track: String, first: int, stop: int) -> bool:
	return row.part_id == track and int(row._measure) >= first and int(row._measure) < stop


static func _voices_are_blank(groups: Dictionary, voices: PackedInt32Array) -> bool:
	for id: int in voices:
		if id < 0: continue
		var voice: Dictionary = groups.Voices.get(id, {})
		for beat_id: int in _references(voice, "Beats"):
			var beat: Dictionary = groups.Beats.get(beat_id, {})
			if beat.is_empty() or not beat.get("structural_beat", true) or not _references(beat, "Notes").is_empty(): return false
	return true


static func _new_rest_voice(state: Dictionary, width: int) -> int:
	var beats := PackedInt32Array()
	for rest: Dictionary in Rhythm.split_rest(width, "MF"):
		var id := _write_beat(state, [], 0, Vector2i.ZERO, rest)
		if id < 0: return -1
		beats.append(id)
	return -1 if beats.is_empty() else _new_record(state, "Voices", "<Beats>%s</Beats>" % _join_ids(beats))


static func _adopt_measure_clip(document: Dictionary, written: Dictionary, updated: Dictionary, xml: PackedByteArray,
		track_id: String, first: int, stop: int, cut: bool) -> Dictionary:
	var prior := _revision_changes(document)
	var previous := 0
	var baseline := {}
	var removed: int = document._removed_count
	var selected := -1
	for row: Dictionary in updated.notes:
		if _in_measure_range(row, track_id, first, stop):
			if cut: return _failure(STRUCTURE)
			baseline[row.index] = []
			if selected < 0: selected = row.index
			continue
		while previous < written.notes.size() and _in_measure_range(written.notes[previous], track_id, first, stop):
			if not cut: return _failure(STRUCTURE)
			if not prior.get(previous, _signature(written.notes[previous])).is_empty(): removed += 1
			previous += 1
		if previous >= written.notes.size(): return _failure(STRUCTURE)
		var old: Dictionary = written.notes[previous]
		var comparable := _signature(old)
		var signature := _signature(row)
		if row.part_id != old.part_id or row.paper_address != old.paper_address or not _same_signature(signature, comparable) \
				or int(row.paper_string) != int(old.get("_assigned_string", old.paper_string)): return _failure(STRUCTURE)
		if prior.has(previous): baseline[row.index] = prior[previous]
		previous += 1
	while previous < written.notes.size() and cut and _in_measure_range(written.notes[previous], track_id, first, stop):
		if not prior.get(previous, _signature(written.notes[previous])).is_empty(): removed += 1
		previous += 1
	if previous != written.notes.size(): return _failure(STRUCTURE)
	_stage_document(document, updated, xml, baseline, removed)
	document["_verify_clipboard_playback"] = true
	return {"ok": true, "index": selected}


static func _track_name_field(document: Dictionary, track_id: String) -> Dictionary:
	const PREFIX := "gp-track-"
	if not track_id.begins_with(PREFIX) or not document.get("ok", false): return {}
	var slot := track_id.trim_prefix(PREFIX)
	if not slot.is_valid_int(): return {}
	var groups: Dictionary = document._index.groups
	var references := _references(groups.MasterTrack[0], "Tracks")
	if slot.to_int() not in range(references.size()): return {}
	var source_id := references[slot.to_int()]
	if references.find(source_id) != references.rfind(source_id): return {}
	var record: Dictionary = groups.Tracks.get(source_id, {})
	return {} if record.get("complex_name", false) else record.get("fields", {}).get("Name", {})


static func set_pitch(document: Dictionary, note_index: int, midi: int) -> Dictionary:
	var notes: Array = document.get("notes", [])
	if note_index < 0 or note_index >= notes.size() or not midi in range(128): return _failure(PITCH_ERROR)
	var row: Dictionary = notes[note_index]
	if not row["editable"]: return _failure(PITCH_ERROR)
	var shift := midi - int(row["_original_midi"])
	var fret := int(row["_fret"]) + shift if not row.has("_assigned_string") else midi - int(row._tuning[row._assigned_string])
	if not fret in range(int(row["_frets"]) + 1): return _failure(PITCH_ERROR)
	for position: Dictionary in row["_pitches"].values():
		if not int(position["absolute"]) + shift in range(128 + 24): return _failure(PITCH_ERROR)
	var changes: Dictionary = document["_changes"]
	if shift or row.has("_assigned_string"):
		changes[note_index] = midi
	else:
		changes.erase(note_index)
	row["midi"] = midi
	row["pitch"] = _pitch_name(midi)
	_refresh_dirty(document)
	return {"ok": true}


static func set_fingering(document: Dictionary, note_index: int, string_index: int, fret: int) -> Dictionary:
	var row := _editable_row(document, note_index)
	if row.is_empty() or not string_index in range(row._tuning.size()) or not fret in range(int(row._frets) + 1): return _failure(PITCH_ERROR)
	for other: Dictionary in document.notes:
		if other.index == note_index or other.paper_address != row.paper_address or other.part_id != row.part_id: continue
		if int(other.get("_assigned_string", other.paper_string)) == string_index: return _failure(OCCUPIED)
	var previous: int = row.get("_assigned_string", -1)
	row["_assigned_string"] = string_index
	var result := set_pitch(document, note_index, int(row._tuning[string_index]) + fret)
	if not result.ok:
		if previous >= 0: row["_assigned_string"] = previous
		else: row.erase("_assigned_string")
		return result
	return {"ok": true, "note_index": note_index}


static func guitar_technique_context(document: Dictionary, index: int) -> Dictionary:
	if index not in range(document.get("notes", []).size()): return {}
	var xml: PackedByteArray = document.get("_staged_xml", document["_archive"][GPIF])
	var state := _guitar_technique_context_at(document, xml, index)
	var connection := _gp_connection_context(document, xml, index)
	if connection.is_empty(): return state
	if state.is_empty(): state = {"marks": [], "editable": false}
	state["connection"] = connection
	if not connection.active.is_empty(): state.marks.append(connection.active)
	return state


static func _guitar_technique_context_at(document: Dictionary, xml: PackedByteArray, index: int) -> Dictionary:
	var row: Dictionary = document.notes[index]
	if not row._technique_position_ok: return {}
	var record: Dictionary = document._index.groups.Notes[row._record_id]
	var state := GuitarTechniques.read(xml, record)
	return state if state.get("editable", false) else {}


static func set_guitar_techniques(document: Dictionary, index: int, marks: Array) -> Dictionary:
	const ERROR := "editor.technique.source_unavailable"
	if (index not in range(document.get("notes", []).size()) or not Techniques.valid_set(marks)
			or not Techniques.connection(marks).is_empty()):
		return _failure(ERROR)
	var written := _serialize_edits(document)
	if not written.ok: return written
	var source: Dictionary = written.parsed
	var state := _guitar_technique_context_at(source, written.xml, index)
	if state.is_empty(): return _failure(ERROR)
	if "natural_harmonic" in marks and state.get("protected_harmonic", false): return _failure(ERROR)
	var row: Dictionary = source.notes[index]
	for mark: String in marks:
		if mark in state.unavailable and mark not in state.marks: return _failure(ERROR)
	if not Techniques.valid_position(marks, Vector2i(row.paper_string, row._fret)):
		return _failure("editor.technique.slide_lower_fret")
	var next := marks.duplicate()
	next.sort()
	if next == state.marks: return {"ok": true, "note_index": index}
	var revised := _written_technique_edit(written, index, GuitarTechniques.plan(state, next, row._fret))
	var updated: Dictionary = revised.updated
	if (not updated.get("ok", false) or updated.notes.size() != document.notes.size()
			or _guitar_technique_context_at(updated, revised.xml, index).get("marks", []) != next):
		return _failure(ERROR)
	return _stage_technique_revision(document, source, revised, index, state)


static func set_bend_curve(document: Dictionary, index: int, curve: Dictionary) -> Dictionary:
	const ERROR := "editor.technique.source_unavailable"
	if index not in range(document.get("notes", []).size()) or (not curve.is_empty() and not GuitarTechniques.valid_curve(curve)):
		return _failure(ERROR)
	var written := _serialize_edits(document)
	if not written.ok: return written
	var source: Dictionary = written.parsed
	var state := _guitar_technique_context_at(source, written.xml, index)
	if state.is_empty() or not state.curve_editable: return _failure(ERROR)
	if state.bends == curve: return {"ok": true, "note_index": index}
	var revised := _written_technique_edit(written, index, GuitarTechniques.curve_plan(state, curve))
	var updated: Dictionary = revised.updated
	if not updated.get("ok", false) or updated.notes.size() != document.notes.size(): return _failure(ERROR)
	var reopened := _guitar_technique_context_at(updated, revised.xml, index)
	if reopened.get("bends", null) != curve: return _failure(ERROR)
	return _stage_technique_revision(document, source, revised, index, state)


static func set_native_harmonic(document: Dictionary, index: int, specification: Dictionary) -> Dictionary:
	const ERROR := "editor.technique.source_unavailable"
	if index not in range(document.get("notes", []).size()) or (not specification.is_empty() and not GuitarTechniques.valid_harmonic(specification)):
		return _failure(ERROR)
	var written := _serialize_edits(document)
	if not written.ok: return written
	var source: Dictionary = written.parsed
	var state := _guitar_technique_context_at(source, written.xml, index)
	if state.is_empty() or not state.harmonic_editable: return _failure(ERROR)
	var revised := _written_technique_edit(written, index, GuitarTechniques.harmonic_plan(state, specification))
	var updated: Dictionary = revised.updated
	if not updated.get("ok", false) or updated.notes.size() != document.notes.size(): return _failure(ERROR)
	var reopened: Dictionary = _guitar_technique_context_at(updated, revised.xml, index).get("harmonic", {})
	if reopened.get("HarmonicType", "") != specification.get("HarmonicType", "") \
			or not is_equal_approx(float(reopened.get("HarmonicFret", 0.0)), float(specification.get("HarmonicFret", 0.0))):
		return _failure(ERROR)
	return _stage_technique_revision(document, source, revised, index, state)


static func _gp_connection_context(document: Dictionary, xml: PackedByteArray, index: int) -> Dictionary:
	var origin: Dictionary = document.notes[index]
	var string: int = origin.paper_string
	if string not in range(origin._tuning.size()) or int(origin._fret) < 0 or int(origin._duration_ticks) <= 0 \
			or int(origin._written_tick) < 0: return {}
	var expected := int(origin._written_tick) + int(origin._duration_ticks)
	var target_index := -1
	for row_index in range(index + 1, document.notes.size()):
		var row: Dictionary = document.notes[row_index]
		if int(row._measure) > int(origin._measure) + 1: break
		if row._route[0] != origin._route[0] or row._route[1] != origin._route[1] or int(row.paper_string) != string: continue
		if int(row._written_tick) <= int(origin._written_tick): continue
		if int(row._written_tick) == expected: target_index = row_index
		break
	if target_index < 0: return {}
	var target: Dictionary = document.notes[target_index]
	var groups: Dictionary = document._index.groups
	var first := GuitarTechniques.read(xml, groups.Notes[origin._record_id])
	var second := GuitarTechniques.read(xml, groups.Notes[target._record_id])
	if first.is_empty() or second.is_empty() or first.get("tie", false) or second.get("tie", false): return {}
	var flags: int = first.get("slide_flags", 0)
	if (flags & ~51) != 0 or (flags & 3) == 3 or (first.get("link_out", false) and flags == 0 and not first.spans.has("HopoOrigin")):
		return {}
	if second.spans.has("HopoDestination") and not first.spans.has("HopoOrigin"): return {}
	var from := Vector2i(string, origin._fret)
	var to := Vector2i(string, target._fret)
	if to.y < 0: return {}
	var options: Array[String] = []
	for technique: String in Techniques.CONNECTIONS:
		if Techniques.accepts_connection(technique, from, to): options.append(technique)
	if "shift_slide" in options: options.append("legato_slide")
	if options.is_empty(): return {}
	var active := ""
	if first.spans.has("HopoOrigin"):
		if flags & 3: return {}
		active = "hammer_on" if from.y < to.y else "pull_off"
	elif flags & 1: active = "shift_slide"
	elif flags & 2: active = "legato_slide"
	return {"first": first, "second": second, "index": target_index, "options": options, "active": active}


static func set_guitar_connection(document: Dictionary, index: int, technique: String) -> Dictionary:
	const ERROR := "editor.technique.connection_invalid"
	if index not in range(document.get("notes", []).size()): return _failure(ERROR)
	var written := _serialize_edits(document)
	if not written.ok: return written
	var source: Dictionary = written.parsed
	var context := _gp_connection_context(source, written.xml, index)
	if context.is_empty() or (not technique.is_empty() and technique not in context.options): return _failure(ERROR)
	if technique == context.active: return {"ok": true, "note_index": index}
	var first: Dictionary = source.notes[index]
	var second: Dictionary = source.notes[context.index]
	first["_technique_patches"] = GuitarTechniques.connection_plan(context.first, technique, context.active, true)
	second["_technique_patches"] = GuitarTechniques.connection_plan(context.second, technique, context.active, false)
	source["_changes"] = {index: first.midi}
	if not second._technique_patches.is_empty(): source._changes[context.index] = second.midi
	var xml := _write_gpif(written.xml, source)
	var updated := _parse(xml)
	if not updated.get("ok", false) or updated.notes.size() != document.notes.size(): return _failure(ERROR)
	if _gp_connection_context(updated, xml, index).get("active", "?") != technique: return _failure(ERROR)
	var baseline := _revision_changes(document)
	for row_index: int in [index, int(context.index)]:
		var signature: Array = baseline.get(row_index, _signature(source.notes[row_index]))
		if _same_signature(signature, _signature(updated.notes[row_index])): baseline.erase(row_index)
		else: baseline[row_index] = signature
	_stage_document(document, updated, xml, baseline, document._removed_count)
	return {"ok": true, "note_index": index}


static func _written_technique_edit(written: Dictionary, index: int, patches: Array[Dictionary]) -> Dictionary:
	var source: Dictionary = written.parsed
	var row: Dictionary = source.notes[index]
	row["_technique_patches"] = patches
	source["_changes"] = {index: row.midi}
	var xml := _write_gpif(written.xml, source)
	return {"xml": xml, "updated": _parse(xml)}


static func _stage_technique_revision(document: Dictionary, source: Dictionary, revised: Dictionary, index: int, state: Dictionary) -> Dictionary:
	var row: Dictionary = source.notes[index]
	var updated: Dictionary = revised.updated
	var baseline := _revision_changes(document)
	var before: Array = baseline.get(index, _signature(row)).duplicate()
	if not before.is_empty():
		# Older files store pitch/timing only. Their baseline technique is the
		# source notation at the moment the first technique edit is staged.
		if before.size() == 2: before.append(row._offset_units)
		if before.size() == 3: before.append(state.marks)
	if _same_signature(before, _signature(updated.notes[index])): baseline.erase(index)
	else: baseline[index] = before
	_stage_document(document, updated, revised.xml, baseline, document._removed_count)
	return {"ok": true, "note_index": index}


static func _editable_row(document: Dictionary, note_index: int) -> Dictionary:
	var notes: Array = document.get("notes", [])
	return notes[note_index] if note_index in range(notes.size()) and notes[note_index].editable else {}


static func _refresh_dirty(document: Dictionary) -> void:
	document.dirty = document.has("_staged_xml") or not document["_changes"].is_empty() or not document["_tempo_edits"].is_empty()


static func tuplet_context(document: Dictionary, first: int, last: int) -> Dictionary:
	if not document.get("ok", false): return {}
	var context := _tuplet_selection(document, first, last)
	return {"available": true, "count": context.count} if not context.is_empty() else {}


static func set_tuplet(document: Dictionary, first: int, last: int, actual: int, normal: int) -> Dictionary:
	if not document.get("ok", false) or not Tuplets.ratio_valid(actual, normal) or last not in range(document.notes.size()):
		return _failure(STRUCTURE)
	var boundary := Links.gap_after.bind(document.notes[last]) if actual > normal else Callable()
	var written := _serialize_edits(document, -1, {}, boundary)
	if not written.ok: return written
	var context := _tuplet_selection(written.parsed, first, last)
	if context.is_empty() or int(context.count) != actual: return _failure(STRUCTURE)
	var ticks: int = context.native_ticks
	if ticks * normal % actual != 0: return _failure(STRUCTURE)
	@warning_ignore("integer_division")
	var performed := ticks * normal / actual
	var beats: Array = context.sequence
	var end := int(context.last) + 1
	var difference := actual * (performed - ticks)
	var dynamic: String = beats[end - 1].dynamic
	while difference > 0 and end < beats.size() and beats[end].plain_rest and beats[end].dynamic == dynamic:
		difference -= int(beats[end].ticks)
		end += 1
	if difference > 0: return _failure(OCCUPIED)
	var rests := Rhythm.native_rest(-difference, dynamic)
	if difference < 0 and rests.is_empty(): return _failure(STRUCTURE)
	var changed: Array[Dictionary] = []
	for slot in range(context.first, context.last + 1):
		var beat: Dictionary = beats[slot].duplicate()
		beat["tuplet"] = Vector2i(actual, normal)
		changed.append(beat)
	var plan: Array = beats.slice(0, context.first) + changed + rests + beats.slice(end)
	var expected := {}
	for row: Dictionary in context.selected_rows:
		var start := int(context.start_tick) + (int(row._route[2]) - int(context.first)) * performed
		expected[row.index] = Vector2i(start, performed)
	return _replace_voice(document, written, context, plan, {"tuplet_timing": expected, "selected": first})


static func _tuplet_selection(document: Dictionary, first: int, last: int) -> Dictionary:
	var notes: Array = document.get("notes", [])
	if first < 0 or last <= first or last >= notes.size(): return {}
	var left: Dictionary = notes[first]
	var right: Dictionary = notes[last]
	if (left.part_id != right.part_id or left._measure != right._measure
			or left._route.slice(0, 2) != right._route.slice(0, 2)): return {}
	var start := int(left._route[2])
	var stop := int(right._route[2])
	var count := stop - start + 1
	if count < 2 or count > Tuplets.MAX_NUMBER: return {}
	var context := _voice_context(document, left._measure, int(left._route[0]), int(left._route[1]))
	var beats: Array = context.get("sequence", [])
	if start not in range(beats.size()) or stop not in range(beats.size()): return {}
	var written_units: int = beats[start].units
	var ticks: int = beats[start].ticks
	var members := 0
	for slot in range(start, stop + 1):
		var beat: Dictionary = beats[slot]
		if not beat.safe or beat.grace or beat.notes.is_empty() or int(beat.units) != written_units or int(beat.ticks) != ticks: return {}
		members += beat.notes.size()
	var selected: Array[Dictionary] = []
	for row: Dictionary in notes:
		if (row._measure == left._measure and row._route.slice(0, 2) == left._route.slice(0, 2)
				and int(row._route[2]) in range(start, stop + 1)):
			if not row.editable: return {}
			selected.append(row)
	if selected.size() != members: return {}
	context.merge({"first": start, "last": stop, "count": count, "native_ticks": ticks,
		"start_tick": left._offset_ticks, "selected_rows": selected})
	return context


static func set_duration(document: Dictionary, note_index: int, beats: float) -> Dictionary:
	var row := _editable_row(document, note_index)
	var duration := Rhythm.requested(beats)
	if row.is_empty() or duration <= 0: return _failure(STRUCTURE)
	var previous := float(row.get("written_beats", row.duration_beats))
	if is_equal_approx(previous, beats): return {"ok": true, "note_index": note_index}
	var boundary := Links.gap_after.bind(row) if beats < previous and not row._grace else Callable()
	var serialized := _serialize_edits(document, -1, {}, boundary)
	if not serialized.ok: return serialized
	var context := _voice_context(serialized.parsed, row._measure, int(row._route[0]), int(row._route[1]))
	var slot := int(row._route[2])
	var sequence: Array = context.get("sequence", [])
	if slot not in range(sequence.size()) or not sequence[slot].resizable: return _failure(STRUCTURE)
	for other: Dictionary in document.notes:
		if other.part_id == row.part_id and other.paper_address == row.paper_address and not other.editable:
			return _failure(STRUCTURE)
	var beat: Dictionary = sequence[slot].duplicate()
	var ratio: Vector2i = beat.ratio
	var difference := 0 if beat.grace else duration - int(beat.written_units)
	beat["units"] = duration
	beat["resize"] = true
	var suffix_start := slot + 1
	while difference > 0 and suffix_start < sequence.size() and sequence[suffix_start].replaceable_rest \
			and sequence[suffix_start].ratio == ratio and sequence[suffix_start].dynamic == beat.dynamic:
		difference -= int(sequence[suffix_start].written_units)
		suffix_start += 1
	if difference > 0: return _failure(OCCUPIED)
	var remainder := Rhythm.split_rest(-difference, beat.dynamic)
	if difference < 0 and remainder.is_empty(): return _failure(STRUCTURE)
	# Resizing a tuplet member keeps its written ratio on both the head and
	# the resulting rests. Reject combinations which truncate native ticks.
	if ratio != Vector2i.ONE:
		for rest: Dictionary in remainder: rest["ratio"] = ratio
		for part: Dictionary in [beat] + remainder:
			if (int(part.units) * Rhythm.TICKS * ratio.y) % (Rhythm.UNITS * ratio.x) != 0:
				return _failure(STRUCTURE)
	var plan: Array = sequence.slice(0, slot) + [beat] + remainder + sequence.slice(suffix_start)
	return _replace_voice(document, serialized, context, plan, {"selected": note_index, "resize": beats * ratio.y / ratio.x})


static func remove_note(document: Dictionary, note_index: int) -> Dictionary:
	var row := _editable_row(document, note_index)
	if row.is_empty() or document.notes.size() < 2: return _failure(STRUCTURE)
	var serialized := _serialize_edits(document, note_index)
	if not serialized.ok: return serialized
	var context := _voice_context(serialized.parsed, row._measure, int(row._route[0]), int(row._route[1]))
	var slot := int(row._route[2])
	var sequence: Array = context.get("sequence", [])
	if slot not in range(sequence.size()): return _failure(STRUCTURE)
	var beat: Dictionary = sequence[slot].duplicate()
	var ids: PackedInt32Array = beat.notes.duplicate()
	ids.remove_at(int(row._route[3]))
	if beat.grace and ids.is_empty(): sequence.remove_at(slot)
	else:
		beat["replace_notes"] = ids
		sequence[slot] = beat
	return _replace_voice(document, serialized, context, sequence, {"selected": note_index, "remove": true})


static func move_note(document: Dictionary, note_index: int, beat: float, midi: int) -> Dictionary:
	var row := _editable_row(document, note_index)
	if row.is_empty() or not is_finite(beat) or beat < 0.0 or beat > 1000000.0 or midi not in range(128): return _failure(STRUCTURE)
	var location := _measure_location(document._index.groups, roundi(beat * Rhythm.UNITS))
	if location.is_empty(): return _failure(STRUCTURE)
	var same_bar: bool = location.measure == row._measure
	if same_bar and int(location.offset) == int(row._offset_units):
		var edited := set_pitch(document, note_index, midi)
		if edited.ok: edited["note_index"] = note_index
		return edited
	var route: Array = row._route
	var landing := _move_position(document.notes, row, location, midi)
	if landing.is_empty(): return _failure(PITCH_ERROR)
	var serialized := _serialize_edits(document, note_index, landing)
	if not serialized.ok: return serialized
	var parsed: Dictionary = serialized.parsed
	var origin := _voice_context(parsed, row._measure, route[0], route[1])
	var context := origin if same_bar else _voice_context(parsed, location.measure, route[0], route[1])
	if origin.is_empty() or context.is_empty(): return _failure(STRUCTURE)
	var source: Dictionary = origin.sequence[route[2]]
	var pitch: Dictionary = parsed.notes[note_index].duplicate()
	var delta := midi - int(pitch.midi)
	for entry: Dictionary in pitch._pitches.values():
		if int(entry.absolute) + delta not in range(128 + 24): return _failure(PITCH_ERROR)
	pitch.midi = midi
	if landing.string != pitch.paper_string: pitch["_assigned_string"] = landing.string
	# Reuse the native note, including independent effects. Leave the rest of
	# the chord and beat annotations at their original position.
	var remaining: PackedInt32Array = source.notes.duplicate()
	remaining.remove_at(route[3])
	if source.grace and remaining.is_empty(): origin.sequence.remove_at(route[2])
	else: origin.sequence[route[2]] = source.merged({"replace_notes": remaining})
	var sequence: Array = context.sequence
	var consumed := 0
	for slot in sequence.size():
		var target: Dictionary = sequence[slot]
		var offset := int(location.offset) - consumed
		consumed += int(target.units)
		if offset >= int(target.units): continue
		if same_bar and not source.grace and slot == route[2]: return _failure(OCCUPIED)
		var left: Array = []
		var right: Array = []
		var carried: Dictionary
		var member := 0
		if source.grace:
			if offset != 0 or target.notes.is_empty(): return _failure(OCCUPIED)
			carried = source.merged({"replace_notes": PackedInt32Array([pitch._record_id])})
			right.append(target)
		elif offset == 0 and source.ticks == target.ticks:
			# Preserve the slot's original rhythm, including tuplets and
			# annotated rests. Rounded grid widths can differ by one unit.
			carried = target.duplicate(true)
			member = carried.notes.size()
			carried.notes.append(pitch._record_id)
			carried["replace_notes"] = carried.notes
		elif target.plain_rest:
			var right_length := int(target.units) - offset - int(source.units)
			if right_length < 0: return _failure(OCCUPIED)
			left = Rhythm.split_rest(offset, target.dynamic)
			right = Rhythm.split_rest(right_length, target.dynamic)
			if (offset > 0 and left.is_empty()) or (right_length > 0 and right.is_empty()): return _failure(STRUCTURE)
			carried = {"id": -1, "dynamic": source.dynamic, "units": source.units, "notes": PackedInt32Array([pitch._record_id])}
		else: return _failure(OCCUPIED)
		if delta != 0 or pitch.has("_assigned_string"):
			carried["pitch"] = pitch
			carried["pitch_slot"] = member
		var plan: Array = sequence.slice(0, slot) + left + [carried] + right + sequence.slice(slot + 1)
		var change := {"selected": note_index, "insert_at": Vector2i(slot + left.size(), member),
			"move_midi": midi, "move_offset": int(location.offset), "move_string": int(landing.string)}
		return _replace_voice(document, serialized, context, plan, change, {} if same_bar else origin)
	return _failure(OCCUPIED)


static func _move_position(rows: Array, row: Dictionary, location: Dictionary, midi: int) -> Dictionary:
	var busy := {}
	for other: Dictionary in rows:
		if not row._grace and not other._grace and other._measure == location.measure \
				and other._route[0] == row._route[0] and other._route[1] == row._route[1] \
				and other._offset_units == location.offset:
			busy[other.get("_assigned_string", other.paper_string)] = true
	var preferred: int = row.get("_assigned_string", row.paper_string)
	var candidates := [preferred] + range(row._tuning.size() - 1, -1, -1)
	for string: int in candidates:
		if busy.has(string) or midi - int(row._tuning[string]) not in range(int(row._frets) + 1): continue
		return {"string": string, "measure": location.measure, "offset": location.offset,
			"staff": row._route[0], "voice": row._route[1]}
	return {}


static func insert_note(document: Dictionary, track_id: String, beat: float, midi: int, beats: float,
		string_index := -1, fret := -1, voice_slot := -1) -> Dictionary:
	if not is_finite(beat) or beat < 0.0 or beat > 1000000.0 or midi not in range(128): return _failure(STRUCTURE)
	var duration := Rhythm.requested(beats)
	if duration <= 0: return _failure(STRUCTURE)
	var serialized := _serialize_edits(document)
	if not serialized.ok: return serialized
	var parsed: Dictionary = serialized.parsed
	var staff_slot := -1
	for index in parsed._staves.size():
		if parsed._staves[index].part_id != track_id: continue
		if staff_slot >= 0: return _failure(STRUCTURE)
		staff_slot = index
	if staff_slot < 0: return _failure(STRUCTURE)
	var location := _measure_location(parsed._index.groups, roundi(beat * Rhythm.UNITS))
	if location.is_empty(): return _failure(STRUCTURE)
	var context := _voice_context(parsed, location.measure, staff_slot, voice_slot)
	var sequence: Array = context.get("sequence", [])
	var staff: Dictionary = parsed._staves[staff_slot]
	var consumed := 0
	for slot in sequence.size():
		var item: Dictionary = sequence[slot]
		var offset := int(location.offset) - consumed
		consumed += int(item.units)
		if offset >= int(item.units): continue
		var position := _insert_position(parsed._index.groups, staff, item.notes, midi, string_index, fret)
		if position.is_empty(): return _failure(PITCH_ERROR)
		var landing := {"staff": staff_slot, "voice": context.voice_slot, "string": position.string,
			"measure": location.measure, "offset": location.offset}
		var prepared := _split_links(serialized, Callable(), landing)
		if not prepared.ok: return prepared
		if not is_same(prepared, serialized):
			context = _voice_context(prepared.parsed, location.measure, staff_slot, voice_slot)
			if context.is_empty(): return _failure(STRUCTURE)
			sequence = context.sequence
		return _insert_in_voice(document, prepared, context, sequence, slot, offset, duration, midi, position)
	return _failure(OCCUPIED)


static func _insert_position(groups: Dictionary, staff: Dictionary, ids: PackedInt32Array, midi: int,
		string_index: int, fret: int) -> Dictionary:
	if int(staff.partial_capo) != 0: return {}
	var occupied := {}
	for id: int in ids:
		var note := _describe_note(groups.Notes[id])
		if note.is_empty() or int(note.string) < 0: return {}
		occupied[note.string] = true
	var tuning: PackedInt32Array = staff.tuning
	for candidate in range(tuning.size() - 1, -1, -1):
		if occupied.has(candidate) or (string_index >= 0 and string_index != candidate): continue
		var candidate_fret := midi - tuning[candidate]
		if candidate_fret not in range(int(staff.frets) + 1) or (fret >= 0 and fret != candidate_fret): continue
		return {"string": candidate, "fret": candidate_fret}
	return {}


static func _insert_in_voice(document: Dictionary, serialized: Dictionary, context: Dictionary, sequence: Array,
		slot: int, offset: int, duration: int, midi: int, position: Dictionary) -> Dictionary:
	var item: Dictionary = sequence[slot]
	var new_note := {"midi": midi, "position": position}
	var plan: Array = []
	var note_slot := 0
	if offset == 0 and duration == int(item.written_units):
		# The toolbar selects the printed note value, not its tuplet-scaled duration.
		var chord := item.duplicate()
		chord["add"] = new_note
		note_slot = item.notes.size()
		sequence[slot] = chord
		plan = sequence
	elif item.plain_rest:
		var end := offset + duration
		if end > int(item.units): return _failure(OCCUPIED)
		var left := Rhythm.split_rest(offset, item.dynamic)
		var right := Rhythm.split_rest(int(item.units) - end, item.dynamic)
		if (offset > 0 and left.is_empty()) or (end < int(item.units) and right.is_empty()): return _failure(STRUCTURE)
		plan = sequence.slice(0, slot) + left + [{"id": -1, "units": duration, "dynamic": item.dynamic,
			"add": new_note}] + right + sequence.slice(slot + 1)
		slot += left.size()
	else: return _failure(OCCUPIED)
	return _replace_voice(document, serialized, context, plan, {"insert_at": Vector2i(slot, note_slot)})


static func _measure_units(master: Dictionary) -> int:
	if master.has("pickup_units"): return int(master.pickup_units)
	return Rhythm.measure_units(_field(master, "Time"))


static func _measure_location(groups: Dictionary, tick: int) -> Dictionary:
	for measure in groups.MasterBars.size():
		var record: Dictionary = groups.MasterBars[measure]
		var duration := _measure_units(record)
		if duration <= 0 or record.get("irregular", false): return {}
		if tick < duration: return {"measure": measure, "offset": tick}
		tick -= duration
	return {}


static func _voice_context(parsed: Dictionary, measure: int, staff_slot: int, voice_slot := -1) -> Dictionary:
	var groups: Dictionary = parsed._index.groups
	var master: Dictionary = groups.MasterBars[measure]
	var bars := _references(master, "Bars")
	if staff_slot not in range(bars.size()) or not groups.Bars.has(bars[staff_slot]): return {}
	var bar: Dictionary = groups.Bars[bars[staff_slot]]
	var voices := _references(bar, "Voices")
	# An untouched GP bar has no Voice object at all. Treat it as a whole
	# rest in memory. Allocate records only when the player enters a note.
	if not voices.is_empty() and voices.count(-1) == voices.size() and not master.get("irregular", false):
		if voice_slot >= voices.size(): return {}
		var silence := Rhythm.split_rest(_measure_units(master), "MF")
		if silence.is_empty(): return {}
		for rest: Dictionary in silence:
			rest.merge({"notes": PackedInt32Array(), "plain_rest": true, "safe": true, "grace": false,
				"written_units": rest.units, "ticks": roundi(float(rest.units) * Rhythm.TICKS / Rhythm.UNITS)})
		return {"master": master, "bar": bar, "voice": {}, "bars": bars, "voices": voices, "measure": measure,
			"staff_slot": staff_slot, "voice_slot": maxi(voice_slot, 0), "sequence": silence}
	if voice_slot < 0:
		for i in voices.size():
			if int(voices[i]) < 0: continue
			voice_slot = i
			break
	if voice_slot not in range(voices.size()) or voices[voice_slot] < 0: return {}
	var voice: Dictionary = groups.Voices[voices[voice_slot]]
	var sequence: Array[Dictionary] = []
	var total := 0
	var total_ticks := 0
	for id: int in _references(voice, "Beats"):
		var beat: Dictionary = groups.Beats.get(id, {})
		var rhythm_id := _source_id(_field(beat, "Rhythm"))
		var rhythm: Dictionary = groups.Rhythms.get(rhythm_id, {})
		var units := Rhythm.duration(rhythm)
		var ticks := Rhythm.native_ticks(rhythm)
		if units <= 0 or ticks <= 0: return {}
		var grace: bool = beat.get("grace", false)
		# A cloned beat keeps chord names, text and articulation metadata. Only
		# whole rests being consumed require the stricter no-metadata check.
		var ratio: Vector2i = rhythm.rhythm.get("tuplet", Vector2i.ONE)
		var plain := {"rhythm": rhythm.rhythm.duplicate()}
		plain.rhythm.erase("tuplet")
		var resizable := Rhythm.is_plain(plain)
		var safe := resizable and ratio == Vector2i.ONE
		var notes := _references(beat, "Notes")
		var replaceable_rest: bool = notes.is_empty() and resizable and beat.get("structural_beat", true)
		var dynamic := _field(beat, "Dynamic")
		if dynamic not in ["PPP", "PP", "P", "MP", "MF", "F", "FF", "FFF"]: dynamic = "MF"
		if not grace: total_ticks += ticks
		var end := _ticks_to_units(total_ticks)
		sequence.append({"id": id, "units": end - total, "ticks": ticks, "rhythm_id": rhythm_id,
			"safe": safe, "grace": grace, "notes": notes, "dynamic": dynamic,
			"resizable": resizable, "ratio": ratio, "written_units": Rhythm.duration(plain),
			"replaceable_rest": replaceable_rest, "plain_rest": replaceable_rest and safe})
		total = end
	var width := _measure_units(master)
	var fits := total_ticks * Rhythm.UNITS == width * Rhythm.TICKS
	if sequence.is_empty() or master.get("irregular", false) or not fits: return {}
	return {"master": master, "bar": bar, "voice": voice, "bars": bars, "voices": voices, "measure": measure,
		"staff_slot": staff_slot, "voice_slot": voice_slot, "sequence": sequence}


static func _replace_voice(document: Dictionary, serialized: Dictionary, context: Dictionary,
		plan: Array, change: Dictionary, origin := {}) -> Dictionary:
	var base: Dictionary = serialized.parsed
	var section_index: Dictionary = base._index
	var state := _fork_state(serialized.xml, section_index)
	var edits: Array[Dictionary] = [_voice_patch(state, base, context, plan)]
	if not origin.is_empty(): edits.append(_voice_patch(state, base, origin, origin.sequence))
	if edits.any(func(edit: Dictionary) -> bool: return edit.is_empty()): return _failure(STRUCTURE)
	var xml := _finish_forks(state, section_index, edits)
	var updated := _parse(xml)
	if not updated.ok: return updated
	if change.has("tuplet_timing"): return _adopt_tuplet(document, updated, xml, change)
	return _adopt_structure(document, updated, xml, context, change)


static func _voice_patch(state: Dictionary, base: Dictionary, context: Dictionary, plan: Array) -> Dictionary:
	var ids := PackedInt32Array()
	var staff: Dictionary = base._staves[int(context.staff_slot)]
	for beat: Dictionary in plan:
		var id := _write_beat(state, base.notes, int(context.staff_slot), staff.transpose, beat)
		if id < 0: return {}
		ids.append(id)
	var voices: PackedInt32Array = context.voices
	if context.voice.is_empty():
		voices[context.voice_slot] = _new_record(state, "Voices", "<Beats>%s</Beats>" % _join_ids(ids))
	else:
		voices[context.voice_slot] = _clone_record(state, "Voices", context.voice, [_replacement(context.voice.fields.Beats, _join_ids(ids))])
	if voices[context.voice_slot] < 0: return {}
	var bars: PackedInt32Array = context.bars
	bars[context.staff_slot] = _clone_record(state, "Bars", context.bar, [_replacement(context.bar.fields.Voices, _join_ids(voices))])
	if bars[context.staff_slot] < 0: return {}
	return _replacement(context.master.fields.Bars, _join_ids(bars))


static func _adopt_tuplet(document: Dictionary, updated: Dictionary, xml: PackedByteArray, change: Dictionary) -> Dictionary:
	if updated.notes.size() != document.notes.size(): return _failure(STRUCTURE)
	var baseline := _revision_changes(document)
	var expected: Dictionary = change.tuplet_timing
	for i in updated.notes.size():
		var before: Dictionary = document.notes[i]
		var after: Dictionary = updated.notes[i]
		var old_time := Vector2i(before._offset_ticks, before._duration_ticks)
		var new_time := Vector2i(after._offset_ticks, after._duration_ticks)
		if (new_time != expected.get(i, old_time) or before.midi != after.midi or before.part_id != after.part_id
				or before._measure != after._measure or before._technique_marks != after._technique_marks
				or int(after.paper_string) != int(before.get("_assigned_string", before.paper_string))):
			return _failure(STRUCTURE)
		if new_time != old_time:
			var original: Array = baseline.get(i, _signature(before))
			if _same_signature(original, _signature(after)): baseline.erase(i)
			else: baseline[i] = original
	_stage_document(document, updated, xml, baseline, document._removed_count)
	return {"ok": true, "note_index": int(change.selected)}


static func _write_beat(state: Dictionary, rows: Array, staff_slot: int, transpose: Vector2i, beat: Dictionary) -> int:
	var id: int = beat.id
	var adding: bool = beat.has("add")
	var replacing: bool = beat.has("replace_notes") or beat.has("pitch")
	var resizing: bool = beat.get("resize", false) or beat.has("tuplet")
	if id >= 0 and not adding and not replacing and not resizing: return id
	var notes: PackedInt32Array = beat.get("replace_notes", beat.get("notes", PackedInt32Array())).duplicate()
	if adding:
		var new_note := _write_note(state, rows, staff_slot, transpose, beat.add)
		if new_note < 0: return -1
		notes.append(new_note)
	if beat.has("pitch"):
		var slot: int = beat.pitch_slot
		notes[slot] = _fork_record(state, "Notes", notes[slot], beat.pitch)
		if notes[slot] < 0: return -1
	var rhythm_id := -1
	if beat.has("tuplet"):
		rhythm_id = _tuplet_rhythm(state, beat.rhythm_id, beat.tuplet)
		if rhythm_id < 0: return -1
	elif id < 0 or resizing:
		var rhythm := Rhythm.xml(beat.units)
		if rhythm.is_empty(): return -1
		var ratio: Vector2i = beat.get("ratio", Vector2i.ONE)
		if ratio != Vector2i.ONE: rhythm += '<PrimaryTuplet num="%d" den="%d"/>' % [ratio.x, ratio.y]
		rhythm_id = _new_record(state, "Rhythms", rhythm)
		if rhythm_id < 0: return -1
	if id < 0:
		var inner := '<Dynamic>%s</Dynamic><Rhythm ref="%d" />' % [beat.dynamic, rhythm_id]
		if not notes.is_empty(): inner += '<Notes>%s</Notes>' % _join_ids(notes)
		return _new_record(state, "Beats", inner)
	var record: Dictionary = state.groups.Beats[id]
	var replacements: Array[Dictionary] = []
	if resizing: replacements.append(_replacement(record.fields.Rhythm, str(rhythm_id)))
	if adding or replacing:
		# Empty beats may omit <Notes> entirely.
		if record.fields.has("Notes"):
			replacements.append(_replacement(record.fields.Notes, _join_ids(notes)))
		else:
			var at: int = record.fields.Rhythm.to
			replacements.append(_replacement({"from": at, "to": at, "tag": "Notes"}, _join_ids(notes)))
	return _clone_record(state, "Beats", record, replacements)


static func _tuplet_rhythm(state: Dictionary, id: int, ratio: Vector2i) -> int:
	var record: Dictionary = state.groups.Rhythms[id]
	var xml: PackedByteArray = state.xml
	var closing := "</Rhythm>".to_ascii_buffer()
	var at := int(record.end) - closing.size()
	if xml.slice(at, record.end) != closing: return -1
	var element := '<PrimaryTuplet num="%d" den="%d"/>' % [ratio.x, ratio.y]
	return _clone_record(state, "Rhythms", record, [{"from": at, "to": at, "bytes": element.to_ascii_buffer()}])


static func _write_note(state: Dictionary, rows: Array, staff_slot: int, transpose: Vector2i, note: Dictionary) -> int:
	var pitches := {}
	for row: Dictionary in rows:
		if int(row._route[0]) != staff_slot or row._pitches.size() != PITCH_FIELDS.size(): continue
		for kind: String in PITCH_FIELDS:
			pitches[kind] = int(row._pitches[kind].absolute) + int(note.midi) - int(row.midi)
		break
	# On an empty staff derive the first written pitch from the part's
	# transposition. Later notes follow the source's explicit spelling.
	if pitches.is_empty():
		pitches["ConcertPitch"] = note.midi
		pitches["TransposedPitch"] = int(note.midi) - transpose.x - 12 * transpose.y
	var parts := PackedStringArray(['<InstrumentArticulation>0</InstrumentArticulation><Properties>'])
	parts.append('<Property name="Midi"><Number>%d</Number></Property>' % int(note.midi))
	parts.append('<Property name="Fret"><Fret>%d</Fret></Property>' % int(note.position.fret))
	parts.append('<Property name="String"><String>%d</String></Property>' % int(note.position.string))
	for kind: String in PITCH_FIELDS:
		var absolute: int = pitches[kind]
		if absolute < 0 or absolute >= 128 + 24: return -1
		var pc := posmod(absolute, 12)
		var accidental := "#" if pc in ALTERED else ""
		parts.append('<Property name="%s"><Pitch><Step>%s</Step><Accidental>%s</Accidental><Octave>%d</Octave></Pitch></Property>' \
			% [kind, SHARP_STEPS[pc], accidental, floori(float(absolute) / 12.0)])
	parts.append('</Properties>')
	return _new_record(state, "Notes", "".join(parts))


static func _adopt_structure(document: Dictionary, updated: Dictionary, xml: PackedByteArray,
		context: Dictionary, change: Dictionary) -> Dictionary:
	var selected := int(change.get("selected", -1))
	var removing := bool(change.get("remove", false))
	var moving := change.has("move_midi")
	var resize := float(change.get("resize", 0.0))
	var inserted_index := -1
	if change.has("insert_at"):
		var position: Vector2i = change.insert_at
		for note: Dictionary in updated.notes:
			if note._measure == context.measure and note._route == [context.staff_slot, context.voice_slot, position.x, position.y]:
				inserted_index = note.index
				break
		if inserted_index < 0: return _failure(STRUCTURE)
	var expected: int = document.notes.size() + (1 if inserted_index >= 0 and not moving else (-1 if removing else 0))
	if updated.notes.size() != expected: return _failure(STRUCTURE)
	var old_changes := _revision_changes(document)
	var baseline := {}
	var removed: int = document["_removed_count"]
	var new_index := 0
	var changed_address: Vector4i = document.notes[selected].paper_address if selected >= 0 else Vector4i(-1, -1, -1, -1)
	for old: Dictionary in document.notes:
		var signature: Array = old_changes.get(old.index, _signature(old))
		if moving and old.index == selected:
			var moved: Dictionary = updated.notes[inserted_index]
			if moved.paper_string != change.move_string or moved.part_id != old.part_id or moved._technique_marks != old._technique_marks \
					or int(moved.midi) != int(change.move_midi) or int(moved._offset_units) != int(change.move_offset) \
					or not is_equal_approx(float(moved.duration_beats), float(old.duration_beats)): return _failure(STRUCTURE)
			if not _same_signature(signature, _signature(moved)): baseline[inserted_index] = signature
			continue
		if removing and old.index == selected:
			if not signature.is_empty(): removed += 1
			continue
		if new_index == inserted_index: new_index += 1
		var note: Dictionary = updated.notes[new_index]
		var same_beat: bool = old.paper_address == changed_address and old._route[0] == context.staff_slot
		var duration := resize if resize > 0.0 and same_beat else float(old.duration_beats)
		if note.midi != old.midi or note.part_id != old.part_id or not is_equal_approx(float(note.duration_beats), duration) \
				or note._offset_units != old._offset_units or int(note.paper_string) != int(old.get("_assigned_string", old.paper_string)):
			return _failure(STRUCTURE)
		# The other end of an automatically severed link is not a second edit.
		if old_changes.has(old.index) or (resize > 0.0 and same_beat):
			if not _same_signature(signature, _signature(note)): baseline[new_index] = signature
		new_index += 1
	if inserted_index >= 0 and not moving: baseline[inserted_index] = []
	_stage_document(document, updated, xml, baseline, removed)
	return {"ok": true, "note_index": inserted_index if inserted_index >= 0 else (-1 if removing else selected)}


static func _stage_document(document: Dictionary, updated: Dictionary, xml: PackedByteArray,
		baseline: Dictionary, removed: int) -> void:
	updated["_staged_xml"] = xml
	updated["_baseline_bpm"] = document["_baseline_bpm"]
	updated["_track_record_ledger"] = document._track_record_ledger
	updated["_baseline_note_total"] = document["_baseline_note_total"]
	updated["_removed_count"] = removed
	updated["_revision"] = baseline
	updated["dirty"] = true
	for key: String in ["path", "_source", "_archive", "history_id", "_track_list_edited", "_original_track_refs", "_copied_track_refs",
			"_track_record_keys", "_staged_members", "_measure_labels", "_audio_timeline", "_track_duration_changed", "_timeline_duration_changed"]:
		if document.has(key): updated[key] = document[key]
	document.clear()
	document.merge(updated)


static func set_bpm(document: Dictionary, bpm: float) -> Dictionary:
	if not document.get("tempo_editable", false) or not is_finite(bpm) or bpm < 30.0 or bpm > 999.0:
		return _failure(TEMPO_ERROR)
	var base: float = document["_base_bpm"]
	var ratio := bpm / base
	var changes: Array[Dictionary] = []
	if absf(bpm - base) > 0.00000001:
		for field: Dictionary in document["_tempo_fields"]:
			var value := float(field.value) * ratio
			var quarter_bpm := value * float(field.unit)
			if quarter_bpm < 60000000.0 / 0xffffff or quarter_bpm > 60000000.0:
				return _failure(TEMPO_ERROR)
			changes.append(_replacement(field, String.num(value, 9).trim_suffix(".0")))
	document["_tempo_edits"] = changes
	document["bpm"] = base if changes.is_empty() else bpm
	_refresh_dirty(document)
	return {"ok": true, "bpm": document["bpm"]}


static func read_history_id(path: String) -> String:
	return str(read_record_identity(path).get("id", ""))


static func record_change(document: Dictionary) -> Dictionary:
	var changed := _revision_changes(document).size() + int(document.get("_removed_count", 0))
	var total := int(document.get("_baseline_note_total", 0))
	var duration_changed := TrackRevision.duration_changed(document, document.get("_track_duration_changed", false) or document.get("_timeline_duration_changed", false))
	return {"changed": changed, "total": total, "duration_changed": duration_changed,
		"will_inherit": not duration_changed and Revision.inherits(changed, total)}


static func write_audition_copy(document: Dictionary, path: String) -> Dictionary:
	if not document.get("ok", false) or path.get_extension().to_lower() != "gp": return {}
	var destination := ProjectSettings.globalize_path(path).simplify_path()
	if destination == str(document.get("path", "")).simplify_path(): return {}
	var directory := DirAccess.open(destination.get_base_dir())
	var filename := destination.get_file()
	if directory == null or directory.is_link(filename) or directory.file_exists(filename) or directory.dir_exists(filename): return {}
	var serialized := _serialize_edits(document)
	if not serialized.ok: return {}
	var archive := _archive_members_for_write(document, serialized.xml)
	archive[GPIF] = serialized.xml
	archive.erase(HISTORY_MEMBER)
	if _write_archive(destination, archive) == OK:
		serialized.parsed["path"] = destination
		serialized.parsed["_archive"] = {GPIF: serialized.xml}
		return serialized.parsed
	DirAccess.remove_absolute(destination)
	return {}


static func save(document: Dictionary, history_id: String = "", confirm_new_record := false, pin_history := false) -> Dictionary:
	if not document.get("ok", false): return _failure(READ_ERROR)
	var id := str(document.get("history_id", history_id))
	var pin_copy: bool = pin_history and not id.is_empty() and not document.notes.is_empty()
	if not document.get("dirty", false) and not pin_copy: return {"ok": true, "history_id": id}
	var revision := _revision_changes(document)
	var change := record_change(document)
	var total: int = document.notes.size()
	var baseline_total: int = change.total
	var removed: int = document["_removed_count"]
	var inherit: bool = change.will_inherit
	if (change.duration_changed or document.has("_staged_xml")) and id.is_empty(): id = "score:" + Revision.digest(document["_source"])
	if not id.is_empty():
		if not Revision.valid_id(id): return _failure(READ_ERROR)
		if not inherit and not confirm_new_record: return _failure("editor.musicxml.record_confirmation")
	var path: String = document["path"]
	if _read_source(path) != document["_source"]: return _failure(CHANGED)
	var serialized := _serialize_edits(document)
	if not serialized.ok: return serialized
	var xml: PackedByteArray = serialized.xml
	if document.get("_verify_clipboard_playback", false) and _project_timing(document, xml).is_empty():
		return _failure(STRUCTURE)
	var parsed: Dictionary = serialized.parsed
	var temporary := path + ".%d.tmp" % Time.get_ticks_usec()
	var ledger: Dictionary = document._track_record_ledger
	var updated := _archive_members_for_write(document, xml)
	updated[GPIF] = xml
	if not id.is_empty():
		ledger = TrackRevision.for_save(document, revision, id, not inherit, change.duration_changed, track_record_keys(document))
		id = TrackRevision.record_id(ledger, inherit, Revision.digest(xml))
		var manifest := _encode_history(xml, id, total, baseline_total, removed, revision, ledger)
		if manifest.is_empty(): return _failure(WRITE_ERROR)
		updated[HISTORY_MEMBER] = manifest
	var error := _write_archive(temporary, updated)
	var written := _read_source(temporary) if error == OK else PackedByteArray()
	if written.is_empty() or _read_archive(temporary) != updated:
		DirAccess.remove_absolute(temporary)
		return _failure(WRITE_ERROR)
	if _read_source(path) != document["_source"]:
		DirAccess.remove_absolute(temporary)
		return _failure(CHANGED)
	var sidecar_issue := ""
	if (document.get("_track_list_edited", false) or document.has("_measure_labels")) and not pin_history:
		sidecar_issue = TrackMetadata.publish(temporary, path, original_metadata_track_ids(document),
			metadata_track_map(document), document.get("_measure_labels", {}))
	elif DirAccess.rename_absolute(temporary, path) != OK:
		sidecar_issue = WRITE_ERROR
	if not sidecar_issue.is_empty():
		DirAccess.remove_absolute(temporary)
		return _failure(sidecar_issue)
	if updated.has(AudioTimeline.MEMBER) and document.has("_audio_timeline"): parsed["_audio_timeline"] = document._audio_timeline
	document.clear()
	document.merge(parsed)
	document.merge({"path": path, "_source": written, "_archive": updated, "dirty": false,
		"_track_record_ledger": ledger, "_revision": revision if not id.is_empty() else {}, "_baseline_note_total": baseline_total, "_removed_count": removed}, true)
	document["_original_track_refs"] = _track_refs(document)
	document["_track_record_keys"] = _record_keys_for_open(document, updated, xml)
	if not id.is_empty(): document["history_id"] = id
	return {"ok": true, "history_id": id}


static func _serialize_edits(document: Dictionary, moved := -1, landing := {}, boundary := Callable()) -> Dictionary:
	var edges := Links.plan(document.notes, document._changes, moved, landing, boundary)
	return _verified_gpif(document, document.get("_staged_xml", document["_archive"][GPIF]), edges)


static func _split_links(written: Dictionary, boundary: Callable, landing := {}) -> Dictionary:
	var edges := Links.plan(written.parsed.notes, {}, -1, landing, boundary)
	return written if edges.is_empty() else _verified_gpif(written.parsed, written.xml, edges)


static func _verified_gpif(document: Dictionary, source: PackedByteArray, edges: Dictionary) -> Dictionary:
	var xml := _write_gpif(source, document, edges)
	var parsed := _parse(xml)
	if not parsed.get("ok", false) or parsed["notes"].size() != document["notes"].size(): return _failure(PITCH_ERROR)
	var beat_mask := 0
	for index in document["notes"].size():
		var original: Dictionary = document.notes[index]
		var row: Dictionary = parsed.notes[index]
		var expected := _signature(original)
		var mask := int(edges.get(index, 0))
		if original._route[3] == 0: beat_mask = mask & (Links.LEGATO_IN | Links.LEGATO_OUT)
		if row._link_in != (original._link_in and not (mask & Links.IN)) \
				or row._link_out != (original._link_out and not (mask & Links.OUT)) \
				or row._beat_link_in != (original._beat_link_in and not (beat_mask & Links.LEGATO_IN)) \
				or row._beat_link_out != (original._beat_link_out and not (beat_mask & Links.LEGATO_OUT)):
			return _failure(PITCH_ERROR)
		if mask & (Links.IN | Links.OUT):
			# The connection is part of the native technique fingerprint.
			# Still compare the pitch, time, string and all single-note marks.
			expected[5] = row._technique_detail
		if not _same_signature(expected, _signature(row)) \
				or int(row.paper_string) != int(original.get("_assigned_string", original.paper_string)): return _failure(PITCH_ERROR)
	if not document["_tempo_edits"].is_empty() and (not parsed["tempo_editable"] or not is_equal_approx(parsed["bpm"], document["bpm"])):
		return _failure(TEMPO_ERROR)
	return {"ok": true, "xml": xml, "parsed": parsed}


static func _revision_changes(document: Dictionary) -> Dictionary:
	var baseline: Dictionary = document.get("_revision", {}).duplicate()
	for index: int in document.get("_changes", {}):
		var note: Dictionary = document["notes"][index]
		var current := _signature(note)
		var source := current.duplicate()
		source[0] = int(note._original_midi)
		var original: Array = baseline.get(index, source)
		if _same_signature(current, original): baseline.erase(index)
		else: baseline[index] = original
	return baseline


static func _signature(note: Dictionary) -> Array:
	return [int(note.midi), float(note.duration_beats), int(note._offset_units), note._technique_marks,
		[int(note._written_tick), int(note._offset_ticks), int(note._duration_ticks)], note._technique_detail]


static func _same_signature(a: Array, b: Array, include_written_onset := true) -> bool:
	if a.size() < 2 or b.size() < 2 or int(a[0]) != int(b[0]): return false
	if a.size() >= 4 and b.size() >= 4 and a[3] != b[3]: return false
	if a.size() >= 5 and b.size() >= 5 and (a[5] if a.size() >= 6 else "") != (b[5] if b.size() >= 6 else ""):
		return false
	var same_duration := is_equal_approx(float(a[1]), float(b[1]))
	var same_offset := a.size() < 3 or b.size() < 3 or int(a[2]) == int(b[2])
	if a.size() < 5 or b.size() < 5: return same_duration and same_offset
	var left: Array = a[4]
	var right: Array = b[4]
	if include_written_onset and int(left[0]) >= 0 and int(right[0]) >= 0 and int(left[0]) != int(right[0]): return false
	if int(left[1]) >= 0 and int(right[1]) >= 0: same_offset = int(left[1]) == int(right[1])
	if int(left[2]) >= 0 and int(right[2]) >= 0: same_duration = int(left[2]) == int(right[2])
	return same_duration and same_offset


static func _encode_history(xml: PackedByteArray, id: String, total: int, baseline_total: int, removed: int, changed: Dictionary, ledger := {}) -> PackedByteArray:
	var pairs: Array[Array] = []
	var indices := changed.keys()
	indices.sort()
	for index: int in indices: pairs.append([index, changed[index]])
	var metadata := JSON.stringify({"id": id, "notes": total, "baseline": baseline_total, "removed": removed,
		"track_ledger": ledger, "changed": pairs, "sha256": Revision.digest(xml)}).to_utf8_buffer()
	return metadata if metadata.size() <= Revision.MAX_FOOTER_BYTES else PackedByteArray()


static func _parse(xml: PackedByteArray) -> Dictionary:
	var index := _index_gpif(xml)
	if index.is_empty(): return _failure(UNSUPPORTED)
	var groups: Dictionary = index.groups
	for group: String in REFERENCES:
		for record: Dictionary in groups[group].values():
			if not _read_record(xml, record, group): return _failure(READ_ERROR)
	for record: Dictionary in groups.Notes.values():
		if not _read_record(xml, record, "Notes"): return _failure(READ_ERROR)
	for record: Dictionary in groups.Tracks.values():
		if not _read_record(xml, record, "Tracks"): return _failure(READ_ERROR)
	for record: Dictionary in groups.Rhythms.values():
		if not _read_record(xml, record, "Rhythms"): return _failure(READ_ERROR)
	var staves := _staves(groups)
	if staves.is_empty(): return _failure(UNSUPPORTED)
	# Empty tracks can contain a complete written route. Distinguish a rest-only
	# score from a malformed reference chain before allowing structural edits.
	var notes: Variant = _follow_score(groups, staves)
	if notes == null: return _failure(UNSUPPORTED)
	var parsed := {"ok": true, "notes": notes, "_index": index, "_staves": staves, "_changes": {},
		"_revision": {}, "_baseline_note_total": notes.size(), "_removed_count": 0}
	parsed.merge(Tempo.read(xml, groups.MasterTrack[0], groups.MasterBars.size(), index.embedded_backing))
	parsed["_baseline_bpm"] = parsed.bpm
	return parsed


static func _index_gpif(xml: PackedByteArray) -> Dictionary:
	if xml.is_empty() or xml.size() > MAX_CONTENT: return {}
	var parser := XMLParser.new()
	if parser.open_buffer(xml) != OK: return {}
	var groups := {"MasterTrack": {}}
	var insertion := {}
	for section: String in COLLECTIONS: groups[section] = {}
	var stack: Array[Dictionary] = []
	var saw_root := false
	var version := ""
	var embedded_backing := false
	var custom_views := false
	var result := parser.read()
	while result == OK:
		var node_type := parser.get_node_type()
		var offset := parser.get_node_offset()
		if node_type == XMLParser.NODE_UNKNOWN and xml.slice(offset, offset + 9).get_string_from_ascii().to_upper() == "<!DOCTYPE": return {}
		if node_type == XMLParser.NODE_ELEMENT:
			var name := parser.get_node_name()
			if stack.size() == 1 and name == "ScoreViews" and not parser.is_empty(): custom_views = true
			if stack.is_empty():
				if saw_root or name != "GPIF": return {}
				saw_root = true
			if not parser.is_empty():
				stack.append({"name": name, "begin": offset, "id": parser.get_named_attribute_value_safe("id")})
		elif node_type in [XMLParser.NODE_TEXT, XMLParser.NODE_CDATA] and stack.size() == 2 and stack[-1].name == "GPVersion":
			version += _xml_text(parser)
		elif node_type in [XMLParser.NODE_TEXT, XMLParser.NODE_CDATA] and stack.size() == 3 and stack[-2].name == "BackingTrack" and stack[-1].name == "Enabled":
			embedded_backing = embedded_backing or _xml_text(parser).strip_edges().to_lower() == "true"
		elif node_type == XMLParser.NODE_ELEMENT_END:
			if stack.is_empty() or stack[-1].name != parser.get_node_name(): return {}
			var record: Dictionary = stack.pop_back()
			if stack.size() == 1 and groups.has(record.name):
				insertion[record.name] = offset
				if record.name == "MasterTrack":
					record["end"] = _tag_end(xml, offset)
					groups.MasterTrack[0] = record
			elif stack.size() == 2:
				var section: String = stack[-1].name
				if COLLECTIONS.get(section) == record.name:
					var bucket: Dictionary = groups[section]
					var id := bucket.size() if section == "MasterBars" else _source_id(record.id)
					if id < 0 or bucket.has(id): return {}
					record["end"] = _tag_end(xml, offset)
					if record["end"] <= record["begin"]: return {}
					bucket[id] = record
		result = parser.read()
	if not saw_root or not stack.is_empty() or result != ERR_FILE_EOF or version.strip_edges().get_slice(".", 0) not in ["7", "8"]: return {}
	for section: String in groups:
		if not insertion.has(section): return {}
		if section in ["MasterTrack", "Tracks", "MasterBars", "Bars"] and groups[section].is_empty(): return {}
	return {"groups": groups, "insertion": insertion, "embedded_backing": embedded_backing, "custom_views": custom_views,
		"version": version.strip_edges()}


static func _read_record(xml: PackedByteArray, record: Dictionary, section: String) -> bool:
	var source := xml.slice(record.begin, record.end)
	var parser := XMLParser.new()
	if parser.open_buffer(source) != OK: return false
	var stack: Array[Dictionary] = []
	var fields := {}
	var rhythm := {}
	var track_automation := {}
	var staves: Array[Dictionary] = []
	var result := parser.read()
	while result == OK:
		var node_type := parser.get_node_type()
		if section == "Tracks" and stack.size() == 2 and stack[-1].name == "Name" \
				and node_type in [XMLParser.NODE_ELEMENT, XMLParser.NODE_COMMENT, XMLParser.NODE_UNKNOWN]:
			record["complex_name"] = true
		if node_type == XMLParser.NODE_ELEMENT:
			var name := parser.get_node_name()
			var attribute := parser.get_named_attribute_value_safe("name") if name == "Property" else ""
			if section in ["Voices", "Beats", "Notes", "Rhythms"] and not stack.is_empty():
				var own_rhythm := section == "Beats" and stack.size() == 1 and name == "Rhythm"
				var opaque_beat_property: bool = (section == "Beats" and stack[-1].name == "XProperties" and (name != "XProperty"
					or parser.get_named_attribute_value_safe("id") not in ["1124204545", "1124204546", "1124204552", "687935489"]))
				if (not own_rhythm and not parser.get_named_attribute_value_safe("ref").is_empty()) \
						or (section == "Beats" and name in ["Chord", "Diagram"] and not parser.is_empty()) or opaque_beat_property:
					record["clipboard_external_reference"] = true
			if section == "MasterTrack" and stack.size() == 1 and name == "Anacrusis": record["pickup"] = true
			if section == "Notes": _record_note_flags(record, stack, name, attribute)
			if section == "Tracks" and stack.size() == 2 and stack[-1].name == "Staves" and name == "Staff": staves.append({})
			if section == "MasterBars" and stack.size() == 1 and name in ["FreeTime", "Anacrusis"]: record["irregular"] = true
			if section == "MasterBars" and stack.size() == 1 and name in ["Directions", "Fermatas", "XProperties"]:
				if not parser.is_empty(): record["meter_landmarks"] = true
			if section == "Tracks" and stack.size() == 2 and stack[1].name == "Automations" and name == "Automation":
				track_automation = {}
			if (section == "Tracks" and stack.size() == 4 and stack[1].name == "Automations"
					and stack[2].name == "Automation" and stack[3].name in ["Bar", "Position"]):
				record["has_timed_automation"] = true
			if section == "Beats":
				if stack.size() == 1 and name == "Legato":
					record["link_in"] = parser.get_named_attribute_value_safe("destination") != "false"
					record["link_out"] = parser.get_named_attribute_value_safe("origin") != "false"
					var start := parser.get_node_offset()
					record["legato"] = Vector2i(record.begin + start, record.begin + _tag_end(source, start))
				if stack.size() == 1 and name not in ["Dynamic", "Rhythm", "TransposedPitchStemOrientation", "ConcertPitchStemOrientation", "Notes", "Properties", "Legato"] \
						and not (name == "XProperties" and parser.is_empty()):
					record["structural_beat"] = false
				if stack.size() == 2 and stack[-1].name == "Properties" and attribute not in ["PrimaryPickupVolume", "PrimaryPickupTone"]:
					record["structural_beat"] = false
			if section == "Rhythms" and stack.size() == 1:
				match name:
					"AugmentationDot": rhythm["dots"] = int(parser.get_named_attribute_value_safe("count"))
					"PrimaryTuplet": rhythm["tuplet"] = Vector2i(int(parser.get_named_attribute_value_safe("num")), int(parser.get_named_attribute_value_safe("den")))
					"NoteValue": pass
					_: rhythm["complex"] = true
			if parser.is_empty():
				var field := _field_name(stack, section, name)
				var from := parser.get_node_offset()
				if section == "Beats" and stack.size() == 1 and name == "Rhythm" and parser.get_attribute_count() == 1:
					fields["Rhythm"] = {"from": record.begin + from, "to": record.begin + _tag_end(source, from),
						"text": parser.get_named_attribute_value_safe("ref"), "rhythm_ref": true}
				elif not field.is_empty():
					if section == "Tracks" and field == "Name" and (fields.has(field) or parser.get_attribute_count() > 0):
						record["complex_name"] = true
					fields[field] = {"from": record.begin + from, "to": record.begin + _tag_end(source, from), "text": "", "tag": name}
			if not parser.is_empty():
				stack.append({"name": name, "attribute": attribute, "begin": parser.get_node_offset(), "text": ""})
		elif node_type in [XMLParser.NODE_TEXT, XMLParser.NODE_CDATA] and not stack.is_empty():
			stack[-1]["text"] += _xml_text(parser)
		elif node_type == XMLParser.NODE_ELEMENT_END:
			if stack.is_empty() or stack[-1].name != parser.get_node_name(): return false
			var element: Dictionary = stack.pop_back()
			var name: String = element.name
			var text := str(element.text).strip_edges()
			if section == "Beats" and name == "Legato" and stack.size() == 1:
				record.legato.y = record.begin + _tag_end(source, parser.get_node_offset())
			if section == "Beats" and name == "GraceNotes" and stack.size() == 1:
				record["grace"] = text in ["OnBeat", "BeforeBeat"]
			if section == "Rhythms" and name == "NoteValue" and stack.size() == 1: rhythm["value"] = text
			if section == "Tracks" and stack.size() >= 2 and stack[1].name == "Automations":
				if stack.size() == 3 and stack[2].name == "Automation" and name in ["Bar", "Position"]:
					track_automation[name] = text
				elif stack.size() == 2 and name == "Automation":
					var position := str(track_automation.get("Position", "0"))
					var bar := str(track_automation.get("Bar", ""))
					if not position.is_valid_float() or (not is_zero_approx(position.to_float()) and not bar.is_valid_int()):
						record["has_timed_automation"] = true
					elif not is_zero_approx(position.to_float()):
						if not record.has("timed_bars"): record["timed_bars"] = {}
						record.timed_bars[bar.to_int()] = true
			if section == "Beats" and name == "Float" and stack.size() == 3 and stack[-1].attribute in ["PrimaryPickupVolume", "PrimaryPickupTone"]:
				if not text.is_valid_float() or not is_equal_approx(text.to_float(), 0.5): record["structural_beat"] = false
			var field := _field_name(stack, section, name)
			if not field.is_empty():
				var begin := _tag_end(source, int(element.begin))
				var end := parser.get_node_offset()
				if begin < 0 or begin > end or fields.has(field): return false
				fields[field] = {"from": int(record.begin) + begin, "to": int(record.begin) + end, "text": text}
			if not staves.is_empty() and stack.size() == 5 and stack[-1].name == "Property":
				var prop: String = stack[-1].attribute
				if (name == "Pitches" and prop == "Tuning") or prop in ["CapoFret", "PartialCapoFret", "FretCount"]:
					staves[-1][prop] = text
		result = parser.read()
	if result != ERR_FILE_EOF or not stack.is_empty(): return false
	record["fields"] = fields
	if section == "Notes" and record.get("unsafe", false):
		var technique := GuitarTechniques.read(xml, record)
		record["techniques"] = technique.get("marks", [])
		record["technique_linked"] = technique.get("linked", false)
		record["link_in"] = technique.get("link_in", false)
		record["link_out"] = technique.get("link_out", false)
		if technique.get("custom_bend", false) or technique.get("linked", false) or technique.get("protected_harmonic", false):
			var details := [technique.bends, technique.get("slide_flags", 0), record.link_in, record.link_out,
				technique.get("tie", false), technique.get("spans", {}).has("HopoOrigin")]
			if technique.get("protected_harmonic", false): details.append(technique.harmonic)
			record["technique_detail"] = JSON.stringify(details).sha256_text()
	if section == "Rhythms": record["rhythm"] = rhythm
	if not staves.is_empty(): record["staves"] = staves
	return true


static func _record_note_flags(record: Dictionary, stack: Array[Dictionary], name: String, attribute: String) -> void:
	if stack.size() == 1 and name not in ["Properties", "Velocity", "Accent", "InstrumentArticulation"]:
		record["unsafe"] = true
		if name in ["Tie", "LetRing", "Vibrato", "Trill"]: record["linked"] = true
	if stack.size() == 2 and stack[-1].name == "Properties" and name == "Property" and attribute not in NOTE_PROPERTIES:
		record["unsafe"] = true
		if attribute in ["Slide", "HopoOrigin", "HopoDestination", "Bended"]: record["linked"] = true


static func _field_name(stack: Array[Dictionary], section: String, name: String) -> String:
	if stack.size() == 1:
		if name == REFERENCES.get(section) or (section == "Tracks" and name == "Name") or (section == "MasterBars" and name == "Time") \
				or (section == "Bars" and name == "Clef") \
				or (section == "Beats" and name == "Dynamic"): return name
		return ""
	if section == "Tracks" and stack.size() == 2 and stack[1].name == "Transpose" and name in ["Chromatic", "Octave"]:
		return "Transpose." + name
	if section == "Tracks" and stack.size() == 2 and stack[1].name == "InstrumentSet" and name == "Type":
		return "InstrumentSet.Type"
	if section == "Tracks" and stack.size() == 2 and stack[1].name in ["MidiConnection", "GeneralMidi", "MIDISettings"] \
			and name in ["PrimaryChannel", "SecondaryChannel"]:
		return stack[1].name + "." + name
	if section == "MasterBars" and stack.size() == 2 and stack[1].name == "Key" and name in ["AccidentalCount", "Mode", "TransposeAs"]:
		return "Key." + name
	if section != "Notes" or stack.size() < 3 or stack[1].name != "Properties" or stack[2].name != "Property": return ""
	var property: String = stack[2].attribute
	if stack.size() == 3 and [property, name] in [["Midi", "Number"], ["Fret", "Fret"], ["String", "String"]]: return property
	if stack.size() == 4 and stack[3].name == "Pitch" and property in PITCH_FIELDS and name in ["Step", "Accidental", "Octave"]:
		return "%s.%s" % [property, name]
	return ""


static func _staves(groups: Dictionary) -> Array[Dictionary]:
	var root: Dictionary = groups.MasterTrack[0]
	var ordered: Array[Dictionary] = []
	var tracks := _references(root, "Tracks")
	for slot in tracks.size():
		var track: Dictionary = groups.Tracks.get(tracks[slot], {})
		if track.is_empty() or not track.has("staves"): return []
		var instrument := _field(track, "InstrumentSet.Type").to_lower()
		# GP also stores keyboard voices as String + Fret. The latter is a
		# semitone offset, sometimes larger than a physical guitar neck.
		var keyboard := instrument.ends_with("piano") or instrument.ends_with("organ") or instrument.ends_with("synthesizer")
		for staff_index in track.staves.size():
			var staff: Dictionary = track.staves[staff_index]
			var tuning := _ids(str(staff.get("Tuning", "")))
			var capo := int(staff.get("CapoFret", "0"))
			if capo > 0 and int(staff.get("PartialCapoFret", "0")) == 0:
				for string in tuning.size(): tuning[string] += capo
			ordered.append({"part_id": "gp-track-%d" % slot, "part_name": _field(track, "Name"),
				"staff_index": staff_index,
				"transpose": Vector2i(int(_field(track, "Transpose.Chromatic")), int(_field(track, "Transpose.Octave"))),
				"tuning": tuning, "capo": capo,
				"partial_capo": int(staff.get("PartialCapoFret", "0")), "percussion": instrument == "drumkit",
				"frets": 127 if keyboard else clampi(int(staff.get("FretCount", "24")), 1, 36)})
	return ordered


## Convert the absolute offset, never the individual rounded tuplet members.
## Three eighth-note triplets span 256 units, not 3 × 85.
static func _ticks_to_units(ticks: int) -> int:
	return roundi(float(ticks) * Rhythm.UNITS / Rhythm.TICKS)


static func _follow_score(groups: Dictionary, staves: Array[Dictionary]) -> Variant:
	var rows: Array[Dictionary] = []
	var note_definitions := {}
	var written_start := 0
	for measure in groups.MasterBars.size():
		var master: Dictionary = groups.MasterBars[measure]
		var pickup: bool = measure == 0 and groups.MasterTrack[0].get("pickup", false)
		var pickup_units := 0
		var pickup_ticks := 0
		var exact_pickup := true
		var native_pickup := true
		var bars := _references(master, "Bars")
		if bars.size() != staves.size(): return null
		for staff_slot in bars.size():
			if bars[staff_slot] >= 0 and not groups.Bars.has(bars[staff_slot]): return null
			var bar: Dictionary = groups.Bars.get(bars[staff_slot], {})
			var voices := _references(bar, "Voices")
			var paper_voice := -1
			for voice_slot in voices.size():
				if voices[voice_slot] >= 0 and not groups.Voices.has(voices[voice_slot]): return null
				if voices[voice_slot] < 0: continue
				paper_voice += 1
				var voice: Dictionary = groups.Voices.get(voices[voice_slot], {})
				var beats := _references(voice, "Beats")
				var paper_beat := -1
				var beat_offset := 0
				var native_offset := 0
				for beat_slot in beats.size():
					if beats[beat_slot] >= 0 and not groups.Beats.has(beats[beat_slot]): return null
					if beats[beat_slot] < 0: continue
					paper_beat += 1
					var beat: Dictionary = groups.Beats.get(beats[beat_slot], {})
					var rhythm_id := _source_id(_field(beat, "Rhythm"))
					var rhythm: Dictionary = groups.Rhythms.get(rhythm_id, {})
					var native_duration := Rhythm.native_ticks(rhythm)
					var grace: bool = beat.get("grace", false)
					var ids := _references(beat, "Notes")
					for note_slot in ids.size():
						var id := ids[note_slot]
						if not groups.Notes.has(id) or rows.size() >= MAX_NOTES: return null
						if not note_definitions.has(id): note_definitions[id] = _describe_note(groups.Notes[id])
						var note: Dictionary = note_definitions[id]
						if note.is_empty(): continue
						var row := _make_row(note, staves[staff_slot], rows.size(), measure, [staff_slot, voice_slot, beat_slot, note_slot])
						row["_record_id"] = id
						row["_chord"] = ids.size() > 1
						row["_grace"] = grace
						row["paper_address"] = Vector4i(measure, int(staves[staff_slot].staff_index), paper_voice, paper_beat)
						row["paper_string"] = note.string
						row["_beat_link_in"] = beat.get("link_in", false)
						row["_beat_link_out"] = beat.get("link_out", false)
						row["_offset_units"] = beat_offset
						row["_offset_ticks"] = native_offset
						row["_duration_ticks"] = native_duration
						row["_written_tick"] = written_start + native_offset if written_start >= 0 and native_offset >= 0 else -1
						if native_duration > 0: row["duration_beats"] = float(native_duration) / Rhythm.TICKS
						if rhythm.get("rhythm", {}).has("tuplet"):
							var plain: Dictionary = rhythm.rhythm.duplicate()
							plain.erase("tuplet")
							row["written_beats"] = float(Rhythm.duration({"rhythm": plain})) / Rhythm.UNITS
						rows.append(row)
					if not grace:
						native_offset = native_offset + native_duration if native_offset >= 0 and native_duration > 0 else -1
						beat_offset = _ticks_to_units(native_offset) if native_offset >= 0 else -1
				if pickup:
					exact_pickup = exact_pickup and beat_offset >= 0
					pickup_units = maxi(pickup_units, beat_offset)
					native_pickup = native_pickup and native_offset >= 0
					pickup_ticks = maxi(pickup_ticks, native_offset)
		if pickup: master["pickup_units"] = pickup_units if exact_pickup else -1
		@warning_ignore("integer_division")
		var width := _measure_units(master) * Rhythm.TICKS / Rhythm.UNITS
		if pickup: width = pickup_ticks if native_pickup else -1
		written_start = written_start + width if written_start >= 0 and width > 0 else -1
	return rows


static func _describe_note(record: Dictionary) -> Dictionary:
	var midi := _source_id(_field(record, "Midi"))
	if not midi in range(128): return {}
	var addresses := {}
	for property: String in PITCH_FIELDS:
		var step := _field(record, property + ".Step")
		var octave := _source_id(_field(record, property + ".Octave"))
		var sign := _field(record, property + ".Accidental")
		if PITCH_CLASSES.has(step) and octave in range(13) and ACCIDENTALS.has(sign) and record.fields.has(property + ".Accidental"):
			addresses[property] = {"absolute": octave * 12 + int(PITCH_CLASSES[step]) + int(ACCIDENTALS[sign]), "flats": "b" in sign}
	return {"midi": midi, "string": _source_id(_field(record, "String")), "fret": _source_id(_field(record, "Fret")),
		"pitches": addresses, "unsafe": record.get("unsafe", false), "linked": record.get("linked", false),
		"techniques": record.get("techniques", []), "technique_linked": record.get("technique_linked", false),
		"link_in": record.get("link_in", false), "link_out": record.get("link_out", false),
		"technique_detail": record.get("technique_detail", "")}


static func _make_row(note: Dictionary, staff: Dictionary, index: int, measure: int, route: Array) -> Dictionary:
	var string: int = note.string
	var tuning: PackedInt32Array = staff.tuning
	var fret: int = note.fret
	var midi: int = note.midi
	var frets := maxi(int(staff.frets), fret) if fret <= 36 else int(staff.frets)
	var fretted: bool = not staff.percussion and note.pitches.size() == PITCH_FIELDS.size() and fret in range(frets + 1) \
		and string in range(tuning.size()) and tuning[string] in range(1, 128) \
		and tuning[string] + fret == midi
	return {"index": index, "part_id": staff.part_id, "part_name": staff.part_name, "measure": str(measure + 1),
		"midi": midi, "pitch": _pitch_name(midi), "editable": fretted, "_original_midi": midi, "_fret": fret,
		"_technique_position_ok": fretted, "_technique_marks": note.techniques, "_technique_linked": note.technique_linked,
		"_link_in": note.link_in, "_link_out": note.link_out, "_technique_detail": note.technique_detail,
		"_frets": frets, "_linked": note.linked, "_pitches": note.pitches, "_measure": measure, "_route": route,
		"_tuning": tuning, "duration_beats": 0.0}


static func _write_gpif(xml: PackedByteArray, document: Dictionary, edges := {}) -> PackedByteArray:
	var section_index: Dictionary = document["_index"]
	var state := _fork_state(xml, section_index)
	var pending := {}
	var edits: Dictionary = document._changes.duplicate()
	edits.merge(edges)
	for index: int in edits:
		var row: Dictionary = document["notes"][index]
		if edges.has(index):
			row = row.duplicate()
			var flags: int = edges[index]
			row["_detach_legato"] = flags & (Links.LEGATO_IN | Links.LEGATO_OUT)
			row["_technique_patches"] = []
			if flags & (Links.IN | Links.OUT):
				var link := GuitarTechniques.read(xml, section_index.groups.Notes[row._record_id])
				var patches: Variant = GuitarTechniques.detach_clipboard_edges(link, bool(flags & Links.IN), bool(flags & Links.OUT))
				if patches == null: return PackedByteArray()
				row["_technique_patches"] = patches
		var branch := _child(pending, row["_measure"])
		var route: Array = row["_route"]
		for depth in range(route.size() - 1): branch = _child(branch, route[depth])
		branch[route[-1]] = row
	var replacements: Array[Dictionary] = []
	replacements.assign(document["_tempo_edits"])
	for measure: int in pending:
		var master: Dictionary = state.groups.MasterBars[measure]
		var ids := _references(master, "Bars")
		for slot: int in pending[measure]:
			ids[slot] = _fork_record(state, "Bars", ids[slot], pending[measure][slot])
			if ids[slot] < 0: return PackedByteArray()
		replacements.append(_replacement(master.fields.Bars, _join_ids(ids)))
	return _finish_forks(state, section_index, replacements)


static func _fork_state(xml: PackedByteArray, section_index: Dictionary) -> Dictionary:
	return {"xml": xml, "groups": section_index.groups, "clones": {}, "next_id": {},
		"id_pattern": RegEx.create_from_string("\\bid\\s*=\\s*['\"]([0-9]+)['\"]")}


static func _finish_forks(state: Dictionary, section_index: Dictionary, replacements: Array[Dictionary]) -> PackedByteArray:
	for section: String in state.clones:
		var offset: int = section_index.insertion[section]
		replacements.append({"from": offset, "to": offset, "bytes": state.clones[section]})
	return _replace(state.xml, 0, state.xml.size(), replacements)


static func _child(parent: Dictionary, key: Variant) -> Dictionary:
	if not parent.has(key): parent[key] = {}
	return parent[key]


static func _fork_record(state: Dictionary, section: String, id: int, changes: Dictionary) -> int:
	var record: Dictionary = state.groups[section][id]
	var replacements: Array[Dictionary] = []
	if section == "Notes":
		if changes.has("_technique_patches"): replacements.assign(changes._technique_patches)
		if not changes.has("_technique_patches") or changes.midi != changes._original_midi or changes.has("_assigned_string"):
			_note_changes(record, changes, replacements)
	else:
		var child: String = REFERENCES[section]
		var ids := _references(record, child)
		for slot: int in changes:
			if section == "Beats" and changes[slot].get("_detach_legato", 0):
				replacements.append(Links.legato_patch(record, changes[slot]._detach_legato))
			ids[slot] = _fork_record(state, child, ids[slot], changes[slot])
			if ids[slot] < 0: return -1
		replacements.append(_replacement(record.fields[child], _join_ids(ids)))
	return _clone_record(state, section, record, replacements)


static func _next_id(state: Dictionary, section: String) -> int:
	if not state.next_id.has(section):
		state.next_id[section] = 0 if state.groups[section].is_empty() else int(state.groups[section].keys().max()) + 1
	var id: int = state.next_id[section]
	state.next_id[section] += 1
	return id if id < 2147483647 else -1


static func _append_record(state: Dictionary, section: String, bytes: PackedByteArray) -> void:
	if not state.clones.has(section): state.clones[section] = PackedByteArray()
	state.clones[section].append_array(bytes)
	state.clones[section].append(10)


static func _new_record(state: Dictionary, section: String, contents: String) -> int:
	var id := _next_id(state, section)
	if id < 0: return -1
	var element: String = COLLECTIONS[section]
	_append_record(state, section, ('<%s id="%d">%s</%s>' % [element, id, contents, element]).to_utf8_buffer())
	return id


static func _clone_record(state: Dictionary, section: String, record: Dictionary, replacements: Array[Dictionary],
		source_xml := PackedByteArray()) -> int:
	var new_id := _next_id(state, section)
	if new_id < 0: return -1
	var xml: PackedByteArray = state.xml if source_xml.is_empty() else source_xml
	var opening_end := _tag_end(xml, record.begin)
	if opening_end < 0 or opening_end >= record.end: return -1
	var opening := xml.slice(record.begin, opening_end).get_string_from_utf8()
	var id_match: RegExMatch = state.id_pattern.search(opening)
	if id_match == null: return -1
	var start := int(record.begin) + opening.substr(0, id_match.get_start(1)).to_utf8_buffer().size()
	var end := start + id_match.get_string(1).to_utf8_buffer().size()
	replacements.append({"from": start, "to": end, "bytes": str(new_id).to_utf8_buffer()})
	var bytes := _replace(xml, record.begin, record.end, replacements)
	if bytes.is_empty(): return -1
	_append_record(state, section, bytes)
	return new_id


static func _note_changes(record: Dictionary, row: Dictionary, replacements: Array[Dictionary]) -> void:
	var shift := int(row.midi) - int(row["_original_midi"])
	replacements.append(_replacement(record.fields.Midi, str(row.midi)))
	if row.has("_assigned_string"):
		var string_index: int = row._assigned_string
		replacements.append(_replacement(record.fields.String, str(string_index)))
		replacements.append(_replacement(record.fields.Fret, str(int(row.midi) - int(row._tuning[string_index]))))
	else:
		replacements.append(_replacement(record.fields.Fret, str(int(row["_fret"]) + shift)))
	for property: String in PITCH_FIELDS:
		var original: Dictionary = row["_pitches"][property]
		var absolute := int(original.absolute) + shift
		var pc := posmod(absolute, 12)
		var flats := bool(original.flats)
		var step: String = (FLAT_STEPS if flats else SHARP_STEPS)[pc]
		var sign := ("b" if flats else "#") if pc in ALTERED else ""
		for pair: Array in [["Step", step], ["Accidental", sign], ["Octave", str(floori(absolute / 12.0))]]:
			var field: Dictionary = record.fields[property + "." + str(pair[0])]
			if field.text != pair[1]: replacements.append(_replacement(field, pair[1]))


static func _replacement(field: Dictionary, text: String) -> Dictionary:
	if field.has("tag"): text = "<%s>%s</%s>" % [field.tag, text, field.tag]
	if field.has("rhythm_ref"): text = '<Rhythm ref="%s" />' % text
	return {"from": field.from, "to": field.to, "bytes": text.to_utf8_buffer()}


static func _replace(source: PackedByteArray, start: int, end: int, replacements: Array[Dictionary]) -> PackedByteArray:
	replacements.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return int(a.from) < int(b.from))
	var modified := PackedByteArray()
	var cursor := start
	for replacement: Dictionary in replacements:
		if int(replacement.from) < cursor or int(replacement.to) > end: return PackedByteArray()
		modified.append_array(source.slice(cursor, replacement.from))
		modified.append_array(replacement.bytes)
		cursor = replacement.to
	modified.append_array(source.slice(cursor, end))
	return modified


static func _field(record: Dictionary, key: String) -> String:
	return str(record.get("fields", {}).get(key, {}).get("text", ""))


static func _references(record: Dictionary, key: String) -> PackedInt32Array:
	return _ids(_field(record, key))


static func _ids(value: String) -> PackedInt32Array:
	var ids := PackedInt32Array()
	for item in value.replace("\n", " ").replace("\r", " ").replace("\t", " ").split(" ", false): ids.append(_source_id(item))
	return ids


static func _source_id(text: String) -> int:
	if not text.is_valid_int(): return -1
	var value := int(text)
	return value if value >= 0 and value < 2147483647 else -1


static func _join_ids(ids: PackedInt32Array) -> String:
	var parts := PackedStringArray()
	for id: int in ids: parts.append(str(id))
	return " ".join(parts)


static func _pitch_name(midi: int) -> String:
	var pc := posmod(midi, 12)
	return str(SHARP_STEPS[pc]) + ("♯" if pc in ALTERED else "") + str(floori(midi / 12.0) - 1)


static func _xml_text(parser: XMLParser) -> String:
	return parser.get_node_name() if parser.get_node_type() == XMLParser.NODE_CDATA else parser.get_node_data()


static func _tag_end(source: PackedByteArray, start: int) -> int:
	var quote := 0
	for index in range(start + 1, source.size()):
		var byte := source[index]
		if quote:
			if byte == quote: quote = 0
		elif byte in [34, 39]: quote = byte
		elif byte == 62: return index + 1
	return -1


static func _read_archive(path: String) -> Dictionary:
	var sizes := _zip_entry_sizes(path)
	if sizes.is_empty(): return {}
	var reader := ZIPReader.new()
	if reader.open(path) != OK: return {}
	var paths := reader.get_files()
	if paths.size() != sizes.size(): return {}
	var files := {}
	for index in paths.size():
		var entry: String = paths[index]
		if entry.is_empty() or files.has(entry) or entry.begins_with("/") or "\\" in entry or ":" in entry or ".." in entry.split("/"): return {}
		var bytes := reader.read_file(entry, true)
		if bytes.size() != sizes[index]: return {}
		files[entry] = bytes
	reader.close()
	return files


## Bound decompression via the ZIP32 central directory before reading members.


static func _write_archive(path: String, files: Dictionary) -> Error:
	var writer := ZIPPacker.new()
	var error := writer.open(path)
	if error != OK: return error
	for entry: String in files:
		if entry.ends_with("/"):
			error = writer.add_directory(entry)
		else:
			error = writer.start_file(entry)
			if error == OK:
				error = writer.write_file(files[entry])
				var file_close := writer.close_file()
				if error == OK: error = file_close
		if error != OK: break
	var closed := writer.close()
	return closed if error == OK else error


static func _failure(key: String) -> Dictionary:
	return {"ok": false, "error": key}
