class_name GuitarFeelLab
extends Node
## Silent beat-based chart and input judgement; audio playback is intentionally absent.
signal changed
signal judged(event: Dictionary)
signal chord_judged(event: Dictionary)
signal chord_voice_omitted(note: Dictionary)
signal completed
signal loop_round_completed(result: Dictionary)
const Section = preload("res://scripts/practice_section.gd")
const Score = preload("res://scripts/performance_score.gd")
const TechniqueBonus = preload("res://scripts/technique_bonus.gd")
const SlidePitchTracker = preload("res://scripts/slide_pitch_tracker.gd")
const LegatoSourceObservations = preload("res://scripts/legato_source_observations.gd")
const BendPitchTracker = preload("res://scripts/bend_pitch_tracker.gd")
const ChordVoicing = preload("res://scripts/chord_voicing_match.gd")
const AttackNoiseEvidence = preload("res://scripts/attack_noise_evidence.gd")
const SinglePointAttack = preload("res://scripts/single_point_attack.gd")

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
# alphaTab BrushType.ArpeggioUp / ArpeggioDown.
const ARPEGGIO_BRUSH_TYPES := [3, 4]
# Scope of the extra-voice check, plus its live packet delivery budget.
const ROLL_RIVAL_TRAIL_SECONDS := 0.075
const ROLL_RIVAL_OBSERVER_USEC := 175000
const SLOW_ROLL_SPAN_USEC := 100000
const SLOW_ROLL_RIVAL_TRAIL_SECONDS := 0.150
const VERIFIED_UPPER_PARTIAL_GAP_DB := 12.0
const OPEN_SLIDE_IN_REACH := 1.5
const OPEN_SLIDE_IN_ORIGIN_LIMIT := 6.0
const OPEN_SLIDE_IN_MOTION := 0.70
const OPEN_SLIDE_IN_LIMIT_USEC := 190000
const PUBLIC_EDGE_DETECTORS := ["public_single", "public_attack", "companion_attack", "voice_attack"]
const WAIT_REWIND_TOTALS := ["correct", "wrong", "missed", "skipped", "early", "late", "combo", "best_combo",
	"_score_correct", "_score_wrong", "_score_missed", "_score_skipped",
	"_score_exact", "_judgment_multiplier_sum", "_held_seconds", "_held_beats", "_wait_total_usec",
	"_timed_hit_count", "_hit_timing_sum_ms", "mapped_hit_count", "_mapped_timing_sum_ms", "last_mapped_timing_ms"]
# In overlapping same-pitch windows, the nearest midpoint may move to 60% of
# the interval, with the extension capped at Good. At least the last 40%
# protects the next attack after a genuine miss; sparse intervals keep midpoint.
const LATE_PRIORITY_INTERVAL_FRACTION := 0.6

var _pitch_sources := LegatoSourceObservations.new()
var _bound_reason := ""
var _bound_unknown: Dictionary = {}

const WaitVoicingRescue = preload("res://scripts/wait_voicing_rescue.gd")
const FastAttack = preload("res://scripts/fast_attack_route.gd")
const PublicDyadRoute = preload("res://scripts/public_dyad_route.gd")
const PublicPitchMotion = preload("res://scripts/public_pitch_motion.gd")
var public_dyad_enabled := false
var public_single_enabled := false
var fast_routes_enabled := true
var _fast_edge: Dictionary = {}
var _fast_latest_pitch: Dictionary = {}
var _public_pitch_motion := PublicPitchMotion.new()
var _public_pitch_motion_enabled := bool(ProjectSettings.get_setting("audio/recognition/public_pitch_motion", false))
var _packet_rival: Dictionary = {}
var _retained_packet_rival_enabled := true
var _single_gate_point: Dictionary = {}
var _single_point_attack := SinglePointAttack.new()
var _pending_single_rise: Dictionary = {}
var _joint_dyad: Dictionary = {}
var _two_voice_fit: Dictionary = {}
var _harmonic_attack: Dictionary = {}
var _public_dyad_wanted := false
var _roll_rival_observer_until_usec := 0
var _roll_rival_observer_context := ""
var polyphonic_witness_enabled := bool(ProjectSettings.get_setting("audio/recognition/polyphonic_witness", true))
var joint_pitch_sets_enabled := bool(ProjectSettings.get_setting("audio/recognition/joint_pitch_sets", true))
var _companion_chord_revision_enabled := bool(ProjectSettings.get_setting("audio/recognition/companion_chord_revision", true))
var _small_group_witness_enabled := bool(ProjectSettings.get_setting("audio/recognition/small_group_witness", true))
var _voice_attack_witness_enabled := bool(ProjectSettings.get_setting("audio/recognition/voice_attack_witness", false))
var _has_polyphonic_witness_targets := false
var _written_wait_arpeggios := {}
var _companion_requested := false
# The native engine can deliver revisions for older plucks after a newer pluck
# has scored. Keep awarded attacks across near-future chart groups.
var _wait_awarded_attacks: Array[Dictionary] = []
var _group_queries_enabled := bool(ProjectSettings.get_setting("audio/recognition/score_informed_group", true))
var _group_queries := preload("res://scripts/small_group_queries.gd").new()
var _aligned_dyad_enabled := bool(ProjectSettings.get_setting("audio/recognition/aligned_dyad", true))
var _dyad_rises: Array[Dictionary] = []
var _dyad_closed_gate: Dictionary = {}
var _public_dyad_route := PublicDyadRoute.new()
var probe: GuitarAudioProbe
var source := 0
var capture_active := false
var calibrating := false
var follow_active := false
var paused := false
var awaiting_start_backing := false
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
# Recognition keeps per-voice observations. Player totals use judgment buckets.
var _score_chord_members := {}
var _score_correct := 0
var _score_wrong := 0
var _score_missed := 0
var _score_skipped := 0
var _combo_events := PackedByteArray()
var _attack_spacing_beats := PackedFloat64Array()
var _attack_spacing_indices := PackedInt32Array()
var _bar_starts: Array[float] = []
var _chord_plans: Dictionary = {}
var _has_alternate_midis := false
var _wait_evidence: Dictionary = {}
var _wait_omitted_attack: Dictionary = {}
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
var _chord_component_recovery_enabled := true
var _acoustic_recall_enabled := true
var _corroborated_chord_wave_enabled := bool(ProjectSettings.get_setting("audio/recognition/corroborated_chord_wave", true))
var _wait_exact_native_voicing_enabled := bool(ProjectSettings.get_setting("audio/recognition/wait_exact_native_voicing", false))
var _wait_companion_dyad_enabled := bool(ProjectSettings.get_setting("audio/recognition/wait_companion_dyad", false))
var _wait_low_legato_enabled := GuitarAudioProbe.wait_low_legato_enabled()
var _phase_legato_enabled := GuitarAudioProbe.phase_legato_enabled()
var _single_pick_recall_enabled := true
var _late_chord_voice_enabled := bool(ProjectSettings.get_setting("audio/recognition/late_chord_voice", true))
var _single_pitch_transition := preload("res://scripts/single_pitch_transition.gd").new()
var _single_pitch_transition_enabled := bool(ProjectSettings.get_setting("audio/recognition/single_pitch_transition", true))
var _wait_single_pitch_transition_enabled := bool(ProjectSettings.get_setting("audio/recognition/wait_single_pitch_transition", true))
var _single_point_attack_enabled := false
var _early_owned_chord_feedback_enabled := true
var _wait_early_public_witness_enabled := bool(ProjectSettings.get_setting("audio/recognition/wait_early_public_witness", true))
var _wait_recover_omitted_voice_enabled := bool(ProjectSettings.get_setting("audio/recognition/wait_recover_omitted_voice", true))
var _wait_early_chord_revision_enabled := bool(ProjectSettings.get_setting("audio/recognition/wait_early_chord_revision", true))
var _wait_roll_packet := {}
var _wait_ordered_plucks_enabled := bool(ProjectSettings.get_setting("audio/recognition/wait_ordered_plucks", false))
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
var _held_seconds := 0.0
var _last_chord_sustain_usec := 0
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
	if not wanted: _roll_rival_observer_until_usec = 0
	var companion := wanted and polyphonic_witness_enabled and fast_routes_enabled and (
		_has_polyphonic_witness_targets or _small_group_witness_enabled or _wait_companion_dyad_enabled)
	if wanted == _public_dyad_wanted and companion == _companion_requested: return
	_companion_requested = companion
	if probe != null and capture_active: probe.observe_public_onsets(wanted, companion)
	_wait_roll_packet = {}
	if wanted == _public_dyad_wanted: return
	_public_dyad_wanted = wanted
	_public_dyad_route.clear()
	_dyad_rises.clear()
	_dyad_closed_gate.clear()
	_fast_edge = {}
	_fast_latest_pitch = {}
	_public_pitch_motion.clear()
	_packet_rival.clear()
	_single_gate_point = {}
	_pending_single_rise = {}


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
		var attack_owner := _attack_group(group[0])
		if result.size() < 2 or group.any(func(note: Dictionary) -> bool: return _attack_group(note) != attack_owner): return []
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
	if _companion_chord_revision_enabled and not _wait_omitted_attack.is_empty() and probe != null:
		var origin := float(_wait_omitted_attack.evidence.onset_host_seconds)
		# Another 20 ms allows delivery of the last samples in the evidence window.
		if int(clock_usec.call()) <= probe.host_to_ticks_usec(origin) + 85000: return true
	if _public_dyad_wanted and _roll_rival_observer_until_usec > int(clock_usec.call()) \
			and _roll_rival_observer_context == _pitch_sources.context:
		return true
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
	_wait_roll_packet = {}
	_group_queries.stop(probe)
	_public_pitch_motion.clear()
	_wait_omitted_attack.clear()
	_two_voice_fit = {}
	_harmonic_attack = {}
	_joint_dyad = {}
	_pending_single_rise = {}
	_single_gate_point = {}
	if _single_point_attack_enabled: _single_point_attack.clear()
	if _point_revision > 0 and probe != null: probe.set_score_points([])
	_point_revision = 0
	_point_group = -1
	_point_session = ""
	_point_midis.clear()
	_point_position = Vector2i(-1, -1)
	_point_upper_string_expert = false
	_packet_rival.clear()
	_wait_awarded_attacks.clear()


# Use the actual chart position, including a frozen wait. In ordinary play an
# earlier missed note must not keep later targets from arming.
func _fast_group(tick: int, arming := false) -> Array[Dictionary]:
	if waiting_for_input: return _next_wait_group()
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
	if not result.is_empty() and not _notated_arpeggio_key(result[0]).is_empty():
		var written := chord_feedback_group(result[0])
		if not written.is_empty(): return written
	return result


func _update_score_points(now: int) -> void:
	if not score_points_enabled or practice_mode == "calibration" or not fast_routes_enabled or not capture_active or calibrating or paused or probe == null: return
	var session := probe.score_point_session()
	if session.is_empty(): return
	var group := _fast_group(now - _active_offset_usec, true)
	var group_id := int(group[0].id) if not group.is_empty() and int(group[0].due_usec) <= now - _active_offset_usec + 180000 else -1
	var midis: Array[int] = []
	var root := -1
	var position := Vector2i(-1, -1)
	if group_id >= 0:
		midis = _plain_public_notes(group, fast_routes_enabled, 95)
		# A score-conditioned fit can ask for only one voicing. Measure its
		# common strings and let open-set attack evidence choose each option.
		var plan: Dictionary = _chord_plans.get(group[0].beat, {})
		for written: int in plan.get("alternate_midis", {}): midis.erase(written)
		if not fast_routes_enabled and (midis.size() > 2 or (midis.size() == 2 and midis.min() < 67)): midis.clear()
		root = int(plan.get("root", -1))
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
	if _single_point_attack_enabled: _single_point_attack.clear()
	_point_group = group_id
	_point_session = session
	_point_revision = probe.set_score_points(midis, root, upper_string_expert) if not midis.is_empty() or not _point_midis.is_empty() else 0
	_point_midis = midis
	_point_position = position
	_point_upper_string_expert = upper_string_expert


func handle_score_points(lane: int, event: Dictionary) -> void:
	if awaiting_start_backing: return
	if lane != source or not follow_active or not capture_active or paused or calibrating or not fast_routes_enabled or not score_points_enabled: return
	if _point_midis.is_empty() or probe == null or not probe.clock_ready or _now() < count_in_until: return
	if str(event.get("session_id", "")) != _point_session or int(event.get("revision", 0)) != _point_revision: return
	if _pitch_sources.is_older_epoch(_point_session, int(event.get("discontinuities", 0))): return
	var origin := float(event.get("onset_host_seconds", 0.0))
	var sample := float(event.get("sample_host_seconds", 0.0))
	if not is_finite(origin) or not is_finite(sample) or origin <= 0 or sample < origin: return
	var origin_wall := probe.host_to_ticks_usec(origin)
	var group := _fast_group(_recognition_tick(origin_wall), true)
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
		if _single_point_attack_enabled and _plain_public_notes(group) == _point_midis:
			_single_point_attack.remember(event)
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
		var wanted := _point_midis
		var plan: Dictionary = _chord_plans.get(group[0].beat, {})
		if plan.has("alternate_midis"):
			var heard := _fingering_evidence(group, plan, observed, event, false)
			wanted = ChordVoicing.played_voicing(plan.midis, plan, heard)
		if observed.size() >= 2:
			var nearby := _public_dyad_route.nearby(_point_session, int(event.get("discontinuities", 0)),
				origin, sample, .045, _fast_floor_host(group))
			if _public_dyad_route.has_adjacent_rival(nearby, wanted): return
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
			if wave_path == "voicing_change" and native_id and _point_midis.size() >= 3 \
					and observed.size() == _point_midis.size() and _point_midis.all(observed.has) \
					and float(event.get("wave_score", 0.0)) >= .50 and not voicing_packet.is_empty() \
					and not voicing_packet.get("recognition_final", false) and not FastAttack.has_established_rival(voicing_packet, _point_midis, _public_dyad_route.has_rival_edge):
				_bridge_measured_attack(event, _point_group, int(group[0].due_usec))
			var strong_upper_fit: bool = wave_path == "voicing_change" and native_id and upper_pair \
				and observed.has(_point_midis[0]) and observed.has(_point_midis[1])
			var contradiction := FastAttack.has_strong_contradiction(voicing_packet, wanted, origin, false)
			if contradiction and strong_upper_fit and not voicing_packet.get("recognition_final", false):
				contradiction = FastAttack.has_established_rival(voicing_packet, _point_midis, _public_dyad_route.has_rival_edge, true)
			if not contradiction:
				_accept_fast_group(group, event, observed, wave_path, native_id)
		else:
			var native_id := int(event.get("onset_id", 0)) > 0
			if wave_path == "spectral_repick":
				if _point_midis.size() < 3 or int(event.get("onset_id", -1)) != 0: return
			elif not native_id or observed.is_empty(): return
			var witness := _matching_fast_packet(event) if native_id else _fast_latest_pitch
			if FastAttack.has_strong_contradiction(witness, wanted, origin) and not _corroborated_chord_wave(
					group, plan, wanted, observed, event, witness):
				return
			_accept_fast_group(group, event, observed, wave_path, native_id)
		return
	# The legacy direct point fit was validated for singles and high double stops.
	if _point_midis.size() > 2 or (_point_midis.size() == 2 and _point_midis.min() < 67): return
	var corroborating_edge: Dictionary = {}
	if _point_midis.size() == 1:
		corroborating_edge = _public_dyad_route.point_attack_edge(_point_midis[0], event)
		if corroborating_edge.is_empty(): return
	var earliest := maxi(_input_wall_floor, int(group[0].due_usec) + _wait_shift_usec - roundi(GOOD_MS * active_timing_scale * 1000))
	if probe.host_to_ticks_usec(origin) < earliest: return
	var before := correct
	_accept_fast_group(group, event, _point_midis, "score_points", false)
	if correct > before and not corroborating_edge.is_empty():
		_public_dyad_route.claim_single(corroborating_edge)


func handle_public_onset_voice(lane: int, event: Dictionary) -> void:
	if awaiting_start_backing: return
	if lane == source and capture_active and not paused and _public_dyad_wanted:
		if event.has("gate_open") and not event.gate_open: return
		if _try_aligned_dyad(event, false): return
		if _public_dyad_route.observe(event) and fast_routes_enabled:
			_fast_edge = event
			if not _try_single_rise(event) and not _try_harmonic_attack_agreement(_fast_latest_pitch, event):
				_try_open_group_edge(event, true)
			_reject_rolled_rival(_rolled_rival_group(float(event.get("estimated_host_seconds", 0.0))))


# A waveform-confirmed chord can precede the public onset of its final string.
func _try_recover_plain_chord_voice(group: Array[Dictionary], event: Dictionary, floor_host: float) -> bool:
	if not group[0].get("chord_feedback_resolved", false): return false
	var wanted := _plain_public_notes(group)
	if wanted.size() != group.size(): return false
	var origin := float(event.estimated_host_seconds)
	var sample := float(event.source_host_seconds)
	var midi := int(event.midi)
	var owner := ""
	for note in group:
		if note.status == "hit": continue
		if note.status != "pending" or int(note.midi) != midi or not note.has("omission_onset"): return false
		owner = str(note.omission_onset)
	var current := _fast_latest_pitch
	var session := str(event.session_id)
	var epoch := int(event.get("discontinuities", 0))
	var onset := int(current.get("onset_id", 0))
	if onset <= 0 or owner != "%s/%d" % [session, onset] or current.get("session_id", "") != session or int(current.get("discontinuities", 0)) != epoch: return false
	var gate: Dictionary = current.get("noise_gate", {})
	if not gate.get("gate_open", false) or gate.get("calibrating", false) or FastAttack.has_established_rival(current, wanted, _public_dyad_route.has_rival_edge): return false
	var available := float(event.get("decision_host_seconds", sample))
	for prior in _wait_awarded_attacks:
		if prior.key != owner or prior.detector != "acoustic_soft" or prior.session != session or int(prior.epoch) != epoch: continue
		if prior.midis.size() + 1 != group.size() or prior.midis.has(midi): return false
		if absf(origin - float(prior.origin)) > .030 or sample < float(prior.origin) or sample - float(prior.origin) > .100 or float(prior.origin) < floor_host: return false
		for lower: int in prior.midis:
			if midi - lower in [12, 19, 24, 28, 31, 34, 36]: return false
		var edges := _public_dyad_route.nearby(session, epoch, origin, sample, .001, floor_host)
		for edge in edges:
			if int(edge.midi) != midi or float(edge.support) < .80 or float(edge.available_host_seconds) > available: continue
			var packet := {"session_id": session, "discontinuities": epoch, "onset_id": onset, "onset_host_seconds": prior.origin,
				"sample_host_seconds": sample, "decision_host_seconds": available}
			var heard: Array[int] = []
			heard.assign(prior.midis)
			heard.append(midi)
			if _accept_fast_group(group, packet, heard, "chord_voice_recovery", true):
				_public_dyad_route.claim_single(edge)
				return true
	return false


func _try_aligned_dyad(event: Dictionary, companion: bool) -> bool:
	if not _aligned_dyad_enabled or not _small_group_witness_enabled or not polyphonic_witness_enabled or not _public_dyad_wanted or not fast_routes_enabled: return false
	if not follow_active or not capture_active or paused or calibrating or practice_mode == "calibration" or probe == null or not probe.clock_ready or _now() < count_in_until: return false
	var session := str(event.get("session_id", ""))
	var epoch := int(event.get("discontinuities", 0))
	if session.is_empty() or session != probe.score_point_session() or _pitch_sources.is_older_epoch(session, epoch) or not event.get("gate_open", false): return false
	var onset := float(event.get("estimated_host_seconds", 0.0))
	var observed := float(event.get("source_host_seconds", 0.0))
	var available := float(event.get("available_host_seconds", observed))
	var decision := float(event.get("decision_host_seconds", available))
	if not is_finite(decision) or decision < observed: return false
	if not is_finite(onset) or not is_finite(observed) or not is_finite(available) or onset <= 0 or observed < onset or available < observed: return false
	var gate_floor := 0.0
	if _dyad_closed_gate.get("session") == session and _dyad_closed_gate.get("epoch") == epoch:
		gate_floor = float(_dyad_closed_gate.at)
		if observed <= gate_floor: return false
	var strength := float(event.get("start_probability", 0.0)) if companion else 1.0 / (1.0 + exp(-float(event.get("onset_logit", -INF))))
	var presence := float(event.get("sounding_probability", 0.0)) if companion else 1.0 / (1.0 + exp(-float(event.get("presence_logit", -INF))))
	if not is_finite(strength) or not is_finite(presence) or strength > 1.0 or presence > 1.0 or strength < (.35 if companion else .62) or presence < .52: return false
	# SoundShed marks the analysis hop; JIT-MPE backdates its onset estimate.
	# Align only the candidate origins. Sample and delivery frontiers stay intact.
	var origin := minf(observed, onset + (-.025 if companion else .012))
	var wall := probe.host_to_ticks_usec(origin)
	if wall < _input_wall_floor or int(clock_usec.call()) - probe.host_to_ticks_usec(observed) > 100000: return false
	var midi := int(event.get("midi", -1))
	if midi < 35 or midi > 93: return false
	var entry := {"session": session, "epoch": epoch, "origin": origin, "midi": midi, "strength": strength,
		"at": observed, "available": available, "decision": decision, "used": false}
	while not _dyad_rises.is_empty() and (_dyad_rises.size() >= 64 or _dyad_rises[0].session != session or _dyad_rises[0].epoch != epoch or available - float(_dyad_rises[0].available) > .150):
		_dyad_rises.pop_front()
	_dyad_rises.append(entry)
	var group := _fast_group(wall - _active_offset_usec - _wait_shift_usec)
	if group.size() != 2 or group[0].get("chord_feedback_resolved", false): return false
	var wanted := _plain_public_notes(group)
	if wanted.size() != 2 or not wanted.has(midi) or _was_preceding_dyad_rise(entry, group[0]): return false
	if not _notated_arpeggio_key(group[0]).is_empty() and _staggered_feedback_group(chord_feedback_group(group[0])): return false
	var other: Dictionary = {}
	for rise in _dyad_rises:
		if rise.used or float(rise.at) <= gate_floor or probe.host_to_ticks_usec(float(rise.origin)) < _input_wall_floor: continue
		if not wanted.has(int(rise.midi)) or int(rise.midi) == midi or absf(float(rise.origin) - origin) > .036: continue
		if float(rise.available) > available or float(rise.decision) > decision or float(rise.at) > observed: continue
		if _was_preceding_dyad_rise(rise, group[0]): continue
		if other.is_empty() or absf(float(rise.origin) - origin) < absf(float(other.origin) - origin): other = rise
	if other.is_empty() or _has_rapid_dyad_repeat(group, wanted): return false
	var center := (origin + float(other.origin)) * .5
	if _fast_group(probe.host_to_ticks_usec(center) - _active_offset_usec - _wait_shift_usec) != group: return false
	var confidence := minf(float(other.strength), strength)
	for rise in _dyad_rises:
		if float(rise.at) <= gate_floor or probe.host_to_ticks_usec(float(rise.origin)) < _input_wall_floor: continue
		if float(rise.available) > available or float(rise.decision) > decision or float(rise.at) > observed: continue
		if wanted.has(int(rise.midi)) or absf(float(rise.origin) - center) > .019 or float(rise.strength) < maxf(.70, confidence - .05): continue
		if not rise.used and not (float(rise.origin) < center - .007 and _was_preceding_dyad_rise(rise, group[0])): return false
	var packet := event.duplicate()
	packet["onset_host_seconds"] = center
	packet["sample_host_seconds"] = observed
	packet["decision_host_seconds"] = maxf(available, decision)
	if not _accept_fast_group(group, packet, wanted, "aligned_dyad", false): return false
	entry.used = true
	other.used = true
	return true


# The same shapes have no pitch contrast across the midpoint. The original
# repeater keeps the per-detector attack identity for those notes.
func _has_rapid_dyad_repeat(group: Array[Dictionary], wanted: Array[int]) -> bool:
	var due := int(group[0].due_usec)
	var cursor := target_notes.find(group[0])
	if cursor < 0: return false
	for step in [-1, 1]:
		var pos: int = cursor - 1 if step == -1 else cursor + group.size()
		if pos < 0 or pos >= target_notes.size(): continue
		var adjacent_due := int(target_notes[pos].due_usec)
		if absi(adjacent_due - due) > 100000: continue
		var adjacent: Array[Dictionary] = []
		while pos >= 0 and pos < target_notes.size() and int(target_notes[pos].due_usec) == adjacent_due:
			adjacent.append(target_notes[pos])
			pos += step
		if adjacent.size() != 2: continue
		var pitches := _plain_public_notes(adjacent)
		if pitches.size() == 2 and pitches.has(wanted[0]) and pitches.has(wanted[1]): return true
	return false


# A delayed detector report of an already credited pitch can only belong
# to the new pair after it crosses the midpoint to the next expected pick.
func _was_preceding_dyad_rise(rise: Dictionary, note: Dictionary) -> bool:
	for prior in _wait_awarded_attacks:
		if prior.session != rise.session or prior.epoch != rise.epoch or not prior.midis.has(int(rise.midi)): continue
		var prior_due := int(prior.get("due_usec", -1))
		if prior_due < 0 or prior_due >= int(note.due_usec): continue
		var spacing := float(int(note.due_usec) - prior_due) / 1e6
		var advance := float(rise.origin) - float(prior.origin)
		if absf(advance) <= .036 and advance <= .5 * spacing: return true
	return false


func handle_group_query(lane: int, event: Dictionary) -> void:
	if lane == source and _group_queries_enabled and not awaiting_start_backing: _group_queries.receive(self, event)


