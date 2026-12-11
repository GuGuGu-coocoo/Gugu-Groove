extends Control
## Local background videos, blurred independently of the sharp game/UI canvas.
const VIDEO_PATH := "res://assets/jazz_stage/video/jazz-sheets-v6-540p-150s.ogv"
const FULL_RES_VIDEO_PATH := "res://assets/jazz_stage/video/jazz-sheets-v6-1080p-150s.ogv"
const REHEARSAL_CLIPS: Array[String] = [
	"res://assets/skylight_studio/video/skylight-loop-01.ogv",
	"res://assets/skylight_studio/video/skylight-loop-02.ogv",
	"res://assets/skylight_studio/video/skylight-loop-03.ogv",
	"res://assets/skylight_studio/video/skylight-loop-04.ogv",
	"res://assets/skylight_studio/video/skylight-loop-05.ogv",
]
const NEXT_CLIP_LEAD := 0.5
const FRAME_INTERVAL := 1.0 / 30.0
const MAX_RENDER_EDGE := 1440.0
const PLAYBACK_MODES := ["shuffle", "sequential", "single"]

@export_file("*.ogv") var video_path := VIDEO_PATH
var video_player: VideoStreamPlayer
var horizontal_viewport: SubViewport
var presentation: TextureRect
var motion_enabled := true:
	set(value):
		motion_enabled = value
		if is_instance_valid(video_player): video_player.paused = not value
var frames_requested := 0
var _elapsed := FRAME_INTERVAL
var _video_source: TextureRect
var _standby_player: VideoStreamPlayer
var _background_choice := "jazz_bar"
var _custom_clips: Array[String] = []
var _playback_mode := "shuffle"
var _active_playback_mode := "shuffle"
var _active_clips: Array[String] = []
var _queued_clips: Array[String] = []


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	video_player = $VideoPlayer
	_standby_player = $StandbyPlayer
	video_player.volume = 0.0
	_standby_player.volume = 0.0
	horizontal_viewport = $GaussianHorizontal
	presentation = $Presentation
	_video_source = $GaussianHorizontal/VideoSource
	# No decoder, 3D world, or render surfaces are active in headless checks.
	if DisplayServer.get_name() == "headless":
		set_process(false)
		return
	video_player.finished.connect(_on_video_finished.bind(video_player))
	_standby_player.finished.connect(_on_video_finished.bind(_standby_player))
	presentation.texture = horizontal_viewport.get_texture()
	resized.connect(_resize_surfaces)
	_select_video()


func set_background_choice(background_key: String, custom_clips: Array[String] = [], playback_mode: String = "shuffle", reload := false) -> void:
	var mode := playback_mode if playback_mode in PLAYBACK_MODES else "shuffle"
	if not reload and background_key == _background_choice and custom_clips == _custom_clips and mode == _playback_mode:
		return
	_background_choice = background_key
	_custom_clips = custom_clips.duplicate()
	_playback_mode = mode
	if is_node_ready() and DisplayServer.get_name() != "headless":
		_select_video()


func _select_video() -> void:
	if _play_playlist(_available_clips(_custom_clips), _playback_mode): return
	if _background_choice == "rehearsal_studio":
		var clips := _available_clips(REHEARSAL_CLIPS)
		if clips.size() < REHEARSAL_CLIPS.size():
			push_warning("Some local rehearsal studio video files are missing.")
		var mode := "shuffle" if _playback_mode == "single" else _playback_mode
		if _play_playlist(clips, mode): return
	var sources: Array[String] = [video_path]
	if video_path == VIDEO_PATH: sources.append(FULL_RES_VIDEO_PATH)
	if _play_playlist(_available_clips(sources), "single"): return
	push_warning("Local jazz-stage video is missing; see assets/jazz_stage/README.md")
	set_process(video_player.stream != null)


