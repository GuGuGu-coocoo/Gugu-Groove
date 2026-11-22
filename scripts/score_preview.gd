extends VBoxContainer
## The scroll position is the reading position for both gestures and page turns.

signal preview_requested(restart_at_selection: bool)
signal mixer_toggled(expanded: bool)

const ZOOM_STEPS := [0.75, 1.0, 1.25, 1.5, 2.0, 2.5, 3.0, 4.0]
const PLAY_BUTTON_MIN_WIDTH := 156.0
var _zoom_factor := 1.0
var _pending_offset := Vector2.INF
var _has_preview_audio := false
var _mixer_expanded := false
var _preview_active := false
var _score_loading := false
var _setting_scroll := false
var _press_position := Vector2.INF
var _pressed_bar := -1
var _song_path := ""
var _track_id := ""
var _selected_bar := -1
var _playing_bar := -1
var _next_playing_bar := -1
var _playing_beat := 0.0
var _tempo_bpm := 0.0
var _tempo_beats := PackedFloat64Array()
var _tempo_seconds := PackedFloat64Array()
var _seconds_per_beat := PackedFloat64Array()
var _bar_starts := PackedFloat64Array()
var _bar_sources := PackedInt32Array()
var _first_start_by_bar := {}

@onready var _scroll: ScrollContainer = %Scroll
@onready var _playhead: Control = %Playhead
@onready var _follow_delay: Timer = %FollowDelay

func _ready() -> void:
	%PreviewPlay.pressed.connect(func() -> void: preview_requested.emit(_preview_active and selected_start_seconds() >= 0.0))
	%ToggleMixer.toggled.connect(_set_mixer_expanded)
	%Toolbar.resized.connect(_refresh_transport_captions)
	%Previous.pressed.connect(_turn_page.bind(-1))
	%Next.pressed.connect(_turn_page.bind(1))
	%Smaller.pressed.connect(_step_zoom.bind(-1))
	%Larger.pressed.connect(_step_zoom.bind(1))
	_scroll.resized.connect(_resize_paper, CONNECT_DEFERRED)
	_scroll.sort_children.connect(_after_layout, CONNECT_DEFERRED)
	%Content.sort_children.connect(_after_layout, CONNECT_DEFERRED)
	_scroll.gui_input.connect(_on_scroll_input)
	_scroll.get_v_scroll_bar().value_changed.connect(_on_scroll_changed.unbind(1))
	_scroll.get_h_scroll_bar().value_changed.connect(_on_scroll_changed.unbind(1))
	_follow_delay.timeout.connect(func() -> void: _follow_bar(_playing_bar, true))
	_playhead.draw.connect(_draw_playhead)
	_resize_paper()
	_refresh_controls()
	refresh_translation()


func _notification(what: int) -> void:
	if what == NOTIFICATION_TRANSLATION_CHANGED and is_node_ready():
		refresh_translation()
	if what == NOTIFICATION_THEME_CHANGED and is_node_ready():
		_playhead.queue_redraw()
		_refresh_transport_captions.call_deferred()


func refresh_translation() -> void:
	_refresh_transport_captions()
	%Previous.tooltip_text = tr("上一页")
	%Next.tooltip_text = tr("下一页")
	%Smaller.tooltip_text = tr("缩小乐谱")
	%Larger.tooltip_text = tr("放大乐谱")
	%Zoom.tooltip_text = tr("双指捏合缩放，双指滑动浏览")
	%Empty.text = tr("正在准备谱面…" if _score_loading else "此轨道没有可预览的乐谱")


func set_score_loading(loading: bool) -> void:
	if _score_loading == loading: return
	_score_loading = loading
	%Empty.text = tr("正在准备谱面…" if loading else "此轨道没有可预览的乐谱")


func set_preview_availability(has_audio: bool, ready_to_play: bool) -> void:
	if not has_audio: close_mixer()
	_has_preview_audio = has_audio
	%PreviewPlay.disabled = not ready_to_play
	%PreviewPlay.visible = has_audio
	%ToggleMixer.visible = has_audio
	%Toolbar.visible = has_audio or %PageTools.visible
	_refresh_transport_captions()


