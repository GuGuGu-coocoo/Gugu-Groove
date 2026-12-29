extends RefCounted
## Free-running rises measured in the model pitch row, sparse spectrum and lead pitch.
## The score is consulted only after a candidate has acoustic support.

const ABSENCE := .055
const MAX_AGE := .075
# Rounded semitone intervals of partials 2 through 6 of the stable lead.
const LEAD_HARMONICS := [12, 19, 24, 28, 31]
var _session := ""
var _epoch := -1
var _floor := -1
var _previous := 0.0
var _model_row := 0.0
var _last_model := {}
var _model_start := {}
var _last_spectral := {}
var _last_lead := {}
var _spectral_levels := {}
var _rises := {}
var _awards := {}


func _observe_pitch(t: float, midi: int, previous: Dictionary, kind: String, continuous: bool) -> void:
	# Any channel that keeps hearing a spent pitch also keeps its attack identity.
	if _awards.has(midi):
		var award: Dictionary = _awards[midi]
		if t - float(award.last) > ABSENCE: _awards.erase(midi)
		else: award.last = maxf(float(award.last), t)
	if continuous and t - float(previous.get(midi, 0.0)) > ABSENCE:
		if not _rises.has(midi): _rises[midi] = {}
		_rises[midi][kind] = t
	previous[midi] = t


func observe(pitch: Dictionary, floor_usec: int, gate_open: bool) -> void:
	var session := str(pitch.get("session_id", ""))
	var epoch := int(pitch.get("discontinuities", 0))
	var sample := float(pitch.get("sample_host_seconds", 0.0))
	var continuous := _previous > 0.0 and sample > _previous and sample - _previous < .050
	if session != _session or epoch != _epoch or _floor != floor_usec or not continuous:
		_last_model.clear()
		_model_start.clear()
		_last_spectral.clear()
		_last_lead.clear()
		_spectral_levels.clear()
		_rises.clear()
		_awards.clear()
		_model_row = 0.0
		continuous = false
		_session = session
		_epoch = epoch
		_floor = floor_usec
	_previous = sample
	if not gate_open: _rises.clear()
	for midi: Variant in _rises.keys():
		var edges: Dictionary = _rises[midi]
		for kind: String in edges.keys():
			if sample - float(edges[kind]) > MAX_AGE: edges.erase(kind)
		if edges.is_empty(): _rises.erase(midi)

	var model: Dictionary = pitch.get("causal_model", {})
	var row := float(model.get("source_end_host_seconds", 0.0))
	if model.get("available", false) and int(model.get("rows", 0)) > 0 and _model_row < row and row <= sample + .000001:
		for value: Variant in model.get("present_midis", []):
			var midi := int(value)
			var elapsed := row - float(_last_model.get(midi, 0.0))
			if elapsed > ABSENCE: _model_start[midi] = row
			_observe_pitch(row, midi, _last_model, "model", gate_open and continuous and row - _model_row < .045)
			if elapsed > ABSENCE and elapsed <= .250 and _rises.has(midi): _rises[midi]["model_return"] = row
		_model_row = row
	for voice: Dictionary in pitch.get("notes", []):
		var at := float(voice.get("observed_host_seconds", 0.0))
		if at > sample + .000001 or sample - at >= .035: continue
		if float(voice.get("confidence", 0.0)) >= .55 and absf(float(voice.get("cents", INF))) < 40:
			var midi := int(voice.midi)
			var db := float(voice.get("level_db", -INF))
			var elapsed := at - float(_last_spectral.get(midi, 0.0))
			var previous_db := float(_spectral_levels.get(midi, -INF))
			_observe_pitch(at, midi, _last_spectral, "spectral", continuous and gate_open)
			if elapsed > ABSENCE and elapsed <= .250 and db < previous_db - 6.0 and _rises.has(midi):
				_rises[midi]["fading_return"] = at
			_spectral_levels[midi] = db
	var lead := int(pitch.get("midi", -1))
	if pitch.get("pitch_stable", false) and lead >= 0 and lead <= 127:
		_observe_pitch(sample, lead, _last_lead, "lead", continuous and gate_open)


func _growing_partial(pitch: Dictionary, midi: int, sample: float) -> bool:
	var onset_id := int(pitch.get("onset_id", 0))
	if onset_id <= 0: return false
	for voice: Dictionary in pitch.get("onset_candidates", []):
		if int(voice.midi) != midi or int(voice.get("onset_id", 0)) != onset_id: continue
		var at := float(voice.get("last_observed_host_seconds", 0.0))
		if at <= sample + .000001 and sample - at < .030 and int(voice.get("growth_hops", 0)) >= 2 and int(voice.get("harmonic_support", 0)) >= 2: return true
	return false


func _has_rival(midi: int, model: float, sample: float) -> bool:
	if model <= 0: return false
	for other: Variant in _rises:
		if int(other) == midi: continue
		var edge: Dictionary = _rises[other]
		if edge.has("model") and absf(float(edge.model) - model) < .021 and edge.has("spectral") and sample - float(_last_spectral[other]) < .035:
			return true
	return false


