extends RefCounted
## Score-conditioned, causal attack evidence. Values describe observed pitches,
## never the desired chart rewritten as detections.

const ChordVoicing = preload("res://scripts/chord_voicing_match.gd")
const VOICE_SUPPORT := 0.50


# Read at process startup so the original native-wire behavior can be restored
# without rebuilding either audio engine.
static var corroborated_rivals := bool(ProjectSettings.get_setting("audio/recognition/corroborated_rivals", true))


static func supported(wanted: Array[int], plan: Dictionary, voices: Dictionary, extras: Dictionary, public: bool) -> bool:
	if voices.is_empty() or wanted.is_empty(): return false
	var heard: Array[int] = []
	var strongest_rival := 0.0
	var rivals := {}
	var root := int(plan.get("root", -1))
	for midi: int in voices:
		var value := float(voices[midi])
		if wanted.has(midi):
			if value >= VOICE_SUPPORT: heard.append(midi)
			continue
		var pc := midi % 12
		rivals[pc] = true
		var penalty := float(extras.get(midi, 1.0))
		if public:
			if not plan.is_empty() and root < 0: return false
			var degree := posmod(pc - root, 12)
			var opposite := root >= 0 and wanted.any(func(note: int) -> bool:
				return (degree == 3 and posmod(note - root, 12) == 4) or (degree == 4 and posmod(note - root, 12) == 3))
			# An opposite third changes the chord quality even if the other
			# voices agree. Public logits lack a measured level for that rival.
			if opposite: return false
			penalty = 0.25
		strongest_rival = maxf(strongest_rival, value * penalty)
	if not ChordVoicing.covers_attack(plan, wanted, heard): return false
	if public and not rivals.is_empty() and (wanted.size() == 1 or rivals.size() >= heard.size()): return false
	var support := 1.0
	if plan.is_empty():
		for midi in wanted: support = minf(support, float(voices.get(midi, 0.0)))
	else:
		var levels := {}
		for midi in heard:
			var pc := midi % 12
			levels[pc] = maxf(float(voices[midi]), float(levels.get(pc, 0.0)))
		for pc: int in levels:
			if int(plan.required) & (1 << pc): support = minf(support, float(levels[pc]))
		support = minf(support, float(voices.get(int(plan.bass), 0.0)))
	return support * (1.0 - strongest_rival) >= (0.35 if public and wanted.size() >= 2 else 0.50 if public else 0.75)


static func packet_voices(pitch: Dictionary, wanted: Array[int], plan: Dictionary, nearby_edges: Array[Dictionary]) -> Array[int]:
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
	if wanted.size() >= 3:
		for voice: Dictionary in pitch.get("notes", []):
			var midi := int(voice.midi)
			if not wanted.has(midi) or not voice.get("stable", false) or absf(float(voice.get("cents", INF))) > 35.0: continue
			var candidate: Dictionary = levels.get(midi, {})
			if candidate.get("fundamental_growth", false) and candidate.get("actual_partial_support", false) \
					and int(candidate.get("growth_hops", 0)) >= 3 and int(candidate.get("harmonic_support", 0)) >= 2:
				confidence[midi] = maxf(.80, float(confidence.get(midi, 0.0)))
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
	if not supported(wanted, plan, confidence, attenuation, false): return []
	var observed: Array[int] = []
	for midi: int in confidence:
		if float(confidence[midi]) >= VOICE_SUPPORT: observed.append(midi)
	return observed


