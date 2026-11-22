extends RefCounted
## Written bend paths select a lane; only measured, gated frequency moves its light.
## This is visual evidence, not proof of the player's hand motion or a score event.

const SustainGroups = preload("res://scripts/sustain_visual_groups.gd")

const PREVIEW_USEC := 1400000
const RELEASE_USEC := 150000
const SAMPLE_GAP_USEC := 90000
const MOVING_CLARITY := 0.75
const RANGE_MARGIN := 1.0

var _routes: Array[Dictionary] = []
var _states := {}
var _cursor := 0
var _last_packet := -1
var _session := ""
var _epoch := -1


static func route_for(note: Dictionary) -> Dictionary:
	if not _has_bend_mark(note): return {}
	var kind := int(note.get("bend_type", 0))
	var bends: Array = note.get("bend_points", [])
	if not bool(note.get("pitch_required", true)) or _other_motion(note): return {}
	var duration := float(note.get("duration_beats", 0.0))
	if duration <= 0.0: return {}
	var base := float(note.get("midi", -1.0))
	if base < 0.0: return {}
	var points: Array[Vector2] = []
	# Playback control points include inherited bends, partial releases, precise
	# offsets and the fixed importer's timing. Raw GP points are a fallback only.
	for point: Dictionary in note.get("pitch_curve", []):
		var beat := float(point.get("beat", -1.0))
		var midi := float(point.get("midi", -1.0))
		if is_finite(beat) and is_finite(midi) and beat >= 0.0 and beat <= duration + 0.0001 and midi >= 0.0:
			_append_point(points, Vector2(minf(beat, duration), midi - base))
	if points.is_empty():
		for point: Dictionary in bends:
			var offset := float(point.get("offset", -1.0))
			var amount := float(point.get("semitones", 0.0))
			if is_finite(offset) and is_finite(amount) and offset >= 0.0 and offset <= 60.0:
				_append_point(points, Vector2(duration * offset / 60.0, amount))
	if points.is_empty(): return {}
	if points[0].x > 0.0: points.push_front(Vector2(0.0, points[0].y))
	if points[-1].x < duration: points.append(Vector2(duration, points[-1].y))
	var low := points[0].y
	var high := points[0].y
	for point: Vector2 in points:
		low = minf(low, point.y)
		high = maxf(high, point.y)
	return {"origin": note, "members": [note], "points": points, "base_midi": base,
		"min_semitones": low, "max_semitones": high, "bend_type": kind,
		"duration_beats": duration}


static func _has_bend_mark(note: Dictionary) -> bool:
	return int(note.get("bend_type", 0)) != 0 or not note.get("bend_points", []).is_empty() \
		or note.get("techniques", []).has("bend")


static func _other_motion(note: Dictionary) -> bool:
	return not note.get("whammy_points", []).is_empty() or note.get("techniques", []).has("whammy") \
		or int(note.get("slide_in_type", 0)) != 0 or int(note.get("slide_out_type", 0)) != 0 \
		or note.get("slide_origin_id") != null or note.get("slide_target_id") != null


static func _append_point(points: Array[Vector2], point: Vector2) -> void:
	if not points.is_empty() and point.x < points[-1].x: return
	if not points.is_empty() and is_equal_approx(point.x, points[-1].x): points[-1] = point
	else: points.append(point)


static func amount_at(route: Dictionary, relative_beat: float) -> float:
	var points: Array = route.get("points", [])
	if points.is_empty(): return 0.0
	var previous: Vector2 = points[0]
	if relative_beat <= previous.x: return previous.y
	for i in range(1, points.size()):
		var point: Vector2 = points[i]
		if relative_beat <= point.x:
			return lerpf(previous.y, point.y, (relative_beat - previous.x) / (point.x - previous.x)) if point.x > previous.x else point.y
		previous = point
	return previous.y


func configure(notes: Array[Dictionary]) -> void:
	_routes.clear()
	reset_round()
	# Ties can extend an authored bend. With no bend mark there is no path
	# for the grouping pass to extend.
	if not notes.any(_has_bend_mark): return
	var groups := SustainGroups.build(notes)
	var visited := {}
	for note: Dictionary in notes:
		var group: Dictionary = groups.get(_note_key(note), {})
		var origin: Dictionary = group.get("origin", note)
		var key := _note_key(origin)
		if visited.has(key): continue
		visited[key] = true
		var members: Array = group.get("members", [note])
		var chunk: Array[Dictionary] = []
		for member: Dictionary in members:
			# A real slide/whammy owns its existing presentation. Keep a preceding
			# bend, but never stretch it over a different physical motion.
			if _other_motion(member):
				_append_group(chunk)
				chunk.clear()
			else:
				chunk.append(member)
		_append_group(chunk)
	_routes.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return float(a.origin.beat) < float(b.origin.beat))


func reset_round() -> void:
	_cursor = 0
	clear_evidence()


