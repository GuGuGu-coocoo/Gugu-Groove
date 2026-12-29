extends RefCounted
## Joint evidence for two linked slides. Keys are the unfolded score indices
## of the source and destination notes, never pitch names or source IDs.

const GAP := 90000
const STEP := 40000
const HOLD := 5000

var enabled := bool(ProjectSettings.get_setting("audio/recognition/slide_pair", true))
var _starts := {}
var _targets := {}
var _links := {}
var _active := {}
var _first := -1
var _last := -1
var _frame := -1
var _onset := -1
var _base := Vector2i.ZERO
var _phase_anchor := {}
var _octave_rival := false


func configure(routes: Array[Dictionary], strings: Dictionary) -> void:
	_starts.clear()
	_targets.clear()
	_links.clear()
	clear()
	if not enabled: return
	var previous := {}
	for i in routes.size():
		var route := routes[i]
		var beat := float(route.origin.beat)
		if strings.get(beat, {}).size() != 2 or strings.get(float(route.target.beat), {}).size() != 2: continue
		if route.target.get("attack_required", true) and not route.target.get("_accept_continuous_shift_slide", false): continue
		if not previous.has(beat):
			previous[beat] = i
			continue
		var other := routes[previous[beat]]
		if float(other.target.beat) != float(route.target.beat) or int(other.origin.string) == int(route.origin.string): continue
		var lo := other if int(other.origin.midi) < int(route.origin.midi) else route
		var hi := route if is_same(lo, other) else other
		var start := Vector2i(int(lo.origin.midi), int(hi.origin.midi))
		var end := Vector2i(int(lo.target.midi), int(hi.target.midi))
		var delta := end - start
		var span := start.y - start.x
		if delta.x != delta.y or (span != 12 and (span < 3 or span > 10 or absi(delta.x) < 2)): continue
		_links[i] = {"start": start, "end": end, "delta": delta.x, "span": span}
		_links[i]["returning"] = lo.get("returning", false) and hi.get("returning", false)
		for voice in [lo, hi]:
			_starts[voice.origin_index] = i
			_targets[voice.target_index] = i


func clear() -> void:
	_active.clear()
	_phase_anchor.clear()
	_octave_rival = false
	_first = -1
	_last = -1
	_frame = -1
	_onset = -1


func _index(group: Array[Dictionary], mapping: Dictionary) -> int:
	if group.size() != 2 or _links.is_empty() or not enabled: return -1
	var index := int(mapping.get(int(group[0].get("score_index", -1)), -1))
	if index < 0 or mapping.get(int(group[1].get("score_index", -1))) != index: return -1
	return index


func span_for(group: Array[Dictionary]) -> int:
	var index := _index(group, _starts)
	if index < 0: index = _index(group, _targets)
	return int(_links[index].span) if index >= 0 else 0


func links_target(group: Array[Dictionary]) -> bool:
	return _index(group, _targets) >= 0


func is_source(group: Array[Dictionary], landing: Array[Dictionary]) -> bool:
	var index := _index(group, _starts)
	return index >= 0 and index == _index(landing, _targets)


static func _near(heard: Vector2, pitch: Vector2i, tolerance: float) -> bool:
	return absf(heard.x - pitch.x) <= tolerance and absf(heard.y - pitch.y) <= tolerance