static func has_established_rival(pitch: Dictionary, wanted: Array[int], public_edge := Callable(), protect_bass := false) -> bool:
	var onset := int(pitch.get("onset_id", 0))
	if pitch.get("recognition_measured", false):
		for midi: int in pitch.get("onset_notes", []):
			if not wanted.has(midi): return true
	# The broadband tracker can publish a low-bin transient before it has
	# resolved the high strings. Require sustained growth and a separate pitch
	# observation before that provisional bin can veto a strong two-voice fit.
	var active: Array = pitch.get("active_midis", [])
	for voice: Dictionary in pitch.get("onset_candidates", []):
		var midi := int(voice.midi)
		if int(voice.get("onset_id", 0)) != onset or wanted.has(midi): continue
		# Godot JSON MIDI values are floats. In-memory detector packets can carry ints.
		if not active.has(midi) and (not corroborated_rivals or not active.has(float(midi))): continue
		if voice.get("fundamental_growth", false) and int(voice.get("growth_hops", 0)) >= 3 \
				and int(voice.get("harmonic_support", 0)) >= 2 and float(voice.get("support_ms", 0.0)) >= 24.0:
			# A high dyad's strong-fit exception must still protect an established lower voice.
			if not corroborated_rivals or (protect_bass and midi < int(wanted.min())) or _has_current_attack(pitch, midi, public_edge): return true
	return false


static func _has_current_attack(pitch: Dictionary, midi: int, public_edge: Callable) -> bool:
	var onset := int(pitch.get("onset_id", 0))
	var origin := float(pitch.get("onset_host_seconds", 0.0))
	var sample := float(pitch.get("sample_host_seconds", 0.0))
	if onset <= 0 or not is_finite(origin) or not is_finite(sample) or sample < origin: return false
	for evidence: Dictionary in pitch.get("onset_evidence", []):
		if int(evidence.get("midi", -1)) != midi or int(evidence.get("onset_id", 0)) != onset: continue
		var first := float(evidence.get("first_observed_host_seconds", -INF))
		var last := float(evidence.get("last_observed_host_seconds", INF))
		if evidence.get("fundamental_growth", false) and first >= origin and first <= last and last <= sample + .000001:
			return true
	return public_edge.is_valid() and public_edge.call(pitch, midi)


static func has_mature_chord_voices(pitch: Dictionary, heard: Array[int]) -> bool:
	if pitch.get("attack_revision_only", false) or not pitch.has("onset_candidates"): return false
	var origin := float(pitch.get("onset_host_seconds", 0.0))
	var sample := float(pitch.get("sample_host_seconds", 0.0))
	var frontier := float(pitch.get("onset_evidence_observed_until_host_seconds", 0.0))
	if not is_finite(origin) or not is_finite(sample) or not is_finite(frontier) or origin <= 0.0 or frontier > sample + .000001: return false
	# Leave several periods of the lowest string and time for the last new
	# string to develop. A broad fixed correction horizon is unnecessary
	# when all the written attacks are already present and independently growing.
	var lowest_hz := 440.0 * pow(2.0, (float(heard.min()) - 69.0) / 12.0)
	if frontier - origin < maxf(.044, 3.0 / lowest_hz): return false
	var onset := int(pitch.get("onset_id", 0))
	var fresh: Array[int] = []
	for voice: Dictionary in pitch.get("onset_evidence", []):
		var midi := int(voice.midi)
		if not heard.has(midi) or int(voice.get("onset_id", 0)) != onset or not voice.get("fundamental_growth", false): continue
		if int(voice.get("growth_hops", 0)) < 3 or int(voice.get("harmonic_support", 0)) < 2: continue
		var first := float(voice.get("first_observed_host_seconds", 0.0))
		var last := float(voice.get("last_observed_host_seconds", 0.0))
		if not is_finite(first) or not is_finite(last) or first < origin or last > frontier + .000001: continue
		if last - first < .010 or frontier - first < .016: continue
		fresh.append(midi)
	return heard.all(fresh.has)


