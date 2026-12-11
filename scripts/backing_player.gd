class_name GuitarBackingPlayer
extends Node
## Offline sampled stems share one Godot synchronized stream and the chart clock.
## Tempo changes require re-preparation; playback pitch is always unchanged.
signal preparation_changed
signal preview_changed(track_id: String)
signal mix_preview_changed(active: bool)

const SILENT_DB := -INF
const MAX_TRACKS := 32
const Volume = preload("res://scripts/audio_volume.gd")
const TrackLevel = preload("res://scripts/track_level.gd")
# tools/backing_render.c writes 48 kHz stereo PCM16 stems.
const RENDERED_SAMPLE_RATE := 48000

var controller: GuitarFeelLab:
	set(value):
		if controller == value: return
		if is_instance_valid(controller) and controller.changed.is_connected(_sync_transport):
			controller.changed.disconnect(_sync_transport)
			controller.backing_position_seconds = Callable()
		controller = value
		if is_instance_valid(controller):
			controller.changed.connect(_sync_transport)
			controller.backing_position_seconds = _song_playback_position
		_sync_transport()

var error := ""
var target_bpm := 0.0
var _player: AudioStreamPlayer
var _preview_player: AudioStreamPlayer
var preview_track_id := ""
var mix_preview_active := false
var _preview_start_seconds := 0.0
var _preview_pause_seconds := -1.0
var _preview_output_latency := 0.0
var _preview_track_gain := 1.0
var _preview_loop := Vector2(-1.0, -1.0)
var _preview_last_raw_seconds := 0.0
var _preview_loop_wrapped := false
var _synchronized: AudioStreamSynchronized
var _tracks: Array[Dictionary] = []
var _prepared := false
var _last_position := -1.0
var _last_wait_shift_usec := 0
var _was_paused := false
var _mix: Dictionary = {}
var _global_volume := 1.0
var _mix_bus := &""
var _load_thread: Thread
var _load_gate := Mutex.new()
var _load_held := false
var _queued_manifest: Dictionary = {}
var _load_revision := 0
var _running_revision := 0


func _ready() -> void:
	_ensure_player()
	_sync_transport()


func _process(_delta: float) -> void:
	poll_preparation()
	_sync_transport()


func _ensure_player() -> void:
	if is_instance_valid(_player): return
	# Source stems retain their relative levels; the bus protects their actual sum.
	_mix_bus = StringName("Backing_%d" % get_instance_id())
	AudioServer.add_bus()
	var bus := AudioServer.bus_count - 1
	AudioServer.set_bus_name(bus, _mix_bus)
	AudioServer.set_bus_send(bus, &"Master")
	_reset_mix_limiter()
	_player = AudioStreamPlayer.new()
	_player.bus = _mix_bus
	_player.volume_linear = _global_volume
	_player.finished.connect(_on_player_finished)
	add_child(_player)
	_preview_player = AudioStreamPlayer.new()
	_preview_player.bus = _mix_bus
	_preview_player.finished.connect(stop_preview)
	add_child(_preview_player)


func _reset_mix_limiter() -> void:
	var bus := AudioServer.get_bus_index(_mix_bus)
	if AudioServer.get_bus_effect_count(bus) > 0: AudioServer.remove_bus_effect(bus, 0)
	var limiter := AudioEffectHardLimiter.new()
	limiter.ceiling_db = -1.5
	limiter.release = 0.05
	AudioServer.add_bus_effect(bus, limiter, 0)


func playback_bus() -> StringName:
	return _mix_bus


func set_global_volume(level: float) -> void:
	if not is_finite(level): return
	_global_volume = clampf(level, 0.0, 1.0)
	if not is_instance_valid(_player): return
	# The metronome shares the final limiter, so attenuate the backing players.
	_player.volume_linear = _global_volume
	_apply_preview_volume()


func _exit_tree() -> void:
	hold_loading(false)
	if _load_thread != null: _load_thread.wait_to_finish()
	stop()
	var bus := AudioServer.get_bus_index(_mix_bus)
	if bus > 0: AudioServer.remove_bus(bus)