func set_preview_active(active: bool) -> void:
	if _preview_active == active: return
	_preview_active = active
	_follow_delay.stop()
	if active:
		_selected_bar = -1
		_playhead.queue_redraw()
	else:
		set_playback_position(-1.0)
	_refresh_transport_captions()


func close_mixer() -> void:
	_set_mixer_expanded(false)


func _set_mixer_expanded(expanded: bool) -> void:
	%ToggleMixer.set_pressed_no_signal(expanded)
	if _mixer_expanded == expanded: return
	var paper_top := maxf(0.0, _paper_scroll_top())
	_mixer_expanded = expanded
	_pending_offset = Vector2.INF
	_refresh_transport_captions()
	mixer_toggled.emit(expanded)
	if expanded:
		_follow_delay.stop()
		_scroll_to(0, 0)
	else:
		_scroll_to(_scroll.scroll_horizontal, roundi(paper_top))
		if _playing_bar >= 0: _follow_bar.call_deferred(_playing_bar)


func _refresh_transport_captions() -> void:
	var page_total := str(%Paper.pages.size())
	var widest_page := "8".repeat(page_total.length()) + " / " + page_total
	_reserve_readout_width(%Page, widest_page)
	_reserve_readout_width(%Zoom, "888%")
	var play: Button = %PreviewPlay
	var mixer: Button = %ToggleMixer
	var play_label := tr("播放预览")
	var stop_label := tr("停止预览")
	var selection_label := tr("此处开始")
	var from_selection := selected_start_seconds() >= 0.0
	var stopping := _preview_active and not from_selection
	var caption := selection_label if from_selection else (stop_label if stopping else play_label)
	var icon := "■" if stopping else "▶"
	var arrow := " ▴" if _mixer_expanded else " ▾"
	var mixer_label := tr("音轨混音")
	var play_width := maxf(PLAY_BUTTON_MIN_WIDTH, _caption_width(play, "▶ " + play_label, "■ " + stop_label))
	play_width = maxf(play_width, _caption_width(play, "▶ " + selection_label, ""))
	var separation: int = %Toolbar.get_theme_constant("h_separation")
	var controls_width := 0.0
	if _has_preview_audio:
		controls_width = play_width + separation + _caption_width(mixer, mixer_label + " ▾", mixer_label + " ▴")
	if %PageTools.visible:
		controls_width += %PageTools.get_combined_minimum_size().x + (separation if _has_preview_audio else 0)
	var compact: bool = %Toolbar.size.x > 0.0 and controls_width > %Toolbar.size.x
	play.tooltip_text = caption
	mixer.tooltip_text = mixer_label
	play.custom_minimum_size.x = _caption_width(play, "▶ " + selection_label, "■") if compact else play_width
	play.text = icon if compact and not from_selection else icon + " " + caption
	if compact: mixer_label = tr("混音")
	mixer.custom_minimum_size.x = _caption_width(mixer, mixer_label + " ▾", mixer_label + " ▴")
	mixer.text = mixer_label + arrow


func _reserve_readout_width(label: Label, sample: String) -> void:
	var font := label.get_theme_font("font")
	var font_size := label.get_theme_font_size("font_size")
	label.custom_minimum_size.x = ceilf(font.get_string_size(sample, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size).x)


func _caption_width(button: Button, first: String, second: String) -> float:
	var font := button.get_theme_font("font")
	var size := button.get_theme_font_size("font_size")
	var text_width := maxf(font.get_string_size(first, HORIZONTAL_ALIGNMENT_LEFT, -1, size).x,
		font.get_string_size(second, HORIZONTAL_ALIGNMENT_LEFT, -1, size).x)
	return ceilf(text_width + button.get_theme_stylebox("normal").get_minimum_size().x)


