extends RefCounted
## Names for player readouts. Canonical MIDI pitches and original score spelling
## stay with their owners. The chord dictionary still resolves canonical roots.

const NOTE_SYSTEMS := ["letters", "fixed_do", "finnish"]
const ACCIDENTALS := ["symbols", "ascii"]
const SHARP_NAMES := ["C", "C#", "D", "D#", "E", "F", "F#", "G", "G#", "A", "A#", "B"]
const LETTERS := "CDEFGAB"
const SOLFEGE := ["Do", "Re", "Mi", "Fa", "Sol", "La", "Si"]
const SOLFEGE_JA := ["ド", "レ", "ミ", "ファ", "ソ", "ラ", "シ"]
# Standard guitar tuning, low to high. This is a display example.
const STANDARD_TUNING := preload("res://scripts/chord_fingerings.gd").TUNING

var note_system := "letters"
var accidentals := "symbols"


func pitch(midi: int, include_octave := true) -> String:
	if midi < 0 or midi > 127: return "—"
	var name := spelling("Bb" if note_system == "finnish" and midi % 12 == 10 else SHARP_NAMES[midi % 12])
	@warning_ignore("integer_division")
	return name + str(midi / 12 - 1) if include_octave else name


func standard_tuning() -> PackedStringArray:
	var names := PackedStringArray()
	for midi: int in STANDARD_TUNING: names.append(pitch(midi, false))
	return names


func spelling(canonical_name: String) -> String:
	# Input is an app-generated note name or chord symbol. Its suffix may be an
	# octave number or a chord quality (e.g. m7♭5) and is preserved.
	if canonical_name.is_empty(): return canonical_name
	var letter := canonical_name[0].to_upper()
	var index := LETTERS.find(letter)
	if index < 0: return canonical_name
	var accidental := canonical_name.substr(1, 1)
	var altered := accidental in ["#", "♯", "b", "♭"]
	var flat := accidental in ["b", "♭"]
	var suffix := canonical_name.substr(2 if altered else 1)
	if accidentals == "ascii": suffix = suffix.replace("♭", "b").replace("♯", "#")
	var symbol := ""
	if altered:
		symbol = ("b" if flat else "#") if accidentals == "ascii" else ("♭" if flat else "♯")
	if note_system == "finnish" and letter == "B":
		return ("B" if flat else "H" + symbol) + suffix
	if note_system == "fixed_do":
		var language := TranslationServer.get_locale()
		letter = SOLFEGE_JA[index] if language == "ja" else ("Ré" if language == "fr" and index == 1 else SOLFEGE[index])
	return letter + symbol + suffix


func chord_query(text: String) -> String:
	var query := text.strip_edges()
	if query.is_empty(): return query
	if note_system == "fixed_do":
		if query.left(2).nocasecmp_to("Ré") == 0: return "D" + query.substr(2)
		for names in [SOLFEGE, SOLFEGE_JA]:
			for index in names.size():
				var name: String = names[index]
				if query.left(name.length()).nocasecmp_to(name) == 0:
					return LETTERS[index] + query.substr(name.length())
	if note_system == "finnish":
		if query.begins_with("H"): return "B" + query.substr(1)
		# B is B-flat in this system. Explicit Bb still works as imported notation.
		if query.begins_with("B") and query.substr(1, 1) not in ["b", "♭", "#", "♯"]:
			return "Bb" + query.substr(1)
	return query