func load_manifest(path: String) -> bool:
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null: return _reject("Prepared backing manifest could not be opened.")
	var value: Variant = JSON.parse_string(file.get_as_text())
	if not value is Dictionary: return _reject("Prepared backing manifest is invalid.")
	return load_prepared(value)


func load_prepared(manifest: Dictionary) -> bool:
	# Synchronous entry remains available for command-line/component callers.
	hold_loading(false)
	stop()
	_prepared = false
	_tracks.clear()
	_synchronized = null
	if is_instance_valid(_player): _player.stream = null
	_load_revision += 1
	_queued_manifest.clear()
	if _load_thread != null:
		_load_thread.wait_to_finish()
		_load_thread = null
	return _install_prepared(_read_audio(manifest))


func request_prepared(manifest: Dictionary) -> void:
	stop()
	_prepared = false
	error = ""
	_tracks.clear()
	_synchronized = null
	if is_instance_valid(_player): _player.stream = null
	_load_revision += 1
	_queued_manifest = manifest.duplicate(true)
	if _queued_manifest.is_empty():
		_reject("Backing audio preparation failed.")
		return
	_start_audio_load()
	preparation_changed.emit()


func is_loading() -> bool:
	return _load_thread != null or not _queued_manifest.is_empty()


func hold_loading(hold: bool) -> void:
	if _load_held == hold: return
	_load_held = hold
	if hold: _load_gate.lock()
	else: _load_gate.unlock()


func _start_audio_load() -> void:
	if _load_thread != null or _queued_manifest.is_empty(): return
	var manifest := _queued_manifest
	_queued_manifest = {}
	_running_revision = _load_revision
	_load_thread = Thread.new()
	if _load_thread.start(_read_audio.bind(manifest, _load_gate)) != OK:
		_load_thread = null
		_reject("Prepared backing audio could not be loaded.")


func poll_preparation() -> void:
	if _load_thread != null and not _load_thread.is_alive():
		var result: Dictionary = _load_thread.wait_to_finish()
		_load_thread = null
		if _running_revision == _load_revision: _install_prepared(result)
	_start_audio_load()


static func _read_audio(manifest: Dictionary, load_gate: Mutex = null) -> Dictionary:
	if not bool(manifest.get("ok", false)):
		return {"ok": false, "error": str(manifest.get("error", "Backing audio preparation failed."))}
	var entries: Variant = manifest.get("tracks", [])
	var bpm := float(manifest.get("target_bpm", 0))
	if not entries is Array or entries.is_empty() or entries.size() > MAX_TRACKS or not is_finite(bpm) or bpm <= 0:
		return {"ok": false, "error": "Prepared backing must have 1–32 tracks and a valid tempo."}
	var streams: Array[AudioStreamWAV] = []
	var identifiers: Dictionary = {}
	var loaded_paths: Dictionary = {}
	for entry: Variant in entries:
		if not entry is Dictionary: return {"ok": false, "error": "Prepared backing track is invalid."}
		var id := str(entry.get("id", ""))
		var path := str(entry.get("audio_path", ""))
		if id.is_empty() or identifiers.has(id) or not FileAccess.file_exists(path):
			return {"ok": false, "error": "Prepared backing track is missing or duplicated."}
		identifiers[id] = true
		if not loaded_paths.has(path):
			# The main thread can protect a playing menu cue between stems.
			# Never hold this gate while reading a file or entering the mixer.
			if load_gate != null:
				load_gate.lock()
				load_gate.unlock()
			var stream := _load_stem(path)
			if stream == null or stream.get_length() <= 0:
				return {"ok": false, "error": "Prepared backing audio could not be loaded."}
			stream.loop_mode = AudioStreamWAV.LOOP_DISABLED
			loaded_paths[path] = stream
		streams.append(loaded_paths[path])
	return {"ok": true, "manifest": manifest, "streams": streams}


