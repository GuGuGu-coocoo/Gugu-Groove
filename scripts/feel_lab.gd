class_name GuitarFeelLab
extends Node
## Silent beat-based chart and input judgement; audio playback is intentionally absent.
signal changed
signal judged(event: Dictionary)
signal chord_voice_omitted(note: Dictionary)
signal completed
signal loop_round_completed(result: Dictionary)
const Section = preload("res://scripts/practice_section.gd")
const Score = preload("res://scripts/performance_score.gd")
const TechniqueBonus = preload("res://scripts/technique_bonus.gd")
const SlidePitchTracker = preload("res://scripts/slide_pitch_tracker.gd")
const BendPitchTracker = preload("res://scripts/bend_pitch_tracker.gd")
const ChordVoicing = preload("res://scripts/chord_voicing_match.gd")
const AttackNoiseEvidence = preload("res://scripts/attack_noise_evidence.gd")

const NAMES := ["C", "C♯", "D", "D♯", "E", "F", "F♯", "G", "G♯", "A", "A♯", "B"]
const OPEN_STRINGS := [40, 45, 50, 55, 59, 64]
const RHYTHMS := [[4.0], [1.0, 1.0, 1.0, 1.0], [0.5, 0.5, 0.5, 0.5, 0.5, 0.5, 0.5, 0.5],
	[0.25, 0.25, 0.25, 0.25, 0.25, 0.25, 0.25, 0.25, 0.25, 0.25, 0.25, 0.25, 0.25, 0.25, 0.25, 0.25],
	[1.0, 0.5, 0.5, 0.25, 0.25, 0.25, 0.25, 1.0]]
# Adjustable feel-test approximation, NOT published Rocksmith timing windows.
const PERFECT_MS := 50.0
const GOOD_MS := 100.0
const HIT_WINDOW_MS := 250.0
# Input timestamps determine the score; allow late delivery of analysed pitch events.
const DELIVERY_GRACE_MS := 150.0
const OPEN_SLIDE_IN_REACH := 1.5
const OPEN_SLIDE_IN_ORIGIN_LIMIT := 6.0
const OPEN_SLIDE_IN_MOTION := 0.70
const OPEN_SLIDE_IN_LIMIT_USEC := 190000
const WAIT_REWIND_TOTALS := ["correct", "wrong", "missed", "skipped", "early", "late", "combo", "best_combo",
	"_score_exact", "_judgment_multiplier_sum", "_held_seconds", "_held_beats", "_wait_total_usec",
	"_timed_hit_count", "_hit_timing_sum_ms", "mapped_hit_count", "_mapped_timing_sum_ms", "last_mapped_timing_ms"]
# In overlapping same-pitch windows, the nearest midpoint may move to 60% of
# the interval, with the extension capped at Good. At least the last 40%
# protects the next attack after a genuine miss; sparse intervals keep midpoint.
const LATE_PRIORITY_INTERVAL_FRACTION := 0.6

var _bound_context := ""
var _bound_sample := -1
var _bound_source_session := ""
var _bound_epoch := -1
var _bound_primary_valid_sample := -1
var _bound_seen_primary: Dictionary = {}
var _bound_seen_voice: Dictionary = {}
var _bound_recent_primary: Array[float] = []
var _bound_all: Array[int] = []
var _bound_current_voice: Dictionary = {}
var _bound_voice_revisions: Dictionary = {}
var _bound_voice_presence: Array[int] = []
var _bound_context_source_floor := -1
var _bound_primary_frontier := 0
var _bound_voice_birth_samples: Dictionary = {}
var _bound_primary_endpoint := -1
var _bound_primary_birth_sample := -1
var _bound_replacements: Dictionary = {}
var _bound_reason := ""
var _bound_unknown: Dictionary = {}

const WaitVoicingRescue = preload("res://scripts/wait_voicing_rescue.gd")
const FastAttack = preload("res://scripts/fast_attack_route.gd")
const PublicDyadRoute = preload("res://scripts/public_dyad_route.gd")
var public_dyad_enabled := false
var public_single_enabled := false
var fast_routes_enabled := true
var _fast_edge: Dictionary = {}
var _fast_latest_pitch: Dictionary = {}
var _single_gate_point: Dictionary = {}
var _pending_single_rise: Dictionary = {}
var _joint_dyad: Dictionary = {}
var _two_voice_fit: Dictionary = {}
var _harmonic_attack: Dictionary = {}
var _public_dyad_wanted := false
# The native engine can deliver revisions for older plucks after a newer pluck
# has scored. Keep awarded attacks across near-future chart groups.
var _wait_awarded_attacks: Array[Dictionary] = []
var _public_dyad_route := PublicDyadRoute.new()
var probe: GuitarAudioProbe
var source := 0
var capture_active := false
var calibrating := false
var follow_active := false
var paused := false
var phase := "idle"
var practice_mode := "game"
var wait_mode := false
var loop_enabled := false
var uses_practice_transport := false
var loop_count_in := true
var loop_round := 1
var waiting_for_input := false
var skipped := 0
# The chart clock omits waits and includes early advances; actual wait time is separate.
var _wait_shift_usec := 0
var _wait_at_usec := 0
var _wait_started_wall := 0
var _wait_delivery_until_wall := 0
var _wait_delivery_group_id := -1
var _early_bridge_group_id := -1
var _wait_delivery_limit_usec := 0
var backing_position_seconds: Callable
var _wait_total_usec := 0
var _sounding_until_wall := 0
var _harmonic_until_usec := 0
var _harmonic_until_wall := 0
var _input_wall_floor := 0
var _song_notes: Array[Dictionary] = []
var _assisted_chains: Array[Dictionary] = []
var _song_end := 0.0
var _round_normal_seconds := 0.0
var _gradeable_count := 0
var _bar_starts: Array[float] = []
var _chord_plans: Dictionary = {}
var _wait_evidence: Dictionary = {}
var _wait_error_keys: Dictionary = {}
var _wait_rewind_points: Array[Dictionary] = []
var _song_start := 0.0
var summary: Dictionary = {}
var timing_offset_ms := 0.0
var active_timing_offset_ms := 0.0
var timing_scale := 1.0
var active_timing_scale := 1.0
var active_hit_window_ms := HIT_WINDOW_MS
var bpm := 60.0
var beats_per_bar := 4
var string_count := 6
var tuning: Array[int] = [40, 45, 50, 55, 59, 64]
var max_fret := 12
var meter_map: Array[Dictionary] = []
var practice_start_beat := 0.0
var rhythm_mode := 4
var chart_start_usec := 0
var chart_revision := 0
var count_in_until := 0
var target_midi := 64
var target_time_usec := 0
var target_notes: Array[Dictionary] = []
var _slide_tracker := SlidePitchTracker.new()
var _bend_tracker := BendPitchTracker.new()
var _has_harmonic_targets := false
var _has_open_slide_ins := false
var _open_slide_in := {}
var _closed_open_slide_in := ""
var _technique_bonus := TechniqueBonus.new()
var scroll_horizon_s := 6.0
var correct := 0
var wrong := 0
var missed := 0
var early := 0
var late := 0
var score: int:
	get: return roundi(_score_exact)
var score_max := 0
var _score_exact := 0.0
var technique_points: float:
	get: return _technique_bonus.completed_count() * Score.TECHNIQUE_POINTS
var combo := 0
var best_combo := 0
var sounding_midis: Array[int] = []
var sounding_pitches: Array[float] = []
var sounding_midi := -1
var sounding_until_usec := 0
var last_heard := "—"
var last_judgement := "等待开始"
var last_grade := ""
var last_timing_ms := 0.0
var last_raw_timing_ms := 0.0
var last_display_timing_ms := 0.0
var has_timing_result := false
var judgement_until_usec := 0
var last_measurement: Dictionary = {}
var recognition_times: Array[float] = []
var clock_usec: Callable = Time.get_ticks_usec
var _chart: Array[Dictionary] = []
var _round_budget_dirty := false
var _loop_beats := 24.0
var _chart_index := 0
var _cycle := 0
var _next_id := 0
var _point_group := -1
var _point_revision := 0
var _point_session := ""
var _point_midis: Array[int] = []
var _point_position := Vector2i(-1, -1)
var _point_upper_string_expert := false
var score_points_enabled := true
var _seen_onsets: Dictionary = {}
var _onset_groups: Dictionary = {}
var _onset_chord_plans: Dictionary = {}
var _wait_completed_onsets: Dictionary = {}
var _wait_rejected_before_onsets: Dictionary = {}
var _last_count_beat := -1
var _looping := true
var _scheduled_all := false
var _timed_hit_count := 0
var _hit_timing_sum_ms := 0.0
var _hit_recognition: Array[float] = []
var mapped_hit_count := 0
var _mapped_timing_sum_ms := 0.0
var mapped_timing_mean_ms: float:
	get: return _mapped_timing_sum_ms / mapped_hit_count if mapped_hit_count > 0 else 0.0
var last_mapped_timing_ms := 0.0
var _active_offset_usec := 0
var _tempo_map: Array[Dictionary] = [{"beat": 0.0, "bpm": 60.0}]
var _chart_seconds := 24.0
var _paused_at_usec := 0
var _resume_after_usec := 0
var _judgment_multiplier_sum := 0.0
var _attack_target_count := 0
var _held_beats := 0.0
var _sustain_budget_beats := 0.0
var _held_seconds := 0.0
var _sustain_budget_seconds := 0.0
var score_good_reference := 0.0
var performance_percent: float:
	get: return Score.performance_percent(_score_exact, score_good_reference)


static func note_name(midi: int) -> String:
	# Octaves use the whole-number MIDI group, not a fractional octave.
	@warning_ignore("integer_division")
	return NAMES[posmod(midi, 12)] + str(midi / 12 - 1)


static func grade_for(timing_ms: float, scale := 1.0) -> String:
	var distance := absf(timing_ms)
	if distance <= PERFECT_MS * scale: return "PERFECT"
	if distance <= GOOD_MS * scale: return "GOOD"
	if distance <= HIT_WINDOW_MS * scale: return "EARLY" if timing_ms < 0 else "LATE"
	return "MISS"


static func timing_text(timing_ms: float) -> String:
	if absf(timing_ms) < 0.05: return "正点  0.0 ms"
	return ("早了  %+.1f ms" if timing_ms < 0 else "晚了  %+.1f ms") % timing_ms


func set_source(lane: int) -> void:
	if source == lane: return
	stop_follow()
	source = lane
	last_measurement = {}


func _schedule_public_dyad(wanted: bool) -> void:
	if wanted == _public_dyad_wanted: return
	_public_dyad_wanted = wanted
	_public_dyad_route.clear()
	_fast_edge = {}
	_fast_latest_pitch = {}
	_single_gate_point = {}
	_pending_single_rise = {}
	if probe != null and capture_active: probe.observe_public_onsets(wanted)


func _plain_public_notes(group: Array[Dictionary], pitched_articulations := false, max_midi := 93) -> Array[int]:
	var result: Array[int] = []
	if group.is_empty() or group.size() > 6: return result
	var mixed_dead_note := false
	for note in group:
		if _relaxed_harmonic(note): return []
		if not note.get("attack_required", true) or note.get("score_assist", false): return []
		if not note.get("pitch_required", true):
			if not pitched_articulations or not note.get("techniques", []).has("dead_note"): return []
			mixed_dead_note = true
			continue
		var slides_off_fret := int(note.get("slide_out_type", 0)) in [3, 4]
		var flat_slide_start := pitched_articulations and (group.size() > 1 or slides_off_fret) and _has_fixed_slide_attack(note)
		# The picked origin of an outgoing hammer or pull is a fixed pitch.
		# Its destination still goes through the linked articulation judge.
		var picked_legato_start := pitched_articulations and note.get("hammer_destination_id") != null and note.get("hammer_origin_id") == null
		for technique in note.get("techniques", []):
			if pitched_articulations and technique == "tie" and not _is_tie_extension(note): continue
			if flat_slide_start and technique in ["slide_out", "legato_slide", "shift_slide"]: continue
			if picked_legato_start and technique in ["hammer_on", "pull_off"]: continue
			if not pitched_articulations or technique not in ["palm_mute", "staccato", "tremolo", "let_ring", "accent", "brush"]: return []
		var midi := _attack_midi(note)
		if midi < 35 or midi > max_midi or result.has(midi): return []
		for point: Dictionary in note.get("pitch_curve", []):
			if not flat_slide_start and not is_equal_approx(float(point.midi), float(midi)): return []
		result.append(midi)
	if mixed_dead_note:
		var owner := _attack_group(group[0])
		if result.size() < 2 or group.any(func(note: Dictionary) -> bool: return _attack_group(note) != owner): return []
	return result


func _has_fixed_slide_attack(note: Dictionary) -> bool:
	if note.get("slide_origin_id") != null or int(note.get("slide_in_type", 0)) != 0: return false
	var slide_type := int(note.get("slide_out_type", 0))
	var allowed_types := [1, 2] if note.get("slide_target_id") != null else [3, 4]
	if slide_type not in allowed_types: return false
	var start := float(note.beat)
	var flat_beats := 0.0
	for point: Dictionary in note.get("pitch_curve", []):
		if not is_equal_approx(float(point.midi), float(note.midi)): break
		flat_beats = float(point.beat)
	# Only register the fixed portion of the written attack. A linked
	# destination goes through the slide judge. An out slide has no destination.
	return time_at_beat(start + flat_beats) - time_at_beat(start) >= 60000


# Pre-arm for nearby pitched groups; the public onset head never sees the score.
func _public_group_eligible(group: Array[Dictionary]) -> bool:
	if fast_routes_enabled and not _plain_public_notes(group, true).is_empty(): return true
	var notes := _plain_public_notes(group)
	if public_dyad_enabled and notes.size() >= 2: return true
	if score_points_enabled and notes.size() == 1: return true
	return public_single_enabled and notes.size() == 1 and notes[0] >= 55 and notes[0] <= 66


func _public_dyad_near(now: int) -> bool:
	var group: Array[Dictionary] = []
	var due := -1
	for note in target_notes:
		if note["status"] != "pending": continue
		var next_due := int(note["due_usec"])
		if due != next_due:
			if _public_group_eligible(group): return true
			if next_due > now + 160000: break
			group.clear()
			due = next_due
		group.append(note)
	return _public_group_eligible(group)


func _clear_score_points() -> void:
	_two_voice_fit = {}
	_harmonic_attack = {}
	_joint_dyad = {}
	_pending_single_rise = {}
	_single_gate_point = {}
	if _point_revision > 0 and probe != null: probe.set_score_points([])
	_point_revision = 0
	_point_group = -1
	_point_session = ""
	_point_midis.clear()
	_point_position = Vector2i(-1, -1)
	_point_upper_string_expert = false
	_wait_awarded_attacks.clear()


# Use the actual chart position, including a frozen wait. In ordinary play an
# earlier missed note must not keep later targets from arming.
func _fast_group(tick: int, arming := false) -> Array[Dictionary]:
	if wait_mode: return _next_wait_group()
	var distance := INF
	var due := -1
	for note in target_notes:
		if int(note.due_usec) > tick + roundi(active_hit_window_ms * 1000): break
		if (arming and (note.status != "pending" or note.has("omission_onset"))) or note.get("score_assist", false): continue
		var delta := absf(int(note.due_usec) - tick)
		if delta < distance and delta <= active_hit_window_ms * 1000:
			due = int(note.due_usec)
			distance = delta
	var result: Array[Dictionary] = []
	if due >= 0:
		for note in target_notes:
			if int(note.due_usec) > due: break
			if int(note.due_usec) == due: result.append(note)
	return result


func _update_score_points(now: int) -> void:
	if not score_points_enabled or practice_mode == "calibration" or (not wait_mode and not fast_routes_enabled) or not capture_active or calibrating or paused or probe == null: return
	var session := probe.score_point_session()
	if session.is_empty(): return
	var group := _fast_group(now - _active_offset_usec, true)
	var group_id := int(group[0].id) if not group.is_empty() and int(group[0].due_usec) <= now - _active_offset_usec + 180000 else -1
	var midis: Array[int] = []
	var root := -1
	var position := Vector2i(-1, -1)
	if group_id >= 0:
		midis = _plain_public_notes(group, fast_routes_enabled, 95)
		if not fast_routes_enabled and (midis.size() > 2 or (midis.size() == 2 and midis.min() < 67)): midis.clear()
		root = int(_chord_plans.get(group[0].beat, {}).get("root", -1))
		if group.size() == 1 and midis.size() == 1:
			position = Vector2i(int(group[0].string), int(group[0].fret))
	var upper_string_expert := fast_routes_enabled and string_count == 6 and position.x >= 3 \
		and (position.x >= 4 or position.y > 0)
	if group_id == _point_group and session == _point_session and midis == _point_midis \
			and position == _point_position and upper_string_expert == _point_upper_string_expert: return
	_joint_dyad = {}
	_two_voice_fit = {}
	_harmonic_attack = {}
	_single_gate_point = {}
	_pending_single_rise = {}
	_point_group = group_id
	_point_session = session
	_point_revision = probe.set_score_points(midis, root, upper_string_expert) if not midis.is_empty() or not _point_midis.is_empty() else 0
	_point_midis = midis
	_point_position = position
	_point_upper_string_expert = upper_string_expert


func handle_score_points(lane: int, event: Dictionary) -> void:
	if lane != source or not follow_active or not capture_active or paused or calibrating or (not wait_mode and not fast_routes_enabled) or not score_points_enabled: return
	if _point_midis.is_empty() or probe == null or not probe.clock_ready or _now() < count_in_until: return
	if str(event.get("session_id", "")) != _point_session or int(event.get("revision", 0)) != _point_revision: return
	if _point_session == _bound_source_session and int(event.get("discontinuities", 0)) < _bound_epoch: return
	var origin := float(event.get("onset_host_seconds", 0.0))
	var sample := float(event.get("sample_host_seconds", 0.0))
	if not is_finite(origin) or not is_finite(sample) or origin <= 0 or sample < origin: return
	var origin_wall := probe.host_to_ticks_usec(origin)
	var group := _fast_group(origin_wall - _wait_shift_usec - _active_offset_usec)
	if group.is_empty() or int(group[0].id) != _point_group: return
	# A point observation is emitted by the PCM tracker only while the shared gate
	# is open. Even a failed fit supplies a gate observation for a public edge.
	if fast_routes_enabled and _point_midis.size() == 1 and event.has("reference_similarity"):
		_single_gate_point = event
		if _try_single_rise(_pending_single_rise): return
		# This separate early fit requires the entire attack to resemble one string.
		# The strict scorer keeps its later periodicity and bass inspection.
		if _single_wave_matches(event):
			if _accept_fast_group(group, event, _point_midis, "single_wave", false): return
	if not event.get("used", false): return
	if event.get("recognition_path", "") == "recovered_dyad":
		if fast_routes_enabled and _point_midis.size() == 2:
			_try_recovered_dyad(group, event, sample)
		return
	if event.get("recognition_path", "") == "harmonic_attack":
		if fast_routes_enabled and _point_midis.size() >= 3 and int(event.get("onset_id", 0)) > 0:
			_harmonic_attack = event
			_try_harmonic_attack_agreement(_matching_fast_packet(event))
		return
	if event.get("recognition_path", "") == "joint_dyad":
		if fast_routes_enabled and _point_midis.size() == 2 and int(event.get("onset_id", 0)) > 0 and float(event.get("joint_score", 0.0)) >= 0.20:
			_joint_dyad = event
			_try_joint_dyad(_fast_latest_pitch)
		return
	var wave_path := str(event.get("recognition_path", ""))
	if wave_path in ["single_change", "treble_single"]:
		if wave_path == "treble_single" and not _point_upper_string_expert: return
		var independent := wave_path == "treble_single"
		var played: Array = event.get("midis", [])
		if fast_routes_enabled and _point_midis.size() == 1 and played.size() == 1 and int(played[0]) == _point_midis[0]:
			var native_id := int(event.get("onset_id", 0)) > 0
			var witness := _matching_fast_packet(event) if native_id else _fast_latest_pitch
			var applicable: bool = witness.get("session_id", "") == _point_session and int(witness.get("discontinuities", -1)) == int(event.get("discontinuities", 0)) and float(witness.get("sample_host_seconds", 0)) <= sample
			if not independent and _single_before_first_beat(group, origin, sample) \
					and (not applicable or not _attacked_midis(witness).has(_point_midis[0])): return
			# A very short fit beside a dominant old fret can match leakage
			# before a separate attack has been established.
			if not independent and not native_id and applicable and sample - origin < .016 \
					and FastAttack.ringing_neighbor(witness, _point_midis[0], origin, sample, .120): return
			if independent or not applicable or not FastAttack.has_strong_contradiction(witness, _point_midis, origin, false):
				# The PCM expert measures a new growth independently of the native
				# attack ID, whose broad-model estimate may already have been rejected.
				# Its pitch competition and fresh-low checks own this decision. The
				# broad model's provisional harmonics cannot veto its completed fit.
				_accept_fast_group(group, event, _point_midis, wave_path, native_id and not independent)
		return
	if wave_path in ["acoustic_soft", "spectral_repick", "voicing_change", "fresh_dyad"]:
		if not fast_routes_enabled or _point_midis.size() < 2: return
		var observed: Array[int] = []
		observed.assign(event.get("midis", []))
		if observed.size() >= 2:
			var nearby := _public_dyad_route.nearby(_point_session, int(event.get("discontinuities", 0)),
				origin, sample, .045, _fast_floor_host(group))
			if _public_dyad_route.has_adjacent_rival(nearby, _point_midis): return
		if _point_midis.size() == 2 and observed.size() == 2:
			_two_voice_fit = event
			var witnesses := _dual_pitch_witnesses(event, group, observed, origin, sample)
			if not witnesses.is_empty() and _accept_fast_group(group, event, observed, wave_path, int(event.get("onset_id", 0)) > 0):
				for edge in witnesses: _public_dyad_route.claim_single(edge)
				return
			if int(event.get("onset_id", 0)) > 0 and wave_path in ["voicing_change", "acoustic_soft"] \
					and _public_dyad_route.has_wave_fret_rival(_matching_fast_packet(event), _point_midis, origin, sample):
				return
		var upper_pair: bool = _point_midis.size() == 2 and _point_midis.min() >= 67
		# A weak high-register fit can match a neighboring second note. Keep
		# it as a corroborating observation and wait for a stronger route.
		if upper_pair and (wave_path == "acoustic_soft" or (wave_path == "voicing_change" and float(event.get("wave_score", 0.0)) < .80)):
			return
		if wave_path in ["voicing_change", "fresh_dyad"]:
			if wave_path == "fresh_dyad" and _point_midis.size() != 2: return
			var native_id := int(event.get("onset_id", 0)) > 0
			var voicing_packet := _matching_fast_packet(event) if native_id else _fast_latest_pitch
			if voicing_packet.get("session_id", "") != _point_session or int(voicing_packet.get("discontinuities", -1)) != int(event.get("discontinuities", 0)) or float(voicing_packet.get("sample_host_seconds", 0)) > sample:
				voicing_packet = {}
			# A measured complete strum is enough to keep the backing moving
			# inside its existing deadline while the broad model resolves it.
			if wait_mode and wave_path == "voicing_change" and native_id and _point_midis.size() >= 3 \
					and observed.size() == _point_midis.size() and _point_midis.all(observed.has) \
					and float(event.get("wave_score", 0.0)) >= .50 and not voicing_packet.is_empty() \
					and not voicing_packet.get("recognition_final", false) and not FastAttack.has_established_rival(voicing_packet, _point_midis):
				_bridge_measured_attack(event, _point_group, int(group[0].due_usec))
			var strong_upper_fit: bool = wave_path == "voicing_change" and native_id and upper_pair \
				and observed.has(_point_midis[0]) and observed.has(_point_midis[1])
			var contradiction := FastAttack.has_strong_contradiction(voicing_packet, _point_midis, origin, false)
			if contradiction and strong_upper_fit and not voicing_packet.get("recognition_final", false):
				contradiction = FastAttack.has_established_rival(voicing_packet, _point_midis)
			if not contradiction:
				_accept_fast_group(group, event, observed, wave_path, native_id)
		elif wave_path == "spectral_repick":
			if _point_midis.size() >= 3 and int(event.get("onset_id", -1)) == 0 and not FastAttack.has_strong_contradiction(_fast_latest_pitch, _point_midis, origin):
				_accept_fast_group(group, event, observed, wave_path, false)
		elif int(event.get("onset_id", 0)) > 0 and not observed.is_empty() and not FastAttack.has_strong_contradiction(_matching_fast_packet(event), _point_midis, origin):
			_accept_fast_group(group, event, observed, wave_path, true)
		return
	# The legacy direct point fit was validated for singles and high double stops.
	if _point_midis.size() > 2 or (_point_midis.size() == 2 and _point_midis.min() < 67): return
	var corroborating_edge: Dictionary = {}
	if _point_midis.size() == 1:
		corroborating_edge = _public_dyad_route.point_attack_edge(_point_midis[0], event)
		if corroborating_edge.is_empty(): return
	var earliest := maxi(_input_wall_floor, int(group[0].due_usec) + _wait_shift_usec - roundi(GOOD_MS * active_timing_scale * 1000))
	if probe.host_to_ticks_usec(origin) < earliest: return
	var packet := event.duplicate()
	packet["capture_session_id"] = _point_session
	packet["session_id"] = _point_session + "/points/" + str(event.get("discontinuities", 0))
	packet["onset_id"] = roundi(origin * 1e6)
	packet["onset_available_host_seconds"] = origin
	packet["onset_notes"] = _point_midis.duplicate()
	packet["recognition_measured"] = true
	packet["recognition_final"] = true
	packet["recognition_path"] = "score_points"
	var before := correct
	if wait_mode: _handle_wait_pitch(packet)
	else: _accept_fast_group(group, event, _point_midis, "score_points", false)
	if correct > before and not corroborating_edge.is_empty():
		_public_dyad_route.claim_single(corroborating_edge)


func handle_public_onset_voice(lane: int, event: Dictionary) -> void:
	if lane == source and capture_active and not paused and _public_dyad_wanted:
		if event.has("gate_open") and not event.gate_open: return
		if _public_dyad_route.observe(event) and fast_routes_enabled:
			_fast_edge = event
			if not _try_single_rise(event) and not _try_harmonic_attack_agreement(_fast_latest_pitch, event):
				_try_open_group_edge(event)


