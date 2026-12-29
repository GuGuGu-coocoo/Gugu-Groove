extends VBoxContainer

const Locale = preload("res://scripts/ui_locale.gd")
const EditorPaper = preload("res://scripts/midi_fingering_paper.gd")
const LoopBrackets = preload("res://scripts/score_editor_loop_brackets.gd")
const AuditionOptions = preload("res://scripts/score_editor_audition_options.gd")
const PartPdf = preload("res://scripts/score_editor_pdf.gd")
const EXPAND_ICON = preload("res://assets/ui/score-expand.svg")
const COLLAPSE_ICON = preload("res://assets/ui/score-collapse.svg")
## The scroll position is the reading position for both gestures and page turns.

signal preview_requested(restart_at_selection: bool)
signal fullscreen_requested
signal reading_preferences_changed
signal editor_play_from_start_requested
signal editor_pause_requested
signal editor_stop_requested
signal editor_seek_selection_requested
signal mixer_toggled(expanded: bool)
signal mixer_preference_changed(expanded: bool)
signal editor_note_selected(flattened_note_index: int)
signal editor_staff_note_selected(flattened_note_index: int)
signal editor_selection_extended(flattened_note_index: int)
signal editor_drag_selected(first: Dictionary, last: Dictionary)
signal editor_measure_selected(bar: int, extend: bool, additive: bool)
signal editor_context_requested(head: int, bar: int, local_beat: float, at: Vector2i, text_key: String, tab_edit: Callable)
signal editor_rest_selected(bar: int, beat: float, extend: bool)
signal editor_fingering_selected(string_index: int, fret: int)
signal editor_surface_action(action: String, target: Dictionary)
signal editor_pitch_step_requested(semitones: int)
signal editor_hear_note_requested
signal editor_lifted_step_requested(direction: int)
signal editor_release_lift_requested
signal editor_duration_step_requested(factor: float)
signal editor_rest_requested
signal editor_audition_mix_changed
signal editor_audition_tracks_requested
signal editor_audition_rate_changed
signal editor_audition_loop_changed
signal editor_selection_loop_requested
signal editor_pdf_status(message_key: String)
signal editor_audition_metronome_toggled(enabled: bool)
signal authored_text_selected(key: String)

const NOTATIONS := ["tab", "staff", "both"]
const NOTATION_LABELS := ["editor.layout.tab", "editor.layout.staff", "editor.layout.both"]
const ZOOM_STEPS := [0.75, 1.0, 1.25, 1.5, 2.0, 2.5, 3.0, 4.0]
const PLAY_BUTTON_MIN_WIDTH := 156.0

@export var fit_editor_sheet := false
@export var allow_fullscreen := false

var _zoom_factor := 1.0
var _fullscreen := false
var _fullscreen_page_columns := 1
var _layout_anchor_page := -1
var _pending_offset := Vector2.INF
var _pending_editor_view: Dictionary = {}
var _pending_entry_beat := -1.0
var _editor_reading_measure := -1
var _retain_editor_view_once := false
var _has_preview_audio := false
var _mixer_expanded := false
var _preview_active := false
var _score_loading := false
var _editor_empty_key := ""
var _setting_scroll := false
var _press_position := Vector2.INF
var _press_double := false
var _pressed_bar := -1
var _drag_origin := {}
var _drag_endpoint := {}
var _drag_point := Vector2.ZERO
var _drag_velocity := Vector2.ZERO
var _drag_fraction := Vector2.ZERO
var _song_path := ""
var _track_id := ""
var _score_marks: Array = []
var _selected_bar := -1
var _practice_start_bar := -1
var _pending_practice_bar := -1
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
var _editor_transport := false
var _editor_transport_busy := false
var _editor_transport_paused := false
var _editor_transport_message := ""
var _editor_shortcut_blocked: Callable
var _editor_draft_shortcuts := false
var editor_step_to_rest: Callable
var _editor_surface_input := false
var _editor_surface_placing := false

@onready var _scroll: ScrollContainer = %Scroll
@onready var _fullscreen_button: Button = %Fullscreen
@onready var _playhead: Control = %Playhead
@onready var _follow_delay: Timer = %FollowDelay
@onready var _editor_paper: EditorPaper = %Paper as EditorPaper
@onready var _empty_actions := get_node_or_null("%EmptyActions") as Control
@onready var _go_to_dialog := get_node_or_null("%EditorGoTo") as ConfirmationDialog
@onready var _go_to_value := get_node_or_null("%EditorGoToValue") as SpinBox
@onready var _loop_brackets := get_node_or_null("%LoopBrackets") as LoopBrackets
@onready var _audition_options := get_node_or_null("%AuditionOptions") as AuditionOptions
@onready var _audition_options_button := get_node_or_null("%EditorAuditionOptions") as Button
@onready var _audition_metronome := get_node_or_null("%EditorAuditionMetronome") as CheckBox
@onready var _audition_stop := get_node_or_null("%EditorAuditionStop") as Button
@onready var _print_part := get_node_or_null("%PrintPart") as PartPdf

