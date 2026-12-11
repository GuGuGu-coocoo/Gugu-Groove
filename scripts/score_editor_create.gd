extends RefCounted
## Serialize the score editor's parallel tracks on a common timeline.

const RhythmHeads := preload("res://scripts/score_editor_rhythm_heads.gd")
const MusicXMLWriter := preload("res://scripts/score_editor_musicxml.gd")
const Beaming := preload("res://scripts/score_editor_beaming.gd")
const GuitarMarks := preload("res://scripts/score_editor_guitar_marks.gd")
const NotationLines := preload("res://scripts/score_editor_notation_lines.gd")
const PitchSpelling := preload("res://scripts/score_pitch_spelling.gd")
const Midi = preload("res://scripts/midi_chart.gd")
const ImportRuntime = preload("res://scripts/node_score_import.gd")
const ScoreIssue = preload("res://scripts/score_issue.gd")
const Repeats := preload("res://scripts/score_editor_repeats.gd")
const MeasureMap := preload("res://scripts/score_editor_measure_map.gd")
const Techniques := preload("res://scripts/score_editor_techniques.gd")
const Tuplets := preload("res://scripts/score_editor_tuplets.gd")
const XmlTechniques := preload("res://scripts/score_editor_musicxml_techniques.gd")
const XML_FORMATS := ["xml", "musicxml", "mxl"]
const FORMATS := XML_FORMATS + ["mid", "midi", "gp"]
const GP_WRITER := "res://tools/guitar_pro/write_score_draft.mjs"
const DURATIONS := {288: "whole", 192: "whole", 144: "half", 96: "half", 72: "quarter", 48: "quarter",
	36: "eighth", 24: "eighth", 18: "16th", 12: "16th", 9: "32nd", 6: "32nd", 3: "64th"}
const DOTTED_UNITS := [288, 144, 72, 36, 18, 9]
const TRIPLET_TYPES := {8: "16th", 16: "eighth", 32: "quarter"}
const NOTE_BEATS := [1.0 / 6.0, 1.0 / 3.0, 2.0 / 3.0, 0.125, 0.1875, 0.25, 0.375, 0.5, 0.75, 1.0, 1.5, 2.0, 3.0, 4.0, 6.0]
const PITCH_NAMES := ["C", "C", "D", "D", "E", "F", "F", "G", "G", "A", "A", "B"]
const SHARPS := [1, 3, 6, 8, 10]
const DIATONIC_NAMES := ["C", "D", "E", "F", "G", "A", "B"]
const ChordSymbol := preload("res://scripts/score_editor_chord_symbol.gd")
const UNITS_PER_QUARTER := 48
const UNITS_PER_WHOLE := 4 * UNITS_PER_QUARTER
const MIDI_DENOMINATOR_POWER := {2: 1, 4: 2, 8: 3, 16: 4}
const MAX_NOTES := 4096
const INSTRUMENTS := {
	"guitar": {"name": "Acoustic Guitar", "program": 24, "tuning": [40, 45, 50, 55, 59, 64], "clef": "G", "line": 2},
	"bass": {"name": "Electric Bass", "program": 33, "tuning": [28, 33, 38, 43], "clef": "F", "line": 4},
	"keyboard": {"name": "Acoustic Grand Piano", "program": 0, "tuning": [], "clef": "G", "line": 2},
	"drums": {"name": "Drum Kit", "program": 0, "tuning": [], "clef": "percussion", "line": 2},
}
const DRUM_STEPS := {35: ["D", 4], 36: ["F", 4], 37: ["C", 5], 38: ["C", 5], 40: ["C", 5],
	41: ["G", 4], 42: ["G", 5], 43: ["A", 4], 44: ["D", 4], 45: ["A", 4], 46: ["G", 5],
	47: ["D", 5], 48: ["E", 5], 49: ["A", 5], 50: ["F", 5], 51: ["F", 5], 52: ["B", 5],
	53: ["F", 5], 55: ["B", 5], 57: ["A", 5], 59: ["F", 5]}
const DRUM_CYMBALS := [42, 44, 46, 49, 51, 52, 53, 55, 57, 59]
const DRUM_PRIMARY := [36, 38, 42] # Prefer kick, snare, and closed hi-hat on shared lines.


static func drum_staff_step(midi: int) -> int:
	var position: Array = DRUM_STEPS.get(midi, ["B", 4])
	return (int(position[1]) + 1) * 7 + DIATONIC_NAMES.find(position[0])


static func drum_at_staff_step(step: int, preferred: int = -1) -> int:
	var closest := DRUM_PRIMARY[0]
	var distance := 999
	for midi: int in [preferred] + DRUM_PRIMARY + DRUM_STEPS.keys():
		if midi < 0: continue
		var candidate := absi(drum_staff_step(midi) - step)
		if candidate >= distance: continue
		closest = midi
		distance = candidate
		if distance == 0: break
	return closest


