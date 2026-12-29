extends RefCounted
## Resolves written measure timing and byte ranges for local rhythm edits.
## The API plans replacements only. The caller reparses before accepting them.

const TYPES := {4.0: "whole", 2.0: "half", 1.0: "quarter", 0.5: "eighth", 0.25: "16th",
	0.125: "32nd", 0.0625: "64th", 0.03125: "128th", 0.015625: "256th",
	6.0: "whole", 3.0: "half", 1.5: "quarter", 0.75: "eighth", 0.375: "16th", 0.1875: "32nd"}
const SIMPLE_NOTE := ["pitch", "rest", "chord", "duration", "instrument", "voice", "type", "dot", "accidental", "stem", "staff", "beam", "notations"]
const BASE_REST := ["duration", "rest", "voice", "staff", "type", "dot"]
const AFTER_TYPE := ["dot", "accidental", "stem", "staff", "beam", "notations"]
const STANDARD_TUNING := [40, 45, 50, 55, 59, 64]
const NATURAL_PITCH := {"C": 0, "D": 2, "E": 4, "F": 5, "G": 7, "A": 9, "B": 11}
const EPSILON := 0.000001
const ISOLATED_EIGHTH := "gugu-groove-isolated-eighth"

var _xml: PackedByteArray
var _measures: Array[Dictionary] = []
var _pending_harmony_mark := {}
var _notes := {}
var _part := ""
var _measure_start := 0.0
var _divisions := 1
var _meter := 4.0
var _beam_group := 1.0
var _transposition := 0
var _key_fifths := 0
var _staff_count := 1
var _tuning := {}
var _string := {}
var _bar := {}
var _note := {}


func _init(xml: PackedByteArray) -> void:
	_xml = xml


## Written positions, including the shared onset of simultaneous chord members.
func notation_timing(part: String) -> Dictionary:
	var timing := {}
	for bar: Dictionary in _measures:
		if bar.part != part: continue
		var onset := float(bar.begin)
		for note: Dictionary in bar.notes:
			if not note.chord:
				onset = float(bar.begin) + float(note.position) / float(note.divisions)
			if not note.get("pitched", false) or int(note.get("duration", 0)) <= 0: continue
			timing[note.start] = {"onset": onset, "end": onset + float(note.duration) / float(note.divisions),
				"voice": str(note.get("voice", "1")), "staff": str(note.get("staff", "1"))}
	return timing


func measure_headers() -> Dictionary:
	var parts := {}
	for bar: Dictionary in _measures:
		if not parts.has(bar.part): parts[bar.part] = []
		parts[bar.part].append(bar)
	return parts


## Resize a measure by trimming or adding terminal rests in a single written
## lane. Notes, tuplets, annotations and non-terminal rests retain their bytes.
func meter_resize(bar: Dictionary, width: float) -> Variant:
	if bar.implicit or not bar.cursor_safe or bar.get("forward_moves", false): return null
	if float(bar.furthest) > width + EPSILON and bar.get("timed_annotations", false): return null
	var patches: Array[Dictionary] = []
	var next_note := 0
	for reset: Dictionary in bar.get("voice_resets", []):
		if not is_equal_approx(reset.shift, reset.position) or reset.get("duration_span", Vector2i(-1, -1)).x < 0: return null
		var lane: Variant = _resize_lane(bar.notes.slice(next_note, int(reset.note_index)), reset.from, reset.position, bar, width)
		if lane == null: return null
		patches.append_array(lane)
		var scaled := _whole_units(width * int(reset.divisions))
		if scaled <= 0: return null
		patches.append(_patch(reset.duration_span.x, reset.duration_span.y, str(scaled)))
		next_note = int(reset.note_index)
	var final_lane: Variant = _resize_lane(bar.notes.slice(next_note), bar.insert, bar.position, bar, width)
	if final_lane == null: return null
	patches.append_array(final_lane)
	return patches


func _resize_lane(notes: Array, endpoint: int, position: float, bar: Dictionary, width: float) -> Variant:
	var sounding := 0.0
	for note: Dictionary in notes:
		if not note.rest: sounding = maxf(sounding, float(int(note.position) + int(note.get("duration", 0))) / int(note.divisions))
	if sounding > width + EPSILON: return null
	var patches: Array[Dictionary] = []
	# A terminal annotation belongs to its original beat even if the long
	# rest before it is otherwise replaceable.
	var index := notes.size() - 1
	var rest_start := endpoint
	var kept := position
	while index >= 0:
		var note: Dictionary = notes[index]
		if not _plain_rest(note) or (index + 1 < notes.size() and int(note.sibling) + 1 != int(notes[index + 1].sibling)): break
		kept = float(note.position) / float(note.divisions)
		rest_start = int(note.start)
		index -= 1
	if kept > width + EPSILON: return null
	var units := _whole_units((width - kept) * int(bar.divisions))
	if units < 0: return null
	var ref: Dictionary = notes[-1] if not notes.is_empty() else {}
	var body := _rests(units, bar.divisions, bar.prefix, ref)
	if units > 0 and body.is_empty(): return null
	if rest_start == endpoint:
		if units > 0: patches.append(_patch(rest_start, rest_start, body))
	else:
		var last_rest: Dictionary = notes[-1]
		# Directions or harmony after the old terminal rest keep their exact
		# cursor position only if the rest run is still the actual lane tail.
		if not _xml.slice(last_rest.end, endpoint).get_string_from_utf8().strip_edges().is_empty(): return null
		var original := _xml.slice(rest_start, last_rest.end).get_string_from_utf8()
		if original.contains("<!--") or original.contains("<?"): return null
		patches.append(_patch(rest_start, last_rest.end, body))
	return patches


