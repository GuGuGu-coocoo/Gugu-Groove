extends "res://scripts/musicxml_record_reader.gd"
## Applies localized note and tempo edits without re-serializing the score.

const AudioTimeline := preload("res://scripts/score_audio_timeline.gd")
const TempoReader := preload("res://scripts/score_editor_musicxml_tempo.gd")
const SourceTuplets = preload("res://scripts/score_editor_musicxml_tuplets.gd")
const Rhythm := preload("res://scripts/score_editor_musicxml_rhythm.gd")
const PitchSpelling := preload("res://scripts/score_pitch_spelling.gd")
const GuitarMarks := preload("res://scripts/score_editor_guitar_marks.gd")
const GuitarTechniques := preload("res://scripts/score_editor_musicxml_technique_edit.gd")
const GuitarConnections := preload("res://scripts/score_editor_musicxml_connections.gd")
const Techniques := preload("res://scripts/score_editor_techniques.gd")
const Lines := preload("res://scripts/score_editor_musicxml_lines.gd")
const RhythmHeads := preload("res://scripts/score_editor_rhythm_heads.gd")
const Harmony := preload("res://scripts/score_editor_musicxml_harmony.gd")
const RepeatEditor := preload("res://scripts/score_editor_musicxml_repeats.gd")
const MeasureClipboard := preload("res://scripts/score_editor_musicxml_measure_clipboard.gd")
const MeasureStructure := preload("res://scripts/score_editor_musicxml_measure_structure.gd")
const MeasureHeaders := preload("res://scripts/score_editor_musicxml_headers.gd")
const ArchiveZip := preload("res://scripts/score_editor_musicxml_zip.gd")
const UNSUPPORTED := "editor.musicxml.unsupported"
const READ_ERROR := "editor.musicxml.read_error"
const PITCH_ERROR := "editor.musicxml.pitch_error"
const TEMPO_ERROR := "score_editor.midi_tempo_error"
const RHYTHM_ERROR := "editor.musicxml.rhythm_error"
const STEP_CLASSES := {"C": 0, "D": 2, "E": 4, "F": 5, "G": 7, "A": 9, "B": 11}
const NOTE_LINKS := ["tie", "tied", "slur", "glissando", "slide", "hammer-on", "pull-off"]


static func open_score(path: String) -> Dictionary:
	var absolute := ProjectSettings.globalize_path(path)
	var input := _read_bytes(absolute)
	if input.is_empty(): return _failure(READ_ERROR)
	var archive := {}
	var xml := input
	match path.get_extension().to_lower():
		"xml", "musicxml": pass
		"mxl":
			archive = _read_mxl(absolute, input)
			if archive.is_empty(): return _failure(UNSUPPORTED)
			xml = archive["files"][archive["root"]]
		_: return _failure(UNSUPPORTED)
	var revision := Revision.split(xml)
	xml = revision["xml"]
	var parsed := _parse_score(xml)
	if not parsed.get("ok", false): return parsed
	parsed["path"] = absolute
	parsed["_input"] = input
	parsed["_original_parts"] = parsed.parts
	parsed["_xml"] = xml
	parsed["_archive"] = archive
	parsed["_changes"] = {}
	parsed["_revision_total"] = parsed.notes.size()
	parsed["_revision_rhythms"] = {}
	parsed["_revision_inserts"] = {}
	parsed["_revision_bindings"] = {}
	parsed["_revision_moves"] = {}
	parsed["_revision_techniques"] = {}
	parsed["_revision_deleted"] = 0
	parsed["_saved_bpm"] = parsed.bpm
	parsed["_structural_dirty"] = false
	if revision.has("id") and revision["current"] == parsed.notes.size():
		parsed["_revision"] = revision["pitches"]
		parsed["_revision_total"] = revision["total"]
		parsed["_revision_rhythms"] = revision["rhythms"]
		parsed["_revision_inserts"] = revision["inserts"]
		parsed["_revision_bindings"] = revision["bindings"]
		parsed["_revision_moves"] = revision["moves"]
		parsed["_revision_techniques"] = revision["techniques"]
		parsed["_revision_deleted"] = revision["deleted"]
		parsed["history_id"] = revision["id"]
	elif revision["found"]:
		parsed["history_id"] = "score:" + Revision.digest(input)
	parsed["_track_record_ledger"] = TrackRevision.open(revision.get("track_ledger", {}) if revision.get("current", -1) == parsed.notes.size() else {}, parsed.notes, parsed._revision_inserts, parsed._revision_deleted)
	TrackRevision.begin(parsed)
	parsed["dirty"] = false
	return parsed


static func set_pitch(document: Dictionary, note_index: int, midi: int) -> Dictionary:
	var notes: Array = document.get("notes", [])
	if note_index < 0 or note_index >= notes.size() or midi < 12 or midi > 127: return _failure(PITCH_ERROR)
	var note: Dictionary = notes[note_index]
	if not note["editable"]: return _failure(PITCH_ERROR)
	var semitones := midi - int(note["_original_midi"])
	var elements: Dictionary = note["_elements"]
	if elements.has("fret") and not (int(elements["fret"]["text"]) + semitones in range(37)):
		return _failure(PITCH_ERROR)
	var changes: Dictionary = document["_changes"]
	if semitones == 0: changes.erase(note_index)
	else: changes[note_index] = midi
	note["midi"] = midi
	note["pitch"] = _pitch_name(_edited_spelling(note, midi)) if semitones else note["_original_pitch"]
	document["dirty"] = document["_structural_dirty"] or not changes.is_empty() or not document["_tempo_edits"].is_empty()
	return {"ok": true}


static func set_accidental(document: Dictionary, index: int, alter: int) -> Dictionary:
	if index not in range(document.get("notes", []).size()) or alter not in [-1, 0, 1]: return _failure(PITCH_ERROR)
	var written := _working_xml(document)
	if not written.ok: return written
	var note: Dictionary = written.parsed.notes[index]
	if not note.editable: return _failure(PITCH_ERROR)
	var fields: Dictionary = note._elements
	var spelling := {"step": str(fields.step.text), "alter": alter, "octave": int(fields.octave.text)}
	return _set_spelled_pitch(document, written, note, spelling, true)


static func set_staff_pitch(document: Dictionary, index: int, midi: int, spelling: Vector2i) -> Dictionary:
	if index not in range(document.get("notes", []).size()): return _failure(PITCH_ERROR)
	var pitch := _explicit_staff_spelling(midi, spelling)
	if pitch.is_empty(): return _failure(PITCH_ERROR)
	var written := _working_xml(document)
	if not written.ok: return written
	var note: Dictionary = written.parsed.notes[index]
	if not note.editable: return _failure(PITCH_ERROR)
	return _set_spelled_pitch(document, written, note, pitch, false)


static func matches_staff_spelling(note: Dictionary, midi: int, spelling: Vector2i) -> bool:
	var inferred := _edited_spelling(note, midi)
	return inferred.step == PitchSpelling.LETTERS[spelling.x] and int(inferred.alter) == spelling.y


static func _explicit_staff_spelling(midi: int, spelling: Vector2i) -> Dictionary:
	if spelling.x not in range(7) or absi(spelling.y) > 2: return {}
	var step := PitchSpelling.LETTERS[spelling.x]
	if posmod(int(STEP_CLASSES[step]) + spelling.y, 12) != posmod(midi, 12): return {}
	return {"step": step, "alter": spelling.y, "octave": PitchSpelling.octave(midi, spelling)}


static func _set_spelled_pitch(document: Dictionary, written: Dictionary, note: Dictionary, spelling: Dictionary,
		print_accidental: bool) -> Dictionary:
	var fields: Dictionary = note._elements
	var index := int(note.index)
	var midi: int = (spelling.octave + 1) * 12 + int(STEP_CLASSES[spelling.step]) + int(spelling.alter)
	if midi not in range(12, 128): return _failure(PITCH_ERROR)
	var shift := midi - int(note.midi)
	if fields.has("fret") and int(fields.fret.text) + shift not in range(37): return _failure(PITCH_ERROR)
	var patches: Array[Dictionary] = []
	_append_pitch_patches(patches, note, midi, true, spelling, print_accidental)
	if patches.is_empty(): return {"ok": true, "index": index}
	if shift: patches.append_array(MeasureClipboard.note_link_patches(written.parsed.notes, {index: shift}))
	var xml := _patched_xml(written.xml, patches)
	var parsed := _parse_score(xml)
	if not parsed.get("ok", false) or parsed.notes.size() != document.notes.size(): return _failure(PITCH_ERROR)
	var after: Dictionary = parsed.notes[index]
	if int(after.midi) != midi or after.pitch != _pitch_name(spelling) or _binding(after) != _binding(note, shift):
		return _failure(PITCH_ERROR)
	return _accept_rewritten_pitch(document, xml, parsed, note, midi, _binding(after))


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
			# A MIDI tempo in the shared playback contract is a 24-bit duration.
			if quarter_bpm < 60000000.0 / 0xffffff or quarter_bpm > 60000000.0:
				return _failure(TEMPO_ERROR)
			_replace_field(changes, field, String.num(value, 9).trim_suffix(".0"))
	document["_tempo_edits"] = changes
	document["bpm"] = base if changes.is_empty() else bpm
	document["dirty"] = document["_structural_dirty"] or not changes.is_empty() or not document["_changes"].is_empty()
	return {"ok": true, "bpm": document["bpm"]}


## The source reader is cached while the score is unchanged, as for beam editing.
static func tuplet_context(document: Dictionary, first: int, last: int) -> Dictionary:
	if first < 0 or last <= first or last >= document.get("notes", []).size(): return {}
	if not document.has("_beam_reader"):
		var reader := Rhythm.new(document._xml)
		reader.scan()
		document._beam_reader = reader
	var selection := SourceTuplets.selection(document._beam_reader, document.notes, first, last)
	return {"available": true, "count": selection.count} if not selection.is_empty() else {}


static func set_tuplet(document: Dictionary, first: int, last: int, actual: int, normal: int) -> Dictionary:
	var written := _working_xml(document)
	if not written.ok: return written
	var rhythm := Rhythm.new(written.xml)
	rhythm.scan()
	var plan := SourceTuplets.plan(rhythm, written.parsed.notes, first, last, actual, normal)
	if plan.is_empty(): return _failure(RHYTHM_ERROR)
	if actual > normal:
		plan.patches.append_array(MeasureClipboard.note_link_patches(written.parsed.notes, {last: 0}, true, true))
	var xml := _patched_xml(written.xml, plan.patches)
	var parsed := _parse_score(xml)
	if not parsed.get("ok", false) or parsed.notes.size() != document.notes.size(): return _failure(RHYTHM_ERROR)
	for i in range(first, last + 1):
		if not is_equal_approx(float(parsed.notes[i].beats), plan.beats): return _failure(RHYTHM_ERROR)
	var baseline: Dictionary = document._revision_rhythms
	for i in range(first, last + 1):
		if document._revision_inserts.has(i): continue
		var original := float(baseline.get(i, document.notes[i].beats))
		if is_equal_approx(original, plan.beats): baseline.erase(i)
		else: baseline[i] = original
	document._revision_bindings = _revision_bindings(document)
	_accept_working_xml(document, xml, parsed, _revision_changes(document))
	return {"ok": true, "index": first}


