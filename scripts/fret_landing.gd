extends RefCounted
## An additional, causal witness for single, short, linked slides.
## Per-route state. All coordinates use the packet's available-sample clock.

const Model = preload("res://scripts/fret_landing_model.gd")
const LIMIT := 96
const T := 0
const PITCH := 1
const CLARITY := 2
const LEVEL := 3
const CREST := 4
const ATTACK := 5
const STABLE := 6
const POLY := 7

var _points: Array[PackedFloat64Array] = []
var _start := 0
var _size := 0
var _anchored := 0
var _arrived := 0
var _last := -1
var _departed := -1
var _simultaneous := 0
var proof_usec := -1


func _init() -> void:
	_points.resize(LIMIT)


func _reset() -> void:
	_start = 0
	_size = 0
	_anchored = 0
	_arrived = 0
	_last = -1
	_departed = -1
	_simultaneous = 0
	proof_usec = -1


func _at(i: int) -> PackedFloat64Array:
	return _points[(_start + i) % LIMIT]


func _median_level(lo: int, hi: int) -> float:
	var levels := PackedFloat64Array()
	for k in range(lo, hi + 1):
		levels.append(_at(k)[LEVEL])
	levels.sort()
	return (levels[(levels.size() - 1) >> 1] + levels[levels.size() >> 1]) / 2.0


func _deviation(total: float, squares: float, count: int) -> float:
	return sqrt(maxf(0.0, (squares - total * total / count) / count))


func _describe(span: float) -> PackedFloat64Array:
	var i := _size - 1
	while i > 0 and _at(i)[PITCH] >= span * 0.25: i -= 1
	var j := i
	while j + 1 < _size and _at(j)[PITCH] < span * 0.75: j += 1
	var lo := maxi(0, i - 3)
	var hi := mini(_size - 1, j + 3)
	var reference := _median_level(maxi(0, i - 4), i)
	var low := _at(lo)[LEVEL]
	var high := low
	var x := PackedFloat64Array()
	x.resize(25)
	x[0] = (_at(j)[T] - _at(i)[T]) * 0.001
	x[1] = -INF
	x[22] = -INF
	x[23] = INF
	var change := 0.0
	var squares := 0.0
	for k in range(lo, hi + 1):
		var p := _at(k)
		var u := p[PITCH] / span
		x[3] += float(u > 0.25 and u < 0.75)
		x[4] = maxf(x[4], 1.0 - p[CLARITY])
		x[5] += 1.0 - p[CLARITY]
		low = minf(low, p[LEVEL])
		high = maxf(high, p[LEVEL])
		if p[ATTACK] != _at(lo)[ATTACK]: x[10] = 1.0
		x[11] += p[STABLE]
		x[12] = maxf(x[12], p[POLY])
		x[14] += absf(p[PITCH] - roundf(p[PITCH]))
		x[24] = maxf(x[24], p[CREST])
		if k == lo: continue
		var last := _at(k - 1)
		var dt := (p[T] - last[T]) * 0.001
		var step := p[PITCH] - last[PITCH]
		var db := p[LEVEL] - last[LEVEL]
		x[1] = maxf(x[1], step / dt)
		x[2] = maxf(x[2], absf(step) / span)
		change += db
		squares += db * db
		x[15] += absf(step) / span
		x[17] = maxf(x[17], dt)
		x[22] = maxf(x[22], db)
		x[23] = minf(x[23], db)
	x[9] = _deviation(change, squares, hi - lo)
	var total := 0.0
	var power := 0.0
	var count := 0
	for k in range(i, -1, -1):
		var p := _at(k)
		if p[T] < _at(i)[T] - 80000.0: break
		total += p[PITCH]
		power += p[PITCH] * p[PITCH]
		x[21] += 1.0 - p[CLARITY]
		count += 1
	for col in [5, 11, 14]: x[col] /= hi - lo + 1
	x[7] = high - reference
	x[8] = high - low
	x[18] = _deviation(total, power, count)
	x[20] = _median_level(_size - 3, _size - 1) - reference
	x[21] /= count
	return x


func observe(a: int, b: int, pitch: Dictionary, usec: int) -> void:
	if _last >= 0 and (usec <= _last or usec - _last > 65000): _reset()
	var hz := float(pitch.get("raw_frequency", 0.0))
	var clarity := float(pitch.get("clarity", 0.0))
	if not (hz >= 60 and hz <= 1650 and clarity >= 0.52 and pitch.get("timestamp_valid", false)):
		_arrived = 0
		return
	var span := absf(float(b - a))
	var u := (69.0 + 12.0 * log(hz / 440.0) / log(2.0) - a) * signi(b - a)
	if u < -0.85 or u > span + 0.85:
		_arrived = 0
		return
	_last = usec
	if _size == LIMIT:
		_start = (_start + 1) % LIMIT
		_size -= 1
	var db := float(pitch.get("rms_db", -120))
	var crest := float(pitch.get("peak", 0.0)) / (pow(10.0, db / 20.0) + 1e-7)
	_points[(_start + _size) % LIMIT] = PackedFloat64Array([usec, u, clarity, db, crest,
		int(pitch.get("onset_id", 0)), int(pitch.get("pitch_stable", false)), int(pitch.get("polyphony_count", 0))])
	_size += 1
	if absf(u) <= 0.34:
		_anchored = mini(3, _anchored + 1)
		# A target already co-sounding while the lead is still at the
		# origin must not be mistaken for an arrival. Do not count the
		# two estimates overlapping only at the moving fret.
		var active := PackedInt32Array(pitch.get("active_midis", []))
		if active.has(a) and active.has(b):
			_simultaneous = mini(3, _simultaneous + 1)
		else:
			_simultaneous = 0
		_departed = usec
		_arrived = 0
	elif _anchored == 3 and usec > _departed and usec - _departed <= 400000 and absf(u - span) < 0.37:
		_arrived += 1
		if _arrived == 4 and _simultaneous < 3 and _at(0)[T] <= _departed:
			var x := _describe(span)
			if x[0] >= 22.0 and x[1] < 0.095 and x[4] < 0.23 and x[8] < 9.0: return
			if Model.logit(x) >= log(99.0) and x[17] <= 30.0 and x[7] < 6.0: proof_usec = usec
	else:
		_arrived = 0
