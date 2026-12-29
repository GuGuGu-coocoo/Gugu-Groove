extends RefCounted
## Match public per-pitch rising edges to causal, score-eligible live observations.
const ChordVoicing = preload("res://scripts/chord_voicing_match.gd")
const FastAttack = preload("res://scripts/fast_attack_route.gd")
const ALIGN_SECONDS := 0.05
var _edges: Array[Dictionary] = []
var _chord_edges: Array[Dictionary] = []
var _session := ""
var _epoch := -1


func clear() -> void:
	_edges.clear()
	_chord_edges.clear()
	_session = ""
	_epoch = -1


func observe(event: Dictionary, chord_group := -1) -> bool:
	var session := str(event.get("session_id", ""))
	var source := float(event.get("source_host_seconds", 0))
	var origin := float(event.get("estimated_host_seconds", 0))
	var midi := int(event.get("midi", -1))
	if session.is_empty() or midi < 35 or midi > 93 or not is_finite(origin) or not is_finite(source) or origin <= 0 or source < origin: return false
	if float(event.get("onset_logit", -INF)) < 0.5 or float(event.get("presence_logit", -INF)) < 0: return false
	var epoch := int(event.get("discontinuities", 0))
	if session == _session and epoch < _epoch: return false
	if session != _session or epoch != _epoch:
		clear()
		_session = session
		_epoch = epoch
	# Each detector has ordered samples, but their results can arrive in a
	# different order. Companion edges only participate in their chord.
	var edges := _edges if chord_group < 0 else _chord_edges
	if edges.size() and source < float(edges[-1].source_host_seconds): return false
	for previous in edges:
		if int(previous.midi) == midi and float(previous.source_host_seconds) == source: return false
	var logit := minf(float(event.onset_logit) - 0.5, float(event.presence_logit))
	edges.append({"support": 1.0 - 0.5 * exp(-2.0 * maxf(0.0, logit)), "midi": midi, "source_host_seconds": source, "estimated_host_seconds": origin, "available_host_seconds": float(event.get("available_host_seconds", source)), "owner": 0, "chord_group": chord_group})
	while not edges.is_empty() and source - float(edges[0].source_host_seconds) > 0.300:
		edges.pop_front()
	return true


# An edge already claimed by a different path still identifies an audible attack.
func has_rival_edge(pitch: Dictionary, midi: int) -> bool:
	if _session != pitch.get("session_id", "") or _epoch != int(pitch.get("discontinuities", 0)): return false
	var origin := float(pitch.onset_host_seconds)
	var sample := float(pitch.sample_host_seconds)
	var available := maxf(sample, float(pitch.get("available_host_seconds", sample)))
	if not is_finite(available): return false
	for edge in _edges:
		if int(edge.midi) != midi or float(edge.support) < .60: continue
		var source := float(edge.source_host_seconds)
		var estimate := float(edge.estimated_host_seconds)
		if source >= origin and source <= sample and estimate >= origin - .018 and estimate <= origin + .075001 \
				and float(edge.available_host_seconds) <= available + .000001: return true
	return false


# A claimed edge can still contradict a later revision of the same strum.
func has_current_extra(session: String, epoch: int, floor_host: float, sample: float, wanted: Array[int]) -> bool:
	if _session != session or _epoch != epoch: return false
	for edges in [_edges, _chord_edges]:
		for edge: Dictionary in edges:
			if float(edge.source_host_seconds) > sample or float(edge.estimated_host_seconds) < floor_host: continue
			if float(edge.support) >= .60 and not wanted.has(int(edge.midi)): return true
	return false


func nearby(session: String, epoch: int, origin: float, sample: float, width: float, floor_host: float, include_owned := false) -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	if _session != session or _epoch != epoch: return result
	for edge in _edges:
		if (not include_owned and int(edge.owner) != 0) or float(edge.source_host_seconds) > sample or float(edge.estimated_host_seconds) < floor_host: continue
		if absf(float(edge.estimated_host_seconds) - origin) <= width + 0.000001: result.append(edge)
	return result


