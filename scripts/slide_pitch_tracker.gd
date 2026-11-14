extends RefCounted
## Measured pitch path for a linked, same-string slide and its playing feedback.

const PREVIEW_USEC := 1400000
const RELEASE_USEC := 350000
const SAMPLE_GAP_USEC := 90000
const MOVING_CLARITY := 0.75
const ENDPOINT_CLARITY := 0.90
const ORIGIN_TOLERANCE := 0.45
const ARRIVAL_CENTS := 22.0
const ARRIVAL_HOLD_USEC := 18000
const ATTACK_TRANSITION_SEC := 0.040
const FLASH_USEC := 300000

var _routes: Array[Dictionary] = []
var _states := {}
var _cursor := 0
var _last_packet := -1
var _session := ""
var _epoch := -1


func configure(notes: Array[Dictionary]) -> void:
	_routes.clear()
	_cursor = 0
	clear_evidence()
	# Source IDs repeat on written repeats. Resolve to the adjacent note in the
	# same unfolded staff/voice/string occurrence, not a song-global source ID.
	var following := {}
	for i in range(notes.size() - 1, -1, -1):
		var origin := notes[i]
		var lane := Vector3i(int(origin.get("staff_id", 0)), int(origin.get("source_voice_index", 0)), int(origin.string))
		var target: Dictionary = following.get(lane, {})
		following[lane] = origin
		if target.is_empty() or int(origin.get("slide_out_type", 0)) not in [1, 2]: continue
		if origin.get("slide_target_id") == null or origin.slide_target_id != target.get("source_note_id"): continue
		if origin.get("carry_in", false) or target.get("carry_in", false) or float(target.beat) <= float(origin.beat): continue
		var span := int(target.midi) - int(origin.midi)
		if span == 0 or signi(span) != signi(int(target.fret) - int(origin.fret)): continue
		_routes.append({"origin": origin, "target": target})
	_routes.reverse()
	var next_on_string := {}
	for i in range(_routes.size() - 1, -1, -1):
		var route := _routes[i]
		var lane := Vector2i(int(route.origin.get("staff_id", 0)), int(route.origin.string))
		if next_on_string.has(lane): route["next_start_beat"] = next_on_string[lane]
		next_on_string[lane] = float(route.origin.beat)


func clear_evidence() -> void:
	_states.clear()
	_session = ""
	_epoch = -1
	interrupt_input()


func has_routes() -> bool:
	return not _routes.is_empty()


# A sparse endpoint in a polyphonic mixture can belong to another voice.
# Support its identity only when the linked slide has physically approached
# that fret through the middle on distinct, continuous input observations.
func approaches_target(note: Dictionary, sample_usec: int, tolerance: float) -> bool:
	for state: Dictionary in _states.values():
		if not state.armed or not state.crossed_middle: continue
		var target: Dictionary = state.route.target
		if int(note.get("score_index", -1)) != int(target.get("score_index", -2)): continue
		if sample_usec >= int(state.last_valid_sample) and sample_usec - int(state.last_valid_sample) <= SAMPLE_GAP_USEC \
				and absf(float(state.previous_midi) - int(target.midi)) <= tolerance: return true
	return false


