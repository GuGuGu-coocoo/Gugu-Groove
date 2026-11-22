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
var _active_clips: Array[String] = []
var _queued_clips: Array[String] = []


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	video_player = $VideoPlayer
	_standby_player = $StandbyPlayer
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


func set_background_choice(background_key: String) -> void:
	if background_key == _background_choice:
		return
	_background_choice = background_key
	if is_node_ready() and DisplayServer.get_name() != "headless":
		_select_video()


func _select_video() -> void:
	var clips: Array[String] = []
	if _background_choice == "rehearsal_studio":
		clips.assign(REHEARSAL_CLIPS.filter(_has_ogg_header))
		if clips.size() < REHEARSAL_CLIPS.size():
			push_warning("Some local rehearsal studio video files are missing.")
	if clips.is_empty():
		var source := video_path
		if not _has_ogg_header(source) and source == VIDEO_PATH:
			source = FULL_RES_VIDEO_PATH
		if not _has_ogg_header(source):
			push_warning("Local jazz-stage video is missing; see assets/jazz_stage/README.md")
			set_process(video_player.stream != null)
			return
		clips.append(source)
	var round_clips := clips.duplicate()
	round_clips.shuffle()
	var first_path: String = round_clips.pop_front()
	var candidate := video_player if video_player.stream == null else _standby_player
	if _prime_video(candidate, first_path, clips.size() == 1):
		_active_clips = clips
		_queued_clips = round_clips
		_present_video(candidate)
	set_process(video_player.stream != null)


func _prime_video(player: VideoStreamPlayer, path: String, loop: bool) -> bool:
	var stream := VideoStreamTheora.new()
	stream.file = path
	player.paused = true
	player.loop = loop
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
	if _queued_clips.is_empty():
		_queued_clips = _active_clips.duplicate()
		_queued_clips.shuffle()
		var active_stream := video_player.stream as VideoStreamTheora
		if _queued_clips[0] == active_stream.file:
			var swap_index := randi_range(1, _queued_clips.size() - 1)
			_queued_clips[0] = _queued_clips[swap_index]
			_queued_clips[swap_index] = active_stream.file
	while not _queued_clips.is_empty():
		var source: String = _queued_clips.pop_front()
		if _prime_video(_standby_player, source, false):
			return


func _on_video_finished(player: VideoStreamPlayer) -> void:
	if player != video_player or player.loop:
		return
	if _standby_player.stream == null:
		_prepare_next_clip()
	if _standby_player.stream != null:
		_present_video(_standby_player)
	else:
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
