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
const SongMix = preload("res://scripts/song_mix.gd")
const Loudness = preload("res://scripts/backing_loudness.gd")
const Meter = preload("res://scripts/backing_meter.gd")
# tools/backing_render.c writes 48 kHz stereo PCM16 stems.
const RENDERED_SAMPLE_RATE := 48000
const PCM_EXTENSION := "res://build/pcm_stream/pcm.gdextension"
const PCM_CLASS := &"GuguPcmStream"
const STREAM_AFTER_BYTES := 4 * RENDERED_SAMPLE_RATE * 4
const PLAYERS := &"gugu_backing_players"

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
var _render_key := ""
var _loudness := Loudness.new()
var _correction_db := 0.0
var _meter := Meter.new()
var _meter_sink := Callable()
var _meter_due := 0
var _mix_bus := &""
var _load_thread: Thread
var _load_gate := Mutex.new()
var _load_held := false
var _queued_manifest: Dictionary = {}
# One nonblocking stop signal per reader. Replacing the song never waits for
# the remaining stems, and only a reader still owned here can install audio.
var _cancel_read: Semaphore
var _mapped_stems: Array[AudioStream] = []
var _prefetched_from := -1.0
var _playbacks: Array[WeakRef] = []
var _closing := false


func _ready() -> void:
	add_to_group(PLAYERS)
	_ensure_player()
	_sync_transport()


func _process(delta: float) -> void:
	poll_preparation()
	_loudness.poll()
	if _correction_db != _loudness.gain_db:
		# Ease in a late measurement once, without following changes in the music.
		if _player.playing or _preview_player.playing:
			_correction_db = move_toward(_correction_db, _loudness.gain_db, 8.0 * minf(delta, 0.05))
		else:
			_correction_db = _loudness.gain_db
		_apply_output_gain()
	_sync_transport()
	if not _mapped_stems.is_empty() and (mix_preview_active or not preview_track_id.is_empty()):
		# Read the raw transport here. Only the UI updates the audible loop cursor.
		var source := _player if mix_preview_active else _preview_player
		_prefetch(source.get_playback_position())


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
	_apply_output_gain()


func set_loudness_reference(cache_root: String, reference: PackedStringArray) -> void:
	_loudness.select_mix(cache_root, _render_key, _tracks, reference)
	if _correction_db != _loudness.gain_db and not _player.playing and not _preview_player.playing:
		_correction_db = _loudness.gain_db
		_apply_output_gain()


func _apply_output_gain() -> void:
	if not is_instance_valid(_player): return
	# Never apply this trim to the bus. The metronome shares its limiter.
	_player.volume_linear = _global_volume * db_to_linear(_correction_db)
	_apply_preview_volume()


func _exit_tree() -> void:
	_loudness.shutdown()
	_meter.shutdown()
	_cancel_audio_load()
	hold_loading(false)
	if _load_thread != null: _load_thread.wait_to_finish()
	stop()
	var bus := AudioServer.get_bus_index(_mix_bus)
	if bus > 0: AudioServer.remove_bus(bus)


# stop() schedules a final mix. Keep the engine running until AudioServer's
# next update drops its references, before the extension classes unload.
# No delay on track changes, and no dependency on a fixed audio block size.
func _watch_playback(player: AudioStreamPlayer) -> void:
	_playbacks = _playbacks.filter(func(ref: WeakRef) -> bool: return ref.get_ref() != null)
	if player.has_stream_playback():
		_playbacks.append(weakref(player.get_stream_playback()))


func needs_playback_drain() -> bool:
	if not is_inside_tree(): return false
	for owner_player: GuitarBackingPlayer in get_tree().get_nodes_in_group(PLAYERS):
		for ref in owner_player._playbacks:
			if ref.get_ref() != null: return true
	return false