static func corroborated_dyad_voice(pitch: Dictionary, wanted: Array[int], native: Array[int]) -> int:
	if wanted.size() != 2 or native.size() != 1 or not wanted.has(native[0]) or not pitch.has("onset_notes"): return -1
	if pitch.get("attack_revision_only", false) or not pitch.get("recognition_measured", false): return -1
	if not pitch.get("noise_gate", {}).get("gate_open", false): return -1
	var origin := float(pitch.get("onset_host_seconds", 0.0))
	var sample := float(pitch.get("sample_host_seconds", 0.0))
	var onset := int(pitch.get("onset_id", 0))
	if onset <= 0 or not is_finite(origin) or not is_finite(sample) or origin <= 0.0 or sample - origin < .030 or sample - origin > .160: return -1
	var missing := wanted[1] if wanted[0] == native[0] else wanted[0]
	var harmonic_steps := [12, 19, 24, 28, 31, 34, 36]
	if missing - native[0] in harmonic_steps: return -1

	var model: Dictionary = pitch.get("causal_model", {})
	var model_end := float(model.get("source_end_host_seconds", 0.0))
	if not model.get("available", false) or not is_finite(model_end) or model_end < origin or model_end > sample + .000001 or sample - model_end > .050: return -1
	if not missing in PackedInt32Array(model.get("present_midis", [])) or missing in PackedInt32Array(model.get("rejected_harmonic_midis", [])): return -1
	var stable := false
	for note: Dictionary in pitch.get("notes", []):
		var observed := float(note.get("observed_host_seconds", 0.0))
		if note.get("source", "") != "sparse_template" or not note.get("stable", false) or float(note.get("confidence", 0.0)) < .70: continue
		if absf(float(note.get("cents", INF))) > 35.0 or not is_finite(observed) or observed < origin or observed > sample + .000001 or sample - observed > .045: continue
		if missing - int(note.midi) in harmonic_steps: return -1
		stable = stable or int(note.midi) == missing
	if not stable: return -1

	# The template and model must agree with independent growth in this pick.
	# Earlier ringing, pitch-class-only support and historical revisions do not count.
	var missing_level := -INF
	var native_level := INF
	var rival_level := -INF
	for field in ["onset_evidence", "onset_candidates"]:
		for voice: Dictionary in pitch.get(field, []):
			if int(voice.get("onset_id", 0)) != onset or not voice.get("fundamental_growth", false): continue
			if int(voice.get("growth_hops", 0)) < 3 or int(voice.get("harmonic_support", 0)) < 2 or float(voice.get("support_ms", 0.0)) < 16.0: continue
			var first := float(voice.get("first_observed_host_seconds", 0.0))
			var last := float(voice.get("last_observed_host_seconds", 0.0))
			var level := float(voice.get("peak_level_db", -INF))
			if not is_finite(first) or not is_finite(last) or not is_finite(level): continue
			if first < origin - .006 or first > last or last > sample + .000001 or last - first < .008 or sample - last > .040: continue
			var midi := int(voice.midi)
			if midi == missing and voice.get("actual_partial_support", false):
				missing_level = maxf(missing_level, level)
			elif midi == native[0]:
				native_level = minf(native_level, level)
			elif midi != missing:
				rival_level = maxf(rival_level, level)
	var weakest := minf(missing_level, native_level)
	return missing if is_finite(missing_level) and rival_level < weakest - 10.0 else -1


