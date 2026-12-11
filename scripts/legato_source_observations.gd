extends RefCounted
## Tracks continuous pitch by capture and source frame. The performance decides
## whether that evidence belongs to a particular note and awards the result.

const SlidePitch = preload("res://scripts/slide_pitch_tracker.gd")
const LOW_LEGATO_MIN_MIDI := 38
const LOW_LEGATO_MAX_MIDI := 57
const LOW_LEGATO_WINDOW_USEC := 48000
# An inclusive last sample can shorten the span by one sample (125 µs at 8 kHz).
const LOW_LEGATO_WINDOW_TOLERANCE_USEC := 160
const LOW_LEGATO_DESTINATION_AGE_USEC := 21000
const LOW_LEGATO_ORIGIN_LOOKBACK_USEC := 80000
const LOW_LEGATO_VOTE_SPAN_USEC := 10000
const LOW_LEGATO_VOTE_GAP_USEC := 11000
# Allow the origin lookback, two target gaps and the target freshness lease.
const LOW_LEGATO_HISTORY_USEC := 125000
const LOW_LEGATO_MAX_FRAMES := 32
# 20 * log10(1.25), the same renewal ratio as the native phase observer.
const PHASE_RENEWAL_DB := 1.9382

var context := ""
var sample_usec := -1
var epoch := -1
var low_legato_epoch := 0
var primary_sample_usec := -1
var _session := ""
var _context_floor := -1
var _seen_primary: Dictionary = {}
var _recent_primary: Array[float] = []
var _primary_frontier := 0
var _primary_endpoint := -1
var _primary_birth_sample := -1
var _active_midis: Array[int] = []
var _seen_voice: Dictionary = {}
var _current_voice: Dictionary = {}
var _voice_revisions: Dictionary = {}
var _voice_presence: Array[int] = []
var _voice_birth_samples: Dictionary = {}
var _replacements: Dictionary = {}
var _phase_prior_levels: Dictionary = {}
var _low_legato_frames: Array[Dictionary] = []
var _low_legato_frontier := -1
var _low_legato_epoch_floor := -1


func observe(pitch: Dictionary, chart_revision: int, input_floor: int, chart_offset: int,
		clock_usec: Callable, probe: GuitarAudioProbe, remember_phase_levels := false) -> bool:
	var host := float(pitch.get("sample_host_seconds", 0.0))
	var sample := roundi(host * 1000000.0) if host > 0.0 else int(pitch.get("received_usec", int(clock_usec.call())))
	var session := str(pitch.get("session_id", ""))
	var packet_epoch := int(pitch.get("discontinuities", 0))
	var can_map := probe != null and probe.clock_ready
	var raw := probe.host_to_ticks_usec(host) if can_map and host > 0.0 else int(pitch.get("received_usec", int(clock_usec.call())))
	if raw < input_floor: return false
	if session == _session:
		if packet_epoch < epoch: return false
		if packet_epoch == epoch and sample <= sample_usec: return false
	var next_context := "%d/%s/%d/%s/%d" % [chart_revision, session, input_floor,
		str(pitch.get("extended_guitar", "legacy")), packet_epoch]
	var gate: Dictionary = pitch.get("noise_gate", {})
	var listening := bool(gate.get("gate_open", false)) and not bool(gate.get("calibrating", false))
	var gap := sample_usec >= 0 and sample - sample_usec > SlidePitch.SAMPLE_GAP_USEC
	if context != next_context or gap or not listening:
		_reset_observations(next_context, sample)
	if session != _session:
		low_legato_epoch = 0
		_low_legato_epoch_floor = -1
	_session = session
	epoch = packet_epoch
	sample_usec = sample
	if not listening: return true

	_active_midis.clear()
	for value: Variant in pitch.get("active_midis", []):
		var midi := int(value)
		if not _active_midis.has(midi): _active_midis.append(midi)
	_record_primary(pitch, probe if can_map else null, raw, chart_offset)
	_record_voices(pitch.get("notes", []), probe if can_map else null, raw, chart_offset)
	if remember_phase_levels: _remember_phase_attack_levels(pitch)
	return true


func _reset_observations(next_context: String, sample: int) -> void:
	context = next_context
	_context_floor = sample
	primary_sample_usec = -1
	_primary_frontier = 0
	_primary_endpoint = -1
	_primary_birth_sample = -1
	_seen_primary.clear()
	_recent_primary.clear()
	_active_midis.clear()
	_seen_voice.clear()
	_current_voice.clear()
	_voice_revisions.clear()
	_voice_presence.clear()
	_voice_birth_samples.clear()
	_replacements.clear()
	_phase_prior_levels.clear()
	_clear_low_legato_frames()