# When the pitch model hears a strum on two separate strings, its own gate
# snapshot and source clock suffice, including when native pitch stays unchanged.
func _try_open_group_edge(edge: Dictionary) -> bool:
	if not edge.get("gate_open", false) or not follow_active or calibrating or practice_mode == "calibration" or probe == null or not probe.clock_ready or _now() < count_in_until: return false
	var session := str(edge.session_id)
	var epoch := int(edge.get("discontinuities", 0))
	if session != probe.score_point_session() or (session == _bound_source_session and epoch < _bound_epoch): return false
	var origin := float(edge.estimated_host_seconds)
	var frontier := float(edge.source_host_seconds)
	if clock_usec.call() - probe.host_to_ticks_usec(frontier) > 100000: return false
	var group := _fast_group(probe.host_to_ticks_usec(origin) - _active_offset_usec - _wait_shift_usec)
	if group.size() < 2: return false
	var wanted := _plain_public_notes(group, true)
	if not wanted.has(int(edge.midi)): return false
	var cluster := _public_dyad_route.clustered(edge, wanted, _chord_plans.get(group[0].beat, {}), _fast_floor_host(group))
	if cluster.is_empty(): return false
	var fit := _two_voice_fit
	if wanted.size() == 2 and not fit.is_empty() and int(fit.get("revision", 0)) == _point_revision and fit.get("session_id", "") == session and int(fit.get("discontinuities", -1)) == epoch:
		var fit_origin := float(fit.onset_host_seconds)
		if absf(origin - fit_origin) <= .045 and float(fit.sample_host_seconds) <= frontier:
			var observed: Array[int] = []
			observed.assign(fit.midis)
			var paired := _dual_pitch_witnesses(fit, group, observed, fit_origin, frontier)
			if not paired.is_empty():
				var joined := fit.duplicate()
				joined["sample_host_seconds"] = frontier
				joined["decision_host_seconds"] = maxf(float(fit.decision_host_seconds), float(edge.get("decision_host_seconds", frontier)))
				if _accept_fast_group(group, joined, observed, "dual_pitch_agreement", int(fit.get("onset_id", 0)) > 0):
					for witness in paired: _public_dyad_route.claim_single(witness)
					_fast_edge = {}
					return true
	var recent := _fast_latest_pitch
	if recent.get("session_id", "") == session and int(recent.get("discontinuities", -1)) == epoch and float(recent.get("sample_host_seconds", 0)) <= frontier:
		if FastAttack.has_strong_contradiction(recent, wanted, origin, false): return false
	var packet := edge.duplicate()
	packet["onset_host_seconds"] = origin
	packet["sample_host_seconds"] = frontier
	if not _accept_fast_group(group, packet, cluster.midis, "public_attack", false): return false
	for witness: Dictionary in cluster.witnesses: _public_dyad_route.claim_single(witness)
	_fast_edge = {}
	return true


# Two distinct new pitch-model attacks can agree with the two independent PCM
# components even when the early native packet also contains ringing voices.
func _dual_pitch_witnesses(event: Dictionary, group: Array[Dictionary], observed: Array[int], origin: float, frontier: float) -> Array[Dictionary]:
	if _point_midis.size() != 2 or not observed.has(_point_midis[0]) or not observed.has(_point_midis[1]): return []
	var first := false
	var second := false
	var witnesses := _public_dyad_route.nearby(str(event.session_id), int(event.get("discontinuities", 0)), origin, frontier, .045, _fast_floor_host(group))
	for edge in witnesses:
		if edge.midi == _point_midis[0]: first = true
		elif edge.midi == _point_midis[1]: second = true
		else: return []
	if not first or not second: witnesses.clear()
	return witnesses


func _single_wave_matches(point: Dictionary) -> bool:
	return (float(point.reference_similarity) >= .86 and float(point.get("fraction", 0)) >= .80
		and float(point.get("strength", 0)) >= .50 and float(point.get("attack", 0)) >= .50
		and float(point.get("competing", INF)) <= .35)


func _single_before_first_beat(group: Array[Dictionary], origin: float, source_host: float) -> bool:
	if not wait_mode or correct > 0 or skipped > 0 or not _wait_completed_onsets.is_empty(): return false
	var due := int(group[0].due_usec) + _wait_shift_usec + _active_offset_usec
	var early_usec := roundi(GOOD_MS * active_timing_scale * 1000)
	return probe.host_to_ticks_usec(origin) < due - early_usec * .75 \
		and probe.host_to_ticks_usec(source_host) < due - early_usec * .25


# Weak adjacent transitions can connect two scored notes. Without an awarded
# preceding note the same energy transfer can be an isolated pitch drifting.
func _follows_awarded_neighbor(group: Array[Dictionary], edge: Dictionary) -> bool:
	if _wait_awarded_attacks.is_empty(): return false
	var previous := _wait_awarded_attacks[-1]
	var spacing := int(group[0].due_usec) - int(previous.due_usec)
	return spacing > 0 and spacing <= 250000 and previous.midis.size() == 1 \
		and absi(int(previous.midis[0]) - int(edge.midi)) == 1 and previous.session == edge.session_id \
		and int(previous.epoch) == int(edge.get("discontinuities", 0)) \
		and float(edge.estimated_host_seconds) - float(previous.origin) >= .030


# The pitch-specific public model fires on a new onset and presence crossing.
# A still-ringing previous note must not veto it as if it were struck again.
func _try_single_rise(edge: Dictionary) -> bool:
	if edge.is_empty() or not follow_active or calibrating or practice_mode == "calibration" or probe == null or not probe.clock_ready or _now() < count_in_until: return false
	if edge.session_id != probe.score_point_session() or (edge.session_id == _bound_source_session and int(edge.get("discontinuities", 0)) < _bound_epoch): return false
	var source_host := float(edge.source_host_seconds)
	var origin := float(edge.estimated_host_seconds)
	if clock_usec.call() - probe.host_to_ticks_usec(source_host) > 100000: return false
	var group := _fast_group(probe.host_to_ticks_usec(origin) - _active_offset_usec - _wait_shift_usec)
	if group.size() != 1: return false
	var wanted := _plain_public_notes(group, true)
	if wanted.size() != 1 or wanted[0] != int(edge.midi): return false
	# A free-running edge near the far side of the first window can originate
	# in the preceding rest. Require the measured-attack route there.
	if _single_before_first_beat(group, origin, source_host): return false
	var epoch := int(edge.get("discontinuities", 0))
	var prior := _fast_latest_pitch
	var recent: bool = prior.get("session_id", "") == edge.session_id and int(prior.get("discontinuities", 0)) == epoch
	if recent and not edge.get("await_neighbor_transition", false) and FastAttack.public_neighbor_tail(prior, edge):
		var contested := edge.duplicate()
		contested["await_neighbor_transition"] = true
		if _fast_edge == edge: _fast_edge = contested
		edge = contested
	# Keep the matching pitch across other strings reported in the same model row.
	_pending_single_rise = edge
	var frontier := float(prior.get("sample_host_seconds", 0)) if recent else 0.0
	var verified_frontier := source_host
	var decision := float(edge.get("decision_host_seconds", edge.get("available_host_seconds", source_host)))
	if edge.get("await_neighbor_transition", false):
		if float(edge.get("presence_logit", 0.0)) < .50 and not _follows_awarded_neighbor(group, edge): return false
		if not recent or not FastAttack.confirms_neighbor_transition(prior, edge): return false
		verified_frontier = maxf(verified_frontier, frontier)
		decision = maxf(decision, float(prior.get("decision_host_seconds", frontier)))
	# Old hosts and replays lack a gate snapshot in the public packet. Only an
	# actual nearby point observation or pitch packet can vouch for those edges.
	if not edge.get("gate_open", false):
		if edge.has("gate_open"): return false
		var point := _single_gate_point
		var point_frontier := float(point.get("sample_host_seconds", 0))
		var point_open: bool = point.get("session_id", "") == edge.session_id and int(point.get("discontinuities", 0)) == epoch and absf(source_host - point_frontier) <= .020
		var gate: Dictionary = prior.get("noise_gate", {})
		var measured_open: bool = recent and gate.get("gate_open", false) and not gate.get("calibrating", false) and source_host - frontier <= minf(.10, maxf(.012, float(gate.get("hold_ms", 0))*.001)) and frontier - source_host <= .035
		if recent and frontier >= point_frontier and not gate.get("gate_open", false): point_open = false
		if not point_open and not measured_open: return false
		if point_open:
			decision = maxf(decision, float(point.get("decision_host_seconds", point_frontier)))
			verified_frontier = maxf(verified_frontier, point_frontier)
		if measured_open:
			decision = maxf(decision, float(prior.get("decision_host_seconds", frontier)))
			verified_frontier = maxf(verified_frontier, frontier)
	if recent and absf(origin - float(prior.get("onset_host_seconds", 0))) <= .040:
		decision = maxf(decision, float(prior.get("decision_host_seconds", frontier)))
		verified_frontier = maxf(verified_frontier, frontier)
		var strong_edge: bool = edge.get("gate_open", false) and float(edge.get("onset_logit", 0.0)) >= .85 \
			and float(edge.get("presence_logit", 0.0)) >= .35
		var native_origin := float(prior.get("onset_host_seconds", 0.0))
		var adjacent: bool = prior.get("notes", []).any(func(voice: Dictionary) -> bool:
			return voice.get("stable", false) and absi(int(voice.midi) - wanted[0]) == 1 \
				and float(voice.get("observed_host_seconds", 0.0)) >= native_origin)
		var point := _single_gate_point
		var same_point: bool = point.get("session_id", "") == edge.session_id and int(point.get("discontinuities", 0)) == epoch and absf(float(point.get("onset_host_seconds", 0)) - origin) <= .060
		# A clear positive waveform fit and a separate per-pitch onset can
		# outvote unconfirmed transient peaks, with stable rivals protected.
		var contrasting_fit: bool = strong_edge and not adjacent and same_point \
			and float(point.get("coverage", 0.0)) >= .55 and float(point.get("fraction", 0.0)) >= .5 \
			and float(point.get("attack", 0.0)) >= .90 and float(point.get("competing", INF)) <= .10 \
			and not FastAttack.has_established_rival(prior, wanted) and not prior.get("recognition_final", false)
		var growing_target: bool = edge.get("gate_open", false) and not adjacent \
			and float(edge.get("presence_logit", 0.0)) >= .5 and FastAttack.corroborates_single_edge(prior, wanted)
		# A strong pitch-specific rise can lead while the broadband route has
		# only provisional candidates. Already measured neighboring frets and
		# a stale candidate for this pitch still require independent evidence.
		var model_leads: bool = edge.get("gate_open", false) and float(edge.get("onset_logit", 0.0)) >= .75 \
			and float(edge.get("presence_logit", 0.0)) >= .65 and not adjacent \
			and not prior.get("recognition_measured", false) \
			and not prior.get("onset_candidates", []).any(func(voice: Dictionary) -> bool: return int(voice.midi) == wanted[0])
		if not (contrasting_fit or growing_target or model_leads) and FastAttack.has_strong_contradiction(prior, wanted, origin, false): return false
		# A newly opened native attack can contain the target and another struck
		# string. Demand some target dominance before spending that ambiguous pick.
		var confident_edge: bool = strong_edge and not adjacent and prior.get("onset_candidates", []).is_empty()
		var native_notes: Array[int] = []
		native_notes.assign(prior.get("onset_notes", []))
		if contrasting_fit:
			decision = maxf(decision, float(point.get("decision_host_seconds", point.sample_host_seconds)))
			verified_frontier = maxf(verified_frontier, float(point.sample_host_seconds))
		elif not (confident_edge or growing_target or model_leads) and prior.has("onset_candidates") and not native_notes.has(wanted[0]):
			if not same_point or float(point.get("reference_similarity", 0)) < .65 or float(point.get("competing", INF)) > .35: return false
			decision = maxf(decision, float(point.get("decision_host_seconds", point.sample_host_seconds)))
			verified_frontier = maxf(verified_frontier, float(point.sample_host_seconds))
	var packet := edge.duplicate()
	packet["onset_host_seconds"] = origin
	packet["sample_host_seconds"] = verified_frontier
	packet["decision_host_seconds"] = decision
	var witnesses := _public_dyad_route.nearby(str(edge.session_id), epoch, origin, source_host, .000001, _fast_floor_host(group))
	if not _accept_fast_group(group, packet, wanted, "public_attack", false): return false
	for witness in witnesses:
		if int(witness.midi) == wanted[0]: _public_dyad_route.claim_single(witness)
	_fast_edge = {}
	_pending_single_rise = {}
	return true


# Consume model rows only when a packet at or beyond their source frontier
# confirms an open recognition gate. The estimated attack drives chart ownership.
func _matching_fast_packet(event: Dictionary) -> Dictionary:
	if _fast_latest_pitch.get("session_id", "") != event.get("session_id", "") or int(_fast_latest_pitch.get("discontinuities", 0)) != int(event.get("discontinuities", 0)): return {}
	if int(_fast_latest_pitch.get("onset_id", 0)) != int(event.get("onset_id", 0)): return {}
	return _fast_latest_pitch


func _try_recovered_dyad(group: Array[Dictionary], event: Dictionary, sample: float) -> void:
	var observed: Array[int] = []
	observed.assign(event.get("midis", []))
	if observed != _point_midis: return
	var recent := _matching_fast_packet(event)
	if recent.get("onset_method", "") != "damped_recovery" or FastAttack.has_established_rival(recent, observed): return
	var measured := float(recent.get("sample_host_seconds", 0.0))
	if measured < float(event.onset_host_seconds) or measured > sample + .000001: return
	var gate: Dictionary = recent.get("noise_gate", {})
	if not gate.get("gate_open", false) or gate.get("calibrating", false): return
	var modeled: Array[int] = []
	modeled.assign(recent.get("causal_model", {}).get("present_midis", []))
	if not observed.all(modeled.has): return
	var stable: Array[int] = []
	for voice: Dictionary in recent.get("notes", []):
		if voice.get("stable", false) and absf(float(voice.get("cents", INF))) <= 35.0:
			stable.append(int(voice.midi))
	if observed.all(stable.has): _accept_fast_group(group, event, observed, "recovered_dyad", true)


# The harmonic model supplies measured weak voices. A separate onset
# detector must also witness this attack before it can spend a score group.
func _try_harmonic_attack_agreement(pitch: Dictionary, edge: Dictionary = {}) -> bool:
	var fit := _harmonic_attack
	if fit.is_empty() or pitch.is_empty() or not follow_active or probe == null or not probe.clock_ready: return false
	var session := str(fit.session_id)
	var epoch := int(fit.get("discontinuities", 0))
	var onset := int(fit.onset_id)
	if pitch.get("session_id", "") != session or int(pitch.get("discontinuities", 0)) != epoch \
			or int(pitch.get("onset_id", 0)) != onset: return false
	var gate: Dictionary = pitch.get("noise_gate", {})
	if not gate.get("gate_open", false) or gate.get("calibrating", false): return false
	var origin := float(fit.onset_host_seconds)
	var pitch_sample := float(pitch.get("sample_host_seconds", 0.0))
	var sample := maxf(float(fit.sample_host_seconds), pitch_sample)
	var decision := maxf(float(fit.get("decision_host_seconds", fit.sample_host_seconds)), float(pitch.get("decision_host_seconds", pitch_sample)))
	if not edge.is_empty():
		if edge.session_id != session or int(edge.get("discontinuities", 0)) != epoch or not edge.get("gate_open", false): return false
		sample = maxf(sample, float(edge.source_host_seconds))
		decision = maxf(decision, float(edge.get("decision_host_seconds", edge.source_host_seconds)))
	# A later onset row must not spend a weak fit from the preceding window
	# before the harmonic model has had a chance to refine its voices.
	if sample - float(fit.sample_host_seconds) > .010 and float(fit.get("wave_score", 0.0)) < .60: return false
	if sample - origin > .115 or FastAttack.has_established_rival(pitch, _point_midis): return false
	var group := _fast_group(probe.host_to_ticks_usec(origin) - _wait_shift_usec - _active_offset_usec)
	if group.is_empty() or int(group[0].id) != _point_group: return false
	var wanted := _point_midis
	var heard: Array[int] = []
	heard.assign(fit.midis)
	if heard.size() < 2 or not heard.all(wanted.has): return false
	var independent := false
	if pitch.get("recognition_measured", false):
		for midi: int in pitch.get("onset_notes", []):
			if not wanted.has(midi): return false
			independent = true
			if not heard.has(midi): heard.append(midi)
	var witnesses := _public_dyad_route.nearby(session, epoch, origin, sample, .040, _fast_floor_host(group))
	if _public_dyad_route.has_adjacent_rival(witnesses, wanted): return false
	for witness in witnesses:
		var midi := int(witness.midi)
		if not wanted.has(midi): continue
		# A weak public rise may confirm the timing of a fitted voice, but
		# adding a voice missing from the fit needs stronger agreement.
		if not heard.has(midi):
			if float(witness.support) < .67: continue
			heard.append(midi)
		independent = true
	if not independent: return false
	var packet := fit.duplicate()
	packet["sample_host_seconds"] = sample
	packet["decision_host_seconds"] = decision
	if not _accept_fast_group(group, packet, heard, "harmonic_attack", true): return false
	for witness in witnesses:
		if heard.has(int(witness.midi)): _public_dyad_route.claim_single(witness)
	return true


# Some native pitches are published only on a changed state. When the last
# measured gate remains in its actual hold period and belongs to an older
# pluck, an independent new model row need not wait for another pitch packet.
# Process buffered same-frame edges together after the input poll.
func _try_detached_edge() -> void:
	if _fast_edge.is_empty() or _fast_latest_pitch.is_empty() or probe == null or not probe.clock_ready: return
	var prior := _fast_latest_pitch
	var edge := _fast_edge
	if prior.get("session_id", "") != edge.session_id or int(prior.get("discontinuities", 0)) != int(edge.get("discontinuities", 0)): return
	var gate: Dictionary = prior.get("noise_gate", {})
	var source_host := float(edge.source_host_seconds)
	if clock_usec.call() - probe.host_to_ticks_usec(source_host) > 100000:
		_fast_edge = {}
		return
	var elapsed := source_host - float(prior.get("sample_host_seconds", 0))
	if elapsed < 0 or elapsed > minf(0.100, float(gate.get("hold_ms", 0)) * 0.001) or not gate.get("gate_open", false) or gate.get("calibrating", false): return
	var origin := float(edge.estimated_host_seconds)
	if float(prior.get("onset_host_seconds", origin)) >= origin - 0.075: return
	if probe.host_to_ticks_usec(source_host) < _input_wall_floor or _now() < count_in_until: return
	var group := _fast_group(probe.host_to_ticks_usec(origin) - _active_offset_usec - _wait_shift_usec)
	var wanted := _plain_public_notes(group, true)
	if wanted.is_empty(): return
	if wanted.size() == 1 and int(edge.midi) == wanted[0] \
			and (edge.get("await_neighbor_transition", false) or FastAttack.public_neighbor_tail(prior, edge)): return
	var cluster := _public_dyad_route.clustered(edge, wanted, _chord_plans.get(group[0].beat, {}), _fast_floor_host(group))
	if cluster.is_empty(): return
	var packet := edge.duplicate()
	packet["onset_host_seconds"] = origin
	packet["sample_host_seconds"] = source_host
	if _accept_fast_group(group, packet, cluster.midis, "public_attack", false):
		for witness: Dictionary in cluster.witnesses: _public_dyad_route.claim_single(witness)
		_fast_edge = {}


# The trained dyad model scores the pair. Attribute each voice to the same pick
# before letting that hypothesis advance the chart.
func _try_joint_dyad(pitch: Dictionary) -> bool:
	if _joint_dyad.is_empty() or pitch.is_empty(): return false
	var event := _joint_dyad
	var origin := float(event.onset_host_seconds)
	var sample := float(pitch.get("sample_host_seconds", 0))
	if sample - origin > 0.10:
		_joint_dyad = {}
		return false
	if pitch.get("session_id", "") != event.session_id or int(pitch.get("discontinuities", 0)) != int(event.get("discontinuities", 0)): return false
	if int(pitch.get("onset_id", 0)) != int(event.onset_id) or sample < origin: return false
	var gate: Dictionary = pitch.get("noise_gate", {})
	if not gate.get("gate_open", false) or gate.get("calibrating", false): return false
	if FastAttack.has_strong_contradiction(pitch, _point_midis, origin, false): return false
	var heard: Array[int] = []
	if pitch.get("recognition_measured", false):
		for midi: int in pitch.get("onset_notes", []):
			if _point_midis.has(midi) and not heard.has(midi): heard.append(midi)
	for voice: Dictionary in pitch.get("onset_evidence", []):
		var midi := int(voice.midi)
		if int(voice.get("onset_id", 0)) == int(event.onset_id) and voice.get("fundamental_growth", false) and _point_midis.has(midi) and not heard.has(midi):
			heard.append(midi)
	# A stable component and a rising fundamental can corroborate the quieter
	# voice before it joins the broad detector's attacked-note list.
	for voice: Dictionary in pitch.get("onset_candidates", []):
		var midi := int(voice.midi)
		if not _point_midis.has(midi) or heard.has(midi) or int(voice.get("onset_id", 0)) != int(event.onset_id): continue
		if not voice.get("fundamental_growth", false) or int(voice.get("growth_hops", 0)) < 2 or int(voice.get("harmonic_support", 0)) < 2: continue
		for active: Dictionary in pitch.get("notes", []):
			if int(active.midi) == midi and active.get("stable", false) and absf(float(active.get("cents", INF))) <= 45.0:
				heard.append(midi)
				break
	var group := _fast_group(probe.host_to_ticks_usec(origin) - _wait_shift_usec - _active_offset_usec)
	if group.is_empty() or int(group[0].id) != _point_group: return false
	var edges := _public_dyad_route.nearby(str(event.session_id), int(event.get("discontinuities", 0)), origin,
			maxf(sample, float(event.sample_host_seconds)), 0.040, _fast_floor_host(group))
	for edge in edges:
		var midi := int(edge.midi)
		if _point_midis.has(midi) and not heard.has(midi): heard.append(midi)
	if heard.is_empty(): return false
	var packet := event.duplicate()
	packet["sample_host_seconds"] = maxf(sample, float(event.sample_host_seconds))
	packet["decision_host_seconds"] = maxf(float(event.decision_host_seconds), float(pitch.get("decision_host_seconds", sample)))
	if not _accept_fast_group(group, packet, heard, "joint_dyad", true): return false
	for edge in edges:
		if heard.has(int(edge.midi)): _public_dyad_route.claim_single(edge)
	_joint_dyad = {}
	return true


func _try_fast_packet(pitch: Dictionary) -> bool:
	if probe == null or not probe.clock_ready or _now() < count_in_until: return false
	var session := str(pitch.get("session_id", ""))
	var epoch := int(pitch.get("discontinuities", 0))
	var sample := float(pitch.get("sample_host_seconds", 0.0))
	if sample <= 0: return false
	if not _fast_edge.is_empty() and _fast_edge.session_id == session and int(_fast_edge.get("discontinuities", 0)) == epoch and float(_fast_edge.source_host_seconds) <= sample:
		var edge := _fast_edge
		var edge_origin := float(edge.estimated_host_seconds)
		var edge_wall := probe.host_to_ticks_usec(edge_origin)
		var edge_group := _fast_group(edge_wall - _active_offset_usec - _wait_shift_usec)
		var edge_wanted := _plain_public_notes(edge_group, true)
		if sample - float(edge.source_host_seconds) > 0.065:
			_fast_edge = {}
		elif not edge_wanted.is_empty() and not (edge_wanted.size() == 1 and int(edge.midi) == edge_wanted[0] \
				and (edge.get("await_neighbor_transition", false) or FastAttack.public_neighbor_tail(pitch, edge))):
			var cluster := _public_dyad_route.clustered(edge, edge_wanted, _chord_plans.get(edge_group[0].beat, {}), _fast_floor_host(edge_group))
			if not cluster.is_empty() and not FastAttack.has_strong_contradiction(pitch, edge_wanted, edge_origin):
				var packet := edge.duplicate()
				packet["onset_host_seconds"] = edge_origin
				packet["onset_available_host_seconds"] = edge_origin
				packet["sample_host_seconds"] = sample
				packet["decision_host_seconds"] = pitch.get("decision_host_seconds", sample)
				if _accept_fast_group(edge_group, packet, cluster.midis, "public_attack", false):
					for witness: Dictionary in cluster.witnesses: _public_dyad_route.claim_single(witness)
					_fast_edge = {}
					return true
	var onset := int(pitch.get("onset_id", 0))
	var origin := float(pitch.get("onset_host_seconds", 0.0))
	if onset <= 0 or origin <= 0 or sample - origin > 0.160 or not pitch.has("onset_evidence"): return false
	if wait_mode and onset <= int(_wait_completed_onsets.get(session, 0)): return false
	var wall := probe.host_to_ticks_usec(origin)
	var group := _fast_group(wall - _active_offset_usec - _wait_shift_usec)
	if group.size() < 2 or group.size() > 6: return false
	var wanted := _plain_public_notes(group, true)
	if wanted.is_empty() or origin < _fast_floor_host(group) or FastAttack.has_strong_contradiction(pitch, wanted, origin, false): return false
	var witnesses := _public_dyad_route.nearby(session, epoch, origin, sample, 0.040, _fast_floor_host(group))
	var observed := FastAttack.packet_voices(pitch, wanted, _chord_plans.get(group[0].beat, {}), witnesses)
	if observed.is_empty() or not _accept_fast_group(group, pitch, observed, "packet_roles", true): return false
	for edge in witnesses: _public_dyad_route.claim_single(edge)
	return true


func _try_repeated_voicing(pitch: Dictionary) -> bool:
	if probe == null or not probe.clock_ready or _now() < count_in_until: return false
	if pitch.get("onset_method", "") not in ["energy_rise", "band_novelty", "damped_recovery"] or int(pitch.get("onset_id", 0)) <= 0: return false
	var origin := float(pitch.get("onset_host_seconds", 0.0))
	var sample := float(pitch.get("sample_host_seconds", 0.0))
	if not is_finite(origin) or not is_finite(sample) or origin <= 0 or sample - origin < .024 or sample - origin > .135: return false
	var wall := probe.host_to_ticks_usec(origin)
	if int(clock_usec.call()) - probe.host_to_ticks_usec(sample) > 100000: return false
	var group := _fast_group(wall - _wait_shift_usec - _active_offset_usec)
	var wanted := _plain_public_notes(group)
	if wanted.size() < 2 or not group.any(func(note: Dictionary) -> bool: return note.status == "pending"): return false
	var evidence := _fast_evidence(pitch, "repeated_voicing", true)
	if _wait_error_keys.has(evidence.key): return false
	var plan: Dictionary = _chord_plans.get(group[0].beat, {})
	var reference_age := _repeated_voicing_reference_age(group, wanted, plan, evidence)
	if reference_age < 0.0: return false
	var strict_plan := {} if reference_age > .650 else plan
	var observed := FastAttack.repeated_voices(pitch, wanted, strict_plan, origin, sample, reference_age > .650)
	return not observed.is_empty() and _accept_fast_group(group, pitch, observed, "repeated_voicing", true)


