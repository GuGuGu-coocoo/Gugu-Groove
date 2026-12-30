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
const ScoreBudget = preload("res://scripts/score_budget.gd")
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
const PERFECT_MS := 50.0
const BEND_OVERSHOOT_SEMITONES := 1.5
const GOOD_MS := 100.0
const HIT_WINDOW_MS := 250.0
# Input timestamps determine the score; allow late delivery of analysed pitch events.
const DELIVERY_GRACE_MS := 150.0
const BEND_REVIEW_SEC := .181
# alphaTab BrushType.ArpeggioUp / ArpeggioDown.
const ARPEGGIO_BRUSH_TYPES := [3, 4]
const ROLL_TIMING_TOLERANCE_SEC := .060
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
var _fresh_pairs: Array[Dictionary] = []
var _public_pitch_motion := PublicPitchMotion.new()
var _public_pitch_motion_enabled := bool(ProjectSettings.get_setting("audio/recognition/public_pitch_motion", false))
var _packet_rival: Dictionary = {}
var _retained_packet_rival_enabled := true
var _single_gate_point: Dictionary = {}
var _single_point_attack := SinglePointAttack.new()
var _pending_single_rise: Dictionary = {}
var _sustain_presence_enabled := bool(ProjectSettings.get_setting("audio/recognition/sustain_presence", true))
var _joint_revision_clock := bool(ProjectSettings.get_setting("audio/recognition/joint_revision_clock", true))
var _joint_exact_row_enabled := bool(ProjectSettings.get_setting("audio/recognition/joint_exact_row", true))
var _strum_rival_enabled := bool(ProjectSettings.get_setting("audio/recognition/strum_rival", true))
var _transient_residue_enabled := bool(ProjectSettings.get_setting("audio/recognition/transient_residue", true))
var _sweep_enabled := bool(ProjectSettings.get_setting("audio/recognition/strum_overlap", true))
var _sweep_edges: Dictionary = {}
var _sweep_present: Array[int] = []
var _joint_strum: Dictionary = {}
var _joint_dyad: Dictionary = {}
var _two_voice_fit: Dictionary = {}
var _harmonic_attack: Dictionary = {}
var _public_dyad_wanted := false
var _roll_rival_observer_until_usec := 0
var _roll_rival_observer_context := ""
var polyphonic_witness_enabled := bool(ProjectSettings.get_setting("audio/recognition/polyphonic_witness", true))
var joint_pitch_sets_enabled := bool(ProjectSettings.get_setting("audio/recognition/joint_pitch_sets", true))
var _joint_after_old_onset := bool(ProjectSettings.get_setting("audio/recognition/joint_after_old_onset", true))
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
var _joint_dyad_tail_enabled := bool(ProjectSettings.get_setting("audio/recognition/joint_dyad_tail", true))
var _polyphonic_capture_clock := bool(ProjectSettings.get_setting("audio/recognition/polyphonic_capture_clock", true))
var _adjacent_single_rise := bool(ProjectSettings.get_setting("audio/recognition/adjacent_single_rise", true))
var _ordered_attack_guard := bool(ProjectSettings.get_setting("audio/recognition/ordered_attack_guard", true))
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
# The chart clock omits waits; actual wait time is separate.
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
# Wall time of the first beat, advanced only by pauses. Seeking the score
# during wait mode or changing tempo must not change time already played.
var _round_start_wall := 0
var _round_start_bpm := 0.0
var _round_tempo_changed := false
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
var _resolve_open_slide_owner := true
var _open_slide_in := {}
var _closed_open_slide_in := ""
var _technique_bonus := TechniqueBonus.new()
var scroll_horizon_s := 6.0

## Playback views use the session clock (including count-in and holds).
## Share the prepared chart by identity for layout caches. Only Feel edits it.
var playhead_usec: int:
	get: return _now()
var playback_end_beat: float:
	get: return _loop_beats
var playback_duration_s: float:
	get: return _chart_seconds
var wait_shift_usec: int:
	get: return _wait_shift_usec
var playback_chart: Array[Dictionary]:
	get: return _chart

var correct := 0
var wrong := 0
var missed := 0
var early := 0
var late := 0
var score: int:
	get: return roundi(_score_exact)
var _round_budget := ScoreBudget.Totals.new()
var score_max: int:
	get: return _round_budget.score_max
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
var _bend_pair_target := -1
var _bend_pair_session := ""
var _bend_pair_revision := 0
var _quick_bend_enabled := bool(ProjectSettings.get_setting("audio/recognition/quick_bend", true))
var _bend_base_attack_enabled := bool(ProjectSettings.get_setting("audio/recognition/bend_base_attack", true))
var _bend_pair_enabled := bool(ProjectSettings.get_setting("audio/recognition/bend_pair", true))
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
var _track_linked_pick := (_phase_legato_enabled or _wait_low_legato_enabled)
var _phase_legato_short_vibrato := GuitarAudioProbe.phase_legato_short_vibrato_enabled()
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
var _held_beats := 0.0
var _held_seconds := 0.0
var _last_chord_sustain_usec := 0
var _sustain_budget_seconds: float:
	get: return _round_budget.required_seconds
var score_good_reference: float:
	get: return _round_budget.good_reference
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
		_target_presence or _has_polyphonic_witness_targets or _small_group_witness_enabled or _wait_companion_dyad_enabled)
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
	_fresh_pairs.clear()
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
	if _presence_group(group): return true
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
	_presence_frames.clear()
	_presence_award_wall = -1
	_presence_pick = -1
	_spent13.clear()
	u15_pending.clear()
	_wait_roll_packet = {}
	if _bend_pair_revision > 0 and probe != null: probe.set_bend_pair([])
	_bend_pair_target = -1
	_bend_pair_session = ""
	_bend_pair_revision = 0
	_group_queries.stop(probe)
	_public_pitch_motion.clear()
	_wait_omitted_attack.clear()
	_two_voice_fit = {}
	_harmonic_attack = {}
	_sweep_edges.clear()
	_sweep_present.clear()
	_joint_strum = {}
	_joint_dyad = {}
	_pending_single_rise = {}
	_single_gate_point = {}
	if _single_point_attack_enabled: _single_point_attack.clear()
	if probe != null and (_point_revision > 0 or probe.slide_pair_span != 0):
		probe.slide_pair_span = 0
		probe.set_score_points([])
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
	return _nearest_fast_group(tick, arming)


func _nearest_fast_group(tick: int, arming := false) -> Array[Dictionary]:
	var distance := INF
	var due := -1
	var nearest := -1
	for index in target_notes.size():
		var note := target_notes[index]
		if int(note.due_usec) > tick + roundi(active_hit_window_ms * 1000): break
		if (arming and (note.status != "pending" or note.has("omission_onset"))) or note.get("score_assist", false): continue
		var delta := absf(int(note.due_usec) - tick)
		if delta < distance and delta <= active_hit_window_ms * 1000:
			# A slightly late repeated pitch still belongs to the preceding
			# open attack. Do not move chord groups or reopen a settled note.
			if nearest >= 0 and due <= tick and tick < int(note.due_usec) and not note.has("score_chord") \
					and _pending_manual_attack(note) and note.get("pitch_required", true):
				var previous := target_notes[nearest]
				if previous.midi == note.midi and not previous.has("score_chord") and _pending_manual_attack(previous) \
						and previous.get("pitch_required", true) and tick <= _late_ownership_end_usec(nearest):
					continue
			nearest = index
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
	if (not score_points_enabled and not _bend_pair_enabled) or practice_mode == "calibration" \
			or not fast_routes_enabled or not capture_active or calibrating or paused or probe == null: return
	var session := probe.score_point_session()
	if session.is_empty(): return
	var group := _fast_group(now - _active_offset_usec, true)
	var group_id := int(group[0].id) if not group.is_empty() and int(group[0].due_usec) <= now - _active_offset_usec + 180000 else -1
	if _bend_pair_enabled:
		var bends: Array[Dictionary] = []
		if group_id >= 0: bends = _bend_pair_notes(group)
		var target := group_id if not bends.is_empty() else -1
		# A pick inside the hit window can finish analysis during delivery
		# grace. Keep its revision alive, without arming a new or late pick.
		if group_id < 0 and not wait_mode and _bend_pair_target >= 0 and session == _bend_pair_session:
			for note in target_notes:
				if int(note.id) != _bend_pair_target: continue
				var age := now - _active_offset_usec - int(note.due_usec)
				if note.status == "pending" and not note.has("omission_onset") \
						and age > active_hit_window_ms * 1000 and age <= (active_hit_window_ms + DELIVERY_GRACE_MS) * 1000:
					target = _bend_pair_target
				break
		if target != _bend_pair_target or session != _bend_pair_session:
			var bases: Array[int] = []
			for note: Dictionary in bends: bases.append(int(note._upward_bend_base))
			if not bases.is_empty() or _bend_pair_revision > 0: _bend_pair_revision = probe.set_bend_pair(bases)
			_bend_pair_target = target
			_bend_pair_session = session
	if not score_points_enabled: return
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
	var slide_span := _slide_tracker.pairs.span_for(group) if group_id >= 0 else 0
	# A completed attack can be more than one hit window away from its
	# landing. Keep measuring the two voices through that interval.
	if group_id < 0 and probe.slide_pair_span != 0 and session == _point_session:
		var upcoming := _next_wait_group()
		if _slide_tracker.pairs.links_target(upcoming):
			slide_span = _slide_tracker.pairs.span_for(upcoming)
	var slide_change := slide_span != probe.slide_pair_span or (slide_span != 0 and session != _point_session)
	if not slide_change and group_id == _point_group and session == _point_session and midis == _point_midis \
			and position == _point_position and upper_string_expert == _point_upper_string_expert: return
	_sweep_edges.clear()
	_sweep_present.clear()
	_joint_strum = {}
	_joint_dyad = {}
	_two_voice_fit = {}
	_harmonic_attack = {}
	_single_gate_point = {}
	_pending_single_rise = {}
	if _single_point_attack_enabled: _single_point_attack.clear()
	_point_group = group_id
	_point_session = session
	probe.slide_pair_span = slide_span
	_point_revision = probe.set_score_points(midis, root, upper_string_expert) if slide_change or not midis.is_empty() or not _point_midis.is_empty() else 0
	_point_midis = midis
	_point_position = position
	_point_upper_string_expert = upper_string_expert


# Keep early string attacks separate from the regular attack queue. A sweep
# cannot issue a judgment until a fresh bass attack arrives for this group.
func _observe_sweep(event: Dictionary, group: Array[Dictionary]) -> void:
	if group.size() < 4 or group[0].id != _point_group or _point_session != event.session_id: return
	var attack := float(event.get("start_probability", 0))
	var presence := float(event.get("sounding_probability", 0))
	if not (attack >= .85 and attack <= 1.0 and presence >= .80 and presence <= 1.0): return
	var source_time := float(event.get("source_host_seconds", 0))
	var available := float(event.get("available_host_seconds", 0))
	var now := float(clock_usec.call()) / 1e6 + probe.clock_offset_seconds
	var latest := _fast_latest_pitch
	var sample := float(latest.get("sample_host_seconds", 0))
	if not (sample > 0 and absf(sample - source_time) <= .030 and sample <= now + .000001
			and source_time <= available and available <= now + .000001 and now - source_time <= .090): return
	if latest.get("session_id") != _point_session or not latest.get("noise_gate", {}).get("gate_open", false): return
	if int(latest.get("discontinuities", -1)) != int(event.get("discontinuities", -2)): return
	if probe.host_to_ticks_usec(source_time) < _input_wall_floor: return
	var midi := int(event.get("midi", -1))
	if not _point_midis.has(midi):
		_sweep_edges.clear()
		return
	if midi == _point_midis.min(): return
	var model: Dictionary = latest.get("causal_model", {})
	var row := float(model.get("source_end_host_seconds", 0))
	if model.get("silent", true) or not (sample - .040 <= row and row <= sample): return
	var active: Array[int] = []
	var present: Array[int] = []
	active.assign(latest.get("active_midis", []))
	present.assign(model.get("present_midis", []))
	_sweep_edges[midi] = {"time": source_time, "epoch": int(event.discontinuities),
		"active": active, "present": present}


# In a repeated chord the third can still be ringing as the pick crosses
# the higher strings. Use it to disambiguate the chord, never as a new pluck.
func _sweep_attack(group: Array[Dictionary], event: Dictionary, wanted: Array[int], observed: Array[int], plan: Dictionary) -> Dictionary:
	if _sweep_edges.size() < 2 or plan.is_empty() or observed.size() < 3 or not observed.all(wanted.has): return {}
	var bass := int(plan.bass)
	if int(plan.root) != bass % 12 or not observed.has(bass) or not plan.technique_midis.is_empty(): return {}
	if not group.all(func(note: Dictionary) -> bool: return note.status == "pending"): return {}
	var previous := int(group[0].score_index) - 1
	if previous < 0: return {}
	var prior := _chart[previous]
	var prior_plan: Dictionary = _chord_plans.get(prior.beat, {})
	if prior_plan.is_empty() or prior_plan.midis.size() != wanted.size() or not wanted.all(prior_plan.midis.has): return {}
	if float(prior.beat) + float(prior.duration_beats) < float(group[0].beat) - .0001: return {}
	var first := _joint_strum
	var origin := float(first.onset_host_seconds)
	var sample := float(event.sample_host_seconds)
	if int(first.discontinuities) != int(event.get("discontinuities", -1)) or sample < first.sample_host_seconds: return {}
	if probe.host_to_ticks_usec(origin) < _input_wall_floor or sample - origin > .220 or float(event.onset_host_seconds) <= origin: return {}
	var played: Array[int] = observed.duplicate()
	var upper: Array[int] = []
	for m in first.onset_notes:
		var midi := int(m)
		if midi < bass + 12 or not _sweep_edges.has(midi): continue
		var edge: Dictionary = _sweep_edges[midi]
		if edge.epoch != int(first.discontinuities) or absf(edge.time - origin) > .065: continue
		if edge.time > event.onset_host_seconds or sample - edge.time > .240: continue
		if not upper.has(midi): upper.append(midi)
		if not played.has(midi): played.append(midi)
	if upper.size() < 2 or played.size() < 4 or ChordVoicing.covers_attack(plan, wanted, played): return {}
	for midi in _sweep_present:
		if not wanted.has(midi) or played.has(midi) or (midi - bass) % 12 not in [3, 4]: continue
		if not upper.all(func(m: int) -> bool: return _sweep_edges[m].active.has(midi) and _sweep_edges[m].present.has(midi)): continue
		var sounding := played.duplicate()
		sounding.append(midi)
		if ChordVoicing.covers_attack(plan, wanted, sounding): return {"played": played, "held": midi}
	return {}


# Two partial views of one strum. The point packet owns timing and identity.
# Neither detector can contribute a pitch inferred from the score alone.
func _combined_strum(event: Dictionary, wanted: Array[int], observed: Array[int]) -> Array[int]:
	var first := _joint_strum
	var origin := float(first.onset_host_seconds)
	var gap := float(event.onset_host_seconds) - origin
	var sample := float(event.sample_host_seconds)
	if gap < 0 or gap > .100 or sample < float(first.sample_host_seconds) or sample - origin > .120: return []
	if int(event.get("discontinuities", 0)) != int(first.discontinuities): return []
	if probe.host_to_ticks_usec(origin) < _input_wall_floor: return []
	if observed.size() < 3 or not observed.all(wanted.has): return []
	var combined: Array[int] = []
	var classes := {}
	for midi in first.onset_notes:
		if not combined.has(int(midi)): combined.append(int(midi))
	if combined.size() < 3 or not combined.any(observed.has): return []
	for midi in observed:
		if not combined.has(midi): combined.append(midi)
	if combined.size() <= observed.size() or combined.size() < wanted.size() - 1 or not combined.has(wanted.min()): return []
	for midi in combined: classes[midi % 12] = true
	if classes.size() < 3: return []
	return combined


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
			if not _joint_strum.is_empty() and not plan.has("alternate_midis") and _wait_omitted_attack.is_empty():
				var combined := _combined_strum(event, wanted, observed)
				if not combined.is_empty() and _accept_fast_group(group, event, combined, "joint_strum", native_id): return
				if not native_id:
					var sweep := _sweep_attack(group, event, wanted, observed, plan)
					if not sweep.is_empty() and _accept_fast_group(group, event, sweep.played, "sweep", false, 0, sweep.held): return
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
		"at": observed, "available": available, "decision": decision, "companion": companion, "used": false}
	while not _dyad_rises.is_empty() and (_dyad_rises.size() >= 64 or _dyad_rises[0].session != session or _dyad_rises[0].epoch != epoch or available - float(_dyad_rises[0].available) > .150):
		_dyad_rises.pop_front()
	_dyad_rises.append(entry)
	# A pair can straddle the delivery boundary. Find its possible group
	# with half the 36 ms pair span, then check the actual center below.
	var candidate_delta := _polyphonic_capture_delta(wall, session, epoch, 18000)
	var entry_tick := wall - _active_offset_usec - _wait_shift_usec + candidate_delta
	var group := _fast_group(entry_tick)
	var crossed_slot := false
	# In a fast change the last string can already be nearer the next
	# slot. Only try the other side if this voice isn't part of that slot.
	if not waiting_for_input and _polyphonic_capture_clock and strength >= .80 and not group.is_empty() \
			and not group.any(func(note: Dictionary) -> bool: return note.midi == midi):
		var earlier := _nearest_fast_group(entry_tick - 18000)
		if earlier.size() == 2 and int(earlier[0].due_usec) < int(group[0].due_usec) and earlier.all(_pending_manual_attack):
			group = earlier
			crossed_slot = true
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
	var center_wall := probe.host_to_ticks_usec(center)
	var delta := _polyphonic_capture_delta(center_wall, session, epoch)
	if _fast_group(center_wall - _active_offset_usec - _wait_shift_usec + delta) != group: return false
	if delta > 0 and minf(origin, float(other.origin)) <= gate_floor: return false
	var confidence := minf(float(other.strength), strength)
	if crossed_slot and confidence < .80: return false
	for rise in _dyad_rises:
		if float(rise.at) <= gate_floor or probe.host_to_ticks_usec(float(rise.origin)) < _input_wall_floor: continue
		if float(rise.available) > available or float(rise.decision) > decision or float(rise.at) > observed: continue
		if wanted.has(int(rise.midi)) or absf(float(rise.origin) - center) > .019 or float(rise.strength) < maxf(.70, confidence - .05): continue
		if not rise.used and not (float(rise.origin) < center - .007 and _was_preceding_dyad_rise(rise, group[0])): return false
	var packet := event.duplicate()
	packet["onset_host_seconds"] = center
	packet["sample_host_seconds"] = observed
	packet["decision_host_seconds"] = maxf(available, decision)
	if not _accept_fast_group(group, packet, wanted, "aligned_dyad", false, delta): return false
	entry.used = true
	other.used = true
	return true


# A fast strum can span two adjacent score groups. Every extra pitch in
# the joint set must already have been credited, including at least one
# from the immediately preceding group. A heard but unscored extra is not
# proof of an earlier attack.
func _preceding_dyad_tail_origin(group: Array[Dictionary], target: Array[int], seen: Array[int], event: Dictionary, gate_floor: float, preceding: int) -> float:
	var credited: Array[int] = []
	var due := int(group[0].due_usec)
	if preceding >= due or due - preceding > 75000: return 0.0
	var adjacent_origin := 0.0
	for prior in _wait_awarded_attacks:
		if prior.session != event.session_id or prior.epoch != event.discontinuities or float(prior.origin) <= gate_floor: continue
		if probe.host_to_ticks_usec(float(prior.origin)) < _input_wall_floor: continue
		var spacing := due - int(prior.due_usec)
		var age := float(event.onset_host_seconds) - float(prior.origin)
		if spacing <= 0 or spacing > 225000 or age <= .006 or age > .200: continue
		if prior.voicing.is_empty() and prior.midis.size() != 1: continue
		for midi: int in prior.midis:
			if not prior.voicing.is_empty() and not prior.voicing.has(midi): continue
			if target.has(midi):
				if age <= .075: return 0.0
				continue
			if not seen.has(midi): continue
			if not credited.has(midi): credited.append(midi)
			if int(prior.due_usec) == preceding and age <= .075: adjacent_origin = maxf(adjacent_origin, float(prior.origin))
	return adjacent_origin if credited.size() + target.size() == seen.size() else 0.0


# A measured extra always vetoes the pair. A provisional bin that already
# supported a still-omitted string at the previous award is not a second
# attack. Never use it as positive evidence for either group.
func _dyad_tail_has_rival(latest: Dictionary, target: Array[int], preceding: int, gate_floor: float) -> bool:
	for midi in latest.get("onset_notes", []):
		if not target.has(int(midi)): return true
	if not FastAttack.has_established_rival(latest, target, _public_dyad_route.has_rival_edge): return false
	var pending := _wait_omitted_attack
	if pending.is_empty() or not _omitted_attack_is_current(pending) or pending.notes.size() != 1: return true
	var note: Dictionary = pending.notes[0]
	var owner: Dictionary = pending.evidence
	if note.status != "omitted" or float(owner.onset_host_seconds) <= gate_floor: return true
	if owner.capture_session != latest.session_id or owner.epoch != latest.discontinuities: return true
	if int(note.due_usec) != preceding: return true
	for voice: Dictionary in latest.get("onset_candidates", []):
		if int(voice.midi) != int(note.midi) or int(voice.get("onset_id", 0)) != int(latest.get("onset_id", 0)): continue
		var first := float(voice.get("first_observed_host_seconds", INF))
		if not (float(owner.onset_host_seconds) <= first and first <= float(owner.sample_frontier)): continue
		if voice.get("actual_partial_support", false) or voice.get("spectral_peak", false): continue
		var allowed := target.duplicate()
		allowed.append(int(note.midi))
		return FastAttack.has_established_rival(latest, allowed, _public_dyad_route.has_rival_edge)
	return true


func _try_joint_dyad_tail(group: Array[Dictionary], event: Dictionary, latest: Dictionary, delta: int) -> void:
	if not _joint_dyad_tail_enabled or not _aligned_dyad_enabled or not _small_group_witness_enabled or not _public_dyad_wanted: return
	if _staggered_feedback_group(group) or not _notated_arpeggio_key(group[0]).is_empty(): return
	if not group.all(func(note: Dictionary) -> bool: return note.status == "pending"): return
	var target := _plain_public_notes(group)
	if target.size() != 2 or _has_rapid_dyad_repeat(group, target): return
	var seen: Array[int] = []
	seen.assign(event.get("onset_notes", []))
	if seen.size() < 3 or seen.size() > 6 or not target.all(seen.has): return
	var origin := float(event.onset_host_seconds)
	var sample := float(event.sample_host_seconds)
	if sample - origin > .100 or origin < _fast_floor_host(group, true, delta): return
	var gate_floor := 0.0
	if _dyad_closed_gate.get("session") == event.session_id and _dyad_closed_gate.get("epoch") == event.discontinuities:
		gate_floor = float(_dyad_closed_gate.at)
	if origin <= gate_floor or probe.host_to_ticks_usec(origin) < _input_wall_floor: return
	var index := target_notes.find(group[0])
	if index <= 0: return
	var preceding := int(target_notes[index - 1].due_usec)
	var previous := _preceding_dyad_tail_origin(group, target, seen, event, gate_floor, preceding)
	if previous <= 0.0: return
	if absf(origin - float(latest.get("onset_host_seconds", 0))) <= .036 and _dyad_tail_has_rival(latest, target, preceding, gate_floor): return
	var rises := {}
	for rise in _dyad_rises:
		if rise.session != event.session_id or rise.epoch != event.discontinuities or float(rise.at) > sample: continue
		if maxf(float(rise.available), float(rise.decision)) > float(event.decision_host_seconds): continue
		if float(rise.origin) <= gate_floor or probe.host_to_ticks_usec(float(rise.origin)) < _input_wall_floor: continue
		if absf(float(rise.origin) - origin) > .036 or rise.used: continue
		var midi := int(rise.midi)
		if not target.has(midi):
			if float(rise.strength) < .70: continue
			# A credited pitch can be picked again. Only dismiss strong rises
			# already present at the preceding attack or attributable to it.
			if not seen.has(midi): return
			if float(rise.origin) > previous and not _was_preceding_dyad_rise(rise, group[0]): return
			continue
		if float(rise.strength) >= .80 and (not rises.has(midi) or float(rise.strength) > float(rises[midi].strength)):
			rises[midi] = rise
	if rises.size() != 2 or absf(float(rises[target[0]].origin) - float(rises[target[1]].origin)) > .036: return
	var native_sample := float(latest.sample_host_seconds)
	var decision := maxf(native_sample, float(latest.get("decision_host_seconds", native_sample)))
	if not is_finite(decision) or decision > float(clock_usec.call()) / 1e6 + probe.clock_offset_seconds + .000001: return
	var pair := event.duplicate()
	pair["decision_host_seconds"] = maxf(decision, float(event.decision_host_seconds))
	pair["detector"] = "joint_pitch_set"
	pair["recognition_measured"] = true
	var alias := _polyphonic_native_alias(latest, str(event.session_id), int(event.discontinuities), origin, int(group[0].id), delta)
	if alias > 0: pair["native_onset_alias"] = alias
	if _accept_fast_group(group, pair, target, "aligned_dyad", false, delta):
		for rise in rises.values():
			rise.used = true
			_public_dyad_route.claim_aligned(rise)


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


