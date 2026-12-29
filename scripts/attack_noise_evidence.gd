class_name GuitarAttackNoiseEvidence
extends RefCounted
## No inferred/missing target can be supplied here.
## Peak levels and supported hops belong to this attack, never the live tail.
const MIN_LEVEL_GAP_DB := 18.0
const MAX_NOISE_SUPPORT_MS := 40.0
const EARLY_FIT_MIN_COVERAGE := 0.97
const PICK_PAIR_MIN_FIT_COVERAGE := 0.98
const PICK_PAIR_MIN_LEVEL_GAP_DB := 10.0
const UPPER_PARTIAL_MIN_GAP_DB := 16.0
const UPPER_PARTIAL_MIN_WEAKEST_GAP_DB := 6.0
const UPPER_PARTIAL_MAX_SUPPORT_MS := 24.0
const LEGATO_PICK_SUPPORT_MS := 24.0
const LEGATO_PICK_MAX_AGE_SECONDS := 0.047
const LEGATO_PICK_MIN_GAP_DB := 14.0


# Approximate energy by peak power times supported duration. The relative
# budget is shared by all competing peaks, never reset for each extra.
static func transient_residue(pitch: Dictionary, targets: Array[int], extras: Array[int]) -> bool:
	if targets.is_empty() or extras.is_empty() or not pitch.get("recognition_measured", false): return false
	if not pitch.get("recognition_final", false) or not pitch.get("onset_evidence_complete", false): return false
	if pitch.get("attack_revision_only", false): return false
	var onset := int(pitch.get("onset_id", 0))
	var origin := float(pitch.get("onset_host_seconds", 0))
	var sample := float(pitch.get("sample_host_seconds", 0))
	var end := float(pitch.get("onset_evidence_observed_until_host_seconds", 0))
	var model: Dictionary = pitch.get("causal_model", {})
	var row := float(model.get("source_end_host_seconds", 0))
	if onset <= 0 or model.get("silent", true) or not (origin > 0 and origin < end and end <= sample + .000001
			and sample - origin <= .220 and sample - .040 <= row and row <= sample and row > origin): return false
	var played := PackedInt32Array(pitch.get("onset_notes", []))
	var active := PackedInt32Array(pitch.get("active_midis", []))
	var present := PackedInt32Array(model.get("present_midis", []))
	if played.size() != targets.size(): return false
	var weakest_power := INF
	var weakest_peak := INF
	for midi in targets:
		if not played.has(midi) or not active.has(midi) or not present.has(midi): return false
		var voice := _measured_voice(pitch.get("onset_evidence", []), midi, onset, origin, end)
		if voice.is_empty() or float(voice.support_ms) < 65 or end - float(voice.last_observed_host_seconds) > .040: return false
		weakest_power = minf(weakest_power, float(voice.peak_level_db) + 10.0 * log(float(voice.support_ms)) / log(10.0))
		weakest_peak = minf(weakest_peak, float(voice.peak_level_db))
	var fraction := 0.0
	for midi in extras:
		if active.has(midi) or present.has(midi) or played.has(midi): return false
		var noise := _measured_voice(pitch.get("onset_candidates", []), midi, onset, origin, end)
		if noise.is_empty() or float(noise.support_ms) > 60 or end - float(noise.last_observed_host_seconds) < .030: return false
		if weakest_peak - float(noise.peak_level_db) < 8.0: return false
		fraction += float(noise.support_ms) * pow(10.0, (float(noise.peak_level_db) - weakest_power) / 10.0)
	return fraction <= .05


static func _measured_voice(items: Array, midi: int, onset: int, origin: float, end: float) -> Dictionary:
	var result := {}
	for item: Dictionary in items:
		if int(item.get("midi", -1)) != midi: continue
		if not result.is_empty() or int(item.get("onset_id", -1)) != onset or not _valid(item, origin, end): return {}
		result = item
	return result