static func set_duration(document: Dictionary, note_index: int, beats: float) -> Dictionary:
	var notes: Array = document.get("notes", [])
	if note_index not in range(notes.size()): return _failure(RHYTHM_ERROR)
	var written := _working_xml(document)
	if not written.ok: return written
	var rhythm := Rhythm.new(written.xml)
	rhythm.scan()
	var edited := rhythm.duration(written.parsed.notes[note_index]._start, beats)
	if edited.is_empty(): return _failure(RHYTHM_ERROR)
	if edited.patches.is_empty(): return {"ok": true, "index": note_index}
	if beats < edited.old_beats:
		edited.patches.append_array(MeasureClipboard.note_link_patches(written.parsed.notes, {note_index: 0}, true, true))
	var selected := note_index
	var promotion := Vector2i(-1, -1)
	if edited.has("promote"):
		var move: Dictionary = edited.promote
		promotion = Vector2i(note_index, note_index) + move.relative
		if promotion.x >= notes.size() or promotion.y < 0 or written.parsed.notes[promotion.x]._start != move.member.start \
				or written.parsed.notes[promotion.y]._start != move.root.start: return _failure(RHYTHM_ERROR)
		selected = promotion.y if note_index == promotion.x else note_index + 1
		_promote_chord_head(written.xml, edited.patches, move)
	var xml := _patched_xml(written.xml, edited.patches)
	var parsed := _parse_score(xml)
	if not parsed.get("ok", false) or parsed.notes.size() != notes.size(): return _failure(RHYTHM_ERROR)
	for i in notes.size():
		var prior := i
		if i == promotion.y: prior = promotion.x
		elif i > promotion.y and i <= promotion.x: prior -= 1
		var expected: float = beats if prior == note_index else notes[prior].beats
		if parsed.notes[i].midi != notes[prior].midi or not is_equal_approx(parsed.notes[i].beats, expected):
			return _failure(RHYTHM_ERROR)
	var changes := _revision_changes(document)
	var baseline: Dictionary = document["_revision_rhythms"]
	if not document["_revision_inserts"].has(note_index):
		var original: float = baseline.get(note_index, edited.old_beats)
		if is_equal_approx(original, beats): baseline.erase(note_index)
		else: baseline[note_index] = original
	document["_revision_bindings"] = _revision_bindings(document)
	if promotion.x >= 0:
		changes = _move_revision(changes, promotion.x, promotion.y)
		for field in ["_revision_rhythms", "_revision_inserts", "_revision_bindings", "_revision_moves", "_revision_techniques"]:
			document[field] = _move_revision(document[field], promotion.x, promotion.y)
	_accept_working_xml(document, xml, parsed, changes)
	return {"ok": true, "index": selected}


## Move the whole head, including lyrics and fingering, before the original
## root. Apply all staged edits in the original coordinates before relocating.
static func _promote_chord_head(xml: PackedByteArray, patches: Array, move: Dictionary, departing := false) -> void:
	var root: Dictionary = move.root
	var member: Dictionary = move.member
	var marker: Vector2i = member.chord_span
	var local := [Rhythm._patch(marker.x, marker.y, "")]
	if move.transfer_beams and not member.has("beam"):
		var beams := ""
		for mark: Dictionary in root.get("all_beams", []):
			beams += xml.slice(mark.from, mark.to).get_string_from_utf8()
			if not departing: patches.append(Rhythm._patch(mark.from, mark.to, ""))
		if not beams.is_empty(): local.append(Rhythm._patch(member.beam_at, member.beam_at, beams))
	for i in range(patches.size() - 1, -1, -1):
		var patch: Dictionary = patches[i]
		if patch.from >= member.start and patch.from < member.end and patch.to <= member.end:
			local.append(patch)
			patches.remove_at(i)
	for patch: Dictionary in local:
		patch.from -= member.start
		patch.to -= member.start
	var head := _patched_xml(xml.slice(member.start, member.end), local)
	patches.append(Rhythm._patch(member.start, member.end, ""))
	patches.append(Rhythm._patch(root.start, root.start, head.get_string_from_utf8()))
	if not departing:
		var at := _tag_end(xml, root.start)
		patches.append(Rhythm._patch(at, at, "<%schord/>" % root.prefix))


static func add_guitar_part(document: Dictionary, name: String, reference_id: String) -> Dictionary:
	var written := _working_xml(document)
	if not written.ok: return written
	var planner := preload("res://scripts/score_editor_musicxml_part.gd").new(written.xml, reference_id)
	planner.reserve_saved_ids(document._original_parts)
	var plan := planner.plan(name)
	if plan.is_empty(): return _failure("editor.track.timeline_unsupported")
	var xml := _patched_xml(written.xml, plan.patches)
	var parsed := _parse_score(xml)
	if not parsed.get("ok", false) or parsed.parts.size() != document.parts.size() + 1 or parsed.notes.size() != document.notes.size():
		return _failure(UNSUPPORTED)
	document["_revision_bindings"] = _revision_bindings(document)
	_accept_working_xml(document, xml, parsed, _revision_changes(document))
	var added: Dictionary = document.get("_new_guitar_parts", {}).duplicate()
	added[plan.id] = name.strip_edges()
	document["_new_guitar_parts"] = added
	return {"ok": true, "part_id": plan.id}


static func insert_note(document: Dictionary, track_id: String, beat: float, midi: int, beats: float,
		string_index := -1, fret := -1, string_count := 0, written_letter := -1,
		entry_tuning: Array = [], hand_position := 0) -> Dictionary:
	if not (midi in range(12, 128) and (string_index == -1 or string_index in range(8))
			and (fret == -1 or fret in range(37)) and ((string_index < 0) == (fret < 0))):
		return _failure(RHYTHM_ERROR)
	var written := _working_xml(document)
	if not written.ok: return written
	var rhythm := Rhythm.new(written.xml)
	rhythm.scan()
	var insertion := rhythm.insertion(track_id, beat, beats)
	if insertion.is_empty(): return _failure(RHYTHM_ERROR)
	var written_midi := midi if written_letter >= 0 else midi - int(insertion.transpose)
	if written_midi not in range(12, 128): return _failure(RHYTHM_ERROR)
	var prefix: String = insertion.prefix
	var pitch := _spelling(written_midi, int(insertion.key_fifths))
	if written_letter >= 0:
		if written_letter > 6: return _failure(PITCH_ERROR)
		var step := "CDEFGAB"[written_letter]
		var semitone := int(STEP_CLASSES[step])
		var accidental := posmod(written_midi - semitone + 6, 12) - 6
		if absi(accidental) > 1: return _failure(PITCH_ERROR)
		pitch = {"step": step, "alter": accidental, "octave": floori((written_midi - accidental - semitone) / 12.0) - 1}
	var alter := Rhythm._element(prefix, "alter", str(pitch.alter)) if int(pitch.alter) != 0 else ""
	var head := Rhythm._element(prefix, "pitch", Rhythm._element(prefix, "step", pitch.step) + alter
		+ Rhythm._element(prefix, "octave", str(pitch.octave)))
	var fingering := ""
	if string_index < 0 and hand_position > 0:
		# Keyboard letters use the written staff pitch. Frets use the sounding
		# pitch, including the transposition in effect at the insertion point.
		var sounding := written_midi + int(insertion.transpose)
		var preferred := GuitarMarks.best_fret(sounding, entry_tuning, hand_position, GuitarMidiChart.MAX_FRET)
		string_index = preferred.x
		fret = preferred.y
	if string_index >= 0:
		var count: int = string_count if string_count in range(1, 9) else insertion.string_count
		if string_index >= count: return _failure(PITCH_ERROR)
		fingering = Rhythm._element(prefix, "notations", Rhythm._element(prefix, "technical",
			Rhythm._element(prefix, "string", str(count - string_index)) + Rhythm._element(prefix, "fret", str(fret))))
	insertion["text"] = insertion.before + Rhythm._element(prefix, "note", head + insertion.duration
		+ insertion.voice + insertion.type + insertion.staff + fingering) + insertion.after
	var xml := _patched_xml(written.xml, [insertion] + insertion.trailing)
	var parsed := _parse_score(xml)
	var old_notes: Array = written.parsed.notes
	if not parsed.get("ok", false) or parsed.notes.size() != old_notes.size() + 1: return _failure(RHYTHM_ERROR)
	var index := 0
	while index < old_notes.size() and int(old_notes[index]._start) < int(insertion.from): index += 1
	var note: Dictionary = parsed.notes[index]
	if note.part_id != track_id or int(note.midi) != written_midi or not is_equal_approx(float(note.beats), beats):
		return _failure(RHYTHM_ERROR)
	var changes := _shift_revision(_revision_changes(document), index)
	document["_revision_rhythms"] = _shift_revision(document["_revision_rhythms"], index)
	document["_revision_inserts"] = _shift_revision(document["_revision_inserts"], index)
	document["_revision_bindings"] = _shift_revision(_revision_bindings(document), index)
	document["_revision_moves"] = _shift_revision(document["_revision_moves"], index)
	document["_revision_techniques"] = _shift_revision(document["_revision_techniques"], index)
	document["_revision_inserts"][index] = true
	_accept_working_xml(document, xml, parsed, changes)
	return {"ok": true, "index": index}


static func _accept_working_xml(document: Dictionary, xml: PackedByteArray, parsed: Dictionary, pitches: Dictionary) -> void:
	document.merge(parsed, true)
	document.erase("_harmony_index")
	document.erase("_guitar_link_index")
	document.erase("_beam_reader")
	document["_xml"] = xml
	document["_changes"] = {}
	document["_revision"] = pitches
	document["_structural_dirty"] = true
	document["dirty"] = true


static func harmony_context(document: Dictionary, part: String, index: int, rest: Vector2i, choice := -1,
		mark := Vector3i(-1, -1, -1)) -> Dictionary:
	if not document.get("ok", false): return {}
	return _harmony_at(document, document._xml, part, index, rest, choice, mark)


static func harmony_choices(document: Dictionary, part: String, index: int, rest: Vector2i,
		mark := Vector3i(-1, -1, -1)) -> Array[Dictionary]:
	var choices: Array[Dictionary] = []
	if not document.get("ok", false): return choices
	var anchor := _harmony_anchor(document, document._xml, part, index, rest, mark)
	for slot: Dictionary in anchor.get("options", []):
		choices.append(Harmony.read(document._xml, slot))
	return choices


