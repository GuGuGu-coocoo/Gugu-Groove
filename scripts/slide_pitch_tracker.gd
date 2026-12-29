extends RefCounted
## Measured pitch path for a linked, same-string slide and its playing feedback.

const Landing = preload("res://scripts/fret_landing.gd")
const PREVIEW_USEC := 1400000
const RELEASE_USEC := 350000
const SAMPLE_GAP_USEC := 90000
const MOVING_CLARITY := 0.75
const ENDPOINT_CLARITY := 0.90
const ORIGIN_TOLERANCE := 0.45
const ARRIVAL_CENTS := 22.0
const MEASURED_ARRIVAL_CENTS := 45.0
const ARRIVAL_HOLD_USEC := 18000
const FAST_MOTION_USEC := 85000
const FAST_STEP_USEC := 40000
const FAST_ARRIVAL_HOLD_USEC := 6000
const ATTACK_TRANSITION_SEC := 0.040
const ORIGIN_CONFIRM_USEC := 175000
const MIDPOINT_DECAY_DB := 12.0
const MIDPOINT_TIME_UNCERTAINTY_USEC := 12000
const RETURN_GROWTH_DB := 12.0
const FLASH_USEC := 300000

var _use_landing := true
var pairs := preload("res://scripts/paired_slide_evidence.gd").new()
var _routes: Array[Dictionary] = []
var _target_routes := {}
var _turnaround_routes := {}
var _states := {}
var _cursor := 0
var _last_packet := -1
var _session := ""
var _epoch := -1
var _extended_guitar: Variant = "legacy"
var _virtual_origin := {}
var _independent_onset := 0
var _independent_windows := {}


func configure(notes: Array[Dictionary]) -> void:
	pairs.configure([], {})
	_routes.clear()
	_target_routes.clear()
	_turnaround_routes.clear()
	reset_round()
	# Source IDs repeat on written repeats. Resolve to the adjacent note in the
	# same unfolded staff/voice/string occurrence, not a song-global source ID.
	if not notes.any(func(note: Dictionary) -> bool:
		return int(note.get("slide_out_type", 0)) in [1, 2] and note.get("slide_target_id") != null): return
	var following := {}
	var chord_strings := {}
	for note in notes:
		if not note.get("pitch_required", true): continue
		var beat := float(note.beat)
		if not chord_strings.has(beat): chord_strings[beat] = {}
		chord_strings[beat][int(note.string)] = true
	for i in range(notes.size() - 1, -1, -1):
		var origin := notes[i]
		var lane := Vector3i(int(origin.get("staff_id", 0)), int(origin.get("source_voice_index", 0)), int(origin.string))
		var target_index := int(following.get(lane, -1))
		following[lane] = i
		if target_index < 0 or int(origin.get("slide_out_type", 0)) not in [1, 2]: continue
		var target := notes[target_index]
		if origin.get("slide_target_id") == null or origin.slide_target_id != target.get("source_note_id"): continue
		if origin.get("carry_in", false) or target.get("carry_in", false) or float(target.beat) <= float(origin.beat): continue
		var span := int(target.midi) - int(origin.midi)
		if span == 0 or signi(span) != signi(int(target.fret) - int(origin.fret)): continue
		var destination_hz := 440.0 * pow(2.0, (float(target.midi) - 69.0) / 12.0)
		_routes.append({"origin": origin, "target": target, "origin_index": i, "target_index": target_index,
			"landing_period_usec": ceili(1000000.0 / destination_hz),
			"polyphonic": chord_strings.get(float(origin.beat), {}).size() > 1})
	_routes.reverse()
	var next_on_string := {}
	for i in range(_routes.size() - 1, -1, -1):
		var route := _routes[i]
		var lane := Vector2i(int(route.origin.get("staff_id", 0)), int(route.origin.string))
		if next_on_string.has(lane):
			var successor := int(next_on_string[lane])
			route["next_start_beat"] = float(_routes[successor].origin.beat)
			if int(_routes[successor].origin_index) == int(route.target_index):
				route["successor"] = successor
				_routes[successor]["returning"] = int(route.origin.midi) == int(_routes[successor].target.midi)
			elif _is_separately_written_turnaround(route, _routes[successor], chord_strings):
				_turnaround_routes[int(_routes[successor].origin_index)] = [i, successor]
		next_on_string[lane] = i
		_target_routes[int(route.target_index)] = i
	pairs.configure(_routes, chord_strings)


func reset_round() -> void:
	_cursor = 0
	clear_evidence()


static func _is_separately_written_turnaround(incoming: Dictionary, outgoing: Dictionary, chord_strings: Dictionary) -> bool:
	var landing: Dictionary = incoming.target
	var restart: Dictionary = outgoing.origin
	var first: Dictionary = incoming.origin
	var last: Dictionary = outgoing.target
	if int(outgoing.origin_index) != int(incoming.target_index) + 1 or not restart.get("attack_required", true): return false
	if landing.get("attack_required", true) or last.get("attack_required", true): return false
	if landing.get("slide_origin_id") != first.get("source_note_id") or last.get("slide_origin_id") != restart.get("source_note_id"): return false
	if int(first.slide_out_type) != 2 or int(restart.slide_out_type) != 2: return false
	if int(landing.get("source_voice_index", 0)) != int(restart.get("source_voice_index", 0)): return false
	if int(landing.midi) != int(restart.midi) or int(landing.fret) != int(restart.fret): return false
	if int(first.midi) != int(last.midi) or int(first.fret) != int(last.fret): return false
	var gap := float(restart.beat) - float(landing.beat)
	if gap <= 0.0 or not is_equal_approx(gap, float(landing.get("duration_beats", 0.0))): return false
	return [first, landing, restart, last].all(func(note: Dictionary) -> bool:
		return chord_strings.get(float(note.beat), {}).size() == 1)


func verified_turnaround_origin(note: Dictionary, predecessor: Dictionary, pitch: Dictionary, sample_usec: int) -> int:
	var pair: Array = _turnaround_routes.get(int(note.get("score_index", -1)), [])
	if pair.is_empty() or predecessor.get("status") != "hit" or int(predecessor.get("score_index", -1)) != int(_routes[pair[0]].target_index): return -1
	var outgoing: Dictionary = _states.get(pair[1], {})
	if outgoing.is_empty() or outgoing.polyphonic or not outgoing.get("continuous_turn", false) or not outgoing.verified_middle: return -1
	if int(outgoing.last_valid_sample) <= int(outgoing.motion_started): return -1
	if sample_usec - int(outgoing.last_valid_sample) > SAMPLE_GAP_USEC: return -1
	var onset := int(outgoing.origin_onset)
	if onset <= 0 or int(pitch.get("onset_id", 0)) != onset: return -1
	var origin := int(_routes[pair[0]].origin.midi)
	var turning := int(note.midi)
	var progress := (float(outgoing.previous_midi) - turning) / (origin - turning)
	if progress < .35: return -1
	return -1 if _turnaround_has_conflicting_pitch(pitch, origin, turning) else origin


