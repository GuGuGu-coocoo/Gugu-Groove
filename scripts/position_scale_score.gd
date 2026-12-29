extends RefCounted
## Revoice a major-scale exercise at a fixed hand position, not a fixed string offset.
## A location stores the low-to-high string index and the absolute fret.

const Spelling := preload("res://scripts/score_pitch_spelling.gd")
const POSITIONS := [1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16, 17, 18, 19]
const RUN_LAST_POSITION := 15
const ROMAN := {
	1: "I", 2: "II", 3: "III", 4: "IV", 5: "V", 6: "VI", 7: "VII", 8: "VIII", 9: "IX",
	10: "X", 11: "XI", 12: "XII", 13: "XIII", 14: "XIV", 15: "XV", 16: "XVI",
	17: "XVII", 18: "XVIII", 19: "XIX",
}
# Saved IDs 0–11 keep their original pitches. G♭ is another spelling of F♯.
const FIFTHS := [0, -5, 2, -3, 4, -1, 6, 1, -4, 3, -2, 5, -6]
const KEYS := ["C", "D♭", "D", "E♭", "E", "F", "F♯", "G", "A♭", "A", "B♭", "B", "G♭"]
const TUNING := [40, 45, 50, 55, 59, 64]
const LAST_FRET := 22
const HALF_REST := '<note><rest/><duration>96</duration><voice>1</voice><type>half</type></note>'

# The five movable C patterns are rooted at positions II, V, VII, IX and XII.
const SHAPES := {2: "1", 5: "4", 7: "2", 9: "1A", 0: "3"}


static func default_key_index(song: Dictionary) -> int:
	var key: Variant = song.get("metadata", {}).get("default_key")
	if not key is String: return -1
	var parts := (key as String).strip_edges().split(" ", false)
	if parts.size() != 2 or parts[1].to_lower() != "major": return -1
	var tonic := parts[0]
	# Normalize only the accidental. A lowercase b can itself be the tonic.
	var accidental := tonic.substr(1).replace("#", "♯").replace("b", "♭")
	return KEYS.find(tonic[0].to_upper() + accidental)


static func pitch_class(key_index: int) -> int:
	return posmod(7 * int(FIFTHS[key_index]), 12)


static func shape(position: int, key_index: int) -> String:
	if position <= 1 or key_index < 0 or key_index >= KEYS.size(): return ""
	var pattern: String = SHAPES.get(posmod(position - pitch_class(key_index), 12), "")
	if pattern == "4" and position + 4 > LAST_FRET: return ""
	return pattern


static func build(position: int, key_index: int) -> String:
	if position != 0 and position not in POSITIONS: return ""
	if key_index < 0 or key_index >= KEYS.size(): return ""
	var tonic_pc := pitch_class(key_index)
	var pitches := Spelling.pitch_classes(FIFTHS[key_index])
	var measures: Array[String] = []
	for hand: int in POSITIONS:
		if position == 0 and hand > RUN_LAST_POSITION: break
		if position != 0 and hand != position: continue
		var locations := _scale(hand, key_index)
		var tonic := 0
		while _midi(locations[tonic]) % 12 != tonic_pc: tonic += 1
		var top := locations.size() - 1
		var run := range(tonic, top) + range(top, 0, -1) + range(tonic)
		_phrase(measures, ROMAN[hand], hand, locations, run, tonic, pitches)
		if position != 0:
			var thirds := []
			for i in range(tonic, top - 1): thirds.append_array([i, i + 2])
			for i in range(top, 1, -1): thirds.append_array([i, i - 2])
			for i in tonic: thirds.append_array([i, i + 2])
			_phrase(measures, "1–3", hand, locations, thirds, tonic, pitches)
	var xml := PackedStringArray([_header(position, key_index)])
	measures[-1] += '<barline location="right"><bar-style>light-heavy</bar-style></barline>'
	for i in measures.size():
		xml.append('<measure number="%d">' % (i + 1))
		if i == 0: xml.append(_attributes(FIFTHS[key_index]))
		xml.append(measures[i])
		xml.append("</measure>")
	xml.append("</part></score-partwise>")
	return "\n".join(xml)


static func _midi(location: Vector2i) -> int:
	return TUNING[location.x] + location.y


static func _scale(position: int, key_index: int) -> Array[Vector2i]:
	var locations: Array[Vector2i] = []
	var tonic_pc := pitch_class(key_index)
	var low := 0 if position == 1 else position
	var high := position + 3
	# Types 1 and 1A also reach below the box on string 6.
	if shape(position, key_index) in ["1", "1A"]:
		locations.append(Vector2i(0, low - 1))
	for string in TUNING.size():
		var base: int = TUNING[string]
		for fret in range(low, high + 1):
			# In open position prefer the open B over the same pitch at G fret 4.
			if position == 1 and string == 3 and fret == 4: continue
			if posmod(base + fret - tonic_pc, 12) in Spelling.NATURALS:
				locations.append(Vector2i(string, fret))
		if position == 1 or string + 1 == TUNING.size(): continue
		# Adjacent strings a fourth apart leave one pitch outside the four frets.
		# Fill just that gap, without putting two consecutive notes on finger 4.
		var gap := base + high + 1
		if gap >= TUNING[string + 1] + low or posmod(gap - tonic_pc, 12) not in Spelling.NATURALS:
			continue
		if high == LAST_FRET or locations[-1].y == high:
			locations.append(Vector2i(string + 1, low - 1))
		else:
			locations.append(Vector2i(string, high + 1))
	return locations


