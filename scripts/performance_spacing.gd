extends RefCounted
## Display-only extra distance. The original clock/linear scale stay in Highway.
## A fixed cumulative curve avoids moving future notes backwards when density changes.
var _times := PackedFloat64Array()
var _extra := PackedFloat64Array()
var _slopes := PackedFloat64Array()


func configure(columns: Array[Dictionary], padding: float) -> void:
	_times.clear()
	_extra.clear()
	_slopes.clear()
	var accumulated := 0.0
	for i in columns.size():
		var column := columns[i]
		if i > 0:
			var previous := columns[i - 1]
			var required := float(previous.right_px) + float(column.left_px) + padding
			accumulated += maxf(0.0, required - float(column.base_gap))
		_times.append(float(column.seconds))
		_extra.append(accumulated)
		_slopes.append(0.0)
	# Monotone Hermite tangents: continuous velocity at every density boundary,
	# no oscillation/negative distance, constant spacing outside dense passages.
	for i in range(1, _times.size() - 1):
		var before := (_extra[i] - _extra[i - 1]) / (_times[i] - _times[i - 1])
		var after := (_extra[i + 1] - _extra[i]) / (_times[i + 1] - _times[i])
		if before > 0.0 and after > 0.0:
			_slopes[i] = 2.0 * before * after / (before + after)


func extra_at(seconds: float) -> float:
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
