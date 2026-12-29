extends RefCounted
## Standard tuning. A single pickup reports pitch, not a physical string.
const Navigation = preload("res://scripts/note_navigation.gd")
const PICKS := {47:"slam_jump", 50:"slam_drop", 52:"heal", 53:"drop", 54:"dodge",
	61:"parry", 63:"jump", 64:"light", 65:"heavy"}
const LEFT := 57
const RIGHT := 59
const GUARD := 62
const LEGATO := [71, 73]
const SCORE := [47, 50, 52, 53, 54, LEFT, RIGHT, 61, GUARD, 63, 64, 65, 71, 73]

var direction := 0
var guarding := false
var gate := -60.0
var _last_id := 0
var _previous := -1
var _changed := 0.0
var _last_legato_sample := 0.0
var _session := ""


func release() -> void:
	direction = 0
	guarding = false
	_previous = -1


# Compare the measured fundamental with the control score before any
# motion prediction. Never pull a neighbouring fret into the score.
func _target(p: Dictionary) -> int:
	var hz := float(p.get("raw_frequency", p.get("frequency", 0.0)))
	var pitch := 69.0 + 12.0 * log(hz / 440.0) / log(2.0) if hz > 0 else float(p.get("midi", -1))
	for target: int in SCORE:
		if absf(pitch - target) < 0.5: return target
	return -1


func read(p: Dictionary, now: float) -> String:
	if p.get("attack_revision_only", false): return ""
	if _session != str(p.get("session_id", "")):
		_session = str(p.get("session_id", ""))
		_last_id = 0
		release()
	var observed := int(p.get("raw_midi", p.get("midi", -1)))
	if float(p.get("rms_db", -120)) < gate or p.get("noise_gate", {}).get("calibrating", false):
		release()
		return ""
	var midi := _target(p)
	# A pitch window spanning 7h9 or 9p7 can briefly report fret 8.
	if _previous in LEGATO and midi < 0 and observed in [-1, 72] and now - _last_legato_sample <= 0.045:
		return ""
	var stable := bool(p.get("pitch_stable", false))
	var id := int(p.get("onset_id", 0))
	if midi < 0:
		if stable: _last_id = maxi(_last_id, id)
		release()
		return ""
	direction = int(midi == RIGHT) - int(midi == LEFT) if stable else 0
	guarding = stable and midi == GUARD
	if not stable: return ""
	if midi in LEGATO:
		_last_legato_sample = now
		var combo := _previous in LEGATO and _previous != midi
		var elapsed := now - _changed
		if midi != _previous: _changed = now
		_previous = midi
		_last_id = maxi(_last_id, id)
		if combo and elapsed >= 0.035 and elapsed <= 0.55: return "flurry"
		return ""
	_previous = -1
	if not p.get("recognition_measured", true): return ""
	var age := Navigation.onset_age_ms(p)
	if id <= _last_id or age < 0 or age > 180: return ""
	_last_id = id
	return PICKS.get(midi, "")