# A free-choice string is absent from the fixed-shape PCM request. Match its
# independently heard pitch to this pick, leaving the other credited voices intact.
func with_fingering_evidence(observed: Array[int], plan: Dictionary, packet: Dictionary, floor_host: float,
		native: Array[int] = [], claim := true) -> Array[int]:
	if not plan.has("alternate_midis") or not observed.any(func(m: int) -> bool: return plan.midis.has(m) and not plan.alternate_midis.has(m)): return observed
	var onset := int(packet.get("onset_id", 0))
	var origin := float(packet.get("onset_host_seconds", 0))
	var sample := float(packet.get("sample_host_seconds", 0))
	if origin <= 0 or sample < origin or sample > origin + .160: return observed
	var result := observed.duplicate()
	for written: int in plan.alternate_midis:
		var choices: Array = plan.alternate_midis[written]
		if observed.has(ChordVoicing.played_midi(written, choices, observed)): continue
		var midi := ChordVoicing.played_midi(written, choices, native)
		if native.has(midi):
			result.append(midi)
			continue
		if str(packet.get("session_id", "")) != _session or int(packet.get("discontinuities", 0)) != _epoch: continue
		for edge in _edges:
			midi = int(edge.midi)
			if ChordVoicing.played_midi(written, choices, [midi]) != midi: continue
			if float(edge.support) < .60 or float(edge.source_host_seconds) > sample or float(edge.estimated_host_seconds) < floor_host: continue
			if absf(float(edge.estimated_host_seconds) - origin) > ALIGN_SECONDS: continue
			if edge.owner != 0 and (onset <= 0 or edge.owner != onset): continue
			if claim: edge.owner = onset if onset > 0 else -1
			result.append(midi)
			break
	return result


func scoped_chord_witnesses(session: String, epoch: int, chord_group: int, origin: float, frontier: float, available: float, floor_host: float) -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	if session != _session or epoch != _epoch: return result
	for edge in _chord_edges:
		if int(edge.chord_group) != chord_group or int(edge.owner) != 0 or float(edge.support) < .65: continue
		var estimate := float(edge.estimated_host_seconds)
		if estimate < maxf(origin - .012, floor_host) or estimate > origin + .090: continue
		if float(edge.source_host_seconds) > frontier or float(edge.available_host_seconds) > available: continue
		result.append(edge)
	return result


func clustered(event: Dictionary, wanted: Array[int], plan: Dictionary, floor_host: float, chord_group := -1) -> Dictionary:
	var origin := float(event.estimated_host_seconds)
	var frontier := float(event.source_host_seconds)
	var epoch := int(event.get("discontinuities", 0))
	var witnesses := nearby(str(event.session_id), epoch, origin, frontier, 0.060, floor_host)
	if chord_group >= 0 and str(event.session_id) == _session and epoch == _epoch:
		var available := float(event.get("decision_host_seconds", event.get("available_host_seconds", frontier)))
		# The two sources can arrive in either order on the game clock.
		witnesses = witnesses.filter(func(edge: Dictionary) -> bool: return float(edge.available_host_seconds) <= available)
		for edge in _chord_edges:
			var estimate := float(edge.estimated_host_seconds)
			if edge.chord_group == chord_group and edge.owner == 0 and edge.source_host_seconds <= frontier \
					and edge.available_host_seconds <= available and estimate >= floor_host and absf(estimate - origin) <= 0.060001:
				witnesses.append(edge)
	if wanted.size() == 2 and _older_neighbor_pair(witnesses, wanted): return {}
	var voices := {}
	for edge in witnesses:
		voices[edge.midi] = maxf(float(edge.support), float(voices.get(edge.midi, 0.0)))
	if plan.has("alternate_midis"): wanted = ChordVoicing.played_voicing(wanted, plan, voices.keys())
	if not FastAttack.supported(wanted, plan, voices, {}, true):
		var frame := _same_frame_pair(event, wanted, witnesses)
		return {} if frame.is_empty() else {"midis": wanted.duplicate(), "witnesses": frame}
	# Let a written voice be silent only when no fresh adjacent attack
	# contradicts that omission.
	if not plan.is_empty():
		for midi: int in voices:
			if wanted.has(midi) or float(voices[midi]) < .60: continue
			if wanted.any(func(target: int) -> bool: return not voices.has(target) and absi(midi - target) == 1):
				return {}
	var midis: Array[int] = []
	midis.assign(voices.keys())
	return {"midis": midis, "witnesses": witnesses}


