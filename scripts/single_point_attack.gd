extends RefCounted
## Join a measured waveform attack to a newly growing, independently identified voice.

const FastAttack = preload("res://scripts/fast_attack_route.gd")
const SlidePitch = preload("res://scripts/slide_pitch_tracker.gd")

var _samples: Array[Array] = []
var _session := ""
var _epoch := -1
var _target := -1
var _point: Dictionary = {}
var _blocked_origin := -INF
var _blocked_native_origin := -INF
var _lead_frames: Array[Array] = []
var _lead_frontier := 0


func clear() -> void:
	_samples.clear()
	_point = {}
	_session = ""
	_epoch = -1
	_target = -1
	_blocked_origin = -INF
	_blocked_native_origin = -INF
	_lead_frames.clear()
	_lead_frontier = 0


func remember(point: Dictionary) -> void:
	var similarity := float(point.reference_similarity)
	var coverage := float(point.get("coverage", 0.0))
	var attack := float(point.get("attack", 0.0))
	if _target < 0 or point.session_id != _session or int(point.get("discontinuities", 0)) != _epoch: return
	var origin := float(point.onset_host_seconds)
	if absf(origin - _blocked_origin) <= .006 or absf(origin - _blocked_native_origin) <= .030: return
	if similarity < .77 or coverage < .35 or attack < .38 or float(point.get("strength", 0.0)) < .40: return
	if float(point.get("competing", INF)) > .20 or similarity * sqrt(coverage * attack) < .39: return
	_point = point


func reject(origin: float) -> void:
	_blocked_origin = origin
	_point = {}


func observe(pitch: Dictionary, target: int) -> Dictionary:
	var session := str(pitch.get("session_id", ""))
	if session.is_empty(): return {}
	var epoch := int(pitch.get("discontinuities", 0))
	if session != _session or epoch != _epoch or target != _target:
		clear()
		_session = session
		_epoch = epoch
		_target = target
	var sample := float(pitch.get("sample_host_seconds", 0.0))
	if sample <= 0.0: return {}
	_record_lead(pitch, sample)
	var seen := sample
	var level := -INF
	var confidence := 0.0
	var adjacent_level := -INF
	for voice: Dictionary in pitch.get("notes", []):
		var midi := int(voice.midi)
		if absi(midi - target) > 1 or absf(float(voice.get("cents", INF))) > 37.0: continue
		var observed := float(voice.get("observed_host_seconds", 0.0))
		var db := float(voice.get("level_db", -INF))
		if observed > sample + .000001 or sample - observed > .035 or not is_finite(db): continue
		if midi != target:
			if voice.get("stable", false): adjacent_level = maxf(adjacent_level, db)
		elif voice.get("source", "") == "sparse_template":
			seen = observed
			level = db
			if voice.get("stable", false): confidence = float(voice.get("confidence", 0.0))
	if _samples.is_empty() or seen > float(_samples[-1][0]):
		_samples.append([seen, level])
	while not _samples.is_empty() and sample - float(_samples[0][0]) > .180:
		_samples.pop_front()
	var native_origin := float(pitch.get("onset_host_seconds", 0.0))
	var origin := float(_point.get("onset_host_seconds", native_origin))
	var point_sample := float(_point.get("sample_host_seconds", native_origin))
	if not _point.is_empty() and sample - point_sample > .095:
		_point = {}
		return {}
	if origin <= 0.0 or sample < point_sample: return {}
	var model: Dictionary = pitch.get("causal_model", {})
	var model_end := float(model.get("source_end_host_seconds", 0.0))
	var current_model: bool = model.get("available", false) and model_end >= origin and model_end <= sample + .000001 and sample - model_end <= .045
	var present := PackedInt32Array(model.get("present_midis", [])) if current_model else PackedInt32Array()
	if absf(origin - native_origin) <= .030 and sample - native_origin <= .116:
		if FastAttack.has_established_rival(pitch, [target]) or _has_growing_rival(pitch, target, origin, sample, level, present):
			# The raw candidate list may later drop a real extra from this
			# strum. That does not renew the waveform attack's eligibility.
			if not _point.is_empty(): _blocked_origin = origin
			_blocked_native_origin = native_origin
			_point = {}
			return {}
		if FastAttack.has_strong_contradiction(pitch, [target], origin, false): return {}
	if _point.is_empty(): return {}
	if confidence < .69 or adjacent_level >= level or seen < origin + .015 or sample - origin < .035: return {}
	if not present.has(target) or PackedInt32Array(model.get("rejected_harmonic_midis", [])).has(target): return {}
	if _crosses_target(target, sample):
		reject(origin)
		return {}
	# Use the trough around the measured waveform attack, including a fresh
	# voice first emerging from below the sparse spectrum's observation level.
	var preceding := 0
	var trough := INF
	var near_level := NAN
	var first_absent := INF
	var last_absent := -INF
	for old in _samples:
		var time := float(old[0])
		if time < origin - .058 or time > origin + .020 or time >= seen - .009: continue
		var db := float(old[1])
		if time < origin - .008:
			preceding += 1
			if time >= origin - .033 and is_finite(db): near_level = db
		if is_finite(db):
			trough = minf(trough, db)
		else:
			first_absent = minf(first_absent, time)
			last_absent = maxf(last_absent, time)
	if preceding < 2: return {}
	if is_finite(near_level) and near_level > level - 5.0: return {}
	if is_finite(trough):
		if trough > level - 7.0: return {}
	elif last_absent - first_absent < .015:
		return {}
	var result := _point.duplicate()
	result["sample_host_seconds"] = sample
	result["decision_host_seconds"] = maxf(float(_point.get("decision_host_seconds", point_sample)),
		float(pitch.get("decision_host_seconds", sample)))
	# The waveform origin and the native origin can differ when a soft
	# string takes time to emerge. Preserve both timestamps and record the
	# native identity only when this same packet actually measured the pitch.
	if absf(origin - native_origin) <= .050 and int(pitch.get("onset_id", 0)) > 0 \
			and pitch.get("recognition_measured", false) and PackedInt32Array(pitch.get("onset_notes", [])).has(target) \
			and pitch.get("onset_method", "") in ["energy_rise", "band_novelty"]:
		result["native_onset_alias"] = int(pitch.onset_id)
	return result


