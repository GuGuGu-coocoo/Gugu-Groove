extends "res://scripts/score_editor_musicxml_part.gd"
## Writes an independent, audible rhythm-guitar part while keeping its lead sheet intact.

const EditorXml := preload("res://scripts/score_editor_musicxml.gd")
const Heads := preload("res://scripts/score_editor_rhythm_heads.gd")
const Grips := preload("res://scripts/chord_fingerings.gd")
const Symbols := preload("res://scripts/score_editor_chord_symbol.gd")
const NO_HARMONY := "editor.track.no_harmony"
const UNSUPPORTED_GRIP := "editor.track.unsupported_voicing"
const TIMELINE_ERROR := "editor.track.timeline_unsupported"

var use_marks := true
var template_id := ""
var failure := ""
var _harmony := {}
var _direction := {}
var _degree := {}
var _frame_note := {}
var _current := {}
var _seen_harmony := false
var _templates: Array[Dictionary] = []
var _measure_index := 0
var _pending_brackets := {}
var _valid_ties := {}
var _ties_to_check := {}
var _slash_style := {}
var _template_has_chords := false
var _cached_frets := {}
var _has_written_ties := false

static var _offset_tag := RegEx.create_from_string("(?s)<offset(?:\\s[^>]*)?>.*?</offset>")
static var _id_attr := RegEx.create_from_string("\\s+id\\s*=\\s*(?:\"[^\"]*\"|'[^']*')")
static var _sound_tag := RegEx.create_from_string("(?s)<sound\\b[^>]*(?:/>|>.*?</sound>)")
static var _instrument_tag := RegEx.create_from_string("<instrument\\b[^>]*/>")
static var _duration_tag := RegEx.create_from_string("<duration>\\s*\\d+\\s*</duration>")
static var _head_fields := RegEx.create_from_string("(?s)<(?:stem|notehead)(?:\\s[^>]*)?>[^<]*</(?:stem|notehead)>")
static var _after_head := RegEx.create_from_string("<(?:staff|beam|notations|lyric|play|listen)\\b|</note>")


static func add_to_document(document: Dictionary, part_name: String, source_part: String,
		use_written: bool, reference_part := "") -> Dictionary:
	if str(document.get("path", "")).get_extension().to_lower() not in ["xml", "musicxml", "mxl"]:
		return EditorXml._failure(EditorXml.UNSUPPORTED)
	var written := EditorXml._working_xml(document)
	if not written.ok: return written
	var planner = load("res://scripts/score_editor_generated_accompaniment.gd").new(written.xml, source_part)
	planner.reserve_saved_ids(document._original_parts)
	planner.use_marks = use_written
	planner.template_id = reference_part if use_written else ""
	var plan: Dictionary = planner.plan(part_name)
	if plan.is_empty() or not planner.failure.is_empty():
		return EditorXml._failure(planner.failure if not planner.failure.is_empty() else TIMELINE_ERROR)
	if not planner.template_id.is_empty() and planner._measure_index != planner._templates.size(): return EditorXml._failure(TIMELINE_ERROR)
	if not planner._seen_harmony: return EditorXml._failure(NO_HARMONY)
	var xml := EditorXml._patched_xml(written.xml, plan.patches)
	var parsed := EditorXml._parse_score(xml)
	if not parsed.get("ok", false) or parsed.parts.size() != document.parts.size() + 1:
		return EditorXml._failure(TIMELINE_ERROR)
	if parsed.notes.size() <= document.notes.size(): return EditorXml._failure(NO_HARMONY)
	var changes := EditorXml._revision_changes(document)
	document["_revision_bindings"] = EditorXml._revision_bindings(document)
	for i in range(document.notes.size(), parsed.notes.size()): document._revision_inserts[i] = true
	EditorXml._accept_working_xml(document, xml, parsed, changes)
	var added: Dictionary = document.get("_new_guitar_parts", {}).duplicate()
	added[plan.id] = part_name.strip_edges()
	document["_new_guitar_parts"] = added
	return {"ok": true, "part_id": plan.id}