static func tolerates(pitch: Dictionary, targets: Array[int], extras: Array[int]) -> bool:
	if targets.is_empty() or extras.is_empty(): return false
	if not bool(pitch.get("recognition_final", false)) or not bool(pitch.get("onset_evidence_complete", false)): return false
	var onset := int(pitch.get("onset_id", 0))
	var attack_time := float(pitch.get("onset_host_seconds", 0.0))
	var observed_until := float(pitch.get("onset_evidence_observed_until_host_seconds", 0.0))
	if onset <= 0 or not is_finite(attack_time) or attack_time <= 0.0 or not is_finite(observed_until) or observed_until <= attack_time: return false
	# JSON numbers arrive as floats; Array.has() distinguishes float from int.
	var attacks: Array[int] = []
	for value: Variant in pitch.get("onset_notes", []): attacks.append(int(value))
	var evidence: Dictionary = {}
	for item: Variant in pitch.get("onset_evidence", []):
		if not item is Dictionary or int(item.get("onset_id", 0)) != onset: return false
		var midi := int(item.get("midi", -1))
		if evidence.has(midi): return false
		evidence[midi] = item
	var weakest_target := INF
	for midi in targets:
		if not attacks.has(midi) or not evidence.has(midi): return false
		var item: Dictionary = evidence[midi]
		if not _valid(item, attack_time, observed_until): return false
		weakest_target = minf(weakest_target, float(item["peak_level_db"]))
	# Target evidence must come from confirmed voices. Independent candidates
	# may challenge extras only, never repair missing target evidence.
	for item: Variant in pitch.get("onset_candidates", []):
		if item is Dictionary and int(item.get("onset_id", 0)) == onset and not evidence.has(int(item.get("midi", -1))):
			evidence[int(item.get("midi", -1))] = item
	for midi in extras:
		if not evidence.has(midi): return false
		var item: Dictionary = evidence[midi]
		if not _valid(item, attack_time, observed_until): return false
		if _exceeds_noise_budget(item, weakest_target, pitch): return false
	return true


static func expired_legato_extras(pitch: Dictionary, origin: int, target: int, extras: Array[int], settled_at: float) -> Array[int]:
	var expired: Array[int] = []
	if not pitch.get("recognition_final", false) or not pitch.get("onset_evidence_complete", false): return expired
	var onset := int(pitch.get("onset_id", 0))
	var attack_time := float(pitch.get("onset_host_seconds", 0.0))
	var observed_until := float(pitch.get("onset_evidence_observed_until_host_seconds", 0.0))
	if onset <= 0 or not is_finite(attack_time) or attack_time <= 0.0 or not is_finite(observed_until) or observed_until <= attack_time: return expired
	var measured := {}
	for item: Dictionary in pitch.get("onset_evidence", []):
		if int(item.get("onset_id", 0)) == onset and _valid(item, attack_time, observed_until):
			measured[int(item.midi)] = item
	if not measured.has(origin) or not measured.has(target): return expired
	var origin_db := float(measured[origin].peak_level_db)
	for item: Dictionary in pitch.get("onset_candidates", []):
		var midi := int(item.get("midi", -1))
		if not extras.has(midi) or int(item.get("onset_id", 0)) != onset or not _valid(item, attack_time, observed_until): continue
		# A narrow spectral peak can straddle a fret during the change. A
		# brief, unconfirmed adjacent peak at the loud origin can do so too.
		var midpoint := absi(midi - origin) == 1 and absi(midi - target) == 1
		var beside_origin := absi(midi - origin) == 1 and absi(midi - target) > 1 and not measured.has(midi)
		if not item.get("actual_partial_support", false) and (midpoint or beside_origin):
			var active_voice: bool = pitch.get("notes", []).any(func(voice: Dictionary) -> bool:
				return int(voice.get("midi", -1)) == midi and bool(voice.get("stable", false)))
			# Independent periodic evidence checks the settled pitch. The
			# older, longer spectral window overlaps the transition itself.
			var minimum_gap := LEGATO_PICK_MIN_GAP_DB if midpoint else MIN_LEVEL_GAP_DB
			if not active_voice and _brief_expired_peak(item, pitch, settled_at, origin_db, minimum_gap, 0.25):
				expired.append(midi)
			continue
		# A detected extra attack still vetoes. Only weak low transients
		# from the initial pick may expire before the played destination.
		if midi < mini(origin, target) - 1 and bool(item.get("actual_partial_support", false)) \
				and float(item.support_ms) <= LEGATO_PICK_SUPPORT_MS \
				and float(item.last_observed_host_seconds) - attack_time <= LEGATO_PICK_MAX_AGE_SECONDS \
				and _unconfirmed_weak_peak(item, pitch, settled_at, origin_db, LEGATO_PICK_MIN_GAP_DB):
			expired.append(midi)
	return expired


