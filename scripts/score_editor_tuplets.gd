extends RefCounted
## Authored tuplets keep a conventional written value and a stack of independent ratios.

const GRID := 48
const WRITTEN := [3, 6, 9, 12, 18, 24, 36, 48, 72, 96, 144, 192, 288]
const MAX_DEPTH := 3
const MAX_NUMBER := 16
const MAX_SCALE := 682


static func ratio_valid(actual: int, normal: int) -> bool:
	return actual >= 2 and actual <= MAX_NUMBER and normal >= 1 and normal <= MAX_NUMBER and actual != normal


static func fraction(event: Dictionary) -> Vector2i:
	var written: Variant = event.get("written_beats")
	var groups: Variant = event.get("tuplet_stack")
	if not (written is int or written is float) or not is_finite(float(written)): return Vector2i.ZERO
	var unit := roundi(float(written) * GRID)
	if unit not in WRITTEN or not is_equal_approx(float(written) * GRID, float(unit)): return Vector2i.ZERO
	if not groups is Array or groups.is_empty() or groups.size() > MAX_DEPTH: return Vector2i.ZERO
	var amount := Vector2i(unit, 1)
	var seen := {}
	for group: Variant in groups:
		if not group is Dictionary: return Vector2i.ZERO
		var id: Variant = group.get("id")
		var actual: Variant = group.get("actual")
		var normal: Variant = group.get("normal")
		if not id is int or id <= 0 or seen.has(id) or not actual is int or not normal is int or not ratio_valid(actual, normal):
			return Vector2i.ZERO
		if group.get("unit") not in WRITTEN: return Vector2i.ZERO
		seen[id] = true
		amount = _reduce(Vector2i(amount.x * normal, amount.y * actual))
	return amount


static func common_scale(left: int, right: int) -> int:
	@warning_ignore("integer_division")
	return left / _gcd(left, right) * right


static func _reduce(value: Vector2i) -> Vector2i:
	return value / _gcd(value.x, value.y)


static func _gcd(left: int, right: int) -> int:
	while right != 0:
		var remainder := left % right
		left = right
		right = remainder
	return maxi(left, 1)


static func group(rows: Array[Dictionary], bounds: Vector2i, actual: int, normal: int, id: int) -> Array[Dictionary]:
	if not ratio_valid(actual, normal) or bounds.x < 0 or bounds.y >= rows.size() or bounds.y - bounds.x + 1 != actual:
		return []
	var written := float(rows[bounds.x].get("beats", 0.0))
	var unit := roundi(written * GRID)
	if unit not in WRITTEN or not is_equal_approx(written * GRID, float(unit)): return []
	var result := rows.duplicate(true)
	for index in range(bounds.x, bounds.y + 1):
		var event: Dictionary = result[index]
		if event.has("tuplet_stack") or not is_equal_approx(float(event.beats), written): return []
		_apply(event, written, [{"id": id, "actual": actual, "normal": normal, "unit": unit}])
	return result


static func subdivide(rows: Array[Dictionary], index: int, actual: int, normal: int, id: int) -> Array[Dictionary]:
	if not ratio_valid(actual, normal) or index < 0 or index >= rows.size(): return []
	var event: Dictionary = rows[index]
	var parent_value := float(event.get("written_beats", event.beats))
	var written := parent_value / normal
	var unit := roundi(written * GRID)
	if unit not in WRITTEN or not is_equal_approx(written * GRID, float(unit)): return []
	if not is_equal_approx(parent_value * GRID, float(roundi(parent_value * GRID))): return []
	if int(roundi(parent_value * GRID)) not in WRITTEN: return []
	var stack: Array = event.get("tuplet_stack", []).duplicate(true)
	if stack.size() >= MAX_DEPTH: return []
	stack.append({"id": id, "actual": actual, "normal": normal, "unit": unit})
	var result := rows.duplicate(true)
	_apply(result[index], written, stack)
	for offset in range(1, actual):
		var rest := {"midi": -1}
		_apply(rest, written, stack)
		result.insert(index + offset, rest)
	return result


static func remove(rows: Array[Dictionary], index: int) -> Array[Dictionary]:
	if index < 0 or index >= rows.size(): return []
	var stack: Array = rows[index].get("tuplet_stack", [])
	if stack.is_empty(): return []
	var id: int = stack[0].id
	var result := rows.duplicate(true)
	for event: Dictionary in result:
		var chain: Array = event.get("tuplet_stack", [])
		if not chain.is_empty() and chain[0].id == id: _apply(event, float(event.written_beats), [])
	return result


