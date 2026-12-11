extends RefCounted
## Written guitar annotations belong to a note or onset, independently of its sounding pitch.

const POSITIONS := ["", "I", "II", "III", "IV", "V", "VI", "VII", "VIII", "IX", "X", "XI", "XII", "XIII", "XIV", "XV"]
const FINGERS := ["", "0", "1", "2", "3", "4", "T"]
const CIRCLED := ["①", "②", "③", "④", "⑤", "⑥"]


static func at_event(rows: Array, index: int, initial: int) -> int:
	for i in range(mini(index, rows.size() - 1), -1, -1):
		if rows[i].has("hand_position"): return int(rows[i].hand_position)
	return initial


## Start in the lowest playable octave within the four-fret hand position.
## With a sparse tuning, prefer the smallest necessary extension first.
static func first_pitch(pitch_class: int, tuning: Array, position: int, max_fret: int) -> int:
	if position <= 0: return -1
	var best := -1
	var least_extension := 128
	for open_pitch: int in tuning:
		var first_fret := posmod(pitch_class - open_pitch, 12)
		for fret in range(first_fret, max_fret + 1, 12):
			var pitch := open_pitch + fret
			if pitch > 127: continue
			var extension := maxi(0, maxi(position - fret, fret - (position + 3)))
			if extension < least_extension or (extension == least_extension and pitch < best):
				best = pitch
				least_extension = extension
	return best


static func best_fret(midi: int, tuning: Array, position: int, max_fret: int) -> Vector2i:
	var best := Vector2i(-1, -1)
	if position <= 0: return best
	var least_distance := INF
	for string in tuning.size():
		var fret := midi - int(tuning[string])
		if fret < 0 or fret > max_fret: continue
		# Prefer the four frets within the position. If extension is necessary,
		# choose the nearest playable fret without changing the sounding octave.
		var distance := absf(float(fret - position) - 1.5)
		if distance < least_distance:
			least_distance = distance
			best = Vector2i(string, fret)
	return best


static func apply(row: Dictionary, beat: Dictionary, tuning: Array) -> bool:
	var position: Variant = row.get("hand_position", 0)
	if not position is int or position < 0 or position >= POSITIONS.size(): return false
	if position > 0:
		if tuning.is_empty(): return false
		beat.hand_position = position
	if row.get("fine", false): beat.fine = true
	var fingers: Variant = row.get("fingers", {})
	var circled: Variant = row.get("circle_strings", [])
	if not fingers is Dictionary or not circled is Array: return false
	var finger_count := 0
	var circle_count := 0
	for voice: Dictionary in beat.voices:
		if fingers.has(voice.midi):
			var digit := str(fingers[voice.midi])
			if tuning.is_empty() or digit not in FINGERS or digit.is_empty(): return false
			voice.left_hand_finger = digit
			finger_count += 1
		if voice.midi in circled:
			if tuning.is_empty(): return false
			voice.circle_string = true
			circle_count += 1
	return finger_count == fingers.size() and circle_count == circled.size()


static func technical(voice: Dictionary, count: int) -> String:
	var result := ""
	if voice.has("left_hand_finger"): result += "<fingering>%s</fingering>" % voice.left_hand_finger
	if voice.get("circle_string", false):
		result += '<other-technical placement="below">%s</other-technical>' % CIRCLED[count - 1 - int(voice.string)]
	return result


static func direction(text: String, fine := false, prefix := "") -> String:
	var words := "<%swords>%s</%swords>" % [prefix, text, prefix]
	var kind := "<%sdirection-type>%s</%sdirection-type>" % [prefix, words, prefix]
	var sound := '<%ssound fine="yes"/>' % prefix if fine else ""
	return '<%sdirection placement="above">%s%s</%sdirection>' % [prefix, kind, sound, prefix]


static func mark(kind: String, text: String, beat: float, below := false) -> Dictionary:
	return {"kind": kind, "text": text, "beat": beat, "staff": 0, "voice": 0,
		"placement": "below" if below else "above", "align": "center" if below else "left"}