func observe(pitch: Dictionary, sample: int, wall: int, states: Array[Dictionary]) -> void:
	if not enabled or _links.is_empty(): return
	var current := int(pitch.get("onset_id", 0))
	if current != _onset:
		for index: int in _active.keys():
			var step: Dictionary = _active[index]
			# A second pick cannot create motion. It may only finish motion
			# that both voices had already made before the onset changed.
			if current != _onset + 1 or int(step.middle) < 0 or int(step.arrival) >= 0 \
					or sample - int(step.middle) > STEP or step.origin != _onset:
				_active.erase(index)
		_phase_anchor.clear()
		_octave_rival = false
		_first = -1
		_last = -1
		_onset = current
	if current <= 0: return
	var pair: Dictionary = pitch.get("ridge_pair", {})
	if pair.is_empty(): return
	var end := int(pair.get("end_frame", 0))
	if end <= 0 or end <= _frame or float(pair.get("window_ms", 0.0)) <= 0.0: return
	_frame = end
	var midis: Array = pair.get("midi", [])
	var support: Array = pair.get("support", [])
	if midis.size() != 2 or support.size() != 2: return
	var heard := Vector2(float(midis[0]), float(midis[1]))
	var strength := mini(int(support[0]), int(support[1]))
	var rival := float(pair.get("rival", INF))
	if not heard.is_finite() or not is_finite(rival) or rival < 0 or heard.y - heard.x < 2.0 or strength < 1: return
	var rounded := Vector2i(heard.round())
	var voice := int(pair.get("phase_voice", 0))
	var age := sample * 1e-6 - float(pitch.get("onset_host_seconds", 0))
	if voice > 0 and age >= .045 and age <= .18 and rounded.y - rounded.x < 11 and _near(heard, rounded, .45):
		var anchor: Dictionary = _phase_anchor.get(voice, {})
		var phase := float(pair.get("phase", NAN))
		if anchor.is_empty() or sample - int(anchor.time) > 45000 or anchor.notes != rounded:
			_phase_anchor[voice] = {"phase": phase, "time": sample, "notes": rounded}
		elif sample - int(anchor.time) >= 10000 and absf(angle_difference(float(anchor.phase), phase)) >= .85:
			_octave_rival = true
	if rival <= .50 and strength >= 3 and _near(heard, rounded, .34):
		if rounded != _base or sample - _last > 19000 or _last < 0:
			_first = sample
			_base = rounded
		_last = sample
	for index: int in _active.keys():
		if sample - int(_active[index].updated) > GAP: _active.erase(index)
	for state in states:
		var index := int(state.route_index)
		if not _links.has(index): continue
		_trace(index, heard, support, rival, pair, sample, wall)


func _trace(index: int, heard: Vector2, support: Array, rival: float, pair: Dictionary, sample: int, wall: int) -> void:
	var link: Dictionary = _links[index]
	var step: Dictionary = _active.get(index, {})
	var octave: bool = link.span == 12
	var distance := absi(link.delta)
	var wide := octave and distance >= 3
	var strength := mini(int(support[0]), int(support[1]))
	var count := int(support[0]) + int(support[1])
	var phase := float(pair.get("phase", NAN))
	var deviation := absf(heard.y - heard.x - int(link.span))
	# Several competing spectra on a wide octave slide can make
	# the moving bass's second harmonic look like the upper string.
	# Demand a clean run of frames before accepting that landing.
	if wide and not step.is_empty() and int(step.arrival) < 0 and rival > .95:
		if sample - int(step.get("conflict", -GAP)) <= STEP:
			step.blocked_until = sample + roundi(1000.0 * float(pair.window_ms))
		step.conflict = sample
		step.land = -1
	if deviation > .65 or (octave and (int(pair.get("phase_voice", 0)) != 1 or not is_finite(phase))): return
	var at_root := _near(heard, link.start, .32 if distance == 1 else .45)
	var other := float(pair.get("rival_midi", -1))
	var returning := bool(link.returning)
	if not returning and at_root and rival > .65 and (absf(other - link.end.x) < .45 or absf(other - link.end.y) < .45):
		_active.erase(index)
		return
	if at_root and rival <= (1.2 if returning or not octave else .85) and (count >= 4 or (wide and rival <= .35)):
		if step.is_empty() or sample - int(step.start) > STEP or int(step.origin) != _onset or int(step.middle) >= 0:
			step = {"begin": sample, "origin": _onset, "phase": phase, "anchor": sample, "drift": false, "velocity": 0.0, "prior": sample, "previous": phase}
		step["start"] = sample
		step["updated"] = sample
		step["middle"] = -1
		step["jump"] = false
		step["intermediate_frames"] = 0
		step["root_phase"] = phase
		step["land"] = -1
		step["arrival"] = -1
		_active[index] = step
	if step.is_empty(): return
	# Both moving voices must still round to their own destination fret.
	# Keep more separation on one-fret slides to distinguish the middle.
	var at_end := _near(heard, link.end, .40 if distance == 1 else .49)
	if int(step.arrival) >= 0:
		# Keep a held landing alive only with fresh, independent windows.
		# Do not retime the transition or let a subsequent pluck renew it.
		if at_end and rival <= .6 and strength >= 2 and int(step.mid_onset) == _onset:
			step.updated = sample
			step.at = sample
		return
	if octave:
		# A stiff string's second partial can drift even on a held note.
		# Subtract that drift and require new relative motion while sliding.
		var gap := sample - int(step.prior)
		if gap > 0 and gap <= 24000 and _near(heard, link.start, .20):
			var speed := angle_difference(float(step.previous), phase) / gap
			step.velocity = lerpf(float(step.velocity), speed, .35)
			step.phase = phase
			step.anchor = sample
		elif sample - int(step.anchor) > STEP:
			step.phase = phase
			step.anchor = sample
		elif sample - int(step.anchor) >= 10000 and rival <= .65 and count >= 3:
			var predicted := float(step.phase) + float(step.velocity) * (sample - int(step.anchor))
			if absf(angle_difference(predicted, phase)) >= .60 and deviation >= .055:
				step.drift = true
		step.previous = phase
		step.prior = sample
	if at_root or int(step.start) - int(step.begin) < HOLD: return
	if at_end:
		if int(step.middle) < 0: return
		if wide and (float(step.progress) < .45 * distance or sample < int(step.get("blocked_until", 0))): return
		# Bound the first landing relative to the last moving frame.
		# The second frame confirms that landing, not another transition.
		if sample - int(step.middle) > 85000 and (int(step.land) < 0 or sample - int(step.land) > 34000): return
		if octave:
			# A discontinuous pitch step smears over one FFT window.
			# A later steady frame cannot prove the missing motion.
			if distance >= 2 and sample - int(step.start) < 900.0 * float(pair.window_ms):
				step.jump = true
			if step.jump or rival > .85: return
			if not step.drift:
				# On slow, wide octave slides the phase drift may be spread
				# over several frets. Check against the last stable origin.
				if not wide or int(step.intermediate_frames) < 5 or sample - int(step.start) < 150000 or deviation < .055: return
				var travel := angle_difference(float(step.root_phase), phase)
				if absf(travel) < .80 or absf(angle_difference(float(step.velocity) * (sample - int(step.start)), travel)) < .60: return
			# At the end of a long octave slide only two strong peaks
			# may remain. Require several intermediate windows with
			# corroborating partials and a genuine relative phase change.
			if count < 3 and int(step.land) < 0 and (not wide or int(step.intermediate_frames) < 3 \
					or float(step.progress) < .65 * distance or rival > .45): return
		elif strength < 2 or rival > .65:
			var tail := absf(other - link.start.x) <= .45 or absf(other - link.start.y) <= .45
			if int(step.origin) != _onset or count < 3 or (rival > 1.1 and not tail): return
		if int(step.land) < 0 or sample - int(step.land) > 34000:
			step.land = sample
			step.rival = rival
		elif sample - int(step.land) >= HOLD:
			if octave and minf(step.rival, rival) > .6: return
			step.arrival = wall
			step.at = sample
		step.updated = sample
		return
	if sample - int(step.updated) > GAP or rival > (.95 if octave else 1.8) or count < 3 or (not octave and strength < 2): return
	var shift := (heard - Vector2(link.start)) * signf(float(link.delta))
	var margin := .14 if distance == 1 else .45
	if minf(shift.x, shift.y) <= margin or maxf(shift.x, shift.y) >= distance - margin: return
	var progress := (shift.x + shift.y) * .5
	if int(step.middle) >= 0 and progress < float(step.progress) - .48: return
	step.intermediate_frames += 1
	step.middle = sample
	step.mid_onset = _onset
	step.progress = progress
	step.land = -1
	step.updated = sample