func _append_group(members: Array[Dictionary]) -> void:
	if members.is_empty(): return
	var explicit := false
	var kind := 0
	for member: Dictionary in members:
		var path := route_for(member)
		if not path.is_empty():
			explicit = true
			if kind == 0: kind = int(path.bend_type)
	if not explicit: return
	var origin := members[0]
	var base := float(origin.midi)
	var start := float(origin.beat)
	var points: Array[Vector2] = []
	for member: Dictionary in members:
		var data := member.duplicate(true)
		data["bend_type"] = kind
		# A continuation's actual playback curve can legitimately release to
		# a partial bend or reset for a following gesture. Never overwrite it.
		if data.get("pitch_curve", []).is_empty() and data.get("bend_points", []).is_empty():
			var held := base + (points[-1].y if not points.is_empty() else 0.0)
			data["pitch_curve"] = [{"beat": 0.0, "midi": held}, {"beat": float(member.duration_beats), "midi": held}]
		var path := route_for(data)
		for point: Vector2 in path.get("points", []):
			_append_point(points, Vector2(float(member.beat) - start + point.x, point.y + float(path.base_midi) - base))
	if points.is_empty(): return
	var end := float(members[-1].beat) + float(members[-1].duration_beats)
	var low := points[0].y
	var high := points[0].y
	for point: Vector2 in points:
		low = minf(low, point.y)
		high = maxf(high, point.y)
	_routes.append({"origin": origin, "members": members.duplicate(), "points": points, "base_midi": base,
		"min_semitones": low, "max_semitones": high, "bend_type": kind, "duration_beats": end - start})


static func _note_key(note: Dictionary) -> String:
	return "%d:%d:%d:%.9f" % [int(note.get("staff_id", 0)), int(note.get("source_voice_index", 0)), int(note.get("string", 0)), float(note.get("beat", 0))]


func has_routes() -> bool:
	return not _routes.is_empty()


func routes_for_display() -> Array[Dictionary]:
	return _routes


func clear_evidence() -> void:
	_states.clear()
	_session = ""
	_epoch = -1
	interrupt_input()


func interrupt_input() -> void:
	_last_packet = -1
	for state: Dictionary in _states.values(): state.has_pitch = false


func states_at(chart_usec: int, beat_clock: Callable, wall_usec: int, beat_at_time: Callable) -> Array[Dictionary]:
	if wall_usec < 0: wall_usec = Time.get_ticks_usec()
	# Drawing uses the current song time, while observations can arrive from
	# an earlier sample. Only reset_round() resets the cursor; a late sample is not
	# a loop/seek signal and must not destroy a continuous measured bend.
	while _cursor < _routes.size():
		var route := _routes[_cursor]
		if chart_usec <= int(beat_clock.call(float(route.origin.beat) + float(route.duration_beats))) + RELEASE_USEC: break
		_states.erase(_cursor)
		_cursor += 1
	var result: Array[Dictionary] = []
	var chart_beat := NAN
	for index in range(_cursor, _routes.size()):
		var route := _routes[index]
		var start := int(beat_clock.call(float(route.origin.beat)))
		if start > chart_usec + PREVIEW_USEC: break
		var end := int(beat_clock.call(float(route.origin.beat) + float(route.duration_beats)))
		if chart_usec > end + RELEASE_USEC: continue
		var state: Dictionary = _states.get(index, {})
		if state.is_empty():
			state = {"origin": route.origin, "route": route, "string": int(route.origin.string), "fret": int(route.origin.fret),
				"base_midi": float(route.base_midi), "amount": 0.0, "has_pitch": false, "audio_usec": -1,
				"audio_wall_usec": -1, "target_amount": amount_at(route, 0.0), "route_index": index}
			_states[index] = state
		state.origin_due_usec = start
		state.end_usec = end
		var relative_beat := 0.0
		if chart_usec >= end:
			relative_beat = float(route.duration_beats)
		elif chart_usec > start:
			if is_nan(chart_beat): chart_beat = float(beat_at_time.call(chart_usec))
			relative_beat = chart_beat - float(route.origin.beat)
		state.target_amount = amount_at(route, relative_beat)
		if int(state.audio_wall_usec) < 0 or wall_usec - int(state.audio_wall_usec) > SAMPLE_GAP_USEC or chart_usec > end:
			state.has_pitch = false
		result.append(state)
	return result