func _same_frame_pair(event: Dictionary, wanted: Array[int], witnesses: Array[Dictionary]) -> Array[Dictionary]:
	if wanted.size() != 2: return []
	var frontier := float(event.source_host_seconds)
	var origin := float(event.estimated_host_seconds)
	var frame: Array[Dictionary] = []
	# Two measured rises in the same analysis frame can be a new pick even
	# after an unrelated pair fell inside the broader rolling window.
	for edge in witnesses:
		var expected := wanted.has(int(edge.midi))
		if float(edge.source_host_seconds) == frontier:
			if not expected: return []
			frame.append(edge)
		elif not expected and absf(float(edge.estimated_host_seconds) - origin) <= .025:
			return []
	# Both detectors can report the same string in the same frame.
	if not wanted.all(func(midi: int) -> bool: return frame.any(func(edge: Dictionary) -> bool: return int(edge.midi) == midi)): return []
	return frame


func _older_neighbor_pair(witnesses: Array[Dictionary], wanted: Array[int]) -> bool:
	var first := -INF
	var second := -INF
	for edge in witnesses:
		if int(edge.midi) == wanted[0]: first = maxf(first, float(edge.estimated_host_seconds))
		elif int(edge.midi) == wanted[1]: second = maxf(second, float(edge.estimated_host_seconds))
	if not is_finite(first) or not is_finite(second) or absf(first - second) <= ALIGN_SECONDS: return false
	# A wide join must not borrow one voice from a preceding pair that has a
	# simultaneous attack on an adjacent fret of the newer target.
	var newer_target := wanted[1] if first < second else wanted[0]
	var older_time := minf(first, second)
	for edge in witnesses:
		var midi := int(edge.midi)
		if not wanted.has(midi) and absi(midi - newer_target) == 1 and absf(float(edge.estimated_host_seconds) - older_time) <= 0.000001:
			return true
	return false


func has_adjacent_rival(witnesses: Array[Dictionary], wanted: Array[int]) -> bool:
	# A two-tone waveform fit can match the side of an adjacent fret's
	# spectral peak. Require the independent onset to favor the written
	# tone before spending a contested pair.
	for edge in witnesses:
		var midi := int(edge.midi)
		if wanted.has(midi) or float(edge.support) < .70: continue
		for target in wanted:
			if absi(midi - target) != 1: continue
			var support := 0.0
			for match_edge in witnesses:
				if int(match_edge.midi) == target: support = maxf(support, float(match_edge.support))
			if float(edge.support) > support + .10: return true
	return false


func has_wave_fret_rival(pitch: Dictionary, wanted: Array[int], origin: float, frontier: float) -> bool:
	if pitch.is_empty(): return false
	var sample := float(pitch.get("sample_host_seconds", INF))
	if sample > frontier: return false
	var present: Array[int] = []
	present.assign(pitch.get("causal_model", {}).get("present_midis", []))
	var attacked: Array[int] = []
	attacked.assign(pitch.get("onset_notes", []))
	var measured := {}
	for voice: Dictionary in pitch.get("notes", []):
		var observed := float(voice.get("observed_host_seconds", 0.0))
		if observed >= origin and observed <= sample: measured[int(voice.midi)] = voice
	# Reject an adjacent fret's spectral shoulder only when another route
	# has independently established the stronger pitch.
	for midi in wanted:
		if present.has(midi) or attacked.has(midi): continue
		var target: Dictionary = measured.get(midi, {})
		if target.is_empty(): continue
		for neighbor in [midi - 1, midi + 1]:
			if wanted.has(neighbor): continue
			var rival: Dictionary = measured.get(neighbor, {})
			if not rival.get("stable", false) or absf(float(rival.get("cents", INF))) > 35.0: continue
			if float(rival.get("level_db", -INF)) - float(target.get("level_db", INF)) < 6.0: continue
			if present.has(neighbor) or (not target.get("stable", false) and float(rival.get("confidence", 0.0)) >= .90):
				return true
	return false