func finish_playback() -> void:
	if not is_inside_tree(): return
	var tree := get_tree()
	for owner_player: GuitarBackingPlayer in tree.get_nodes_in_group(PLAYERS):
		owner_player._closing = true
		owner_player.stop()
	# A suspended audio driver must never prevent the application from exiting.
	var deadline := Time.get_ticks_msec() + 500
	while needs_playback_drain() and Time.get_ticks_msec() < deadline:
		await tree.process_frame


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
	_mapped_stems.clear()
	_synchronized = null
	if is_instance_valid(_player): _player.stream = null
	_cancel_audio_load()
	_queued_manifest.clear()
	if _load_thread != null:
		_load_thread.wait_to_finish()
		_load_thread = null
	_enable_streaming()
	return _install_prepared(_read_audio(manifest))


func request_prepared(manifest: Dictionary) -> void:
	stop()
	_prepared = false
	error = ""
	_tracks.clear()
	_mapped_stems.clear()
	_synchronized = null
	if is_instance_valid(_player): _player.stream = null
	_cancel_audio_load()
	_queued_manifest = manifest.duplicate(true)
	if _queued_manifest.is_empty():
		_reject("Backing audio preparation failed.")
		return
	_enable_streaming()
	_start_audio_load()
	preparation_changed.emit()


# Register classes on the main thread before the reader constructs streams.
# The local build directory is ignored by Godot. Source-only checkouts and
# platforms without this optional extension use the original PCM path.
static func _enable_streaming() -> void:
	if ClassDB.class_exists(PCM_CLASS): return
	for path: String in [PCM_EXTENSION, "res://runtime/pcm.gdextension"]:
		var config := ConfigFile.new()
		if not FileAccess.file_exists(path) or config.load(path) != OK: continue
		var filename := str(config.get_value("libraries", OS.get_name().to_lower(), ""))
		if filename.is_empty() or not FileAccess.file_exists(path.get_base_dir().path_join(filename)): continue
		GDExtensionManager.load_extension(path)
		if ClassDB.class_exists(PCM_CLASS): return


func is_loading() -> bool:
	return _load_thread != null or not _queued_manifest.is_empty()


func hold_loading(hold: bool) -> void:
	if _load_held == hold: return
	_load_held = hold
	if hold: _load_gate.lock()
	else: _load_gate.unlock()


func _cancel_audio_load() -> void:
	if _cancel_read == null: return
	_cancel_read.post()
	_cancel_read = null


func _start_audio_load() -> void:
	if _load_thread != null or _queued_manifest.is_empty(): return
	var manifest := _queued_manifest
	_queued_manifest = {}
	_cancel_read = Semaphore.new()
	_load_thread = Thread.new()
	if _load_thread.start(_read_audio.bind(manifest, _load_gate, _cancel_read)) != OK:
		_load_thread = null
		_reject("Prepared backing audio could not be loaded.")


func poll_preparation() -> void:
	if _load_thread != null and not _load_thread.is_alive():
		var result: Dictionary = _load_thread.wait_to_finish()
		_load_thread = null
		if _cancel_read != null:
			_cancel_read = null
			_install_prepared(result)
	_start_audio_load()


static func _read_audio(manifest: Dictionary, load_gate: Mutex = null, cancel: Semaphore = null) -> Dictionary:
	if not bool(manifest.get("ok", false)):
		return {"ok": false, "error": str(manifest.get("error", "Backing audio preparation failed."))}
	var entries: Variant = manifest.get("tracks", [])
	var bpm := float(manifest.get("target_bpm", 0))
	if not entries is Array or entries.is_empty() or entries.size() > MAX_TRACKS or not is_finite(bpm) or bpm <= 0:
		return {"ok": false, "error": "Prepared backing must have 1–32 tracks and a valid tempo."}
	var streams: Array[AudioStream] = []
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
			if cancel != null and cancel.try_wait(): return {}
			var stream := _load_stem(path)
			if stream == null or stream.get_length() <= 0:
				return {"ok": false, "error": "Prepared backing audio could not be loaded."}
			if stream is AudioStreamWAV: stream.loop_mode = AudioStreamWAV.LOOP_DISABLED
			loaded_paths[path] = stream
		streams.append(loaded_paths[path])
	return {"ok": true, "manifest": manifest, "streams": streams}