func _ready() -> void:
	set_process(false)
	if fit_editor_sheet: get_window().focus_exited.connect(_cancel_pointer)
	%PreviewPlay.pressed.connect(_play_pressed)
	%ToggleMixer.toggled.connect(func(expanded: bool) -> void:
		_set_mixer_expanded(expanded)
		mixer_preference_changed.emit(expanded))
	%Toolbar.resized.connect(_refresh_transport_captions)
	%Previous.pressed.connect(_turn_page.bind(-1))
	%Next.pressed.connect(_turn_page.bind(1))
	%Smaller.pressed.connect(_step_zoom.bind(-1))
	%Larger.pressed.connect(_step_zoom.bind(1))
	_fullscreen_button.visible = allow_fullscreen
	_fullscreen_button.pressed.connect(fullscreen_requested.emit)
	%SinglePage.pressed.connect(_choose_fullscreen_layout.bind(1))
	%TwoPages.pressed.connect(_choose_fullscreen_layout.bind(2))
	_scroll.resized.connect(_resize_paper, CONNECT_DEFERRED)
	_scroll.sort_children.connect(_after_layout, CONNECT_DEFERRED)
	%Content.sort_children.connect(_after_layout, CONNECT_DEFERRED)
	_scroll.gui_input.connect(_on_scroll_input)
	_scroll.get_v_scroll_bar().value_changed.connect(_on_scroll_changed.unbind(1))
	_scroll.get_h_scroll_bar().value_changed.connect(_on_scroll_changed.unbind(1))
	if fit_editor_sheet:
		_scroll.get_v_scroll_bar().scrolling.connect(_reset_editor_view_anchor)
		_scroll.get_h_scroll_bar().scrolling.connect(_reset_editor_view_anchor)
	_follow_delay.timeout.connect(func() -> void: _follow_bar(_playing_bar, true))
	_playhead.draw.connect(_draw_playhead)
	if _editor_paper != null:
		_editor_paper.note_selected.connect(editor_note_selected.emit)
		_editor_paper.fingering_selected.connect(editor_fingering_selected.emit)
	if _go_to_dialog != null:
		_go_to_dialog.confirmed.connect(_go_to_measure_confirmed)
		_go_to_dialog.canceled.connect(grab_focus)
		_go_to_dialog.register_text_enter(_go_to_value.get_line_edit())
	if _audition_options != null:
		_audition_options_button.pressed.connect(_open_audition_options)
		%EditorLoop.pressed.connect(_on_editor_loop_pressed)
		_audition_stop.pressed.connect(editor_stop_requested.emit)
		_audition_options.rate_changed.connect(_audition_rate_changed)
		_audition_options.loop_changed.connect(_audition_loop_changed)
		_audition_options.mix_changed.connect(editor_audition_mix_changed.emit)
		_audition_options.visibility_changed.connect(func() -> void:
			if not _audition_options.visible and is_visible_in_tree(): grab_focus())
	if _audition_metronome != null: _audition_metronome.toggled.connect(editor_audition_metronome_toggled.emit)
	if _print_part != null: _print_part.status_changed.connect(editor_pdf_status.emit)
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
	if _empty_actions != null:
		%NewScore.text = tr("editor.notes.new")
		%OpenLibrary.text = tr("editor.workbench.open_library")
	%Zoom.text = Locale.percent(roundi(_zoom_factor * 100))
	%Previous.tooltip_text = tr("上一页")
	%Next.tooltip_text = tr("下一页")
	%Smaller.tooltip_text = tr("缩小乐谱")
	%Larger.tooltip_text = tr("放大乐谱")
	%Zoom.tooltip_text = tr("双指捏合缩放，双指滑动浏览")
	%SinglePage.text = tr("score_preview.single_page")
	%TwoPages.text = tr("score_preview.two_pages")
	var fullscreen_caption := tr("score_preview.exit_fullscreen" if _fullscreen else "score_preview.expand")
	_fullscreen_button.tooltip_text = fullscreen_caption
	_fullscreen_button.accessibility_name = fullscreen_caption
	_refresh_empty_caption()
	if _go_to_dialog != null:
		_go_to_dialog.title = tr("editor.goto_measure")
		_go_to_dialog.ok_button_text = tr("确定")
		_go_to_dialog.cancel_button_text = tr("取消")


func set_fullscreen_preview(active: bool) -> void:
	_fullscreen = active
	_fullscreen_button.icon = COLLAPSE_ICON if active else EXPAND_ICON
	_apply_page_layout(_fullscreen_page_columns if active else 1)
	_refresh_controls()
	refresh_translation()


func reading_preferences() -> Dictionary:
	return {"columns": _fullscreen_page_columns, "zoom": _zoom_factor}


func reading_zoom() -> float:
	return _zoom_factor


func set_reading_zoom(value: float) -> void:
	set_reading_preferences({"columns": _fullscreen_page_columns, "zoom": value})


func set_reading_preferences(preferences: Dictionary) -> void:
	var columns := 2 if preferences.get("columns", 1) == 2 else 1
	var saved_zoom: Variant = preferences.get("zoom", 1.0)
	var zoom := clampf(float(saved_zoom), ZOOM_STEPS.front(), ZOOM_STEPS.back()) \
		if (saved_zoom is float or saved_zoom is int) and is_finite(saved_zoom) else 1.0
	if _fullscreen_page_columns == columns and is_equal_approx(_zoom_factor, zoom): return
	_fullscreen_page_columns = columns
	_zoom_factor = zoom
	_apply_page_layout(columns if _fullscreen else 1)
	_resize_paper()
	_refresh_controls()


func _choose_fullscreen_layout(columns: int) -> void:
	if not _fullscreen: return
	var changed := _fullscreen_page_columns != columns
	_fullscreen_page_columns = columns
	_apply_page_layout(columns)
	_refresh_controls()
	if changed: reading_preferences_changed.emit()


func _apply_page_layout(columns: int) -> void:
	var paper: Control = %Paper
	if paper.pages_per_row == columns: return
	var first := _current_page()
	var top := _paper_scroll_top()
	var page := first
	if _layout_anchor_page >= first and paper.page_row_start(_layout_anchor_page) == first:
		page = _layout_anchor_page
	var left_page: int = paper.page_at_position(Vector2(_scroll.scroll_horizontal - paper.position.x, top))
	if left_page > first: page = left_page
	var focused_page: int = paper.bar_page(_playing_bar if _preview_active else _selected_bar)
	if focused_page >= first and paper.page_row_start(focused_page) == first:
		page = focused_page
	_layout_anchor_page = page
	var offset_on_page: float = maxf(0.0, top - paper.page_top(page))
	paper.set_pages_per_row(columns)
	if top >= 0.0 or not _mixer_expanded:
		_pending_offset = Vector2(0.0, paper.page_top(page) + offset_on_page)
	_resize_paper()
	_after_layout.call_deferred()


func set_score_loading(loading: bool) -> void:
	if _score_loading == loading: return
	_score_loading = loading
	_refresh_empty_caption()


func set_editor_empty_key(key: String) -> void:
	_editor_empty_key = key
	_refresh_empty_caption()


func _refresh_empty_caption() -> void:
	var key := "正在准备谱面…" if _score_loading else "此轨道没有可预览的乐谱"
	if not _score_loading and not _editor_empty_key.is_empty(): key = _editor_empty_key
	if not fit_editor_sheet:
		%Empty.text = tr(key)
		return
	var show_actions := _empty_actions != null and key == "score_editor_empty"
	if _empty_actions != null: _empty_actions.visible = show_actions
	_editor_paper.set_editor_empty_message("" if show_actions else tr(key))


func set_notation_mode(mode: String) -> void:
	_preserve_editor_view()
	%Paper.set_notation_mode(mode)
	_resize_paper()
	_refresh_controls()
	_playhead.queue_redraw()


func can_show_tab() -> bool:
	return %Paper.can_show_tab()


func set_editor_note_editing(enabled: bool) -> void:
	if _editor_paper == null or _editor_paper.selection_enabled == enabled: return
	_editor_paper.set_selection_enabled(enabled)
	_end_selection_drag()
	_press_position = Vector2.INF
	_selected_bar = -1
	_playhead.queue_redraw()


func set_editor_surface_input(enabled: bool, placing := false) -> void:
	_editor_surface_input = enabled and _editor_paper != null
	_editor_surface_placing = _editor_surface_input and placing
	if _editor_paper != null: _editor_paper.set_editor_surface_enabled(_editor_surface_input)


func set_editor_note_selection(flattened_note_index: int, choices: Array) -> void:
	if _editor_paper == null or not _editor_paper.selection_enabled: return
	var fingerings: Array[Dictionary] = []
	fingerings.assign(choices)
	_editor_paper.set_selection(flattened_note_index, fingerings)


func set_preview_availability(has_audio: bool, ready_to_play: bool) -> void:
	if not has_audio: close_mixer()
	_has_preview_audio = has_audio
	%PreviewPlay.disabled = not ready_to_play
	%PreviewPlay.visible = has_audio
	%ToggleMixer.visible = has_audio
	%Toolbar.visible = has_audio or %PageTools.visible
	_refresh_transport_captions()