static func confirmed_chord_components(pitch: Dictionary, wanted: Array[int], attacked: Array[int]) -> Array[int]:
	var result: Array[int] = []
	if wanted.size() < 3 or attacked.is_empty() or not attacked.all(wanted.has) \
			or pitch.get("attack_revision_only", false) or not pitch.get("recognition_measured", false): return result
	var origin := float(pitch.get("onset_host_seconds", 0.0))
	var sample := float(pitch.get("sample_host_seconds", 0.0))
	if origin <= 0.0 or sample - origin < .030 or sample - origin > .160: return result
	if has_established_rival(pitch, wanted) or has_strong_contradiction(pitch, wanted, origin, false): return result
	var model: Dictionary = pitch.get("causal_model", {})
	var model_end := float(model.get("source_end_host_seconds", 0.0))
	if not model.get("available", false) or model_end < origin or model_end > sample + .000001 or sample - model_end > .050: return result
	var present := PackedInt32Array(model.get("present_midis", []))
	var harmonics := PackedInt32Array(model.get("rejected_harmonic_midis", []))
	var stable := {}
	for voice: Dictionary in pitch.get("notes", []):
		var observed := float(voice.get("observed_host_seconds", 0.0))
		if voice.get("source", "") == "sparse_template" and voice.get("stable", false) \
				and float(voice.get("confidence", 0.0)) >= .72 and absf(float(voice.get("cents", INF))) <= 35.0 \
				and observed >= origin and observed <= sample and sample - observed <= .045:
			stable[int(voice.midi)] = true
	var onset := int(pitch.get("onset_id", 0))
	var strongest_extra := -INF
	var measured := {}
	for voice: Dictionary in pitch.get("onset_candidates", []):
		var midi := int(voice.midi)
		if int(voice.get("onset_id", 0)) != onset or not voice.get("fundamental_growth", false) or not voice.get("actual_partial_support", false): continue
		if int(voice.get("growth_hops", 0)) < 3 or int(voice.get("harmonic_support", 0)) < 2: continue
		var first := float(voice.get("first_observed_host_seconds", 0.0))
		var last := float(voice.get("last_observed_host_seconds", 0.0))
		var level := float(voice.get("peak_level_db", -INF))
		if not is_finite(level) or first < origin - .006 or first > last or last < origin + .012 or last > sample or sample - last > .040: continue
		if wanted.has(midi):
			measured[midi] = maxf(level, float(measured.get(midi, -INF)))
		else:
			strongest_extra = maxf(strongest_extra, level)
	for midi: int in measured:
		if not stable.has(midi) or attacked.has(midi) or not present.has(midi) or harmonics.has(midi): continue
		if strongest_extra >= float(measured[midi]) - 10.0: continue
		# A mistagged upper partial must not earn another string's points.
		var harmonic_steps := [12, 19, 24, 28, 31, 34, 36]
		if attacked.any(func(lower: int) -> bool: return midi - lower in harmonic_steps) \
				or stable.keys().any(func(lower: int) -> bool: return midi - lower in harmonic_steps): continue
		result.append(midi)
	return result


