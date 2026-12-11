extends RefCounted
## Schedules optional waveform queries and spends each pitch onset once.

var revision := 0
var _targets := {}
var _batch: Array[Dictionary] = []
var _session := ""
var _floor := -1
var _chart := -1
var _next_update := 0
var _pending: Array[Dictionary] = []
var _gate_epoch := -1
var _open_since := INF
var _frontier := 0.0
var _used := {}
var _audio_frontier_enabled := bool(ProjectSettings.get_setting("audio/recognition/group_query_audio_frontier", true))

const NATIVE_ATTACK_METHODS := ["energy_rise", "band_novelty", "periodic_recovery", "damped_recovery"]


func _clear_evidence() -> void:
	_pending.clear()
	_used.clear()
	_gate_epoch = -1
	_open_since = INF
	_frontier = 0.0


func stop(probe: GuitarAudioProbe) -> void:
	if not _batch.is_empty() and probe != null: probe.set_group_queries([])
	_targets.clear()
	_batch.clear()
	_session = ""
	revision = 0
	_next_update = 0
	_clear_evidence()


func schedule(lab: Node, now: int) -> bool:
	var probe: GuitarAudioProbe = lab.probe
	if probe == null or not probe.clock_ready or probe.score_point_session().is_empty(): return false
	var session := probe.score_point_session()
	if session != _session or _floor != int(lab._input_wall_floor) or _chart != int(lab.chart_revision):
		stop(probe)
		_session = session
		_floor = int(lab._input_wall_floor)
		_chart = int(lab.chart_revision)
	if now < _next_update: return not _batch.is_empty()
	_next_update = now + 20000
	var notes: Array[Dictionary] = lab.target_notes
	var tick := now - int(lab._active_offset_usec)
	var pos := notes.bsearch_custom({"due_usec":tick - 135000}, func(n: Dictionary, bound: Dictionary) -> bool: return int(n.due_usec) < int(bound.due_usec))
	var shift := float(int(lab._active_offset_usec) + int(lab._wait_shift_usec)) / 1e6 + probe.clock_offset_seconds
	var proposed: Array[Dictionary] = []
	var current := {}
	while pos < notes.size() and proposed.size() < 8:
		var due := int(notes[pos].due_usec)
		if due > tick + 400000: break
		var prev := int(notes[pos-1].due_usec) if pos > 0 else -1
		var group: Array[Dictionary] = []
		while pos < notes.size() and int(notes[pos].due_usec) == due:
			group.append(notes[pos])
			pos += 1
		if group.size() > 2: continue
		var midis: Array[int] = lab._plain_public_notes(group, false, 88)
		if midis.size() != group.size(): continue
		if not lab._notated_arpeggio_key(group[0]).is_empty() and lab._staggered_feedback_group(lab.chord_feedback_group(group[0])): continue
		midis.sort()
		var id := int(group[0].id)
		current[id] = group
		proposed.append({"group": id, "midis": midis, "due_host_seconds": float(due) / 1e6 + shift,
			"previous_due_host_seconds": float(prev) / 1e6 + shift if prev >= 0 else -1.0})
	if proposed != _batch:
		if not proposed.is_empty(): lab._schedule_public_dyad(true)
		_targets = current
		_batch = proposed
		revision = probe.set_group_queries(_batch)
	return not _batch.is_empty()


func receive(lab: Node, packet: Dictionary) -> void:
	if _session.is_empty() or str(packet.get("session_id", "")) != _session or revision <= 0 or int(packet.get("revision", 0)) != revision: return
	if not _targets.has(int(packet.get("group", -1))) or not packet.get("gate_open", false): return
	var sample := float(packet.get("sample_host_seconds", 0))
	var decision := float(packet.get("decision_host_seconds", 0))
	var available := float(packet.get("available_host_seconds", 0))
	if not is_finite(sample) or not is_finite(available) or not is_finite(decision) or sample <= 0.0 or sample > available or available > decision: return
	var age := int(lab.clock_usec.call()) - int(lab.probe.host_to_ticks_usec(decision))
	if age < -1000 or age > 32000 or _pending.size() >= 56: return
	_pending.append(packet)
	if _frontier >= _required_frontier(packet): _drain(lab)


func _required_frontier(packet: Dictionary) -> float:
	var pitches: Variant = packet.get("midis", [])
	var sample := float(packet.sample_host_seconds)
	var pcm := float(packet.get("pcm_available_host_seconds", -1.0))
	# The native bridge checks the full source interval and capture gate.
	# Game ordering still requires its own gate observation of that PCM.
	if _audio_frontier_enabled and pitches is Array and pitches.size() in [1, 2] \
			and is_finite(pcm) and sample <= pcm and pcm <= float(packet.available_host_seconds):
		# Keep the native ordering on the first short dyad query. Its two
		# estimates can refer to the early part of a still-developing strum.
		if pitches.size() == 1 or int(packet.get("horizon_ms", 0)) >= 24:
			return sample
	return float(packet.decision_host_seconds)