func _repeated_voicing_reference_age(group: Array[Dictionary], wanted: Array[int], plan: Dictionary, evidence: Dictionary) -> float:
	var index := target_notes.find(group[0])
	if index < 1: return -1.0
	var due := int(group[0].due_usec)
	var previous_due := int(target_notes[index - 1].due_usec)
	var spacing := due - previous_due
	if spacing <= 0 or spacing > 450000: return -1.0
	var prior: Array[Dictionary] = []
	var preceding_end := previous_due
	var prior_complete := true
	while index > 0 and int(target_notes[index - 1].due_usec) == previous_due:
		index -= 1
		var note := target_notes[index]
		if note.status != "hit" or note.has("omission_onset"): prior_complete = false
		preceding_end = maxi(preceding_end, previous_due + int(note.duration_usec))
		prior.append(note)
	if prior.size() != group.size() or due > preceding_end + 80000 or _plain_public_notes(prior).size() != wanted.size(): return -1.0
	for note in group:
		if not prior.any(func(p: Dictionary) -> bool: return p.string == note.string and p.fret == note.fret and p.midi == note.midi):
			return -1.0
	var origin := float(evidence.onset_host_seconds)
	for attack in _wait_awarded_attacks:
		if int(attack.due_usec) != previous_due or attack.session != evidence.capture_session or attack.epoch != evidence.epoch: continue
		if attack.key == evidence.key: continue
		var independently_complete: bool = prior_complete and attack.midis.size() == wanted.size() and wanted.all(attack.midis.has)
		if not independently_complete:
			if not attack.get("repeated_shape", false): continue
			var measured: Array[int] = []
			measured.assign(attack.midis)
			if not ChordVoicing.covers_attack(plan, wanted, measured): continue
		var elapsed := origin - float(attack.origin)
		var maximum_age := 1.350 if wait_mode and independently_complete else .650
		if elapsed >= maxf(.055, .55 * float(spacing) / 1e6) and elapsed <= maximum_age and origin > float(attack.sample_frontier):
			return elapsed
	return -1.0


func _native_single_fret_conflict(pitch: Dictionary) -> bool:
	# Only disagree with an uncorroborated native candidate. A strong
	# adjacent JIT attack must also be present in the independent PCM voices.
	if not pitch.get("recognition_measured", false): return false
	var attacked := _attacked_midis(pitch)
	if attacked.is_empty(): return false
	var origin := float(pitch.get("onset_host_seconds", 0.0))
	var sample := float(pitch.get("sample_host_seconds", 0.0))
	if origin <= 0.0 or sample < origin: return false
	var group := _fast_group(probe.host_to_ticks_usec(origin) - _active_offset_usec - _wait_shift_usec)
	if group.size() != 1: return false
	var wanted := _plain_public_notes(group, true)
	if wanted.size() != 1 or not attacked.has(wanted[0]): return false
	var present: Array[int] = []
	present.assign(pitch.get("causal_model", {}).get("present_midis", []))
	if present.has(wanted[0]): return false
	var measured_neighbors: Array[int] = []
	var target_growth := false
	for voice: Dictionary in pitch.get("onset_evidence", []):
		var midi := int(voice.midi)
		if midi == wanted[0]:
			if voice.get("actual_partial_support", false): return false
			target_growth = int(voice.get("growth_hops", 0)) >= 3
		if absi(midi - wanted[0]) == 1 and voice.get("fundamental_growth", false) \
				and int(voice.get("growth_hops", 0)) >= 3:
			measured_neighbors.append(midi)
	for voice: Dictionary in pitch.get("notes", []):
		var midi := int(voice.midi)
		var observed := float(voice.get("observed_host_seconds", 0))
		if absf(float(voice.get("cents", INF))) > 35 or observed < origin or observed > sample or sample - observed > .035: continue
		if midi == wanted[0] and target_growth and voice.get("stable", false): return false
		if absi(midi - wanted[0]) == 1 and present.has(midi) and midi not in measured_neighbors:
			measured_neighbors.append(midi)
	if measured_neighbors.is_empty(): return false
	var witnesses := _public_dyad_route.nearby(str(pitch.session_id), int(pitch.get("discontinuities", 0)),
		origin, sample, .040, _fast_floor_host(group))
	return witnesses.any(func(edge: Dictionary) -> bool:
		return float(edge.support) >= .75 and measured_neighbors.has(int(edge.midi)))


func _fast_floor_host(group: Array[Dictionary], use_extended_anchor := true) -> float:
	var due := int(group[0].due_usec)
	var early_usec := roundi(GOOD_MS * active_timing_scale * 1000)
	var floor_host := float(due + _wait_shift_usec + _active_offset_usec - early_usec) / 1e6 + probe.clock_offset_seconds
	if wait_mode:
		# A recognition wait can move the visual chart behind a player who
		# keeps the beat. Anchor the next stroke to the preceding measured
		# attack, with at most 100 ms of relief and the same live input floor.
		var max_spacing := 2000000 if use_extended_anchor and _wait_shift_usec > 0 else 250000
		var capture := probe.score_point_session()
		for i in range(_wait_awarded_attacks.size() - 1, -1, -1):
			var prior := _wait_awarded_attacks[i]
			var spacing := due - int(prior.due_usec)
			if spacing <= 0 or spacing > max_spacing or prior.session != capture or int(prior.epoch) != _bound_epoch: continue
			var previous := float(prior.origin)
			var continuation_floor := previous + maxf(.030, float(spacing - mini(early_usec, 70000)) / 1e6)
			floor_host = minf(floor_host, maxf(floor_host - .100, continuation_floor))
			break
	return maxf(floor_host, float(_input_wall_floor) / 1e6 + probe.clock_offset_seconds)


func _fast_evidence(packet: Dictionary, path: String, native_id: bool) -> Dictionary:
	var origin := float(packet.get("onset_host_seconds", 0.0))
	var capture := str(packet.get("session_id", ""))
	var epoch := int(packet.get("discontinuities", 0))
	var session := capture if native_id else "%s/%s/%d" % [capture, path, epoch]
	var onset := int(packet.get("onset_id", 0)) if native_id else roundi(origin * 1e6)
	return {"session_id": session, "capture_session": capture, "epoch": epoch, "detector": path,
		"onset_host_seconds": origin, "onset_id": onset, "key": "%s/%d" % [session, onset]}


func _fast_mixed_attack(packet: Dictionary, path: String, native_id: bool, bass: int) -> bool:
	if not native_id or int(packet.get("onset_id", 0)) <= 0: return false
	# These PCM fits carry a native ID only when bound to a broadband or
	# band-novelty attack. Model-only and unbound score fits lack this witness.
	if path in ["voicing_change", "acoustic_soft", "harmonic_attack", "joint_dyad"]: return true
	var gate: Dictionary = packet.get("noise_gate", {})
	if not gate.get("gate_open", false) or gate.get("calibrating", false) \
			or packet.get("onset_method", "") not in ["energy_rise", "band_novelty"]: return false
	# A mixed strum can produce a short false bass candidate from its noise.
	# A non-wave route also needs a measured bass or a fresh stable bass
	# observation independently of the earlier candidate.
	if packet.get("recognition_measured", false) and _attacked_midis(packet).has(bass): return true
	var origin := float(packet.get("onset_host_seconds", 0))
	var frontier := float(packet.get("sample_host_seconds", 0))
	for voice: Dictionary in packet.get("notes", []):
		var observed := float(voice.get("observed_host_seconds", 0))
		if int(voice.midi) == bass and voice.get("stable", false) and absf(float(voice.get("cents", INF))) <= 35.0 \
				and float(voice.get("confidence", 0.0)) >= .85 and origin <= observed and observed <= frontier: return true
	return false


# An accepted coarse voicing releases transport once. Credit only the exact
# written tones actually observed; the ledger can inspect every played MIDI.
func _accept_fast_group(group: Array[Dictionary], packet: Dictionary, observed: Array[int], path: String, native_id: bool) -> bool:
	if group.is_empty() or observed.is_empty() or probe == null or not probe.clock_ready: return false
	var evidence := _fast_evidence(packet, path, native_id)
	var origin := float(evidence.onset_host_seconds)
	var due := int(group[0].due_usec)
	var sample := float(packet.get("sample_host_seconds", 0.0))
	if origin <= 0 or origin < _fast_floor_host(group) - 0.000001 or sample < origin: return false
	# In the extra tempo window, the written waveform must grow at least as
	# strongly as the loudest competing pitch. Its ordinary window is unchanged.
	if wait_mode and path == "voicing_change" and float(packet.get("wave_score", 0.0)) < .50 \
			and origin < _fast_floor_host(group, false) - 0.000001: return false
	var wall := probe.host_to_ticks_usec(origin)
	var tick := wall - _wait_shift_usec - _active_offset_usec
	if not wait_mode and absf(tick - due) > active_hit_window_ms * 1000: return false
	if wait_mode and (int(evidence.onset_id) <= int(_wait_completed_onsets.get(evidence.session_id, 0)) or int(evidence.onset_id) < int(_wait_rejected_before_onsets.get(evidence.session_id, 0))): return false
	if wait_mode and _seen_onsets.has(evidence.key) and _seen_onsets[evidence.key] != int(group[0].id): return false
	if _seen_onsets.has(evidence.key) and not wait_mode and _onset_groups.get(evidence.key, "") != _attack_group(group[0]): return false
	var dedup := packet.duplicate()
	dedup["capture_session_id"] = evidence.capture_session
	dedup["recognition_path"] = path
	if not _other_detector_attack(dedup, observed, due).is_empty(): return false
	var wanted := _plain_public_notes(group, true, 95)
	if not ChordVoicing.covers_attack(_chord_plans.get(group[0].beat, {}), wanted, observed): return false
	# A rapid two-string slide attack still needs both starting pitches and
	# cannot discard a separately established third pitch.
	if wanted.size() == 2 and group.size() == 2 and group.all(_has_fixed_slide_attack):
		var recent := _fast_latest_pitch
		if str(recent.get("session_id", "")) == str(evidence.capture_session) and int(recent.get("discontinuities", 0)) == int(evidence.epoch) \
				and absf(float(recent.get("onset_host_seconds", 0.0)) - origin) <= .075:
			var fit: Dictionary = recent.get("causal_model", {}).get("refinement", {})
			if FastAttack.has_established_rival(recent, wanted) or fit.get("independent_acoustic_midis", []).any(func(midi: Variant) -> bool:
				return not wanted.has(int(midi))): return false
	# Muted strings contribute rhythm to a mixed attack, never a target pitch.
	# Preserve the same actual-onset requirement when the pitched voices use
	# an independent score fit.
	if wanted.size() < group.size() and not _fast_mixed_attack(packet, path, native_id, int(wanted.min())): return false
	var confirmed: Array[Dictionary] = []
	for note in group:
		if note.status == "pending" and (not note.get("pitch_required", true) or observed.has(_attack_midi(note))):
			confirmed.append(note)
	if confirmed.is_empty(): return false
	if wait_mode:
		for note in confirmed: _wait_evidence[int(note.id)] = evidence
		_advance_wait_to(due, group)
	else:
		_consume_attack(evidence.key)
		_onset_groups[evidence.key] = _attack_group(group[0])
	evidence["wall_usec"] = wall
	evidence["due_usec"] = due
	if group.size() >= 2:
		# A later native revision may isolate a string of this same strum,
		# including a string omitted by the fast grade. Keep group ownership
		# until its observed sample frontier without awarding that string.
		evidence["voicing"] = wanted
		evidence["sample_frontier"] = sample
		if path == "repeated_voicing":
			evidence["repeated_shape"] = true
		elif native_id and observed.size() < wanted.size() and observed.all(wanted.has) and _plain_public_notes(group) == wanted:
			# A normally accepted chord shell may carry an already confirmed
			# hand shape forward, even when this strum omitted an optional tone.
			var plan: Dictionary = _chord_plans.get(group[0].beat, {})
			var previous_age := _repeated_voicing_reference_age(group, wanted, plan, evidence)
			evidence["repeated_shape"] = previous_age >= 0.0 and previous_age <= .650
	var timing := 0.0 if wait_mode else float(tick - due) / 1000.0
	var grade := "PERFECT" if wait_mode else grade_for(timing, active_timing_scale)
	var latency := maxf(0.0, (float(packet.get("decision_host_seconds", sample)) - origin) * 1000)
	for note in confirmed:
		_award_note(note, grade, timing, _now() if wait_mode else tick + _active_offset_usec)
		if not wait_mode: _record_hit_timing(timing, true, latency)
		judged.emit({"id": note.id, "grade": grade, "reason": "wait_correct" if wait_mode else "fast_correct",
			"recognition_path": path, "onset_id": evidence.onset_id, "session_id": evidence.session_id,
			"capture_session_id": evidence.capture_session, "onset_host_seconds": origin, "input_wall_usec": wall,
			"onset_notes": observed, "actual_midi": _attack_midi(note) if note.get("pitch_required", true) else -1,
			"midi": note.midi, "fret": note.fret,
			"string": note.string, "due_usec": due, "timing_ms": timing, "input_ms": latency})
	for midi in observed: _remember_awarded_attack(evidence, midi)
	for note in group:
		if note.status == "pending":
			if wait_mode: _omit_chord_voice(note, evidence.onset_id, evidence.session_id)
			else: note["omission_onset"] = evidence.key
	if wait_mode:
		_complete_wait_onset(evidence.session_id, evidence.onset_id)
		_finish_wait(confirmed)
		_wait_evidence.clear()
	last_grade = grade
	last_judgement = grade
	has_timing_result = true
	last_timing_ms = timing
	judgement_until_usec = _now() + 500000
	_refresh_target()
	# The analysis worker may consume the next audio block before the next
	# Godot frame. Send the next target as soon as this pick is accounted for.
	_update_score_points(_now())
	changed.emit()
	return true


func set_capture(active: bool, preserve_follow := false) -> void:
	if not active:
		_schedule_public_dyad(false)
		_clear_score_points()
	capture_active = active
	if not active:
		if preserve_follow: pause_follow()
		else: stop_follow()
		sounding_midi = -1
		sounding_midis.clear()
		sounding_pitches.clear()
		sounding_until_usec = 0
		_harmonic_until_usec = 0; _harmonic_until_wall = 0
		_seen_onsets.clear()
		_wait_completed_onsets.clear()
		_wait_rejected_before_onsets.clear()
		last_measurement = {}


func set_calibrating(value: bool) -> void:
	if value and not calibrating and not paused and phase != "complete": stop_follow()
	calibrating = value


func start_follow(tempo := 60.0) -> void:
	rhythm_mode = 1
	var notes: Array[Dictionary] = []
	for bar in range(6):
		var beat := bar * 4.0
		var string_index := 5 - bar
		for duration in RHYTHMS[rhythm_mode]:
			notes.append({"beat": beat, "duration_beats": float(duration), "midi": OPEN_STRINGS[string_index], "string": string_index, "fret": 0})
			beat += float(duration)
	start_chart(notes, tempo, 24.0, false)


static func calibration_chart(tempo := 60.0) -> Dictionary:
	var notes: Array[Dictionary] = []
	for beat in range(8):
		notes.append({"beat": float(beat), "duration_beats": 1.0, "midi": 64, "string": 5, "fret": 0})
	for step in range(16):
		notes.append({"beat": 8.0 + step * 0.5, "duration_beats": 0.5, "midi": 64, "string": 5, "fret": 0})
	return {"notes": notes, "bpm": tempo, "tempo_map": [{"beat": 0.0, "bpm": tempo}],
		"length_beats": 16.0, "beats_per_bar": 4, "note_count": notes.size(),
		"string_count": OPEN_STRINGS.size(), "tuning": OPEN_STRINGS, "capo": 0, "playable": true}


func start_calibration(tempo := 60.0, start_reference: Callable = Callable()) -> void:
	var track := calibration_chart(tempo)
	if start_chart(track.notes, track.bpm, track.length_beats, false, false, [], track.beats_per_bar, 0.0, {}, start_reference):
		practice_mode = "calibration"
		changed.emit()


## Safe to run on a worker holding a read-only view of the imported track.
static func prepare_song_notes(track: Dictionary) -> Dictionary:
	if not bool(track.get("playable", false)): return {}
	return _prepare_chart_notes(track.get("notes", []), float(track.get("length_beats", 0)), track)


static func _prepare_chart_notes(notes: Array, length_beats: float, instrument: Dictionary) -> Dictionary:
	if notes.is_empty() or not is_finite(length_beats) or length_beats <= 0: return {}
	var prepared_tuning: Array[int] = []
	prepared_tuning.assign(instrument.get("tuning", OPEN_STRINGS))
	var prepared_strings := int(instrument.get("string_count", prepared_tuning.size()))
	if prepared_strings < 1 or prepared_strings > 8 or prepared_tuning.size() != prepared_strings: return {}
	for open_midi in prepared_tuning:
		if open_midi < 0 or open_midi > 127: return {}
	var prepared: Array[Dictionary] = []
	var highest_fret := 0
	for note: Dictionary in notes:
		var beat := float(note.get("beat", -1))
		var duration := float(note.get("duration_beats", 0))
		var midi := int(note.get("midi", -1))
		var string_index := int(note.get("string", -1))
		var fret := int(note.get("fret", midi - prepared_tuning[clampi(string_index, 0, prepared_strings - 1)]))
		if not is_finite(beat) or not is_finite(duration) or beat < 0 or duration <= 0 or beat + duration > length_beats + 0.0001 or midi < 0 or midi > 127 or string_index < 0 or string_index >= prepared_strings or fret < 0 or fret > 36:
			return {}
		var copy := note.duplicate(true)
		copy.merge({"beat": beat, "duration_beats": duration, "midi": midi, "string": string_index, "fret": fret}, true)
		var previous_curve_beat := -1.0
		for point: Dictionary in copy.get("pitch_curve", []):
			var curve_beat := float(point.get("beat", -1))
			var curve_midi := float(point.get("midi", -1))
			if not is_finite(curve_beat) or not is_finite(curve_midi) or curve_beat < 0 or curve_beat < previous_curve_beat or curve_beat > duration + 0.0001 or curve_midi < 0 or curve_midi > 127: return {}
			previous_curve_beat = curve_beat
		prepared.append(copy)
		highest_fret = maxi(highest_fret, fret)
	prepared.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return float(a["beat"]) < float(b["beat"]))
	return {"notes": prepared, "tuning": prepared_tuning, "string_count": prepared_strings, "max_fret": highest_fret,
		"chord_plans": ChordVoicing.plans(prepared),
		"assisted_chains": prepared.filter(func(note: Dictionary) -> bool: return note.has("score_assist_end_beat"))}


## An accepted start takes ownership of the prepared note copy for this track.
func start_song(track: Dictionary, options: Dictionary = {}, prepared_notes: Dictionary = {}) -> bool:
	if not bool(track.get("playable", false)): return false
	var notes: Array[Dictionary] = []
	if prepared_notes.is_empty(): notes.assign(track.get("notes", []))
	var tempos: Array[Dictionary] = []
	tempos.assign(track.get("tempo_map", []))
	if not start_chart(notes, float(track.get("bpm", 120)), float(track.get("length_beats", 0)), false, true, tempos, int(track.get("beats_per_bar", 4)), float(track.get("start_beat", 0)), track, Callable(), options, prepared_notes): return false
	practice_mode = "song"
	changed.emit()
	return true


# Beat-based charts retain MIDI tempo changes independently of audio playback.
func start_chart(notes: Array[Dictionary], tempo: float, loop_beats: float, looping := true, use_timing_offset := true, tempos: Array[Dictionary] = [], meter := 4, start_beat := 0.0, instrument: Dictionary = {}, start_reference: Callable = Callable(), options: Dictionary = {}, prepared_notes: Dictionary = {}) -> bool:
	if not capture_active or calibrating or (notes.is_empty() and prepared_notes.is_empty()) or not is_finite(tempo) or not is_finite(loop_beats) or tempo <= 0 or loop_beats <= 0:
		return false
	if use_timing_offset and not is_finite(timing_offset_ms): return false
	if not is_finite(timing_scale) or timing_scale < 0.5 or timing_scale > 2.0: return false
	if meter < 1 or meter > 64: return false
	if not is_finite(start_beat) or start_beat < 0 or start_beat >= loop_beats: return false
	var prepared_meters: Array[Dictionary] = [{"beat": 0.0, "numerator": meter, "denominator": 4}]
	for entry: Dictionary in instrument.get("meter_map", []):
		var meter_beat := float(entry.get("beat", -1))
		var numerator := int(entry.get("numerator", 0))
		var denominator := int(entry.get("denominator", 0))
		if not is_finite(meter_beat) or meter_beat < 0 or numerator < 1 or numerator > 64 or denominator not in [1, 2, 4, 8, 16, 32, 64]: return false
		var value := {"beat": meter_beat, "numerator": numerator, "denominator": denominator}
		if meter_beat == 0: prepared_meters[0] = value
		elif meter_beat <= float(prepared_meters[-1]["beat"]): return false
		else: prepared_meters.append(value)
	var prepared_tempos: Array[Dictionary] = [{"beat": 0.0, "bpm": tempo}]
	for entry in tempos:
		var beat := float(entry.get("beat", -1))
		var speed := float(entry.get("bpm", 0))
		if not is_finite(beat) or not is_finite(speed) or beat < 0 or speed <= 0: return false
		if beat == 0:
			prepared_tempos[0] = {"beat": 0.0, "bpm": speed}
		elif beat <= float(prepared_tempos[-1]["beat"]):
			return false
		else:
			prepared_tempos.append({"beat": beat, "bpm": speed})
	var plan := prepared_notes if not prepared_notes.is_empty() else _prepare_chart_notes(notes, loop_beats, instrument)
	if plan.is_empty(): return false
	var prepared: Array[Dictionary] = plan["notes"]
	if start_beat > float(prepared[0]["beat"]): return false
	var use_loop := bool(options.get("loop_enabled", false))
	if use_loop:
		var first := float(options.get("start_beat", 0))
		var end := float(options.get("end_beat", loop_beats))
		if not is_finite(first) or not is_finite(end) or first < 0 or end > loop_beats + 0.0001 or first >= end: return false
	_song_start = start_beat
	_bar_starts.assign(instrument.get("bar_starts", []))
	_song_notes = prepared
	_chord_plans = plan["chord_plans"]
	_assisted_chains = plan["assisted_chains"]
	_song_end = loop_beats
	_schedule_public_dyad(false)
	_clear_score_points()
	fast_routes_enabled = bool(options.get("fast_routes", true))
	score_points_enabled = bool(options.get("score_points", true))
	public_single_enabled = bool(options.get("public_onset_single", ProjectSettings.get_setting("audio/recognition/public_onset_single", false)))
	public_dyad_enabled = bool(options.get("public_onset_dyads", ProjectSettings.get_setting("audio/recognition/public_onset_dyads", false)))
	wait_mode = bool(options.get("wait_mode", false))
	loop_enabled = use_loop
	uses_practice_transport = loop_enabled or wait_mode
	loop_count_in = bool(options.get("loop_count_in", true))
	loop_round = 1
	if use_loop:
		start_beat = float(options.get("start_beat", 0))
		loop_beats = minf(float(options.get("end_beat", loop_beats)), _song_end)
	_chart = Section.notes(prepared, start_beat, loop_beats) if use_loop else prepared
	tuning = plan["tuning"]
	string_count = plan["string_count"]
	max_fret = plan["max_fret"]
	# This controller owns the mutable note copy from here on.
	if not prepared_notes.is_empty(): prepared_notes.clear()
	meter_map = prepared_meters
	practice_start_beat = start_beat
	_loop_beats = loop_beats
	_tempo_map = prepared_tempos
	_chart_seconds = _local_beat_seconds(_loop_beats)
	beats_per_bar = meter
	_looping = looping
	_scheduled_all = false
	practice_mode = "game"
	chart_revision += 1
	active_timing_offset_ms = timing_offset_ms if use_timing_offset else 0.0
	active_timing_scale = timing_scale
	active_hit_window_ms = HIT_WINDOW_MS * active_timing_scale
	_active_offset_usec = 0 if wait_mode else roundi(active_timing_offset_ms * 1000)
	paused = false
	_paused_at_usec = 0
	_wait_shift_usec = 0
	_resume_after_usec = 0
	waiting_for_input = false
	_input_wall_floor = int(clock_usec.call())
	_seen_onsets.clear()
	_onset_groups.clear()
	_onset_chord_plans.clear()
	_wait_completed_onsets.clear()
	_wait_rejected_before_onsets.clear()
	_next_id = 0
	bpm = float(_tempo_map[0]["bpm"])
	var first_beat_usec := int(start_reference.call(bpm, ceili(loop_beats))) if start_reference.is_valid() else _now()
	_begin_round(first_beat_usec, true)
	return true


func _begin_round(first_beat_usec: int, count_in: bool, reuse_techniques := false) -> void:
	_open_slide_in = {}
	_closed_open_slide_in = ""
	waiting_for_input = false
	_wait_rewind_points.clear()
	_wait_total_usec = 0
	skipped = 0
	_wait_evidence.clear()
	_wait_error_keys.clear()
	_wait_delivery_group_id = -1
	_early_bridge_group_id = -1
	summary = {}
	_timed_hit_count = 0
	_hit_timing_sum_ms = 0.0
	_hit_recognition.clear()
	mapped_hit_count = 0
	_mapped_timing_sum_ms = 0.0
	last_mapped_timing_ms = 0.0
	count_in_until = first_beat_usec + (roundi(4 * 60000000.0 / count_in_tempo()) if count_in else 0)
	chart_start_usec = count_in_until - roundi(_local_beat_seconds(practice_start_beat) * 1000000)
	_chart_index = 0
	_cycle = 0
	_scheduled_all = _chart.is_empty()
	_round_normal_seconds = _local_beat_seconds(_loop_beats) - _local_beat_seconds(practice_start_beat)
	correct = 0; wrong = 0; missed = 0; early = 0; late = 0
	combo = 0; best_combo = 0
	_score_exact = 0.0
	_judgment_multiplier_sum = 0.0
	_held_beats = 0.0
	_held_seconds = 0.0
	var rebuild_budget := not reuse_techniques or _round_budget_dirty
	if rebuild_budget:
		_attack_target_count = 0
		_sustain_budget_beats = 0.0
		_gradeable_count = 0
		for index in range(_chart.size()):
			var note := _chart[index]
			_prepare_budget(note, index)
			if not bool(note.get("carry_in", false)): _gradeable_count += 1
			if bool(note["attack_scored"]): _attack_target_count += 1
			if bool(note.get("pitch_required", true)): _sustain_budget_beats += float(note["duration_beats"])
	else:
		for note in _chart: _reset_note_for_round(note)
	# A repeat of the same range retains the written routes, never the
	# previous round's measured pitch or awarded bonuses.
	if reuse_techniques:
		_slide_tracker.reset_round()
		_bend_tracker.reset_round()
		_technique_bonus.reset_round()
	else:
		_slide_tracker.configure(_chart)
		_bend_tracker.configure(_chart)
		_prepare_judgment_traits()
		_technique_bonus.configure(_chart)
	if rebuild_budget: _refresh_score_budget()
	_round_budget_dirty = false
	sounding_midi = -1; sounding_midis.clear(); sounding_pitches.clear(); sounding_until_usec = 0
	_harmonic_until_usec = 0; _harmonic_until_wall = 0
	last_measurement = {}; recognition_times.clear()
	has_timing_result = false; last_grade = ""; judgement_until_usec = 0
	last_judgement = "四拍预备" if count_in else ""
	_last_count_beat = -1
	target_notes.clear()
	follow_active = true
	phase = "count_in" if count_in else "listen"
	_schedule(first_beat_usec)
	_refresh_target()
	changed.emit()


func count_in_tempo() -> float:
	return tempo_at_beat(practice_start_beat)


func _prepare_budget(note: Dictionary, index: int) -> void:
	note["score_index"] = index
	note["score_weight"] = _attack_weight(index)
	note["attack_scored"] = not _is_tie_extension(note) and not bool(note.get("carry_in", false))
	note["required_seconds"] = (_local_beat_seconds(float(note["beat"]) + float(note["duration_beats"])) - _local_beat_seconds(float(note["beat"]))) if bool(note.get("pitch_required", true)) else 0.0
	_reset_note_for_round(note)