func mark_turnaround_accepted(note: Dictionary) -> void:
	var pair: Array = _turnaround_routes.get(int(note.get("score_index", -1)), [])
	if not pair.is_empty() and _states.has(pair[1]): _states[pair[1]]["accepted_turn"] = true


func verified_turnaround_return(note: Dictionary, predecessor: Dictionary, pitch: Dictionary, sample_usec: int) -> bool:
	var state := _target_state(note, sample_usec)
	if state.is_empty() or not state.get("accepted_turn", false) or not state.get("continuous_turn", false) \
			or state.polyphonic or not state.verified_arrival: return false
	if predecessor.get("status") != "hit" or int(predecessor.get("score_index", -1)) != int(state.route.origin_index): return false
	if int(state.origin_onset) <= 0 or int(state.origin_onset) != int(pitch.get("onset_id", 0)): return false
	# Early credit belongs to the currently observed arrival, rather than an
	# older settled endpoint that is still visible in the route's short lease.
	if _source_time(pitch.get("lead_observation", {}), sample_usec) != int(state.last_valid_sample): return false
	return not _turnaround_has_conflicting_pitch(pitch, int(state.route.target.midi), int(state.route.origin.midi))


static func _turnaround_has_foreign_attack(pitch: Dictionary, origin: int, turning: int) -> bool:
	if not pitch.get("recognition_final", false) or not pitch.get("onset_evidence_complete", false): return false
	var attacked: Array = pitch.get("onset_notes", [])
	return attacked.any(func(midi: Variant) -> bool: return int(midi) != origin and int(midi) != turning)


static func _turnaround_has_conflicting_pitch(pitch: Dictionary, origin: int, turning: int) -> bool:
	if _turnaround_has_foreign_attack(pitch, origin, turning): return true
	var fit: Dictionary = pitch.get("causal_model", {}).get("refinement", {})
	var veto := int(fit.get("veto_midi", -1))
	if veto >= 0 and veto != origin and veto != turning: return true
	var independent: Array = fit.get("independent_acoustic_midis", []) + fit.get("protected_raw_midis", [])
	return independent.any(func(midi: Variant) -> bool: return int(midi) != origin and int(midi) != turning)


func clear_evidence() -> void:
	_states.clear()
	_session = ""
	_epoch = -1
	interrupt_input()


func has_routes() -> bool:
	return not _routes.is_empty()


func links_target(note: Dictionary) -> bool:
	return _target_routes.has(int(note.get("score_index", -1)))


# The current source time, rather than packet delivery or chart movement,
# bounds the lifetime of a measured destination.
func settled_transition(note: Dictionary, sample_usec: int) -> Dictionary:
	var state := _target_state(note, sample_usec)
	if state.is_empty() or not state.get("verified_arrival", false): return pairs.settled(note, sample_usec)
	return {"origin_midi": int(state.route.origin.midi), "origin_onset": int(state.origin_onset),
		"arrival_usec": int(state.arrival_usec)}


func sounding_origin(note: Dictionary, sample_usec: int, onset: int) -> int:
	var state := _target_state(note, sample_usec)
	if state.is_empty() or not state.verified_origin or onset <= 0 or int(state.origin_onset) != onset: return -1
	if sample_usec - int(state.origin_sample) > 350000: return -1
	return int(state.route.origin.midi)


func traversed_attack_midpoint(note: Dictionary, pitch: Dictionary, sample_usec: int) -> int:
	var state := _target_state(note, sample_usec)
	if state.is_empty() or not state.verified_arrival or not state.polyphonic: return -1
	if not pitch.get("recognition_final", false) or not pitch.get("onset_evidence_complete", false): return -1
	var onset := int(pitch.get("onset_id", 0))
	if onset <= 0 or int(state.midpoint_onset) != onset: return -1
	var target := int(state.route.target.midi)
	var midpoint := (int(state.route.origin.midi) + target) >> 1
	if _independent_onset == onset and _independent_windows.has(midpoint):
		var bounds: Array = _independent_windows[midpoint]
		if int(bounds[0]) < int(state.motion_started) - MIDPOINT_TIME_UNCERTAINTY_USEC \
				or int(bounds[1]) > int(state.midpoint_sample) + MIDPOINT_TIME_UNCERTAINTY_USEC: return -1
	var active := PackedInt32Array(pitch.get("active_midis", []))
	if not active.has(target) or active.has(midpoint): return -1
	var fit: Dictionary = pitch.get("causal_model", {}).get("refinement", {})
	if PackedInt32Array(fit.get("independent_acoustic_midis", [])).has(midpoint) \
			or PackedInt32Array(fit.get("protected_raw_midis", [])).has(midpoint) or int(fit.get("veto_midi", -1)) == midpoint: return -1
	var target_level := -INF
	for item: Dictionary in pitch.get("onset_evidence", []):
		if int(item.get("midi", -1)) == target and int(item.get("onset_id", 0)) == onset:
			target_level = float(item.get("level_db", -INF))
	if not is_finite(target_level): return -1
	var measured := false
	for item: Dictionary in pitch.get("onset_evidence", []) + pitch.get("onset_candidates", []):
		if int(item.get("midi", -1)) != midpoint or int(item.get("onset_id", 0)) != onset: continue
		if item.get("source") != "sparse_template" or item.get("actual_partial_support", false) or item.get("spectral_peak", false): return -1
		var level := float(item.get("level_db", NAN))
		var peak := float(item.get("peak_level_db", NAN))
		var first := float(item.get("first_observed_host_seconds", NAN))
		var last := float(item.get("last_observed_host_seconds", NAN))
		var window := float(item.get("window_ms", NAN)) * .001
		if not is_finite(level) or not is_finite(peak) or minf(peak, target_level) - level < MIDPOINT_DECAY_DB: return -1
		if not is_finite(first) or not is_finite(last) or not is_finite(window) or window <= 0.0: return -1
		var motion := int(state.midpoint_sample) / 1000000.0
		var landing := int(state.arrival_start) / 1000000.0
		var tail := minf(window * 2.0, SAMPLE_GAP_USEC / 1000000.0)
		if first - window > motion or last < motion or last > landing + tail + .000001: return -1
		measured = true
	return midpoint if measured else -1