## A bracket by itself can also denote a phrase. In a rhythm cue lane it denotes
## a tie only when it links neighboring attacks of the same written harmony.
func scan() -> void:
	super()
	if not use_marks or (_ties_to_check.is_empty() and not _has_written_ties): return
	var sequence: Array[int] = []
	var sounding := {}
	var chord := {}
	var previous_tie := -1
	var previous_end := -1
	var bar_index := 0
	for bar: Dictionary in _measures:
		if bar.part != _reference: continue
		var pattern: Dictionary = _templates[bar_index] if bar_index < _templates.size() else bar
		bar_index += 1
		var cues: Dictionary = pattern.cues.duplicate()
		if cues.is_empty() and (pattern.slashes.is_empty() or pattern.slashes.stems):
			var first_voice := ""
			for note: Dictionary in pattern.notes:
				if note.chord or int(note.get("duration", 0)) <= 0: continue
				var voice := str(note.get("voice", "1"))
				if first_voice.is_empty(): first_voice = voice
				if voice != first_voice: continue
				var beat := float(note.position) / float(note.divisions)
				var at := roundi((float(bar.begin) + beat) * 960.0)
				if note.get("tie_stop", false) and previous_tie >= 0 and at == previous_end:
					_ties_to_check[previous_tie] = at
				previous_tie = at if note.get("tie_start", false) else -1
				previous_end = at + roundi(float(note.duration) / float(note.divisions) * 960.0)
				cues[beat] = {"shape": "rest" if note.rest else "auto"}
		var beats: Array = cues.keys()
		for beat: float in bar.symbols:
			if not beats.has(beat): beats.append(beat)
		beats.sort()
		for beat: float in beats:
			if bar.symbols.has(beat): chord = bar.symbols[beat]
			var tick := roundi((float(bar.begin) + beat) * 960.0)
			sequence.append(tick)
			if cues.has(beat) and cues[beat].shape != "rest":
				sounding[tick] = chord
	for start: int in _ties_to_check:
		var end := int(_ties_to_check[start])
		var index := sequence.bsearch(start)
		if index + 1 >= sequence.size() or sequence[index] != start or sequence[index + 1] != end: continue
		if not sounding.has(start) or not sounding.has(end) or not _same_harmony(sounding[start], sounding[end]): continue
		if not _valid_ties.has(start): _valid_ties[start] = []
		if not _valid_ties.has(end): _valid_ties[end] = []
		_valid_ties[start].append("start")
		_valid_ties[end].push_front("stop")


func _begin(node: Dictionary, parent: String, parser: XMLParser) -> void:
	super(node, parent, parser)
	if _bar.is_empty() or _part not in [_reference, template_id]: return
	var tag := str(node.name)
	if tag == "measure" and parent == "part":
		_bar.symbols = {}
		_bar.cues = {}
		_bar.text_directions = []
		_bar.slashes = _slash_style.get(_part, {})
	elif tag == "slash" and parent == "measure-style":
		if not is_zero_approx(float(_bar.position)): _bar.ambiguous = true
		if parser.get_named_attribute_value_safe("type") == "start":
			_bar.slashes = {"stems": parser.get_named_attribute_value_safe("use-stems") == "yes"}
			_slash_style[_part] = _bar.slashes
		elif parser.get_named_attribute_value_safe("type") == "stop": _slash_style.erase(_part)
	elif tag == "chord" and parent == "note" and _part == template_id:
		_template_has_chords = true
	elif tag == "note" and parent == "measure":
		_note.rhythm_head = ""
	elif tag == "tie" and parent == "note":
		_note["tie_" + parser.get_named_attribute_value_safe("type")] = true
		_has_written_ties = true
	elif tag == "harmony" and parent == "measure":
		_harmony = {"at": _bar.position, "frame": {}, "degrees": [], "offset": 0.0}
	elif tag == "degree" and not _harmony.is_empty(): _degree = {}
	elif tag == "frame-note" and not _harmony.is_empty(): _frame_note = {}
	elif tag == "direction" and parent == "measure":
		_direction = {"at": _bar.position, "offset": 0.0}
	elif tag == "other-direction" and not _direction.is_empty():
		var glyph := parser.get_named_attribute_value_safe("smufl")
		if glyph.begins_with("noteheadSlash"): _direction.shape = "slash"
		elif glyph.begins_with("noteheadDiamond"): _direction.shape = "diamond"
		elif glyph.begins_with("rest"): _direction.shape = "rest"
	elif tag == "bracket" and not _direction.is_empty() and parser.get_named_attribute_value_safe("line-end") == "none":
		_direction.bracket = parser.get_named_attribute_value_safe("type")
		_direction.number = parser.get_named_attribute_value_safe("number")