static func repeat_context(document: Dictionary) -> Dictionary:
	if not document.get("ok", false): return {}
	var layout := RepeatEditor.read(document._xml)
	return {"count": layout.parts[0].size(), "marks": layout.marks} if not layout.is_empty() else {}


static func measure_settings(document: Dictionary, bar: int, part: String, _backing: Dictionary) -> Dictionary:
	if not document.get("ok", false): return {}
	var written := _working_xml(document)
	if not written.ok: return {}
	return MeasureHeaders.inspect(written.parsed.merged({"_xml": written.xml}), bar, part)


static func set_measure_settings(document: Dictionary, bar: int, part: String, chosen: Dictionary, backing: Dictionary) -> Dictionary:
	var written := _working_xml(document)
	if not written.ok: return written
	var context := MeasureHeaders.inspect(written.parsed.merged({"_xml": written.xml}), bar, part)
	if context.is_empty(): return _failure(RHYTHM_ERROR)
	var timing := MeasureHeaders.timeline_changed(context, chosen)
	var patches: Variant = MeasureHeaders.patches(written.parsed.merged({"_xml": written.xml}), context, chosen)
	if patches == null: return _failure(RHYTHM_ERROR)
	if patches.is_empty(): return {"ok": true, "index": -1}
	var xml := _patched_xml(written.xml, patches)
	var parsed := _parse_score(xml)
	if not parsed.get("ok", false) or parsed.notes.size() != document.notes.size(): return _failure(RHYTHM_ERROR)
	for index in parsed.notes.size():
		var before: Dictionary = document.notes[index]
		var after: Dictionary = parsed.notes[index]
		if before.part_id != after.part_id or before.measure != after.measure or before.midi != after.midi or not is_equal_approx(before.beats, after.beats):
			return _failure(RHYTHM_ERROR)
	var duration_changed := bool(document.get("_repeat_duration_changed", false))
	if timing:
		var original_length := _playback_duration_seconds(backing)
		var current_length := _preview_playback_duration(xml)
		if current_length <= 0.0 or original_length <= 0.0: return _failure(RHYTHM_ERROR)
		duration_changed = TrackRevision.compare_timeline(document, original_length, current_length)
		AudioTimeline.stage(document, backing)
	_accept_working_xml(document, xml, parsed, _revision_changes(document))
	document["_repeat_duration_changed"] = duration_changed
	return {"ok": true, "index": -1}


static func edit_measure(document: Dictionary, bar: int, insert: bool, original_backing: Dictionary) -> Dictionary:
	var error := _failure("editor.notes.structure_unavailable")
	var written := _working_xml(document)
	if not written.ok: return written
	var plan := MeasureStructure.new(written.xml).plan(bar, insert, written.parsed._playback_tempos, written.parsed._tempo_fields)
	if plan.is_empty(): return error
	var xml := _patched_xml(written.xml, plan.patches)
	var parsed := _parse_score(xml)
	if not parsed.get("ok", false) or parsed.parts != document.parts: return error
	var revisions := _revision_data(document)
	revisions.moves = revisions.moves.duplicate()
	revisions.techniques = revisions.techniques.duplicate()
	var kept := {}
	for row: Dictionary in written.parsed.notes:
		if plan.removed.has(row._start):
			if not revisions.inserts.has(row.index): revisions.deleted += 1
			continue
		var next := kept.size()
		if next >= parsed.notes.size(): return error
		var after: Dictionary = parsed.notes[next]
		if row.part_id != after.part_id or row.midi != after.midi or not is_equal_approx(row.beats, after.beats): return error
		kept[row.index] = next
		if plan.changed_links.has(row._start) and not revisions.inserts.has(row.index) and not revisions.techniques.has(row.index):
			revisions.techniques[row.index] = []
		if plan.onsets.has(row._start) and not revisions.inserts.has(row.index):
			var before: float = plan.onsets[row._start]
			var baseline := float(revisions.moves.get(row.index, before))
			if is_equal_approx(before + float(plan.shift), baseline): revisions.moves.erase(row.index)
			else: revisions.moves[row.index] = baseline
	if kept.size() != parsed.notes.size(): return error
	var original_seconds := _playback_duration_seconds(original_backing)
	var current_seconds := _preview_playback_duration(xml)
	if original_seconds <= 0.0 or current_seconds <= 0.0: return error
	for field: String in ["pitches", "rhythms", "bindings", "inserts", "moves", "techniques"]:
		var shifted := {}
		for old_index: int in revisions[field]:
			if kept.has(old_index): shifted[kept[old_index]] = revisions[field][old_index]
		revisions[field] = shifted
	for field: String in ["rhythms", "bindings", "inserts", "moves", "techniques"]:
		document["_revision_" + field] = revisions[field]
	document["_revision_deleted"] = revisions.deleted
	_accept_working_xml(document, xml, parsed, revisions.pitches)
	document["_repeat_duration_changed"] = TrackRevision.compare_timeline(document, original_seconds, current_seconds)
	AudioTimeline.stage(document, original_backing, bar, insert)
	return {"ok": true, "index": -1}


static func shift_measure_occurrences(metadata: Dictionary, bar: int, insert: bool) -> Dictionary:
	return MeasureStructure.shift_occurrences(metadata, bar, insert)


static func copy_measures(document: Dictionary, part: String, first: int, last: int, move := false) -> Array[Dictionary]:
	var written := _working_xml(document)
	return MeasureClipboard.capture(written.xml, part, first, last, move) if written.ok else []


static func paste_measures(document: Dictionary, part: String, first: int, clip: Array[Dictionary], cut := false) -> Dictionary:
	var written := _working_xml(document)
	if not written.ok: return written
	var patches := MeasureClipboard.plan(written.xml, part, first, clip, cut)
	if patches.is_empty(): return _failure(RHYTHM_ERROR)
	var xml := _patched_xml(written.xml, patches)
	var parsed := _parse_score(xml)
	var note_count := 0
	for bar: Dictionary in clip: note_count += int(bar.get("notes", 0))
	var expected: int = document.notes.size() + note_count * (-1 if cut else 1)
	if not parsed.get("ok", false) or parsed.notes.size() != expected or expected <= 0: return _failure(RHYTHM_ERROR)
	var original := _revision_data(document)
	var moved := {"pitches": {}, "rhythms": {}, "inserts": {}, "bindings": {}, "moves": {}, "techniques": {}}
	var previous := 0
	var delta := 0
	var byte_spans: Array[Vector2i] = []
	var boundary_notes := {}
	for patch: Dictionary in patches:
		var width := str(patch.text).to_utf8_buffer().size()
		var start := int(patch.from) + delta
		byte_spans.append(Vector2i(start, start + width))
		delta += width - int(patch.to) + int(patch.from)
		if patch.get("playback_link", false): boundary_notes[patch.boundary_note] = true
	var selected := -1
	for note: Dictionary in parsed.notes:
		var at := int(note._start)
		if byte_spans.any(func(span: Vector2i) -> bool: return at >= span.x and at < span.y):
			if cut or note.part_id != part: return _failure(RHYTHM_ERROR)
			moved.inserts[note.index] = true
			selected = int(note.index)
			continue
		while previous < document.notes.size() and _measure_edit_contains(patches, int(written.parsed.notes[previous]._start)):
			if not cut: return _failure(RHYTHM_ERROR)
			if not original.inserts.has(previous): original.deleted += 1
			previous += 1
		if previous >= document.notes.size(): return _failure(RHYTHM_ERROR)
		var old: Dictionary = document.notes[previous]
		if old.part_id != note.part_id or old.midi != note.midi or not is_equal_approx(float(old.beats), float(note.beats)):
			return _failure(RHYTHM_ERROR)
		for field: String in moved:
			if original[field].has(previous): moved[field][note.index] = original[field][previous]
		if not original.inserts.has(previous) and boundary_notes.has(written.parsed.notes[previous]._start):
			if not moved.techniques.has(note.index): moved.techniques[note.index] = []
		previous += 1
	while previous < document.notes.size() and cut and _measure_edit_contains(patches, int(written.parsed.notes[previous]._start)):
		if not original.inserts.has(previous): original.deleted += 1
		previous += 1
	if previous != document.notes.size(): return _failure(RHYTHM_ERROR)
	for field: String in ["rhythms", "inserts", "bindings", "moves", "techniques"]:
		document["_revision_" + field] = moved[field]
	document["_revision_deleted"] = original.deleted
	_accept_working_xml(document, xml, parsed, moved.pitches)
	return {"ok": true, "index": selected}


static func _measure_edit_contains(patches: Array[Dictionary], at: int) -> bool:
	return patches.any(func(patch: Dictionary) -> bool: return at >= int(patch.from) and at < int(patch.to))


static func set_repeat_marks(document: Dictionary, marks: Dictionary, original_backing: Dictionary) -> Dictionary:
	var written := _working_xml(document)
	if not written.ok: return written
	var normalized := {}
	for index: int in marks:
		var mark: Dictionary = marks[index]
		var active := {}
		for field: String in ["start", "end", "ending"]:
			if mark.get(field, false): active[field] = mark[field]
		if not active.is_empty(): normalized[index] = active
	var layout := RepeatEditor.read(written.xml)
	if not layout.is_empty() and normalized == layout.marks: return {"ok": true, "index": -1}
	var edits: Variant = RepeatEditor.patches(layout, normalized)
	if edits == null: return _failure(RHYTHM_ERROR)
	if edits.is_empty(): return {"ok": true, "index": -1}
	var bytes := _patched_xml(written.xml, edits)
	var changed := _parse_score(bytes)
	if not changed.get("ok", false) or changed.notes.size() != document.notes.size() or RepeatEditor.read(bytes).get("marks", {}) != normalized:
		return _failure(RHYTHM_ERROR)
	var current_length := _preview_playback_duration(bytes)
	var original_length := _playback_duration_seconds(original_backing)
	if current_length <= 0.0 or original_length <= 0.0: return _failure(RHYTHM_ERROR)
	_accept_working_xml(document, bytes, changed, _revision_changes(document))
	document["_repeat_duration_changed"] = TrackRevision.compare_timeline(document, original_length, current_length)
	AudioTimeline.stage(document, original_backing)
	return {"ok": true, "index": -1}


static func _preview_playback_duration(bytes: PackedByteArray) -> float:
	var directory := ProjectSettings.globalize_path("user://editor_repeat_preview")
	if DirAccess.make_dir_recursive_absolute(directory) != OK: return 0.0
	var temp := directory.path_join("timeline-%d-%d.musicxml" % [OS.get_process_id(), Time.get_ticks_usec()])
	if _write_bytes(temp, bytes) != OK:
		if FileAccess.file_exists(temp): DirAccess.remove_absolute(temp)
		return 0.0
	var song := MusicXMLChart.load_file(temp)
	DirAccess.remove_absolute(temp)
	return _playback_duration_seconds(song.get("backing", {}))


