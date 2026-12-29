extends RefCounted
## Whole-measure copies retain written events, multi-voice cursor movement and notation.

const Rhythm := preload("res://scripts/score_editor_musicxml_rhythm.gd")
const LINK_NAMES := ["tie", "tied", "slur", "tuplet", "glissando", "slide", "hammer-on", "pull-off"]
const WRAPPER := "gg-clipboard"
const BAR := "gg-bar"
const STEPS := {"C": 0, "D": 2, "E": 4, "F": 5, "G": 7, "A": 9, "B": 11}


static func capture(xml: PackedByteArray, part: String, first: int, last: int, move := false) -> Array[Dictionary]:
	var bars := _bars(xml, part)
	var result: Array[Dictionary] = []
	if first < 0 or last < first or last >= bars.size(): return result
	for i in range(first, last + 1):
		var bar := bars[i]
		if not bar.clipboard_supported: return []
		var body := xml.slice(bar.clipboard_from, bar.clipboard_to).get_string_from_utf8()
		var notes: int = bar.notes.filter(func(note: Dictionary) -> bool: return note.get("pitched", false)).size()
		result.append({"body": body, "signature": bar.clipboard_signature, "notes": notes})
	var scan := _notation(result, true)
	if scan.is_empty(): return []
	var trimmed := {}
	for index in result.size():
		var bar := bars[first + index]
		var origin := int(bar.clipboard_from)
		for anchor: Dictionary in bar.get("clipboard_anchors", []):
			if not trimmed.has(index): trimmed[index] = []
			trimmed[index].append({"from": anchor.from - origin, "to": anchor.to - origin, "text": ""})
	for removal: Dictionary in scan.identifiers.values():
		if not trimmed.has(removal.bar): trimmed[removal.bar] = []
		trimmed[removal.bar].append({"from": removal.span.x, "to": removal.span.y, "text": "", "identifier": true})
	for group: Dictionary in scan.groups:
		if group.closed: continue
		if group.get("ambiguous", false): return []
		if group.marks[0].name == "tuplet":
			if scan.tuplet_notes.is_empty(): return []
			continue
		for mark: Dictionary in group.marks:
			if not trimmed.has(mark.bar): trimmed[mark.bar] = []
			trimmed[mark.bar].append({"from": mark.span.x, "to": mark.span.y, "text": ""})
	if not scan.tuplet_notes.is_empty():
		var source := written_links(xml, bars)
		var edits: Variant = _split_tuplets(xml, source, first, last + 1, false)
		if edits == null: return []
		for edit: Dictionary in edits:
			var index: int = edit.bar - first
			var origin := int(bars[edit.bar].clipboard_from)
			if not trimmed.has(index): trimmed[index] = []
			trimmed[index].append({"from": edit.from - origin, "to": edit.to - origin, "text": edit.text})
	for index: int in trimmed:
		var body := str(result[index].body)
		var patches: Array = trimmed[index]
		if move and not scan.identifiers.is_empty():
			result[index]["move_body"] = _replace_body(body, patches.filter(func(edit: Dictionary) -> bool:
				return not edit.get("identifier", false)))
		result[index].body = _replace_body(body, patches)
	if move and not scan.identifiers.is_empty(): result[0]["move_ids"] = scan.identifiers.keys()
	return result


