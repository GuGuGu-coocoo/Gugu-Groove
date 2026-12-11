extends RefCounted
## Builds one written measure map for the draft, its preview and all exporters.

const BAR_LIMIT := 16000
const DENOMINATORS := [2, 4, 8, 16]


static func valid(changes: Variant) -> bool:
	if not changes is Dictionary: return false
	for index: Variant in changes:
		if not index is int or index < 1 or index >= BAR_LIMIT: return false
		var change: Variant = changes[index]
		if not change is Dictionary: return false
		for field: String in change:
			var value: Variant = change[field]
			match field:
				"meter":
					if not value is Vector2i or value.x not in range(1, 13) or value.y not in DENOMINATORS: return false
				"key":
					if not value is Vector2i or value.x not in range(-7, 8) or value.y not in [0, 1]: return false
				"bpm":
					if not (value is float or value is int) or not is_finite(float(value)) or value < 30 or value > 999: return false
				_: return false
	return true


static func build(meter: Vector2i, key: Vector2i, bpm: float, pickup: float, written: float, minimum: int, changes: Dictionary) -> Array[Dictionary]:
	var measures: Array[Dictionary] = []
	var start := 0.0
	if not changes.is_empty(): minimum = maxi(minimum, int(changes.keys().max()) + 1)
	while start < written - 0.000001 or measures.size() < minimum:
		var index := measures.size()
		if index >= BAR_LIMIT: return []
		var change: Dictionary = changes.get(index, {})
		meter = change.get("meter", meter)
		key = change.get("key", key)
		bpm = float(change.get("bpm", bpm))
		var width := pickup if index == 0 and pickup > 0.0 else 4.0 * meter.x / meter.y
		measures.append({"start": start, "width": width, "numerator": meter.x, "denominator": meter.y,
			"key_fifths": key.x, "key_minor": bool(key.y), "bpm": bpm, "change": change})
		start += width
	return measures