func _end(node: Dictionary, parent: String, close: int, empty: bool) -> void:
	if not _bar.is_empty() and _part in [_reference, template_id]:
		var tag := str(node.name)
		var value := str(node.text).strip_edges()
		if tag == "notehead" and parent == "note": _note.rhythm_head = value
		elif tag == "stem" and parent == "note": _note.written_stem = value
		if not _harmony.is_empty():
			if tag in ["root-step", "root-alter", "bass-step", "bass-alter", "kind"]: _harmony[tag] = value
			elif parent == "degree": _degree[tag] = value
			elif tag == "degree": _harmony.degrees.append(_degree)
			elif parent == "frame-note": _frame_note[tag] = value
			elif tag == "frame-note" and _frame_note.has("string") and _frame_note.has("fret"):
				_harmony.frame[int(_frame_note.string)] = int(_frame_note.fret)
			elif tag == "offset" and parent == "harmony": _harmony.offset = float(value) / _divisions
			elif tag == "harmony" and parent == "measure":
				# The event is emitted at its real onset, so its original relative offset is removed.
				var symbol := _unqualified(node.start, close if empty else _tag_end(close), node.prefix)
				_harmony.xml = _offset_tag.sub(symbol, "", true)
				_bar.symbols[float(_harmony.at) + float(_harmony.offset)] = _harmony
				if _part == _reference: _seen_harmony = true
				_harmony = {}
		elif not _direction.is_empty():
			if tag == "offset" and parent == "direction": _direction.offset = float(value) / _divisions
			elif tag == "other-direction" and value.contains("stem-up"): _direction.stem = "up"
			elif parent == "direction-type" and tag in ["words", "metronome", "dynamics", "rehearsal", "coda", "segno", "wedge", "dashes"]:
				_direction.printed = true
			elif tag == "direction" and parent == "measure":
				var beat := float(_direction.at) + float(_direction.offset)
				if _direction.has("shape"): _bar.cues[beat] = _direction
				if _direction.has("bracket") and _part == _reference: _record_bracket(_direction, beat)
				if _direction.get("printed", false) and not _direction.has("shape"):
					var original := _unqualified(node.start, close if empty else _tag_end(close), node.prefix)
					_bar.text_directions.append({"beat": beat, "xml": original})
				_direction = {}
		if tag == "measure" and parent == "part":
			_bar.beat_step = _beam_group
			if _part == template_id: _templates.append(_bar)
	super(node, parent, close, empty)


func _record_bracket(mark: Dictionary, beat: float) -> void:
	var tick := roundi((float(_bar.begin) + beat) * 960.0)
	if mark.bracket == "start":
		_pending_brackets[mark.number] = tick
	elif mark.bracket == "stop" and _pending_brackets.has(mark.number):
		var start := int(_pending_brackets[mark.number])
		if start < tick: _ties_to_check[start] = tick
		_pending_brackets.erase(mark.number)


func _unqualified(start: int, end: int, prefix: String) -> String:
	var value := _xml.slice(start, end).get_string_from_utf8()
	if not prefix.is_empty(): value = value.replace("<" + prefix, "<").replace("</" + prefix, "</")
	# New elements have their own identity. Instrument IDs belong to the source part.
	value = _id_attr.sub(value, "", true)
	return value