# A fresh native frame can still describe the previous finalized attack.
# Check the joint detector's own PCM frontier before merging the two clocks.
func _joint_revisits_omission(group: Array[Dictionary], origin: float, sample: float) -> bool:
	var pending := _wait_omitted_attack
	if not _joint_after_old_onset or pending.is_empty() or pending.native or pending.notes.size() != 1: return false
	var owner: Dictionary = pending.evidence
	if owner.detector not in ["public_attack", "companion_attack"] or not group.has(pending.notes[0]): return false
	return sample > float(owner.sample_frontier) and probe.host_to_ticks_usec(origin) >= _input_wall_floor


# The next pluck can already be in flight when we finish a brief wait.
# Recover its capture clock only for the adjacent, still pending group.
func _polyphonic_capture_delta(wall: int, session: String, epoch: int, pair_margin := 0, next_midi := -1) -> int:
	if not _polyphonic_capture_clock or not wait_mode or _wait_awarded_attacks.is_empty(): return 0
	var prior := _wait_awarded_attacks[-1]
	if not prior.has("confirmed_wall") or prior.session != session or prior.epoch != epoch: return 0
	var shift := int(prior.capture_shift)
	if wall < maxi(_input_wall_floor, int(prior.due_usec) + shift) or wall >= int(prior.confirmed_wall) + pair_margin: return 0
	if wall <= probe.host_to_ticks_usec(float(prior.origin)) + 6000: return 0
	var then := _nearest_fast_group(wall - _active_offset_usec - shift)
	if next_midi >= 0:
		if then.size() != 1 or then[0].midi != next_midi: return 0
	elif then.size() < 2 or then.size() > 6: return 0
	var index := target_notes.find(then[0])
	if index <= 0 or target_notes[index - 1].due_usec != prior.due_usec: return 0
	var pending := _next_wait_group(true)
	if pending.is_empty() or pending[0].id != then[0].id: return 0
	var previous: Array = prior.midis if prior.voicing.is_empty() else prior.voicing
	for note in then:
		if note.status != "pending" or previous.has(note.midi): return 0
	return maxi(0, _wait_shift_usec - shift)


# A short spectral fit can still contain the preceding chord. Only trust
# the joint attack if the current causal row independently covers exactly
# that voicing, with live support and no contradictory confirmed attack.
func _joint_exact_row(latest: Dictionary, wanted: Array[int], origin: float, decision: float) -> bool:
	if not latest.get("recognition_measured", false) or latest.get("attack_revision_only", false): return false
	var model: Dictionary = latest.get("causal_model", {})
	var row := float(model.get("source_end_host_seconds", 0.0))
	var native_origin := float(latest.get("onset_host_seconds", 0.0))
	if not (native_origin > 0 and row > maxf(origin, native_origin) and row <= decision
			and row <= float(latest.get("sample_host_seconds", 0)) + .000001 and decision - row <= .040): return false
	var present := PackedInt32Array(model.get("present_midis", []))
	if present.size() != wanted.size(): return false
	for midi: int in latest.get("onset_notes", []):
		if not wanted.has(midi): return false
	var active := PackedInt32Array(latest.get("active_midis", []))
	var live := 0
	for midi in wanted:
		if not present.has(midi): return false
		if active.has(midi): live += 1
	return live >= 2


# Each entry replaces the complete native state. A delayed companion snapshot
# may only consult the native state current at its own PCM frontier.
var _target_presence := bool(ProjectSettings.get_setting("audio/recognition/target_presence", true))
var _presence_frames: Array[Dictionary] = []
var _presence_context := ""
var _current_fusion := bool(ProjectSettings.get_setting("audio/recognition/current_fusion", false))
var _cycle_witness := bool(ProjectSettings.get_setting("audio/recognition/cycle_witness", false))
var _last_fused_host := -1.0
var _presence_award_wall := -1
var _presence_pick := -1
var _presence_lead := -1
var _presence_voices: Array[int] = []

var _spent13 := {}
var u15_pending := {}

func _presence_group(group: Array[Dictionary]) -> bool:
	if not _target_presence or not follow_active or practice_mode == "calibration" or group.is_empty(): return false
	# Keep timed articulations, muted strokes and written rolls on their own judges.
	var required := false
	for note in group:
		if note.get("score_assist", false): continue
		if not note.get("pitch_required", true) or not note.get("attack_required", true) or _relaxed_harmonic(note): return false
		if note.due_usec != group[0].due_usec or not _notated_arpeggio_key(note).is_empty(): return false
		if note.get("hammer_origin_id") != null or note.get("slide_origin_id") != null: return false
		if _resolve_open_slide_owner and int(note.get("slide_in_type", 0)) in [1, 2]: return false
		for mark in note.get("techniques", []):
			if mark in ["bend", "slide_in", "harmonic", "dead_note"]: return false
		for point: Dictionary in note.get("pitch_curve", []):
			if is_equal_approx(float(point.midi), float(note.midi)): continue
			if not note.get("techniques", []).has("vibrato") or absf(float(point.midi) - float(note.midi)) > .5: return false
		required = true
	return required


# Godot JSON numbers arrive as floats. Array.has uses typed equality.
# Match either wire representation exactly, without rounding a moving pitch.
static var _read_json_midis := true


static func _reports_midi(notes: Array, midi: int) -> bool:
	return notes.has(midi) or (_read_json_midis and notes.has(float(midi)))


func _observe_presence(pitch: Dictionary, gate_open: bool) -> void:
	if not _target_presence or not follow_active or practice_mode == "calibration": return
	if not gate_open or _presence_context != _pitch_sources.context:
		_last_fused_host = -1.0
		_presence_context = _pitch_sources.context
		_presence_frames.clear()
		_presence_award_wall = -1
		_presence_pick = -1
		_spent13.clear()
		u15_pending.clear()
	if not gate_open or not pitch.get("timestamp_valid", true):
		_presence_frames.clear()
		_last_fused_host = -1.0
		return
	var host := float(pitch.get("sample_host_seconds", 0))
	if not is_finite(host) or host <= 0: return
	var notes: Array[int] = []
	notes.assign(pitch.get("active_midis", []))
	var fast: Array[int] = []
	var confirmed: Array[int] = []
	var model: Dictionary = pitch.get("causal_model", {})
	var model_host := float(model.get("source_end_host_seconds", host))
	if model.get("available", true) and not model.get("silent", false) and host - .040 <= model_host and model_host <= host + .000001:
		for value in model.get("present_midis", []):
			if not notes.has(int(value)): notes.append(int(value))
			confirmed.append(int(value))
			if _current_fusion: fast.append(int(value))
	var lead := int(pitch.get("midi", -1))
	var model_lead := confirmed.has(lead)
	var attack_lead: bool = pitch.get("recognition_measured", false) and _reports_midi(pitch.get("onset_notes", []), lead)
	if pitch.get("pitch_stable", false) and lead >= 0 and lead <= 127:
		if not notes.has(lead): notes.append(lead)
		if not confirmed.has(lead): confirmed.append(lead)
	# A verified periodic lead is direct evidence even inside the worker range.
	# Never promote an active template or borrow a pitch from an earlier hop.
	if _current_fusion and lead >= 0 and lead <= 127 and not fast.has(lead) and pitch.get("pitch_stable", false):
		var observation: Dictionary = pitch.get("lead_observation", {})
		var frequency := float(observation.get("frequency", 0))
		var observed := float(observation.get("observed_host_seconds", 0))
		if observation.get("source") == "mpm" and int(observation.get("source_end_frame", 0)) > 0 \
				and float(observation.get("window_ms", 0)) > 0 and float(pitch.get("clarity", 0)) >= SlidePitchTracker.ENDPOINT_CLARITY \
				and observed <= host and observed >= host - float(pitch.get("hop_ms", 6)) * .001 \
				and frequency > 0 and absf(69.0 + 12.0 * log(frequency / 440.0) / log(2.0) - lead) <= .45:
			fast.append(lead)
	# The companion covers MIDI 38–88. Never discard a lower tuning or high lead outside that range.
	if _current_fusion:
		for value in notes:
			if (value < 38 or value > 88) and not fast.has(value): fast.append(value)
	var previous: Dictionary = _presence_frames.back() if not _presence_frames.is_empty() else {}
	var pick := int(pitch.get("onset_id", 0))
	var adjacent: bool = not previous.is_empty() and previous.pick == pick and previous.host < host and host - previous.host <= previous.hop * 1.5
	var level := float(pitch.get("rms_db", 0))
	var margin := level - float(pitch.noise_gate.get("effective_db", -INF))
	var above_gate := 0.0
	if adjacent and margin >= 0 and previous.margin >= 0 and level >= -48 and previous.level >= -48:
		above_gate = previous.above_gate + (host - previous.host)
	_presence_frames.append({"host": host, "above_gate": above_gate, "model_lead": model_lead, "attack_lead": attack_lead,
		"integrated": _voice_packet(pitch), "u15": pitch.get("u15", []), "ownership": pitch.get("ownership", {}),
		"single_attack": attack_lead and pitch.onset_notes.size() == 1, "low_epoch": pitch.get("low_legato_epoch"),
		"prior_lead": previous.lead if adjacent else -1, "prior_confirmed": previous.confirmed if adjacent else [],
		"method": pitch.get("onset_method", ""), "provisional": lead,
		"origin": float(pitch.get("onset_host_seconds", 0)), "notes": notes, "fast": fast, "confirmed": confirmed, "session": pitch.get("session_id", ""),
		"pick": pick, "lead": lead if pitch.get("pitch_stable", false) else -1,
		"margin": margin, "level": level,
		"epoch": int(pitch.get("discontinuities", 0)), "candidates": pitch.get("onset_candidates"),
		"hop": float(pitch.get("hop_ms", 6.0)) * .001})
	if _guard_chord_tail:
		var latest := _presence_frames[-1]
		if not previous.is_empty() and previous.pick == pick:
			latest.chord_background = previous.get("chord_background")
		else:
			latest.chord_background = _chord_background(latest)
	while not _presence_frames.is_empty() and host - float(_presence_frames[0].host) > .100:
		_presence_frames.pop_front()


var _wave_confirmation := true
var _partial_confirmation := true


# A template can advance the merged observation time without new partial
# support. The partial-only counter must cover every hop since first sight
# or advance on this hop relative to the preceding native observation.
func _fresh_partial(row: Dictionary, frame: Dictionary, previous: Dictionary) -> bool:
	var first := float(row.get("first_observed_host_seconds", 0))
	if first < frame.origin or first > frame.host or frame.hop <= 0: return false
	if absf(float(row.get("last_observed_host_seconds", 0)) - frame.host) > .000001: return false
	var count := int(row.get("growth_hops", 0))
	if count < 3: return false
	if count == 1 + roundi((frame.host - first) / frame.hop): return true
	if previous.candidates == null: return false
	for prior: Dictionary in previous.candidates:
		if prior.get("actual_partial_support", false) and int(prior.get("onset_id", -1)) == frame.pick \
				and int(prior.get("midi", -1)) == int(row.midi) and int(prior.get("growth_hops", 0)) == count - 1:
			return true
	return false


# Between worker snapshots a growing partial can confirm the same voice on
# the native clock. Neither a previous worker alone nor a template is enough.
func _try_partial_confirmation(pitch: Dictionary, frame: Dictionary) -> bool:
	if not _partial_confirmation or frame.pick <= 0 or frame.pick == _presence_pick: return false
	if frame.margin < 6.0 or frame.level < -42 or frame.origin <= 0: return false
	if frame.host - frame.origin < .020 or frame.host - frame.origin > .100: return false
	if _presence_frames.size() < 2 or probe == null or not probe.clock_ready: return false
	var previous := _presence_frames[-2]
	if previous.pick != frame.pick or not previous.has("worker") or previous.worker.is_empty(): return false
	if previous.session != frame.session or previous.epoch != frame.epoch: return false
	if absf(frame.host - previous.host - frame.hop) > .000002: return false
	if frame.pick <= int(_wait_completed_onsets.get(frame.session, 0)) or frame.pick < int(_wait_rejected_before_onsets.get(frame.session, 0)): return false
	var start := probe.host_to_ticks_usec(frame.origin)
	if start < _input_wall_floor or start <= _presence_award_wall: return false
	var extra: Array[int] = []
	for row: Dictionary in pitch.get("onset_candidates", []):
		if not row.get("actual_partial_support", false) or int(row.get("onset_id", -1)) != frame.pick: continue
		if not _fresh_partial(row, frame, previous): continue
		var midi := int(row.get("midi", -1))
		if not previous.worker.has(midi) or frame.fast.has(midi) or extra.has(midi): continue
		if previous.worker.has(midi - 1) or previous.worker.has(midi + 1): continue
		if frame.fast.has(midi - 1) or frame.fast.has(midi + 1): continue
		extra.append(midi)
	if extra.is_empty(): return false
	# Do not carry a transient across a score boundary or a change in technique.
	var group := _fast_group(_recognition_tick(start))
	if not _presence_group(group) or _is_tie_extension(group[0]): return false
	var now := _fast_group(_recognition_tick(probe.host_to_ticks_usec(frame.host)))
	if now.is_empty() or now[0].id != group[0].id: return false
	var key := "%s/%d" % [frame.session, frame.pick]
	if _onset_groups.has(key) and _onset_groups[key] != _attack_group(group[0]): return false
	if _seen_onsets.has(key) and _seen_onsets[key] != group[0].id and not _onset_groups.has(key): return false
	if not _other_detector_attack(pitch, extra, int(group[0].due_usec)).is_empty(): return false
	for target in group:
		if not target.get("techniques", []).is_empty() or _is_tie_extension(target): return false
	var current: Array[int] = frame.fast + extra
	for note in group:
		if not note.get("score_assist", false) and extra.has(_attack_midi(note, current)):
			var verified: Array[int] = frame.confirmed.duplicate()
			for midi in extra:
				if not verified.has(midi): verified.append(midi)
			# An unstable provisional pitch alone cannot own the attack. Here the
			# same pick, growing partial and worker already agree on this target.
			var provisional := int(pitch.get("midi", -1))
			var owns_pick: bool = group.size() == 1 and frame.lead < 0 and extra.has(provisional) and provisional == _attack_midi(note, current)
			return _query_presence(frame.host, current, frame, verified, previous.worker, -1, start if owns_pick else -1, int(group[0].id))
	return false


func _companion_presence(event: Dictionary) -> void:
	if not _target_presence or _presence_frames.is_empty() or probe == null or not probe.clock_ready: return
	if not event.get("gate_open", false) or _presence_context != _pitch_sources.context: return
	var session := str(event.get("session_id", ""))
	if session.is_empty() or session != probe.score_point_session() or session != _presence_frames[-1].session: return
	if int(event.get("discontinuities", -1)) != _pitch_sources.epoch: return
	var host := float(event.get("sample_host_seconds", 0))
	var pcm := float(event.get("pcm_available_host_seconds", 0))
	var decision := float(event.get("decision_host_seconds", 0))
	var now := float(clock_usec.call()) / 1e6 + probe.clock_offset_seconds
	if not (host > 0 and host <= pcm and pcm <= decision and decision <= now + .000001 and now - host <= .090): return
	for i in range(_presence_frames.size() - 1, -1, -1):
		var frame := _presence_frames[i]
		if frame.host > host + .000001: continue
		if host - float(frame.host) > float(frame.hop) + .0001: return
		var notes: Array[int] = []
		var fused := _current_fusion and bool(event.get("stream_expert", false))
		_last_fused_host = host if fused else -1.0
		notes.assign(frame.fast if fused else frame.notes)
		var confirmed: Array[int] = frame.confirmed.duplicate()
		for value in event.get("present_midis", []):
			if not notes.has(int(value)): notes.append(int(value))
			confirmed.append(int(value))
		# Worker rows may arrive after later native frames. Compare only
		# earlier aligned rows, never a union of pitches across time.
		frame.worker = PackedInt32Array(event.get("present_midis", []))
		var prior_worker := PackedInt32Array()
		for j in range(i - 1, -1, -1):
			var older := _presence_frames[j]
			if host - older.host > .024 or older.pick != frame.pick: break
			if older.has("worker"):
				prior_worker = older.worker
				break
		# A verified cycle can replace one prior snapshot, never a missing note or a new pick.
		var witness := int(event.get("corroborated_midi", -1)) if fused and _cycle_witness else -1
		if not frame.worker.has(witness) or frame.margin < 6.0 or frame.level < -42:
			witness = -1
		# A worker started mid-stream may be out of phase with the native
		# clock. Use the preceding hop selected above and the packet's pick.
		var prediction := -1
		if _wave_confirmation and fused and int(event.get("wave_pick", -1)) == frame.pick:
			var midi := int(event.get("wave_midi", -1))
			# A resonant tap can fit a short sinusoid too. Require an
			# independent estimate or two complete matching cycles when
			# there is no lead yet. Never overrule a competing lead.
			var repeated: bool = frame.provisional < 0 and bool(event.get("wave_repeat", false))
			if midi >= 0 and (midi == frame.provisional or repeated) and frame.worker.has(midi) and not frame.worker.has(midi - 1) and not frame.worker.has(midi + 1) \
					and not frame.fast.has(midi - 1) and not frame.fast.has(midi + 1): prediction = midi
		_query_presence(host, notes, frame, confirmed, prior_worker, witness, -1, -1, prediction, _voice_packet(event))
		return


# Near the gate, a single transient can carry several stale model rows.
# A persistent lead with a second source can pass sooner. Otherwise
# wait for continuous above-gate sound from this pick, not gate hysteresis.
func _quiet_presence(frame: Dictionary, midi: int) -> bool:
	if frame.margin < 0: return false
	# A quiet room can put a light touch well above an automatic gate.
	# Use absolute level only to choose confirmation time, never to mute.
	if frame.margin >= 6.0 and frame.level >= -42: return true
	if frame.level >= -48 and frame.lead == midi and (frame.model_lead or frame.attack_lead) and frame.prior_lead == midi: return true
	if frame.above_gate >= .035: return true
	# Below the reference level require an uninterrupted pitched voice.
	# Only consult frames preceding this decision, including for late workers.
	var last: float = frame.host
	for i in range(_presence_frames.size() - 1, -1, -1):
		var row := _presence_frames[i]
		if row.host > frame.host: continue
		if row.pick != frame.pick or row.margin < 0 or last - row.host > row.hop * 1.5: break
		if not row.confirmed.has(midi) and not row.get("worker", []).has(midi): break
		if row.level > frame.level + 3.0: break
		if frame.host - row.host >= .060: return true
		last = row.host
	return false


func _presence_repick(frame: Dictionary, midi: int) -> bool:
	if _fast_edge.get("midi") != midi or _fast_edge.get("session_id") != frame.session \
			or int(_fast_edge.get("discontinuities", 0)) != frame.epoch: return false
	var origin := float(_fast_edge.get("estimated_host_seconds", 0))
	var source_host := float(_fast_edge.get("source_host_seconds", 0))
	if origin <= 0 or origin > source_host or source_host > frame.host or frame.host - origin > .100: return false
	var wall := probe.host_to_ticks_usec(origin)
	return wall >= _input_wall_floor and wall > _presence_award_wall


# Use the attack only for the pitch it supports. A confirmation arriving
# after the midpoint between two notes must not move the pick to the next one.
func _presence_attack_wall(frame: Dictionary, notes: Array[int], confirmed: Array[int]) -> int:
	var lead := int(frame.lead)
	if lead >= 0 and notes.has(lead) and frame.pick > 0 and frame.pick != _presence_pick \
			and (frame.attack_lead or frame.model_lead or frame.prior_lead == lead) \
			and frame.origin > 0 and frame.origin <= frame.host and frame.host - frame.origin <= .100:
		var wall := probe.host_to_ticks_usec(frame.origin)
		if wall >= _input_wall_floor and wall > _presence_award_wall: return wall
	var edge_midi := int(_fast_edge.get("midi", -1))
	if lead in [-1, edge_midi] and notes.has(edge_midi) and confirmed.has(edge_midi) and _presence_repick(frame, edge_midi):
		return probe.host_to_ticks_usec(float(_fast_edge.estimated_host_seconds))
	return -1


# At a fast change, the next pitch can be closer in time even though the
# player picked the preceding one. Only resolve the immediate boundary.
func _late_single_owner(nearest: Array[Dictionary], tick: int, frame: Dictionary) -> Array[Dictionary]:
	if waiting_for_input or nearest.size() != 1: return nearest
	if tick >= int(nearest[0].due_usec) and (nearest[0].get("attack_required", true) or nearest[0].get("slide_origin_id") == null): return nearest
	if frame.lead < 0 or nearest[0].has("score_chord"): return nearest
	# The next written tie has the same MIDI but owns no pick of its own.
	if frame.lead == nearest[0].midi and not nearest[0].get("continuous_tie", false): return nearest
	if not (frame.attack_lead or frame.model_lead or frame.prior_lead == frame.lead): return nearest
	if frame.pick <= 0 or frame.pick == _presence_pick or frame.origin <= 0 or frame.origin > frame.host or frame.host - frame.origin > .100: return nearest
	var index := target_notes.find(nearest[0])
	if index <= 0: return nearest
	var prior := target_notes[index - 1]
	if tick >= int(nearest[0].due_usec) and nearest[0].slide_origin_id != prior.get("source_note_id"): return nearest
	if not _pending_manual_attack(prior) or prior.has("score_chord") or prior.midi != frame.lead: return nearest
	if tick < prior.due_usec or tick > _late_ownership_end_usec(index - 1): return nearest
	if index > 1 and target_notes[index - 2].due_usec == prior.due_usec: return nearest
	var candidate: Array[Dictionary] = [prior]
	return candidate if _presence_group(candidate) else nearest


# Only contiguous, explicitly linked single voices can be carried without
# another attack. A small written vibrato does not split a held note.
func _plain_tie(note: Dictionary, prior: Dictionary) -> bool:
	if not _target_presence or not _is_tie_extension(note) or note.get("attack_required", true): return false
	if prior.is_empty() or note.has("score_chord") or prior.has("score_chord"): return false
	if note.get("score_assist", false) or not note.get("pitch_required", true) or note.get("carry_in", false): return false
	if note.get("tie_origin_id") == null or note.tie_origin_id != prior.get("source_note_id"): return false
	if note.midi != prior.midi or note.string != prior.string or note.get("staff_id", 0) != prior.get("staff_id", 0) \
			or note.get("source_voice_index", 0) != prior.get("source_voice_index", 0): return false
	if not is_equal_approx(float(prior.beat) + float(prior.duration_beats), float(note.beat)): return false
	if note.has("_upward_bend_base") or note.get("slide_origin_id") != null or note.get("hammer_origin_id") != null: return false
	for mark in note.get("techniques", []):
		if mark not in ["tie", "vibrato"]: return false
	for point: Dictionary in note.get("pitch_curve", []):
		if absf(float(point.midi) - float(note.midi)) > .5: return false
	return true


# Recover sustain only. The original attack grade remains final. Require
# uninterrupted direct pitch from a pick within this chain, never model alone.
func _recover_tie_voice(note: Dictionary, origin: Dictionary, wall: int) -> bool:
	if not note.get("continuous_tie", false) or origin.is_empty() or _presence_frames.is_empty(): return false
	var last := _presence_frames[-1]
	if probe.host_to_ticks_usec(last.host) != wall or last.pick <= 0 or last.origin <= 0 or last.origin > last.host: return false
	var pick_wall := probe.host_to_ticks_usec(last.origin)
	if pick_wall < _input_wall_floor or _recognition_tick(pick_wall) < origin.due_usec - active_hit_window_ms * 1000: return false
	var newer := float(last.host)
	for i in range(_presence_frames.size() - 1, -1, -1):
		var row := _presence_frames[i]
		if row.lead != note.midi or row.pick != last.pick or row.margin < 0 or newer - row.host > row.hop * 1.5: break
		if last.host - row.host >= .060: return true
		newer = row.host
	return false