static func _playback_duration_seconds(backing: Dictionary) -> float:
	var end := float(backing.get("length_beats", 0.0))
	var bpm := float(backing.get("bpm", 120.0))
	if end <= 0.0 or bpm <= 0.0: return 0.0
	var previous := 0.0
	var seconds := 0.0
	for event: Dictionary in backing.get("tempo_map", []):
		var beat := float(event.beat)
		if beat >= end: break
		seconds += (beat - previous) * 60.0 / bpm
		previous = beat
		bpm = float(event.bpm)
	return seconds + (end - previous) * 60.0 / bpm


static func _harmony_at(parsed: Dictionary, xml: PackedByteArray, part: String, index: int, rest: Vector2i,
		choice: int, mark: Vector3i) -> Dictionary:
	var anchor := _harmony_anchor(parsed, xml, part, index, rest, mark)
	if anchor.is_empty(): return {}
	var options: Array = anchor.options
	if options.is_empty(): return Harmony.read(xml, anchor)
	if choice < 0 and options.size() == 1: choice = 0
	return Harmony.read(xml, options[choice]) if choice in range(options.size()) else {}


static func _harmony_anchor(parsed: Dictionary, xml: PackedByteArray, part: String, index: int, rest: Vector2i,
		mark: Vector3i) -> Dictionary:
	var anchors := _harmony_anchors(parsed, xml)
	if mark.x >= 0:
		var options: Array = anchors.marks.get(part, {}).get(mark, [])
		return {} if options.is_empty() else {"options": options}
	if index in range(parsed.notes.size()) and parsed.notes[index].part_id == part:
		return anchors.notes.get(parsed.notes[index]._start, {})
	return anchors.rests.get(part, {}).get(rest, {}) if index == -1 else {}


static func _harmony_anchors(parsed: Dictionary, xml: PackedByteArray) -> Dictionary:
	if not parsed.has("_harmony_index"):
		var rhythm := Rhythm.new(xml)
		rhythm.scan()
		parsed._harmony_index = rhythm.harmony_index()
	return parsed._harmony_index


static func rest_print_context(document: Dictionary, part: String, rest: Vector2i) -> Dictionary:
	if not document.get("ok", false) or rest.x < 0: return {}
	return _print_rest_at(document, document._xml, part, rest)


static func _print_rest_at(parsed: Dictionary, xml: PackedByteArray, part: String, rest: Vector2i) -> Dictionary:
	var anchor: Dictionary = _harmony_anchors(parsed, xml).rests.get(part, {}).get(rest, {})
	return parsed.get("_print_rests", {}).get(anchor.get("note_start", -1), {})


static func set_harmony(document: Dictionary, part: String, index: int, rest: Vector2i, symbol: String, choice := -1,
		mark := Vector3i(-1, -1, -1)) -> Dictionary:
	var written := _working_xml(document)
	if not written.ok: return written
	var slot := _harmony_at(written.parsed, written.xml, part, index, rest, choice, mark)
	if slot.is_empty(): return _failure("editor.notes.structure_unavailable")
	if symbol == str(slot.name): return {"ok": true, "index": index}
	var changes := Harmony.patches(slot, symbol)
	if changes.is_empty(): return _failure("editor.notes.structure_unavailable")
	var xml := _patched_xml(written.xml, changes)
	var parsed := _parse_score(xml)
	if not parsed.get("ok", false) or parsed.notes.size() != document.notes.size(): return _failure(READ_ERROR)
	_accept_working_xml(document, xml, parsed, _revision_changes(document))
	return {"ok": true, "index": index}


static func rhythm_head(document: Dictionary, index: int) -> String:
	return RhythmHeads.read(RhythmHeads.members(document.get("notes", []), index))


static func set_rhythm_head(document: Dictionary, index: int, style: String) -> Dictionary:
	if style not in RhythmHeads.STYLES: return _failure("editor.notes.structure_unavailable")
	var working := _working_xml(document)
	if not working.ok: return working
	var group := RhythmHeads.members(working.parsed.notes, index)
	var previous := RhythmHeads.read(group)
	if previous == "unsupported": return _failure("editor.notes.structure_unavailable")
	if previous == style: return {"ok": true, "index": index}
	var changes: Array[Dictionary] = []
	for i in group.size():
		var row: Dictionary = group[i]
		var mark := RhythmHeads.notation(style, i == 0, row.beats)
		var at := int(row.get("_before_head", row._note_close))
		var fields := RhythmHeads.xml_fields(mark, row._prefix)
		if not fields.is_empty(): changes.append({"from": at, "to": at, "text": fields})
		for span: Vector2i in row.get("_head_fields", []):
			changes.append({"from": span.x, "to": span.y, "text": ""})
		if i == 0 and (style == "diamond" or previous == "diamond"):
			var position := RhythmHeads.middle_position_patch(working.xml, row._start, _tag_end(working.xml, row._start),
				style == "diamond")
			if not position.is_empty(): changes.append(position)
	var xml := _patched_xml(working.xml, changes)
	var parsed := _parse_score(xml)
	if not parsed.get("ok", false) or parsed.notes.size() != working.parsed.notes.size(): return _failure(READ_ERROR)
	document["_revision_bindings"] = _revision_bindings(document)
	_accept_working_xml(document, xml, parsed, _revision_changes(document))
	return {"ok": true, "index": index}


static func set_guitar_mark(document: Dictionary, index: int, field: String, value: Variant,
		part := "", rest := Vector2i(-1, -1), binding := {}) -> Dictionary:
	if index not in range(document.get("notes", []).size()) and rest.x < 0: return _failure(READ_ERROR)
	if not binding.is_empty() and field == "hand_position":
		var working := document.duplicate(true)
		var changed := set_fingering(working, index, binding.position.x, binding.position.y, binding.pitch, binding.strings)
		if changed.ok: changed = set_guitar_mark(working, index, field, value, part, rest)
		if changed.ok: document.merge(working, true)
		return changed
	var written := _working_xml(document)
	if not written.ok: return written
	var note: Dictionary
	if rest.x >= 0:
		if field not in ["fine", "hand_position"]: return _failure(READ_ERROR)
		note = _print_rest_at(written.parsed, written.xml, part, rest)
		if note.is_empty(): return _failure("editor.notes.structure_unavailable")
	else: note = written.parsed.notes[index]
	var patch := GuitarMarks.source_patch(written.xml, note, field, value)
	if patch.is_empty(): return _failure("editor.notes.structure_unavailable")
	var xml := _patched_xml(written.xml, [patch])
	if xml == written.xml: return {"ok": true, "index": index}
	var parsed := _parse_score(xml)
	if not parsed.get("ok", false) or parsed.notes.size() != written.parsed.notes.size(): return _failure(READ_ERROR)
	document["_revision_bindings"] = _revision_bindings(document)
	_accept_working_xml(document, xml, parsed, _revision_changes(document))
	return {"ok": true, "index": index}


static func guitar_technique_context(document: Dictionary, index: int) -> Dictionary:
	if index not in range(document.get("notes", []).size()): return {}
	var state := GuitarTechniques.read(document._xml, document.notes[index])
	if state.is_empty(): return state
	var connection := GuitarConnections.context(document, document._xml, index)
	if not connection.is_empty():
		state[&"connection"] = {"active": connection.active, "options": connection.options}
		if not connection.active.is_empty(): state.marks.append(connection.active)
	return state


static func set_guitar_connection(document: Dictionary, index: int, technique: String) -> Dictionary:
	const ERROR := "editor.technique.source_unavailable"
	if index not in range(document.get("notes", []).size()) or (not technique.is_empty() and technique not in Techniques.CONNECTIONS):
		return _failure(ERROR)
	var written := _working_xml(document)
	if not written.ok: return written
	var current := GuitarConnections.context(written.parsed, written.xml, index)
	if current.is_empty() or (not technique.is_empty() and technique not in current.options): return _failure(ERROR)
	if current.active == technique: return {"ok": true, "index": index}
	var note: Dictionary = written.parsed.notes[index]
	var edits := GuitarConnections.patches(note, written.parsed.notes[current.target], current, technique)
	if edits.is_empty(): return _failure(ERROR)
	var xml := _patched_xml(written.xml, edits)
	var parsed := _parse_score(xml)
	if not parsed.get("ok", false) or parsed.notes.size() != document.notes.size(): return _failure(ERROR)
	if GuitarConnections.context(parsed, xml, index).get("active", "?") != technique: return _failure(ERROR)
	if not document["_revision_inserts"].has(index):
		var independent: Array = GuitarTechniques.read(written.xml, note).get("marks", [])
		var prior := independent + ([] if current.active.is_empty() else [current.active])
		var next := independent + ([] if technique.is_empty() else [technique])
		prior.sort()
		next.sort()
		var baseline: Dictionary = document["_revision_techniques"]
		var old: Array = baseline.get(index, prior)
		if old == next: baseline.erase(index)
		else: baseline[index] = old
	_accept_working_xml(document, xml, parsed, _revision_changes(document))
	return {"ok": true, "index": index}


static func set_guitar_techniques(document: Dictionary, index: int, marks: Array) -> Dictionary:
	const ERROR := "editor.technique.source_unavailable"
	if (index not in range(document.get("notes", []).size()) or not Techniques.valid_set(marks)
			or not Techniques.connection(marks).is_empty()):
		return _failure(ERROR)
	var working := _working_xml(document)
	if not working.ok: return working
	var note: Dictionary = working.parsed.notes[index]
	var state := GuitarTechniques.read(working.xml, note)
	if state.is_empty() or not GuitarTechniques.can_change(state, marks):
		return _failure(ERROR)
	var added := marks.filter(func(mark: String) -> bool: return mark not in state.marks)
	if not Techniques.valid_position(added, state.position):
		return _failure("editor.technique.harmonic_frets" if "natural_harmonic" in marks else "editor.technique.slide_lower_fret")
	var next := marks.duplicate()
	next.sort()
	if next == state.marks: return {"ok": true, "index": index}
	var xml := _patched_xml(working.xml, GuitarTechniques.plan(note, state, next))
	var parsed := _parse_score(xml)
	if (not parsed.get("ok", false) or parsed.notes.size() != document.notes.size()
			or GuitarTechniques.read(xml, parsed.notes[index]).get("marks", []) != next):
		return _failure(ERROR)
	var baseline: Dictionary = document["_revision_techniques"]
	if not document["_revision_inserts"].has(index):
		var active: String = GuitarConnections.context(working.parsed, working.xml, index).get("active", "")
		var preserved := [] if active.is_empty() else [active]
		var before: Array = state.marks + preserved
		var after := next + preserved
		before.sort()
		after.sort()
		var original: Array = baseline.get(index, before)
		if after == original: baseline.erase(index)
		else: baseline[index] = original
	document["_revision_bindings"] = _revision_bindings(document)
	_accept_working_xml(document, xml, parsed, _revision_changes(document))
	return {"ok": true, "index": index}


