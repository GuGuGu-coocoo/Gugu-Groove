extends RefCounted
## Project written harmony to playable, six-string grips. Never replace a slash
## bass with the root just because the dictionary's first guitar shape does so.

const Grips := preload("res://scripts/chord_fingerings.gd")
const Symbol := preload("res://scripts/score_editor_chord_symbol.gd")
const Spelling := preload("res://scripts/score_pitch_spelling.gd")
# Written letter distance for each semitone from the root. For example, both
# minor and major thirds use the third letter, even outside the song's key.
const DEGREES := [0, 1, 1, 2, 2, 3, 4, 4, 5, 5, 6, 6]
# Extra movable grips for symbols the editor supports beyond the lab library.
# Each row gives the reference root and frets from low E to high E.
const EXTRA := {
	"5": [[4, "022xxx"], [9, "x022xx"]],
	"mMaj7": [[4, "021000"], [9, "x02110"]],
	"7sus4": [[4, "020200"], [9, "x02030"]],
	"7b5": [[4, "0101xx"], [9, "x0102x"]],
	"7#5": [[4, "0x0110"], [9, "x03021"]],
	"7b9": [[4, "020101"], [10, "x1010x"]],
	"7#9": [[4, "020103"], [10, "x1012x"]],
	"add9": [[4, "024100"], [9, "x02420"]],
	"madd9": [[4, "024000"], [9, "x02410"]],
	"6/9": [[4, "022122"], [9, "x02422"]],
	"11": [[4, "000102"], [9, "x00020"]],
	"maj11": [[4, "001102"], [9, "x00120"]],
	"m11": [[4, "000002"], [9, "x00010"]],
	"13": [[4, "0x0122"], [9, "x02022"]],
	"maj13": [[4, "0x1122"], [9, "x02122"]],
	"m13": [[4, "0x0022"], [9, "x02012"]],
}


static func lookup(name: String) -> Array[Dictionary]:
	var match_name := Symbol.parts(name.strip_edges())
	if match_name == null: return []
	var root := _pitch(match_name.get_string(1), match_name.get_string(2))
	var bass := _pitch(match_name.get_string(4), match_name.get_string(5))
	var quality := Symbol.quality_key(match_name.get_string(3))
	var key := Grips.lookup(str(Grips.ROOTS[root]) + quality)
	var options: Array[Dictionary] = []
	if not key.is_empty():
		options = Grips.voicings(root, key.quality)
	else:
		for row: Array in EXTRA.get(quality, []):
			var frets := PackedInt32Array()
			for ch in row[1]: frets.append(-1 if ch == "x" else int(ch) + posmod(root - row[0], 12))
			options.append(diagram(frets))
		options.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return a.start_fret < b.start_fret)
	if bass == -1: return options
	var matches: Array[Dictionary] = []
	var seen := []
	for shape: Dictionary in options:
		if _bass(shape.frets) == bass:
			matches.append(shape)
			seen.append(shape.frets)
	# An open grip often allows an additional bass, e.g. Am/G or D/F♯.
	# Retain all original chord tones and never suggest two identical pitches.
	var open_grips: Array[Dictionary] = []
	for shape: Dictionary in options:
		if shape.start_fret > 1: continue
		for string in 2:
			var fret := posmod(bass - Grips.TUNING[string], 12)
			if fret > 4: continue
			var frets: PackedInt32Array = shape.frets.duplicate()
			if string == 1: frets[0] = -1
			frets[string] = fret
			if seen.has(frets) or _bass(frets) != bass: continue
			if Array(frets).filter(func(value: int) -> bool: return value > 0).size() > 4: continue
			var chord_tones := _tones(shape.frets)
			if (_tones(frets) & chord_tones) != chord_tones: continue
			open_grips.append(diagram(frets))
			seen.append(frets)
	open_grips.append_array(matches)
	return open_grips


static func _pitch(letter: String, accidental: String) -> int:
	if letter.is_empty(): return -1
	var alter := 0 if accidental.is_empty() else (-1 if accidental in ["b", "♭"] else 1)
	return posmod(Grips.LETTERS[letter.to_upper()] + alter, 12)


## Successive strums often print the name only on the first beat. Continue
## its spelling while the grip is unchanged, never across a rest or a melody.
static func spelling_symbols(rows: Array) -> Dictionary:
	var symbols := {}
	var current := ""
	var last: Array = []
	for i in rows.size():
		var row: Dictionary = rows[i]
		var pitches: Array = row.get("pitches", [])
		if pitches.size() < 2 or pitches != last: current = ""
		if pitches.size() > 1 and row.has("harmony"): current = row.harmony
		if not current.is_empty(): symbols[i] = current
		last = pitches
	return symbols


static func written_spellings(symbol: String, pitches: Array, explicit: Dictionary, fifths: int) -> Dictionary:
	# A lead-sheet symbol above a single melody note does not respell the melody.
	if pitches.size() < 2 or symbol.is_empty(): return explicit
	var parsed := Symbol.parts(symbol)
	if parsed == null: return explicit
	var root := _pitch(parsed.get_string(1), parsed.get_string(2))
	var bass := _pitch(parsed.get_string(4), parsed.get_string(5))
	var root_letter := Spelling.LETTERS.find(parsed.get_string(1).to_upper())
	var quality := Symbol.quality_key(parsed.get_string(3))
	var defaults := Spelling.pitch_classes(fifths)
	var written := explicit.duplicate()
	for pitch: int in pitches:
		if written.has(pitch): continue
		var distance := posmod(pitch - root, 12)
		var degree: int = DEGREES[distance]
		if distance == 3 and "#9" in quality: degree = 1
		if distance == 8 and quality in ["aug", "+", "7#5"]: degree = 4
		if distance == 9 and quality in ["dim7", "°7"]: degree = 6
		var letter := (root_letter + degree) % 7
		if pitch % 12 == bass and pitch == pitches.min():
			letter = Spelling.LETTERS.find(parsed.get_string(4).to_upper())
		var alter := posmod(pitch - Spelling.NATURALS[letter] + 6, 12) - 6
		# Double flats/sharps are not represented by the editor's accidental tool.
		if absi(alter) <= 1 and Vector2i(letter, alter) != defaults[pitch % 12]:
			written[pitch] = Vector2i(letter, alter)
	return written


static func _bass(frets: PackedInt32Array) -> int:
	var lowest := 128
	for index in frets.size():
		if frets[index] >= 0: lowest = mini(lowest, Grips.TUNING[index] + frets[index])
	return lowest % 12


static func _tones(frets: PackedInt32Array) -> int:
	var pitches := []
	var tones := 0
	for index in frets.size():
		if frets[index] < 0: continue
		var midi: int = Grips.TUNING[index] + frets[index]
		if pitches.has(midi): return 0
		pitches.append(midi)
		tones |= 1 << (midi % 12)
	return tones


static func diagram(frets: PackedInt32Array, start := 1) -> Dictionary:
	var lowest := 25
	var highest := 0
	for fret in frets:
		if fret > 0: lowest = mini(lowest, fret)
		highest = maxi(highest, fret)
	if lowest < start or highest >= start + 4:
		start = 1 if highest <= 4 else lowest
	return {"start_fret": start, "frets": frets, "barres": [], "fingers": [0, 0, 0, 0, 0, 0]}