func harmony_index() -> Dictionary:
	var result := {"notes": {}, "rests": {}, "marks": {}}
	var bar_indices := {}
	for bar: Dictionary in _measures:
		var part: String = bar.part
		var bar_index := int(bar_indices.get(part, 0))
		bar_indices[part] = bar_index + 1
		if not bar.cursor_safe: continue
		if not result.rests.has(part): result.rests[part] = {}
		if not result.marks.has(part): result.marks[part] = {}
		var harmonies: Dictionary = bar.get("harmonies", {})
		for position: Vector2i in harmonies:
			result.marks[part][Vector3i(bar_index, position.x, position.y)] = harmonies[position]
		var onset := -1
		for note: Dictionary in bar.notes:
			if not note.chord:
				onset = note.start
			if note.get("duration", 0) <= 0: continue
			var staff := maxi(1, int(note.get("staff", "1")))
			if not note.chord:
				var tick := roundi(float(note.position) * 960.0 / float(note.divisions))
				var marks: Array = harmonies.get(Vector2i(tick, staff), [])
				var anchor := {"from": note.start, "to": note.start, "prefix": note.prefix, "staff": staff,
					"note_start": note.start, "options": marks}
				result.notes[onset] = anchor
				if note.rest:
					var key := Vector2i(bar_index, tick)
					var previous: Dictionary = result.rests[part].get(key, {})
					if previous.is_empty() or (previous.staff != 1 and staff == 1):
						result.rests[part][key] = anchor
			elif result.notes.has(onset):
				var anchor: Dictionary = result.notes[onset]
				if anchor.staff == staff: result.notes[note.start] = anchor
	return result


func duration(note_offset: int, beats: float) -> Dictionary:
	var location: Dictionary = _notes.get(note_offset, {})
	if location.is_empty() or not TYPES.has(beats): return {}
	var bar: Dictionary = location.bar
	var note: Dictionary = bar.notes[location.index]
	if not bar.cursor_safe or not _ordinary_head(note): return {}
	var units := _whole_units(beats * float(note.divisions))
	if units <= 0: return {}
	if units == int(note.duration): return {"patches": []}

	# In MusicXML only the first chord head advances the voice cursor, so
	# the longest remaining tone must lead. Do not resize its siblings.
	var first := int(note.index)
	while first > 0 and bar.notes[first].chord: first -= 1
	var root: Dictionary = bar.notes[first]
	var last := first
	var longest := first
	var span := 0
	while true:
		var member: Dictionary = bar.notes[last]
		if not _ordinary_head(member) or not _same_lane(note, member) or member.sibling != root.sibling + last - first: return {}
		var length: int = units if last == note.index else member.duration
		if length > span:
			longest = last
			span = length
		if last + 1 >= bar.notes.size() or not bar.notes[last + 1].chord: break
		last += 1
	var patches := _duration_patch(note, units, beats)
	var result := {"patches": patches, "old_beats": float(note.duration) / float(note.divisions)}
	var shift := span - int(root.duration)
	if longest != first:
		result["promote"] = {"root": root, "member": bar.notes[longest], "transfer_beams": shift == 0,
			"relative": Vector2i(longest - note.index, first - note.index)}
	if not shift: return result
	var beam := _split_beams(bar.notes, first)
	patches.append_array(beam.local)
	patches.append_array(beam.neighbors)

	# Consume or extend adjacent plain rests, leaving every subsequent
	# note, barline and playback direction at its original musical position.
	var tail: Dictionary = bar.notes[last]
	var next: Dictionary = bar.notes[last + 1] if last + 1 < bar.notes.size() else {}
	var rests: Array[Dictionary] = []
	if _plain_rest(next) and _same_lane(note, next) and next.sibling == int(tail.sibling) + 1:
		rests = _rest_run(bar.notes, last + 1, shift)
	var remaining := _rest_units(rests) - shift
	if remaining < 0: return {}
	var rest := _rests(remaining, note.divisions, note.prefix, note)
	if remaining > 0 and rest.is_empty(): return {}
	var start: int = tail.end if rests.is_empty() else rests[0].start
	var end: int = tail.end if rests.is_empty() else rests[0].end
	patches.append(_patch(start, end, rest))
	patches.append_array(_rest_tail_patches(rests))
	return result


static func _ordinary_head(note: Dictionary) -> bool:
	return note.get("pitched", false) and note.has("duration") and not note.rest \
		and not note.rest_elements.has("time-modification") and not note.rest_elements.has("grace")


## A note carries its XML (lyrics, articulations, fingering, ornaments). Chord
## membership and beams belong to the written position, not to the moving head.
func lift_head(note_offset: int) -> Dictionary:
	var location: Dictionary = _notes.get(note_offset, {})
	if location.is_empty(): return {}
	var bar: Dictionary = location.bar
	var note: Dictionary = bar.notes[location.index]
	if not note.has("duration") or note.duration <= 0: return {}
	if not bar.cursor_safe and not note.has("time_span"): return {}
	var root: int = location.index
	while root > 0 and bar.notes[root].chord: root -= 1
	var cut := {"note": note, "bar": bar, "position": bar.notes[root].position,
		"source": _patch(note.start, note.end, ""), "neighbors": [], "local": []}
	if note.has("time_span"): return _lift_tuplet_head(cut)
	if note.chord:
		for mark: Dictionary in note.get("all_beams", []):
			cut.local.append(_patch(mark.from, mark.to, ""))
		return cut
	var last: int = note.index
	var longest := {}
	while last + 1 < bar.notes.size() and bar.notes[last + 1].chord:
		last += 1
		var tone: Dictionary = bar.notes[last]
		if not _ordinary_head(tone) or not _same_lane(note, tone) or tone.sibling != note.sibling + last - note.index: return {}
		if tone.duration > longest.get("duration", 0): longest = tone
	if not longest.is_empty():
		var gap := int(note.duration) - int(longest.duration)
		if gap < 0: return {}
		cut["promote"] = {"root": note, "member": longest, "transfer_beams": gap == 0,
			"relative": Vector2i(longest.index - note.index, 0)}
		if gap == 0:
			for mark: Dictionary in note.get("all_beams", []):
				cut.local.append(_patch(mark.from, mark.to, ""))
		else:
			var rest := _rests(gap, note.divisions, note.prefix, note)
			if rest.is_empty(): return {}
			var end: int = bar.notes[last].end
			var split := _split_beams(bar.notes, note.index)
			cut.local = split.local
			cut.neighbors = split.neighbors
			cut.neighbors.append(_patch(end, end, rest))
		return cut
	var beam := _split_beams(bar.notes, note.index)
	cut.source.text = _rests(note.duration, note.divisions, note.prefix, note)
	if cut.source.text.is_empty(): return {}
	cut.local = beam.local
	cut.neighbors = beam.neighbors
	return cut


