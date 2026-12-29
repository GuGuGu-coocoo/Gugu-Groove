extends Node
## The editor shares rendered stems with the game, but owns its preview clock.

const BackingPreparation = preload("res://scripts/backing_preparation.gd")
const BackingPlayer = preload("res://scripts/backing_player.gd")
const ChartLibrary = preload("res://scripts/chart_library.gd")
const Midi = preload("res://scripts/midi_chart.gd")
const DraftWriter = preload("res://scripts/score_editor_create.gd")
const PaperSource = preload("res://scripts/score_editor_paper_source.gd")
const Preview = preload("res://scripts/score_preview.gd")
const Metronome = preload("res://scripts/beat_metronome.gd")
const AudioVolume = preload("res://scripts/audio_volume.gd")
const SNAPSHOT_CACHE_LIMIT := 2

signal revision_paper_ready(projection: Dictionary)
signal revision_paper_closed

var _preparation: BackingPreparation
var _player := BackingPlayer.new()
var _view: Preview
var _key := ""
var _bpm := 60.0
var _start_seconds := 0.0
var _cursor_seconds := 0.0
var _loop := Vector2(-1.0, -1.0)
var _resume_paused := false
var _song: Dictionary = {}
var _timing_track: Dictionary = {}
var _selection_uses_written_beats := false
var _snapshot_only := false
var _manifest_tracks: Array = []
var _metronome_level: Callable
var _loudness_root: Callable
var _click := AudioStreamPlayer.new()
var _accent: AudioStreamWAV
var _ordinary: AudioStreamWAV
var _last_pulse_seconds := -INF
var _pulse_minimum_seconds := 0.0
var _last_mix_seconds := -INF
var _rendering := false
var _source_worker: Thread
var _source_abandoned := false
var _source_request: Dictionary
var _snapshots: Dictionary
var _revision_projection: Dictionary
var _revision_paper_visible := false
var _restarting := false


func _ready() -> void:
	add_child(_player)
	_player.mix_preview_changed.connect(_playback_changed)
	_accent = Metronome.make_click(true)
	_ordinary = Metronome.make_click(false)
	_click.bus = _player.playback_bus()
	add_child(_click)
	set_process(false)


func setup(preparation: BackingPreparation, metronome_level := Callable(), loudness_root := Callable()) -> void:
	_preparation = preparation
	_metronome_level = metronome_level
	_loudness_root = loudness_root
	_preparation.finished.connect(_take_manifest)
	_preparation.launch_failed.connect(func(key: String) -> void: _take_manifest(key, {}))


func bind(view: Preview, request: Callable, level: Callable, shortcut_blocked: Callable,
		selection_beat := Callable(), tracks := Callable()) -> void:
	view.set_editor_transport(false, "")
	view.set_editor_shortcut_guard(shortcut_blocked)
	view.preview_requested.connect(func(_restart_at_selection: bool) -> void: _toggle(view, request, level))
	view.editor_play_from_start_requested.connect(func() -> void: _toggle(view, request, level, true))
	view.editor_pause_requested.connect(func() -> void: _toggle_pause(view))
	view.editor_stop_requested.connect(func() -> void:
		if _view == view: stop())
	view.editor_seek_selection_requested.connect(func() -> void: _seek_selection(view, selection_beat))
	view.editor_audition_tracks_requested.connect(func() -> void:
		if tracks.is_valid() and (_view != view or _manifest_tracks.is_empty()):
			view.set_editor_audition_tracks(tracks.call()))
	view.editor_audition_mix_changed.connect(func() -> void:
		if _view == view: _apply_mix())
	view.editor_audition_rate_changed.connect(func() -> void:
		if _view == view: _retime())
	view.editor_audition_loop_changed.connect(func() -> void:
		if _view == view: _change_loop())
	view.editor_audition_metronome_toggled.connect(func(enabled: bool) -> void:
		if _view == view and not enabled: _click.stop())
	view.visibility_changed.connect(func() -> void:
		if _view == view and not view.is_visible_in_tree(): stop())