func settled(note: Dictionary, sample: int) -> Dictionary:
	var index := int(_targets.get(int(note.get("score_index", -1)), -1))
	var step: Dictionary = _active.get(index, {})
	if not enabled or step.is_empty() or int(step.arrival) < 0 or int(step.at) > sample or sample - int(step.at) > GAP: return {}
	return {"origin_midi": int(note.midi) - int(_links[index].delta), "origin_onset": step.origin,
		"arrival_usec": step.arrival, "paired": true}


func has_pair(group: Array[Dictionary], sample: int) -> bool:
	return links_target(group) and not settled(group[0], sample).is_empty()


# Both intermediate labels have to be measured on this attack and to have
# decayed together. A physical third peak, a protected voice or a veto wins.
func midpoints(group: Array[Dictionary], pitch: Dictionary, sample: int) -> Array[int]:
	var result: Array[int] = []
	if not has_pair(group, sample) or not pitch.get("recognition_final", false) \
			or not pitch.get("onset_evidence_complete", false) or int(pitch.get("onset_id", -1)) != _onset:
		return result
	var index: int = _targets[group[0].score_index]
	var state: Dictionary = _active[index]
	var link: Dictionary = _links[index]
	if absi(link.delta) != 2 or int(state.mid_onset) != _onset: return result
	var sounding := PackedInt32Array(pitch.get("active_midis", []))
	var fit: Dictionary = pitch.get("causal_model", {}).get("refinement", {})
	var candidates: Array = pitch.get("onset_evidence", []) + pitch.get("onset_candidates", [])
	for target: int in [link.end.x, link.end.y]:
		var mid := target - signi(link.delta)
		if not sounding.has(target) or sounding.has(mid) or _protected(fit, mid): return []
		var found := false
		for row: Dictionary in candidates:
			if int(row.get("midi", 0)) != mid or int(row.get("onset_id", 0)) != _onset: continue
			if row.get("source") != "sparse_template" or row.get("actual_partial_support", false) \
					or row.get("spectral_peak", false): return []
			if float(row.get("peak_level_db", -120)) - float(row.get("level_db", 0)) < 12.0: return []
			found = true
		if not found: return []
		result.append(mid)
	return result