## Tuplet brackets and beams mark time slots. Lift just the pitched content,
## leaving an exactly timed rest in the original bracket, even for divisions
## that change locally around a triplet.
func _lift_tuplet_head(cut: Dictionary) -> Dictionary:
	var note: Dictionary = cut.note
	var notes: Array = cut.bar.notes
	if note.chord or (note.index + 1 < notes.size() and notes[note.index + 1].chord): return {}
	var prefix: String = note.prefix
	var rest := "<%snote><%srest/>" % [prefix, prefix]
	rest += _element(prefix, "duration", str(note.duration)) + _voice_staff(note, "voice", prefix)
	if note.has("type_span"): rest += _fragment(note.type_span)
	for dot: Vector2i in note.dots: rest += _fragment(dot)
	rest += _fragment(note.time_span) + _voice_staff(note, "staff", prefix)
	for beam: Dictionary in note.get("all_beams", []):
		rest += _fragment(Vector2i(beam.from, beam.to))
		cut.local.append(_patch(beam.from, beam.to, ""))
	var markers := ""
	for span: Vector2i in note.get("tuplets", []):
		markers += _fragment(span)
		cut.local.append(_patch(span.x, span.y, ""))
	if not markers.is_empty(): rest += _element(prefix, "notations", markers)
	cut.source.text = rest + "</%snote>" % prefix
	return cut


func _fragment(span: Vector2i) -> String:
	return _xml.slice(span.x, span.y).get_string_from_utf8()


func _tuplet_destination(cut: Dictionary, beat: float) -> Dictionary:
	var note: Dictionary = cut.note
	for bar: Dictionary in _measures:
		if bar.part != cut.bar.part or beat < bar.begin - EPSILON or beat >= bar.end_beat - EPSILON: continue
		for rest: Dictionary in bar.notes:
			if not rest.rest or not rest.has("time_span") or not _same_voice(note, rest): continue
			if not is_equal_approx(beat, bar.begin + float(rest.position) / rest.divisions): continue
			if not rest.has("duration") or rest.duration * note.divisions != note.duration * rest.divisions: continue
			if rest.get("written_type") != note.get("written_type") or rest.dots.size() != note.dots.size(): continue
			if rest.get("actual-notes", 0) != note.get("actual-notes", 0) or rest.get("normal-notes", 0) != note.get("normal-notes", 0): continue
			if rest.get("identified", false) or not rest.rest_elements.all(func(tag: String) -> bool:
				return tag in BASE_REST or tag in ["beam", "time-modification", "notations"]): continue
			# The destination's engraving stays put. Carry lyrics, fingers,
			# bends and other independent marks on the original note fragment.
			var notation := ""
			for beam: Dictionary in rest.get("all_beams", []):
				notation += _fragment(Vector2i(beam.from, beam.to))
			for span: Vector2i in rest.get("notations", []): notation += _fragment(span)
			if not notation.is_empty(): cut.local.append(_patch(note.beam_at, note.beam_at, notation))
			cut.local.append(_patch(note.time_span.x, note.time_span.y, _fragment(rest.time_span)))
			return {"from": rest.start, "to": rest.end, "prefix": rest.prefix, "before": "", "after": "",
				"trailing": [], "duration_units": rest.duration, "transpose": rest.transpose, "key_fifths": bar.key_fifths,
				"string_count": _string_count(rest.tuning), "tuning": rest.tuning}
	return {}


func movement(note_offset: int, beat: float) -> Dictionary:
	var cut := lift_head(note_offset)
	if cut.is_empty(): return {}
	var note: Dictionary = cut.note
	var bar: Dictionary = cut.bar
	var beats := float(note.duration) / float(note.divisions)
	var old_beat := float(bar.begin) + float(cut.position) / float(note.divisions)
	if is_equal_approx(beat, old_beat): return {}
	var destination := _tuplet_destination(cut, beat) if note.has("time_span") else insertion(bar.part, beat, beats, note)
	if destination.is_empty(): return {}
	var chord: bool = destination.has("occupied_strings")
	if note.chord and not chord:
		cut.local.append(_patch(note.chord_span.x, note.chord_span.y, ""))
	elif not note.chord and chord:
		var at := _tag_end(note.start)
		cut.local.append(_patch(at, at, "<%schord/>" % note.prefix))
	return {"destination": destination, "source": cut.source, "local": cut.local, "neighbors": cut.neighbors,
		"promote": cut.get("promote", {}),
		"duration_span": note.duration_span, "beats": beats, "old_beat": old_beat,
		"tuning": note.tuning, "transpose": note.transpose}


## The boundary belongs to the onset, even when the player clicks a chord member.
func beam_break_plan(note_offset: int) -> Dictionary:
	var location: Dictionary = _notes.get(note_offset, {})
	if location.is_empty(): return {}
	var notes: Array = location.bar.notes
	var index := int(location.index)
	while index > 0 and notes[index].chord: index -= 1
	var right: Dictionary = notes[index]
	if not _plain_eighth_onset(right): return {}
	var lane: Array[Dictionary] = []
	var right_index := -1
	for note: Dictionary in notes:
		if note.chord or note.get("voice", "1") != right.get("voice", "1") or note.get("staff", "1") != right.get("staff", "1"): continue
		if note.index == index: right_index = lane.size()
		lane.append(note)
	if right_index < 1: return {}
	var first := right_index - 1
	var last := right_index
	var edge := _eighth_beam_edge(lane[first], lane[last])
	if edge < 0: return {}
	# A file with no beam tags is displayed using the meter. When changing
	# that edge, write out any unseen neighbors which also shared its beam.
	while first > 0 and not lane[first].has("primary_beam") and _eighth_beam_edge(lane[first - 1], lane[first]) == 1:
		first -= 1
	while last + 1 < lane.size() and not lane[last].has("primary_beam") and _eighth_beam_edge(lane[last], lane[last + 1]) == 1:
		last += 1
	var patches := []
	for i in range(first, last + 1):
		var existing := str(lane[i].get("primary_beam", {}).get("state", ""))
		var before := existing in ["continue", "end"] if i == first else (i != right_index or edge == 0)
		var after := existing in ["begin", "continue"] if i == last else (i + 1 != right_index or edge == 0)
		var state := ("continue" if after else "end") if before else ("begin" if after else "")
		_change_beam(lane[i], state, patches)
	return {"broken": edge == 0, "patches": patches}


## -1 denotes a non-editable or contradictory boundary.
static func _eighth_beam_edge(left: Dictionary, right: Dictionary) -> int:
	if not _plain_eighth_onset(left) or not _plain_eighth_onset(right): return -1
	var starts_at := float(left.position) / float(left.divisions)
	var next_at := float(right.position) / float(right.divisions)
	if not is_equal_approx(starts_at + 0.5, next_at): return -1
	var before := str(left.get("primary_beam", {}).get("state", ""))
	var after := str(right.get("primary_beam", {}).get("state", ""))
	if before.is_empty() and after.is_empty() and not left.has("isolated_eighth") and not right.has("isolated_eighth"):
		return int(floori((starts_at + EPSILON) / float(left.beam_group)) == floori((next_at + EPSILON) / float(right.beam_group)))
	var joined := before in ["begin", "continue"]
	return int(joined) if joined == (after in ["continue", "end"]) else -1


