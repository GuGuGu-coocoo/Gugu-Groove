extends RefCounted
## Read and replace only the independent guitar marks that the editor can represent.

const Techniques := preload("res://scripts/score_editor_techniques.gd")
const Fragments := preload("res://scripts/score_editor_musicxml_techniques.gd")
const XML := preload("res://scripts/score_editor_musicxml_rhythm.gd")
const TEXT_MARKS := {
	"pm": "palm_mute", "palmmute": "palm_mute", "vibrato": "vibrato", "vib": "vibrato",
	"slideinfrombelow": "slide_in_from_below", "slideinfromabove": "slide_in_from_above",
	"slideoutup": "slide_out_up", "slideoutdown": "slide_out_down",
}


static func read(source: PackedByteArray, note: Dictionary) -> Dictionary:
	var fields: Dictionary = note.get("_elements", {})
	if not fields.has("fret") or not fields.has("string") or note.get("_rest", false): return {}
	if not str(fields.fret.text).is_valid_int() or int(fields.fret.text) not in range(37): return {}
	if not str(fields.string.text).is_valid_int() or int(fields.string.text) not in range(1, 9): return {}
	var parser := XMLParser.new()
	var first := int(note._start)
	# Parse only the selected note. All patch addresses are byte offsets in the source.
	var content := source.slice(first, int(note._note_close))
	content.append_array(("</%snote>" % note._prefix).to_utf8_buffer())
	if parser.open_buffer(content) != OK: return {}
	var state := {"marks": [], "spans": {}, "bends": [], "protected": {}}
	var stack: Array[Dictionary] = []
	var result := parser.read()
	while result == OK:
		var at := first + parser.get_node_offset()
		match parser.get_node_type():
			XMLParser.NODE_ELEMENT:
				var name := parser.get_node_name().get_slice(":", 1) if ":" in parser.get_node_name() else parser.get_node_name()
				var type := parser.get_named_attribute_value_safe("type")
				if name in ["slide", "glissando", "hammer-on", "pull-off"]: state.protected.outgoing = true
				if name in ["smear", "wavy-line"]: state.protected.vibrato = true
				if name == "listen": state["listen_at"] = at
				var element := {"name": name, "type": type, "start": at, "text": "", "children": [],
					"attributes": parser.get_attribute_count()}
				stack.append(element)
				if parser.is_empty():
					if name == "play": state.protected.sustain = true
					_close(stack, state, _tag_end(source, at), at)
			XMLParser.NODE_TEXT, XMLParser.NODE_CDATA:
				if not stack.is_empty(): stack[-1].text += parser.get_node_data()
			XMLParser.NODE_ELEMENT_END:
				_close(stack, state, _tag_end(source, at), at)
		result = parser.read()
	if result != ERR_FILE_EOF or not stack.is_empty(): return {}
	if not state.bends.is_empty():
		var mark := _bend_key(state.bends)
		if mark.is_empty(): state.protected.bend = true
		else:
			state.marks.append(mark)
			state.spans[mark] = []
			for bend: Dictionary in state.bends:
				state.spans[mark].append(Vector2i(bend.start, bend.end))
	if not Techniques.valid_set(state.marks): return {}
	state.marks.sort()
	state["position"] = Vector2i(int(fields.string.text), int(fields.fret.text))
	return state


static func can_change(state: Dictionary, desired: Array) -> bool:
	for mark: String in state.marks + desired:
		if (mark in state.marks) == (mark in desired): continue
		if state.protected.has(Techniques._family(mark)): return false
	return true


