extends RefCounted
## Live states include inferred mutes and prepared gains. Only explicitly
## edited fields go into overrides, which survive a track or song change.

const Volume = preload("res://scripts/audio_volume.gd")
const TrackLevel = preload("res://scripts/track_level.gd")
const PracticeBars = preload("res://scripts/practice_bars.gd")
const MIN_SOLO_ONSETS := 8
const MIN_SOLO_OVERLAP := 0.95

var effective: Dictionary = {}
var overrides: Dictionary
var reference_ids := PackedStringArray()
var performing_id := ""
var _enabled_by_player := false
var _paused_mute_id := ""
var _muted_double := ""


func _init(saved: Dictionary = {}) -> void:
	overrides = saved


func _reset_take() -> void:
	performing_id = ""
	_enabled_by_player = false
	_paused_mute_id = ""
	_muted_double = ""


func clear_tracks() -> void:
	_reset_take()
	effective.clear()
	reference_ids.clear()


func select_track(tracks: Array, practice_track_id: String) -> void:
	_reset_take()
	effective = selection_mix_for_tracks(tracks, overrides, practice_track_id)
	# Saved mutes and fader edits must never change the reference mix.
	var reference := selection_mix_for_tracks(tracks, {}, practice_track_id)
	reference_ids.clear()
	for id: String in reference:
		if reference[id].enabled: reference_ids.append(id)


func switch_in_pause(tracks: Array, previous: Dictionary, selected: Dictionary) -> void:
	var old_id := str(previous.get("id", ""))
	var id := str(selected.get("id", ""))
	# While browsing several choices, compare against the part that actually
	# played, not the last selection in the popup.
	var muted_source := _paused_mute_id
	if old_id == performing_id and effective.has(old_id):
		muted_source = "" if effective[old_id].enabled else old_id
	select_track(tracks, id)
	begin_take(id)
	_paused_mute_id = muted_source
	# A separate Solo may be an excerpt of the full lead. Rebuilding the
	# selection from saved switches must not bring the same part back in.
	if muted_source == old_id and effective.has(old_id) and effective[old_id].enabled and _shares_solo(previous, selected):
		_muted_double = old_id
		effective[old_id].enabled = false


static func _shares_solo(previous: Dictionary, selected: Dictionary) -> bool:
	var old_notes: Array = previous.get("notes", [])
	var new_notes: Array = selected.get("notes", [])
	var entering_solo := new_notes.size() <= old_notes.size()
	var excerpt := new_notes if entering_solo else old_notes
	if excerpt.size() < MIN_SOLO_ONSETS: return false
	if not PracticeBars.is_solo_track(selected if entering_solo else previous): return false
	# Absolute playback beats include repeats. Count each onset and pitch
	# once, allowing a few fingering or ornament differences in the excerpt.
	var remaining := {}
	for note: Dictionary in excerpt:
		remaining[Vector2i(roundi(note.beat * 960), note.midi)] = true
	var total := remaining.size()
	if total < MIN_SOLO_ONSETS: return false
	var full := old_notes if entering_solo else new_notes
	for note: Dictionary in full:
		remaining.erase(Vector2i(roundi(note.beat * 960), note.midi))
	return total - remaining.size() >= total * MIN_SOLO_OVERLAP


func manually_enabled(id: String) -> bool:
	return performing_id == id and _enabled_by_player


func begin_take(id: String, keep_pause_choice := false) -> void:
	_paused_mute_id = ""
	_enabled_by_player = keep_pause_choice and manually_enabled(id)
	performing_id = id if effective.has(id) else ""
	if not performing_id.is_empty(): effective[id].enabled = _enabled_by_player


func finish_take() -> Array[String]:
	var restored: Array[String] = []
	for id: String in [performing_id, _muted_double]:
		if id.is_empty(): continue
		effective[id].enabled = true
		restored.append(id)
	_reset_take()
	return restored


func apply_prepared_gains(tracks: Array) -> void:
	# Once measured, silent sources have no editable gain.
	for track: Dictionary in tracks:
		var id := str(track["id"])
		if effective.has(id) and not overrides.get(id, {}).has("volume"):
			effective[id]["volume"] = Volume.default_backing_gain(track)


func edit(changes: Dictionary) -> Dictionary:
	var edited := {}
	for id: String in changes:
		if not effective.has(id) or not changes[id] is Dictionary: continue
		var fields := {}
		for key: String in changes[id]:
			if key == "enabled": fields[key] = bool(changes[id][key])
			elif key in ["volume", "last_nonzero_volume"]:
				var value := float(changes[id][key])
				if is_finite(value) and (key == "volume" or value > 0): fields[key] = maxf(value, 0.0)
		if fields.is_empty(): continue
		if fields.has("enabled"):
			if id == performing_id: _enabled_by_player = fields.enabled
			if id == _paused_mute_id and fields.enabled: _paused_mute_id = ""
			if id == _muted_double: _muted_double = ""
		if fields.has("volume") and float(fields.volume) > 0: fields["last_nonzero_volume"] = fields.volume
		effective[id].merge(fields, true)
		if changes[id].get("use_default_volume", false):
			# Forget the old gain now. apply_prepared_gains resolves the default
			# when the peak arrives, even if the song is reopened in between.
			if overrides.has(id):
				overrides[id].erase("volume")
				overrides[id].erase("last_nonzero_volume")
				if overrides[id].is_empty(): overrides.erase(id)
		else:
			if not overrides.has(id): overrides[id] = {}
			overrides[id].merge(fields, true)
		edited[id] = fields
	return edited


static func mix_for_tracks(tracks: Array, settings: Dictionary = {}) -> Dictionary:
	var mix := {}
	var has_solo := tracks.any(func(track: Dictionary) -> bool: return bool(track.get("solo", false)))
	for track: Dictionary in tracks:
		var id := str(track["id"])
		var muted := bool(track.get("muted", track.get("mute", false)))
		var state := {"enabled": not muted and (not has_solo or bool(track.get("solo", false))),
			"volume": Volume.default_backing_gain(track)}
		# A saved volume alone must not override the source mute or solo.
		if settings.get(id) is Dictionary: state.merge(settings[id].duplicate(), true)
		mix[id] = state
	return mix


## Apply grouping only on selection. The mixer can then override any switch.
static func selection_mix_for_tracks(tracks: Array, settings: Dictionary = {}, practice_track_id := "") -> Dictionary:
	var levels := {}
	for track: Dictionary in tracks: levels[str(track["id"])] = TrackLevel.from_track(track)
	var has_selection := levels.has(practice_track_id)
	var level: String = levels.get(practice_track_id, "")
	var group := tracks
	if has_selection:
		group = tracks.filter(func(track: Dictionary) -> bool: return levels[str(track["id"])] == level)
	var mix := mix_for_tracks(tracks, settings)
	# Source solos outside the current group must not silence its legal stems.
	if group.size() != tracks.size() and level.is_empty():
		mix.merge(mix_for_tracks(group, settings), true)
	var has_audio := group.any(func(track: Dictionary) -> bool: return track.get("kind", "") == "audio_file")
	for track: Dictionary in tracks:
		var id := str(track["id"])
		if has_selection and levels[id] != level:
			mix[id]["enabled"] = false
		elif has_audio:
			# The recording replaces the other backing parts, not the selected part.
			mix[id]["enabled"] = id == practice_track_id or track.get("kind", "") == "audio_file"
		elif not level.is_empty():
			mix[id]["enabled"] = true
	return mix