static func _plain_eighth_onset(note: Dictionary) -> bool:
	return note.get("pitched", false) and not note.get("beam_ambiguous", false) and not note.rest \
		and not note.rest_elements.has("time-modification") and not note.rest_elements.has("grace") \
		and not note.has("shared_beam") and note.get("written_type", "eighth") == "eighth" and note.dots.is_empty() \
		and is_equal_approx(float(note.get("duration", 0)) / float(note.divisions), 0.5)


func _change_beam(note: Dictionary, state: String, patches: Array) -> void:
	var mark: Dictionary = note.get("primary_beam", {})
	var isolated: Dictionary = note.get("isolated_eighth", {})
	if state.is_empty() and isolated.is_empty():
		var tag := '<%sother-notation type="single" print-object="no">%s</%sother-notation>' % [note.prefix, ISOLATED_EIGHTH, note.prefix]
		var at: int = note.get("notation_end", note.after_beams)
		if not note.has("notation_end"): tag = _element(note.prefix, "notations", tag)
		patches.append(_patch(at, at, tag))
	elif not state.is_empty() and not isolated.is_empty(): patches.append(_patch(isolated.from, isolated.to, ""))
	if mark.is_empty():
		if state.is_empty(): return
		var at: int = note.beam_at
		var tag := '<%sbeam number="1">%s</%sbeam>' % [note.prefix, state, note.prefix]
		patches.append(_patch(at, at, tag))
	elif state.is_empty(): patches.append(_patch(mark.from, mark.to, ""))
	elif state != mark.state: patches.append(_patch(mark.body, mark.close, state))


## Only the two adjacent attacks in the same voice can lose a beam edge.
## Work at each numbered level independently, including 16ths and 32nds.
static func _split_beams(notes: Array, index: int) -> Dictionary:
	var selected: Dictionary = notes[index]
	var result := {"local": [], "neighbors": []}
	var left := {}
	var right := {}
	for mark: Dictionary in selected.get("all_beams", []):
		result.local.append(_patch(mark.from, mark.to, ""))
		if mark.state in ["continue", "end"]: left[mark.level] = true
		if mark.state in ["begin", "continue"]: right[mark.level] = true
	for side in [-1, 1]:
		var lost := left if side < 0 else right
		if lost.is_empty(): continue
		var i: int = index + side
		while i >= 0 and i < notes.size():
			var adjacent: Dictionary = notes[i]
			if not adjacent.chord and _same_voice(adjacent, selected): break
			i += side
		if i < 0 or i >= notes.size(): continue
		var other: Dictionary = notes[i]
		var single: String = "begin" if side < 0 else "end"
		var isolated: bool = lost.has(1) and other.get("primary_beam", {}).get("state") == single
		for mark: Dictionary in other.get("all_beams", []):
			if isolated or (lost.has(mark.level) and mark.state == single):
				result.neighbors.append(_patch(mark.from, mark.to, ""))
			elif lost.has(mark.level) and mark.state == "continue":
				result.neighbors.append(_patch(mark.body, mark.close, "end" if side < 0 else "begin"))
	return result


func written_fret_position(note_offset: int, string_index: int, fret: int,
		sounding_midi: int, string_count: int) -> Dictionary:
	var location: Dictionary = _notes.get(note_offset, {})
	if location.is_empty(): return {}
	var note: Dictionary = location.bar.notes[location.index]
	var tuning: Dictionary = note.tuning
	if string_count < 1: string_count = _string_count(tuning)
	if string_index >= string_count: return {}
	var source_string := string_count - string_index
	var siblings: Array = location.bar.notes
	var index: int = note.index
	while index > 0 and siblings[index].chord: index -= 1
	while index < siblings.size():
		var sibling: Dictionary = siblings[index]
		if index != int(note.index) and int(sibling.get("string", 0)) == source_string: return {}
		index += 1
		if index >= siblings.size() or not siblings[index].chord: break
	if sounding_midi < 0:
		if not tuning.is_empty():
			if not tuning.has(string_index + 1): return {}
			sounding_midi = int(tuning[string_index + 1]) + fret
		elif string_count == STANDARD_TUNING.size():
			sounding_midi = STANDARD_TUNING[string_index] + fret
	if sounding_midi < 0: return {}
	return {"midi": sounding_midi - int(note.transpose), "string": source_string}


func insertion(part: String, beat: float, beats: float, lane := {}) -> Dictionary:
	if not is_finite(beat) or beat < 0.0 or not TYPES.has(beats): return {}
	for bar: Dictionary in _measures:
		if bar.part != part or beat < float(bar.begin) - EPSILON or beat >= float(bar.end_beat) - EPSILON: continue
		if not bar.cursor_safe or (lane.is_empty() and not bar.safe): return {}
		var division: int = bar.divisions
		var position := _whole_units((beat - float(bar.begin)) * division)
		var duration_units := _whole_units(beats * division)
		if position < 0 or duration_units <= 0: return {}
		var capacity := _whole_units((float(bar.end_beat) - float(bar.begin)) * division)
		if position + duration_units > capacity: return {}
		var rests := _editable_rests(bar, position, duration_units, lane)
		if rests.is_empty() and not bar.notes.is_empty():
			return {} if lane.is_empty() else _chord_landing(bar, position, duration_units, lane)
		var rest: Dictionary = rests[0] if not rests.is_empty() else lane
		var prefix: String = rest.get("prefix", bar.prefix)
		var before := position - int(rest.get("position", 0))
		var after := (capacity if rests.is_empty() else _rest_units(rests)) - before - duration_units
		var lead := _rests(before, division, prefix, rest)
		var tail := _rests(after, division, prefix, rest)
		if (before > 0 and lead.is_empty()) or (after > 0 and tail.is_empty()): return {}
		return {"from": bar.insert if rests.is_empty() else rest.start, "to": bar.to if rests.is_empty() else rest.end,
			"prefix": prefix, "before": str(bar.empty_open) + lead, "after": tail + str(bar.empty_close),
			"transpose": bar.transpose, "key_fifths": bar.key_fifths, "string_count": bar.string_count,
			"tuning": bar.tuning,
			"duration_units": duration_units, "duration": _element(prefix, "duration", str(duration_units)),
			"voice": _voice_staff(rest, "voice", prefix), "staff": _voice_staff(rest, "staff", prefix),
			"voice_id": str(rest.get("voice", "1")), "staff_id": str(rest.get("staff", "1")),
			"type": _type(prefix, beats), "trailing": _rest_tail_patches(rests)}
	return {}