func _play_playlist(clips: Array[String], mode: String) -> bool:
	if clips.is_empty(): return false
	var queued := _clip_round(clips, mode)
	var candidate := video_player if video_player.stream == null else _standby_player
	while not queued.is_empty():
		var path: String = queued.pop_front()
		if not _prime_video(candidate, path, mode == "single" or clips.size() == 1):
			clips.erase(path)
			continue
		if mode == "single":
			clips.assign([path])
			queued.clear()
		_active_clips = clips
		_active_playback_mode = mode
		_queued_clips = queued
		_present_video(candidate)
		set_process(true)
		return true
	return false


static func _available_clips(paths: Array[String]) -> Array[String]:
	var clips: Array[String] = []
	for path: String in paths:
		if path not in clips and path.get_extension().to_lower() == "ogv" and _has_ogg_header(path):
			clips.append(path)
	return clips


static func _clip_round(clips: Array[String], mode: String, previous := "") -> Array[String]:
	var queued := clips.duplicate()
	if mode != "shuffle": return queued
	queued.shuffle()
	if queued.size() > 1 and queued[0] == previous:
		var swap_index := randi_range(1, queued.size() - 1)
		queued[0] = queued[swap_index]
		queued[swap_index] = previous
	return queued


func _prime_video(player: VideoStreamPlayer, path: String, loop: bool) -> bool:
	var stream := VideoStreamTheora.new()
	stream.file = path
	player.paused = true
	player.loop = loop
	player.volume = 0.0
	player.stream = stream
	if player.get_stream_length() <= 0.0:
		player.stream = null
		push_warning("Could not open background video: " + path)
		return false
	player.play()
	# Seeking while playing uploads the first Theora frame even with the clock paused.
	player.stream_position = 0.0
	return true


func _present_video(player: VideoStreamPlayer) -> void:
	_video_source.texture = player.get_video_texture()
	if player != video_player:
		_standby_player = video_player
		video_player = player
		_standby_player.stream = null
	video_player.paused = not motion_enabled
	if not presentation.visible:
		_resize_surfaces()
		presentation.show()
	else:
		_request_frame()


func _prepare_next_clip() -> void:
	var current := (video_player.stream as VideoStreamTheora).file
	for _attempt in _active_clips.size():
		if _active_clips.size() <= 1: break
		if _queued_clips.is_empty():
			_queued_clips = _clip_round(_active_clips, _active_playback_mode, current)
		var source: String = _queued_clips.pop_front()
		if source == current: continue
		if _prime_video(_standby_player, source, false):
			return
		_active_clips.erase(source)
	if _active_clips.size() == 1:
		# Fall back to looping the last playable clip if a later file fails to decode.
		video_player.loop = true
		if not video_player.is_playing(): video_player.play()


func _on_video_finished(player: VideoStreamPlayer) -> void:
	if player != video_player or player.loop:
		return
	if _standby_player.stream == null:
		_prepare_next_clip()
	if _standby_player.stream != null:
		_present_video(_standby_player)
	elif not player.loop:
		# Keep the last rendered frame if every remaining clip failed to open.
		set_process(false)


static func _has_ogg_header(path: String) -> bool:
	var file := FileAccess.open(path, FileAccess.READ)
	return file != null and file.get_buffer(4).get_string_from_ascii() == "OggS"


func _resize_surfaces() -> void:
	if video_player.stream == null: return
	var extent := size
	if extent.x <= 1 or extent.y <= 1: extent = get_viewport_rect().size
	var render_scale := minf(1.0, MAX_RENDER_EDGE / maxf(extent.x, extent.y))
	horizontal_viewport.size = Vector2i(maxi(2, roundi(extent.x * render_scale)), maxi(2, roundi(extent.y * render_scale)))
	_request_frame()


func _request_frame() -> void:
	horizontal_viewport.render_target_update_mode = SubViewport.UPDATE_ONCE
	frames_requested += 1


func _process(delta: float) -> void:
	if not motion_enabled: return
	if not video_player.loop and _standby_player.stream == null and video_player.is_playing():
		if video_player.get_stream_length() - video_player.stream_position <= NEXT_CLIP_LEAD:
			_prepare_next_clip()
	_elapsed += delta
	if _elapsed >= FRAME_INTERVAL:
		_elapsed = fmod(_elapsed, FRAME_INTERVAL)
		_request_frame()