func set_editor_transport(busy: bool, message: String, paused := false) -> void:
	_editor_transport = true
	_editor_transport_busy = busy
	_editor_transport_paused = paused
	_editor_transport_message = message
	_refresh_transport_captions()


func _play_pressed() -> void:
	if _editor_transport and _preview_active:
		editor_pause_requested.emit()
	else:
		preview_requested.emit(_preview_active and selected_start_seconds() >= 0.0)


func set_editor_audition_tracks(tracks: Array, prepared := false) -> void:
	if _audition_options != null: _audition_options.set_tracks(tracks, prepared)


func editor_audition_mix() -> Dictionary:
	return _audition_options.mix_settings() if _audition_options != null else {}


func editor_meter_sink() -> Callable:
	if _audition_options != null and _audition_options.visible:
		return _audition_options.set_meter_levels
	return Callable()


func editor_audition_rate() -> float:
	return editor_audition_rate_percent() * 0.01


func editor_audition_rate_percent() -> int:
	return _audition_options.rate_percent() if _audition_options != null else 100


func set_editor_audition_preferences(rate_percent: int, metronome_enabled: bool) -> void:
	if _audition_options != null: _audition_options.set_preferred_rate_percent(rate_percent)
	if _audition_metronome != null: _audition_metronome.set_pressed_no_signal(metronome_enabled)
	_refresh_transport_captions()


func set_editor_audition_bpm_limits(bpm: float) -> void:
	if _audition_options != null: _audition_options.set_source_bpm(bpm)


func editor_audition_metronome_enabled() -> bool:
	return _audition_metronome != null and _audition_metronome.button_pressed


func _open_audition_options() -> void:
	editor_audition_tracks_requested.emit()
	var measure := maxi(maxi(_selected_bar, _playing_bar), _editor_reading_measure)
	_audition_options.open(measure)


func _audition_rate_changed() -> void:
	_refresh_transport_captions()
	editor_audition_rate_changed.emit()


func _audition_loop_changed() -> void:
	_refresh_transport_captions()
	_playhead.queue_redraw()
	editor_audition_loop_changed.emit()


func _on_editor_loop_pressed() -> void:
	grab_focus()
	var active := editor_loop_measures()
	if active.x >= 0:
		toggle_editor_loop(active, editor_loop_trim())
	else:
		editor_selection_loop_requested.emit()
	%EditorLoop.set_pressed_no_signal(editor_loop_measures().x >= 0)


func set_editor_shortcut_guard(blocked: Callable) -> void:
	_editor_shortcut_blocked = blocked


func set_editor_draft_shortcuts(enabled: bool) -> void:
	_editor_draft_shortcuts = enabled


func has_editor_dialog() -> bool:
	return (_go_to_dialog != null and _go_to_dialog.visible) or (
		_audition_options != null and _audition_options.visible) or (_print_part != null and _print_part.dialog_open())


func can_export_editor_pdf() -> bool:
	return _print_part != null and _print_part.ready_to_export() and not _score_loading and not %Paper.pages.is_empty()


func choose_editor_pdf_destination() -> void:
	if can_export_editor_pdf(): _print_part.choose_destination(%Paper.print_projection())


func _shortcut_input(event: InputEvent) -> void:
	if _go_to_dialog == null or not event is InputEventKey or not _editor_has_keyboard_focus(): return
	if not event.pressed or event.echo or not event.is_command_or_control_pressed() or event.shift_pressed or event.alt_pressed: return
	if event.keycode != KEY_G or _editor_paper.bars.is_empty(): return
	open_editor_go_to()
	get_viewport().set_input_as_handled()


func open_editor_go_to() -> void:
	if _go_to_dialog == null or _editor_paper.bars.is_empty(): return
	_go_to_value.max_value = float(_editor_paper.bars.size())
	var measure := _playing_bar if _playing_bar >= 0 else maxi(_selected_bar, _editor_reading_measure)
	_go_to_value.value = maxf(1.0, float(measure + 1))
	_go_to_dialog.popup_centered()
	var field := _go_to_value.get_line_edit()
	field.grab_focus.call_deferred()
	field.select_all.call_deferred()


func _go_to_measure_confirmed() -> void:
	_go_to_value.apply()
	var bar := roundi(_go_to_value.value) - 1
	grab_focus()
	if _editor_paper.selection_enabled:
		var target := _editor_paper.first_note_in_bar(bar)
		if not target.is_empty():
			editor_note_selected.emit(target.index)
			_reveal_editor_note(bar, float(target.beat))
			return
	else:
		_selected_bar = bar
		_playhead.queue_redraw()
	_reveal_editor_note(bar, 0.0)


func _unhandled_key_input(event: InputEvent) -> void:
	if not event is InputEventKey or not _editor_has_keyboard_focus(): return
	if not event.pressed or event.echo or event.is_command_or_control_pressed() or event.alt_pressed: return
	var key: Key = event.keycode if event.keycode != KEY_NONE else event.physical_keycode
	match key:
		KEY_SPACE:
			if event.shift_pressed: editor_play_from_start_requested.emit()
			else: preview_requested.emit(false)
		KEY_P:
			if event.shift_pressed or not _preview_active: return
			editor_pause_requested.emit()
		KEY_ENTER, KEY_KP_ENTER:
			if event.shift_pressed or not _preview_active: return
			editor_seek_selection_requested.emit()
		_: return
	get_viewport().set_input_as_handled()