func virtual_origin_subharmonic(group: Array[Dictionary], pitch: Dictionary, sample_usec: int) -> int:
	if group.size() != 2 or not pitch.get("recognition_final", false) or not pitch.get("onset_evidence_complete", false): return -1
	var onset := int(pitch.get("onset_id", 0))
	var first := _target_state(group[0], sample_usec)
	var second := _target_state(group[1], sample_usec)
	if onset <= 0 or first.is_empty() or second.is_empty(): return -1
	if not first.verified_origin or not second.verified_origin or int(first.origin_onset) != onset or int(second.origin_onset) != onset: return -1
	var low := mini(int(first.route.origin.midi), int(second.route.origin.midi))
	var high := maxi(int(first.route.origin.midi), int(second.route.origin.midi))
	# A fourth gives a common periodicity from its third and fourth partials.
	if high - low != 5: return -1
	var virtual := high - 24
	if PackedInt32Array(pitch.get("onset_notes", [])) != PackedInt32Array([virtual]): return -1
	var attack := float(pitch.get("onset_host_seconds", 0.0))
	var age := sample_usec - roundi(attack * 1000000.0) if is_finite(attack) and attack > 0.0 else -1
	if age < 0 or age > RELEASE_USEC: return -1
	var fit: Dictionary = pitch.get("causal_model", {}).get("refinement", {})
	var independent := PackedInt32Array(fit.get("independent_acoustic_midis", [])).has(virtual) \
		or PackedInt32Array(fit.get("protected_raw_midis", [])).has(virtual) or int(fit.get("veto_midi", -1)) == virtual \
		or PackedInt32Array(pitch.get("active_midis", [])).has(virtual) \
		or (_independent_onset == onset and _independent_windows.has(virtual))
	for item: Dictionary in pitch.get("onset_evidence", []) + pitch.get("onset_candidates", []):
		if int(item.get("midi", -1)) == virtual and int(item.get("onset_id", 0)) == onset:
			independent = true
			break
	if independent:
		_virtual_origin = {"onset": onset, "midi": virtual, "conflicted": true}
		return -1
	# Keep the contradiction for this pluck even after the extra voice decays.
	if _virtual_origin.get("onset", 0) == onset and _virtual_origin.get("midi", -1) == virtual and _virtual_origin.get("conflicted", false): return -1
	if _virtual_origin.get("onset", 0) == onset and _virtual_origin.get("midi", -1) == virtual \
			and _virtual_origin.get("first", -1) == int(group[0].score_index) and _virtual_origin.get("second", -1) == int(group[1].score_index) \
			and _virtual_origin.get("first_sample", -1) == int(first.origin_sample) and _virtual_origin.get("second_sample", -1) == int(second.origin_sample):
		return virtual
	if absf(float(first.previous_midi) - int(first.route.origin.midi)) > ARRIVAL_CENTS / 100.0 \
			or absf(float(second.previous_midi) - int(second.route.origin.midi)) > ARRIVAL_CENTS / 100.0: return -1
	var lead: Dictionary = pitch.get("lead_observation", {})
	var frequency := float(lead.get("frequency", 0.0))
	if lead.get("source") != "mpm" or not _verified_source(lead) or _source_time(lead, sample_usec) < 0 \
			or not pitch.get("pitch_stable", false) or float(pitch.get("clarity", 0.0)) < ENDPOINT_CLARITY \
			or not is_finite(frequency) or frequency <= 0.0 or absf(_midi(frequency) - virtual) > ARRIVAL_CENTS / 100.0: return -1
	var fitted := PackedInt32Array(fit.get("prior_midis", []))
	var coverage := float(fit.get("coverage", 0.0))
	if fitted.size() != 2 or not fitted.has(low) or not fitted.has(high) or not fit.get("applied", false) \
			or not fit.get("coverage_used", false) or fit.get("coverage_method") != "actual_partial_nnls_v1" \
			or not is_finite(coverage) or coverage < .98 or int(fit.get("veto_midi", -1)) >= 0: return -1
	var end := float(fit.get("source_host_seconds", 0.0))
	var width := float(fit.get("window_ms", 0.0)) * .001
	if not is_finite(end) or not is_finite(width) or width <= 0.0 or end - width < attack or end * 1000000.0 > sample_usec + .5: return -1
	_virtual_origin = {"onset": onset, "midi": virtual, "first": int(group[0].score_index), "second": int(group[1].score_index),
		"first_sample": int(first.origin_sample), "second_sample": int(second.origin_sample)}
	return virtual


func _remember_independent_attack(pitch: Dictionary) -> void:
	var onset := int(pitch.get("onset_id", 0))
	if onset <= 0 or onset < _independent_onset: return
	if onset != _independent_onset:
		_independent_onset = onset
		_independent_windows.clear()
	# Distinct evidence can disappear from later packets. Retain its source
	# window, since a window overlapping an actual sliding pitch is expected.
	var fit: Dictionary = pitch.get("causal_model", {}).get("refinement", {})
	var found: Array = fit.get("independent_acoustic_midis", []) + fit.get("protected_raw_midis", [])
	if int(fit.get("veto_midi", -1)) >= 0: found.append(fit.veto_midi)
	for midi in found:
		_remember_independent_window(int(midi), float(fit.get("source_host_seconds", 0.0)), float(fit.get("window_ms", 0.0)))
	for item: Dictionary in pitch.get("onset_evidence", []) + pitch.get("onset_candidates", []):
		if int(item.get("onset_id", 0)) != onset: continue
		if not item.get("actual_partial_support", false) and not (item.get("spectral_peak", false) and item.get("fundamental_growth", false)): continue
		_remember_independent_window(int(item.get("midi", -1)), float(item.get("last_observed_host_seconds", 0.0)), float(item.get("window_ms", 0.0)))


func _remember_independent_window(midi: int, host: float, width_ms: float) -> void:
	if midi < 0 or not is_finite(host) or host <= 0.0 or not is_finite(width_ms) or width_ms <= 0.0: return
	var end := roundi(host * 1000000.0)
	var start := end - roundi(width_ms * 1000.0)
	var previous: Array = _independent_windows.get(midi, [end, start])
	_independent_windows[midi] = [mini(int(previous[0]), end), maxi(int(previous[1]), start)]


func _target_state(note: Dictionary, sample_usec: int) -> Dictionary:
	var index := int(_target_routes.get(int(note.get("score_index", -1)), -1))
	var state: Dictionary = _states.get(index, {})
	if state.is_empty() or not state.armed or int(state.last_valid_sample) < 0: return {}
	var age := sample_usec - int(state.last_valid_sample)
	return state if age >= 0 and age <= SAMPLE_GAP_USEC else {}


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