static func _chord_landing(bar: Dictionary, position: int, units: int, lane: Dictionary) -> Dictionary:
	for note: Dictionary in bar.notes:
		if note.chord or not note.get("pitched", false) or note.position != position or note.get("duration") != units \
				or not _same_voice(note, lane): continue
		var last: int = note.index
		var occupied := []
		while true:
			var member: Dictionary = bar.notes[last]
			if member.has("string"): occupied.append(int(member.string))
			if last + 1 >= bar.notes.size() or not bar.notes[last + 1].chord: break
			last += 1
		var offset: int = bar.notes[last].end
		return {"from": offset, "to": offset, "before": "", "after": "", "trailing": [], "prefix": note.prefix,
			"duration_units": units, "transpose": note.transpose, "key_fifths": bar.key_fifths,
			"occupied_strings": occupied, "tuning": note.tuning, "string_count": bar.string_count}
	return {}


func _editable_rests(bar: Dictionary, position: int, units: int, lane := {}) -> Array[Dictionary]:
	var notes: Array = bar.notes
	for note: Dictionary in notes:
		if not _plain_rest(note) or (not lane.is_empty() and not _same_voice(note, lane)): continue
		var start: int = note.position
		if position >= start and position < start + int(note.duration):
			var required := position - start + units
			var rests := _rest_run(notes, note.index, required)
			if _rest_units(rests) >= required: return rests
			break
	return []


static func _plain_rest(note: Dictionary) -> bool:
	return not note.is_empty() and note.rest and note.simple and note.has("duration")


static func _same_voice(a: Dictionary, b: Dictionary) -> bool:
	return a.get("voice", "1") == b.get("voice", "1") and a.get("staff", "1") == b.get("staff", "1")


static func _same_lane(a: Dictionary, b: Dictionary) -> bool:
	return _same_voice(a, b) and a.divisions == b.divisions


static func _rest_run(notes: Array, first: int, required: int) -> Array[Dictionary]:
	var rests: Array[Dictionary] = []
	var total := 0
	for index in range(first, notes.size()):
		var note: Dictionary = notes[index]
		if not _plain_rest(note): break
		if not rests.is_empty() and (int(note.sibling) != int(rests.back().sibling) + 1 or not _same_lane(rests[0], note)): break
		rests.append(note)
		total += int(note.duration)
		if total >= required: break
	return rests


static func _rest_units(rests: Array[Dictionary]) -> int:
	var units := 0
	for rest: Dictionary in rests: units += int(rest.duration)
	return units


static func _rest_tail_patches(rests: Array[Dictionary]) -> Array[Dictionary]:
	var patches: Array[Dictionary] = []
	for index in range(1, rests.size()):
		patches.append(_patch(rests[index].start, rests[index].end, ""))
	return patches


func scan() -> void:
	var parser := XMLParser.new()
	if parser.open_buffer(_xml) != OK: return
	var stack: Array[Dictionary] = []
	while parser.read() == OK:
		var tag_type := parser.get_node_type()
		if tag_type == XMLParser.NODE_ELEMENT:
			var fullname := parser.get_node_name()
			var name := fullname.get_slice(":", fullname.get_slice_count(":") - 1)
			var node := {"name": name, "prefix": fullname.trim_suffix(name), "start": parser.get_node_offset(), "text": ""}
			var parent := str(stack.back().name) if not stack.is_empty() else ""
			_begin(node, parent, parser)
			if parser.is_empty():
				_end(node, parent, _tag_end(node.start), true)
			else:
				stack.append(node)
		elif tag_type == XMLParser.NODE_ELEMENT_END:
			if stack.is_empty(): return
			var node: Dictionary = stack.pop_back()
			var parent := str(stack.back().name) if not stack.is_empty() else ""
			_end(node, parent, parser.get_node_offset(), false)
		elif tag_type in [XMLParser.NODE_TEXT, XMLParser.NODE_CDATA] and not stack.is_empty():
			stack.back().text += parser.get_node_data()