func _toggle(view: Preview, request: Callable, level: Callable, from_start := false) -> void:
	if _view == view:
		if from_start: _restart_at_beginning()
		else: stop()
		return
	stop()
	view.set_editor_transport(false, "")
	var source: Dictionary = request.call()
	if source.is_empty():
		view.set_editor_transport(false, "editor.audition.none")
		return
	if from_start: source["beat"] = 0.0
	var kind := str(source.get("kind", ""))
	if kind in ["draft", "midi", "revision"] and _source_worker != null:
		view.set_editor_transport(false, "editor.audition.retry")
		return
	_view = view
	_selection_uses_written_beats = kind == "draft"
	_snapshot_only = bool(source.get("original_only", false))
	_player.set_global_volume(float(level.call()))
	var click_level := float(_metronome_level.call()) if _metronome_level.is_valid() else 0.5
	_click.volume_linear = AudioVolume.cue_gain(click_level, db_to_linear(-8.0), AudioVolume.pcm16_peak(_accent.data))
	_view.set_editor_transport(true, "editor.audition.preparing")
	set_process(true)
	if kind in ["draft", "midi", "revision"]:
		_prepare_source(source, kind)
		return
	var song: Dictionary = source.get("song", {})
	var track: Dictionary = source.get("track", {})
	_prepare_song(song, track, float(source.get("beat", 0.0)), not source.has("beat"))


func _restart_at_beginning() -> void:
	_start_seconds = _in_loop(0.0)
	if not _player.mix_preview_active:
		_source_request["beat"] = 0.0
		return
	_restart_at_seconds(_start_seconds, false)


func _seek_selection(view: Preview, selection_beat: Callable) -> void:
	if _view != view or not _player.mix_preview_active: return
	var position: float
	if selection_beat.is_valid():
		var beat := float(selection_beat.call())
		if beat < 0.0: return
		position = _selection_seconds(beat)
	else:
		position = view.take_editor_selected_start_seconds()
	if position < 0.0: return
	_restart_at_seconds(position, _player.is_mix_preview_paused())


func _restart_at_seconds(position: float, paused: bool) -> void:
	position = _in_loop(position)
	_reset_metronome()
	_pulse_minimum_seconds = position
	_restarting = true
	var started := _player.start_mix_preview(position, paused, _loop)
	_restarting = false
	if not started:
		stop("editor.audition.error")
		return
	_start_seconds = position
	_cursor_seconds = position
	_update_playhead()


func _toggle_pause(view: Preview) -> void:
	if _view != view or not _player.mix_preview_active: return
	_player.set_mix_preview_paused(not _player.is_mix_preview_paused())
	_click.stop()
	_update_playhead()
	_update_playback_status()


func _prepare_source(source: Dictionary, kind: String) -> void:
	var work: Callable
	_source_request = {"beat": source.get("beat", 0.0), "track": source.get("audition_track_name", ""),
		"track_id": source.get("track_id", "")}
	if kind == "midi":
		work = Midi.editor_audition_song.bind(source.bytes, source.path, source.track_id)
	else:
		var draft := kind == "draft"
		var fingerprint := JSON.stringify(source.draft).sha256_text() if draft else str(source.fingerprint)
		_source_request["fingerprint"] = fingerprint
		if _snapshots.has(fingerprint):
			var cached: Dictionary = _snapshots[fingerprint]
			_snapshots.erase(fingerprint)
			_snapshots[fingerprint] = cached
			_prepare_snapshot(cached)
			return
		var extension := "gp" if draft else str(source.extension)
		# Use the same written phrasing and beam groups for the audition score.
		if draft and source.draft.tracks.any(_needs_musicxml):
			extension = "musicxml"
		if draft and (not source.draft.get("print_tempo", true) or source.draft.get("beam_group_beats", 1) == 2):
			extension = "musicxml"
		var path := "user://score_editor_audition/%s-%s.%s" % [OS.get_process_id(), Time.get_ticks_usec(), extension]
		if draft: work = _import_draft.bind(path, source.draft)
		else: work = _import_revision.bind(path, source.writer, source.document.duplicate(true), source.track_id)
	_source_abandoned = false
	_source_worker = Thread.new()
	if _source_worker.start(work) != OK:
		_source_worker = null
		stop("editor.audition.error")