# A treble slide start can have unconfirmed low-frequency peaks under the
# pick. Only the current measured attack, fit and foreground may disprove them.
func confirms_isolated_origin(note: Dictionary, pitch: Dictionary) -> bool:
	var state: Dictionary = {}
	for candidate: Dictionary in _states.values():
		if candidate.armed and int(note.get("score_index", -1)) == int(candidate.route.origin.get("score_index", -2)):
			state = candidate
			break
	if state.is_empty(): return false
	var origin := int(note.midi)
	var onset := int(pitch.get("onset_id", 0))
	if onset <= 0 or onset != int(state.origin_onset) or pitch.get("attack_revision_only", false): return false
	if not pitch.get("recognition_final", false) or not pitch.get("onset_evidence_complete", false): return false
	if PackedInt32Array(pitch.get("onset_notes", [])) != PackedInt32Array([origin]) or PackedInt32Array(pitch.get("active_midis", [])) != PackedInt32Array([origin]): return false
	var measured: Array = pitch.get("onset_evidence", [])
	if measured.size() != 1 or int(measured[0].get("midi", -1)) != origin or int(measured[0].get("onset_id", -1)) != onset: return false
	var lead: Dictionary = pitch.get("lead_observation", {})
	if str(lead.get("source", "")) != "mpm" or not pitch.get("pitch_stable", false) or float(pitch.get("clarity", 0)) < ENDPOINT_CLARITY: return false
	var frequency := float(lead.get("frequency", 0))
	if not is_finite(frequency) or frequency <= 0 or absf(_midi(frequency) - origin) > ORIGIN_TOLERANCE: return false
	var picked := float(pitch.get("onset_host_seconds", INF))
	var sample := float(pitch.get("sample_host_seconds", 0.0))
	var observed := float(lead.get("observed_host_seconds", 0.0))
	var span := float(lead.get("window_ms", 0.0)) / 1000.0
	if span <= 0.0 or observed - span < picked or observed > sample: return false
	var fit: Dictionary = pitch.get("causal_model", {}).get("refinement", {})
	if not fit.get("applied", false) or not fit.get("coverage_used", false) or float(fit.get("coverage", 0)) < .90 or int(fit.get("veto_midi", -1)) >= 0: return false
	if PackedInt32Array(fit.get("prior_midis", [])) != PackedInt32Array([origin]): return false
	var end := float(fit.get("source_host_seconds", 0.0))
	var width := float(fit.get("window_ms", 0.0)) / 1000.0
	return width > 0.0 and end - width >= picked and end <= sample


func routes_for_display() -> Array[Dictionary]:
	return _routes


func interrupt_input() -> void:
	_last_packet = -1
	for state: Dictionary in _states.values(): _break_continuity(state)


func _break_continuity(state: Dictionary) -> void:
	state.has_pitch = false
	state.armed = false
	state.crossed_middle = false
	state.arrival_start = -1
	state.last_valid_sample = -1


# Compatibility for existing single-slide consumers. New presentation reads all.
func state_at(chart_usec: int, beat_clock: Callable) -> Dictionary:
	var states := states_at(chart_usec, beat_clock)
	return states[0] if not states.is_empty() else {}


func states_at(chart_usec: int, beat_clock: Callable) -> Array[Dictionary]:
	while _cursor < _routes.size():
		var route := _routes[_cursor]
		var end := int(beat_clock.call(float(route.target.beat)))
		var flash := int(_states.get(_cursor, {}).get("flash_until_chart", -1))
		if chart_usec <= maxi(end + RELEASE_USEC, flash): break
		_states.erase(_cursor)
		_cursor += 1
	var result: Array[Dictionary] = []
	var shown_strings := {}
	for index in range(_cursor, _routes.size()):
		var route := _routes[index]
		var origin: Dictionary = route.origin
		var target: Dictionary = route.target
		var start := int(beat_clock.call(float(origin.beat)))
		if chart_usec < start - PREVIEW_USEC: break
		var end := int(beat_clock.call(float(target.beat)))
		var state: Dictionary = _states.get(index, {})
		if chart_usec > maxi(end + RELEASE_USEC, int(state.get("flash_until_chart", -1))) \
				or (route.has("next_start_beat") and chart_usec >= int(beat_clock.call(float(route.next_start_beat)))):
			_states.erase(index)
			continue
		var lane := Vector2i(int(origin.get("staff_id", 0)), int(origin.string))
		if shown_strings.has(lane): continue
		shown_strings[lane] = true
		if state.is_empty():
			state = {"route": route, "route_index": index, "string": origin.string,
				"from_fret": origin.fret, "to_fret": target.fret, "progress": 0.0, "has_pitch": false,
				"arrival_usec": -1, "armed": false, "crossed_middle": false, "previous_midi": 0.0,
				"last_valid_sample": -1, "arrival_start": -1, "last_onset": 0, "origin_onset": 0,
				"flash_until_chart": -1}
			_states[index] = state
		state.origin_due_usec = start
		state.target_due_usec = end
		result.append(state)
	return result