static func extra_candidates(pitch: Dictionary, targets: Array[int], mixed_with_dead := false,
		upper_partial_gap_db := UPPER_PARTIAL_MIN_GAP_DB, allow_single_pick_peak := false) -> Array[int]:
	var result: Array[int] = []
	if targets.is_empty(): return result
	var onset := int(pitch.get("onset_id", 0))
	var attack_time := float(pitch.get("onset_host_seconds", 0.0))
	var observed_until := float(pitch.get("onset_evidence_observed_until_host_seconds", 0.0))
	var weakest_target := INF
	var strongest_target := -INF
	var all_measured := true
	for midi in targets:
		var found := false
		for item: Dictionary in pitch.get("onset_evidence", []):
			if int(item.get("midi", -1)) == midi and int(item.get("onset_id", 0)) == onset and _valid(item, attack_time, observed_until):
				var level := float(item["peak_level_db"])
				weakest_target = minf(weakest_target, level)
				strongest_target = maxf(strongest_target, level)
				found = true
		if not found:
			if not mixed_with_dead: return result
			all_measured = false
	if not is_finite(weakest_target): return result
	# In a mixed pitched/dead chord the mute itself can ring. Only a measured
	# independent growing fundamental may challenge it. Keep even a weak
	# confirmed voice eligible for the normal final duration/level check.
	if mixed_with_dead:
		for item: Dictionary in pitch.get("onset_evidence", []):
			var midi := int(item.get("midi", -1))
			if targets.has(midi) or int(item.get("onset_id", 0)) != onset or not item.get("fundamental_growth", false): continue
			if not _valid(item, attack_time, observed_until): continue
			# On a rolled attack, a voice already too loud against the current
			# target is also too loud against the group's weakest target.
			if (all_measured or _exceeds_noise_budget(item, weakest_target, pitch)) and not result.has(midi): result.append(midi)
	var target_fit := _target_only_fit(pitch, targets, attack_time, observed_until) if all_measured and not mixed_with_dead else {}
	for item: Dictionary in pitch.get("onset_candidates", []):
		var midi := int(item.get("midi", -1))
		if targets.has(midi) or int(item.get("onset_id", 0)) != onset or not _valid(item, attack_time, observed_until): continue
		if not bool(item.get("fundamental_growth", false)): continue
		if not _exceeds_noise_budget(item, weakest_target, pitch): continue
		if not target_fit.is_empty():
			if _expired_pick_peak(item, midi, targets, pitch, target_fit, weakest_target): continue
			if _expired_upper_partial(item, targets, pitch, target_fit, weakest_target, strongest_target, upper_partial_gap_db): continue
			if allow_single_pick_peak and _expired_single_pick_peak(item, targets[0], pitch, target_fit, weakest_target): continue
		if not result.has(midi): result.append(midi)
	return result


static func _expired_single_pick_peak(item: Dictionary, target: int, pitch: Dictionary, fit: Dictionary, target_db: float) -> bool:
	var coverage := float(fit.get("coverage", 0.0))
	if fit.get("coverage_method") != "actual_partial_nnls_v1" or not is_finite(coverage) or coverage < EARLY_FIT_MIN_COVERAGE: return false
	if absi(int(item.midi) - target) == 1 or fit.get("prior_midis", []).size() != 1: return false
	var attacked: Array = pitch.get("onset_notes", [])
	if attacked.size() != 1 or int(attacked[0]) != target: return false
	var last := float(item.last_observed_host_seconds)
	var end := float(fit.source_host_seconds)
	if last <= end - float(fit.window_ms) * .001:
		if _unconfirmed_weak_peak(item, pitch, end, target_db, 15.0): return true
	var hop := maxf(.005, float(pitch.get("hop_ms", 0.0)) * .001)
	if end - last + .000001 < hop or float(item.support_ms) > UPPER_PARTIAL_MAX_SUPPORT_MS: return false
	var level := float(item.get("level_db", INF))
	if not is_finite(level) or target_db - level < MIN_LEVEL_GAP_DB or float(item.peak_level_db) - level < 9.0: return false
	return _unconfirmed_weak_peak(item, pitch, end, target_db, 12.0, 0.0)