# A re-pick can still own the landing when final confirmation takes longer
# than the continuous-pitch lease. Use a fresh window from the same attack.
static func confirms_destination_pick(pitch: Dictionary, target: int, sample_usec: int) -> bool:
	if not pitch.get("recognition_final", false) or not pitch.get("onset_evidence_complete", false) \
			or pitch.get("attack_revision_only", false) or pitch.get("recognition_path", "native") != "native": return false
	if PackedInt32Array(pitch.get("onset_notes", [])) != PackedInt32Array([target]): return false
	var onset := int(pitch.get("onset_id", 0))
	var picked := float(pitch.get("onset_host_seconds", 0.0))
	if onset <= 0 or not is_finite(picked) or picked <= 0.0: return false
	var start := roundi(picked * 1000000.0)
	if sample_usec < start or sample_usec - start > ORIGIN_CONFIRM_USEC: return false
	var lead: Dictionary = pitch.get("lead_observation", {})
	var frequency := float(lead.get("frequency", 0.0))
	if lead.get("source") != "mpm" or not _verified_source(lead) or not pitch.get("pitch_stable", false) \
			or float(pitch.get("clarity", 0.0)) < ENDPOINT_CLARITY or not is_finite(frequency) or frequency <= 0.0 \
			or absf(_midi(frequency) - target) > MEASURED_ARRIVAL_CENTS * .01: return false
	var observed := _source_time(lead, sample_usec)
	if observed < start + roundi(float(lead.window_ms) * 1000.0) or sample_usec - observed > 25000: return false
	var evidence: Array = pitch.get("onset_evidence", [])
	if evidence.size() != 1: return false
	var attack: Dictionary = evidence[0]
	var frontier := float(pitch.get("onset_evidence_observed_until_host_seconds", 0.0))
	var last := float(attack.get("last_observed_host_seconds", 0.0))
	return int(attack.get("onset_id", 0)) == onset and int(attack.get("midi", -1)) == target \
		and last > picked and last <= frontier and frontier <= sample_usec / 1000000.0 + .000001


func routes_for_display() -> Array[Dictionary]:
	return _routes


func interrupt_input() -> void:
	pairs.clear()
	_last_packet = -1
	_virtual_origin.clear()
	_independent_onset = 0
	_independent_windows.clear()
	for state: Dictionary in _states.values(): _break_continuity(state)


func _break_continuity(state: Dictionary) -> void:
	state.erase("short_motion")
	if state.verified_arrival: state.arrival_usec = -1
	state.has_pitch = false
	state.armed = false
	state.crossed_middle = false
	state.arrival_start = -1
	state.erase("arrival_sparse_frontier")
	state.last_valid_sample = -1
	state.last_frontier = 0
	state.erase("continuous_turn")
	state.erase("accepted_turn")
	state.erase("sparse_approach_usec")
	state.erase("sparse_approach_history")
	state.erase("sparse_arrival")
	state.verified_origin = false
	state.verified_middle = false
	state.clear_periodic_middle = false
	state.erase("periodic_middle_midi")
	state.erase("periodic_motion_usec")
	state.verified_arrival = false
	state.verified_landing = false
	state.motion_started = -1
	state.midpoint_onset = 0
	state.midpoint_sample = -1
	state.preexisting_target = false
	state.preexisting_target_level_db = -INF


# Compatibility for existing single-slide consumers. New presentation reads all.
func state_at(chart_usec: int, beat_clock: Callable) -> Dictionary:
	var states := states_at(chart_usec, beat_clock)
	return states[0] if not states.is_empty() else {}


func states_at(chart_usec: int, beat_clock: Callable, waiting_targets: Array[Dictionary] = []) -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	var shown_strings := {}
	for state: Dictionary in _route_states(chart_usec, beat_clock):
		var route: Dictionary = state.route
		if route.has("next_start_beat") and chart_usec >= int(beat_clock.call(float(route.next_start_beat))):
			# The shared fret is still the visible destination until this exact
			# waiting target is accepted. Recognition can track both routes.
			var waiting_for_arrival := waiting_targets.any(func(note: Dictionary) -> bool:
				return int(note.due_usec) == int(state.target_due_usec) and int(note.score_index) == int(route.target_index))
			if not waiting_for_arrival: continue
		var lane := Vector2i(int(route.origin.get("staff_id", 0)), int(route.origin.string))
		if shown_strings.has(lane): continue
		shown_strings[lane] = true
		result.append(state)
	return result