func confirm(pitch: Dictionary, wanted: Array[int]) -> Dictionary:
	if wanted.size() != 2 or wanted[0] == wanted[1] or _session.is_empty() or str(pitch.get("session_id", "")) != _session: return pitch
	if int(pitch.get("discontinuities", 0)) != _epoch: return pitch
	if not pitch.get("recognition_measured", false) or pitch.get("attack_revision_only", false) or not pitch.has("onset_evidence"): return pitch
	var origin := float(pitch.get("onset_host_seconds", 0))
	var sample := float(pitch.get("sample_host_seconds", 0))
	var onset := int(pitch.get("onset_id", 0))
	if onset <= 0 or sample <= origin or sample - origin > 0.160: return pitch
	var native: Array = pitch.get("onset_notes", [])
	var first_heard := false
	var second_heard := false
	for note: int in native:
		if note == wanted[0]: first_heard = true
		elif note == wanted[1]: second_heard = true
		else: return pitch
	if not first_heard and not second_heard: return pitch
	# A partial native anchor has no level for the missing target. Its usual
	# relative-to-both-targets noise budget cannot vindicate an extra voice.
	for name in ["onset_evidence", "onset_candidates"]:
		for item: Dictionary in pitch.get(name, []):
			if int(item.get("onset_id", 0)) != onset or wanted.has(int(item.get("midi", -1))): continue
			if name == "onset_evidence" or bool(item.get("fundamental_growth", false)): return pitch
	var veto := int(pitch.get("causal_model", {}).get("refinement", {}).get("veto_midi", -1))
	if veto >= 0: return pitch
	var found: Array[int] = []
	var contributing: Array[Dictionary] = []
	for edge in _edges:
		if float(edge.source_host_seconds) > sample or absf(float(edge.estimated_host_seconds) - origin) > ALIGN_SECONDS: continue
		var midi := int(edge.midi)
		if not wanted.has(midi): return pitch
		if int(edge.owner) != 0 and int(edge.owner) != onset: continue
		if not found.has(midi): found.append(midi)
		contributing.append(edge)
	if found.size() != 2: return pitch
	for edge in contributing: edge.owner = onset
	# A complete native pair owns its matching edges without being credited
	# to the public detector. MIDI numbers arrive as floats over JSON.
	if first_heard and second_heard: return pitch
	var confirmed := pitch.duplicate()
	confirmed["onset_notes"] = found
	confirmed["public_dyad_confirmed"] = true
	return confirmed


# A strummed chord can span several public rows. Join them only to a single
# physical onset and check for independent evidence of other struck strings.
func confirm_chord(pitch: Dictionary, wanted: Array[int]) -> Dictionary:
	if wanted.size() < 3 or _session.is_empty() or str(pitch.get("session_id", "")) != _session or int(pitch.get("discontinuities", 0)) != _epoch: return pitch
	var onset := int(pitch.get("onset_id", 0))
	var origin := float(pitch.get("onset_host_seconds", 0.))
	var sample := float(pitch.get("sample_host_seconds", 0.))
	if onset <= 0 or not is_finite(origin) or not is_finite(sample) or origin <= 0.0 or sample <= origin or sample - origin > 0.150: return pitch
	if not pitch.has("onset_candidates") or not pitch.has("onset_evidence") or pitch.get("attack_revision_only", false): return pitch
	var observed: Array[int] = []
	for n: int in pitch.get("onset_notes", []):
		if not wanted.has(n): return pitch
		if not observed.has(n): observed.append(n)
	var complete_native := observed.size() == wanted.size()
	for item: Dictionary in pitch.get("onset_candidates", []):
		if int(item.get("onset_id", 0)) == onset and item.get("fundamental_growth", false) and not wanted.has(int(item.midi)): return pitch
	for item: Dictionary in pitch.get("onset_evidence", []):
		if int(item.get("onset_id", 0)) == onset and not wanted.has(int(item.midi)): return pitch
	if int(pitch.get("causal_model", {}).get("refinement", {}).get("veto_midi", -1)) >= 0: return pitch
	var witnesses: Array[Dictionary] = []
	var struck: Array[int] = []
	for edge in _edges:
		if float(edge.source_host_seconds) > sample or absf(float(edge.estimated_host_seconds) - origin) > .043: continue
		if not wanted.has(int(edge.midi)): return pitch
		if int(edge.owner) != 0 and int(edge.owner) != onset: continue
		witnesses.append(edge)
		if not struck.has(int(edge.midi)): struck.append(int(edge.midi))
		if not observed.has(int(edge.midi)): observed.append(int(edge.midi))
	if struck.size() < 2 or observed.size() != wanted.size(): return pitch
	for edge in witnesses: edge.owner = onset
	if complete_native: return pitch
	var confirmed := pitch.duplicate()
	confirmed["onset_notes"] = observed
	confirmed["recognition_measured"] = true
	confirmed["public_chord_confirmed"] = true
	return confirmed