func _measure_content(bar: Dictionary, divisions: int, duration: int) -> String:
	var index := _measure_index
	_measure_index += 1
	var pattern := bar
	if not template_id.is_empty():
		if index >= _templates.size(): return ""
		pattern = _templates[index]
		if not is_equal_approx(bar.begin, pattern.begin) or not is_equal_approx(bar.end_beat, pattern.end_beat): return ""
		if _template_has_chords and not pattern.symbols.is_empty() and not bar.symbols.is_empty():
			for beat: float in pattern.symbols:
				if not bar.symbols.has(beat) or not _same_harmony(bar.symbols[beat], pattern.symbols[beat]): return ""
		if _template_has_chords: return _template_measure(bar, pattern, divisions, duration)
	var events := {}
	var slash_style: Dictionary = pattern.slashes
	if use_marks and not pattern.cues.is_empty():
		for beat: float in pattern.cues: events[roundi(beat * divisions)] = pattern.cues[beat]
	elif use_marks and (slash_style.is_empty() or slash_style.stems):
		var first_voice := ""
		for note: Dictionary in pattern.notes:
			if note.chord or int(note.get("duration", 0)) <= 0: continue
			var voice := str(note.get("voice", "1"))
			if first_voice.is_empty(): first_voice = voice
			if voice != first_voice: continue
			var tick := roundi(float(note.position) * divisions / float(note.divisions))
			var head := str(note.get("rhythm_head", ""))
			if head not in ["diamond", "slash"]: head = "auto"
			var event := {"shape": "rest" if note.rest else head}
			if not slash_style.is_empty() or str(note.get("written_stem", "")) == "up": event.stem = "up"
			events[tick] = event
			var end := tick + roundi(float(note.duration) * divisions / float(note.divisions))
			if end < duration: events[end] = {"shape": "rest"}
	else:
		var step := maxi(1, roundi(float(pattern.beat_step) * divisions))
		for tick in range(0, duration, step): events[tick] = {"shape": "slash"}
	var harmonies := {}
	for beat: float in bar.symbols:
		var at := roundi(beat * divisions)
		if at < 0 or at >= duration: return ""
		harmonies[at] = bar.symbols[beat]
		if not events.has(at): events[at] = {}
	if not events.has(0): events[0] = {"shape": "rest"}
	var ticks := events.keys()
	ticks.sort()
	var body := _printed_directions(pattern, divisions)
	var style := "rest"
	for i in ticks.size():
		var tick: int = ticks[i]
		var units := int(ticks[i + 1]) - tick if i + 1 < ticks.size() else duration - tick
		if units <= 0: return ""
		if harmonies.has(tick):
			_current = harmonies[tick]
			body += str(_current.xml)
		var event: Dictionary = events[tick]
		style = str(event.get("shape", style))
		var length := float(units) / divisions
		var type_xml := _type("", length) if TYPES.has(length) else ""
		var rhythm := "<duration>%d</duration><voice>1</voice>%s" % [units, type_xml]
		if style == "rest" or _current.is_empty() or _current.get("kind") == "none":
			body += "<note><rest/>%s</note>" % rhythm
			continue
		var grip := _frets(_current)
		if grip.is_empty():
			failure = UNSUPPORTED_GRIP
			return ""
		var head := ("diamond" if length >= 2.0 else "slash") if style == "auto" else style
		var ties: Array = _valid_ties.get(roundi((float(bar.begin) + float(tick) / divisions) * 960.0), []) if use_marks else []
		var style_key := "slash_stem" if head == "slash" and event.get("stem", "") == "up" else head
		body += _voiced_notes(grip, int(bar.key_fifths), rhythm, style_key, length, ties)
	return body


func _printed_directions(bar: Dictionary, divisions: int) -> String:
	var result := ""
	for item: Dictionary in bar.text_directions:
		# Place each printed instruction before the notes at its absolute offset.
		# Transport controls already exist on the original part.
		var xml := _sound_tag.sub(item.xml, "", true)
		xml = _offset_tag.sub(xml, "", true)
		var tick := roundi(float(item.beat) * divisions)
		var after_types := xml.rfind("</direction-type>") + "</direction-type>".length()
		if tick != 0: xml = xml.insert(after_types, '<offset sound="no">%d</offset>' % tick)
		result += xml
	return result


static func _same_harmony(a: Dictionary, b: Dictionary) -> bool:
	for field in ["root-step", "root-alter", "kind", "bass-step", "bass-alter", "degrees", "frame"]:
		if a.get(field) != b.get(field): return false
	return true


## An explicitly chosen, already-written guitar part supplies the original inversions,
## fingering, rhythm and ties. Check the common bar grid and chord changes first.
func _template_measure(bar: Dictionary, other: Dictionary, divisions: int, duration: int) -> String:
	if bar.symbols.size() != other.symbols.size() and not other.symbols.is_empty(): return ""
	var body := _printed_directions(other, divisions)
	var retain_head := false
	var cursor := 0
	var pending: Dictionary = bar.symbols.duplicate()
	for note: Dictionary in other.notes:
		if int(note.get("duration", 0)) <= 0: return ""
		var tick := roundi(float(note.position) * divisions / float(note.divisions))
		var units := roundi(float(note.duration) * divisions / float(note.divisions))
		if not note.chord:
			if tick != cursor: return ""
			retain_head = note.rhythm_head in ["slash", "diamond"]
			var beat := float(tick) / divisions
			if pending.has(beat):
				body += str(pending[beat].xml)
				pending.erase(beat)
			cursor += units
		var original := _unqualified(note.start, note.end, note.prefix)
		original = _instrument_tag.sub(original, "", true)
		if not note.rest:
			if int(note.transpose) != -12: return ""
			for line: int in note.tuning:
				if line not in range(1, 7) or int(note.tuning[line]) != STANDARD_TUNING[line - 1]: return ""
			if not retain_head:
				original = _head_fields.sub(original, "", true)
				var length := float(units) / divisions
				var style := "diamond" if length >= 2.0 else ("slash_stem" if other.slashes.get("stems", false) else "slash")
				var mark := Heads.notation(style, not note.chord, length)
				if mark.get("written_staff_middle", false) and "default-y=" not in original.get_slice(">", 0):
					original = original.insert(original.find(">"), ' default-y="-20"')
				var insert_before := _after_head.search(original)
				original = original.insert(insert_before.get_start(), Heads.xml_fields(mark))
		body += _duration_tag.sub(original, "<duration>%d</duration>" % units)
	if cursor != duration or not pending.is_empty(): return ""
	return body


