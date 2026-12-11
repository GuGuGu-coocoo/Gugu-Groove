extends "res://scripts/score_editor_musicxml_rhythm.gd"
## Plan whole-bar changes in written order. Only measure numbers, the affected
## bars and inherited opening attributes are patched; sibling notation stays raw.

const Clipboard := preload("res://scripts/score_editor_musicxml_measure_clipboard.gd")
const TYPED_SPANS := ["wedge", "dashes", "bracket", "octave-shift", "pedal", "wavy-line",
	"principal-voice", "ending", "extend", "tremolo", "measure-repeat", "beat-repeat", "other-notation"]
const ADJACENT_LINKS := ["tie", "tied", "slide", "glissando", "hammer-on", "pull-off"]
var _active := {}
var _attributes := RegEx.create_from_string("""([^[:space:]=<>/]+)[[:space:]]*=[[:space:]]*(?:"([^"]*)"|'([^']*)')""")


func _begin(node: Dictionary, parent: String, parser: XMLParser) -> void:
	super(node, parent, parser)
	var name: String = node.name
	if name == "part" and parent == "score-partwise": _active.clear()
	if name == "measure" and parent == "part":
		_bar.merge({"start": node.start, "opening_end": _tag_end(node.start), "before_divisions": _divisions,
			"before_meter": _meter, "in_span": not _active.is_empty(), "carry": [], "right_end": {},
			"number_span": _number_span(node.start), "local_namespace": false,
			"non_controlling": parser.get_named_attribute_value_safe("non-controlling") == "yes"})
		for i in parser.get_attribute_count():
			if parser.get_attribute_name(i).get_slice(":", 0) == "xmlns": _bar.local_namespace = true
	if _bar.is_empty(): return
	if name in TYPED_SPANS or (name == "beam" and parent == "note"):
		var number := parser.get_named_attribute_value_safe("number")
		node.span_key = "%s/%s" % [name, number if not number.is_empty() else "1"]
		if name != "beam": _mark_span(node.span_key, parser.get_named_attribute_value_safe("type"))
	if name == "barline" and parent == "measure":
		node.right_side = parser.get_named_attribute_value_safe("location") in ["", "right"]
	if name in ["repeat", "ending", "segno", "coda", "measure-repeat", "multiple-rest", "beat-repeat"]:
		_bar.route = true
	if name == "sound":
		for i in parser.get_attribute_count():
			if parser.get_attribute_name(i) != "tempo": _bar.sound_state = true
	if parent == "measure" and name == "attributes" and (not _bar.notes.is_empty() or float(_bar.position) > EPSILON or not _bar.cursor_safe):
		_bar.late_attributes = true


func _mark_span(key: String, kind: String) -> void:
	if kind in ["start", "begin", "crescendo", "diminuendo", "up", "down", "sostenuto", "resume"]:
		_active[key] = int(_active.get(key, 0)) + 1
	elif kind in ["stop", "end", "discontinue"]:
		if int(_active.get(key, 1)) <= 1: _active.erase(key)
		else: _active[key] -= 1


func _end(node: Dictionary, parent: String, close: int, empty: bool) -> void:
	if not _bar.is_empty():
		if node.name == "beam" and node.has("span_key"): _mark_span(node.span_key, str(node.text).strip_edges())
		if node.name == "multiple-rest": _bar.multirest = int(str(node.text).strip_edges())
		if parent == "measure" and node.name == "attributes":
			_bar.carry.append(Vector2i(node.start, close if empty else _tag_end(close)))
		if parent == "measure" and node.name == "barline" and node.get("right_side", false):
			_bar.right_end = {"start": node.start, "end": close if empty else _tag_end(close)}
		if parent == "part" and node.name == "measure":
			_bar.end = close if empty else _tag_end(close)
			_bar.out_span = not _active.is_empty()
	super(node, parent, close, empty)


func _number_span(start: int) -> Vector2i:
	var opening := _xml.slice(start, _tag_end(start)).get_string_from_utf8()
	for match_: RegExMatch in _attributes.search_all(opening):
		if match_.get_string(1) != "number": continue
		var group := 2 if match_.get_start(2) >= 0 else 3
		var number := match_.get_string(group)
		if not number.is_valid_int() or str(int(number)) != number: break
		var offset := start + opening.left(match_.get_start(group)).to_utf8_buffer().size()
		return Vector2i(offset, offset + number.length())
	return Vector2i(-1, -1)