static func _load_stem(path: String) -> AudioStream:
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
	if length > STREAM_AFTER_BYTES and ClassDB.class_exists(PCM_CLASS):
		var mapped := ClassDB.instantiate(PCM_CLASS) as AudioStream
		mapped.set(&"pcm_path", ProjectSettings.globalize_path(path))
		if roundi(mapped.get_length() * RENDERED_SAMPLE_RATE) * 4 == length:
			return mapped
	var samples := file.get_buffer(length)
	if samples.size() != length: return null
	var stream := AudioStreamWAV.new()
	stream.format = AudioStreamWAV.FORMAT_16_BITS
	stream.stereo = true
	stream.mix_rate = RENDERED_SAMPLE_RATE
	stream.data = samples
	return stream


# Public entry points for callers preparing a standalone player.
static func mix_for_tracks(tracks: Array, settings: Dictionary = {}, _practice_track_id := "") -> Dictionary:
	# Retain the three-argument API. Only selection_mix_for_tracks groups stems.
	return SongMix.mix_for_tracks(tracks, settings)


static func selection_mix_for_tracks(tracks: Array, settings: Dictionary = {}, practice_track_id := "") -> Dictionary:
	return SongMix.selection_mix_for_tracks(tracks, settings, practice_track_id)


func _install_prepared(result: Dictionary) -> bool:
	stop()
	_reset_measurement()
	_prepared = false
	_tracks.clear()
	_mapped_stems.clear()
	_prefetched_from = -1.0
	_synchronized = null
	if not bool(result.get("ok", false)): return _reject(str(result.get("error", "Backing audio preparation failed.")))
	var manifest: Dictionary = result["manifest"]
	_render_key = str(manifest.get("cache_key", ""))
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
		if streams[index].is_class(PCM_CLASS) and not _mapped_stems.has(streams[index]):
			_mapped_stems.append(streams[index])
		_apply_mix(index)
	_player.stream = _synchronized
	_player.pitch_scale = 1.0
	target_bpm = float(manifest["target_bpm"])
	error = ""
	_prepared = true
	preparation_changed.emit()
	_sync_transport()
	return true


func _reset_measurement() -> void:
	_render_key = ""
	_loudness.clear()
	_correction_db = 0.0
	_apply_output_gain()


func clear() -> void:
	_cancel_audio_load()
	_queued_manifest.clear()
	stop()
	_reset_measurement()
	_prepared = false
	target_bpm = 0
	_tracks.clear()
	_mapped_stems.clear()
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
	if _closing or not _prepared or not is_finite(from_seconds) or not is_finite(volume): return false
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
	_prefetch(position)
	_preview_player.play(position)
	_watch_playback(_preview_player)
	preview_track_id = id
	preview_changed.emit(id)
	return true


func start_mix_preview(from_seconds := -1.0, start_paused := false, loop := Vector2(-1.0, -1.0)) -> bool:
	# Preview the current enabled mix through the transport player, without
	# touching the chart clock. Disabled or zero-volume stems stay silent.
	stop_preview()
	if _closing or not _prepared or not is_finite(from_seconds): return false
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
	_prefetch(position)
	_player.play(position)
	_watch_playback(_player)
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
		var stream := _synchronized.get_sync_stream(index)
		if stream == null or loop.y > stream.get_length(): return false
	for index in _tracks.size():
		var stream := _synchronized.get_sync_stream(index)
		if stream is AudioStreamWAV:
			stream.loop_begin = roundi(loop.x * stream.mix_rate)
			stream.loop_end = roundi(loop.y * stream.mix_rate)
			stream.loop_mode = AudioStreamWAV.LOOP_FORWARD
		else:
			stream.set(&"loop_begin", roundi(loop.x * RENDERED_SAMPLE_RATE))
			stream.set(&"loop_end", roundi(loop.y * RENDERED_SAMPLE_RATE))
	_preview_loop = loop
	return true


