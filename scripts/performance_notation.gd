@tool
class_name PerformanceNotation
extends RefCounted
## Prepared read-only notation on the existing unfolded quarter-beat timeline.
## Importing, transport, input and scoring remain owned by their current modules.
const Midi = preload("res://scripts/midi_chart.gd")
const Written = preload("res://scripts/score_notation.gd")
const PitchSpelling = preload("res://scripts/score_pitch_spelling.gd")

var bars: Array[Dictionary] = []
var marks: Array[Dictionary] = []
var spans: Array[Dictionary] = []
var ties: Array[Dictionary] = []
var maximum_tie_beats := 0.0
var slur_pairs := {}
var clef := "treble"
var mapping_complete := true
var source_available := false
var _notes: Array[Dictionary] = []
var _written: Array = []
var _sources: Array[int] = []
var _starts: Array[float] = []
var _info := {}
var _by_id := {}
var _by_position := {}
var _by_source := {}
var _occurrences := {}
var _written_notation := Written.new()


func configure(track: Dictionary) -> void:
	bars.clear(); marks.clear(); spans.clear()
	ties.clear(); slur_pairs.clear()
	maximum_tie_beats = 0.0
	_info.clear(); _by_id.clear(); _by_position.clear(); _by_source.clear(); _occurrences.clear()
	_sources.clear(); _starts.clear()
	_notes.assign(track.get("notes", []))
	clef = "bass" if int(track.get("program", -1)) in range(32, 40) else "treble"
	_written = track.get("score_bars", [])
	source_available = not _written.is_empty()
	var rhythm_staff := Written.is_rhythm_slash_score(_written)
	mapping_complete = true
	var fallback_track := track.duplicate()
	fallback_track["beats_per_bar"] = int(track.get("beats_per_bar", 4))
	var length := float(track.get("length_beats", 0))
	for note in _notes: length = maxf(length, float(note.beat) + float(note.get("duration_beats", 0)))
	fallback_track["length_beats"] = length
	var fallback: Array[Dictionary] = []
	if _written.is_empty():
		fallback = Midi.score_bars(fallback_track)
		_written = fallback
		for index in _written.size():
			_starts.append(float(_written[index].beat))
			_sources.append(index)
	elif not track.get("bar_starts", []).is_empty():
		_starts.assign(track.bar_starts)
		var complete_sources: Array = track.get("playback_bar_sources", [])
		for index in _starts.size():
			_sources.append(int(complete_sources[index]) if index < complete_sources.size() else -1)
		# Legacy caches only certify bars that contain a source-identified note.
		# Never guess the source of a silent repeat or jump from its neighbours.
		for note in _notes:
			var playback := int(note.get("playback_bar_index", -1))
			if playback >= 0 and playback < _sources.size() and _sources[playback] < 0:
				_sources[playback] = int(note.get("source_bar_index", -1))
		if _sources.any(func(source: int) -> bool: return source < 0 or source >= _written.size()):
			var meters: Array[Dictionary] = []
			for start in _starts:
				meters.append(_meter_at(track, start).merged({"beat": start}, true))
			fallback_track["meter_map"] = meters
			fallback = Midi.score_bars(fallback_track)
	else:
		# MIDI notation is already linear and explicitly carries each bar start.
		var linear := _written.all(func(bar: Dictionary) -> bool: return bar.has("beat"))
		if linear:
			for index in _written.size():
				_starts.append(float(_written[index].beat))
				_sources.append(index)
		else:
			mapping_complete = false
			fallback = Midi.score_bars(fallback_track)
			for bar in fallback:
				_starts.append(float(bar.beat))
				_sources.append(-1)
	_index_notes()
	var fallback_by_start := {}
	for bar in fallback: fallback_by_start[_tick(float(bar.beat))] = bar
	var open_ties := {}
	for playback in _starts.size():
		var source := _sources[playback]
		var reliable := source >= 0 and source < _written.size()
		var incoming := {}
		if playback > 0 and (not reliable or _sources[playback - 1] + 1 != source):
			if reliable: incoming = open_ties
			open_ties = {}
		if not reliable: mapping_complete = false
		var original: Dictionary = _written[source] if reliable else fallback_by_start.get(_tick(_starts[playback]), {})
		if original.is_empty(): continue
		var bar := original.duplicate(true)
		bar.merge({"beat": _starts[playback], "source_bar_index": source if reliable else -1,
			"playback_bar_index": playback, "playback_number": playback + 1,
			"source_fallback": not reliable, "clef": clef}, true)
		bar["written_length_beats"] = float(original.length_beats)
		bar["length_beats"] = (_starts[playback + 1] if playback + 1 < _starts.size() else length) - _starts[playback]
		var accidentals := {}
		var current_key := int(original.get("key_fifths", 0))
		for event: Dictionary in bar.get("events", []):
			var local := float(event.beat)
			var key := Written.key_at(original, local)
			if key != current_key: accidentals.clear()
			current_key = key
			var rhythm: Vector3i = Written.rhythm(event)
			event.merge({"local_beat": local, "beat": _starts[playback] + local,
				"written_beat": _starts[playback] + local, "rest": event.get("notes", []).is_empty(),
				"denominator": rhythm.x, "dots": rhythm.y, "tuplet": rhythm.z,
				"tuplet_normal": int(event.get("tuplet_denominator", 2 if rhythm.z == 3 else 0)),
				"key_fifths": key, "playback_bar_index": playback, "source_bar_index": source}, true)
			var heads: Array[Dictionary] = []
			for head: Dictionary in event.get("notes", []):
				var source_index := int(head.get("note_index", -1))
				var index := _mapped_index(source_index, playback) if reliable and source_available else source_index
				var info: Dictionary = _notes[index].duplicate() if index >= 0 and index < _notes.size() else {}
				info.merge(head, true)
				# Older rhythm parts omit the explicit middle-line mark on long strums.
				if rhythm_staff and head.get("written_notehead", "") == "diamond":
					info["written_staff_middle"] = true
				if index >= 0 and index < _notes.size(): info["midi"] = _notes[index].midi
				var spelling: Vector2i = _written_notation.spelling(info, key)
				var tie_key := Vector4i(int(event.get("staff", 0)), int(event.get("voice", 0)), int(info.get("string", 0)), int(info.midi))
				# Explicit MusicXML endpoints can change voice, or hold over
				# intervening notes on other strings during an arpeggio.
				var origin = info.get("tie_origin_id") if head.has("written_tie_from") else null
				var pending: Dictionary = open_ties.get(origin if origin != null else tie_key, {})
				if origin != null and local == 0.0 and incoming.has(origin):
					pending = incoming[origin]
				var joins := false
				if bool(head.get("tie_in", false)) and not pending.is_empty():
					if origin == null:
						joins = absf(float(pending.release_beat) - float(event.beat)) < 0.0001
					else:
						var previous: Dictionary = pending.head
						joins = previous.get("tie_destination_id") == info.get("source_note_id") \
							and previous.string == info.string and previous.midi == info.midi
						open_ties.erase(origin)
				if joins: spelling = Vector2i(int(pending.head.step), int(pending.head.alter))
				var accidental_key := Vector2i(int(event.get("staff", 0)), spelling.x)
				var expected := int(accidentals.get(accidental_key, PitchSpelling.key_alter(posmod(spelling.x, 7), key)))
				var written_pitch: bool = head.get("written_notehead", "") not in ["slash", "none", "x"] and not info.get("written_staff_middle", false)
				var show: bool = written_pitch and not head.get("tie_in", false) and info.get("pitch_required", true) \
					and (spelling.y != expected or head.get("written_accidental", false))
				if written_pitch and not head.get("tie_in", false): accidentals[accidental_key] = spelling.y
				info.merge({"step": spelling.x, "alter": spelling.y, "show_accidental": show,
					"denominator": rhythm.x, "dots": rhythm.y, "tuplet": rhythm.z, "tuplet_normal": event.tuplet_normal,
					"tie_in": bool(head.get("tie_in", false)),
					"tie_out": info.get("tie_destination_id") != null if head.has("written_tie_id") else bool(head.get("tie_out", false)),
					"voice": int(event.get("voice", 0)), "staff": int(event.get("staff", 0)), "key_fifths": key,
					"beat": float(_notes[index].beat) if index >= 0 and index < _notes.size() else float(event.beat),
					"written_beat": float(event.beat), "note_index": index, "source_note_index": source_index,
					"source_bar_index": source, "playback_bar_index": playback,
					"grace_type": int(event.get("grace_type", info.get("grace_type", 0))),
					"grace_before": int(event.get("grace_before", 0)), "clef": clef}, true)
				if joins:
					var from := float(pending.head.written_beat)
					var to := float(event.beat)
					if from < to:
						ties.append({"beat": from, "end_beat": to, "start": pending.head, "end": info})
						maximum_tie_beats = maxf(maximum_tie_beats, to - from)
				if info.tie_out:
					var key_out = head.get("written_tie_id", tie_key)
					open_ties[key_out] = {"head": info, "release_beat": float(event.beat) + float(event.duration_beats)}
				else: open_ties.erase(tie_key)
				heads.append(info)
				if index >= 0 and (not _info.has(index) or not info.tie_in): _info[index] = info
			event["notes"] = heads
		for change: Dictionary in bar.get("key_changes", []):
			change["local_beat"] = change.beat
			change["beat"] = _starts[playback] + float(change.beat)
		bars.append(bar)
	if source_available:
		var played := _expand_optional_rhythm(track)
		_expand_marks(played)
		_expand_spans(played)
	if not source_available:
		for tempo: Dictionary in track.get("tempo_map", [{"beat": 0.0, "bpm": track.get("bpm", 60)}]):
			if not marks.any(func(mark: Dictionary) -> bool: return mark.get("kind") == "tempo" and is_equal_approx(float(mark.beat), float(tempo.beat))):
				marks.append(tempo.merged({"kind": "tempo", "unit": 4, "dots": 0}, true))
	marks.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return float(a.beat) < float(b.beat))
	ties.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return float(a.beat) < float(b.beat))