func observe(pitch: Dictionary, chart_usec: int, sample_usec: int, wall_usec: int, beat_clock: Callable, early_usec: int) -> void:
	# Historical revisions do not supply new continuous sound observations.
	if bool(pitch.get("attack_revision_only", false)): return
	var session := str(pitch.get("session_id", ""))
	var epoch := int(pitch.get("discontinuities", 0))
	if session != _session or epoch != _epoch:
		interrupt_input()
		_session = session
		_epoch = epoch
	if sample_usec <= _last_packet: return
	_last_packet = sample_usec
	var states := states_at(chart_usec, beat_clock)
	var active: Array[Dictionary] = []
	var gate: Dictionary = pitch.get("noise_gate", {})
	for state: Dictionary in states:
		if not bool(gate.get("gate_open", false)) or bool(gate.get("calibrating", false)):
			_break_continuity(state)
			continue
		if int(state.last_valid_sample) >= 0 and sample_usec - int(state.last_valid_sample) > SAMPLE_GAP_USEC: _break_continuity(state)
		# Arrival on the first string must not revoke the independent second
		# string's polyphonic evidence while their written routes still overlap.
		state["polyphonic"] = states.any(func(other: Dictionary) -> bool:
			return int(other.string) != int(state.string) and maxi(int(other.origin_due_usec), int(state.origin_due_usec)) < mini(int(other.target_due_usec), int(state.target_due_usec)))
		if int(state.arrival_usec) < 0 and chart_usec >= int(state.origin_due_usec) - early_usec: active.append(state)
	if active.is_empty(): return
	var voices := _measured_voices(pitch, sample_usec)
	var candidates: Array[Dictionary] = []
	for state: Dictionary in active:
		var route: Dictionary = state.route
		var origin := float(route.origin.midi)
		var target := float(route.target.midi)
		var max_step := minf(1.1, absf(target - origin) * .52)
		for voice_index in range(voices.size()):
			var voice: Dictionary = voices[voice_index]
			if int(voice.audio_usec) <= int(state.last_valid_sample): continue
			var heard := float(voice.midi)
			var reference := float(state.previous_midi) if state.armed else origin
			if not state.armed:
				if not voice.stable or absf(heard - origin) > ORIGIN_TOLERANCE: continue
				if not voice.periodic and not state.polyphonic: continue
			else:
				if not voice.periodic and not state.crossed_middle and not state.polyphonic: continue
				var position := (heard - origin) / (target - origin)
				if position < -.35 or position > 1.35: continue
				var step := absf(heard - reference)
				var adjacent: bool = not voice.periodic and absi(roundi(heard) - roundi(reference)) == 1 and step <= minf(1.0 + ORIGIN_TOLERANCE, absf(target - origin) * .52)
				if step > max_step and not adjacent: continue
				if not voice.periodic and (heard - reference) * signf(target - origin) < 0: continue
			candidates.append({"state": state, "voice": voice_index, "distance": absf(heard - reference)})
	candidates.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return float(a.distance) < float(b.distance))
	var assigned_states := {}
	var assigned_voices := {}
	for candidate: Dictionary in candidates:
		var state: Dictionary = candidate.state
		var index := int(state.route_index)
		var voice_index := int(candidate.voice)
		if assigned_states.has(index) or assigned_voices.has(voice_index): continue
		assigned_states[index] = true
		assigned_voices[voice_index] = true
		_observe_route(state, voices[voice_index], pitch, chart_usec, sample_usec, wall_usec, bool(state.polyphonic))
	for state: Dictionary in active:
		if not assigned_states.has(int(state.route_index)) and (voices.is_empty() or voices.any(func(voice: Dictionary) -> bool: return int(voice.audio_usec) > int(state.last_valid_sample))):
			state.arrival_start = -1