func _gui_input(event: InputEvent) -> void:
	if not event is InputEventKey or not _editor_has_keyboard_focus(): return
	if not event.pressed: return
	if _editor_paper == null or not _editor_paper.selection_enabled: return
	var key: Key = event.keycode if event.keycode != KEY_NONE else event.physical_keycode
	var command: bool = event.is_command_or_control_pressed()
	if _editor_surface_input and not _editor_surface_placing and not command and not event.alt_pressed and (
			key == KEY_MENU or (event.shift_pressed and key == KEY_F10)):
		var origin := _editor_paper.context_position()
		var at := _scroll.get_global_transform_with_canvas() * (_scroll.size * 0.5)
		if origin.is_finite():
			var anchor := _editor_paper.get_global_transform_with_canvas() * origin
			if _scroll.get_global_rect().has_point(anchor): at = anchor
		if not get_window().gui_embed_subwindows: at = get_viewport().get_screen_transform() * at
		_request_editor_context(origin, Vector2i(at))
		accept_event()
		return
	var audible_step: bool = event.alt_pressed and not (event.shift_pressed or command or _editor_surface_placing) and key in [KEY_LEFT, KEY_RIGHT]
	if _editor_draft_shortcuts and key in [KEY_LEFT, KEY_RIGHT] and not (command or _editor_surface_placing) and (not event.alt_pressed or audible_step):
		if editor_step_to_rest.is_valid() and editor_step_to_rest.call(-1 if key == KEY_LEFT else 1, event.shift_pressed):
			accept_event()
			return
	if _editor_draft_shortcuts and not command and not event.alt_pressed and not event.echo:
		match key:
			KEY_PLUS, KEY_EQUAL, KEY_KP_ADD:
				editor_duration_step_requested.emit(0.5)
				accept_event()
				return
			KEY_MINUS, KEY_KP_SUBTRACT:
				editor_duration_step_requested.emit(2.0)
				accept_event()
				return
			KEY_R:
				if event.shift_pressed: return
				editor_rest_requested.emit()
				accept_event()
				return
	if event.shift_pressed:
		if key not in [KEY_LEFT, KEY_RIGHT] or event.alt_pressed or _editor_surface_placing: return
		var extended := _editor_paper.adjacent_note(-1 if key == KEY_LEFT else 1, command)
		if not extended.is_empty():
			editor_selection_extended.emit(extended.index)
			_reveal_editor_note(int(extended.bar), float(extended.beat))
		accept_event()
		return
	if _editor_surface_placing and not command and not event.alt_pressed:
		if key in [KEY_UP, KEY_DOWN]:
			editor_lifted_step_requested.emit(1 if key == KEY_UP else -1)
			accept_event()
			return
		if key in [KEY_ENTER, KEY_KP_ENTER]:
			editor_release_lift_requested.emit()
			accept_event()
			return
	if _editor_draft_shortcuts and not event.alt_pressed and (command or event.ctrl_pressed) and key in [KEY_UP, KEY_DOWN]:
		if _editor_surface_placing: editor_release_lift_requested.emit()
		if not event.echo: editor_pitch_step_requested.emit(12 if key == KEY_UP else -12)
		accept_event()
		return
	if event.alt_pressed and not audible_step:
		if command or event.echo or key not in [KEY_UP, KEY_DOWN]: return
		if _editor_surface_placing: editor_release_lift_requested.emit()
		editor_pitch_step_requested.emit(1 if key == KEY_UP else -1)
		accept_event()
		return
	var target: Dictionary
	match key:
		KEY_LEFT, KEY_RIGHT:
			target = _editor_paper.adjacent_note(-1 if key == KEY_LEFT else 1, command)
		KEY_UP, KEY_DOWN:
			if command: return
			target = _editor_paper.adjacent_chord_tone(1 if key == KEY_UP else -1)
		_: return
	if not target.is_empty():
		if _editor_surface_placing: editor_release_lift_requested.emit()
		editor_note_selected.emit(target.index)
		if audible_step: editor_hear_note_requested.emit()
		_reveal_editor_note(int(target.bar), float(target.beat))
	accept_event()


func _editor_has_keyboard_focus() -> bool:
	return _editor_transport and is_visible_in_tree() and has_focus() and not has_editor_dialog() and (
		not _editor_shortcut_blocked.is_valid() or not _editor_shortcut_blocked.call())


func set_editor_playback_timing(song: Dictionary, track: Dictionary, bpm: float) -> void:
	_prepare_preview_timing(song, track, bpm)


func editor_seconds_at_beat(beat: float) -> float:
	if _tempo_beats.is_empty(): return 0.0
	var tempo := maxi(0, _tempo_beats.bsearch(beat, false) - 1)
	return _tempo_seconds[tempo] + (beat - _tempo_beats[tempo]) * _seconds_per_beat[tempo]


func editor_seconds_at_written_beat(beat: float) -> float:
	var played := editor_played_beat(beat)
	return editor_seconds_at_beat(played) if played >= 0.0 else -1.0


func editor_played_beat(beat: float) -> float:
	# A draft, chord mark or empty beat uses written time. Backing uses the
	# unfolded score, even if there is no note at this position to look up.
	var index: int = %Paper.written_bar_at_beat(beat)
	if not _first_start_by_bar.has(index) or _tempo_seconds.is_empty(): return -1.0
	var first := _preview_beat(float(_first_start_by_bar[index]))
	return first + maxf(0.0, beat - %Paper.bar_start_beat(index))


func toggle_editor_loop(bounds: Vector2i, trim := Vector2.ZERO) -> bool:
	return _audition_options != null and _audition_options.toggle_selection(bounds, trim)


func editor_loop_trim() -> Vector2:
	return _audition_options.loop_trim if _audition_options != null else Vector2.ZERO


func editor_loop_measures() -> Vector2i:
	return _audition_options.audition_range() if _audition_options != null else Vector2i(-1, -1)


func editor_loop_from_selection() -> bool:
	return _audition_options != null and _audition_options.loop_from_selection


func editor_loop_seconds() -> Vector2:
	var measures := editor_loop_measures()
	if not _first_start_by_bar.has(measures.x): return Vector2(-1.0, -1.0)
	var first := float(_first_start_by_bar[measures.x])
	var trim := editor_loop_trim()
	var start := editor_seconds_at_beat(_preview_beat(first) + trim.x) if trim.x > 0.0 else first
	for index in range(_bar_starts.bsearch(first), _bar_starts.size()):
		if _bar_sources[index] != measures.y: continue
		# Apply the offsets to the matched performance occurrence. Looking up
		# the next written measure directly would skip endings and repeat passes.
		var end_beat := _preview_beat(_bar_starts[index]) + float(%Paper.bars[measures.y].length_beats)
		var stop := editor_seconds_at_beat(end_beat - trim.y)
		if trim.y == 0.0 and index + 1 < _bar_starts.size(): stop = _bar_starts[index + 1]
		return Vector2(start, stop) if stop > start else Vector2(-1.0, -1.0)
	return Vector2(-1.0, -1.0)


func editor_metronome_pulse(seconds: float) -> Dictionary:
	if _bar_starts.is_empty() or seconds < _bar_starts[0]: return {}
	var occurrence := _bar_starts.bsearch(seconds, false) - 1
	var source := _bar_sources[occurrence]
	if source < 0 or source >= %Paper.bars.size(): return {}
	var bar: Dictionary = %Paper.bars[source]
	var start := _preview_beat(_bar_starts[occurrence])
	var local := _preview_beat(seconds) - start
	if local >= float(bar.length_beats): return {}
	var step := 4.0 / int(bar.denominator)
	# A pickup ends on the next downbeat and can start between metronome pulses.
	var pickup_offset := maxf(0.0, int(bar.numerator) * step - float(bar.length_beats)) if bar.get("pickup", false) else 0.0
	var index := floori((local + pickup_offset) / step + 0.000001)
	var pulse_local := index * step - pickup_offset
	if pulse_local < -0.000001: return {}
	return {"seconds": editor_seconds_at_beat(start + pulse_local), "index": index,
		"numerator": int(bar.numerator), "denominator": int(bar.denominator)}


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