static func _needs_musicxml(track: Dictionary) -> bool:
	for lane: Array in [track.notes] + track.get("extra_voices", []):
		for note: Dictionary in lane:
			if note.get("beam_break", false) or note.has("written_lines") or note.has("accidentals") or note.has("rhythm_head") \
					or note.has("fine") or note.has("hand_position") or note.has("fingers") or note.has("circle_strings") or note.has("tuplet_stack"):
				return true
	return false


func _prepare_snapshot(song: Dictionary) -> void:
	var tracks: Array = song.get("tracks", [])
	if tracks.is_empty():
		stop("editor.audition.error")
		return
	var active_track: Dictionary = tracks[0]
	for track: Dictionary in tracks:
		if track.get("id") == _source_request.track_id or (
				not _source_request.track.is_empty() and track.get("name", "") == _source_request.track):
			active_track = track
			break
	_revision_projection = song.get("editor_projection", {})
	_prepare_song(song, active_track, float(_source_request.beat))


func _prepare_song(song: Dictionary, track: Dictionary, beat := 0.0, use_bar_selection := false) -> void:
	_song = song
	_timing_track = track
	_view.set_editor_audition_tracks(song.get("backing", {}).get("tracks", []), true)
	_bpm = _audition_bpm()
	_view.set_editor_playback_timing(song, track, _bpm)
	_loop = _view.editor_loop_seconds()
	var seconds := _view.selected_start_seconds() if use_bar_selection else _selection_seconds(beat)
	# Extending a selection leaves the caret on its last note. A selection
	# loop should still play the entire phrase on the very first pass.
	_start_seconds = _loop.x if _loop.x >= 0.0 and _view.editor_loop_from_selection() else _in_loop(maxf(0.0, seconds))
	_cursor_seconds = _start_seconds
	_prepare_render()


func _audition_bpm() -> float:
	var original := float(_song.get("backing", {}).get("bpm", 60.0))
	_view.set_editor_audition_bpm_limits(original)
	return clampf(original * _view.editor_audition_rate(), 30.0, 999.0)


func _prepare_render() -> void:
	var song := _song
	_key = _preparation.key_for(song, _bpm)
	if _key.is_empty():
		stop("editor.audition.none" if song.is_empty() else "editor.audition.error")
		return
	_rendering = true
	var cached := _preparation.prepared_manifest(_key)
	if cached.is_empty():
		_preparation.allow_retry(_key)
		_preparation.enqueue(song, true, _bpm)
	else:
		_take_manifest(_key, cached)


func _retime() -> void:
	if _song.is_empty(): return
	var target := _audition_bpm()
	if is_equal_approx(target, _bpm): return
	if _player.mix_preview_active:
		_update_playhead()
		_resume_paused = _player.is_mix_preview_paused()
	_restarting = true
	_player.stop_preview()
	_restarting = false
	_reset_metronome()
	_start_seconds = _cursor_seconds * _bpm / target
	_bpm = target
	_view.set_editor_playback_timing(_song, _timing_track, _bpm)
	_loop = _view.editor_loop_seconds()
	_start_seconds = _in_loop(_start_seconds)
	_cursor_seconds = _start_seconds
	_view.set_playback_position(_cursor_seconds)
	_view.set_editor_transport(true, "editor.audition.preparing")
	_prepare_render()