static func create_file(path: String, draft: Dictionary, replace_confirmed := false) -> Dictionary:
	var extension := path.get_extension().to_lower()
	if extension not in FORMATS: return ScoreIssue.failure("DRAFT_FORMAT", "score.unsupported_format")
	var validated := _validate(draft)
	if validated.is_empty(): return ScoreIssue.failure("DRAFT_INVALID", "score_editor.draft_invalid")
	if extension not in XML_FORMATS and (not validated.print_tempo or validated.beam_group_beats == 2):
		return ScoreIssue.failure("DRAFT_PRINT_LAYOUT", "editor.setup.print_layout_format")
	for track: Dictionary in validated.tracks:
		for lane: Array in track.lanes:
			if not _group_triplets(lane, validated) or not Tuplets.mark_lane(lane, validated.measures, validated.scale):
				return ScoreIssue.failure("DRAFT_TRIPLET_GROUP", "editor.notes.triplet_incomplete")
			if not Techniques.link_events(lane):
				return ScoreIssue.failure("DRAFT_INVALID_CONNECTION", "editor.technique.connection_invalid")
		for event: Dictionary in track.events:
			if extension == "gp" and event.has("tuplet_stack") \
					and (event.tuplet_stack.size() > 1 or (int(event.units) * 20) % int(validated.scale) != 0):
				return ScoreIssue.failure("DRAFT_TUPLET_GP", "editor.tuplets.musicxml")
			if event.has("rhythm_head") and extension not in XML_FORMATS:
				return ScoreIssue.failure("DRAFT_RHYTHM_HEAD_FORMAT", "editor.rhythm.musicxml")
			if event.get("beam_break", false) and extension not in XML_FORMATS:
				return ScoreIssue.failure("DRAFT_PRINT_LAYOUT", "editor.setup.print_layout_format")
			if extension not in XML_FORMATS and (event.has("hand_position") or event.has("fine") or event.voices.any(
				func(voice: Dictionary) -> bool: return voice.has("left_hand_finger") or voice.has("circle_string"))):
				return ScoreIssue.failure("DRAFT_GUITAR_MARKS_FORMAT", "editor.marks.musicxml")
			for voice: Dictionary in event.voices:
				if extension not in XML_FORMATS and voice.has("written_step"):
					return ScoreIssue.failure("DRAFT_ACCIDENTAL_FORMAT", "editor.accidental.musicxml")
				if extension in ["mid", "midi"] and (voice.has("written_tie_out") or voice.has("slur_start")):
					return ScoreIssue.failure("DRAFT_WRITTEN_LINES", "editor.lines.musicxml")
				if extension == "gp" and (not voice.get("gp_tie", true) or not voice.get("gp_legato", true)):
					return ScoreIssue.failure("DRAFT_WRITTEN_LINES", "editor.lines.musicxml")
	if extension in ["mid", "midi"]:
		if not validated.repeat_marks.is_empty(): return ScoreIssue.failure("DRAFT_REPEATS_FORMAT", "editor.repeat.midi")
		if validated.pickup_units > 0: return ScoreIssue.failure("DRAFT_PICKUP_FORMAT", "editor.setup.pickup_midi")
		for track: Dictionary in validated.tracks:
			if track.events.any(func(event: Dictionary) -> bool: return event.has("harmony")):
				return ScoreIssue.failure("DRAFT_HARMONY_FORMAT", "editor.chord.symbol_midi")
			if track.events.any(func(event: Dictionary) -> bool: return event.has("strum")):
				return ScoreIssue.failure("DRAFT_STRUM_FORMAT", "editor.notes.strum_midi_unsupported")
			if track.events.any(func(event: Dictionary) -> bool:
				return event.voices.any(func(voice: Dictionary) -> bool: return voice.has("techniques") or voice.has("connection_out"))):
				return ScoreIssue.failure("DRAFT_TECHNIQUE_FORMAT", "editor.technique.midi_unsupported")
			if track.custom_tuning:
				return ScoreIssue.failure("DRAFT_TUNING_FORMAT", "score_editor.draft_tuning_unsupported")
			if track.instrument == "bass" and track.events.any(func(note: Dictionary) -> bool: return note.get("explicit", false)):
				return ScoreIssue.failure("DRAFT_FINGERING_FORMAT", "score_editor.draft_fingering_unsupported")
			if track.lanes.size() > 1 and not _midi_voices_are_distinct(track.lanes):
				return ScoreIssue.failure("DRAFT_MIDI_VOICE_OVERLAP", "editor.voices.midi_overlap")
	var destination := ProjectSettings.globalize_path(path)
	var directory := DirAccess.open(destination.get_base_dir())
	if directory == null or directory.is_link(destination.get_file()) or directory.dir_exists(destination.get_file()):
		return ScoreIssue.failure("DRAFT_WRITE", "score_editor.draft_write_failed")
	var existed := FileAccess.file_exists(destination)
	if existed and not replace_confirmed: return ScoreIssue.failure("DRAFT_EXISTS", "library.file_exists")
	var previous_hash := FileAccess.get_sha256(destination) if existed else ""
	var temp := destination.get_base_dir().path_join(".score-draft-%d-%d.%s" % [OS.get_process_id(), Time.get_ticks_usec(), extension])
	var result := _write_draft(temp, extension, validated)
	if result.ok:
		var current_exists := FileAccess.file_exists(destination)
		if current_exists != existed or (existed and FileAccess.get_sha256(destination) != previous_hash):
			result = ScoreIssue.failure("DRAFT_EXISTS", "library.file_exists")
		elif DirAccess.rename_absolute(temp, destination) != OK:
			result = ScoreIssue.failure("DRAFT_WRITE", "score_editor.draft_write_failed")
	if FileAccess.file_exists(temp): DirAccess.remove_absolute(temp)
	if result.ok: result.path = path
	return result


