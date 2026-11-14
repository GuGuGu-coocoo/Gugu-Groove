class_name GuitarAttackNoiseEvidence
extends RefCounted
## Conservative FB-138 policy. No inferred/missing target can be supplied here.
## Peak levels and supported hops belong to this attack, never the live tail.
const MIN_LEVEL_GAP_DB := 18.0
const MAX_NOISE_SUPPORT_MS := 40.0
const EARLY_FIT_MIN_COVERAGE := 0.97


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


static func extra_candidates(pitch: Dictionary, targets: Array[int], mixed_with_dead := false) -> Array[int]:
	var result: Array[int] = []
	if targets.is_empty(): return result
	var onset := int(pitch.get("onset_id", 0))
	var attack_time := float(pitch.get("onset_host_seconds", 0.0))
	var observed_until := float(pitch.get("onset_evidence_observed_until_host_seconds", 0.0))
	var weakest_target := INF
	var all_measured := true
	for midi in targets:
		var found := false
		for item: Dictionary in pitch.get("onset_evidence", []):
			if int(item.get("midi", -1)) == midi and int(item.get("onset_id", 0)) == onset and _valid(item, attack_time, observed_until):
				weakest_target = minf(weakest_target, float(item["peak_level_db"]))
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
		if not target_fit.is_empty() and _expired_pick_peak(item, midi, targets, pitch, target_fit, weakest_target): continue
		if not result.has(midi): result.append(midi)
	return result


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
	if weakest_target - float(item["peak_level_db"]) < 3.0103: return false
	for active: Variant in pitch.get("active_midis", []):
		if int(active) == midi: return false
	var end := float(fit["source_host_seconds"])
	var last := float(item["last_observed_host_seconds"])
	var window := float(item.get("window_ms", 0.0)) * 0.001
	if window <= 0.0 or end - last < window or float(item["support_ms"]) > _support_budget_ms(pitch) + 0.000001: return false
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
			peers += 1
			if peers >= 2: return true
	return false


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