# A written tie continues the same voice. An old onset or its extra attack
# candidates must not force a second pick at the bar line.
func _continue_presence_tie(group: Array[Dictionary], confirmed: Array[int], tick: int, wall: int, session: String) -> bool:
	if tick < int(group[0].due_usec) or _now() < int(group[0].due_usec): return false
	var voices: Array[int] = []
	for note in group:
		if note.status not in ["pending", "carry"] or not _is_tie_extension(note) or note.get("attack_required", true) \
				or note.get("score_assist", false) or not note.get("pitch_required", true) or note.get("tie_origin_id") == null: return false
		if note.has("_upward_bend_base") or note.get("slide_origin_id") != null or note.get("hammer_origin_id") != null: return false
		var midi := int(note.midi)
		if not confirmed.has(midi) or voices.has(midi): return false
		if not note.get("continuous_tie", false):
			if note.status != "pending": return false
			for point: Dictionary in note.get("pitch_curve", []):
				if not is_equal_approx(float(point.midi), float(midi)): return false
		var origin := _legato_predecessor(note)
		if origin.get("source_note_id") != note.tie_origin_id or origin.midi != midi: return false
		if origin.get("status") != "hit" and not _recover_tie_voice(note, origin, wall): return false
		voices.append(midi)
	var continuous := bool(group[0].get("continuous_tie", false))
	if continuous and tick >= int(group[0].due_usec) + int(group[0].duration_usec): return false
	if not continuous: _presence_award_wall = wall
	for note in group:
		_award_note(note, "PERFECT", 0.0, _now())
		judged.emit({"id":note.id, "grade":"PERFECT", "reason":"sustain_continuation",
			"sustain_only":true, "recognition_path":"presence_tie", "timing_ms":0.0,
			"session_id":session, "onset_id":0, "onset_host_seconds":0.0, "input_wall_usec":wall,
			"midi":note.midi, "string":note.string, "fret":note.fret, "due_usec":note.due_usec})
	if not continuous:
		_finish_wait(group)
		_wait_evidence.clear()
		_refresh_target()
		_update_score_points(_now())
	changed.emit()
	return true


# A pull-off may follow a slide. The held target must replace its linked
# predecessor on this lane, never an unrelated ringing model candidate.
func _confirmed_legato_target(group: Array[Dictionary], frame: Dictionary, tick: int) -> bool:
	if group.size() != 1 or frame.lead < 0 or frame.prior_lead != frame.lead or not frame.model_lead: return false
	var note := group[0]
	if note.get("hammer_origin_id") == null or note.get("slide_origin_id") != null or note.has("score_chord") \
			or note.get("score_assist", false) or note.has("_upward_bend_base") or _attack_midi(note) != frame.lead: return false
	if tick < int(note.due_usec) - roundi(GOOD_MS * active_timing_scale * 1000): return false
	var prior := _legato_predecessor(note)
	if prior.get("status") != "hit" or _linked_hammer_pull_origin(note, prior) < 0: return false
	if frame.pick > 0 and frame.pick != _presence_pick and frame.origin > 0 and frame.origin <= frame.host \
			and frame.host - frame.origin <= .100 and probe.host_to_ticks_usec(frame.origin) > _presence_award_wall:
		return true
	for row: Dictionary in _presence_frames:
		if row.host < frame.host and row.lead == _attack_midi(prior) and row.margin >= 0:
			return true
	return false


var _guard_chord_tail := true
var _verify_pair_frets := true
var _judge_evidence_v1 := true

# A competing fret can briefly pass as the second voice of a dyad.
# Require a second observation of the disputed voice only.
func _ambiguous_pair(targets: Array[Dictionary], notes: Array[int], frame: Dictionary, prior: PackedInt32Array) -> bool:
	if not _verify_pair_frets or targets.size() != 2 or notes.size() <= 2: return false
	var first := _attack_midi(targets[0], notes)
	var second := _attack_midi(targets[1], notes)
	for midi: int in [first, second]:
		if frame.lead == midi or frame.prior_confirmed.has(midi) or prior.has(midi): continue
		if frame.confirmed.has(midi) and frame.get("worker", []).has(midi): continue
		for rival: int in [midi - 1, midi + 1]:
			if rival != first and rival != second and notes.has(rival): return true
	return false


# Match the tie break in _nearest_fast_group. A later string may arrive
# inside two beat windows while still belonging to the preceding beat.
func _chord_window_start(due: int) -> int:
	var opening := due - roundi(active_hit_window_ms * 1000)
	for note in target_notes:
		var previous := int(note.due_usec)
		if previous >= due: break
		if not note.get("score_assist", false):
			opening = maxi(opening, previous + ((due - previous) >> 1) + 1)
	return opening


# The public detector may hear a re-strum that never changed the native
# onset ID. Require a confirmed chord member within this slot, not merely
# a transient on some other string. The full chord must still be present.
func _fresh_chord_edge(frame: Dictionary, group: Array[Dictionary], notes: Array[int], confirmed: Array[int]) -> bool:
	var edge := int(_fast_edge.get("midi", -1))
	if frame.margin < 6.0 or not confirmed.has(edge) or not _presence_repick(frame, edge): return false
	var tick := _recognition_tick(probe.host_to_ticks_usec(_fast_edge.estimated_host_seconds))
	if tick < _chord_window_start(int(group[0].due_usec)) or not _wait_attack_allowed(group, tick): return false
	for note in group:
		if not note.get("score_assist", false) and _attack_midi(note, notes) == edge: return true
	return false


# Beating partials can cause an energy recovery on a sustained chord.
# Keep only the prior floor and pitches, never a chain of previous frames.
# These notes can veto a trigger but cannot supply a missing chord member.
func _chord_background(frame: Dictionary) -> Variant:
	if frame.pick <= 0 or frame.origin <= 0: return null
	var count := 0
	var level := 0.0
	var ringing: Array[int] = []
	for row in _presence_frames:
		if row.host >= frame.host: break
		if row.pick == frame.pick: return row.get("chord_background")
		if row.host >= frame.origin: continue
		if row.host < frame.origin - .060 or row.margin < 0: continue
		count += 1
		level += row.level
		for midi: int in row.notes:
			if not ringing.has(midi): ringing.append(midi)
	if count < 3 or ringing.size() < 2: return null
	return {"level": level / count, "notes": ringing}


# A second transient in the previous sweep can have an unused onset ID.
# A late worker must check the native frame it actually observed.
func _stale_chord_attack(frame: Dictionary, targets: Array[Dictionary], notes: Array[int], confirmed: Array[int]) -> bool:
	if not _guard_chord_tail or frame.pick <= 0 or frame.origin <= 0: return false
	var opening := _chord_window_start(int(targets[0].due_usec))
	if _fresh_chord_edge(frame, targets, notes, confirmed): return false
	var onset := _recognition_tick(probe.host_to_ticks_usec(frame.origin))
	if onset < opening:
		# Permit a sweep to straddle the boundary only if this stroke
		# actually completes the chord inside it, within retained history.
		if roundi((frame.host - frame.origin) * 1e6) > 100000: return true
		for row in _presence_frames:
			if row.host >= frame.host or row.pick != frame.pick or row.host < frame.origin: continue
			if _recognition_tick(probe.host_to_ticks_usec(row.host)) >= opening: break
			var complete := true
			for note in targets:
				var midi := _attack_midi(note, notes)
				if not row.notes.has(midi) and not row.get("worker", []).has(midi):
					complete = false
					break
			if complete: return true
	# Do not pre-empt the beat on a fluctuation of an already ringing
	# set. Use the onset time here: just waiting must never unlock it.
	if int(targets[0].due_usec) - onset <= roundi(GOOD_MS * active_timing_scale * 1000): return false
	if frame.get("chord_background") == null: return false
	if frame.level >= frame.chord_background.level + 2.0: return false
	var held := 0
	for note in targets:
		if frame.chord_background.notes.has(_attack_midi(note, notes)): held += 1
	# A damped recovery can briefly restore one weak partial.
	if frame.method == "damped_recovery" and held >= 2: return held >= targets.size() - 1
	return held == targets.size()


# A broadband attack can briefly cover the entire chord in one worker
# snapshot. During that transient, corroborate two distinct voices.
# The caller still requires the entire target in the current snapshot.
func _unconfirmed_strum(targets: Array[Dictionary], notes: Array[int], frame: Dictionary, prior: PackedInt32Array, witness: int) -> bool:
	if not frame.has("worker") or frame.pick <= 0 or frame.pick == _presence_pick: return false
	if frame.origin <= 0 or frame.host < frame.origin or frame.host - frame.origin > .020: return false
	var first := -1
	var distinct := false
	var supported := -1
	for note in targets:
		var midi := _attack_midi(note, notes)
		if first < 0: first = midi
		elif first != midi: distinct = true
		if not (frame.confirmed.has(midi) or frame.prior_confirmed.has(midi) or prior.has(midi) or witness == midi): continue
		if supported >= 0 and supported != midi: return false
		supported = midi
	return distinct


# A louder ringing string may own the lead. In that case require the
# model and two worker observations of the target from the same pick.
func _corroborated_single(frame: Dictionary, midi: int, prior: PackedInt32Array) -> bool:
	if frame.pick <= 0 or frame.pick == _presence_pick or frame.origin <= 0 or frame.host - frame.origin > .100: return false
	if frame.margin < 6.0 or frame.level < -42.0: return false
	return frame.confirmed.has(midi) and frame.has("worker") and frame.worker.has(midi) and (frame.lead < 0 or prior.has(midi))


# Only a new, unclaimed pick of the same plain single may replace a prior
# observation. Do not give the strum or chord routines a synthetic voice.
func _allow_held_wave(note: Dictionary, frame: Dictionary) -> bool:
	if frame.lead >= 0 or frame.pick <= 0 or frame.pick == _presence_pick: return false
	if frame.margin < 6 or frame.level < -42 or frame.origin <= 0: return false
	if frame.host < frame.origin or frame.host - frame.origin > .080: return false
	if not note.get("techniques", []).is_empty() or _is_tie_extension(note) or note.has("score_chord"): return false
	if frame.pick <= int(_wait_completed_onsets.get(frame.session, 0)) or frame.pick < int(_wait_rejected_before_onsets.get(frame.session, 0)): return false
	var start := probe.host_to_ticks_usec(frame.origin)
	if start < _input_wall_floor or start <= _presence_award_wall: return false
	var key := "%s/%d" % [frame.session, frame.pick]
	if _onset_groups.has(key) or _seen_onsets.has(key): return false
	var pick := {"session_id":frame.session, "onset_id":frame.pick, "discontinuities":frame.epoch,
		"onset_host_seconds":frame.origin, "onset_method":frame.method}
	if not _other_detector_attack(pick, [int(note.midi)], int(note.due_usec)).is_empty(): return false
	var tick := _recognition_tick(start)
	var owner := _fast_group(tick)
	return tick >= count_in_until and owner.size() == 1 and owner[0].id == note.id and _wait_attack_allowed(owner, tick)


func _query_presence(host: float, notes: Array[int], frame: Dictionary, confirmed: Array[int], prior_worker := PackedInt32Array(), witness := -1, partial_pick_wall := -1, partial_group_id := -1, held_wave := -1, current_evidence: Dictionary = {}) -> bool:
	var session := str(frame.session)
	if not follow_active or paused or not capture_active or calibrating or phase == "complete" or probe == null or not probe.clock_ready: return false
	var wall := probe.host_to_ticks_usec(host)
	var now := int(clock_usec.call())
	if wall < _input_wall_floor or wall > now + 1 or now - wall > 90000 or wall <= _presence_award_wall: return false
	var tick := _recognition_tick(wall)
	if tick < count_in_until or _now() < count_in_until: return false
	for note in target_notes:
		if note.due_usec > tick: break
		if note.status == "carry" and note.get("continuous_tie", false) and tick < note.due_usec + note.duration_usec:
			if _continue_presence_tie([note], confirmed, tick, wall, session): return true
	var group := _fast_group(tick)
	var attack_wall := _presence_attack_wall(frame, notes, confirmed)
	if attack_wall > 0:
		var pick_tick := _recognition_tick(attack_wall)
		var owner := _fast_group(pick_tick)
		if attack_wall == probe.host_to_ticks_usec(frame.origin):
			owner = _late_single_owner(owner, pick_tick, frame)
		var pick_midi := int(frame.lead) if frame.lead >= 0 else int(_fast_edge.get("midi", -1))
		if pick_tick >= count_in_until and owner.size() == 1 and _presence_group(owner) and _attack_midi(owner[0], notes) == pick_midi:
			group = owner
			tick = pick_tick
		else:
			attack_wall = -1
	elif partial_pick_wall > 0:
		# The caller checked that both clocks select the same written note.
		attack_wall = partial_pick_wall
		tick = _recognition_tick(attack_wall)
		if tick < count_in_until: return false
	if group.is_empty(): return false
	if partial_group_id >= 0 and int(group[0].id) != partial_group_id: return false
	if _is_tie_extension(group[0]):
		return _continue_presence_tie(group, confirmed, tick, wall, session)
	var linked := _confirmed_legato_target(group, frame, tick)
	if not linked and not _presence_group(group): return false
	if not _wait_attack_allowed(group, tick): return false
	# A repick outside the early window must not become a new hit just
	# because its ringing frame outlived the 100 ms attack lookup.
	var evidence := current_evidence if not current_evidence.is_empty() else (frame.get("integrated", {}) as Dictionary)
	var u23_frame := int(evidence.get("integrated_edge", 0))
	var self_owned := u23_frame > 0
	if (wait_mode or (self_owned and group.size() == 2)) and not linked and frame.pick > 0 and frame.pick != _presence_pick \
			and frame.origin > 0 and frame.origin <= host \
			and (group.size() > 1 or frame.lead == _attack_midi(group[0], notes)) \
			and not _origin42(group, _recognition_tick(probe.host_to_ticks_usec(frame.origin))):
		if _guard_chord_tail and group.size() > 1:
			if not _fresh_chord_edge(frame, group, notes, confirmed): return false
		elif not _presence_repick(frame, frame.lead):
			return false
	var due := int(group[0].due_usec)
	var timing := float(tick - due) / 1000.0
	var grade := grade_for(timing, active_timing_scale)
	if grade == "MISS": return false
	# Only ordinary, unspent, unlinked attacks can use the short clock.
	var u23_absent: Dictionary = evidence.get("u23", {})
	var u42_pairs: Dictionary = evidence.get("u42", {})
	var u44: Dictionary = evidence.get("u44", {})
	var u48: Array = evidence.get("u48", [])
	var step44 := float(evidence.get("integrated_step", 0))
	var step48 := step44
	var view: Array = frame.get("u15", [])
	var plain: bool = self_owned and not linked and view.size() == 5 and frame.margin >= 0
	for item in group:
		if not item.get("techniques", []).is_empty() or item.get("score_assist", false):
			plain = false
	var independently_attacked := false
	if plain:
		var fast_voice: Array = view[1]
		notes = notes.duplicate()
		confirmed = confirmed.duplicate()
		for item in group:
			var pitch15 := int(item.midi)
			if _reports_midi(view[4], pitch15) and not prior_worker.has(pitch15):
				return false
			if not _reports_midi(fast_voice, pitch15): continue
			if group.size() >= 3 and not _reports_midi(view[2], pitch15): continue
			if int(frame.ownership.get(str(pitch15), 0)) <= 0: continue
			if not notes.has(pitch15): notes.append(pitch15)
			if not confirmed.has(pitch15): confirmed.append(pitch15)
			if group.size() == 1 and _presence_pick < 0 and not _spent13.has(pitch15):
				independently_attacked = true
	var ready44 := false
	if plain and group.size() >= 2 and group.size() <= 6 and u44.size() >= group.size() and frame.pick > 0 and frame.pick != _presence_pick and frame.origin > 0 and frame.origin <= host and host - frame.origin <= .095 and step44 > 0:
		var earlier44 := -1
		var last44 := 2147483647
		var arrivals44 := {}
		for member44 in group:
			var pitch44 := int(member44.midi)
			var proof44: Array = u44.get(str(pitch44), [])
			if proof44.is_empty() or u23_absent.has(str(pitch44)) or _is_tie_extension(member44): break
			var age44 := int(proof44[0])
			if age44 < 1 or host - age44 * step44 < frame.origin: break
			arrivals44[pitch44] = proof44
			earlier44 = maxi(earlier44, age44)
			last44 = mini(last44, age44)
		if arrivals44.size() == group.size() and earlier44 > last44:
			var extra44 := -1
			var acceptable44 := true
			for m44 in arrivals44:
				var point44: Array = arrivals44[m44]
				if int(point44[0]) == last44 and not bool(point44[1]): acceptable44 = false
				if not notes.has(m44):
					if int(point44[0]) != last44 or extra44 >= 0: acceptable44 = false
					extra44 = int(m44)
			if acceptable44:
				ready44 = true
				if extra44 >= 0:
					notes.append(extra44)
					if not confirmed.has(extra44): confirmed.append(extra44)
	if not ready44 and plain and group.size() >= 2 and group.size() <= 6 and u48.size() == 2 and step48 > 0 and frame.pick > 0 and frame.pick != _presence_pick and frame.origin > 0 and frame.origin <= host and host - frame.origin <= .095:
		var tracked48: Dictionary = u48[0]
		var recent48: Dictionary = u48[1]
		var known48 := {}
		var separate48 := {}
		for member48 in group:
			var m48 := int(member48.midi)
			if u23_absent.has(str(m48)) or _is_tie_extension(member48): break
			var age48 := int(tracked48.get(str(m48), 0))
			if notes.has(m48) and age48 > 0 and host - age48 * step48 >= frame.origin:
				known48[m48] = true
			if recent48.has(str(m48)):
				separate48[m48] = true
		for m48 in separate48:
			var witnesses48 := known48.size() - int(known48.has(m48))
			if witnesses48 != group.size() - 1: continue
			var extra48 := int(not notes.has(m48))
			if extra48 > 0: notes.append(m48)
			if not confirmed.has(m48): confirmed.append(m48)
			ready44 = true
			break
	var targets: Array[Dictionary] = []
	for note in group:
		if note.get("score_assist", false): continue
		if note.status != "pending" or not notes.has(_attack_midi(note, notes)): return false
		targets.append(note)
	# A loud tail is still the same action after the beat. Require a new
	# attack for repeats, or a sustained change of lead for unpicked motion.
	var single := -1
	var used_wave := false
	if targets.size() == 1:
		single = _attack_midi(targets[0], notes)
		if not independently_attacked and not _quiet_presence(frame, single): return false
		if not independently_attacked and not linked and not _presence_repick(frame, single):
			if not confirmed.has(single): return false
			var moving: bool = frame.lead == single and (frame.prior_lead == single or frame.model_lead) and _presence_lead != single
			if _presence_pick >= 0 and (frame.pick == _presence_pick or frame.pick <= 0):
				if not moving: return false
			elif frame.origin > 0 and (frame.origin > frame.host or frame.host - frame.origin > .180):
				return false
			elif frame.lead == single:
				if not frame.model_lead and not frame.attack_lead and not frame.prior_confirmed.has(single): return false
			elif frame.lead >= 0 or not (frame.prior_confirmed.has(single) or prior_worker.has(single) or witness == single):
				if not _judge_evidence_v1 or not _corroborated_single(frame, single, prior_worker):
					if held_wave != single or group.size() != 1 or not _allow_held_wave(targets[0], frame): return false
					attack_wall = probe.host_to_ticks_usec(frame.origin)
					tick = _recognition_tick(attack_wall)
					timing = float(tick - due) / 1000.0
					grade = grade_for(timing, active_timing_scale)
					if grade == "MISS": return false
					partial_group_id = int(targets[0].id)
					used_wave = true
	elif frame.margin < 0 or _stale_chord_attack(frame, targets, notes, confirmed) or _ambiguous_pair(targets, notes, frame, prior_worker):
		return false
	elif _judge_evidence_v1 and _unconfirmed_strum(targets, notes, frame, prior_worker, witness):
		return false
	elif _presence_pick >= 0 and (frame.pick == _presence_pick or frame.pick <= 0):
		var transition := false
		for note in targets:
			var midi := _attack_midi(note, notes)
			if _presence_repick(frame, midi):
				transition = true
				break
			if not _presence_voices.has(midi) and frame.lead == midi and _presence_lead >= 0 and _presence_lead != midi:
				transition = true
				break
			if not _presence_voices.has(midi) and confirmed.has(midi) and frame.margin >= 6.0 and frame.lead in [-1, midi]:
				transition = true
				break
		if not transition: return false
	var u13_apply := self_owned and not linked and _presence_group(group)
	var u13_next := {}
	if u13_apply:
		var all_old := not targets.is_empty()
		var recycled := false
		for note in targets:
			var required := _attack_midi(note, notes)
			var identity := int(frame.get("ownership", {}).get(str(required), 0))
			var prior: Array = _spent13.get(required, [])
			if identity < 0 and not _presence_repick(frame, required):
				if prior.size() == 4 and prior[0] == session and prior[1] == frame.epoch and prior[2] < due and prior[3] == -identity:
					recycled = true
			else:
				all_old = false
			if identity != 0:
				u13_next[required] = [session, frame.epoch, due, absi(identity)]
		if recycled:
			return false
		if all_old:
			return false
	# Forecasts can cross threshold before the last string. During a
	# fresh stroke require a short track OR another complete observation
	# on the same unspent action. Never combine two incomplete sets.
	var pair42 := 0
	if plain and targets.size() == 2 and not u42_pairs.is_empty():
		var a42 := int(targets[0].midi)
		var b42 := int(targets[1].midi)
		var key42 := str(mini(a42, b42) * 128 + maxi(a42, b42))
		pair42 = int(u42_pairs.get(key42, 0))
	if plain and targets.size() == 2 and frame.pick > 0 and frame.origin > 0 and host - frame.origin < .036:
		var steady: Array = view[3]
		var transient := false
		for item in targets:
			if not _reports_midi(steady, int(item.midi)): transient = true
		if transient and not ready44:
			var stamp := [session, frame.epoch, targets[0].id, frame.pick]
			if u15_pending.get("stamp", []) != stamp or host - float(u15_pending.get("first", host)) > .024:
				u15_pending = {"stamp": stamp, "first": host, "edge42": u23_frame}
				return false
			if host - float(u15_pending.first) < .008:
				if pair42 <= 0 or u23_frame <= int(u15_pending.edge42) or host <= float(u15_pending.first):
					return false
				if u23_absent.has(str(targets[0].midi)) or u23_absent.has(str(targets[1].midi)):
					return false
	# Both modes check only the current packet. The old approval path
	# has succeeded. No pick, feedback or score has been consumed yet.
	if plain and targets.size() >= 2 and not u23_absent.is_empty():
		for proposed in targets:
			var pitch23 := int(proposed.midi)
			if u23_absent.has(str(pitch23)):
				return false
	# Remember a measured pick for a linked hammer/pull, or to keep its
	# damped tail from receiving credit for the following bend. A score
	# match or a model-only snapshot cannot establish pick ownership.
	var next_index := int(targets[0].score_index) + 1 if single >= 0 else _chart.size()
	var before_bend := next_index < _chart.size() and _chart[next_index].has("_upward_bend_base")
	if used_wave or (not linked and single >= 0 \
			and (before_bend or (_track_linked_pick and targets[0].get("hammer_destination_id") != null)) \
			and frame.get("single_attack", false) and frame.lead == single and frame.pick > 0 and frame.pick != _presence_pick \
			and frame.origin > 0 and frame.origin <= frame.host and frame.host - frame.origin <= .100 \
			and attack_wall > 0 and attack_wall == probe.host_to_ticks_usec(frame.origin)):
		_remember_awarded_attack({"session_id": session, "capture_session": session, "onset_id": frame.pick,
			"key": "%s/%d" % [session, frame.pick], "detector": "native", "epoch": frame.epoch,
			"onset_host_seconds": frame.origin, "low_legato_epoch": frame.low_epoch, "due_usec": due}, single)
	_presence_pick = frame.pick
	_presence_lead = single if single >= 0 else frame.lead
	_presence_voices = notes
	_presence_award_wall = wall
	_wait_evidence.clear()
	for note in targets:
		var heard := _attack_midi(note, notes)
		_award_note(note, grade, timing, _now() if wait_mode else tick + _active_offset_usec, heard)
		if is_same(note, targets[0]):
			last_heard = note_name(heard)
			_set_attack_timing(tick, due, true, -1)
			_record_hit_timing(timing, true, -1)
		judged.emit({"id": note.id, "grade": grade, "reason": "wait_correct" if wait_mode else "fast_correct",
			"recognition_path": "linked_presence" if linked else "target_presence", "session_id": session, "onset_id": 0, "onset_host_seconds": 0.0,
			"sample_host_seconds": host, "input_wall_usec": wall, "pick_wall_usec": attack_wall,
			"confirmation_ms": (now - attack_wall) / 1000.0 if attack_wall > 0 else -1.0, "present_midis": notes, "actual_midi": heard,
			"midi": note.midi, "fret": note.fret, "string": note.string, "due_usec": due, "timing_ms": timing, "input_ms": -1.0})
	# Both partial growth and waveform prediction have a known native attack.
	# Reserve it only after scoring this group, never on a rejected attempt.
	if partial_group_id >= 0:
		var key := "%s/%d" % [session, frame.pick]
		_track_wait_onset(key, partial_group_id)
		_onset_groups[key] = _attack_group(group[0])
		_complete_wait_onset(session, frame.pick)
	if self_owned:
		_spent13.clear()
		u15_pending.clear()
		for note in targets:
			var credited := _attack_midi(note, notes)
			if note.status == "hit" and u13_next.has(credited):
				_spent13[credited] = u13_next[credited]
	_emit_chord_judgment(chord_feedback_group(targets[0]), grade, timing, "presence/%d" % wall)
	if waiting_for_input and attack_wall > 0:
		_wait_evidence[int(targets[0].id)] = {"onset_host_seconds": attack_wall / 1e6 + probe.clock_offset_seconds}
	_finish_wait(targets)
	last_grade = grade
	last_judgement = grade
	judgement_until_usec = _now() + 500000
	_refresh_target()
	_update_score_points(_now())
	changed.emit()
	return true