# Upper partials from different strings can generate a competing pitch
# candidate during the attack. Check the later exact fit only after that
# unconfirmed candidate has vanished.
static func _expired_upper_partial(item: Dictionary, targets: Array[int], pitch: Dictionary, fit: Dictionary,
		weakest_target: float, strongest_target: float, minimum_gap: float) -> bool:
	if targets.size() < 3 or fit.get("prior_midis", []).size() != targets.size(): return false
	var coverage := float(fit.get("coverage", 0.0))
	if fit.get("coverage_method") != "actual_partial_nnls_v1" or not is_finite(coverage) or coverage < EARLY_FIT_MIN_COVERAGE: return false
	if not bool(item.get("actual_partial_support", false)) or float(item.support_ms) > UPPER_PARTIAL_MAX_SUPPORT_MS: return false
	var midi := int(item.midi)
	var end := float(fit.source_host_seconds)
	if end - float(item.last_observed_host_seconds) < float(fit.window_ms) * .001: return false
	if strongest_target - float(item.peak_level_db) < minimum_gap: return false
	if not _unconfirmed_weak_peak(item, pitch, end, weakest_target, UPPER_PARTIAL_MIN_WEAKEST_GAP_DB): return false
	var neighbors := 0
	for target in targets:
		# Closest semitone offsets for the third through sixth harmonics.
		for partial in [19, 24, 28, 31]:
			if absi(midi - target - partial) > 1: continue
			neighbors += 1
			if neighbors >= 2: return true
			break
	return false


# A pick can briefly excite several low-frequency peaks under a clean treble
# attack. Retain ambiguous peaks unless the same attack also has a long-window
# spectral fit. Earlier release also checks which voices actually stabilized.
static func _target_only_fit(pitch: Dictionary, targets: Array[int], attack_time: float, observed_until: float) -> Dictionary:
	if bool(pitch.get("attack_revision_only", false)): return {}
	var model: Dictionary = pitch.get("causal_model", {})
	var fit: Dictionary = model.get("refinement", {})
	if not bool(model.get("available", false)) or bool(model.get("silent", true)) or not bool(fit.get("applied", false)): return {}
	if int(fit.get("veto_midi", -1)) >= 0 or observed_until <= attack_time: return {}
	var fitted: Array[int] = []
	fitted.assign(fit.get("prior_midis", []))
	if fitted.is_empty(): return {}
	for midi in targets:
		if not fitted.has(midi): return {}
	var end := float(fit.get("source_host_seconds", 0.0))
	var window := float(fit.get("window_ms", 0.0)) * 0.001
	if not is_finite(end) or not is_finite(window) or window <= 0.0: return {}
	if end - window < attack_time or end > observed_until + 0.000001: return {}
	if fitted.size() == targets.size() and bool(pitch.get("onset_evidence_complete", false)) and bool(pitch.get("recognition_final", false)):
		return fit
	# Earlier release requires a resolved voice for every target and at most
	# 3% residual spectral energy. The model prior can still propose pitches
	# which never developed a measured attack or a stable voice.
	var coverage := float(fit.get("coverage", -1.0))
	if not is_finite(coverage) or coverage < EARLY_FIT_MIN_COVERAGE: return {}
	var voices: Array = pitch.get("notes", [])
	if voices.size() != targets.size(): return {}
	var remaining := targets.duplicate()
	for voice: Dictionary in voices:
		var midi := int(voice.get("midi", -1))
		if not bool(voice.get("stable", false)) or not remaining.has(midi): return {}
		remaining.erase(midi)
	for midi in fitted:
		if targets.has(midi): continue
		for row: Dictionary in pitch.get("onset_candidates", []):
			if int(row.get("midi", -1)) == midi: return {}
	return fit