static func _validate(draft: Dictionary) -> Dictionary:
	var title := str(draft.get("title", "")).strip_edges()
	var bpm: Variant = draft.get("bpm")
	if not _valid_name(title) or not (bpm is float or bpm is int) or not is_finite(float(bpm)) or bpm < 30 or bpm > 999: return {}
	var credits := {}
	for field in ["composer", "artist", "subtitle"]:
		var value := str(draft.get(field, "")).strip_edges()
		if not value.is_empty() and not _valid_name(value): return {}
		credits[field] = value
	var numerator: Variant = draft.get("numerator", 4)
	var denominator: Variant = draft.get("denominator", 4)
	if not numerator is int or numerator < 1 or numerator > 12 or not denominator is int or not MIDI_DENOMINATOR_POWER.has(denominator): return {}
	var fifths: Variant = draft.get("key_fifths", 0)
	var minor: Variant = draft.get("key_minor", false)
	if not fifths is int or absi(fifths) > 7 or not minor is bool: return {}
	var bar_units: int = numerator * (UNITS_PER_WHOLE >> int(MIDI_DENOMINATOR_POWER[denominator]))
	var pickup: Variant = draft.get("pickup_beats", 0.0)
	if not (pickup is float or pickup is int) or not is_finite(float(pickup)): return {}
	var pickup_units := roundi(float(pickup) * UNITS_PER_QUARTER)
	if not is_equal_approx(float(pickup_units), float(pickup) * UNITS_PER_QUARTER) or pickup_units % 3 != 0 or pickup_units < 0 or pickup_units >= bar_units: return {}
	var print_tempo: Variant = draft.get("print_tempo", true)
	var beam_group_beats: Variant = draft.get("beam_group_beats", 1)
	if not print_tempo is bool or not beam_group_beats is int or beam_group_beats not in [1, 2]: return {}
	var legacy := not draft.has("tracks")
	var source: Variant = draft.get("tracks") if not legacy else [{"name": "Guitar", "instrument": "guitar", "notes": draft.get("notes")}]
	if not source is Array or source.is_empty() or source.size() > 16: return {}
	var tracks: Array[Dictionary] = []
	var total_notes := 0
	var has_pitch := false
	var duration := 0
	var scale := 1
	var uses_dots := false
	var next_channel := 0
	var has_drums := false
	for item: Variant in source:
		if not item is Dictionary: return {}
		var name := str(item.get("name", "")).strip_edges()
		var instrument := str(item.get("instrument", ""))
		if not _valid_name(name) or not INSTRUMENTS.has(instrument): return {}
		var channel := next_channel
		if instrument == "drums":
			if has_drums: return {}
			has_drums = true
			channel = 9
		else:
			if next_channel == 9: next_channel += 1
			if next_channel >= 16: return {}
			channel = next_channel
			next_channel += 1
		var definition: Dictionary = INSTRUMENTS[instrument]
		var tuning: Variant = item.get("tuning", definition.tuning)
		if not _valid_tuning(tuning, definition.tuning.size()): return {}
		var extra: Variant = item.get("extra_voices", [])
		if not extra is Array or extra.size() > 3: return {}
		var lanes: Array[Array] = []
		var events: Array[Dictionary] = []
		for lane: Variant in [item.get("notes")] + extra:
			var parsed: Variant = _validate_notes(lane, instrument, tuning)
			if parsed == null: return {}
			lanes.append(parsed)
			events.append_array(parsed)
			for note: Dictionary in parsed:
				total_notes += maxi(1, note.voices.size())
				if total_notes > MAX_NOTES: return {}
				if not note.voices.is_empty(): has_pitch = true
				if note.has("fraction"):
					scale = Tuplets.common_scale(scale, note.fraction.y)
					if scale > Tuplets.MAX_SCALE: return {}
				if int(note.get("written_units", note.units)) in DOTTED_UNITS: uses_dots = true
		while lanes.size() > 1 and lanes[-1].is_empty(): lanes.pop_back()
		tracks.append({"name": name, "instrument": instrument, "channel": channel, "program": definition.program,
			"tuning": tuning, "custom_tuning": tuning != definition.tuning, "units": 0, "notes": lanes[0],
			"lanes": lanes, "events": events})
	if not has_pitch: return {}
	for track: Dictionary in tracks:
		for lane: Array in track.lanes:
			var sum := 0
			for event: Dictionary in lane:
				if event.has("fraction"):
					@warning_ignore("integer_division")
					event.units = event.fraction.x * scale / event.fraction.y
				else: event.units = int(event.units) * scale
				sum += int(event.units)
			track.units = maxi(int(track.units), sum)
		duration = maxi(duration, int(track.units))
	var division := UNITS_PER_QUARTER * scale
	var marks: Variant = draft.get("repeat_marks", {})
	var changes: Variant = draft.get("measure_changes", {})
	if not Repeats.valid(marks) or not MeasureMap.valid(changes): return {}
	var measures := MeasureMap.build(Vector2i(numerator, denominator), Vector2i(fifths, int(minor)), float(bpm),
		float(pickup), float(duration) / division, maxi(1, Repeats.count(marks)), changes)
	if measures.is_empty(): return {}
	for measure: Dictionary in measures:
		measure.start_units = roundi(float(measure.start) * division)
		measure.width_units = roundi(float(measure.width) * division)
	return {"title": title, "bpm": float(bpm), "legacy": legacy, "tracks": tracks, "units": duration,
		"repeat_marks": marks, "print_tempo": print_tempo, "beam_group_beats": beam_group_beats,
		"numerator": numerator, "denominator": denominator, "measures": measures, "measure_count": measures.size(), "pickup_units": pickup_units * scale,
		"scale": scale, "division": division,
		"key_fifths": fifths, "key_minor": minor, "credits": credits, "uses_dots": uses_dots}


## Record the bracket endpoints, including a rest at either end of a triplet.
static func _group_triplets(notes: Array, draft: Dictionary) -> bool:
	var position := 0
	var index := 0
	var bar_end := int(draft.measures[0].width_units)
	var group_size := 0
	var group_units := 0
	for note: Dictionary in notes:
		while position >= bar_end:
			index += 1
			if index >= draft.measures.size(): return false
			bar_end += int(draft.measures[index].width_units)
		var units := int(note.units)
		@warning_ignore("integer_division")
		if not note.has("tuplet_stack") and TRIPLET_TYPES.has(units / int(draft.scale)):
			if group_size == 0:
				if position + 3 * units > bar_end: return false
				group_units = units
			elif units != group_units: return false
			group_size += 1
			note["triplet_index"] = group_size
			if group_size == 3: group_size = 0
		elif group_size != 0: return false
		position += units
	return group_size == 0


static func _valid_name(value: String) -> bool:
	if value.is_empty() or value.length() > 200: return false
	for character: String in value:
		if character.unicode_at(0) < 32: return false
	return true


static func _valid_tuning(tuning: Variant, string_count: int) -> bool:
	if not tuning is Array or tuning.size() != string_count: return false
	for pitch: Variant in tuning:
		if not pitch is int or pitch < 12 or pitch > 127 - Midi.MAX_FRET: return false
	return true