func _observe_route(state: Dictionary, voice: Dictionary, pitch: Dictionary, chart_usec: int, sample_usec: int, wall_usec: int, polyphonic: bool) -> void:
	var route: Dictionary = state.route
	var origin := float(route.origin.midi)
	var target := float(route.target.midi)
	var heard := float(voice.midi)
	var observed_sample := int(voice.audio_usec)
	# A simultaneous independent sparse voice can own a second slide. In a
	# solo route, preserve the periodic-lead requirement at the two endpoints.
	var stable: bool = voice.stable and (voice.periodic or polyphonic)
	var position := (heard - origin) / (target - origin)
	var onset := int(pitch.get("onset_id", 0))
	var target_attacked := PackedInt32Array(pitch.get("onset_notes", [])).has(int(target))
	if not state.armed:
		state.armed = true
		state.origin_onset = onset
		state.has_pitch = true
	else:
		var repicked_target := onset > 0 and onset != int(state.last_onset) and target_attacked and absf(float(state.previous_midi) - target) > ARRIVAL_CENTS / 100.0
		if repicked_target:
			_break_continuity(state)
			return
		if position > .18 and position < .82: state.crossed_middle = true
	state.previous_midi = heard
	state.last_onset = onset
	state.last_valid_sample = observed_sample
	state.audio_usec = observed_sample
	state.progress = clampf(position, 0.0, 1.0)
	if not state.crossed_middle or not stable or absf(target - heard) * 100 > ARRIVAL_CENTS:
		state.arrival_start = -1
		return
	if int(state.arrival_start) < 0:
		var since_attack := (observed_sample / 1000000.0) - float(pitch.get("onset_host_seconds", -1.0)) if pitch.has("sample_host_seconds") else -1.0
		if onset != int(state.origin_onset) and onset > 0 and target_attacked and since_attack >= 0 and since_attack < ATTACK_TRANSITION_SEC:
			_break_continuity(state)
			return
		state.arrival_start = observed_sample
	if observed_sample - int(state.arrival_start) >= ARRIVAL_HOLD_USEC:
		state.progress = 1.0
		state.arrival_usec = wall_usec - (sample_usec - observed_sample)
		state.flash_until_chart = chart_usec + FLASH_USEC


static func _measured_voices(pitch: Dictionary, sample_usec: int) -> Array[Dictionary]:
	var voices: Array[Dictionary] = []
	var lead: Dictionary = pitch.get("lead_observation", {})
	var frequency := float(pitch.get("raw_frequency", pitch.get("frequency", 0.0)))
	var observed := sample_usec
	if pitch.has("lead_observation"):
		observed = _source_time(lead, sample_usec)
		frequency = float(lead.get("frequency", 0.0)) if str(lead.get("source", "none")) in ["mpm", "fast_polyphonic_foreground"] else 0.0
	var clarity := float(pitch.get("clarity", 0.0))
	if is_finite(frequency) and frequency > 0 and clarity >= MOVING_CLARITY and observed >= 0:
		voices.append({"midi": _midi(frequency), "audio_usec": observed, "periodic": true,
			"stable": bool(pitch.get("pitch_stable", false)) and clarity >= ENDPOINT_CLARITY})
	for voice: Dictionary in pitch.get("notes", []):
		if voice.get("source") != "sparse_template" or not voice.get("stable", false) or int(voice.get("harmonic_support", 0)) < 2: continue
		observed = _source_time(voice, sample_usec)
		frequency = float(voice.get("frequency", 0.0))
		if observed < 0 or not is_finite(frequency) or frequency <= 0 or not is_finite(float(voice.get("level_db", -INF))): continue
		var midi := _midi(frequency)
		if voices.any(func(existing: Dictionary) -> bool: return roundi(float(existing.midi)) == roundi(midi)): continue
		voices.append({"midi": midi, "audio_usec": observed, "periodic": false, "stable": true})
	return voices


static func _source_time(voice: Dictionary, packet_sample: int) -> int:
	var host := float(voice.get("observed_host_seconds", 0.0))
	if not is_finite(host) or host <= 0.0: return -1
	var sample := roundi(host * 1000000.0)
	return sample if sample <= packet_sample and packet_sample - sample <= SAMPLE_GAP_USEC else -1


static func _midi(frequency: float) -> float:
	return 69.0 + 12.0 * log(frequency / 440.0) / log(2.0)
