extends RefCounted
## Score-conditioned, causal attack evidence. Values describe observed pitches,
## never the desired chart rewritten as detections.

static func supported(wanted: Array[int], root: int, voices: Dictionary, extras: Dictionary, public: bool) -> bool:
	if voices.is_empty() or wanted.is_empty(): return false
	var exact := wanted.size() <= 2
	var bass := int(wanted.min()) % 12
	var weight := {}
	for midi in wanted:
		var pc := midi % 12
		var degree := posmod(pc - root, 12) if root >= 0 else -1
		weight[pc] = 4.0 if degree in [3, 4] else 0.65 if degree == 7 and pc != bass else 3.0
	var confidence := {}
	var strongest_rival := 0.0
	var rivals := {}
	var lowest_match := 128
	var exact_score := 1.0
	for midi in wanted: exact_score = minf(exact_score, float(voices.get(midi, 0.0)))
	for midi: int in voices:
		var value := float(voices[midi])
		var pc := midi % 12
		if (wanted.has(midi) if exact else weight.has(pc)):
			confidence[pc] = maxf(value, float(confidence.get(pc, 0.0)))
			if value >= 0.50: lowest_match = mini(lowest_match, midi)
		else:
			rivals[pc] = true
			var penalty := float(extras.get(midi, 1.0))
			if public:
				var opposite := (root >= 0 and ((pc == (root+3)%12 and weight.has((root+4)%12)) or (pc == (root+4)%12 and weight.has((root+3)%12))))
				penalty = 0.55 if opposite else 0.25
			strongest_rival = maxf(strongest_rival, value * penalty)
	if public and not rivals.is_empty() and (wanted.size() == 1 or rivals.size() >= confidence.size()): return false
	var support := exact_score
	if not exact:
		var strong_count := 0
		var weighted := 0.0
		var total := 0.0
		for pc: int in weight:
			var value := float(confidence.get(pc, 0.0))
			if value >= 0.50: strong_count += 1
			weighted += value * float(weight[pc])
			total += float(weight[pc])
		if strong_count < 2: return false
		if not public and lowest_match % 12 != bass: return false
		support = weighted / total
		if public and int(voices.keys().min()) % 12 != bass: support *= 0.85
	return support * (1.0 - strongest_rival) >= (0.35 if public and wanted.size() >= 2 else 0.50 if public else 0.75)


static func packet_voices(pitch: Dictionary, wanted: Array[int], root: int, nearby_edges: Array[Dictionary]) -> Array[int]:
	var onset := int(pitch.get("onset_id", 0))
	var origin := float(pitch.get("onset_host_seconds", 0.0))
	var sample := float(pitch.get("sample_host_seconds", 0.0))
	if onset <= 0 or origin <= 0 or sample < origin or sample - origin > 0.160 or not pitch.has("onset_evidence"): return []
	var confidence := {}
	var levels := {}
	var attenuation := {}
	var loudest := -INF
	for e: Dictionary in pitch.get("onset_candidates", []):
		if int(e.get("onset_id", 0)) == onset: levels[int(e.midi)] = e
	for e: Dictionary in pitch.onset_evidence:
		if int(e.get("onset_id", 0)) != onset: continue
		var midi := int(e.midi)
		levels[midi] = e
		if e.get("fundamental_growth", false) or e.get("actual_partial_support", false):
			confidence[midi] = clampf(float(e.get("confidence", 0.0)), 0.0, 1.0)
	if pitch.get("recognition_measured", false):
		var measured := {}
		for voice: Dictionary in pitch.get("notes", []):
			measured[int(voice.midi)] = clampf(float(voice.get("confidence", 0.5)), 0.0, 1.0)
		for midi: int in pitch.get("onset_notes", []):
			confidence[midi] = maxf(float(measured.get(midi, 0.5)), float(confidence.get(midi, 0.0)))
	for edge in nearby_edges:
		confidence[edge.midi] = maxf(float(edge.support), float(confidence.get(edge.midi, 0.0)))
	for midi: int in confidence:
		if levels.has(midi): loudest = maxf(loudest, float(levels[midi].get("peak_level_db", -INF)))
	for midi: int in levels:
		var e: Dictionary = levels[midi]
		var relative := float(e.get("peak_level_db", INF)) - loudest
		var penalty := 0.12 if relative <= -16 else 0.38 if relative <= -10 else 1.0
		var last := float(e.get("last_observed_host_seconds", 0.0))
		if last >= origin and sample - last >= 0.020 and float(e.get("support_ms", 0)) > 0 and float(e.support_ms) <= 25:
			penalty = minf(penalty, 0.35)
		attenuation[midi] = penalty
	if not supported(wanted, root, confidence, attenuation, false): return []
	var observed: Array[int] = []
	for midi: int in confidence:
		if float(confidence[midi]) > 0: observed.append(midi)
	return observed