func observe(pitch: Dictionary, chart_usec: int, sample_usec: int, wall_usec: int, beat_clock: Callable, early_usec: int, beat_at_time: Callable) -> void:
	if bool(pitch.get("attack_revision_only", false)): return
	var session := str(pitch.get("session_id", ""))
	var epoch := int(pitch.get("discontinuities", 0))
	if session != _session or epoch != _epoch:
		_states.clear()
		interrupt_input()
		_session = session
		_epoch = epoch
	if sample_usec <= _last_packet: return
	_last_packet = sample_usec
	var states := states_at(chart_usec, beat_clock, wall_usec, beat_at_time)
	if states.is_empty(): return
	var gate: Dictionary = pitch.get("noise_gate", {})
	if not bool(gate.get("gate_open", false)) or bool(gate.get("calibrating", false)):
		for state: Dictionary in states: state.has_pitch = false
		return
	var voices := _measured_voices(pitch, sample_usec)
	var candidates: Array[Dictionary] = []
	var latest_on_string := {}
	for state: Dictionary in states:
		if chart_usec >= int(state.origin_due_usec) and chart_usec <= int(state.end_usec):
			latest_on_string[int(state.string)] = maxi(int(latest_on_string.get(int(state.string), -1)), int(state.origin_due_usec))
	for state: Dictionary in states:
		if chart_usec < int(state.origin_due_usec) - early_usec or chart_usec > int(state.end_usec): continue
		if int(state.origin_due_usec) < int(latest_on_string.get(int(state.string), -1)):
			state.has_pitch = false
			continue
		var route: Dictionary = state.route
		var continuing := bool(state.has_pitch) and sample_usec - int(state.audio_usec) <= SAMPLE_GAP_USEC
		for voice_index in range(voices.size()):
			var voice: Dictionary = voices[voice_index]
			var amount := float(voice.midi) - float(route.base_midi)
			if amount < float(route.min_semitones) - RANGE_MARGIN or amount > float(route.max_semitones) + RANGE_MARGIN: continue
			var distance := absf(amount - float(state.amount if continuing else state.target_amount))
			# This is a measured cursor, not a technique-success decision. A fast
			# bend may already be high when its first periodic window arrives.
			if not continuing and not bool(voice.stable): continue
			if int(voice.audio_usec) <= int(state.audio_usec): continue
			candidates.append({"state": state, "voice": voice_index, "amount": amount,
				"distance": distance, "continuing": continuing})
	candidates.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		if bool(a.continuing) != bool(b.continuing): return bool(a.continuing)
		return float(a.distance) < float(b.distance))
	var assigned_states := {}
	var assigned_voices := {}
	var assigned_strings := {}
	for candidate: Dictionary in candidates:
		var state: Dictionary = candidate.state
		var index := int(state.route_index)
		var voice := int(candidate.voice)
		if assigned_states.has(index) or assigned_voices.has(voice) or assigned_strings.has(int(state.string)): continue
		assigned_states[index] = true
		assigned_voices[voice] = true
		assigned_strings[int(state.string)] = true
		# The same physical string has one current contact. Retire an older
		# light in this packet, rather than leaving its 90ms loss grace active.
		for previous: Dictionary in states:
			if int(previous.string) == int(state.string) and int(previous.route_index) != index:
				previous.has_pitch = false
		state.amount = float(candidate.amount)
		state.has_pitch = true
		var heard: Dictionary = voices[voice]
		state.audio_usec = int(heard.audio_usec)
		state.audio_wall_usec = wall_usec - maxi(0, sample_usec - int(heard.audio_usec))


static func _measured_voices(pitch: Dictionary, sample_usec: int) -> Array[Dictionary]:
	var voices: Array[Dictionary] = []
	var lead: Dictionary = pitch.get("lead_observation", {})
	var frequency := float(lead.get("frequency", pitch.get("frequency", 0.0)))
	var clarity := float(pitch.get("clarity", 0.0))
	var lead_sample := _observation_sample(lead, sample_usec)
	if is_finite(frequency) and frequency > 0.0 and clarity >= MOVING_CLARITY and lead_sample >= 0:
		voices.append({"midi": _midi(frequency), "stable": bool(pitch.get("pitch_stable", false)), "audio_usec": lead_sample})
	for voice: Dictionary in pitch.get("notes", []):
		frequency = float(voice.get("frequency", 0.0))
		if not bool(voice.get("stable", false)) or not is_finite(frequency) or frequency <= 0.0: continue
		# A sparse-voice confidence is not an MPM periodic-clarity value. Its
		# explicit stable flag owns confirmation; never substitute a MIDI bin.
		if float(voice.get("clarity", 1.0)) < MOVING_CLARITY: continue
		var observed_sample := _observation_sample(voice, sample_usec)
		if observed_sample < 0: continue
		var midi := _midi(frequency)
		var duplicate := false
		for existing: Dictionary in voices:
			if roundi(float(existing.midi)) == roundi(midi) or absf(float(existing.midi) - midi) < 0.12:
				# Lead and poly windows can estimate the same MIDI more than
				# 12 cents apart. They are not two distinguishable string voices.
				if observed_sample >= int(existing.audio_usec): existing.stable = true
				duplicate = true
				break
		if not duplicate:
			voices.append({"midi": midi, "stable": true, "audio_usec": observed_sample})
	return voices


static func _observation_sample(voice: Dictionary, packet_sample: int) -> int:
	var host := float(voice.get("observed_host_seconds", 0.0))
	if host <= 0.0: return packet_sample
	var sample := roundi(host * 1000000.0)
	var age := packet_sample - sample
	return sample if age >= 0 and age <= SAMPLE_GAP_USEC else -1


static func _midi(frequency: float) -> float:
	return 69.0 + 12.0 * log(frequency / 440.0) / log(2.0)