static func _validate_notes(rows: Variant, instrument: String, tuning: Array) -> Variant:
	if not rows is Array or rows.size() > MAX_NOTES: return null
	var notes: Array[Dictionary] = []
	for item: Variant in rows:
		if not item is Dictionary: return null
		var midi: Variant = item.get("midi")
		var beats: Variant = item.get("beats")
		if not midi is int or not (beats is float or beats is int): return null
		if not item.has("tuplet_stack") and float(beats) not in NOTE_BEATS and not (midi == -1 and float(beats) == 0.0625): return null
		var pitches: Variant = item.get("pitches", [] if midi == -1 else [midi])
		if not pitches is Array: return null
		var strum: Variant = item.get("strum", "")
		if not strum is String or strum not in ["", "down", "up"]: return null
		if not strum.is_empty() and (tuning.is_empty() or pitches.size() < 2): return null
		var positions: Variant = item.get("positions", {})
		var techniques: Variant = item.get("techniques", {})
		if not positions is Dictionary or not techniques is Dictionary: return null
		var note := {"units": roundi(float(beats) * UNITS_PER_QUARTER), "voices": []}
		if item.has("tuplet_stack"):
			var fraction := Tuplets.fraction(item)
			if fraction == Vector2i.ZERO or not is_equal_approx(float(beats), float(fraction.x) / (UNITS_PER_QUARTER * fraction.y)): return null
			note.merge({"fraction": fraction, "written_units": roundi(float(item.written_beats) * UNITS_PER_QUARTER),
				"tuplet_stack": item.tuplet_stack})
		var head: Variant = item.get("rhythm_head", "")
		if head not in RhythmHeads.STYLES: return null
		if head != "":
			if midi < 0 or instrument == "drums": return null
			note.rhythm_head = head
		var beam_break: Variant = item.get("beam_break", false)
		if not beam_break is bool: return null
		if beam_break and midi >= 0 and is_equal_approx(float(beats), 0.5): note.beam_break = true
		if item.has("harmony"):
			var symbol: Variant = item.harmony
			if not symbol is String or ChordSymbol.parts(symbol) == null: return null
			note["harmony"] = symbol
		if midi == -1:
			if not pitches.is_empty() or not positions.is_empty() or not techniques.is_empty(): return null
		else:
			if pitches.is_empty() or pitches[0] != midi: return null
			var fixed: Dictionary = positions.duplicate()
			if not tuning.is_empty():
				var string_index: Variant = item.get("string", -1)
				var fret: Variant = item.get("fret", -1)
				if not string_index is int or not fret is int: return null
				if string_index != -1 or fret != -1:
					var first := Vector2i(string_index, fret)
					if fixed.has(midi) and fixed[midi] != first: return null
					fixed[midi] = first
			var voices := _draft_voices(pitches, instrument, tuning, fixed)
			if voices.is_empty(): return null
			if not _apply_techniques(voices, techniques, tuning): return null
			for voice: Dictionary in voices:
				var sign: Variant = item.get("accidentals", {}).get(voice.midi)
				if sign == null: continue
				if not sign is Vector2i or sign.x not in range(7) or absi(sign.y) > 1 or instrument == "drums": return null
				if posmod(PitchSpelling.NATURALS[sign.x] + sign.y, 12) != posmod(voice.midi, 12): return null
				voice.merge({"written_step": sign.x, "written_alter": sign.y, "accidental_parentheses": voice.midi in item.get("courtesy", [])})
			note["explicit"] = not fixed.is_empty()
			note["voices"] = voices
			if not strum.is_empty(): note["strum"] = strum
		if not GuitarMarks.apply(item, note, tuning): return null
		notes.append(note)
	if not NotationLines.apply_to_voices(rows, notes): return null
	return notes


static func _apply_techniques(voices: Array[Dictionary], techniques: Dictionary, tuning: Array) -> bool:
	if techniques.is_empty(): return true
	if tuning.is_empty(): return false
	var remaining := techniques.size()
	for voice: Dictionary in voices:
		if not techniques.has(voice.midi): continue
		var marks := Techniques.keys(techniques[voice.midi])
		if marks.is_empty() or not Techniques.valid_set(marks): return false
		if not Techniques.valid_position(marks, Vector2i(voice.string, voice.fret)): return false
		var connection := Techniques.connection(marks)
		if not connection.is_empty(): voice["connection_out"] = connection
		var local_marks := marks.filter(func(mark: String) -> bool: return mark not in Techniques.CONNECTIONS)
		if not local_marks.is_empty(): voice["techniques"] = local_marks
		for mark: String in local_marks:
			if mark in Techniques.BENDS: voice["bend_points"] = Techniques.bend_points(mark)
		remaining -= 1
	return remaining == 0


## Match string and fret to each input pitch in the same order.
static func draft_fingering(pitches: Array, instrument: String, tuning: Array = [], fixed_positions: Dictionary = {}) -> Array[Vector2i]:
	if instrument not in ["guitar", "bass"]: return []
	var standard: Array = INSTRUMENTS[instrument].tuning
	var open_strings := standard if tuning.is_empty() else tuning
	if not _valid_tuning(open_strings, standard.size()): return []
	var voices := _draft_voices(pitches, instrument, open_strings, fixed_positions)
	var positions: Array[Vector2i] = []
	for note: Dictionary in voices: positions.append(Vector2i(note.string, note.fret))
	return positions


static func _draft_voices(pitches: Array, instrument: String, tuning: Array, fixed: Dictionary) -> Array[Dictionary]:
	var high := 108 if instrument == "keyboard" else 81
	var low := 21 if instrument == "keyboard" else 35
	var limit := high - low + 1 if tuning.is_empty() else tuning.size()
	if pitches.is_empty() or pitches.size() > limit: return []
	var voices: Array[Dictionary] = []
	var voices_by_pitch := {}
	for midi: Variant in pitches:
		if not midi is int or voices_by_pitch.has(midi): return []
		if tuning.is_empty() and (midi < low or midi > high): return []
		var note := {"midi": midi}
		voices_by_pitch[midi] = note
		voices.append(note)
	if tuning.is_empty(): return voices if fixed.is_empty() else []
	for midi: Variant in fixed:
		if not midi is int or not voices_by_pitch.has(midi): return []
		var position: Variant = fixed[midi]
		if not position is Vector2i or position.x < 0 or position.x >= tuning.size() or position.y < 0 or position.y > Midi.MAX_FRET: return []
		if int(tuning[position.x]) + position.y != midi: return []
		voices_by_pitch[midi].merge({"string": position.x, "fret": position.y})
	var ordered := voices.duplicate()
	ordered.sort_custom(func(left: Dictionary, right: Dictionary) -> bool: return left.midi < right.midi)
	var assigned := Midi._assign_strings(ordered) if tuning == Midi.OPEN_STRINGS else _assign_tuned_strings(ordered, tuning)
	if assigned.is_empty(): return []
	for index in ordered.size(): ordered[index].merge(assigned[index], true)
	return voices


static func _assign_tuned_strings(voices: Array[Dictionary], tuning: Array, index := 0, used := 0, chosen: Array = []) -> Array:
	if index == voices.size(): return chosen
	var note: Dictionary = voices[voices.size() - index - 1]
	for string_index in range(tuning.size() - 1, -1, -1):
		if used & (1 << string_index) or int(note.get("string", string_index)) != string_index: continue
		var fret := int(note.midi) - int(tuning[string_index])
		if fret < 0 or fret > Midi.MAX_FRET: continue
		var rest := _assign_tuned_strings(voices, tuning, index + 1, used | (1 << string_index), [{"string": string_index, "fret": fret}] + chosen)
		if not rest.is_empty(): return rest
	return []