static func _beam_break_plan(parsed: Dictionary, xml: PackedByteArray, index: int) -> Dictionary:
	if index not in range(parsed.get("notes", []).size()): return {}
	if not parsed.has("_beam_reader"):
		var reader := Rhythm.new(xml)
		reader.scan()
		parsed._beam_reader = reader
	return parsed._beam_reader.beam_break_plan(int(parsed.notes[index]._start))


static func beam_break_context(document: Dictionary, index: int) -> Dictionary:
	if not document.get("ok", false): return {"available": false, "broken": false}
	var plan := _beam_break_plan(document, document._xml, index)
	return {"available": not plan.is_empty(), "broken": bool(plan.get("broken", false))}


static func set_beam_break(document: Dictionary, index: int, broken: bool) -> Dictionary:
	var written := _working_xml(document)
	if not written.ok: return written
	var plan := _beam_break_plan(written.parsed, written.xml, index)
	if plan.is_empty(): return _failure("editor.notes.structure_unavailable")
	if plan.broken == broken: return {"ok": true, "index": index}
	var xml := _patched_xml(written.xml, plan.patches)
	var parsed := _parse_score(xml)
	if not parsed.get("ok", false) or parsed.notes.size() != document.notes.size(): return _failure(READ_ERROR)
	document["_revision_bindings"] = _revision_bindings(document)
	_accept_working_xml(document, xml, parsed, _revision_changes(document))
	return {"ok": true, "index": index}


static func set_notation_line(document: Dictionary, kind: String, first: int, last: int) -> Dictionary:
	if kind not in ["tie", "slur"] or first not in range(document.get("notes", []).size()):
		return _failure("editor.notes.structure_unavailable")
	var written := _working_xml(document)
	if not written.ok: return written
	var notes: Array = written.parsed.notes
	var rhythm := Rhythm.new(written.xml)
	rhythm.scan()
	var timing := rhythm.notation_timing(notes[first].part_id)
	var plan := Lines.plan(notes, timing, kind, first, last)
	if plan.is_empty():
		return _failure("editor.lines.same_pitch" if kind == "tie" else "editor.notes.structure_unavailable")
	var xml := _patched_xml(written.xml, plan.patches)
	var parsed := _parse_score(xml)
	if not parsed.get("ok", false) or parsed.notes.size() != notes.size(): return _failure(READ_ERROR)
	document["_revision_bindings"] = _revision_bindings(document)
	_accept_working_xml(document, xml, parsed, _revision_changes(document))
	return {"ok": true, "index": first if kind == "tie" else plan.last}


## Work on a detached copy. A failed drop must keep both original endpoints.
static func _detached_for_move(document: Dictionary, index: int) -> Dictionary:
	var written := _working_xml(document)
	if not written.ok: return written
	var patches := MeasureClipboard.note_link_patches(written.parsed.notes, {index: 0}, true)
	if patches.is_empty(): return written
	var xml := _patched_xml(written.xml, patches)
	var parsed := _parse_score(xml)
	if not parsed.get("ok", false) or parsed.notes.size() != document.notes.size(): return _failure(READ_ERROR)
	return {"ok": true, "xml": xml, "parsed": parsed}


## Lifting a chord leader may reorder the remaining heads. Reindex the
## ledger before removing the old leader so each prior change follows its tone.
static func _lift_revisions(document: Dictionary, index: int, promotion: Dictionary) -> Dictionary:
	var revisions := _revision_data(document)
	var relative := int(promotion.get("relative", Vector2i.ZERO).x)
	if relative > 1:
		for field in ["pitches", "rhythms", "bindings", "inserts", "moves", "techniques"]:
			revisions[field] = _move_revision(revisions[field], index + relative, index + 1)
	return revisions


static func remove_note(document: Dictionary, note_index: int) -> Dictionary:
	if note_index not in range(document.get("notes", []).size()): return _failure(RHYTHM_ERROR)
	var written := _detached_for_move(document, note_index)
	if not written.ok: return written
	var rhythm := Rhythm.new(written.xml)
	rhythm.scan()
	var cut := rhythm.lift_head(written.parsed.notes[note_index]._start)
	if cut.is_empty(): return _failure(RHYTHM_ERROR)
	var patches: Array = [cut.source] + cut.neighbors
	if cut.has("promote"): _promote_chord_head(written.xml, patches, cut.promote, true)
	var xml := _patched_xml(written.xml, patches)
	var parsed := _parse_score(xml)
	if not parsed.get("ok", false) or parsed.notes.size() != document.notes.size() - 1:
		return _failure(RHYTHM_ERROR)
	var revisions := _lift_revisions(document, note_index, cut.get("promote", {}))
	if not revisions.inserts.has(note_index): document["_revision_deleted"] += 1
	for field in ["rhythms", "bindings", "inserts", "moves", "techniques"]:
		document["_revision_" + field] = _shift_revision(revisions[field], note_index, true)
	_accept_working_xml(document, xml, parsed, _shift_revision(revisions.pitches, note_index, true))
	return {"ok": true, "index": -1}


static func move_note(document: Dictionary, note_index: int, beat: float, sounding_midi: int,
		spelling := Vector2i(-1, 0)) -> Dictionary:
	if note_index not in range(document.get("notes", []).size()) or sounding_midi not in range(128):
		return _failure(RHYTHM_ERROR)
	var written := _detached_for_move(document, note_index)
	if not written.ok: return written
	var notes: Array = written.parsed.notes
	var note: Dictionary = notes[note_index]
	var rhythm := Rhythm.new(written.xml)
	rhythm.scan()
	var move := rhythm.movement(note._start, beat)
	if move.is_empty(): return _failure(RHYTHM_ERROR)
	var destination: Dictionary = move.destination
	var source: Dictionary = move.source
	var midi := sounding_midi - int(destination.transpose)
	if midi not in range(12, 128) or destination.prefix != note._prefix:
		return _failure(RHYTHM_ERROR)
	var fields: Dictionary = note["_elements"]
	var changes: Array[Dictionary] = []
	if fields.has("fret"):
		var fret := int(fields.fret.text) + sounding_midi - (int(note.midi) + int(move.transpose))
		var original_string := int(fields.string.text)
		var occupied: Array = destination.get("occupied_strings", [])
		var tuning: Dictionary = destination.tuning
		if tuning != move.tuning:
			var line := int(destination.string_count) - original_string + 1
			fret = sounding_midi - int(tuning[line]) if tuning.has(line) else -1
		if fret not in range(37) or original_string in occupied or original_string > destination.string_count:
			var position := _free_position(sounding_midi, int(destination.string_count), tuning, occupied)
			if position.x < 0: return _failure(PITCH_ERROR)
			_replace_field(changes, fields.string, str(position.x))
			fret = position.y
			if note.get("_printed_marks", {}).has("circle_strings"):
				var circle: Dictionary = note._printed_marks.circle_strings
				var digit := _xml_circle_replacement(written.xml.slice(circle.from, circle.to), circle.value, position.x)
				if digit.is_empty(): return _failure(PITCH_ERROR)
				changes.append({"from": circle.from, "to": circle.to, "text": digit})
		_replace_field(changes, fields.fret, str(fret))
	if midi != int(note.midi) or (spelling.x >= 0 and not matches_staff_spelling(note, midi, spelling)):
		var destination_note := note.merged({"_key_fifths": destination.key_fifths}, true)
		_append_pitch_patches(changes, destination_note, midi, false, _explicit_staff_spelling(midi, spelling), false)
	changes.append({"from": move.duration_span.x, "to": move.duration_span.y, "text": str(destination.duration_units)})
	changes.append_array(move.local)
	var start: int = source.from
	for change: Dictionary in changes:
		change.from -= start
		change.to -= start
	var fragment := _patched_xml(written.xml.slice(start, source.to), changes)
	destination["text"] = destination.before + fragment.get_string_from_utf8() + destination.after
	var patches: Array = [source, destination] + destination.trailing + move.neighbors
	if not move.promote.is_empty(): _promote_chord_head(written.xml, patches, move.promote, true)
	var xml := _patched_xml(written.xml, patches)
	var parsed := _parse_score(xml)
	if not parsed.get("ok", false) or parsed.notes.size() != notes.size(): return _failure(RHYTHM_ERROR)
	var index := 0
	while index < notes.size() and int(notes[index]._start) < int(destination.from): index += 1
	if index > note_index: index -= 1
	var moved: Dictionary = parsed.notes[index]
	if moved.part_id != note.part_id or int(moved.midi) != midi or not is_equal_approx(float(moved.beats), float(move.beats)):
		return _failure(RHYTHM_ERROR)
	var revisions := _lift_revisions(document, note_index, move.promote)
	var pitches: Dictionary = revisions.pitches
	var moves: Dictionary = revisions.moves
	if not revisions.inserts.has(note_index):
		var original_midi: int = pitches.get(note_index, note.midi)
		if midi == original_midi: pitches.erase(note_index)
		else: pitches[note_index] = original_midi
		var original_beat: float = moves.get(note_index, move.old_beat)
		if is_equal_approx(beat, original_beat): moves.erase(note_index)
		else: moves[note_index] = original_beat
	var bindings: Dictionary = revisions.bindings
	if bindings.has(note_index) and bindings[note_index] == _binding(moved): bindings.erase(note_index)
	for field in ["rhythms", "bindings", "inserts", "moves", "techniques"]:
		document["_revision_" + field] = _move_revision(revisions[field], note_index, index)
	_accept_working_xml(document, xml, parsed, _move_revision(pitches, note_index, index))
	return {"ok": true, "index": index}


static func _free_position(midi: int, count: int, tuning: Dictionary, occupied: Array) -> Vector2i:
	for number in range(1, count + 1):
		if number in occupied: continue
		var string := count - number
		var base: int = tuning.get(string + 1, -1)
		if tuning.is_empty() and count == Rhythm.STANDARD_TUNING.size(): base = Rhythm.STANDARD_TUNING[string]
		if base >= 0 and midi - base in range(37): return Vector2i(number, midi - base)
	return Vector2i(-1, -1)