static func plan(xml: PackedByteArray, part: String, first: int, clip: Array[Dictionary], cut: bool) -> Array[Dictionary]:
	var bars := _bars(xml, part)
	var result: Array[Dictionary] = []
	if clip.is_empty() or first < 0 or first + clip.size() > bars.size(): return result
	if first > 0 and not cut:
		var prefix: Array[Dictionary] = []
		for bar: Dictionary in bars.slice(0, first):
			prefix.append({"body": xml.slice(int(bar.clipboard_from), int(bar.clipboard_to)).get_string_from_utf8()})
		if not _independent_notation(prefix, false): return []
	var keep_move_ids := not cut and clip[0].has("move_ids") and _ids_available(xml, clip[0].move_ids)
	for i in clip.size():
		var bar := bars[first + i]
		if not bar.clipboard_supported or bar.clipboard_signature != clip[i].signature: return []
		var replacement: String = clip[i].get("move_body", clip[i].body) if keep_move_ids else clip[i].body
		if cut:
			var units := roundi((float(bar.end_beat) - float(bar.begin)) * float(bar.divisions))
			if units <= 0: return []
			var prefix: String = bar.prefix
			replacement = "<%snote><%srest measure=\"yes\"/><%sduration>%d</%sduration><%svoice>1</%svoice></%snote>" % [
				prefix, prefix, prefix, units, prefix, prefix, prefix, prefix]
		else:
			if not bar.get("harmonies", {}).is_empty() or not bar.notes.all(
				func(note: Dictionary) -> bool: return note.rest and note.simple and note.has("duration")):
				return []
		replacement = _stationary_anchors(xml, bar) + replacement
		result.append({"from": bar.clipboard_from, "to": bar.clipboard_to, "text": replacement})
	if cut:
		if not _cut_ids_are_unreferenced(xml, bars.slice(first, first + clip.size())): return []
		var outside: Variant = _detach_cut_ends(xml, bars, first, first + clip.size())
		if outside == null: return []
		result.append_array(outside)
	result.sort_custom(_patch_order)
	return result


static func _ids_available(xml: PackedByteArray, moved: Array) -> bool:
	var parser := XMLParser.new()
	if parser.open_buffer(xml) != OK: return false
	var lookup := {}
	for id: String in moved: lookup[id] = true
	var result := parser.read()
	while result == OK:
		if parser.get_node_type() == XMLParser.NODE_ELEMENT:
			for field: String in ["id", "xml:id"]:
				if lookup.has(parser.get_named_attribute_value_safe(field)): return false
		result = parser.read()
	return result == ERR_FILE_EOF


static func _stationary_anchors(xml: PackedByteArray, bar: Dictionary) -> String:
	var elements := PackedStringArray()
	var prefix: String = bar.prefix
	for anchor: Dictionary in bar.get("clipboard_anchors", []):
		var units: int = anchor.duration
		if units > 0:
			elements.append("<%sforward><%sduration>%d</%sduration></%sforward>" % [prefix, prefix, units, prefix, prefix])
		elements.append(xml.slice(anchor.from, anchor.to).get_string_from_utf8())
		if units > 0:
			elements.append("<%sbackup><%sduration>%d</%sduration></%sbackup>" % [prefix, prefix, units, prefix, prefix])
	return "".join(elements)


static func _detach_cut_ends(xml: PackedByteArray, bars: Array[Dictionary], first: int, end: int) -> Variant:
	var scan := written_links(xml, bars)
	if scan.is_empty(): return null
	var changes: Array[Dictionary] = []
	for group: Dictionary in scan.groups:
		var inside: Array = group.marks.filter(func(mark: Dictionary) -> bool: return mark.bar >= first and mark.bar < end)
		if inside.is_empty(): continue
		if group.get("ambiguous", false): return null
		if inside.size() == group.marks.size(): continue
		if not group.closed: return null
		if group.marks[0].name == "tuplet": continue
		for mark: Dictionary in group.marks:
			if mark.bar >= first and mark.bar < end: continue
			changes.append({"from": mark.span.x, "to": mark.span.y, "text": "",
				"boundary_note": mark.note_start, "playback_link": mark.name != "slur"})
	var tuplet_changes: Variant = _split_tuplets(xml, scan, first, end, true)
	if tuplet_changes == null: return null
	changes.append_array(tuplet_changes)
	return changes