static func _write_draft(path: String, extension: String, draft: Dictionary) -> Dictionary:
	if extension == "gp": return _write_gp(path, draft)
	var bytes := _midi(draft) if extension in ["mid", "midi"] else _musicxml(draft).to_utf8_buffer()
	if extension == "mxl":
		var archive := {"root": "score.musicxml", "paths": PackedStringArray(["mimetype", MusicXMLWriter.CONTAINER_PATH, "score.musicxml"]),
			"files": {"mimetype": "application/vnd.recordare.musicxml".to_ascii_buffer(),
				MusicXMLWriter.CONTAINER_PATH: ('<?xml version="1.0" encoding="UTF-8"?>' +
					'<container><rootfiles><rootfile full-path="score.musicxml" media-type="application/vnd.recordare.musicxml+xml"/></rootfiles></container>').to_utf8_buffer()}}
		if MusicXMLWriter._write_mxl(path, archive, bytes) != OK: return ScoreIssue.failure("DRAFT_WRITE", "score_editor.draft_write_failed")
		return {"ok": true}
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file == null: return ScoreIssue.failure("DRAFT_WRITE", "score_editor.draft_write_failed")
	file.store_buffer(bytes)
	file.flush()
	var error := file.get_error()
	file.close()
	return {"ok": true} if error == OK else ScoreIssue.failure("DRAFT_WRITE", "score_editor.draft_write_failed")


static func _midi(draft: Dictionary) -> PackedByteArray:
	var title: PackedByteArray = String(draft.title).to_utf8_buffer()
	var tempo := roundi(60_000_000.0 / float(draft.bpm))
	var conductor := PackedByteArray([0, 255, 3]) + Midi._vlq(title.size()) + title \
		+ PackedByteArray([0, 255, 81, 3]) + Midi._be(tempo, 3) \
		+ PackedByteArray([0]) + _midi_meter(draft.measures[0]) \
		+ PackedByteArray([0, 255, 89, 2, int(draft.key_fifths) & 255, int(draft.key_minor)])
	var cursor := 0
	for measure: Dictionary in draft.measures:
		var delta := int(measure.start_units) - cursor
		if measure.change.has("bpm"):
			conductor.append_array(Midi._vlq(delta) + PackedByteArray([255, 81, 3]) + Midi._be(roundi(60_000_000.0 / float(measure.bpm)), 3))
			delta = 0
			cursor = int(measure.start_units)
		if measure.change.has("meter"):
			conductor.append_array(Midi._vlq(delta) + _midi_meter(measure))
			delta = 0
			cursor = int(measure.start_units)
		if measure.change.has("key"):
			conductor.append_array(Midi._vlq(delta) + PackedByteArray([255, 89, 2, int(measure.key_fifths) & 255, int(measure.key_minor)]))
			cursor = int(measure.start_units)
	var header := "MThd".to_ascii_buffer() + PackedByteArray([0, 0, 0, 6, 0])
	var last: Dictionary = draft.measures[-1]
	var duration := int(last.start_units) + int(last.width_units)
	if draft.legacy and cursor == 0:
		# Preserve the exact end beat of the original 4/4 single-track format.
		if draft.numerator == 4 and draft.denominator == 4: duration = draft.units
		return header + PackedByteArray([0, 0, 1]) + Midi._be(draft.division, 2) + _midi_track(draft.tracks[0], duration, conductor)
	var track_count: int = draft.tracks.size() + 1
	var bytes := header + PackedByteArray([1]) + Midi._be(track_count, 2) + Midi._be(draft.division, 2)
	bytes.append_array(Midi._track_chunk_bytes(conductor + Midi._vlq(duration - cursor) + PackedByteArray([255, 47, 0])))
	for track: Dictionary in draft.tracks: bytes.append_array(_midi_track(track, duration))
	return bytes


static func _midi_meter(measure: Dictionary) -> PackedByteArray:
	var compound: bool = measure.denominator == 8 and measure.numerator >= 6 and int(measure.numerator) % 3 == 0
	var clocks := 36 if compound else roundi(96.0 / float(measure.denominator))
	return PackedByteArray([255, 88, 4, measure.numerator, MIDI_DENOMINATOR_POWER[measure.denominator], clocks, 8])


static func _midi_track(track: Dictionary, duration: int, conductor := PackedByteArray()) -> PackedByteArray:
	var data := conductor
	var channel: int = track.channel
	if data.is_empty():
		var name := String(track.name).to_utf8_buffer()
		data = PackedByteArray([0, 255, 3]) + Midi._vlq(name.size()) + name
		# A named editor part remains an editable track until it has a note.
		var tag := Midi.EDITOR_TRACK_MAGIC.to_ascii_buffer() + PackedByteArray([channel])
		data.append_array(PackedByteArray([0, 255, 127, tag.size()]) + tag)
	if track.instrument != "drums": data.append_array(PackedByteArray([0, 192 + channel, track.program]))
	if track.lanes.size() > 1: return _midi_polyphonic_track(data, track, duration)
	var silence := 0
	var note_id := 0
	var fingerings := PackedByteArray()
	for note: Dictionary in track.notes:
		var voices: Array = note.voices
		if voices.is_empty():
			silence += int(note.units)
			continue
		for index in voices.size():
			var voice: Dictionary = voices[index]
			note_id += 1
			data.append_array(Midi._vlq(silence if index == 0 else 0) + PackedByteArray([144 + channel, voice.midi, 88]))
			if track.instrument == "guitar" and note.get("explicit", false):
				fingerings.append_array(Midi._be(note_id, 3) + PackedByteArray([voice.string, voice.fret]))
		for index in voices.size():
			data.append_array(Midi._vlq(int(note.units) if index == 0 else 0) + PackedByteArray([128 + channel, voices[index].midi, 0]))
		silence = 0
	var end := Midi._vlq(silence + duration - int(track.units)) + PackedByteArray([255, 47, 0])
	if not fingerings.is_empty():
		var metadata := Midi.FINGERING_EDITS_MAGIC.to_ascii_buffer() + Midi._sha256(data + end) + fingerings
		data.append_array(PackedByteArray([0, 255, 127]) + Midi._vlq(metadata.size()) + metadata)
	data.append_array(end)
	return Midi._track_chunk_bytes(data)


static func _midi_voices_are_distinct(lanes: Array[Array]) -> bool:
	var ending := {}
	var starts: Array[Dictionary] = []
	for lane: Array in lanes:
		var cursor := 0
		for note: Dictionary in lane:
			var duration: int = note.units
			for tone: Dictionary in note.voices:
				starts.append({"tick": cursor, "until": cursor + duration, "pitch": int(tone.midi)})
			cursor += duration
	starts.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return a.tick < b.tick)
	for note: Dictionary in starts:
		if int(ending.get(note.pitch, 0)) > int(note.tick): return false
		ending[note.pitch] = note.until
	return true