func handle_joint_pitch_set(lane: int, event: Dictionary) -> void:
	if awaiting_start_backing: return
	if lane != source or not joint_pitch_sets_enabled or not polyphonic_witness_enabled or not fast_routes_enabled: return
	if event.get("integrated_pulse", false):
		_voice_pulse(event)
		return
	if event.get("presence_snapshot", false):
		_companion_presence(event)
		return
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
	if _polyphonic_capture_clock and _dyad_closed_gate.get("session") == session and _dyad_closed_gate.get("epoch") == epoch \
			and origin <= float(_dyad_closed_gate.at): return
	var inside := int(event.get("rival_inside", 0))
	if not (origin > 0 and (origin <= sample if inside else origin < sample) and sample <= pcm and pcm <= decision and decision <= now + .000001 and now - sample <= .090): return
	var native_sample := float(latest.get("sample_host_seconds", 0))
	var native_origin := float(latest.get("onset_host_seconds", 0))
	# Independent producers can deliver adjacent PCM frontiers in either order.
	# Only use native evidence already delivered for this attack, at its later clock.
	if not inside and (absf(native_sample - sample) > .030 or native_sample > now + .000001 or native_origin > sample): return
	var wall := probe.host_to_ticks_usec(origin)
	var delta := _polyphonic_capture_delta(wall, session, epoch)
	var tick := _recognition_tick(wall) + delta
	var group := _fast_group(tick)
	if inside:
		if not event.get("stream_expert", false) or group.is_empty() or wall < _input_wall_floor: return
		var expiry := minf(sample + 13 * 236.0 / 44100, origin + 16 * 236.0 / 44100)
		if expiry <= now: return
		if _fresh_pairs.size() >= 64: _fresh_pairs.pop_front()
		_fresh_pairs.append({"inside": inside, "others": event.onset_notes, "origin": origin,
			"until": expiry, "session": session, "epoch": epoch, "target": group[0].id,
			"floor": _input_wall_floor})
		return
	var exact_small: bool = event.get("stream_expert", false) == true and group.size() in [1, 2] and event.onset_notes.size() == group.size()
	if group.size() == 2 and not exact_small:
		_try_joint_dyad_tail(group, event, latest, delta)
		return
	if (group.size() < 3 and not exact_small) or group.size() > 6 or _staggered_feedback_group(group): return
	if exact_small:
		if not _notated_arpeggio_key(group[0]).is_empty(): return
		if group.size() == 2 and _has_rapid_dyad_repeat(group, _plain_public_notes(group)): return
	if not group.all(func(note: Dictionary) -> bool: return note.status == "pending") and _wait_omitted_attack.is_empty(): return
	var played: Array[int] = []
	played.assign(event.get("onset_notes", []))
	var wanted := _plain_public_notes(group)
	if group.size() >= 4 and int(group[0].id) == _point_group and session == _point_session \
			and wanted.size() == group.size():
		_sweep_present.assign(latest.get("active_midis", []))
		_joint_strum = event if played.size() >= 3 and played.all(wanted.has) else {}
	# Finishing a wait shifts future beats. A revision of the same strum
	# must still use the capture clock that admitted its original voices.
	var earliest := int(group[0].due_usec) - 50000
	if tick < earliest:
		var pending := _wait_omitted_attack
		if not _joint_revision_clock or pending.is_empty() or not group.has(pending.notes[0]): return
		if wall - _active_offset_usec - int(pending.capture_shift) < earliest: return
	if played.size() != group.size() or wanted.size() != played.size() or not wanted.all(played.has): return
	if absf(origin-native_origin) <= .030 and (FastAttack.has_established_rival(latest, wanted, _public_dyad_route.has_rival_edge)
			or FastAttack.has_strong_contradiction(latest, wanted, origin, false)):
		if not _joint_exact_row_enabled or not _joint_exact_row(latest, wanted, origin, decision): return
	var packet := event.duplicate()
	packet["joint_revisits_omission"] = _joint_revisits_omission(group, origin, sample)
	packet.sample_host_seconds = maxf(sample, native_sample)
	packet["recognition_measured"] = true
	packet["detector"] = "joint_pitch_set"
	var alias := _polyphonic_native_alias(latest, session, epoch, origin, int(group[0].id), delta)
	if alias > 0: packet["native_onset_alias"] = alias
	if tick < earliest:
		_recover_omitted_fit(packet, played, "public_attack", false)
		return
	_accept_fast_group(group, packet, played, "public_attack", false, delta)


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
	var wall := probe.host_to_ticks_usec(origin)
	var tick := wall - _active_offset_usec - _wait_shift_usec
	var group := _fast_group(tick)
	var delta := 0
	if _adjacent_single_rise and not voice_attack and wait_mode and not waiting_for_input and not group.is_empty() \
			and group[0].status == "hit" and float(event.get("start_probability", 0.0)) >= .8:
		var midi := int(event.get("midi", -1))
		# SoundShed timestamps its analysis hop. Both the calibrated rise and
		# that hop must select the same single note on the capture clock.
		var epoch := int(event.get("discontinuities", 0))
		var calibrated := wall - 25000
		var shift := _polyphonic_capture_delta(calibrated, str(event.session_id), epoch, 0, midi)
		if shift > 0 and _dyad_closed_gate.get("session") == event.session_id and _dyad_closed_gate.get("epoch") == epoch \
				and calibrated <= probe.host_to_ticks_usec(float(_dyad_closed_gate.at)): return
		if shift > 0:
			var next := _nearest_fast_group(tick + shift)
			if next.size() == 1 and next[0].id == _next_wait_group(true)[0].id:
				delta = shift
				tick += delta
				group = next
	if _sweep_enabled and not voice_attack: _observe_sweep(event, group)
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
		var alias := _polyphonic_native_alias(_fast_latest_pitch, str(event.session_id), int(event.get("discontinuities", 0)), origin, chord_group, delta)
		if alias > 0: edge["native_onset_alias"] = alias
		_try_single_rise(edge, true, delta)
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


func _polyphonic_native_alias(pitch: Dictionary, session: String, epoch: int, origin: float, chord_group: int, capture_delta := 0) -> int:
	if str(pitch.get("session_id", "")) != session or int(pitch.get("discontinuities", -1)) != epoch: return 0
	if pitch.get("onset_method", "") not in ["energy_rise", "band_novelty"]: return 0
	var native_origin := float(pitch.get("onset_host_seconds", 0.0))
	if not is_finite(native_origin) or native_origin <= 0.0 or origin < native_origin or origin - native_origin > 0.090: return 0
	var wall := probe.host_to_ticks_usec(native_origin)
	var tick := wall - _active_offset_usec - _wait_shift_usec
	var native_group := _nearest_fast_group(tick + capture_delta) if capture_delta > 0 else _fast_group(tick)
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
func _try_single_rise(edge: Dictionary, companion := false, capture_delta := 0) -> bool:
	if edge.is_empty() or not follow_active or calibrating or practice_mode == "calibration" or probe == null or not probe.clock_ready or _now() < count_in_until: return false
	if edge.session_id != probe.score_point_session() or _pitch_sources.is_older_epoch(str(edge.session_id), int(edge.get("discontinuities", 0))): return false
	var source_host := float(edge.source_host_seconds)
	var origin := float(edge.estimated_host_seconds)
	if clock_usec.call() - probe.host_to_ticks_usec(source_host) > 100000: return false
	var group := _fast_group(probe.host_to_ticks_usec(origin) - _active_offset_usec - _wait_shift_usec + capture_delta)
	# A late confirmation can move the wait clock behind the player's next
	# pick. Only the next pending slot can use it, subject to the usual floor.
	if wait_mode and _wait_shift_usec > 0 and group.size() == 1 and group[0].status == "hit":
		group = _next_wait_group()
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
	var witnesses := _public_dyad_route.nearby(str(edge.session_id), epoch, origin, source_host, .000001, _fast_floor_host(group, true, capture_delta))
	if companion: packet["companion_attack"] = true
	if not _accept_fast_group(group, packet, wanted, "public_attack", false, capture_delta): return false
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


# A bass string may already be ringing when the player strikes the upper
# chord. Require a new attack on the defining tones plus independent bass
# presence in the current spectrum. Never mint another bass onset.
func _ringing_bass(group: Array[Dictionary], pitch: Dictionary, plan: Dictionary, wanted: Array[int]) -> bool:
	if not _sweep_enabled or group.size() < 4 or plan.is_empty() or plan.has("alternate_midis"): return false
	if not group.all(func(note: Dictionary) -> bool: return note.status == "pending"): return false
	if not pitch.get("recognition_measured", false) or pitch.get("onset_notes", []).size() < 2: return false
	if not plan.technique_midis.is_empty() or _plain_public_notes(group) != wanted or not _wait_omitted_attack.is_empty(): return false
	var origin := float(pitch.onset_host_seconds)
	var sample := float(pitch.sample_host_seconds)
	if not (sample - origin >= .035 and sample - origin <= .110): return false
	var age := float(clock_usec.call()) / 1e6 + probe.clock_offset_seconds - sample
	if age < -.000001 or age > .090 or not pitch.get("noise_gate", {}).get("gate_open", false): return false
	var model: Dictionary = pitch.get("causal_model", {})
	var row := float(model.get("source_end_host_seconds", 0))
	if model.get("silent", true) or not (origin < row and sample - .040 <= row and row <= sample): return false
	var bass := int(plan.bass)
	var played: Array[int] = []
	played.assign(pitch.onset_notes)
	if played.has(bass) or not played.all(wanted.has) or played.min() == played.max(): return false
	if PackedInt32Array(model.get("rejected_harmonic_midis", [])).has(bass): return false
	if not played.any(func(m: int) -> bool: return (m - bass) % 12 in [3, 4]): return false
	var active: Array[int] = []
	var present: Array[int] = []
	active.assign(pitch.get("active_midis", []))
	present.assign(model.get("present_midis", []))
	var heard := wanted.filter(func(m: int) -> bool: return active.has(m) and present.has(m))
	if not heard.has(bass) or heard.size() < 4 or not played.all(heard.has): return false
	if not active.all(wanted.has) or FastAttack.has_established_rival(pitch, wanted, _public_dyad_route.has_rival_edge): return false
	return _accept_fast_group(group, pitch, played, "ringing_bass", true, 0, bass)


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
	if _ringing_bass(group, pitch, plan, wanted): return true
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


func _fast_floor_host(group: Array[Dictionary], use_extended_anchor := true, capture_delta := 0) -> float:
	var due := int(group[0].due_usec)
	var early_usec := roundi(GOOD_MS * active_timing_scale * 1000)
	var floor_host := float(due + _wait_shift_usec - capture_delta + _active_offset_usec - early_usec) / 1e6 + probe.clock_offset_seconds
	if _wait_shift_usec > capture_delta:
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
	var identity := "spectral_repick" if path in ["joint_strum", "sweep"] else path
	var session := capture if native_id else "%s/%s/%d" % [capture, identity, epoch]
	var onset := int(packet.get("onset_id", 0)) if native_id else roundi(origin * 1e6)
	var evidence := {"session_id": session, "capture_session": capture, "epoch": epoch, "detector": path,
		"onset_host_seconds": origin, "onset_id": onset, "key": "%s/%d" % [session, onset]}
	if path == "public_attack" and packet.get("companion_attack", false): evidence.detector = "companion_attack"
	if path == "public_attack" and packet.get("detector") in ["voice_attack", "joint_pitch_set"]: evidence.detector = packet.detector
	if path in ["single_point_attack", "public_attack", "aligned_dyad"] and packet.has("native_onset_alias"):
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


# A smaller fast proposal must not hide a separately picked voice. Check
# only evidence already available for this strum. The normal route stays open.
func _has_confirmed_strum_extra(evidence: Dictionary, wanted: Array[int], group_id: int, floor_host: float) -> bool:
	var recent := _fast_latest_pitch
	if recent.get("session_id", "") != evidence.capture_session or int(recent.get("discontinuities", -1)) != int(evidence.epoch): return false
	if not recent.get("recognition_measured", false) or recent.get("attack_revision_only", false): return false
	var origin := float(recent.get("onset_host_seconds", 0.0))
	var frontier := float(recent.get("sample_host_seconds", 0.0))
	var now := float(clock_usec.call()) * .000001 + probe.clock_offset_seconds
	if not (origin >= floor_host and absf(origin - float(evidence.onset_host_seconds)) <= .045
			and frontier >= origin and frontier <= now + .000001 and now - frontier <= .030
			and float(recent.get("decision_host_seconds", INF)) <= now + .000001): return false
	var model: Dictionary = recent.get("causal_model", {})
	var row := float(model.get("source_end_host_seconds", 0))
	if not (row > origin and row <= frontier + .000001 and frontier - row <= .040): return false
	var confirmed := PackedInt32Array(recent.get("onset_notes", []))
	var active := PackedInt32Array(recent.get("active_midis", []))
	var present := PackedInt32Array(model.get("present_midis", []))
	for edge in _public_dyad_route.scoped_chord_witnesses(evidence.capture_session, evidence.epoch, group_id, origin, now, now, floor_host):
		var rival := int(edge.midi)
		if wanted.has(rival) or float(edge.support) < .85: continue
		if not (confirmed.has(rival) and active.has(rival) and present.has(rival)): continue
		# A bass doubling can ring under the next strum. Leave its ownership
		# to normal scoring instead of vetoing the upper voicing here.
		if rival < wanted.min() and wanted.has(rival + 12): continue
		return true
	return false


# A valid voicing earns one group grade. Retain the exact observed strings
# for acoustic attribution, revisions and hold tracking.
# A rival packet can only delay a new fast acceptance on the same pick.
# Never revoke a grade or treat a nearby bin or octave as an extra string.
func _fresh_competitor(wanted: Array[int], evidence: Dictionary, target: int) -> bool:
	var now := float(clock_usec.call()) / 1e6 + probe.clock_offset_seconds
	for i in range(_fresh_pairs.size() - 1, -1, -1):
		var pair := _fresh_pairs[i]
		if now >= pair.until or pair.floor != _input_wall_floor:
			_fresh_pairs.remove_at(i)
			continue
		if pair.target != target or pair.session != evidence.capture_session or pair.epoch != evidence.epoch: continue
		if not wanted.has(pair.inside) or absf(pair.origin - evidence.onset_host_seconds) > .045: continue
		for other in pair.others:
			var distinct := true
			for midi in wanted:
				var distance := absi(int(other) - midi)
				if distance == 1 or distance % 12 == 0:
					distinct = false
					break
			if distinct: return true
	return false


func _accept_fast_group(group: Array[Dictionary], packet: Dictionary, observed: Array[int], path: String, native_id: bool, capture_delta := 0, ringing_midi := -1) -> bool:
	if _presence_group(group): return false
	if not _wait_omitted_attack.is_empty() and _recover_omitted_fit(packet, observed, path, native_id): return true
	if group.is_empty() or observed.is_empty() or probe == null or not probe.clock_ready: return false
	var evidence := _fast_evidence(packet, path, native_id)
	var origin := float(evidence.onset_host_seconds)
	var due := int(group[0].due_usec)
	var sample := float(packet.get("sample_host_seconds", 0.0))
	var floor_host := _fast_floor_host(group, true, capture_delta)
	# A complete strum measured by both detectors can begin slightly before GOOD.
	# Keep its actual grade, the input floor and the ordinary hit window.
	if path == "joint_strum" and observed.size() == group.size():
		floor_host = maxf(floor_host - .020, float(_input_wall_floor) / 1e6 + probe.clock_offset_seconds)
	if origin <= 0 or origin < floor_host - 0.000001 or sample < origin: return false
	if path == "public_attack" and group.size() == 1:
		if _public_pitch_motion_enabled \
				and _public_pitch_motion.blocks_edge(evidence, packet, observed[0], _fast_latest_pitch, _attacked_midis): return false
		if _wait_early_public_witness_enabled and not _wait_public_witness(evidence, packet, due, observed[0]): return false
	# In the extra tempo window, the written waveform must grow at least as
	# strongly as the loudest competing pitch. Its ordinary window is unchanged.
	if path == "voicing_change" and float(packet.get("wave_score", 0.0)) < .50 \
			and origin < _fast_floor_host(group, false) - 0.000001: return false
	var wall := probe.host_to_ticks_usec(origin)
	var tick := _recognition_tick(wall) + capture_delta
	if not _wait_attack_allowed(group, tick): return false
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
	var sounding := observed
	if ringing_midi >= 0:
		sounding = observed.duplicate()
		sounding.append(ringing_midi)
	if not ChordVoicing.covers_attack(plan, wanted, sounding): return false
	if not _fresh_pairs.is_empty() and not plan.has("alternate_midis") and wanted.size() == group.size() \
			and _plain_public_notes(group) == wanted and _fresh_competitor(wanted, evidence, int(group[0].id)): return false
	if _strum_rival_enabled and wanted.size() >= 3 and wanted.size() < 6 and wanted.size() == group.size() \
			and not plan.has("alternate_midis") and not _staggered_feedback_group(group) and _plain_public_notes(group).size() == wanted.size():
		if _has_confirmed_strum_extra(evidence, wanted, int(group[0].id), floor_host): return false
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
			if _slide_tracker.pairs.span_for(group) > 0 and path == "acoustic_soft" \
					and float(packet.get("wave_score", 0)) < .35 \
					and float(recent.get("rms_db", -100)) < float(recent.get("noise_gate", {}).get("effective_db", -48)) + 6.0:
				return false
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
		if is_same(note, confirmed[0]):
			last_heard = note_name(observed[0])
			_set_attack_timing(tick, due, true, latency)
			_record_hit_timing(timing, true, latency)
		var result := {"id": note.id, "grade": grade, "reason": "wait_correct" if wait_mode else "fast_correct",
			"recognition_path": path, "onset_id": evidence.onset_id, "session_id": evidence.session_id,
			"capture_session_id": evidence.capture_session, "onset_host_seconds": origin, "input_wall_usec": wall,
			"onset_notes": observed, "actual_midi": _attack_midi(note, observed) if note.get("pitch_required", true) else -1,
			"midi": note.midi, "fret": note.fret,
			"string": note.string, "due_usec": note.due_usec, "timing_ms": timing, "input_ms": latency}
		if ringing_midi >= 0: result["ringing_midi"] = ringing_midi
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
		_wait_omitted_attack = {"capture_shift": _wait_shift_usec, "evidence": evidence, "wanted": wanted, "notes": omitted, "correct": correct,
			"native": native_id, "grade": grade, "timing": timing,
			"wrong": wrong, "skipped": skipped, "chart_revision": chart_revision, "input_floor": _input_wall_floor,
			"sample_floor": _pitch_sources.context_floor_for_capture(evidence.capture_session, evidence.epoch)}
	var feedback_group := chord_feedback_group(confirmed[0])
	if not _staggered_feedback_group(feedback_group) or not _onset_chord_plans.get(evidence.key, {}).get("chord_feedback_wrong", false):
		_emit_chord_judgment(feedback_group, grade, timing, evidence.key)
	_complete_wait_onset(evidence.session_id, evidence.onset_id)
	_finish_wait(confirmed)
	_wait_evidence.clear()
	last_grade = grade
	last_judgement = grade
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
		var phase_curve_deviation := 0.0
		for point: Dictionary in copy.get("pitch_curve", []):
			var curve_beat := float(point.get("beat", -1))
			var curve_midi := float(point.get("midi", -1))
			if not is_finite(curve_beat) or not is_finite(curve_midi) or curve_beat < 0 or curve_beat < previous_curve_beat or curve_beat > duration + 0.0001 or curve_midi < 0 or curve_midi > 127: return {}
			previous_curve_beat = curve_beat
			phase_curve_deviation = maxf(phase_curve_deviation, absf(curve_midi - float(midi)))
		if previous_curve_beat >= 0.0: copy["_phase_curve_deviation"] = phase_curve_deviation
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
func start_song(track: Dictionary, options: Dictionary = {}, prepared_notes: Dictionary = {}, backing_ready := true) -> bool:
	if not bool(track.get("playable", false)): return false
	var notes: Array[Dictionary] = []
	if prepared_notes.is_empty(): notes.assign(track.get("notes", []))
	var tempos: Array[Dictionary] = []
	tempos.assign(track.get("tempo_map", []))
	# Gate input before start_chart publishes the first count-in state.
	awaiting_start_backing = not backing_ready
	if not start_chart(notes, float(track.get("bpm", 120)), float(track.get("length_beats", 0)), false, true, tempos, int(track.get("beats_per_bar", 4)), float(track.get("start_beat", 0)), track, Callable(), options, prepared_notes):
		awaiting_start_backing = false
		return false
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
	_chart_seconds = local_beat_seconds(_loop_beats)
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
	_round_start_wall = count_in_until + _wait_shift_usec
	_round_start_bpm = bpm
	_round_tempo_changed = false
	chart_start_usec = count_in_until - roundi(local_beat_seconds(practice_start_beat) * 1000000)
	_chart_index = 0
	_cycle = 0
	_scheduled_all = _chart.is_empty()
	_round_normal_seconds = local_beat_seconds(_loop_beats) - local_beat_seconds(practice_start_beat)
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
	note["required_seconds"] = (local_beat_seconds(float(note["beat"]) + float(note["duration_beats"])) - local_beat_seconds(float(note["beat"]))) if bool(note.get("pitch_required", true)) else 0.0
	_reset_note_for_round(note)


func _reset_note_for_round(note: Dictionary) -> void:
	note.erase("voicing_omitted")
	note.erase("bucket_grade")
	note.erase("bucket_lead_id")
	note["attack_locked"] = false
	note["accepted"] = false
	note["sustain_closed"] = false


## Keep all four clicks. A load that crosses the downbeat holds just before
## the first target, even when readiness is observed in that same frame.
func hold_for_start_backing() -> bool:
	if not awaiting_start_backing or paused or _now() < count_in_until: return false
	return pause_follow(count_in_until - 1)


func end_backing_wait(resume_held: bool) -> bool:
	awaiting_start_backing = false
	return resume_held and paused and resume_follow()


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
	var old_tail_seconds := local_beat_seconds(_loop_beats) - local_beat_seconds(maxf(position, practice_start_beat))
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
	_chart_seconds = local_beat_seconds(_loop_beats)
	_round_normal_seconds += _chart_seconds - local_beat_seconds(maxf(position, practice_start_beat)) - old_tail_seconds
	var relative_seconds := position * 60.0 / bpm if position < 0 else local_beat_seconds(position)
	if _looping and position >= 0:
		var cycle := int(floor(position / _loop_beats))
		relative_seconds = cycle * _chart_seconds + local_beat_seconds(position - cycle * _loop_beats)
	chart_start_usec = frozen - roundi(relative_seconds * 1000000)
	if preparing:
		count_in_until = frozen + roundi(preparation_beats_left * 60000000.0 / count_in_tempo())
		_round_start_wall = count_in_until + _wait_shift_usec
		_round_start_bpm = bpm
		chart_start_usec = count_in_until - roundi(local_beat_seconds(practice_start_beat) * 1000000)
	else:
		if not is_equal_approx(ratio, 1.0): _round_tempo_changed = true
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
	_round_start_wall += elapsed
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


func local_beat_seconds(beat: float) -> float:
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
	return chart_start_usec + int(round((cycle * _chart_seconds + local_beat_seconds(local)) * 1000000))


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
	var interval := local_beat_seconds(_attack_spacing_beats[after]) - local_beat_seconds(_attack_spacing_beats[before])
	return Score.speed_weight(interval)


func _is_tie_extension(note: Dictionary) -> bool:
	if note.has("tie_continuation"): return bool(note["tie_continuation"])
	return note.get("techniques", []).has("tie") and not bool(note.get("attack_required", true))


func _refresh_score_budget() -> void:
	var prior: Dictionary = {}
	for note in _chart:
		note["continuous_tie"] = _plain_tie(note, prior)
		note["tie_head"] = false
		if note.continuous_tie and not prior.continuous_tie and not prior.has("_upward_bend_base"):
			prior["tie_head"] = true
		prior = note
	_round_budget = ScoreBudget.measure(_chart, _score_chord_members, _technique_bonus, local_beat_seconds)


func target_sustain_seconds(note: Dictionary) -> float:
	return ScoreBudget.target_seconds(note, _chart, _score_chord_members, local_beat_seconds)