static func _load_stem(path: String) -> AudioStreamWAV:
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null: return null
	var header := file.get_buffer(44)
	# Our renderer uses this fixed header and a single data chunk. Godot
	# handles other WAV formats, additional chunks, and malformed headers.
	if header.size() != 44 or header.slice(0, 4).get_string_from_ascii() != "RIFF" \
			or header.slice(8, 16).get_string_from_ascii() != "WAVEfmt " or header.decode_u32(16) != 16 \
			or header.decode_u16(20) != 1 or header.decode_u16(22) != 2 \
			or header.decode_u32(24) != RENDERED_SAMPLE_RATE or header.decode_u32(28) != RENDERED_SAMPLE_RATE * 4 \
			or header.decode_u16(32) != 4 or header.decode_u16(34) != 16 \
			or header.slice(36, 40).get_string_from_ascii() != "data":
		return AudioStreamWAV.load_from_file(path, {"compress/mode": 0})
	var length := header.decode_u32(40)
	if length == 0 or length % 4 != 0 or length + 44 != file.get_length() or header.decode_u32(4) != length + 36:
		return AudioStreamWAV.load_from_file(path, {"compress/mode": 0})
	var samples := file.get_buffer(length)
	if samples.size() != length: return null
	var stream := AudioStreamWAV.new()
	stream.format = AudioStreamWAV.FORMAT_16_BITS
	stream.stereo = true
	stream.mix_rate = RENDERED_SAMPLE_RATE
	stream.data = samples
	return stream


static func mix_for_tracks(tracks: Array, settings: Dictionary = {}, practice_track_id := "") -> Dictionary:
	var mix := {}
	var has_solo := tracks.any(func(track: Dictionary) -> bool: return bool(track.get("solo", false)))
	for track: Dictionary in tracks:
		var id := str(track["id"])
		var muted := bool(track.get("muted", track.get("mute", false)))
		var state := {"enabled": id != practice_track_id and not muted and (not has_solo or bool(track.get("solo", false))),
			"volume": Volume.default_backing_gain(track)}
		# A volume-only edit must not turn the inferred practice mute into a
		# permanent user choice. Saved fields override only their own defaults.
		if settings.get(id) is Dictionary: state.merge(settings[id].duplicate(), true)
		mix[id] = state
	return mix


## Entering a song or choosing a practice track reapplies automatic mutes.
## Ordinary mixer edits continue through mix_for_tracks without this gesture.
static func selection_mix_for_tracks(tracks: Array, settings: Dictionary = {}, practice_track_id := "") -> Dictionary:
	var levels := {}
	for track: Dictionary in tracks: levels[str(track["id"])] = TrackLevel.from_track(track)
	var has_selection := levels.has(practice_track_id)
	var level: String = levels.get(practice_track_id, "")
	var group := tracks
	if has_selection:
		group = tracks.filter(func(track: Dictionary) -> bool: return levels[str(track["id"])] == level)
	var mix := mix_for_tracks(tracks, settings, practice_track_id)
	# Source solos outside the current group must not silence its legal stems.
	if group.size() != tracks.size() and level.is_empty():
		mix.merge(mix_for_tracks(group, settings, practice_track_id), true)
	var has_audio := group.any(func(track: Dictionary) -> bool: return track.get("kind", "") == "audio_file")
	for track: Dictionary in tracks:
		var id := str(track["id"])
		if id == practice_track_id or (has_selection and levels[id] != level):
			mix[id]["enabled"] = false
		elif has_audio:
			mix[id]["enabled"] = track.get("kind", "") == "audio_file"
		elif not level.is_empty():
			mix[id]["enabled"] = true
	return mix