func _disable_preview_loop() -> void:
	if _preview_loop.x < 0.0: return
	for index in _tracks.size():
		var stream := _synchronized.get_sync_stream(index)
		if stream is AudioStreamWAV:
			stream.loop_mode = AudioStreamWAV.LOOP_DISABLED
		else:
			stream.set(&"loop_end", 0)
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
	_clear_meter()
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
	_clear_meter()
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
	_preview_player.volume_linear = _preview_track_gain * _global_volume * db_to_linear(_correction_db)


func _clear_meter() -> void:
	if _meter_sink.is_null(): return
	_meter.clear()
	if _meter_sink.is_valid(): _meter_sink.call({})
	_meter_sink = Callable()
	_meter_due = 0


## Meter actual PCM at the audible playhead, post fader and before the shared
## limiter/master. No extra audio players and no reads during normal gameplay.
func update_preview_meter(sink: Callable) -> void:
	if sink != _meter_sink: _clear_meter()
	if not sink.is_valid() or is_mix_preview_paused() or (not mix_preview_active and preview_track_id.is_empty()):
		_clear_meter()
		return
	var now := Time.get_ticks_msec()
	if now < _meter_due: return
	_meter_due = now + 33
	_meter_sink = sink
	var paths := {}
	var gains := {}
	for i in _tracks.size():
		var id: String = _tracks[i].id
		var gain := 0.0
		if mix_preview_active:
			gain = db_to_linear(_synchronized.get_sync_stream_volume(i)) * _player.volume_linear
		elif preview_track_id == id:
			gain = _preview_player.volume_linear
		if gain > 0.0:
			paths[id] = _tracks[i].audio_path
			gains[id] = gain
	var levels := _meter.sample(preview_position_seconds(), paths)
	for id: String in levels: levels[id] *= gains.get(id, 0.0)
	sink.call(levels)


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
	_cancel_audio_load()
	_queued_manifest.clear()
	stop()
	_prepared = false
	error = message
	preparation_changed.emit()
	return false


func _song_playback_position() -> float:
	if not is_instance_valid(_player) or (not _player.playing and not _player.stream_paused) or mix_preview_active or not preview_track_id.is_empty(): return -1.0
	return _player.get_playback_position()


# Hint four seconds ahead every two seconds. Seeking backwards or jumping
# outside the current window immediately starts a new read-ahead window.
func _prefetch(position: float) -> void:
	if _mapped_stems.is_empty() or position < 0: return
	if _prefetched_from >= 0 and position >= _prefetched_from and position < _prefetched_from + 2.0: return
	_prefetched_from = position
	for stream in _mapped_stems:
		if position < stream.get_length():
			stream.set(&"prefetch_from", int(position * RENDERED_SAMPLE_RATE))


func _sync_transport() -> void:
	if _closing or not is_instance_valid(_player): return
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
	var position := float(controller.playhead_usec - controller.chart_start_usec) / 1000000.0
	if not _mapped_stems.is_empty():
		_prefetch(maxf(position, float(controller.count_in_until - controller.chart_start_usec) / 1000000.0))
	if controller.playhead_usec < controller.count_in_until or position < 0 or position >= _synchronized.get_length():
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
		_watch_playback(_player)
	elif _was_paused or controller.wait_shift_usec != _last_wait_shift_usec or (_last_position >= 0 and (position < _last_position or position - _last_position > 0.25)):
		# Resume/retime/explicit clock jumps seek once. Ordinary frames never
		# repeatedly restart notes or change the sampled instrument's pitch.
		_player.stream_paused = false
		_player.seek(position)
		_watch_playback(_player)
	_was_paused = false
	_last_position = position
	_last_wait_shift_usec = controller.wait_shift_usec
