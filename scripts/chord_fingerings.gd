extends RefCounted
## Independently specified grips for standard guitar, low E to high E.
## Each movable row gives a root pitch class, six frets and six finger numbers.
## Fret 0 is the reference position. Its finger is used when moving up the neck.
## Repeated fingers at the same fret are a barre. "x" strings are not played.
const TUNING := [40, 45, 50, 55, 59, 64]
const ROOTS := ["C", "D♭", "D", "E♭", "E", "F", "F♯", "G", "A♭", "A", "B♭", "B"]
const LETTERS := {"C": 0, "D": 2, "E": 4, "F": 5, "G": 7, "A": 9, "B": 11}
# Each grip contains every chord tone, including the fifth of each ninth chord.
const MOVABLE := {
	"":     [[4, "022100", "134211"], [9, "x02220", "x12341"]],
	"m":    [[4, "022000", "134111"], [9, "x02210", "x13421"]],
	"dim":  [[4, "0120xx", "1231xx"], [9, "x0121x", "x1232x"]],
	"aug":  [[4, "xx2110", "xx3221"], [11, "x2100x", "x3211x"]],
	"sus2": [[9, "x02200", "x13411"], [2, "xx0230", "xx1231"]],
	"sus4": [[4, "022200", "123411"], [9, "x02230", "x12231"]],
	"6":    [[4, "022120", "133241"], [9, "x02222", "x13333"]],
	"m6":   [[4, "022020", "133141"], [9, "x02212", "x13324"]],
	"7":    [[4, "020100", "131211"], [9, "x02020", "x13141"]],
	"maj7": [[4, "021100", "132211"], [9, "x02120", "x13241"]],
	"m7":   [[4, "020000", "131111"], [9, "x02010", "x13121"]],
	"m7♭5": [[4, "0x2333", "1x2333"], [9, "x0101x", "x1213x"]],
	"dim7": [[2, "xx0101", "xx1213"], [9, "x01212", "x12324"]],
	"9":    [[4, "020102", "131214"], [10, "x10111", "x21333"]],
	"maj9": [[4, "021102", "132214"], [10, "x10211", "x21433"]],
	"m9":   [[4, "020002", "131114"], [11, "x20222", "x21333"]],
}
# Familiar open shapes in addition to the two movable positions.
const OPEN := {
	"C": ["x32010", "x32010"], "D": ["xx0232", "xx0132"], "G": ["320003", "320004"],
	"Dm": ["xx0231", "xx0231"], "Dsus4": ["xx0233", "xx0134"],
	"G7": ["320001", "320001"], "D7": ["xx0212", "xx0213"],
	"Dmaj7": ["xx0222", "xx0111"], "Dm7": ["xx0211", "xx0211"],
}


static func chord_name(root: int, quality: String) -> String:
	return str(ROOTS[root]) + quality


static func recognized_name(chord: Dictionary) -> String:
	var primary := str(chord.get("name", "—"))
	if primary in ["", "—", "已关闭"]: return "—"
	var symbols := PackedStringArray()
	for name: String in [primary] + chord.get("alternatives", []):
		var parsed := _parse_name(name)
		var symbol := chord_name(parsed.root, parsed.quality) if not parsed.is_empty() else name
		if not symbols.has(symbol): symbols.append(symbol)
	primary = symbols[0]
	symbols.remove_at(0)
	return primary if symbols.is_empty() else "%s (%s)" % [primary, ", ".join(symbols)]


static func voicings(root: int, quality: String) -> Array[Dictionary]:
	var shapes: Array[Dictionary] = []
	var name := chord_name(root, quality)
	if OPEN.has(name):
		var base: Array = OPEN[name]
		shapes.append(_shape(root, base[0], base[1], 0, false))
	for row: Array in MOVABLE[quality]:
		var offset := posmod(root - int(row[0]), 12)
		shapes.append(_shape(root, row[1], row[2], offset, offset == 0))
	shapes.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return a.start_fret < b.start_fret)
	return shapes


static func _shape(root: int, fret_pattern: String, finger_pattern: String, offset: int, release_nut: bool) -> Dictionary:
	var frets := PackedInt32Array()
	var fingers := PackedInt32Array()
	var roots: Array[int] = []
	var first := 36
	var highest := 0
	for string in range(6):
		var fret := -1 if fret_pattern[string] == "x" else int(fret_pattern[string]) + offset
		frets.append(fret)
		if fret >= 0 and (TUNING[string] + fret) % 12 == root: roots.append(string)
		if fret <= 0:
			fingers.append(0)
		else:
			first = mini(first, fret)
			highest = maxi(highest, fret)
			fingers.append(int(finger_pattern[string]) - int(release_nut))
	# The first marker identifies the lowest sounding root, including inverted voicings.
	roots.sort_custom(func(a: int, b: int) -> bool: return TUNING[a] + frets[a] < TUNING[b] + frets[b])
	return {"frets": frets, "fingers": fingers, "root_strings": roots, "start_fret": 1 if highest <= 4 else first}


static func lookup(query: String) -> Dictionary:
	var parsed := _parse_name(query)
	return parsed if MOVABLE.has(parsed.get("quality")) else {}


static func _parse_name(query: String) -> Dictionary:
	var name := query.strip_edges().replace(" ", "").replace("♯", "#").replace("♭", "b")
	if name.is_empty() or not LETTERS.has(name[0]): return {}
	var root: int = LETTERS[name[0]]
	var suffix := name.substr(1)
	if suffix.begins_with("#") or suffix.begins_with("b"):
		root = posmod(root + (1 if suffix[0] == "#" else -1), 12)
		suffix = suffix.substr(1)
	var original_suffix := suffix
	if suffix.begins_with("M") and (suffix.length() == 1 or suffix[1].is_valid_int()):
		suffix = "maj" + suffix.substr(1)
	suffix = suffix.replace("minor", "m").replace("min", "m").replace("major", "maj")
	var aliases := {"maj": "", "+": "aug", "°": "dim", "°7": "dim7", "ø": "m7♭5",
		"ø7": "m7♭5", "m7b5": "m7♭5", "sus": "sus4", "Δ7": "maj7", "Δ9": "maj9"}
	var quality: String = aliases.get(suffix, suffix)
	# Recognition also supplies qualities without a diagram, including mMaj7.
	return {"root": root, "quality": quality if MOVABLE.has(quality) else original_suffix}