static func _phrase(measures: Array[String], mark: String, position: int,
		locations: Array[Vector2i], run: Array, tonic: int, pitches: Array[Vector2i]) -> void:
	var direction := '<direction placement="above"><direction-type><rehearsal>%s</rehearsal></direction-type></direction>' % mark
	for start in range(0, run.size(), 8):
		var bar := PackedStringArray()
		if start == 0: bar.append(direction)
		var previous_string := -1
		var count := mini(8, run.size() - start)
		for i in count:
			var location := locations[run[start + i]]
			var beam := "begin" if i % 2 == 0 else "end"
			bar.append(_note(locations, run[start + i], position, previous_string, pitches, beam))
			previous_string = location.x
		if count == 6: bar.append('<note><rest/><duration>48</duration><voice>1</voice><type>quarter</type></note>')
		if count == 4: bar.append(HALF_REST)
		measures.append("\n".join(bar))
	# Land on the tonic and reserve two beats to move the hand.
	measures.append(_note(locations, tonic, position, -1, pitches, "") + HALF_REST)


static func _note(locations: Array[Vector2i], index: int, position: int, previous_string: int,
		pitches: Array[Vector2i], beam: String) -> String:
	var location := locations[index]
	var written := _midi(location) + 12
	var spelling := pitches[written % 12]
	var alter := '<alter>%d</alter>' % spelling.y if spelling.y else ""
	var pitch := '<pitch><step>%s</step>%s<octave>%d</octave></pitch>' % [
		Spelling.LETTERS[spelling.x], alter, Spelling.octave(written, spelling)]
	var rhythm := '<duration>96</duration><voice>1</voice><type>half</type>'
	if not beam.is_empty():
		rhythm = '<duration>24</duration><voice>1</voice><type>eighth</type><beam number="1">%s</beam>' % beam
	var fret := location.y
	var finger := ""
	if fret > 0 and (previous_string != location.x or fret < position or fret > position + 3):
		# At the fret limit an extension can give 18–19–21 on a single string.
		# Use 1–2–4 instead of assigning the index finger to both 18 and 19.
		var anchor := position
		if position + 3 == LAST_FRET and Vector2i(location.x, position - 1) in locations \
				and Vector2i(location.x, position) in locations:
			anchor -= 1
		finger = '<fingering>%d</fingering>' % clampi(fret - anchor + 1, 1, 4)
	return '<note>%s%s<notations><technical>%s<string>%d</string><fret>%d</fret></technical></notations></note>' % [
		pitch, rhythm, finger, 6 - location.x, fret]


static func english_title(position: int, key_name: String) -> String:
	var scope := "Scales across the neck" if position == 0 else "Position %s scale practice" % ROMAN[position]
	return scope + " · " + key_name + " major"


static func _header(position: int, key_index: int) -> String:
	return """<?xml version="1.0" encoding="utf-8"?>
<score-partwise version="4.0">
<movement-title>%s</movement-title>
<identification><creator type="composer">Gugu Groove</creator><rights>Original exercise • Gugu Groove</rights></identification>
<part-list><score-part id="P1"><part-name>Guitar</part-name><part-abbreviation>Gtr.</part-abbreviation>
<score-instrument id="P1-I1"><instrument-name>Clean Electric Guitar</instrument-name><instrument-sound>pluck.guitar.electric</instrument-sound></score-instrument>
<midi-instrument id="P1-I1"><midi-channel>1</midi-channel><midi-program>28</midi-program><volume>84</volume></midi-instrument>
</score-part></part-list><part id="P1">""" % english_title(position, KEYS[key_index])


static func _attributes(fifths: int) -> String:
	var tuning := ""
	for i in TUNING.size():
		tuning += '<staff-tuning line="%d"><tuning-step>%s</tuning-step><tuning-octave>%d</tuning-octave></staff-tuning>' % [
			i + 1, "EADGBE"[i], floori(TUNING[i] / 12.0) - 1]
	return """<attributes><divisions>48</divisions><key><fifths>%d</fifths><mode>major</mode></key>
<time><beats>4</beats><beat-type>4</beat-type></time><clef><sign>G</sign><line>2</line></clef>
<staff-details><staff-lines>6</staff-lines>%s</staff-details>
<transpose><diatonic>0</diatonic><chromatic>0</chromatic><octave-change>-1</octave-change></transpose></attributes>
<direction><direction-type><metronome><beat-unit>quarter</beat-unit><per-minute>80</per-minute></metronome></direction-type><sound tempo="80"/></direction>""" % [fifths, tuning]