# Compare independent, rising fundamentals during this physical pick. A JIT
# logit carries neither loudness nor ownership of a different ringing string.
static func has_strong_contradiction(pitch: Dictionary, wanted: Array[int], public_origin: float, require_settled_packet := true) -> bool:
	var onset := int(pitch.get("onset_id", 0))
	var origin := float(pitch.get("onset_host_seconds", 0.0))
	if onset <= 0 or absf(origin - public_origin) > 0.075: return false
	var source := float(pitch.get("sample_host_seconds", 0))
	# The independent edge can precede the native analysis by several hops.
	# Only wait while a new native attack is inside its first short window.
	if require_settled_packet and source >= origin and source - origin < 0.050 and pitch.has("onset_candidates"):
		var active_target := false
		var conflict := false
		for active: int in pitch.get("active_midis", []):
			if wanted.has(active): active_target = true
			else: conflict = true
		if not active_target or conflict: return true
	var levels := {}
	var strongest_extra := -INF
	var classes := {}
	for n in wanted: classes[n % 12] = true
	for field in ["onset_evidence", "onset_candidates"]:
		for e: Dictionary in pitch.get(field, []):
			if int(e.get("onset_id", 0)) != onset: continue
			var midi := int(e.midi)
			var db := float(e.get("peak_level_db", -INF))
			if wanted.has(midi) or (wanted.size() > 2 and classes.has(midi % 12)):
				levels[midi] = maxf(db, float(levels.get(midi, -INF)))
			elif e.get("fundamental_growth", false) and int(e.get("harmonic_support", 0)) >= 2 and int(e.get("growth_hops", 0)) >= 3:
				strongest_extra = maxf(strongest_extra, db)
	if wanted.size() <= 2 and not levels.is_empty():
		var desired_level := float(levels.values().max())
		var bass_note := int(wanted.min())
		for voice: Dictionary in pitch.get("notes", []):
			if int(voice.get("midi", 127)) < bass_note - 2 and voice.get("stable", false) and float(voice.get("level_db", -INF)) >= desired_level - 24.0: return true
	if not is_finite(strongest_extra): return false
	if levels.is_empty(): return true
	var reference_level := float(levels.values().min())
	var gap := 14.0 if wanted.size() == 1 else 10.0
	if strongest_extra >= reference_level - gap: return true
	# Near-fret leakage and a chord's own harmonics are common in a short fit.
	# A growing foreign bass also present as a stable, separate pitch is stronger
	# evidence of an additional string than a low instantaneous peak alone.
	var bass := int(wanted.min())
	for e: Dictionary in pitch.get("onset_candidates", []):
		var midi := int(e.midi)
		if midi >= bass - 2 or int(e.get("onset_id", 0)) != onset or not e.get("fundamental_growth", false): continue
		if int(e.get("harmonic_support", 0)) < 2 or int(e.get("growth_hops", 0)) < 3: continue
		for active: int in pitch.get("active_midis", []):
			if active == midi and float(e.get("peak_level_db", -INF)) >= reference_level - 18.0: return true
	return false
