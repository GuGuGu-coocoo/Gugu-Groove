extends RefCounted
## Confirms when a public single-note onset is a semitone crossing of an older attack.

const MIN_OLD_ATTACK_SECONDS := 0.100
const PATH_MAX_GAP_SECONDS := 0.018
const PATH_MIN_STEP := 0.014
const PATH_MAX_STEP := 0.38
const PATH_MIN_STEPS := 3
const PATH_MIN_DISTANCE := 0.28
const PATH_MAX_AGE_SECONDS := 0.046

var _alias_key := ""
var _alias_midi := -1
var _peak_floor := 0.0
var _rms_floor := 0.0
var _peak_time := 0.0
var _path_time := 0.0
var _path_value := 0.0
var _path_start := 0.0
var _path_steps := 0
var _path_direction := 0.0
var _proof_time := 0.0
var _proof_start := 0.0
var _proof_end := 0.0


func clear() -> void:
	_alias_key = ""
	_alias_midi = -1
	_peak_floor = 0.0
	_peak_time = 0.0
	_path_time = 0.0
	_proof_time = 0.0


func observe(pitch: Dictionary, prior: Dictionary, gate_open: bool) -> void:
	if not gate_open:
		clear()
		return
	var same_capture: bool = pitch.get("session_id") == prior.get("session_id") \
			and pitch.get("discontinuities") == prior.get("discontinuities")
	if not same_capture: clear()
	var same_attack: bool = same_capture and pitch.get("onset_id") == prior.get("onset_id")
	var onset := float(pitch.get("onset_host_seconds", 0.0))
	_observe_peak(pitch, prior, onset, same_attack)
	_observe_path(pitch, onset, same_attack)


func blocks_edge(evidence: Dictionary, packet: Dictionary, midi: int, prior: Dictionary, attacked_midis: Callable) -> bool:
	if prior.get("session_id", "") != evidence.capture_session or int(prior.get("discontinuities", -1)) != int(evidence.epoch): return false
	var origin := float(evidence.onset_host_seconds)
	var previous := float(prior.get("onset_host_seconds", 0.0))
	var source := float(packet.get("source_host_seconds", 0.0))
	var sample := float(prior.get("sample_host_seconds", 0.0))
	var measured := bool(prior.get("recognition_measured", false))
	if _peak_time >= origin and _peak_time - origin <= 0.060 and absf(source - _peak_time) <= 0.025: return false
	if _alias_key == evidence.key and _alias_midi == midi:
		if not measured: return true
		if absf(origin - previous) <= 0.045 and attacked_midis.call(prior).has(midi): return false
		# A later spectrum can simply be the held string settling on the target.
		# Retry with the original source frontier, within the same short window.
		return not _has_stationary_voice(prior, midi, origin, previous, sample, source)
	if not measured or prior.get("analysis_profile", "") != "pitch_motion": return false
	if previous <= 0.0 or origin - previous < 0.120 or source <= 0.0 or absf(source - sample) > 0.035 \
			or _proof_time <= previous or absf(source - _proof_time) > PATH_MAX_AGE_SECONDS: return false
	var attacked: Array[int] = attacked_midis.call(prior)
	if attacked.size() != 1 or absi(attacked[0] - midi) != 1: return false
	var lead: Dictionary = prior.get("lead_observation", {})
	var observed := float(lead.get("observed_host_seconds", 0.0))
	var frequency := float(lead.get("frequency", 0.0))
	if lead.get("source", "") != "mpm" or not is_finite(frequency) or frequency <= 0.0 or observed <= previous \
			or observed > sample + 0.000001 or sample - observed > 0.035: return false
	var value := _frequency_midi(frequency)
	if absf(value - midi) > 0.65 or absf(value - attacked[0]) < 0.25: return false
	if absf(_proof_start - attacked[0]) > 0.50 or absf(_proof_end - midi) > 0.55 \
			or signf(_proof_end - _proof_start) != signf(midi - attacked[0]): return false
	if _has_stationary_voice(prior, midi, origin, previous, sample, source): return false
	_alias_key = evidence.key
	_alias_midi = midi
	return true


func _observe_peak(pitch: Dictionary, prior: Dictionary, onset: float, same_attack: bool) -> void:
	var peak := float(pitch.get("peak", 0.0))
	var rms := float(pitch.get("rms_db", -120.0))
	var sample := float(pitch.get("sample_host_seconds", 0.0))
	if sample - onset < MIN_OLD_ATTACK_SECONDS or not is_finite(peak) or not is_finite(rms) or peak <= 0.0:
		_peak_floor = 0.0
		_peak_time = 0.0
		return
	if _peak_floor <= 0.0 or not same_attack or sample - float(prior.get("sample_host_seconds", 0.0)) > 0.035:
		_peak_floor = peak
		_rms_floor = rms
		_peak_time = 0.0
		return
	# Track decay promptly while retaining brief simultaneous peak and RMS rises.
	if peak >= 1.25 * _peak_floor and rms >= _rms_floor + 1.0: _peak_time = sample
	_peak_floor = minf(peak, lerpf(_peak_floor, peak, 0.10))
	_rms_floor = minf(rms, lerpf(_rms_floor, rms, 0.10))


func _observe_path(pitch: Dictionary, onset: float, same_attack: bool) -> void:
	var lead: Dictionary = pitch.get("lead_observation", {})
	var time := float(lead.get("observed_host_seconds", 0.0))
	var frequency := float(lead.get("frequency", 0.0))
	if lead.get("source", "") != "mpm" or not is_finite(frequency) or frequency <= 0.0 or time - onset < MIN_OLD_ATTACK_SECONDS:
		_path_time = 0.0
		_proof_time = 0.0
		return
	var elapsed := time - _path_time
	var value := _frequency_midi(frequency)
	if elapsed > PATH_MAX_GAP_SECONDS or _path_time == 0.0 or not same_attack:
		_path_steps = 0
		_proof_time = 0.0
	elif elapsed <= 0.0: return
	else:
		var step := value - _path_value
		var magnitude := absf(step)
		if magnitude < PATH_MIN_STEP or magnitude > PATH_MAX_STEP:
			_path_steps = 0
			if magnitude > PATH_MAX_STEP: _proof_time = 0.0
		else:
			var direction := signf(step)
			if _path_steps == 0 or _path_direction != direction:
				_path_start = _path_value
				_path_steps = 0
				_path_direction = direction
			_path_steps += 1
			if _path_steps >= PATH_MIN_STEPS and absf(value - _path_start) >= PATH_MIN_DISTANCE:
				_proof_time = time
				_proof_start = _path_start
				_proof_end = value
	_path_value = value
	_path_time = time


static func _has_stationary_voice(prior: Dictionary, midi: int, origin: float, previous: float, sample: float, source: float) -> bool:
	if absf(source - sample) > 0.020: return false
	# A weak new pick can establish a stationary voice without opening a native onset.
	for voice: Dictionary in prior.get("notes", []):
		var observed := float(voice.get("observed_host_seconds", 0.0))
		if int(voice.midi) == midi and voice.get("stable", false) and float(voice.get("confidence", 0.0)) >= 0.90 \
				and int(voice.get("harmonic_support", 0)) >= 3 and absf(float(voice.get("cents", INF))) <= 25.0 \
				and observed >= previous + 0.120 and observed >= origin and observed <= sample + 0.000001 \
				and sample - observed <= 0.025: return true
	return false


static func _frequency_midi(frequency: float) -> float:
	return 69.0 + 12.0 * log(frequency / 440.0) / log(2.0)