# Defer ambiguous transitions to the normal onset analysis. Ignore old
# ringing strings and partials of the lead when checking concurrent rises.
func contested(pitch: Dictionary, midi: int) -> bool:
	var sample := float(pitch.sample_host_seconds)
	var level := float(_spectral_levels.get(midi, -INF))
	var present := PackedInt32Array(pitch.get("causal_model", {}).get("present_midis", []))
	var active := PackedInt32Array(pitch.get("active_midis", []))
	if not active.has(midi) or not present.has(midi) or not _last_spectral.has(midi): return false
	var frame := float(_last_spectral[midi])
	if sample - frame > .035: return false
	var target_start := float(_rises[midi].get("model", _rises[midi].get("spectral", sample)))
	for rival in present:
		if rival == midi or rival - midi in LEAD_HARMONICS: continue
		if not active.has(rival) or absf(target_start - float(_model_start.get(rival, 0))) > .035: continue
		if absf(float(_last_spectral.get(rival, -INF)) - frame) > .001: continue
		if float(_spectral_levels[rival]) >= level - 6.0: return true
	return false


func candidates() -> Array:
	return _rises.keys()


func origin(pitch: Dictionary, midi: int) -> float:
	var edge: Dictionary = _rises[midi]
	var model := float(edge.get("model", 0.0))
	var spectral := float(edge.get("spectral", 0.0))
	var lead := float(edge.get("lead", 0.0))
	if model <= 0.0 and spectral <= 0.0: return 0.0
	var sample := float(pitch.sample_host_seconds)
	var last_model := float(_last_model.get(midi, 0.0))
	var has_model := sample - last_model < .033
	var has_spectral := sample - float(_last_spectral.get(midi, 0.0)) < .035
	var has_lead := sample - float(_last_lead.get(midi, 0.0)) < .018
	var repeated_model := _rises.size() == 1 and has_model and model > 0.0 and last_model >= model + .018
	if not (has_spectral and (has_model or has_lead or _growing_partial(pitch, midi, sample)) or has_lead and has_model or repeated_model): return 0.0
	# A template can dip below visibility during decay, then reappear quieter.
	if edge.has("fading_return") and model <= 0.0 and lead <= 0.0 and not _growing_partial(pitch, midi, sample): return 0.0
	if edge.has("model_return") and pitch.get("pitch_stable", false) and midi - int(pitch.get("midi", -1)) in LEAD_HARMONICS:
		if sample - float(pitch.get("onset_host_seconds", 0.0)) > .150 and not _growing_partial(pitch, midi, sample):
			var fit: Dictionary = pitch.get("causal_model", {}).get("refinement", {})
			if fit.get("applied", false) and not fit.get("independent_acoustic_midis", []).has(midi): return 0.0
	if not has_lead and _has_rival(midi, model, sample): return 0.0
	# Estimate the edge from the detecting analysis window; all confirmation
	# and decision timestamps remain on their actual, later sample frontiers.
	var onset := model - .006 if model > 0.0 else spectral - .021
	if model <= 0.0 and lead > 0.0: onset = minf(onset, lead - .010)
	# While the earlier note still rings, only a second physical transient can re-arm it.
	if _awards.has(midi):
		var pluck := float(pitch.get("onset_host_seconds", 0.0))
		if int(pitch.get("onset_id", 0)) <= 0 or pluck <= float(_awards[midi].origin) + .006 or absf(pluck - onset) > .045: return 0.0
	return onset


# When the broadband onset still names an older pick, require a current model row
# and a centered component from the PCM spectrum. A lead estimate alone
# can sit on the shoulder of a neighboring fret.
func confirms_wait(pitch: Dictionary, midi: int) -> bool:
	var sample := float(pitch.sample_host_seconds)
	var model: Dictionary = pitch.get("causal_model", {})
	var current := PackedInt32Array(model.get("present_midis", []))
	if not model.get("available", false) or current.size() != 1 or current[0] != midi: return false
	if sample - float(_last_model.get(midi, 0.0)) >= .033: return false
	var previous := PackedInt32Array(pitch.get("onset_notes", []))
	if previous.has(midi): return false
	var level := -INF
	var neighbor := -INF
	for voice: Dictionary in pitch.get("notes", []):
		var candidate := int(voice.midi)
		if absi(candidate - midi) > 1 or float(voice.get("confidence", 0.0)) < .60: continue
		var at := float(voice.get("observed_host_seconds", 0.0))
		if at > sample + .000001 or sample - at >= .035 or absf(float(voice.get("cents", INF))) >= 30.0: continue
		var db := float(voice.get("level_db", -INF))
		if candidate == midi: level = maxf(level, db)
		elif previous.has(candidate) and voice.get("stable", false): neighbor = maxf(neighbor, db)
	return is_finite(level) and level >= neighbor + 3.0


func remember_award(midi: int, session: String, epoch: int, onset: float) -> void:
	if midi >= 0 and session == _session and epoch == _epoch:
		_awards[midi] = {"origin": onset, "last": maxf(_previous, onset)}


func consume(midi: int) -> void:
	_rises.erase(midi)