func handle_joint_pitch_set(lane: int, event: Dictionary) -> void:
	if awaiting_start_backing: return
	if lane != source or not joint_pitch_sets_enabled or not polyphonic_witness_enabled or not fast_routes_enabled: return
	if not capture_active or not follow_active or paused or calibrating or practice_mode == "calibration" or _now() < count_in_until: return
	if probe == null or not probe.clock_ready or not event.get("gate_open", false): return
	var session := str(event.get("session_id", ""))
	var epoch := int(event.get("discontinuities", -1))
	var latest := _fast_latest_pitch
	if session != probe.score_point_session() or session != str(latest.get("session_id", "")) or epoch < 0 or epoch != int(latest.get("discontinuities", -1)): return
	var gate: Dictionary = latest.get("noise_gate", {})
	if not gate.get("gate_open", false) or gate.get("calibrating", false): return
	var origin := float(event.get("onset_host_seconds", 0))
	var sample := float(event.get("sample_host_seconds", 0))
	var pcm := float(event.get("pcm_available_host_seconds", -1))
	var decision := float(event.get("decision_host_seconds", -1))
	var now := float(clock_usec.call()) / 1e6 + probe.clock_offset_seconds
	if not (origin > 0 and origin < sample and sample <= pcm and pcm <= decision and decision <= now + .000001 and now - sample <= .090): return
	var native_sample := float(latest.get("sample_host_seconds", 0))
	var native_origin := float(latest.get("onset_host_seconds", 0))
	# Independent producers can deliver adjacent PCM frontiers in either order.
	# Only use native evidence already delivered for this attack, at its later clock.
	if absf(native_sample - sample) > .030 or native_sample > now + .000001 or native_origin > sample: return
	var tick := _recognition_tick(probe.host_to_ticks_usec(origin))
	var group := _fast_group(tick)
	if group.size() < 3 or group.size() > 6 or _staggered_feedback_group(group): return
	if not group.all(func(note: Dictionary) -> bool: return note.status == "pending") and _wait_omitted_attack.is_empty(): return
	if tick < int(group[0].due_usec) - 50000: return
	var played: Array[int] = []
	played.assign(event.get("onset_notes", []))
	var wanted := _plain_public_notes(group)
	if played.size() != group.size() or wanted.size() != played.size() or not wanted.all(played.has): return
	if absf(origin-native_origin) <= .030 and (FastAttack.has_established_rival(latest, wanted, _public_dyad_route.has_rival_edge)
			or FastAttack.has_strong_contradiction(latest, wanted, origin, false)): return
	var packet := event.duplicate()
	packet.sample_host_seconds = maxf(sample, native_sample)
	packet["recognition_measured"] = true
	packet["detector"] = "joint_pitch_set"
	var alias := _polyphonic_native_alias(latest, session, epoch, origin, int(group[0].id))
	if alias > 0: packet["native_onset_alias"] = alias
	_accept_fast_group(group, packet, played, "public_attack", false)


func handle_polyphonic_witness(lane: int, event: Dictionary) -> void:
	if awaiting_start_backing: return
	var voice_attack: bool = event.get("detector", "") == "voice_attack"
	if voice_attack and not _voice_attack_witness_enabled: return
	if lane == source and _wait_companion_dyad_enabled and not voice_attack: _observe_wait_dyad_companion(event)
	if not voice_attack and lane == source and _try_aligned_dyad(event, true): return
	if not polyphonic_witness_enabled or not _public_dyad_wanted or not fast_routes_enabled: return
	if lane != source or not follow_active or not capture_active or paused or calibrating or practice_mode == "calibration": return
	if probe == null or not probe.clock_ready or str(event.get("session_id", "")) != probe.score_point_session(): return
	if not event.get("gate_open", false) or _pitch_sources.is_older_epoch(str(event.session_id), int(event.get("discontinuities", 0))): return
	var origin := float(event.get("estimated_host_seconds", 0.0))
	if not is_finite(origin) or origin <= 0.0: return
	if _companion_chord_revision_enabled and not voice_attack and _try_companion_chord_revision(event): return
	var tick := probe.host_to_ticks_usec(origin) - _active_offset_usec - _wait_shift_usec
	var group := _fast_group(tick)
	var chord_group := _polyphonic_witness_group(group, _plain_public_notes(group, true), tick)
	if voice_attack and (chord_group < 0 or not _eligible_voice_attack(event, group, origin)): return
	var roll: Array[Dictionary] = []
	if chord_group < 0:
		roll = _rolled_rival_group(origin)
		if roll.is_empty(): return
		chord_group = int(roll[0].id)
	var start := float(event.get("start_probability", -1.0))
	var sounding := float(event.get("sounding_probability", -1.0))
	if not is_finite(start) or not is_finite(sounding) or start < 0.0 or start > 1.0 or sounding < 0.0 or sounding > 1.0: return
	var edge := event.duplicate()
	start = clampf(start, 0.000001, 0.999999)
	sounding = clampf(sounding, 0.000001, 0.999999)
	edge["onset_logit"] = log(start / (1.0 - start))
	edge["presence_logit"] = log(sounding / (1.0 - sounding))
	if not voice_attack and not _public_dyad_route.observe(edge, chord_group): return
	if not roll.is_empty():
		# Marked-roll companion edges only supply counterevidence here.
		_reject_rolled_rival(roll)
		return
	if group.size() == 1:
		if start < .70 or sounding < .65 or int(edge.midi) != _attack_midi(group[0]): return
		var alias := _polyphonic_native_alias(_fast_latest_pitch, str(event.session_id), int(event.get("discontinuities", 0)), origin, chord_group)
		if alias > 0: edge["native_onset_alias"] = alias
		_try_single_rise(edge, true)
	elif not _try_open_group_edge(edge):
		_try_native_witness_complement(_fast_latest_pitch, edge)


func _eligible_voice_attack(event: Dictionary, group: Array[Dictionary], origin: float) -> bool:
	var midi := int(event.get("midi", -1))
	if group.size() != 1 or group[0].status != "pending" or _plain_public_notes(group) != [midi]: return false
	var prior := _fast_latest_pitch
	if prior.get("session_id", "") != event.session_id or int(prior.get("discontinuities", -1)) != int(event.discontinuities): return false
	var gate: Dictionary = prior.get("noise_gate", {})
	var sample := float(event.get("source_host_seconds", 0))
	var available := float(event.get("available_host_seconds", 0))
	var age := available - float(prior.get("sample_host_seconds", 0))
	if not gate.get("gate_open", false) or gate.get("calibrating", false) or not is_finite(sample) \
			or not is_finite(age) or sample < origin or sample > available or age < 0.0 or age >= .034: return false
	if prior.get("recognition_measured", false) and absf(float(prior.get("onset_host_seconds", 0)) - origin) < .025:
		return _attacked_midis(prior) == [midi]
	return true


func _try_companion_chord_revision(event: Dictionary) -> bool:
	var pending := _wait_omitted_attack
	if pending.is_empty() or not _omitted_attack_is_current(pending): return false
	var onset_probability := float(event.get("start_probability", 0.0))
	var sounding_probability := float(event.get("sounding_probability", 0.0))
	if not (onset_probability >= .90 and onset_probability <= 1.0 and sounding_probability >= .65 and sounding_probability <= 1.0): return false
	var midi := int(event.get("midi", -1))
	if not pending.notes.any(func(note: Dictionary) -> bool:
		return note.status == "omitted" and target_notes.has(note) and _attack_midi(note) == midi): return false
	var owner: Dictionary = pending.evidence
	var session := str(event.session_id)
	var epoch := int(event.get("discontinuities", -1))
	if session != owner.capture_session or epoch != int(owner.epoch): return false
	var origin := float(owner.onset_host_seconds)
	var sample := float(event.get("source_host_seconds", 0.0))
	var delivered := float(event.get("decision_host_seconds", 0.0))
	if not (origin > 0.0 and origin <= sample and sample <= delivered and sample - origin <= .065): return false
	var wall := int(clock_usec.call())
	if wall - probe.host_to_ticks_usec(sample) > 35000 or probe.host_to_ticks_usec(delivered) > wall + 1: return false
	var pitch := _fast_latest_pitch
	if pitch.get("session_id", "") != session or int(pitch.get("discontinuities", -1)) != epoch: return false
	var gate: Dictionary = pitch.get("noise_gate", {})
	if not gate.get("gate_open", false) or gate.get("calibrating", false): return false
	var native_sample := float(pitch.get("sample_host_seconds", 0.0))
	if not is_finite(native_sample) or probe.host_to_ticks_usec(native_sample) > wall + 1: return false
	if float(pitch.get("onset_host_seconds", 0.0)) > origin + .020: return false
	var wanted: Array[int] = pending.wanted
	if FastAttack.has_established_rival(pitch, wanted, _public_dyad_route.has_rival_edge): return false
	# A neighbouring fret or shared harmonic needs an independent rise.
	if wanted.any(func(other: int) -> bool: return other != midi and (absi(other - midi) == 1 or midi - other in [12, 19, 24, 28, 31, 34, 36])):
		var evidence := {"onset_host_seconds": origin, "sample_host_seconds": sample, "available_host_seconds": delivered,
			"session_id": session, "discontinuities": epoch}
		var native_onset := int(pitch.get("onset_id", 0))
		var growing: bool = pitch.get("onset_candidates", []).any(func(voice: Dictionary) -> bool:
			return int(voice.midi) == midi and int(voice.get("onset_id", 0)) == native_onset \
				and voice.get("fundamental_growth", false) and voice.get("actual_partial_support", false) \
				and float(voice.get("first_observed_host_seconds", 0.0)) >= origin - .010 \
				and float(voice.get("last_observed_host_seconds", 0.0)) <= native_sample)
		if not growing and not _public_dyad_route.has_rival_edge(evidence, midi): return false
	var heard: Array[int] = [midi]
	for prior in _wait_awarded_attacks:
		if prior.key != owner.key or int(prior.epoch) != epoch: continue
		for previous: int in prior.midis:
			if wanted.has(previous) and not heard.has(previous): heard.append(previous)
		break
	_confirm_omitted_voices(pending, owner, heard, {"sample_host_seconds": sample, "decision_host_seconds": delivered,
		"witness_detector": "soundshed"})
	return true


func _try_native_witness_complement(pitch: Dictionary, trigger: Dictionary = {}) -> bool:
	if not polyphonic_witness_enabled or not _public_dyad_wanted or probe == null or not probe.clock_ready or _now() < count_in_until: return false
	var session := str(pitch.get("session_id", ""))
	var epoch := int(pitch.get("discontinuities", 0))
	var onset := int(pitch.get("onset_id", 0))
	var origin := float(pitch.get("onset_host_seconds", 0.0))
	var sample := float(pitch.get("sample_host_seconds", 0.0))
	var gate: Dictionary = pitch.get("noise_gate", {})
	if onset <= 0 or origin <= 0.0 or sample < origin or sample - origin > .140 or not gate.get("gate_open", false) or gate.get("calibrating", false): return false
	if pitch.get("onset_method", "") not in ["energy_rise", "band_novelty"] or session != probe.score_point_session() or _pitch_sources.is_older_epoch(session, epoch): return false
	var frontier := sample
	var available := maxf(sample, float(pitch.get("decision_host_seconds", sample)))
	if not trigger.is_empty():
		if trigger.session_id != session or int(trigger.discontinuities) != epoch: return false
		frontier = maxf(sample, float(trigger.source_host_seconds))
		available = maxf(available, float(trigger.get("decision_host_seconds", frontier)))
	if frontier - origin > .140 or clock_usec.call() - probe.host_to_ticks_usec(frontier) > 100000: return false
	var tick := probe.host_to_ticks_usec(origin) - _active_offset_usec - _wait_shift_usec
	var group := _fast_group(tick)
	var wanted := _plain_public_notes(group)
	if wanted.size() < (2 if _small_group_witness_enabled else 3) or group.size() != wanted.size() or not group.any(func(note: Dictionary) -> bool: return note.status == "pending"): return false
	var chord_group := int(group[0].id)
	var floor_host := _fast_floor_host(group)
	var public := _public_dyad_route.nearby(session, epoch, origin, frontier, .045, floor_host)
	var strong_public: Array[int] = []
	for edge in public:
		if float(edge.support) >= .68 and float(edge.available_host_seconds) <= available:
			strong_public.append(int(edge.midi))
	var native: Array[int] = []
	var measured := PackedInt32Array()
	if pitch.get("recognition_measured", false):
		measured = PackedInt32Array(pitch.get("onset_notes", []))
		for midi: int in measured:
			if wanted.has(midi) and not native.has(midi): native.append(midi)
	var candidates: Array = pitch.get("onset_candidates", [])
	var strongest := -INF
	for voice: Dictionary in candidates:
		if int(voice.get("onset_id", 0)) == onset and wanted.has(int(voice.midi)) and voice.get("fundamental_growth", false):
			strongest = maxf(strongest, float(voice.get("peak_level_db", -INF)))
	for voice: Dictionary in candidates:
		var midi := int(voice.midi)
		if int(voice.get("onset_id", 0)) != onset or not wanted.has(midi) or native.has(midi): continue
		if not voice.get("fundamental_growth", false) or not voice.get("actual_partial_support", false): continue
		if int(voice.get("growth_hops", 0)) < 2 or int(voice.get("harmonic_support", 0)) < 2: continue
		if float(voice.get("last_observed_host_seconds", 0.0)) < sample - .025: continue
		if float(voice.get("peak_level_db", -INF)) < strongest - 15 and not strong_public.has(midi): continue
		native.append(midi)
	if native.is_empty(): return false
	for midi in strong_public:
		if wanted.has(midi) and not native.has(midi): native.append(midi)
	var edges := _public_dyad_route.scoped_chord_witnesses(session, epoch, chord_group, origin, frontier, available, floor_host)
	var heard := native.duplicate()
	var matched: Array[Dictionary] = []
	var overlap := false
	for edge in edges:
		var midi := int(edge.midi)
		if not wanted.has(midi):
			if wanted.size() == 2: return false
			# All three sources can agree on an extra attack outside the score.
			if strong_public.has(midi) and (measured.has(midi) or wanted.any(func(target: int) -> bool: return absi(target - midi) == 1)):
				return false
			continue
		matched.append(edge)
		overlap = overlap or native.has(midi)
		if not heard.has(midi): heard.append(midi)
	if not overlap or heard.size() != wanted.size(): return false
	var packet := pitch.duplicate()
	packet["sample_host_seconds"] = frontier
	packet["decision_host_seconds"] = available
	if not _accept_fast_group(group, packet, heard, "witness_native_chord", true): return false
	for edge in matched: _public_dyad_route.claim_single(edge)
	return true


func _polyphonic_witness_group(group: Array[Dictionary], wanted: Array[int], tick: int) -> int:
	if not polyphonic_witness_enabled or wanted.is_empty() or _now() < count_in_until: return -1
	if wanted.size() < 3:
		if not _small_group_witness_enabled or _plain_public_notes(group) != wanted: return -1
		if not _notated_arpeggio_key(group[0]).is_empty() and _staggered_feedback_group(chord_feedback_group(group[0])): return -1
	# The companion reports a detected rise, without the native pluck identity.
	# At the early edge of the hit window the regular routes resolve ownership.
	var earliest := int(group[0].due_usec) - roundi(PERFECT_MS * active_timing_scale * 1000)
	return int(group[0].id) if tick >= earliest else -1


# When the pitch model hears a strum on two separate strings, its own gate
# snapshot and source clock suffice, including when native pitch stays unchanged.
func _try_open_group_edge(edge: Dictionary, public_rise := false) -> bool:
	if not edge.get("gate_open", false) or not follow_active or calibrating or practice_mode == "calibration" or probe == null or not probe.clock_ready or _now() < count_in_until: return false
	var session := str(edge.session_id)
	var epoch := int(edge.get("discontinuities", 0))
	if session != probe.score_point_session() or _pitch_sources.is_older_epoch(session, epoch): return false
	var origin := float(edge.estimated_host_seconds)
	var frontier := float(edge.source_host_seconds)
	if clock_usec.call() - probe.host_to_ticks_usec(frontier) > 100000: return false
	var tick := probe.host_to_ticks_usec(origin) - _active_offset_usec - _wait_shift_usec
	var group := _fast_group(tick)
	if group.size() < 2: return false
	var plan: Dictionary = _chord_plans.get(group[0].beat, {})
	var wanted := _plain_public_notes(group, true)
	if not ChordVoicing.played_voicing(wanted, plan, [int(edge.midi)]).has(int(edge.midi)): return false
	var chord_group := _polyphonic_witness_group(group, wanted, tick)
	var floor_host := _fast_floor_host(group)
	if chord_group >= 0 and wanted.size() == 2:
		# A delayed report of one already credited string must not stay free
		# to complete a later dyad when only its other string is played.
		var companion := edge.has("start_probability")
		var source_name := "companion_attack" if companion else "public_attack"
		var reported := {"session_id": session, "discontinuities": epoch, "onset_host_seconds": origin, "recognition_path": source_name}
		var midi := int(edge.midi)
		var prior := _other_detector_attack(reported, [midi])
		var prior_detector := str(prior.get("detector", ""))
		if (prior_detector == "voice_attack" or prior_detector == ("public_attack" if companion else "companion_attack")) and prior.midis.has(midi):
			_public_dyad_route.claim_report(edge, chord_group if companion else -1)
			return false
	var cluster := _public_dyad_route.clustered(edge, wanted, plan, floor_host, chord_group)
	if cluster.is_empty():
		return public_rise and _late_chord_voice_enabled and group.size() >= 3 and _try_recover_plain_chord_voice(group, edge, floor_host)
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
	if chord_group >= 0 and cluster.witnesses.any(func(witness: Dictionary) -> bool: return witness.chord_group == chord_group):
		if wanted.size() == 2: packet["companion_attack"] = true
		var native_onset := _polyphonic_native_alias(recent, session, epoch, origin, chord_group)
		if native_onset > 0: packet["native_onset_alias"] = native_onset
	if not _accept_fast_group(group, packet, cluster.midis, "public_attack", false): return false
	for witness: Dictionary in cluster.witnesses: _public_dyad_route.claim_single(witness)
	_fast_edge = {}
	return true


func _polyphonic_native_alias(pitch: Dictionary, session: String, epoch: int, origin: float, chord_group: int) -> int:
	if str(pitch.get("session_id", "")) != session or int(pitch.get("discontinuities", -1)) != epoch: return 0
	if pitch.get("onset_method", "") not in ["energy_rise", "band_novelty"]: return 0
	var native_origin := float(pitch.get("onset_host_seconds", 0.0))
	if not is_finite(native_origin) or native_origin <= 0.0 or origin < native_origin or origin - native_origin > 0.090: return 0
	var native_group := _fast_group(probe.host_to_ticks_usec(native_origin) - _active_offset_usec - _wait_shift_usec)
	# Retain the earlier physical pluck ID for deduplication only. A native
	# revision for this same pick must not score the following repeated chord.
	return int(pitch.get("onset_id", 0)) if not native_group.is_empty() and int(native_group[0].id) == chord_group else 0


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
	if correct > 0 or skipped > 0 or not _wait_completed_onsets.is_empty(): return false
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
func _try_single_rise(edge: Dictionary, companion := false) -> bool:
	if edge.is_empty() or not follow_active or calibrating or practice_mode == "calibration" or probe == null or not probe.clock_ready or _now() < count_in_until: return false
	if edge.session_id != probe.score_point_session() or _pitch_sources.is_older_epoch(str(edge.session_id), int(edge.get("discontinuities", 0))): return false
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
	if not companion: _pending_single_rise = edge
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
			and not FastAttack.has_established_rival(prior, wanted, _public_dyad_route.has_rival_edge) and not prior.get("recognition_final", false)
		var growing_target: bool = edge.get("gate_open", false) and not adjacent \
			and float(edge.get("presence_logit", 0.0)) >= .5 and FastAttack.corroborates_single_edge(prior, wanted, _public_dyad_route.has_rival_edge)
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
	if companion: packet["companion_attack"] = true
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
	if recent.get("onset_method", "") != "damped_recovery" or FastAttack.has_established_rival(recent, observed, _public_dyad_route.has_rival_edge): return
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
	if sample - origin > .115: return false
	var group := _fast_group(probe.host_to_ticks_usec(origin) - _wait_shift_usec - _active_offset_usec)
	if group.is_empty() or int(group[0].id) != _point_group: return false
	var plan: Dictionary = _chord_plans.get(group[0].beat, {})
	var wanted := _point_midis
	if plan.has("alternate_midis"):
		wanted = ChordVoicing.played_voicing(plan.midis, plan, _attacked_midis(pitch))
	var rival := FastAttack.has_established_rival(pitch, wanted, _public_dyad_route.has_rival_edge)
	# The common strings may already have a verified attack while recognition
	# of the elective string arrives in a later revision of that same pick.
	if fit.has("common_attack") and pitch.get("recognition_measured", false):
		var heard_before: Array[int] = fit.common_attack
		var attacked := _attacked_midis(pitch)
		# A late generic tracker can label the octave of a verified string.
		# Only accept that reading when the independent model resolves the
		# entire played voicing and neither independent source hears the extra.
		if rival:
			var model: Array[int] = []
			model.assign(pitch.get("causal_model", {}).get("present_midis", []))
			var independent: Array[int] = []
			independent.assign(pitch.get("causal_model", {}).get("refinement", {}).get("independent_acoustic_midis", []))
			var extras := attacked.filter(func(m: int) -> bool: return not wanted.has(m))
			if not wanted.all(model.has) or not model.all(wanted.has) or extras.is_empty() or not extras.all(func(m: int) -> bool:
				return heard_before.has(m - 12) and not independent.has(m) and not _public_dyad_route.has_rival_edge(pitch, m)): return false
		for voice: Dictionary in pitch.get("onset_candidates", []):
			var midi := int(voice.midi)
			if int(voice.get("onset_id", 0)) != onset or not voice.get("fundamental_growth", false): continue
			var first := float(voice.get("first_observed_host_seconds", INF))
			if first < origin or first > float(fit.sample_host_seconds) or not attacked.has(midi): continue
			if heard_before.has(midi) or not group.any(func(n: Dictionary) -> bool: return n.has("alternate_midis") and _attack_midi(n, [midi]) == midi): continue
			var heard_now := heard_before.duplicate()
			heard_now.append(midi)
			var revised := fit.duplicate()
			revised["sample_host_seconds"] = sample
			revised["decision_host_seconds"] = decision
			if _accept_fast_group(group, revised, heard_now, "harmonic_attack", true): return true
	# A later onset row must not spend a weak fit from the preceding window
	# before the harmonic model has had a chance to refine its voices.
	if rival or (sample - float(fit.sample_host_seconds) > .010 and float(fit.get("wave_score", 0.0)) < .60): return false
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
	if onset <= int(_wait_completed_onsets.get(session, 0)): return false
	var wall := probe.host_to_ticks_usec(origin)
	var group := _fast_group(wall - _active_offset_usec - _wait_shift_usec)
	if group.size() < 2 or group.size() > 6: return false
	var plan: Dictionary = _chord_plans.get(group[0].beat, {})
	var wanted := _plain_public_notes(group, true)
	if plan.has("alternate_midis"): wanted = ChordVoicing.played_voicing(wanted, plan, _attacked_midis(pitch))
	if wanted.is_empty() or origin < _fast_floor_host(group): return false
	var corroborate_dyad := _acoustic_recall_enabled and group.size() == 2 and wanted == _plain_public_notes(group)
	var check_packet_rival := _retained_packet_rival_enabled and not plan.is_empty()
	var rival := false
	if check_packet_rival or corroborate_dyad:
		rival = _remember_packet_rival(pitch, wanted)
	if FastAttack.has_strong_contradiction(pitch, wanted, origin, false): return false
	var witnesses := _public_dyad_route.nearby(session, epoch, origin, sample, 0.040, _fast_floor_host(group))
	var observed := FastAttack.packet_voices(pitch, wanted, plan, witnesses)
	if not observed.is_empty():
		if check_packet_rival and rival and wanted.any(func(midi: int) -> bool: return not observed.has(midi) and absi(midi - int(pitch.midi)) == 1): return false
		if _accept_fast_group(group, pitch, observed, "packet_roles", true):
			for edge in witnesses: _public_dyad_route.claim_single(edge)
			return true
	if not corroborate_dyad or rival: return false
	var key := "%s/%d" % [session, onset]
	if _wait_error_keys.has(key): return false
	var native := _attacked_midis(pitch)
	var missing := FastAttack.corroborated_dyad_voice(pitch, wanted, native)
	if missing < 0: return false
	native.append(missing)
	return _accept_fast_group(group, pitch, native, "corroborated_dyad", true)