func restore_mixer_preference(expanded: bool) -> void:
	_set_mixer_expanded(expanded)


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
	var digits := "8".repeat(page_total.length())
	var widest_page := (digits + "–" if _fullscreen and %Paper.pages.size() > 1 else "") + digits + " / " + page_total
	if fit_editor_sheet: widest_page = "888 / 888"
	_reserve_readout_width(%Page, widest_page)
	_reserve_readout_width(%Zoom, Locale.percent(888))
	var play: Button = %PreviewPlay
	var mixer: Button = %ToggleMixer
	if _editor_transport:
		var play_label := "▶ " + tr("editor.audition.play")
		var pause_label := "Ⅱ " + tr("editor.audition.pause")
		var resume_label := "▶ " + tr("继续")
		var unavailable := _editor_empty_key == "score_editor_empty" or (_score_loading and not _preview_active)
		var status: Label = %EditorTransportStatus
		%Toolbar.show()
		play.show()
		play.disabled = unavailable or _editor_transport_busy
		play.text = play_label
		var space := tr("editor.audition.space")
		play.tooltip_text = "%s (%s)" % [play_label, space]
		if _preview_active:
			play.text = resume_label if _editor_transport_paused else pause_label
			play.tooltip_text = "%s (P)\n%s (Enter)" % [play.text, tr("此处开始")]
		play.tooltip_text += "\n%s (Shift+%s)" % [tr("editor.audition.from_start"), space]
		play.custom_minimum_size.x = maxf(_caption_width(play, play_label, pause_label), _caption_width(play, resume_label, ""))
		_audition_stop.accessibility_name = tr("editor.audition.stop")
		_audition_stop.tooltip_text = "%s (%s)" % [tr("editor.audition.stop"), space]
		_audition_stop.disabled = not (_preview_active or _editor_transport_busy)
		mixer.hide()
		_audition_options_button.show()
		_audition_options_button.disabled = unavailable
		var options := tr("editor.audition.options")
		var loop := editor_loop_measures()
		var loop_label := ""
		if loop.x >= 0:
			loop_label = "%s %d" % [tr("小节循环" if editor_loop_trim().is_zero_approx() else "editor.audition.phrase"), loop.x + 1]
			if loop.y != loop.x: loop_label += "–%d" % (loop.y + 1)
		_audition_options_button.text = options
		_audition_options_button.custom_minimum_size.x = _caption_width(_audition_options_button, options, "")
		_audition_options_button.tooltip_text = "%s · %s" % [options, Locale.percent(_audition_options.rate_percent())]
		if not loop_label.is_empty(): _audition_options_button.tooltip_text += "\n" + loop_label
		var loop_button: Button = %EditorLoop
		loop_button.disabled = unavailable or %Paper.bars.is_empty()
		loop_button.set_pressed_no_signal(loop.x >= 0)
		loop_button.accessibility_name = tr("editor.audition.clear_loop" if loop.x >= 0 else "editor.audition.loop_selection")
		loop_button.tooltip_text = loop_button.accessibility_name + (" · " + loop_label if loop.x >= 0 else " (L / F9)")
		loop_button.tooltip_text += "\n" + tr("editor.audition.loop_help" if loop.x < 0 else "editor.audition.drag_loop")
		_audition_metronome.show()
		_audition_metronome.text = tr("节拍器")
		_audition_metronome.disabled = unavailable
		status.text = tr(_editor_transport_message) if not _editor_transport_message.is_empty() else ""
		if not loop_label.is_empty():
			if not status.text.is_empty(): status.text += "   ·   "
			status.text += loop_label
		status.tooltip_text = status.text
		status.show()
		return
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
	if %FullscreenTrackSlot.visible:
		controls_width += %FullscreenTrackSlot.get_combined_minimum_size().x + (separation if _has_preview_audio else 0)
	if %PageTools.visible:
		controls_width += %PageTools.get_combined_minimum_size().x + (separation if controls_width > 0 else 0)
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
	var font_size := button.get_theme_font_size("font_size")
	var text_width := maxf(font.get_string_size(first, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size).x,
		font.get_string_size(second, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size).x)
	return ceilf(text_width + button.get_theme_stylebox("normal").get_minimum_size().x)


func set_score(song: Dictionary, track: Dictionary, refresh_notation := false, practice_start_bar := -1) -> void:
	var bars: Array = track.get("score_bars", [])
	var marks: Array = track.get("score_marks", [])
	var song_path := str(song.get("path", song.get("title", "")))
	var track_id := str(track.get("id", ""))
	var same_document := not song_path.is_empty() and song_path == _song_path
	var same_score := song_path == _song_path and track_id == _track_id and (
		not track_id.is_empty() or is_same(bars, %Paper.bars))
	var rebinding := fit_editor_sheet and _retain_editor_view_once and not same_document
	if rebinding and bars.is_empty(): return
	if rebinding: _retain_editor_view_once = false
	var keep_view := fit_editor_sheet and (same_document or rebinding)
	var changed := refresh_notation or not same_score or not is_same(bars, %Paper.bars)
	# An editor text change can reuse the same written bars and playback timings.
	var layout_changed := changed or marks != _score_marks
	if not same_score or _practice_start_bar != practice_start_bar:
		_practice_start_bar = practice_start_bar
		var sources: Array = track.get("playback_bar_sources", [])
		_pending_practice_bar = practice_start_bar
		if practice_start_bar >= 0 and practice_start_bar < sources.size():
			_pending_practice_bar = int(sources[practice_start_bar])
	if track_id != _track_id: _pending_entry_beat = -1.0
	if keep_view and layout_changed: _preserve_editor_view()
	_song_path = song_path
	_track_id = track_id
	_score_marks = marks
	%Paper.set_track(song, track, layout_changed)
	if _audition_options != null:
		if not same_document and not rebinding: _audition_options.reset_score()
		_audition_options.set_score_bars(bars)
		_loop_brackets.refresh()
	if not same_score or _selected_bar >= bars.size():
		_selected_bar = -1
	if not same_score:
		_layout_anchor_page = -1
		set_playback_position(-1)
		if not keep_view:
			_pending_offset = Vector2.INF
			_reset_editor_view_anchor()
			_scroll_to(0, 0)
	var bpm := float(track.get("bpm", 60.0))
	var editor_playing := _editor_transport and (_preview_active or _editor_transport_busy)
	if not editor_playing:
		set_editor_audition_bpm_limits(float(song.get("backing", {}).get("bpm", bpm)))
	if not editor_playing and (changed or not is_equal_approx(_tempo_bpm, bpm)):
		_prepare_preview_timing(song, track, bpm)
	_resize_paper()
	if _pending_entry_beat >= 0.0 or _pending_practice_bar >= 0: _after_layout.call_deferred()
	_refresh_controls()
	_playhead.queue_redraw()


func retain_next_editor_view() -> void:
	_retain_editor_view_once = true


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


func preview_start_seconds() -> float:
	var selected := selected_start_seconds()
	if selected < 0.0 and _practice_start_bar >= 0 and _practice_start_bar < _bar_starts.size():
		return _bar_starts[_practice_start_bar]
	return selected