static func _split_tuplets(xml: PackedByteArray, scan: Dictionary, first: int, end: int, cut: bool) -> Variant:
	if scan.is_empty(): return null
	var patches: Array[Dictionary] = []
	for group: Dictionary in scan.groups:
		var opening: Dictionary = group.marks[0]
		if opening.name != "tuplet": continue
		var closing: Dictionary = group.marks[-1]
		if not group.closed:
			if opening.bar in range(first, end) or closing.bar in range(first, end): return null
			continue
		if closing.bar < first or opening.bar >= end or (opening.bar >= first and closing.bar < end): continue
		var lane: Array = scan.tuplet_notes.get(opening.lane, [])
		var members := lane.filter(func(note: Dictionary) -> bool:
			return note.start >= opening.note_start and note.start <= closing.note_start)
		if members.is_empty(): return null
		# Duration and time-modification belong to each note. Only the printed
		# start/stop marks move, so subdivision, nested ratios and playback stay exact.
		var segments: Array[Vector2i] = [Vector2i(first, end)]
		if cut: segments = [Vector2i(opening.bar, first), Vector2i(end, closing.bar + 1)]
		for segment: Vector2i in segments:
			var notes := members.filter(func(note: Dictionary) -> bool:
				return note.bar >= segment.x and note.bar < segment.y)
			if notes.is_empty(): continue
			var segment_start: Dictionary = notes[0]
			var segment_end: Dictionary = notes[-1]
			for endpoint: Array in [[opening, segment_start], [closing, segment_end]]:
				var mark: Dictionary = endpoint[0]
				var note: Dictionary = endpoint[1]
				if note.start == mark.note_start: continue
				# A stored tuplet mark can carry layout or a nested ratio. Reuse
				# the entire mark. Identified marks may be referenced elsewhere.
				if mark.get("identified", false): return null
				var markup := xml.slice(mark.span.x, mark.span.y).get_string_from_utf8()
				var fragment := "<%snotations>%s</%snotations>" % [note.prefix, markup, note.prefix]
				var at: int = note.notation_at if mark.kind == "start" else note.after_notations
				patches.append({"bar": note.bar, "from": at, "to": at, "text": fragment, "order": mark.span.x})
	patches.sort_custom(_patch_order)
	var merged: Array[Dictionary] = []
	for patch: Dictionary in patches:
		if not merged.is_empty() and merged[-1].from == patch.from:
			merged[-1].text += patch.text
		else:
			merged.append(patch)
	return merged


static func _patch_order(a: Dictionary, b: Dictionary) -> bool:
	if int(a.from) == int(b.from) and int(a.to) == int(b.to): return a.get("order", 0) < b.get("order", 0)
	return int(a.to) < int(b.to) if int(a.from) == int(b.from) else int(a.from) < int(b.from)


static func _replace_body(body: String, patches: Array) -> String:
	patches.sort_custom(_patch_order)
	var original := body.to_utf8_buffer()
	var result := PackedByteArray()
	var cursor := 0
	for patch: Dictionary in patches:
		result.append_array(original.slice(cursor, patch.from))
		result.append_array(str(patch.text).to_utf8_buffer())
		cursor = patch.to
	result.append_array(original.slice(cursor))
	return result.get_string_from_utf8()


static func written_links(xml: PackedByteArray, bars: Array[Dictionary]) -> Dictionary:
	var bodies: Array[Dictionary] = []
	for bar: Dictionary in bars:
		bodies.append({"body": xml.slice(int(bar.clipboard_from), int(bar.clipboard_to)).get_string_from_utf8()})
	var scan := _notation(bodies, false)
	for group: Dictionary in scan.get("groups", []):
		for mark: Dictionary in group.marks:
			var base := int(bars[mark.bar].clipboard_from)
			mark.span += Vector2i(base, base)
			mark.note_start += base
	for lane: Array in scan.get("tuplet_notes", {}).values():
		for note: Dictionary in lane:
			var base := int(bars[note.bar].clipboard_from)
			note.start += base
			note.notation_at += base
			note.after_notations += base
	return scan


static func _bars(xml: PackedByteArray, part: String) -> Array[Dictionary]:
	var rhythm := Rhythm.new(xml)
	rhythm.scan()
	return rhythm._measures.filter(func(bar: Dictionary) -> bool: return bar.part == part)