func _reset_note_for_round(note: Dictionary) -> void:
	note.erase("voicing_omitted")
	note["attack_locked"] = false
	note["accepted"] = false
	note["sustain_closed"] = false


func pause_follow() -> bool:
	_schedule_public_dyad(false)
	_clear_score_points()
	if not follow_active or paused or phase == "complete": return false
	_close_open_slide_in(false)
	_slide_tracker.interrupt_input()
	_bend_tracker.interrupt_input()
	_sync_targets()
	_finish_wait([], true)
	_early_bridge_group_id = -1
	_wait_evidence.clear()
	_advance_sustain(_now())
	_paused_at_usec = _now()
	paused = true
	changed.emit()
	return true


func set_paused_bpm(tempo: float) -> bool:
	if not paused or not follow_active or phase == "complete" or not is_finite(tempo) or tempo < 30 or tempo > 999: return false
	# A mid-round tempo change preserves already-earned durations and weights.
	# Recalculate the full budgets at the new tempo when the round repeats.
	_round_budget_dirty = true
	var frozen := _now()
	var position := beat_at_time(frozen)
	var preparing := frozen < count_in_until
	var old_tail_seconds := _local_beat_seconds(_loop_beats) - _local_beat_seconds(maxf(position, practice_start_beat))
	var preparation_beats_left := maxf(0, float(count_in_until - frozen) * count_in_tempo() / 60000000.0)
	var old_remaining: Array[float] = []
	for note in _chart:
		var start := time_at_beat(float(note["beat"])) + _sustain_offset(note)
		var end := time_at_beat(float(note["beat"]) + float(note["duration_beats"])) + _sustain_offset(note)
		if start <= frozen: note["attack_locked"] = true
		if end <= frozen: note["sustain_closed"] = true
		old_remaining.append(maxf(0, float(end - maxi(frozen, start)) / 1000000.0) if bool(note.get("pitch_required", true)) else 0.0)
	var ratio := tempo / bpm
	for entry in _tempo_map: entry["bpm"] = float(entry["bpm"]) * ratio
	bpm = tempo
	_chart_seconds = _local_beat_seconds(_loop_beats)
	_round_normal_seconds += _chart_seconds - _local_beat_seconds(maxf(position, practice_start_beat)) - old_tail_seconds
	var relative_seconds := position * 60.0 / bpm if position < 0 else _local_beat_seconds(position)
	if _looping and position >= 0:
		var cycle := int(floor(position / _loop_beats))
		relative_seconds = cycle * _chart_seconds + _local_beat_seconds(position - cycle * _loop_beats)
	chart_start_usec = frozen - roundi(relative_seconds * 1000000)
	if preparing:
		count_in_until = frozen + roundi(preparation_beats_left * 60000000.0 / count_in_tempo())
		chart_start_usec = count_in_until - roundi(_local_beat_seconds(practice_start_beat) * 1000000)
	else:
		count_in_until = time_at_beat(practice_start_beat)
	for index in range(_chart.size()):
		var note := _chart[index]
		if not bool(note["attack_locked"]): note["score_weight"] = _attack_weight(index)
		if bool(note["sustain_closed"]) or not bool(note.get("pitch_required", true)): continue
		var start := time_at_beat(float(note["beat"])) + _sustain_offset(note)
		var end := time_at_beat(float(note["beat"]) + float(note["duration_beats"])) + _sustain_offset(note)
		var remaining := maxf(0, float(end - maxi(frozen, start)) / 1000000.0)
		note["required_seconds"] = maxf(0, float(note["required_seconds"]) + remaining - old_remaining[index])
	for note in target_notes:
		note["due_usec"] = time_at_beat(float(note["beat"]))
		note["duration_usec"] = time_at_beat(float(note["beat"]) + float(note["duration_beats"])) - int(note["due_usec"])
		if note.has("sustain_cursor_usec"): note["sustain_cursor_usec"] = frozen
		var budget := _chart[int(note["score_index"])]
		for key in ["score_weight", "required_seconds", "sustain_closed"]: note[key] = budget[key]
	_refresh_score_budget()
	_schedule(frozen)
	_refresh_target()
	changed.emit()
	return true


func resume_follow(resume_reference: Callable = Callable()) -> bool:
	if not follow_active or not paused: return false
	var resumed_at := int(resume_reference.call()) if resume_reference.is_valid() else int(clock_usec.call())
	_input_wall_floor = resumed_at
	resumed_at -= _wait_shift_usec
	var elapsed := resumed_at - _paused_at_usec
	chart_start_usec += elapsed
	count_in_until += elapsed
	target_time_usec += elapsed
	if judgement_until_usec > 0: judgement_until_usec += elapsed
	for note in target_notes:
		note["due_usec"] = int(note["due_usec"]) + elapsed
		if note.has("sustain_cursor_usec"): note["sustain_cursor_usec"] = int(note["sustain_cursor_usec"]) + elapsed
	# Keep old onset IDs consumed; late packets from a paused attack cannot score.
	_resume_after_usec = resumed_at
	sounding_midi = -1; sounding_midis.clear(); sounding_pitches.clear(); sounding_until_usec = 0
	_harmonic_until_usec = 0; _harmonic_until_wall = 0
	paused = false
	_paused_at_usec = 0
	_sync_targets()
	changed.emit()
	return true


func stop_follow() -> void:
	_schedule_public_dyad(false)
	_clear_score_points()
	_bend_tracker.clear_evidence()
	_open_slide_in = {}
	_wait_rewind_points.clear()
	waiting_for_input = false
	wait_mode = false
	loop_enabled = false
	_wait_shift_usec = 0
	paused = false
	_paused_at_usec = 0
	_resume_after_usec = 0
	follow_active = false
	sounding_midi = -1; sounding_midis.clear(); sounding_pitches.clear(); sounding_until_usec = 0
	_harmonic_until_usec = 0; _harmonic_until_wall = 0
	phase = "idle"
	target_notes.clear()
	changed.emit()


func silence() -> void:
	stop_follow()


func _local_beat_seconds(beat: float) -> float:
	return seconds_at_chart_beat(_tempo_map, beat)


static func seconds_at_chart_beat(tempos: Array, beat: float) -> float:
	var seconds := 0.0
	for i in range(tempos.size()):
		var entry: Dictionary = tempos[i]
		var start := float(entry["beat"])
		if beat <= start: break
		var end := minf(beat, float(tempos[i + 1]["beat"])) if i + 1 < tempos.size() else beat
		seconds += (end - start) * 60.0 / float(entry["bpm"])
	return seconds


func time_at_beat(beat: float) -> int:
	if beat < 0: return chart_start_usec + int(round(beat * 60000000.0 / bpm))
	var cycle := int(floor(beat / _loop_beats)) if _looping else 0
	var local := beat - cycle * _loop_beats
	return chart_start_usec + int(round((cycle * _chart_seconds + _local_beat_seconds(local)) * 1000000))


func beat_at_time(usec: int) -> float:
	var seconds := float(usec - chart_start_usec) / 1000000.0
	if seconds < 0: return seconds * bpm / 60.0
	var cycle := int(floor(seconds / _chart_seconds)) if _looping else 0
	seconds -= cycle * _chart_seconds
	var beat := 0.0
	for i in range(_tempo_map.size()):
		var entry := _tempo_map[i]
		beat = float(entry["beat"])
		if i + 1 == _tempo_map.size():
			return cycle * _loop_beats + beat + seconds * float(entry["bpm"]) / 60.0
		var segment := (float(_tempo_map[i + 1]["beat"]) - beat) * 60.0 / float(entry["bpm"])
		if seconds <= segment: return cycle * _loop_beats + beat + seconds * float(entry["bpm"]) / 60.0
		seconds -= segment
	return beat


func tempo_at_beat(beat: float) -> float:
	if _looping and beat >= 0: beat = fposmod(beat, _loop_beats)
	var result := bpm
	for entry in _tempo_map:
		if float(entry["beat"]) > beat: break
		result = float(entry["bpm"])
	return result


func playback_progress() -> float:
	if not follow_active: return 0.0
	if phase == "complete": return 1.0
	var beat := maxf(0.0, beat_at_time(_now()))
	if _looping: beat = fposmod(beat, _loop_beats)
	return clampf((beat - practice_start_beat) / (_loop_beats - practice_start_beat), 0.0, 1.0)


func bar_at_beat(quarter_beat: float) -> Dictionary:
	var bar := 0
	var position := maxf(0, quarter_beat)
	if _looping: position = fposmod(position, _loop_beats)
	for index in range(meter_map.size()):
		var entry := meter_map[index]
		var start := float(entry["beat"])
		var length := float(entry["numerator"]) * 4.0 / float(entry["denominator"])
		var end := float(meter_map[index + 1]["beat"]) if index + 1 < meter_map.size() else INF
		if position < end:
			var local_bar := int(floor((position - start) / length))
			var bar_start := start + local_bar * length
			var bar_number := bar + local_bar
			var bar_end := minf(end, bar_start + length)
			if not _bar_starts.is_empty():
				bar_number = maxi(0, _bar_starts.bsearch(position, false) - 1)
				bar_start = _bar_starts[bar_number]
				bar_end = _bar_starts[bar_number + 1] if bar_number + 1 < _bar_starts.size() else _song_end
			return {"bar": bar_number, "beat": (position - bar_start) * float(entry["denominator"]) / 4.0,
				"bar_start": bar_start, "bar_end": bar_end,
				"numerator": entry["numerator"], "denominator": entry["denominator"]}
		bar += ceili((end - start) / length)
	return {"bar": 0, "beat": 0.0, "bar_start": 0.0, "bar_end": float(beats_per_bar), "numerator": beats_per_bar, "denominator": 4}


func _attack_weight(index: int) -> float:
	var before := index - 1
	var after := index
	# Weight the chart's attack spacing, not note-gate length. A short staccato
	# gap is still fast playing; a long rest naturally returns the weight to 1.
	while before >= 0 and (is_equal_approx(float(_chart[before]["beat"]), float(_chart[index]["beat"])) or _is_tie_extension(_chart[before])): before -= 1
	if before < 0:
		before = index
		after = index + 1
		while after < _chart.size() and (is_equal_approx(float(_chart[after]["beat"]), float(_chart[index]["beat"])) or _is_tie_extension(_chart[after])): after += 1
		if after >= _chart.size(): return 1.0
	var previous := _chart[before]
	var following := _chart[after]
	var interval := _local_beat_seconds(float(following["beat"])) - _local_beat_seconds(float(previous["beat"]))
	return Score.speed_weight(interval)


func _is_tie_extension(note: Dictionary) -> bool:
	if note.has("tie_continuation"): return bool(note["tie_continuation"])
	return note.get("techniques", []).has("tie") and not bool(note.get("attack_required", true))


func _refresh_score_budget() -> void:
	var maximum := 0.0
	score_good_reference = 0.0
	_sustain_budget_seconds = 0.0
	for note in _chart:
		var duration := float(note["required_seconds"])
		var weight := float(note["score_weight"])
		maximum += Score.note_max_points(duration, weight) if bool(note.get("attack_scored", true)) else Score.sustain_points(duration)
		score_good_reference += Score.good_reference_points(duration, weight) if bool(note.get("attack_scored", true)) else Score.sustain_points(duration)
		_sustain_budget_seconds += duration
	var technique_budget := _technique_bonus.opportunity_count() * Score.TECHNIQUE_POINTS
	score_good_reference += technique_budget
	maximum += technique_budget
	score_max = roundi(maximum)


func scoring_snapshot() -> Dictionary:
	return {"version": Score.SCORE_VERSION, "attack_base": Score.ATTACK_BASE,
		"attack_target_count": _attack_target_count,
		"technique_points_per_event": Score.TECHNIQUE_POINTS,
		"technique_points": technique_points, "technique_completed": _technique_bonus.completed_count(),
		"technique_opportunities": _technique_bonus.opportunity_count(),
		"sustain_per_second": Score.SUSTAIN_PER_SECOND, "score_exact": _score_exact,
		"good_reference": score_good_reference, "perfect_maximum": score_max,
		"performance_percent": performance_percent,
		"held_seconds": _held_seconds, "required_seconds": _sustain_budget_seconds}


func performance_result(reached_only := false) -> Dictionary:
	var result := {"score": score, "score_max": score_max, "best_combo": best_combo,
		"score_version": Score.SCORE_VERSION, "score_exact": _score_exact, "score_good_reference": score_good_reference,
		"technique_points": technique_points, "technique_completed": _technique_bonus.completed_count(),
		"technique_opportunities": _technique_bonus.opportunity_count(),
		"performance_percent": performance_percent,
		"hit_percent": Score.completion_percent(correct, _gradeable_count),
		"sustain_percent": Score.completion_percent(_held_seconds, _sustain_budget_seconds),
		"attack_judgment_percent": Score.judgment_percent(_judgment_multiplier_sum, _attack_target_count),
		"held_seconds": _held_seconds, "required_seconds": _sustain_budget_seconds}

	var now := _now()
	var stop := clampf(beat_at_time(now), practice_start_beat, _loop_beats)
	result.merge({"wait_mode": wait_mode, "loop_enabled": loop_enabled, "loop_round": loop_round,
		"partial_song": practice_start_beat > _song_start + 0.0001 or _loop_beats < _song_end - 0.0001, "start_beat": practice_start_beat, "end_beat": _loop_beats,
		"position_beat": stop, "correct": correct, "wrong": wrong, "missed": missed, "skipped": skipped})
	if not reached_only and not wait_mode and not loop_enabled: return result
	# Pause/exit denominators only include musical opportunities reached this round.
	var due_targets := 0
	var groups := 0
	var previous_group := -1.0
	var required := 0.0
	var good := 0.0
	var maximum := 0.0
	var accepted_indices := {}
	for note in _chart:
		var beat := float(note["beat"])
		var locked := bool(note.get("accepted", false))
		if beat > stop and not locked: continue
		if now < count_in_until and not locked: continue
		if locked: accepted_indices[int(note["score_index"])] = true
		if not bool(note.get("carry_in", false)): due_targets += 1
		if bool(note["attack_scored"]):
			if beat != previous_group:
				groups += 1
				previous_group = beat
			var weight := float(note["score_weight"])
			good += Score.onset_points("GOOD", weight)
			maximum += Score.onset_points("PERFECT", weight)
		if bool(note.get("pitch_required", true)):
			required += _elapsed_budget(note, stop)
	good += Score.sustain_points(required)
	maximum += Score.sustain_points(required)
	var technique_opportunities := _technique_bonus.opportunities_at(stop, accepted_indices) if now >= count_in_until else 0
	var technique_budget := technique_opportunities * Score.TECHNIQUE_POINTS
	good += technique_budget
	maximum += technique_budget
	result["technique_opportunities"] = technique_opportunities
	result["score_good_reference"] = good
	result["score_max"] = roundi(maximum)
	result["performance_percent"] = Score.performance_percent(_score_exact, good)
	result["hit_percent"] = Score.completion_percent(correct, due_targets)
	result["sustain_percent"] = Score.completion_percent(_held_seconds, required)
	result["required_seconds"] = required
	if wait_mode:
		var elapsed_wait := _wait_total_usec
		if waiting_for_input: elapsed_wait += maxi(0, int(clock_usec.call()) - _wait_started_wall)
		var normal := maxf(0, _round_normal_seconds - (_local_beat_seconds(_loop_beats) - _local_beat_seconds(stop)))
		var waited := float(elapsed_wait) / 1000000.0
		result.merge({"wait_seconds": waited, "normal_seconds": normal, "attack_groups": groups,
			"accuracy_percent": Score.completion_percent(correct, correct + missed + wrong)})
		if required <= 0: result["sustain_percent"] = -1.0
		result.merge(Score.fluency(waited, normal, wrong, groups, _held_seconds, required))
	return result


func _elapsed_budget(note: Dictionary, position: float) -> float:
	var beat := float(note["beat"])
	var end := beat + float(note["duration_beats"])
	var remaining := maxf(0, _local_beat_seconds(end) - _local_beat_seconds(maxf(position, beat)))
	return clampf(float(note["required_seconds"]) - remaining, 0.0, float(note["required_seconds"]))


func _schedule(now: int) -> void:
	if _scheduled_all: return
	var limit := now + int((scroll_horizon_s + 4.0) * 1000000)
	while true:
		var source_note := _chart[_chart_index]
		var beat := _cycle * _loop_beats + float(source_note["beat"])
		var due := time_at_beat(beat)
		if due > limit: break
		var note := source_note.duplicate()
		note["id"] = _next_id
		note["beat"] = beat
		note["due_usec"] = due
		note["duration_usec"] = time_at_beat(beat + float(note["duration_beats"])) - due
		note["status"] = "carry" if bool(note.get("carry_in", false)) else "pending"
		note["judgment"] = ""
		note["held_seconds"] = 0.0
		note["sustain_cursor_usec"] = due + _sustain_offset(note)
		target_notes.append(note)
		_next_id += 1
		_chart_index += 1
		if _chart_index >= _chart.size():
			if not _looping:
				_scheduled_all = true
				break
			_chart_index = 0; _cycle += 1


func _refresh_target() -> void:
	for note in target_notes:
		if note["status"] == "pending":
			target_midi = int(note["midi"])
			target_time_usec = int(note["due_usec"])
			return


func _process(_delta: float) -> void:
	if not follow_active or paused or phase == "complete": return
	_sync_targets()
	if not _open_slide_in.is_empty() and int(clock_usec.call()) >= int(_open_slide_in.expires):
		_close_open_slide_in(true)
	var now := _now()
	var previous_score := score
	_advance_sustain(now)
	_schedule(now)
	_update_score_points(now)
	if public_dyad_enabled or public_single_enabled or score_points_enabled or fast_routes_enabled:
		var wanted := practice_mode != "calibration" and (wait_mode or fast_routes_enabled) and _public_dyad_near(now - _active_offset_usec)
		_schedule_public_dyad(wanted)
	if fast_routes_enabled and practice_mode != "calibration" and not _fast_edge.is_empty():
		_try_detached_edge()
	if now < count_in_until:
		var beat := int(4 - ceil(float(count_in_until - now) * count_in_tempo() / 60000000.0))
		if beat != _last_count_beat:
			_last_count_beat = beat
			changed.emit()
		if wait_mode or loop_enabled or now < count_in_until + mini(0, _active_offset_usec): return
	phase = "listen"
	var dirty := score != previous_score
	for note in target_notes:
		if not wait_mode and note["status"] == "pending" and not note.get("score_assist", false) and now > int(note["due_usec"]) + _active_offset_usec + int((active_hit_window_ms + DELIVERY_GRACE_MS) * 1000):
			if note.has("omission_onset"):
				_omit_chord_voice(note)
				dirty = true
				continue
			note["status"] = "miss"
			note["judgment"] = "MISS"
			missed += 1
			combo = 0
			# A previous missed note must not obscure a newer hit's feedback.
			if now >= judgement_until_usec:
				last_grade = "MISS"
				last_judgement = "MISS · 漏弹"
				has_timing_result = false
				judgement_until_usec = now + 650000
			judged.emit({"id": note["id"], "grade": "MISS", "reason": "no_input",
				"string": note["string"], "due_usec": note["due_usec"], "midi": note["midi"], "fret": note["fret"]})
			dirty = true
	while not target_notes.is_empty() and target_notes[0]["status"] != "pending" and int(target_notes[0]["due_usec"]) + int(target_notes[0]["duration_usec"]) < now - 700000:
		target_notes.pop_front()
	_refresh_target()
	if loop_enabled and now >= time_at_beat(_loop_beats):
		# At the boundary finalize unresolved attacks before announcing the round.
		# The next round starts on the musical boundary, without a delivery-grace rest.
		for note in target_notes:
			if note["status"] == "pending":
				if note.has("omission_onset"):
					_omit_chord_voice(note)
					continue
				note["status"] = "miss"
				missed += 1
				combo = 0
				judged.emit({"id": note["id"], "grade": "MISS", "reason": "loop_boundary",
					"string": note["string"], "due_usec": note["due_usec"], "midi": note["midi"], "fret": note["fret"]})
		loop_round_completed.emit(performance_result())
		loop_round += 1
		var boundary := time_at_beat(_loop_beats)
		_input_wall_floor = boundary + _wait_shift_usec
		chart_revision += 1
		_begin_round(boundary, loop_count_in, true)
		_sync_targets()
		return
	var settle_grace := 0 if wait_mode else _active_offset_usec + roundi((active_hit_window_ms + DELIVERY_GRACE_MS) * 1000)
	if not _looping and now >= time_at_beat(_loop_beats) + settle_grace:
		phase = "complete"
		_schedule_public_dyad(false)
		_clear_score_points()
		var sorted := _hit_recognition.duplicate()
		sorted.sort()
		var median := -1.0
		if not sorted.is_empty():
			# The center of a sorted array is an integer index.
			@warning_ignore("integer_division")
			var middle := sorted.size() / 2
			median = float(sorted[middle]) if sorted.size() % 2 else (float(sorted[middle - 1]) + float(sorted[middle])) / 2.0
		summary = performance_result()
		summary.merge({"count": _timed_hit_count, "timing_mean_ms": _hit_timing_sum_ms / _timed_hit_count if _timed_hit_count > 0 else 0.0,
			"recognition_median_ms": median, "mapped_count": mapped_hit_count,
			"mapped_timing_mean_ms": mapped_timing_mean_ms,
			"judgment_percent": summary["performance_percent"]})
		completed.emit()
		dirty = true
	if dirty: changed.emit()