func _route_states(chart_usec: int, beat_clock: Callable) -> Array[Dictionary]:
	while _cursor < _routes.size():
		var route := _routes[_cursor]
		var end := int(beat_clock.call(float(route.target.beat)))
		var flash := int(_states.get(_cursor, {}).get("flash_until_chart", -1))
		if chart_usec <= maxi(end + RELEASE_USEC, flash): break
		_states.erase(_cursor)
		_cursor += 1
	var result: Array[Dictionary] = []
	for index in range(_cursor, _routes.size()):
		var route := _routes[index]
		var origin: Dictionary = route.origin
		var target: Dictionary = route.target
		var start := int(beat_clock.call(float(origin.beat)))
		if chart_usec < start - PREVIEW_USEC: break
		var end := int(beat_clock.call(float(target.beat)))
		var state: Dictionary = _states.get(index, {})
		if chart_usec > maxi(end + RELEASE_USEC, int(state.get("flash_until_chart", -1))):
			_states.erase(index)
			continue
		if state.is_empty():
			state = {"route": route, "route_index": index, "string": origin.string,
				"from_fret": origin.fret, "to_fret": target.fret, "progress": 0.0, "has_pitch": false,
				"arrival_usec": -1, "armed": false, "crossed_middle": false, "previous_midi": 0.0,
				"last_valid_sample": -1, "arrival_start": -1, "last_onset": 0, "origin_onset": 0,
				"last_frontier": 0, "verified_origin": false, "verified_middle": false, "verified_arrival": false, "verified_landing": false,
				"clear_periodic_middle": false,
				"motion_started": -1, "origin_sample": -1, "midpoint_onset": 0, "midpoint_sample": -1, "preexisting_target": false,
				"preexisting_target_level_db": -INF,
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
	var extended: Variant = pitch.get("extended_guitar", "legacy")
	if session != _session or epoch != _epoch or extended != _extended_guitar:
		interrupt_input()
		_session = session
		_epoch = epoch
		_extended_guitar = extended
	if sample_usec <= _last_packet: return
	_last_packet = sample_usec
	var states := _route_states(chart_usec, beat_clock)
	var active: Array[Dictionary] = []
	var gate: Dictionary = pitch.get("noise_gate", {})
	if not gate.get("gate_open", false) or gate.get("calibrating", false):
		pairs.clear()
		if not _virtual_origin.get("conflicted", false): _virtual_origin.clear()
	for state: Dictionary in states:
		if not bool(gate.get("gate_open", false)) or bool(gate.get("calibrating", false)):
			_break_continuity(state)
			continue
		if int(state.last_valid_sample) >= 0 and sample_usec - int(state.last_valid_sample) > SAMPLE_GAP_USEC: _break_continuity(state)
		# A foreign attack breaks the handoff. A long-window model can briefly
		# propose extra pitches while the same lead stays on the turning fret;
		# those only veto the current observation in verified_turnaround_origin.
		if state.get("continuous_turn", false) and (int(state.origin_onset) != int(pitch.get("onset_id", 0)) \
				or _turnaround_has_foreign_attack(pitch, int(state.route.target.midi), int(state.route.origin.midi))):
			state.erase("continuous_turn")
		# Arrival on the first string must not revoke the independent second
		# string's polyphonic evidence while their written routes still overlap.
		state["polyphonic"] = state.route.polyphonic or states.any(func(other: Dictionary) -> bool:
			return int(other.string) != int(state.string) and maxi(int(other.origin_due_usec), int(state.origin_due_usec)) < mini(int(other.target_due_usec), int(state.target_due_usec)))
		if chart_usec >= int(state.origin_due_usec) - early_usec: _observe_short_slide(state, pitch, sample_usec)
		if chart_usec >= int(state.origin_due_usec) - early_usec and (int(state.arrival_usec) < 0 or state.verified_arrival): active.append(state)
	if active.is_empty(): return
	pairs.observe(pitch, sample_usec, wall_usec, active)
	_remember_independent_attack(pitch)
	var voices := _measured_voices(pitch, sample_usec)
	var candidates: Array[Dictionary] = []
	for state: Dictionary in active:
		var route: Dictionary = state.route
		var origin := float(route.origin.midi)
		var target := float(route.target.midi)
		var max_step := minf(1.1, absf(target - origin) * .52)
		if not state.crossed_middle:
			var target_present := voices.any(func(v: Dictionary) -> bool: return v.verified and v.stable and absf(float(v.midi) - target) <= MEASURED_ARRIVAL_CENTS / 100.0)
			var origin_present := voices.any(func(v: Dictionary) -> bool: return v.verified and v.stable and absf(float(v.midi) - origin) <= ORIGIN_TOLERANCE)
			if origin_present and target_present:
				state.preexisting_target = true
				for voice: Dictionary in voices:
					if voice.verified and voice.stable and absf(float(voice.midi) - target) <= MEASURED_ARRIVAL_CENTS / 100.0:
						state.preexisting_target_level_db = maxf(float(state.preexisting_target_level_db), float(voice.get("level_db", -INF)))
		elif state.preexisting_target and not voices.is_empty() and not voices.any(func(v: Dictionary) -> bool: return absf(float(v.midi) - target) <= MEASURED_ARRIVAL_CENTS / 100.0):
			state.preexisting_target = false
		_remember_lagging_sparse_approach(state, pitch, origin, target, sample_usec)
		for voice_index in range(voices.size()):
			var voice := _landing_observation(state, voices[voice_index], target)
			if int(voice.audio_usec) <= int(state.last_valid_sample): continue
			if int(voice.frontier) > 0 and int(voice.frontier) <= int(state.last_frontier): continue
			var heard := float(voice.midi)
			var reemerging := false
			if state.preexisting_target and absf(heard - target) <= MEASURED_ARRIVAL_CENTS / 100.0:
				# A sparse window can still contain the preceding fret on a
				# turnaround. Require a fresh rise above that old component.
				var previous_level := float(state.preexisting_target_level_db)
				var level := float(voice.get("level_db", -INF))
				var required_gain := RETURN_GROWTH_DB if int(state.arrival_start) < 0 else RETURN_GROWTH_DB * .5
				reemerging = route.get("returning", false) and state.polyphonic and state.verified_origin and state.verified_middle \
					and voice.verified and voice.stable and is_finite(previous_level) and level >= previous_level + required_gain \
					and absf(heard - target) <= ARRIVAL_CENTS / 100.0 \
					and int(voice.audio_usec) - int(state.motion_started) <= FAST_MOTION_USEC
				if reemerging and voices.any(func(other: Dictionary) -> bool:
					return absf(float(other.midi) - origin) <= ORIGIN_TOLERANCE and float(other.get("level_db", -INF)) >= level):
					reemerging = false
				if not reemerging: continue
			var reference_midi := float(state.previous_midi) if state.armed else origin
			if state.get("verified_arrival", false):
				if not voice.verified or not voice.stable or absf(heard - target) > MEASURED_ARRIVAL_CENTS / 100.0: continue
			elif not state.armed:
				if not voice.stable or absf(heard - origin) > ORIGIN_TOLERANCE: continue
				if not voice.periodic and not state.polyphonic: continue
			else:
				if not voice.periodic and not state.crossed_middle and not state.polyphonic: continue
				var position := (heard - origin) / (target - origin)
				if position < -.35 or position > 1.35: continue
				var step := absf(heard - reference_midi)
				var adjacent: bool = not voice.periodic and absi(roundi(heard) - roundi(reference_midi)) == 1 and step <= minf(1.0 + ORIGIN_TOLERANCE, absf(target - origin) * .52)
				var forward := (heard - reference_midi) * signf(target - origin) > 0.0
				var quick_step: bool = voice.verified and state.verified_origin and forward and step <= 3.0 \
					and int(voice.audio_usec) - int(state.last_valid_sample) <= FAST_STEP_USEC \
					and ((position > .18 and position < .82) or state.verified_middle)
				# A long shift may skip several frets between periodic windows.
				# Bridge only an interior step after measured forward travel.
				if step > 3.0 and step <= absf(target - origin) * .5 and not state.polyphonic \
						and state.verified_origin and state.verified_middle and forward and position > .18 and position < .82 \
						and voice.verified and voice.periodic and pitch.get("lead_observation", {}).get("source") == "mpm" \
						and state.origin_onset > 0 and pitch.get("onset_id", 0) == state.origin_onset \
						and int(voice.audio_usec) - int(state.last_valid_sample) <= FAST_STEP_USEC:
					quick_step = true
				if step > max_step and not adjacent and not quick_step and not _reacquires_periodic_slide(state, voice, pitch, target): continue
				# A noisy lead may overshoot the landing before the independently
				# measured sparse pitch settles. Follow that small correction
				# inside the strict endpoint band after verifying the motion.
				var settling: bool = (state.polyphonic or _sparse_mono_landing(state, voice, pitch, target)) \
					and state.verified_origin and state.verified_middle \
					and voice.verified and voice.stable and absf(heard - target) <= MEASURED_ARRIVAL_CENTS / 100.0 \
					and absf(reference_midi - target) <= ORIGIN_TOLERANCE
				if not voice.periodic and (heard - reference_midi) * signf(target - origin) < 0 and not settling: continue
			# A shared endpoint belongs to the moving incoming route first. Once
			# settled it may seed its linked successor on the same physical string.
			# A verified return can own its held landing until the written beat,
			# even when the now-expired first route started on the same pitch.
			var returning_hold: bool = state.verified_arrival and state.get("continuous_turn", false) and chart_usec <= int(state.target_due_usec)
			var priority := 0.0 if state.armed and (int(state.arrival_usec) < 0 or returning_hold) else 128.0 if state.armed else 64.0
			candidates.append({"state": state, "voice": voice_index, "observation": voice,
				"reemerging": reemerging, "distance": priority + absf(heard - reference_midi)})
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
		var unsettled := int(state.arrival_usec) < 0
		_observe_route(state, candidate.observation, pitch, chart_usec, sample_usec, wall_usec, bool(state.polyphonic))
		if candidate.reemerging and state.verified_arrival: state.preexisting_target = false
		var successor := int(state.route.get("successor", -1))
		if unsettled and state.verified_arrival and not assigned_states.has(successor):
			var next: Dictionary = _states.get(successor, {})
			if not next.is_empty() and not next.armed and chart_usec >= int(next.origin_due_usec) - early_usec:
				assigned_states[successor] = true
				_observe_route(next, candidate.observation, pitch, chart_usec, sample_usec, wall_usec, bool(next.get("polyphonic", false)))
	for state: Dictionary in active:
		if assigned_states.has(int(state.route_index)) or state.verified_arrival: continue
		# A faster lead window can arrive between sparse observations.
		# The same supported sparse window keeps the tracked string's
		# pending hold alive but cannot advance it or confirm the landing.
		var target := float(state.route.target.midi)
		if (state.polyphonic or state.get("sparse_arrival", false)) and int(state.arrival_start) >= 0 and voices.any(func(reading: Dictionary) -> bool:
				var voice := _landing_observation(state, reading, target)
				return not voice.periodic and voice.verified and voice.stable \
					and roundi(float(voice.midi)) == int(target) \
					and int(voice.audio_usec) == int(state.last_valid_sample) and int(voice.frontier) == int(state.last_frontier)):
			continue
		var fresh := voices.any(func(voice: Dictionary) -> bool:
			return int(voice.audio_usec) > int(state.last_valid_sample) \
				and (int(voice.frontier) <= 0 or int(voice.frontier) > int(state.last_frontier)))
		if voices.is_empty() or fresh:
			state.arrival_start = -1


static func _landing_observation(state: Dictionary, voice: Dictionary, target: float) -> Dictionary:
	if not state.polyphonic or not state.verified_origin or not state.verified_middle: return voice
	var alternative: Dictionary = voice.get("sparse_landing", {})
	if not alternative.is_empty() and absf(float(alternative.midi) - target) <= MEASURED_ARRIVAL_CENTS / 100.0:
		return alternative
	return voice


static func _reacquires_periodic_slide(state: Dictionary, voice: Dictionary, pitch: Dictionary, target: float) -> bool:
	if state.polyphonic or not state.verified_origin or not state.clear_periodic_middle or not state.has("periodic_motion_usec"): return false
	if int(state.origin_onset) <= 0 or int(state.origin_onset) != int(pitch.get("onset_id", 0)): return false
	if not voice.verified or not voice.stable or not voice.periodic or pitch.get("lead_observation", {}).get("source") != "mpm": return false
	if absf(float(voice.midi) - target) > MEASURED_ARRIVAL_CENTS / 100.0: return false
	# A long MPM window can lose a fast glide briefly while its periods
	# change. Bridge established direction with a later, separately measured
	# spectral pitch in the second half, before trusting the recovered lead.
	var observed := int(voice.audio_usec)
	var middle := int(state.periodic_motion_usec)
	if observed - middle < 20000 or observed - middle > SAMPLE_GAP_USEC: return false
	var origin := float(state.route.origin.midi)
	var lower := INF
	var upper := -INF
	for partial: Dictionary in pitch.get("notes", []):
		if partial.get("source") != "sparse_template" or not partial.get("stable", false) \
				or int(partial.get("harmonic_support", 0)) < 3 or not _verified_source(partial): continue
		var sparse_sample := _source_time(partial, observed)
		if sparse_sample <= middle or observed - sparse_sample > 25000: continue
		var frequency := float(partial.get("frequency", 0.0))
		if not is_finite(frequency) or frequency <= 0.0: continue
		var heard := _midi(frequency)
		var position := (heard - origin) / (target - origin)
		if position < .50 or position >= .82: continue
		lower = minf(lower, heard)
		upper = maxf(upper, heard)
	# A single peak can leak into the gap of an otherwise abrupt repick.
	return upper - lower >= .65


func _observe_route(state: Dictionary, voice: Dictionary, pitch: Dictionary, chart_usec: int, sample_usec: int, wall_usec: int, polyphonic: bool) -> void:
	var route: Dictionary = state.route
	var origin := float(route.origin.midi)
	var target := float(route.target.midi)
	var heard := float(voice.midi)
	var observed_sample := int(voice.audio_usec)
	# A solo route starts with a periodic voice. A measured approach can
	# carry its last part through a loss of the periodic lead.
	var sparse_landing := _sparse_mono_landing(state, voice, pitch, target)
	var stable: bool = sparse_landing or (voice.stable and (voice.periodic or polyphonic))
	var position := (heard - origin) / (target - origin)
	var onset := int(pitch.get("onset_id", 0))
	var attacks := PackedInt32Array(pitch.get("onset_notes", []))
	var target_attacked := attacks.has(int(target))
	if state.armed and onset > int(state.origin_onset) and pitch.get("recognition_measured", false) \
			and attacks.has(int(origin)) and stable and absf(heard - origin) <= ORIGIN_TOLERANCE:
		# A new attack is often announced before its pitches are confirmed.
		# Rebind to its verified origin even if those packets already updated last_onset.
		var host := float(pitch.get("onset_host_seconds", 0.0))
		var age := observed_sample - roundi(host * 1000000.0) if is_finite(host) and host > 0.0 else -1
		if onset != int(state.last_onset) or (voice.verified and age >= 0 and age <= ORIGIN_CONFIRM_USEC):
			_break_continuity(state)
	if state.verified_arrival:
		if onset > 0 and onset != int(state.last_onset) and target_attacked:
			_break_continuity(state)
			return
		state.last_valid_sample = observed_sample
		state.last_frontier = int(voice.frontier)
		return
	if not state.armed:
		state.armed = true
		state.origin_onset = onset
		state.has_pitch = true
		state.verified_origin = voice.verified
		state.origin_sample = observed_sample
		var turnaround: Array = _turnaround_routes.get(int(route.origin_index), [])
		if voice.verified and onset > 0 and not polyphonic and not turnaround.is_empty():
			# The departing tracker can now own the common-pitch windows. Keep
			# the arrival proof until this route's continuous input is broken.
			var preceding: Dictionary = _states.get(turnaround[0], {})
			state["continuous_turn"] = preceding.get("verified_arrival", false) and not preceding.polyphonic \
				and int(preceding.last_onset) == onset and observed_sample >= int(preceding.arrival_start) \
				and not _turnaround_has_foreign_attack(pitch, int(target), int(origin))
	else:
		var repicked_target := onset > 0 and onset != int(state.last_onset) and target_attacked and absf(float(state.previous_midi) - target) > ARRIVAL_CENTS / 100.0
		if repicked_target:
			_break_continuity(state)
			return
		var in_middle := position > .18 and position < .82 and absf(heard - target) * 100.0 > MEASURED_ARRIVAL_CENTS
		if voice.verified and voice.periodic and voice.stable and pitch.get("lead_observation", {}).get("source") == "mpm":
			if in_middle: state.clear_periodic_middle = true
			if position > .08 and position < .82 and absf(heard - origin) > .55:
				if not state.has("periodic_middle_midi"):
					state.periodic_middle_midi = heard
				elif (heard - float(state.periodic_middle_midi)) * signf(target - origin) >= .55:
					state.periodic_motion_usec = observed_sample
					state.periodic_middle_midi = heard
		if in_middle:
			state.crossed_middle = true
			# Save the source observation rather than assuming every pitch between
			# the written frets belongs to this physical slide.
			if polyphonic and voice.verified and absi(int(target) - int(origin)) == 2 \
					and absf(heard - (origin + target) * .5) <= ORIGIN_TOLERANCE:
				state.midpoint_onset = onset
				state.midpoint_sample = observed_sample
			if voice.verified and not state.verified_middle:
				state.verified_middle = true
				state.motion_started = observed_sample
		if not polyphonic and not voice.periodic and voice.verified and int(voice.get("harmonics", 0)) >= 3 \
				and onset == int(state.origin_onset) and state.has("periodic_motion_usec") \
				and position > .58 and position < 1.0 and absf(heard - target) > MEASURED_ARRIVAL_CENTS * .01 \
				and absf(heard - target) <= 2.0 and (heard - float(state.previous_midi)) * signf(target - origin) > .25:
			state["sparse_approach_usec"] = observed_sample
	state.previous_midi = heard
	state.last_onset = onset
	state.last_valid_sample = observed_sample
	state.last_frontier = int(voice.frontier)
	state.audio_usec = observed_sample
	state.progress = clampf(position, 0.0, 1.0)
	# A measured glide can settle a little flat or sharp at any speed.
	# The relaxed band requires separate evidence of the origin and motion.
	var measured: bool = state.verified_origin and state.verified_middle and voice.verified
	var quick: bool = measured and observed_sample - int(state.motion_started) <= FAST_MOTION_USEC
	var arrival_cents := MEASURED_ARRIVAL_CENTS if measured else ARRIVAL_CENTS
	var sparse_frontier := 0 if stable else _corroborating_mono_landing(state, voice, pitch, target, onset)
	if not state.crossed_middle or (not stable and sparse_frontier <= 0) or absf(target - heard) * 100 > arrival_cents:
		state.arrival_start = -1
		return
	if int(state.arrival_start) < 0:
		var since_attack := (observed_sample / 1000000.0) - float(pitch.get("onset_host_seconds", -1.0)) if pitch.has("sample_host_seconds") else -1.0
		if onset != int(state.origin_onset) and onset > 0 and target_attacked and since_attack >= 0 and since_attack < ATTACK_TRANSITION_SEC:
			_break_continuity(state)
			return
		state.arrival_start = observed_sample
		state.verified_landing = voice.verified
		state["sparse_arrival"] = sparse_landing
		state["arrival_sparse_frontier"] = sparse_frontier
	var fast_hold: bool = quick and not state.get("sparse_arrival", false)
	var hold := FAST_ARRIVAL_HOLD_USEC if fast_hold else ARRIVAL_HOLD_USEC
	if fast_hold and state.clear_periodic_middle and voice.periodic and pitch.get("lead_observation", {}).get("source") == "mpm":
		# An independently measured fast slide can settle on the next pitch
		# hop once it has added a full period of the destination frequency.
		# The six-millisecond budget spanned two hops even for treble notes.
		hold = mini(hold, int(route.landing_period_usec))
	if sparse_frontier > 0 and sparse_frontier <= int(state.get("arrival_sparse_frontier", 0)): return
	if observed_sample - int(state.arrival_start) >= hold:
		state.progress = 1.0
		state.arrival_usec = wall_usec - (sample_usec - observed_sample)
		state.verified_arrival = state.verified_origin and state.verified_middle and state.verified_landing and voice.verified
		state.flash_until_chart = chart_usec + FLASH_USEC


# A long spectral window can show the right move but lag a shorter lead. Use
# rising sparse observations as approach evidence without moving the route back.
func _remember_lagging_sparse_approach(state: Dictionary, pitch: Dictionary, origin: float,
		target: float, sample_usec: int) -> void:
	if state.polyphonic or state.verified_arrival or state.preexisting_target or not state.verified_origin \
			or not state.clear_periodic_middle or not state.has("periodic_motion_usec"): return
	var onset := int(state.origin_onset)
	if onset <= 0 or onset != int(pitch.get("onset_id", 0)): return
	var attack := float(pitch.get("onset_host_seconds", 0.0))
	if not is_finite(attack) or attack <= 0.0: return
	var next := {}
	var direction := signf(target - origin)
	var prior_pitch := float(state.previous_midi)
	var minimum := float(pitch.get("noise_gate", {}).get("close_db", -54.0)) + 6.0
	for measured: Dictionary in pitch.get("notes", []):
		if measured.get("source") != "sparse_template" or not measured.get("stable", false) \
				or int(measured.get("harmonic_support", 0)) < 3 or not _verified_source(measured): continue
		var at := _source_time(measured, sample_usec)
		var width := roundi(float(measured.get("window_ms", 0.0)) * 1000.0)
		if at <= int(state.periodic_motion_usec) or at - width < roundi(attack * 1e6) \
				or absi(at - int(state.last_valid_sample)) > 25000: continue
		var hz := float(measured.get("frequency", 0.0))
		var level := float(measured.get("level_db", -INF))
		if hz <= 0.0 or not is_finite(hz) or not is_finite(level) or level < minimum: continue
		var heard := _midi(hz)
		var remaining := (target - heard) * direction
		var lag := (prior_pitch - heard) * direction
		if remaining <= MEASURED_ARRIVAL_CENTS / 100.0 or remaining > 2.0 or (heard - origin) / (target - origin) <= .58 \
				or lag < 0.0 or lag > 2.0 or level <= float(next.get("level", -INF)): continue
		next = {"at": at, "frontier": int(measured.source_end_frame), "width": width, "midi": heard, "level": level}
	if next.is_empty(): return
	var previous: Dictionary = state.get("sparse_approach_history", {})
	if not previous.is_empty() and (next.at <= previous.at or next.frontier <= previous.frontier): return
	state["sparse_approach_history"] = next
	if not previous.is_empty() and next.width == previous.width and next.at - previous.at <= FAST_STEP_USEC \
			and (float(next.midi) - float(previous.midi)) * direction > .25:
		state["sparse_approach_usec"] = maxi(int(next.at), int(state.get("sparse_approach_usec", -1)))


func _sparse_mono_landing(state: Dictionary, voice: Dictionary, pitch: Dictionary, target: float) -> bool:
	if state.polyphonic or voice.periodic or not voice.verified or int(voice.get("harmonics", 0)) < 2: return false
	var onset := int(state.origin_onset)
	if onset <= 0 or onset != int(pitch.get("onset_id", 0)) or not state.verified_origin or not state.clear_periodic_middle: return false
	var approach := int(state.get("sparse_approach_usec", -1))
	# The first eligible spectrum started the landing hold. The next fresh
	# window can confirm that hold even as the older approach window expires.
	if state.get("sparse_arrival", false) and int(state.arrival_start) >= 0:
		approach = int(state.arrival_start)
	var observed := int(voice.audio_usec)
	if approach < 0 or observed <= approach or observed - approach > SAMPLE_GAP_USEC: return false
	if state.preexisting_target or absf(float(voice.midi) - target) > MEASURED_ARRIVAL_CENTS * .01: return false
	var earlier: Array = _independent_windows.get(int(target), [])
	if _independent_onset == onset and not earlier.is_empty() and int(earlier[0]) < int(state.motion_started): return false
	var level := float(voice.level_db)
	if level < float(pitch.get("noise_gate", {}).get("close_db", -54.0)) + 6.0: return false
	# The resolved destination has to lead its own spectrum. An adjacent
	# sidelobe or a louder stationary string cannot take over the motion.
	for other: Dictionary in pitch.get("notes", []):
		if other.get("source") != "sparse_template" or not other.get("stable", false) or not _verified_source(other): continue
		if _source_time(other, observed) == observed and float(other.get("level_db", -INF)) > level + 1.0: return false
	return true


static func _corroborating_mono_landing(state: Dictionary, voice: Dictionary, pitch: Dictionary, target: float, onset: int) -> int:
	if state.polyphonic or onset <= 0 or onset != int(state.origin_onset) or not state.clear_periodic_middle: return 0
	if not voice.verified or not voice.periodic or pitch.get("lead_observation", {}).get("source") != "mpm": return 0
	var sparse: Dictionary = voice.get("sparse_landing", {})
	if int(sparse.get("harmonics", 0)) < 3: return 0
	var observed := int(voice.audio_usec)
	var sparse_sample := int(sparse.audio_usec)
	if sparse_sample <= int(state.motion_started) or sparse_sample > observed or observed - sparse_sample > 25000: return 0
	if absf(float(sparse.midi) - target) > MEASURED_ARRIVAL_CENTS * .01 or absf(float(sparse.midi) - float(voice.midi)) > .30: return 0
	if float(sparse.level_db) < float(pitch.get("noise_gate", {}).get("close_db", -54.0)): return 0
	return int(sparse.frontier)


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
			"stable": bool(pitch.get("pitch_stable", false)) and clarity >= ENDPOINT_CLARITY,
			"frontier": int(lead.get("source_end_frame", 0)), "verified": _verified_source(lead)})
	for voice: Dictionary in pitch.get("notes", []):
		if voice.get("source") != "sparse_template" or not voice.get("stable", false) or int(voice.get("harmonic_support", 0)) < 2: continue
		observed = _source_time(voice, sample_usec)
		frequency = float(voice.get("frequency", 0.0))
		if observed < 0 or not is_finite(frequency) or frequency <= 0 or not is_finite(float(voice.get("level_db", -INF))): continue
		var midi := _midi(frequency)
		var measured := {"midi": midi, "audio_usec": observed, "periodic": false, "stable": true, "level_db": float(voice.level_db),
			"harmonics": int(voice.get("harmonic_support", 0)), "frontier": int(voice.get("source_end_frame", 0)), "verified": _verified_source(voice)}
		var duplicate := false
		for existing: Dictionary in voices:
			if roundi(float(existing.midi)) != roundi(midi): continue
			# Passing the alternative inside the same voice keeps that pitch
			# single-owner even when both detectors observed it.
			if existing.periodic and not existing.stable and measured.verified and not existing.has("sparse_landing"):
				existing["sparse_landing"] = measured
			duplicate = true
			break
		if not duplicate: voices.append(measured)
	return voices