func _remember_packet_rival(pitch: Dictionary, wanted: Array[int]) -> bool:
	# A growing rival can fall out of the bounded candidate list while its
	# current independently measured pitch is still active. Keep it briefly
	# for this one attack; continuous notes alone never establish the claim.
	var session := str(pitch.get("session_id", ""))
	var epoch := int(pitch.get("discontinuities", 0))
	var onset := int(pitch.get("onset_id", 0))
	if session.is_empty() or onset <= 0 or pitch.get("attack_revision_only", false): return false
	if _packet_rival.get("session") != session or _packet_rival.get("epoch") != epoch or _packet_rival.get("onset") != onset:
		_packet_rival.clear()
	var midi := int(pitch.get("midi", -1))
	if midi < 0 or not pitch.get("pitch_stable", false) or absf(float(pitch.get("cents", INF))) > 35.0: return false
	if wanted.any(func(target: int) -> bool: return target % 12 == midi % 12): return false
	var sample := float(pitch.get("sample_host_seconds", 0.0))
	var origin := float(pitch.get("onset_host_seconds", 0.0))
	for voice: Dictionary in pitch.get("onset_candidates", []):
		if int(voice.midi) != midi or int(voice.get("onset_id", 0)) != onset: continue
		var first := float(voice.get("first_observed_host_seconds", 0.0))
		var last := float(voice.get("last_observed_host_seconds", 0.0))
		if voice.get("actual_partial_support", false) and voice.get("fundamental_growth", false) \
				and int(voice.get("growth_hops", 0)) >= 4 and int(voice.get("harmonic_support", 0)) >= 3 \
				and float(voice.get("support_ms", 0.0)) >= 25.0 and first >= origin and last >= first and last <= sample + .000001:
			_packet_rival = {"session": session, "epoch": epoch, "onset": onset, "midi": midi, "sample": sample}
	if _packet_rival.get("midi", -1) != midi: return false
	var age := sample - float(_packet_rival.sample)
	if age < 0.0 or age > .030: return false
	var rival_db := -INF
	var target_db := -INF
	for voice: Dictionary in pitch.get("notes", []):
		if not voice.get("stable", false): continue
		var db := float(voice.get("level_db", -INF))
		if int(voice.midi) == midi: rival_db = db
		elif wanted.has(int(voice.midi)): target_db = maxf(target_db, db)
	return is_finite(target_db) and is_finite(rival_db) and rival_db >= target_db + 4.0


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
		var maximum_age := 1.350 if independently_complete else .650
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
	if _wait_shift_usec > 0:
		# A recognition wait can move the visual chart behind a player who
		# keeps the beat. Anchor the next stroke to the preceding measured
		# attack, with at most 100 ms of relief and the same live input floor.
		var max_spacing := 2000000 if use_extended_anchor and _wait_shift_usec > 0 else 250000
		var capture := probe.score_point_session()
		for i in range(_wait_awarded_attacks.size() - 1, -1, -1):
			var prior := _wait_awarded_attacks[i]
			var spacing := due - int(prior.due_usec)
			if spacing <= 0 or spacing > max_spacing or prior.session != capture or int(prior.epoch) != _pitch_sources.epoch: continue
			var previous := float(prior.origin)
			var continuation_floor := previous + maxf(.030, float(spacing - mini(early_usec, 70000)) / 1e6)
			floor_host = minf(floor_host, maxf(floor_host - .100, continuation_floor))
			break
	return maxf(floor_host, float(_input_wall_floor) / 1e6 + probe.clock_offset_seconds)


func _public_dyad_has_confirmed_extra(evidence: Dictionary, wanted: Array[int], observed: Array[int]) -> bool:
	var extras := observed.filter(func(midi: int) -> bool: return not wanted.has(midi))
	if extras.is_empty(): return false
	var recent := _fast_latest_pitch
	if recent.get("session_id", "") != evidence.capture_session or int(recent.get("discontinuities", -1)) != int(evidence.epoch): return false
	if not recent.get("recognition_measured", false) or recent.get("attack_revision_only", false): return false
	var origin := float(recent.get("onset_host_seconds", 0.0))
	if not is_finite(origin) or origin <= 0.0 or absf(origin - float(evidence.onset_host_seconds)) > .075: return false
	var now_host := float(clock_usec.call()) * .000001 + probe.clock_offset_seconds
	if not (float(recent.get("sample_host_seconds", INF)) <= now_host + .000001 \
			and float(recent.get("decision_host_seconds", INF)) <= now_host + .000001): return false
	var confirmed := PackedInt32Array(recent.get("onset_notes", []))
	var confirmed_extras := extras.filter(confirmed.has)
	return not confirmed_extras.is_empty() and not AttackNoiseEvidence.tolerates(recent, wanted, confirmed_extras)


func _fast_evidence(packet: Dictionary, path: String, native_id: bool) -> Dictionary:
	var origin := float(packet.get("onset_host_seconds", 0.0))
	var capture := str(packet.get("session_id", ""))
	var epoch := int(packet.get("discontinuities", 0))
	var session := capture if native_id else "%s/%s/%d" % [capture, path, epoch]
	var onset := int(packet.get("onset_id", 0)) if native_id else roundi(origin * 1e6)
	var evidence := {"session_id": session, "capture_session": capture, "epoch": epoch, "detector": path,
		"onset_host_seconds": origin, "onset_id": onset, "key": "%s/%d" % [session, onset]}
	if path == "public_attack" and packet.get("companion_attack", false): evidence.detector = "companion_attack"
	if path == "public_attack" and packet.get("detector") in ["voice_attack", "joint_pitch_set"]: evidence.detector = packet.detector
	if path in ["single_point_attack", "public_attack"] and packet.has("native_onset_alias"):
		evidence["native_onset_alias"] = int(packet.native_onset_alias)
	if _wait_low_legato_enabled and packet.has("low_legato_epoch"):
		evidence["low_legato_epoch"] = packet.low_legato_epoch
	return evidence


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


# An isolated early public estimate can precede the physical attack. Do
# not advance the waiting score and misassign the later real attack.
func _wait_public_witness(evidence: Dictionary, packet: Dictionary, due: int, midi: int) -> bool:
	if not packet.has("source_host_seconds") or _wait_awarded_attacks.is_empty(): return true
	var preceding := _wait_awarded_attacks[-1]
	var spacing := due - int(preceding.due_usec)
	if spacing <= 0 or spacing > 2000000 or preceding.session != evidence.capture_session or int(preceding.epoch) != int(evidence.epoch): return true
	var score_host := (due + _wait_shift_usec + _active_offset_usec) * .000001 + probe.clock_offset_seconds
	var expected_host := minf(score_host, float(preceding.origin) + spacing * .000001)
	var early := GOOD_MS * active_timing_scale * .001
	var origin := float(evidence.onset_host_seconds)
	if origin >= expected_host - .75 * early or float(packet.source_host_seconds) >= expected_host - .25 * early: return true
	var recent := _fast_latest_pitch
	var session := str(evidence.capture_session)
	var onset := int(recent.get("onset_id", 0))
	var native_origin := float(recent.get("onset_host_seconds", 0.0))
	var gate: Dictionary = recent.get("noise_gate", {})
	if recent.get("session_id", "") != session or int(recent.get("discontinuities", 0)) != int(evidence.epoch) \
			or not gate.get("gate_open", false) or gate.get("calibrating", false) or not recent.get("recognition_measured", false) \
			or onset <= int(_wait_completed_onsets.get(session, 0)) or onset < int(_wait_rejected_before_onsets.get(session, 0)) \
			or _wait_error_keys.has("%s/%d" % [session, onset]) or probe.host_to_ticks_usec(native_origin) < _input_wall_floor \
			or absf(native_origin - origin) > .035: return false
	var attacked := _attacked_midis(recent)
	var expected: Array[int] = [midi]
	return attacked.has(midi) and _allows_chord_extras(recent, attacked, expected, expected)


# Validate a score-conditioned shape against independently resolved pitches before an early group award.
func _corroborated_chord_wave(group: Array[Dictionary], plan: Dictionary, wanted: Array[int], observed: Array[int],
		event: Dictionary, witness: Dictionary) -> bool:
	if not _corroborated_chord_wave_enabled or int(plan.get("root", -1)) < 0 or observed.size() < 3: return false
	var epoch := int(event.get("discontinuities", 0))
	var origin := float(event.onset_host_seconds)
	var sample := float(event.sample_host_seconds)
	var source := float(witness.get("sample_host_seconds", 0.0))
	if witness.get("session_id", "") != _point_session or int(witness.get("discontinuities", -1)) != epoch \
			or absf(float(witness.get("onset_host_seconds", 0.0)) - origin) > .075 \
			or source < origin or source > sample + .000001: return false
	if not ChordVoicing.covers_attack(plan, wanted, observed) or FastAttack.has_established_rival(
			witness, wanted, _public_dyad_route.has_rival_edge, true): return false
	# Every fitted note needs a contemporaneous open-set reading. This prevents
	# the written voicing from supplying a missing third or seventh.
	var measured: Array[int] = []
	if witness.get("recognition_measured", false): measured.assign(witness.get("onset_notes", []))
	var bass := int(plan.bass)
	var bass_attacked := measured.has(bass)
	for voice: Dictionary in witness.get("notes", []):
		var at := float(voice.get("observed_host_seconds", 0.0))
		if voice.get("stable", false) and at >= origin and at <= sample: measured.append(int(voice.midi))
	if not observed.all(measured.has): return false
	if not bass_attacked and not PackedInt32Array(witness.get("causal_model", {}).get("present_midis", [])).has(bass): return false
	var classes := {}
	for midi in observed: classes[midi % 12] = true
	if classes.size() < 3 or wanted.any(func(midi: int) -> bool: return not classes.has(midi % 12)): return false
	var available := float(event.get("decision_host_seconds", sample))
	var floor_host := _fast_floor_host(group)
	var edges := _public_dyad_route.nearby(_point_session, epoch, origin, sample, .055, floor_host)
	edges.append_array(_public_dyad_route.scoped_chord_witnesses(_point_session, epoch, _point_group, origin, sample, available, floor_host))
	return not edges.any(func(edge: Dictionary) -> bool:
		return float(edge.support) >= .60 and float(edge.available_host_seconds) <= available and not wanted.has(int(edge.midi)))


func _fingering_evidence(group: Array[Dictionary], plan: Dictionary, observed: Array[int], packet: Dictionary,
		claim := true) -> Array[int]:
	var matching := _matching_fast_packet(packet)
	var native: Array[int] = []
	if int(packet.get("onset_id", 0)) > 0 and matching.get("recognition_measured", false) \
			and float(matching.sample_host_seconds) <= float(packet.sample_host_seconds):
		native = _attacked_midis(matching)
	return _public_dyad_route.with_fingering_evidence(observed, plan, packet, _fast_floor_host(group), native, claim)


# A valid voicing earns one group grade. Retain the exact observed strings
# for acoustic attribution, revisions and hold tracking.
func _accept_fast_group(group: Array[Dictionary], packet: Dictionary, observed: Array[int], path: String, native_id: bool) -> bool:
	if not _wait_omitted_attack.is_empty() and _recover_omitted_fit(packet, observed, path, native_id): return true
	if group.is_empty() or observed.is_empty() or probe == null or not probe.clock_ready: return false
	var evidence := _fast_evidence(packet, path, native_id)
	var origin := float(evidence.onset_host_seconds)
	var due := int(group[0].due_usec)
	var sample := float(packet.get("sample_host_seconds", 0.0))
	if origin <= 0 or origin < _fast_floor_host(group) - 0.000001 or sample < origin: return false
	if path == "public_attack" and group.size() == 1:
		if _public_pitch_motion_enabled \
				and _public_pitch_motion.blocks_edge(evidence, packet, observed[0], _fast_latest_pitch, _attacked_midis): return false
		if _wait_early_public_witness_enabled and not _wait_public_witness(evidence, packet, due, observed[0]): return false
	# In the extra tempo window, the written waveform must grow at least as
	# strongly as the loudest competing pitch. Its ordinary window is unchanged.
	if path == "voicing_change" and float(packet.get("wave_score", 0.0)) < .50 \
			and origin < _fast_floor_host(group, false) - 0.000001: return false
	var wall := probe.host_to_ticks_usec(origin)
	var tick := _recognition_tick(wall)
	if absf(tick - due) > active_hit_window_ms * 1000: return false
	if int(evidence.onset_id) <= int(_wait_completed_onsets.get(evidence.session_id, 0)) or int(evidence.onset_id) < int(_wait_rejected_before_onsets.get(evidence.session_id, 0)): return false
	if _seen_onsets.has(evidence.key) and _seen_onsets[evidence.key] != int(group[0].id) and _onset_groups.get(evidence.key, "") != _attack_group(group[0]): return false
	var dedup := packet.duplicate()
	dedup["capture_session_id"] = evidence.capture_session
	dedup["recognition_path"] = evidence.detector
	if not _other_detector_attack(dedup, observed, due).is_empty(): return false
	var wanted := _plain_public_notes(group, true, 95)
	var plan: Dictionary = _chord_plans.get(group[0].beat, {}) if int(group.back().due_usec) == due else {}
	if plan.has("alternate_midis"):
		observed = _fingering_evidence(group, plan, observed, packet)
		var used := {}
		for note in group:
			if not note.get("pitch_required", true): continue
			var midi := _attack_midi(note, observed)
			if used.has(midi): return false
			used[midi] = true
	wanted = ChordVoicing.played_voicing(wanted, plan, observed)
	if path == "public_attack" and wanted.size() == 2 and group.size() == 2 \
			and _public_dyad_has_confirmed_extra(evidence, wanted, observed): return false
	if not ChordVoicing.covers_attack(plan, wanted, observed): return false
	# An early shell has not yet distinguished the two printed fingerings.
	# Let the measured attack resolve the slot, or the final packet omit it.
	if plan.has("alternate_midis") and not ChordVoicing.final_attack(packet):
		for note in group:
			if note.has("alternate_midis") and not observed.has(_attack_midi(note, observed)):
				if path == "harmonic_attack": _harmonic_attack["common_attack"] = observed.duplicate()
				return false
	# A rapid two-string slide attack still needs both starting pitches and
	# cannot discard a separately established third pitch.
	if wanted.size() == 2 and group.size() == 2 and group.all(_has_fixed_slide_attack):
		var recent := _fast_latest_pitch
		if str(recent.get("session_id", "")) == str(evidence.capture_session) and int(recent.get("discontinuities", 0)) == int(evidence.epoch) \
				and absf(float(recent.get("onset_host_seconds", 0.0)) - origin) <= .075:
			var fit: Dictionary = recent.get("causal_model", {}).get("refinement", {})
			if FastAttack.has_established_rival(recent, wanted, _public_dyad_route.has_rival_edge) or fit.get("independent_acoustic_midis", []).any(func(midi: Variant) -> bool:
				return not wanted.has(int(midi))): return false
	# Muted strings contribute rhythm to a mixed attack, never a target pitch.
	# Preserve the same actual-onset requirement when the pitched voices use
	# an independent score fit.
	if wanted.size() < group.size() and not _fast_mixed_attack(packet, path, native_id, int(wanted.min())): return false
	var confirmed: Array[Dictionary] = []
	var scored_plucks := {}
	if _wait_ordered_plucks_enabled and probe.polyphonic_stream_available and group.size() >= 3 and int(group.back().due_usec) - due >= SLOW_ROLL_SPAN_USEC \
			and not _notated_arpeggio_key(group[0]).is_empty():
		# A sustained chord fit may be a prefix of a longer roll. A genuinely
		# simultaneous full pick keeps its existing fast route.
		var native := packet if packet.has("onset_notes") else _matching_fast_packet(packet)
		var picked := _attacked_midis(native)
		if not native_id or not native.get("recognition_measured", false) or picked.size() != wanted.size() or not wanted.all(picked.has):
			if observed.size() != wanted.size() or not wanted.all(observed.has): return false
			scored_plucks = _ordered_public_plucks(group, evidence.capture_session, evidence.epoch, sample, wanted)
			if scored_plucks.is_empty(): return false
	for note in group:
		if note.status == "pending" and (not note.get("pitch_required", true) or observed.has(_attack_midi(note, observed))):
			confirmed.append(note)
	if confirmed.is_empty():
		if _early_owned_chord_feedback_enabled and native_id and path == "packet_roles" \
				and wanted.size() >= 3 and observed.size() == wanted.size() and observed.all(wanted.has):
			_feedback_for_owned_chord(group, packet, evidence.key, wanted)
		return false
	for note in confirmed: _wait_evidence[int(note.id)] = scored_plucks.get(int(note.id), evidence)
	_track_wait_onset(evidence.key, int(group[0].id))
	_onset_groups[evidence.key] = _attack_group(group[0])
	_advance_wait_to(due, group)
	evidence["wall_usec"] = wall
	evidence["due_usec"] = due
	if _phase_legato_enabled and not native_id: evidence["phase_sample_frontier"] = sample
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
			var previous_age := _repeated_voicing_reference_age(group, wanted, plan, evidence)
			evidence["repeated_shape"] = previous_age >= 0.0 and previous_age <= .650
	var timing := float(tick - due) / 1000.0
	var grade := grade_for(timing, active_timing_scale)
	var latency := maxf(0.0, (float(packet.get("decision_host_seconds", sample)) - origin) * 1000)
	for note in confirmed:
		_award_note(note, grade, timing, _now() if wait_mode else tick + _active_offset_usec, _attack_midi(note, observed))
		_record_hit_timing(timing, true, latency)
		var result := {"id": note.id, "grade": grade, "reason": "wait_correct" if wait_mode else "fast_correct",
			"recognition_path": path, "onset_id": evidence.onset_id, "session_id": evidence.session_id,
			"capture_session_id": evidence.capture_session, "onset_host_seconds": origin, "input_wall_usec": wall,
			"onset_notes": observed, "actual_midi": _attack_midi(note, observed) if note.get("pitch_required", true) else -1,
			"midi": note.midi, "fret": note.fret,
			"string": note.string, "due_usec": note.due_usec, "timing_ms": timing, "input_ms": latency}
		if packet.get("detector") in ["voice_attack", "joint_pitch_set"]: result["witness_detector"] = packet.detector
		if scored_plucks.has(int(note.id)):
			var pluck: Dictionary = scored_plucks[int(note.id)]
			result.merge({"recognition_path": "ordered_score_fit", "onset_id": pluck.onset_id, "session_id": pluck.session_id,
				"onset_host_seconds": pluck.onset_host_seconds, "input_wall_usec": pluck.wall_usec, "onset_notes": [pluck.heard_midi],
				"input_ms": maxf(0.0, (float(packet.get("decision_host_seconds", sample)) - float(pluck.onset_host_seconds)) * 1000)}, true)
			_complete_wait_onset(pluck.session_id, pluck.onset_id)
			_remember_awarded_attack(pluck, pluck.heard_midi)
		judged.emit(result)
	for midi in observed: _remember_awarded_attack(evidence, midi)
	var omitted: Array[Dictionary] = []
	for note in group:
		if note.status == "pending":
			_omit_chord_voice(note, evidence.onset_id, evidence.session_id)
			omitted.append(note)
	if _wait_recover_omitted_voice_enabled and not omitted.is_empty() \
			and _plain_public_notes(group) == wanted and wanted.size() == group.size():
		_wait_omitted_attack = {"evidence": evidence, "wanted": wanted, "notes": omitted, "correct": correct,
			"native": native_id, "grade": grade, "timing": timing,
			"wrong": wrong, "skipped": skipped, "chart_revision": chart_revision, "input_floor": _input_wall_floor,
			"sample_floor": _pitch_sources.context_floor_for_capture(evidence.capture_session, evidence.epoch)}
	var feedback_group := chord_feedback_group(confirmed[0])
	if not _staggered_feedback_group(feedback_group) or not _onset_chord_plans.get(evidence.key, {}).get("chord_feedback_wrong", false):
		_emit_chord_judgment(feedback_group, grade, timing)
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


func _feedback_for_owned_chord(group: Array[Dictionary], packet: Dictionary, key: String, wanted: Array[int]) -> void:
	# The ordinary judge already credited these voices from this same pick.
	# Keep the score and later component revisions on their usual path.
	if group[0].get("chord_feedback_resolved", false) or group != chord_feedback_group(group[0]): return
	if _plain_public_notes(group) != wanted or _onset_groups.get(key, "") != _attack_group(group[0]): return
	if packet.get("recognition_final", false) or not packet.get("recognition_measured", false): return
	if packet.get("attack_revision_only", false) or not wanted.all(_attacked_midis(packet).has): return
	if FastAttack.has_established_rival(packet, wanted, _public_dyad_route.has_rival_edge) or not _allows_chord_extras(packet, wanted, wanted, wanted): return
	if not group.all(func(note: Dictionary) -> bool: return note.get("chord_feedback_onset", "") == key): return
	group[0]["early_chord_onset"] = key
	_emit_chord_judgment(group, str(group[0].judgment), float(group[0].timing_ms), key)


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


