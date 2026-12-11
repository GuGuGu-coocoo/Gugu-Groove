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
# Extra movable grips use C as reference. Each row gives its lowest fret in C,
# offsets from that fret, and finger numbers, all ordered low E to high E.
# The list varies the bass note, string grouping and region of the neck.
const EXTRA_GRIPS := {
	"": [
		[1, "221x0x", "342x1x"], [2, "xx0331", "xx1342"], [3, "xxx220", "xxx231"], [3, "x0222x", "x1234x"], [5, "xx000x", "xx111x"],
		[7, "x0x211", "x1x423"], [8, "xxx100", "xxx312"], [9, "x110xx", "x231xx"], [10, "xx02x2", "xx12x3"], [12, "x3201x", "x4312x"],
	],
	"m": [
		[1, "220xxx", "231xxx"], [3, "xxx210", "xxx321"], [3, "x0221x", "x1342x"], [4, "xx110x", "xx231x"], [5, "x100xx", "x312xx"],
		[6, "20x22x", "21x34x"], [8, "xxx000", "xxx111"], [10, "xx02x1", "xx13x2"], [11, "xx2120", "xx3241"], [12, "x3101x", "x4213x"],
	],
	"dim": [
		[1, "xx0x01", "xx1x23"], [2, "x12x20", "x23x41"], [3, "x01x1x", "x12x3x"], [4, "x2010x", "x4132x"], [6, "x0x212", "x1x324"],
		[7, "x2x101", "x4x213"], [8, "x120x0", "x341x2"], [9, "201xxx", "312xxx"], [10, "xx01x1", "xx12x3"], [11, "xxx020", "xxx132"],
	],
	"aug": [
		[1, "xx100x", "xx312x"], [3, "x0x221", "x1x342"], [4, "xxx110", "xxx231"], [5, "xx100x", "xx312x"], [7, "10x22x", "21x34x"],
		[8, "xxx110", "xxx231"], [9, "xx100x", "xx312x"], [10, "xx0332", "xx1342"], [11, "x0x221", "x1x342"], [12, "0x211x", "1x423x"],
	],
	"sus2": [
		[3, "xxx200", "xxx312"], [3, "02220x", "12341x"], [5, "x000xx", "x111xx"], [7, "xx3011", "xx4123"], [7, "xx3013", "xx3124"],
		[8, "xx2x02", "xx2x13"], [10, "0x02xx", "1x23xx"], [10, "000xxx", "111xxx"], [12, "x30x33", "x21x34"], [12, "3300xx", "3412xx"],
	],
	"sus4": [
		[1, "xx2x02", "xx2x13"], [1, "x22x02", "x23x14"], [3, "0x02xx", "1x23xx"], [3, "000xxx", "111xxx"], [5, "xx001x", "xx123x"],
		[8, "xxx200", "xxx312"], [8, "00x20x", "12x43x"], [10, "xx0233", "xx1234"], [10, "3000xx", "2111xx"], [12, "x3301x", "x3412x"],
	],
	"6": [
		[1, "xx1102", "xx2314"], [2, "x100x1", "x312x4"], [3, "x02x22", "x12x34"], [5, "xx0000", "xx1111"], [5, "0x000x", "1x234x"],
		[7, "x00x11", "x12x34"], [8, "x2x120", "x3x241"], [9, "x1101x", "x2314x"], [10, "xx0202", "xx1324"], [12, "x0x010", "x1x243"],
	],
	"m6": [
		[1, "xx0102", "xx1324"], [2, "11x02x", "23x14x"], [3, "x02x12", "x13x24"], [4, "xx1101", "xx2314"], [5, "0100xx", "1211xx"],
		[6, "x01x22", "x12x34"], [7, "1x011x", "2x134x"], [8, "02202x", "12314x"], [10, "100x0x", "412x3x"], [12, "x0101x", "x1324x"],
	],
	"7": [
		[1, "xx1202", "xx2314"], [2, "x101x1", "x213x4"], [3, "x0202x", "x1324x"], [5, "xx0001", "xx1112"], [6, "012x22", "123x44"],
		[7, "101x1x", "213x4x"], [8, "0x010x", "1x243x"], [9, "x1102x", "x2314x"], [10, "x00x12", "x12x34"], [12, "x1x010", "x3x142"],
	],
	"maj7": [
		[1, "x11x02", "x23x14"], [2, "1003xx", "3124xx"], [3, "x0212x", "x1324x"], [5, "xx0002", "xx1112"], [7, "xx3210", "xx4321"],
		[8, "xx1100", "xx3412"], [8, "0x110x", "1x342x"], [9, "x1103x", "x2314x"], [10, "2x022x", "2x134x"], [12, "x2x010", "x4x132"],
	],
	"m7": [
		[1, "x202x2", "x213x4"], [3, "x0x010", "x1x243"], [3, "x0201x", "x1423x"], [4, "xx1102", "xx2314"], [5, "1100xx", "3412xx"],
		[6, "00x222", "11x234"], [8, "0x000x", "1x234x"], [10, "x00x11", "x12x34"], [11, "02x12x", "13x24x"], [12, "x1101x", "x2314x"],
	],
	"m7♭5": [
		[1, "x00x01", "x12x34"], [2, "x1x120", "x2x341"], [4, "xx0102", "xx1324"], [5, "x1302x", "x2413x"], [6, "202x1x", "314x2x"],
		[7, "1x110x", "2x341x"], [8, "x100x0", "x412x3"], [9, "x01x22", "x12x34"], [10, "xx0111", "xx1234"], [11, "x2202x", "x2314x"],
	],
	"dim7": [
		[1, "xx0101", "xx1324"], [2, "x1202x", "x2314x"], [3, "x01x12", "x12x34"], [4, "xx0101", "xx1324"], [5, "x1x020", "x3x142"],
		[6, "201x1x", "412x3x"], [7, "xx0101", "xx1324"], [8, "01202x", "12314x"], [10, "x201x1", "x412x3"], [12, "201x1x", "412x3x"],
	],
	"9": [
		[2, "11011x", "22134x"], [3, "02x223", "12x334"], [5, "x00001", "x11112"], [5, "10000x", "21111x"], [6, "01x122", "12x344"],
		[7, "10101x", "21314x"], [8, "0201x2", "1312x4"], [9, "x11021", "x22143"], [10, "200x10", "411x32"], [12, "010010", "121131"],
	],
	"maj9": [
		[2, "x00311", "x11423"], [5, "20000x", "21111x"], [5, "3x0202", "4x1213"], [7, "00x011", "11x234"], [7, "002011", "114123"],
		[8, "2x1100", "4x2311"], [9, "x11031", "x22143"], [10, "000x22", "111x23"], [12, "02001x", "13112x"], [12, "020010", "131121"],
	],
	"m9": [
		[1, "22022x", "22134x"], [3, "33x200", "34x211"], [4, "x11102", "x22314"], [5, "1003x3", "2113x4"], [6, "00x122", "11x234"],
		[8, "0200x2", "1211x3"], [8, "220000", "231111"], [10, "000x11", "111x23"], [10, "100x10", "311x42"], [11, "02112x", "13224x"],
	],
}


static func chord_name(root: int, quality: String) -> String:
	return str(ROOTS[root]) + quality


static func recognized_name(chord: Dictionary, display: Callable = Callable()) -> String:
	var primary := str(chord.get("name", "—"))
	if primary in ["", "—", "已关闭"]: return "—"
	var symbols := PackedStringArray()
	for name: String in [primary] + chord.get("alternatives", []):
		var parsed := _parse_name(name)
		var symbol := chord_name(parsed.root, parsed.quality) if not parsed.is_empty() else name
		if not parsed.is_empty() and display.is_valid(): symbol = display.call(symbol)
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
	var known_frets: Array[PackedInt32Array] = []
	for shape in shapes: known_frets.append(shape.frets)
	var additional: Array[Dictionary] = []
	for row: Array in EXTRA_GRIPS[quality]:
		var offset := posmod(root + int(row[0]), 12)
		var shape := _shape(root, row[1], row[2], offset, offset == 0)
		if known_frets.has(shape.frets): continue
		known_frets.append(shape.frets)
		additional.append(shape)
	additional.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return a.start_fret < b.start_fret)
	shapes.append_array(additional)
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