static func repeated_voices(pitch: Dictionary, wanted: Array[int], plan: Dictionary, origin: float, sample: float, retry := false) -> Array[int]:
	var levels := {}
	var strongest_rival := -INF
	var active := PackedInt32Array(pitch.get("active_midis", []))
	var model: Dictionary = pitch.get("causal_model", {})
	var present := PackedInt32Array(model.get("present_midis", []))
	for voice: Dictionary in pitch.get("notes", []):
		var midi := int(voice.midi)
		if not active.has(midi) or not voice.get("stable", false): continue
		if absf(float(voice.get("cents", INF))) > 45.0: continue
		var observed_host := float(voice.get("observed_host_seconds", 0.0))
		var level := float(voice.get("level_db", -INF))
		if not is_finite(level) or not is_finite(observed_host) or observed_host < origin or observed_host > sample or sample - observed_host > .045: continue
		var confidence := float(voice.get("confidence", 0.0))
		if wanted.has(midi):
			# A still-audible string can be weaker on the reverse stroke.
			# Require independent support before using a marginal sparse voice.
			if confidence < .64 and (confidence < .50 or not present.has(midi) or int(voice.get("harmonic_support", 0)) < 2): continue
			levels[midi] = maxf(level, float(levels.get(midi, -INF)))
		elif confidence >= .64 and (voice.get("actual_partial_support", false) or int(voice.get("harmonic_support", 0)) >= 3):
			strongest_rival = maxf(strongest_rival, level)
	if levels.is_empty(): return []
	var loudest := float(levels.values().max())
	var observed: Array[int] = []
	var weakest := INF
	for midi in wanted:
		var level := float(levels.get(midi, -INF))
		if level < loudest - 24.0: continue
		observed.append(midi)
		weakest = minf(weakest, level)
	if not ChordVoicing.covers_attack(plan, wanted, observed) or strongest_rival >= weakest: return []
	var onset := int(pitch.get("onset_id", 0))
	var confirmed := PackedInt32Array(pitch.get("onset_notes", [])) if pitch.get("recognition_measured", false) else PackedInt32Array()
	for midi in confirmed:
		if not wanted.has(midi): return []
	var fresh := {}
	var strong_fresh := false
	var rivals: Array[Dictionary] = []
	for voice: Dictionary in pitch.get("onset_candidates", []) + pitch.get("onset_evidence", []):
		if int(voice.get("onset_id", 0)) != onset or not voice.get("fundamental_growth", false): continue
		if int(voice.get("growth_hops", 0)) < 3 or int(voice.get("harmonic_support", 0)) < 2: continue
		var first := float(voice.get("first_observed_host_seconds", 0.0))
		var last := float(voice.get("last_observed_host_seconds", 0.0))
		var level := float(voice.get("peak_level_db", -INF))
		if not is_finite(first) or not is_finite(last) or not is_finite(level): continue
		if first < origin - .006 or first > last or last < origin + .010 or last > sample + .000001: continue
		var partial := bool(voice.get("actual_partial_support", false)) or bool(voice.get("spectral_peak", false))
		var midi := int(voice.midi)
		if wanted.has(midi):
			if observed.has(midi) and sample - last <= .045 and (partial or confirmed.has(midi)):
				fresh[midi] = maxf(level, float(fresh.get(midi, -INF)))
				strong_fresh = strong_fresh or (bool(voice.get("actual_partial_support", false))
					and int(voice.get("growth_hops", 0)) >= 4 and int(voice.get("harmonic_support", 0)) >= 3
					and level >= loudest - 6.0)
			continue
		if partial: rivals.append(voice)
	var fit: Dictionary = model.get("refinement", {})
	var rival := int(fit.get("veto_midi", -1))
	if rival >= 0 and not wanted.has(rival): return []
	if fresh.is_empty(): return []
	var fresh_floor := float(fresh.values().min())
	var fit_midis := PackedInt32Array(fit.get("prior_midis", []))
	var bass := int(wanted.min())
	for voice in rivals:
		var midi := int(voice.midi)
		var level := float(voice.peak_level_db)
		var support := float(voice.get("support_ms", 0.0))
		var adjacent := wanted.any(func(target: int) -> bool: return absi(target - midi) == 1)
		if adjacent and level >= weakest - 18.0: return []
		var sustained := active.has(midi) or support >= 35.0
		if level < weakest and (not sustained or level < weakest - 12.0): continue
		# A very short low-frequency pick transient can be louder than an
		# old, softly ringing string. Compare it with this strum's new sound.
		if midi < bass - 2 and not active.has(midi) and not present.has(midi) and not fit_midis.has(midi) \
				and support <= 24.0 and sample - float(voice.last_observed_host_seconds) >= .020 and level <= fresh_floor - 12.0:
			continue
		return []
	if retry:
		if not wanted.all(present.has): return []
		for midi in present:
			if midi < bass: return []
	if fresh.size() >= 2: return observed
	if pitch.get("onset_method", "") == "damped_recovery": return []
	if wanted.size() == 2 and not retry: return observed
	# A clear reattack can carry strings that still audibly match the whole
	# shape. All written tones also need support from the independent fit.
	if strong_fresh and observed.size() == wanted.size() and wanted.all(present.has): return observed
	return []