func start_calibration(tempo := 60.0, start_reference: Callable = Callable(), wait_for_notes := false) -> void:
	var track := calibration_chart(tempo)
	# Waiting uses the transport metronome. Latency measurement keeps its
	# uninterrupted, sample-spaced reference on the raw clock.
	var reference := Callable() if wait_for_notes else start_reference
	if start_chart(track.notes, track.bpm, track.length_beats, false, false, [], track.beats_per_bar, 0.0, {},
			reference, {"wait_mode": wait_for_notes}):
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
	var continuous_shift_slides := bool(instrument.get("accept_continuous_shift_slides", false))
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
		if continuous_shift_slides and copy.get("slide_origin_id") != null and copy.get("techniques", []).has("shift_slide"):
			copy["_accept_continuous_shift_slide"] = true
		var previous_curve_beat := -1.0
		for point: Dictionary in copy.get("pitch_curve", []):
			var curve_beat := float(point.get("beat", -1))
			var curve_midi := float(point.get("midi", -1))
			if not is_finite(curve_beat) or not is_finite(curve_midi) or curve_beat < 0 or curve_beat < previous_curve_beat or curve_beat > duration + 0.0001 or curve_midi < 0 or curve_midi > 127: return {}
			previous_curve_beat = curve_beat
		prepared.append(copy)
		highest_fret = maxi(highest_fret, fret)
	prepared.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return float(a["beat"]) < float(b["beat"]))
	var simultaneous: Dictionary = {}
	var group_beat := -1.0
	var has_polyphonic_targets := false
	for note in prepared:
		if absf(float(note.beat) - group_beat) > 0.000001:
			group_beat = float(note.beat)
			simultaneous.clear()
		simultaneous[note.midi] = true
		if simultaneous.size() >= 3:
			has_polyphonic_targets = true
			break
	return {"notes": prepared, "tuning": prepared_tuning, "string_count": prepared_strings, "max_fret": highest_fret,
		"has_polyphonic_witness_targets": has_polyphonic_targets,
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
	_has_polyphonic_witness_targets = bool(plan.get("has_polyphonic_witness_targets", true))
	_has_alternate_midis = _chord_plans.values().any(func(chord: Dictionary) -> bool: return chord.has("alternate_midis"))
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
	_active_offset_usec = roundi(active_timing_offset_ms * 1000)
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
	_last_chord_sustain_usec = first_beat_usec
	_roll_rival_observer_until_usec = 0
	_wait_omitted_attack.clear()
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
	_score_correct = 0; _score_wrong = 0; _score_missed = 0; _score_skipped = 0
	_combo_events.clear()
	combo = 0; best_combo = 0
	_score_exact = 0.0
	_judgment_multiplier_sum = 0.0
	_held_beats = 0.0
	_held_seconds = 0.0
	var rebuild_budget := not reuse_techniques or _round_budget_dirty
	if rebuild_budget:
		_prepare_attack_spacing()
		for index in range(_chart.size()):
			_prepare_budget(_chart[index], index)
		_prepare_score_chords()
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
	note.erase("bucket_grade")
	note.erase("bucket_lead_id")
	note["attack_locked"] = false
	note["accepted"] = false
	note["sustain_closed"] = false


func pause_follow(at_usec := -1) -> bool:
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
	var now := _now()
	_paused_at_usec = mini(now, at_usec) if at_usec >= 0 else now
	_advance_sustain(_paused_at_usec)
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
		if (bool(note["sustain_closed"]) and not note.has("score_chord")) or not bool(note.get("pitch_required", true)): continue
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
	_last_chord_sustain_usec = resumed_at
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
	awaiting_start_backing = false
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


func _prepare_attack_spacing() -> void:
	_attack_spacing_beats.clear()
	_attack_spacing_indices.resize(_chart.size())
	var first_by_group := {}
	for index in _chart.size():
		var note := _chart[index]
		if _is_tie_extension(note):
			_attack_spacing_indices[index] = -1
			continue
		var group: Variant = note.get("attack_group")
		if first_by_group.has(group):
			_attack_spacing_indices[index] = first_by_group[group]
			continue
		# A written strum can spread its strings over several playback beats.
		# Its first string fixes the speed weight for the entire attack.
		var beat := float(note.beat)
		if _attack_spacing_beats.is_empty() or not is_equal_approx(beat, _attack_spacing_beats[-1]):
			_attack_spacing_beats.append(beat)
		var attack_index := _attack_spacing_beats.size() - 1
		_attack_spacing_indices[index] = attack_index
		if group != null and group != "": first_by_group[group] = attack_index


func _attack_weight(index: int) -> float:
	var attack_index := _attack_spacing_indices[index]
	if attack_index < 0 or _attack_spacing_beats.size() < 2: return 1.0
	var before := maxi(attack_index - 1, 0)
	var after := before + 1
	var interval := _local_beat_seconds(_attack_spacing_beats[after]) - _local_beat_seconds(_attack_spacing_beats[before])
	return Score.speed_weight(interval)


func _is_tie_extension(note: Dictionary) -> bool:
	if note.has("tie_continuation"): return bool(note["tie_continuation"])
	return note.get("techniques", []).has("tie") and not bool(note.get("attack_required", true))


func _refresh_score_budget() -> void:
	var maximum := 0.0
	_gradeable_count = 0
	_attack_target_count = 0
	score_good_reference = 0.0
	_sustain_budget_seconds = 0.0
	for note in _chart:
		var index := int(note.score_index)
		if int(note.get("score_chord", index)) != index: continue
		if not note.get("carry_in", false): _gradeable_count += 1
		if note.attack_scored: _attack_target_count += 1
		var duration := _chord_sustain_budget(_score_chord_members[index]) if note.has("score_chord") else float(note.required_seconds)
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


## A detached copy of the attempt's full chart, even when play has been sliced
## to a practice range. The writer may serialize it on a worker after play resumes.
func recording_chart_snapshot() -> Dictionary:
	return {"notes": (_song_notes if uses_practice_transport else _chart).duplicate(true),
		"tempo_map": _tempo_map.duplicate(true), "meter_map": meter_map.duplicate(true),
		"string_count": string_count, "tuning": tuning.duplicate(),
		"practice_start_beat": _song_start if uses_practice_transport else practice_start_beat,
		"bpm": bpm, "beats_per_bar": beats_per_bar,
		"length_beats": _song_end if uses_practice_transport else _loop_beats,
		"looping": _looping}


func recording_take_timing() -> Dictionary:
	var shift := _wait_shift_usec if uses_practice_transport else 0
	var timing := {"chart_start_usec": chart_start_usec + shift, "count_in_until": count_in_until + shift,
		"bpm": bpm, "timing_offset_ms": active_timing_offset_ms,
		"tempo_map": _tempo_map.duplicate(true), "timing_scale": active_timing_scale,
		"meter_map": meter_map.duplicate(true), "string_count": string_count,
		"tuning": tuning.duplicate(), "practice_start_beat": practice_start_beat,
		"hit_window_ms": active_hit_window_ms, "delivery_grace_ms": DELIVERY_GRACE_MS}
	if uses_practice_transport:
		timing.merge({"practice_transport": true, "wait_mode": wait_mode, "loop_enabled": loop_enabled,
			"loop_round": loop_round, "practice_end_beat": _loop_beats})
	return timing


func recording_result_snapshot() -> Dictionary:
	var result := summary.duplicate(true) if phase == "complete" else performance_result()
	result.merge({"combo": combo, "phase": phase, "beat": current_beat(), "scoring": scoring_snapshot()}, true)
	return result


## For an ordinary finite take or the open-ended chart's rolling schedule.
func recording_pending_targets(excluded_ids: Dictionary) -> Array[Dictionary]:
	var targets: Array[Dictionary] = []
	if uses_practice_transport: return targets
	var completed_ids: Dictionary = {}
	for scheduled in target_notes:
		if str(scheduled.get("status", "pending")) != "pending": completed_ids[int(scheduled["id"])] = true
	var scheduled_chart := target_notes if _looping else _chart
	var earliest := _now() - int((active_timing_offset_ms + active_hit_window_ms + DELIVERY_GRACE_MS) * 1000)
	for index in scheduled_chart.size():
		var original := scheduled_chart[index]
		# Finite targets are scheduled in chart order. Imported IDs can carry
		# a different order within a strum and are retained as source metadata.
		var id := int(original["id"]) if _looping else index
		if completed_ids.has(id) or excluded_ids.has(id): continue
		var due_usec := time_at_beat(float(original["beat"]))
		if due_usec < earliest: continue
		var note := original.duplicate(true)
		note["id"] = id
		note["due_usec"] = due_usec
		note["duration_usec"] = time_at_beat(float(note["beat"]) + float(note["duration_beats"])) - due_usec
		targets.append(note)
	return targets


func has_repeating_schedule() -> bool:
	return _looping


## The caller retains the last anchor per take. Reading an unchanged transport
## never walks the chart or copies the waiting group.
func recording_transport_anchor_after(previous: Dictionary) -> Dictionary:
	if not uses_practice_transport or (previous.get("chart_revision") == chart_revision
			and previous.get("waiting") == waiting_for_input and previous.get("wait_shift_usec") == _wait_shift_usec):
		return {}
	var wall_usec := int(clock_usec.call())
	var chart_usec := _now(wall_usec)
	var anchor := {"wall_usec": wall_usec, "chart_usec": chart_usec, "chart_beat": beat_at_time(chart_usec),
		"wait_shift_usec": _wait_shift_usec, "wait_mode": wait_mode, "loop_round": loop_round,
		"loop_enabled": loop_enabled, "waiting": waiting_for_input, "chart_revision": chart_revision}
	if waiting_for_input:
		anchor["wait_started_wall_usec"] = _wait_started_wall
		var group: Array[Dictionary] = []
		for note in waiting_targets():
			group.append({"id": note["id"], "beat": note["beat"], "midi": note["midi"], "string": note["string"]})
		anchor["waiting_targets"] = group
	return anchor


func recording_practice_judgment(event: Dictionary) -> Dictionary:
	var value := event.duplicate()
	var chart_due := int(event["due_usec"]) if event.has("due_usec") else _now()
	value.merge({"chart_due_usec": chart_due, "due_usec": chart_due + _wait_shift_usec,
		"loop_round": loop_round, "wait_mode": wait_mode}, true)
	return value


## A wait has no deadline for the attack. Keep its expected arrival as well as
## the WAV inspection anchor. Omissions and score conflicts use arrival time.
func recording_target_for_event(id: int, chart_due: int, event: Dictionary = {}) -> Dictionary:
	for scheduled in target_notes:
		if int(scheduled["id"]) != id: continue
		var note := scheduled.duplicate(true)
		var arrival := chart_due + _wait_shift_usec
		note.merge({"chart_due_usec": chart_due, "arrival_wall_usec": arrival, "due_usec": arrival,
			"wait_mode": wait_mode, "loop_round": loop_round}, true)
		if wait_mode and not event.is_empty() and event.get("reason") != "score_conflict":
			note["due_usec"] = int(event["input_wall_usec"]) if event.has("input_wall_usec") else int(clock_usec.call())
		return note
	return {}


func performance_result(reached_only := false) -> Dictionary:
	var result := {"score": score, "score_max": score_max, "best_combo": best_combo,
		"score_version": Score.SCORE_VERSION, "score_exact": _score_exact, "score_good_reference": score_good_reference,
		"technique_points": technique_points, "technique_completed": _technique_bonus.completed_count(),
		"technique_opportunities": _technique_bonus.opportunity_count(),
		"performance_percent": performance_percent,
		"hit_percent": Score.completion_percent(_score_correct, _gradeable_count),
		"sustain_percent": Score.completion_percent(_held_seconds, _sustain_budget_seconds),
		"attack_judgment_percent": Score.judgment_percent(_judgment_multiplier_sum, _attack_target_count),
		"held_seconds": _held_seconds, "required_seconds": _sustain_budget_seconds}

	var now := _now()
	var stop := clampf(beat_at_time(now), practice_start_beat, _loop_beats)
	result.merge({"wait_mode": wait_mode, "loop_enabled": loop_enabled, "loop_round": loop_round,
		"partial_song": practice_start_beat > _song_start + 0.0001 or _loop_beats < _song_end - 0.0001, "start_beat": practice_start_beat, "end_beat": _loop_beats,
		"position_beat": stop, "correct": _score_correct, "wrong": _score_wrong, "missed": _score_missed, "skipped": _score_skipped})
	if not reached_only and not wait_mode and not loop_enabled: return result
	# Pause/exit denominators only include musical opportunities reached this round.
	var due_targets := 0
	var groups := 0
	var required := 0.0
	var good := 0.0
	var maximum := 0.0
	var accepted_indices := {}
	for note in _chart:
		var beat := float(note["beat"])
		var index := int(note.score_index)
		if note.accepted: accepted_indices[index] = true
		if int(note.get("score_chord", index)) != index: continue
		var judged_early := note.has("bucket_grade") if note.has("score_chord") else bool(note.accepted)
		if (beat > stop or now < count_in_until) and not judged_early: continue
		if not bool(note.get("carry_in", false)): due_targets += 1
		if bool(note["attack_scored"]):
			groups += 1
			var weight := float(note["score_weight"])
			good += Score.onset_points("GOOD", weight)
			maximum += Score.onset_points("PERFECT", weight)
		if note.has("score_chord"):
			required += _chord_sustain_budget(_score_chord_members[index], stop)
		elif bool(note.get("pitch_required", true)):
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
	result["hit_percent"] = Score.completion_percent(_score_correct, due_targets)
	result["sustain_percent"] = Score.completion_percent(_held_seconds, required)
	result["required_seconds"] = required
	if wait_mode:
		var elapsed_wait := _wait_total_usec
		if waiting_for_input: elapsed_wait += maxi(0, int(clock_usec.call()) - _wait_started_wall)
		var normal := maxf(0, _round_normal_seconds - (_local_beat_seconds(_loop_beats) - _local_beat_seconds(stop)))
		var waited := float(elapsed_wait) / 1000000.0
		result.merge({"wait_seconds": waited, "normal_seconds": normal, "attack_groups": groups,
			"accuracy_percent": Score.completion_percent(_score_correct, _score_correct + _score_missed + _score_wrong)})
		if required <= 0: result["sustain_percent"] = -1.0
		result.merge(Score.fluency(waited, normal, _score_wrong, groups, _held_seconds, required))
	return result


func _elapsed_budget(note: Dictionary, position: float) -> float:
	var beat := float(note["beat"])
	var end := beat + float(note["duration_beats"])
	var remaining := maxf(0, _local_beat_seconds(end) - _local_beat_seconds(maxf(position, beat)))
	return clampf(float(note["required_seconds"]) - remaining, 0.0, float(note["required_seconds"]))


func _schedule(now: int) -> void:
	if _scheduled_all: return
	var limit := now + int((scroll_horizon_s + 4.0) * 1000000)
	var last_chord_index := -1
	while true:
		var source_note := _chart[_chart_index]
		var beat := _cycle * _loop_beats + float(source_note["beat"])
		var due := time_at_beat(beat)
		if due > limit and _chart_index > last_chord_index: break
		if int(source_note.get("score_chord", -1)) == _chart_index:
			last_chord_index = maxi(last_chord_index, int(_score_chord_members[_chart_index].back()))
		var note := source_note.duplicate()
		# Another cycle can schedule the same source after its previous grade.
		note.erase("bucket_grade")
		note.erase("bucket_lead_id")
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
			last_chord_index = -1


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
		var wanted := practice_mode != "calibration" and fast_routes_enabled and _public_dyad_near(now - _active_offset_usec)
		var query_wanted := _group_queries_enabled and _small_group_witness_enabled and polyphonic_witness_enabled and fast_routes_enabled and capture_active and practice_mode != "calibration"
		if query_wanted: wanted = _group_queries.schedule(self, now) or wanted
		elif _group_queries.revision > 0: _group_queries.stop(probe)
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
	var feedback_deadline := now - _active_offset_usec - int((active_hit_window_ms + DELIVERY_GRACE_MS) * 1000)
	if not wait_mode:
		for note in target_notes:
			if int(note.due_usec) >= feedback_deadline: break
			if note["status"] != "pending" or note.get("score_assist", false): continue
			if note.has("omission_onset"):
				_omit_chord_voice(note)
				dirty = true
				continue
			note["status"] = "miss"
			note["judgment"] = "MISS"
			missed += 1
			if not note.has("score_chord"): _post_score_grade("MISS")
			# A previous missed note must not obscure a newer hit's feedback.
			if now >= judgement_until_usec:
				last_grade = "MISS"
				last_judgement = "MISS · 漏弹"
				has_timing_result = false
				judgement_until_usec = now + 650000
			judged.emit({"id": note["id"], "grade": "MISS", "reason": "no_input",
				"string": note["string"], "due_usec": note["due_usec"], "midi": note["midi"], "fret": note["fret"]})
			dirty = true
		for note in target_notes:
			if int(note.due_usec) >= feedback_deadline: break
			_settle_chord_feedback(note)
	while not target_notes.is_empty() and target_notes[0]["status"] != "pending" and int(target_notes[0]["due_usec"]) + int(target_notes[0]["duration_usec"]) < now - 700000:
		var first := target_notes[0]
		# Keep the bucket owner until its last written member can settle.
		if int(first.get("score_chord", -1)) == int(first.score_index) and not first.get("chord_feedback_checked", false) and not first.get("chord_feedback_resolved", false): break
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
				if not note.has("score_chord"): _post_score_grade("MISS")
				judged.emit({"id": note["id"], "grade": "MISS", "reason": "loop_boundary",
					"string": note["string"], "due_usec": note["due_usec"], "midi": note["midi"], "fret": note["fret"]})
		for note in target_notes:
			_settle_chord_feedback(note)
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
	if awaiting_start_backing: return
	_handle_pitch(lane, pitch)
	if lane == source and _group_queries_enabled and _group_queries.revision > 0:
		_group_queries.after_pitch(self)


func _handle_pitch(lane: int, pitch: Dictionary) -> void:
	if lane != source or not capture_active or calibrating or paused or phase == "complete": return
	if int(clock_usec.call()) < _input_wall_floor: return
	var attack_revision_only := bool(pitch.get("attack_revision_only", false))
	# Continuous state has one monotonic sample frontier. Historical attack
	# revisions keep their independent onset identity and may arrive out of order.
	var current_sample := not attack_revision_only and _pitch_sources.observe(
		pitch, chart_revision, _input_wall_floor, _wait_shift_usec + _active_offset_usec, clock_usec, probe, _phase_legato_enabled)
	var low_legato_current := _wait_low_legato_enabled and follow_active and current_sample \
		and _pitch_sources.observe_low_legato_epoch(pitch.get("low_legato_epoch"))
	_sync_targets()
	if current_sample:
		if follow_active and (_slide_tracker.has_routes() or _bend_tracker.has_routes()): _observe_technique_pitch(pitch)
		_advance_sustain(_now())
	var gate: Dictionary = pitch.get("noise_gate", {})
	var gate_calibrating := bool(gate.get("calibrating", false))
	var gate_open := bool(gate.get("gate_open", false)) and not gate_calibrating
	if current_sample and _group_queries_enabled and _group_queries.revision > 0:
		_group_queries.observe(self, pitch, gate_open)
	if current_sample and fast_routes_enabled and follow_active:
		if _single_pitch_transition_enabled and _wait_single_pitch_transition_enabled and practice_mode != "calibration":
			_single_pitch_transition.observe(pitch, _input_wall_floor, gate_open)
		if _public_pitch_motion_enabled: _public_pitch_motion.observe(pitch, _fast_latest_pitch, gate_open)
		_fast_latest_pitch = pitch
		if gate_open and _roll_rival_observer_until_usec > int(clock_usec.call()) \
				and _roll_rival_observer_context == _pitch_sources.context:
			# The native corroboration can arrive after the last public edge.
			_reject_rolled_rival(_rolled_rival_group(float(pitch.get("onset_host_seconds", 0.0))))
	if not gate_open:
		if current_sample:
			_wait_omitted_attack.clear()
			if _single_point_attack_enabled: _single_point_attack.clear()
			_close_open_slide_in(not gate_calibrating)
			if not _pending_single_rise.is_empty() and float(_pending_single_rise.source_host_seconds) <= float(pitch.get("sample_host_seconds", 0.0)):
				_pending_single_rise = {}
			if not _fast_edge.is_empty() and float(_fast_edge.source_host_seconds) <= float(pitch.get("sample_host_seconds", 0.0)):
				_fast_edge = {}
				_public_dyad_route.clear()
			if _public_dyad_wanted and _aligned_dyad_enabled:
				_dyad_closed_gate["session"] = pitch.get("session_id", "")
				_dyad_closed_gate["epoch"] = int(pitch.get("discontinuities", 0))
				_dyad_closed_gate["at"] = float(pitch.get("sample_host_seconds", 0.0))
			if gate_calibrating:
				_wait_evidence.clear()
			else:
				# Silence ends sustain. A finalized pluck in a written roll still belongs to this attempt.
				var capture := str(pitch.get("session_id", ""))
				var epoch := int(pitch.get("discontinuities", 0))
				for id: int in _wait_evidence.keys():
					var evidence: Dictionary = _wait_evidence[id]
					if not evidence.get("arpeggio_final", false) or not _wait_evidence_in_capture(evidence, capture, epoch):
						_wait_evidence.erase(id)
			_early_bridge_group_id = -1
			sounding_midi = -1; sounding_midis.clear(); sounding_pitches.clear(); sounding_until_usec = 0
			_harmonic_until_usec = 0; _harmonic_until_wall = 0
		return
	if _has_alternate_midis and follow_active and (current_sample or attack_revision_only) and probe != null and probe.clock_ready \
			and pitch.get("recognition_measured", false) and int(pitch.get("onset_id", 0)) > 0:
		var group := _fast_group(int(_input_coordinates(pitch).tick))
		if not group.is_empty():
			var chord: Dictionary = _chord_plans.get(group[0].beat, {})
			if chord.has("alternate_midis"):
				var heard := _attacked_midis(pitch)
				var joined := _public_dyad_route.with_fingering_evidence(heard, chord, pitch, _fast_floor_host(group))
				if joined.size() > heard.size():
					pitch = pitch.duplicate()
					pitch["onset_notes"] = joined
	if low_legato_current and pitch.has("low_legato_observations") and probe != null and probe.clock_ready:
		var host_offset := roundi(probe.clock_offset_seconds * 1e6)
		_pitch_sources.observe_low_legato(pitch.get("low_legato_observations"),
			_input_wall_floor + host_offset, int(clock_usec.call()) + host_offset)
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
	if current_sample and follow_active and not _wait_omitted_attack.is_empty():
		_recover_wait_omitted_voice(pitch)
	if follow_active and _has_open_slide_ins and (current_sample or (attack_revision_only and not _open_slide_in.is_empty() \
			and _open_slide_in.key == "%s/%d" % [pitch.get("session_id", ""), int(pitch.get("onset_id", 0))])):
		if _follow_open_slide_in(pitch, current_sample): return
	if follow_active and practice_mode != "calibration" and not _written_wait_arpeggios.is_empty():
		var written_group := _pending_evidence_group(pitch)
		if written_group.size() >= 3 and _staggered_feedback_group(written_group) and not _notated_arpeggio_key(written_group[0]).is_empty():
			# Reserve ordered edge ownership for the individual plucks of the written roll.
			_handle_wait_pitch(pitch)
			return
	if follow_active and fast_routes_enabled and practice_mode != "calibration" and current_sample:
		if _try_single_rise(_pending_single_rise) or _try_joint_dyad(pitch) or _try_fast_packet(pitch) or _try_repeated_voicing(pitch) \
				or _try_harmonic_attack_agreement(pitch) or _try_wait_voicing_rescue(pitch) or _try_native_witness_complement(pitch): return
		if _single_point_attack_enabled and _point_midis.size() == 1 and _try_single_point_attack(pitch): return
		if _single_pitch_transition_enabled and _try_single_pitch_transition(pitch): return
		if probe != null and probe.clock_ready and _native_single_fret_conflict(pitch): return
	if follow_active and practice_mode != "calibration":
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
		if (pitch_matches or (not note.has("_upward_bend_base") and attacked_midis.has(_attack_midi(note, attacked_midis)))) and note["status"] != "hit" and distance < matching_distance:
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
	if attacked_midis.has(_attack_midi(target, attacked_midis)):
		midi = _attack_midi(target, attacked_midis)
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
		if not target.has("score_chord"): _post_score_grade("WRONG")
		last_grade = "WRONG"
		last_judgement = "WRONG"
	elif last_grade == "MISS" or target["status"] != "pending":
		last_grade = "MISS"
		last_judgement = ("过早 · " if last_timing_ms < 0 else "过晚 · ") + timing_text(last_timing_ms)
	else:
		_award_note(target, last_grade, last_timing_ms, raw_input_tick, midi)
		target["chord_feedback_onset"] = key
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
	if last_grade == "WRONG":
		_emit_chord_judgment(chord_feedback_group(target), last_grade, last_timing_ms)
	_refresh_target()
	changed.emit()


func _try_single_pitch_transition(pitch: Dictionary) -> bool:
	if not _wait_single_pitch_transition_enabled or probe == null or not probe.clock_ready or _now() < count_in_until: return false
	for value: Variant in _single_pitch_transition.candidates():
		var midi := int(value)
		var origin := _single_pitch_transition.origin(pitch, midi)
		if origin <= 0.0: continue
		if pitch.get("recognition_measured", false) and absf(float(pitch.get("onset_host_seconds", 0.0)) - origin) < .025:
			var attacked := _attacked_midis(pitch)
			if not attacked.is_empty() and attacked != [midi]:
				_single_pitch_transition.consume(midi)
				continue
		var tick := probe.host_to_ticks_usec(origin) - _active_offset_usec - _wait_shift_usec
		var group := _fast_group(tick)
		if group.size() != 1 or group[0].status != "pending" or _plain_public_notes(group) != [midi]: continue
		var sample := float(pitch.sample_host_seconds)
		var due := int(group[0].due_usec)
		var observed_tick := probe.host_to_ticks_usec(sample) - _active_offset_usec - _wait_shift_usec
		# If native already owns this pick it must agree with the pitch edge.
		var native_origin := float(pitch.get("onset_host_seconds", 0.0))
		if native_origin > 0.0 and origin - native_origin <= .075 and not _attacked_midis(pitch).is_empty() and not _attacked_midis(pitch).has(midi): continue
		# A sounding pitch can belong to an earlier pluck. Let percussive routes
		# handle early or late attacks unless this pitch has demonstrably rearmed.
		if tick < due - 28000 or tick > due + 58000 or observed_tick < due:
			# A proven reattack of the immediately preceding pitch retains the ordinary hit window.
			if _wait_awarded_attacks.is_empty(): continue
			var previous: Dictionary = _wait_awarded_attacks.back()
			if previous.session != pitch.session_id or int(previous.epoch) != int(pitch.get("discontinuities", 0)) or not previous.midis.has(midi): continue
			var index := target_notes.find(group[0])
			if index <= 0 or int(previous.get("due_usec", -1)) != int(target_notes[index - 1].due_usec): continue
		var event := {"session_id": pitch.session_id, "discontinuities": pitch.get("discontinuities", 0),
			"onset_host_seconds": origin, "sample_host_seconds": sample, "source_host_seconds": sample,
			"decision_host_seconds": pitch.get("decision_host_seconds", sample)}
		var path := "single_presence_attack"
		if _public_pitch_motion_enabled and _public_pitch_motion.blocks_edge(_fast_evidence(event, path, false), event, midi, pitch, _attacked_midis): continue
		var heard: Array[int] = [midi]
		if _accept_fast_group(group, event, heard, path, false):
			_complete_wait_onset(str(pitch.session_id), int(pitch.get("onset_id", 0)))
			_single_pitch_transition.consume(midi)
			return true
	return false


func _try_single_point_attack(pitch: Dictionary) -> bool:
	var event := _single_point_attack.observe(pitch, _point_midis[0])
	if event.is_empty() or int(event.revision) != _point_revision or probe == null or not probe.clock_ready: return false
	var origin := float(event.onset_host_seconds)
	var score_time := probe.host_to_ticks_usec(origin) - _active_offset_usec - _wait_shift_usec
	var group := _fast_group(score_time)
	if group.size() != 1 or int(group[0].id) != _point_group or _plain_public_notes(group) != _point_midis: return false
	if score_time < int(group[0].due_usec) - 55000: return false
	if _single_before_first_beat(group, origin, float(event.sample_host_seconds)): return false
	if not event.has("native_onset_alias"):
		var target := _point_midis[0]
		var present := PackedInt32Array(pitch.get("causal_model", {}).get("present_midis", []))
		var edges := _public_dyad_route.nearby(str(event.session_id), int(event.get("discontinuities", 0)),
			origin, float(event.sample_host_seconds), .035, _fast_floor_host(group))
		# A sustained target can grow in the sparse fit when another string is
		# picked. A new off-target edge with independent pitch support wins.
		var target_edge := edges.any(func(edge: Dictionary) -> bool: return int(edge.midi) == target)
		if not target_edge and edges.any(func(edge: Dictionary) -> bool:
				return float(edge.support) >= .55 and present.has(int(edge.midi))):
			_single_point_attack.reject(origin)
			return false
	if not _accept_fast_group(group, event, _point_midis, "single_point_attack", false): return false
	_single_point_attack.clear()
	return true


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


func _prepare_score_chords(split_before := -1) -> void:
	_score_chord_members.clear()
	_written_wait_arpeggios.clear()
	var window: Array[Dictionary] = []
	for note in _chart:
		note.erase("score_chord")
		var candidate := note.duplicate()
		candidate["due_usec"] = time_at_beat(float(note.beat))
		if int(note.score_index) == split_before:
			_index_score_chords(window)
			window.clear()
		if not window.is_empty() and candidate.due_usec != window.back().due_usec:
			var brush := _notated_arpeggio_key(candidate)
			if brush.is_empty() or not _adjacent_arpeggio_members(window.back(), candidate, brush):
				_index_score_chords(window)
				window.clear()
		window.append(candidate)
	_index_score_chords(window)


func _index_score_chords(window: Array[Dictionary]) -> void:
	for member in window:
		if _chart[int(member.score_index)].has("score_chord"): continue
		var group := _feedback_group_in(member, window)
		if group.is_empty(): continue
		var lead := int(group[0].score_index)
		if group.size() >= 3 and _staggered_feedback_group(group): _written_wait_arpeggios[lead] = true
		var indices: Array[int] = []
		for note in group:
			indices.append(int(note.score_index))
			_chart[int(note.score_index)]["score_chord"] = lead
		_score_chord_members[lead] = indices


func chord_feedback_group(member: Dictionary) -> Array[Dictionary]:
	var group: Array[Dictionary] = []
	if not member.has("score_chord"): return group
	var indices: Array = _score_chord_members[member.score_chord]
	var first_id := int(member.id) - int(member.score_index)
	var at := 0
	for note in target_notes:
		var expected := first_id + int(indices[at])
		if int(note.id) < expected: continue
		if int(note.id) > expected: break
		group.append(note)
		at += 1
		if at == indices.size(): return group
	group.clear()
	return group


func _feedback_group_in(member: Dictionary, notes: Array[Dictionary]) -> Array[Dictionary]:
	var group: Array[Dictionary] = []
	if not _manual_feedback_attack(member): return group
	var arpeggio := _notated_arpeggio_key(member)
	if not arpeggio.is_empty():
		group = _arpeggio_feedback_group(member, arpeggio, notes)
		if _staggered_feedback_group(group): return group
		group.clear()
	var due := int(member.due_usec)
	var attack_group := _attack_group(member)
	for note in notes:
		if int(note.due_usec) > due: break
		if int(note.due_usec) == due and _manual_feedback_attack(note) and _attack_group(note) == attack_group:
			group.append(note)
	if group.size() < 2: group.clear()
	return group


func _notated_arpeggio_key(note: Dictionary) -> String:
	var source_group: Variant = note.get("attack_group")
	if source_group is String and int(note.get("brush_type", 0)) in ARPEGGIO_BRUSH_TYPES: return source_group
	return ""


func _arpeggio_feedback_group(member: Dictionary, arpeggio: String, notes: Array[Dictionary]) -> Array[Dictionary]:
	var group: Array[Dictionary] = []
	var first := notes.find(member)
	if first < 0: return group
	while first > 0 and _adjacent_arpeggio_members(notes[first - 1], notes[first], arpeggio):
		first -= 1
	for index in range(first, notes.size()):
		var note := notes[index]
		if index > first and not _adjacent_arpeggio_members(notes[index - 1], note, arpeggio): break
		if not group.is_empty() and note.due_usec != group[0].due_usec and not _distinct_arpeggio_attack(group, note):
			if group.has(member): break
			group.clear()
		group.append(note)
	return group


func _adjacent_arpeggio_members(first: Dictionary, next: Dictionary, arpeggio: String) -> bool:
	return int(first.score_index) + 1 == int(next.score_index) \
		and _notated_arpeggio_key(first) == arpeggio and _notated_arpeggio_key(next) == arpeggio \
		and _manual_feedback_attack(first) and _manual_feedback_attack(next)


func _staggered_feedback_group(group: Array[Dictionary]) -> bool:
	return group.size() > 1 and group[0].due_usec != group.back().due_usec


func _manual_feedback_attack(note: Dictionary) -> bool:
	return not note.is_empty() and note.get("attack_required", true) and not note.get("score_assist", false) and not note.get("carry_in", false)


func _emit_chord_judgment(group: Array[Dictionary], grade: String, timing := 0.0, onset_key := "") -> void:
	if group.is_empty() or group[0].get("chord_feedback_resolved", false): return
	var staggered := _staggered_feedback_group(group)
	if grade not in ["WRONG", "MISS"] and staggered:
		var limiting_voice: Dictionary = {}
		var hit_count := 0
		var first_pick := 0
		var last_pick := 0
		for note in group:
			if note.status == "omitted": continue
			if note.status != "hit": return
			hit_count += 1
			var pick := int(note.due_usec) + roundi(float(note.get("timing_ms", 0.0)) * 1000)
			first_pick = pick if hit_count == 1 else mini(first_pick, pick)
			last_pick = maxi(last_pick, pick)
			if limiting_voice.is_empty() or absf(float(note.get("timing_ms", 0.0))) > absf(float(limiting_voice.get("timing_ms", 0.0))):
				limiting_voice = note
		if limiting_voice.is_empty(): return
		grade = str(limiting_voice.judgment)
		timing = float(limiting_voice.get("timing_ms", 0.0))
		if fast_routes_enabled and polyphonic_witness_enabled and _public_dyad_wanted \
				and hit_count == group.size() and hit_count >= 3 and not _pitch_sources.context.is_empty() \
				and not _notated_arpeggio_key(group[0]).is_empty() and _plain_public_notes(group, true).size() == hit_count:
			# The last note may leave no pending target to keep the observer armed.
			# Continue receiving evidence for this roll without delaying feedback.
			var prior_expiry := _roll_rival_observer_until_usec if _roll_rival_observer_context == _pitch_sources.context else 0
			var additional_trail := roundi((_rolled_rival_trail(group, last_pick - first_pick) - ROLL_RIVAL_TRAIL_SECONDS) * 1e6)
			_roll_rival_observer_until_usec = maxi(prior_expiry, last_pick + _active_offset_usec + ROLL_RIVAL_OBSERVER_USEC + additional_trail)
			_roll_rival_observer_context = _pitch_sources.context
			# Fast per-voice awards may finish the group after both rival reports.
			if probe != null and probe.clock_ready and _has_rolled_rival(group): grade = "WRONG"
	# A wrong attack may be followed by a valid retry. A settled chord's
	# optional strings can still receive evidence without another attack award.
	if grade == "WRONG":
		group[0]["chord_feedback_wrong"] = true
	elif staggered:
		for note in group: note["chord_feedback_resolved"] = true
	else:
		group[0]["chord_feedback_resolved"] = true
	_post_chord_grade(group[0], grade)
	chord_judged.emit({"due_usec": group[0].due_usec, "grade": grade, "timing_ms": timing, "onset_key": onset_key})


func _settle_chord_feedback(member: Dictionary) -> void:
	if member.get("chord_feedback_checked", false): return
	var group := chord_feedback_group(member)
	var staggered := _staggered_feedback_group(group)
	# The earlier strings expire individually. Settle the group only when
	# its final written attack has also closed.
	if staggered and not is_same(group.back(), member): return
	member["chord_feedback_checked"] = true
	if group.is_empty(): return
	for note in group: note["chord_feedback_checked"] = true
	var lead := group[0]
	if lead.get("chord_feedback_resolved", false): return
	if staggered:
		if not lead.get("chord_feedback_wrong", false):
			_emit_chord_judgment(group, "MISS" if group.any(func(note: Dictionary) -> bool: return note.status == "miss") else "PERFECT")
		return
	var candidate: Dictionary = lead.get("chord_feedback_candidate", {})
	if not candidate.is_empty() and group.all(func(note: Dictionary) -> bool: return note.status in ["hit", "omitted"]):
		_emit_chord_judgment(group, str(candidate.grade), float(candidate.timing_ms))
	elif not lead.get("chord_feedback_wrong", false):
		_emit_chord_judgment(group, "MISS")


func _attack_midi(note: Dictionary, observed: Array = []) -> int:
	var written := roundi(_attack_pitch(note))
	if not note.has("alternate_midis"): return written
	return ChordVoicing.played_midi(written, note.alternate_midis, observed)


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
	if waiting_for_input:
		var group := _next_wait_group(true)
		if group.size() != 1 or _now() < maxi(count_in_until, int(group[0].due_usec) - roundi(GOOD_MS * active_timing_scale * 1000)):
			return {}
		return group[0] if _can_follow_open_slide_in(group[0]) else {}
	var attack_owner: Dictionary = {}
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
			attack_owner = note
			closest = distance
	if attack_owner.is_empty() or not _can_follow_open_slide_in(attack_owner): return {}
	var owner_group := _attack_group(attack_owner)
	for note in target_notes:
		if not is_same(note, attack_owner) and _attack_group(note) == owner_group and not note.get("score_assist", false): return {}
	return attack_owner


func _close_open_slide_in(report_wrong: bool) -> void:
	if _open_slide_in.is_empty(): return
	var attempt := _open_slide_in
	_open_slide_in = {}
	_closed_open_slide_in = attempt.key
	if not report_wrong or attempt.context != _pitch_sources.context or attempt.note.status != "pending" or not target_notes.has(attempt.note): return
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
		if _open_slide_in.context != _pitch_sources.context:
			_close_open_slide_in(false)
		elif key != _open_slide_in.key or wall >= int(_open_slide_in.expires):
			_close_open_slide_in(true)
	if onset <= 0 or session.is_empty() or _closed_open_slide_in == key or _seen_onsets.has(key) \
			or onset <= int(_wait_completed_onsets.get(session, 0)) or onset < int(_wait_rejected_before_onsets.get(session, 0)):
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
		and observed <= _pitch_sources.sample_usec and _pitch_sources.sample_usec - observed <= 75000 \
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
		_open_slide_in = {"context": _pitch_sources.context, "note": target, "key": key, "expires": wall + OPEN_SLIDE_IN_LIMIT_USEC,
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
	if grade_for(float(int(coordinates.tick) - int(target.due_usec)) / 1000.0, active_timing_scale) == "MISS": return false
	_wait_evidence[int(target.id)] = {"onset_host_seconds": attack.get("onset_host_seconds", 0)}
	_consume_attack(key)
	_complete_wait_onset(session, onset)
	_register_component(target, attack, coordinates, "open_slide_in")
	_finish_wait([target])
	_wait_evidence.clear()
	_update_score_points(_now())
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
	return (note.has("alternate_midis") and _attack_midi(note, [midi]) == midi) or absf(_attack_pitch(note) - midi) <= 0.65 or _bend_above_base(note, actual if is_finite(actual) else float(midi))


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
	var expected := float(note.performed_midi) if note.has("performed_midi") else target_pitch_at(note, tick)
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
	var attack_owner: Dictionary = {}
	var distance := roundi(active_hit_window_ms * 1000) + 1
	# Use the nearest written group, so a harmonic's wide pitch tolerance
	# cannot steal a neighbouring ordinary note's new pluck.
	for index in range(target_notes.size()):
		var note := target_notes[index]
		if note.get("score_assist", false) or not note.get("attack_required", true) or note.get("carry_in", false) or tick > _late_ownership_end_usec(index): continue
		var candidate := absi(tick - int(note.due_usec))
		if candidate < distance:
			attack_owner = note
			distance = candidate
	if attack_owner.is_empty(): return false
	var harmonics: Array[Dictionary] = []
	for note in target_notes:
		if _pending_manual_attack(note) and _attack_group(note) == _attack_group(attack_owner) and _relaxed_harmonic(note): harmonics.append(note)
	if harmonics.is_empty(): return false
	_consume_attack(key)
	_onset_groups[key] = _attack_group(attack_owner)
	var evidence := _fast_evidence(pitch, "native", true)
	evidence["due_usec"] = attack_owner.due_usec
	_remember_awarded_attack(evidence, -1) # An audible pluck can have no measured pitch.
	for midi in _attacked_midis(pitch): _remember_awarded_attack(evidence, midi)
	for note in harmonics: _register_component(note, pitch, coordinates, "harmonic_sound")
	# Any ordinary voices in this same strum still need their measured pitch.
	_complete_chord(pitch, key)
	_refresh_target()
	changed.emit()
	return true


# Map a real pick to the musical clock. After a genuine hold outlasts the hit
# window the still-active target can be retried without charging time that the
# score spent stopped. Punctual and near-beat attacks keep their true deviation.
func _recognition_tick(wall: int) -> int:
	var tick := wall - _wait_shift_usec - _active_offset_usec
	if waiting_for_input and wall >= _wait_started_wall and tick > _wait_at_usec + roundi(active_hit_window_ms * 1000):
		return _wait_at_usec
	return tick


func _pending_evidence_group(pitch: Dictionary) -> Array[Dictionary]:
	# A stopped score owns its next slot. While both transports are moving,
	# use the pick clock for attacks and the observation clock for legato.
	var host := float(pitch.get("onset_host_seconds", 0.0))
	var wall := probe.host_to_ticks_usec(host) if probe != null and probe.clock_ready and host > 0 else int(clock_usec.call())
	var group := _fast_group(_recognition_tick(wall))
	var observed := float(pitch.get("sample_host_seconds", 0.0))
	if observed > host and probe != null and probe.clock_ready:
		var sounding := _fast_group(_recognition_tick(probe.host_to_ticks_usec(observed)), true)
		if not sounding.is_empty() and sounding.any(func(n: Dictionary) -> bool: return not n.get("attack_required", true)):
			group = sounding
	var pending := group.filter(func(n: Dictionary) -> bool: return n.status == "pending")
	if pending.is_empty() and wait_mode and (correct > 0 or skipped > 0):
		# Self-paced transport can arm the following beat immediately. Its
		# judge still needs a distinct pick; a revision keeps its old owner.
		return _next_wait_group()
	return pending


func _input_coordinates(pitch: Dictionary) -> Dictionary:
	var host := float(pitch.get("onset_available_host_seconds", 0))
	var mapped := probe != null and probe.clock_ready and host > 0
	var raw := probe.host_to_ticks_usec(host) if mapped else int(pitch.get("received_usec", int(clock_usec.call())))
	var song_tick := raw - _wait_shift_usec
	return {"wall": raw, "raw": song_tick, "tick": _recognition_tick(raw), "mapped": mapped}


func _record_hit_timing(timing_ms: float, mapped: bool, recognition_ms: float) -> void:
	_timed_hit_count += 1
	_hit_timing_sum_ms += timing_ms
	if mapped:
		mapped_hit_count += 1
		_mapped_timing_sum_ms += timing_ms
		last_mapped_timing_ms = timing_ms
	if recognition_ms >= 0: _hit_recognition.append(recognition_ms)


# A late revision of one chord changes its original position in the streak.
func _post_score_grade(grade: String, weight := 0.0, combo_index := -1) -> int:
	var positive := Score.grade_multiplier(grade) > 0.0
	if positive:
		_score_correct += 1
		if weight > 0.0:
			_judgment_multiplier_sum += Score.grade_multiplier(grade)
			_score_exact += Score.onset_points(grade, weight)
	elif grade == "MISS": _score_missed += 1
	elif grade == "WRONG": _score_wrong += 1
	if combo_index < 0:
		_combo_events.append(int(positive))
		combo = combo + 1 if positive else 0
		best_combo = maxi(best_combo, combo)
		return _combo_events.size() - 1
	_combo_events[combo_index] = int(positive)
	combo = 0
	best_combo = 0
	for hit in _combo_events:
		combo = combo + 1 if hit else 0
		best_combo = maxi(best_combo, combo)
	return combo_index


func _post_chord_grade(lead: Dictionary, grade: String, revision := false) -> void:
	var previous := str(lead.get("bucket_grade", ""))
	var weight := float(lead.score_weight)
	var combo_index := -1
	# Wait retries are distinct physical attempts. A revised judgment belongs
	# to its original attempt, including when a later target already scored.
	if not previous.is_empty() and (revision or not wait_mode):
		if grade == previous: return
		var multiplier := Score.grade_multiplier(previous)
		if multiplier > 0.0:
			_score_correct -= 1
			_judgment_multiplier_sum -= multiplier
			_score_exact -= Score.onset_points(previous, weight)
		elif previous == "MISS": _score_missed -= 1
		elif previous == "WRONG": _score_wrong -= 1
		combo_index = int(lead.bucket_combo_index)
	lead["bucket_combo_index"] = _post_score_grade(grade, weight, combo_index)
	lead["bucket_grade"] = grade
	var source := _chart[int(lead.score_index)]
	source["bucket_grade"] = grade
	source["bucket_lead_id"] = int(lead.id)
	source["attack_locked"] = true


func _credit_hit(target: Dictionary, grade: String) -> void:
	if wait_mode: _remember_wait_rewind_point(target)
	correct += 1
	if not target.has("score_chord"):
		_post_score_grade(grade, float(target.score_weight) if target.get("attack_scored", true) else 0.0)
	target["status"] = "hit"
	target["judgment"] = grade
	_chart[int(target["score_index"])]["attack_locked"] = true
	_chart[int(target["score_index"])]["accepted"] = true
	_score_exact += _technique_bonus.award_hit(int(target["score_index"])) * Score.TECHNIQUE_POINTS


func _award_note(target: Dictionary, grade: String, timing_ms: float, raw_input_tick: int, heard_midi := -1) -> void:
	if target.has("alternate_midis") and heard_midi >= 0: target["performed_midi"] = heard_midi
	_credit_hit(target, grade)
	target["timing_ms"] = timing_ms
	target["held_beats"] = 0.0
	if float(target.get("held_seconds", 0.0)) <= 0:
		target["sustain_cursor_usec"] = raw_input_tick
	_advance_sustain(_now())


func _register_component(target: Dictionary, pitch: Dictionary, coordinates: Dictionary, reason: String, heard_midi := -1) -> void:
	var tick := int(coordinates["tick"])
	var raw := int(coordinates["raw"])
	last_timing_ms = float(tick - int(target["due_usec"])) / 1000.0
	last_raw_timing_ms = float(raw - int(target["due_usec"])) / 1000.0
	last_display_timing_ms = float(_now() - int(target["due_usec"])) / 1000.0
	last_grade = grade_for(last_timing_ms, active_timing_scale)
	last_judgement = last_grade + " · " + timing_text(last_timing_ms)
	last_heard = note_name(heard_midi if target.has("alternate_midis") and heard_midi >= 0 else int(target.midi))
	has_timing_result = true
	if last_timing_ms < 0: early += 1
	elif last_timing_ms > 0: late += 1
	_award_note(target, last_grade, last_timing_ms, raw, heard_midi)
	if reason in ["chord_component", "harmonic_sound", "percussive_onset"]:
		target["chord_feedback_onset"] = "%s/%d" % [pitch.get("session_id", ""), int(pitch.get("onset_id", 0))]
	var latency := -1.0
	if reason in ["chord_component", "chord_voice_recovered"]:
		latency = float(pitch.get("recognition_latency_ms", -1))
		var decision := float(pitch.get("decision_host_seconds", 0))
		var onset := float(pitch.get("onset_available_host_seconds", 0))
		if decision >= onset and onset > 0: latency = (decision - onset) * 1000.0
	_record_hit_timing(last_timing_ms, bool(coordinates["mapped"]), latency)
	judgement_until_usec = _now() + 900000
	var event := {"id": target["id"], "grade": last_grade, "reason": reason,
		"timing_ms": last_timing_ms, "raw_timing_ms": last_raw_timing_ms,
		"display_timing_ms": last_display_timing_ms, "input_ms": latency,
		"reported_midi": pitch.get("midi", -1), "onset_notes": _attacked_midis(pitch),
		"onset_notes_explicit": pitch.has("onset_notes"),
		"recognition_final": pitch.get("recognition_final", true), "recognition_revision": pitch.get("recognition_revision", 0),
		"string": target["string"], "onset_id": pitch.get("onset_id", 0),
		"session_id": pitch.get("session_id", ""), "due_usec": target["due_usec"],
		"midi": target["midi"], "fret": target["fret"], "techniques": target.get("techniques", []),
		"legato_source": _bound_reason if reason == "legato_pitch" else reason if reason == "open_slide_in" else ""}
	if target.has("alternate_midis") and heard_midi >= 0: event["actual_midi"] = heard_midi
	judged.emit(event)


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
	var covers_voicing := false
	if not plan.is_empty() and int(pitch.get("recognition_revision", 0)) < int(onset_state.get("revision", 0)):
		return
	if not plan.is_empty(): onset_state["revision"] = int(pitch.get("recognition_revision", 0))
	if plan.has("alternate_midis"):
		plan = plan.duplicate()
		plan["midis"] = ChordVoicing.played_voicing(plan.midis, plan, attacked)
	if not plan.is_empty() and ChordVoicing.final_attack(pitch):
		var observed: Array[int] = []
		for midi in attacked:
			if plan.midis.has(midi): observed.append(midi)
		covers_voicing = ChordVoicing.covers(plan, observed)
		if covers_voicing: supports_omission = _allows_chord_extras(pitch, attacked, observed, plan.midis)
	var recovered: Array[int] = []
	if _chord_component_recovery_enabled and not plan.is_empty() and not onset_state.get("bend_voices", false):
		recovered = FastAttack.confirmed_chord_components(pitch, plan.midis, attacked)
	var dirty := false
	var attack_owner: Dictionary = {}
	for index in range(target_notes.size()):
		var note := target_notes[index]
		if note.get("score_assist", false) or _attack_group(note) != _onset_groups[key] or not bool(note.get("attack_required", true)): continue
		if note["status"] != "pending":
			if note.get("chord_feedback_onset", "") == key: attack_owner = note
			continue
		var tick := int(coordinates["tick"])
		if _relaxed_harmonic(note):
			if tick <= _late_ownership_end_usec(index) and absf(float(tick - int(note.due_usec)) / 1000.0) <= active_hit_window_ms and _harmonic_sound(pitch):
				_register_component(note, pitch, coordinates, "harmonic_sound")
				attack_owner = note
				dirty = true
			continue
		var midi := _attack_midi(note, attacked)
		if note.has("_upward_bend_base"):
			onset_state["bend_voices"] = true
			var reserved := _ordinary_attack_reservations(target_notes, attacked, _onset_groups[key])
			reserved.merge(onset_state.claimed)
			midi = _matching_attack_midi(note, attacked, pitch, reserved)
		var same_voicing: bool = not plan.is_empty() and onset_state.beat == note.beat
		var newly_recovered: bool = same_voicing and not note.has("alternate_midis") and recovered.has(midi) and not attacked.has(midi) and note.get("pitch_required", true)
		if (not attacked.has(midi) and not newly_recovered) or ((same_voicing or onset_state.get("bend_voices", false)) and onset_state.claimed.has(midi)):
			# Keep the written target open for a measured revision or a later
			# strum until the ordinary judgment window actually expires.
			if same_voicing and supports_omission and note.get("pitch_required", true):
				note["omission_onset"] = key
			elif note.get("omission_onset", "") == key and bool(pitch.get("recognition_final", false)):
				note.erase("omission_onset")
			continue
		if tick > _late_ownership_end_usec(index) or absf(float(tick - int(note["due_usec"])) / 1000.0) > active_hit_window_ms: continue
		onset_state.claimed[midi] = true
		_register_component(note, pitch, coordinates, "chord_voice_recovered" if newly_recovered else "chord_component", midi)
		attack_owner = note
		dirty = true
	if not attack_owner.is_empty():
		_feedback_for_ordinary_strum(attack_owner, pitch, key, onset_state, attacked, covers_voicing, supports_omission)
	if dirty:
		_refresh_target()
		changed.emit()


func _allows_chord_extras(pitch: Dictionary, attacked: Array[int], observed: Array[int], written: Array,
		include_candidates := true) -> bool:
	var extras: Array[int] = []
	for midi in attacked:
		if not written.has(midi): extras.append(midi)
	if include_candidates:
		for midi in _independent_chord_extras(pitch, observed):
			if not written.has(midi) and not extras.has(midi): extras.append(midi)
	return extras.is_empty() or AttackNoiseEvidence.tolerates(pitch, observed, extras)


func _independent_chord_extras(pitch: Dictionary, observed: Array[int], mixed_with_dead := false,
		allow_single_pick_peak := false) -> Array[int]:
	var gap := VERIFIED_UPPER_PARTIAL_GAP_DB if _acoustic_recall_enabled else AttackNoiseEvidence.UPPER_PARTIAL_MIN_GAP_DB
	return AttackNoiseEvidence.extra_candidates(pitch, observed, mixed_with_dead, gap, allow_single_pick_peak)


func _feedback_for_ordinary_strum(attack_owner: Dictionary, pitch: Dictionary, key: String, onset: Dictionary,
		attacked: Array[int], covers_voicing: bool, supports_omission: bool) -> void:
	if not pitch.get("recognition_measured", false) or not pitch.has("onset_notes"): return
	var final_packet := bool(pitch.get("recognition_final", false))
	if not final_packet and (not fast_routes_enabled or not _early_owned_chord_feedback_enabled): return
	var group := chord_feedback_group(attack_owner)
	if group.is_empty(): return
	var staggered := _staggered_feedback_group(group)
	if not final_packet and attacked.size() < 3 and not staggered: return
	if staggered:
		_feedback_for_rolled_chord(group, attack_owner, pitch, key, onset, attacked, final_packet)
		return
	var lead := group[0]
	if lead.get("chord_feedback_resolved", false):
		if lead.get("early_chord_onset", "") != key or not final_packet: return
		var written := ChordVoicing.played_voicing(_plain_public_notes(group), onset.get("plan", {}), attacked)
		var grade := ""
		if ChordVoicing.final_attack(pitch):
			var heard: Array[int] = attacked.filter(written.has)
			if not _allows_chord_extras(pitch, attacked, heard, written): grade = "WRONG"
			elif not ChordVoicing.covers_attack(onset.get("plan", {}), written, heard): grade = "MISS"
		elif pitch.get("attack_revision_only", false) and written.all(attacked.has) and not attacked.all(written.has):
			# Historical revisions can carry explicit attacked pitches even
			# when a later onset interrupted the old continuous evidence.
			grade = "WRONG"
		if not grade.is_empty():
			lead.erase("early_chord_onset")
			_post_chord_grade(lead, grade, true)
			chord_judged.emit({"due_usec": lead.due_usec, "grade": grade, "timing_ms": attack_owner.timing_ms, "onset_key": key, "revision": true})
		return
	if not final_packet:
		var wanted := ChordVoicing.played_voicing(_plain_public_notes(group), onset.get("plan", {}), attacked)
		if wanted.size() == attacked.size() and wanted.all(attacked.has) and FastAttack.has_mature_chord_voices(pitch, wanted):
			_feedback_for_owned_chord(group, pitch, key, wanted)
		return
	if lead.get("chord_feedback_candidate", {}).get("onset", "") == key:
		lead.erase("chord_feedback_candidate")
	var all_same_attack := group.all(func(note: Dictionary) -> bool: return note.get("chord_feedback_onset", "") == key)
	var has_unconfirmed_mute := group.any(func(note: Dictionary) -> bool:
		return not note.get("pitch_required", true) and note.get("chord_feedback_onset", "") != key)
	if has_unconfirmed_mute: return
	var plan: Dictionary = onset.get("plan", {})
	if not plan.is_empty() and ChordVoicing.final_attack(pitch):
		if not covers_voicing: return
	elif all_same_attack:
		# A final historical packet can confirm all played voices even when
		# another strum interrupted its evidence window. It cannot omit voices.
		var claimed: Array = onset.claimed.keys()
		if not claimed.all(attacked.has): return
		var written: Array = ChordVoicing.played_voicing(plan.midis, plan, attacked) if not plan.is_empty() else claimed
		var observed: Array[int] = []
		for midi in attacked:
			if written.has(midi): observed.append(midi)
		supports_omission = _allows_chord_extras(pitch, attacked, observed, written)
	else:
		return
	if not supports_omission:
		if not onset.get("chord_feedback_wrong", false):
			onset["chord_feedback_wrong"] = true
			_emit_chord_judgment(group, "WRONG", float(attack_owner.timing_ms))
		return
	if all_same_attack or pitch.get("onset_evidence_complete", false):
		_emit_chord_judgment(group, str(attack_owner.judgment), float(attack_owner.timing_ms))
	else:
		# A final packet without the native evidence window can still be
		# revised. Give it the same deadline as the optional written strings.
		lead["chord_feedback_candidate"] = {"onset": key, "grade": attack_owner.judgment, "timing_ms": attack_owner.timing_ms}


func _feedback_for_rolled_chord(group: Array[Dictionary], attack_owner: Dictionary, pitch: Dictionary, key: String,
		onset: Dictionary, attacked: Array[int], final_packet: bool) -> void:
	var lead := group[0]
	if _reject_rolled_rival(group): return
	var resolved := bool(lead.get("chord_feedback_resolved", false))
	if onset.get("chord_feedback_wrong", false) or (resolved and lead.get("early_chord_onset", "") != key): return
	var written: Array[int] = []
	for note in group:
		if note.get("pitch_required", true): written.append(_attack_midi(note))
	var heard: Array[int] = attacked.filter(written.has)
	var capture := str(pitch.get("capture_session_id", pitch.get("session_id", "")))
	var epoch := int(pitch.get("discontinuities", 0))
	var revision := int(pitch.get("recognition_revision", 0))
	var frontier := float(pitch.get("onset_evidence_observed_until_host_seconds", 0.0))
	if frontier <= 0.0: frontier = float(pitch.get("sample_host_seconds", 0.0))
	if not final_packet:
		if resolved or pitch.get("attack_revision_only", false) or capture.is_empty() or heard.is_empty() or written.size() != group.size(): return
		var current: Array[int] = []
		var mixed_fast_owner := false
		for note in group:
			if note.status != "hit": return
			var owner := str(note.get("chord_feedback_onset", ""))
			var midi := _attack_midi(note)
			if owner == key:
				current.append(midi)
				continue
			var prior: Dictionary = _onset_chord_plans.get(owner, {}).get("rolled_feedback_final", {})
			if prior.get("capture", "") != capture or int(prior.get("epoch", -1)) != epoch or not prior.get("midis", []).has(midi):
				# A fast route already awarded this exact written voice. It has no
				# native final-packet owner, but its capture and chart ownership remain.
				if not owner.is_empty() or not _credited_fast_roll_voice(note, capture, epoch): return
				mixed_fast_owner = true
		if current.is_empty() or not current.all(heard.has) or not FastAttack.has_mature_chord_voices(pitch, current): return
		if mixed_fast_owner and _new_stable_roll_rival(pitch, written): return
		if FastAttack.has_established_rival(pitch, written, _public_dyad_route.has_rival_edge) or FastAttack.has_strong_contradiction(pitch, written, float(pitch.onset_host_seconds), false) \
				or not _allows_chord_extras(pitch, attacked, heard, written): return
		lead["early_chord_onset"] = key
		onset["rolled_feedback_provisional"] = {"capture": capture, "epoch": epoch, "revision": revision, "frontier": frontier}
		_emit_chord_judgment(group, str(attack_owner.judgment), float(attack_owner.timing_ms), key)
		return

	var incomplete_history := bool(pitch.get("attack_revision_only", false)) and not bool(pitch.get("onset_evidence_complete", false))
	var valid := _allows_chord_extras(pitch, attacked, heard, written, not incomplete_history)
	if resolved:
		var early: Dictionary = onset.get("rolled_feedback_provisional", {})
		if early.get("capture", "") != capture or int(early.get("epoch", -1)) != epoch: return
		var old_revision := int(early.revision)
		if revision < old_revision or (revision == old_revision and frontier + .000001 < float(early.frontier)): return
		early.revision = revision
		early.frontier = frontier
		if valid or (not attacked.any(func(midi: int) -> bool: return not written.has(midi)) and not ChordVoicing.final_attack(pitch)): return
		lead.erase("early_chord_onset")
		_post_chord_grade(lead, "WRONG", true)
		chord_judged.emit({"due_usec": lead.due_usec, "grade": "WRONG", "timing_ms": attack_owner.timing_ms,
			"onset_key": key, "revision": true})
		return
	if valid:
		onset["rolled_feedback_final"] = {"capture": capture, "epoch": epoch, "midis": heard}
		_emit_chord_judgment(group, str(attack_owner.judgment), float(attack_owner.timing_ms))
	else:
		onset["chord_feedback_wrong"] = true
		_emit_chord_judgment(group, "WRONG", float(attack_owner.timing_ms))


func _rolled_rival_group(origin: float) -> Array[Dictionary]:
	var empty: Array[Dictionary] = []
	if probe == null or not probe.clock_ready or not follow_active or not capture_active or paused: return empty
	if calibrating or practice_mode == "calibration" or _now() < count_in_until: return empty
	var slot := _fast_group(probe.host_to_ticks_usec(origin) - _active_offset_usec)
	if slot.is_empty() or _notated_arpeggio_key(slot[0]).is_empty(): return empty
	var group := chord_feedback_group(slot[0])
	if group.size() < 3 or not _staggered_feedback_group(group) or _plain_public_notes(group, true).size() != group.size(): return empty
	return group


func _rolled_rival_trail(group: Array[Dictionary], played_span: int) -> float:
	var written_span := int(group.back().due_usec) - int(group[0].due_usec)
	if maxi(written_span, played_span) >= SLOW_ROLL_SPAN_USEC: return SLOW_ROLL_RIVAL_TRAIL_SECONDS
	return ROLL_RIVAL_TRAIL_SECONDS


func _rolled_rival_matches_following_attack(group: Array[Dictionary], midi: int, origin: float) -> bool:
	var tick := probe.host_to_ticks_usec(origin) - _active_offset_usec
	var written_end := int(group.back().due_usec)
	var window := active_hit_window_ms * 1000.0
	for index in range(target_notes.size()):
		var note := target_notes[index]
		var due := int(note.due_usec)
		if due > tick + window: break
		if due <= written_end or not _manual_feedback_attack(note) or not note.get("pitch_required", true): continue
		# Keep legal EARLY and LATE attacks in the ordinary timing window, including
		# a following voice credited before the delayed rival evidence arrived.
		if absi(due - tick) <= window and _attack_pitch_matches(note, midi) and tick <= _late_ownership_end_usec(index): return true
	return false


func _has_rolled_rival(group: Array[Dictionary]) -> bool:
	if group.size() < 3 or not _staggered_feedback_group(group) or _notated_arpeggio_key(group[0]).is_empty(): return false
	if not group.all(func(note: Dictionary) -> bool: return note.status == "hit"): return false
	var wanted := _plain_public_notes(group, true)
	if wanted.size() != group.size(): return false
	var earliest := INF
	var latest := -INF
	for note in group:
		var origin := float(int(note.due_usec) + roundi(float(note.timing_ms) * 1000) + _active_offset_usec) / 1e6 + probe.clock_offset_seconds
		earliest = minf(earliest, origin)
		latest = maxf(latest, origin)
	var capture := probe.score_point_session()
	var epoch := _pitch_sources.epoch
	var floor_sample := _pitch_sources.context_floor_for_capture(capture, epoch)
	if floor_sample < 0 or earliest < float(floor_sample) / 1e6: return false
	var now := float(clock_usec.call()) / 1e6 + probe.clock_offset_seconds
	var native := _fast_latest_pitch
	# A complete independent retry has its own later measured attack.
	var retried := _attacked_midis(native)
	if native.get("session_id", "") == capture and int(native.get("discontinuities", -1)) == epoch \
			and ChordVoicing.final_attack(native) and float(native.get("onset_host_seconds", 0.0)) > latest + .030 \
			and wanted.all(retried.has) and retried.all(wanted.has): return false
	var trail := _rolled_rival_trail(group, roundi((latest - earliest) * 1e6))
	var center := (earliest + latest) * .5
	var public := _public_dyad_route.nearby(capture, epoch, center, now, (latest - earliest) * .5 + trail, earliest - .018, true)
	for edge in public:
		var midi := int(edge.midi)
		var origin := float(edge.estimated_host_seconds)
		if wanted.has(midi) or origin < earliest - .018 or origin > latest + trail or float(edge.available_host_seconds) > now: continue
		if origin > latest + ROLL_RIVAL_TRAIL_SECONDS and _rolled_rival_matches_following_attack(group, midi, origin): continue
		var found := false
		for shed in _public_dyad_route.scoped_chord_witnesses(capture, epoch, int(group[0].id), origin, now, now, earliest - .018):
			if int(shed.midi) == midi and float(shed.support) >= .80: found = true
		if not found and native.get("session_id", "") == capture and int(native.get("discontinuities", -1)) == epoch \
				and native.get("noise_gate", {}).get("gate_open", false) and not native.get("attack_revision_only", false):
			var onset := float(native.get("onset_host_seconds", 0.0))
			var sample := float(native.get("sample_host_seconds", 0.0))
			if sample <= now + .000001 and now - sample <= .100 and origin >= onset - .018 and origin <= onset + .075:
				for voice: Dictionary in native.get("onset_evidence", []):
					if int(voice.get("midi", -1)) != midi or int(voice.get("onset_id", 0)) != int(native.get("onset_id", -1)): continue
					if not voice.get("fundamental_growth", false) or int(voice.get("growth_hops", 0)) < 3 or int(voice.get("harmonic_support", 0)) < 2 or float(voice.get("support_ms", 0.0)) < 24.0: continue
					if float(voice.get("first_observed_host_seconds", 0.0)) < onset or float(voice.get("last_observed_host_seconds", INF)) > sample + .000001: continue
					found = true
		if found: return true
	return false


func _reject_rolled_rival(group: Array[Dictionary]) -> bool:
	if not fast_routes_enabled or not polyphonic_witness_enabled or group.is_empty(): return false
	if probe == null or not probe.clock_ready or not follow_active or not capture_active or paused \
			or calibrating or practice_mode == "calibration" or _now() < count_in_until: return false
	if not _has_rolled_rival(group): return false
	var lead := group[0]
	var native := _fast_latest_pitch
	var key := "%s/%d" % [native.get("session_id", ""), int(native.get("onset_id", 0))]
	if _onset_groups.get(key, "") == _attack_group(lead):
		var owner: Dictionary = _onset_chord_plans.get(key, {})
		if not owner.is_empty(): owner["chord_feedback_wrong"] = true
	if lead.get("bucket_grade", "") == "WRONG": return true
	if lead.get("bucket_grade", "") in ["PERFECT", "GOOD", "EARLY", "LATE"]:
		lead["chord_feedback_wrong"] = true
		_post_chord_grade(lead, "WRONG", true)
		chord_judged.emit({"due_usec": lead.due_usec, "grade": "WRONG", "timing_ms": 0.0,
			"onset_key": lead.get("early_chord_onset", ""), "revision": true})
	else:
		_emit_chord_judgment(group, "WRONG")
	return true


func _credited_fast_roll_voice(note: Dictionary, capture: String, epoch: int) -> bool:
	for prior in _wait_awarded_attacks:
		if prior.session != capture or int(prior.epoch) != epoch or int(prior.due_usec) != int(note.due_usec): continue
		if prior.midis.has(_attack_midi(note)) and _onset_groups.get(prior.key, "") == _attack_group(note): return true
	return false


func _new_stable_roll_rival(pitch: Dictionary, written: Array[int]) -> bool:
	if not _pitch_sources.packet_is_current(pitch, clock_usec): return false
	var origin := roundi(float(pitch.get("onset_host_seconds", 0.0)) * 1e6)
	var weakest := INF
	for voice: Dictionary in pitch.get("notes", []):
		if voice.get("stable", false) and written.has(int(voice.midi)):
			weakest = minf(weakest, float(voice.get("level_db", -INF)))
	if not is_finite(weakest): return false
	for voice: Dictionary in pitch.get("notes", []):
		var midi := int(voice.get("midi", -1))
		if not voice.get("stable", false) or written.has(midi): continue
		if not pitch.get("active_midis", []).any(func(value: Variant) -> bool: return int(value) == midi): continue
		var birth := int(_pitch_sources._voice_birth_samples.get(midi, -1))
		if birth < origin or _pitch_sources.sample_usec - birth > SlidePitchTracker.SAMPLE_GAP_USEC: continue
		if weakest - float(voice.get("level_db", -INF)) < AttackNoiseEvidence.MIN_LEVEL_GAP_DB: return true
	return false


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


func _pitch_matches(note: Dictionary, tick: int, heard_midi := -1) -> bool:
	if _relaxed_harmonic(note):
		return tick <= _harmonic_until_usec and (note.get("status", "") == "hit" or not note.get("attack_required", true) or note.get("carry_in", false))
	if not bool(note.get("pitch_required", true)) or tick > sounding_until_usec: return false
	var expected := target_pitch_at(note, tick)
	if note.has("performed_midi"): expected = float(note.performed_midi)
	elif note.has("alternate_midis") and heard_midi >= 0: expected = heard_midi
	for value in sounding_pitches:
		if absf(value - expected) <= 0.65 or _bend_above_base(note, value): return true
	# Kept for clients/tests that provide sustained MIDI voices directly.
	if note.get("pitch_curve", []).is_empty():
		return roundi(expected) == sounding_midi or sounding_midis.has(roundi(expected))
	return false


func _linked_hammer_pull_origin(note: Dictionary, predecessor: Dictionary) -> int:
	if note.get("attack_required", true) or not note.get("pitch_required", true): return -1
	var origin_id: Variant = note.get("hammer_origin_id")
	if origin_id == null or predecessor.is_empty() or predecessor.get("source_note_id") != origin_id: return -1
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
	if origin < 0 or predecessor.status != "hit" or not _pitch_sources.packet_is_current(pitch, clock_usec): return -1
	if probe == null or not probe.clock_ready or int(pitch.get("onset_id", 0)) <= 0 \
			or not pitch.get("recognition_measured", false): return -1
	if not PackedInt32Array(pitch.get("onset_notes", [])).has(origin): return -1
	var host := float(pitch.get("onset_host_seconds", 0.0))
	if not is_finite(host) or host <= 0.0 or probe.host_to_ticks_usec(host) < _input_wall_floor: return -1
	var age := _pitch_sources.sample_usec - roundi(host * 1000000.0)
	return origin if age >= 0 and age <= 350000 else -1


func _single_written_note(note: Dictionary) -> bool:
	var index := int(note.score_index)
	var beat := float(_chart[index].beat)
	return (index == 0 or float(_chart[index - 1].beat) != beat) \
		and (index + 1 == _chart.size() or float(_chart[index + 1].beat) != beat)


func _wait_low_legato_origin(predecessor: Dictionary, midi: int, pitch: Dictionary) -> int:
	if not _pitch_sources.low_legato_epoch_matches(pitch.get("low_legato_epoch")): return -1
	var session := str(pitch.get("session_id", ""))
	var epoch := int(pitch.get("discontinuities", 0))
	var floor_usec := _pitch_sources.context_floor_for_capture(session, epoch)
	if floor_usec < 0: return -1
	for index in range(_wait_awarded_attacks.size() - 1, -1, -1):
		var attack := _wait_awarded_attacks[index]
		if str(attack.session) != session or int(attack.epoch) != epoch or int(attack.due_usec) != int(predecessor.due_usec): continue
		if attack.midis != [midi] or str(attack.get("legato_context", "")) != _pitch_sources.context \
				or int(attack.get("legato_context_floor", -1)) != floor_usec \
				or int(attack.get("low_legato_epoch", 0)) != _pitch_sources.low_legato_epoch: continue
		var host := float(attack.origin)
		if not is_finite(host) or probe.host_to_ticks_usec(host) < _input_wall_floor: return -1
		return roundi(host * 1e6)
	return -1


func _wait_low_legato_matches(note: Dictionary, predecessor: Dictionary, pitch: Dictionary, key: String, tick: int) -> bool:
	var origin := _linked_hammer_pull_origin(note, predecessor)
	var target := _attack_midi(note)
	if origin < LegatoSourceObservations.LOW_LEGATO_MIN_MIDI or origin > LegatoSourceObservations.LOW_LEGATO_MAX_MIDI \
			or target < LegatoSourceObservations.LOW_LEGATO_MIN_MIDI or target > LegatoSourceObservations.LOW_LEGATO_MAX_MIDI: return false
	if predecessor.status != "hit" or not _manual_feedback_attack(predecessor) \
			or not _single_written_note(predecessor) or not _single_written_note(note): return false
	if probe == null or not probe.clock_ready: return false
	var awarded_origin := _wait_low_legato_origin(predecessor, origin, pitch)
	if awarded_origin < 0 or not _pitch_sources.low_legato_transition(origin, target, awarded_origin): return false
	# The fallback never expands which separate sounds the wait judge tolerates.
	if _wait_error_keys.has(key) and not _wait_error_keys[key].all(func(midi: int) -> bool: return midi == origin): return false
	for rival in _independent_chord_extras(pitch, [target], false, false):
		if rival != origin and not _expected_pitch_at(tick, rival) and not _protected_input(tick, rival): return false
	return true


func _settled_hammer_pull_extras(note: Dictionary, pitch: Dictionary, extras: Array[int]) -> Array[int]:
	var origin := _linked_hammer_pull_origin(note, _legato_predecessor(note))
	var target := _attack_midi(note)
	if origin < 0 or not _pitch_sources.recent_primary_matches(target, 0.35): return []
	var lead: Dictionary = pitch.get("lead_observation", {})
	var lead_host := float(lead.get("observed_host_seconds", 0.0))
	if not is_finite(lead_host) or lead_host <= 0.0: return []
	var lead_sample := roundi(lead_host * 1000000.0)
	var analysis_age := _pitch_sources.sample_usec - lead_sample
	var verified_age := lead_sample - _pitch_sources.primary_sample_usec
	var lead_frequency := float(lead.get("frequency", 0.0))
	if analysis_age < 0 or analysis_age > 30000 or verified_age < 0 or verified_age > 30000: return []
	if not is_finite(lead_frequency) or lead_frequency <= 0.0 or lead.get("source") != "mpm": return []
	var target_frequency := 440.0 * pow(2.0, (target - 69.0) / 12.0)
	if absf(12.0 * log(lead_frequency / target_frequency) / log(2.0)) > 0.35: return []
	var onset_host := float(pitch.get("onset_host_seconds", 0.0))
	if not is_finite(onset_host) or onset_host <= 0.0 or probe == null or not probe.clock_ready: return []
	var onset_tick := probe.host_to_ticks_usec(onset_host) - _wait_shift_usec - _active_offset_usec
	if _pitch_sources.seen_primary_tick(origin) < onset_tick: return []
	# An observed third foreground pitch in this attempt is real evidence.
	# Only candidates that vanished without becoming that pitch can expire.
	var transient_extras: Array[int] = []
	for extra in extras:
		if _pitch_sources.seen_primary_tick(extra) < onset_tick: transient_extras.append(extra)
	return AttackNoiseEvidence.expired_legato_extras(pitch, origin, target, transient_extras, lead_host)


func _phase_legato_matches(note: Dictionary, predecessor: Dictionary, pitch: Dictionary, tick: int) -> bool:
	if not _phase_legato_enabled or not pitch.has("phase_legato"): return false
	if probe == null or not probe.clock_ready or not _pitch_sources.packet_is_current(pitch, clock_usec): return false
	if note.get("attack_required", true) or not note.get("pitch_required", true) or _is_tie_extension(note) \
			or _slide_tracker.links_target(note) or _relaxed_harmonic(note): return false
	var origin := _linked_hammer_pull_origin(note, predecessor)
	if origin < 0 or predecessor.get("status") != "hit" or not _manual_feedback_attack(predecessor) \
			or not _single_written_note(predecessor) or not _single_written_note(note) or _relaxed_harmonic(predecessor): return false
	if note.has("alternate_midis") or predecessor.has("alternate_midis") \
			or not note.get("pitch_curve", []).is_empty() or not predecessor.get("pitch_curve", []).is_empty(): return false
	var witness: Dictionary = pitch.phase_legato
	var target := _attack_midi(note)
	if not witness.get("joint", false) or int(witness.get("origin", -1)) != origin \
			or int(witness.get("midi", -1)) != target: return false
	var onset := int(pitch.get("onset_id", 0))
	var epoch := int(pitch.get("discontinuities", 0))
	var session := str(pitch.get("session_id", ""))
	if onset <= 0 or int(witness.get("onset", 0)) != onset or int(witness.get("epoch", -1)) != epoch \
			or PackedInt32Array(pitch.get("onset_notes", [])) != PackedInt32Array([origin]): return false
	var host := float(pitch.get("onset_host_seconds", 0.0))
	var start := float(witness.get("start_host", 0.0))
	var end := float(witness.get("end_host", 0.0))
	if not is_finite(host) or not is_finite(start) or not is_finite(end) or host <= 0.0 \
			or start < host or end <= start: return false
	var floor_usec := _pitch_sources.context_floor_for_capture(session, epoch)
	var age := _pitch_sources.sample_usec - roundi(end * 1e6)
	if floor_usec < 0 or roundi(start * 1e6) < floor_usec or age < 0 or age > 12000 \
			or probe.host_to_ticks_usec(host) < _input_wall_floor \
			or probe.host_to_ticks_usec(end) > int(clock_usec.call()): return false
	if _pitch_sources.phase_tail_competes(target, onset, roundi(host * 1e6), roundi(start * 1e6),
			roundi(end * 1e6)): return false
	var key := "%s/%d" % [session, onset]
	if _wait_error_keys.has(key) and not _wait_error_keys[key].all(func(midi: int) -> bool: return midi == origin):
		return false
	for rival in _independent_chord_extras(pitch, [target], false, false):
		if rival != origin and not _expected_pitch_at(tick, rival) and not _protected_input(tick, rival): return false
	# A native award must match the same onset. A public award without a
	# native alias must agree in both origin and measured sample frontier.
	for attack: Dictionary in _wait_awarded_attacks:
		if attack.session != session or int(attack.epoch) != epoch or attack.midis != [origin] \
				or int(attack.due_usec) != int(predecessor.due_usec) \
				or str(attack.get("legato_context", "")) != _pitch_sources.context \
				or int(attack.get("legato_context_floor", -1)) != floor_usec: continue
		var native_onset := int(attack.get("phase_native_onset", 0))
		if native_onset > 0:
			if native_onset == onset: return true
		elif absf(float(attack.origin) - host) <= .014 and host <= float(attack.get("phase_sample_frontier", 0.0)):
			return true
	return false


func _bound_legato_qualifies(note: Dictionary, predecessor: Dictionary, pitch: Dictionary, target_tick: int,
		phase_target := false, final_slide_pick := false) -> bool:
	_bound_reason = ""
	if not _pitch_sources.packet_is_current(pitch, clock_usec): return false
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
		var age := _pitch_sources.sample_usec - onset_sample
		var target_midi := roundi(target)
		if age >= 0 and _attacked_midis(pitch).has(target_midi) and (predecessor.is_empty() or onset_tick > origin_hit + 1):
			var confirmed := age <= SlidePitchTracker.SAMPLE_GAP_USEC
			if not confirmed and final_slide_pick and SlidePitchTracker.confirms_destination_pick(pitch, target_midi, _pitch_sources.sample_usec):
				# Only extend the acceptance path. An inconclusive late packet
				# does not turn a pending slide into a new wrong judgment.
				confirmed = _independent_chord_extras(pitch, [target_midi], false, _single_pick_recall_enabled).is_empty()
			if confirmed:
				_bound_reason = "new_attack_identity"
				return true
	if _slide_tracker.links_target(note):
		if not _slide_tracker.settled_transition(note, _pitch_sources.sample_usec).is_empty():
			_bound_reason = "linked_slide_trajectory"
			return true
		return false
	if phase_target:
		_bound_reason = "phase_harmonic_transition"
		return true
	var has_predecessor := not predecessor.is_empty()
	var plain_half_step: bool = has_predecessor and note.get("hammer_origin_id") != null \
		and absf(target - origin) == 1.0 and note.get("pitch_curve", []).is_empty() and predecessor.get("pitch_curve", []).is_empty()
	if _pitch_sources.primary_path_matches(target, origin, origin_hit, has_predecessor, plain_half_step):
		_bound_reason = "primary_path"
		return true
	var id := int(note["id"])
	if _pitch_sources.observed_voice_replacement(id, target, origin, origin_hit, has_predecessor):
		if note.get("techniques", []).has("legato_slide") and not _slide_tracker.approaches_target(note, _pitch_sources.sample_usec, 0.65):
			return false
		_bound_reason = "observed_voice_replacement"
		return true
	_bound_unknown[id] = {"target": target, "origin": origin, "sample": _pitch_sources.sample_usec, "reason": "no_observable_source_transition"}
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
		if note.get("score_assist", false) or note["status"] != "pending": continue
		var requires_attack := bool(note.get("attack_required", true))
		if requires_attack and not note.get("_accept_continuous_shift_slide", false): continue
		if _is_tie_extension(note) and tick < int(note["due_usec"]): continue
		if tick < int(note["due_usec"]) - roundi(GOOD_MS * active_timing_scale * 1000) or tick > int(note["due_usec"]) + roundi(active_hit_window_ms * 1000): continue
		var arrival := _slide_tracker.settled_transition(note, _pitch_sources.sample_usec)
		if requires_attack and arrival.is_empty(): continue
		var observed_target := _pitch_matches(note, raw) or not arrival.is_empty()
		if not observed_target and (not _phase_legato_enabled or not pitch.has("phase_legato")): continue
		var predecessor := _legato_predecessor(note)
		var phase_target := _phase_legato_matches(note, predecessor, pitch, raw)
		if not observed_target and not phase_target: continue
		if not _bound_legato_qualifies(note, predecessor, pitch, raw, phase_target): continue
		if requires_attack and _bound_reason != "linked_slide_trajectory": continue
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
	_post_score_grade("WRONG")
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
		if input_tick >= start and input_tick < end:
			var sounding := float(note.performed_midi) if note.has("performed_midi") else target_pitch_at(note, input_tick + _active_offset_usec)
			if absf(sounding - midi) <= 0.65: return true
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


# The written sustain budget is the union of the strings' scored time ranges.
# _elapsed_budget includes previously elapsed seconds across a tempo change.
func _chord_sustain_budget(indices: Array, position: float = INF) -> float:
	var total := 0.0
	var covered_to := -INF
	for index: int in indices:
		var note := _chart[index]
		if not note.get("pitch_required", true): continue
		var start := float(note.beat)
		var end := minf(position, start + float(note.duration_beats))
		if end <= maxf(start, covered_to): continue
		var seconds := _elapsed_budget(note, end)
		if covered_to > start: seconds -= _elapsed_budget(note, covered_to)
		total += maxf(seconds, 0.0)
		covered_to = end
	return total


# An attack establishes the voicing. Its decay can retain two independently
# heard pitch classes after the transient bass or seventh has fallen away.
func _chord_hold_covered(voices: Array, sample: int, plan: Dictionary, established: bool) -> bool:
	var needed_classes := 0
	var heard_classes := 0
	var confirmed_classes := 0
	var techniques_present := true
	var exact_needed: Array[int] = []
	var heard: Array[int] = []
	for voice: Dictionary in voices:
		if sample < int(voice.start) or sample >= int(voice.end): continue
		var midi := int(voice.midi)
		var pitch_bit := 1 << posmod(midi, 12)
		needed_classes |= pitch_bit
		if plan.is_empty() or midi == int(plan.bass) or plan.technique_midis.has(midi):
			exact_needed.append(midi)
		if sample >= int(voice.heard_from) and sample < int(voice.heard_until):
			heard_classes |= pitch_bit
			heard.append(midi)
			if voice.confirmed: confirmed_classes |= pitch_bit
		elif voice.technique:
			techniques_present = false
	if not techniques_present: return false
	if established and (confirmed_classes & (confirmed_classes - 1)) != 0: return true
	return heard_classes != 0 and (needed_classes & int(plan.get("required", 0)) & ~heard_classes) == 0 \
			and exact_needed.all(heard.has)


func _chord_hold_seconds(voices: Array, plan: Dictionary, established: bool) -> float:
	var boundaries: Array[int] = []
	for voice: Dictionary in voices:
		boundaries.append(voice.start)
		boundaries.append(voice.end)
		if voice.heard_until > voice.heard_from:
			boundaries.append(voice.heard_from)
			boundaries.append(voice.heard_until)
	boundaries.sort()
	var covered := 0
	var start := boundaries[0]
	for end: int in boundaries:
		if end > start and _chord_hold_covered(voices, start, plan, established): covered += end - start
		start = end
	return float(covered) / 1000000.0


func _advance_sustain(now: int) -> void:
	if not follow_active or paused: return
	var claimed_bend_holds := {}
	var chord_holds := {}
	var frontier := _last_chord_sustain_usec
	_last_chord_sustain_usec = now
	# The queue is in due-time order. Assisted notes use zero offset, so
	# neither they nor compensated notes can hold before this boundary.
	var first_future_due := now - mini(0, _active_offset_usec)
	for note in target_notes:
		var due := int(note.due_usec)
		if due >= first_future_due: break
		var offset := _sustain_offset(note)
		var origin := due + offset
		var voice: Dictionary = {}
		if note.has("score_chord") and now > frontier and note.get("pitch_required", true):
			var start := maxi(frontier, origin)
			var end := mini(now, origin + int(note.duration_usec))
			if end > start:
				var lead := int(note.score_chord)
				var instance := int(note.id) - int(note.score_index) + lead
				if not chord_holds.has(instance):
					var source := _chart[lead]
					chord_holds[instance] = {"voices": [], "plan": _chord_plans.get(source.beat, {}),
						"established": int(source.get("bucket_lead_id", -1)) == instance and Score.grade_multiplier(str(source.get("bucket_grade", ""))) > 0.0}
				voice = {"midi": note.midi, "confirmed": note.status == "hit", "technique": not note.get("techniques", []).is_empty(),
					"start": start, "end": end, "heard_from": start, "heard_until": start}
				chord_holds[instance].voices.append(voice)
		if bool(note.get("sustain_closed", false)): continue
		# A candidate voicing must never give a pending doubled string sustain
		# from another string's identical MIDI. Accepted voices use actual input.
		if note.status == "pending" and _chord_plans.has(note.beat): continue
		var cursor := int(note.get("sustain_cursor_usec", now))
		if now <= cursor: continue
		note["sustain_cursor_usec"] = now
		var assisted := bool(note.get("score_assist", false))
		var release := origin + int(note["duration_usec"])
		var start := maxi(cursor, origin)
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
		if note.has("score_chord"):
			if not voice.is_empty():
				voice.heard_from = maxi(start, int(voice.start))
				voice.heard_until = mini(end, start + roundi(seconds * 1000000.0))
		else:
			_held_seconds += seconds
			_score_exact += Score.sustain_points(seconds)
	for chord: Dictionary in chord_holds.values():
		var seconds := _chord_hold_seconds(chord.voices, chord.plan, chord.established)
		_held_seconds += seconds
		_score_exact += Score.sustain_points(seconds)


func _now(wall_usec := -1) -> int:
	# Shifted targets use the audible resume time. Hold their frozen position until then.
	if paused: return _paused_at_usec
	if waiting_for_input: return _wait_at_usec
	if wall_usec < 0: wall_usec = int(clock_usec.call())
	return maxi(_resume_after_usec, wall_usec - _wait_shift_usec)


func current_beat() -> float:
	return beat_at_time(_now())


func current_song_seconds() -> float:
	return maxf(0, float(_now() - chart_start_usec) / 1000000.0)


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
	_active_offset_usec = roundi(active_timing_offset_ms * 1000)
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
	_prepare_attack_spacing()
	_slide_tracker.configure(_chart)
	_bend_tracker.configure(_chart)
	_prepare_judgment_traits()
	for i in range(_chart.size()):
		var note := _chart[i]
		_prepare_budget(note, i)
		if i >= previous_chart.size(): continue
		var old := previous_chart[i]
		var seconds_added := _local_beat_seconds(float(note["beat"]) + float(note["duration_beats"])) - _local_beat_seconds(float(old["beat"]) + float(old["duration_beats"]))
		note["required_seconds"] = float(old["required_seconds"]) + (seconds_added if bool(note.get("pitch_required", true)) else 0.0)
		note["attack_locked"] = old["attack_locked"]
		note["accepted"] = old["accepted"]
		if old.has("bucket_grade"):
			note["bucket_grade"] = old.bucket_grade
			note["bucket_lead_id"] = old.get("bucket_lead_id", -1)
		if old.get("voicing_omitted", false): note["voicing_omitted"] = true
		note["sustain_closed"] = note.get("voicing_omitted", false) or (bool(old["sustain_closed"]) and seconds_added <= 0)
		if bool(note["attack_locked"]): note["score_weight"] = old["score_weight"]
	# When a loop ended inside a printed roll, preserve a reached bucket's
	# boundary. Extending the range cannot retroactively combine its score
	# with the newly added strings. An untouched range can use the full roll.
	var split_before := -1
	if not previous_chart.is_empty():
		var tail: Dictionary = previous_chart.back()
		var lead := previous_chart[int(tail.get("score_chord", tail.score_index))]
		if lead.accepted or lead.has("bucket_grade") or time_at_beat(float(lead.beat)) <= _now():
			split_before = previous_chart.size()
	_prepare_score_chords(split_before)
	for target in target_notes:
		var note := _chart[int(target["score_index"])]
		for field in ["score_weight", "score_chord", "duration_beats", "required_seconds", "sustain_closed", "pitch_curve", "_upward_bend_base"]:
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
	_score_correct = 0; _score_wrong = 0; _score_missed = 0; _score_skipped = 0
	combo = 0
	best_combo = 0
	_combo_events.clear()
	_wait_total_usec = 0
	_wait_rewind_points.clear()
	_wait_evidence.clear()
	_wait_error_keys.clear()
	_wait_delivery_group_id = -1
	_early_bridge_group_id = -1
	for note in _chart:
		var index := int(note.score_index)
		var target: Dictionary = scheduled.get(index, {})
		var due := time_at_beat(float(note.beat))
		var played: bool = due < now or target.get("status", "") in ["hit", "miss"]
		if note.has("score_chord") and int(note.score_chord) == index:
			var indices: Array = _score_chord_members[index]
			var complete := Score.grade_multiplier(str(note.get("bucket_grade", ""))) > 0.0 or time_at_beat(float(_chart[int(indices.back())].beat)) < now
			note.erase("bucket_grade")
			note.erase("bucket_lead_id")
			if complete:
				if target.is_empty():
					note["bucket_grade"] = "PERFECT"
					# A longer string of this instance can outlive the lead in the active window.
					for member_index: int in indices:
						if scheduled.has(member_index):
							note["bucket_lead_id"] = int(scheduled[member_index].id) - member_index + index
							break
					_post_score_grade("PERFECT", float(note.score_weight))
				else:
					target.erase("bucket_grade")
					_post_chord_grade(target, "PERFECT")
					target["chord_feedback_resolved"] = true
			_held_seconds += _chord_sustain_budget(indices, position)
		if note.get("voicing_omitted", false): continue
		if played and not bool(note.get("carry_in", false)):
			correct += 1
			if not note.has("score_chord"):
				_post_score_grade("PERFECT", float(note.score_weight) if note.attack_scored else 0.0)
			note["attack_locked"] = true
			note["accepted"] = true
			if not target.is_empty():
				target["status"] = "hit"
				target["judgment"] = "PERFECT"
		if bool(note.get("pitch_required", true)):
			var elapsed := _elapsed_budget(note, position)
			if not note.has("score_chord"): _held_seconds += elapsed
			if not target.is_empty():
				target["held_seconds"] = elapsed
				target["sustain_cursor_usec"] = now
	_score_exact += Score.sustain_points(_held_seconds)
	_refresh_target()


func _next_wait_group(manual_only := false) -> Array[Dictionary]:
	var group: Array[Dictionary] = []
	var due := -1
	var arpeggio_owner := ""
	for note in target_notes:
		if note["status"] != "pending" or (manual_only and note.get("score_assist", false)): continue
		var note_due := int(note.due_usec)
		if due < 0: due = note_due
		var source_group := _notated_arpeggio_key(note)
		# A written arpeggio is one chord with staggered playback times.
		if note_due == due:
			if not source_group.is_empty(): arpeggio_owner = source_group
		elif source_group.is_empty() or source_group != arpeggio_owner \
				or int(note.score_index) <= int(group.back().score_index) or not _distinct_arpeggio_attack(group, note):
			break
		group.append(note)
	return group


func _distinct_arpeggio_attack(group: Array[Dictionary], note: Dictionary) -> bool:
	if not note.get("attack_required", true) or not note.get("pitch_required", true): return false
	var pitches: Array[int] = [_attack_midi(note)]
	for member in group:
		if not member.get("attack_required", true) or not member.get("pitch_required", true): continue
		var midi := _attack_midi(member)
		if pitches.has(midi): return false
		pitches.append(midi)
	return true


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
			# through recognition. Stop before the next written attack or beat.
			var next_beat := floorf(float(group[0]["beat"])) + 1.0
			var boundary := time_at_beat(minf(next_beat, _loop_beats)) if not _looping else time_at_beat(next_beat)
			for note in target_notes:
				if int(note["due_usec"]) > _wait_at_usec and not group.has(note):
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
		var tolerance := roundi(PERFECT_MS * 1000)
		for note in group:
			var evidence: Dictionary = _wait_evidence.get(int(note["id"]), {})
			var source_host := float(evidence.get("onset_host_seconds", 0.0))
			var offset := probe.host_to_ticks_usec(source_host) - _wait_started_wall
			# A later string can sound with the first string or at its written offset.
			var latest := int(note.due_usec) - _wait_at_usec + tolerance
			if source_host <= 0.0 or offset < -tolerance or offset > latest:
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
	if not wait_mode: return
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
		if not note.has("score_chord"):
			_score_skipped += 1
			_post_score_grade("MISS")
		elif int(note.score_chord) == int(note.score_index):
			_score_skipped += 1
			_emit_chord_judgment(chord_feedback_group(note), "MISS")
		judged.emit({"id": note["id"], "grade": "MISS", "reason": "manual_skip",
			"string": note["string"], "due_usec": note["due_usec"], "midi": note["midi"], "fret": note["fret"]})
		_settle_chord_feedback(note)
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
	var lead_index := int(target.get("score_chord", target.score_index))
	var beat := float(_chart[lead_index].beat)
	if not _wait_rewind_points.is_empty() and beat <= float(_wait_rewind_points.back().beat): return
	var index := lead_index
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
		"overlapping": overlapping, "recognition_count": _hit_recognition.size(), "combo_count": _combo_events.size()})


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
	_last_chord_sustain_usec = destination
	var wall := int(clock_usec.call())
	for index in WAIT_REWIND_TOTALS.size(): set(WAIT_REWIND_TOTALS[index], point.totals[index])
	_hit_recognition.resize(int(point.recognition_count))
	_combo_events.resize(int(point.combo_count))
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
	var group := _pending_evidence_group(pitch)
	var notes := _plain_public_notes(group)
	if not group.is_empty():
		var plan: Dictionary = _chord_plans.get(group[0].beat, {})
		if plan.has("alternate_midis"): notes = ChordVoicing.played_voicing(notes, plan, _attacked_midis(pitch))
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
		var native_alias := int(prior.get("native_onset_alias", 0))
		if native_alias > 0 and int(pitch.get("onset_id", 0)) == native_alias \
				and pitch.get("onset_method", "") in ["energy_rise", "band_novelty"] \
				and midis.any(func(midi: int) -> bool: return prior.midis.has(midi)):
			return prior
		var voicing: Array = prior.get("voicing", [])
		if not voicing.is_empty() and origin >= float(prior.origin) - 0.006 and origin <= float(prior.get("sample_frontier", 0)) and midis.all(func(midi: int) -> bool: return voicing.has(midi)):
			return prior
		var separation := absf(origin - float(prior.origin))
		var tolerance := 0.050 if detector in PUBLIC_EDGE_DETECTORS or prior.detector in PUBLIC_EDGE_DETECTORS else 0.035
		if separation > tolerance: continue
		# At the same input hop two estimates may see different voices of
		# one pick. Beyond a hop, distinct measured pitches can prove a retry.
		if separation <= 0.006 or (not prior.midis.is_empty() and (midis.all(func(midi: int) -> bool: return prior.midis.has(midi)) \
			or prior.midis.all(func(midi: int) -> bool: return midis.has(midi)))): return prior
	return {}