static func _independent_notation(measures: Array[Dictionary], prohibit_identifiers := true) -> bool:
	var scan := _notation(measures, prohibit_identifiers)
	return not scan.is_empty() and scan.groups.all(func(group: Dictionary) -> bool: return group.closed)


static func _notation(measures: Array[Dictionary], cloning: bool) -> Dictionary:
	var parser := XMLParser.new()
	var content := ("<%s>" % WRAPPER).to_utf8_buffer()
	for measure: Dictionary in measures:
		content.append_array(("<%s>" % BAR).to_utf8_buffer())
		content.append_array(str(measure.body).to_utf8_buffer())
		content.append_array(("</%s>" % BAR).to_utf8_buffer())
	content.append_array(("</%s>" % WRAPPER).to_utf8_buffer())
	if parser.open_buffer(content) != OK: return {}
	var groups: Array[Dictionary] = []
	var tuplet_notes := {}
	var opened := {}
	var identifiers := {}
	var references: PackedStringArray = []
	var path: Array[Dictionary] = []
	var bar_start := 0
	var bar := -1
	var note := {}
	var result := parser.read()
	while result == OK:
		match parser.get_node_type():
			XMLParser.NODE_ELEMENT:
				var name := parser.get_node_name().get_slice(":", parser.get_node_name().count(":"))
				var at := parser.get_node_offset()
				if name == BAR:
					bar += 1
					bar_start = at + BAR.length() + 2
				if cloning:
					for attribute in parser.get_attribute_count():
						var field := parser.get_attribute_name(attribute)
						var value := parser.get_attribute_value(attribute)
						if field not in ["id", "xml:id"]:
							references.append(value)
							continue
						if name not in ["note", "harmony"] or identifiers.has(value): return {}
						var span := _id_span(content, at, field)
						if span.x < 0: return {}
						identifiers[value] = {"bar": bar, "span": span - Vector2i(bar_start, bar_start)}
				if name == "note":
					note = {"marks": [], "pitch": {}, "start": at - bar_start, "bar": bar,
						"prefix": parser.get_node_name().trim_suffix("note")}
				if not note.is_empty() and not path.is_empty() and path[-1].name == "note":
					if name == "time-modification": note.modified = true
					if name in ["notations", "lyric", "play", "listen"] and not note.has("notation_at"):
						note.notation_at = at - bar_start
					if name in ["lyric", "play", "listen"] and not note.has("after_notations"):
						note.after_notations = at - bar_start
				var node := {"name": name, "paired": false}
				if not note.is_empty() and name in LINK_NAMES:
					var kind := parser.get_named_attribute_value_safe("type")
					if kind in ["start", "stop", "continue"]:
						node.merge({"paired": true, "number": parser.get_named_attribute_value_safe("number"),
							"kind": kind, "bar": bar, "note_start": note.start, "start": at - bar_start,
							"identified": parser.has_attribute("id") or parser.has_attribute("xml:id"),
							"plain": parser.get_attribute_count() == 1 + int(parser.has_attribute("number"))}, true)
				if not parser.is_empty(): path.append(node)
				elif node.paired:
					node.span = Vector2i(node.start, _tag_end(content, at) - bar_start)
					note.marks.append(node)
			XMLParser.NODE_TEXT, XMLParser.NODE_CDATA:
				var text := parser.get_node_data()
				if cloning and "#" in text: references.append(text)
				if not note.is_empty() and path.size() >= 2:
					var name: String = path[-1].name
					var value := text.strip_edges()
					if path[-2].name == "note" and name in ["voice", "staff"]: note[name] = value
					if path[-2].name == "pitch" and name in ["step", "octave", "alter"]: note.pitch[name] = value
					if path[-2].name == "technical" and name == "string": note.string = value
			XMLParser.NODE_ELEMENT_END:
				if path.is_empty(): return {}
				var node: Dictionary = path.pop_back()
				if node.paired and not note.is_empty():
					node.span = Vector2i(node.start, _tag_end(content, parser.get_node_offset()) - bar_start)
					note.marks.append(node)
				if node.name == "note" and not note.is_empty():
					_pair_links(note, groups, opened)
					if note.get("modified", false):
						var lane := _lane(note)
						if not tuplet_notes.has(lane): tuplet_notes[lane] = []
						tuplet_notes[lane].append({"start": note.start, "bar": bar, "prefix": note.prefix,
							"notation_at": note.get("notation_at", parser.get_node_offset() - bar_start),
							"after_notations": note.get("after_notations", parser.get_node_offset() - bar_start)})
					note = {}
		result = parser.read()
	if result != ERR_FILE_EOF or not path.is_empty(): return {}
	for reference: String in references:
		if _references_id(reference, identifiers): return {}
	return {"groups": groups, "identifiers": identifiers, "tuplet_notes": tuplet_notes}