func _clear_low_legato_frames() -> void:
	_low_legato_frames.clear()
	_low_legato_frontier = -1


func context_floor_for_capture(session: String, packet_epoch: int) -> int:
	return _context_floor if not session.is_empty() and session == _session and packet_epoch == epoch else -1


# A missing raw sample can reset this detector even when the primary detector
# keeps continuity. Apply its own generation before scoring an open gate.
func observe_low_legato_epoch(value: Variant) -> bool:
	if not (value is int or value is float) or not is_finite(float(value)): return false
	var generation := int(value)
	if generation <= 0 or generation != value or generation < low_legato_epoch: return false
	if generation != low_legato_epoch:
		if low_legato_epoch > 0: _low_legato_epoch_floor = sample_usec
		low_legato_epoch = generation
		_clear_low_legato_frames()
	return true


func low_legato_epoch_matches(value: Variant) -> bool:
	return low_legato_epoch > 0 and (value is int or value is float) and value == low_legato_epoch


func low_legato_epoch_at_origin(origin_usec: int) -> int:
	return low_legato_epoch if origin_usec >= _low_legato_epoch_floor else 0


# Only called for the current open-gate parent packet. The producer has
# already qualified each independent harmonic observation.
func observe_low_legato(observations: Variant, input_host_floor: int, host_now: int) -> void:
	if not observations is Array or observations.is_empty(): return
	var earliest := maxi(maxi(_context_floor, input_host_floor), _low_legato_epoch_floor)
	var latest := mini(sample_usec, host_now)
	for value: Variant in observations:
		if not value is Dictionary: continue
		var midi_value: Variant = value.get("midi")
		var begin_value: Variant = value.get("source_begin_host_seconds")
		var end_value: Variant = value.get("source_end_host_seconds")
		if not (midi_value is int or midi_value is float) or not (begin_value is int or begin_value is float) \
				or not (end_value is int or end_value is float): continue
		if not is_finite(float(midi_value)) or not is_finite(float(begin_value)) or not is_finite(float(end_value)): continue
		var midi := int(midi_value)
		if midi < LOW_LEGATO_MIN_MIDI or midi > LOW_LEGATO_MAX_MIDI or float(midi_value) != midi: continue
		var begin := roundi(float(begin_value) * 1e6)
		var end := roundi(float(end_value) * 1e6)
		if begin < earliest or end > latest or end <= _low_legato_frontier \
				or absi(end - begin - LOW_LEGATO_WINDOW_USEC) > LOW_LEGATO_WINDOW_TOLERANCE_USEC: continue
		_low_legato_frontier = end
		_low_legato_frames.append({"midi": midi, "begin": begin, "end": end})
	while _low_legato_frames.size() > LOW_LEGATO_MAX_FRAMES \
			or (not _low_legato_frames.is_empty() and _low_legato_frames.front().end < latest - LOW_LEGATO_HISTORY_USEC):
		_low_legato_frames.pop_front()


func low_legato_transition(origin: int, destination: int, awarded_origin_usec: int) -> bool:
	var earliest := maxi(awarded_origin_usec, _context_floor)
	var newest_destination := -1
	var oldest_destination := -1
	var first_destination_index := -1
	var votes := 0
	for index in range(_low_legato_frames.size() - 1, -1, -1):
		var frame := _low_legato_frames[index]
		if int(frame.begin) < earliest: continue
		var end := int(frame.end)
		if int(frame.midi) != destination: return false
		if votes == 0:
			if sample_usec - end > LOW_LEGATO_DESTINATION_AGE_USEC: return false
			newest_destination = end
		elif oldest_destination - end > LOW_LEGATO_VOTE_GAP_USEC:
			return false
		oldest_destination = end
		votes += 1
		if votes >= 3 and newest_destination - end >= LOW_LEGATO_VOTE_SPAN_USEC:
			first_destination_index = index
			break
	if first_destination_index < 0: return false

	var newest_origin := -1
	for index in range(first_destination_index - 1, -1, -1):
		var frame := _low_legato_frames[index]
		var end := int(frame.end)
		if oldest_destination - end > LOW_LEGATO_ORIGIN_LOOKBACK_USEC: break
		if int(frame.begin) < earliest: continue
		var midi := int(frame.midi)
		if midi == destination and newest_origin < 0: continue
		if midi != origin: return false
		if newest_origin < 0: newest_origin = end
		elif newest_origin - end >= LOW_LEGATO_VOTE_SPAN_USEC: return true
	return false