func _remember_awarded_attack(evidence: Dictionary, midi: int) -> void:
	var origin := float(evidence.get("onset_host_seconds", 0.0))
	if origin <= 0 or evidence.get("session_id", "") == "": return
	if _single_pitch_transition_enabled and _wait_single_pitch_transition_enabled:
		_single_pitch_transition.remember_award(midi, str(evidence.capture_session), int(evidence.epoch), origin)
	var key := str(evidence.key)
	for prior in _wait_awarded_attacks:
		if key == prior.key and prior.epoch == evidence.epoch:
			if midi >= 0 and not prior.midis.has(midi): prior.midis.append(midi)
			return
	var attack := {"key": key, "origin": origin, "session": evidence.capture_session,
		"detector": evidence.detector, "epoch": evidence.epoch, "due_usec": evidence.get("due_usec", -1), "midis": [midi] if midi >= 0 else [],
		"voicing": evidence.get("voicing", []), "sample_frontier": evidence.get("sample_frontier", 0),
		"repeated_shape": evidence.get("repeated_shape", false)}
	if evidence.has("native_onset_alias"):
		attack["native_onset_alias"] = evidence.native_onset_alias
	if _phase_legato_enabled:
		var floor_usec := _pitch_sources.context_floor_for_capture(str(attack.session), int(attack.epoch))
		if floor_usec >= 0 and is_finite(origin) and probe != null and probe.clock_ready \
				and probe.host_to_ticks_usec(origin) >= _input_wall_floor:
			attack["legato_context"] = _pitch_sources.context
			attack["legato_context_floor"] = floor_usec
			attack["phase_native_onset"] = int(evidence.onset_id) if evidence.session_id == evidence.capture_session \
				else int(evidence.get("native_onset_alias", 0))
			attack["phase_sample_frontier"] = evidence.get("phase_sample_frontier", 0.0)
	if _wait_low_legato_enabled and is_finite(origin) \
			and (not evidence.has("low_legato_epoch") or _pitch_sources.low_legato_epoch_matches(evidence.low_legato_epoch)):
		var floor_usec := _pitch_sources.context_floor_for_capture(str(attack.session), int(attack.epoch))
		var low_legato_epoch := _pitch_sources.low_legato_epoch_at_origin(roundi(origin * 1e6))
		if floor_usec >= 0 and low_legato_epoch > 0:
			attack["legato_context"] = _pitch_sources.context
			attack["legato_context_floor"] = floor_usec
			attack["low_legato_epoch"] = low_legato_epoch
	_wait_awarded_attacks.append(attack)
	if _wait_awarded_attacks.size() > 64: _wait_awarded_attacks.pop_front()