# Corroborate a public single-note edge with a fresh fundamental during a
# ringing chord, even when the broadband result has not selected a note.
static func corroborates_single_edge(pitch: Dictionary, wanted: Array[int], public_edge := Callable()) -> bool:
	var model: Dictionary = pitch.get("causal_model", {})
	var present: Array[int] = []
	present.assign(model.get("present_midis", []))
	if not present.has(wanted[0]) or has_established_rival(pitch, wanted, public_edge): return false
	var onset := int(pitch.get("onset_id", 0))
	if onset <= 0 or pitch.get("recognition_final", false): return false
	var sample := float(pitch.get("sample_host_seconds", 0.0))
	var origin := float(pitch.get("onset_host_seconds", 0.0))
	for voice: Dictionary in pitch.get("onset_candidates", []):
		if int(voice.midi) != wanted[0] or int(voice.get("onset_id", 0)) != onset: continue
		var last := float(voice.get("last_observed_host_seconds", 0.0))
		if last < origin or last > sample + .000001 or sample - last > .025: continue
		if voice.get("fundamental_growth", false) and voice.get("actual_partial_support", false) \
				and int(voice.get("growth_hops", 0)) >= 3 and int(voice.get("harmonic_support", 0)) >= 3: return true
	return false


# A new candidate alongside a measured fret may only be its ringing tail.
# Even a strong edge can be leakage when the previous attack has finished.
static func public_neighbor_tail(pitch: Dictionary, edge: Dictionary) -> bool:
	var weak := float(edge.get("presence_logit", 0.0)) < .50
	var ended := bool(pitch.get("recognition_final", false))
	if not weak and not ended: return false
	var minimum_spacing := .040 if weak else .120
	return ringing_neighbor(pitch, int(edge.midi), float(edge.estimated_host_seconds), float(edge.source_host_seconds), minimum_spacing)


# Public onset events can arrive just before their presence row. An exact
# transition confirms a strong edge, while a weak edge also needs the new
# pitch to overtake its neighbor in the independent PCM observations.
static func confirms_neighbor_transition(pitch: Dictionary, edge: Dictionary) -> bool:
	var weak := float(edge.get("presence_logit", 0.0)) < .50
	var source := float(edge.source_host_seconds)
	var elapsed := float(pitch.get("sample_host_seconds", 0.0)) - source
	if elapsed < -.000001 or elapsed > (.055 if weak else .035): return false
	var target := int(edge.midi)
	var present: Array[int] = []
	present.assign(pitch.get("causal_model", {}).get("present_midis", []))
	if not present.has(target) or present.has(target - 1) or present.has(target + 1): return false
	if not weak: return true
	var target_level := -INF
	var neighbor_level := -INF
	for voice: Dictionary in pitch.get("notes", []):
		var midi := int(voice.midi)
		if absi(midi - target) > 1 or absf(float(voice.get("cents", INF))) > 35: continue
		var observed := float(voice.get("observed_host_seconds", 0.0))
		if observed < source or observed > source + elapsed: continue
		var level := float(voice.get("level_db", -INF))
		if midi == target: target_level = maxf(target_level, level)
		else: neighbor_level = maxf(neighbor_level, level)
	return is_finite(target_level) and target_level >= neighbor_level


static func ringing_neighbor(pitch: Dictionary, target: int, origin: float, frontier: float, minimum_spacing: float) -> bool:
	if not pitch.get("recognition_measured", false): return false
	var previous := float(pitch.get("onset_host_seconds", 0))
	var sample := float(pitch.get("sample_host_seconds", 0))
	if previous <= 0.0 or origin - previous < minimum_spacing or frontier - sample > .035: return false
	var attacked: Array[int] = []
	attacked.assign(pitch.get("onset_notes", []))
	if attacked.has(target): return false
	var neighbor_level := -INF
	var target_level := -INF
	for voice: Dictionary in pitch.get("notes", []):
		var midi := int(voice.midi)
		if absi(midi - target) > 1: continue
		var observed := float(voice.get("observed_host_seconds", 0.0))
		if observed < previous or observed > sample or sample - observed > .035: continue
		var level := float(voice.get("level_db", -INF))
		if midi == target:
			target_level = maxf(target_level, level)
		elif attacked.has(midi) and voice.get("stable", false):
			neighbor_level = maxf(neighbor_level, level)
	return is_finite(neighbor_level) and neighbor_level >= target_level + 12.0


# Compare independent, rising fundamentals during this physical pick. A model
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
