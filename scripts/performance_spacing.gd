@tool
extends RefCounted
## Horizontal display distances from the spacing requirements of written columns.

var _base_speed := 0.0
var _times := PackedFloat64Array()
var _extra := PackedFloat64Array()
var _slopes := PackedFloat64Array()


static func minimum_speed(columns: Array[Dictionary], padding: float) -> float:
	var speed := 0.0
	for index in range(1, columns.size()):
		var previous := columns[index - 1]
		var current := columns[index]
		var gap := float(current.seconds) - float(previous.seconds)
		if gap <= 0.0: continue
		var clearance := float(previous.right_px) + float(current.left_px) + padding
		speed = maxf(speed, clearance / gap)
	return speed


func configure(columns: Array[Dictionary], padding: float, base_speed: float,
		secondary_columns: Array[Dictionary] = [], secondary_padding := 0.0) -> void:
	_base_speed = base_speed
	_times.clear()
	_extra.clear()
	_slopes.clear()
	var limits := {}
	_add_limits(columns, padding, limits)
	_add_limits(secondary_columns, secondary_padding, limits)
	var times := limits.keys()
	times.sort()
	# Impose the clearance for each pair of adjacent columns in either row.
	# Both rows share one curve without adding their separate clearances.
	var distances := {}
	var accumulated := 0.0
	for seconds: float in times:
		for limit: Array in limits[seconds]:
			accumulated = maxf(accumulated, float(distances[limit[0]]) + float(limit[1]))
		distances[seconds] = accumulated
		_times.append(seconds)
		_extra.append(accumulated)
		_slopes.append(0.0)
	# Monotone Hermite tangents keep the visual speed continuous and return
	# to the base speed where the score has enough room.
	for index in range(1, _times.size() - 1):
		var before := (_extra[index] - _extra[index - 1]) / (_times[index] - _times[index - 1])
		var after := (_extra[index + 1] - _extra[index]) / (_times[index + 1] - _times[index])
		if before > 0.0 and after > 0.0:
			_slopes[index] = 2.0 * before * after / (before + after)


func _add_limits(columns: Array[Dictionary], padding: float, limits: Dictionary) -> void:
	for index in range(1, columns.size()):
		var previous := columns[index - 1]
		var current := columns[index]
		var first := float(previous.seconds)
		var last := float(current.seconds)
		if last <= first: continue
		var required := float(previous.right_px) + float(current.left_px) + padding
		var deficit := required - (last - first) * _base_speed
		if deficit <= 0.0: continue
		if not limits.has(first): limits[first] = []
		if not limits.has(last): limits[last] = []
		limits[last].append([first, deficit])


func distance_at(seconds: float) -> float:
	return seconds * _base_speed + _extra_at(seconds)


func _extra_at(seconds: float) -> float:
	if _times.is_empty() or seconds <= _times[0]: return 0.0
	if seconds >= _times[-1]: return _extra[-1]
	var low := 0
	var high := _times.size() - 1
	while low + 1 < high:
		@warning_ignore("integer_division")
		var middle := (low + high) / 2
		if _times[middle] <= seconds: low = middle
		else: high = middle
	var span := _times[high] - _times[low]
	var t := (seconds - _times[low]) / span
	var t2 := t * t
	var t3 := t2 * t
	return (2.0 * t3 - 3.0 * t2 + 1.0) * _extra[low] \
		+ (t3 - 2.0 * t2 + t) * span * _slopes[low] \
		+ (-2.0 * t3 + 3.0 * t2) * _extra[high] \
		+ (t3 - t2) * span * _slopes[high]