func take_editor_selected_start_seconds() -> float:
	var position := selected_start_seconds()
	if position >= 0.0:
		_selected_bar = -1
		_playhead.queue_redraw()
	return position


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
	if bar >= 0 and (changed_bar or (not fit_editor_sheet and _has_horizontal_overflow())): _follow_bar(bar)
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
	if _dragging_loop(): return
	if not _preview_active or not _follow_delay.is_stopped() or not _pending_editor_view.is_empty(): return
	var region: Rect2 = %Paper.bar_region(bar)
	var top := _paper_scroll_top()
	if region.size == Vector2.ZERO or (_mixer_expanded and top < 0.0 and not after_scroll): return
	var offset := Vector2i(_scroll.scroll_horizontal, _scroll.scroll_vertical)
	var outside_row := region.end.y < top or region.position.y > top + _scroll.size.y
	var move_vertically := outside_row if fit_editor_sheet else (region.position.y < top or region.end.y > top + _scroll.size.y)
	if move_vertically:
		# Following the score never scrolls back into the mixer above it.
		var page_top: float = %Paper.page_top(%Paper.bar_page(bar))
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
		_reset_editor_view_anchor()
		_scroll_to(offset.x, offset.y)


func _paper_scroll_top() -> float:
	return float(_scroll.scroll_vertical) - %Paper.position.y


## A new bar can grow the paper before the scroll container knows its new limits.
## Remember the written beat so rapid typing follows the last entry after layout.
func reveal_editor_entry(beat: float) -> void:
	if not fit_editor_sheet or beat < 0.0: return
	var already_queued := _pending_entry_beat >= 0.0
	_pending_entry_beat = beat
	if not already_queued: _after_layout.call_deferred()


func _reveal_editor_note(bar: int, beat: float) -> void:
	var region := _editor_paper.bar_region(bar)
	if not region.has_area(): return
	_pending_entry_beat = -1.0
	_pending_offset = Vector2.INF
	_pending_editor_view.clear()
	_editor_reading_measure = bar
	var offset := Vector2i(_scroll.scroll_horizontal, _scroll.scroll_vertical)
	var top := _paper_scroll_top()
	var focus_y := region.get_center().y
	if focus_y < top + 12.0 or focus_y > top + _scroll.size.y - 12.0:
		offset.y = roundi(_editor_paper.position.y + focus_y - _scroll.size.y * 0.5)
	if _has_horizontal_overflow():
		var x := _editor_paper.position.x + _editor_paper.preview_cursor_x(bar, beat)
		var width := _scroll.get_h_scroll_bar().page
		if x < offset.x + 16.0 or x > offset.x + width - 16.0:
			offset.x = roundi(x - width * 0.5)
	_suspend_follow()
	_scroll_to(offset.x, offset.y)


func _reset_editor_view_anchor() -> void:
	_pending_entry_beat = -1.0
	_pending_editor_view.clear()
	_editor_reading_measure = -1


func _preserve_editor_view() -> void:
	if not fit_editor_sheet or not _pending_editor_view.is_empty(): return
	var scroll := Vector2(_scroll.scroll_horizontal, _scroll.scroll_vertical)
	if scroll == Vector2.ZERO: return
	var origin := scroll - _editor_paper.position
	# Repeated layouts keep the same measure even when a change moves it
	# from the start of a system to its middle. Navigation releases the anchor.
	var measure := _editor_reading_measure
	var region := _editor_paper.bar_region(measure)
	if not region.has_area() or region.end.y <= origin.y or region.position.y >= origin.y + _scroll.size.y:
		measure = _editor_paper.editor_measure_at_viewport(origin)
	if measure < 0: return
	_pending_editor_view = {
		"measure": measure,
		"offset": origin - _editor_paper.bar_region(measure).position,
		"scroll": scroll,
	}
	# A change can move systems between pages without changing the total height.
	_after_layout.call_deferred()


func _restore_editor_view() -> void:
	var saved := _pending_editor_view
	_pending_editor_view = {}
	_pending_offset = Vector2.INF
	_editor_reading_measure = int(saved.measure)
	var region := _editor_paper.bar_region(_editor_reading_measure)
	var scroll_target: Vector2 = saved.scroll
	if region.has_area():
		var target: Vector2 = region.position + saved.offset + _editor_paper.position
		if scroll_target.x > 0.0: scroll_target.x = target.x
		if scroll_target.y > 0.0: scroll_target.y = target.y
	_scroll_to(maxi(0, roundi(scroll_target.x)), maxi(0, roundi(scroll_target.y)))
	if _playing_bar >= 0: _follow_bar(_playing_bar)


func _resize_paper(anchor := Vector2.ZERO) -> void:
	var width := _scroll.size.x - _scroll.get_v_scroll_bar().get_combined_minimum_size().x
	%Mixer.custom_minimum_size.x = maxf(0.0, width)
	if fit_editor_sheet:
		var side_margin := clampf(width * 0.03, 10.0, 28.0)
		# Fit the reading surface at 100% without letting a wide window inflate the page.
		var reading_width := clampf((get_viewport_rect().size.y - 140.0) * 1.15, 480.0, 1000.0)
		width = minf(width - 2.0 * side_margin, reading_width)
	var paper_scale: float = width * _zoom_factor / %Paper.fit_width()
	if paper_scale <= 0 or is_equal_approx(paper_scale, %Paper.sheet_scale): return
	if not _mixer_expanded or _paper_scroll_top() >= 0.0:
		var offset := _pending_offset
		if offset == Vector2.INF:
			var paper_left: float = %Paper.position.x if fit_editor_sheet else 0.0
			offset = Vector2(_scroll.scroll_horizontal - paper_left, _paper_scroll_top())
		_pending_offset = (offset + anchor) * (paper_scale / %Paper.sheet_scale) - anchor
	%Paper.set_zoom(paper_scale)
	_playhead.queue_redraw()


func _after_layout() -> void:
	# Scroll limits reflect the new document size only after the container lays out.
	var bar := _scroll.get_v_scroll_bar()
	var content_height: float = %Content.get_combined_minimum_size().y
	var layout_ready := is_equal_approx(bar.max_value, maxf(content_height, bar.page))
	if layout_ready and (_pending_entry_beat >= 0.0 or not _pending_editor_view.is_empty()):
		var across := _scroll.get_h_scroll_bar()
		var content_width: float = %Content.get_combined_minimum_size().x
		if is_equal_approx(across.max_value, maxf(content_width, across.page)):
			if _pending_entry_beat < 0.0:
				_restore_editor_view()
			else:
				var index := _editor_paper.written_bar_at_beat(_pending_entry_beat)
				if index >= 0:
					var local_beat := _pending_entry_beat - _editor_paper.bar_start_beat(index)
					if local_beat < float(_editor_paper.bars[index].length_beats):
						_reveal_editor_note(index, local_beat)
	if layout_ready and _pending_editor_view.is_empty() and _pending_offset != Vector2.INF:
		var target := _pending_offset
		_pending_offset = Vector2.INF
		var paper_left: float = %Paper.position.x if fit_editor_sheet else 0.0
		_scroll_to(roundi(paper_left + target.x), ceili(%Paper.position.y + maxf(0.0, target.y)))
	if layout_ready and _pending_practice_bar >= 0:
		scroll_to_written_measure(_pending_practice_bar)
		_pending_practice_bar = -1
	_update_reading_position()


func _current_page() -> int:
	var bar := _scroll.get_v_scroll_bar()
	if _paper_scroll_top() > 0.0 and bar.value >= bar.max_value - bar.page - 1.0:
		return %Paper.page_row_start(maxi(0, %Paper.pages.size() - 1))
	return %Paper.page_at(_paper_scroll_top() + 0.5)