func _install_prepared(result: Dictionary) -> bool:
	stop()
	_prepared = false
	_tracks.clear()
	_synchronized = null
	if not bool(result.get("ok", false)): return _reject(str(result.get("error", "Backing audio preparation failed.")))
	var manifest: Dictionary = result["manifest"]
	var entries: Array = manifest["tracks"]
	var streams: Array = result["streams"]
	_ensure_player()
	# The previous mix's limiter envelope must not lower a newly loaded song.
	_reset_mix_limiter()
	_synchronized = AudioStreamSynchronized.new()
	_synchronized.stream_count = entries.size()
	var defaults := mix_for_tracks(entries)
	for index in range(entries.size()):
		var entry: Dictionary = entries[index].duplicate(true)
		entry["pcm_peak"] = Volume.prepared_peak(entry)
		var id := str(entry["id"])
		if not _mix.has(id):
			var state: Dictionary = defaults[id]
			_mix[id] = state
		_tracks.append(entry)
		_synchronized.set_sync_stream(index, streams[index])
		_apply_mix(index)
	_player.stream = _synchronized
	_player.pitch_scale = 1.0
	target_bpm = float(manifest["target_bpm"])
	error = ""
	_prepared = true
	preparation_changed.emit()
	_sync_transport()
	return true

func clear() -> void:
	_load_revision += 1
	_queued_manifest.clear()
	stop()
	_prepared = false
	target_bpm = 0
	_tracks.clear()
	_mix.clear()
	_synchronized = null
	if is_instance_valid(_player): _player.stream = null
	error = ""
	preparation_changed.emit()


func stop() -> void:
	stop_preview()
	_stop_transport()


func _stop_transport() -> void:
	if is_instance_valid(_player):
		_player.stop()
		_player.stream_paused = false
	_last_position = -1.0
	_last_wait_shift_usec = 0
	_was_paused = false


func start_preview(id: String, from_seconds := -1.0, volume := 1.0) -> bool:
	# The audition has its own player and never starts or seeks the controller.
	# A paused performance stays paused even after the audition finishes.
	stop_preview()
	if not _prepared or not is_finite(from_seconds) or not is_finite(volume): return false
	if is_instance_valid(controller) and controller.follow_active and not controller.paused and controller.phase != "complete": return false
	var index := _track_index(id)
	if index < 0: return false
	var stream := _synchronized.get_sync_stream(index)
	var position := maxf(0.0, float(_tracks[index].get("first_audible_seconds", 0.0))) if from_seconds < 0 else from_seconds
	if position >= stream.get_length(): return false
	_stop_transport()
	_preview_player.stream = stream
	_preview_player.pitch_scale = 1.0
	_preview_track_gain = Volume.clamp_gain(_tracks[index], volume)
	_apply_preview_volume()
	_preview_start_seconds = position
	_preview_output_latency = AudioServer.get_output_latency()
	_preview_player.play(position)
	preview_track_id = id
	preview_changed.emit(id)
	return true


func start_mix_preview(from_seconds := -1.0, start_paused := false, loop := Vector2(-1.0, -1.0)) -> bool:
	# Preview the current enabled mix through the transport player, without
	# touching the chart clock. Disabled or zero-volume stems stay silent.
	stop_preview()
	if not _prepared or not is_finite(from_seconds): return false
	if is_instance_valid(controller) and controller.follow_active and not controller.paused and controller.phase != "complete": return false
	if _synchronized == null or _tracks.is_empty(): return false
	var position := _mix_preview_start() if from_seconds < 0 else maxf(0.0, from_seconds)
	if loop.x >= 0.0:
		if not _enable_preview_loop(loop): return false
		if position < loop.x or position >= loop.y: position = loop.x
	if position >= _synchronized.get_length(): return false
	_stop_transport()
	_player.stream = _synchronized
	_player.pitch_scale = 1.0
	_player.stream_paused = false
	_preview_start_seconds = position
	_preview_last_raw_seconds = position
	_preview_output_latency = AudioServer.get_output_latency()
	_player.play(position)
	if start_paused:
		_preview_pause_seconds = position
		_player.stream_paused = true
	mix_preview_active = true
	mix_preview_changed.emit(true)
	return true