func set_score(song: Dictionary, track: Dictionary) -> void:
	var bars: Array = track.get("score_bars", [])
	var song_path := str(song.get("path", song.get("title", "")))
	var track_id := str(track.get("id", ""))
	var same_score := song_path == _song_path and track_id == _track_id and (
		not track_id.is_empty() or is_same(bars, %Paper.bars))
	_song_path = song_path
	_track_id = track_id
	var changed := not same_score or not is_same(bars, %Paper.bars)
	%Paper.set_track(song, track, changed)
	if not same_score or _selected_bar >= bars.size():
		_selected_bar = -1
	if not same_score:
		set_playback_position(-1)
		_pending_offset = Vector2.INF
		_scroll_to(0, 0)
	var bpm := float(track.get("bpm", 60.0))
	if changed or not is_equal_approx(_tempo_bpm, bpm): _prepare_preview_timing(song, track, bpm)
	_resize_paper()
	_refresh_controls()
	_playhead.queue_redraw()


func _prepare_preview_timing(song: Dictionary, track: Dictionary, bpm: float) -> void:
	_tempo_bpm = bpm
	_tempo_beats.clear()
	_tempo_seconds.clear()
	_seconds_per_beat.clear()
	_bar_starts.clear()
	_bar_sources.clear()
	_first_start_by_bar.clear()
	var bars: Array = %Paper.bars
	var backing: Dictionary = song.get("backing", {})
	if bars.is_empty() or backing.get("tracks", []).is_empty(): return
	# Prepared backing follows the unfolded score tempo, scaled from the same
	# backing BPM used by the stem renderer. Its offsets are baked into stems.
	var source_bpm := float(backing.get("bpm", track.get("score_bpm", bpm)))
	var source_tempos: Array = backing.get("tempo_map", track.get("tempo_map", []))
	if source_tempos.is_empty(): source_tempos = [{"beat": 0.0, "bpm": source_bpm}]
	for entry: Dictionary in source_tempos:
		var beat := float(entry.beat)
		var seconds := 0.0 if _tempo_beats.is_empty() else _tempo_seconds[-1] + (beat - _tempo_beats[-1]) * _seconds_per_beat[-1]
		_tempo_beats.append(beat)
		_tempo_seconds.append(seconds)
		_seconds_per_beat.append(60.0 * source_bpm / (float(entry.bpm) * bpm))
	var starts: Array = track.get("bar_starts", [])
	if starts.is_empty():
		# MIDI has a linear score with explicit beat positions on each bar.
		var start := 0.0
		for index in bars.size():
			var bar: Dictionary = bars[index]
			var beat := float(bar.get("beat", start))
			_append_preview_bar(beat, index)
			start = beat + float(bar.length_beats)
		return
	var sources: Array = track.get("playback_bar_sources", [])
	var legacy_sources := {}
	if sources.size() != starts.size():
		for note: Dictionary in track.get("notes", []):
			if note.has("playback_bar_index") and note.has("source_bar_index"):
				legacy_sources[int(note.playback_bar_index)] = int(note.source_bar_index)
	for index in starts.size():
		var source := int(sources[index]) if index < sources.size() else int(legacy_sources.get(index, -1))
		if source < 0 and starts.size() == bars.size() and is_equal_approx(
				float(bars[index].get("beat", -1.0)), float(starts[index])):
			source = index
		_append_preview_bar(float(starts[index]), source if source >= 0 and source < bars.size() else -1)


func _append_preview_bar(beat: float, source: int) -> void:
	var tempo := maxi(0, _tempo_beats.bsearch(beat, false) - 1)
	var seconds := _tempo_seconds[tempo] + (beat - _tempo_beats[tempo]) * _seconds_per_beat[tempo]
	_bar_starts.append(seconds)
	_bar_sources.append(source)
	if source >= 0 and not _first_start_by_bar.has(source): _first_start_by_bar[source] = seconds


func selected_start_seconds() -> float:
	return float(_first_start_by_bar.get(_selected_bar, -1.0))


func set_playback_position(seconds: float) -> void:
	var bar := -1
	var next_bar := -1
	var local_beat := 0.0
	if seconds >= 0.0 and not _bar_starts.is_empty():
		var occurrence := maxi(0, _bar_starts.bsearch(seconds, false) - 1)
		bar = _bar_sources[occurrence]
		if occurrence + 1 < _bar_sources.size(): next_bar = _bar_sources[occurrence + 1]
		local_beat = _preview_beat(seconds) - _preview_beat(_bar_starts[occurrence])
	if bar == _playing_bar and next_bar == _next_playing_bar and is_equal_approx(local_beat, _playing_beat): return
	var changed_bar := bar != _playing_bar
	_playing_bar = bar
	_next_playing_bar = next_bar
	_playing_beat = local_beat
	if bar >= 0 and (changed_bar or _has_horizontal_overflow()): _follow_bar(bar)
	_playhead.queue_redraw()