func _update_reading_position() -> void:
	var count: int = %Paper.pages.size()
	var page := _current_page()
	var last: int = mini(count, page + %Paper.pages_per_row)
	%Paper.set_visible_region(_paper_scroll_top(), _scroll.size.y)
	%Page.text = "%d–%d / %d" % [page + 1, last, count] if last > page + 1 else "%d / %d" % [last, count]
	%Previous.disabled = page <= 0
	%Next.disabled = last >= count
	_playhead.queue_redraw()


func _on_scroll_changed() -> void:
	if not _setting_scroll:
		if _pending_editor_view.is_empty() and _pending_offset == Vector2.INF: _editor_reading_measure = -1
		_suspend_follow()
	_update_reading_position()


func _scroll_to(scroll_x: int, scroll_y: int) -> void:
	_setting_scroll = true
	_scroll.scroll_horizontal = scroll_x
	_scroll.scroll_vertical = scroll_y
	_setting_scroll = false


func _suspend_follow() -> void:
	if _preview_active: _follow_delay.start()


func _turn_page(by: int) -> void:
	if %Paper.pages.is_empty(): return
	if fit_editor_sheet:
		_pending_offset = Vector2.INF
		_reset_editor_view_anchor()
	var columns: int = %Paper.pages_per_row
	var target := clampi(_current_page() + by * columns, 0, %Paper.page_row_start(%Paper.pages.size() - 1))
	_suspend_follow()
	_scroll_to(_scroll.scroll_horizontal, ceili(%Paper.position.y + %Paper.page_top(target)))


## Reveal a written measure without moving the transport selection.
func scroll_to_written_measure(bar: int) -> void:
	var region: Rect2 = %Paper.bar_region(bar)
	if not region.has_area(): return
	_scroll_to(_scroll.scroll_horizontal, maxi(0, roundi(%Paper.position.y + region.position.y - _scroll.size.y * 0.25)))


func _step_zoom(by: int) -> void:
	var steps := ZOOM_STEPS.duplicate()
	if by < 0: steps.reverse()
	for step: float in steps:
		if (step - _zoom_factor) * by > 0.0:
			_set_zoom(step, _scroll.size * 0.5)
			return


func _set_zoom(value: float, anchor: Vector2) -> void:
	var zoom := clampf(value, ZOOM_STEPS.front(), ZOOM_STEPS.back())
	if is_equal_approx(_zoom_factor, zoom): return
	_suspend_follow()
	_reset_editor_view_anchor()
	_zoom_factor = zoom
	_resize_paper(anchor)
	_refresh_controls()
	reading_preferences_changed.emit()


func _refresh_controls() -> void:
	var has_pages: bool = not %Paper.pages.is_empty()
	%Empty.visible = not has_pages and not fit_editor_sheet
	%Paper.visible = has_pages or fit_editor_sheet
	%PageTools.visible = has_pages or fit_editor_sheet or _fullscreen
	%Toolbar.visible = has_pages or _has_preview_audio or fit_editor_sheet or _fullscreen
	%PageLayout.visible = _fullscreen and has_pages
	%SinglePage.set_pressed_no_signal(%Paper.pages_per_row == 1)
	%TwoPages.set_pressed_no_signal(%Paper.pages_per_row == 2)
	_fullscreen_button.disabled = not has_pages and not _fullscreen
	%Zoom.text = Locale.percent(roundi(_zoom_factor * 100))
	%Smaller.disabled = not has_pages or is_equal_approx(_zoom_factor, ZOOM_STEPS.front())
	%Larger.disabled = not has_pages or is_equal_approx(_zoom_factor, ZOOM_STEPS.back())
	_update_reading_position()
	_refresh_transport_captions()


func _paper_point(scroll_position: Vector2) -> Vector2:
	return %Paper.get_global_transform().affine_inverse() * (_scroll.get_global_transform() * scroll_position)


func _dragging_loop() -> bool:
	return _loop_brackets != null and _loop_brackets.dragging()


func cancel_loop_drag() -> bool:
	if not _dragging_loop(): return false
	_cancel_pointer()
	return true


func _cancel_pointer() -> void:
	_press_position = Vector2.INF
	_end_selection_drag()


func _end_selection_drag() -> void:
	if _dragging_loop(): _loop_brackets.finish_drag(false)
	set_process(false)
	_drag_origin = {}
	_drag_endpoint = {}
	_drag_fraction = Vector2.ZERO


func _update_selection_drag(point: Vector2) -> void:
	var edge := Vector2(36, 36)
	var size_px := _scroll.size.max(edge * 2.0)
	_drag_point = point.clamp(Vector2.ONE, size_px - Vector2.ONE)
	_drag_velocity = (_drag_point - _drag_point.clamp(edge, size_px - edge)) * 16.0
	set_process(not _drag_velocity.is_zero_approx())
	_extend_drag()


func _extend_drag() -> void:
	if _dragging_loop():
		_loop_brackets.move_edge(_paper_point(_drag_point))
		return
	if _drag_origin.is_empty(): return
	var hit := _editor_paper.selection_hit(_paper_point(_drag_point), true)
	if hit.is_empty() or hit == _drag_endpoint: return
	_drag_endpoint = hit
	editor_drag_selected.emit(_drag_origin, hit)


func _process(delta: float) -> void:
	# Only active while a selection or loop edge is held at the viewport edge.
	if not is_visible_in_tree() or (not _dragging_loop() and (not _editor_surface_input or _drag_origin.is_empty())):
		_end_selection_drag()
		return
	_drag_fraction += _drag_velocity * minf(delta, 0.05)
	var pixels := Vector2i(_drag_fraction)
	if pixels == Vector2i.ZERO: return
	_drag_fraction -= Vector2(pixels)
	_suspend_follow()
	_scroll_to(_scroll.scroll_horizontal + pixels.x, _scroll.scroll_vertical + pixels.y)
	_extend_drag()


func _request_editor_context(point: Vector2, at: Vector2i) -> void:
	var bar := _editor_paper.bar_at_position(point) if point.is_finite() else -1
	var key := _editor_paper.authored_text_at(point) if point.is_finite() else ""
	if bar < 0:
		editor_context_requested.emit(-1, -1, 0.0, at, key, Callable())
		return
	_editor_reading_measure = bar
	var head := _editor_paper.selectable_head_at(point)
	var tab_edit := Callable()
	if head >= 0:
		var target := _editor_paper.editor_surface_target_at(point, false)
		if target.get("kind") == EditorPaper.TAB_HEAD and not target.get("rhythm_attack", false):
			tab_edit = _activate_editor_click.bind(point, true)
	editor_context_requested.emit(head, bar, _editor_paper.context_beat_at(point, bar), at, key, tab_edit)