func note_info(note: Dictionary) -> Dictionary:
	var index := -1
	if note.get("id") is String: index = int(_by_id.get(note.id, -1))
	if index < 0: index = int(_by_position.get(_position_key(note), -1))
	if index < 0 and note.has("source_note_id"):
		for candidate: int in _by_source.get(_source_key(note), []):
			var source := _notes[candidate]
			if float(source.beat) <= float(note.beat) and float(source.beat) + float(source.duration_beats) > float(note.beat):
				index = candidate
				break
	if _info.has(index): return _info[index]
	var key := 0
	for bar in bars:
		if float(bar.beat) > float(note.get("beat", 0)): break
		key = int(bar.get("key_fifths", 0))
	var spelling: Vector2i = _written_notation.spelling(note, key)
	# Feedback can retain only a pitch after its live target has left the
	# queue. A display fallback must not require the old target's duration.
	var fallback := note.merged({"duration_beats": maxf(.000001, float(note.get("duration_beats", 1.0)))}, true)
	var rhythm: Vector3i = Written.rhythm(fallback)
	return note.merged({"step": spelling.x, "alter": spelling.y, "show_accidental": spelling.y != PitchSpelling.key_alter(posmod(spelling.x, 7), key),
		"denominator": rhythm.x, "dots": rhythm.y, "tuplet": rhythm.z, "tuplet_normal": 2 if rhythm.z == 3 else 0,
		"tie_in": bool(note.get("tie_continuation", false)), "tie_out": note.get("tie_destination_id") != null,
		"voice": int(note.get("source_voice_index", 0)), "staff": int(note.get("staff_id", 0)), "key_fifths": key,
		"note_index": index, "source_fallback": true, "clef": clef}, true)