func _record_primary(pitch: Dictionary, probe: GuitarAudioProbe, raw: int, chart_offset: int) -> void:
	var lead: Dictionary = pitch.get("lead_observation", {})
	var frequency := float(lead.get("frequency", 0.0))
	var host := float(lead.get("observed_host_seconds", 0.0))
	var sample := roundi(host * 1000000.0)
	var frontier := int(lead.get("source_end_frame", 0))
	var midi := 69.0 + 12.0 * log(frequency / 440.0) / log(2.0) if frequency > 0.0 else -1000.0
	if str(lead.get("source", "none")) == "mpm" and bool(pitch.get("pitch_stable", false)) \
			and float(pitch.get("clarity", 0.0)) >= SlidePitch.ENDPOINT_CLARITY and float(lead.get("window_ms", 0.0)) > 0.0 \
			and frontier > _primary_frontier and sample >= _context_floor and sample <= sample_usec and midi >= 0.0:
		var endpoint := roundi(midi)
		if endpoint != _primary_endpoint:
			_primary_endpoint = endpoint
			_primary_birth_sample = sample
		_seen_primary[endpoint] = (probe.host_to_ticks_usec(host) if probe != null else raw) - chart_offset
		_recent_primary.append(midi)
		if _recent_primary.size() > 2: _recent_primary.pop_front()
		primary_sample_usec = sample
		_primary_frontier = frontier
		if not _active_midis.has(endpoint): _active_midis.append(endpoint)
	elif primary_sample_usec >= 0 and sample_usec - primary_sample_usec > SlidePitch.SAMPLE_GAP_USEC:
		_recent_primary.clear()
		_seen_primary.clear()


func _record_voices(voices: Array, probe: GuitarAudioProbe, raw: int, chart_offset: int) -> void:
	var previous_presence := _voice_presence.duplicate()
	_voice_presence.clear()
	_current_voice.clear()
	for value: Variant in voices:
		if not value is Dictionary: continue
		var voice: Dictionary = value
		if not bool(voice.get("stable", false)): continue
		var midi := int(voice.get("midi", -1))
		var frequency := float(voice.get("frequency", 0.0))
		if midi < 0 or frequency <= 0.0: continue
		var host := float(voice.get("observed_host_seconds", 0.0))
		var sample := roundi(host * 1000000.0)
		var frontier := int(voice.get("source_end_frame", 0))
		if frontier <= 0 or float(voice.get("window_ms", 0.0)) <= 0.0 or sample < _context_floor \
				or sample > sample_usec or sample_usec - sample > SlidePitch.SAMPLE_GAP_USEC: continue
		if frontier < int(_voice_revisions.get(midi, 0)): continue
		_seen_voice[midi] = (probe.host_to_ticks_usec(host) if probe != null else raw) - chart_offset
		if not _voice_presence.has(midi): _voice_presence.append(midi)
		if not previous_presence.has(midi): _voice_birth_samples[midi] = sample
		if not _active_midis.has(midi): _active_midis.append(midi)
		if bool(voice.get("actual_partial_support", false)) or str(voice.get("source", "sparse_template")) != "sparse_template": continue
		_current_voice[midi] = voice
		_voice_revisions[midi] = frontier


func _remember_phase_attack_levels(pitch: Dictionary) -> void:
	if _current_voice.is_empty(): return
	var onset := int(pitch.get("onset_id", 0))
	var onset_host := float(pitch.get("onset_host_seconds", 0.0))
	if onset <= 0 or not is_finite(onset_host) or onset_host <= 0.0: return
	var onset_sample := roundi(onset_host * 1e6)
	var finalized_midis := PackedInt32Array(pitch.get("onset_notes", [])) if pitch.get("recognition_final", false) \
		else PackedInt32Array()
	for midi: int in _current_voice:
		if midi < 36 or midi > 84: continue
		var voice: Dictionary = _current_voice[midi]
		var observed := roundi(float(voice.observed_host_seconds) * 1e6)
		var window := roundi(float(voice.window_ms) * 1000.0)
		var level := float(voice.get("level_db", NAN))
		if window <= 0 or not is_finite(level): continue
		var earlier: Dictionary = _phase_prior_levels.get(midi, {})
		if midi in finalized_midis and observed - window >= maxi(onset_sample, _context_floor) \
				and observed > int(earlier.get("observed", -1)):
			_phase_prior_levels[midi] = {"onset": onset, "observed": observed, "level": level,
				"window": window, "latest": observed, "latest_level": level, "previous": -1}
			continue
		if earlier.is_empty() or window != int(earlier.window) or observed <= int(earlier.latest): continue
		# A full interval without overlapping support breaks the connection to the older attack.
		# A quieter retrigger after that interval is free to qualify through phase.
		if observed - window > int(earlier.latest) or observed - int(earlier.observed) > 3 * window:
			_phase_prior_levels.erase(midi)
			continue
		earlier.previous = earlier.latest
		earlier.previous_level = earlier.latest_level
		earlier.latest = observed
		earlier.latest_level = level