static func _expired_pick_peak(item: Dictionary, midi: int, targets: Array[int], pitch: Dictionary, fit: Dictionary, weakest_target: float) -> bool:
	if not bool(item.get("actual_partial_support", false)) or midi >= int(targets.min()) - 1: return false
	# An unconfirmed peak carrying half the power of the weakest target
	# remains material, even when several bass pitches appear together.
	var end := float(fit["source_host_seconds"])
	var last := float(item["last_observed_host_seconds"])
	if not _brief_expired_peak(item, pitch, end, weakest_target, 3.0103): return false
	# Two peaks suffice only under a completed exact chord fit. Both must
	# have lost their independent support before the later analysis window.
	var coverage := float(fit.get("coverage", -1.0))
	var fitted: Array = fit.get("prior_midis", [])
	var exact_final_fit: bool = targets.size() >= 3 and fitted.size() == targets.size() \
		and bool(pitch.get("recognition_measured", false)) and bool(pitch.get("recognition_final", false)) \
		and bool(pitch.get("onset_evidence_complete", false)) \
		and fit.get("coverage_method") == "actual_partial_nnls_v1" \
		and is_finite(coverage) and coverage >= PICK_PAIR_MIN_FIT_COVERAGE
	var can_use_pair: bool = exact_final_fit and _unconfirmed_weak_peak(item, pitch, end, weakest_target)
	# Broadband pick noise produces similarly loud, simultaneous peaks at
	# several unrelated pitches. A solitary short, strong bass note still
	# vetoes the attack even when it decays before the model's later window.
	var peers := 0
	for peer: Dictionary in pitch.get("onset_candidates", []):
		var other := int(peer.get("midi", -1))
		if not bool(peer.get("actual_partial_support", false)) or other >= int(targets.min()) - 1: continue
		if absi(other - midi) < 2: continue
		if peer.get("onset_id") != item["onset_id"] or not _valid(peer, float(pitch["onset_host_seconds"]), float(pitch["onset_evidence_observed_until_host_seconds"])): continue
		if absf(float(peer["peak_level_db"]) - float(item["peak_level_db"])) > 6.0: continue
		if float(peer["first_observed_host_seconds"]) <= last and float(peer["last_observed_host_seconds"]) >= float(item["first_observed_host_seconds"]):
			if can_use_pair and _unconfirmed_weak_peak(peer, pitch, end, weakest_target): return true
			peers += 1
			if peers >= 2: return true
	return false


static func _brief_expired_peak(item: Dictionary, pitch: Dictionary, end: float, weakest_target: float, gap_db: float, window_fraction := 1.0) -> bool:
	if weakest_target - float(item["peak_level_db"]) < gap_db: return false
	var midi := int(item["midi"])
	for active: Variant in pitch.get("active_midis", []):
		if int(active) == midi: return false
	var window := float(item.get("window_ms", 0.0)) * 0.001
	return is_finite(window) and window > 0.0 and end - float(item["last_observed_host_seconds"]) >= window * window_fraction \
		and float(item["support_ms"]) <= _support_budget_ms(pitch) + 0.000001


static func _unconfirmed_weak_peak(item: Dictionary, pitch: Dictionary, end: float, weakest_target: float,
		gap_db := PICK_PAIR_MIN_LEVEL_GAP_DB, window_fraction := 1.0) -> bool:
	if not bool(item.get("fundamental_growth", false)): return false
	if not _brief_expired_peak(item, pitch, end, weakest_target, gap_db, window_fraction): return false
	var midi := int(item["midi"])
	for note: Variant in pitch.get("onset_notes", []):
		if int(note) == midi: return false
	for evidence: Dictionary in pitch.get("onset_evidence", []):
		if int(evidence.get("midi", -1)) == midi and int(evidence.get("onset_id", 0)) == int(item["onset_id"]): return false
	for voice: Dictionary in pitch.get("notes", []):
		if int(voice.get("midi", -1)) == midi and bool(voice.get("stable", false)): return false
	return true


static func _exceeds_noise_budget(item: Dictionary, weakest_target: float, pitch: Dictionary) -> bool:
	return weakest_target - float(item["peak_level_db"]) < MIN_LEVEL_GAP_DB \
		or float(item["support_ms"]) > _support_budget_ms(pitch) + 0.000001


static func _support_budget_ms(pitch: Dictionary) -> float:
	# Support counts whole analysis hops. Compare with the nearest realizable
	# 40ms budget; keep legacy packets without a valid hop on the strict limit.
	var hop := float(pitch.get("hop_ms", 0.0))
	if not is_finite(hop) or hop <= 0.0 or hop > MAX_NOISE_SUPPORT_MS: return MAX_NOISE_SUPPORT_MS
	return float(roundi(MAX_NOISE_SUPPORT_MS / hop)) * hop


static func _valid(item: Dictionary, attack_time: float, observed_until: float) -> bool:
	for key in ["peak_level_db", "peak_amplitude", "support_ms", "first_observed_host_seconds", "last_observed_host_seconds"]:
		if not item.has(key) or not is_finite(float(item[key])): return false
	var first := float(item["first_observed_host_seconds"])
	var last := float(item["last_observed_host_seconds"])
	return float(item["peak_amplitude"]) > 0.0 and float(item["support_ms"]) > 0.0 \
		and first >= attack_time and last >= first and last <= observed_until + 0.000001