static func selected_ratio(rows: Array[Dictionary], bounds: Vector2i) -> Vector2i:
	if bounds.x < 0 or bounds.x >= bounds.y or bounds.y >= rows.size(): return Vector2i.ZERO
	var chain: Array = rows[bounds.x].get("tuplet_stack", [])
	if chain.is_empty(): return Vector2i.ZERO
	var group: Dictionary = chain.front()
	if crosses(rows, bounds.x) or crosses(rows, bounds.y + 1): return Vector2i.ZERO
	for index in range(bounds.x, bounds.y + 1):
		var member: Array = rows[index].get("tuplet_stack", [])
		if member.is_empty() or member.front() != group: return Vector2i.ZERO
	return Vector2i(group.actual, group.normal)


static func change_ratio(rows: Array[Dictionary], bounds: Vector2i, actual: int, normal: int) -> Array[Dictionary]:
	if selected_ratio(rows, bounds).x != actual or not ratio_valid(actual, normal): return []
	var result := rows.duplicate(true)
	for index in range(bounds.x, bounds.y + 1):
		var event: Dictionary = result[index]
		var stack: Array = event.tuplet_stack
		stack[0].normal = normal
		_apply(event, float(event.written_beats), stack)
	return result


static func crosses(rows: Array[Dictionary], boundary: int) -> bool:
	if boundary <= 0 or boundary >= rows.size(): return false
	var before: Array = rows[boundary - 1].get("tuplet_stack", [])
	var after: Array = rows[boundary].get("tuplet_stack", [])
	return not before.is_empty() and not after.is_empty() and before[0].id == after[0].id


static func copy_rhythm(from: Dictionary, to: Dictionary) -> void:
	if not from.has("tuplet_stack"): return
	to.written_beats = from.written_beats
	to.tuplet_stack = from.tuplet_stack.duplicate(true)


static func remap_for_insertion(events: Array[Dictionary], destination: Array[Dictionary]) -> void:
	var next_id := 0
	for event: Dictionary in destination:
		for group: Dictionary in event.get("tuplet_stack", []): next_id = maxi(next_id, int(group.id))
	var ids := {}
	for event: Dictionary in events:
		for group: Dictionary in event.get("tuplet_stack", []):
			if not ids.has(group.id):
				next_id += 1
				ids[group.id] = next_id
			group.id = ids[group.id]


static func _apply(event: Dictionary, written: float, stack: Array) -> void:
	event.beats = written
	if stack.is_empty():
		event.erase("tuplet_stack")
		event.erase("written_beats")
		return
	event.written_beats = written
	event.tuplet_stack = stack.duplicate(true)
	var ticks := fraction(event)
	event.beats = float(ticks.x) / float(GRID * ticks.y)


## Verify groups stay inside their written bar and record both ends, including rests.
static func mark_lane(lane: Array, bars: Array, scale: int) -> bool:
	var open: Array[Dictionary] = []
	var seen := {}
	var at := 0
	var bar := 0
	for event: Dictionary in lane:
		var stack: Array = event.get("tuplet_stack", [])
		var shared := 0
		while shared < mini(open.size(), stack.size()) and open[shared].group == stack[shared]: shared += 1
		if not _close(open, shared, at): return false
		while bar < bars.size() and at >= int(bars[bar].start_units) + int(bars[bar].width_units): bar += 1
		if bar >= bars.size(): return false
		var bar_end := int(bars[bar].start_units) + int(bars[bar].width_units)
		var outer := 1.0
		for depth in stack.size():
			var group: Dictionary = stack[depth]
			if depth >= shared:
				var expected := float(group.unit * group.normal * scale) * outer
				if seen.has(group.id) or at + expected > bar_end + 0.00001: return false
				if depth == 0 and at % (3 * scale) != 0: return false
				seen[group.id] = true
				if not event.has("tuplet_starts"): event.tuplet_starts = []
				event.tuplet_starts.append(group.merged({"number": depth + 1}))
				open.append({"group": group, "start": at, "expected": expected, "last": event})
			open[depth].last = event
			outer *= float(group.normal) / float(group.actual)
		at += int(event.units)
	return _close(open, 0, at)


static func _close(open: Array[Dictionary], shared: int, end: int) -> bool:
	while open.size() > shared:
		var number := open.size()
		var closed: Dictionary = open.pop_back()
		if not is_equal_approx(float(end - int(closed.start)), float(closed.expected)): return false
		var last: Dictionary = closed.last
		if not last.has("tuplet_stops"): last.tuplet_stops = []
		last.tuplet_stops.append(number)
	return true