func _on_scroll_input(event: InputEvent) -> void:
	if _dragging_loop():
		if event is InputEventMouseMotion and event.button_mask & MOUSE_BUTTON_MASK_LEFT:
			if _press_position.distance_to(event.position) > 3.0:
				_press_position = Vector2.INF
				_update_selection_drag(event.position)
		elif event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT and not event.pressed:
			# A fast release can arrive past the final coalesced motion event.
			# A plain click on a handle must never quantize an untouched loop.
			if _press_position.distance_to(event.position) > 3.0:
				_update_selection_drag(event.position)
			_loop_brackets.finish_drag(true)
			_cancel_pointer()
		_scroll.accept_event()
		return
	if _editor_surface_input and not _editor_surface_placing and event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_RIGHT:
		_scroll.accept_event()
		if event.pressed: return
		var point := _paper_point(event.position)
		var at: Vector2 = _scroll.get_global_transform_with_canvas() * event.position
		if not get_window().gui_embed_subwindows: at = Vector2(DisplayServer.mouse_get_position())
		_request_editor_context(point, Vector2i(at))
	elif event is InputEventMagnifyGesture:
		_set_zoom(_zoom_factor * event.factor, event.position)
		_scroll.accept_event()
	elif (allow_fullscreen and event is InputEventMouseButton and event.pressed and event.ctrl_pressed
			and event.button_index in [MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_DOWN]):
		# Some trackpads deliver a pinch as Ctrl+wheel instead of a magnify gesture.
		var direction := 1.0 if event.button_index == MOUSE_BUTTON_WHEEL_UP else -1.0
		var steps: float = event.factor if event.factor > 0.0 else 1.0
		_set_zoom(_zoom_factor * pow(1.15, direction * steps), event.position)
		_scroll.accept_event()
	elif event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
		var editing := _editor_paper != null and _editor_paper.selection_enabled
		if editing and _editor_surface_input and not _editor_surface_placing and (
				event.is_command_or_control_pressed() or (event.shift_pressed and not _editor_paper.marked_bars.is_empty())):
			_scroll.accept_event()
			if event.pressed:
				_cancel_pointer()
				var bar := _editor_paper.bar_at_position(_paper_point(event.position))
				if bar >= 0:
					_editor_reading_measure = bar
					editor_measure_selected.emit(bar, event.shift_pressed, event.is_command_or_control_pressed())
			return
		if event.pressed:
			_press_position = event.position
			_press_double = event.double_click
			_pressed_bar = -1 if editing else %Paper.bar_at_position(_paper_point(event.position))
			_end_selection_drag()
			if _loop_brackets != null and _loop_brackets.begin_drag(_paper_point(event.position)):
				grab_focus()
				_scroll.accept_event()
				return
			if editing and _editor_surface_input and not (_editor_surface_placing or event.shift_pressed or _press_double):
				_drag_origin = _editor_paper.selection_hit(_paper_point(event.position))
		elif not _drag_origin.is_empty() and _press_position.distance_to(event.position) > 6.0:
			_update_selection_drag(event.position)
			_cancel_pointer()
			_scroll.accept_event()
		elif _press_position != Vector2.INF:
			_end_selection_drag()
			var clicked := _press_position.distance_to(event.position) <= 6.0
			_press_position = Vector2.INF
			if not clicked: return
			var point := _paper_point(event.position)
			if authored_text_selected.has_connections():
				var text_key: String = %Paper.authored_text_at(point)
				if not text_key.is_empty():
					authored_text_selected.emit(text_key)
					_scroll.accept_event()
					return
			if editing:
				if event.shift_pressed and not _editor_surface_placing:
					var head := _editor_paper.selectable_head_at(point)
					if head < 0:
						var bar := _editor_paper.bar_at_position(point)
						var rest := _editor_paper.rest_beat_at(point, bar)
						if rest >= 0.0:
							editor_rest_selected.emit(bar, rest, true)
							_scroll.accept_event()
							return
						var first := _editor_paper.first_note_in_bar(bar)
						head = int(first.get("index", -1))
					if head >= 0:
						editor_selection_extended.emit(head)
						_scroll.accept_event()
				elif _activate_editor_click(point, _press_double): _scroll.accept_event()
			elif _pressed_bar >= 0 and _pressed_bar == %Paper.bar_at_position(point):
				_selected_bar = _pressed_bar
				if _editor_transport: grab_focus()
				_refresh_transport_captions()
				_playhead.queue_redraw()
				_scroll.accept_event()
	elif event is InputEventMouseMotion and event.button_mask & (MOUSE_BUTTON_MASK_LEFT | MOUSE_BUTTON_MASK_MIDDLE):
		if _press_position != Vector2.INF:
			if _press_position.distance_to(event.position) <= 6.0: return
			_press_position = Vector2.INF
		# Only a drag that starts on a note or rest selects. Blank paper and
		# middle-button drags keep the normal pan gesture, including at high zoom.
		if not _drag_origin.is_empty() and _editor_surface_input and event.button_mask & MOUSE_BUTTON_MASK_LEFT:
			_update_selection_drag(event.position)
			_scroll.accept_event()
			return
		if fit_editor_sheet:
			_pending_offset = Vector2.INF
			_reset_editor_view_anchor()
		_suspend_follow()
		_scroll_to(_scroll.scroll_horizontal - roundi(event.relative.x), _scroll.scroll_vertical - roundi(event.relative.y))
		_scroll.accept_event()
	elif event is InputEventMouseMotion and _editor_surface_placing:
		var point := _paper_point(event.position)
		if Rect2(Vector2.ZERO, _editor_paper.size).has_point(point):
			_editor_paper.update_editor_pointer(point)
	elif event is InputEventPanGesture or (event is InputEventMouseButton and event.pressed and
			event.button_index in [MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_DOWN, MOUSE_BUTTON_WHEEL_LEFT, MOUSE_BUTTON_WHEEL_RIGHT]):
		if fit_editor_sheet:
			_pending_offset = Vector2.INF
			_reset_editor_view_anchor()
		_suspend_follow()
	# Native ScrollContainer handles two-finger pan, momentum and wheel scrolling.


func _activate_editor_click(point: Vector2, double_click: bool) -> bool:
	if not _editor_surface_input: return _editor_paper.activate_selection_at(point)
	_editor_paper.update_editor_pointer(point)
	if not double_click and not _editor_surface_placing and _editor_paper.activate_fingering_choice_at(point):
		return true
	var target := _editor_paper.editor_surface_target_at(point, _editor_surface_placing)
	if target.is_empty(): return false
	var staff := int(target.kind) == EditorPaper.STAFF_HEAD
	var existing := int(target.head) >= 0
	_editor_reading_measure = int(target.bar)
	var action: String
	if _editor_surface_placing and target.get("rhythm_attack", false): return false
	if existing and not _editor_surface_placing:
		if not double_click or target.get("rhythm_attack", false):
			if staff and not target.get("rhythm_attack", false): editor_staff_note_selected.emit(target.head)
			else: editor_note_selected.emit(target.head)
			return true
		action = "pick_staff" if staff else "edit_tab"
	else:
		if double_click: return true
		action = "place_staff" if staff else "place_tab"
	target.position = get_global_transform().affine_inverse() * (
		_editor_paper.get_global_transform() * Vector2(target.paper_position))
	target.erase("kind")
	target.erase("rect")
	target.erase("paper_position")
	editor_surface_action.emit(action, target)
	return true