func _change_loop() -> void:
	var range_seconds := _view.editor_loop_seconds()
	if range_seconds.is_equal_approx(_loop): return
	var start_at_first := range_seconds.x >= 0.0 and _view.editor_loop_from_selection()
	if _player.mix_preview_active:
		_update_playhead()
		_loop = range_seconds
		_restart_at_seconds(_loop.x if start_at_first else _cursor_seconds, _player.is_mix_preview_paused())
	else:
		_loop = range_seconds
		_start_seconds = _loop.x if start_at_first else _in_loop(_start_seconds)
		_cursor_seconds = _start_seconds


func _in_loop(position: float) -> float:
	if _loop.x >= 0.0 and (position < _loop.x or position >= _loop.y): return _loop.x
	return position


func _take_manifest(key: String, manifest: Dictionary) -> void:
	if _view == null or key != _key or not _rendering: return
	_rendering = false
	if manifest.is_empty():
		stop("editor.audition.error")
		return
	_manifest_tracks = manifest.get("tracks", [])
	_view.set_editor_audition_tracks(_manifest_tracks, true)
	_apply_mix()
	_player.request_prepared(manifest)


func _apply_mix() -> void:
	var mix := BackingPlayer.mix_for_tracks(_manifest_tracks)
	var options := _view.editor_audition_mix()
	for stem: Dictionary in _manifest_tracks:
		var id := str(stem.id)
		var state: Dictionary = options.get(id, {})
		mix[id]["enabled"] = bool(state.get("enabled", true))
		if state.has("gain"): mix[id]["volume"] = float(state.gain)
	_player.set_mix(mix)


func _process(_delta: float) -> void:
	if _source_worker != null and not _source_worker.is_alive():
		var song: Dictionary = _source_worker.wait_to_finish()
		_source_worker = null
		if _view != null and not _source_abandoned:
			if _source_request.has("fingerprint") and song.get("ok", false):
				if _snapshots.size() >= SNAPSHOT_CACHE_LIMIT: _snapshots.erase(_snapshots.keys().front())
				_snapshots[_source_request.fingerprint] = song
			_prepare_snapshot(song)
	if _view == null:
		set_process(_source_worker != null)
	elif _player.mix_preview_active:
		_player.update_preview_meter(_view.editor_meter_sink())
		_update_playhead()
		if not _player.is_mix_preview_paused(): _play_metronome(_cursor_seconds)
	elif (_source_worker == null or _source_abandoned) and not _rendering and not _player.is_loading():
		if not _player.is_prepared_for(_bpm):
			stop("editor.audition.error")
			return
		if _loudness_root.is_valid():
			# The editor starts with all parts. Temporary solos do not re-balance it.
			var reference := PackedStringArray()
			for stem: Dictionary in _manifest_tracks: reference.append(str(stem.id))
			_player.set_loudness_reference(_loudness_root.call(), reference)
		var paused := _resume_paused
		_resume_paused = false
		_restart_at_seconds(_start_seconds, paused)


func _selection_seconds(beat: float) -> float:
	if _selection_uses_written_beats: return _view.editor_seconds_at_written_beat(beat)
	return _view.editor_seconds_at_beat(beat)


func _update_playhead() -> void:
	# The audio stream can report zero for a frame before its finished signal.
	# Only a deliberate seek restarts the transport clock. Reverse repeats are
	# already represented in the mapping from that clock to written measures.
	var reported := _player.preview_position_seconds()
	var wrapped := _loop.x >= 0.0 and _cursor_seconds - reported > (_loop.y - _loop.x) * 0.5
	_cursor_seconds = reported if wrapped else maxf(_cursor_seconds, reported)
	_view.set_playback_position(_cursor_seconds)


