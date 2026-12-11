extends RefCounted
## A second expert for an already waiting group. The note needs a measured new
## attack and independent pitch support. Only the witnessed tone earns credit.

const FastAttack = preload("res://scripts/fast_attack_route.gd")
const NoiseEvidence = preload("res://scripts/attack_noise_evidence.gd")

static func observed(pitch: Dictionary, wanted: Array[int], edges: Array[Dictionary], allow_exact_native := true) -> Array[int]:
	var onset := int(pitch.get("onset_id", 0))
	var origin := float(pitch.get("onset_host_seconds", 0))
	var sample := float(pitch.get("sample_host_seconds", 0))
	if onset <= 0 or sample < origin or sample - origin > 0.125: return []
	if wanted.size() == 2 and _has_dyad_rival(pitch, wanted, onset, origin, sample): return []
	var stable := {}
	for voice: Dictionary in pitch.get("notes", []):
		if voice.get("stable", false) and absf(float(voice.get("cents", 100))) <= 45:
			stable[int(voice.midi)] = true
	var rising := {}
	var strongest := -INF
	for row: Dictionary in pitch.get("onset_candidates", []):
		if int(row.get("onset_id", 0)) != onset or not row.get("fundamental_growth", false): continue
		if int(row.get("growth_hops", 0)) < 2 or int(row.get("harmonic_support", 0)) < 2: continue
		var db := float(row.get("peak_level_db", -INF))
		if not is_finite(db): continue
		var midi := int(row.midi)
		rising[midi] = db
		strongest = maxf(strongest, db)
	var picked := {}
	for e in edges: picked[int(e.midi)] = true
	var measured := PackedInt32Array()
	if allow_exact_native and pitch.get("recognition_measured", false) and not pitch.get("attack_revision_only", false):
		var attacked := PackedInt32Array(pitch.get("onset_notes", []))
		var model: Dictionary = pitch.get("causal_model", {})
		var model_end := float(model.get("source_end_host_seconds", 0.0))
		if attacked.size() == wanted.size() and wanted.all(attacked.has) and model.get("available", false) \
				and model_end >= origin and model_end <= sample and sample - model_end <= .040:
			var present := PackedInt32Array(model.get("present_midis", []))
			if wanted.all(present.has): measured = attacked
	var out: Array[int] = []
	for midi: int in wanted:
		if not rising.has(midi) or float(rising[midi]) < strongest - 9.0: continue
		if not picked.has(midi) and not (measured.has(midi) and stable.has(midi)): continue
		# A fresh adjacent-fret competitor can distinguish a changed third
		# even when louder unchanged voices agree with the score.
		var rival := false
		for other: int in rising:
			if wanted.has(other) or float(rising[other]) < float(rising[midi]) - 4.0: continue
			if absi(other-midi) <= 1 or (other < wanted.min() - 2 and stable.has(other)): rival = true
		if not rival: out.append(midi)
	# The additional native evidence may complete the voicing. It cannot
	# make a partial strum eligible for the existing optional-voice policy.
	if not measured.is_empty() and out.size() != wanted.size():
		out = out.filter(func(midi: int) -> bool: return picked.has(midi))
	if wanted.size() >= 3:
		if out.size() < 2: return []
		var has_lower := out.has(wanted.min())
		var independent := 0
		for midi: int in out:
			if picked.has(midi): independent += 1
		if independent < 2 and not (has_lower and independent == 1): return []
		for partner: int in wanted:
			if out.has(partner): continue
			for other: int in rising:
				if not wanted.has(other) and absi(other - partner) == 1 and float(rising[other]) >= strongest - 12.0: return []
	if out.size() == 1:
		var main := out[0]
		var companion := false
		for partner: int in wanted:
			if partner == main: continue
			for other: int in rising:
				if not wanted.has(other) and absi(other - partner) == 1 and float(rising[other]) > float(rising[main]) - 12.0: return []
			if stable.has(partner) or float(rising.get(partner, -INF)) >= float(rising[main]) - 16.0:
				companion = true
		if not companion: return []
	return out


# Distinct string attacks can share a broadband onset identity. Require
# fresh growth on each pitch and agreement from the causal pitch model.
static func rolled_attack(pitch: Dictionary, bass: int, upper: Array[int], spacing: float) -> float:
	if upper.size() < 2 or bass >= upper.min(): return 0.0
	if not pitch.get("recognition_measured", false) or pitch.get("attack_revision_only", false): return 0.0
	var onset := int(pitch.get("onset_id", 0))
	var origin := float(pitch.get("onset_host_seconds", 0.0))
	var sample := float(pitch.get("sample_host_seconds", 0.0))
	if onset <= 0 or origin <= 0.0 or sample < origin or sample - origin > .125: return 0.0
	var wanted := upper.duplicate()
	wanted.append(bass)
	var attacks: Array[int] = []
	attacks.assign(pitch.get("onset_notes", []))
	if not attacks.has(bass) or not attacks.all(wanted.has): return 0.0
	var present: Array[int] = []
	present.assign(pitch.get("causal_model", {}).get("present_midis", []))
	var stable := {}
	for voice in pitch.get("notes", []):
		if voice.get("stable", false) and absf(float(voice.get("cents", 99.0))) <= 35.0:
			stable[int(voice.midi)] = true
	var beginnings := {}
	for row in pitch.get("onset_candidates", []):
		var midi := int(row.midi)
		if int(row.get("onset_id", 0)) != onset or not row.get("fundamental_growth", false): continue
		if not stable.has(midi) or not present.has(midi): continue
		var growth := int(row.get("growth_hops", 0))
		if not wanted.has(midi):
			if growth >= 3: return 0.0
			continue
		if growth < 4 or int(row.get("harmonic_support", 0)) < 3: continue
		if not attacks.has(midi) and not row.get("actual_partial_support", false): continue
		var start := float(row.get("first_observed_host_seconds", 0.0))
		var end := float(row.get("last_observed_host_seconds", 0.0))
		if start < origin or end < start or end > sample + .000001 or sample - end > .030: continue
		beginnings[midi] = start
	if beginnings.size() != wanted.size(): return 0.0
	var upper_beginnings: Array[float] = []
	for midi in upper: upper_beginnings.append(float(beginnings[midi]))
	upper_beginnings.sort()
	# The upper strings need their own later rise and a compact attack.
	if upper_beginnings[0] - float(beginnings[bass]) < .014 or upper_beginnings[-1] - upper_beginnings[0] > .034: return 0.0
	var upper_origin := upper_beginnings[upper_beginnings.size() >> 1]
	return upper_origin if absf(upper_origin - origin - spacing) <= .030 else 0.0