func handle_pitch(lane: int, pitch: Dictionary) -> void:
	if lane != source or not capture_active or calibrating or paused or phase == "complete": return
	if int(clock_usec.call()) < _input_wall_floor: return
	var attack_revision_only := bool(pitch.get("attack_revision_only", false))
	# Continuous state has one monotonic sample frontier. Historical attack
	# revisions keep their independent onset identity and may arrive out of order.
	var current_sample := not attack_revision_only and _bound_observe_sources(pitch)
	_sync_targets()
	if current_sample:
		if follow_active and (_slide_tracker.has_routes() or _bend_tracker.has_routes()): _observe_technique_pitch(pitch)
		_advance_sustain(_now())
	var gate: Dictionary = pitch.get("noise_gate", {})
	if current_sample and fast_routes_enabled and follow_active: _fast_latest_pitch = pitch
	if bool(gate.get("calibrating", false)) or not bool(gate.get("gate_open", false)):
		if current_sample:
			_close_open_slide_in(not bool(gate.get("calibrating", false)))
			if not _pending_single_rise.is_empty() and float(_pending_single_rise.source_host_seconds) <= float(pitch.get("sample_host_seconds", 0.0)):
				_pending_single_rise = {}
			if not _fast_edge.is_empty() and float(_fast_edge.source_host_seconds) <= float(pitch.get("sample_host_seconds", 0.0)):
				_fast_edge = {}
				_public_dyad_route.clear()
			_wait_evidence.clear()
			_early_bridge_group_id = -1
			sounding_midi = -1; sounding_midis.clear(); sounding_pitches.clear(); sounding_until_usec = 0
			_harmonic_until_usec = 0; _harmonic_until_wall = 0
		return
	if current_sample and follow_active:
		# A weak harmonic need not yield a stable MIDI. Its sound lease still
		# expires from the measured PCM frontier, never from a delayed delivery.
		var sample_host := float(pitch.get("sample_host_seconds", 0))
		var sample_wall := probe.host_to_ticks_usec(sample_host) if probe != null and probe.clock_ready and sample_host > 0 else int(pitch.get("received_usec", int(clock_usec.call())))
		var remaining := mini(100000, sample_wall + 100000 - int(clock_usec.call())) if _harmonic_sound(pitch) else 0
		_harmonic_until_usec = _now() + remaining if remaining > 0 else 0
		_harmonic_until_wall = int(clock_usec.call()) + remaining if remaining > 0 else 0
	var midi := int(pitch.get("midi", -1))
	var stable_lead := bool(pitch.get("pitch_stable", false)) and midi >= 0 and midi <= 127
	# A ringing pitch earns only its bounded sustain budget, never another attack.
	if current_sample and follow_active and (stable_lead or not pitch.get("active_midis", []).is_empty()):
		sounding_midi = midi if stable_lead else -1
		sounding_midis.assign(pitch.get("active_midis", []))
		if stable_lead and not sounding_midis.has(midi): sounding_midis.append(midi)
		sounding_pitches.clear()
		if stable_lead: sounding_pitches.append(midi + float(pitch.get("cents", 0)) / 100.0)
		for voice: Dictionary in pitch.get("notes", []):
			if not bool(voice.get("stable", true)): continue
			var frequency := float(voice.get("frequency", 0))
			if frequency > 0: sounding_pitches.append(69.0 + 12.0 * log(frequency / 440.0) / log(2.0))
		for active_midi in sounding_midis:
			if active_midi != midi or not stable_lead: sounding_pitches.append(float(active_midi))
		# Delivery does not make old PCM fresh. Keep the existing 100ms lease
		# anchored to its measured sample, including while the wait clock stops.
		var wall := int(clock_usec.call())
		var sample_wall := int(pitch.get("received_usec", wall))
		var sample_host := float(pitch.get("sample_host_seconds", 0.0))
		if probe != null and probe.clock_ready and sample_host > 0.0:
			sample_wall = probe.host_to_ticks_usec(sample_host)
		var remaining := mini(100000, sample_wall + 100000 - wall)
		sounding_until_usec = _now() + remaining
		_sounding_until_wall = wall + remaining
	if follow_active and _has_open_slide_ins and (current_sample or (attack_revision_only and not _open_slide_in.is_empty() \
			and _open_slide_in.key == "%s/%d" % [pitch.get("session_id", ""), int(pitch.get("onset_id", 0))])):
		if _follow_open_slide_in(pitch, current_sample): return
	if follow_active and fast_routes_enabled and practice_mode != "calibration" and current_sample:
		if _try_single_rise(_pending_single_rise) or _try_joint_dyad(pitch) or _try_fast_packet(pitch) or _try_repeated_voicing(pitch) \
				or _try_harmonic_attack_agreement(pitch) or _try_wait_voicing_rescue(pitch): return
		if probe != null and probe.clock_ready and _native_single_fret_conflict(pitch): return
	if follow_active and wait_mode:
		if _public_dyad_wanted and current_sample:
			_handle_wait_public(pitch)
		else:
			_handle_wait_pitch(pitch)
		return
	if current_sample: _judge_legato_inputs(pitch)
	var attacked_midis := _attacked_midis(pitch)
	var onset_id := int(pitch.get("onset_id", 0))
	var key := "%s/%d" % [pitch.get("session_id", ""), onset_id]
	var coordinates: Dictionary = {}
	var competing_group := ""
	if follow_active and onset_id > 0 and not _seen_onsets.has(key):
		coordinates = _input_coordinates(pitch)
		var tick := int(coordinates["tick"])
		if int(coordinates["wall"]) >= _input_wall_floor and int(coordinates["raw"]) >= _resume_after_usec and tick >= count_in_until:
			if _try_harmonic_attack(pitch, coordinates, key): return
			var dead_note_owner := _owner_near_dead_note(tick, pitch.get("recognition_final", false) and attacked_midis.is_empty())
			if not dead_note_owner.is_empty():
				if not dead_note_owner.get("pitch_required", true):
					_register_percussive_group(dead_note_owner, pitch, coordinates, key)
					return
				competing_group = _attack_group(dead_note_owner)
	# A stable lead can be an older ringing string while a different component
	# was just plucked. An explicit fresh-attack list owns attack attribution.
	if pitch.has("onset_notes"):
		if attacked_midis.is_empty(): return
		if not attacked_midis.has(midi): midi = attacked_midis[0]
	if not stable_lead:
		if attacked_midis.is_empty(): return
		midi = attacked_midis[0]
	var attack_value := _observed_attack_pitch(pitch, midi)
	last_heard = note_name(midi)
	# Every scored attack needs its own measured onset; a ringing string is not a new note.
	if onset_id <= 0 or not bool(pitch.get("recognition_measured", false)): return
	if fast_routes_enabled:
		var prior := _other_detector_attack(pitch, attacked_midis)
		if not prior.is_empty():
			# A full native revision can still supply an unheard component of
			# its original ordinary chord. It cannot spend a later target.
			for note in target_notes:
				if int(note.due_usec) != int(prior.get("due_usec", -1)): continue
				_onset_groups[key] = _attack_group(note)
				_complete_chord(pitch, key)
				break
			return
	if _seen_onsets.has(key):
		_complete_chord(pitch, key)
		return
	_consume_attack(key)
	var now := _now()
	if not follow_active or now < count_in_until + _active_offset_usec - int(active_hit_window_ms * 1000): return
	var input_host := float(pitch.get("onset_available_host_seconds", 0))
	var mapped := bool(coordinates["mapped"])
	var raw_input_tick := int(coordinates["raw"])
	if int(coordinates["wall"]) < _input_wall_floor or raw_input_tick < _resume_after_usec: return
	var input_tick := int(coordinates["tick"])
	var closest: Dictionary = {}
	var matching: Dictionary = {}
	var closest_distance := INF
	var matching_distance := INF
	var current_matching: Dictionary = {}
	var bend_reservations := {}
	for index in range(target_notes.size()):
		var note := target_notes[index]
		if note.get("score_assist", false) or not bool(note.get("attack_required", true)) or not bool(note.get("pitch_required", true)): continue
		if _relaxed_harmonic(note): continue # Handled by its audible-onset route above.
		if not competing_group.is_empty() and _attack_group(note) != competing_group: continue
		# A hit on the following target must not reopen an older note's window.
		if input_tick > _late_ownership_end_usec(index): continue
		var distance := absf(float(input_tick - int(note["due_usec"])) / 1000.0)
		if note["status"] == "pending" and distance < closest_distance:
			closest_distance = distance; closest = note
		var pitch_matches := _attack_pitch_matches(note, midi, attack_value)
		if note.has("_upward_bend_base"):
			var group := _attack_group(note)
			if not bend_reservations.has(group):
				bend_reservations[group] = _ordinary_attack_reservations(target_notes, attacked_midis, group)
			pitch_matches = _matching_attack_midi(note, attacked_midis, pitch, bend_reservations[group]) >= 0
		if (pitch_matches or (not note.has("_upward_bend_base") and attacked_midis.has(_attack_midi(note)))) and note["status"] != "hit" and distance < matching_distance:
			matching_distance = distance; matching = note
		if pitch_matches and note["status"] == "pending" and int(note["due_usec"]) <= input_tick:
			current_matching = note
	var target: Dictionary = matching if not matching.is_empty() and matching_distance <= active_hit_window_ms else closest
	# Give a useful late indication for an expired note rather than pointing at a distant future bar.
	if not matching.is_empty() and matching["status"] == "miss" and matching_distance < closest_distance:
		target = matching
	# Prefer the current same-pitch note only inside its bounded ownership zone.
	# Delivery time is deliberately absent: ownership uses compensated input time.
	if not target.is_empty() and int(target["due_usec"]) > input_tick and _attack_pitch_matches(target, midi, attack_value) and not current_matching.is_empty():
		target = current_matching
	if target.is_empty():
		_judge_extra_input(pitch, midi, input_tick, key)
		return
	# Only the note currently in the hit window can receive an input judgement.
	if absf(float(input_tick - int(target["due_usec"])) / 1000.0) > active_hit_window_ms:
		_judge_extra_input(pitch, midi, input_tick, key)
		return
	# A new component may sound alongside the preceding string's tail. Only
	# freshly attacked notes may match a target; sustained voices cannot auto-hit.
	if attacked_midis.has(_attack_midi(target)):
		midi = _attack_midi(target)
		last_heard = note_name(midi)
	var target_matches := _attack_pitch_matches(target, midi, _observed_attack_pitch(pitch, midi))
	if target.has("_upward_bend_base"):
		var reserved := _ordinary_attack_reservations(target_notes, attacked_midis, _attack_group(target))
		var bent_midi := _matching_attack_midi(target, attacked_midis, pitch, reserved)
		target_matches = bent_midi >= 0
		if bent_midi >= 0: midi = bent_midi
	# Re-articulating a still-required sustained pitch is not a wrong note just
	# because the next, different target has entered its early window.
	if not target_matches and (_expected_pitch_at(input_tick, midi) or _protected_input(input_tick, midi)):
		# A provisional old-string estimate can still become the new attack.
		# Consume it only when final; a corrected/hit attack remains single-use.
		if not bool(pitch.get("recognition_final", true)): _seen_onsets.erase(key)
		return
	# Allow the bounded native correction to arrive before charging a wrong
	# provisional pitch. Correct evidence can score immediately.
	if not target_matches and not bool(pitch.get("recognition_final", true)):
		_seen_onsets.erase(key)
		return
	if not target_matches and input_tick < count_in_until: return
	last_timing_ms = float(input_tick - int(target["due_usec"])) / 1000.0
	last_raw_timing_ms = float(raw_input_tick - int(target["due_usec"])) / 1000.0
	last_display_timing_ms = float(now - int(target["due_usec"])) / 1000.0
	has_timing_result = true
	if last_timing_ms < 0: early += 1
	elif last_timing_ms > 0: late += 1
	last_measurement = {"note": last_heard, "input_ms": pitch.get("recognition_latency_ms", -1), "timing_mapped": mapped,
		"raw_timing_ms": last_raw_timing_ms, "timing_offset_ms": active_timing_offset_ms}
	var latency := float(pitch.get("recognition_latency_ms", -1))
	if latency >= 0:
		recognition_times.append(latency)
		if recognition_times.size() > 100: recognition_times.pop_front()
	last_grade = grade_for(last_timing_ms, active_timing_scale)
	if not target_matches:
		wrong += 1
		combo = 0
		last_grade = "WRONG"
		last_judgement = "WRONG"
	elif last_grade == "MISS" or target["status"] != "pending":
		last_grade = "MISS"
		last_judgement = ("过早 · " if last_timing_ms < 0 else "过晚 · ") + timing_text(last_timing_ms)
	else:
		_award_note(target, last_grade, last_timing_ms, raw_input_tick)
		if fast_routes_enabled:
			var consumed := _fast_evidence(pitch, "native", true)
			consumed["due_usec"] = target.due_usec
			for heard in attacked_midis: _remember_awarded_attack(consumed, heard)
		_onset_groups[key] = _attack_group(target)
		_onset_chord_plans[key] = {"plan": _chord_plans.get(target.beat, {}), "beat": target.beat, "claimed": {midi: true}, "bend_voices": target.has("_upward_bend_base")}
		_record_hit_timing(last_timing_ms, mapped, latency)
		last_judgement = last_grade + " · " + timing_text(last_timing_ms)
	judgement_until_usec = now + 900000
	judged.emit({"id": target["id"], "grade": last_grade, "timing_ms": last_timing_ms, "raw_timing_ms": last_raw_timing_ms,
		"display_timing_ms": last_display_timing_ms, "input_ms": latency, "string": target["string"],
		"actual_midi": midi, "reported_midi": pitch.get("midi", -1), "onset_notes": attacked_midis,
		"onset_notes_explicit": pitch.has("onset_notes"),
		"recognition_final": pitch.get("recognition_final", true), "recognition_revision": pitch.get("recognition_revision", 0),
		"onset_id": onset_id, "session_id": pitch.get("session_id", ""),
		"onset_host_seconds": pitch.get("onset_host_seconds", 0), "onset_available_host_seconds": input_host,
		"due_usec": target["due_usec"], "midi": target["midi"], "fret": target["fret"]})
	_complete_chord(pitch, key)
	_refresh_target()
	changed.emit()


func _attacked_midis(pitch: Dictionary) -> Array[int]:
	var result: Array[int] = []
	for value: Variant in pitch.get("onset_notes", []):
		var midi := int(value)
		if midi >= 0 and midi <= 127 and not result.has(midi): result.append(midi)
	if not pitch.has("onset_notes") and bool(pitch.get("pitch_stable", false)):
		var midi := int(pitch.get("midi", -1))
		if midi >= 0 and midi <= 127: result.append(midi)
	return result


func _attack_group(note: Dictionary) -> String:
	return str(note.get("attack_group", "beat:" + str(note["due_usec"])))


func _attack_midi(note: Dictionary) -> int:
	return roundi(_attack_pitch(note))


func _attack_pitch(note: Dictionary) -> float:
	if _has_unspecified_playback_slide_in(note): return float(note["midi"])
	return target_pitch_at(note, int(note["due_usec"]) + _active_offset_usec)


func _has_unspecified_playback_slide_in(note: Dictionary) -> bool:
	# A directional slide-in has no written starting fret. alphaTab invents
	# a configurable +/-3-semitone playback lead-in; it is not a fixed attack
	# requirement. Keep explicit bends, whammy and linked continuations intact.
	return str(note.get("pitch_curve_source", "")) == "alphatab_playback" \
		and int(note.get("slide_in_type", 0)) in [1, 2] \
		and note.get("slide_origin_id") == null and note.get("tie_origin_id") == null \
		and bool(note.get("attack_required", true)) and not bool(note.get("tie_continuation", false)) \
		and int(note.get("bend_type", 0)) == 0 and note.get("bend_points", []).is_empty() \
		and note.get("whammy_points", []).is_empty()


func _can_follow_open_slide_in(note: Dictionary) -> bool:
	return _has_unspecified_playback_slide_in(note) and note.get("pitch_required", true) \
		and note.get("hammer_origin_id") == null and not note.get("carry_in", false) and not _relaxed_harmonic(note)


func _open_slide_in_owner(tick: int, attacks: Array[int], current_slide: Dictionary = {}) -> Dictionary:
	if wait_mode:
		var group := _next_wait_group(true)
		if group.size() != 1 or _now() < maxi(count_in_until, int(group[0].due_usec) - roundi(GOOD_MS * active_timing_scale * 1000)):
			return {}
		return group[0] if _can_follow_open_slide_in(group[0]) else {}
	var owner: Dictionary = {}
	var window := roundi(active_hit_window_ms * 1000)
	var closest := window + 1
	for index in target_notes.size():
		var note := target_notes[index]
		var due := int(note.due_usec)
		if due > tick + window: break
		if due < tick - window: continue
		if not _pending_manual_attack(note) or tick > _late_ownership_end_usec(index): continue
		var distance := absi(tick - due)
		# An exact attack on another note keeps its ordinary ownership.
		if not attacks.is_empty() and not is_same(note, current_slide) and note.get("pitch_required", true) and attacks.has(_attack_midi(note)): return {}
		if distance < closest:
			owner = note
			closest = distance
	if owner.is_empty() or not _can_follow_open_slide_in(owner): return {}
	var owner_group := _attack_group(owner)
	for note in target_notes:
		if not is_same(note, owner) and _attack_group(note) == owner_group and not note.get("score_assist", false): return {}
	return owner


func _close_open_slide_in(report_wrong: bool) -> void:
	if _open_slide_in.is_empty(): return
	var attempt := _open_slide_in
	_open_slide_in = {}
	_closed_open_slide_in = attempt.key
	if not report_wrong or attempt.context != _bound_context or attempt.note.status != "pending" or not target_notes.has(attempt.note): return
	var packet: Dictionary = attempt.get("final_attack", {})
	if packet.is_empty(): return
	# Reuse ordinary wrong-note handling without treating the old pitch as a
	# fresh continuous sample or rearming the attempt from this packet.
	packet["attack_revision_only"] = true
	handle_pitch(source, packet)


func _open_slide_components_follow_path(attempt: Dictionary, nominal: int, direction: float, remaining: float) -> bool:
	var attacks: Array[int] = attempt.attacks
	if attacks.size() == 1: return true
	var primary := roundi(nominal - direction * float(attempt.start))
	var onset := int(attempt.attack.onset_id)
	var evidence: Array = attempt.component_evidence
	for midi in attacks:
		if midi == primary: continue
		var distance := direction * (nominal - midi)
		# The detector may retain consecutive frets in its attack set. Only
		# let traversed, template-only components share this single-string hit.
		if distance < remaining - 0.65: return false
		if not evidence.any(func(voice: Dictionary) -> bool:
			return int(voice.get("midi", -1)) == midi and int(voice.get("onset_id", 0)) == onset and voice.get("source", "") == "sparse_template" \
				and not voice.get("actual_partial_support", false) and not voice.get("spectral_peak", false)):
			return false
	return true


func _follow_open_slide_in(pitch: Dictionary, current_sample: bool) -> bool:
	var onset := int(pitch.get("onset_id", 0))
	var session := str(pitch.get("session_id", ""))
	var key := "%s/%d" % [session, onset]
	var wall := int(clock_usec.call())
	if not _open_slide_in.is_empty():
		if _open_slide_in.context != _bound_context:
			_close_open_slide_in(false)
		elif key != _open_slide_in.key or wall >= int(_open_slide_in.expires):
			_close_open_slide_in(true)
	if onset <= 0 or session.is_empty() or _closed_open_slide_in == key or _seen_onsets.has(key) \
			or (wait_mode and (onset <= int(_wait_completed_onsets.get(session, 0)) or onset < int(_wait_rejected_before_onsets.get(session, 0)))):
		return false
	var attacks := _attacked_midis(pitch)
	var coordinates := _input_coordinates(pitch)
	if int(coordinates.wall) < _input_wall_floor or int(coordinates.raw) < _resume_after_usec: return false
	var lead: Dictionary = pitch.get("lead_observation", {})
	var frequency := float(lead.get("frequency", 0.0))
	var observed_host := float(lead.get("observed_host_seconds", 0.0))
	var onset_host := float(pitch.get("onset_host_seconds", 0.0))
	var observed := roundi(observed_host * 1000000.0) if is_finite(observed_host) else 0
	var measured: bool = current_sample and lead.get("source", "") == "mpm" and is_finite(frequency) and frequency > 0.0 \
		and float(pitch.get("clarity", 0.0)) >= SlidePitchTracker.MOVING_CLARITY and observed > 0 \
		and observed <= _bound_sample and _bound_sample - observed <= 75000 \
		and is_finite(onset_host) and onset_host > 0.0 and observed_host >= onset_host \
		and observed - roundi(onset_host * 1000000.0) <= OPEN_SLIDE_IN_LIMIT_USEC
	if _open_slide_in.is_empty() and not measured: return false
	var target := _open_slide_in_owner(int(coordinates.tick), attacks) if _open_slide_in.is_empty() else _open_slide_in.note as Dictionary
	if target.is_empty() or target.status != "pending": return false
	var nominal := int(target.midi)
	if attacks.size() == 1 and attacks[0] == nominal:
		_close_open_slide_in(false)
		return false
	var direction := 1.0 if int(target.slide_in_type) == 1 else -1.0
	var distance := direction * (nominal - (69.0 + 12.0 * log(frequency / 440.0) / log(2.0))) if measured else INF
	if _open_slide_in.is_empty():
		if distance < 0.55 or distance > OPEN_SLIDE_IN_ORIGIN_LIMIT: return false
		_open_slide_in = {"context": _bound_context, "note": target, "key": key, "expires": wall + OPEN_SLIDE_IN_LIMIT_USEC,
			"start": distance, "best": distance, "last": distance, "observed": observed, "steps": 0}
	var attempt := _open_slide_in
	for midi in attacks:
		var attack_distance := direction * (nominal - midi)
		if attack_distance < 0.0 or attack_distance > float(attempt.start) + 1.0:
			_close_open_slide_in(false)
			return false
	if bool(pitch.get("recognition_measured", false)) and not attacks.is_empty():
		if not attempt.has("attack"): attempt.attack = pitch.duplicate()
		if attacks != attempt.get("attacks", []):
			# Native may revise the plucked pitch while the sweep is armed.
			# Exact ownership still wins if the corrected attack fits a neighbour.
			var origin := _input_coordinates(attempt.attack)
			if not is_same(_open_slide_in_owner(int(origin.tick), attacks, target), target):
				_close_open_slide_in(false)
				return false
			attempt.attacks = attacks
		attempt.component_evidence = pitch.get("onset_evidence", [])
		if bool(pitch.get("recognition_final", false)): attempt.final_attack = pitch.duplicate()
	if not measured or observed <= int(attempt.observed): return true
	if absf(distance - float(attempt.last)) > 2.5 or distance > float(attempt.best) + 0.65 or distance < -0.45:
		_close_open_slide_in(true)
		return false
	attempt.observed = observed
	attempt.last = distance
	if distance < float(attempt.best) - 0.13:
		attempt.best = distance
		attempt.steps += 1
	if bool(pitch.get("recognition_final", false)) and int(attempt.steps) == 0 and observed_host - onset_host >= 0.12:
		_close_open_slide_in(false)
		return false
	if not attempt.has("attack") or int(attempt.steps) < 2 or distance > OPEN_SLIDE_IN_REACH \
			or float(attempt.start) - distance < OPEN_SLIDE_IN_MOTION \
			or not _open_slide_components_follow_path(attempt, nominal, direction, distance): return true
	var attack: Dictionary = attempt.attack
	coordinates = _input_coordinates(attack)
	var attack_notes: Array[int] = attempt.attacks
	if not is_same(_open_slide_in_owner(int(coordinates.tick), attack_notes, target), target):
		_close_open_slide_in(false)
		return false
	_close_open_slide_in(false)
	if wait_mode:
		_wait_evidence[int(target.id)] = {"onset_host_seconds": attack.get("onset_host_seconds", 0)}
		_complete_wait_onset(session, onset)
		_award_note(target, "PERFECT", 0.0, _now())
		last_grade = "PERFECT"
		last_heard = note_name(nominal)
		judgement_until_usec = _now() + 500000
		judged.emit({"id": target.id, "grade": last_grade, "reason": "wait_correct", "legato_source": "open_slide_in",
			"midi": nominal, "fret": target.fret, "string": target.string, "due_usec": target.due_usec,
			"onset_id": onset, "session_id": session, "onset_host_seconds": onset_host,
			"input_wall_usec": coordinates.wall, "measured_midi": nominal - direction * distance})
		_finish_wait([target])
		_wait_evidence.clear()
		_update_score_points(_now())
	else:
		_consume_attack(key)
		_register_component(target, pitch, coordinates, "open_slide_in")
	if fast_routes_enabled or score_points_enabled or public_single_enabled:
		var evidence := _fast_evidence(attack, "native", true)
		evidence["due_usec"] = target.due_usec
		for midi in attack_notes: _remember_awarded_attack(evidence, midi)
		_remember_awarded_attack(evidence, nominal)
	_refresh_target()
	changed.emit()
	return true


func slide_visual_state() -> Dictionary:
	var states := slide_visual_states()
	return states[0] if not states.is_empty() else {}


func slide_visual_states() -> Array[Dictionary]:
	if not follow_active or paused or phase == "complete": return []
	return _slide_tracker.states_at(_now() - _active_offset_usec, time_at_beat, waiting_targets())


func slide_visual_routes() -> Array[Dictionary]:
	return _slide_tracker.routes_for_display()


func bend_visual_states() -> Array[Dictionary]:
	if not follow_active or paused or phase == "complete": return []
	return _bend_tracker.states_at(_now() - _active_offset_usec, time_at_beat, int(clock_usec.call()), beat_at_time)


func bend_visual_routes() -> Array[Dictionary]:
	return _bend_tracker.routes_for_display()


func _observe_technique_pitch(pitch: Dictionary) -> void:
	# Audio sample timestamps remain distinct even when several packets are
	# delivered on one Godot frame or the wait-mode chart clock is stationary.
	var wall := int(clock_usec.call())
	var received := int(pitch.get("received_usec", wall))
	var sample_host := float(pitch.get("sample_host_seconds", 0.0))
	var sample_wall := probe.host_to_ticks_usec(sample_host) if probe != null and probe.clock_ready and sample_host > 0 else received
	if sample_wall < _input_wall_floor: return
	var sample := roundi(sample_host * 1000000.0) if sample_host > 0 else received
	var chart_tick := _wait_at_usec if waiting_for_input else sample_wall - _wait_shift_usec
	# Visual evidence ages from the sample too, rather than its delayed delivery.
	var target_tick := chart_tick - _active_offset_usec
	var early_usec := roundi(active_hit_window_ms * 1000)
	if _slide_tracker.has_routes():
		_slide_tracker.observe(pitch, target_tick, sample, sample_wall, time_at_beat, early_usec)
	if _bend_tracker.has_routes():
		_bend_tracker.observe(pitch, target_tick, sample, sample_wall, time_at_beat, early_usec, beat_at_time)


func _gesture_key(note: Dictionary) -> String:
	return "%s/%s/%s/%.9f" % [note.get("staff_id", 0), note.get("source_voice_index", 0), note.get("string", 0), float(note.beat)]


func _prepare_judgment_traits() -> void:
	_has_harmonic_targets = _chart.any(_relaxed_harmonic)
	_has_open_slide_ins = _chart.any(_can_follow_open_slide_in)
	var bend_bases := {}
	for route in _bend_tracker.routes_for_display():
		if float(route.max_semitones) <= 0.0: continue
		var started := false
		for member: Dictionary in route.members:
			# A tied ordinary prefix stays exact. Once the written up-bend
			# starts, its continuation uses the same original fret's base.
			var explicit := BendPitchTracker.route_for(member)
			if not explicit.is_empty() and float(explicit.max_semitones) > 0.0: started = true
			if started: bend_bases[_gesture_key(member)] = float(route.base_midi)
	for note in _chart:
		note.erase("_upward_bend_base")
		if bend_bases.is_empty(): continue
		var key := _gesture_key(note)
		if bend_bases.has(key): note["_upward_bend_base"] = bend_bases[key]


func _bend_above_base(note: Dictionary, value: float) -> bool:
	var base := float(note.get("_upward_bend_base", -1.0))
	return base >= 0.0 and is_finite(value) and value > base


func _observed_attack_pitch(pitch: Dictionary, midi: int) -> float:
	if bool(pitch.get("pitch_stable", false)) and int(pitch.get("midi", -1)) == midi:
		return midi + float(pitch.get("cents", 0.0)) / 100.0
	for voice: Dictionary in pitch.get("notes", []):
		if int(voice.get("midi", -1)) != midi or not voice.get("stable", true): continue
		var frequency := float(voice.get("frequency", 0.0))
		if frequency > 0.0: return 69.0 + 12.0 * log(frequency / 440.0) / log(2.0)
	return float(midi)


func _attack_pitch_matches(note: Dictionary, midi: int, actual := NAN) -> bool:
	return absf(_attack_pitch(note) - midi) <= 0.65 or _bend_above_base(note, actual if is_finite(actual) else float(midi))


func _matching_attack_midi(note: Dictionary, attacks: Array[int], pitch: Dictionary, claimed: Dictionary = {}) -> int:
	var heard := -1
	var nearest := INF
	var expected := _attack_pitch(note)
	for midi in attacks:
		if claimed.has(midi): continue
		var actual := _observed_attack_pitch(pitch, midi)
		if not _attack_pitch_matches(note, midi, actual): continue
		var distance := absf(actual - expected)
		if distance < nearest:
			heard = midi
			nearest = distance
	return heard


func _ordinary_attack_reservations(notes: Array[Dictionary], attacks: Array[int], group := "") -> Dictionary:
	var reserved := {}
	for note in notes:
		if note.has("_upward_bend_base") or note.get("score_assist", false) or not note.get("pitch_required", true) or not note.get("attack_required", true) or _relaxed_harmonic(note): continue
		if not group.is_empty() and _attack_group(note) != group: continue
		var midi := _attack_midi(note)
		if attacks.has(midi): reserved[midi] = true
	return reserved


func _matching_sounding_midi(note: Dictionary, tick: int, claimed: Dictionary) -> int:
	var expected := target_pitch_at(note, tick)
	var heard := -1
	var nearest := INF
	for value in sounding_pitches:
		var midi := roundi(value)
		if claimed.has(midi) or (absf(value - expected) > 0.65 and not _bend_above_base(note, value)): continue
		var distance := absf(value - expected)
		if distance < nearest:
			heard = midi
			nearest = distance
	return heard


func _ordinary_hold_reservations(notes: Array[Dictionary], tick: int) -> Dictionary:
	var reserved := {}
	if tick > sounding_until_usec: return reserved
	for note in notes:
		if note.has("_upward_bend_base") or note.get("score_assist", false) or note.get("sustain_closed", false) or not note.get("pitch_required", true) or _relaxed_harmonic(note): continue
		var due := int(note["due_usec"]) + _sustain_offset(note)
		if tick < due or tick >= due + int(note["duration_usec"]): continue
		var midi := _matching_sounding_midi(note, tick, reserved)
		if midi >= 0: reserved[midi] = true
	return reserved


func _relaxed_harmonic(note: Dictionary) -> bool:
	return note.get("techniques", []).has("harmonic") or int(note.get("harmonic_type", 0)) > 0


func _harmonic_sound(pitch: Dictionary) -> bool:
	var gate: Dictionary = pitch.get("noise_gate", {})
	var level := float(pitch.get("rms_db", -120))
	var threshold := float(gate.get("close_db", float(gate.get("effective_db", -48)) - 6))
	return str(pitch.get("recognition_path", "native")) == "native" and not str(pitch.get("session_id", "")).is_empty() \
		and bool(gate.get("gate_open", false)) and not bool(gate.get("calibrating", false)) \
		and is_finite(level) and level >= threshold


func _try_harmonic_attack(pitch: Dictionary, coordinates: Dictionary, key: String) -> bool:
	if not _has_harmonic_targets or not _harmonic_sound(pitch): return false
	var tick := int(coordinates.tick)
	# Songs with a rare harmonic must not pay the full ownership scan on
	# every ordinary strum throughout the rest of the song.
	if not target_notes.any(func(note: Dictionary) -> bool:
		return _relaxed_harmonic(note) and _pending_manual_attack(note) \
			and absi(tick - int(note.due_usec)) <= roundi(active_hit_window_ms * 1000)): return false
	var owner: Dictionary = {}
	var distance := roundi(active_hit_window_ms * 1000) + 1
	# Use the nearest written group, so a harmonic's wide pitch tolerance
	# cannot steal a neighbouring ordinary note's new pluck.
	for index in range(target_notes.size()):
		var note := target_notes[index]
		if note.get("score_assist", false) or not note.get("attack_required", true) or note.get("carry_in", false) or tick > _late_ownership_end_usec(index): continue
		var candidate := absi(tick - int(note.due_usec))
		if candidate < distance:
			owner = note
			distance = candidate
	if owner.is_empty(): return false
	var harmonics: Array[Dictionary] = []
	for note in target_notes:
		if _pending_manual_attack(note) and _attack_group(note) == _attack_group(owner) and _relaxed_harmonic(note): harmonics.append(note)
	if harmonics.is_empty(): return false
	_consume_attack(key)
	_onset_groups[key] = _attack_group(owner)
	var evidence := _fast_evidence(pitch, "native", true)
	evidence["due_usec"] = owner.due_usec
	_remember_awarded_attack(evidence, -1) # An audible pluck can have no measured pitch.
	for midi in _attacked_midis(pitch): _remember_awarded_attack(evidence, midi)
	for note in harmonics: _register_component(note, pitch, coordinates, "harmonic_sound")
	# Any ordinary voices in this same strum still need their measured pitch.
	_complete_chord(pitch, key)
	_refresh_target()
	changed.emit()
	return true