static func set_fingering(document: Dictionary, note_index: int, string_index: int, fret: int,
		sounding_midi := -1, string_count := 0, spelling := Vector2i(-1, 0)) -> Dictionary:
	if note_index not in range(document.get("notes", []).size()) or string_index not in range(8) or fret not in range(37):
		return _failure(PITCH_ERROR)
	var written := _working_xml(document)
	if not written.ok: return written
	var note: Dictionary = written.parsed.notes[note_index]
	if not note.editable: return _failure(PITCH_ERROR)
	var rhythm := Rhythm.new(written.xml)
	rhythm.scan()
	var resolved := rhythm.written_fret_position(note._start, string_index, fret, sounding_midi, string_count)
	if resolved.is_empty() or int(resolved.midi) not in range(12, 128): return _failure(PITCH_ERROR)
	var midi: int = resolved.midi
	var musicxml_string: int = resolved.string
	var binding := "%d/%d" % [musicxml_string, fret]
	if int(note.midi) == midi and _binding(note) == binding: return {"ok": true, "index": note_index}
	var changes: Array[Dictionary] = []
	if int(note.midi) != midi:
		_append_pitch_patches(changes, note, midi, false, _explicit_staff_spelling(midi, spelling), false)
	var fields: Dictionary = note["_elements"]
	var moved_string: bool = fields.has("string") and int(fields.string.text) != musicxml_string
	if moved_string or midi != int(note.midi):
		changes.append_array(MeasureClipboard.note_link_patches(written.parsed.notes, {note_index: midi - int(note.midi)}, moved_string))
	if fields.has("fret"):
		_replace_field(changes, fields.fret, str(fret))
		_replace_field(changes, fields.string, str(musicxml_string))
		if note.get("_printed_marks", {}).has("circle_strings") and int(fields.string.text) != musicxml_string:
			var circle: Dictionary = note._printed_marks.circle_strings
			var fragment := _xml_circle_replacement(written.xml.slice(circle.from, circle.to), circle.value, musicxml_string)
			if fragment.is_empty(): return _failure(PITCH_ERROR)
			changes.append({"from": circle.from, "to": circle.to, "text": fragment})
	else:
		var prefix: String = note._prefix
		var fragment := Rhythm._element(prefix, "string", str(musicxml_string)) + Rhythm._element(prefix, "fret", str(fret))
		var offset: int = note.get("_tech_end", -1)
		if offset < 0:
			fragment = Rhythm._element(prefix, "technical", fragment)
			offset = note.get("_notation_end", -1)
		if offset < 0:
			fragment = Rhythm._element(prefix, "notations", fragment)
			offset = note._position_notations
		changes.append({"from": offset, "to": offset, "text": fragment})
	var xml := _patched_xml(written.xml, changes)
	var parsed := _parse_score(xml)
	if (not parsed.get("ok", false) or parsed.notes.size() != document.notes.size()
			or int(parsed.notes[note_index].midi) != midi or _binding(parsed.notes[note_index]) != binding):
		return _failure(PITCH_ERROR)
	return _accept_rewritten_pitch(document, xml, parsed, note, midi, binding)


static func _xml_circle_replacement(original: PackedByteArray, digit: String, string_number: int) -> String:
	if string_number not in range(1, GuitarMarks.CIRCLED.size() + 1): return ""
	return original.get_string_from_utf8().replace(digit, GuitarMarks.CIRCLED[string_number - 1])


static func _accept_rewritten_pitch(document: Dictionary, xml: PackedByteArray, parsed: Dictionary, note: Dictionary,
		midi: int, binding: String) -> Dictionary:
	var note_index: int = note.index
	var pitches := _revision_changes(document)
	var bindings := _revision_bindings(document)
	if not document["_revision_inserts"].has(note_index):
		var origin: int = pitches.get(note_index, note.midi)
		var original_binding: String = bindings.get(note_index, _binding(note, origin - int(note.midi)))
		if origin == midi: pitches.erase(note_index)
		else: pitches[note_index] = origin
		if original_binding == binding: bindings.erase(note_index)
		else: bindings[note_index] = original_binding
	document["_revision_bindings"] = bindings
	_accept_working_xml(document, xml, parsed, pitches)
	return {"ok": true, "index": note_index}


static func _shift_revision(prior: Dictionary, at: int, remove := false) -> Dictionary:
	var shifted := {}
	for index: int in prior:
		if remove and index == at: continue
		var shift := -int(index > at) if remove else int(index >= at)
		shifted[index + shift] = prior[index]
	return shifted


static func _move_revision(prior: Dictionary, from: int, to: int) -> Dictionary:
	var moved := _shift_revision(_shift_revision(prior, from, true), to)
	if prior.has(from): moved[to] = prior[from]
	return moved


static func read_history_id(path: String) -> String:
	return str(read_record_identity(path).get("id", ""))


static func record_change(document: Dictionary) -> Dictionary:
	var revision := _revision_data(document)
	var total: int = document.get("_revision_total", 0)
	var duration_changed := TrackRevision.duration_changed(document, document.get("_part_duration_changed", false) or document.get("_repeat_duration_changed", false))
	var changed := Revision.change_count(revision)
	return {"changed": changed, "total": total, "duration_changed": duration_changed,
		"will_inherit": not duration_changed and Revision.inherits(changed, total)}


static func _revision_changes(document: Dictionary) -> Dictionary:
	var baseline: Dictionary = document.get("_revision", {}).duplicate()
	for index: int in document.get("_changes", {}):
		if document["_revision_inserts"].has(index): continue
		var note: Dictionary = document["notes"][index]
		var original: int = baseline.get(index, note["_original_midi"])
		if note["midi"] == original: baseline.erase(index)
		else: baseline[index] = original
	return baseline


static func _revision_data(document: Dictionary) -> Dictionary:
	return {"pitches": _revision_changes(document), "rhythms": document.get("_revision_rhythms", {}),
		"inserts": document.get("_revision_inserts", {}), "bindings": _revision_bindings(document),
		"moves": document.get("_revision_moves", {}), "techniques": document.get("_revision_techniques", {}),
		"deleted": document.get("_revision_deleted", 0)}


static func _revision_bindings(document: Dictionary) -> Dictionary:
	var baseline: Dictionary = document.get("_revision_bindings", {}).duplicate()
	for index: int in document.get("_changes", {}):
		var note: Dictionary = document.notes[index]
		if baseline.has(index) and _binding(note, int(note.midi) - int(note._original_midi)) == baseline[index]:
			baseline.erase(index)
	return baseline


static func _binding(note: Dictionary, semitones := 0) -> String:
	var fields: Dictionary = note["_elements"]
	return "%d/%d" % [int(fields.string.text), int(fields.fret.text) + semitones] if fields.has("fret") else ""


static func write_audition_copy(document: Dictionary, path: String) -> Dictionary:
	if not document.get("ok", false): return {}
	var archive: Dictionary = document["_archive"]
	var extensions := ["xml", "musicxml"] if archive.is_empty() else ["mxl"]
	if path.get_extension().to_lower() not in extensions: return {}
	var destination := ProjectSettings.globalize_path(path).simplify_path()
	if destination == str(document.get("path", "")).simplify_path(): return {}
	var directory := DirAccess.open(destination.get_base_dir())
	var filename := destination.get_file()
	if directory == null or directory.is_link(filename) or directory.file_exists(filename) or directory.dir_exists(filename): return {}
	var serialized := _serialize_edits(document)
	if not serialized.ok: return {}
	var error := _write_bytes(destination, serialized.xml) if archive.is_empty() else _write_mxl(destination, archive, serialized.xml)
	if error == OK:
		serialized.parsed["path"] = destination
		serialized.parsed["_xml"] = serialized.xml
		return serialized.parsed
	DirAccess.remove_absolute(destination)
	return {}


static func save(document: Dictionary, history_id: String = "", confirm_new_record := false, pin_history := false) -> Dictionary:
	if not document.get("ok", false): return _failure(READ_ERROR)
	var id := str(document.get("history_id", history_id))
	var pin_copy: bool = pin_history and not id.is_empty() and not document.notes.is_empty()
	if not document.get("dirty", false) and not pin_copy: return {"ok": true, "history_id": id}
	var revision := _revision_data(document)
	var change := record_change(document)
	var total: int = change.total
	var inherit: bool = change.will_inherit
	if (change.duration_changed or document._track_record_ledger.has("audio_timeline")) and id.is_empty(): id = "score:" + Revision.digest(document["_input"])
	if not id.is_empty():
		if not Revision.valid_id(id): return _failure(READ_ERROR)
		if not inherit and not confirm_new_record: return _failure("editor.musicxml.record_confirmation")
	var path: String = document["path"]
	var input: PackedByteArray = document["_input"]
	if _read_bytes(path) != input: return _failure("editor.metadata.changed")
	var serialized := _serialize_edits(document, true)
	if not serialized.ok: return serialized
	var xml: PackedByteArray = serialized.xml
	var parsed: Dictionary = serialized.parsed
	var contents := xml
	var ledger: Dictionary = document._track_record_ledger
	if not id.is_empty():
		var edited := {}
		for field: String in ["pitches", "rhythms", "bindings", "moves", "techniques", "inserts"]: edited.merge(revision[field])
		ledger = TrackRevision.for_save(document, edited, id, not inherit, change.duration_changed)
		id = TrackRevision.record_id(ledger, inherit, Revision.digest(xml))
		contents = Revision.attach(xml, id, total, revision, ledger)
		if contents.is_empty(): return _failure("editor.metadata.write_error")
	var temporary := path + ".%d.tmp" % Time.get_ticks_usec()
	var archive: Dictionary = document["_archive"]
	var error := _write_bytes(temporary, contents) if archive.is_empty() else _write_mxl(temporary, archive, contents)
	if error != OK:
		DirAccess.remove_absolute(temporary)
		return _failure("editor.metadata.write_error")
	var written := _read_bytes(temporary)
	var written_archive := _read_mxl(temporary, written) if not archive.is_empty() else {}
	var valid := written == contents if archive.is_empty() else _archive_matches(archive, written_archive, contents)
	if written.is_empty() or not valid:
		DirAccess.remove_absolute(temporary)
		return _failure("editor.metadata.write_error")
	if _read_bytes(path) != input:
		DirAccess.remove_absolute(temporary)
		return _failure("editor.metadata.changed")
	if DirAccess.rename_absolute(temporary, path) != OK:
		DirAccess.remove_absolute(temporary)
		return _failure("editor.metadata.write_error")
	document.merge(parsed, true)
	document["_track_record_ledger"] = ledger
	document["_input"] = written
	document["_archive"] = written_archive
	document["_original_parts"] = parsed.parts
	for field: String in ["_track_source_hash", "_part_duration_changed", "_before_part_length", "_before_part_tempos", "_duplicated_parts"]: document.erase(field)
	document.erase("_harmony_index")
	document.erase("_guitar_link_index")
	document.erase("_beam_reader")
	document["_xml"] = xml
	document["_changes"] = {}
	document["_revision"] = revision.pitches if not id.is_empty() else {}
	document["_revision_rhythms"] = revision.rhythms if not id.is_empty() else {}
	document["_revision_inserts"] = revision.inserts if not id.is_empty() else {}
	document["_revision_bindings"] = revision.bindings if not id.is_empty() else {}
	document["_revision_moves"] = revision.moves if not id.is_empty() else {}
	document["_revision_techniques"] = revision.techniques if not id.is_empty() else {}
	document["_revision_deleted"] = revision.deleted if not id.is_empty() else 0
	document["_revision_total"] = total if not id.is_empty() else parsed.notes.size()
	document["_saved_bpm"] = parsed.bpm
	document.erase("_repeat_duration_changed")
	document["_structural_dirty"] = false
	if not id.is_empty(): document["history_id"] = id
	document["dirty"] = false
	return {"ok": true, "history_id": id}