func observe(lab: Node, pitch: Dictionary, gate: bool) -> void:
	if str(pitch.get("session_id", "")) != _session: return
	var epoch := int(pitch.get("discontinuities", 0))
	var sample := float(pitch.get("sample_host_seconds", 0))
	if epoch < _gate_epoch or (epoch == _gate_epoch and sample <= _frontier): return
	if _gate_epoch >= 0 and epoch != _gate_epoch:
		# The native consumer discarded the prior session's accepted plan at this discontinuity.
		_batch.clear()
		_targets.clear()
		_pending.clear()
		_next_update = 0
	if epoch != _gate_epoch or sample - _frontier > .050:
		_used.clear()
		_open_since = INF
	_gate_epoch = epoch
	_frontier = sample
	if not gate:
		_open_since = INF
		_pending.clear()
		return
	if _open_since == INF: _open_since = sample


func _drain(lab: Node) -> void:
	var deferred: Array[Dictionary] = []
	for packet in _pending:
		if int(packet.revision) != revision or int(packet.get("discontinuities", -1)) != _gate_epoch or not _targets.has(int(packet.group)): continue
		var decision := float(packet.decision_host_seconds)
		if int(lab.clock_usec.call()) - int(lab.probe.host_to_ticks_usec(decision)) > 32000: continue
		if _frontier + .000001 < _required_frontier(packet):
			deferred.append(packet)
			continue
		_confirm(lab, packet)
	_pending = deferred


func after_pitch(lab: Node) -> void:
	if not _pending.is_empty(): _drain(lab)


func _confirm(lab: Node, packet: Dictionary) -> void:
	if not lab.follow_active or not lab.capture_active or lab.paused or lab.calibrating or lab.practice_mode == "calibration" or lab._now() < lab.count_in_until: return
	if _chart != int(lab.chart_revision) or _floor != int(lab._input_wall_floor) or lab.probe.score_point_session() != _session: return
	var group: Array[Dictionary] = _targets[int(packet.group)]
	if not group.all(func(n: Dictionary) -> bool: return n.status == "pending"): return
	var midis: Array[int] = lab._plain_public_notes(group, false, 88)
	midis.sort()
	var origins: Array = packet.get("origin_host_seconds", [])
	var reported = packet.get("midis", [])
	if not reported is Array or midis.is_empty() or midis.size() > 2 or origins.size() != midis.size() or reported.size() != midis.size(): return
	# JSON decodes native integer MIDI values as floats. Compare exact numeric values.
	for i in midis.size():
		var value = reported[i]
		if typeof(value) != TYPE_INT and typeof(value) != TYPE_FLOAT: return
		if float(value) != float(midis[i]): return
	var confidence := float(packet.get("probability", 0))
	if not is_finite(confidence) or confidence > 1 or confidence < (.255 if midis.size() == 1 else .06): return
	var onset := 0.0
	var first_origin := INF
	for i in midis.size():
		var t := float(origins[i])
		if not is_finite(t) or t < _open_since or t > float(packet.sample_host_seconds): return
		var tick := int(lab.probe.host_to_ticks_usec(t)) - int(lab._active_offset_usec) - int(lab._wait_shift_usec)
		if lab._fast_group(tick) != group: return
		if absf(float(_used.get(midis[i], -1.0)) - t) <= .035: return
		for prior: Dictionary in lab._wait_awarded_attacks:
			if prior.session != _session or prior.epoch != _gate_epoch or int(prior.due_usec) == int(group[0].due_usec) or not prior.midis.has(midis[i]): continue
			var limit := .050 if prior.detector == "score_informed_group" else .035
			if absf(t - float(prior.origin)) <= limit: return
		onset += t
		first_origin = minf(first_origin, t)
	onset /= midis.size()
	if midis.size() == 2 and _native_attack_challenges_dyad(lab, group[0], float(packet.sample_host_seconds), onset, first_origin): return
	var evidence := packet.duplicate()
	evidence.onset_host_seconds = onset
	evidence.decision_host_seconds = maxf(float(packet.decision_host_seconds),
		float(lab.clock_usec.call()) / 1e6 + lab.probe.clock_offset_seconds)
	if lab._accept_fast_group(group, evidence, midis, "score_informed_group", false):
		for i in midis.size(): _used[midis[i]] = origins[i]


func _native_attack_challenges_dyad(lab: Node, target: Dictionary, query_sample: float, center: float, earliest: float) -> bool:
	var due := int(target.due_usec) + int(lab._active_offset_usec) + int(lab._wait_shift_usec)
	var score_host: float = float(due) / 1e6 + lab.probe.clock_offset_seconds
	if center + .035 >= score_host: return false
	var recent: Dictionary = lab._fast_latest_pitch
	if recent.get("session_id", "") != _session or int(recent.get("discontinuities", -1)) != _gate_epoch: return false
	if int(recent.get("onset_id", 0)) <= 0 or recent.get("onset_method", "") not in NATIVE_ATTACK_METHODS: return false
	var native_origin := float(recent.get("onset_host_seconds", 0.0))
	var native_sample := float(recent.get("sample_host_seconds", 0.0))
	# An independently detected attack near this score position can expose
	# a query tied to old growth. Leave its voices available for later evidence.
	return native_origin >= maxf(_open_since - .010, score_host - .045) and native_origin <= query_sample \
		and native_sample >= native_origin and native_sample - native_origin <= .115 and earliest + .020 < native_origin