func _input_coordinates(pitch: Dictionary) -> Dictionary:
	var host := float(pitch.get("onset_available_host_seconds", 0))
	var mapped := probe != null and probe.clock_ready and host > 0
	var raw := probe.host_to_ticks_usec(host) if mapped else int(pitch.get("received_usec", int(clock_usec.call())))
	var song_tick := raw - _wait_shift_usec
	return {"wall": raw, "raw": song_tick, "tick": song_tick - _active_offset_usec, "mapped": mapped}


func _record_hit_timing(timing_ms: float, mapped: bool, recognition_ms: float) -> void:
	_timed_hit_count += 1
	_hit_timing_sum_ms += timing_ms
	if mapped:
		mapped_hit_count += 1
		_mapped_timing_sum_ms += timing_ms
		last_mapped_timing_ms = timing_ms
	if recognition_ms >= 0: _hit_recognition.append(recognition_ms)


func _credit_hit(target: Dictionary, grade: String) -> void:
	if wait_mode: _remember_wait_rewind_point(target)
	correct += 1
	if bool(target.get("attack_scored", true)):
		_judgment_multiplier_sum += Score.grade_multiplier(grade)
		_score_exact += Score.onset_points(grade, float(target["score_weight"]))
	combo += 1
	best_combo = maxi(best_combo, combo)
	target["status"] = "hit"
	target["judgment"] = grade
	_chart[int(target["score_index"])]["attack_locked"] = true
	_chart[int(target["score_index"])]["accepted"] = true
	_score_exact += _technique_bonus.award_hit(int(target["score_index"])) * Score.TECHNIQUE_POINTS


func _award_note(target: Dictionary, grade: String, timing_ms: float, raw_input_tick: int) -> void:
	_credit_hit(target, grade)
	target["timing_ms"] = timing_ms
	target["held_beats"] = 0.0
	if float(target.get("held_seconds", 0.0)) <= 0:
		target["sustain_cursor_usec"] = raw_input_tick
	_advance_sustain(_now())


func _register_component(target: Dictionary, pitch: Dictionary, coordinates: Dictionary, reason: String) -> void:
	var tick := int(coordinates["tick"])
	var raw := int(coordinates["raw"])
	last_timing_ms = float(tick - int(target["due_usec"])) / 1000.0
	last_raw_timing_ms = float(raw - int(target["due_usec"])) / 1000.0
	last_display_timing_ms = float(_now() - int(target["due_usec"])) / 1000.0
	last_grade = grade_for(last_timing_ms, active_timing_scale)
	last_judgement = last_grade + " · " + timing_text(last_timing_ms)
	last_heard = note_name(int(target["midi"]))
	has_timing_result = true
	if last_timing_ms < 0: early += 1
	elif last_timing_ms > 0: late += 1
	_award_note(target, last_grade, last_timing_ms, raw)
	var latency := -1.0
	if reason == "chord_component":
		latency = float(pitch.get("recognition_latency_ms", -1))
		var decision := float(pitch.get("decision_host_seconds", 0))
		var onset := float(pitch.get("onset_available_host_seconds", 0))
		if decision >= onset and onset > 0: latency = (decision - onset) * 1000.0
	_record_hit_timing(last_timing_ms, bool(coordinates["mapped"]), latency)
	judgement_until_usec = _now() + 900000
	judged.emit({"id": target["id"], "grade": last_grade, "reason": reason,
		"timing_ms": last_timing_ms, "raw_timing_ms": last_raw_timing_ms,
		"display_timing_ms": last_display_timing_ms, "input_ms": latency,
		"reported_midi": pitch.get("midi", -1), "onset_notes": _attacked_midis(pitch),
		"onset_notes_explicit": pitch.has("onset_notes"),
		"recognition_final": pitch.get("recognition_final", true), "recognition_revision": pitch.get("recognition_revision", 0),
		"string": target["string"], "onset_id": pitch.get("onset_id", 0),
		"session_id": pitch.get("session_id", ""), "due_usec": target["due_usec"],
		"midi": target["midi"], "fret": target["fret"], "techniques": target.get("techniques", []),
		"legato_source": _bound_reason if reason == "legato_pitch" else ""})


func _complete_chord(pitch: Dictionary, key: String) -> void:
	if not _onset_groups.has(key): return
	var coordinates := _input_coordinates(pitch)
	if int(coordinates["wall"]) < _input_wall_floor or int(coordinates["raw"]) < _resume_after_usec: return
	var attacked := _attacked_midis(pitch)
	var onset_state: Dictionary = _onset_chord_plans.get(key, {})
	if onset_state.is_empty():
		onset_state = {"claimed": {}}
		_onset_chord_plans[key] = onset_state
	var plan: Dictionary = onset_state.get("plan", {})
	var supports_omission := false
	if not plan.is_empty() and int(pitch.get("recognition_revision", 0)) < int(onset_state.get("revision", 0)):
		return
	if not plan.is_empty(): onset_state["revision"] = int(pitch.get("recognition_revision", 0))
	if not plan.is_empty() and ChordVoicing.final_attack(pitch):
		var observed: Array[int] = []
		var extras: Array[int] = []
		for midi in attacked:
			if plan.midis.has(midi): observed.append(midi)
			else: extras.append(midi)
		if ChordVoicing.covers(plan, observed):
			for midi in AttackNoiseEvidence.extra_candidates(pitch, observed):
				if not plan.midis.has(midi) and not extras.has(midi): extras.append(midi)
			supports_omission = extras.is_empty() or AttackNoiseEvidence.tolerates(pitch, observed, extras)
	var dirty := false
	for index in range(target_notes.size()):
		var note := target_notes[index]
		if note.get("score_assist", false) or note["status"] != "pending" or _attack_group(note) != _onset_groups[key] or not bool(note.get("attack_required", true)): continue
		var tick := int(coordinates["tick"])
		if _relaxed_harmonic(note):
			if tick <= _late_ownership_end_usec(index) and absf(float(tick - int(note.due_usec)) / 1000.0) <= active_hit_window_ms and _harmonic_sound(pitch):
				_register_component(note, pitch, coordinates, "harmonic_sound")
				dirty = true
			continue
		var midi := _attack_midi(note)
		if note.has("_upward_bend_base"):
			onset_state["bend_voices"] = true
			var reserved := _ordinary_attack_reservations(target_notes, attacked, _onset_groups[key])
			reserved.merge(onset_state.claimed)
			midi = _matching_attack_midi(note, attacked, pitch, reserved)
		var same_voicing: bool = not plan.is_empty() and onset_state.beat == note.beat
		if not attacked.has(midi) or ((same_voicing or onset_state.get("bend_voices", false)) and onset_state.claimed.has(midi)):
			# Keep the written target open for a measured revision or a later
			# strum until the ordinary judgment window actually expires.
			if same_voicing and supports_omission and note.get("pitch_required", true):
				note["omission_onset"] = key
			elif note.get("omission_onset", "") == key and bool(pitch.get("recognition_final", false)):
				note.erase("omission_onset")
			continue
		if tick > _late_ownership_end_usec(index) or absf(float(tick - int(note["due_usec"])) / 1000.0) > active_hit_window_ms: continue
		onset_state.claimed[midi] = true
		_register_component(note, pitch, coordinates, "chord_component")
		dirty = true
	if dirty:
		_refresh_target()
		changed.emit()


func target_pitch_at(note: Dictionary, tick: int) -> float:
	var curve: Array = note.get("pitch_curve", [])
	if curve.is_empty(): return float(note["midi"])
	var beat := beat_at_time(tick - _active_offset_usec) - float(note["beat"])
	if _has_unspecified_playback_slide_in(note):
		# Only the generated lead-in lacks a specified fret. Stop overriding at
		# its first written-pitch point so later slide-outs retain their curve.
		for point: Dictionary in curve:
			if is_equal_approx(float(point["midi"]), float(note["midi"])):
				if beat <= float(point["beat"]): return float(note["midi"])
				break
	var previous: Dictionary = curve[0]
	if beat <= float(previous["beat"]): return float(previous["midi"])
	for index in range(1, curve.size()):
		var point: Dictionary = curve[index]
		if beat <= float(point["beat"]):
			var span := float(point["beat"]) - float(previous["beat"])
			return lerpf(float(previous["midi"]), float(point["midi"]), (beat - float(previous["beat"])) / span) if span > 0 else float(point["midi"])
		previous = point
	return float(previous["midi"])


func _pitch_matches(note: Dictionary, tick: int) -> bool:
	if _relaxed_harmonic(note):
		return tick <= _harmonic_until_usec and (note.get("status", "") == "hit" or not note.get("attack_required", true) or note.get("carry_in", false))
	if not bool(note.get("pitch_required", true)) or tick > sounding_until_usec: return false
	var expected := target_pitch_at(note, tick)
	for value in sounding_pitches:
		if absf(value - expected) <= 0.65 or _bend_above_base(note, value): return true
	# Kept for clients/tests that provide sustained MIDI voices directly.
	if note.get("pitch_curve", []).is_empty():
		return int(note["midi"]) == sounding_midi or sounding_midis.has(int(note["midi"]))
	return false


func _bound_observe_sources(pitch: Dictionary) -> bool:
	var context := "%d/%s/%d/%s/%d" % [chart_revision, str(pitch.get("session_id", "")), _input_wall_floor, str(pitch.get("extended_guitar", "legacy")), int(pitch.get("discontinuities", 0))]
	var host := float(pitch.get("sample_host_seconds", 0.0))
	var sample := roundi(host * 1000000.0) if host > 0.0 else int(pitch.get("received_usec", int(clock_usec.call())))
	var session := str(pitch.get("session_id", ""))
	var epoch := int(pitch.get("discontinuities", 0))
	var raw := probe.host_to_ticks_usec(host) if probe != null and probe.clock_ready and host > 0 else int(pitch.get("received_usec", int(clock_usec.call())))
	if raw < _input_wall_floor: return false
	if session == _bound_source_session:
		if epoch < _bound_epoch: return false
		if epoch == _bound_epoch and sample <= _bound_sample: return false
	var gate: Dictionary = pitch.get("noise_gate", {})
	if context != _bound_context or (sample > _bound_sample and _bound_sample >= 0 and sample - _bound_sample > SlidePitchTracker.SAMPLE_GAP_USEC) or not bool(gate.get("gate_open", false)) or bool(gate.get("calibrating", false)):
		_bound_context = context; _bound_sample = -1; _bound_primary_valid_sample = -1
		_bound_seen_primary.clear(); _bound_seen_voice.clear(); _bound_recent_primary.clear(); _bound_replacements.clear()
		_bound_voice_revisions.clear(); _bound_voice_birth_samples.clear(); _bound_voice_presence.clear()
		_bound_context_source_floor = sample; _bound_primary_frontier = 0
		_bound_primary_endpoint = -1; _bound_primary_birth_sample = -1; _bound_all.clear(); _bound_current_voice.clear()
	_bound_source_session = session; _bound_epoch = epoch; _bound_sample = sample
	if not bool(gate.get("gate_open", false)) or bool(gate.get("calibrating", false)): return true
	var previous_presence := _bound_voice_presence.duplicate()
	_bound_voice_presence.clear()
	_bound_all.clear(); _bound_current_voice.clear()
	for value: Variant in pitch.get("active_midis", []):
		var midi := int(value)
		if not _bound_all.has(midi): _bound_all.append(midi)
	var lead: Dictionary = pitch.get("lead_observation", {})
	var raw_frequency := float(lead.get("frequency", 0.0))
	var lead_host := float(lead.get("observed_host_seconds", 0.0))
	var lead_sample := roundi(lead_host * 1000000.0)
	var lead_frontier := int(lead.get("source_end_frame", 0))
	var raw_pitch := 69.0 + 12.0 * log(raw_frequency / 440.0) / log(2.0) if raw_frequency > 0 else -1000.0
	if str(lead.get("source", "none")) == "mpm" and bool(pitch.get("pitch_stable", false)) and float(pitch.get("clarity", 0.0)) >= SlidePitchTracker.ENDPOINT_CLARITY and float(lead.get("window_ms", 0.0)) > 0.0 and lead_frontier > _bound_primary_frontier and lead_sample >= _bound_context_source_floor and lead_sample <= sample and raw_pitch >= 0:
		if roundi(raw_pitch) != _bound_primary_endpoint:
			_bound_primary_endpoint = roundi(raw_pitch); _bound_primary_birth_sample = lead_sample
		var lead_tick: int = (probe.host_to_ticks_usec(lead_host) if probe != null and probe.clock_ready else raw) - _wait_shift_usec - _active_offset_usec
		_bound_seen_primary[roundi(raw_pitch)] = lead_tick
		_bound_recent_primary.append(raw_pitch)
		if _bound_recent_primary.size() > 2: _bound_recent_primary.pop_front()
		_bound_primary_valid_sample = lead_sample; _bound_primary_frontier = lead_frontier
		if not _bound_all.has(roundi(raw_pitch)): _bound_all.append(roundi(raw_pitch))
	elif _bound_primary_valid_sample >= 0 and sample - _bound_primary_valid_sample > SlidePitchTracker.SAMPLE_GAP_USEC:
		_bound_recent_primary.clear(); _bound_seen_primary.clear()

	for value: Variant in pitch.get("notes", []):
		if not value is Dictionary: continue
		var voice: Dictionary = value
		if not bool(voice.get("stable", false)): continue
		var midi := int(voice.get("midi", -1))
		var f0 := float(voice.get("frequency", 0.0))
		if midi < 0 or f0 <= 0: continue
		var observed_host := float(voice.get("observed_host_seconds", 0.0))
		var observed_sample := roundi(observed_host * 1000000.0)
		var frontier := int(voice.get("source_end_frame", 0))
		if frontier <= 0 or float(voice.get("window_ms", 0.0)) <= 0.0 or observed_sample < _bound_context_source_floor or observed_sample > sample or sample - observed_sample > SlidePitchTracker.SAMPLE_GAP_USEC: continue
		if frontier < int(_bound_voice_revisions.get(midi, 0)): continue
		var voice_tick: int = (probe.host_to_ticks_usec(observed_host) if probe != null and probe.clock_ready else raw) - _wait_shift_usec - _active_offset_usec
		_bound_seen_voice[midi] = voice_tick
		if not _bound_voice_presence.has(midi): _bound_voice_presence.append(midi)
		if not previous_presence.has(midi): _bound_voice_birth_samples[midi] = observed_sample
		if not _bound_all.has(midi): _bound_all.append(midi)
		if bool(voice.get("actual_partial_support", false)) or str(voice.get("source", "sparse_template")) != "sparse_template": continue
		_bound_current_voice[midi] = voice
		_bound_voice_revisions[midi] = frontier
	return true



func _bound_packet_is_current(pitch: Dictionary) -> bool:
	if bool(pitch.get("attack_revision_only", false)): return false
	var packet_host := float(pitch.get("sample_host_seconds", 0.0))
	var packet_sample := roundi(packet_host * 1000000.0) if packet_host > 0.0 else int(pitch.get("received_usec", int(clock_usec.call())))
	return str(pitch.get("session_id", "")) == _bound_source_session \
		and int(pitch.get("discontinuities", 0)) == _bound_epoch and packet_sample == _bound_sample


func _linked_hammer_pull_origin(note: Dictionary, predecessor: Dictionary) -> int:
	if note.get("attack_required", true) or not note.get("pitch_required", true): return -1
	var source: Variant = note.get("hammer_origin_id")
	if source == null or predecessor.is_empty() or predecessor.get("source_note_id") != source: return -1
	if int(predecessor.string) != int(note.string) or predecessor.get("staff_id", 0) != note.get("staff_id", 0) \
			or predecessor.get("source_voice_index", 0) != note.get("source_voice_index", 0): return -1
	if int(predecessor.due_usec) >= int(note.due_usec) or int(predecessor.due_usec) + int(predecessor.duration_usec) < int(note.due_usec) - 150000: return -1
	var origin := _attack_midi(predecessor)
	var direction := signi(int(note.fret) - int(predecessor.fret))
	if direction == 0 or signi(_attack_midi(note) - origin) != direction: return -1
	# A middle note can carry a label for its outgoing gesture. The
	# verified predecessor and frets describe the incoming edge here.
	if note.get("hammer_destination_id") == null:
		var techniques: Array = note.get("techniques", [])
		if (techniques.has("pull_off") and direction > 0) or (techniques.has("hammer_on") and direction < 0): return -1
	return origin


func _pending_hammer_pull_origin(note: Dictionary, predecessor: Dictionary, pitch: Dictionary) -> int:
	# A linked pull-off can keep reporting its plucked origin for several
	# hundred milliseconds. Let that pluck settle before charging an error.
	var origin := _linked_hammer_pull_origin(note, predecessor)
	if origin < 0 or predecessor.status != "hit" or not _bound_packet_is_current(pitch): return -1
	if probe == null or not probe.clock_ready or int(pitch.get("onset_id", 0)) <= 0 \
			or not pitch.get("recognition_measured", false) or not pitch.get("onset_notes", []).has(origin): return -1
	var host := float(pitch.get("onset_host_seconds", 0.0))
	if not is_finite(host) or host <= 0.0 or probe.host_to_ticks_usec(host) < _input_wall_floor: return -1
	var age := _bound_sample - roundi(host * 1000000.0)
	return origin if age >= 0 and age <= 350000 else -1


func _settled_hammer_pull_extras(note: Dictionary, pitch: Dictionary, extras: Array[int]) -> Array[int]:
	var origin := _linked_hammer_pull_origin(note, _legato_predecessor(note))
	var target := _attack_midi(note)
	if origin < 0 or _bound_recent_primary.size() != 2: return []
	for observed in _bound_recent_primary:
		if absf(observed - target) > 0.35: return []
	var lead: Dictionary = pitch.get("lead_observation", {})
	var lead_host := float(lead.get("observed_host_seconds", 0.0))
	if not is_finite(lead_host) or lead_host <= 0.0: return []
	var lead_sample := roundi(lead_host * 1000000.0)
	var analysis_age := _bound_sample - lead_sample
	var verified_age := lead_sample - _bound_primary_valid_sample
	var lead_frequency := float(lead.get("frequency", 0.0))
	if analysis_age < 0 or analysis_age > 30000 or verified_age < 0 or verified_age > 30000: return []
	if not is_finite(lead_frequency) or lead_frequency <= 0.0 or lead.get("source") != "mpm": return []
	var target_frequency := 440.0 * pow(2.0, (target - 69.0) / 12.0)
	if absf(12.0 * log(lead_frequency / target_frequency) / log(2.0)) > 0.35: return []
	var onset_host := float(pitch.get("onset_host_seconds", 0.0))
	if not is_finite(onset_host) or onset_host <= 0.0 or probe == null or not probe.clock_ready: return []
	var onset_tick := probe.host_to_ticks_usec(onset_host) - _wait_shift_usec - _active_offset_usec
	if int(_bound_seen_primary.get(origin, -1)) < onset_tick: return []
	# An observed third foreground pitch in this attempt is real evidence.
	# Only candidates that vanished without becoming that pitch can expire.
	var transient_extras: Array[int] = []
	for extra in extras:
		if int(_bound_seen_primary.get(extra, -1)) < onset_tick: transient_extras.append(extra)
	return AttackNoiseEvidence.expired_legato_extras(pitch, origin, target, transient_extras, lead_host)


func _bound_legato_qualifies(note: Dictionary, predecessor: Dictionary, pitch: Dictionary, target_tick: int) -> bool:
	_bound_reason = ""
	if not _bound_packet_is_current(pitch): return false
	if predecessor.is_empty():
		if not bool(note.get("boundary_legato", false)): return false
	else:
		var end := int(predecessor["due_usec"]) + int(predecessor["duration_usec"])
		if end < int(note["due_usec"]) - 150000: return false
		if predecessor["status"] != "hit" and float(predecessor.get("held_seconds", 0)) <= 0.005 and not bool(predecessor.get("carry_in", false)): return false
	if _is_tie_extension(note) or (not predecessor.is_empty() and _attack_midi(predecessor) == _attack_midi(note)):
		_bound_reason = "same_pitch_continuation"; return true
	if note.get("hammer_origin_id") != null and not predecessor.is_empty() and _linked_hammer_pull_origin(note, predecessor) < 0:
		return false
	var target := target_pitch_at(note, target_tick)
	var origin := _attack_midi(predecessor) if not predecessor.is_empty() else -1
	var origin_hit := int(predecessor.get("due_usec", -1)) + roundi(float(predecessor.get("timing_ms", 0.0)) * 1000.0)
	var onset_host := float(pitch.get("onset_available_host_seconds", 0.0))
	if pitch.has("onset_notes") and int(pitch.get("onset_id", 0)) > 0 and bool(pitch.get("recognition_measured", false)) \
		and is_finite(onset_host) and onset_host > 0.0 and probe != null and probe.clock_ready \
		and float(pitch.get("sample_host_seconds", 0.0)) > 0.0:
		var onset_tick := int(_input_coordinates(pitch)["tick"])
		var onset_sample := roundi(onset_host * 1000000.0)
		if _attacked_midis(pitch).has(roundi(target)) and (predecessor.is_empty() or onset_tick > origin_hit + 1) and _bound_sample >= onset_sample and _bound_sample - onset_sample <= SlidePitchTracker.SAMPLE_GAP_USEC:
			_bound_reason = "new_attack_identity"; return true
	if _slide_tracker.links_target(note):
		if not _slide_tracker.settled_transition(note, _bound_sample).is_empty():
			_bound_reason = "linked_slide_trajectory"
			return true
		return false
	if _bound_recent_primary.size() == 2 and _bound_primary_birth_sample >= 0 and _bound_sample - _bound_primary_birth_sample <= SlidePitchTracker.SAMPLE_GAP_USEC and (predecessor.is_empty() or int(_bound_seen_primary.get(origin, -1)) >= origin_hit):
		if absf(_bound_recent_primary[0] - target) <= 0.65 and absf(_bound_recent_primary[1] - target) <= 0.65:
			_bound_reason = "primary_path"; return true
	var id := int(note["id"])
	if not predecessor.is_empty() and int(_bound_seen_voice.get(origin, -1)) >= origin_hit and not _bound_all.has(origin) and _bound_current_voice.has(roundi(target)) and _bound_sample - int(_bound_voice_birth_samples.get(roundi(target), -1000000000)) <= SlidePitchTracker.SAMPLE_GAP_USEC:
		var voice: Dictionary = _bound_current_voice[roundi(target)]
		var observed := 69.0 + 12.0 * log(float(voice["frequency"]) / 440.0) / log(2.0)
		if absf(observed - target) <= 0.65:
			var previous: Dictionary = _bound_replacements.get(id, {"revision": -1, "count": 0})
			var voice_revision := int(_bound_voice_revisions.get(roundi(target), 0))
			if voice_revision > int(previous["revision"]):
				previous["revision"] = voice_revision; previous["count"] = int(previous["count"]) + 1
				_bound_replacements[id] = previous
			if int(previous["count"]) >= 2:
				if note.get("techniques", []).has("legato_slide") and not _slide_tracker.approaches_target(note, _bound_sample, 0.65):
					return false
				_bound_reason = "observed_voice_replacement"
				return true
		else: _bound_replacements.erase(id)
	else: _bound_replacements.erase(id)
	_bound_unknown[id] = {"target": target, "origin": origin, "sample": _bound_sample, "reason": "no_observable_source_transition"}
	return false


func _legato_predecessor(note: Dictionary) -> Dictionary:
	for index in range(target_notes.size() - 1, -1, -1):
		var previous := target_notes[index]
		if float(previous.beat) >= float(note.beat) or int(previous.string) != int(note.string): continue
		if previous.get("staff_id", 0) != note.get("staff_id", 0) or previous.get("source_voice_index", 0) != note.get("source_voice_index", 0): continue
		return previous
	return {}


func _judge_legato_inputs(pitch: Dictionary) -> void:
	if not follow_active or _now() < count_in_until + _active_offset_usec: return
	var raw := int(pitch.get("received_usec", int(clock_usec.call())))
	var host := float(pitch.get("sample_host_seconds", 0))
	var mapped := probe != null and probe.clock_ready and host > 0
	if mapped: raw = probe.host_to_ticks_usec(host)
	if raw < _input_wall_floor: return
	raw -= _wait_shift_usec
	if raw < _resume_after_usec: return
	var tick := raw - _active_offset_usec
	var dirty := false
	for note in target_notes:
		if note.get("score_assist", false) or note["status"] != "pending" or bool(note.get("attack_required", true)): continue
		if _is_tie_extension(note) and tick < int(note["due_usec"]): continue
		if tick < int(note["due_usec"]) - roundi(GOOD_MS * active_timing_scale * 1000) or tick > int(note["due_usec"]) + roundi(active_hit_window_ms * 1000): continue
		var arrival := _slide_tracker.settled_transition(note, _bound_sample)
		if not _pitch_matches(note, raw) and arrival.is_empty(): continue
		var predecessor := _legato_predecessor(note)
		if not _bound_legato_qualifies(note, predecessor, pitch, raw): continue
		var strike := raw
		if _bound_reason == "linked_slide_trajectory":
			strike = int(arrival.arrival_usec) - _wait_shift_usec
			if strike < _resume_after_usec or strike - _active_offset_usec < int(note.due_usec) - roundi(GOOD_MS * active_timing_scale * 1000): continue
		var coordinates := {"tick": strike - _active_offset_usec, "raw": strike, "mapped": mapped}
		_register_component(note, pitch, coordinates, "legato_pitch")
		dirty = true
	if dirty:
		_refresh_target()
		changed.emit()


func _pending_manual_attack(note: Dictionary) -> bool:
	return note["status"] == "pending" and not note.get("score_assist", false) and note.get("attack_required", true)


func _owner_near_dead_note(tick: int, final_unpitched: bool) -> Dictionary:
	var target: Dictionary = {}
	var distance := roundi(active_hit_window_ms * 1000) + 1
	for note in target_notes:
		if note.get("pitch_required", true) or not _pending_manual_attack(note): continue
		var candidate := absi(tick - int(note["due_usec"]))
		if candidate < distance:
			distance = candidate
			target = note
	if target.is_empty() or final_unpitched: return target
	# In overlapping windows a rhythm-only slot must not consume a nearer
	# pitched attack before the native pitch revision for that same onset.
	for index in range(target_notes.size()):
		var note := target_notes[index]
		if not note.get("pitch_required", true) or not _pending_manual_attack(note): continue
		var candidate := absi(tick - int(note["due_usec"]))
		if candidate < distance and tick <= _late_ownership_end_usec(index):
			target = note
			distance = candidate
	return target