func _begin(node: Dictionary, parent: String, parser: XMLParser) -> void:
	var name: String = node.name
	if name == "part" and parent == "score-partwise":
		_part = parser.get_named_attribute_value_safe("id")
		_measure_start = 0.0
		_divisions = 1
		_meter = 4.0
		_beam_group = 1.0
		_transposition = 0
		_staff_count = 1
		_key_fifths = 0
		_tuning = {}
	elif name == "measure" and parent == "part":
		_bar = {"part": _part, "number": parser.get_named_attribute_value_safe("number"), "begin": _measure_start, "prefix": node.prefix,
			"clipboard_from": _tag_end(node.start), "clipboard_supported": true,
			"header_at": _tag_end(node.start), "headers": {},
			"implicit": parser.get_named_attribute_value_safe("implicit") == "yes",
			"safe": _staff_count == 1, "cursor_safe": true, "sibling": 0, "position": 0.0, "furthest": 0.0, "divisions": _divisions,
			"notes": [], "empty_open": "", "empty_close": ""}
	elif parent == "measure":
		_bar.sibling += 1
		var clipboard_music := name in ["note", "backup", "forward", "harmony"]
		var clipboard_right_barline := name == "barline" and parser.get_named_attribute_value_safe("location") in ["", "right"]
		var clipboard_header := name in ["attributes", "print", "direction", "sound"] or (
			name == "barline" and parser.get_named_attribute_value_safe("location") == "left")
		var clipboard_anchor := name in ["direction", "sound"] or (
			name == "barline" and parser.get_named_attribute_value_safe("location") == "middle")
		if clipboard_right_barline:
			if not _bar.has("clipboard_tail"): _bar.clipboard_tail = node.start
		elif _bar.has("clipboard_tail"):
			_bar.clipboard_supported = false
		elif clipboard_music:
			_bar.clipboard_music = true
		elif clipboard_header and not _bar.has("clipboard_music"):
			node.clipboard_header = true
		elif clipboard_anchor:
			_bar.clipboard_music = true
			node.clipboard_anchor = roundi(float(_bar.position) * _divisions)
		else:
			_bar.clipboard_supported = false
		if name in ["backup", "forward"]:
			_bar.safe = false
			_bar.shift = 0.0
			_bar.erase("shift_span")
			if name == "forward": _bar.forward_moves = true
		if name == "harmony":
			_pending_harmony_mark = {"from": node.start, "prefix": node.prefix, "staff": 1, "offset": 0.0, "valid": true}
		if name in ["direction", "harmony", "sound"] and float(_bar.position) > EPSILON: _bar.timed_annotations = true
		if name == "attributes" and float(_bar.position) > 0.0:
			_bar.safe = false
			_bar.cursor_safe = false
		if name == "barline":
			var location := parser.get_named_attribute_value_safe("location")
			if location in ["", "right"] and not _bar.has("insert"): _bar.insert = node.start
		if name == "note":
			_note = {"start": node.start, "prefix": node.prefix, "sibling": _bar.sibling,
				"identified": parser.has_attribute("id") or parser.has_attribute("xml:id"),
				"simple": parser.get_attribute_count() == 0, "chord": false, "rest": false,
				"divisions": _divisions, "beam_group": _beam_group, "position": roundi(float(_bar.position) * _divisions),
				"transpose": _transposition, "tuning": _tuning, "dots": [], "rest_elements": []}
	elif name in ["key", "time"] and parent == "attributes":
		node["header_supported"] = parser.get_attribute_count() == 0 and float(_bar.position) <= EPSILON
		node["fields"] = {}
		if name == "time": _bar.meters = []
	elif name == "transpose" and parent == "attributes":
		_transposition = 0
	elif name == "staff-tuning" and parent == "staff-details":
		_string = {"line": int(parser.get_named_attribute_value_safe("line"))}
	elif parent == "note" and not _note.is_empty():
		_note.simple = _note.simple and name in SIMPLE_NOTE
		_note.rest_elements.append(name)
		if name in AFTER_TYPE and not _note.has("type_offset"): _note.type_offset = node.start
		if name in ["beam", "notations", "lyric", "play", "listen"] and not _note.has("beam_at"): _note.beam_at = node.start
		if name in ["lyric", "play", "listen"] and not _note.has("after_beams"): _note.after_beams = node.start
		if name == "beam":
			var numbered := parser.has_attribute("number")
			node.level = int(parser.get_named_attribute_value("number")) if numbered else 1
			node.primary = node.level == 1
			_note.simple = (_note.simple and not _note.has("beam") and parser.get_attribute_count() == int(numbered)
				and (not numbered or parser.get_named_attribute_value("number") == "1"))
		if name in ["rest", "chord"]: _note[name] = true
		if name == "rest" and parser.get_attribute_count() > int(parser.has_attribute("measure")):
			_note.simple = false
	elif parent == "notations" and not _note.is_empty():
		if name == "other-notation":
			node.isolation_marker = (parser.get_named_attribute_value_safe("type") == "single" and parser.get_named_attribute_value_safe("print-object") == "no")
		_note.simple = _note.simple and (name == "technical" or node.get("isolation_marker", false))
	elif parent == "technical" and not _note.is_empty():
		_note.simple = _note.simple and name in ["string", "fret", "fingering"]
	elif parent == "rest" and not _note.is_empty():
		_note.simple = false


func _end(node: Dictionary, parent: String, close: int, empty: bool) -> void:
	var name: String = node.name
	var value := str(node.text).strip_edges()
	if node.get("clipboard_header", false):
		_bar.clipboard_from = close if empty else _tag_end(close)
	if node.has("clipboard_anchor"):
		if not _bar.has("clipboard_anchors"): _bar.clipboard_anchors = []
		_bar.clipboard_anchors.append({"from": node.start, "to": close if empty else _tag_end(close),
			"duration": node.clipboard_anchor})
	if parent == "measure" and name in ["print", "attributes"] and float(_bar.position) <= EPSILON:
		_bar.header_at = close if empty else _tag_end(close)
	if parent == "harmony" and not _pending_harmony_mark.is_empty():
		if name == "offset":
			_pending_harmony_mark.valid = _pending_harmony_mark.valid and value.is_valid_float() and is_finite(float(value))
			_pending_harmony_mark.offset = float(value) / _divisions
		elif name == "staff":
			_pending_harmony_mark.valid = _pending_harmony_mark.valid and value.is_valid_int() and int(value) > 0
			_pending_harmony_mark.staff = int(value)
	if name == "harmony" and parent == "measure":
		if _pending_harmony_mark.get("valid", false):
			if not _bar.has("harmonies"): _bar.harmonies = {}
			var tick := roundi((float(_bar.position) + float(_pending_harmony_mark.offset)) * 960.0)
			var position := Vector2i(tick, _pending_harmony_mark.staff)
			if not _bar.harmonies.has(position): _bar.harmonies[position] = []
			_bar.harmonies[position].append({"from": node.start, "to": close if empty else _tag_end(close), "prefix": node.prefix})
		_pending_harmony_mark = {}
	if parent == "attributes":
		match name:
			"divisions":
				if not value.is_valid_int() or int(value) <= 0 or float(_bar.position) > 0.0:
					_bar.safe = false
					_bar.cursor_safe = false
				if value.is_valid_int() and int(value) > 0:
					_divisions = int(value)
					_bar.divisions = _divisions
			"staves":
				_staff_count = int(value)
				_bar.safe = _bar.safe and _staff_count == 1
			"time":
				var values: Array = _bar.get("meters", [])
				if values.is_empty(): _bar.safe = false
				else:
					_meter = 0.0
					for size: float in values: _meter += size
				if float(_bar.position) > 0.0: _bar.safe = false
				_store_header(node, close, empty)
			"key": _store_header(node, close, empty)
	elif parent == "time":
		if name == "beats":
			_bar.numerator = 0
			for item in value.split("+"):
				_bar.numerator += int(item)
		elif name == "beat-type" and int(value) > 0 and int(_bar.get("numerator", 0)) > 0:
			_bar.meters.append(float(_bar.numerator) * 4.0 / float(value))
			_beam_group = 4.0 / float(value)
			if int(value) == 8 and int(_bar.numerator) > 3 and int(_bar.numerator) % 3 == 0: _beam_group *= 3
	elif name == "fifths" and parent == "key" and value.is_valid_int():
		_key_fifths = clampi(int(value), -7, 7)
	elif parent == "transpose":
		if name == "chromatic": _transposition += int(value)
		if name == "octave-change": _transposition += int(value) * 12
		if name == "double": _bar.safe = false
	elif parent == "staff-tuning":
		_string[name] = value
	elif name == "staff-tuning" and parent == "staff-details":
		var step := str(_string.get("tuning-step", ""))
		var octave := str(_string.get("tuning-octave", ""))
		var alter := str(_string.get("tuning-alter", "0"))
		if NATURAL_PITCH.has(step) and octave.is_valid_int() and alter.is_valid_int() and int(_string.line) > 0:
			_tuning = _tuning.duplicate()
			_tuning[_string.line] = (int(octave) + 1) * 12 + int(NATURAL_PITCH[step]) + int(alter)
	elif name == "duration" and parent in ["backup", "forward"] and value.is_valid_float():
		_bar.shift = float(value) / _divisions
		_bar.shift_span = Vector2i(_tag_end(node.start), close)
	elif parent == "measure" and name in ["backup", "forward"]:
		if name == "backup":
			if not _bar.has("voice_resets"): _bar.voice_resets = []
			_bar.voice_resets.append({"shift": _bar.shift, "position": _bar.position,
				"duration_span": _bar.get("shift_span", Vector2i(-1, -1)), "divisions": _divisions,
				"from": node.start, "note_index": _bar.notes.size()})
		_bar.position += (1.0 if name == "forward" else -1.0) * float(_bar.shift)
		if float(_bar.shift) <= 0.0 or float(_bar.position) < -EPSILON: _bar.cursor_safe = false
		_bar.furthest = maxf(float(_bar.furthest), float(_bar.position))
	elif parent == "note":
		_store_field(node, close, empty, value)
	elif parent == "time-modification" and name in ["actual-notes", "normal-notes"] and not _note.is_empty():
		_note[name] = int(value)
	elif parent == "notations" and name == "tuplet" and not _note.is_empty():
		if not _note.has("tuplets"): _note.tuplets = []
		_note.tuplets.append(Vector2i(node.start, close if empty else _tag_end(close)))
	elif parent == "notations" and name == "other-notation" and not _note.is_empty():
		if value.begins_with("gugu-groove-shared-beam:"): _note.shared_beam = true
		if node.get("isolation_marker", false) and value == ISOLATED_EIGHTH:
			_note.isolated_eighth = {"from": node.start, "to": _tag_end(close)}
		else: _note.simple = false
	elif parent == "technical" and name == "string" and not _note.is_empty():
		_note.string = int(value)
	elif name == "note" and parent == "measure":
		_finish_note(close if empty else _tag_end(close), close)
	elif name == "measure" and parent == "part":
		_finish_measure(node, close, empty)