func _wait_pluck_evidence(session: String, epoch: int, origin: float, midi: int, path: String) -> Dictionary:
	var packet := {"session_id": session, "discontinuities": epoch, "onset_host_seconds": origin, "recognition_path": path}
	var voice: Array[int] = [midi]
	if not _other_detector_attack(packet, voice).is_empty(): return {}
	var proof := _fast_evidence(packet, path, false)
	if proof.onset_id <= int(_wait_completed_onsets.get(proof.session_id, 0)) \
			or proof.onset_id < int(_wait_rejected_before_onsets.get(proof.session_id, 0)): return {}
	proof.merge({"heard_midi": midi, "wall_usec": probe.host_to_ticks_usec(origin), "arpeggio_final": true})
	return proof


func _usable_native_roll_pluck(note: Dictionary, session: String, epoch: int) -> bool:
	var onset := int(note.get("onset_id", 0))
	return _wait_evidence_in_capture(note, session, epoch) and note.get("session_id") == session \
		and onset > int(_wait_completed_onsets.get(session, 0)) and onset >= int(_wait_rejected_before_onsets.get(session, 0)) \
		and not _wait_error_keys.has(note.get("key"))


func _ordered_public_plucks(group: Array[Dictionary], session: String, epoch: int, sample: float, wanted: Array[int]) -> Dictionary:
	var floor_usec := _pitch_sources.context_floor_for_capture(session, epoch)
	if floor_usec < 0 or wanted.size() != group.size(): return {}
	var span := float(int(group.back().due_usec) - int(group[0].due_usec)) / 1e6
	var lower := maxf(_fast_floor_host(group), maxf(float(floor_usec) / 1e6, sample - span - .120))
	if sample <= lower: return {}
	var now_host := float(clock_usec.call()) / 1e6 + probe.clock_offset_seconds
	var search_start := lower - .060
	var edges := _public_dyad_route.nearby(session, epoch, (search_start + sample) * .5, sample, (sample - search_start) * .5, search_start)
	var result := {}
	var first := 0.0
	var previous := 0.0
	for edge in edges:
		if float(edge.support) < .60 or float(edge.available_host_seconds) > now_host or float(edge.source_host_seconds) < lower: continue
		var origin := minf(float(edge.source_host_seconds), float(edge.estimated_host_seconds) + .012)
		var midi := int(edge.midi)
		if result.is_empty() and midi != wanted[0]: continue
		if origin < lower:
			# The onset head backdates its first pitch. Count it across that
			# estimate only if the current native attack heard the same pitch.
			var anchor: Dictionary = _wait_evidence.get(group[0].id, {})
			if not result.is_empty() or not _usable_native_roll_pluck(anchor, session, epoch) \
					or anchor.get("heard_midi", -1) != midi or absf(float(anchor.onset_host_seconds) - lower) > .055: continue
			origin = lower
		var i := result.size()
		if i >= group.size() or midi != wanted[i] or origin <= previous: return {}
		if i == 0: first = origin
		var written := float(int(group[i].due_usec) - int(group[0].due_usec)) / 1e6
		if absf(origin - first - written) > .060: return {}
		var proof := _wait_pluck_evidence(session, epoch, origin, midi, "public_attack")
		if proof.is_empty(): return {}
		proof["due_usec"] = group[i].due_usec
		result[group[i].id] = proof
		previous = origin
	return result if result.size() == group.size() else {}