static func _cut_ids_are_unreferenced(xml: PackedByteArray, bars: Array[Dictionary]) -> bool:
	var selected: Array[Dictionary] = []
	for bar: Dictionary in bars:
		selected.append({"body": xml.slice(int(bar.clipboard_from), int(bar.clipboard_to)).get_string_from_utf8()})
	var scan := _notation(selected, true)
	if scan.is_empty(): return false
	var identifiers: Dictionary = scan.identifiers
	if identifiers.is_empty(): return true
	var selected_bar := 0
	var parser := XMLParser.new()
	if parser.open_buffer(xml) != OK: return false
	var result := parser.read()
	while result == OK:
		var at := parser.get_node_offset()
		var kind := parser.get_node_type()
		while selected_bar < bars.size() and at >= int(bars[selected_bar].clipboard_to): selected_bar += 1
		if selected_bar == bars.size() or at < int(bars[selected_bar].clipboard_from):
			if kind == XMLParser.NODE_ELEMENT:
				for attribute in parser.get_attribute_count():
					if _references_id(parser.get_attribute_value(attribute), identifiers): return false
			elif kind in [XMLParser.NODE_TEXT, XMLParser.NODE_CDATA]:
				var value := parser.get_node_data()
				if "#" in value and _references_id(value, identifiers): return false
		result = parser.read()
	return result == ERR_FILE_EOF


static func _references_id(value: String, identifiers: Dictionary) -> bool:
	for raw: String in value.replace("\t", " ").replace("\n", " ").replace("\r", " ").split(" ", false):
		var token := raw.strip_edges().trim_suffix(")")
		var hash := token.rfind("#")
		if hash >= 0: token = token.substr(hash + 1)
		if identifiers.has(token): return true
	return false


static func _id_span(xml: PackedByteArray, at: int, field: String) -> Vector2i:
	var finish := _tag_end(xml, at)
	if finish < 0: return Vector2i(-1, -1)
	var opentag := xml.slice(at, finish).get_string_from_utf8()
	var pattern := RegEx.create_from_string("\\s+([^\\s=/>]+)\\s*=\\s*(?:\"[^\"]*\"|'[^']*')")
	for attribute: RegExMatch in pattern.search_all(opentag):
		if attribute.get_string(1) != field: continue
		return Vector2i(at + opentag.left(attribute.get_start()).to_utf8_buffer().size(),
			at + opentag.left(attribute.get_end()).to_utf8_buffer().size())
	return Vector2i(-1, -1)


static func _lane(note: Dictionary) -> String:
	return "%s:%s" % [note.get("staff", "1"), note.get("voice", "1")]