func _store_header(node: Dictionary, close: int, empty: bool) -> void:
	var name: String = node.name
	var span := _patch(node.start, close if empty else _tag_end(close), "")
	var raw := _xml.slice(span.from, span.to).get_string_from_utf8()
	var allowed: bool = not empty and node.header_supported and not _bar.headers.has(name)
	if name == "time":
		var meter := _plain_meter(raw, str(node.prefix))
		_bar.headers[name] = {"span": span, "supported": allowed and meter != Vector2i.ZERO, "value": meter}
		return
	var tags := ["fifths", "mode"]
	var values := PackedStringArray()
	for tag: String in tags:
		var quoted := str(node.prefix) + tag
		var pattern := RegEx.create_from_string("<" + quoted + ">\\s*([+-]?[0-9]+|major|minor)\\s*</" + quoted + ">")
		var matched := pattern.search(raw)
		values.append(matched.get_string(1) if matched else "")
		if matched: raw = raw.replace(matched.get_string(), "")
	allowed = allowed and raw.strip_edges() == "<%s%s></%s%s>" % [node.prefix, name, node.prefix, name]
	allowed = allowed and values[0].is_valid_int() and values[1] in ["", "major", "minor"]
	_bar.headers[name] = {"span": span, "supported": allowed, "value": Vector2i(int(values[0]), int(values[1] == "minor"))}


static func _plain_meter(raw: String, prefix: String) -> Vector2i:
	# The regular meter controls show a total such as 7/8 for a source
	# spelling such as 2+3/8 plus 1/4. Keep that spelling byte-for-byte
	# until the user chooses a different total meter.
	var tag := prefix + "time"
	if not raw.begins_with("<%s>" % tag) or not raw.ends_with("</%s>" % tag): return Vector2i.ZERO
	var body := raw.trim_prefix("<%s>" % tag).trim_suffix("</%s>" % tag)
	var beats := prefix + "beats"
	var denominator := prefix + "beat-type"
	var pattern := RegEx.create_from_string("<%s>\\s*([0-9]+(?:\\s*\\+\\s*[0-9]+)*)\\s*</%s>\\s*<%s>\\s*([0-9]+)\\s*</%s>" % [
		beats, beats, denominator, denominator])
	var cursor := 0
	var common := 1
	var total := 0
	for group: RegExMatch in pattern.search_all(body):
		if not body.substr(cursor, group.get_start() - cursor).strip_edges().is_empty(): return Vector2i.ZERO
		var unit := int(group.get_string(2))
		if unit not in [1, 2, 4, 8, 16, 32, 64]: return Vector2i.ZERO
		var quantity := 0
		for component: String in group.get_string(1).split("+"):
			var size := int(component.strip_edges())
			if size not in range(1, 129): return Vector2i.ZERO
			quantity += size
		var next := maxi(common, unit)
		@warning_ignore("integer_division")
		total = total * (next / common) + quantity * (next / unit)
		if total > 128: return Vector2i.ZERO
		common = next
		cursor = group.get_end()
	return Vector2i(total, common) if total > 0 and body.substr(cursor).strip_edges().is_empty() else Vector2i.ZERO