func phase_tail_competes(midi: int, onset: int, onset_usec: int, start_usec: int, end_usec: int) -> bool:
	if not _phase_prior_levels.has(midi): return false
	var earlier: Dictionary = _phase_prior_levels[midi]
	var window := int(earlier.window)
	if int(earlier.onset) >= onset: return false
	var since_earlier := onset_usec - int(earlier.observed)
	# Compare with a previous attack still measured around this onset and for at most three windows.
	if since_earlier <= 0 or since_earlier > window or end_usec - int(earlier.observed) > 3 * window: return false
	# Read the newest comparable endpoint inside the proof. A sparse row can reach the game
	# in the same packet using samples after the proof has ended.
	var use_latest := int(earlier.latest) <= end_usec
	var observed := int(earlier.latest if use_latest else earlier.previous)
	if observed < start_usec or observed > end_usec or observed - window < onset_usec: return false
	var level := float(earlier.latest_level if use_latest else earlier.previous_level)
	return level < float(earlier.level) + PHASE_RENEWAL_DB


func is_older_epoch(session: String, packet_epoch: int) -> bool:
	return session == _session and packet_epoch < epoch


func packet_is_current(pitch: Dictionary, clock_usec: Callable) -> bool:
	if bool(pitch.get("attack_revision_only", false)): return false
	var host := float(pitch.get("sample_host_seconds", 0.0))
	var sample := roundi(host * 1000000.0) if host > 0.0 else int(pitch.get("received_usec", int(clock_usec.call())))
	return str(pitch.get("session_id", "")) == _session \
		and int(pitch.get("discontinuities", 0)) == epoch and sample == sample_usec


func seen_primary_tick(midi: int) -> int:
	return int(_seen_primary.get(midi, -1))


func recent_primary_matches(target: float, tolerance: float) -> bool:
	return _recent_primary.size() == 2 and absf(_recent_primary[0] - target) <= tolerance \
		and absf(_recent_primary[1] - target) <= tolerance


func primary_path_matches(target: float, origin: int, origin_tick: int, has_predecessor: bool,
		require_nearer_destination := false) -> bool:
	if _primary_birth_sample < 0 or sample_usec - _primary_birth_sample > SlidePitch.SAMPLE_GAP_USEC \
			or (has_predecessor and seen_primary_tick(origin) < origin_tick) or not recent_primary_matches(target, 0.65):
		return false
	# The usual tolerances overlap at a semitone. Both existing observations
	# must be on the destination side of the midpoint to establish movement.
	return not require_nearer_destination or (_primary_endpoint == roundi(target)
		and absf(_recent_primary[0] - target) < absf(_recent_primary[0] - origin)
		and absf(_recent_primary[1] - target) < absf(_recent_primary[1] - origin))


func observed_voice_replacement(target_id: int, target: float, origin: int, origin_tick: int, has_predecessor: bool) -> bool:
	var midi := roundi(target)
	if has_predecessor and int(_seen_voice.get(origin, -1)) >= origin_tick and not _active_midis.has(origin) \
			and _current_voice.has(midi) and sample_usec - int(_voice_birth_samples.get(midi, -1000000000)) <= SlidePitch.SAMPLE_GAP_USEC:
		var voice: Dictionary = _current_voice[midi]
		var observed := 69.0 + 12.0 * log(float(voice["frequency"]) / 440.0) / log(2.0)
		if absf(observed - target) <= 0.65:
			var replacement: Dictionary = _replacements.get(target_id, {"revision": -1, "count": 0})
			var revision := int(_voice_revisions.get(midi, 0))
			if revision > int(replacement["revision"]):
				replacement["revision"] = revision
				replacement["count"] = int(replacement["count"]) + 1
				_replacements[target_id] = replacement
			return int(replacement["count"]) >= 2
	_replacements.erase(target_id)
	return false