func scoring_snapshot() -> Dictionary:
	return {"version": Score.SCORE_VERSION, "attack_base": Score.ATTACK_BASE,
		"attack_target_count": _round_budget.attack_targets,
		"technique_points_per_event": Score.TECHNIQUE_POINTS,
		"technique_points": technique_points, "technique_completed": _technique_bonus.completed_count(),
		"technique_opportunities": _round_budget.technique_opportunities,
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


func set_visible_horizon(seconds: float) -> void:
	scroll_horizon_s = seconds
	_schedule(_now())


## The visible history ends at the first live note, or at the scheduling
## cursor during a rest longer than the lookahead. Do not synthesize a note.
func first_live_score_index() -> int:
	return _chart_index if target_notes.is_empty() else int(target_notes[0].score_index)


func first_live_cycle() -> int:
	if target_notes.is_empty(): return _cycle
	return floori(float(target_notes[0].beat) / _loop_beats) if _looping else 0


func first_live_target_id() -> int:
	return _next_id if target_notes.is_empty() else int(target_notes[0].id)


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
	var now := _now()
	var stop := clampf(beat_at_time(now), practice_start_beat, _loop_beats)
	var playing_song := follow_active and not _song_notes.is_empty()
	var wall_end := 0
	if playing_song:
		# Ignore the final grading grace period and any frame overshoot at a loop.
		wall_end = int(clock_usec.call()) if waiting_for_input else mini(now, time_at_beat(_loop_beats)) + _wait_shift_usec
	var budget := _round_budget
	if reached_only or wait_mode or loop_enabled:
		budget = ScoreBudget.measure(_chart, _score_chord_members, _technique_bonus, local_beat_seconds,
			stop, now >= count_in_until)
	var result := {"score": score, "score_max": budget.score_max, "best_combo": best_combo,
		"score_version": Score.SCORE_VERSION, "score_exact": _score_exact, "score_good_reference": budget.good_reference,
		"technique_points": technique_points, "technique_completed": _technique_bonus.completed_count(),
		"technique_opportunities": budget.technique_opportunities,
		"performance_percent": Score.performance_percent(_score_exact, budget.good_reference),
		"hit_percent": Score.completion_percent(_score_correct, budget.gradeable_count),
		"sustain_percent": Score.completion_percent(_held_seconds, budget.required_seconds),
		# The legacy onset diagnostic always reports against the whole round.
		"attack_judgment_percent": Score.judgment_percent(_judgment_multiplier_sum, _round_budget.attack_targets),
		"held_seconds": _held_seconds, "required_seconds": budget.required_seconds}
	if playing_song:
		result["played_seconds"] = maxf(0.0, (wall_end - _round_start_wall) / 1000000.0)
		result["round_bpm_start"] = _round_start_bpm
		result["round_tempo_changed"] = _round_tempo_changed
	result.merge({"wait_mode": wait_mode, "loop_enabled": loop_enabled, "loop_round": loop_round,
		"partial_song": practice_start_beat > _song_start + 0.0001 or _loop_beats < _song_end - 0.0001, "start_beat": practice_start_beat, "end_beat": _loop_beats,
		"position_beat": stop, "correct": _score_correct, "wrong": _score_wrong, "missed": _score_missed, "skipped": _score_skipped})
	if wait_mode:
		var elapsed_wait := _wait_total_usec
		if waiting_for_input: elapsed_wait += maxi(0, int(clock_usec.call()) - _wait_started_wall)
		var normal := maxf(0, _round_normal_seconds - (local_beat_seconds(_loop_beats) - local_beat_seconds(stop)))
		var waited := float(elapsed_wait) / 1000000.0
		result.merge({"wait_seconds": waited, "normal_seconds": normal, "attack_groups": budget.attack_targets,
			"accuracy_percent": Score.completion_percent(_score_correct, _score_correct + _score_missed + _score_wrong)})
		if budget.required_seconds <= 0: result["sustain_percent"] = -1.0
		result.merge(Score.fluency(waited, normal, _score_wrong, budget.attack_targets, _held_seconds, budget.required_seconds))
	return result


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
		note["status"] = "carry" if note.get("carry_in", false) or note.get("continuous_tie", false) else "pending"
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
	if awaiting_start_backing or pitch.get("integrated_blocked", false): return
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
	if current_sample: _observe_presence(pitch, gate_open)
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
			_fresh_pairs.clear()
			_sweep_edges.clear()
			_sweep_present.clear()
			_joint_strum = {}
			_wait_omitted_attack.clear()
			if _single_point_attack_enabled: _single_point_attack.clear()
			_close_open_slide_in(not gate_calibrating)
			if not _pending_single_rise.is_empty() and float(_pending_single_rise.source_host_seconds) <= float(pitch.get("sample_host_seconds", 0.0)):
				_pending_single_rise = {}
			if not _fast_edge.is_empty() and float(_fast_edge.source_host_seconds) <= float(pitch.get("sample_host_seconds", 0.0)):
				_fast_edge = {}
				_public_dyad_route.clear()
			if (_public_dyad_wanted and _aligned_dyad_enabled) or (_polyphonic_capture_clock and joint_pitch_sets_enabled):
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
	if _target_presence and current_sample and follow_active and not _presence_frames.is_empty():
		var frame := _presence_frames[-1]
		# Use the immediate causal model while the aligned worker is alive.
		# Older helpers, unsupported rates or two missed frontiers restore all native sources.
		var recent := _last_fused_host > 0 and float(frame.host) >= _last_fused_host and float(frame.host) - _last_fused_host <= .024
		var instant: Array[int] = frame.fast if recent else frame.notes
		if frame.host == pitch.get("sample_host_seconds", 0.0):
			if _query_presence(frame.host, instant, frame, frame.confirmed): return
			if recent and _try_partial_confirmation(pitch, frame): return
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
	# Only timed calibration uses the raw measurement path. Its wait practice
	# must release the frozen beat when the requested string is played.
	if follow_active and (wait_mode or practice_mode != "calibration"):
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
					if not _audible_strike(pitch): return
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
	if not target_matches and (_expected_pitch_at(input_tick, midi) or _protected_input(input_tick, midi) \
			or _unconfirmed_high_bend_voice(target, pitch, midi) or _damped_bend_reuses_recent_voice(target, pitch, midi)):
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
	var latency := float(pitch.get("recognition_latency_ms", -1))
	_set_attack_timing(input_tick, int(target.due_usec), mapped, latency)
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
		_emit_chord_judgment(chord_feedback_group(target), last_grade, last_timing_ms, key)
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
		if native_origin > 0.0:
			if origin - native_origin <= .075:
				var picked := _attacked_midis(pitch)
				if not picked.is_empty() and not picked.has(midi): continue
			elif not pitch.get("onset_notes", []).is_empty() and not _single_pitch_transition.confirms_wait(pitch, midi):
				continue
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
		if _transient_residue_enabled and _single_pitch_transition.contested(pitch, midi): continue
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


func waiting_arpeggio() -> Array[Dictionary]:
	var waiting := waiting_targets()
	if waiting.is_empty() or _notated_arpeggio_key(waiting[0]).is_empty(): return []
	return _feedback_group_in(waiting[0], target_notes)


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
	if group.is_empty(): return
	var lead := group[0]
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
	var attempts: Dictionary = lead.get("chord_attempt_grades", {})
	var previous_key := onset_key
	# A score-slot MISS has no acoustic attempt. An owned positive result
	# may replace it, without consuming the score of a separate wrong play.
	if not attempts.has(onset_key) and Score.grade_multiplier(grade) > 0.0 and lead.get("bucket_grade", "") == "MISS":
		if attempts.get("", {}).get("grade", "") == "MISS": previous_key = ""
	var revising := attempts.has(previous_key)
	if lead.get("chord_feedback_resolved", false) and (not revising or previous_key != lead.get("bucket_onset_key", "")): return
	if not _post_chord_grade(lead, grade, onset_key, previous_key): return
	if grade == "WRONG":
		lead["chord_feedback_wrong"] = true
	elif staggered:
		for note in group: note["chord_feedback_resolved"] = true
	else:
		lead["chord_feedback_resolved"] = true
	var feedback := {"group_id": lead.id, "chart_revision": chart_revision, "due_usec": lead.due_usec,
		"grade": grade, "timing_ms": timing, "onset_key": onset_key}
	if revising:
		feedback["revision"] = true
		feedback["previous_onset_key"] = previous_key
	chord_judged.emit(feedback)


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
		_emit_chord_judgment(group, str(candidate.grade), float(candidate.timing_ms), str(candidate.onset))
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
	if not _wait_attack_allowed([target], int(coordinates.tick)) or not is_same(_open_slide_in_owner(int(coordinates.tick), attack_notes, target), target):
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
	var bend_ranges := {}
	for route in _bend_tracker.routes_for_display():
		if float(route.max_semitones) <= 0.0: continue
		var started := false
		for member: Dictionary in route.members:
			# A tied ordinary prefix stays exact. Once the written up-bend
			# starts, its continuation uses the same original fret's base.
			var explicit := BendPitchTracker.route_for(member)
			if not explicit.is_empty() and float(explicit.max_semitones) > 0.0: started = true
			if started:
				var base := float(route.base_midi)
				bend_ranges[_gesture_key(member)] = Vector2(base, base + float(route.max_semitones))
	for note in _chart:
		note.erase("_upward_bend_base")
		note.erase("_upward_bend_peak")
		if bend_ranges.is_empty(): continue
		var bounds: Vector2 = bend_ranges.get(_gesture_key(note), Vector2(-1.0, -1.0))
		if bounds.x < 0.0: continue
		note["_upward_bend_base"] = bounds.x
		note["_upward_bend_peak"] = bounds.y


func _bend_above_base(note: Dictionary, value: float) -> bool:
	# Allow a shallow bend and modest overshoot, never an unrelated high string.
	var base := float(note.get("_upward_bend_base", -1.0))
	return base >= 0.0 and is_finite(value) and value > base and value <= float(note._upward_bend_peak) + BEND_OVERSHOOT_SEMITONES


# A recovered tail or an isolated upper partial should not turn a rejected
# bend match into a penalty. An independently attacked wrong note still counts.
func _unconfirmed_high_bend_voice(note: Dictionary, pitch: Dictionary, midi: int) -> bool:
	if not note.has("_upward_bend_peak") or midi <= float(note._upward_bend_peak) + BEND_OVERSHOOT_SEMITONES: return false
	if not pitch.has("onset_candidates"): return false
	for voice: Dictionary in pitch.onset_candidates:
		if int(voice.get("midi", -1)) != midi or int(voice.get("onset_id", -1)) != int(pitch.get("onset_id", 0)): continue
		if voice.get("fundamental_growth", false) and voice.get("actual_partial_support", false): return false
	return true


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


# During a bend, spectral motion can briefly light up lower candidates.
# Only ignore a weak, short candidate once the measured base stands alone.
func _isolated_bend_base(note: Dictionary, pitch: Dictionary, extras: Array[int]) -> bool:
	if not note.has("_upward_bend_base") or not ChordVoicing.final_attack(pitch): return false
	var base := int(note._upward_bend_base)
	var model: Dictionary = pitch.get("causal_model", {})
	if not _bend_above_base(note, float(pitch.get("midi", -1)) + float(pitch.get("cents", 0)) / 100.0): return false
	for voices: Array in [pitch.onset_notes, pitch.get("active_midis", []), model.get("present_midis", [])]:
		if voices.size() != 1 or int(voices[0]) != base: return false
	var sample := float(pitch.get("sample_host_seconds", 0))
	var row := float(model.get("source_end_host_seconds", 0))
	if not pitch.get("pitch_stable", false) or model.get("silent", true) or not (sample - .040 <= row and row <= sample): return false
	if extras.size() > 2: return false
	var verified: Array[int] = []
	var level := -INF
	var noise := -INF
	for candidate: Dictionary in pitch.get("onset_candidates", []):
		if int(candidate.get("onset_id", -1)) != int(pitch.get("onset_id", 0)): continue
		var midi := int(candidate.get("midi", -1))
		if midi == base:
			level = float(candidate.get("level_db", -INF))
		elif extras.has(midi):
			if midi >= base or float(candidate.get("relative_energy", 1)) > .03 or float(candidate.get("support_ms", INF)) > 40: return false
			verified.append(midi)
			noise = maxf(noise, float(candidate.get("level_db", INF)))
	return extras.all(verified.has) and is_finite(level) and is_finite(noise) and level - noise >= 20.0


# A parallel detector can already own the pitch at the peak of the
# next bend. Distinguish a delayed report or a damping rebound from a
# separately plucked base, while preserving actual pre-bends.
func _damped_bend_reuses_recent_voice(note: Dictionary, pitch: Dictionary, midi: int) -> bool:
	if not note.has("_upward_bend_peak"): return false
	var method := str(pitch.get("onset_method", ""))
	if method not in ["damped_recovery", "band_novelty"]: return false
	var outside := _observed_attack_pitch(pitch, midi) > float(note._upward_bend_peak) + .65
	var rising := midi > int(note._upward_bend_base) and absf(_attack_pitch(note) - float(note._upward_bend_base)) <= .65
	if not outside and not rising: return false
	var capture := str(pitch.get("capture_session_id", pitch.get("session_id", "")))
	var epoch := int(pitch.get("discontinuities", 0))
	var origin := float(pitch.get("onset_host_seconds", 0.0))
	if capture.is_empty() or not is_finite(origin) or origin <= 0.0: return false
	var due := int(note.due_usec)
	var reused := false
	for prior in _wait_awarded_attacks:
		var elapsed := origin - float(prior.origin)
		if prior.session != capture or int(prior.epoch) != epoch or int(prior.due_usec) >= due: continue
		if elapsed < 0 or not prior.midis.has(midi): continue
		if method == "damped_recovery" and outside and elapsed <= .150:
			reused = true
			break
		if rising and prior.detector in ["public_attack", "treble_single"] \
				and elapsed <= (.085 if method == "band_novelty" else .500):
			reused = true
			break
	if not reused: return false
	var onset := int(pitch.get("onset_id", 0))
	var frontier := float(pitch.get("sample_host_seconds", 0.0))
	if onset <= 0 or not is_finite(frontier) or frontier < origin: return true
	for voice: Dictionary in pitch.get("onset_candidates", []):
		if int(voice.get("onset_id", 0)) != onset or int(voice.get("midi", -1)) != int(note._upward_bend_base): continue
		if not voice.get("fundamental_growth", false) or not voice.get("actual_partial_support", false) \
				or int(voice.get("growth_hops", 0)) < 2: continue
		var first := float(voice.get("first_observed_host_seconds", 0.0))
		var last := float(voice.get("last_observed_host_seconds", 0.0))
		if origin - 0.000001 <= first and first < last and last <= frontier + 0.000001: return false
	return true


func _matching_attack_midi(note: Dictionary, attacks: Array[int], pitch: Dictionary, claimed: Dictionary = {}) -> int:
	var heard := -1
	var nearest := INF
	var expected := _attack_pitch(note)
	for midi in attacks:
		if claimed.has(midi) or _damped_bend_reuses_recent_voice(note, pitch, midi): continue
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


# Overlapping bend ranges can make both strings prefer the same peak.
# If the second has no alternative, let the first use its other real voice.
func _matching_bend_hold(note: Dictionary, tick: int, claimed: Dictionary) -> int:
	var heard := _matching_sounding_midi(note, tick, claimed)
	if heard < 0 or not note.has("score_chord") or note.score_chord != note.score_index: return heard
	var pair := chord_feedback_group(note)
	if pair.size() != 2 or not pair[1].has("_upward_bend_base") or pair[1].due_usec != note.due_usec: return heard
	var other := pair[1]
	if other.get("sustain_closed", false) or tick >= other.due_usec + _sustain_offset(other) + other.duration_usec: return heard
	if _matching_sounding_midi(other, tick, claimed) != heard: return heard
	var used := claimed.duplicate()
	used[heard] = true
	if _matching_sounding_midi(other, tick, used) >= 0: return heard
	var alternative := _matching_sounding_midi(note, tick, used)
	return alternative if alternative >= 0 else heard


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


func _continuous_slide_pair(group: Array[Dictionary]) -> bool:
	if not _slide_tracker.pairs.links_target(group): return false
	for note in group:
		if not note.get("_accept_continuous_shift_slide", false) \
				or _slide_tracker.settled_transition(note, _pitch_sources.sample_usec).is_empty(): return false
	return true


func _pending_evidence_group(pitch: Dictionary, coordinates: Dictionary = {}) -> Array[Dictionary]:
	# A stopped score owns its next slot. While both transports are moving,
	# use the pick clock for attacks and the observation clock for legato.
	if coordinates.is_empty(): coordinates = _input_coordinates(pitch)
	var attack_tick := int(coordinates.pick_tick)
	var group := _fast_group(attack_tick)
	if int(coordinates.sample_wall) >= int(coordinates.pick_wall):
		var sounding := _fast_group(_recognition_tick(int(coordinates.sample_wall)), true)
		if _slide_tracker.pairs.links_target(sounding):
			if _slide_tracker.pairs.is_source(group, sounding) and _slide_tracker.pairs.observes_origin(group, _pitch_sources.sample_usec) \
					and group.all(func(n: Dictionary) -> bool: return n.status == "pending" and n.get("attack_required", true)):
				return group
			var earlier: Array[Dictionary] = []
			for target in sounding:
				var source := _legato_predecessor(target)
				if source.is_empty() or source.status != "pending" or not _slide_tracker.links_target(source): continue
				if _slide_tracker.settled_transition(source, _pitch_sources.sample_usec).is_empty(): continue
				earlier.append(source)
			if _slide_tracker.pairs.is_source(earlier, sounding): return earlier
			if _continuous_slide_pair(sounding):
				return sounding
		if sounding.size() == 1 and not sounding[0].get("attack_required", true):
			var origin := _pending_legato_attack(sounding[0], group, pitch, attack_tick)
			if not origin.is_empty(): return [origin]
		var settled_shift: bool = sounding.size() == 1 and sounding[0].get("_accept_continuous_shift_slide", false) \
			and _pitch_sources.packet_is_current(pitch, clock_usec) \
			and not _slide_tracker.settled_transition(sounding[0], _pitch_sources.sample_usec).is_empty()
		if settled_shift or sounding.any(func(n: Dictionary) -> bool: return not n.get("attack_required", true)):
			group = sounding
	var pending := group.filter(func(n: Dictionary) -> bool: return n.status == "pending")
	if pending.is_empty() and wait_mode and (correct > 0 or skipped > 0):
		# Keep collecting evidence for linked techniques between beats.
		return _next_wait_group()
	return pending


func _pending_legato_attack(landing: Dictionary, attack_group: Array[Dictionary], pitch: Dictionary, tick: int) -> Dictionary:
	# A short written link can start and reach its next score slot before the
	# first attack packet is ready. Give that pick to its still-pending origin.
	if waiting_for_input or not pitch.get("recognition_measured", false) or int(pitch.get("onset_id", 0)) <= 0: return {}
	var attacks := _attacked_midis(pitch)
	if attacks.size() != 1: return {}
	var heard := int(attacks[0])
	var origin := _legato_predecessor(landing)
	if origin.is_empty() or not _pending_manual_attack(origin) or not origin.get("pitch_required", true) or _attack_midi(origin) != heard: return {}
	if not (_is_tie_extension(landing) or (landing.get("slide_origin_id") != null and _slide_tracker.links_target(landing) \
			and landing.slide_origin_id == origin.get("source_note_id")) or _linked_hammer_pull_origin(landing, origin) >= 0): return {}
	var index := target_notes.find(origin)
	if index < 0 or tick > _late_ownership_end_usec(index) or absf(tick - int(origin.due_usec)) > active_hit_window_ms * 1000: return {}
	if not chord_feedback_group(origin).is_empty(): return {}
	for competitor in attack_group:
		if not is_same(competitor, origin) and _pending_manual_attack(competitor) and _attack_midi(competitor) == heard: return {}
	return origin


# An unspecified slide can overlap a plain note. Only a measured, final
# pick with the exact lead (including a same-pick correction) may take it.
func _exact_slide_neighbour(current: Dictionary, pitch: Dictionary, heard: int) -> bool:
	if not _resolve_open_slide_owner or not _can_follow_open_slide_in(current) or not _audible_strike(pitch): return false
	var onset := int(pitch.get("onset_id", 0))
	var host := float(pitch.get("sample_host_seconds", 0))
	var origin := float(pitch.get("onset_host_seconds", 0))
	if onset <= 0 or onset == _presence_pick or origin <= 0 or not pitch.get("recognition_final", false): return false
	for row in _presence_frames:
		if row.pick == onset and row.origin == origin and row.lead == heard and origin <= row.host and row.host <= host \
				and row.session == pitch.get("session_id") and row.epoch == pitch.get("discontinuities", 0) \
				and _quiet_presence(row, heard):
			return true
	return false


func _early_adjacent_attack(current: Dictionary, heard: int, tick: int) -> Dictionary:
	# A distinct measured pitch can identify an overlapping plain note
	# before it becomes the closest beat.
	if tick < int(current.due_usec) or _attack_pitch_matches(current, heard): return {}
	var index := target_notes.find(current) + 1
	if index >= target_notes.size(): return {}
	var following := target_notes[index]
	if tick >= int(following.due_usec) or int(following.due_usec) - tick > roundi(active_hit_window_ms * 1000): return {}
	for note: Dictionary in [current, following]:
		if note.has("score_chord") or not note.get("attack_required", true) or not note.get("pitch_required", true) \
				or note.get("score_assist", false): return {}
		if not note.get("techniques", []).is_empty():
			if not _resolve_open_slide_owner or not is_same(note, current) or not _can_follow_open_slide_in(note): return {}
	return following if _attack_pitch_matches(following, heard) else {}


func _input_coordinates(pitch: Dictionary) -> Dictionary:
	var host := float(pitch.get("onset_available_host_seconds", 0))
	var ready := probe != null and probe.clock_ready
	var mapped := ready and host > 0
	var received := int(pitch.get("received_usec", int(clock_usec.call())))
	var raw := probe.host_to_ticks_usec(host) if mapped else received
	var song_tick := raw - _wait_shift_usec
	# Calibration measures block availability. Gameplay can additionally
	# locate the pick inside the block, independently of the latest sample.
	var origin := float(pitch.get("onset_host_seconds", 0))
	var sample := float(pitch.get("sample_host_seconds", 0))
	var pick := probe.host_to_ticks_usec(origin) if ready and origin > 0 else raw
	return {"wall": raw, "raw": song_tick, "tick": _recognition_tick(raw), "mapped": mapped,
		"pick_wall": pick, "pick_tick": _recognition_tick(pick),
		"sample_wall": probe.host_to_ticks_usec(sample) if ready and sample > 0 else received}


func _set_attack_timing(input_tick: int, due: int, mapped: bool, latency: float) -> void:
	last_timing_ms = float(input_tick - due) / 1000.0
	last_raw_timing_ms = float(input_tick + _active_offset_usec - due) / 1000.0
	last_display_timing_ms = float(_now() - due) / 1000.0
	has_timing_result = true
	if last_timing_ms < 0: early += 1
	elif last_timing_ms > 0: late += 1
	last_measurement = {"note": last_heard, "input_ms": latency, "timing_mapped": mapped,
		"raw_timing_ms": last_raw_timing_ms, "timing_offset_ms": active_timing_offset_ms}
	if latency >= 0:
		recognition_times.append(latency)
		if recognition_times.size() > 100: recognition_times.pop_front()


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


func _post_chord_grade(lead: Dictionary, grade: String, onset_key := "", previous_key := "") -> bool:
	var attempts: Dictionary = lead.get("chord_attempt_grades", {})
	var prior: Dictionary = attempts.get(previous_key, {})
	var weight := float(lead.score_weight)
	var combo_index := -1
	if not prior.is_empty():
		var previous := str(prior.grade)
		var multiplier := Score.grade_multiplier(previous)
		if Score.grade_multiplier(grade) <= multiplier: return false
		if multiplier > 0.0:
			_score_correct -= 1
			_judgment_multiplier_sum -= multiplier
			_score_exact -= Score.onset_points(previous, weight)
		elif previous == "MISS": _score_missed -= 1
		elif previous == "WRONG": _score_wrong -= 1
		combo_index = int(prior.combo_index)
		attempts.erase(previous_key)
	attempts[onset_key] = {"grade": grade, "combo_index": _post_score_grade(grade, weight, combo_index)}
	lead["chord_attempt_grades"] = attempts
	lead["bucket_grade"] = grade
	lead["bucket_onset_key"] = onset_key
	var source := _chart[int(lead.score_index)]
	source["bucket_grade"] = grade
	source["bucket_lead_id"] = int(lead.id)
	source["attack_locked"] = true
	return true


func _credit_hit(target: Dictionary, grade: String) -> void:
	if wait_mode: _remember_wait_rewind_point(target)
	correct += 1
	if not target.has("score_chord") and not target.get("continuous_tie", false):
		_post_score_grade(grade, float(target.score_weight) if target.get("attack_scored", true) else 0.0)
	target["status"] = "hit"
	target["judgment"] = grade
	_chart[int(target["score_index"])]["attack_locked"] = true
	_chart[int(target["score_index"])]["accepted"] = true
	_score_exact += _technique_bonus.award_hit(int(target["score_index"])) * Score.TECHNIQUE_POINTS


func _award_note(target: Dictionary, grade: String, timing_ms: float, raw_input_tick: int, heard_midi := -1, defer_hold := false) -> void:
	if target.has("alternate_midis") and heard_midi >= 0: target["performed_midi"] = heard_midi
	_credit_hit(target, grade)
	target["timing_ms"] = timing_ms
	target["held_beats"] = 0.0
	if float(target.get("held_seconds", 0.0)) <= 0:
		target["sustain_cursor_usec"] = raw_input_tick
	if not defer_hold: _advance_sustain(_now())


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
	if lead.get("chord_feedback_resolved", false): return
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
			_emit_chord_judgment(group, "WRONG", float(attack_owner.timing_ms), key)
		return
	if all_same_attack or pitch.get("onset_evidence_complete", false):
		_emit_chord_judgment(group, str(attack_owner.judgment), float(attack_owner.timing_ms), key)
	else:
		# A final packet without the native evidence window can still be
		# revised. Give it the same deadline as the optional written strings.
		lead["chord_feedback_candidate"] = {"onset": key, "grade": attack_owner.judgment, "timing_ms": attack_owner.timing_ms}


func _feedback_for_rolled_chord(group: Array[Dictionary], attack_owner: Dictionary, pitch: Dictionary, key: String,
		onset: Dictionary, attacked: Array[int], final_packet: bool) -> void:
	var lead := group[0]
	if lead.get("chord_feedback_resolved", false) or onset.get("chord_feedback_wrong", false): return
	if _reject_rolled_rival(group): return
	var written: Array[int] = []
	for note in group:
		if note.get("pitch_required", true): written.append(_attack_midi(note))
	var heard: Array[int] = attacked.filter(written.has)
	var capture := str(pitch.get("capture_session_id", pitch.get("session_id", "")))
	var epoch := int(pitch.get("discontinuities", 0))
	if not final_packet:
		if pitch.get("attack_revision_only", false) or capture.is_empty() or heard.is_empty() or written.size() != group.size(): return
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
		_emit_chord_judgment(group, str(attack_owner.judgment), float(attack_owner.timing_ms), key)
		return

	var incomplete_history := bool(pitch.get("attack_revision_only", false)) and not bool(pitch.get("onset_evidence_complete", false))
	var valid := _allows_chord_extras(pitch, attacked, heard, written, not incomplete_history)
	if valid:
		onset["rolled_feedback_final"] = {"capture": capture, "epoch": epoch, "midis": heard}
		_emit_chord_judgment(group, str(attack_owner.judgment), float(attack_owner.timing_ms), key)
	else:
		onset["chord_feedback_wrong"] = true
		_emit_chord_judgment(group, "WRONG", float(attack_owner.timing_ms), key)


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
	var lead := group[0]
	if lead.get("chord_feedback_resolved", false) or not _has_rolled_rival(group): return false
	var native := _fast_latest_pitch
	var key := "%s/%d" % [native.get("session_id", ""), int(native.get("onset_id", 0))]
	if _onset_groups.get(key, "") == _attack_group(lead):
		var owner: Dictionary = _onset_chord_plans.get(key, {})
		if not owner.is_empty(): owner["chord_feedback_wrong"] = true
	if lead.get("bucket_grade", "") != "WRONG":
		_emit_chord_judgment(group, "WRONG", 0.0, key)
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
			or not is_zero_approx(float(predecessor.get("_phase_curve_deviation", 0.0))): return false
	var target := _attack_midi(note)
	var curved: bool = not note.get("pitch_curve", []).is_empty()
	if curved and (not note.get("techniques", []).has("vibrato") or note.get("techniques", []).has("bend") \
			or note.has("_upward_bend_base") or float(note.get("_phase_curve_deviation", INF)) > .26): return false
	if _phase_legato_short_vibrato and (not curved or absi(target - origin) > 3 \
			or int(note.due_usec) - int(predecessor.due_usec) > 130000): return false
	var witness: Dictionary = pitch.phase_legato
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
	if curved:
		var fine_midi := float(witness.get("fine_midi", NAN))
		var observed_tick := _now(probe.host_to_ticks_usec(end))
		if not is_finite(fine_midi) or absf(fine_midi - target_pitch_at(note, observed_tick)) > .40: return false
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
		if note.get("slide_origin_id") != null and not predecessor.is_empty() and predecessor.status == "hit":
			if _slide_tracker.has_short_slide(note, _pitch_sources.sample_usec) and _pitch_matches(note, target_tick):
				_bound_reason = "measured_fret_motion"
				return true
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


# Gate hold can outlast the impact. Check the level of the attack itself.
static func _audible_strike(pitch: Dictionary) -> bool:
	var gate: Dictionary = pitch.get("noise_gate", {})
	if not gate.get("gate_open", false) or gate.get("calibrating", false): return false
	var sample := float(pitch.get("sample_host_seconds", 0))
	var origin := float(pitch.get("onset_host_seconds", 0))
	if sample > 0 and origin > 0 and (sample < origin or sample - origin > .100): return false
	if not gate.has("effective_db") or not pitch.has("rms_db"): return true
	var floor_db := float(gate.effective_db)
	return float(pitch.rms_db) >= floor_db + 3.0 or float(pitch.get("peak", 0)) >= db_to_linear(floor_db + 12.0)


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
	# A final attack revision can arrive after the presence judgment.
	# Extras inside that target window are allowed, including after release.
	if _target_presence and _presence_group(_fast_group(input_tick)): return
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


func _expected_pitch_at(input_tick: int, midi: int, pitched_only := false, pending_pair: Array[Dictionary] = []) -> bool:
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
			# Waiting freezes the transport. The unplayed pair's advancing
			# curve cannot turn a third pitch into a valid bent note.
			var at := input_tick
			if pending_pair.size() == 2 and (note.id == pending_pair[0].id or note.id == pending_pair[1].id):
				at = start
			var sounding := float(note.performed_midi) if note.has("performed_midi") else target_pitch_at(note, at + _active_offset_usec)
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


# A current presence estimate can bridge a short dropout in an already hit
# voice. Never insert it into attack, tie, slide or shared sounding evidence.
func _sustain_voice(note: Dictionary, tick: int) -> bool:
	var direct := _pitch_matches(note, tick)
	if not _sustain_presence_enabled or not fast_routes_enabled or not note.has("score_chord"): return direct
	if note.status != "hit" or note.has("performed_midi") or note.has("alternate_midis"): return direct
	if not note.get("techniques", []).is_empty(): return direct
	var packet := _fast_latest_pitch
	var sample := float(packet.get("sample_host_seconds", 0))
	var onset := int(packet.get("onset_id", 0))
	if sample <= 0 or onset <= 0 or not packet.get("noise_gate", {}).get("gate_open", false): return direct
	if _pitch_sources.sample_usec != roundi(sample * 1e6): return direct
	if packet.get("noise_gate", {}).get("calibrating", false): return direct
	if direct:
		note["_hold_sample"] = sample
		note["_hold_onset"] = onset
		note["_hold_context"] = _pitch_sources.context
		return true
	if note.get("_hold_context") != _pitch_sources.context or note.get("_hold_onset") != onset: return false
	var last := float(note.get("_hold_sample", 0))
	if sample <= last or sample - last > .090 or probe == null or not probe.clock_ready: return false
	var floor_usec := _pitch_sources.context_floor_for_capture(str(packet.get("session_id", "")), int(packet.get("discontinuities", 0)))
	if floor_usec < 0 or roundi(last * 1e6) < floor_usec: return false
	if float(clock_usec.call()) / 1e6 + probe.clock_offset_seconds - last > .100: return false
	var model: Dictionary = packet.get("causal_model", {})
	var row := float(model.get("source_end_host_seconds", 0))
	if not (sample - .040 <= row and row <= sample and row > last): return false
	if model.get("silent", true): return false
	for rejected in model.get("rejected_harmonic_midis", []):
		if int(rejected) == int(note.midi): return false
	for midi in model.get("present_midis", []):
		if int(midi) == int(note.midi): return true
	return false


func _advance_sustain(now: int, new_bend_id := -1) -> void:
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
		if note.has("score_chord") and (now > frontier or new_bend_id >= 0) and note.get("pitch_required", true):
			var lead := int(note.score_chord)
			var instance := int(note.id) - int(note.score_index) + lead
			# At confirmation the two new cursors describe the measured
			# interval since the plucks. Only this pair may cover it once.
			var start := origin if instance == new_bend_id else maxi(frontier, origin)
			var end := mini(now, origin + int(note.duration_usec))
			if end > start:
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
		# A double bend has no ordinary chord plan. Do not spend its hold
		# budget on a ringing string before both real plucks are known.
		if note.status == "pending" and note.has("_upward_bend_base") and note.has("score_chord") \
				and _double_bend_attack(chord_feedback_group(note)): continue
		var cursor := int(note.get("sustain_cursor_usec", now))
		if now <= cursor: continue
		note["sustain_cursor_usec"] = now
		var assisted := bool(note.get("score_assist", false))
		var release := origin + int(note["duration_usec"])
		var start := maxi(cursor, origin)
		var end := mini(now, release)
		# A fresh causal voice can carry a fading tied note without supplying
		# another attack. The same 100 ms sample lease bounds missing packets.
		var carried := false
		var plain_hold: bool = not note.has("score_chord") and note.get("techniques", []).is_empty() and note.get("pitch_required", true)
		if (plain_hold or note.get("continuous_tie", false) or note.get("tie_head", false)) and note.status == "hit" and not _presence_frames.is_empty() and probe != null and probe.clock_ready:
			var frame := _presence_frames[-1]
			if frame.lead == -1 and frame.confirmed.has(int(note.midi)):
				var sample := probe.host_to_ticks_usec(frame.host) - _wait_shift_usec
				if sample <= now and sample + 100000 > start:
					start = maxi(start, sample)
					end = mini(end, sample + 100000)
					carried = true
		if not assisted and not carried: end = mini(end, _harmonic_until_usec if _relaxed_harmonic(note) else sounding_until_usec)
		if end <= start: continue
		# Keep the midpoint in integer microseconds, including odd intervals.
		@warning_ignore("integer_division")
		var midpoint := start + (end - start) / 2
		if not assisted:
			if note.has("_upward_bend_base"):
				var reserved := _ordinary_hold_reservations(target_notes, midpoint)
				reserved.merge(claimed_bend_holds)
				var held_midi := _matching_bend_hold(note, midpoint, reserved)
				if held_midi < 0: continue
				claimed_bend_holds[held_midi] = true
			elif not carried and not _sustain_voice(note, midpoint): continue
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
		_chart_seconds = local_beat_seconds(_loop_beats)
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
	_chart_seconds = local_beat_seconds(_song_end)
	_round_normal_seconds += _chart_seconds - local_beat_seconds(previous_end)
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
		var seconds_added := local_beat_seconds(float(note["beat"]) + float(note["duration_beats"])) - local_beat_seconds(float(old["beat"]) + float(old["duration_beats"]))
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
					target.erase("chord_attempt_grades")
					_post_chord_grade(target, "PERFECT")
					target["chord_feedback_resolved"] = true
			_held_seconds += ScoreBudget.chord_seconds(_chart, indices, local_beat_seconds, position)
		if note.get("voicing_omitted", false): continue
		if played and not bool(note.get("carry_in", false)):
			correct += 1
			if not note.has("score_chord") and not note.get("continuous_tie", false):
				_post_score_grade("PERFECT", float(note.score_weight) if note.attack_scored else 0.0)
			note["attack_locked"] = true
			note["accepted"] = true
			if not target.is_empty():
				target["status"] = "hit"
				target["judgment"] = "PERFECT"
		if bool(note.get("pitch_required", true)):
			var elapsed := ScoreBudget.elapsed_seconds(note, position, local_beat_seconds)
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


func _finish_wait(group: Array[Dictionary] = [], pausing := false, punctual_bend := false) -> void:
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
			if source_host <= 0.0 or offset < -tolerance or (offset > latest and not punctual_bend):
				punctual = false
				break
		if punctual:
			elapsed = 0
			played = 0
	if _polyphonic_capture_clock and not group.is_empty() and elapsed > played and elapsed <= roundi(DELIVERY_GRACE_MS * 1000) \
			and _wait_delivery_until_wall > _wait_started_wall and not _wait_awarded_attacks.is_empty() and probe != null and probe.clock_ready:
		var prior := _wait_awarded_attacks[-1]
		if prior.due_usec == _wait_at_usec and prior.key == _wait_evidence.get(group[0].id, {}).get("key") \
				and absi(probe.host_to_ticks_usec(prior.origin) - _wait_started_wall) <= roundi(PERFECT_MS * 1000):
			prior["confirmed_wall"] = wall
			prior["capture_shift"] = _wait_shift_usec
	# A genuine wait retains its full fluency penalty. The transport resumes
	# after any accompaniment already played, including before a manual pause.
	_wait_shift_usec += elapsed - played
	_wait_total_usec += elapsed
	waiting_for_input = false
	if wall >= _sounding_until_wall: sounding_until_usec = 0
	elif punctual_bend:
		# The song clock has caught up. Keep the original PCM expiry in
		# wall time, so delivery neither consumes nor renews the lease.
		sounding_until_usec = _now(wall) + (_sounding_until_wall - wall)
	if wall >= _harmonic_until_wall: _harmonic_until_usec = 0


# Early credit never moves the score or backing. Use the written
# interval on the tempo map, excluding simultaneous voices and tied carries.
func _wait_attack_allowed(group: Array[Dictionary], tick: int) -> bool:
	if not wait_mode: return true
	var due := int(group[0].due_usec)
	var previous := -1
	for note in target_notes:
		var at := int(note.due_usec)
		if at >= due: break
		if note.get("score_assist", false) or note.get("carry_in", false) or note.get("continuous_tie", false): continue
		if note.status == "pending": return false
		previous = at
	if tick >= due: return true
	# A linked transition is timed from its own trajectory, not a new pick.
	if group.all(func(n: Dictionary) -> bool: return not n.get("attack_required", true)): return true
	var early_usec := 150000
	if previous >= 0: early_usec = mini(early_usec, roundi((due - previous) * 0.4))
	return tick >= due - early_usec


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
	_fresh_pairs.clear()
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


func _superseded_wait_attack(pitch: Dictionary, group: Array[Dictionary], attacks: Array[int], session: String) -> bool:
	# A public confirmation can move the score while the native detector
	# is still reporting an older pick. Its ID is in a different namespace.
	# Keep the same 50 ms cross-detector tolerance for ambiguous estimates.
	if _ordered_attack_guard and not group.is_empty() and not _wait_awarded_attacks.is_empty() and pitch.get("recognition_path", "native") == "native":
		var prior := _wait_awarded_attacks[-1]
		var origin := float(pitch.get("onset_host_seconds", 0.0))
		if prior.session == session and int(prior.epoch) == int(pitch.get("discontinuities", 0)) \
				and prior.due_usec >= 0 and prior.due_usec < group[0].due_usec and origin > 0 and origin + .050 < prior.origin \
				and not _plain_public_notes(group).is_empty():
			return true
	return not _other_detector_attack(pitch, attacks).is_empty()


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


# Index times by written voice. A strum can sound in either direction.
# A longer roll can be compressed while keeping the existing late limit.
func _roll_timing_matches(group: Array[Dictionary], marks: Array) -> bool:
	var first := float(marks.min())
	if float(marks.max()) - first <= ROLL_TIMING_TOLERANCE_SEC: return true
	var previous := first
	for i in group.size():
		var mark := float(marks[i])
		var written := float(int(group[i].due_usec) - int(group[0].due_usec)) / 1e6
		if mark < previous or mark - first > written + ROLL_TIMING_TOLERANCE_SEC: return false
		previous = mark
	return true


func _ordered_public_plucks(group: Array[Dictionary], session: String, epoch: int, sample: float, wanted: Array[int]) -> Dictionary:
	var floor_usec := _pitch_sources.context_floor_for_capture(session, epoch)
	if floor_usec < 0 or wanted.size() != group.size(): return {}
	var span := float(int(group.back().due_usec) - int(group[0].due_usec)) / 1e6
	var lower := maxf(_fast_floor_host(group), maxf(float(floor_usec) / 1e6, sample - span - .120))
	if sample <= lower: return {}
	var now_host := float(clock_usec.call()) / 1e6 + probe.clock_offset_seconds
	var search_start := lower - ROLL_TIMING_TOLERANCE_SEC
	var edges := _public_dyad_route.nearby(session, epoch, (search_start + sample) * .5, sample, (sample - search_start) * .5, search_start)
	var result := {}
	var marks: Array[float] = []
	marks.resize(group.size())
	var extra_frame := -1.0
	var backdated := false
	var anchored := false
	for edge in edges:
		var source_host := float(edge.source_host_seconds)
		if float(edge.support) < .60 or float(edge.available_host_seconds) > now_host or source_host < lower: continue
		var midi := int(edge.midi)
		var i := wanted.find(midi)
		if i < 0:
			if not result.is_empty(): return {}
			extra_frame = source_host
			continue
		if source_host == extra_frame or result.has(group[i].id): return {}
		var origin := minf(source_host, float(edge.estimated_host_seconds) + .012)
		if origin < lower:
			# Several rises can be backdated across the same gate opening.
			# Require new samples near that boundary and a matching native
			# pick in this burst, even when its pitch is reported last.
			if source_host - lower > .055: return {}
			backdated = true
			var anchor: Dictionary = _wait_evidence.get(group[i].id, {})
			if _usable_native_roll_pluck(anchor, session, epoch) and anchor.get("heard_midi", -1) == midi \
					and absf(float(anchor.onset_host_seconds) - lower) <= .055:
				anchored = true
			origin = lower
		var proof := _wait_pluck_evidence(session, epoch, origin, midi, "public_attack")
		if proof.is_empty(): return {}
		proof["due_usec"] = group[i].due_usec
		result[group[i].id] = proof
		marks[i] = origin
	if backdated and not anchored: return {}
	return result if result.size() == group.size() and _roll_timing_matches(group, marks) else {}


func _native_backed_public_plucks(group: Array[Dictionary], pitch: Dictionary, wanted: Array[int]) -> Dictionary:
	var frontier := float(pitch.get("sample_host_seconds", 0.0))
	var last_edge := float(_fast_edge.get("source_host_seconds", 0.0))
	if wanted.size() < 3 or not wanted.has(int(_fast_edge.get("midi", -1))) or frontier < last_edge or frontier - last_edge > .090: return {}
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
	var previous := 0.0
	for i in group.size():
		var mark := float(marks[i])
		if midis[i] != wanted[i] or not (mark > previous and mark <= sample): return
		previous = mark
	if not _roll_timing_matches(group, marks): return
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


func _double_bend_attack(group: Array[Dictionary]) -> bool:
	if group.size() != 2 or int(group[0].string) == int(group[1].string) \
			or group[0].due_usec != group[1].due_usec: return false
	for note in group:
		if note.status != "pending" or not note.has("_upward_bend_base") or not note.get("attack_required", true) \
				or not note.get("pitch_required", true) or note.get("score_assist", false) \
				or note.has("alternate_midis") or _relaxed_harmonic(note): return false
	return true


func _bend_pair_notes(group: Array[Dictionary]) -> Array[Dictionary]:
	if not _double_bend_attack(group): return []
	var low: Dictionary = group[0]
	var high: Dictionary = group[1]
	if float(low._upward_bend_base) > float(high._upward_bend_base):
		low = group[1]
		high = group[0]
	var interval := float(high._upward_bend_base) - float(low._upward_bend_base)
	if low._upward_bend_base < 60 or high._upward_bend_base > 84 or interval < 2.0 or interval > 8.0: return []
	return [low, high]


# A fast confirmation needs two current, distinct, stable measured voices.
static func _stable_bend_voices(pitch: Dictionary, proof: Dictionary) -> Array[int]:
	if not pitch.get("recognition_measured", false) or pitch.get("attack_revision_only", false) \
			or not pitch.get("noise_gate", {}).get("gate_open", false) or not pitch.has("onset_candidates"): return []
	var frontier := float(proof.sample_host_seconds)
	var observed := float(pitch.get("onset_evidence_observed_until_host_seconds", 0.0))
	if not is_finite(observed) or observed < frontier - .012 or observed > float(pitch.sample_host_seconds) + .000001: return []
	var active: Array[int] = []
	active.assign(pitch.get("active_midis", []))
	if active.size() != 2 or active[0] == active[1]: return []
	active.sort()
	for i in 2:
		var heard := false
		for voice: Dictionary in pitch.get("notes", []):
			if not voice.get("stable", false) or int(voice.get("midi", -1)) != active[i]: continue
			var at := float(voice.get("observed_host_seconds", 0.0))
			if not is_finite(at) or at < frontier - .024 or at > float(pitch.sample_host_seconds) + .000001: continue
			var hz := float(voice.get("frequency", 0.0))
			if hz > 0.0 and absf(69.0 + 12.0 * log(hz / 440.0) / log(2.0) - float(proof.pitches[i])) <= .65:
				heard = true
				break
		if not heard: return []
	return active


# A split bend can settle before the generic attack horizon only after
# both live voices and the later pluck corroborate the native phase proof.
static func _settled_split_bend(pitch: Dictionary, proof: Dictionary, explained: Array[int]) -> bool:
	if not proof.get("isolated_split", false) or not proof.has("prior_onset_id"): return false
	var active := _stable_bend_voices(pitch, proof)
	if active.is_empty(): return false
	var frontier := float(proof.sample_host_seconds)
	var observed := float(pitch.onset_evidence_observed_until_host_seconds)
	for voice: Dictionary in pitch.onset_candidates:
		var midi := int(voice.get("midi", -1))
		if int(voice.get("onset_id", 0)) != int(pitch.onset_id) or _bend_pair_alias(midi, proof.bases, proof.pitches): continue
		if not voice.get("fundamental_growth", false) or not voice.get("actual_partial_support", false): continue
		var last := float(voice.get("last_observed_host_seconds", 0.0))
		if last >= frontier - .034: return false
		if float(voice.get("support_ms", 0.0)) >= 34.0 and not explained.has(midi) \
				and (midi >= int(proof.bases[0]) or last >= frontier - .068): return false
	var later := 1 if int(proof.prior_base) == int(proof.bases[0]) else 0
	for voice: Dictionary in pitch.get("onset_evidence", []):
		if int(voice.get("onset_id", 0)) != int(pitch.onset_id) or int(voice.get("midi", -1)) != active[later]: continue
		var last := float(voice.get("last_observed_host_seconds", 0.0))
		if voice.get("fundamental_growth", false) and last >= frontier - .024 and last <= observed + .000001: return true
	return false


# Difference products can enter the attack list while the two cubic
# sums remain spectral peaks only. Require a retired low candidate and
# two separate fresh attacks on the bend tracks in the complete packet.
static func _retired_bend_difference(pitch: Dictionary, proof: Dictionary, attacks: Array[int], explained: Array[int]) -> bool:
	var low := int(proof.get("difference_midi", -1))
	if low < 36 or low > 51 or not explained.has(low) or not pitch.get("recognition_measured", false) \
			or pitch.get("attack_revision_only", false) or not pitch.get("recognition_final", false) \
			or not pitch.get("onset_evidence_complete", false) or not pitch.get("noise_gate", {}).get("gate_open", false): return false
	var high: Array[int] = []
	for midi in attacks:
		if _bend_pair_alias(midi, proof.bases, proof.pitches) or midi == low: continue
		if midi < int(proof.bases[1]) + 12 or not proof.has("prior_onset_id") or not explained.has(midi): return false
		high.append(midi)
	for midi in pitch.get("active_midis", []):
		if _bend_pair_alias(int(midi), proof.bases, proof.pitches): continue
		if int(midi) < int(proof.bases[1]) + 12 or not explained.has(int(midi)): return false
	var frontier := float(proof.sample_host_seconds)
	var observed := float(pitch.sample_host_seconds)
	var through := float(pitch.get("onset_evidence_observed_until_host_seconds", 0.0))
	if not is_finite(through) or through < frontier - .012 or through > observed + .000001: return false
	var seen := [false, false]
	var retired := false
	if proof.has("prior_onset_id"):
		var i := 0 if int(proof.prior_base) == int(proof.bases[0]) else 1
		for voice: Dictionary in pitch.get("notes", []):
			var at := float(voice.get("observed_host_seconds", 0.0))
			var hz := float(voice.get("frequency", 0.0))
			if not voice.get("stable", false) or hz <= 0.0 or not is_finite(at) or at < frontier - .024 or at > observed + .000001: continue
			if absf(69.0 + 12.0 * log(hz / 440.0) / log(2.0) - float(proof.pitches[i])) <= .85: seen[i] = true
	for voice: Dictionary in pitch.get("onset_candidates", []):
		if int(voice.get("onset_id", 0)) != int(pitch.onset_id): continue
		var midi := int(voice.get("midi", -1))
		var last := float(voice.get("last_observed_host_seconds", 0.0))
		if not is_finite(last) or last > through + .000001: return false
		if high.has(midi):
			if voice.get("fundamental_growth", true) or voice.get("actual_partial_support", true): return false
			high.erase(midi)
		if not voice.get("fundamental_growth", false): continue
		if midi == low:
			if last <= float(pitch.onset_host_seconds) or last > frontier - .034: return false
			if attacks.has(low) and (voice.get("actual_partial_support", false) or last > through - .068): return false
			retired = true
		elif last >= frontier - .024 and float(voice.get("support_ms", 0.0)) >= 34.0:
			var i := 0 if midi < int(proof.bases[1]) else 1
			if midi >= int(proof.bases[i]) and midi <= roundi(float(proof.pitches[i])): seen[i] = true
	return high.is_empty() and retired and seen[0] and seen[1]


# The first complete packet can still contain a transient competitor.
# Keep the owner during the existing revision interval, never a spectrum.
func _review_bend_lead(proof: Dictionary, lead: Dictionary, prior: Dictionary, onset: int, age: float) -> bool:
	if not is_finite(age) or age < 0 or age >= BEND_REVIEW_SEC: return false
	if prior.get("linked_review", false) and int(prior.onset_id) == onset: return true
	return proof.get("linked_octave", false) and int(proof.prior_onset_id) == int(lead.onset_id) \
			and int(proof.revision) == _bend_pair_revision and int(proof.onset_id) == onset


# A pending interpretation may have a low product plus a moving alias
# of the other string. Keep the revision open, without awarding a hit.
static func _pending_bend_extras(pitch: Dictionary, notes: Array[Dictionary], attacks: Array[int], extras: Array[int]) -> bool:
	var lower := int(notes[0]._upward_bend_base)
	var upper := int(notes[1]._upward_bend_base)
	var low_peak := false
	for midi in extras:
		if midi <= lower and not attacks.has(midi):
			low_peak = true
		elif midi < upper or midi > upper + 3 or not attacks.has(midi):
			return false
	return low_peak and pitch.get("active_midis", []).any(func(value: Variant) -> bool: return int(value) >= upper + 12)


static func _linked_pair_confirmed(pitch: Dictionary, proof: Dictionary, attacks: Array[int], explained: Array[int]) -> bool:
	if not pitch.get("recognition_final", false) or not pitch.get("onset_evidence_complete", false) \
			or not pitch.get("recognition_measured", false) or pitch.get("attack_revision_only", false) \
			or not pitch.get("noise_gate", {}).get("gate_open", false): return false
	var sample := float(proof.sample_host_seconds)
	var through := float(pitch.get("onset_evidence_observed_until_host_seconds", 0.0))
	if not is_finite(through) or through < sample - .012 or through > float(pitch.sample_host_seconds) + .000001: return false

	# An independent low attack or a high attack with its own partials
	# always vetoes the alternative, even if it lies on a mixed frequency.
	var high: Array[int] = []
	for midi in attacks:
		if _bend_pair_alias(midi, proof.bases, proof.pitches): continue
		if midi < int(proof.bases[1]) + 12 or not explained.has(midi): return false
		high.append(midi)
	var high_seen := not high.is_empty()
	for value in pitch.get("active_midis", []):
		var midi := int(value)
		if _bend_pair_alias(midi, proof.bases, proof.pitches): continue
		if midi < int(proof.bases[1]) + 12 or not explained.has(midi): return false
		high_seen = true
	if not high_seen: return false

	var grown := [false, false]
	for voice: Dictionary in pitch.get("onset_candidates", []):
		if int(voice.get("onset_id", 0)) != int(pitch.onset_id): continue
		var midi := int(voice.get("midi", -1))
		if high.has(midi):
			if voice.get("actual_partial_support", true): return false
			high.erase(midi)
		if not voice.get("fundamental_growth", false) or not _bend_pair_alias(midi, proof.bases, proof.pitches): continue
		var last := float(voice.get("last_observed_host_seconds", 0.0))
		if not is_finite(last) or last < sample - .024 or last > through + .000001: continue
		var support := float(voice.get("support_ms", 0.0))
		if not is_finite(support) or support < 34.0: continue
		var index := 0 if midi < int(proof.bases[1]) else 1
		if midi != roundi(float(proof.pitches[index])): return false
		grown[index] = true
	return grown[0] and grown[1] and high.is_empty()


static func _joint_weak_neighbor(midi: int, pitch: Dictionary, proof: Dictionary) -> bool:
	if absf(float(midi) - float(proof.pitches[1])) > .65 or _reports_midi(pitch.get("active_midis", []), midi): return false
	for voice: Dictionary in pitch.get("onset_evidence", []):
		if int(voice.get("midi", -1)) != midi or int(voice.get("onset_id", 0)) != int(pitch.onset_id): continue
		return not voice.get("fundamental_growth", true) and not voice.get("actual_partial_support", true)
	return false


# One attack supplied both voices. A phase-locked low ridge may
# explain candidates, never a third live voice or an independent pluck.
static func _joint_bend(pitch: Dictionary, proof: Dictionary, attacks: Array[int], explained: Array[int]) -> bool:
	var octave := int(proof.paired_octave)
	if proof.has("prior_onset_id") or proof.has("difference_midi") or proof.get("linked_octave", false) \
			or octave < 48 or octave > 63 or not explained.has(octave - 12): return false
	var active := _stable_bend_voices(pitch, proof)
	if active.is_empty(): return false
	var frontier := float(proof.sample_host_seconds)
	var through := float(pitch.onset_evidence_observed_until_host_seconds)
	for i in 2:
		if not attacks.has(active[i]) or absf(float(active[i]) - float(proof.pitches[i])) > .65: return false
		var grow := false
		for voice: Dictionary in pitch.get("onset_evidence", []):
			if int(voice.get("midi", -1)) != active[i] or int(voice.get("onset_id", 0)) != int(pitch.onset_id): continue
			var at := float(voice.get("last_observed_host_seconds", 0.0))
			var support := float(voice.get("support_ms", 0.0))
			if voice.get("fundamental_growth", false) and at >= frontier - .024 and at <= through + .000001 \
					and is_finite(support) and support >= 34.0:
				grow = true
				break
		if not grow: return false
	return true


# A distorted moving bend can leave both its base label and a high
# sideband in the attack ledger. Keep two independent current growth
# histories. A retired candidate can explain neither of them.
static func _moving_bend_pair(pitch: Dictionary, proof: Dictionary, attacks: Array[int]) -> bool:
	var side := int(proof.get("moving_sideband", 0))
	if side < 88 or side > 127 or proof.has("prior_onset_id") or proof.has("paired_octave") \
			or proof.has("difference_midi") or proof.has("linked") or attacks.size() < 2 or attacks.size() > 3 \
			or not pitch.get("recognition_measured", false) or pitch.get("attack_revision_only", false) \
			or not pitch.get("noise_gate", {}).get("gate_open", false) or not pitch.has("onset_candidates"): return false
	var now := float(proof.sample_host_seconds)
	var through := float(pitch.get("onset_evidence_observed_until_host_seconds", 0.0))
	if not is_finite(through) or through < now - .024 or through > float(pitch.sample_host_seconds) + .000001: return false
	var roots: Array[int] = [roundi(float(proof.pitches[0])), roundi(float(proof.pitches[1]))]
	var alias := -1
	for midi in attacks:
		if roots.has(midi): continue
		if alias >= 0: return false
		if not ((midi == int(proof.bases[0]) and roots[0] == midi + 1) \
				or (midi == int(proof.bases[1]) and roots[1] == midi + 1)): return false
		alias = midi
	var octave := int(proof.get("moving_octave", -1))
	for midi in pitch.get("active_midis", []):
		if roots.has(int(midi)): continue
		if int(midi) != octave or octave != roots[0] + 12: return false
	var seen := 0
	for voice: Dictionary in pitch.get("onset_evidence", []):
		if int(voice.get("onset_id", 0)) != int(pitch.onset_id): continue
		var midi := int(voice.get("midi", -1))
		var last := float(voice.get("last_observed_host_seconds", 0.0))
		if not is_finite(last) or last <= 0 or last > through + .000001: return false
		if midi == alias and last <= now - .034 and not voice.get("actual_partial_support", true): continue
		var index := roots.find(midi)
		var support := float(voice.get("support_ms", 0.0))
		if index < 0 or not attacks.has(midi) or last < through - .024 or not voice.get("fundamental_growth", false) \
				or int(voice.get("growth_hops", 0)) < 4 or not is_finite(support) or support < 22.0: return false
		seen |= 1 << index
	if seen != 3: return false
	var retired := false
	for voice: Dictionary in pitch.onset_candidates:
		if int(voice.get("onset_id", 0)) != int(pitch.onset_id): continue
		var midi := int(voice.get("midi", -1))
		if roots.has(midi): continue
		var last := float(voice.get("last_observed_host_seconds", 0.0))
		var support := float(voice.get("support_ms", 0.0))
		if not is_finite(last) or last <= 0 or not is_finite(support) or support <= 0: return false
		if midi == alias and last <= now - .034 and support < 34.0 and not voice.get("actual_partial_support", true): continue
		if float(voice.get("confidence", 1.0)) != 0: return false
		if last > through + .000001: return false
		if midi == side and last <= through - .022 and voice.get("actual_partial_support", false) \
				and int(voice.get("spectral_support_hops", 0)) >= 4:
			retired = true
		elif midi > 88 and absi(midi - side) == 1 and last <= through - .034 and support < 22.0: continue
		elif last > through - .068 or support >= 22.0: return false
	return retired


static func _early_bend_proof(proof: Dictionary) -> bool:
	return proof.get("quick_rise", false) or proof.get("base_attack", false)


# The measured strings can settle before the general pitch list does.
# A fresh candidate may corroborate a measured root, never supply a missing one.
func _quick_bend_confirmed(notes: Array[Dictionary], pitch: Dictionary, proof: Dictionary, attacks: Array[int], explained: Array[int]) -> bool:
	var at_base: bool = proof.get("base_attack", false)
	var enabled := _bend_base_attack_enabled if at_base else _quick_bend_enabled
	if not enabled or not pitch.get("noise_gate", {}).get("gate_open", false) \
			or pitch.get("attack_revision_only", false): return false
	var pitches: Array = proof.pitches
	var supported := attacks.duplicate()
	for midi in attacks:
		if _bend_pair_alias(midi, proof.bases, pitches): continue
		# Allow a third-order sum only after native rejection of independent partials.
		var low := 440.0 * pow(2.0, (float(pitches[0]) - 69.0) / 12.0)
		var high := 440.0 * pow(2.0, (float(pitches[1]) - 69.0) / 12.0)
		var hz := 440.0 * pow(2.0, (midi - 69.0) / 12.0)
		if minf(absf(hz - (2 * low + high)), absf(hz - (low + 2 * high))) > hz * .035: return false
	for voice: Dictionary in pitch.get("onset_candidates", []):
		if int(voice.get("onset_id", 0)) != int(pitch.onset_id) or not voice.get("actual_partial_support", false) \
				or not voice.get("fundamental_growth", false) or float(voice.get("support_ms", 0.0)) < 23.0: continue
		var last := float(voice.get("last_observed_host_seconds", 0.0))
		if last < float(proof.sample_host_seconds) - .024 or last > float(pitch.sample_host_seconds) + .000001: continue
		var midi := int(voice.get("midi", -1))
		if at_base and explained.has(midi) and not attacks.has(midi) and float(voice.get("confidence", 1.0)) == 0.0: continue
		if midi >= int(proof.bases[1]) + 5 and (attacks.has(midi) or float(voice.get("relative_energy", 0.0)) >= .01): return false
		if float(voice.get("first_observed_host_seconds", 0.0)) < float(pitch.onset_host_seconds): continue
		if midi == roundi(float(pitches[0])) or midi == roundi(float(pitches[1])): supported.append(midi)
	# The raw base proof includes independent growth of the root and a
	# partial for each new pluck. Don't wait for the generic attack list.
	if at_base:
		for measured in pitches: supported.append(roundi(float(measured)))
	if proof.has("prior_onset_id"): return _owns_split_bend(notes, pitch, proof, supported)
	return supported.any(func(m: int) -> bool: return _bend_pair_alias(m, proof.bases, pitches))


func _observed_bend_pair(group: Array[Dictionary], pitch: Dictionary, onset: int, sample_wall: int, proof: Dictionary) -> Dictionary:
	if not _bend_pair_enabled or _bend_pair_revision <= 0 or int(group[0].id) != _bend_pair_target \
			or _bend_pair_session != str(pitch.get("session_id", "")) or probe == null or not probe.clock_ready \
			or not _pitch_sources.packet_is_current(pitch, clock_usec): return {}
	if int(proof.get("revision", 0)) != _bend_pair_revision or int(proof.get("onset_id", 0)) != onset: return {}
	var frontier := float(proof.get("sample_host_seconds", 0.0))
	var origin := float(pitch.get("onset_host_seconds", 0.0))
	var until := float(pitch.get("sample_host_seconds", 0.0))
	if not is_finite(frontier) or not is_finite(origin) or not is_finite(until) or origin <= 0.0 \
			or frontier > until + .000001 or until - frontier > .024 \
			or frontier - origin < .030 or frontier - origin > .202 \
			or int(clock_usec.call()) - sample_wall > 90000: return {}
	var notes := _bend_pair_notes(group)
	var bases: Array = proof.get("bases", [])
	var pitches: Array = proof.get("pitches", [])
	if notes.size() != 2 or bases.size() != 2 or pitches.size() != 2: return {}
	var at_base: bool = proof.get("base_attack", false)
	var assignments := {}
	for i in 2:
		var base := float(notes[i]._upward_bend_base)
		var measured := float(pitches[i])
		if float(bases[i]) != base or not is_finite(measured): return {}
		if at_base:
			if absf(measured - base) > .45 or absf(_attack_pitch(notes[i]) - base) > .65: return {}
		elif measured <= base or measured > base + 3.01: return {}
		assignments[int(notes[i].id)] = roundi(measured)
	if assignments[int(notes[0].id)] >= assignments[int(notes[1].id)]: return {}
	# Keep separately attacked notes unless native PCM identifies a coupled product.
	var explained: Array[int] = []
	explained.assign(proof.get("explained_midis", []))
	var attacks := _attacked_midis(pitch)
	if _early_bend_proof(proof):
		return assignments if _quick_bend_confirmed(notes, pitch, proof, attacks, explained) else {}
	if proof.has("moving_sideband") and _moving_bend_pair(pitch, proof, attacks): return assignments
	if proof.get("sideband_only", false): return {}
	if proof.has("prior_onset_id") and not _owns_split_bend(notes, pitch, proof, attacks): return {}
	var corroborated := false
	var has_coupled_high := false
	var joint := proof.has("paired_octave")
	for midi in attacks:
		if _bend_pair_alias(midi, bases, pitches): corroborated = true
		elif joint:
			if not _joint_weak_neighbor(midi, pitch, proof): return {}
		elif not explained.has(midi): return {}
		elif midi >= int(bases[1]) + 12: has_coupled_high = true
	if not corroborated: return {}
	var linked: bool = proof.get("linked_octave", false)
	if linked:
		if not proof.has("prior_onset_id") or not _linked_pair_confirmed(pitch, proof, attacks, explained): return {}
		has_coupled_high = true
	if joint and not _joint_bend(pitch, proof, attacks, explained): return {}
	var difference := (not joint and not has_coupled_high and not explained.is_empty()) \
			or (proof.has("prior_onset_id") and proof.has("difference_midi"))
	if difference and not _retired_bend_difference(pitch, proof, attacks, explained): return {}
	var early: bool = not pitch.get("recognition_final", false) or not pitch.get("onset_evidence_complete", false)
	if early and not joint and (not has_coupled_high or not _settled_split_bend(pitch, proof, explained)): return {}
	for voice: Dictionary in pitch.get("onset_candidates", []):
		var midi := int(voice.get("midi", -1))
		if int(voice.get("onset_id", 0)) != onset or _bend_pair_alias(midi, bases, pitches): continue
		if not voice.get("actual_partial_support", false) or not voice.get("fundamental_growth", false) \
				or int(voice.get("spectral_support_hops", 0)) < 4 or float(voice.get("support_ms", 0.0)) < 34.0: continue
		var last := float(voice.get("last_observed_host_seconds", 0.0))
		if last <= origin + .065 or last > until + .000001: continue
		# A full fresh window without the peak suffices only when the
		# separate residual check has confirmed both live strings.
		var expired := last <= frontier - (.034 if early else .068)
		if proof.has("prior_onset_id") and explained.has(midi) and not attacks.has(midi) \
				and expired and not pitch.get("active_midis", []).any(func(value: Variant) -> bool: return int(value) == midi): continue
		# Once the coupled analysis has tested the current residual, a retired
		# low candidate still needs an independent component in its input span.
		if difference and midi == int(proof.difference_midi): continue
		if linked and midi > roundi(float(pitches[1])) and midi < int(bases[1]) + 12 \
				and explained.has(midi) and not attacks.has(midi) and last <= frontier - .034 \
				and not pitch.get("active_midis", []).any(func(value: Variant) -> bool: return int(value) == midi): continue
		# A weak, unrelated label has to be absent for two observation
		# windows. An actual attack outside the bends was rejected above.
		if joint and midi < int(bases[0]) and (explained.has(midi) or midi == int(proof.paired_octave) \
				or (last <= frontier - .034 and last <= float(pitch.onset_evidence_observed_until_host_seconds) - .068 \
				and float(voice.get("confidence", 1.0)) == 0.0)): continue
		if has_coupled_high and midi < int(bases[0]) \
				and (explained.has(midi) or last < frontier - .034) \
				and not pitch.get("active_midis", []).any(func(value: Variant) -> bool: return int(value) == midi): continue
		return {}
	return assignments


# Keep at most one unspent preceding attack when a rising pitch
# acquires a provisional alias on the following pluck. A complete
# attack without a verified pair still owns its ordinary evidence.
func _bend_lead(evidence: Dictionary, pitch: Dictionary, heard: int) -> Dictionary:
	var current := int(pitch.onset_id)
	var cached := int(evidence.get("onset_id", 0)) == current
	if cached: evidence = evidence.get("bend_lead", {})
	var previous := int(evidence.get("onset_id", 0))
	if previous < 1 or previous + 1 != current or heard <= int(evidence.get("heard_midi", 128)): return {}
	var session := str(pitch.get("session_id", ""))
	if evidence.get("session_id") != session or _wait_error_keys.has(evidence.get("key")) \
			or previous <= int(_wait_completed_onsets.get(session, 0)) or previous < int(_wait_rejected_before_onsets.get(session, 0)) \
			or not _wait_evidence_in_capture(evidence, str(pitch.get("capture_session_id", session)), int(pitch.get("discontinuities", 0))): return {}
	var gap := float(pitch.get("onset_host_seconds", 0)) - float(evidence.get("onset_host_seconds", 0))
	if not is_finite(gap) or gap <= 0 or gap > .083: return {}
	if cached: return evidence
	var lead := evidence.duplicate()
	lead.erase("bend_lead")
	return lead


func _owns_split_bend(notes: Array[Dictionary], pitch: Dictionary, proof: Dictionary, attacks: Array[int]) -> bool:
	var bases: Array = proof.bases
	var pitches: Array = proof.pitches
	var onset := int(pitch.onset_id)
	var origin := float(pitch.onset_host_seconds)
	var first := 0 if int(proof.get("prior_base", -1)) == int(bases[0]) else 1
	var prior: Dictionary = _wait_evidence.get(int(notes[first].id), {})
	var prior_id := int(proof.prior_onset_id)
	if int(prior.get("onset_id", 0)) == onset and (proof.has("difference_midi") or proof.get("linked_octave", false) or _early_bend_proof(proof)):
		prior = _bend_lead(prior, pitch, roundi(float(pitches[first])))
	var gap := origin - float(prior.get("onset_host_seconds", 0.0))
	var delayed: bool = proof.get("delayed_lead", false) and proof.has("difference_midi")
	var session := str(pitch.get("session_id", ""))
	var capture := str(pitch.get("capture_session_id", session))
	var heard := int(prior.get("heard_midi", -1))
	if int(proof.get("prior_base", -1)) != int(bases[first]) or prior_id <= 0 or prior_id != onset - 1 \
			or int(prior.get("onset_id", 0)) != prior_id or prior.get("session_id") != session \
			or not _wait_evidence_in_capture(prior, capture, int(pitch.get("discontinuities", 0))) \
			or prior_id <= int(_wait_completed_onsets.get(session, 0)) or prior_id < int(_wait_rejected_before_onsets.get(session, 0)) \
			or _wait_error_keys.has(prior.get("key")) or not is_finite(gap) or gap <= 0.0 or gap > (.083 if delayed else .075) \
			or heard < int(bases[first]) or heard > roundi(float(pitches[first])): return false
	# The later string needs its own attack. The earlier pluck and
	# any of its moving aliases cannot also be spent on that string.
	var later := 1 - first
	var own_attack := false
	for midi in attacks:
		if midi >= int(bases[later]) and midi <= roundi(float(pitches[later])) \
				and (midi < int(bases[first]) or midi > roundi(float(pitches[first]))): own_attack = true
	# The sparse detector may report strong sustained growth only in
	# its candidates. The paired PCM observation must independently
	# confirm this exact pitch and the first pluck's separate owner.
	if not own_attack and proof.get("linked_octave", false) and roundi(float(pitches[0])) < int(bases[1]):
		var measured := roundi(float(pitches[later]))
		for voice: Dictionary in pitch.get("onset_candidates", []):
			if int(voice.get("onset_id", 0)) != onset or int(voice.get("midi", -1)) != measured: continue
			var last := float(voice.get("last_observed_host_seconds", 0.0))
			var first_seen := float(voice.get("first_observed_host_seconds", 0.0))
			if voice.get("fundamental_growth", false) and int(voice.get("growth_hops", 0)) >= 4 \
					and float(voice.get("support_ms", 0.0)) >= 68.0 and float(voice.get("confidence", 0.0)) >= .80 \
					and first_seen >= origin and first_seen <= origin + .068 and last >= float(proof.sample_host_seconds) - .024 \
					and last <= float(pitch.get("onset_evidence_observed_until_host_seconds", 0.0)) + .000001:
				own_attack = true
	return own_attack


static func _bend_pair_alias(midi: int, bases: Array, pitches: Array) -> bool:
	for i in 2:
		if midi >= int(bases[i]) and midi <= roundi(float(pitches[i])): return true
	return false


func _matching_paired_bend_attack(note: Dictionary, pair: Array[Dictionary], attacks: Array[int],
		pitch: Dictionary, claimed: Dictionary) -> int:
	var candidates: Array[int] = []
	for midi in attacks:
		if note.id == pair[0].id and midi >= int(pair[1]._upward_bend_base): continue
		# The ordinary MIDI path cannot separate two readings of the upper
		# string, or a high partial, into the two written bend voices.
		if float(midi) > maxf(float(note._upward_bend_peak) + 3.0, float(note._upward_bend_base) + 6.0): continue
		candidates.append(midi)
	return _matching_attack_midi(note, candidates, pitch, claimed)


func _paired_bend_attacks_align(pair: Array[Dictionary]) -> bool:
	var first: Dictionary = _wait_evidence.get(int(pair[0].id), {})
	var second: Dictionary = _wait_evidence.get(int(pair[1].id), {})
	if first.is_empty() or second.is_empty() or first.get("session_id", "") != second.get("session_id", "") \
			or first.get("capture_session", "") != second.get("capture_session", "") \
			or first.get("epoch", -1) != second.get("epoch", -1): return false
	var onset := int(first.get("onset_id", 0))
	if onset <= 0 or int(second.get("onset_id", 0)) <= 0: return false
	if onset == int(second.onset_id): return true
	# Analysis can split one double pluck into neighboring attacks.
	var earlier := minf(float(first.get("onset_host_seconds", 0.0)), float(second.get("onset_host_seconds", 0.0)))
	var later := maxf(float(first.get("onset_host_seconds", 0.0)), float(second.get("onset_host_seconds", 0.0)))
	return earlier > 0.0 and later - earlier <= .075


func _handle_wait_pitch(pitch: Dictionary) -> void:
	var coordinates := _input_coordinates(pitch)
	var group := _pending_evidence_group(pitch, coordinates)
	if _presence_group(group): return
	var attack_is_current := int(coordinates["wall"]) >= _input_wall_floor
	var sample_wall := int(coordinates.sample_wall)
	var sample_host := float(pitch.get("sample_host_seconds", 0))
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
	# A presence hit carries no public onset ID. Its native attack list can
	# keep arriving for the entire tie and must not be judged as a new error.
	if fresh and onset == _presence_pick and not _presence_frames.is_empty() and _presence_frames[-1].session == session \
			and not group.is_empty() and group.all(_is_tie_extension):
		fresh = false
	if fresh and _superseded_wait_attack(pitch, group, attacks, session):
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
	var attack_tick := int(coordinates.pick_tick)
	# The opening downbeat has its full early window during count-in. After
	# a written rest, keep the tighter pickup guard on the first attack.
	var earliest := int(group[0].due_usec) - roundi(GOOD_MS * active_timing_scale * 1000) if not group.is_empty() else 0
	if not group.is_empty() and int(group[0].due_usec) == count_in_until:
		earliest = count_in_until - roundi(active_hit_window_ms * 1000)
	if not group.is_empty() and correct == 0 and skipped == 0 and _wait_completed_onsets.is_empty() and attack_tick < earliest: return
	if fresh and not waiting_for_input and group.size() == 1 and attacks.size() == 1:
		var previous_target := group[0]
		var following := _early_adjacent_attack(previous_target, attacks[0], attack_tick)
		if not following.is_empty():
			if following.status == "hit":
				group = [] # Existing sustain and re-pick protection owns this input.
			else:
				group = [following]
			if _presence_group(group) and not _exact_slide_neighbour(previous_target, pitch, attacks[0]): return
	var group_id := int(group[0].id) if not group.is_empty() else -1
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
			_judge_extra_input(pitch, attacks[0], attack_tick, key)
		return
	# An assisted group is still the immediate next group: players cannot jump
	# across it to a later pitch. Matching picks leave its scheduled credit intact.
	if assisted_only:
		if usable and fresh:
			_track_wait_onset(key, -2)
			for note in group:
				if note.get("attack_required", true) and attacks.has(_attack_midi(note)):
					_complete_wait_onset(session, onset)
					_advance_sustain(_now())
					return
			if not attacks.is_empty(): _judge_extra_input(pitch, attacks[0], attack_tick, key)
		return
	# Staggered targets in a wait group come from an explicit arpeggio mark.
	var staggered: bool = group[0].due_usec != group.back().due_usec
	var paired_targets: Array[Dictionary] = []
	if _bend_pair_enabled and not staggered: paired_targets = _bend_pair_notes(group)
	# A phase-linked reading is an alternative to the original estimator.
	# Both readings share the same capture, measured roots and frontier.
	var proof: Dictionary = pitch.get("bend_pair", {})
	var observe: bool = usable and not staggered and not proof.is_empty()
	var bend_pair := _observed_bend_pair(group, pitch, onset, sample_wall, proof) if observe and not proof.get("linked_only", false) else {}
	if observe and bend_pair.is_empty() and proof.has("linked"):
		var link: Dictionary = proof.linked
		proof = {
			"bases": proof.get("bases", []), "pitches": proof.get("pitches", []),
			"revision": proof.get("revision", 0), "onset_id": proof.get("onset_id", 0),
			"sample_host_seconds": proof.get("sample_host_seconds", 0),
			"prior_onset_id": link.get("prior_onset_id", 0), "prior_base": link.get("prior_base", 0),
			"explained_midis": link.get("explained_midis", []), "linked_octave": true
		}
		bend_pair = _observed_bend_pair(group, pitch, onset, sample_wall, proof)
	var recover_lead := false
	var review_low := false
	var replaced_attacks: Array[int] = []
	var slide_start := fresh and usable and not staggered and group.size() == 2 and pitch.has("ridge_pair") and not _wait_error_keys.has(key) \
			and _pitch_sources.packet_is_current(pitch, clock_usec) and _slide_tracker.pairs.clean_start(group, pitch, _pitch_sources.sample_usec)
	if slide_start:
		var pair: Array[int] = [int(group[0].midi), int(group[1].midi)]
		if not _other_detector_attack(pitch, pair).is_empty(): return
		replaced_attacks = attacks.filter(func(m: int) -> bool: return not pair.has(m))
		attacks = pair
	if not bend_pair.is_empty() and not _wait_error_keys.has(key):
		var verified: Array[int] = []
		verified.assign(bend_pair.values())
		if not _other_detector_attack(pitch, verified).is_empty():
			_complete_wait_onset(session, onset)
			return
		if proof.get("linked_octave", false) or (_early_bend_proof(proof) and proof.has("prior_onset_id")):
			recover_lead = true
		elif proof.has("difference_midi"):
			var high := int(proof.bases[1]) + 12
			recover_lead = proof.has("prior_onset_id") or not attacks.any(func(value: int) -> bool: return value >= high)
		replaced_attacks = attacks.filter(func(midi: int) -> bool: return not verified.has(midi))
		attacks = verified
		fresh = true
	else:
		bend_pair.clear()
	var capture := str(pitch.get("capture_session_id", session))
	var epoch := int(pitch.get("discontinuities", 0))
	if staggered and _pitch_sources.context_floor_for_capture(capture, epoch) < 0: return
	var plan: Dictionary = {} if staggered else _chord_plans.get(group[0].beat, {})
	var all_present := true
	var missing_voice := false
	var sounding_group: Array[Dictionary] = []
	var observed: Array[int] = []
	var has_attack_evidence := false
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
	var slide_arrival_wall := -1
	var current_input := _pitch_sources.packet_is_current(pitch, clock_usec) and int(clock_usec.call()) - sample_wall < 100000
	var mixed_ties := group.any(_is_tie_extension)
	var sustain_group := mixed_ties and group.all(func(note: Dictionary) -> bool:
		return _is_tie_extension(note) and not note.get("attack_required", true))
	for note in group:
		var id := int(note["id"])
		var midi := _attack_midi(note, attacks)
		var harmonic := _relaxed_harmonic(note)
		var unpitched := not bool(note.get("pitch_required", true)) or harmonic
		var requires_attack := bool(note.get("attack_required", true))
		var bend := note.has("_upward_bend_base")
		var heard_midi := midi
		if not bend_pair.is_empty(): heard_midi = int(bend_pair[id])
		elif not paired_targets.is_empty(): heard_midi = _matching_paired_bend_attack(note, paired_targets, attacks, pitch, claimed_bend_attacks)
		elif bend: heard_midi = _matching_attack_midi(note, attacks, pitch, claimed_bend_attacks)
		if not unpitched: expected.append(heard_midi if heard_midi >= 0 else midi)
		unpitched_target = unpitched_target or unpitched
		var has_attack: bool = usable and ((onset > 0 and unpitched) or (fresh and attacks.has(heard_midi)))
		if harmonic: has_attack = usable and _harmonic_sound(pitch)
		elif unpitched: has_attack = has_attack and _audible_strike(pitch)
		var sustain_only := not requires_attack and _is_tie_extension(note)
		if sustain_only: has_attack = false
		var prior_evidence: Dictionary = _wait_evidence.get(id, {})
		var same_capture := staggered and _wait_evidence_in_capture(prior_evidence, capture, epoch)
		var retained := same_capture and bool(prior_evidence.get("arpeggio_final", false))
		if has_attack:
			if bend: claimed_bend_attacks[heard_midi] = true
			contributed_attack = true
			var lead: Dictionary = {}
			if not paired_targets.is_empty() and not prior_evidence.is_empty():
				lead = _bend_lead(prior_evidence, pitch, heard_midi)
				if not lead.is_empty() and recover_lead \
						and int(proof.get("prior_base", note._upward_bend_base)) == int(note._upward_bend_base):
					prior_evidence = lead
			# A late revision must not overwrite a later retry's valid attack.
			var earlier_origin := float(prior_evidence.get("onset_host_seconds", 0.0))
			var split_age := float(pitch.get("onset_host_seconds", 0.0)) - earlier_origin
			var split_bend: bool = not bend_pair.is_empty() and earlier_origin > 0.0 and split_age > 0.0 \
				and ((split_age <= .075 and not _early_bend_proof(proof)) or int(proof.get("prior_onset_id", -1)) == int(prior_evidence.get("onset_id", 0))) \
				and int(prior_evidence.get("onset_id", 0)) < onset and prior_evidence.get("session_id") == session \
				and int(proof.get("prior_base", note._upward_bend_base)) == int(note._upward_bend_base) \
				and _wait_evidence_in_capture(prior_evidence, capture, epoch)
			if split_bend:
				prior_evidence["heard_midi"] = heard_midi
				_wait_evidence[id] = prior_evidence
			elif not retained and (str(prior_evidence.get("session_id", "")) != session or (staggered and not same_capture) \
					or onset >= int(prior_evidence.get("onset_id", 0))):
				_wait_evidence[id] = {"key": key, "wall_usec": int(coordinates["wall"]), "onset_id": onset,
					"heard_midi": heard_midi,
					"session_id": session, "onset_host_seconds": pitch.get("onset_host_seconds", 0),
					"capture_session": capture, "epoch": epoch,
					"arpeggio_final": staggered and final and requires_attack and not unpitched,
					"detector": pitch.get("recognition_path", "native")}
				if not lead.is_empty():
					var age := sample_host - float(pitch.get("onset_host_seconds", 0.0))
					var reviewing := _review_bend_lead(proof, lead, prior_evidence, onset, age)
					if reviewing:
						_wait_evidence[id]["linked_review"] = true
						review_low = true
					# A final generic label may precede the coupled analysis by a
					# hop. Keep the unspent lead through the same high-note review.
					var pending_high := age >= 0 and age < BEND_REVIEW_SEC and attacks.any(func(m: int) -> bool:
						return m >= int(paired_targets[1]._upward_bend_base) + 12)
					if reviewing or pending_high or not final or not pitch.get("onset_evidence_complete", false):
						_wait_evidence[id]["bend_lead"] = lead
				if _wait_low_legato_enabled and pitch.has("low_legato_epoch"):
					_wait_evidence[id]["low_legato_epoch"] = pitch.low_legato_epoch
		var has_evidence := _wait_evidence.has(id) and (not staggered or has_attack or same_capture)
		if requires_attack and has_evidence: has_attack_evidence = true
		var held := int(clock_usec.call()) < (_harmonic_until_wall if harmonic else _sounding_until_wall) and _pitch_matches(note, tick, int(_wait_evidence.get(id, {}).get("heard_midi", -1)))
		if held and bend:
			var held_midi := _matching_bend_hold(note, tick, claimed_bend_holds)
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
				has_attack_evidence = true
		# A linked shift slide may use measured motion into held tie voices or
		# into a single target on a track that accepts continuous shift slides.
		var mixed_shift: bool = mixed_ties and linked_slide and note.get("techniques", []).has("shift_slide")
		var continuous_shift: bool = linked_slide and note.get("_accept_continuous_shift_slide", false) \
			and (group.size() == 1 or _continuous_slide_pair(group))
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
					if continuous_shift and _bound_reason == "linked_slide_trajectory":
						slide_arrival_wall = int(arrival.arrival_usec)
					if origin >= 0 and origin != midi:
						resolved_origins.append(origin)
						if _bound_reason != "linked_slide_trajectory": has_attack_evidence = true
					if _bound_reason == "linked_slide_trajectory" and (near or (group.size() == 1 and not requires_attack \
							and not _wait_error_keys.has(key) and _slide_tracker.verified_turnaround_return(note, predecessor, pitch, _pitch_sources.sample_usec))):
						has_attack_evidence = true
			if not continuation and current_input:
				var origin := _pending_hammer_pull_origin(note, predecessor, pitch)
				if linked_slide and not predecessor.is_empty() and predecessor.status == "hit":
					origin = _slide_tracker.sounding_origin(note, _pitch_sources.sample_usec, onset)
				if origin >= 0: approaching_origins.append(origin)
			if not requires_attack: held = continuation
		var present: bool
		if not requires_attack:
			var origin := _settled_legato_origin(note, pitch) if held and not _is_tie_extension(note) else -1
			if origin >= 0 and origin != midi and continuation_paths.get(id) != "linked_slide_trajectory": has_attack_evidence = true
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
	if all_present and not paired_targets.is_empty() and bend_pair.is_empty() and not _paired_bend_attacks_align(paired_targets):
		all_present = false
		missing_voice = true
	var reduced := false
	var ordered_plucks := {}
	if not all_present and staggered and current_input and usable and _wait_ordered_plucks_enabled \
			and fast_routes_enabled and _public_dyad_wanted and probe != null and probe.clock_ready:
		if not _wait_roll_packet.is_empty(): ordered_plucks = _ordered_wait_plucks(group, pitch, expected)
		if ordered_plucks.is_empty() and _written_wait_arpeggios.has(int(group[0].get("score_chord", -1))):
			ordered_plucks = _native_backed_public_plucks(group, pitch, expected)
		if not ordered_plucks.is_empty():
			all_present = true
			has_attack_evidence = true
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
		resolved_origins.append_array(_slide_tracker.pairs.midpoints(group, pitch, _pitch_sources.sample_usec))
	# The trajectory can settle before the generic attack is final. Its
	# fading intermediate notes still belong to that completed transition.
	if fresh and current_input and final and not all_present and attacks.size() == 4 and _slide_tracker.pairs.links_target(group):
		var previous_pair: Array[Dictionary] = []
		for target in group:
			var source := _legato_predecessor(target)
			if source.get("status") == "hit": previous_pair.append(source)
		if _slide_tracker.pairs.is_source(previous_pair, group):
			var middle := _slide_tracker.pairs.midpoints(previous_pair, pitch, _pitch_sources.sample_usec)
			if middle.size() == 2 and attacks.has(middle[0]) and attacks.has(middle[1]) \
					and attacks.has(int(previous_pair[0].midi)) and attacks.has(int(previous_pair[1].midi)):
				_complete_wait_onset(session, onset)
				return
	var tolerated_extras: Array[int] = replaced_attacks
	# Wait for a final correction before counting an extra voice. No invalid
	# chord evidence can leak into the next retry.
	if usable and fresh and not expected.is_empty():
		var extras: Array[int] = []
		var current_pair: Array[Dictionary] = []
		if current_input and attacks.size() >= 2: current_pair = paired_targets
		var virtual_slide_origin := _slide_tracker.virtual_origin_subharmonic(group, pitch, _pitch_sources.sample_usec) if current_input else -1
		if not unpitched_target or reduced:
			for midi in attacks:
				if midi == virtual_slide_origin or expected.has(midi) or assisted_pitches.has(midi) or resolved_origins.has(midi) or approaching_origins.has(midi) or _expected_pitch_at(tick, midi, false, current_pair) or _protected_input(tick, midi): continue
				if group.size() == 1 and (_unconfirmed_high_bend_voice(group[0], pitch, midi) or _damped_bend_reuses_recent_voice(group[0], pitch, midi)): continue
				extras.append(midi)
		# A partial, freshly confirmed pitched group can bridge the rest of
		# this subdivision. Confirmed off-chart voices never extend the clock.
		if not extras.is_empty():
			_early_bridge_group_id = -1
			if waiting_for_input: _wait_delivery_until_wall = 0
		elif contributed_attack and not unpitched_target and not _wait_error_keys.has(key):
			_bridge_measured_attack(pitch, group_id, int(group[0]["due_usec"]))
		if all_present and bend_pair.is_empty() and not slide_start and not group.any(_relaxed_harmonic):
			# A measured re-pick at a linked slide's destination is still a pitched attack.
			# It can use the same short-rival check as a separately written single note.
			var picked_slide_landing: bool = group.size() == 1 and contributed_attack and final \
				and pitch.get("onset_evidence_complete", false) \
				and _slide_tracker.links_target(group[0])
			var allow_single_peak := _single_pick_recall_enabled and group.size() == 1 \
				and (picked_slide_landing or _plain_public_notes(group).size() == 1)
			for midi in _independent_chord_extras(pitch, observed if reduced else expected, unpitched_target, allow_single_peak):
				if expected.has(midi): continue
				if assisted_pitches.has(midi) or resolved_origins.has(midi) or _expected_pitch_at(tick, midi, unpitched_target, current_pair) or _protected_input(tick, midi) or extras.has(midi): continue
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
			# The pair's PCM analysis can settle one hop after the generic
			# attack labels. Give suspicious high products a bounded revision.
			var attack_age := sample_host - float(pitch.get("onset_host_seconds", 0.0))
			if not paired_targets.is_empty() and current_input and group_id == _bend_pair_target \
					and attack_age >= 0.0 and attack_age < BEND_REVIEW_SEC:
				if extras.any(func(midi: int) -> bool: return midi >= int(paired_targets[1]._upward_bend_base) + 12): return
				if review_low and _pending_bend_extras(pitch, paired_targets, attacks, extras): return
			var isolated_slide := all_present and group.size() == 1 and int(group[0].get("slide_out_type", 0)) == 2 \
				and _slide_tracker.confirms_isolated_origin(group[0], pitch)
			var isolated_bend := group.size() == 1 and current_input and _isolated_bend_base(group[0], pitch, extras)
			var measured := observed if reduced else expected
			if all_present and (isolated_slide or isolated_bend or AttackNoiseEvidence.tolerates(pitch, measured, extras)
					or (_transient_residue_enabled and current_input and not unpitched_target and not staggered
						and AttackNoiseEvidence.transient_residue(pitch, measured, extras))):
				tolerated_extras.append_array(extras)
				extras.clear()
		if not extras.is_empty():
			_reject_wait_evidence_through(session, onset)
			if not final or attack_tick < count_in_until: return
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
			_emit_chord_judgment(chord_feedback_group(group[0]), last_grade, 0.0, key)
			changed.emit()
			return
	if _wait_error_keys.has(key) and not _wait_error_keys[key].all(resolved_origins.has):
		_reject_wait_evidence_through(session, onset)
		return
	if not all_present: return
	var first_wall := int(coordinates.wall)
	# Grade the first string even when the companion supplied its attack.
	# Merging these plucks into the live evidence still waits for acceptance.
	var first_evidence: Dictionary = ordered_plucks.get(group_id, _wait_evidence.get(group_id, {}))
	# The two accepted plucks own the grade, regardless of chart/packet order.
	# Only compare their actual onsets, never aliases or an earlier failed attempt.
	var double_bend := _double_bend_attack(group)
	if double_bend:
		var other: Dictionary = _wait_evidence.get(int(group[1].id), {})
		var other_host := float(other.get("onset_host_seconds", 0))
		var host := float(first_evidence.get("onset_host_seconds", 0))
		if other_host > 0 and (host <= 0 or other_host < host):
			first_evidence = other
		elif other_host <= 0 and host <= 0 and int(other.get("wall_usec", first_wall)) < int(first_evidence.get("wall_usec", first_wall)):
			first_evidence = other
		first_wall = int(first_evidence.get("wall_usec", first_wall))
	var first_host := float(first_evidence.get("onset_host_seconds", pitch.get("onset_host_seconds", 0)))
	if probe != null and probe.clock_ready and first_host > 0: first_wall = probe.host_to_ticks_usec(first_host)
	var input_tick := _recognition_tick(first_wall)
	var due := int(group[0].due_usec)
	if not group[0].get("attack_required", true): input_tick = _recognition_tick(sample_wall)
	if slide_arrival_wall >= _input_wall_floor:
		# A measured slide is timed at its landing. Once the backing has
		# stopped for this target, a retry lands on the held chart clock.
		input_tick = _wait_at_usec if waiting_for_input and slide_arrival_wall >= _wait_started_wall \
			and slide_arrival_wall >= _wait_delivery_until_wall else _recognition_tick(slide_arrival_wall)
	# Verified connected motion shares the original pick. Keep the existing
	# technique grade when that pick predates the landing by a full window.
	if wait_mode and has_attack_evidence and continuation_paths.size() == group.size():
		if input_tick < due - roundi(active_hit_window_ms * 1000): input_tick = due
	elif not _wait_attack_allowed(group, input_tick):
		return
	if sustain_group:
		var held_tick := _recognition_tick(sample_wall)
		if not current_input or held_tick < due or held_tick > due + roundi(active_hit_window_ms * 1000): return
	var timing := 0.0 if sustain_group else float(input_tick - due) / 1000.0
	var grade := "PERFECT" if sustain_group else grade_for(timing, active_timing_scale)
	if grade == "MISS": return
	if not has_attack_evidence and not near: return
	# The first stable confirmation covers the interval since this pick.
	# Historical revisions and stopped transport do not establish a new hold.
	# A validated split bend is one attack for both grade and fluency.
	# Never extend delivery grace or waive a genuine wait for the second string.
	var measured_pair := double_bend and current_input and first_host > 0 and probe != null and probe.clock_ready \
		and _paired_bend_attacks_align(group)
	var punctual_bend := measured_pair and waiting_for_input and wait_delivery_open() \
		and absi(first_wall - _wait_started_wall) <= roundi(PERFECT_MS * 1000)
	var use_pluck_times := measured_pair and (not waiting_for_input or punctual_bend)
	var sustain_start := input_tick + _active_offset_usec if current_input and (not waiting_for_input or punctual_bend) else tick
	if reduced:
		for note in group:
			if not sounding_group.has(note): _omit_chord_voice(note, onset, session)
	if not ordered_plucks.is_empty():
		_wait_evidence.merge(ordered_plucks, true)
		_wait_roll_packet = {}
	for note in sounding_group:
		var evidence: Dictionary = _wait_evidence.get(int(note.id), {})
		var heard_midi := int(evidence.get("heard_midi", _attack_midi(note, attacks)))
		var voice_start := sustain_start
		if use_pluck_times:
			var picked := float(evidence.get("onset_host_seconds", 0))
			if picked > first_host: voice_start = probe.host_to_ticks_usec(picked) - _wait_shift_usec
		_award_note(note, grade, timing, voice_start, heard_midi, double_bend)
		if not sustain_group and is_same(note, sounding_group[0]):
			# The first award captures the pre-attack rewind point.
			last_heard = note_name(attacks[0]) if not attacks.is_empty() else ""
			var mapped := bool(coordinates.mapped) or (probe != null and probe.clock_ready and first_host > 0)
			var latency := float(pitch.get("recognition_latency_ms", -1))
			_set_attack_timing(input_tick, due, mapped, latency)
			_record_hit_timing(timing, mapped, latency)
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
		if not bend_pair.is_empty(): path = "paired_bend"
		elif slide_start: path = "slide_pair"
		elif ordered_plucks.has(int(note.id)):
			path = "ordered_public_plucks" if evidence.detector == "public_attack" else "ordered_arpeggio"
		elif pitch.get("public_chord_confirmed", false): path = "public_chord"
		elif pitch.get("public_dyad_confirmed", false): path = "public_dyad"
		var sustain_only: bool = _is_tie_extension(note) and not note.get("attack_required", true)
		var reason := "sustain_continuation" if sustain_only else ("wait_correct" if wait_mode else "attack")
		var event := {"id": note["id"], "grade": grade, "reason": reason, "timing_ms": timing,
			"legato_source": legato_source,
			"sustain_only": sustain_only,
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
	if not sustain_group:
		last_grade = grade
		if not sounding_group.is_empty(): _emit_chord_judgment(chord_feedback_group(sounding_group[0]), last_grade, timing, key)
		judgement_until_usec = tick + 500000
	_finish_wait(sounding_group, false, punctual_bend)
	if double_bend:
		_advance_sustain(_now(), int(group[0].id) if use_pluck_times else -1)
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
	if FastAttack.has_established_rival(_fast_latest_pitch, wanted, _public_dyad_route.has_rival_edge):
		if source.detector != "joint_pitch_set" or not packet.get("joint_revisits_omission", false): return false
		var first := minf(origin, float(owner.onset_host_seconds))
		if not (latest_origin > 0.0 and first - latest_origin > .200 and _fast_latest_pitch.get("recognition_final", false)): return false
		if heard.size() != wanted.size() or not wanted.all(heard.has): return false
		if _public_dyad_route.has_current_extra(source.capture_session, source.epoch, first - .045, sample, wanted): return false
		source = owner.duplicate()
		packet["witness_detector"] = "joint_pitch_set"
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


func _voice_packet(packet: Dictionary) -> Dictionary:
	if not packet.has("integrated_edge"): return {}
	var row := {}
	for key in ["integrated_edge", "integrated_step", "u23", "u42", "u44", "u48"]:
		if packet.has(key): row[key] = packet[key]
	return row



# A half-hop update reuses the current pick.
func _voice_pulse(packet: Dictionary) -> void:
	if probe == null or not probe.clock_ready or not packet.get("gate_open", false): return
	if packet.get("session_id") != probe.score_point_session() or int(packet.get("discontinuities", -1)) != _pitch_sources.epoch: return
	var sample := float(packet.get("sample_host_seconds", 0))
	var pcm := float(packet.get("pcm_available_host_seconds", 0))
	var decision := float(packet.get("decision_host_seconds", 0))
	var now := float(clock_usec.call()) / 1e6 + probe.clock_offset_seconds
	if not (sample > 0 and sample <= pcm and pcm <= decision and decision <= now + .000001 and now - sample <= .090): return
	if packet.get("u15", []).size() != 5 or not packet.has("ownership"): return
	if not _target_presence or _presence_frames.is_empty() or _presence_context != _pitch_sources.context: return
	var previous: Dictionary = _presence_frames.back()
	var at := sample
	if previous.margin < 0 or previous.epoch != _pitch_sources.epoch: return
	if at <= previous.host or at - previous.host > previous.hop: return
	var frame := previous.duplicate()
	frame.integrated = _voice_packet(packet)
	frame.u15 = packet.u15
	frame.ownership = packet.ownership
	var observed: Array[int] = []
	for proposal in packet.u15[1]:
		var midi := int(proposal)
		if int(packet.ownership.get(str(midi), 0)) > 0:
			observed.append(midi)
	if observed.is_empty(): return
	var position := _fast_group(_recognition_tick(probe.host_to_ticks_usec(at)))
	if position.is_empty() or not _presence_group(position): return
	for note in position:
		if not note.get("techniques", []).is_empty() or note.get("score_assist",false): return
		if _is_tie_extension(note) or not observed.has(int(note.midi)): return
		if position.size() >= 3 and not _reports_midi(packet.u15[2], int(note.midi)): return
	_query_presence(at, observed, frame, observed.duplicate())


func _origin42(group: Array[Dictionary], tick: int) -> bool:
	if wait_mode: return _wait_attack_allowed(group, tick)
	if group.size() != 2: return true
	for member in group:
		if not member.get("techniques", []).is_empty() or member.get("score_assist", false): return true
	return tick >= int(group[0].due_usec) - 150000