static func _archive_matches(original: Dictionary, written: Dictionary, xml: PackedByteArray) -> bool:
	if written.get("root", "") != original.root or written.get("paths", []) != original.paths: return false
	for path: String in original.paths:
		var wanted: PackedByteArray = xml if path == original.root else original.files[path]
		if written.files[path] != wanted: return false
	return true


static func _serialize_edits(document: Dictionary, for_save := false) -> Dictionary:
	var xml := _write_xml(document, for_save)
	var parsed := _parse_score(xml)
	if not parsed.get("ok", false) or parsed["notes"].size() != document["notes"].size(): return _failure(PITCH_ERROR)
	for index: int in document["_changes"]:
		if parsed["notes"][index]["midi"] != document["_changes"][index]: return _failure(PITCH_ERROR)
	if not document["_tempo_edits"].is_empty() and (not parsed["tempo_editable"] or not is_equal_approx(parsed["bpm"], document["bpm"])):
		return _failure(TEMPO_ERROR)
	return {"ok": true, "xml": xml, "parsed": parsed}


static func _working_xml(document: Dictionary) -> Dictionary:
	if not document.get("ok", false): return _failure(READ_ERROR)
	if document["_changes"].is_empty() and document["_tempo_edits"].is_empty():
		return {"ok": true, "xml": document["_xml"], "parsed": document}
	return _serialize_edits(document)


static func _parse_score(xml: PackedByteArray) -> Dictionary:
	if xml.is_empty() or xml.size() > MAX_ARCHIVE_BYTES: return _failure(READ_ERROR)
	var parser := XMLParser.new()
	if parser.open_buffer(xml) != OK: return _failure(READ_ERROR)
	var tempo := TempoReader.new(xml)
	var stack: Array[Dictionary] = []
	var notes: Array[Dictionary] = []
	var names := {}
	var listed_parts := PackedStringArray()
	var part_order := PackedStringArray()
	var note: Dictionary = {}
	var part_id := ""
	var measure := ""
	var note_ordinal := 0
	var onset_marks := {}
	var next_position := {}
	var printed_rests := {}
	var octave_defaults: Array[Dictionary] = []
	var divisions := 1.0
	var fifths := 0
	var saw_root := false
	var result := parser.read()
	while result == OK:
		var type := parser.get_node_type()
		if type == XMLParser.NODE_UNKNOWN:
			var offset := parser.get_node_offset()
			if xml.slice(offset, offset + 9).get_string_from_ascii().to_upper() == "<!DOCTYPE" and _has_internal_subset(xml, offset):
				return _failure(UNSUPPORTED)
		elif type == XMLParser.NODE_ELEMENT:
			var full_name := parser.get_node_name()
			var name := _local_name(full_name)
			var parent := str(stack.back()["name"]) if not stack.is_empty() else ""
			if stack.is_empty():
				if saw_root or name != "score-partwise": return _failure(UNSUPPORTED)
				saw_root = true
			if name == "score-part" and parent == "part-list":
				listed_parts.append(parser.get_named_attribute_value_safe("id"))
			if name == "part" and parent == "score-partwise":
				part_id = parser.get_named_attribute_value_safe("id")
				part_order.append(part_id)
				note_ordinal = 0
				divisions = 1.0
				fifths = 0
			if name == "measure" and parent == "part":
				measure = parser.get_named_attribute_value_safe("number")
				onset_marks = {}
				next_position = {}
			if name in ["backup", "forward"] and parent == "measure":
				onset_marks = {}
				next_position = {}
			if name == "note" and parent == "measure":
				note = {"part_id": part_id, "measure": measure, "paper_ordinal": note_ordinal, "beats": 0.0,
					"_start": parser.get_node_offset(), "_prefix": full_name.trim_suffix(name), "_elements": {}, "_unsafe": false,
					"_key_fifths": fifths}
				note_ordinal += 1
			if not note.is_empty() and name == "harmonic" and parent == "technical": note["_harmonic"] = true
			if not note.is_empty() and parent == "note":
				if name in ["stem", "notehead", "notehead-text", "staff", "beam", "notations", "lyric", "play", "listen"] and not note.has("_before_head"):
					note["_before_head"] = parser.get_node_offset()
				if name == "notehead-text" or (name in ["stem", "notehead"] and (parser.is_empty() or parser.get_attribute_count() > 0)):
					note["_complex_head"] = true
				if name == "chord": note["_chord"] = true
				if name == "rest": note["_rest"] = true
				if name == "accidental": note["accidental_parentheses"] = parser.get_named_attribute_value_safe("parentheses") == "yes"
			if not note.is_empty() and parent == "note" and name in ["time-modification", "stem", "notehead", "notehead-text",
					"staff", "beam", "notations", "lyric", "play", "listen"] and not note.has("_before_accidental"):
				note["_before_accidental"] = parser.get_node_offset()
			if not note.is_empty() and parent == "note" and name in ["lyric", "play", "listen"] and not note.has("_position_notations"):
				note["_position_notations"] = parser.get_node_offset()
			var sound_end := _tag_end(xml, parser.get_node_offset()) if name == "sound" and parser.has_attribute("tempo") else -1
			tempo.begin(name, parent, parser, sound_end)
			if not note.is_empty() and name in NOTE_LINKS and parent in ["note", "notations", "technical"]:
				if not note.has("_line_marks"): note["_line_marks"] = []
				var offset := parser.get_node_offset()
				note._line_marks.append({"tag": name, "type": parser.get_named_attribute_value_safe("type"),
					"number": int(parser.get_named_attribute_value("number")) if parser.has_attribute("number") else 1,
					"from": offset, "to": _tag_end(xml, offset) if parser.is_empty() else -1})
			if not parser.is_empty():
				stack.append({"name": name, "full_name": full_name, "start": parser.get_node_offset(), "text": "",
					"id": parser.get_named_attribute_value_safe("id") if name == "score-part" else ""})
			elif not note.is_empty() and name in ["note", "pitch", "step", "alter", "octave", "accidental", "string", "fret"]:
				if name == "note": note = {}
				else: note["_unsafe"] = true
		elif type in [XMLParser.NODE_TEXT, XMLParser.NODE_CDATA] and not stack.is_empty():
			stack.back()["text"] += parser.get_node_data()
		elif type == XMLParser.NODE_ELEMENT_END:
			if stack.is_empty(): return _failure(READ_ERROR)
			var element: Dictionary = stack.pop_back()
			if element["full_name"] != parser.get_node_name(): return _failure(READ_ERROR)
			var name: String = element["name"]
			var parent := str(stack.back()["name"]) if not stack.is_empty() else ""
			var text := str(element["text"]).strip_edges()
			var tempo_body := _tag_end(xml, element["start"]) if name == "per-minute" and parent == "metronome" else -1
			tempo.finish(name, parent, text, tempo_body, parser.get_node_offset())
			# Some readers (including music21) require explicit diatonic steps for
			# octave shifts. Zero is unambiguous only for a pure octave transposition.
			if parent == "transpose":
				match name:
					"diatonic": stack.back()["diatonic"] = true
					"chromatic":
						if text.is_valid_int() and int(text) == 0:
							stack.back()["zero_chromatic"] = element
					"octave-change": stack.back()["octave"] = true
			elif name == "transpose" and parent == "attributes" and element.has("octave") \
					and element.has("zero_chromatic") and not element.has("diatonic"):
				var chromatic: Dictionary = element.zero_chromatic
				var tag := str(chromatic.full_name).trim_suffix("chromatic") + "diatonic"
				octave_defaults.append({"from": chromatic.start, "to": chromatic.start, "text": "<%s>0</%s>" % [tag, tag]})
			if name == "direction" and parent == "measure":
				var direction := GuitarMarks.read_direction(xml, element.start, _tag_end(xml, parser.get_node_offset()))
				match direction.get("field", ""):
					"hand_position": next_position = direction
					"fine":
						if not onset_marks.is_empty(): onset_marks.fine = direction
			if name == "part-name" and parent == "score-part": names[stack.back()["id"]] = text
			if name == "fifths" and parent == "key" and text.is_valid_int(): fifths = clampi(int(text), -7, 7)
			if name == "divisions" and parent == "attributes" and text.is_valid_float() and float(text) > 0.0:
				divisions = float(text)
			if not note.is_empty():
				if name == "note" and parent == "measure":
					if onset_marks.is_empty() or not note.get("_chord", false):
						onset_marks = {"start": note._start, "members": 0}
						if not next_position.is_empty(): onset_marks.hand_position = next_position
					next_position = {}
					onset_marks.members += 1
					note["_note_close"] = parser.get_node_offset()
					onset_marks.end = _tag_end(xml, parser.get_node_offset())
					note["_onset_marks"] = onset_marks
					if note.get("_rest", false): printed_rests[note._start] = note
					if not note.has("_position_notations"): note["_position_notations"] = parser.get_node_offset()
					_finish_note(note, notes)
					note = {}
				elif parent == "note" and name in ["stem", "notehead"]:
					note["written_" + name] = text
					if not note.has("_head_fields"): note["_head_fields"] = []
					note._head_fields.append(Vector2i(element.start, _tag_end(xml, parser.get_node_offset())))
				elif name == "duration" and parent == "note" and text.is_valid_float():
					note["beats"] = float(text) / divisions
					note["_after_duration"] = _tag_end(xml, parser.get_node_offset())
				elif parent == "note" and name in ["staff", "voice"]:
					note["_" + name] = text
				elif name in NOTE_LINKS and note.has("_line_marks") and note._line_marks[-1].from == element.start:
					note._line_marks[-1].to = _tag_end(xml, parser.get_node_offset())
				elif name == "notations" and parent == "note":
					note["_notation_end"] = parser.get_node_offset()
				elif name == "technical" and parent == "notations":
					note["_tech_end"] = parser.get_node_offset()
				elif parent == "technical" and ((name == "fingering" and text in GuitarMarks.FINGERS)
					or (name == "other-technical" and text in GuitarMarks.CIRCLED)):
					var field := "fingers" if name == "fingering" else "circle_strings"
					if not note.has("_printed_marks"): note["_printed_marks"] = {}
					note._printed_marks[field] = {"value": text, "from": element.start, "to": _tag_end(xml, parser.get_node_offset())}
				elif _is_pitch_field(name, parent):
					_store_pitch_field(xml, note, element, parser.get_node_offset(), text)
			if name == "part" and parent == "score-partwise": part_id = ""
		result = parser.read()
	if not saw_root or not stack.is_empty() or result != ERR_FILE_EOF: return _failure(READ_ERROR)
	for row: Dictionary in notes:
		row["part_name"] = names.get(row["part_id"], row["part_id"])
	# The importer assigns track numbers from part-list. The XML bodies can be in another order.
	if listed_parts.size() == part_order.size() and Array(listed_parts).all(func(id: String) -> bool: return part_order.has(id)):
		part_order = listed_parts
	var parsed := {"ok": true, "notes": notes, "parts": part_order, "part_names": names, "_print_rests": printed_rests}
	parsed["_octave_defaults"] = octave_defaults
	parsed.merge(tempo.data(not notes.is_empty()))
	return parsed