func plan(index: int, insert: bool, tempos: Dictionary, tempo_fields: Array) -> Dictionary:
	scan()
	var parts := measure_headers()
	if parts.is_empty(): return {}
	var reference: Array = parts.values()[0]
	if index not in range(reference.size()) or (not insert and reference.size() <= 1): return {}
	var result := {"patches": [], "removed": {}, "onsets": {}, "changed_links": {}, "shift": 0.0}
	for bars: Array in parts.values():
		if bars.size() != reference.size(): return {}
		var target: Dictionary = bars[index]
		if target.implicit or target.non_controlling or target.local_namespace or target.in_span or not target.cursor_safe: return {}
		for i in index:
			if i + int(bars[i].get("multirest", 0)) > index: return {}
		if not is_equal_approx(float(target.begin), float(reference[index].begin)): return {}
		if not _edit_note_links(result, bars, index, insert): return {}
		if not insert:
			if target.out_span or target.get("route", false) or target.get("sound_state", false) or target.get("late_attributes", false): return {}
			if not Clipboard._cut_ids_are_unreferenced(_xml, [target]): return {}
			for note: Dictionary in target.notes: result.removed[note.start] = true
		var width := float(target.measure_width) if index == 0 else float(target.before_meter)
		if insert and not is_equal_approx(width, float(reference[index].measure_width if index == 0 else reference[index].before_meter)): return {}
		if not insert and not is_equal_approx(float(target.end_beat), float(reference[index].end_beat)): return {}
		if not _edit_part(result.patches, bars, index, insert, width, tempos, tempo_fields): return {}
		result.shift = width if insert else float(target.begin) - float(target.end_beat)
		# Record positions of the surviving notes shifted by this edit. Later
		# insertion/deletion at a different location can restore the duration
		# without restoring those notes to their original beats.
		for following in range(index if insert else index + 1, bars.size()):
			var moved_bar: Dictionary = bars[following]
			var onset := float(moved_bar.begin)
			for note: Dictionary in moved_bar.notes:
				if not note.chord: onset = float(moved_bar.begin) + float(note.position) / float(note.divisions)
				if note.get("pitched", false): result.onsets[note.start] = onset
		var base_number: int = int(target.number)
		for i in range(index, bars.size()):
			var current: Dictionary = bars[i]
			if current.number_span.x < 0 or int(current.number) != base_number + i - index or current.number != reference[i].number: return {}
			if not insert and i == index: continue
			result.patches.append(_patch(current.number_span.x, current.number_span.y, str(int(current.number) + (1 if insert else -1))))
	return result


func _edit_note_links(result: Dictionary, bars: Array, measure: int, insert: bool) -> bool:
	var score_bars: Array[Dictionary] = []
	score_bars.assign(bars)
	var links := Clipboard.written_links(_xml, score_bars)
	if links.is_empty(): return false
	for group: Dictionary in links.groups:
		var marks: Array = group.marks
		var origin: Dictionary = marks[0]
		var target: Dictionary = marks[-1]
		var past := int(origin.bar) < measure
		if not group.closed:
			# Earlier unmatched starts or an endpoint being deleted can
			# still refer into the edit. Leave such ambiguous sources alone.
			if past and (target.bar >= measure or target.kind != "stop"): return false
			if not insert and marks.any(func(mark: Dictionary) -> bool: return mark.bar == measure): return false
			continue
		if insert:
			if not past or target.bar < measure: continue
			if origin.name == "slur": continue
			# A whole-bar rest separates the original pair. Keep both
			# notes, and remove only the link that used to join them.
			if origin.name not in ADJACENT_LINKS or marks.size() != 2 or origin.bar != measure - 1 or target.bar != measure:
				return false
			for mark: Dictionary in marks:
				if not _detach_note_link(result, mark): return false
			continue
		var removed := marks.filter(func(mark: Dictionary) -> bool: return mark.bar == measure)
		if removed.size() == marks.size(): continue
		if removed.is_empty():
			if past and target.bar > measure and origin.name != "slur": return false
			continue
		if origin.name != "slur" and origin.name not in ADJACENT_LINKS: return false
		if marks.size() != 2: return false
		for mark: Dictionary in marks:
			if mark.bar != measure and not _detach_note_link(result, mark): return false
	return true


