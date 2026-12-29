extends RefCounted
## Project each written voice on its own timeline before overlaying the staff.
## The exporter uses the same per-track ordered row arrays as this paper.

const DraftWriter := preload("res://scripts/score_editor_create.gd")
const DrumNotation := preload("res://scripts/drum_notation.gd")
const ChordShapes := preload("res://scripts/score_editor_chord_shapes.gd")
const Techniques := preload("res://scripts/score_editor_techniques.gd")
const GuitarMarks := preload("res://scripts/score_editor_guitar_marks.gd")
const Lines := preload("res://scripts/score_editor_notation_lines.gd")
const Timeline := preload("res://scripts/score_editor_draft_timeline.gd")
const Midi := preload("res://scripts/midi_chart.gd")
const MAX_VOICES := 4


static func lanes(track: Dictionary) -> Array:
	return [track.notes] + track.get("extra_voices", [])


static func has_notes(track: Dictionary) -> bool:
	for lane: Array in lanes(track):
		if lane.any(func(row: Dictionary) -> bool: return int(row.midi) >= 0): return true
	return false


static func duration(track: Dictionary) -> float:
	var longest := 0.0
	for lane: Array in lanes(track):
		var end := 0.0
		for row: Dictionary in lane: end += float(row.beats)
		longest = maxf(longest, end)
	return longest


## Only authored lanes are exported; a player may have inspected an empty voice.
static func trim_unused(track: Dictionary) -> void:
	var extra: Array = track.get("extra_voices", [])
	while not extra.is_empty() and extra.back().is_empty(): extra.pop_back()
	if extra.is_empty(): track.erase("extra_voices")


static func project(data: Dictionary, track: Dictionary, keys: Array[Dictionary], active: int, groups: int,
		active_heads: Array[Vector2i]) -> void:
	active_heads.clear()
	data.notes = []
	data.score_bars = []
	data.score_spans = []
	var voices := lanes(track)
	for voice in voices.size():
		var rows: Array[Dictionary] = voices[voice]
		if rows.is_empty() and voice != active: continue
		var offset: int = data.notes.size()
		var lane := _notes(rows, track.instrument, data.tuning, offset)
		var bars := Midi.score_bars(data.merged({"notes": lane.notes}, true), keys)
		_engrave(rows, bars, lane.heads, groups, track.instrument == "drums")
		var spans := Timeline.written_triplets(bars, rows)
		Lines.apply_to_paper(rows, bars, lane.heads, spans)
		for span: Dictionary in spans:
			span.voice = voice
			for end in ["start", "end"]:
				if span[end].has("note_index"):
					span[end] = span[end].merged({"note_index": int(span[end].note_index) + offset}, true)
		data.score_spans.append_array(spans)
		for mark: Dictionary in lane.marks: mark.voice = voice
		data.score_marks.append_array(lane.marks)
		data.notes.append_array(lane.notes)
		for address: Vector2i in lane.heads:
			active_heads.append(address if voice == active else Vector2i(-1, -1))
		for i in bars.size():
			for event: Dictionary in bars[i].events:
				event.voice = voice
				for head: Dictionary in event.notes: head.note_index += offset
			if i == data.score_bars.size(): data.score_bars.append(bars[i])
			else: data.score_bars[i].events.append_array(bars[i].events)
	if voices.size() > 1:
		for bar: Dictionary in data.score_bars:
			bar.events.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
				return a.voice < b.voice if is_equal_approx(a.beat, b.beat) else a.beat < b.beat)


