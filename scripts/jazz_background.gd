extends Control
## Local sheets-v6 video, blurred independently of the sharp game/UI canvas.
const VIDEO_PATH := "res://assets/jazz_stage/video/jazz-sheets-v6-1080p-150s.ogv"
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


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	video_player = $VideoPlayer
	horizontal_viewport = $GaussianHorizontal
	presentation = $Presentation
	_video_source = $GaussianHorizontal/VideoSource
	# No decoder, 3D world, or render surfaces are active in headless checks.
	if DisplayServer.get_name() == "headless":
		set_process(false)
		return
	if not FileAccess.file_exists(video_path):
		push_warning("Local jazz-stage video is missing; see assets/jazz_stage/README.md")
		set_process(false)
		return
	var stream := VideoStreamTheora.new()
	stream.file = video_path
	video_player.stream = stream
	video_player.paused = not motion_enabled
	video_player.play()
	_video_source.texture = video_player.get_video_texture()
	presentation.texture = horizontal_viewport.get_texture()
	resized.connect(_resize_surfaces)
	_resize_surfaces()


func _resize_surfaces() -> void:
	var extent := size
	if extent.x <= 1 or extent.y <= 1: extent = get_viewport_rect().size
	var render_scale := minf(1.0, MAX_RENDER_EDGE / maxf(extent.x, extent.y))
	horizontal_viewport.size = Vector2i(maxi(2, roundi(extent.x * render_scale)), maxi(2, roundi(extent.y * render_scale)))
	_request_frame()


func _request_frame() -> void:
	horizontal_viewport.render_target_update_mode = SubViewport.UPDATE_ONCE
	frames_requested += 1


func _process(delta: float) -> void:
	if video_player.stream == null: return
	# Keep the dark fallback until a decoded frame is available, including startup.
	if not presentation.visible and video_player.stream_position > 0.0:
		presentation.show()
		_request_frame()
	if not motion_enabled: return
	_elapsed += delta
	if _elapsed >= FRAME_INTERVAL:
		_elapsed = fmod(_elapsed, FRAME_INTERVAL)
		_request_frame()