# Resolve a disputed extra pitch using the causal fit, stable pitch and fresh
# harmonic growth on each written string. A real competing partial still vetoes.
static func refined_voicing(pitch: Dictionary, wanted: Array[int]) -> bool:
	if wanted.size() < 3 or not pitch.get("recognition_measured", false) or pitch.get("attack_revision_only", false): return false
	var onset := int(pitch.get("onset_id", 0))
	var origin := float(pitch.get("onset_host_seconds", 0.0))
	var sample := float(pitch.get("sample_host_seconds", 0.0))
	if onset <= 0 or origin <= 0.0 or sample < origin or sample - origin > .160: return false
	var attacks: Array[int] = []
	attacks.assign(pitch.get("onset_notes", []))
	if attacks.all(wanted.has) or attacks.filter(wanted.has).size() < 2: return false
	var model: Dictionary = pitch.get("causal_model", {})
	var fit: Dictionary = model.get("refinement", {})
	if not model.get("available", false) or not fit.get("applied", false) or not fit.get("coverage_used", false): return false
	if int(fit.get("veto_midi", -1)) >= 0 or float(fit.get("coverage", 0.0)) < .90: return false
	var modeled: Array[int] = []
	modeled.assign(model.get("present_midis", []))
	if modeled.size() != wanted.size() or not wanted.all(modeled.has): return false
	var stable: Array[int] = []
	for voice in pitch.get("notes", []):
		if voice.get("stable", false) and absf(float(voice.get("cents", 100))) <= 35.0:
			stable.append(int(voice.midi))
	if not wanted.all(stable.has): return false
	var growth: Array[int] = []
	for row in pitch.get("onset_candidates", []):
		var midi := int(row.midi)
		if int(row.get("onset_id", 0)) != onset or not row.get("fundamental_growth", false): continue
		if int(row.get("growth_hops", 0)) < 4 or int(row.get("harmonic_support", 0)) < 3: continue
		var actual_partial: bool = row.get("actual_partial_support", false)
		if not wanted.has(midi):
			if actual_partial or stable.has(midi): return false
			continue
		if not attacks.has(midi) and not actual_partial: continue
		var latest := float(row.get("last_observed_host_seconds", 0.0))
		if latest >= origin and latest <= sample + .000001 and sample - latest <= .030:
			growth.append(midi)
	return wanted.all(growth.has)


static func _has_dyad_rival(pitch: Dictionary, wanted: Array[int], onset: int, origin: float, sample: float) -> bool:
	var attacks := PackedInt32Array(pitch.get("onset_notes", []))
	if not attacks.is_empty():
		var extras: Array[int] = []
		for midi: int in attacks:
			if not wanted.has(midi): extras.append(midi)
		return not extras.is_empty() and not NoiseEvidence.tolerates(pitch, wanted, extras)
	# A current wider model plus a strong acoustic contradiction is unresolved.
	var model: Dictionary = pitch.get("causal_model", {})
	var present := PackedInt32Array(model.get("present_midis", []))
	return model.get("available", false) and present.size() > wanted.size() and wanted.all(present.has) \
		and FastAttack.has_strong_contradiction(pitch, wanted, origin, false) \
		and not _resolved_target_pair(pitch, wanted, present, onset, origin, sample)


# A wider model need not erase two actually resolved voices. This exception
# cannot overrule a current independently measured attack on the model rival.
static func _resolved_target_pair(pitch: Dictionary, wanted: Array[int], present: PackedInt32Array,
		onset: int, origin: float, sample: float) -> bool:
	var stable := {}
	for voice: Dictionary in pitch.get("notes", []):
		var observed := float(voice.get("observed_host_seconds", 0.0))
		if not voice.get("stable", false) or absf(float(voice.get("cents", INF))) > 45.0: continue
		if not is_finite(observed) or observed < origin or observed > sample: continue
		stable[int(voice.midi)] = true
	if not wanted.all(func(midi: int) -> bool: return stable.has(midi)): return false
	for midi: int in present:
		if wanted.has(midi): continue
		if int(pitch.get("raw_midi", -1)) == midi or int(pitch.get("midi", -1)) == midi or stable.has(midi): return false
		for field in ["onset_evidence", "onset_candidates"]:
			for row: Dictionary in pitch.get(field, []):
				if int(row.get("midi", -1)) != midi or int(row.get("onset_id", 0)) != onset: continue
				if row.get("fundamental_growth", false) and row.get("actual_partial_support", false): return false
	return true