static func _midi_polyphonic_track(header: PackedByteArray, track: Dictionary, duration: int) -> PackedByteArray:
	var events: Array[Dictionary] = []
	for lane: Array in track.lanes:
		var cursor := 0
		for note: Dictionary in lane:
			var stop := cursor + int(note.units)
			for tone: Dictionary in note.voices:
				var fingering := PackedByteArray([tone.string, tone.fret]) if track.instrument == "guitar" and note.get("explicit", false) else PackedByteArray()
				events.append({"tick": cursor, "order": 1, "midi": tone.midi, "fingering": fingering})
				events.append({"tick": stop, "order": 0, "midi": tone.midi})
			cursor = stop
	events.sort_custom(Midi._event_before)
	var data := header
	var last_tick := 0
	var note_id := 0
	var fingerings := PackedByteArray()
	for event: Dictionary in events:
		var attack: bool = event.order == 1
		data.append_array(Midi._vlq(int(event.tick) - last_tick) + PackedByteArray([int(track.channel) + (144 if attack else 128), event.midi, 88 if attack else 0]))
		last_tick = int(event.tick)
		if attack:
			note_id += 1
			if not event.fingering.is_empty(): fingerings.append_array(Midi._be(note_id, 3) + event.fingering)
	var end := Midi._vlq(duration - last_tick) + PackedByteArray([255, 47, 0])
	if not fingerings.is_empty():
		var metadata := Midi.FINGERING_EDITS_MAGIC.to_ascii_buffer() + Midi._sha256(data + end) + fingerings
		data.append_array(PackedByteArray([0, 255, 127]) + Midi._vlq(metadata.size()) + metadata)
	return Midi._track_chunk_bytes(data + end)


static func _bars(track: Dictionary, draft: Dictionary, notes: Array) -> Array[Array]:
	var bars: Array[Array] = [[]]
	var bar_units := int(draft.measures[0].width_units)
	var uses_dots: bool = draft.uses_dots
	var scale: int = draft.scale
	var used := 0
	var pitched: bool = track.instrument != "drums"
	for note: Dictionary in notes:
		var remaining := int(note.units)
		while remaining > 0:
			if used == bar_units:
				bar_units = int(draft.measures[bars.size()].width_units)
				bars.append([])
				used = 0
			@warning_ignore("integer_division")
			var segment := int(note.units) if note.has("triplet_index") or note.has("tuplet_stack") \
				else _duration_units(mini(remaining, bar_units - used) / scale, uses_dots) * scale
			var first_segment := remaining == int(note.units)
			var last_segment := remaining == segment
			var voices: Array = note.voices if pitched or first_segment else []
			if pitched and (not first_segment or not last_segment):
				voices = _segment_voices(voices, first_segment, last_segment)
			@warning_ignore("integer_division")
			var event := {"voices": voices, "units": segment, "written_units": note.get("written_units", segment / scale),
				"tie_in": pitched and not voices.is_empty() and remaining != note.units,
				"tie_out": pitched and not voices.is_empty() and remaining > segment}
			if note.has("rhythm_head"): event.rhythm_head = note.rhythm_head
			if note.has("triplet_index"): event["triplet_index"] = note.triplet_index
			if note.has("tuplet_stack"):
				event.merge({"tuplet_stack": note.tuplet_stack, "tuplet_starts": note.get("tuplet_starts", []),
					"tuplet_stops": note.get("tuplet_stops", [])})
			if first_segment and note.get("beam_break", false): event.beam_break = true
			if first_segment and note.has("hand_position"): event.hand_position = note.hand_position
			if last_segment and note.get("fine", false): event.fine = true
			if first_segment and note.has("harmony"): event["harmony"] = note.harmony
			if first_segment and note.has("strum"): event["strum"] = note.strum
			bars[-1].append(event)
			used += segment
			remaining -= segment
	_append_rests(bars[-1], bar_units - used, uses_dots, scale)
	while bars.size() < int(draft.measure_count):
		var measure: Array = []
		_append_rests(measure, int(draft.measures[bars.size()].width_units), uses_dots, scale)
		bars.append(measure)
	return bars


static func _segment_voices(voices: Array, first: bool, last: bool) -> Array:
	var segment: Array[Dictionary] = []
	for voice: Dictionary in voices:
		var member := voice.duplicate()
		if member.has("techniques") and not (first and last):
			var marks: Array = member.techniques.filter(func(mark: String) -> bool:
				return last if mark in Techniques.SLIDE_OUTS else first)
			if marks.is_empty(): member.erase("techniques")
			else: member["techniques"] = marks
		if not first:
			member.erase("bend_points")
			member.erase("connection_in")
			member.erase("left_hand_finger")
			member.erase("circle_string")
			member.erase("written_tie_in")
			member.erase("slur_start")
			member.erase("slur_stops")
		if not last:
			member.erase("connection_out")
			member.erase("written_tie_out")
			member.erase("gp_legato")
		segment.append(member)
	return segment


static func _append_rests(measure: Array, remaining: int, uses_dots: bool, scale: int) -> void:
	while remaining > 0:
		@warning_ignore("integer_division")
		var segment := _duration_units(remaining / scale, uses_dots)
		measure.append({"voices": [], "units": segment * scale, "written_units": segment})
		remaining -= segment * scale


static func _duration_units(available: int, uses_dots: bool) -> int:
	for units: int in DURATIONS:
		if units <= available and (uses_dots or units not in DOTTED_UNITS): return units
	return 3