func pitch_step(midi: float, key_fifths := 0) -> float:
	var lower := floori(midi)
	var first: Vector2i = _written_notation.spelling({"midi": lower}, key_fifths)
	var second: Vector2i = _written_notation.spelling({"midi": lower + 1}, key_fifths)
	return lerpf(float(first.x), float(second.x), midi - lower)


func _index_notes() -> void:
	for index in _notes.size():
		var note := _notes[index]
		if note.get("id") is String: _by_id[note.id] = index
		_by_position[_position_key(note)] = index
		var source := _source_key(note)
		if not _by_source.has(source): _by_source[source] = []
		_by_source[source].append(index)
		var playback := int(note.get("playback_bar_index", -1))
		if playback >= 0:
			if not _occurrences.has(playback): _occurrences[playback] = {}
			_occurrences[playback][source] = index


func _mapped_index(source_index: int, playback: int) -> int:
	if source_index < 0 or source_index >= _notes.size(): return -1
	var source := _notes[source_index]
	if not source.has("playback_bar_index"): return source_index
	if int(source.get("playback_bar_index", -1)) == playback: return source_index
	return int(_occurrences.get(playback, {}).get(_source_key(source), -1))


static func _tick(beat: float) -> int:
	return roundi(beat * 960000.0)


static func _position_key(note: Dictionary) -> String:
	return "%d/%d/%d/%d/%d" % [_tick(float(note.get("beat", 0))), int(note.get("staff_id", note.get("staff", 0))),
		int(note.get("source_voice_index", note.get("voice", 0))), int(note.get("string", 0)), int(note.get("midi", -1))]


static func _source_key(note: Dictionary) -> String:
	var id := str(note.get("id", ""))
	var sub := id.get_slice("-sub-", 1) if id.contains("-sub-") else ""
	return "%s/%d/%d/%d/%s" % [str(note.get("source_note_id", "")), int(note.get("staff_id", note.get("staff", 0))),
		int(note.get("source_voice_index", note.get("voice", 0))), int(note.get("string", 0)), sub]