func preview_position_seconds() -> float:
	if not mix_preview_active and preview_track_id.is_empty(): return -1.0
	if is_mix_preview_paused(): return _preview_pause_seconds
	var player := _player if mix_preview_active else _preview_player
	# Use the audible stream clock, including the device's output buffering.
	var raw := player.get_playback_position()
	var seconds := raw + AudioServer.get_time_since_last_mix() - _preview_output_latency
	if mix_preview_active and _preview_loop.x >= 0.0:
		var span := _preview_loop.y - _preview_loop.x
		if raw >= _preview_loop.x - 0.0001:
			if _preview_last_raw_seconds - raw > span * 0.5: _preview_loop_wrapped = true
			_preview_last_raw_seconds = raw
		if _preview_loop_wrapped or seconds >= _preview_loop.y:
			return _preview_loop.x + fposmod(seconds - _preview_loop.x, span)
	return maxf(_preview_start_seconds, seconds)


func _enable_preview_loop(loop: Vector2) -> bool:
	if not loop.is_finite() or loop.y <= loop.x: return false
	for index in _tracks.size():
		var stream := _synchronized.get_sync_stream(index) as AudioStreamWAV
		if stream == null or loop.y > stream.get_length(): return false
	for index in _tracks.size():
		var stream := _synchronized.get_sync_stream(index) as AudioStreamWAV
		stream.loop_begin = roundi(loop.x * stream.mix_rate)
		stream.loop_end = roundi(loop.y * stream.mix_rate)
		stream.loop_mode = AudioStreamWAV.LOOP_FORWARD
	_preview_loop = loop
	return true


func _disable_preview_loop() -> void:
	if _preview_loop.x < 0.0: return
	for index in _tracks.size():
		var stream := _synchronized.get_sync_stream(index) as AudioStreamWAV
		stream.loop_mode = AudioStreamWAV.LOOP_DISABLED
	_preview_loop = Vector2(-1.0, -1.0)
	_preview_loop_wrapped = false


func is_mix_preview_paused() -> bool:
	return mix_preview_active and _preview_pause_seconds >= 0.0


func set_mix_preview_paused(paused: bool) -> void:
	if not mix_preview_active or is_mix_preview_paused() == paused: return
	_preview_pause_seconds = preview_position_seconds() if paused else -1.0
	_player.stream_paused = paused


func _mix_preview_start() -> float:
	var position := -1.0
	for track: Dictionary in _tracks:
		var id := str(track.get("id", ""))
		var state: Dictionary = _mix.get(id, {})
		if not bool(state.get("enabled", false)) or float(state.get("volume", 1.0)) <= 0: continue
		var first := maxf(0.0, float(track.get("first_audible_seconds", 0.0)))
		if position < 0 or first < position: position = first
	return maxf(0.0, position)


func stop_preview() -> void:
	_preview_pause_seconds = -1.0
	if is_instance_valid(_preview_player):
		_preview_player.stop()
		_preview_player.stream = null
	if mix_preview_active:
		mix_preview_active = false
		if is_instance_valid(_player):
			_player.stop()
			_player.stream_paused = false
		_disable_preview_loop()
		mix_preview_changed.emit(false)
	else:
		_disable_preview_loop()
	if preview_track_id.is_empty(): return
	preview_track_id = ""
	preview_changed.emit("")


func _on_player_finished() -> void:
	if not mix_preview_active: return
	mix_preview_active = false
	_disable_preview_loop()
	mix_preview_changed.emit(false)


func is_prepared_for(bpm: float) -> bool:
	return _prepared and is_equal_approx(target_bpm, bpm)


func set_mix(settings: Dictionary) -> void:
	# Apply before asynchronous installation as well as to loaded stems. A
	# muted exercise can start while its optional accompaniment is still loading.
	_mix.merge(settings.duplicate(true), true)
	for index in range(_tracks.size()): _apply_mix(index)
	_refresh_preview_volume()


func set_track_enabled(id: String, enabled: bool) -> void:
	var index := _track_index(id)
	if index < 0: return
	_mix[id]["enabled"] = enabled
	_apply_mix(index)