## Use the same endpoint matching as measure cuts, but work in original byte offsets.
## Equal transpositions keep a pair. A time/string move severs only incident edges.
static func note_link_patches(notes: Array, offsets: Dictionary, relocate := false, outgoing_only := false) -> Array[Dictionary]:
	var parts := {}
	for index: int in offsets:
		var row: Dictionary = notes[index]
		if row.has("_line_marks"): parts[row.part_id] = {}
	if parts.is_empty(): return []
	var groups: Array[Dictionary] = []
	for row: Dictionary in notes:
		if not row.has("_line_marks") or not parts.has(row.part_id): continue
		var fields: Dictionary = row._elements
		var note := {"voice": row.get("_voice", "1"), "staff": row.get("_staff", "1"),
			"string": fields.get("string", {}).get("text", ""), "marks": [], "pitch": {}}
		for field: String in ["step", "alter", "octave"]:
			if fields.has(field): note.pitch[field] = fields[field].text
		for mark: Dictionary in row._line_marks:
			if mark.type not in ["start", "stop", "continue"] or mark.to <= mark.from: continue
			note.marks.append({"name": mark.tag, "number": str(mark.number), "kind": mark.type,
				"index": row.index, "from": mark.from, "to": mark.to})
		_pair_links(note, groups, parts[row.part_id])
	var patches: Array[Dictionary] = []
	for group: Dictionary in groups:
		# Shortening a head leaves its attack in place. Its incoming tie
		# and phrase slurs still apply, but a tie cannot cross the new rest.
		if outgoing_only:
			var origin: Dictionary = group.marks[0]
			if origin.name == "slur" or origin.kind != "start" or not offsets.has(origin.index): continue
		var delta: int = offsets.get(group.marks[0].index, 0)
		var touched := false
		var mixed := false
		for mark: Dictionary in group.marks:
			touched = touched or offsets.has(mark.index)
			mixed = mixed or int(offsets.get(mark.index, 0)) != delta
		if touched and (relocate or mixed or not group.closed):
			for mark: Dictionary in group.marks:
				patches.append({"from": mark.from, "to": mark.to, "text": ""})
	return patches


static func _pair_links(note: Dictionary, groups: Array[Dictionary], opened: Dictionary) -> void:
	for mark: Dictionary in note.marks:
		var name: String = mark.name
		if name == "tuplet": mark.lane = _lane(note)
		var kind: String = mark.kind
		var number: String = mark.number if not String(mark.number).is_empty() else "1"
		var tie := name in ["tie", "tied"]
		var scope := "%s:%s:%s" % [name, number, note.get("staff", "1")]
		if tie:
			var step: String = note.pitch.get("step", "")
			if not STEPS.has(step): continue
			var pitch := int(note.pitch.get("octave", "0")) * 12 + int(STEPS[step]) + int(note.pitch.get("alter", "0"))
			scope += ":%d" % pitch
		var key := scope + ":" + str(note.get("voice", "1"))
		if name in ["tie", "tied", "slide", "glissando", "hammer-on", "pull-off"]:
			key += ":" + str(note.get("string", ""))
		var paired_key := key
		var pending: Array = opened.get(paired_key, [])
		var ambiguous := false
		if tie and kind != "start" and pending.is_empty():
			# Match the importer's unambiguous cross-voice tie fallback when
			# the staff, sounding class and tie number agree.
			var candidates := opened.keys().filter(func(candidate: String) -> bool:
				return candidate.begins_with(scope + ":") and not opened[candidate].is_empty())
			if candidates.size() == 1:
				paired_key = candidates[0]
				pending = opened[paired_key]
			elif not candidates.is_empty():
				ambiguous = true
				for candidate: String in candidates:
					for group: Dictionary in opened[candidate]: group.ambiguous = true
		if kind == "start" or pending.is_empty():
			var group := {"marks": [mark], "closed": false, "has_start": kind == "start", "ambiguous": ambiguous}
			groups.append(group)
			if kind != "stop":
				pending.append(group)
				opened[key] = pending
			continue
		var group: Dictionary = pending[-1]
		group.marks.append(mark)
		if kind == "stop":
			group.closed = group.has_start and not group.ambiguous
			pending.pop_back()
		elif key != paired_key:
			pending.pop_back()
			var in_new_lane: Array = opened.get(key, [])
			in_new_lane.append(group)
			opened[key] = in_new_lane


static func _tag_end(content: PackedByteArray, at: int) -> int:
	var quote := 0
	for index in range(at + 1, content.size()):
		var byte := content[index]
		if quote:
			if byte == quote: quote = 0
		elif byte in [34, 39]: quote = byte
		elif byte == 62: return index + 1
	return -1
