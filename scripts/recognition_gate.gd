extends RefCounted
## Recognition owns native gate commands. The monitor pedal has a separate learner.
signal changed
signal configuration_changed(recalibrate: bool)

var automatic := true
var manual_db := -48.0
var margin_db := 18.0
var capture_active := false
var calibrating := false
var remaining_s := 0.0
var noise_floor_measured := false
var noise_floor_db := -80.0
var effective_db := -48.0
var _generation := 0
var _pending := false


func restore(config: ConfigFile) -> void:
	var mode: Variant = config.get_value("audio", "recognition_auto", true)
	automatic = mode if mode is bool else true
	manual_db = _value(config, "recognition_fixed_db", -48, -80, -12)
	margin_db = _value(config, "recognition_margin_db", 18, 3, 24)
	effective_db = manual_db


func _value(config: ConfigFile, key: String, fallback: float, low: float, high: float) -> float:
	var v: Variant = config.get_value("audio", key, fallback)
	return clampf(v, low, high) if (v is float or v is int) and is_finite(v) else fallback


func save(config: ConfigFile) -> void:
	config.set_value("audio", "recognition_auto", automatic)
	config.set_value("audio", "recognition_fixed_db", manual_db)
	config.set_value("audio", "recognition_margin_db", margin_db)


func settings() -> Array[Dictionary]:
	return [{"gate_db":manual_db, "automatic":automatic, "margin_db":margin_db}]


func set_capture_active(active: bool) -> void:
	if capture_active == active: return
	capture_active = active
	_generation = 0
	noise_floor_measured = false
	_pending = active and automatic
	calibrating = _pending
	remaining_s = 2.0 if calibrating else 0.0
	changed.emit()


func set_fixed(value: float) -> void:
	if automatic or calibrating or not is_finite(value): return
	manual_db = clampf(value, -80, -12)
	effective_db = manual_db
	configuration_changed.emit(false)
	changed.emit()


func set_margin(value: float) -> void:
	if not is_finite(value) or calibrating: return
	margin_db = clampf(value, 3, 24)
	configuration_changed.emit(false)
	changed.emit()


func set_automatic(enabled: bool) -> void:
	if automatic == enabled or (enabled and calibrating): return
	automatic = enabled
	if enabled and capture_active:
		learn_once()
		return
	_pending = false
	calibrating = false
	effective_db = manual_db
	configuration_changed.emit(false)
	changed.emit()


func learn_once() -> void:
	if not capture_active or calibrating: return
	calibrating = true
	_pending = true
	remaining_s = 2.0
	configuration_changed.emit(true)
	changed.emit()


func update_lane(lane: Dictionary) -> void:
	var gate: Dictionary = lane.get("noise_gate", {})
	if not capture_active or gate.is_empty() or gate.get("automatic", false) != automatic: return
	var generation := int(gate.get("calibration_id", 0))
	if generation < _generation or (_pending and generation <= _generation): return
	_generation = generation
	var requested := _pending
	_pending = false
	var was_learning := calibrating
	calibrating = gate.get("calibrating", false)
	remaining_s = gate.get("calibration_remaining_s", 0.0)
	noise_floor_measured = gate.get("noise_floor_measured", false)
	noise_floor_db = gate.get("noise_floor_db", -80.0)
	effective_db = gate.get("effective_db", manual_db)
	if not automatic and (requested or was_learning) and not calibrating and noise_floor_measured:
		manual_db = effective_db
	changed.emit()
