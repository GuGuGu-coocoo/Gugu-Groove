extends RefCounted
## A pitch class may have several written names. Prefer the scale degree of the current key.

const LETTERS := "CDEFGAB"
const NATURALS := [0, 2, 4, 5, 7, 9, 11]
const DIATONIC := [0, 0, 1, 1, 2, 3, 3, 4, 4, 5, 5, 6]
const SHARP_ORDER := [3, 0, 4, 1, 5, 2, 6]


static func key_alter(letter: int, fifths: int) -> int:
	var order := SHARP_ORDER.find(letter)
	if order < fifths: return 1
	if order >= 7 + fifths: return -1
	return 0


static func pitch_classes(fifths: int, prefer_flats := false) -> Array[Vector2i]:
	var result: Array[Vector2i] = []
	for pc in 12:
		var letter := int(DIATONIC[pc])
		if (fifths < 0 or (fifths == 0 and prefer_flats)) and pc != NATURALS[letter]: letter += 1
		result.append(Vector2i(letter, pc - int(NATURALS[letter])))
	# The key can imply E-sharp, B-sharp, C-flat and F-flat.
	for letter in 7:
		var alter := key_alter(letter, fifths)
		result[posmod(int(NATURALS[letter]) + alter, 12)] = Vector2i(letter, alter)
	return result


static func octave(midi: int, spelling: Vector2i) -> int:
	return floori((midi - int(NATURALS[spelling.x]) - spelling.y) / 12.0) - 1


static func name_with_octave(midi: int, spelling: Vector2i) -> String:
	var accidental := "♭" if spelling.y < 0 else ("♯" if spelling.y > 0 else "")
	return "%s%s%d" % [LETTERS[spelling.x], accidental, octave(midi, spelling)]