static func _musicxml(draft: Dictionary) -> String:
	var parts := PackedStringArray(['<?xml version="1.0" encoding="UTF-8"?>', '<score-partwise version="4.0">',
		'<work><work-title>%s</work-title></work>' % String(draft.title).xml_escape()])
	var creators := PackedStringArray()
	for field in ["composer", "artist"]:
		var name := String(draft.credits[field])
		if not name.is_empty():
			var role: String = "performer" if field == "artist" else str(field)
			creators.append('<creator type="%s">%s</creator>' % [role, name.xml_escape()])
	if not creators.is_empty(): parts.append("<identification>%s</identification>" % "".join(creators))
	var subtitle := String(draft.credits.subtitle)
	if not subtitle.is_empty():
		parts.append('<credit page="1"><credit-type>subtitle</credit-type><credit-words>%s</credit-words></credit>' % subtitle.xml_escape())
	parts.append("<part-list>")
	for index in draft.tracks.size(): parts.append(_xml_score_part(draft.tracks[index], "P%d" % (index + 1)))
	parts.append("</part-list>")
	for track_index in draft.tracks.size():
		var track: Dictionary = draft.tracks[track_index]
		var part := "P%d" % (track_index + 1)
		var lanes: Array[Array] = []
		for lane: Array in track.lanes: lanes.append(_bars(track, draft, lane))
		var written_octave: int = 1 if not draft.legacy and not track.tuning.is_empty() else 0
		parts.append('<part id="%s">' % part)
		for index in int(draft.measure_count):
			var header: Dictionary = draft.measures[index]
			var pitches := PitchSpelling.pitch_classes(int(header.key_fifths))
			if draft.pickup_units > 0 and index == 0: parts.append('<measure number="0" implicit="yes">')
			else: parts.append('<measure number="%d">' % (index if draft.pickup_units > 0 else index + 1))
			if index == 0:
				parts.append(_xml_attributes(track, written_octave, draft))
			else:
				var attributes := ""
				if header.change.has("key"):
					attributes += '<key><fifths>%d</fifths><mode>%s</mode></key>' % [header.key_fifths, "minor" if header.key_minor else "major"]
				if header.change.has("meter"):
					attributes += '<time><beats>%d</beats><beat-type>%d</beat-type></time>' % [header.numerator, header.denominator]
				if not attributes.is_empty(): parts.append("<attributes>" + attributes + "</attributes>")
			if track_index == 0 and (index == 0 or header.change.has("bpm")):
				var visibility := "" if draft.print_tempo or index > 0 else ' print-object="no"'
				var bpm := str(header.bpm)
				parts.append('<direction><direction-type><metronome%s><beat-unit>quarter</beat-unit><per-minute>%s</per-minute></metronome></direction-type><sound tempo="%s"/></direction>' % [visibility, bpm, bpm])
			var left_line := Repeats.xml_barline(draft.repeat_marks, index, true)
			if not left_line.is_empty(): parts.append(left_line)
			for lane in lanes.size():
				if lane > 0: parts.append("<backup><duration>%d</duration></backup>" % int(header.width_units))
				var measure: Array = lanes[lane][index]
				Beaming.xml_marks(measure, Beaming.group_length(header.numerator, header.denominator, draft.beam_group_beats), draft.division)
				for beat: Dictionary in measure:
					if beat.has("hand_position"): parts.append(GuitarMarks.direction(GuitarMarks.POSITIONS[beat.hand_position]))
					if beat.has("harmony"): parts.append(ChordSymbol.musicxml(beat.harmony))
					parts.append(_xml_beat(beat, track, part, written_octave, pitches, lane + 1, draft.division))
					if beat.get("fine", false): parts.append(GuitarMarks.direction("Fine", true))
			var right_line := Repeats.xml_barline(draft.repeat_marks, index, false)
			if not right_line.is_empty(): parts.append(right_line)
			parts.append("</measure>")
		parts.append("</part>")
	parts.append("</score-partwise>")
	return "\n".join(parts) + "\n"


static func _xml_score_part(track: Dictionary, part: String) -> String:
	var prefix := '<score-part id="%s"><part-name>%s</part-name>' % [part, String(track.name).xml_escape()]
	if track.instrument != "drums":
		var id := part + "-I"
		return prefix + '<score-instrument id="%s"><instrument-name>%s</instrument-name></score-instrument>' % [id, INSTRUMENTS[track.instrument].name] \
			+ '<midi-instrument id="%s"><midi-channel>%d</midi-channel><midi-program>%d</midi-program></midi-instrument></score-part>' % [id, int(track.channel) + 1, int(track.program) + 1]
	var keys := {}
	for note: Dictionary in track.events:
		for voice: Dictionary in note.voices: keys[voice.midi] = true
	var pitches := keys.keys()
	pitches.sort()
	var midi_list := ""
	for midi: int in pitches:
		var id := "%s-D%d" % [part, midi]
		prefix += '<score-instrument id="%s"><instrument-name>Drum %d</instrument-name></score-instrument>' % [id, midi]
		midi_list += '<midi-instrument id="%s"><midi-channel>10</midi-channel><midi-program>1</midi-program><midi-unpitched>%d</midi-unpitched></midi-instrument>' % [id, midi + 1]
	return prefix + midi_list + "</score-part>"


static func _xml_attributes(track: Dictionary, written_octave: int, draft: Dictionary) -> String:
	var definition: Dictionary = INSTRUMENTS[track.instrument]
	var mode := "minor" if draft.key_minor else "major"
	var value := '<attributes><divisions>%d</divisions><key><fifths>%d</fifths><mode>%s</mode></key><time><beats>%d</beats><beat-type>%d</beat-type></time>' % [
		draft.division, draft.key_fifths, mode, draft.numerator, draft.denominator]
	value += '<clef><sign>%s</sign><line>%d</line></clef>' % [definition.clef, definition.line]
	var silent_guitar: bool = track.instrument == "guitar" and not track.events.any(
		func(note: Dictionary) -> bool: return not note.voices.is_empty())
	if track.instrument == "bass" or track.custom_tuning or silent_guitar:
		value += '<staff-details><staff-lines>%d</staff-lines>' % track.tuning.size()
		for index in track.tuning.size():
			var midi: int = track.tuning[index]
			var pitch_class := midi % 12
			var alter := '<tuning-alter>1</tuning-alter>' if pitch_class in SHARPS else ""
			value += '<staff-tuning line="%d"><tuning-step>%s</tuning-step>%s<tuning-octave>%d</tuning-octave></staff-tuning>' % [index + 1, PITCH_NAMES[pitch_class], alter, floori(float(midi) / 12.0) - 1]
		value += "</staff-details>"
	if written_octave: value += '<transpose><chromatic>0</chromatic><octave-change>%d</octave-change></transpose>' % -written_octave
	return value + "</attributes>"