func _store_field(node: Dictionary, close: int, empty: bool, value: String) -> void:
	if _note.is_empty(): return
	match str(node.name):
		"duration":
			var span := _tag_end(node.start)
			if span < 0 or not value.is_valid_int() or int(value) <= 0 or _xml.slice(span, close).has(60):
				_note.simple = false
				return
			_note.duration = int(value)
			_note.duration_span = Vector2i(span, close)
		"type":
			var body := _tag_end(node.start)
			if empty or _xml.slice(body, close).has(60):
				_note.simple = false
				return
			_note.written_type = value
			_note.type_span = Vector2i(node.start, _tag_end(close))
			_note.type_body = Vector2i(body, close)
		"time-modification":
			if not empty: _note.time_span = Vector2i(node.start, _tag_end(close))
		"notations":
			if not empty: _note.notation_end = close
			if _note.rest:
				if not _note.has("notations"): _note.notations = []
				_note.notations.append(Vector2i(node.start, close if empty else _tag_end(close)))
		"dot": _note.dots.append(Vector2i(node.start, close if empty else _tag_end(close)))
		"beam":
			_note.simple = _note.simple and not empty and value in ["begin", "continue", "end"]
			_note.beam = {"level": node.level, "state": value, "from": node.start, "to": close if empty else _tag_end(close),
				"body": _tag_end(node.start), "close": close}
			if not _note.has("all_beams"): _note.all_beams = []
			_note.all_beams.append(_note.beam)
			if node.get("primary", false):
				_note.beam_ambiguous = _note.has("primary_beam") or empty or value not in ["begin", "continue", "end"]
				_note.primary_beam = _note.beam
		"chord": _note.chord_span = Vector2i(node.start, close if empty else _tag_end(close))
		"voice", "staff": _note[node.name] = value
		"pitch": _note.pitched = true


func _finish_note(end: int, close: int) -> void:
	if _note.is_empty(): return
	_note.end = end
	if not _note.has("beam_at"): _note.beam_at = close
	if not _note.has("after_beams"): _note.after_beams = close
	if not _note.has("type_offset"): _note.type_offset = close
	_note.index = _bar.notes.size()
	if _note.rest:
		for tag: String in _note.rest_elements: _note.simple = _note.simple and tag in BASE_REST
		if _xml.slice(_note.start, end).get_string_from_utf8().contains("<!--"): _note.simple = false
	if str(_note.get("staff", "1")) != "1": _bar.safe = false
	var voice := str(_note.get("voice", "1"))
	if _bar.has("voice") and _bar.voice != voice: _bar.safe = false
	_bar.voice = voice
	var duration_units := int(_note.get("duration", 0))
	if duration_units <= 0: _bar.safe = false
	if not _note.chord:
		_bar.position += float(duration_units) / float(_divisions)
		_bar.furthest = maxf(float(_bar.furthest), float(_bar.position))
	if _note.get("pitched", false): _notes[_note.start] = {"bar": _bar, "index": _note.index}
	_bar.notes.append(_note)
	_note = {}


func _finish_measure(node: Dictionary, close: int, empty: bool) -> void:
	var occupied := float(_bar.furthest)
	var length := occupied if _bar.implicit and occupied > 0.0 else maxf(_meter, occupied)
	_measure_start += length
	_bar.end_beat = _measure_start
	_bar.furthest = occupied
	_bar.measure_width = _meter
	_bar.closing = close
	_bar.empty = empty
	_bar.clipboard_to = _bar.get("clipboard_tail", close)
	_bar.clipboard_supported = _bar.clipboard_supported and _bar.cursor_safe and not empty
	_bar.clipboard_signature = [length, _divisions, _transposition, _key_fifths, _staff_count, _tuning.duplicate(), node.prefix]
	_bar.transpose = _transposition
	_bar.key_fifths = _key_fifths
	_bar.string_count = _string_count(_tuning)
	_bar.tuning = _tuning
	if empty:
		_bar.insert = close - 2
		_bar.to = close
		_bar.empty_open = ">"
		_bar.empty_close = "</%smeasure>" % str(node.prefix)
	else:
		_bar.insert = _bar.get("insert", close)
		_bar.to = _bar.insert
	_measures.append(_bar)
	_bar = {}


func _duration_patch(note: Dictionary, units: int, beats: float) -> Array[Dictionary]:
	var span: Vector2i = note.duration_span
	var result: Array[Dictionary] = [_patch(span.x, span.y, str(units))]
	var type_span: Vector2i = note.get("type_span", Vector2i(-1, -1))
	if type_span.x < 0:
		result.append(_patch(note.type_offset, note.type_offset, _type(note.prefix, beats)))
	else:
		var body: Vector2i = note.type_body
		var tag := (_xml.slice(type_span.x, body.x).get_string_from_utf8() + str(TYPES[beats])
			+ _xml.slice(body.y, type_span.y).get_string_from_utf8())
		result.append(_patch(type_span.x, type_span.y, tag + _dot(note.prefix, beats)))
	for dot: Vector2i in note.dots:
		result.append(_patch(dot.x, dot.y, ""))
	return result


func _tag_end(start: int) -> int:
	var quote := 0
	for index in range(start + 1, _xml.size()):
		var byte := _xml[index]
		if quote:
			if byte == quote: quote = 0
		elif byte in [34, 39]: quote = byte
		elif byte == 62: return index + 1
	return -1


static func _type(prefix: String, beats: float) -> String:
	return _element(prefix, "type", TYPES[beats]) + _dot(prefix, beats)


static func _dot(prefix: String, beats: float) -> String:
	return "<%sdot/>" % prefix if beats in [6.0, 3.0, 1.5, 0.75, 0.375, 0.1875] else ""


static func _rests(units: int, divisions: int, prefix: String, reference: Dictionary) -> String:
	if units == 0: return ""
	var chunks := PackedStringArray()
	var sizes := TYPES.keys()
	sizes.sort()
	sizes.reverse()
	for beats: float in sizes:
		var ticks := _whole_units(beats * divisions)
		if ticks <= 0: continue
		while units >= ticks:
			chunks.append("<%snote><%srest/>%s%s%s</%snote>" % [prefix, prefix,
				_element(prefix, "duration", str(ticks)), _voice_staff(reference, "voice", prefix),
				_type(prefix, beats) + _voice_staff(reference, "staff", prefix), prefix])
			units -= ticks
			if chunks.size() > 128: return ""
	return "".join(chunks) if units == 0 else ""


static func _voice_staff(note: Dictionary, name: String, prefix: String) -> String:
	return _element(prefix, name, str(note[name]).xml_escape()) if note.has(name) else ""


static func _whole_units(value: float) -> int:
	if not is_finite(value) or value < -EPSILON or value > 0x7fffffff: return -1
	var rounded := roundi(value)
	return rounded if absf(value - float(rounded)) <= EPSILON else -1


static func _string_count(tuning: Dictionary) -> int:
	return int(tuning.keys().max()) if not tuning.is_empty() else STANDARD_TUNING.size()


static func _element(prefix: String, name: String, value: String) -> String:
	return "<%s%s>%s</%s%s>" % [prefix, name, value, prefix, name]


static func _patch(from: int, to: int, value: String) -> Dictionary:
	return {"from": from, "to": to, "text": value}
