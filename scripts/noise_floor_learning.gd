extends RefCounted
## Monitor pedal only. Sample the input meter without configuring the native recognizer.
signal changed

var automatic := false
var manual_db := -48.0
var margin_db := 10.0
var capture_active := false
var calibrating := false
var noise_floor_measured := false
var noise_floor_db := -80.0
var effective_db := -48.0
var remaining_s := 0.0
var _chain: RefCounted
var _target_id := ""
var _levels: Array[float] = []
var _last_time := -1.0
var _stable_seconds := 0.0
var _last_level := INF
var _last_threshold_update := 0


func _init(chain: RefCounted) -> void:
	_chain = chain


func settings() -> Array[Dictionary]:
	return [{"gate_db": manual_db, "automatic": automatic, "margin_db": margin_db}]


func set_capture_active(active: bool) -> void:
	if capture_active == active: return
	capture_active = active
	if not active:
		# A new device/stream never starts an unrequested quiet countdown.
		automatic = false
		calibrating = false
		noise_floor_measured = false
		remaining_s = 0
		_levels.clear()
		_target_id = ""
	changed.emit()


func learn_once(id: String) -> void:
	_start_learning(id, false)


func set_automatic(enabled: bool, id: String) -> void:
	if enabled:
		if not automatic: _start_learning(id, true)
		else: select_gate(id)
	else:
		if not automatic and not calibrating: return
		automatic = false
		manual_db = effective_db
		calibrating = false
		remaining_s = 0
		changed.emit()


func _start_learning(id: String, tracking: bool) -> void:
	var node: Dictionary = _chain.get_node(id)
	if not capture_active or node.get("type") != "gate": return
	_target_id = id
	automatic = tracking
	calibrating = true
	remaining_s = 2
	_levels.clear()
	_last_time = -1.0
	_stable_seconds = 0.0
	_last_level = INF
	changed.emit()


func select_gate(id: String) -> void:
	if not automatic or calibrating or id == _target_id: return
	if _chain.get_node(id).get("type") != "gate": return
	_target_id = id
	if noise_floor_measured: _apply_threshold(true)


func set_margin(value: float) -> void:
	if not is_finite(value): return
	var bounded := clampf(value, 3, 24)
	if is_equal_approx(bounded, margin_db): return
	margin_db = bounded
	if noise_floor_measured and not calibrating and not automatic:
		manual_db = clampf(noise_floor_db + margin_db, -80, -12)
		effective_db = manual_db
		_apply_threshold(true)
	changed.emit()


func update_monitor(lane: Dictionary, now: float) -> void:
	if not capture_active or not (calibrating or automatic): return
	var db := float(lane.get("rms_db", NAN))
	if not is_finite(db) or now <= _last_time: return
	var dt := clampf(now - _last_time, 0, .15) if _last_time >= 0 else 0.0
	_last_time = now
	var completed := false
	if calibrating:
		_levels.append(db)
		remaining_s = maxf(0, remaining_s - dt)
		if remaining_s > .00001:
			changed.emit()
			return
		_levels.sort()
		noise_floor_db = _levels[int((_levels.size() - 1) * .2)]
		_levels.clear()
		remaining_s = 0
		calibrating = false
		completed = true
		noise_floor_measured = true
	else:
		if lane.get("pitch_stable", false) or float(lane.get("frequency", 0)) > 0 or not lane.get("active_midis", []).is_empty():
			_last_level = INF
			_stable_seconds = 0
			return
		_stable_seconds = _stable_seconds + dt if absf(db - _last_level) <= 3 else 0.0
		_last_level = db
		if db > noise_floor_db and _stable_seconds < .5: return
		noise_floor_db = lerpf(noise_floor_db, db, 1.0 - exp(-dt / (3.0 if db <= noise_floor_db else .8)))
	effective_db = clampf(noise_floor_db + margin_db, -80, -12)
	manual_db = effective_db
	_apply_threshold(completed)
	changed.emit()


func _apply_threshold(immediate: bool) -> void:
	if _target_id.is_empty(): return
	var node: Dictionary = _chain.get_node(_target_id)
	if node.get("type") != "gate":
		_target_id = ""
		return
	# Pedal threshold uses its existing 1 dB UI steps. Do not rebuild a whole
	# audio chain for every small floor fluctuation or every incoming frame.
	var value := clampf(roundf(effective_db), -80, -6)
	var now := Time.get_ticks_msec()
	if not immediate and now - _last_threshold_update < 250: return
	if is_equal_approx(float(node.params.threshold_db), value): return
	_last_threshold_update = now
	_chain.set_parameter(_target_id, "threshold_db", value)