# A single public attack can have no native onset ID. Bind it to a stable
# instantaneous pitch, the original open gate and the exact audio clock.
func single(pitch: Dictionary, wanted: int, earliest_wall: int, time_map: Callable) -> Dictionary:
	if wanted < 55 or wanted > 66 or str(pitch.get("session_id", "")) != _session or int(pitch.get("discontinuities", 0)) != _epoch:
		return {}
	if not pitch.get("pitch_stable", false) or int(pitch.get("midi", -1)) != wanted or pitch.get("lead_observation", {}).get("source", "none") not in ["mpm", "fast_polyphonic_foreground"]: return {}
	for other in pitch.get("active_midis", []):
		if int(other) != wanted: return {}
	var sample := float(pitch.get("sample_host_seconds", 0.0))
	var lead := float(pitch.get("lead_observation", {}).get("observed_host_seconds", 0.0))
	if lead <= 0.0 or lead > sample or sample - lead > 0.040: return {}
	var pluck := float(pitch.get("onset_host_seconds", 0.0))
	var fresh_native := sample >= pluck and sample - pluck < 0.125
	if fresh_native:
		for note in pitch.get("onset_notes", []):
			if int(note) != wanted: return {}
		for name in ["onset_evidence","onset_candidates"]:
			for item: Dictionary in pitch.get(name, []):
				if int(item.get("onset_id", 0)) != int(pitch.get("onset_id", 0)) or int(item.get("midi", -1)) == wanted: continue
				if name == "onset_evidence" or bool(item.get("fundamental_growth", false)): return {}
	var chosen: Dictionary = {}
	for edge in _edges:
		if edge.source_host_seconds > sample or sample - float(edge.source_host_seconds) > 0.060: continue
		if int(edge.midi) == wanted and edge.owner == 0 and int(time_map.call(edge.estimated_host_seconds)) >= earliest_wall:
			chosen = edge
	if chosen.is_empty(): return {}
	if int(pitch.get("causal_model", {}).get("refinement", {}).get("veto_midi", -1)) >= 0: return {}
	for other in _edges:
		if float(other.source_host_seconds) > sample: continue
		if int(other.midi) != wanted and absf(float(other.estimated_host_seconds) - float(chosen.estimated_host_seconds)) <= 0.040: return {}
	return chosen


# This physical attack may subsequently appear via the other detector.
func claim_single(edge: Dictionary) -> void:
	edge.owner = -1


# The alignment cache and chord cache may hold the very same observation.
func claim_aligned(rise: Dictionary) -> void:
	if rise.session != _session or rise.epoch != _epoch: return
	var edges := _chord_edges if rise.companion else _edges
	for edge in edges:
		if edge.midi == rise.midi and edge.source_host_seconds == rise.at:
			claim_single(edge)
			return


func claim_report(event: Dictionary, chord_group: int) -> void:
	var edges := _edges if chord_group < 0 else _chord_edges
	for edge in edges:
		if edge.chord_group == chord_group and edge.midi == event.midi and edge.source_host_seconds == event.source_host_seconds:
			claim_single(edge)
			return


# A raw-waveform fit can rescue a pluck without the generic pitch detector.
# For single notes require a fresh independent public attack and no observed
# rival in the same attack window. The game checks the chart and capture revision.
func point_attack_edge(target: int, point: Dictionary) -> Dictionary:
	if str(point.get("session_id", "")) != _session or int(point.get("discontinuities", 0)) != _epoch: return {}
	var origin := float(point.onset_host_seconds)
	var sample := float(point.sample_host_seconds)
	var closest: Dictionary = {}
	var nearest := INF
	for edge in _edges:
		var delta := absf(float(edge.estimated_host_seconds) - origin)
		if float(edge.source_host_seconds) > sample or delta > ALIGN_SECONDS: continue
		if int(edge.midi) != target: return {}
		if int(edge.owner) == 0 and delta < nearest:
			closest = edge
			nearest = delta
	return closest