func _detach_note_link(result: Dictionary, mark: Dictionary) -> bool:
	if mark.identified: return false
	result.patches.append(_patch(mark.span.x, mark.span.y, ""))
	if mark.name != "slur": result.changed_links[mark.note_start] = true
	return true


func _edit_part(patches: Array, bars: Array, index: int, insert: bool, width: float, tempos: Dictionary, tempo_fields: Array) -> bool:
	var bar: Dictionary = bars[index]
	var prefix: String = bar.prefix
	var local_tempos := {}
	for field: Dictionary in tempo_fields:
		if field.from >= bar.start and field.from < bar.end and field.has("position"):
			local_tempos[field.position] = true
	if insert:
		var header := ""
		var divisions := int(bar.before_divisions)
		if index == 0:
			if bar.get("late_attributes", false): return false
			divisions = bar.divisions
			for span: Vector2i in bar.carry:
				header += _raw(span)
				patches.append(_patch(span.x, span.y, ""))
			# Keep the authored visible marking on its original note/bar.
			if local_tempos.has(Vector2i.ZERO) and tempos.has(Vector2i.ZERO): header += '<%ssound tempo="%s"/>' % [prefix, tempos[Vector2i.ZERO]]
		var units := _whole_units(width * divisions)
		if units <= 0: return false
		var rest := '<%srest measure="yes"/>' % prefix + _element(prefix, "duration", str(units)) + _element(prefix, "voice", "1")
		var blank := '<%smeasure number="%s">%s%s</%smeasure>\n' % [prefix, bar.number, header, _element(prefix, "note", rest), prefix]
		patches.append(_patch(bar.start, bar.start, blank))
		return true
	var last := index + 1 == bars.size()
	if not last:
		var next: Dictionary = bars[index + 1]
		if next.empty or next.local_namespace or next.prefix != prefix: return false
		var carry := ""
		for span: Vector2i in bar.carry: carry += _raw(span)
		if not tempos.has(Vector2i(index + 1, 0)):
			var last_tick := -1
			var bpm := 0.0
			for point: Vector2i in tempos:
				if point.x == index and point.y > last_tick:
					last_tick = point.y
					bpm = float(tempos[point])
			if last_tick >= 0 and local_tempos.has(Vector2i(index, last_tick)): carry += '<%ssound tempo="%s"/>' % [prefix, bpm]
		if not carry.is_empty(): patches.append(_patch(next.opening_end, next.opening_end, carry))
	elif not bar.right_end.is_empty():
		var previous: Dictionary = bars[index - 1]
		if previous.empty or previous.local_namespace or previous.prefix != prefix or not previous.right_end.is_empty(): return false
		patches.append(_patch(previous.closing, previous.closing, _raw(Vector2i(bar.right_end.start, bar.right_end.end))))
	patches.append(_patch(bar.start, bar.end, ""))
	return true


func _raw(span: Vector2i) -> String:
	return _xml.slice(span.x, span.y).get_string_from_utf8()


static func shift_occurrences(metadata: Dictionary, bar: int, insert: bool) -> Dictionary:
	var result := metadata.duplicate(true)
	for positions: Variant in result.get("notation_occurrences", {}).values():
		if not positions is Dictionary: continue
		var shifted := {}
		for key: String in positions:
			var address: Variant = JSON.parse_string(key)
			if not address is Array or address.size() != 8 or not (address[0] is float or address[0] is int) or int(address[0]) < bar:
				shifted[key] = positions[key]
				continue
			if not insert and int(address[0]) == bar: continue
			# JSON parsing turns integers into floats. Use the same field types
			# and serialization as ChartLibrary.notation_key for the new location.
			for field: int in [0, 1, 2, 3, 6]: address[field] = int(address[field])
			address[0] += 1 if insert else -1
			shifted[JSON.stringify(address)] = positions[key]
		positions.clear()
		positions.merge(shifted)
	return result