func _native_backed_public_plucks(group: Array[Dictionary], pitch: Dictionary, wanted: Array[int]) -> Dictionary:
	var frontier := float(pitch.get("sample_host_seconds", 0.0))
	var last_edge := float(_fast_edge.get("source_host_seconds", 0.0))
	if wanted.size() < 3 or _fast_edge.get("midi", -1) != wanted.back() or frontier < last_edge or frontier - last_edge > .090: return {}
	if _plain_public_notes(group, true) != wanted: return {}
	var session := str(pitch.get("session_id", ""))
	var epoch := int(pitch.get("discontinuities", 0))
	var plucks := _ordered_public_plucks(group, session, epoch, frontier, wanted)
	if plucks.is_empty(): return {}
	var anchored := false
	for note in group:
		var native: Dictionary = _wait_evidence.get(note.id, {})
		if not _usable_native_roll_pluck(native, session, epoch): continue
		var measured: Dictionary = plucks[note.id]
		if native.heard_midi == measured.heard_midi and absf(float(native.onset_host_seconds) - float(measured.onset_host_seconds)) <= .055:
			anchored = true
			plucks.erase(note.id)
	return plucks if anchored else {}


func handle_slow_roll(lane: int, packet: Dictionary) -> void:
	if awaiting_start_backing: return
	if lane != source or not _wait_ordered_plucks_enabled or not _public_dyad_wanted \
			or not fast_routes_enabled or not follow_active or not capture_active or paused or calibrating \
			or practice_mode == "calibration" or probe == null or not probe.clock_ready: return
	var capture := str(packet.get("session_id", ""))
	var epoch := int(packet.get("discontinuities", -1))
	if capture != probe.score_point_session() or not packet.get("gate_open", false) \
			or _pitch_sources.context_floor_for_capture(capture, epoch) < 0: return
	var sample := float(packet.get("sample_host_seconds", 0))
	var pcm := float(packet.get("pcm_available_host_seconds", -1))
	var delivery := float(packet.get("available_host_seconds", -1))
	var now_host := float(clock_usec.call()) / 1e6 + probe.clock_offset_seconds
	if not (sample > 0 and sample <= pcm and pcm <= delivery and delivery <= now_host + .000001 \
			and now_host - sample <= .090): return
	var group := _fast_group(_recognition_tick(probe.host_to_ticks_usec(float(packet.get("sample_host_seconds",0)))))
	if not _staggered_feedback_group(group) or group.size() < 3 or group.size() > 6: return
	var midis: Array = packet.get("midis", [])
	var marks: Array = packet.get("voice_sample_host_seconds", [])
	if not _wait_roll_packet.is_empty() and sample <= float(_wait_roll_packet.sample): return
	# A later, larger measured set supersedes its shorter prefix, including on a wrong chart.
	_wait_roll_packet = {}
	if midis.size() != group.size() or marks.size() != group.size(): return
	var wanted := _plain_public_notes(group, true)
	if wanted.size() != group.size(): return
	var first := float(marks[0])
	var previous := 0.0
	for i in group.size():
		var mark := float(marks[i])
		var written := float(int(group[i].due_usec) - int(group[0].due_usec)) / 1e6
		if midis[i] != wanted[i] or not (mark > previous and mark <= sample) \
				or absf(mark - first - written) > .060: return
		previous = mark
	_wait_roll_packet = {"group": int(group[0].id), "sample": sample, "marks": marks,
		"capture": capture, "epoch": epoch, "context_floor": _pitch_sources.context_floor_for_capture(capture, epoch)}


func _ordered_wait_plucks(group: Array[Dictionary], pitch: Dictionary, wanted: Array[int]) -> Dictionary:
	var packet := _wait_roll_packet
	var session := str(pitch.get("session_id", ""))
	var epoch := int(pitch.get("discontinuities", 0))
	var sample := float(pitch.get("sample_host_seconds", 0))
	if int(group[0].id) != int(packet.group) or session != packet.capture or epoch != packet.epoch \
			or packet.context_floor != _pitch_sources.context_floor_for_capture(session, epoch) \
			or sample - float(packet.sample) > .180:
		_wait_roll_packet = {}
		return {}
	if sample < float(packet.sample) or wanted.size() != group.size(): return {}
	var marks: Array = packet.marks
	var gate_floor := float(packet.context_floor) / 1e6
	var floor_host := _fast_floor_host(group)
	var first := maxf(float(marks[0]) - .025, gate_floor)
	if float(marks[0]) < gate_floor or first < floor_host: return {}
	var center := (first + sample) * .5
	var public := _public_dyad_route.nearby(session, epoch, center, sample, (sample - first) * .5 + .020, floor_host, true)
	var now_host := float(clock_usec.call()) / 1e6 + probe.clock_offset_seconds
	var witnessed := {}
	for edge in public:
		if float(edge.support) < .60 or float(edge.available_host_seconds) > now_host: continue
		var midi := int(edge.midi)
		var at := minf(float(edge.source_host_seconds), float(edge.estimated_host_seconds) + .012)
		var i := wanted.find(midi)
		if i < 0:
			if at >= first - .018 and at <= sample: return {}
		elif absf(at - (float(marks[i]) - .025)) <= .045:
			witnessed[midi] = true
	var evidence := {}
	var native_ids := {}
	var additional_public := false
	for i in group.size():
		var note := group[i]
		var midi := wanted[i]
		var origin := maxf(float(marks[i]) - .025, gate_floor)
		var native: Dictionary = _wait_evidence.get(note.id, {})
		if _wait_evidence_in_capture(native, session, epoch):
			if not _usable_native_roll_pluck(native, session, epoch): return {}
			if absf(float(native.onset_host_seconds) - origin) <= .055:
				native_ids[native.onset_id] = true
				continue
			if not witnessed.has(midi): return {}
		additional_public = additional_public or witnessed.has(midi)
		var proof := _wait_pluck_evidence(session, epoch, origin, midi, "slow_roll")
		if proof.is_empty(): return {}
		evidence[note.id] = proof
	if native_ids.size() < 2 and witnessed.size() != group.size() and (native_ids.is_empty() or not additional_public): return {}
	return evidence