static func _notes(rows: Array[Dictionary], instrument: String, tuning: Array, offset: int) -> Dictionary:
	var notes: Array[Dictionary] = []
	var previous_voices: Array[Dictionary] = []
	var harmony_marks: Array[Dictionary] = []
	var heads: Array[Vector2i] = []
	var beat := 0.0
	for row_index in rows.size():
		var row: Dictionary = rows[row_index]
		var voices: Array[Dictionary] = []
		var ending := beat + float(row.beats)
		if int(row.get("hand_position", 0)) > 0:
			harmony_marks.append(GuitarMarks.mark("text", GuitarMarks.POSITIONS[row.hand_position], beat))
		if row.has("harmony"):
			harmony_marks.append({"kind": "chord", "text": row.harmony, "beat": beat, "staff": 0, "voice": 0})
		if int(row.midi) >= 0:
			var pitches := Lines.pitches(row)
			var positions: Array[Vector2i] = []
			if not tuning.is_empty():
				positions = DraftWriter.draft_fingering(pitches, instrument, tuning, row.get("positions", {}))
			for index in pitches.size():
				var position: Vector2i = positions[index] if index < positions.size() else Vector2i.ZERO
				heads.append(Vector2i(row_index, index))
				var note := {"midi": pitches[index], "beat": beat,
					"source_note_id": offset + notes.size(), "duration_beats": row.beats,
					"string": position.x, "fret": position.y}
				note.merge(Techniques.paper_marks(row.get("techniques", {}).get(pitches[index], "")))
				if pitches[index] in row.get("circle_strings", []) and not tuning.is_empty():
					harmony_marks.append(GuitarMarks.mark("circled_string", GuitarMarks.CIRCLED[tuning.size() - 1 - position.x], beat, true))
				notes.append(note)
				voices.append(note)
		if row_index > 0 and not tuning.is_empty():
			var previous_techniques: Dictionary = rows[row_index - 1].get("techniques", {})
			for origin: Dictionary in previous_voices:
				Techniques.link_paper_notes(previous_techniques.get(origin.midi, ""), origin, voices)
		previous_voices = voices
		if row.get("fine", false):
			var fine := GuitarMarks.mark("marker", "Fine", ending)
			fine["duration_end"] = true
			harmony_marks.append(fine)
		beat = ending
	return {"notes": notes, "heads": heads, "marks": harmony_marks}


static func _engrave(rows: Array[Dictionary], bars: Array[Dictionary], heads: Array[Vector2i], groups: int, drums: bool) -> void:
	var symbols := ChordShapes.spelling_symbols(rows)
	for bar: Dictionary in bars:
		for event: Dictionary in bar.events:
			var chord_signs := {}
			if not drums and event.notes.size() > 1:
				var index := heads[event.notes[0].note_index].x
				chord_signs = ChordShapes.written_spellings(symbols.get(index, ""), Lines.pitches(rows[index]),
					{}, int(bar.get("key_fifths", 0)))
			for member: Dictionary in event.notes:
				var head: Vector2i = heads[int(member.note_index)]
				var source: Dictionary = rows[head.x]
				if drums:
					var step := DrumNotation.drum_staff_step(int(member.midi))
					member.merge({"written_step": posmod(step, 7), "written_octave": floori(step / 7.0) - 1, "written_alter": 0}, true)
					if member.midi in DrumNotation.DRUM_CYMBALS: member.written_notehead = "x"
				if source.has("rhythm_head"):
					member.merge(DraftWriter.RhythmHeads.notation(source.rhythm_head, head.y == 0, event.duration_beats), true)
				if not member.tie_in and source.get("beam_break", false): event.beam_break = true
				var fingers: Dictionary = source.get("fingers", {})
				if fingers.has(member.midi) and not member.tie_in: member.left_hand_finger = fingers[member.midi]
				var signs: Dictionary = source.get("accidentals", {})
				if not signs.has(member.midi) and not chord_signs.has(member.midi): continue
				var spelling: Vector2i = signs.get(member.midi, chord_signs.get(member.midi))
				member.merge({"written_step": spelling.x, "written_alter": spelling.y,
					"written_accidental": signs.has(member.midi) and not member.tie_in,
					"accidental_parentheses": not member.tie_in and member.midi in source.get("courtesy", [])})
			if event.notes.size() < 2: continue
			var head := int(event.notes[0].note_index)
			var stroke := str(rows[heads[head].x].get("strum", ""))
			if stroke.is_empty(): continue
			for note: Dictionary in event.notes: note["written_strum"] = stroke
		DraftWriter.Beaming.apply_to_paper(bar, DraftWriter.Beaming.group_length(bar.numerator, bar.denominator, groups))