static func _protected(fit: Dictionary, midi: int) -> bool:
	return PackedInt32Array(fit.get("independent_acoustic_midis", [])).has(midi) \
		or PackedInt32Array(fit.get("protected_raw_midis", [])).has(midi) or int(fit.get("veto_midi", -1)) == midi


func observes_origin(group: Array[Dictionary], sample: int) -> bool:
	var index := _index(group, _starts)
	return index >= 0 and int(_links[index].span) != 12 and _links[index].start == _base \
		and _first >= 0 and _last - _first >= 10000 and sample >= _last and sample - _last <= 13000 \
		and not _octave_rival


# Only a fresh, sustained pair may recover an attack. For octave dyads,
# partials alone cannot distinguish the upper string, so keep the old attack.
func clean_start(group: Array[Dictionary], pitch: Dictionary, sample: int) -> bool:
	if not observes_origin(group, sample) or _onset <= 0 or int(pitch.get("onset_id", 0)) != _onset \
			or not pitch.get("recognition_measured", false) or float(pitch.get("ridge_pair", {}).get("rival", INF)) > .50: return false
	var start := float(pitch.get("onset_host_seconds", 0))
	if not is_finite(start) or start <= 0 or _last * 1e-6 - start < .045 or sample * 1e-6 - start > .18: return false
	for note in group:
		if not note.get("attack_required", true) or note.get("slide_origin_id") != null or note.get("score_assist", false):
			return false
	var seen := PackedInt32Array(pitch.get("onset_notes", []))
	var active_notes := PackedInt32Array(pitch.get("active_midis", []))
	if not seen.has(_base.x) and not seen.has(_base.y): return false
	if not active_notes.has(_base.x) or not active_notes.has(_base.y): return false

	var wanted := [_base.x, _base.y]
	var fit: Dictionary = pitch.get("causal_model", {}).get("refinement", {})
	for source in ["independent_acoustic_midis", "protected_raw_midis"]:
		for m in fit.get(source, []):
			if not wanted.has(int(m)): return false
	if int(fit.get("veto_midi", -1)) >= 0 and not wanted.has(int(fit.veto_midi)): return false
	var hits: Array[int] = []
	var weakest := INF
	var candidates: Array = pitch.get("onset_evidence", []) + pitch.get("onset_candidates", [])
	for row: Dictionary in candidates:
		var midi := int(row.get("midi", -1))
		if int(row.get("onset_id", 0)) != _onset or not wanted.has(midi) or hits.has(midi): continue
		if row.get("fundamental_growth", false) and float(row.get("confidence", 0.0)) >= .7 \
				and int(row.get("harmonic_support", 0)) >= 3 and float(row.get("support_ms", 0.0)) >= 25:
			hits.append(midi)
			weakest = minf(weakest, float(row.get("peak_level_db", -120.0)))
	if hits.size() != 2: return false
	for row: Dictionary in candidates:
		var midi := int(row.get("midi", -1))
		if wanted.has(midi) or int(row.get("onset_id", 0)) != _onset or _high_partial(midi): continue
		if (midi == _base.x + 12 or midi == _base.y + 12) and float(row.get("confidence", 0.0)) >= .7: return false
		if not row.get("fundamental_growth", false): continue
		if minf(float(row.get("peak_level_db", 0)), float(row.get("level_db", 0))) > weakest - 5.0 \
				or float(row.get("confidence", 0.0)) >= .6 \
				or (row.get("actual_partial_support", false) and float(row.get("support_ms", 0)) >= 40):
			return false
	for values in [active_notes, seen]:
		for midi: int in values:
			if wanted.has(midi) or _high_partial(midi): continue
			# In a fourth, the two pitches are close to harmonics 3 and 4
			# of one common period. Never excuse an independently growing root.
			if midi == _base.y - 24 and _base.y - _base.x == 5: continue
			return false
	return true


func _high_partial(tone: int) -> bool:
	if tone < _base.y + 19: return false
	for root: int in [_base.x, _base.y]:
		if tone > root + 40: continue
		var multiple := pow(2.0, (tone - root) / 12.0)
		if absf(12.0 * log(multiple / roundf(multiple)) / log(2.0)) <= .52: return true
	return false