func _handle_wait_pitch(pitch: Dictionary) -> void:
	if _now() < count_in_until:
		var prior := int(pitch.get("onset_id", 0))
		if prior > 0: _track_wait_onset("%s/%d" % [pitch.get("session_id", ""), prior], -2)
		return
	var group := _pending_evidence_group(pitch)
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
	# Staggered targets in a wait group come from an explicit arpeggio mark.
	var staggered: bool = group[0].due_usec != group.back().due_usec
	var capture := str(pitch.get("capture_session_id", session))
	var epoch := int(pitch.get("discontinuities", 0))
	if staggered and _pitch_sources.context_floor_for_capture(capture, epoch) < 0: return
	var plan: Dictionary = {} if staggered else _chord_plans.get(group[0].beat, {})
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
	var current_input := _pitch_sources.packet_is_current(pitch, clock_usec) and int(clock_usec.call()) - sample_wall < 100000
	var mixed_ties := group.any(_is_tie_extension)
	for note in group:
		var id := int(note["id"])
		var midi := _attack_midi(note, attacks)
		var harmonic := _relaxed_harmonic(note)
		var unpitched := not bool(note.get("pitch_required", true)) or harmonic
		var requires_attack := bool(note.get("attack_required", true))
		var bend := note.has("_upward_bend_base")
		var heard_midi := _matching_attack_midi(note, attacks, pitch, claimed_bend_attacks) if bend else midi
		if not unpitched: expected.append(heard_midi if heard_midi >= 0 else midi)
		unpitched_target = unpitched_target or unpitched
		var has_attack: bool = usable and ((onset > 0 and unpitched) or (fresh and attacks.has(heard_midi)))
		if harmonic: has_attack = usable and _harmonic_sound(pitch)
		var prior_evidence: Dictionary = _wait_evidence.get(id, {})
		var same_capture := staggered and _wait_evidence_in_capture(prior_evidence, capture, epoch)
		var retained := same_capture and bool(prior_evidence.get("arpeggio_final", false))
		if has_attack:
			if bend: claimed_bend_attacks[heard_midi] = true
			contributed_attack = true
			# A late revision must not overwrite a later retry's valid attack.
			if not retained and (str(prior_evidence.get("session_id", "")) != session or (staggered and not same_capture) \
					or onset >= int(prior_evidence.get("onset_id", 0))):
				_wait_evidence[id] = {"key": key, "wall_usec": int(coordinates["wall"]), "onset_id": onset,
					"heard_midi": heard_midi,
					"session_id": session, "onset_host_seconds": pitch.get("onset_host_seconds", 0),
					"capture_session": capture, "epoch": epoch,
					"arpeggio_final": staggered and final and requires_attack and not unpitched,
					"detector": pitch.get("recognition_path", "native")}
				if _wait_low_legato_enabled and pitch.has("low_legato_epoch"):
					_wait_evidence[id]["low_legato_epoch"] = pitch.low_legato_epoch
		var has_evidence := _wait_evidence.has(id) and (not staggered or has_attack or same_capture)
		if requires_attack and has_evidence: can_advance = true
		var held := int(clock_usec.call()) < (_harmonic_until_wall if harmonic else _sounding_until_wall) and _pitch_matches(note, tick, int(_wait_evidence.get(id, {}).get("heard_midi", -1)))
		if held and bend:
			var held_midi := _matching_sounding_midi(note, tick, claimed_bend_holds)
			held = held_midi >= 0
			if held: claimed_bend_holds[held_midi] = true
		var continuation := false
		var linked_slide := _slide_tracker.links_target(note)
		if group.size() == 1 and near and current_input and requires_attack and not _wait_evidence.has(id) \
				and int(note.get("slide_out_type", 0)) == 2 and not _wait_error_keys.has(key):
			var original_pitch := _slide_tracker.verified_turnaround_origin(note, _legato_predecessor(note), pitch, _pitch_sources.sample_usec)
			if original_pitch >= 0:
				continuation = true
				continuation_paths[id] = "linked_slide_turnaround"
				resolved_origins.append(original_pitch)
				can_advance = true
		# A linked shift slide may use measured motion into held tie voices or
		# into a single target on a track that accepts continuous shift slides.
		var mixed_shift: bool = mixed_ties and linked_slide and note.get("techniques", []).has("shift_slide")
		var continuous_shift: bool = group.size() == 1 and linked_slide and note.get("_accept_continuous_shift_slide", false)
		if not _is_tie_extension(note) and (not requires_attack or mixed_shift or continuous_shift):
			var predecessor := _legato_predecessor(note)
			var arrival := _slide_tracker.settled_transition(note, _pitch_sources.sample_usec) if current_input else {}
			var phase_target := group.size() == 1 and current_input and _phase_legato_matches(note, predecessor, pitch, tick)
			var final_slide_pick: bool = group.size() == 1 and not requires_attack and linked_slide and has_attack
			var motion := (held or not arrival.is_empty() or phase_target) and _bound_legato_qualifies(note, predecessor, pitch, tick, phase_target, final_slide_pick)
			if not motion and _wait_low_legato_enabled and group.size() == 1 and current_input and not requires_attack \
					and not linked_slide and _wait_low_legato_matches(note, predecessor, pitch, key, tick):
				motion = true
				_bound_reason = "causal_harmonic_transition"
			if motion:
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
							and not _wait_error_keys.has(key) and _slide_tracker.verified_turnaround_return(note, predecessor, pitch, _pitch_sources.sample_usec))):
						can_advance = true
			if not continuation and current_input:
				var origin := _pending_hammer_pull_origin(note, predecessor, pitch)
				if linked_slide and not predecessor.is_empty() and predecessor.status == "hit":
					origin = _slide_tracker.sounding_origin(note, _pitch_sources.sample_usec, onset)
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
			present = continuation or has_attack or retained or (has_evidence and held)
		if present and not unpitched and (not plan.is_empty() or continuation) and observed.has(midi):
			present = false # A MIDI component cannot distinguish two strings in unison.
		if present:
			sounding_group.append(note)
			if not unpitched and not observed.has(midi): observed.append(midi)
		else:
			all_present = false
			if unpitched or not note.get("attack_required", true): missing_voice = true
	var reduced := false
	var ordered_plucks := {}
	if not all_present and staggered and current_input and usable and _wait_ordered_plucks_enabled \
			and fast_routes_enabled and _public_dyad_wanted and probe != null and probe.clock_ready:
		if not _wait_roll_packet.is_empty(): ordered_plucks = _ordered_wait_plucks(group, pitch, expected)
		if ordered_plucks.is_empty() and _written_wait_arpeggios.has(int(group[0].get("score_chord", -1))):
			ordered_plucks = _native_backed_public_plucks(group, pitch, expected)
		if not ordered_plucks.is_empty():
			all_present = true
			can_advance = true
			sounding_group.assign(group)
			observed.assign(expected)
	if not all_present and not missing_voice and usable and fresh and contributed_attack and ChordVoicing.final_attack(pitch):
		observed = observed.filter(func(m: int) -> bool: return attacks.has(m))
		reduced = plan.get("voices", -1) == group.size() and ChordVoicing.covers(plan, observed)
		if reduced:
			# Older ringing voices may complete a fully played group. Only this
			# attack can earn note credit when it releases a reduced voicing.
			sounding_group = sounding_group.filter(func(n: Dictionary) -> bool: return not n.get("pitch_required", true) or attacks.has(_attack_midi(n, attacks)))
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
			var midpoint := _slide_tracker.traversed_attack_midpoint(note, pitch, _pitch_sources.sample_usec)
			if midpoint >= 0: resolved_origins.append(midpoint)
	var tolerated_extras: Array[int] = []
	# Wait for a final correction before counting an extra voice. No invalid
	# chord evidence can leak into the next retry.
	if usable and fresh and not expected.is_empty():
		var extras: Array[int] = []
		var virtual_slide_origin := _slide_tracker.virtual_origin_subharmonic(group, pitch, _pitch_sources.sample_usec) if current_input else -1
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
			# A measured re-pick at a linked slide's destination is still a pitched attack.
			# It can use the same short-rival check as a separately written single note.
			var picked_slide_landing: bool = group.size() == 1 and contributed_attack and final \
				and pitch.get("onset_evidence_complete", false) \
				and _slide_tracker.links_target(group[0])
			var allow_single_peak := _single_pick_recall_enabled and group.size() == 1 \
				and (picked_slide_landing or _plain_public_notes(group).size() == 1)
			for midi in _independent_chord_extras(pitch, observed if reduced else expected, unpitched_target, allow_single_peak):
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
			if not group[0].has("score_chord"): _post_score_grade("WRONG")
			last_grade = "WRONG"
			last_judgement = last_grade
			judgement_until_usec = tick + 500000
			judged.emit({"id": group_id, "grade": last_grade, "reason": "wait_wrong",
				"string": group[0]["string"], "midi": group[0]["midi"], "actual_midi": extras[0],
				"due_usec": group[0]["due_usec"], "onset_id": onset, "session_id": pitch.get("session_id", "")})
			_emit_chord_judgment(chord_feedback_group(group[0]), last_grade)
			changed.emit()
			return
	if _wait_error_keys.has(key) and not _wait_error_keys[key].all(resolved_origins.has):
		_reject_wait_evidence_through(session, onset)
		return
	if not all_present: return
	var first_wall := int(coordinates.wall)
	var first_evidence: Dictionary = _wait_evidence.get(int(group[0].id), {})
	var first_host := float(first_evidence.get("onset_host_seconds", pitch.get("onset_host_seconds", 0)))
	if probe != null and probe.clock_ready and first_host > 0: first_wall = probe.host_to_ticks_usec(first_host)
	var input_tick := _recognition_tick(first_wall)
	var due := int(group[0].due_usec)
	if not group[0].get("attack_required", true): input_tick = _recognition_tick(sample_wall)
	# In self-paced playback a proven new onset may advance the transport
	# to the next beat before its normal window opens.
	if wait_mode and can_advance and (correct > 0 or skipped > 0) and input_tick < due - roundi(active_hit_window_ms * 1000): input_tick = due
	var timing := float(input_tick - due) / 1000.0
	var grade := grade_for(timing, active_timing_scale)
	if grade == "MISS": return
	if can_advance:
		_advance_wait_to(int(group[0]["due_usec"]), group)
		tick = _now()
	elif not near:
		return
	if reduced:
		for note in group:
			if not sounding_group.has(note): _omit_chord_voice(note, onset, session)
	if not ordered_plucks.is_empty():
		_wait_evidence.merge(ordered_plucks, true)
		_wait_roll_packet = {}
	for note in sounding_group:
		var evidence: Dictionary = _wait_evidence.get(int(note.id), {})
		var heard_midi := int(evidence.get("heard_midi", _attack_midi(note, attacks)))
		_award_note(note, grade, timing, tick, heard_midi)
		var legato_source: String = continuation_paths.get(int(note.id), "")
		if legato_source == "linked_slide_turnaround": _slide_tracker.mark_turnaround_accepted(note)
		if not evidence.is_empty(): evidence["due_usec"] = note.due_usec
		if _relaxed_harmonic(note) and not evidence.is_empty():
			_remember_awarded_attack(evidence, -1)
			for midi in attacks: _remember_awarded_attack(evidence, midi)
		if (fast_routes_enabled or score_points_enabled or public_single_enabled) and not evidence.is_empty() and note.get("pitch_required", true) and not _relaxed_harmonic(note):
			_remember_awarded_attack(evidence, int(evidence.get("heard_midi", _attack_midi(note))))
		_complete_wait_onset(str(evidence.get("session_id", "")), int(evidence.get("onset_id", 0)))
		var path: String = pitch.get("recognition_path", "native")
		if ordered_plucks.has(int(note.id)):
			path = "ordered_public_plucks" if evidence.detector == "public_attack" else "ordered_arpeggio"
		elif pitch.get("public_chord_confirmed", false): path = "public_chord"
		elif pitch.get("public_dyad_confirmed", false): path = "public_dyad"
		var event := {"id": note["id"], "grade": grade, "reason": "wait_correct" if wait_mode else "attack", "timing_ms": timing,
			"legato_source": legato_source,
			"harmonic_sound_tolerance": _relaxed_harmonic(note),
			"recognition_path": path,
			"tolerated_extra_midis": tolerated_extras,
			"midi": note["midi"], "fret": note["fret"], "string": note["string"],
			"due_usec": note["due_usec"], "onset_id": evidence.get("onset_id", 0),
			"onset_host_seconds": evidence.get("onset_host_seconds", 0),
			"session_id": evidence.get("session_id", pitch.get("session_id", "")),
			"input_wall_usec": evidence.get("wall_usec", sample_wall)}
		if evidence.has("heard_midi") and note.get("pitch_required", true) and not _relaxed_harmonic(note):
			event["actual_midi"] = int(evidence.heard_midi)
			event["onset_notes"] = [int(evidence.heard_midi)]
		judged.emit(event)
	last_grade = grade
	if not sounding_group.is_empty(): _emit_chord_judgment(chord_feedback_group(sounding_group[0]), last_grade, timing)
	judgement_until_usec = tick + 500000
	_finish_wait(sounding_group)
	_wait_evidence.clear()
	_refresh_target()
	_update_score_points(_now())
	changed.emit()


func _omit_chord_voice(note: Dictionary, onset := 0, session := "") -> void:
	# This releases transport without claiming a detection or producing feedback
	# on an unheard string. The chord remains a single scoring opportunity.
	note["status"] = "omitted"
	note["sustain_closed"] = true
	var source_note := _chart[int(note.score_index)]
	source_note["voicing_omitted"] = true
	source_note["sustain_closed"] = true
	chord_voice_omitted.emit({"id": note.id, "midi": note.midi, "string": note.string, "fret": note.fret,
		"beat": note.beat, "due_usec": note.due_usec, "loop_round": loop_round, "wait_mode": wait_mode,
		"chord_onset_id": onset, "session_id": session})


# A published shell already owns its grade. A newer complete measurement of
# that strum can supply its optional strings without issuing another judgment.
func _omitted_attack_is_current(pending: Dictionary) -> bool:
	var owner: Dictionary = pending.evidence
	return pending.chart_revision == chart_revision and pending.input_floor == _input_wall_floor \
		and pending.correct == correct and pending.wrong == wrong and pending.skipped == skipped \
		and pending.sample_floor >= 0 and pending.sample_floor == _pitch_sources.context_floor_for_capture(owner.capture_session, owner.epoch)


func _recover_omitted_fit(packet: Dictionary, heard: Array[int], path: String, native_id: bool) -> bool:
	if probe == null or not probe.clock_ready: return false
	var pending := _wait_omitted_attack
	var owner: Dictionary = pending.evidence
	if not _omitted_attack_is_current(pending): return false
	var source := _fast_evidence(packet, path, native_id)
	var sample := float(packet.get("sample_host_seconds", 0.0))
	var origin := float(source.onset_host_seconds)
	if source.capture_session != owner.capture_session or source.epoch != owner.epoch or absf(origin - float(owner.onset_host_seconds)) > .045 \
			or sample < float(owner.sample_frontier) or sample - float(owner.onset_host_seconds) > .150: return false
	if native_id and pending.native and source.onset_id != owner.onset_id: return false
	var now := int(clock_usec.call())
	var age := now - probe.host_to_ticks_usec(sample)
	if not is_finite(origin) or not is_finite(sample) or sample < origin or age < -1000 or age > 90000: return false
	if _fast_latest_pitch.get("session_id", "") != source.capture_session or not _fast_latest_pitch.get("noise_gate", {}).get("gate_open", false): return false
	if native_id and int(owner.get("native_onset_alias", 0)) > 0 and source.onset_id != owner.native_onset_alias: return false
	var latest_origin := float(_fast_latest_pitch.get("onset_host_seconds", 0.0))
	if latest_origin > maxf(origin, float(owner.onset_host_seconds)) + .025: return false
	var wanted: Array[int] = pending.wanted
	if heard.is_empty() or not heard.all(wanted.has): return false
	var missing := false
	for note: Dictionary in pending.notes:
		if note.status == "omitted" and heard.has(_attack_midi(note, heard)): missing = true
	if not missing: return false
	# A partial open-set proposal needs corroboration for the new voice. An
	# already-validated cluster or mature native revision can supply it.
	if not native_id and not wanted.all(heard.has) and (path != "public_attack" or heard.size() < 2): return false
	if FastAttack.has_established_rival(_fast_latest_pitch, wanted, _public_dyad_route.has_rival_edge): return false
	if native_id and path != "packet_roles" and not packet.get("recognition_final", false) and not FastAttack.has_mature_chord_voices(packet, heard): return false
	_confirm_omitted_voices(pending, source, heard, packet)
	return true


func _recover_wait_omitted_voice(pitch: Dictionary) -> void:
	var pending := _wait_omitted_attack
	var evidence: Dictionary = pending.evidence
	var onset := int(pitch.get("onset_id", 0))
	var sample := float(pitch.get("sample_host_seconds", 0.0))
	var origin := float(evidence.onset_host_seconds)
	if not _omitted_attack_is_current(pending) \
			or sample > origin + .200 \
			or int(clock_usec.call()) - probe.host_to_ticks_usec(sample) >= 100000:
		_wait_omitted_attack = {}
		return
	if not pending.native:
		if pitch.get("recognition_measured", false): _recover_omitted_fit(pitch, _attacked_midis(pitch), "native", true)
		return
	if onset != int(evidence.onset_id): return
	if sample <= float(evidence.sample_frontier) \
			or absf(float(pitch.get("onset_host_seconds", 0.0)) - origin) > .000001: return
	var attacked := _attacked_midis(pitch)
	var wanted: Array[int] = pending.wanted
	var plan: Dictionary = _chord_plans.get(pending.notes[0].beat, {})
	wanted = ChordVoicing.played_voicing(wanted, plan, attacked)
	if not ChordVoicing.final_attack(pitch):
		if not _wait_early_chord_revision_enabled or not pitch.get("recognition_measured", false) or attacked.size() != wanted.size(): return
		if not FastAttack.has_mature_chord_voices(pitch, wanted) or FastAttack.has_established_rival(pitch, wanted, _public_dyad_route.has_rival_edge): return
	if not wanted.all(attacked.has) or not _allows_chord_extras(pitch, attacked, wanted, wanted): return
	_confirm_omitted_voices(pending, evidence, attacked, pitch)


func _confirm_omitted_voices(pending: Dictionary, evidence: Dictionary, attacked: Array[int], pitch: Dictionary) -> void:
	var origin := float(evidence.onset_host_seconds)
	var sample := float(pitch.sample_host_seconds)
	var onset := int(evidence.onset_id)
	# The original native pluck has already released transport. Credit only its
	# now-measured optional voices, before any later attempt changes the score.
	for note: Dictionary in pending.notes:
		if note.status != "omitted" or not target_notes.has(note) or not attacked.has(_attack_midi(note, attacked)): continue
		note["sustain_closed"] = false
		var source_note := _chart[int(note.score_index)]
		source_note.erase("voicing_omitted")
		source_note["sustain_closed"] = false
		var heard_midi := _attack_midi(note, attacked)
		_award_note(note, pending.grade, float(pending.timing), _now(), heard_midi)
		evidence["due_usec"] = note.due_usec
		_remember_awarded_attack(evidence, heard_midi)
		var result := {"id": note.id, "grade": pending.grade, "timing_ms": pending.timing, "reason": "chord_voice_recovered", "recognition_path": "wait_chord_revision",
			"midi": note.midi, "actual_midi": heard_midi, "fret": note.fret, "string": note.string, "due_usec": note.due_usec,
			"onset_id": onset, "onset_host_seconds": origin, "session_id": evidence.session_id, "input_wall_usec": probe.host_to_ticks_usec(origin),
			"capture_session_id": evidence.capture_session, "onset_notes": attacked, "recognition_final": pitch.get("recognition_final", false),
			"recognition_revision": pitch.get("recognition_revision", 0),
			"input_ms": (float(pitch.get("decision_host_seconds", sample)) - origin) * 1000.0}
		if pitch.has("witness_detector"): result["witness_detector"] = pitch.witness_detector
		judged.emit(result)
	if pending.notes.any(func(n: Dictionary) -> bool: return n.status == "omitted"):
		pending.correct = correct
	else:
		_wait_omitted_attack = {}
	changed.emit()


func _complete_wait_onset(session: String, onset: int) -> void:
	if onset > 0:
		_wait_completed_onsets[session] = maxi(onset, int(_wait_completed_onsets.get(session, 0)))


func _wait_evidence_in_capture(evidence: Dictionary, capture: String, epoch: int) -> bool:
	return evidence.get("capture_session") == capture and evidence.get("epoch") == epoch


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


# Companion proposals are scoped to the current written attack. They do not
# advance the chart without a separate native attack and fresh growth.
func _observe_wait_dyad_companion(event: Dictionary) -> void:
	if not follow_active or not capture_active or paused or calibrating or not _public_dyad_wanted: return
	if not polyphonic_witness_enabled or not fast_routes_enabled or probe == null or not probe.clock_ready: return
	var session := str(event.get("session_id", ""))
	var epoch := int(event.get("discontinuities", 0))
	if session != probe.score_point_session() or not event.get("gate_open", false) or _pitch_sources.is_older_epoch(session, epoch): return
	var group := _next_wait_group()
	if group.size() != 2 or _plain_public_notes(group).size() != 2: return
	var source_host := float(event.get("source_host_seconds", 0.0))
	# Align the candidate origin as in the ordinary dyad route. The sample
	# and availability clocks still refer to the unshifted observation.
	var origin := float(event.get("estimated_host_seconds", 0.0)) - .025
	var available := float(event.get("available_host_seconds", 0.0))
	if not is_finite(source_host) or not is_finite(origin) or not is_finite(available) or source_host < origin or available < source_host: return
	if origin < _fast_floor_host(group) or clock_usec.call() - probe.host_to_ticks_usec(source_host) > 100000: return
	if _dyad_closed_gate.get("session") == session and _dyad_closed_gate.get("epoch") == epoch and origin <= float(_dyad_closed_gate.at): return
	var start := float(event.get("start_probability", 0.0))
	var sounding := float(event.get("sounding_probability", 0.0))
	if not is_finite(start) or not is_finite(sounding) or start < .70 or start > 1.0 or sounding < .65 or sounding > 1.0: return
	var edge := event.duplicate()
	edge["estimated_host_seconds"] = origin
	start = minf(start, .999999)
	sounding = minf(sounding, .999999)
	edge["onset_logit"] = log(start / (1.0 - start))
	edge["presence_logit"] = log(sounding / (1.0 - sounding))
	_public_dyad_route.observe(edge, int(group[0].id))


func _confirm_wait_dyad_companion(pitch: Dictionary, group: Array[Dictionary], wanted: Array[int], floor_host: float) -> bool:
	if group.size() != 2 or wanted != _plain_public_notes(group) or _has_rapid_dyad_repeat(group, wanted): return false
	var session := str(pitch.get("session_id", ""))
	var epoch := int(pitch.get("discontinuities", 0))
	var onset := int(pitch.get("onset_id", 0))
	var origin := float(pitch.get("onset_host_seconds", 0.0))
	var sample := float(pitch.get("sample_host_seconds", 0.0))
	if onset <= 0 or sample < origin or sample - origin > .125: return false
	if _wait_error_keys.has("%s/%d" % [session, onset]) or not pitch.get("recognition_measured", false): return false
	if pitch.get("onset_method", "") not in ["energy_rise", "band_novelty", "damped_recovery"]: return false
	var present := PackedInt32Array(pitch.get("onset_notes", []))
	if present.size() != 1 or not wanted.has(present[0]): return false
	if FastAttack.has_established_rival(pitch, wanted, _public_dyad_route.has_rival_edge, true): return false
	var missing := wanted[1] if wanted[0] == present[0] else wanted[0]
	var supported := false
	for row: Dictionary in pitch.get("onset_candidates", []):
		if int(row.get("onset_id", 0)) != onset or not row.get("fundamental_growth", false) or not row.get("actual_partial_support", false): continue
		var midi := int(row.midi)
		var first := float(row.get("first_observed_host_seconds", 0.0))
		var last := float(row.get("last_observed_host_seconds", 0.0))
		if first < origin or last < first or last > sample + .000001 or sample - last > .030: continue
		if int(row.get("growth_hops", 0)) < 3 or int(row.get("harmonic_support", 0)) < 3: continue
		if not wanted.has(midi): return false
		if midi == missing: supported = true
	if not supported: return false
	var available := maxf(sample, float(pitch.get("decision_host_seconds", sample)))
	if not is_finite(available): return false
	var edges := _public_dyad_route.scoped_chord_witnesses(session, epoch, int(group[0].id), origin, sample, available, floor_host)
	var matched_edge: Dictionary = {}
	for edge in edges:
		var midi := int(edge.midi)
		if not wanted.has(midi): return false
		if midi == missing and float(edge.estimated_host_seconds) <= origin + .050:
			matched_edge = edge
	if matched_edge.is_empty() or not _accept_fast_group(group, pitch, wanted, "wait_companion_dyad", true): return false
	_public_dyad_route.claim_single(matched_edge)
	return true


func _try_wait_voicing_rescue(pitch: Dictionary) -> bool:
	if probe == null or not probe.clock_ready: return false
	if _try_wait_rolled_continuation(pitch): return true
	var group := _pending_evidence_group(pitch)
	var wanted := _plain_public_notes(group, true)
	if wanted.size() == 1 and _try_wait_rolled_attack(group, pitch): return true
	if wanted.size() < 2: return false
	var origin := float(pitch.get("onset_host_seconds", 0))
	var sample := float(pitch.get("sample_host_seconds", 0))
	var floor_host := _fast_floor_host(group)
	if origin < floor_host: return false
	var session := str(pitch.get("session_id", ""))
	var witnesses := _public_dyad_route.nearby(session, int(pitch.get("discontinuities", 0)), origin, sample, .045, floor_host)
	var heard := WaitVoicingRescue.observed(pitch, wanted, witnesses, _wait_exact_native_voicing_enabled)
	if _wait_companion_dyad_enabled and heard.is_empty() and wanted.size() == 2:
		if _confirm_wait_dyad_companion(pitch, group, wanted, floor_host): return true
	var path := "wait_voicing_rescue"
	if heard.is_empty() and WaitVoicingRescue.refined_voicing(pitch, wanted):
		heard = wanted
		path = "wait_voicing_refinement"
	if heard.is_empty() or not _accept_fast_group(group, pitch, heard, path, true): return false
	for edge in witnesses:
		if heard.has(int(edge.midi)): _public_dyad_route.claim_single(edge)
	return true