static func _is_pitch_field(name: String, parent: String) -> bool:
	return (parent == "pitch" and name in ["step", "alter", "octave"]) \
		or (parent == "note" and name == "accidental") or (parent == "technical" and name in ["fret", "string"])


static func _store_pitch_field(xml: PackedByteArray, note: Dictionary, element: Dictionary, close: int, text: String) -> void:
	var name: String = element["name"]
	var start: int = element["start"]
	var from := _tag_end(xml, start)
	var elements: Dictionary = note["_elements"]
	if from == -1 or xml.slice(from, close).has(60) or elements.has(name):
		note["_unsafe"] = true
		return
	elements[name] = {"text": text, "from": from, "to": close, "start": start, "name": element["full_name"]}


static func _finish_note(note: Dictionary, notes: Array[Dictionary]) -> void:
	var fields: Dictionary = note["_elements"]
	if not fields.has("step") or not fields.has("octave"): return
	var step: String = fields["step"]["text"]
	var octave: String = fields["octave"]["text"]
	var alter: String = fields.get("alter", {"text": "0"})["text"]
	if not STEP_CLASSES.has(step) or not octave.is_valid_int() or not alter.is_valid_float(): return
	var chromatic := float(alter)
	if not is_finite(chromatic) or chromatic != float(roundi(chromatic)) or absf(chromatic) > 2: return
	var midi := (int(octave) + 1) * 12 + int(STEP_CLASSES[step]) + int(chromatic)
	if midi < 0 or midi > 127: return
	var valid := fields.has("string") == fields.has("fret")
	if fields.has("fret"):
		var fret: String = fields["fret"]["text"]
		valid = valid and fret.is_valid_int() and int(fret) in range(37) and int(fields["string"]["text"]) > 0
	var pitch := _pitch_name({"step": step, "alter": int(chromatic), "octave": int(octave)})
	note["index"] = notes.size()
	note["midi"] = midi
	note["pitch"] = pitch
	note["editable"] = valid and int(octave) in range(10) and not note["_unsafe"]
	note["_original_midi"] = midi
	note["_original_pitch"] = pitch
	note["_prefer_flats"] = chromatic < 0.0
	notes.append(note)


static func _write_xml(document: Dictionary, for_save := false) -> PackedByteArray:
	var replacements: Array[Dictionary] = []
	replacements.assign(document["_tempo_edits"])
	if for_save: replacements.append_array(document.get("_octave_defaults", []))
	var offsets := {}
	for index: int in document["_changes"]:
		var note: Dictionary = document["notes"][index]
		_append_pitch_patches(replacements, note, note.midi, true)
		if note.has("_line_marks"): offsets[index] = int(note.midi) - int(note._original_midi)
	replacements.append_array(MeasureClipboard.note_link_patches(document.notes, offsets))
	return _patched_xml(document["_xml"], replacements)


static func _append_pitch_patches(replacements: Array[Dictionary], note: Dictionary, midi: int, adjust_fret: bool,
		explicit_spelling: Dictionary = {}, print_accidental := true) -> void:
	var fields: Dictionary = note["_elements"]
	var pitch := _edited_spelling(note, midi) if explicit_spelling.is_empty() else explicit_spelling
	for field: String in ["step", "octave"]: _replace_field(replacements, fields[field], str(pitch[field]))
	if fields.has("alter"):
		_replace_field(replacements, fields["alter"], str(pitch["alter"]))
	elif pitch["alter"] != 0:
		var octave: Dictionary = fields["octave"]
		var tag: String = str(octave["name"]).trim_suffix("octave") + "alter"
		var offset: int = octave["start"]
		replacements.append({"from": offset, "to": offset, "text": "<%s>%s</%s>" % [tag, pitch["alter"], tag]})
	const ACCIDENTALS := {-2: "flat-flat", -1: "flat", 0: "natural", 1: "sharp", 2: "double-sharp"}
	if fields.has("accidental"):
		_replace_field(replacements, fields["accidental"], ACCIDENTALS[pitch["alter"]])
	elif print_accidental and not explicit_spelling.is_empty():
		var at: int = note.get("_before_accidental", note._position_notations)
		var symbol := Rhythm._element(note._prefix, "accidental", ACCIDENTALS[pitch.alter])
		replacements.append({"from": at, "to": at, "text": symbol})
	if adjust_fret and fields.has("fret"):
		var fret := int(fields["fret"]["text"]) + midi - int(note["_original_midi"])
		_replace_field(replacements, fields["fret"], str(fret))


static func _patched_xml(source: PackedByteArray, replacements: Array) -> PackedByteArray:
	replacements.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return int(a.to) < int(b.to) if int(a.from) == int(b.from) else int(a.from) < int(b.from))
	var bytes := PackedByteArray()
	var cursor := 0
	for replacement: Dictionary in replacements:
		bytes.append_array(source.slice(cursor, replacement["from"]))
		bytes.append_array(str(replacement["text"]).to_utf8_buffer())
		cursor = replacement["to"]
	bytes.append_array(source.slice(cursor))
	return bytes


static func _replace_field(changes: Array[Dictionary], field: Dictionary, text: String) -> void:
	if field["text"] != text: changes.append({"from": field["from"], "to": field["to"], "text": text})


static func _edited_spelling(note: Dictionary, midi: int) -> Dictionary:
	var shift := midi - int(note._original_midi)
	if shift % 12 == 0:
		var fields: Dictionary = note._elements
		return {"step": fields.step.text, "alter": int(float(fields.get("alter", {}).get("text", 0))),
			"octave": int(fields.octave.text) + roundi(shift / 12.0)}
	return _spelling(midi, note._key_fifths, note._prefer_flats)


static func _spelling(midi: int, fifths: int, prefer_flats := false) -> Dictionary:
	var spelling := PitchSpelling.pitch_classes(fifths, prefer_flats)[posmod(midi, 12)]
	return {"step": PitchSpelling.LETTERS[spelling.x], "alter": spelling.y, "octave": PitchSpelling.octave(midi, spelling)}


static func _pitch_name(pitch: Dictionary) -> String:
	var alter: int = pitch["alter"]
	return str(pitch["step"]) + ("♯" if alter > 0 else "♭").repeat(absi(alter)) + str(pitch["octave"])


static func _tag_end(xml: PackedByteArray, start: int) -> int:
	var quote := 0
	for index in range(start + 1, xml.size()):
		var byte := xml[index]
		if quote:
			if byte == quote: quote = 0
		elif byte in [34, 39]: quote = byte
		elif byte == 62: return index + 1
	return -1


static func _has_internal_subset(xml: PackedByteArray, start: int) -> bool:
	var end := _tag_end(xml, start)
	return end == -1 or xml.slice(start, end).has(91)


static func _write_bytes(path: String, bytes: PackedByteArray) -> Error:
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file == null: return FileAccess.get_open_error()
	file.store_buffer(bytes)
	file.flush()
	var error := file.get_error()
	file.close()
	return error


static func _read_mxl(path: String, input: PackedByteArray) -> Dictionary:
	var sizes := _zip_sizes(input)
	if sizes.is_empty(): return {}
	var reader := ZIPReader.new()
	if reader.open(path) != OK: return {}
	var paths := reader.get_files()
	if paths.size() != sizes.size(): return {}
	var files := {}
	for entry: String in paths:
		if not _safe_archive_path(entry) or not sizes.has(entry): return {}
		var data := reader.read_file(entry, true)
		if data.size() != sizes[entry]: return {}
		files[entry] = data
	reader.close()
	if not files.has(CONTAINER_PATH): return {}
	var root := _mxl_root(files[CONTAINER_PATH])
	if root.is_empty() or not files.has(root) or root == CONTAINER_PATH or root.ends_with("/"): return {}
	return {"root": root, "paths": paths, "files": files, "zip": input}


static func _write_mxl(path: String, archive: Dictionary, xml: PackedByteArray) -> Error:
	if archive.has("zip"):
		var previous: PackedByteArray = archive.zip
		var result := ArchiveZip.replace_score(previous, _zip_end_offset(previous), archive.root, xml)
		return ERR_FILE_CORRUPT if result.is_empty() else _write_bytes(path, result)
	var writer := ZIPPacker.new()
	var error := writer.open(path)
	if error != OK: return error
	var paths: PackedStringArray = archive["paths"].duplicate()
	if paths.has("mimetype"):
		paths.remove_at(paths.find("mimetype"))
		paths.insert(0, "mimetype")
	for entry: String in paths:
		if entry.ends_with("/"):
			error = writer.add_directory(entry)
		else:
			writer.compression_level = 0 if entry == "mimetype" else -1
			error = writer.start_file(entry)
			if error == OK:
				error = writer.write_file(xml if entry == archive["root"] else archive["files"][entry])
				var closed := writer.close_file()
				if error == OK: error = closed
		if error != OK: break
	var closed := writer.close()
	if error != OK or closed != OK: return closed if error == OK else error
	if not paths.has("mimetype"): return OK
	return _store_mimetype(path, archive["files"]["mimetype"])


static func _store_mimetype(path: String, mime: PackedByteArray) -> Error:
	# ZIPPacker produces DEFLATE even at compression level zero. MusicXML
	# requires the first mimetype entry to use STORED and no local extra data.
	var zip := _read_bytes(path)
	var end := _zip_end_offset(zip)
	if end < 0 or zip.decode_u32(0) != 0x04034b50 or zip.decode_u16(6) & 8: return ERR_FILE_CORRUPT
	var central_start := zip.decode_u32(end + 16)
	var name_end := 30 + zip.decode_u16(26)
	if zip.slice(30, name_end).get_string_from_ascii() != "mimetype": return ERR_FILE_CORRUPT
	var old_data_end := name_end + zip.decode_u16(28) + zip.decode_u32(18)
	var difference := name_end + mime.size() - old_data_end
	var first_header := zip.slice(0, name_end)
	first_header.encode_u16(8, 0)
	first_header.encode_u16(28, 0)
	first_header.encode_u32(18, mime.size())
	var central := zip.slice(central_start)
	var offset := 0
	for index in range(zip.decode_u16(end + 10)):
		if index == 0:
			central.encode_u16(offset + 10, 0)
			central.encode_u32(offset + 20, mime.size())
		else:
			central.encode_u32(offset + 42, central.decode_u32(offset + 42) + difference)
		offset += 46 + central.decode_u16(offset + 28) + central.decode_u16(offset + 30) + central.decode_u16(offset + 32)
	central.encode_u32(offset + 16, central_start + difference)
	return _write_bytes(path, first_header + mime + zip.slice(old_data_end, central_start) + central)


static func _failure(key: String) -> Dictionary:
	return {"ok": false, "error": key}