static func _meter_at(track: Dictionary, beat: float) -> Dictionary:
	var result := {"numerator": int(track.get("beats_per_bar", 4)), "denominator": 4}
	for meter: Dictionary in track.get("meter_map", []):
		if float(meter.beat) > beat: break
		result = meter
	return result


func _point(point: Dictionary, playback: int) -> Dictionary:
	var result := point.duplicate()
	result.merge({"bar": playback, "source_bar_index": _sources[playback], "playback_bar_index": playback,
		"local_beat": float(point.get("beat", 0)), "beat": _starts[playback] + float(point.get("beat", 0))}, true)
	if point.has("note_index"): result["note_index"] = _mapped_index(int(point.note_index), playback)
	return result


# A repeat above a fully written melody belongs to the optional rhythm.
# Expand that row before applying the playback route. Leave targets, other
# voices and the paper marks intact, including consecutive repeat signs.
func _expand_optional_rhythm(track: Dictionary) -> Dictionary:
	var repeats: Array[Vector2i] = []
	var directions: Array = track.get("score_marks", [])
	for mark: Dictionary in directions:
		if mark.get("paper_only", false) and mark.get("text", "") == "𝄍" and int(mark.bar) > 0:
			repeats.append(Vector2i(int(mark.bar), int(mark.get("staff", 0))))
	if repeats.is_empty(): return track
	repeats.sort()
	var rhythmic := {}
	for mark: Dictionary in directions:
		if not mark.get("optional_rhythm", false) and (mark.kind != "chord" or mark.has("frame")): continue
		var key := Vector2i(int(mark.bar), int(mark.get("staff", 0)))
		if not rhythmic.has(key): rhythmic[key] = []
		rhythmic[key].append(mark)
	var played := track.duplicate()
	played.score_marks = directions.duplicate()
	played.score_spans = track.get("score_spans", []).duplicate()
	for key in repeats:
		var prior: Array = rhythmic.get(key - Vector2i.RIGHT, [])
		if rhythmic.has(key) or not prior.any(func(m: Dictionary) -> bool: return m.get("optional_rhythm", false)): continue
		if not is_equal_approx(_written[key.x].length_beats, _written[key.x - 1].length_beats): continue
		rhythmic[key] = prior
		for mark: Dictionary in prior:
			played.score_marks.append(mark.merged({"bar": key.x}, true))
		var source := int(prior.front().bar)
		for span: Dictionary in track.get("score_spans", []):
			if span.kind not in ["rhythm_beam", "rhythm_tie"] or int(span.start.get("staff", 0)) != key.y: continue
			if int(span.start.bar) != source or int(span.end.bar) != source: continue
			var copy := span.duplicate(true)
			copy.start.bar = key.x
			copy.end.bar = key.x
			played.score_spans.append(copy)
	return played


func _expand_marks(track: Dictionary) -> void:
	var ratio := float(track.get("bpm", 60)) / maxf(.001, float(track.get("score_bpm", track.get("bpm", 60))))
	for mark: Dictionary in track.get("score_marks", []):
		if mark.get("paper_only", false): continue
		var source := int(mark.get("bar", -1))
		for playback in _sources.size():
			if _sources[playback] != source: continue
			var expanded := _point(mark, playback)
			if mark.get("kind", "") == "tempo": expanded["bpm"] = float(mark.bpm) * ratio
			marks.append(expanded)


func _expand_spans(track: Dictionary) -> void:
	for span: Dictionary in track.get("score_spans", []):
		var first := int(span.start.bar)
		var last := int(span.end.bar)
		var playback := 0
		while playback < _sources.size():
			var source := _sources[playback]
			if source < first or source > last or source < 0:
				playback += 1
				continue
			var end := playback
			while end + 1 < _sources.size() and _sources[end + 1] == _sources[end] + 1 and _sources[end + 1] <= last: end += 1
			var start_point: Dictionary = span.start if source == first else {"bar": source, "beat": 0.0}
			var end_source := _sources[end]
			var end_point: Dictionary = span.end if end_source == last else {"bar": end_source, "beat": _written[end_source].length_beats}
			var expanded := span.duplicate(true)
			expanded["start"] = _point(start_point, playback)
			expanded["end"] = _point(end_point, end)
			expanded.merge({"beat": expanded.start.beat, "end_beat": expanded.end.beat,
				"continued_before": source != first, "continued_after": end_source != last}, true)
			spans.append(expanded)
			if expanded.get("kind") == "slur":
				var a := int(expanded.start.get("note_index", -1))
				var b := int(expanded.end.get("note_index", -1))
				if a >= 0 and b >= 0: slur_pairs[Vector2i(a, b)] = true
			playback = end + 1