func _preview_beat(seconds: float) -> float:
	var tempo := maxi(0, _tempo_seconds.bsearch(seconds, false) - 1)
	return _tempo_beats[tempo] + (seconds - _tempo_seconds[tempo]) / _seconds_per_beat[tempo]


func _draw_playhead() -> void:
	%Paper.draw_preview_cursor(_playhead, _selected_bar, _playing_bar, _playing_beat, _next_playing_bar)


func _has_horizontal_overflow() -> bool:
	var horizontal := _scroll.get_h_scroll_bar()
	return horizontal.page > 0 and horizontal.max_value > horizontal.page


func _follow_bar(bar: int, after_scroll := false) -> void:
	if not _preview_active or not _follow_delay.is_stopped(): return
	var region: Rect2 = %Paper.bar_region(bar)
	var top := _paper_scroll_top()
	if region.size == Vector2.ZERO or (_mixer_expanded and top < 0.0 and not after_scroll): return
	var offset := Vector2i(_scroll.scroll_horizontal, _scroll.scroll_vertical)
	if region.position.y < top or region.end.y > top + _scroll.size.y:
		# Following the score never scrolls back into the mixer above it.
		var page_top: float = %Paper.page_top(%Paper.page_at(region.position.y))
		offset.y = ceili(%Paper.position.y + maxf(page_top, region.position.y - _scroll.size.y * 0.18))
	if _has_horizontal_overflow():
		# In an enlarged score follow the line itself. A partially visible
		# measure must not recenter the viewport as soon as it becomes active.
		var cursor_x: float = %Paper.position.x + %Paper.preview_cursor_x(bar, _playing_beat, _next_playing_bar)
		var visible_width := _scroll.get_h_scroll_bar().page
		var padding := minf(12.0, visible_width * 0.1)
		if cursor_x < offset.x + padding:
			offset.x = maxi(0, floori(cursor_x - padding))
		elif cursor_x > offset.x + visible_width - padding:
			offset.x = ceili(cursor_x - visible_width + padding)
	if offset != Vector2i(_scroll.scroll_horizontal, _scroll.scroll_vertical):
		_scroll_to(offset.x, offset.y)


func _paper_scroll_top() -> float:
	return float(_scroll.scroll_vertical) - %Paper.position.y


func _resize_paper(anchor := Vector2.ZERO) -> void:
	var width := _scroll.size.x - _scroll.get_v_scroll_bar().get_combined_minimum_size().x
	%Mixer.custom_minimum_size.x = maxf(0.0, width)
	var paper_scale: float = width * _zoom_factor / %Paper.PAGE_WIDTH
	if paper_scale <= 0 or is_equal_approx(paper_scale, %Paper.sheet_scale): return
	if not _mixer_expanded or _paper_scroll_top() >= 0.0:
		var offset := _pending_offset
		if offset == Vector2.INF: offset = Vector2(_scroll.scroll_horizontal, _paper_scroll_top())
		_pending_offset = (offset + anchor) * (paper_scale / %Paper.sheet_scale) - anchor
	%Paper.set_zoom(paper_scale)
	_playhead.queue_redraw()


func _after_layout() -> void:
	# Scroll limits reflect the new document size only after the container lays out.
	var bar := _scroll.get_v_scroll_bar()
	var content_height: float = %Content.get_combined_minimum_size().y
	if _pending_offset != Vector2.INF and is_equal_approx(bar.max_value, maxf(content_height, bar.page)):
		var target := _pending_offset
		_pending_offset = Vector2.INF
		_scroll_to(roundi(target.x), ceili(%Paper.position.y + maxf(0.0, target.y)))
	_update_reading_position()


func _current_page() -> int:
	var bar := _scroll.get_v_scroll_bar()
	if _paper_scroll_top() > 0.0 and bar.value >= bar.max_value - bar.page - 1.0:
		return %Paper.pages.size() - 1
	return %Paper.page_at(_paper_scroll_top() + 0.5)