func _frets(symbol: Dictionary) -> PackedInt32Array:
	var frame: Dictionary = symbol.frame
	if not frame.is_empty():
		var explicit := PackedInt32Array([-1, -1, -1, -1, -1, -1])
		for string: int in frame:
			if string not in range(1, 7): return PackedInt32Array()
			explicit[6 - string] = int(frame[string])
		return explicit
	if not NATURAL_PITCH.has(symbol.get("root-step", "")): return PackedInt32Array()
	var root := posmod(int(NATURAL_PITCH[symbol["root-step"]]) + int(symbol.get("root-alter", 0)), 12)
	var kind := str(symbol.get("kind", ""))
	var quality: Variant = Symbols.KINDS.find_key(kind)
	if kind == "half-diminished": quality = "m7♭5"
	var degrees: Array = symbol.degrees
	if not degrees.is_empty():
		if kind == "suspended-fourth" and degrees.size() == 1 and degrees[0] == {"degree-value":"7", "degree-alter":"-1", "degree-type":"add"}:
			quality = "7sus4"
		else: return PackedInt32Array()
	var bass := -1
	if symbol.has("bass-step"):
		bass = posmod(int(NATURAL_PITCH[symbol["bass-step"]]) + int(symbol.get("bass-alter", 0)), 12)
	var key := "%d/%s/%d" % [root, str(quality), bass]
	if _cached_frets.has(key): return _cached_frets[key]
	var candidates: Array[Dictionary] = []
	if quality != null and Grips.MOVABLE.has(quality): candidates = Grips.voicings(root, quality)
	elif quality in ["7sus4", "13", "5"]:
		var pattern: String = {"7sus4":"020200", "13":"0x0122", "5":"022xxx"}[quality]
		var frets := PackedInt32Array()
		for ch in pattern: frets.append(-1 if ch == "x" else int(ch) + posmod(root - 4, 12))
		candidates.append({"frets": frets})
	for candidate in candidates:
		var lowest := 128
		for i in 6:
			if candidate.frets[i] >= 0: lowest = mini(lowest, STANDARD_TUNING[i] + int(candidate.frets[i]))
		if bass < 0 or lowest % 12 == bass:
			_cached_frets[key] = candidate.frets
			return candidate.frets
	return PackedInt32Array()


func _voiced_notes(frets: PackedInt32Array, fifths: int, rhythm: String, style: String, length: float, ties: Array) -> String:
	var notes := ""
	for i in frets.size():
		var fret := frets[i]
		if fret < 0: continue
		var pitch := EditorXml._spelling(STANDARD_TUNING[i] + fret + 12, fifths)
		var alter := "<alter>%d</alter>" % pitch.alter if int(pitch.alter) != 0 else ""
		var pitch_xml := "<pitch><step>%s</step>%s<octave>%d</octave></pitch>" % [pitch.step, alter, pitch.octave]
		var first := notes.is_empty()
		var rhythm_xml := rhythm
		var tied := ""
		var playback_ties := ""
		for tie: String in ties:
			playback_ties += '<tie type="%s"/>' % tie
			tied += '<tied type="%s"/>' % tie
		if not playback_ties.is_empty(): rhythm_xml = rhythm_xml.replace("</duration>", "</duration>" + playback_ties)
		var mark := Heads.notation(style, first, length)
		var vertical := ' default-y="-20"' if mark.get("written_staff_middle", false) else ""
		notes += "<note%s>%s%s%s%s<notations>%s<technical><string>%d</string><fret>%d</fret></technical></notations></note>" % [
			vertical, "" if first else "<chord/>", pitch_xml, rhythm_xml, Heads.xml_fields(mark), tied, 6 - i, fret]
	return notes