## Only standalone directions can be replaced or removed as a single mark.
## An expression that combines words with dynamics or playback is left intact.
static func read_direction(xml: PackedByteArray, first: int, end: int) -> Dictionary:
	var parser := XMLParser.new()
	if parser.open_buffer(xml.slice(first, end)) != OK: return {}
	var words := ""
	var in_words := false
	var saw_words := false
	var fine := false
	while parser.read() == OK:
		match parser.get_node_type():
			XMLParser.NODE_ELEMENT:
				var name := parser.get_node_name().rsplit(":", true, 1)[-1]
				match name:
					"direction", "direction-type": pass
					"words":
						if saw_words: return {}
						saw_words = true
						in_words = true
					"sound":
						if parser.get_attribute_count() != 1 or not parser.has_attribute("fine"): return {}
						fine = parser.get_named_attribute_value("fine") == "yes"
					_: return {}
			XMLParser.NODE_TEXT, XMLParser.NODE_CDATA:
				if in_words: words += parser.get_node_data()
			XMLParser.NODE_ELEMENT_END:
				if parser.get_node_name().rsplit(":", true, 1)[-1] == "words": in_words = false
	words = words.strip_edges()
	var position := POSITIONS.find(words)
	if position > 0 and not fine: return {"field": "hand_position", "value": position, "from": first, "to": end}
	if words == "Fine": return {"field": "fine", "value": true, "from": first, "to": end}
	return {}


static func source_patch(xml: PackedByteArray, note: Dictionary, field: String, value: Variant) -> Dictionary:
	var prefix: String = note._prefix
	var onset: Dictionary = note._onset_marks
	if field in ["hand_position", "fine"]:
		var previous: Dictionary = onset.get(field, {})
		var at: int = onset.start if field == "hand_position" else onset.end
		var fragment := ""
		if field == "hand_position":
			if not value is int or value not in range(POSITIONS.size()): return {}
			if value > 0: fragment = direction(POSITIONS[value], false, prefix)
		elif value: fragment = direction("Fine", true, prefix)
		return {"from": previous.get("from", at), "to": previous.get("to", at), "text": fragment}
	if field == "courtesy":
		return _courtesy_patch(xml, note, value)
	var marks: Dictionary = note.get("_printed_marks", {})
	var existing: Dictionary = marks.get(field, {})
	var tag := ""
	match field:
		"fingers":
			if value not in FINGERS: return {}
			if value != "": tag = "<%sfingering>%s</%sfingering>" % [prefix, value, prefix]
		"circle_strings":
			if value:
				var num := int(note._elements.get("string", {}).get("text", "0"))
				if num not in range(1, CIRCLED.size() + 1): return {}
				tag = '<%sother-technical placement="below">%s</%sother-technical>' % [prefix, CIRCLED[num - 1], prefix]
		_: return {}
	if not existing.is_empty(): return {"from": existing.from, "to": existing.to, "text": tag}
	if tag.is_empty(): return {}
	var at: int = note.get("_tech_end", -1)
	if at < 0:
		tag = "<%stechnical>%s</%stechnical>" % [prefix, tag, prefix]
		at = note.get("_notation_end", -1)
	if at < 0:
		tag = "<%snotations>%s</%snotations>" % [prefix, tag, prefix]
		at = note._position_notations
	return {"from": at, "to": at, "text": tag}


static func _courtesy_patch(xml: PackedByteArray, note: Dictionary, value: bool) -> Dictionary:
	var accidental: Dictionary = note._elements.get("accidental", {})
	if accidental.is_empty():
		if not value: return {}
		var shift := int(note._elements.get("alter", {}).get("text", 0))
		var symbols := ["flat-flat", "flat", "natural", "sharp", "double-sharp"]
		if shift not in range(-2, 3): return {}
		var at: int = note.get("_before_accidental", note._position_notations)
		var tag := '<%saccidental parentheses="yes">%s</%saccidental>' % [note._prefix, symbols[shift + 2], note._prefix]
		return {"from": at, "to": at, "text": tag}
	var opening := xml.slice(accidental.start, accidental.from).get_string_from_utf8()
	var attribute := RegEx.create_from_string(r"""\s+parentheses\s*=\s*(['"])(?:yes|no)\1""")
	var updated := attribute.sub(opening, "")
	if value: updated = updated.trim_suffix(">") + ' parentheses="yes">'
	return {"from": accidental.start, "to": accidental.from, "text": updated}