static func _xml_beat(beat: Dictionary, track: Dictionary, part: String, written_octave: int,
		pitches: Array[Vector2i], voice_number: int, division: int) -> String:
	var duration := "<duration>%d</duration>" % int(beat.units)
	var triplet_index := int(beat.get("triplet_index", 0))
	var written: int = beat.written_units
	var value := "<voice>%d</voice><type>%s</type>" % [voice_number, TRIPLET_TYPES[written] if triplet_index else DURATIONS[written]]
	if written in DOTTED_UNITS: value += "<dot/>"
	var bracket := ""
	if triplet_index:
		value += "<time-modification><actual-notes>3</actual-notes><normal-notes>2</normal-notes></time-modification>"
		if triplet_index in [1, 3]:
			bracket = '<tuplet type="%s" bracket="yes"/>' % ("start" if triplet_index == 1 else "stop")
	elif beat.has("tuplet_stack"):
		var actual := 1
		var normal := 1
		for group: Dictionary in beat.tuplet_stack:
			actual *= int(group.actual)
			normal *= int(group.normal)
		value += "<time-modification><actual-notes>%d</actual-notes><normal-notes>%d</normal-notes></time-modification>" % [actual, normal]
		for group: Dictionary in beat.tuplet_starts:
			bracket += '<tuplet type="start" number="%d" bracket="yes"><tuplet-actual><tuplet-number>%d</tuplet-number></tuplet-actual><tuplet-normal><tuplet-number>%d</tuplet-number></tuplet-normal></tuplet>' % [group.number, group.actual, group.normal]
		for number: int in beat.tuplet_stops: bracket += '<tuplet type="stop" number="%d"/>' % number
	if beat.get("isolated_eighth", false):
		bracket += '<other-notation type="single" print-object="no">gugu-groove-isolated-eighth</other-notation>'
	var voices: Array = beat.voices
	if voices.is_empty():
		var notations := "<notations>" + bracket + "</notations>" if not bracket.is_empty() else ""
		return "<note><rest/>" + duration + value + notations + "</note>"
	var result := PackedStringArray()
	for index in voices.size():
		var mark := RhythmHeads.notation(beat.get("rhythm_head", ""), index == 0, float(beat.units) / division)
		var prefix := '<note default-y="-20">' if mark.get("written_staff_middle", false) else "<note>"
		if index > 0: prefix += "<chord/>"
		var beam := '<beam number="1">%s</beam>' % beat.eighth_beam if index == 0 and beat.has("eighth_beam") else ""
		result.append(prefix + _xml_note(voices[index], beat, track, part, written_octave, duration, value, pitches, bracket if index == 0 else "", RhythmHeads.xml_fields(mark) + beam) + "</note>")
	return "\n".join(result)


static func _xml_note(note: Dictionary, beat: Dictionary, track: Dictionary, part: String, written_octave: int,
		duration: String, value: String, pitches: Array[Vector2i], bracket: String, beam: String) -> String:
	if track.instrument == "drums":
		var step: Array = DRUM_STEPS.get(note.midi, ["B", 4])
		var head := "<notehead>x</notehead>" if note.midi in DRUM_CYMBALS else ""
		return "<unpitched><display-step>%s</display-step><display-octave>%d</display-octave></unpitched>" % [step[0], step[1]] \
			+ duration + '<instrument id="%s-D%d"/>' % [part, note.midi] + value + head + beam + ("<notations>" + bracket + "</notations>" if not bracket.is_empty() else "")
	var spelling: Vector2i = Vector2i(note.written_step, note.written_alter) if note.has("written_step") else pitches[int(note.midi) % 12]
	var octave := PitchSpelling.octave(int(note.midi), spelling) + written_octave
	var alter := "<alter>%d</alter>" % spelling.y if spelling.y != 0 else ""
	var pitch := "<pitch><step>%s</step>%s<octave>%d</octave></pitch>" % [DIATONIC_NAMES[spelling.x], alter, octave]
	if note.has("written_step") and not beat.tie_in:
		# MusicXML places the written accidental after dots, before time-modification.
		var enclosure := ' parentheses="yes"' if note.get("accidental_parentheses", false) else ""
		var sign := "<accidental%s>%s</accidental>" % [enclosure, ["flat", "natural", "sharp"][spelling.y + 1]]
		var tuplet_from := value.find("<time-modification>")
		value = value.insert(tuplet_from, sign) if tuplet_from >= 0 else value + sign
	var ties := ""
	var written := bracket
	if beat.has("strum"):
		# MusicXML directions follow pitch. A guitar downstroke begins on the low strings.
		var direction := "up" if beat.strum == "down" else "down"
		written += '<arpeggiate direction="%s"/>' % direction
	if beat.tie_in or note.get("written_tie_in", false):
		ties += '<tie type="stop"/>'
		written += '<tied type="stop"/>'
	if beat.tie_out or note.get("written_tie_out", false):
		ties += '<tie type="start"/>'
		written += '<tied type="start"/>'
	for number: int in note.get("slur_stops", []):
		written += '<slur type="stop" number="%d"/>' % number
	if note.has("slur_start"):
		written += '<slur type="start" number="%d" placement="above"/>' % note.slur_start
	var technique := XmlTechniques.notation(note, bool(beat.tie_in))
	written += str(technique.notations)
	if not track.tuning.is_empty():
		written += "<technical><string>%d</string><fret>%d</fret>%s</technical>" % [track.tuning.size() - int(note.string), int(note.fret), GuitarMarks.technical(note, track.tuning.size()) + str(technique.technical)]
	if not written.is_empty(): written = "<notations>" + written + "</notations>"
	return pitch + duration + ties + value + beam + written + str(technique.play)


static func _write_gp(path: String, draft: Dictionary) -> Dictionary:
	var node := ImportRuntime.find_node()
	if node.is_empty(): return ScoreIssue.failure("GP_NODE_MISSING", "未找到 Node.js，请安装 Node.js 或设置 GUGU_GROOVE_NODE。")
	var input := path + ".json"
	var file := FileAccess.open(input, FileAccess.WRITE)
	if file == null: return ScoreIssue.failure("DRAFT_WRITE", "score_editor.draft_write_failed")
	var tracks: Array[Dictionary] = []
	for track: Dictionary in draft.tracks:
		var encoded := track.duplicate()
		for field: String in ["notes", "events", "lanes"]: encoded.erase(field)
		var lanes: Array[Array] = []
		for lane: Array in track.lanes: lanes.append(_bars(track, draft, lane))
		encoded["lanes"] = lanes
		tracks.append(encoded)
	file.store_string(JSON.stringify({"title": draft.title, "bpm": draft.bpm, "tracks": tracks, "measure_count": draft.measure_count,
		"pickup_units": draft.pickup_units, "repeat_marks": draft.repeat_marks,
		"measures": draft.measures, "credits": draft.credits}))
	file.flush()
	var error := file.get_error()
	file.close()
	var output: Array = []
	var writer := GuguGrooveIdentity.file_path(GP_WRITER)
	if error == OK and OS.execute(node, PackedStringArray([writer, input, path]), output, true) != 0: error = FAILED
	DirAccess.remove_absolute(input)
	if error != OK or not FileAccess.file_exists(path): return ScoreIssue.failure("DRAFT_WRITE", "score_editor.draft_write_failed")
	return {"ok": true}