static func plan(note: Dictionary, state: Dictionary, next: Array) -> Array[Dictionary]:
	var changes: Array[Dictionary] = []
	var added := next.filter(func(mark: String) -> bool: return mark not in state.marks)
	for mark: String in state.marks:
		if mark in next: continue
		for span: Vector2i in state.spans[mark]:
			changes.append({"from": span.x, "to": span.y, "text": ""})
	var fragments := Fragments.notation({"techniques": added}, false)
	var prefix: String = note._prefix
	var technical := XML._element("", "technical", fragments.technical) if not fragments.technical.is_empty() else ""
	var notations: String = fragments.notations + technical
	if not notations.is_empty():
		if note.has("_notation_end"):
			_insert(changes, note._notation_end, _prefix(prefix, notations))
		else:
			_insert(changes, note._position_notations, _prefix(prefix, XML._element("", "notations", notations)))
	if not fragments.play.is_empty():
		if state.has("play_end"):
			var inner: String = fragments.play.trim_prefix("<play>").trim_suffix("</play>")
			_insert(changes, state.play_end, _prefix(prefix, inner))
		else:
			_insert(changes, state.get("listen_at", note._note_close), _prefix(prefix, fragments.play))
	return changes


static func _close(stack: Array[Dictionary], state: Dictionary, end: int, close_at: int) -> void:
	var element: Dictionary = stack.pop_back()
	if stack.is_empty(): return
	var parent: String = stack[-1].name
	var name: String = element.name
	element["end"] = end
	element.text = str(element.text).strip_edges()
	if parent in ["harmonic", "bend"]: stack[-1].children.append(element)
	if name == "play" and parent == "note": state["play_end"] = close_at
	var mark := ""
	match name:
		"bend":
			if parent == "technical": state.bends.append(element)
		"harmonic":
			if parent == "technical":
				var children: Array = element.children.map(func(child: Dictionary) -> String: return child.name)
				if children == ["natural", "touching-pitch"]: mark = "natural_harmonic"
				else: state.protected.natural_harmonic = true
		"other-technical":
			if parent == "technical":
				var label: String = element.text.to_lower().replace(".", "").replace(" ", "")
				mark = TEXT_MARKS.get(label, "")
		"tied":
			if parent == "notations" and element.type == "let-ring": mark = "let_ring"
		"mute":
			if parent == "play":
				if element.text == "palm": mark = "palm_mute"
				else: state.protected.sustain = true
	if mark.is_empty(): return
	if not state.spans.has(mark):
		state.marks.append(mark)
		state.spans[mark] = []
	state.spans[mark].append(Vector2i(element.start, end))


static func _bend_key(bends: Array) -> String:
	if bends.size() > 2: return ""
	var amount := 0
	var prefix := ""
	for index in bends.size():
		var bend: Dictionary = bends[index]
		var children: Array = bend.children
		# Explicit curves and release offsets have richer timing than our supported marks.
		if bend.attributes != 0 or children.size() not in [1, 2] or children[0].name != "bend-alter": return ""
		var degree := absf(float(children[0].text))
		if degree not in [1.0, 2.0]: return ""
		var kind: String = children[1].name if children.size() == 2 else ""
		if children.size() == 2 and children[1].attributes != 0: return ""
		if index == 0:
			if kind not in ["", "pre-bend"]: return ""
			amount = int(degree)
			prefix = "prebend" if kind == "pre-bend" else "bend"
		elif kind != "release" or int(degree) != amount:
			return ""
	if bends.size() == 2: prefix += "_release"
	return prefix + ("_half" if amount == 1 else "_full")


static func _insert(changes: Array[Dictionary], at: int, text: String) -> void:
	for patch: Dictionary in changes:
		if patch.from == at and patch.to == at:
			patch.text += text
			return
	changes.append({"from": at, "to": at, "text": text})


static func _prefix(prefix: String, fragment: String) -> String:
	if prefix.is_empty(): return fragment
	return RegEx.create_from_string("<(/?)").sub(fragment, "<$1" + prefix, true)


static func _tag_end(bytes: PackedByteArray, start: int) -> int:
	var quote := 0
	for at in range(start, bytes.size()):
		var byte := int(bytes[at])
		if quote != 0:
			if byte == quote: quote = 0
		elif byte in [34, 39]: quote = byte
		elif byte == 62: return at + 1
	return -1
