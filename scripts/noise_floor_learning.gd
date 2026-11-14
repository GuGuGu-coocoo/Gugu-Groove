extends RefCounted
## One input's shared recognition gate; the editor supplies the learning target.
signal changed
signal configuration_changed(recalibrate: bool)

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
var _awaiting_sample := false
var _last_calibration_id := 0
var _requested_after_id := 0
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
		_awaiting_sample = false
		_last_calibration_id = 0
		_requested_after_id = 0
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
		_awaiting_sample = false
		configuration_changed.emit(false)
		changed.emit()


func _start_learning(id: String, tracking: bool) -> void:
	var node: Dictionary = _chain.get_node(id)
	if not capture_active or node.get("type") != "gate": return
	_target_id = id
	automatic = tracking
	calibrating = true
	remaining_s = 2
	_awaiting_sample = true
	_requested_after_id = _last_calibration_id
	configuration_changed.emit(true)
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
	configuration_changed.emit(false)
	changed.emit()


func update_lane(lane: Dictionary) -> void:
	var gate: Dictionary = lane.get("noise_gate", {})
	if gate.is_empty() or bool(gate.get("automatic", false)) != automatic: return
	var calibration_id := int(gate.get("calibration_id", 0))
	var sampling := bool(gate.get("calibrating", false))
	# The client keeps only the newest telemetry frame. A completed newer
	# generation is sufficient even if every in-progress frame was coalesced.
	if _awaiting_sample and calibration_id <= _requested_after_id: return
	_last_calibration_id = calibration_id
	calibrating = sampling
	remaining_s = float(gate.get("calibration_remaining_s", 0)) if sampling else 0.0
	noise_floor_measured = bool(gate.get("noise_floor_measured", false))
	effective_db = float(gate.get("effective_db", manual_db))
	var completed := _awaiting_sample and not sampling and noise_floor_measured
	if completed: _awaiting_sample = false
	if noise_floor_measured:
		noise_floor_db = float(gate.get("noise_floor_db", -80))
		# Native one-shot learning owns the exact fixed threshold after completion.
		if automatic: manual_db = effective_db
		elif completed: manual_db = float(gate.get("manual_db", effective_db))
		if completed or automatic: _apply_threshold(completed)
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