func _update_reading_position() -> void:
	var count: int = %Paper.pages.size()
	var page := _current_page()
	%Paper.set_visible_region(_paper_scroll_top(), _scroll.size.y)
	%Page.text = "%d / %d" % [mini(count, page + 1), count]
	%Previous.disabled = page <= 0
	%Next.disabled = page + 1 >= count
	_playhead.queue_redraw()


func _on_scroll_changed() -> void:
	if not _setting_scroll: _suspend_follow()
	_update_reading_position()


func _scroll_to(horizontal: int, vertical: int) -> void:
	_setting_scroll = true
	_scroll.scroll_horizontal = horizontal
	_scroll.scroll_vertical = vertical
	_setting_scroll = false


func _suspend_follow() -> void:
	if _preview_active: _follow_delay.start()


func _turn_page(by: int) -> void:
	var target := clampi(_current_page() + by, 0, %Paper.pages.size() - 1)
	_suspend_follow()
	_scroll_to(_scroll.scroll_horizontal, ceili(%Paper.position.y + %Paper.page_top(target)))


func _step_zoom(by: int) -> void:
	var steps := ZOOM_STEPS.duplicate()
	if by < 0: steps.reverse()
	for step: float in steps:
		if (step - _zoom_factor) * by > 0.0:
			_set_zoom(step, _scroll.size * 0.5)
			return


func _set_zoom(value: float, anchor: Vector2) -> void:
	_suspend_follow()
	_zoom_factor = clampf(value, ZOOM_STEPS.front(), ZOOM_STEPS.back())
	_resize_paper(anchor)
	_refresh_controls()


func _refresh_controls() -> void:
	var has_pages: bool = not %Paper.pages.is_empty()
	%Empty.visible = not has_pages
	%Paper.visible = has_pages
	%PageTools.visible = has_pages
	%Toolbar.visible = has_pages or _has_preview_audio
	%Zoom.text = "%d%%" % roundi(_zoom_factor * 100)
	%Smaller.disabled = is_equal_approx(_zoom_factor, ZOOM_STEPS.front())
	%Larger.disabled = is_equal_approx(_zoom_factor, ZOOM_STEPS.back())
	_update_reading_position()
	_refresh_transport_captions()


func _bar_at_scroll_position(position: Vector2) -> int:
	var point: Vector2 = %Paper.get_global_transform().affine_inverse() * (_scroll.get_global_transform() * position)
	return %Paper.bar_at_position(point)


func _on_scroll_input(event: InputEvent) -> void:
	if event is InputEventMagnifyGesture:
		_set_zoom(_zoom_factor * event.factor, event.position)
		_scroll.accept_event()
	elif event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
		if event.pressed:
			_press_position = event.position
			_pressed_bar = _bar_at_scroll_position(event.position)
		elif _press_position != Vector2.INF:
			var clicked := _press_position.distance_to(event.position) <= 6.0
			_press_position = Vector2.INF
			if clicked and _pressed_bar >= 0 and _pressed_bar == _bar_at_scroll_position(event.position):
				_selected_bar = _pressed_bar
				_refresh_transport_captions()
				_playhead.queue_redraw()
				_scroll.accept_event()
	elif event is InputEventMouseMotion and event.button_mask & (MOUSE_BUTTON_MASK_LEFT | MOUSE_BUTTON_MASK_MIDDLE):
		if _press_position != Vector2.INF:
			if _press_position.distance_to(event.position) <= 6.0: return
			_press_position = Vector2.INF
		_suspend_follow()
		_scroll_to(_scroll.scroll_horizontal - roundi(event.relative.x), _scroll.scroll_vertical - roundi(event.relative.y))
		_scroll.accept_event()
	elif event is InputEventPanGesture or (event is InputEventMouseButton and event.pressed and
			event.button_index in [MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_DOWN, MOUSE_BUTTON_WHEEL_LEFT, MOUSE_BUTTON_WHEEL_RIGHT]):
		_suspend_follow()
	# Native ScrollContainer handles two-finger pan, momentum and wheel scrolling.