func _consume_attack(key: String) -> void:
	_seen_onsets[key] = true
	if _seen_onsets.size() > 512:
		var oldest: String = _seen_onsets.keys()[0]
		_seen_onsets.erase(oldest)
		_onset_groups.erase(oldest)
		_onset_chord_plans.erase(oldest)


func _register_percussive_group(target: Dictionary, pitch: Dictionary, coordinates: Dictionary, key: String) -> void:
	_consume_attack(key)
	_onset_groups[key] = _attack_group(target)
	if _chord_plans.has(target.beat):
		_onset_chord_plans[key] = {"plan": _chord_plans[target.beat], "beat": target.beat, "claimed": {}}
	_register_component(target, pitch, coordinates, "percussive_onset")
	for note in target_notes:
		if not note.get("pitch_required", true) and _pending_manual_attack(note) and _attack_group(note) == _attack_group(target):
			_register_component(note, pitch, coordinates, "percussive_onset")
	_complete_chord(pitch, key)
	_refresh_target()
	changed.emit()


func _judge_extra_input(pitch: Dictionary, midi: int, input_tick: int, key: String) -> void:
	# Count-in, trailing delivery grace and old tail frames are not extra notes.
	if input_tick < count_in_until or input_tick >= time_at_beat(_loop_beats): return
	if _expected_pitch_at(input_tick, midi) or _protected_input(input_tick, midi):
		if not bool(pitch.get("recognition_final", true)): _seen_onsets.erase(key)
		return
	if not bool(pitch.get("recognition_final", true)):
		_seen_onsets.erase(key)
		return
	var string_index := 0
	for index in range(string_count - 1, -1, -1):
		if midi >= tuning[index]:
			string_index = index
			break
	wrong += 1
	combo = 0
	last_grade = "WRONG"
	last_judgement = "WRONG"
	has_timing_result = false
	judgement_until_usec = _now() + 500000
	judged.emit({"id": -1, "grade": "WRONG", "reason": "unexpected_input", "extra": true,
		"string": string_index, "string_inferred": true, "midi": midi, "actual_midi": midi,
		"reported_midi": pitch.get("midi", -1), "onset_notes": _attacked_midis(pitch),
		"onset_notes_explicit": pitch.has("onset_notes"),
		"recognition_final": pitch.get("recognition_final", true), "recognition_revision": pitch.get("recognition_revision", 0),
		"due_usec": _now(), "input_usec": input_tick, "onset_id": pitch.get("onset_id", 0),
		"session_id": pitch.get("session_id", "")})
	changed.emit()


# A conflict protects its entire sounding span, including the written rests.
# Valid manual hits are matched first. If a normal voice is also sounding, its
# input is judged as usual; the assisted pitch itself is never an extra attack.
func _protected_input(input_tick: int, midi: int) -> bool:
	var protected := false
	for head in _assisted_chains:
		if input_tick < time_at_beat(float(head["beat"])): break
		if input_tick >= time_at_beat(float(head["score_assist_end_beat"])): continue
		if midi == int(head["midi"]): return true
		protected = true
	if not protected: return false
	for note in target_notes:
		if note.get("score_assist", false): continue
		var start := int(note["due_usec"])
		if start <= input_tick and input_tick < start + int(note["duration_usec"]): return false
	return true


func _expected_pitch_at(input_tick: int, midi: int, pitched_only := false) -> bool:
	for note in target_notes:
		if pitched_only and not note.get("pitch_required", true): continue
		var start := int(note["due_usec"])
		var end := start + int(note["duration_usec"])
		# A legato pitch already accepted inside Good's early window may also
		# produce a real onset. That same valid gesture is not an extra wrong note.
		if not bool(note.get("attack_required", true)) and note["status"] == "hit":
			start -= roundi(GOOD_MS * active_timing_scale * 1000)
		elif note["status"] == "hit":
			# An ordinary early hit already made this pitch valid. Re-picking it
			# before its due time must not be charged to a different pending note.
			start = mini(start, int(note["due_usec"]) + roundi(float(note.get("timing_ms", 0.0)) * 1000.0))
		if input_tick >= start and input_tick < end and absf(target_pitch_at(note, input_tick + _active_offset_usec) - midi) <= 0.65:
			return true
	return false


func _late_ownership_end_usec(index: int) -> int:
	var note := target_notes[index]
	var due := int(note["due_usec"])
	var hit_end := due + roundi(active_hit_window_ms * 1000)
	for following in range(index + 1, target_notes.size()):
		var next_note := target_notes[following]
		# Continuations and unpitched gestures do not compete for this pitched
		# attack. Only a later fresh pitched attack may shorten its ownership.
		if next_note.get("score_assist", false) or not bool(next_note.get("attack_required", true)) or not bool(next_note.get("pitch_required", true)): continue
		if int(next_note["midi"]) != int(note["midi"]) or int(next_note["due_usec"]) <= due: continue
		var interval := float(int(next_note["due_usec"]) - due)
		var late_priority := minf(GOOD_MS * active_timing_scale * 1000, interval * LATE_PRIORITY_INTERVAL_FRACTION)
		return mini(hit_end, due + roundi(maxf(interval * 0.5, late_priority)))
	return hit_end


func is_note_sounding(note: Dictionary) -> bool:
	if not follow_active or bool(note.get("sustain_closed", false)): return false
	var now := _now()
	var start := int(note["due_usec"]) + _active_offset_usec
	return now >= start and now < start + int(note["duration_usec"]) and _pitch_matches(note, now)


func _sustain_offset(note: Dictionary) -> int:
	return 0 if note.get("score_assist", false) else _active_offset_usec


func _advance_sustain(now: int) -> void:
	if not follow_active or paused: return
	var claimed_bend_holds := {}
	for note in target_notes:
		if bool(note.get("sustain_closed", false)): continue
		# A candidate voicing must never give a pending doubled string sustain
		# from another string's identical MIDI. Accepted voices use actual input.
		if note.status == "pending" and _chord_plans.has(note.beat): continue
		var cursor := int(note.get("sustain_cursor_usec", now))
		if now <= cursor: continue
		note["sustain_cursor_usec"] = now
		var assisted := bool(note.get("score_assist", false))
		var offset := _sustain_offset(note)
		var due := int(note["due_usec"]) + offset
		var release := due + int(note["duration_usec"])
		var start := maxi(cursor, due)
		var end := mini(now, release)
		if not assisted: end = mini(end, _harmonic_until_usec if _relaxed_harmonic(note) else sounding_until_usec)
		if end <= start: continue
		# Keep the midpoint in integer microseconds, including odd intervals.
		@warning_ignore("integer_division")
		var midpoint := start + (end - start) / 2
		if not assisted:
			if note.has("_upward_bend_base"):
				var reserved := _ordinary_hold_reservations(target_notes, midpoint)
				reserved.merge(claimed_bend_holds)
				var held_midi := _matching_sounding_midi(note, midpoint, reserved)
				if held_midi < 0: continue
				claimed_bend_holds[held_midi] = true
			elif not _pitch_matches(note, midpoint): continue
		var remaining := maxf(0, float(note["required_seconds"]) - float(note.get("held_seconds", 0.0)))
		var seconds := remaining if assisted and end == release else minf(float(end - start) / 1000000.0, remaining)
		if seconds <= 0: continue
		var beats := maxf(0, beat_at_time(end - offset) - beat_at_time(start - offset))
		var held := float(note.get("held_beats", 0.0))
		beats = minf(beats, maxf(0, float(note["duration_beats"]) - held))
		note["held_beats"] = held + beats
		_held_beats += beats
		note["held_seconds"] = float(note.get("held_seconds", 0.0)) + seconds
		_held_seconds += seconds
		_score_exact += Score.sustain_points(seconds)


func _now() -> int:
	# Shifted targets use the audible resume time. Hold their frozen position until then.
	if paused: return _paused_at_usec
	if waiting_for_input: return _wait_at_usec
	return maxi(_resume_after_usec, int(clock_usec.call()) - _wait_shift_usec)


# Configure only a stopped-at-pause transport. A fresh range starts a fresh round;
# disabling the loop keeps the current notes, IDs and musical position intact.
func set_practice_options(options: Dictionary) -> bool:
	if practice_mode != "song" or not follow_active or not paused or phase == "complete": return false
	var enable := bool(options.get("loop_enabled", loop_enabled))
	var first := float(options.get("start_beat", practice_start_beat))
	var end := float(options.get("end_beat", _loop_beats))
	if enable and (not is_finite(first) or not is_finite(end) or first < 0 or end > _song_end + 0.0001 or first >= end): return false
	var new_mode := bool(options.get("wait_mode", wait_mode))
	var changed_mode := new_mode != wait_mode
	loop_count_in = bool(options.get("loop_count_in", loop_count_in))
	var new_range := enable and (not loop_enabled or not is_equal_approx(first, practice_start_beat) or not is_equal_approx(end, _loop_beats))
	if loop_enabled and not enable:
		_extend_to_song_end()
	loop_enabled = enable
	wait_mode = new_mode
	uses_practice_transport = uses_practice_transport or enable or new_mode
	_active_offset_usec = 0 if wait_mode else roundi(active_timing_offset_ms * 1000)
	if new_range:
		# Prior ordinary takes may already list the full original chart by index.
		_next_id = maxi(_next_id, _song_notes.size())
		practice_start_beat = first
		_loop_beats = minf(end, _song_end)
		_chart_seconds = _local_beat_seconds(_loop_beats)
		_chart = Section.notes(_song_notes, first, _loop_beats)
		chart_revision += 1
		_begin_round(_paused_at_usec, true)
	elif changed_mode:
		_credit_played_prefix()
	changed.emit()
	return true


func _extend_to_song_end() -> void:
	if is_equal_approx(_loop_beats, _song_end): return
	var previous_end := _loop_beats
	var previous_chart := _chart
	_loop_beats = _song_end
	_chart_seconds = _local_beat_seconds(_song_end)
	_round_normal_seconds += _chart_seconds - _local_beat_seconds(previous_end)
	_chart = Section.notes(_song_notes, practice_start_beat, _song_end)
	_slide_tracker.configure(_chart)
	_bend_tracker.configure(_chart)
	_prepare_judgment_traits()
	for i in range(_chart.size()):
		var note := _chart[i]
		_prepare_budget(note, i)
		if i >= previous_chart.size():
			if not bool(note.get("carry_in", false)): _gradeable_count += 1
			if bool(note["attack_scored"]): _attack_target_count += 1
			continue
		var old := previous_chart[i]
		var seconds_added := _local_beat_seconds(float(note["beat"]) + float(note["duration_beats"])) - _local_beat_seconds(float(old["beat"]) + float(old["duration_beats"]))
		note["required_seconds"] = float(old["required_seconds"]) + (seconds_added if bool(note.get("pitch_required", true)) else 0.0)
		note["attack_locked"] = old["attack_locked"]
		note["accepted"] = old["accepted"]
		if old.get("voicing_omitted", false): note["voicing_omitted"] = true
		note["sustain_closed"] = note.get("voicing_omitted", false) or (bool(old["sustain_closed"]) and seconds_added <= 0)
		if bool(note["attack_locked"]): note["score_weight"] = old["score_weight"]
	for target in target_notes:
		var note := _chart[int(target["score_index"])]
		for field in ["score_weight", "duration_beats", "required_seconds", "sustain_closed", "pitch_curve", "_upward_bend_base"]:
			if note.has(field): target[field] = note[field]
		target["duration_usec"] = time_at_beat(float(note["beat"]) + float(note["duration_beats"])) - int(target["due_usec"])
	_scheduled_all = _chart_index >= _chart.size()
	_technique_bonus.configure(_chart, true)
	_refresh_score_budget()
	_schedule(_now())


func _credit_played_prefix() -> void:
	var now := _now()
	var position := beat_at_time(now)
	var scheduled := {}
	for target in target_notes: scheduled[int(target["score_index"])] = target
	# Mode conversion credits base notes, never invents technique completions.
	_score_exact = technique_points
	_held_seconds = 0.0
	_held_beats = 0.0
	_judgment_multiplier_sum = 0.0
	correct = 0
	wrong = 0
	missed = 0
	skipped = 0
	early = 0
	late = 0
	_wait_total_usec = 0
	_wait_rewind_points.clear()
	_wait_evidence.clear()
	_wait_error_keys.clear()
	_wait_delivery_group_id = -1
	_early_bridge_group_id = -1
	for note in _chart:
		var target: Dictionary = scheduled.get(int(note["score_index"]), {})
		var due := time_at_beat(float(note["beat"]))
		if note.get("voicing_omitted", false): continue
		var played: bool = due < now or target.get("status", "") in ["hit", "miss"]
		if played and not bool(note.get("carry_in", false)):
			correct += 1
			if bool(note["attack_scored"]):
				_judgment_multiplier_sum += Score.grade_multiplier("PERFECT")
				_score_exact += Score.onset_points("PERFECT", float(note["score_weight"]))
			note["attack_locked"] = true
			note["accepted"] = true
			if not target.is_empty():
				target["status"] = "hit"
				target["judgment"] = "PERFECT"
		if bool(note.get("pitch_required", true)):
			var elapsed := _elapsed_budget(note, position)
			_held_seconds += elapsed
			if not target.is_empty():
				target["held_seconds"] = elapsed
				target["sustain_cursor_usec"] = now
	_score_exact += Score.sustain_points(_held_seconds)
	combo = correct
	best_combo = correct
	_refresh_target()


func _next_wait_group(manual_only := false) -> Array[Dictionary]:
	var group: Array[Dictionary] = []
	var due := -1
	for note in target_notes:
		if note["status"] != "pending" or (manual_only and note.get("score_assist", false)): continue
		if due < 0: due = int(note["due_usec"])
		if int(note["due_usec"]) != due: break
		group.append(note)
	return group


func waiting_targets() -> Array[Dictionary]:
	if waiting_for_input: return _next_wait_group(true)
	return []


func _sync_targets() -> void:
	if not follow_active or paused or phase == "complete": return
	if wait_mode and not waiting_for_input:
		var position := int(clock_usec.call()) - _wait_shift_usec
		_schedule(position)
		var group := _next_wait_group(true)
		if not group.is_empty() and position >= int(group[0]["due_usec"]):
			_wait_at_usec = int(group[0]["due_usec"])
			_wait_started_wall = _wait_at_usec + _wait_shift_usec
			# Let the backing continue briefly while a punctual attack travels
			# through recognition. Stop before the following note or beat.
			var next_beat := floorf(float(group[0]["beat"])) + 1.0
			var boundary := time_at_beat(minf(next_beat, _loop_beats)) if not _looping else time_at_beat(next_beat)
			for note in target_notes:
				if int(note["due_usec"]) > _wait_at_usec:
					boundary = mini(boundary, int(note["due_usec"]))
					break
			_wait_delivery_limit_usec = maxi(0, boundary - _wait_at_usec - 1)
			var budget := mini(roundi(DELIVERY_GRACE_MS * 1000), maxi(0, (boundary - _wait_at_usec) >> 1))
			if fast_routes_enabled and not _plain_public_notes(group, true).is_empty():
				# Keep accompaniment audible while the pitched experts gather the
				# first 60 ms, even in sixteenth-note passages. Silence still
				# cannot earn a hit or play through the next note.
				budget = maxi(budget, mini(60000, _wait_delivery_limit_usec))
			if _early_bridge_group_id == int(group[0]["id"]):
				budget = mini(roundi(DELIVERY_GRACE_MS * 1000), _wait_delivery_limit_usec)
			_early_bridge_group_id = -1
			_wait_delivery_until_wall = 0 if int(group[0]["id"]) == _wait_delivery_group_id else _wait_started_wall + budget
			_wait_delivery_group_id = int(group[0]["id"])
			waiting_for_input = true
			phase = "listen"
			_advance_sustain(_wait_at_usec)
			_remember_wait_rewind_point(group[0])
			changed.emit()
	_credit_due_assists(_now())


func _credit_due_assists(now: int) -> void:
	if _assisted_chains.is_empty() or now < count_in_until: return
	_schedule(now)
	var dirty := false
	for note in target_notes:
		if int(note["due_usec"]) > now: break
		if note["status"] != "pending" or not note.get("score_assist", false): continue
		_credit_hit(note, "PERFECT")
		judged.emit({"id": note["id"], "grade": "PERFECT", "reason": "score_conflict",
			"due_usec": note["due_usec"], "midi": note["midi"], "string": note["string"], "fret": note["fret"]})
		dirty = true
	if dirty:
		_refresh_target()
		changed.emit()


func wait_delivery_open() -> bool:
	return waiting_for_input and int(clock_usec.call()) < _wait_delivery_until_wall


func _bridge_measured_attack(pitch: Dictionary, group_id: int, due: int) -> void:
	if probe == null or not probe.clock_ready: return
	var host := float(pitch.get("onset_host_seconds", 0.0))
	if host <= 0 or absi(probe.host_to_ticks_usec(host) - (due + _wait_shift_usec)) > roundi(PERFECT_MS * 1000): return
	if not waiting_for_input:
		_early_bridge_group_id = group_id
		return
	if not wait_delivery_open(): return
	# Only extend an accompaniment that is still playing. All score and evidence
	# writes remain on the normal judgement path, even for a punctually played note.
	var budget := mini(roundi(DELIVERY_GRACE_MS * 1000), _wait_delivery_limit_usec)
	_wait_delivery_until_wall = _wait_started_wall + budget


func _finish_wait(group: Array[Dictionary] = [], pausing := false) -> void:
	if not waiting_for_input: return
	var wall := int(clock_usec.call())
	var elapsed := maxi(0, wall - _wait_started_wall)
	var played := 0
	if not pausing and backing_position_seconds.is_valid():
		var song_seconds := float(backing_position_seconds.call())
		played = clampi(roundi(song_seconds * 1000000) - (_wait_at_usec - chart_start_usec), 0, _wait_delivery_limit_usec)
	if wait_delivery_open() and not group.is_empty() and probe != null and probe.clock_ready:
		# Only a newly measured attack for every member can keep this beat.
		# Late players, held notes, skips and unmapped clocks retain the wait.
		var punctual := true
		for note in group:
			var evidence: Dictionary = _wait_evidence.get(int(note["id"]), {})
			var source_host := float(evidence.get("onset_host_seconds", 0.0))
			if source_host <= 0.0 or absi(probe.host_to_ticks_usec(source_host) - _wait_started_wall) > roundi(PERFECT_MS * 1000):
				punctual = false
				break
		if punctual:
			elapsed = 0
			played = 0
	# A genuine wait retains its full fluency penalty. The transport resumes
	# after any accompaniment already played, including before a manual pause.
	_wait_shift_usec += elapsed - played
	_wait_total_usec += elapsed
	waiting_for_input = false
	if wall >= _sounding_until_wall: sounding_until_usec = 0
	if wall >= _harmonic_until_wall: _harmonic_until_usec = 0


func _advance_wait_to(due: int, group: Array[Dictionary]) -> void:
	var advance := due - _now()
	if advance <= 0: return
	# Early confirmation still counts, but a written hammer, pull or slide
	# traverses its own duration instead of seeking the score and backing.
	for note in group:
		var marks: Array = note.get("techniques", [])
		if note.get("hammer_origin_id") != null or note.get("hammer_destination_id") != null \
				or note.get("slide_origin_id") != null or note.get("slide_target_id") != null \
				or int(note.get("slide_in_type", 0)) > 0 or int(note.get("slide_out_type", 0)) > 0 \
				or ["hammer_on", "pull_off", "slide", "slide_in", "slide_out", "legato_slide", "shift_slide"].any(marks.has):
			return
	_wait_shift_usec -= advance
	# Manual sustains lose the skipped interval. Assisted targets get full credit.
	for note in target_notes:
		if not note.get("score_assist", false): note["sustain_cursor_usec"] = maxi(int(note["sustain_cursor_usec"]), due)
	_credit_due_assists(due)
	if sounding_until_usec > 0: sounding_until_usec += advance
	if _harmonic_until_usec > 0: _harmonic_until_usec += advance


func skip_wait_target() -> bool:
	if not wait_mode or paused or not follow_active: return false
	_sync_targets()
	if not waiting_for_input: return false
	_close_open_slide_in(false)
	var group := _next_wait_group()
	for note in group:
		note["status"] = "miss"
		note["judgment"] = "MISS"
		missed += 1
		skipped += 1
		judged.emit({"id": note["id"], "grade": "MISS", "reason": "manual_skip",
			"string": note["string"], "due_usec": note["due_usec"], "midi": note["midi"], "fret": note["fret"]})
	combo = 0
	# A queued, previously unmeasured attack from the skipped group must not
	# become a fresh attack for the following group when its revision arrives.
	_input_wall_floor = int(clock_usec.call())
	_finish_wait()
	_wait_evidence.clear()
	_refresh_target()
	changed.emit()
	return true


func _remember_wait_rewind_point(target: Dictionary) -> void:
	# Song/practice charts unfold finite score indices. Only remember groups
	# that can be played from a new pick after the transport clears old input.
	if _looping: return
	var beat := float(target.beat)
	if not _wait_rewind_points.is_empty() and beat <= float(_wait_rewind_points.back().beat): return
	var index := int(target.score_index)
	while index > 0 and float(_chart[index - 1].beat) == beat: index -= 1
	var playable := false
	for score_index in range(index, _chart.size()):
		var note := _chart[score_index]
		if float(note.beat) != beat: break
		if not note.get("score_assist", false) and not note.get("carry_in", false) and note.get("attack_required", true):
			playable = true
			break
	if not playable: return
	var totals := []
	for field in WAIT_REWIND_TOTALS: totals.append(get(field))
	var overlapping: Array[Dictionary] = []
	for note in target_notes:
		if int(note.score_index) >= index: break
		if int(note.due_usec) + int(note.duration_usec) > int(target.due_usec) and not note.get("sustain_closed", false):
			overlapping.append(note.duplicate())
	_wait_rewind_points.append({"beat": beat, "index": index, "totals": totals,
		"overlapping": overlapping, "recognition_count": _hit_recognition.size()})


func _previous_wait_point() -> int:
	if not wait_mode or not waiting_for_input or not follow_active or paused or phase == "complete": return -1
	var index := _wait_rewind_points.size() - 1
	if index >= 0 and time_at_beat(float(_wait_rewind_points[index].beat)) >= _wait_at_usec: index -= 1
	return index


func can_rewind_wait_target() -> bool:
	return _previous_wait_point() >= 0


func rewind_wait_target() -> bool:
	var point_index := _previous_wait_point()
	if point_index < 0: return false
	var point := _wait_rewind_points[point_index]
	_wait_rewind_points.resize(point_index + 1)
	var first := int(point.index)
	var destination := time_at_beat(float(point.beat))
	var wall := int(clock_usec.call())
	for index in WAIT_REWIND_TOTALS.size(): set(WAIT_REWIND_TOTALS[index], point.totals[index])
	_hit_recognition.resize(int(point.recognition_count))
	_technique_bonus.rewind_from(first)
	for index in range(first, _chart.size()): _prepare_budget(_chart[index], index)
	_refresh_score_budget()
	target_notes.clear()
	for saved: Dictionary in point.overlapping:
		var note := saved.duplicate()
		note["due_usec"] = time_at_beat(float(note.beat))
		note["duration_usec"] = time_at_beat(float(note.beat) + float(note.duration_beats)) - int(note.due_usec)
		if int(note.due_usec) + int(note.duration_usec) <= destination: continue
		note["sustain_cursor_usec"] = destination
		note["required_seconds"] = _chart[int(note.score_index)].required_seconds
		_chart[int(note.score_index)]["sustain_closed"] = false
		target_notes.append(note)
	_chart_index = first
	_scheduled_all = false
	_schedule(destination)
	_wait_shift_usec = wall - destination
	_wait_at_usec = destination
	_wait_started_wall = wall
	# The backing may still be paused at the old cursor. Resume seeks to
	# this beat and must not credit any of that old position as already heard.
	_wait_delivery_limit_usec = 0
	_wait_delivery_until_wall = 0
	_wait_delivery_group_id = int(_next_wait_group(true)[0].id)
	_early_bridge_group_id = -1
	_resume_after_usec = destination
	_input_wall_floor = wall
	_wait_evidence.clear()
	_wait_error_keys.clear()
	_close_open_slide_in(false)
	_slide_tracker.reset_round()
	_bend_tracker.reset_round()
	_schedule_public_dyad(false)
	_fast_edge = {}
	_fast_latest_pitch = {}
	_clear_score_points()
	sounding_midi = -1
	sounding_midis.clear()
	sounding_pitches.clear()
	sounding_until_usec = 0
	_sounding_until_wall = 0
	_harmonic_until_usec = 0
	_harmonic_until_wall = 0
	last_measurement = {}
	last_grade = ""
	has_timing_result = false
	judgement_until_usec = 0
	chart_revision += 1
	_refresh_target()
	_update_score_points(destination)
	changed.emit()
	return true


# Both detectors may name one physical pluck. Keep their identities separate
# while preventing the delayed report from spending that pluck a second time.
func _handle_wait_public(pitch: Dictionary) -> void:
	var group := _next_wait_group()
	var notes := _plain_public_notes(group)
	if public_dyad_enabled and notes.size() >= 3:
		_handle_wait_pitch(_public_dyad_route.confirm_chord(pitch, notes))
		return
	if notes.size() != 1 or not public_single_enabled or notes[0] < 55 or notes[0] > 66:
		_handle_wait_pitch(_public_dyad_route.confirm(pitch, notes) if public_dyad_enabled else pitch)
		return
	var midi := notes[0]
	var session := str(pitch.get("session_id", ""))
	var epoch := int(pitch.get("discontinuities", 0))
	var before := correct
	_handle_wait_pitch(pitch)
	if correct > before: return
	if _now() < count_in_until or probe == null or not probe.clock_ready: return
	var earliest := maxi(_input_wall_floor, int(group[0].due_usec) + _wait_shift_usec - 50000)
	var edge: Dictionary = _public_dyad_route.single(pitch, midi, earliest, probe.host_to_ticks_usec)
	if edge.is_empty(): return
	var acoustic := pitch.duplicate()
	acoustic["capture_session_id"] = session
	acoustic["recognition_path"] = "public_single"
	acoustic["session_id"] = session + "/public/" + str(epoch)
	acoustic["onset_id"] = roundi(float(edge.source_host_seconds) * 1e6)
	acoustic["onset_host_seconds"] = edge.estimated_host_seconds
	acoustic["onset_available_host_seconds"] = edge.available_host_seconds
	acoustic["onset_notes"] = [midi]
	acoustic["recognition_measured"] = true
	acoustic["recognition_final"] = true
	_handle_wait_pitch(acoustic)
	if correct > before:
		_public_dyad_route.claim_single(edge)