func _record_lead(pitch: Dictionary, sample: float) -> void:
	while not _lead_frames.is_empty() and sample - float(_lead_frames[0][0]) > .052:
		_lead_frames.pop_front()
	var lead: Dictionary = pitch.get("lead_observation", {})
	var frame := int(lead.get("source_end_frame", 0))
	var at := float(lead.get("observed_host_seconds", 0.0))
	var hz := float(lead.get("frequency", 0.0))
	if lead.get("source") != "mpm" or frame <= _lead_frontier or not is_finite(hz) or hz <= 0.0: return
	if float(pitch.get("clarity", 0.0)) < SlidePitch.ENDPOINT_CLARITY or not is_finite(at) or at <= 0.0: return
	if at > sample + .000001 or sample - at > .020: return
	if not _lead_frames.is_empty() and at <= float(_lead_frames[-1][0]): return
	_lead_frontier = frame
	_lead_frames.append([at, 69.0 + 12.0 * log(hz / 440.0) / log(2.0)])


func _crosses_target(target: int, sample: float) -> bool:
	if _lead_frames.size() < 4 or sample - float(_lead_frames[-1][0]) > .016: return false
	# A long-lived fundamental passing through the pitch is physically
	# different from a new attack settling at that pitch.
	var start := _lead_frames.size() - 1
	var last := _lead_frames[-1]
	var direction := signf(float(last[1]) - float(_lead_frames[-2][1]))
	while start > 0:
		var before := _lead_frames[start - 1]
		var after := _lead_frames[start]
		var delta := (float(after[1]) - float(before[1])) * direction
		if float(after[0]) - float(before[0]) > .018 or delta < .04 or delta > .39: break
		start -= 1
	var first := _lead_frames[start]
	return _lead_frames.size() - start >= 4 and float(last[0]) - float(first[0]) >= .014 \
		and (target - float(first[1])) * direction >= .15 and (float(last[1]) - target) * direction >= .15


static func _has_growing_rival(pitch: Dictionary, target: int, origin: float, sample: float,
		target_level: float, present: PackedInt32Array) -> bool:
	var onset := int(pitch.get("onset_id", 0))
	var target_peak := target_level
	var rival_peak := -INF
	for voice: Dictionary in pitch.get("onset_candidates", []):
		if int(voice.get("onset_id", 0)) != onset: continue
		var midi := int(voice.midi)
		if midi == target:
			target_peak = maxf(target_peak, float(voice.get("peak_level_db", -INF)))
		elif present.has(midi) and voice.get("fundamental_growth", false) and int(voice.get("growth_hops", 0)) >= 3:
			var last := float(voice.get("last_observed_host_seconds", 0.0))
			if last >= origin and last <= sample + .000001:
				rival_peak = maxf(rival_peak, float(voice.get("peak_level_db", -INF)))
	return is_finite(target_peak) and is_finite(rival_peak) and rival_peak >= target_peak - 10.0
