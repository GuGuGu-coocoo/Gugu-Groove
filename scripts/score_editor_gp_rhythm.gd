extends RefCounted
## Written GP rhythm in integer fractions of a quarter note. Tuplets are shown
## at their source duration, but are kept out of the simple rest-editing path.

const UNITS := 256
const TICKS := 960
const VALUES := {"Whole": 1024, "Half": 512, "Quarter": 256, "Eighth": 128, "16th": 64,
	"32nd": 32, "64th": 16, "128th": 8, "256th": 4}
const EDITOR_LENGTHS := [1536, 1024, 768, 512, 384, 256, 192, 128, 96, 64, 48, 32]


static func measure_units(time: String) -> int:
	var signature := time.split("/")
	if signature.size() != 2 or not signature[0].is_valid_int() or not signature[1].is_valid_int(): return -1
	var numerator := signature[0].to_int()
	var denominator := signature[1].to_int()
	if numerator <= 0 or numerator > 64 or denominator not in [1, 2, 4, 8, 16, 32]: return -1
	return numerator * roundi(float(UNITS * 4) / denominator)


static func duration(record: Dictionary) -> int:
	var data: Dictionary = record.get("rhythm", {})
	var value: int = VALUES.get(data.get("value", ""), -1)
	var dots := int(data.get("dots", 0))
	if value < 0 or dots not in range(4): return -1
	var dotted := value
	for dot in dots: dotted += value >> (dot + 1)
	var ratio: Vector2i = data.get("tuplet", Vector2i.ONE)
	if ratio.x <= 0 or ratio.y <= 0: return -1
	return roundi(float(dotted * ratio.y) / ratio.x)


static func native_ticks(record: Dictionary) -> int:
	var data: Dictionary = record.get("rhythm", {})
	var value: int = VALUES.get(data.get("value", ""), -1)
	var dots := int(data.get("dots", 0))
	var ratio: Vector2i = data.get("tuplet", Vector2i.ONE)
	if value <= 0 or dots not in range(3) or ratio.x <= 0 or ratio.y <= 0: return -1
	@warning_ignore("integer_division")
	var ticks := value * TICKS / UNITS
	# alphaTab truncates each step to the native PPQN, even for double dots.
	@warning_ignore("integer_division")
	if dots == 1: ticks += ticks / 2
	@warning_ignore("integer_division")
	if dots == 2: ticks += ticks / 4 * 3
	@warning_ignore("integer_division")
	return ticks * ratio.y / ratio.x


static func native_rest(ticks: int, dynamic: String) -> Array[Dictionary]:
	if ticks < 0 or (ticks * UNITS) % TICKS != 0: return []
	@warning_ignore("integer_division")
	var rests := split_rest(ticks * UNITS / TICKS, dynamic)
	var actual_ticks := 0
	for rest: Dictionary in rests:
		@warning_ignore("integer_division")
		actual_ticks += int(rest.units) * TICKS / UNITS
	return rests if actual_ticks == ticks else []


static func is_plain(record: Dictionary) -> bool:
	var data: Dictionary = record.get("rhythm", {})
	return not data.get("complex", false) and not data.has("tuplet") and int(data.get("dots", 0)) in range(3)


static func requested(beats: float) -> int:
	if not is_finite(beats) or beats < 0.125 or beats > 6.0: return -1
	var units := roundi(beats * UNITS)
	return units if units in EDITOR_LENGTHS and is_equal_approx(float(units) / UNITS, beats) else -1


static func split_rest(units: int, dynamic: String) -> Array[Dictionary]:
	var rows: Array[Dictionary] = []
	var remaining := units
	for value: int in [1536, 1024, 768, 512, 384, 256, 192, 128, 96, 64, 48, 32, 24, 16, 8, 4]:
		while remaining >= value:
			rows.append({"id": -1, "units": value, "dynamic": dynamic})
			remaining -= value
	return rows if remaining == 0 else []


static func xml(units: int) -> String:
	for value: String in VALUES:
		var standard: int = VALUES[value]
		if units == standard: return "<NoteValue>%s</NoteValue>" % value
		if units * 2 == standard * 3:
			return '<NoteValue>%s</NoteValue><AugmentationDot count="1" />' % value
	return ""