func _other_detector_attack(pitch: Dictionary, midis: Array[int], same_due := -1) -> Dictionary:
	var session := str(pitch.get("capture_session_id", pitch.get("session_id", "")))
	var epoch := int(pitch.get("discontinuities", 0))
	var origin := float(pitch.get("onset_host_seconds", 0.0))
	if origin <= 0 or session.is_empty() or midis.is_empty(): return {}
	var detector := str(pitch.get("recognition_path", "native"))
	for prior in _wait_awarded_attacks:
		if int(prior.get("due_usec", -1)) == same_due and same_due >= 0: continue
		if prior.detector == detector or prior.session != session or prior.epoch != epoch: continue
		var voicing: Array = prior.get("voicing", [])
		if not voicing.is_empty() and origin >= float(prior.origin) - 0.006 and origin <= float(prior.get("sample_frontier", 0)) and midis.all(func(midi: int) -> bool: return voicing.has(midi)):
			return prior
		var separation := absf(origin - float(prior.origin))
		var tolerance := 0.050 if detector in ["public_single", "public_attack"] or prior.detector in ["public_single", "public_attack"] else 0.035
		if separation > tolerance: continue
		# At the same input hop two estimates may see different voices of
		# one pick. Beyond a hop, distinct measured pitches can prove a retry.
		if separation <= 0.006 or (not prior.midis.is_empty() and (midis.all(func(midi: int) -> bool: return prior.midis.has(midi)) \
			or prior.midis.all(func(midi: int) -> bool: return midis.has(midi)))): return prior
	return {}


func _remember_awarded_attack(evidence: Dictionary, midi: int) -> void:
	var origin := float(evidence.get("onset_host_seconds", 0.0))
	if origin <= 0 or evidence.get("session_id", "") == "": return
	var key := str(evidence.key)
	for prior in _wait_awarded_attacks:
		if key == prior.key and prior.epoch == evidence.epoch:
			if midi >= 0 and not prior.midis.has(midi): prior.midis.append(midi)
			return
	_wait_awarded_attacks.append({"key": key, "origin": origin, "session": evidence.capture_session,
		"detector": evidence.detector, "epoch": evidence.epoch, "due_usec": evidence.get("due_usec", -1), "midis": [midi] if midi >= 0 else [],
		"voicing": evidence.get("voicing", []), "sample_frontier": evidence.get("sample_frontier", 0),
		"repeated_shape": evidence.get("repeated_shape", false)})
	if _wait_awarded_attacks.size() > 64: _wait_awarded_attacks.pop_front()


func _handle_wait_pitch(pitch: Dictionary) -> void:
	if _now() < count_in_until:
		var prior := int(pitch.get("onset_id", 0))
		if prior > 0: _track_wait_onset("%s/%d" % [pitch.get("session_id", ""), prior], -2)
		return
	var group := _next_wait_group()
	if group.is_empty() and not _scheduled_all:
		# A long sustain/rest can put the immediate next target beyond the view horizon.
		_schedule(time_at_beat(_cycle * _loop_beats + float(_chart[_chart_index]["beat"])))
		group = _next_wait_group()
	var coordinates := _input_coordinates(pitch)
	var attack_is_current := int(coordinates["wall"]) >= _input_wall_floor
	var sample_wall := int(pitch.get("received_usec", int(clock_usec.call())))
	var sample_host := float(pitch.get("sample_host_seconds", 0))
	if probe != null and probe.clock_ready and sample_host > 0:
		sample_wall = probe.host_to_ticks_usec(sample_host)
	if sample_wall < _input_wall_floor: return
	var onset := int(pitch.get("onset_id", 0))
	var key := "%s/%d" % [pitch.get("session_id", ""), onset]
	var attacks := _attacked_midis(pitch)
	# Native confirmations may arrive out of onset order. Finishing a group
	# consumes its contributing attacks and all earlier identities in the same
	# capture session, including ones that had no measured pitch at the time.
	var session := str(pitch.get("session_id", ""))
	var follows_completed := onset > int(_wait_completed_onsets.get(session, 0)) \
		and onset >= int(_wait_rejected_before_onsets.get(session, 0))
	var fresh := onset > 0 and attack_is_current and follows_completed and bool(pitch.get("recognition_measured", false))
	if fresh and not _other_detector_attack(pitch, attacks).is_empty():
		_complete_wait_onset(session, onset)
		return
	var expected: Array[int] = []
	var assisted_pitches: Array[int] = []
	var assisted_only := false
	if not _assisted_chains.is_empty() and not group.is_empty():
		var manual: Array[Dictionary] = []
		for note in group:
			if note.get("score_assist", false): assisted_pitches.append(_attack_midi(note))
			else: manual.append(note)
		assisted_only = manual.is_empty()
		if not assisted_only: group = manual
	var group_id := int(group[0]["id"]) if not group.is_empty() else -1
	var earliest := int(group[0]["due_usec"]) - roundi(GOOD_MS * active_timing_scale * 1000) if not group.is_empty() else 0
	# Before any group is played an incoming packet can still refer to a pick
	# from the preceding rest. Only its acoustic origin can own the first beat.
	# Once playing, a fresh attack can advance the immediate next written group.
	if group_id >= 0 and correct == 0 and skipped == 0 and _wait_completed_onsets.is_empty():
		var attack_tick := int(coordinates["tick"])
		var origin := float(pitch.get("onset_host_seconds", 0))
		if probe != null and probe.clock_ready and origin > 0:
			attack_tick = probe.host_to_ticks_usec(origin) - _wait_shift_usec - _active_offset_usec
		if attack_tick < earliest: return
	var usable: bool = onset > 0 and attack_is_current and follows_completed and (
		not _seen_onsets.has(key) or (typeof(_seen_onsets[key]) == TYPE_INT and int(_seen_onsets[key]) == group_id))
	var final := bool(pitch.get("recognition_final", true))
	var near := not group.is_empty() and _now() >= earliest
	# A punctual single-string pluck can reach the public pitch head before
	# native pitch confirmation. Keep the still-playing backing moving while
	# that confirmation is in flight; only the normal judge can award the note.
	if usable and waiting_for_input and wait_delivery_open() and _public_dyad_wanted and not final \
			and not pitch.get("attack_revision_only", false) and not pitch.get("recognition_measured", false) \
			and attacks.is_empty() and not _wait_error_keys.has(key) and group.size() == 1 \
			and pitch.has("onset_host_seconds") and pitch.has("sample_host_seconds"):
		var plain := _plain_public_notes(group)
		if plain.size() == 1 and not _public_dyad_route.point_attack_edge(plain[0], pitch).is_empty():
			_bridge_measured_attack(pitch, group_id, int(group[0].due_usec))
	if group.is_empty():
		# Use the ordinary rest/held-note rules. Keep provisional corrections eligible.
		if fresh and not attacks.is_empty() and not _seen_onsets.has(key) and final:
			_track_wait_onset(key, -2)
			_judge_extra_input(pitch, attacks[0], int(coordinates["tick"]), key)
		return
	# An assisted group is still the immediate next group: players cannot jump
	# across it to a later pitch. A fresh matching attack may enter it early.
	if assisted_only:
		if usable and fresh:
			_track_wait_onset(key, -2)
			for note in group:
				if note.get("attack_required", true) and attacks.has(_attack_midi(note)):
					_complete_wait_onset(session, onset)
					_advance_wait_to(int(note["due_usec"]), group)
					_advance_sustain(_now())
					return
			if not attacks.is_empty(): _judge_extra_input(pitch, attacks[0], int(coordinates["tick"]), key)
		return
	var plan: Dictionary = _chord_plans.get(group[0].beat, {})
	var all_present := true
	var missing_voice := false
	var sounding_group: Array[Dictionary] = []
	var observed: Array[int] = []
	var can_advance := false
	var unpitched_target := false
	var contributed_attack := false
	var tick := _now()
	# Exact ordinary slots own their voices before an up-bend may use any
	# higher pitch. Otherwise a mixed group could spend that same voice twice.
	var claimed_bend_attacks := _ordinary_attack_reservations(group, attacks)
	var claimed_bend_holds := _ordinary_hold_reservations(group, tick)
	var resolved_origins: Array[int] = []
	var approaching_origins: Array[int] = []
	var continuation_paths := {}
	var current_input := _bound_packet_is_current(pitch) and int(clock_usec.call()) - sample_wall < 100000
	var mixed_ties := group.any(_is_tie_extension)
	for note in group:
		var id := int(note["id"])
		var midi := _attack_midi(note)
		var harmonic := _relaxed_harmonic(note)
		var unpitched := not bool(note.get("pitch_required", true)) or harmonic
		var bend := note.has("_upward_bend_base")
		var heard_midi := _matching_attack_midi(note, attacks, pitch, claimed_bend_attacks) if bend else midi
		if not unpitched: expected.append(heard_midi if heard_midi >= 0 else midi)
		unpitched_target = unpitched_target or unpitched
		var has_attack: bool = usable and ((onset > 0 and unpitched) or (fresh and attacks.has(heard_midi)))
		if harmonic: has_attack = usable and _harmonic_sound(pitch)
		if has_attack:
			if bend: claimed_bend_attacks[heard_midi] = true
			contributed_attack = true
			var prior_evidence: Dictionary = _wait_evidence.get(id, {})
			# A late revision must not overwrite a later retry's valid attack.
			if str(prior_evidence.get("session_id", "")) != session or onset >= int(prior_evidence.get("onset_id", 0)):
				_wait_evidence[id] = {"key": key, "wall_usec": int(coordinates["wall"]), "onset_id": onset,
					"heard_midi": heard_midi,
					"session_id": session, "onset_host_seconds": pitch.get("onset_host_seconds", 0),
					"capture_session": pitch.get("capture_session_id", session), "epoch": int(pitch.get("discontinuities", 0)),
					"detector": pitch.get("recognition_path", "native")}
		if bool(note.get("attack_required", true)) and _wait_evidence.has(id): can_advance = true
		var held := int(clock_usec.call()) < (_harmonic_until_wall if harmonic else _sounding_until_wall) and _pitch_matches(note, tick)
		if held and bend:
			var held_midi := _matching_sounding_midi(note, tick, claimed_bend_holds)
			held = held_midi >= 0
			if held: claimed_bend_holds[held_midi] = true
		var continuation := false
		var requires_attack := bool(note.get("attack_required", true))
		var linked_slide := _slide_tracker.links_target(note)
		if group.size() == 1 and near and current_input and requires_attack and not _wait_evidence.has(id) \
				and int(note.get("slide_out_type", 0)) == 2 and not _wait_error_keys.has(key):
			var original_pitch := _slide_tracker.verified_turnaround_origin(note, _legato_predecessor(note), pitch, _bound_sample)
			if original_pitch >= 0:
				continuation = true
				continuation_paths[id] = "linked_slide_turnaround"
				resolved_origins.append(original_pitch)
				can_advance = true
		# A linked shift slide into held tie voices can complete from measured
		# same-string motion. All other shift targets keep their written repick.
		var mixed_shift: bool = mixed_ties and linked_slide and note.get("techniques", []).has("shift_slide")
		if not _is_tie_extension(note) and (not requires_attack or mixed_shift):
			var predecessor := _legato_predecessor(note)
			var arrival := _slide_tracker.settled_transition(note, _bound_sample) if current_input else {}
			if (held or not arrival.is_empty()) and _bound_legato_qualifies(note, predecessor, pitch, tick):
				if not requires_attack or _bound_reason == "linked_slide_trajectory":
					continuation = true
					continuation_paths[id] = _bound_reason
					var origin := _linked_hammer_pull_origin(note, predecessor)
					if _bound_reason == "linked_slide_trajectory" and int(arrival.origin_onset) == onset:
						origin = int(arrival.origin_midi)
					if origin >= 0 and origin != midi:
						resolved_origins.append(origin)
						if _bound_reason != "linked_slide_trajectory": can_advance = true
					if _bound_reason == "linked_slide_trajectory" and (near or (group.size() == 1 and not requires_attack \
							and not _wait_error_keys.has(key) and _slide_tracker.verified_turnaround_return(note, predecessor, pitch, _bound_sample))):
						can_advance = true
			if not continuation and current_input:
				var origin := _pending_hammer_pull_origin(note, predecessor, pitch)
				if linked_slide and not predecessor.is_empty() and predecessor.status == "hit":
					origin = _slide_tracker.sounding_origin(note, _bound_sample, onset)
				if origin >= 0: approaching_origins.append(origin)
			if not requires_attack: held = continuation
		var present: bool
		if not requires_attack:
			var origin := _settled_legato_origin(note, pitch) if held and not _is_tie_extension(note) else -1
			if origin >= 0 and origin != midi and continuation_paths.get(id) != "linked_slide_trajectory": can_advance = true
			present = held
		elif unpitched:
			present = has_attack or _wait_evidence.get(id, {}).get("key", "") == key
		else:
			present = continuation or has_attack or (_wait_evidence.has(id) and held)
		if present and not unpitched and (not plan.is_empty() or continuation) and observed.has(midi):
			present = false # A MIDI component cannot distinguish two strings in unison.
		if present:
			sounding_group.append(note)
			if not unpitched and not observed.has(midi): observed.append(midi)
		else:
			all_present = false
			if unpitched or not note.get("attack_required", true): missing_voice = true
	var reduced := false
	if not all_present and not missing_voice and usable and fresh and contributed_attack and ChordVoicing.final_attack(pitch):
		observed = observed.filter(func(m: int) -> bool: return attacks.has(m))
		reduced = plan.get("voices", -1) == group.size() and ChordVoicing.covers(plan, observed)
		if reduced:
			# Older ringing voices may complete a fully played group. Only this
			# attack can earn note credit when it releases a reduced voicing.
			sounding_group = sounding_group.filter(func(n: Dictionary) -> bool: return not n.get("pitch_required", true) or attacks.has(_attack_midi(n)))
		all_present = reduced
	# Another onset's partial evidence cannot claim an as-yet unmeasured new
	# identity. Its later pitch may belong to the following target group.
	if usable and (contributed_attack or (fresh and not attacks.is_empty())):
		_track_wait_onset(key, group_id)
	var resolved_origin := _settled_legato_origin(group[0], pitch) if all_present and group.size() == 1 else -1
	if resolved_origin >= 0: resolved_origins.append(resolved_origin)
	if all_present and current_input and group.size() > 1:
		for note in group:
			if continuation_paths.get(int(note.id)) != "linked_slide_trajectory": continue
			var midpoint := _slide_tracker.traversed_attack_midpoint(note, pitch, _bound_sample)
			if midpoint >= 0: resolved_origins.append(midpoint)
	var tolerated_extras: Array[int] = []
	# Wait for a final correction before counting an extra voice. No invalid
	# chord evidence can leak into the next retry.
	if usable and fresh and not expected.is_empty():
		var extras: Array[int] = []
		var virtual_slide_origin := _slide_tracker.virtual_origin_subharmonic(group, pitch, _bound_sample) if current_input else -1
		if not unpitched_target or reduced:
			for midi in attacks:
				if midi == virtual_slide_origin or expected.has(midi) or assisted_pitches.has(midi) or resolved_origins.has(midi) or approaching_origins.has(midi) or _expected_pitch_at(tick, midi) or _protected_input(tick, midi): continue
				extras.append(midi)
		# A partial, freshly confirmed pitched group can bridge the rest of
		# this subdivision. Confirmed off-chart voices never extend the clock.
		if not extras.is_empty():
			_early_bridge_group_id = -1
			if waiting_for_input: _wait_delivery_until_wall = 0
		elif contributed_attack and not unpitched_target and not _wait_error_keys.has(key):
			_bridge_measured_attack(pitch, group_id, int(group[0]["due_usec"]))
		if all_present and not group.any(_relaxed_harmonic):
			for midi in AttackNoiseEvidence.extra_candidates(pitch, observed if reduced else expected, unpitched_target):
				if expected.has(midi): continue
				if assisted_pitches.has(midi) or resolved_origins.has(midi) or _expected_pitch_at(tick, midi, unpitched_target) or _protected_input(tick, midi) or extras.has(midi): continue
				extras.append(midi)
		if all_present and current_input and not extras.is_empty() and group.size() == 1 \
				and continuation_paths.get(int(group[0].id)) == "primary_path":
			for extra in _settled_hammer_pull_extras(group[0], pitch, extras):
				resolved_origins.append(extra)
				tolerated_extras.append(extra)
				extras.erase(extra)
		if not extras.is_empty():
			# Only complete, same-attack acoustic evidence can excuse a brief,
			# much weaker neighbour. Provisional packets cannot pass this group.
			if pitch.has("onset_evidence") and not bool(pitch.get("attack_revision_only", false)) \
				and (not final or not bool(pitch.get("onset_evidence_complete", false))): return
			var isolated_slide := all_present and group.size() == 1 and int(group[0].get("slide_out_type", 0)) == 2 \
				and _slide_tracker.confirms_isolated_origin(group[0], pitch)
			if all_present and (isolated_slide or AttackNoiseEvidence.tolerates(pitch, observed if reduced else expected, extras)):
				tolerated_extras.append_array(extras)
				extras.clear()
		if not extras.is_empty():
			_reject_wait_evidence_through(session, onset)
			if not final: return
			# Keep the actual wrong pitches so a proven multi-string transition
			# can explain its own origins without excusing an unrelated pitch.
			if _wait_error_keys.has(key):
				for midi in extras:
					if not _wait_error_keys[key].has(midi): _wait_error_keys[key].append(midi)
				return
			_wait_error_keys[key] = extras
			_wait_delivery_group_id = group_id
			_wait_delivery_until_wall = 0
			_remember_wait_rewind_point(group[0])
			wrong += 1
			combo = 0
			last_grade = "WRONG"
			last_judgement = last_grade
			judgement_until_usec = tick + 500000
			judged.emit({"id": group_id, "grade": last_grade, "reason": "wait_wrong",
				"string": group[0]["string"], "midi": group[0]["midi"], "actual_midi": extras[0],
				"due_usec": group[0]["due_usec"], "onset_id": onset, "session_id": pitch.get("session_id", "")})
			changed.emit()
			return
	if _wait_error_keys.has(key) and not _wait_error_keys[key].all(resolved_origins.has):
		_reject_wait_evidence_through(session, onset)
		return
	if not all_present: return
	if can_advance:
		_advance_wait_to(int(group[0]["due_usec"]), group)
		tick = _now()
	elif not near:
		return
	if reduced:
		for note in group:
			if not sounding_group.has(note): _omit_chord_voice(note, onset, session)
	for note in sounding_group:
		_award_note(note, "PERFECT", 0.0, tick)
		var legato_source: String = continuation_paths.get(int(note.id), "")
		if legato_source == "linked_slide_turnaround": _slide_tracker.mark_turnaround_accepted(note)
		var evidence: Dictionary = _wait_evidence.get(int(note["id"]), {})
		if not evidence.is_empty(): evidence["due_usec"] = note.due_usec
		if _relaxed_harmonic(note) and not evidence.is_empty():
			_remember_awarded_attack(evidence, -1)
			for midi in attacks: _remember_awarded_attack(evidence, midi)
		if (fast_routes_enabled or score_points_enabled or public_single_enabled) and not evidence.is_empty() and note.get("pitch_required", true) and not _relaxed_harmonic(note):
			_remember_awarded_attack(evidence, int(evidence.get("heard_midi", _attack_midi(note))))
		_complete_wait_onset(str(evidence.get("session_id", "")), int(evidence.get("onset_id", 0)))
		judged.emit({"id": note["id"], "grade": "PERFECT", "reason": "wait_correct",
			"legato_source": legato_source,
			"harmonic_sound_tolerance": _relaxed_harmonic(note),
			"recognition_path": "public_chord" if pitch.get("public_chord_confirmed", false) else "public_dyad" if pitch.get("public_dyad_confirmed", false) else pitch.get("recognition_path", "native"),
			"tolerated_extra_midis": tolerated_extras,
			"midi": note["midi"], "fret": note["fret"], "string": note["string"],
			"due_usec": note["due_usec"], "onset_id": evidence.get("onset_id", 0),
			"onset_host_seconds": evidence.get("onset_host_seconds", 0),
			"session_id": evidence.get("session_id", pitch.get("session_id", "")),
			"input_wall_usec": evidence.get("wall_usec", sample_wall)})
	last_grade = "PERFECT"
	judgement_until_usec = tick + 500000
	_finish_wait(sounding_group)
	_wait_evidence.clear()
	_refresh_target()
	_update_score_points(_now())
	changed.emit()


func _omit_chord_voice(note: Dictionary, onset := 0, session := "") -> void:
	# This releases transport without claiming a detection or producing feedback
	# on an unheard string. The written attack and sustain budgets stay intact.
	note["status"] = "omitted"
	note["sustain_closed"] = true
	var source_note := _chart[int(note.score_index)]
	source_note["voicing_omitted"] = true
	source_note["sustain_closed"] = true
	chord_voice_omitted.emit({"id": note.id, "midi": note.midi, "string": note.string, "fret": note.fret,
		"beat": note.beat, "due_usec": note.due_usec, "loop_round": loop_round, "wait_mode": wait_mode,
		"chord_onset_id": onset, "session_id": session})


func _complete_wait_onset(session: String, onset: int) -> void:
	if onset > 0:
		_wait_completed_onsets[session] = maxi(onset, int(_wait_completed_onsets.get(session, 0)))


func _reject_wait_evidence_through(session: String, onset: int) -> void:
	# A delayed error invalidates its own attempt and older dependencies, not
	# a later independent retry. Those older attacks cannot resurrect by resend;
	# the provisional erroneous onset itself remains eligible for correction.
	_wait_rejected_before_onsets[session] = maxi(onset, int(_wait_rejected_before_onsets.get(session, 0)))
	for id: Variant in _wait_evidence.keys():
		var evidence: Dictionary = _wait_evidence[id]
		if str(evidence.get("session_id", "")) != session or int(evidence.get("onset_id", 0)) <= onset:
			_wait_evidence.erase(id)


func _settled_legato_origin(note: Dictionary, pitch: Dictionary) -> int:
	# The recorded attack may still name the plucked origin of a hammer/pull
	# or slide after the same string has reached the written destination.
	if bool(note.get("attack_required", true)) or not bool(pitch.get("pitch_stable", false)): return -1
	var origin: Variant = note.get("hammer_origin_id")
	if origin == null: origin = note.get("slide_origin_id")
	if origin == null and _is_tie_extension(note) and note.has("_upward_bend_base"): origin = note.get("tie_origin_id")
	if origin == null: return -1
	var midi := int(pitch.get("midi", -1))
	var voices: Array = pitch.get("active_midis", [])
	if voices.size() != 1 or int(voices[0]) != midi or not _attack_pitch_matches(note, midi, _observed_attack_pitch(pitch, midi)): return -1
	for i in range(target_notes.size() - 1, -1, -1):
		var previous := target_notes[i]
		if previous["beat"] >= note["beat"] or previous["string"] != note["string"]: continue
		if previous.get("staff_id", 0) != note.get("staff_id", 0): continue
		if previous.get("source_note_id") == origin and previous["status"] == "hit":
			return int(previous["midi"])
		break
	return -1


func _track_wait_onset(key: String, group_id: int) -> void:
	_seen_onsets[key] = group_id
	if _seen_onsets.size() > 512:
		var oldest: String = _seen_onsets.keys()[0]
		_seen_onsets.erase(oldest)
		_wait_error_keys.erase(oldest)
		_onset_groups.erase(oldest)


func _try_wait_rolled_attack(group: Array[Dictionary], pitch: Dictionary) -> bool:
	if not pitch.get("recognition_measured", false): return false
	var bass := _plain_public_notes(group)
	if bass.size() != 1: return false
	var due := int(group[0].due_usec)
	var next_due := -1
	var following: Array[Dictionary] = []
	for note in target_notes:
		if int(note.due_usec) <= due or note.status != "pending": continue
		if following.is_empty():
			next_due = int(note.due_usec)
			if next_due - due < 25000 or next_due - due > 80000: return false
		elif int(note.due_usec) != next_due:
			break
		following.append(note)
	var upper := _plain_public_notes(following)
	var spacing := float(next_due - due) / 1e6
	var upper_origin := WaitVoicingRescue.rolled_attack(pitch, bass[0], upper, spacing)
	if upper_origin <= 0.0: return false
	if not _accept_fast_group(group, pitch, bass, "rolled_voice", true): return false
	# The second, measured rise has its own sample-based identity. A repeat
	# of the combined native packet is already consumed by the bass group.
	var upper_packet := pitch.duplicate()
	upper_packet["onset_host_seconds"] = upper_origin
	_accept_fast_group(following, upper_packet, upper, "rolled_voice", false)
	return true


func _try_wait_rolled_continuation(pitch: Dictionary) -> bool:
	if _wait_awarded_attacks.is_empty() or not pitch.get("recognition_measured", false): return false
	var prior := _wait_awarded_attacks[-1]
	var bass_due := int(prior.due_usec)
	if bass_due < 0 or prior.midis.size() != 1: return false
	var capture := str(pitch.get("session_id", ""))
	var onset := int(pitch.get("onset_id", 0))
	var origin := float(pitch.get("onset_host_seconds", 0.0))
	if prior.session != capture or int(prior.epoch) != int(pitch.get("discontinuities", 0)) \
			or absf(origin - float(prior.origin)) > .020: return false
	var gate: Dictionary = pitch.get("noise_gate", {})
	if not gate.get("gate_open", false) or gate.get("calibrating", false): return false
	var group := _next_wait_group()
	if group.size() < 2: return false
	var upper_due := int(group[0].due_usec)
	var spacing := upper_due - bass_due
	if spacing < 25000 or spacing > 80000: return false
	var preceding: Array[Dictionary] = []
	for note in target_notes:
		var due := int(note.due_usec)
		if due >= upper_due: break
		if due > bass_due: return false
		if due == bass_due: preceding.append(note)
	if preceding.size() != 1 or preceding[0].status != "hit": return false
	var bass := _plain_public_notes(preceding)
	if bass.size() != 1 or int(prior.midis[0]) != bass[0]: return false
	var upper := _plain_public_notes(group)
	var upper_origin := WaitVoicingRescue.rolled_attack(pitch, bass[0], upper, float(spacing) / 1e6)
	if upper_origin <= 0: return false
	var upper_packet := pitch.duplicate()
	upper_packet["onset_host_seconds"] = upper_origin
	if not _accept_fast_group(group, upper_packet, upper, "rolled_voice", false): return false
	_complete_wait_onset(capture, onset)
	return true


func _try_wait_voicing_rescue(pitch: Dictionary) -> bool:
	if not wait_mode or probe == null or not probe.clock_ready: return false
	if _try_wait_rolled_continuation(pitch): return true
	if not waiting_for_input: return false
	var group := _next_wait_group()
	var wanted := _plain_public_notes(group, true)
	if wanted.size() == 1 and _try_wait_rolled_attack(group, pitch): return true
	if wanted.size() < 2: return false
	var origin := float(pitch.get("onset_host_seconds", 0))
	var sample := float(pitch.get("sample_host_seconds", 0))
	var floor_host := _fast_floor_host(group)
	if origin < floor_host: return false
	var session := str(pitch.get("session_id", ""))
	var witnesses := _public_dyad_route.nearby(session, int(pitch.get("discontinuities", 0)), origin, sample, .045, floor_host)
	var heard := WaitVoicingRescue.observed(pitch, wanted, witnesses)
	var path := "wait_voicing_rescue"
	if heard.is_empty() and WaitVoicingRescue.refined_voicing(pitch, wanted):
		heard = wanted
		path = "wait_voicing_refinement"
	if heard.is_empty() or not _accept_fast_group(group, pitch, heard, path, true): return false
	for edge in witnesses:
		if heard.has(int(edge.midi)): _public_dyad_route.claim_single(edge)
	return true