func _play_metronome(position: float) -> void:
	# The backing cursor includes output latency. Ask for the beat at the next
	# audio mix so the click and the backing reach the same output together.
	var mix_position := position + AudioServer.get_output_latency() + maxf(0.0, AudioServer.get_time_to_next_mix())
	if _loop.x >= 0.0:
		mix_position = _loop.x + fposmod(mix_position - _loop.x, _loop.y - _loop.x)
		if mix_position < _last_mix_seconds - (_loop.y - _loop.x) * 0.5:
			_last_pulse_seconds = -INF
			_pulse_minimum_seconds = _loop.x
		_last_mix_seconds = mix_position
	var pulse := _view.editor_metronome_pulse(mix_position)
	if pulse.is_empty(): return
	var seconds := float(pulse.seconds)
	if seconds <= _last_pulse_seconds or seconds < _pulse_minimum_seconds - 0.003: return
	_last_pulse_seconds = seconds
	if not _view.editor_audition_metronome_enabled(): return
	var accents := Metronome.default_accents(int(pulse.numerator), int(pulse.denominator))
	var accent := int(pulse.index) < accents.size() and accents[int(pulse.index)] >= 2
	_click.stream = _accent if accent else _ordinary
	_click.play()


func _reset_metronome() -> void:
	_click.stop()
	_last_pulse_seconds = -INF
	_last_mix_seconds = -INF


func _playback_changed(active: bool) -> void:
	if _view == null: return
	if not active:
		if not _restarting: stop()
		return
	_view.set_preview_active(true)
	_update_playback_status()
	if not _revision_projection.is_empty() and not _revision_paper_visible:
		_revision_paper_visible = true
		revision_paper_ready.emit(_revision_projection)


func _update_playback_status() -> void:
	var message := "editor.audition.original" if _snapshot_only else ""
	var paused := _player.is_mix_preview_paused()
	if paused: message = "editor.audition.paused"
	_view.set_editor_transport(false, message, paused)


func stop(message := "") -> void:
	var view := _view
	_view = null
	_key = ""
	_rendering = false
	_resume_paused = false
	_loop = Vector2(-1.0, -1.0)
	_song = {}
	_timing_track = {}
	_manifest_tracks = []
	_source_abandoned = true
	_reset_metronome()
	if view == null: return
	_player.clear()
	view.set_preview_active(false)
	view.set_editor_transport(false, message)
	if not _revision_projection.is_empty():
		_revision_projection = {}
		_revision_paper_visible = false
		revision_paper_closed.emit()
	set_process(_source_worker != null)


func _exit_tree() -> void:
	if _source_worker != null: _source_worker.wait_to_finish()


static func _import_draft(path: String, draft: Dictionary) -> Dictionary:
	if DirAccess.make_dir_recursive_absolute(path.get_base_dir()) != OK: return {}
	if not DraftWriter.create_file(path, draft).ok: return {}
	var song := ChartLibrary.load_song(path)
	DirAccess.remove_absolute(path)
	return song


static func _import_revision(path: String, writer: GDScript, document: Dictionary, track_id: String) -> Dictionary:
	if DirAccess.make_dir_recursive_absolute(path.get_base_dir()) != OK: return {}
	var snapshot: Dictionary = writer.write_audition_copy(document, path)
	if snapshot.is_empty(): return {}
	var song := ChartLibrary.load_song(path)
	var score_tracks: Array = song.get("tracks", []).filter(func(track: Dictionary) -> bool: return track.id == track_id)
	var projection := {}
	if score_tracks.size() == 1:
		projection = PaperSource.revision_projection(song, score_tracks[0], snapshot)
	DirAccess.remove_absolute(path)
	if score_tracks.size() != 1: return {}
	# A fixed recording cannot reflect the new pitches or score tempo.
	var backing: Dictionary = song.backing
	var stems: Array = backing.tracks.filter(func(stem: Dictionary) -> bool: return stem.get("kind", "midi") == "midi")
	if not stems.any(func(stem: Dictionary) -> bool: return stem.id == track_id): return {}
	backing.tracks = stems
	backing.erase("external_audio")
	var manifest := str(backing.import_manifest).get_base_dir().path_join("editor-audition.json")
	backing.import_manifest = manifest
	var output := FileAccess.open(manifest, FileAccess.WRITE)
	if output == null: return {}
	output.store_string(JSON.stringify(song))
	if not projection.is_empty(): song["editor_projection"] = projection
	return song