static func _verified_source(voice: Dictionary) -> bool:
	return int(voice.get("source_end_frame", 0)) > 0 and float(voice.get("window_ms", 0.0)) > 0.0


static func _source_time(voice: Dictionary, packet_sample: int) -> int:
	var host := float(voice.get("observed_host_seconds", 0.0))
	if not is_finite(host) or host <= 0.0: return -1
	var sample := roundi(host * 1000000.0)
	return sample if sample <= packet_sample and packet_sample - sample <= SAMPLE_GAP_USEC else -1


static func _midi(frequency: float) -> float:
	return 69.0 + 12.0 * log(frequency / 440.0) / log(2.0)


func _observe_short_slide(state: Dictionary, pitch: Dictionary, usec: int) -> void:
	if not _use_landing: return
	var origin := int(state.route.origin.midi)
	var target := int(state.route.target.midi)
	if state.polyphonic or absi(target - origin) not in [1, 2]:
		state.erase("short_motion")
		return
	if not state.has("short_motion"): state.short_motion = Landing.new()
	state.short_motion.observe(origin, target, pitch, usec)


func has_short_slide(note: Dictionary, usec: int) -> bool:
	if not _use_landing: return false
	var index := int(_target_routes.get(int(note.get("score_index", -1)), -1))
	var state: Dictionary = _states.get(index, {})
	return usec >= 0 and state.has("short_motion") and int(state.short_motion.proof_usec) == usec