func set_track_volume(id: String, volume: float) -> void:
	var index := _track_index(id)
	if index < 0 or not is_finite(volume): return
	_mix[id]["volume"] = Volume.clamp_gain(_tracks[index], volume)
	_apply_mix(index)
	_refresh_preview_volume()


func _refresh_preview_volume() -> void:
	if preview_track_id.is_empty(): return
	var state: Dictionary = _mix[preview_track_id]
	var volume := float(state.get("volume", 1.0))
	if volume <= 0: volume = float(state.get("last_nonzero_volume", 1.0))
	_preview_track_gain = Volume.clamp_gain(_tracks[_track_index(preview_track_id)], volume)
	_apply_preview_volume()


func _apply_preview_volume() -> void:
	_preview_player.volume_linear = _preview_track_gain * _global_volume


func track_snapshot() -> Array[Dictionary]:
	var snapshot: Array[Dictionary] = []
	for track in _tracks:
		var entry := track.duplicate(true)
		entry.merge(_mix[str(entry["id"])], true)
		snapshot.append(entry)
	return snapshot


func _track_index(id: String) -> int:
	for index in range(_tracks.size()):
		if str(_tracks[index]["id"]) == id: return index
	return -1


func _apply_mix(index: int) -> void:
	var settings: Dictionary = _mix[str(_tracks[index]["id"])]
	# Saved volume is still an extra PCM gain. Old 0..1 values retain their
	# audible meaning; only the available positive headroom is new.
	var volume := Volume.clamp_gain(_tracks[index], float(settings.get("volume", 1.0))) if bool(settings["enabled"]) else 0.0
	_synchronized.set_sync_stream_volume(index, linear_to_db(volume) if volume > 0 else SILENT_DB)


func _reject(message: String) -> bool:
	_load_revision += 1
	_queued_manifest.clear()
	stop()
	_prepared = false
	error = message
	preparation_changed.emit()
	return false


func _song_playback_position() -> float:
	if not is_instance_valid(_player) or (not _player.playing and not _player.stream_paused) or mix_preview_active or not preview_track_id.is_empty(): return -1.0
	return _player.get_playback_position()


func _sync_transport() -> void:
	if not is_instance_valid(_player): return
	if mix_preview_active: return
	if not preview_track_id.is_empty():
		if is_instance_valid(controller) and controller.follow_active and not controller.paused and controller.phase != "complete":
			stop_preview()
		else:
			_stop_transport()
			return
	if not is_instance_valid(controller) or not controller.follow_active or controller.awaiting_start_backing or not is_prepared_for(controller.bpm):
		_stop_transport()
		return
	if controller.phase == "complete":
		# Let an already playing recording finish its natural reverb/outro.
		# Leaving the page still stops it; a stopped result never restarts it.
		var recorded := _tracks.any(func(track: Dictionary) -> bool:
			return track.get("kind", "") == "audio_file" and bool(_mix[str(track["id"])]["enabled"]))
		if not recorded or not _player.playing:
			_stop_transport()
			return
	var position := float(controller._now() - controller.chart_start_usec) / 1000000.0
	if controller._now() < controller.count_in_until or position < 0 or position >= _synchronized.get_length():
		_stop_transport()
		return
	if controller.paused or (controller.waiting_for_input and not controller.wait_delivery_open()):
		_player.stream_paused = true
		_was_paused = true
		_last_position = position
		return
	if not _player.playing:
		_player.stream_paused = false
		_player.play(position)
	elif _was_paused or controller._wait_shift_usec != _last_wait_shift_usec or (_last_position >= 0 and (position < _last_position or position - _last_position > 0.25)):
		# Resume/retime/explicit clock jumps seek once. Ordinary frames never
		# repeatedly restart notes or change the sampled instrument's pitch.
		_player.stream_paused = false
		_player.seek(position)
	_was_paused = false
	_last_position = position
	_last_wait_shift_usec = controller._wait_shift_usec
