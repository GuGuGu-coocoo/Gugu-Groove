extends Control

const AppIdentity = preload("res://scripts/app_identity.gd")
const Probe = preload("res://scripts/audio_probe.gd")
const CAPTURE_BUFFERS := [16, 32, 64, 128, 256, 512]
const InputDeviceConfig = preload("res://scripts/input_device_config.gd")
const Feel = preload("res://scripts/feel_lab.gd")
const Highway = preload("res://scripts/note_highway.gd")
const PerformanceStaff = preload("res://scripts/performance_staff.gd")
const Midi = preload("res://scripts/midi_chart.gd")
const Navigation = preload("res://scripts/note_navigation.gd")
const Metronome = preload("res://scripts/beat_metronome.gd")
const MetronomeMeterSettings = preload("res://scenes/metronome_meter_settings.tscn")
const MenuStringSound = preload("res://scripts/menu_string_sound.gd")
const BeatLights = preload("res://scripts/beat_lights.gd")
const Tuner = preload("res://scripts/tuner.gd")
const RecordingSession = preload("res://scripts/recording_session.gd")
const RECORDING_WORKER_MIN_NOTES := 256
# Full model vectors are recorded once in each take's native .events.jsonl.
const GAME_PITCH_NATIVE_ONLY_FIELDS := ["causal_model.logits"]
const GAME_PITCH_CLOCK_FIELDS := {"input_received_usec": "AudioProbe packet receipt", "received_usec": "game event timestamp after callbacks and before disk writes"}
const JazzBackground = preload("res://scenes/jazz_background_video.tscn")
const UIThemeLibrary = preload("res://scripts/ui_theme_library.gd")
const UITypography = preload("res://scripts/ui_typography.gd")
const StringBadge = preload("res://scripts/string_badge.gd")
const ButtonFeedback = preload("res://scripts/ui_button_feedback.gd")
const TransientScrollbars = preload("res://scripts/transient_scrollbars.gd")
const UISelection = preload("res://scripts/ui_selection.gd")
const GameProgress = preload("res://scenes/game_progress.tscn")
const PracticeBars = preload("res://scripts/practice_bars.gd")
const PracticeResultView = preload("res://scripts/practice_result_view.gd")
const PracticeControls = preload("res://scenes/practice_skip.tscn")
const CalibrationResults = preload("res://scenes/calibration_results.tscn")
const SessionPause = preload("res://scenes/session_pause.tscn")
const HomeLayout = preload("res://scenes/home_menu.tscn")
const NavigationButton = preload("res://scenes/navigation_button.tscn")
const NavigationHeader = preload("res://scenes/navigation_header.tscn")
const StableReadout = preload("res://scripts/stable_readout.gd")
const StatusNotice = preload("res://scenes/status_notice.tscn")
const AudioOutputSettings = preload("res://scenes/audio_output_settings.tscn")
const SettingsPage = preload("res://scenes/settings_page.tscn")
const OnboardingGuide = preload("res://scenes/onboarding_guide.tscn")
const ONBOARDING_SONG := "热身/空弦练习/空弦练习.mid"
const DEFAULT_SETTINGS_VOLUME := 0.5
const TIMING_TOLERANCE_PRESETS := [80.0, 100.0, 150.0]
const SongLibraryNavigation = preload("res://scenes/song_library_navigation.tscn")
const SongLibraryScene = preload("res://scenes/song_library.tscn")
const BpmSpinBox = preload("res://scripts/bpm_spin_box.gd")
const LibraryFileImport = preload("res://scripts/library_file_import.gd")
const ChartLibrary = preload("res://scripts/chart_library.gd")
const BackingPlayer = preload("res://scripts/backing_player.gd")
const AUDIO_LAB_PATH := "res://scenes/audio_lab.tscn"
const EffectsChain = preload("res://scripts/effects_chain.gd")
const NoiseFloorLearning = preload("res://scripts/noise_floor_learning.gd")
const LabInputReading = preload("res://scripts/lab_input_reading.gd")
const ChordFingerings = preload("res://scripts/chord_fingerings.gd")
const SongDetail = preload("res://scenes/song_detail.tscn")
const Instruments = preload("res://scripts/midi_instruments.gd")
const Career = preload("res://scripts/player_career.gd")
const SongLibraryRow = preload("res://scenes/song_library_row.tscn")
const PlayerCareerScene = preload("res://scenes/player_career.tscn")
const PlayerCornerScene = preload("res://scenes/player_corner.tscn")
const ENGLISH_TEXT = preload("res://locales/en.po")
const SONG_FOLDER := "res://songs"
const PRIVATE_PLAYTEST_ROOT := "user://private_playtest"
const NOTATION_MODES := ChartLibrary.NOTATION_MODES
const SCORE_SCROLL_MODES := ["fixed", "adaptive"]
const BACKGROUND_VIDEOS := ["jazz_bar", "rehearsal_studio"]
const NOTATION_ORDERS := ["staff_top", "tab_top"]
enum InteractionState { MENU, TESTING, PAUSED, EXIT_CONFIRM }
enum OnboardingStep { DEVICE, STRING_CONTROLS, TUNER, SONG, CALIBRATION, LAB, SETTINGS }
const BG := Color("17151a")
const PANEL := Color(0.065, 0.075, 0.095, 0.88)
const LINE := Color(0.56, 0.64, 0.74, 0.28)
const INK := Color("dedfdc")
const MUTED := Color("a9aeb5")
const BLUE := Color("a4bfd9")
const AMBER := Color("d5b286")
const INPUT_CLIP_HOLD_USEC := 1500000
# Largest supported approximate window; earlier saved offsets remain valid.
const MAX_SAVED_CALIBRATION_MS := 500.0
var probe: GuitarAudioProbe
var feel: GuitarFeelLab
var pages: Dictionary = {}
var current_page := "home"
var _input_clip_until_usec := 0
var pending_start := false
var pending_game := false
var header: HBoxContainer
var back_button: Button
var home_button: Button
var pause_button: Button
var page_title: Label
var notice: Label
var input_settings: Array[Dictionary] = []
var pitch_cards: Array[Dictionary] = []
var _lab_reading := LabInputReading.new()
var rate_select: OptionButton
var output_settings: VBoxContainer
var buffer_select: OptionButton
var window_select: OptionButton
var _default_input_format: Vector2i
var feel_tolerance: SpinBox
var feel_tolerance_preset: OptionButton
var settings_capture: Button
var game_highway: Control
var notation_mode := "tab"
var notation_order := "staff_top"
var score_scroll_mode := "fixed"
var score_scroll_select: OptionButton
var accept_song_notation := true
var hide_staff_string_colors := false
var accept_song_notation_switch: CheckBox
var notation_mode_select: OptionButton
var notation_order_select: OptionButton
var apply_calibration_button: Button
var calibration_results: Control
var calibration_result_apply: Button
var calibration_result_retry: Button
var settings_calibration_status: Label
var settings_clear_calibration: Button
var settings_manual_offset: SpinBox
var settings_apply_manual: Button
var calibration_store_path := "user://input_calibration.cfg"
var _calibration_profiles := ConfigFile.new()
var _calibration_result_key := ""
var _applied_result_start := -1
var _gate_dirty := false
var _gate_age := 0.0
var song_list: VBoxContainer
var library_status: Label
var song_info: Label
var song_info_card: VBoxContainer
var song_track: OptionButton
var song_start: Button
var detail_practice: Control
var pause_practice: Control
var wait_controls: HBoxContainer
var previous_note: Button
var skip_note: Button
var _practice_bars: Array[Dictionary] = []
var _practice_options: Dictionary = {}
var _playing_options: Dictionary = {}
var _pause_snapshot: Dictionary = {}
var song_track_info: Label
var selected_song: Dictionary = {}
var active_song: Dictionary = {}
var active_track: Dictionary = {}
var navigation: GuitarNoteNavigation
var note_control_enabled := true
var _restart_capture := false
var _capture_chords := false
var _capture_tuning := false
var _capture_extended_guitar := false
# Last start attempt; actual-rate telemetry never rewrites the requested value.
var _capture_rate_requested := 0
var _refresh_devices_pending := false
var _manual_input_uid := ""
var _reconnect_uid := ""
var _reconnect_channel := 0
var _input_interrupted := false
var home_start: Button
var exit_overlay: Control
var exit_confirm_button: Button
var exit_cancel_button: Button
var library_primary: Button
var library_next: Button
var library_previous: Button
var library_confirm: Button
var library_folder := SONG_FOLDER
var _library_collection := ""
var _library_root_selection := ""
var _library_cache: Dictionary = {}
var _library_queue: Array[String] = []
var _library_import_thread: Thread
var _library_import_path := ""
var _library_watch_thread: Thread
var _library_force_refresh := false
var _library_catalog: Variant = null
var _library_drop_errors: Array[String] = []
var _library_rows: Dictionary = {}
var _library_rendered_collection: Variant = null
var _chart_load_thread: Thread
var _chart_load_key: Array = []
var _chart_failed_key: Array = []
var _chart_load_pending_start := false
var _preview_note_source: Array = []
var _preview_note_plan: Dictionary = {}
var _preview_staff_source: Dictionary = {}
var _preview_staff_plan: Dictionary = {}
var _active_note_plan: Dictionary = {}
var _selected_catalog_song: Dictionary = {}
var _library_pending_open := ""
var _library_stamp := ""
var _library_watch_age := 0.0
var library_preview_title: Label
var library_info_card: VBoxContainer
var library_preview_kind: Label
var library_preview_info: Label
var interaction_state := InteractionState.MENU
var pause_overlay: Control
var pause_continue: Button
var pause_restart: Button
var pause_title: Label
var pause_result: Label
var pause_rating: VBoxContainer
var pause_percentage: Label
var pause_breakdown: Label
var game_hud: CenterContainer
var game_progress: ProgressBar
var game_score_value: Label
var game_combo_value: Label
var game_beat_lights: Control
var metronome: Node
var menu_string_sound: GuitarMenuStringSound
var _guitar_menu_activation := false
var _exit_pending := false
var metronome_switch: CheckBox
var metronome_meter_settings: Control
var settings_view: Control
var about_view: Control
var monitor_bar: HBoxContainer
var _monitor_footer: Control
var _game_monitor_layer: VBoxContainer
var _pause_monitor_volume_slot: CenterContainer
var _lab_monitor_slot: HBoxContainer
var effects_chain: EffectsChain
var noise_learning: RefCounted
var effects_editor: Control
var _lab_return_page := ""
var _lab_settings_return_page := ""
var _lab_started_capture := false
var monitor_switch: CheckBox
var _monitor_volume_rows: Array[HBoxContainer] = []
var _audio_level_handlers: Array[Callable] = []
var monitor_status_label: Label
var _settings_return_page := ""
var _onboarding_guide: Control
var _onboarding_library_explained := false
var _onboarding_step := -1
var _onboarding_auto_device := false
var _onboarding_scan_due := 0
var _onboarding_device_name := ""
var _onboarding_profile_prompted := false
var _onboarding_return_from_profile := false
var _pause_return_focus: Control
var _resume_needs_restart := false
var _restart_when_backing_ready := false
var settings_store_path := "user://app_settings.cfg"
var current_language := "zh_CN"
var language_select: OptionButton
var ui_style := "ticket"
var ui_font_family := ""
var ui_color_overrides: Dictionary = {}
var ui_style_select: OptionButton
var ui_font_field: LineEdit
var ui_text_scale := 1.0
var ui_text_scale_select: OptionButton
var window_mode := "windowed"
var window_mode_select: OptionButton
var background_video := "jazz_bar"
var _typography_pending := false
var _library_navigation_grid: GridContainer
var ui_color_buttons: Dictionary = {}
var home_menu: VBoxContainer
var _home_badge_placeholder: Texture2D
var _interface_settings := ConfigFile.new()
var _language_ready := false
var _library_count := 0
var _library_errors: Array = []
var calibration_readout_slot: Control
var calibration_info: VBoxContainer
var calibration_detail: Label
var calibration_record_status: Label
var recalibrate_button: Button
var diagnostic_record_switch: CheckBox
var diagnostic_settings_status: Label
var diagnostic_recordings_folder := "res://recordings"
var _private_playtest := false
var _diagnostic_wav_path := ""
var _game_recording: FileAccess
var _recording_initial_chart: Dictionary = {}
var _recording_header_thread: Thread
var _recording_queued_lines := PackedStringArray()
var _recording_active_acknowledged := false
var _recorded_transport_key: Array = []
var _last_recording: Dictionary = {}
var _recording_busy := false
var _analysis_jobs: Dictionary = {}
var _recovery_folders := PackedStringArray()
var _recovery_next := 0
var _recovery_thread: Thread
var _recovery_folder := ""
var _pending_recording_start := false
var _waiting_recording_path := ""
var _finalized_recordings: Dictionary = {}
var _recording_attempt
var _recording_owners: Dictionary = {}
var _recorded_target_ids: Dictionary = {}
var _session_reports_pending: Dictionary = {}
var song_bpm: SpinBox
var song_bpm_reset: Button
var pause_bpm: SpinBox
var calibration_bpm: SpinBox
var calibration_setup_bpm: SpinBox
var calibration_setup_detail: Control
var calibration_score_tabs: TabContainer
var calibration_bpm_reset: Button
var calibration_start: Button
var _selected_bpm := 60.0
var tuner: Control
var jazz_background: Control
var backing_player: GuitarBackingPlayer
var _audio_lab_texture_requests: Array[String] = []
var lab_tabs: TabContainer
var score_tabs: TabContainer
var score_preview: Control
var detail_mixer: GuitarSongTrackMixer
var detail_backing_panel: Control
var pause_mixer: GuitarSongTrackMixer
var backing_status: Label
var pause_backing_status: Label
var _mix_song_key := ""
var _mix_settings: Dictionary = {}
var _mix_overrides: Dictionary = {}
var _manual_practice_track_ids: Dictionary = {}
var _backing_pid := -1
var _backing_job_key := ""
var _backing_job_folder := ""
var _backing_ready_key := ""
var _backing_loading_key := ""
var _backing_preview_key := ""
var _backing_preview_alignment: Dictionary = {}
var _backing_error := ""
var _backing_failed_key := ""
var backing_cache_root := "user://backing_audio"
var _backing_generation := ""
var _backing_queue: Array[Dictionary] = []
var _backing_background_failures: Dictionary = {}
var _backing_alignment: Dictionary = {}
var player_store_root := ""
var career: PlayerCareer
var player_panel: Control
var player_corner: Control
var _player_return_focus: Control
var _pending_profile_import := ""


func _ready() -> void:
	var playtest_export := OS.has_feature(AppIdentity.WINDOWS_PLAYTEST)
	if playtest_export:
		library_folder = AppIdentity.file_path(SONG_FOLDER)
		OS.set_environment("PYTHONUTF8", "1")
	if playtest_export or "--private-playtest" in OS.get_cmdline_user_args():
		_configure_private_playtest()
	_warm_audio_lab_textures()
	if settings_store_path == "user://app_settings.cfg" and calibration_store_path == "user://input_calibration.cfg":
		var migration := AppIdentity.migrate_preferences()
		for message: String in migration.errors: push_warning(message)
	var fresh_settings := not FileAccess.file_exists(settings_store_path)
	_load_language()
	_apply_window_mode()
	if ui_style == "ticket": UIThemeLibrary.PanelGrain.prepare()
	_initialize_career()
	_calibration_profiles.load(calibration_store_path)
	_build_theme()
	feel = Feel.new()
	add_child(feel)
	backing_player = BackingPlayer.new()
	backing_player.controller = feel
	add_child(backing_player)
	backing_player.preview_changed.connect(_on_backing_preview_changed)
	metronome = Metronome.new()
	metronome.controller = feel
	metronome.playback_bus = backing_player.playback_bus()
	metronome.enabled = true
	menu_string_sound = MenuStringSound.new()
	add_child(menu_string_sound)
	get_tree().node_added.connect(_register_unmarked_button_sound)
	_build_ui()
	_apply_ui_theme(false)
	metronome.beat.connect(_on_metronome_beat)
	add_child(metronome)
	navigation = Navigation.new()
	navigation.direct_only = true
	probe = Probe.new()
	probe.set_monitor_volume(_stored_monitor_volume())
	probe.set_monitor_master_volume(_stored_audio_level("master_volume"))
	feel.probe = probe
	probe.devices_updated.connect(_on_devices)
	probe.frame_received.connect(_on_frame)
	probe.state_changed.connect(_on_state)
	probe.problem.connect(_problem)
	probe.pitch_received.connect(feel.handle_pitch)
	probe.public_onset_voice_received.connect(feel.handle_public_onset_voice)
	probe.score_points_received.connect(feel.handle_score_points)
	probe.pitch_received.connect(_handle_navigation_pitch)
	probe.pitch_received.connect(_on_selected_pitch)
	probe.recording_updated.connect(_on_recording)
	probe.monitor_status_changed.connect(_refresh_monitor_status)
	probe.effects_status_changed.connect(_refresh_effects_status)
	_apply_monitor_effects()
	_connect_performance_signals()
	add_child(probe)
	_show_page("home")
	if not career.error.is_empty(): _player_error(career.error)
	_recover_recording_reports()
	_set_text(get_window(), AppIdentity.DISPLAY_NAME, null, "title")
	_language_ready = true
	resized.connect(_queue_typography)
	_check_library_changes.call_deferred()
	get_window().focus_entered.connect(_check_library_changes)
	get_window().files_dropped.connect(_import_dropped_scores)
	_start_onboarding_if_needed(fresh_settings)


func _configure_private_playtest(data_root := PRIVATE_PLAYTEST_ROOT) -> void:
	_private_playtest = true
	note_control_enabled = false
	settings_store_path = data_root.path_join("app_settings.cfg")
	calibration_store_path = data_root.path_join("input_calibration.cfg")
	player_store_root = data_root.path_join("players")
	diagnostic_recordings_folder = data_root.path_join("recordings")


func _connect_performance_signals() -> void:
	feel.loop_round_completed.connect(_on_loop_round_completed)
	feel.judged.connect(_on_judged)
	feel.chord_voice_omitted.connect(_on_chord_voice_omitted)
	feel.completed.connect(_finish_career_attempt.bind("complete"))
	feel.changed.connect(_update_game)


func _load_language() -> void:
	_interface_settings.load(settings_store_path)
	_apply_interface_preferences()


func _apply_interface_preferences() -> void:
	var default_language := "zh_CN"
	if _private_playtest and OS.get_locale_language() != "zh":
		default_language = "en"
	var default_style := "clipboard" if _private_playtest else "ticket"
	var default_background := "rehearsal_studio" if _private_playtest else "jazz_bar"
	var saved := str(_interface_settings.get_value("interface", "language", default_language))
	var saved_style := str(_interface_settings.get_value("interface", "style", default_style))
	if saved_style == "skylight":
		saved_style = "pedalboard"
		_interface_settings.set_value("interface", "style", saved_style)
		if _interface_settings.save(settings_store_path) != OK:
			push_warning("Could not save the replacement interface style preference.")
	ui_style = saved_style if saved_style in UIThemeLibrary.STYLES else default_style
	_load_ui_colors()
	ui_font_family = str(_interface_settings.get_value("interface", "font_family", ""))
	ui_text_scale = clampf(float(_interface_settings.get_value("interface", "text_scale", 1.0)), 1.0, 1.5)
	window_mode = "fullscreen" if str(_interface_settings.get_value("interface", "window_mode", "windowed")) == "fullscreen" else "windowed"
	var saved_background := str(_interface_settings.get_value("interface", "background_video", default_background))
	background_video = saved_background if saved_background in BACKGROUND_VIDEOS else default_background
	var saved_notation := str(_interface_settings.get_value("interface", "notation_mode", "tab"))
	var saved_order := str(_interface_settings.get_value("interface", "notation_order", "staff_top"))
	notation_mode = saved_notation if saved_notation in NOTATION_MODES else "tab"
	notation_order = saved_order if saved_order in NOTATION_ORDERS else "staff_top"
	var saved_scroll := str(_interface_settings.get_value("interface", "score_scroll_mode", "fixed"))
	score_scroll_mode = saved_scroll if saved_scroll in SCORE_SCROLL_MODES else "fixed"
	accept_song_notation = bool(_interface_settings.get_value("interface", "accept_song_notation", true))
	hide_staff_string_colors = bool(_interface_settings.get_value("interface", "hide_staff_string_colors", false))
	current_language = "en" if saved.begins_with("en") else "zh_CN"
	TranslationServer.set_locale(current_language)


func set_language(locale: String) -> void:
	var selected := "en" if locale.begins_with("en") else "zh_CN"
	if selected == current_language: return
	current_language = selected
	TranslationServer.set_locale(current_language)
	_interface_settings.set_value("interface", "language", current_language)
	if _interface_settings.save(settings_store_path) != OK:
		push_warning("Could not save interface language preference.")
	_refresh_localized_ui()


func _notification(what: int) -> void:
	if what == NOTIFICATION_TRANSLATION_CHANGED and _language_ready:
		_refresh_localized_ui()


# Retain the original key and format arguments so a locale change updates the
# existing controls without rebuilding pages or touching audio/game state.
func _set_text(target: Object, source: String, values: Variant = null, property := "text") -> void:
	if target is Node and target.auto_translate_mode != Node.AUTO_TRANSLATE_MODE_DISABLED:
		target.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	var key := "i18n_" + property
	var previous: Dictionary = target.get_meta(key, {})
	var source_changed: bool = previous.get("source") != source or previous.get("values") != values
	if source_changed:
		target.set_meta(key, {"source": source, "values": values})
	var translated := tr(source)
	var display := translated % values if values != null else translated
	if property == "text" and target is Button and not target is OptionButton and not target is CheckBox:
		var song_row := target.has_meta("song") or target.has_meta("entry")
		var shortcut := 0 if song_row else _shortcut_number(display)
		_set_string_badge(target, shortcut)
		display = _without_shortcut(display, shortcut)
	var display_changed: bool = target.get(property) != display
	if display_changed: target.set(property, display)
	if property == "text" and target is Button and target.is_inside_tree() and (source_changed or display_changed):
		_fit_button_width(target)
		if target.has_node("_StateFeedback"): _style_action_button(target)


func _shortcut_number(text: String) -> int:
	for number in range(1, 7):
		for marker in ["%d弦" % number, "String %d" % number]:
			if text.begins_with(marker + " · ") or text.ends_with(" · " + marker) or text.ends_with(" / " + marker):
				return number
	return 0


func _without_shortcut(text: String, number: int) -> String:
	if number == 0: return text
	for marker: String in ["%d弦" % number, "String %d" % number]:
		var prefix: String = marker + " · "
		if text.begins_with(prefix): return text.substr(prefix.length()).strip_edges()
		for separator: String in [" · ", " / "]:
			var suffix: String = separator + marker
			if text.ends_with(suffix): return text.left(text.length() - suffix.length()).strip_edges()
	return text


func _set_string_badge(button: Button, number: int) -> void:
	var badge := button.get_node_or_null("StringBadge")
	if number <= 0:
		if badge != null: badge.hide()
		if button.has_meta("string_shortcut"): button.remove_meta("string_shortcut")
		if button.icon == _home_badge_placeholder: button.icon = null
		return
	button.set_meta("string_shortcut", number)
	if badge == null:
		badge = StringBadge.new()
		badge.name = "StringBadge"
		button.add_child(badge)
		button.resized.connect(func() -> void: _position_string_badge(button))
	badge.set_number(number)
	var is_home := is_instance_valid(home_menu) and button.get_parent() == home_menu
	badge.set_home_style(is_home)
	badge.show()
	if ui_style == "ticket" and button.theme_type_variation not in ["SettingsButton", "OnboardingPrimary"]:
		button.icon = null
		_position_string_badge(button)
		return
	if is_home:
		if ui_style == "vinyl" or home_menu.uses_rehearsal_layout():
			button.icon = null
			_position_string_badge(button)
			return
		if _home_badge_placeholder == null:
			var img := Image.create(80, 44, false, Image.FORMAT_RGBA8)
			img.fill(Color.TRANSPARENT)
			_home_badge_placeholder = ImageTexture.create_from_image(img)
		button.icon = _home_badge_placeholder
	else:
		button.icon = null
	_position_string_badge(button)


func _position_string_badge(button: Button) -> void:
	var badge := button.get_node_or_null("StringBadge")
	if badge == null: return
	var is_home := is_instance_valid(home_menu) and button.get_parent() == home_menu
	if is_home and home_menu.uses_rehearsal_layout():
		home_menu.position_rehearsal_badge(button, badge)
		return
	var diameter := button.size.y * 0.616 + 2.0
	var reference_scale: float = home_menu._reference_scale() if is_home else 1.0
	if is_home:
		# Every home theme uses the same 72px reference-row proportion.
		diameter = 72.0 * 0.616 * reference_scale + 2.0
	if ui_style == "ticket" and button.theme_type_variation not in ["SettingsButton", "OnboardingPrimary"]:
		diameter = UIThemeLibrary.ticket_badge_diameter(button.size)
	var left := 12.0
	if is_home and ui_style == "vinyl":
		left = 36.0 - diameter * 0.5
	var center_y: float = home_menu.content_center_y(button) if is_home else button.size.y * 0.5
	badge.position = Vector2(left, maxf(0, center_y - diameter * 0.5))
	badge.custom_minimum_size = Vector2(diameter, diameter)
	badge.size = Vector2(diameter, diameter)
	if is_home and ui_style == "staff":
		badge.position.x = 33.0 * reference_scale - diameter * 0.5
	if ui_style == "ticket" and button.theme_type_variation not in ["SettingsButton", "OnboardingPrimary"]:
		var geometry := UIThemeLibrary.ticket_button_geometry(button.size, diameter)
		badge.position = Vector2(geometry.badge_center_x - diameter * 0.5, geometry.center_y - diameter * 0.5)


func _set_item_text(option: OptionButton, index: int, source: String, values: Variant = null) -> void:
	var items: Dictionary = option.get_meta("i18n_items", {})
	items[index] = {"source": source, "values": values}
	option.set_meta("i18n_items", items)
	var translated := tr(source)
	option.set_item_text(index, translated % values if values != null else translated)
	if option.is_inside_tree(): _fit_button_width(option)


func _english_text(source: String, values: Variant = null) -> String:
	var translated := String(ENGLISH_TEXT.get_message(source))
	if translated.is_empty(): translated = source
	return translated % values if values != null else translated


func _button_captions(button: Button) -> Array[String]:
	var captions: Array[String] = []
	var song_row := button.has_meta("song") or button.has_meta("entry")
	for caption in _button_captions_with_shortcuts(button):
		captions.append(caption if song_row else _without_shortcut(caption, _shortcut_number(caption)))
	return captions


func _button_captions_with_shortcuts(button: Button) -> Array[String]:
	var captions: Array[String] = []
	if button is OptionButton:
		if button == song_track:
			for index in range(button.item_count):
				var track: Dictionary = button.get_item_metadata(index)
				if _is_generic_guitar_track(track):
					var guitar_name := Instruments.part_name_source(track)
					captions.append(guitar_name)
					captions.append(_english_text(guitar_name))
					continue
				var track_name := Instruments.part_name_source(track)
				var english_name := _english_text(track_name)
				if str(selected_song.get("format", "")) in ["guitar_pro", "musicxml", "midi"]:
					var instrument_key := Instruments.source_name(track)
					captions.append(track_name + " · " + instrument_key)
					captions.append(english_name + " · " + _english_text(instrument_key))
					continue
				var suffix := "" if bool(track.get("playable", false)) else "（暂不支持）"
				captions.append(track_name + suffix)
				captions.append(english_name + _english_text(suffix))
			return captions
		var items: Dictionary = button.get_meta("i18n_items", {})
		for index in range(button.item_count):
			var item_entry: Dictionary = items.get(index, {"source": button.get_item_text(index), "values": null})
			var item_source := str(item_entry["source"])
			var item_values: Variant = item_entry["values"]
			captions.append(item_source % item_values if item_values != null else item_source)
			captions.append(_english_text(item_source, item_values))
		return captions
	if button.has_meta("song"):
		var song: Dictionary = button.get_meta("song")
		var title := str(song.get("metadata", {}).get("title", song.get("title", "")))
		var english_title := _english_text(title) if _is_bundled_song(song) and not song.get("metadata", {}).has("title") else title
		return [_song_row_caption(song, title), _song_row_caption(song, english_title)]
	var entry: Dictionary = button.get_meta("i18n_text", {"source": button.text, "values": null})
	var source := str(entry["source"])
	var values: Variant = entry["values"]
	captions.assign([source % values if values != null else source, _english_text(source, values)])
	for variant: String in button.get_meta("layout_caption_variants", []):
		captions.append(variant)
		captions.append(_english_text(variant))
	return captions


func _button_width(button: Button) -> float:
	if button.get_parent() == home_menu and ui_style == "vinyl": return 260.0
	var font := button.get_theme_font("font")
	var font_size := button.get_theme_font_size("font_size")
	var text_width := 0.0
	for caption in _button_captions(button):
		caption = _without_shortcut(caption, _shortcut_number(caption))
		for line in caption.split("\n"):
			text_width = maxf(text_width, font.get_string_size(line, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size).x)
	var padding := button.get_theme_stylebox("normal").get_minimum_size().x
	if button is OptionButton:
		# OptionButton reserves an internal arrow margin as well as the arrow.
		padding += button.get_theme_icon("arrow").get_width() * 2 + button.get_theme_constant("h_separation")
	elif button is CheckBox:
		padding += button.get_theme_icon("checked").get_width() + button.get_theme_constant("h_separation")
	elif button.icon != null:
		padding += button.icon.get_width() + button.get_theme_constant("h_separation")
	return ceilf(text_width + padding + 2)


func _fit_button_width(button: Button) -> void:
	if button is ColorPickerButton: return
	if bool(button.get_meta("layout_owned_width", false)): return
	var parent := button.get_parent()
	if parent != null and parent.has_meta("button_group_alignment"):
		_align_menu_buttons(parent)
		return
	var width := _button_width(button)
	if not is_equal_approx(button.custom_minimum_size.x, width): button.custom_minimum_size.x = width
	if button is CheckBox or button is OptionButton:
		button.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN


func _align_menu_buttons(parent: Node) -> void:
	if parent == home_menu and home_menu.uses_rehearsal_layout():
		home_menu._queue_layout()
		return
	var buttons: Array[Button] = []
	var width := 0.0
	for child in parent.get_children():
		if child is Button and not child is OptionButton and not child is CheckBox and not child.is_queued_for_deletion():
			buttons.append(child)
			width = maxf(width, _button_width(child))
	width = maxf(width, float(parent.get_meta("button_group_min_width", 0.0)))
	for button in buttons:
		# Measure each caption independently, then apply the group maximum once;
		# unchanged state updates never shrink and re-expand an aligned column.
		if not is_equal_approx(button.custom_minimum_size.x, width): button.custom_minimum_size.x = width
		button.size_flags_horizontal = int(parent.get_meta("button_group_alignment"))
		button.alignment = HORIZONTAL_ALIGNMENT_LEFT if parent == home_menu and ui_style == "staff" else HORIZONTAL_ALIGNMENT_CENTER


func _refresh_button_widths(node: Node) -> void:
	if node is Button:
		if node.has_meta("string_shortcut"): _set_string_badge(node, int(node.get_meta("string_shortcut")))
		_fit_button_width(node)
	for child in node.get_children(): _refresh_button_widths(child)
	if node == self:
		_style_pause_controls()
		if is_instance_valid(home_menu): _align_menu_buttons.call_deferred(home_menu)


func _refresh_control_language(node: Node) -> void:
	for property: String in ["text", "tooltip_text", "accessibility_name", "placeholder_text", "prefix", "title"]:
		var key := "i18n_" + property
		if node.has_meta(key):
			var entry: Dictionary = node.get_meta(key)
			_set_text(node, str(entry["source"]), entry["values"], property)
	if node is OptionButton:
		var items: Dictionary = node.get_meta("i18n_items", {})
		for index: int in items:
			if index < node.item_count:
				var entry: Dictionary = items[index]
				_set_item_text(node, index, str(entry["source"]), entry["values"])
	for child in node.get_children(): _refresh_control_language(child)


func _refresh_tab_titles() -> void:
	for tabs: TabContainer in [score_tabs, calibration_score_tabs, lab_tabs]:
		if not is_instance_valid(tabs): continue
		for i in tabs.get_tab_count():
			tabs.set_tab_title(i, tr(str(tabs.get_tab_control(i).name)))


func _refresh_localized_ui() -> void:
	_refresh_tab_titles()
	_refresh_control_language(self)
	_set_text(get_window(), AppIdentity.DISPLAY_NAME, null, "title")
	if is_instance_valid(language_select): language_select.select(1 if current_language == "en" else 0)
	_refresh_library_captions()
	_update_library_status()
	_refresh_library_preview_text()
	_sync_onboarding_guide()
	if not selected_song.is_empty():
		_refresh_track_captions()
		_update_song_info()
	_update_calibration_info()
	if is_instance_valid(probe):
		_set_button_caption(settings_capture, "停止采集" if probe.state == "running" else ("重新连接" if probe.can_retry_capture() else "启动采集"))
		_refresh_input_labels(probe.last_frame, false)
	_update_game()
	_update_note_button_labels()
	if is_instance_valid(output_settings): output_settings.refresh_translation()
	if is_instance_valid(settings_view): settings_view.refresh_translation()
	if is_instance_valid(about_view): about_view.refresh_translation()
	_sync_mixer_tracks()
	_update_backing_status()
	_style_home_typography()
	_apply_typography()
	_refresh_button_widths(self)
	_refresh_player_ui(false)
	game_highway.queue_redraw()


func _song_title(song: Dictionary) -> String:
	if song.get("metadata", {}).has("title"): return song.metadata.title
	var title := str(song.get("title", "曲目信息"))
	return tr(title) if _is_bundled_song(song) else title


func _is_bundled_song(song: Dictionary) -> bool:
	return AppIdentity.project_path(str(song.get("path", ""))) in [
		"res://songs/热身/空弦练习/空弦练习.mid",
		"res://songs/热身/爬格子_全指板/爬格子_全指板.mid",
		"res://songs/热身/爬格子_1234组合_1至12把位/爬格子_1234组合_1至12把位.mid",
	]


func _song_row_caption(song: Dictionary, title: String) -> String:
	var author := str(ChartLibrary.song_info(song).get("author", ""))
	return title if author.is_empty() else title + "\n" + author


func _refresh_library_captions(only_button: Button = null) -> void:
	if not is_instance_valid(song_list): return
	var bests := {}
	if career != null:
		for record: Dictionary in career.active_stats().best_by_song:
			bests[str(record.song_id)] = Career.primary_rating(record)
	var accent: Color = _ui_colors().accent
	for child: Button in ([only_button] if only_button != null else _library_rows.values()):
		var best_result := child.get_node_or_null("BestResult") as Label
		if best_result != null:
			best_result.visible = child.get_meta("entry", {}).get("kind", "") == "song"
			var rating := float(bests.get(str(child.get_meta("song_id", "")), -1.0))
			var caption := "%.1f%%" % rating if rating >= 0.0 else "—"
			if best_result.text != caption: best_result.text = caption
			if best_result.get_theme_color("font_color") != accent:
				best_result.add_theme_color_override("font_color", accent)
		if child.has_meta("song"):
			var song: Dictionary = child.get_meta("song")
			_set_text(child, "%s", _song_row_caption(song, _song_title(song)))
		elif child.get_meta("entry", {}).get("kind", "") == "collection":
			var entry: Dictionary = child.get_meta("entry")
			_set_text(child, "%s\n曲集 · %d 首曲目", [entry.title, entry.files.size()])
		else:
			_set_text(child, "%s", child.get_meta("entry", {}).get("title", ""))


func _is_generic_guitar_track(track: Dictionary) -> bool:
	# A generic part name identifies the playable instrument; its backing GM
	# timbre does not restrict the guitar the player uses. Keep authored names.
	return Instruments.is_guitar_track(track) \
		and Instruments.part_name_source(track) in ["吉他", "吉他1", "吉他2"]


func _refresh_track_captions() -> void:
	for index in range(song_track.item_count):
		var track: Dictionary = song_track.get_item_metadata(index)
		if _is_generic_guitar_track(track):
			_set_item_text(song_track, index, Instruments.part_name_source(track))
			continue
		var track_name := Instruments.part_name(track)
		if _is_bundled_song(selected_song):
			track_name = tr(track_name)
		if str(selected_song.get("format", "")) in ["guitar_pro", "musicxml", "midi"]:
			_set_item_text(song_track, index, "%s · %s", [track_name, Instruments.track_name(track)])
		else:
			_set_item_text(song_track, index, "%s%s", [track_name, "" if bool(track.get("playable", false)) else tr("（暂不支持）")])

	_refresh_score_preview()


func _refresh_score_preview() -> void:
	var track := _selected_song_track()
	var loading := false
	if _needs_chart_load(track) and current_page == "song_detail":
		var key := _chart_key(track)
		loading = key != _chart_failed_key and _begin_chart_load(track)
		if loading: track = {}
	elif current_page == "song_detail" and _chart_load_thread == null and not track.get("notes", []).is_empty() \
			and not is_same(track, _preview_staff_source) and _song_notation_mode(selected_song) != "tab":
		# An already loaded paper score stays visible while playback notation warms up.
		_begin_chart_load(track, true)
	score_preview.set_score_loading(loading)
	if not track.is_empty():
		# Practice tempo and translated titles belong only to the preview.
		track = track.duplicate()
		track["score_bpm"] = track.get("score_bpm", track.get("bpm", 60))
		track["bpm"] = _selected_bpm
	var song := selected_song.duplicate()
	song["title"] = _song_title(selected_song)
	var info := ChartLibrary.song_info(selected_song)
	if info.has("author"): song["composer"] = info.author
	if info.has("artist"): song["artist"] = info.artist
	if info.has("album"): song["album"] = info.album
	if _is_bundled_song(song) and track.has("name"): track["name"] = tr(str(track["name"]))
	score_preview.set_score(song, track)


func _process(delta: float) -> void:
	_poll_onboarding_input()
	_poll_recording_header()
	_poll_library_import()
	_poll_chart_load()
	_poll_library_watch()
	_library_watch_age += delta
	if _library_watch_age >= 1.0 and current_page in ["home", "songs", "song_detail"]:
		_library_watch_age = 0.0
		_check_library_changes()
	_poll_backing_preparation()
	if current_page == "song_detail" and interaction_state != InteractionState.PAUSED:
		score_preview.set_playback_position(backing_player.preview_position_seconds())
	var lamp_width := get_viewport_rect().size.x / 7.0
	if not is_equal_approx(game_beat_lights.custom_minimum_size.x, lamp_width): game_beat_lights.custom_minimum_size.x = lamp_width
	game_beat_lights.set_beat(int(metronome.beat_index), float(metronome.visual_strength()), metronome.beat_count)
	if _gate_dirty:
		_gate_age += delta
		if _gate_age >= 0.15:
			_gate_dirty = false
			if probe.state == "running": probe.configure_gates(_gate_settings())
	if current_page == "latency": _sync_denoise_capture_access()
	if current_page in ["game", "calibration"]:
		_update_game_progress()
		_write_recording_targets()
		if interaction_state == InteractionState.TESTING and feel.phase == "complete":
			_stop_diagnostic_recording("complete")
			_set_interaction_state(InteractionState.MENU)
	_update_recording_analysis_status()
	var input_ready := feel.capture_active and not feel.calibrating
	navigation.enabled = _note_navigation_ready()
	if pause_overlay.visible: _update_pause_actions(input_ready)
	pause_button.disabled = not input_ready or (current_page in ["game", "calibration"] and not feel.follow_active)


func _input(event: InputEvent) -> void:
	if not event is InputEventKey or not event.pressed or event.echo: return
	if is_instance_valid(player_panel) and player_panel.visible: return
	if is_instance_valid(effects_editor) and effects_editor.has_open_dialog(): return
	var escape: bool = event.keycode == KEY_ESCAPE or event.physical_keycode == KEY_ESCAPE
	var space: bool = event.keycode == KEY_SPACE or event.physical_keycode == KEY_SPACE
	if interaction_state == InteractionState.EXIT_CONFIRM:
		if escape:
			_cancel_exit()
			if interaction_state != InteractionState.EXIT_CONFIRM and is_instance_valid(menu_string_sound): menu_string_sound.play_soft()
		else: return
		get_viewport().set_input_as_handled()
		return
	if not escape and not space: return
	if space and current_page == "latency" and interaction_state == InteractionState.TESTING and get_viewport().gui_get_focus_owner() is LineEdit:
		return # Allow spaces while entering a chord name.
	if current_page == "home": return
	if space and current_page not in ["game", "calibration", "latency", "tuner"]: return
	if current_page == "game" and feel.phase == "complete":
		get_viewport().set_input_as_handled()
		return
	var previous_state := interaction_state
	if interaction_state == InteractionState.PAUSED: _continue_session()
	elif escape or interaction_state == InteractionState.TESTING: _pause_test()
	else: return
	if interaction_state != previous_state and is_instance_valid(menu_string_sound): menu_string_sound.play_soft()
	get_viewport().set_input_as_handled()


func _style(fill: Color, border := Color.TRANSPARENT, radius := 14, padding := 20) -> StyleBoxFlat:
	var box := StyleBoxFlat.new()
	box.bg_color = fill
	box.border_color = border
	box.set_border_width_all(1)
	box.set_corner_radius_all(radius)
	box.content_margin_left = padding
	box.content_margin_right = padding
	box.content_margin_top = padding
	box.content_margin_bottom = padding
	return box


func _build_theme() -> void:
	var font := SystemFont.new()
	var names := PackedStringArray()
	if not ui_font_family.is_empty(): names.append(ui_font_family)
	names.append_array(PackedStringArray(["Heiti SC", "PingFang SC", "Helvetica Neue"]))
	font.font_names = names
	theme = UIThemeLibrary.build_theme(ui_style, font, ui_color_overrides)


func _load_ui_colors() -> void:
	ui_color_overrides = {}
	for role in ["ink", "accent", "panel"]:
		var section := "ui_colors_" + ui_style
		if _interface_settings.has_section_key(section, role):
			var value: Variant = _interface_settings.get_value(section, role)
			if value is Color: ui_color_overrides[role] = value


func _ui_colors() -> Dictionary:
	return UIThemeLibrary.resolved_palette(ui_style, ui_color_overrides)


func set_ui_style(style_id: String) -> void:
	if style_id not in UIThemeLibrary.STYLES: return
	ui_style = style_id
	_load_ui_colors()
	_interface_settings.set_value("interface", "style", ui_style)
	if _interface_settings.save(settings_store_path) != OK:
		push_warning("Could not save interface style preference.")
	_apply_ui_theme()


func set_ui_color(role: String, color: Color) -> void:
	if role not in ["ink", "accent", "panel"]: return
	ui_color_overrides[role] = color
	_interface_settings.set_value("ui_colors_" + ui_style, role, color)
	if _interface_settings.save(settings_store_path) != OK:
		push_warning("Could not save interface colors.")
	_apply_ui_theme()


func reset_ui_colors() -> void:
	for role in ["ink", "accent", "panel"]:
		if _interface_settings.has_section_key("ui_colors_" + ui_style, role):
			_interface_settings.erase_section_key("ui_colors_" + ui_style, role)
	ui_color_overrides = {}
	if _interface_settings.save(settings_store_path) != OK:
		push_warning("Could not save interface colors.")
	_apply_ui_theme()


func set_ui_font_family(family: String) -> void:
	ui_font_family = family.strip_edges()
	_interface_settings.set_value("interface", "font_family", ui_font_family)
	if _interface_settings.save(settings_store_path) != OK:
		push_warning("Could not save interface font preference.")
	_apply_ui_theme()


func set_ui_text_scale(value: float) -> void:
	ui_text_scale = clampf(value, 1.0, 1.5) if is_finite(value) else 1.0
	_interface_settings.set_value("interface", "text_scale", ui_text_scale)
	if _interface_settings.save(settings_store_path) != OK: push_warning("Could not save text size preference.")
	if is_instance_valid(ui_text_scale_select):
		ui_text_scale_select.select(UITypography.USER_SCALES.find(ui_text_scale) if ui_text_scale in UITypography.USER_SCALES else 0)
	_apply_typography()
	if _onboarding_visible(): _sync_onboarding_guide()


func set_window_mode(mode: String) -> void:
	window_mode = "fullscreen" if mode == "fullscreen" else "windowed"
	_interface_settings.set_value("interface", "window_mode", window_mode)
	if _interface_settings.save(settings_store_path) != OK:
		push_warning("Could not save window mode preference.")
	if is_instance_valid(window_mode_select): window_mode_select.select(1 if window_mode == "fullscreen" else 0)
	_apply_window_mode()


func _apply_window_mode() -> void:
	# Windowed keeps the existing maximized-window default; fullscreen uses
	# the platform's regular fullscreen mode rather than exclusive fullscreen.
	get_window().mode = Window.MODE_FULLSCREEN if window_mode == "fullscreen" else Window.MODE_MAXIMIZED


func _on_background_video_selected(index: int) -> void:
	background_video = BACKGROUND_VIDEOS[index]
	jazz_background.set_background_choice(background_video)
	_interface_settings.set_value("interface", "background_video", background_video)
	if _interface_settings.save(settings_store_path) != OK:
		push_warning("Could not save background video preference.")


func _role_size(role: String) -> int:
	return UITypography.size(StringName(role), get_viewport_rect().size, ui_text_scale)


func _queue_typography() -> void:
	if _typography_pending: return
	_typography_pending = true
	_apply_typography.call_deferred()


func _apply_typography() -> void:
	_typography_pending = false
	var chord_size := _role_size("caption")
	for variation: StringName in [&"ChordLabel", &"ChordLink"]:
		if theme.get_font_size("font_size", variation) != chord_size:
			theme.set_font_size("font_size", variation, chord_size)
	_apply_font_roles(self)
	_refresh_button_widths(self)
	if is_instance_valid(home_menu):
		home_menu.set_rehearsal_typography(ui_text_scale, ui_font_family.is_empty())
	_update_library_navigation_columns()
	if is_instance_valid(settings_view): settings_view.align_fields()


func _update_library_navigation_columns() -> void:
	if is_instance_valid(_library_navigation_grid):
		var widest := 0.0
		for button in _library_navigation_grid.get_children():
			if button is Button: widest = maxf(widest, _button_width(button))
		var available := (_library_navigation_grid.get_parent() as Control).size.x
		var columns := clampi(floori((available + 12.0) / maxf(widest + 12.0, 1.0)), 1, 3)
		_library_navigation_grid.columns = columns


func _apply_font_roles(node: Node) -> void:
	if node.has_meta("font_role") and node is Control:
		var role := str(node.get_meta("font_role"))
		var role_size := _role_size(role)
		if node.get_theme_font_size("font_size") != role_size: node.add_theme_font_size_override("font_size", role_size)
		if node is RichTextLabel:
			for font_role in ["normal", "bold", "italics", "bold_italics", "mono"]:
				if node.get_theme_font_size(font_role + "_font_size") != role_size:
					node.add_theme_font_size_override(font_role + "_font_size", role_size)
				if node.get_theme_font(font_role + "_font") != theme.default_font:
					node.add_theme_font_override(font_role + "_font", theme.default_font)
		elif node is Label:
			node.add_theme_constant_override("line_spacing", UITypography.line_spacing(StringName(role), get_viewport_rect().size, ui_text_scale))
			if node.name == "Value":
				node.custom_minimum_size.x = ceilf(node.get_theme_font("font").get_string_size("100%", HORIZONTAL_ALIGNMENT_LEFT, -1, role_size).x) + 4
		elif node is OptionButton:
			node.get_popup().add_theme_font_size_override("font_size", role_size)
			if node == ui_text_scale_select: node.custom_minimum_size.x = _button_width(node)
			if node == ui_style_select: node.custom_minimum_size.x = maxf(235.0, _button_width(node))
			if node == buffer_select:
				var buffer_option: OptionButton = node
				var caption := tr("%d 采样点 · %.2f ms") % [CAPTURE_BUFFERS.back(), 64.0]
				var caption_width := buffer_option.get_theme_font("font").get_string_size(caption, HORIZONTAL_ALIGNMENT_LEFT, -1, role_size).x
				var insets := buffer_option.get_theme_stylebox("normal").get_minimum_size().x
				var arrow_space := 2.0 * buffer_option.get_theme_icon("arrow").get_width() + buffer_option.get_theme_constant("h_separation")
				buffer_option.custom_minimum_size.x = ceilf(caption_width + insets + arrow_space + 8.0)
			if node == rate_select:
				var font_height: float = node.get_theme_font("font").get_height(role_size)
				var padding: float = node.get_theme_stylebox("normal").get_minimum_size().y
				node.custom_minimum_size.y = maxf(48.0, ceilf(font_height + padding + 4.0))
		elif node is SpinBox:
			node.get_line_edit().add_theme_font_size_override("font_size", role_size)
		elif node is Button:
			var lines := 2 if role == "list" else 1
			if not bool(node.get_meta("layout_owned_height", false)):
				node.custom_minimum_size.y = UITypography.row_height(StringName(role), lines, get_viewport_rect().size, ui_text_scale)
			_style_action_button(node)
	for child in node.get_children(): _apply_font_roles(child)


func _apply_ui_theme(rebuild := true) -> void:
	if rebuild: _build_theme()
	_apply_ui_colors(self)
	if is_instance_valid(tuner): tuner.set_ui_font(theme.default_font)
	if is_instance_valid(game_highway): game_highway.set_ui_font(theme.default_font)
	if is_instance_valid(home_menu):
		home_menu.custom_minimum_size.x = 1000 if ui_style == "vinyl" else 500
		home_menu.set_meta("button_group_min_width", {"ticket": 443.0, "vinyl": 260.0, "staff": 488.0}.get(ui_style, 390.0))
		home_menu.set("style_id", ui_style)
		for button in home_menu.get_children():
			if button is Button: _set_string_badge(button, int(button.get_meta("string_shortcut", 0)))
	if is_instance_valid(ui_style_select):
		ui_style_select.select(UIThemeLibrary.STYLES.find(ui_style))
	for role in ui_color_buttons:
		ui_color_buttons[role].color = _ui_colors()[role]
	_style_home_typography()
	_style_calibration_results()
	_apply_typography()
	_refresh_player_ui()
	if _onboarding_visible(): _sync_onboarding_guide()


func _style_home_typography() -> void:
	if not is_instance_valid(home_menu): return
	# Keep old font resources alive until all affected text caches have been
	# invalidated by the overrides below.
	var previous_fonts: Array[Font] = []
	for button in home_menu._buttons():
		previous_fonts.append(button.get_theme_font("font"))
		var font_size := maxi(1, floori((20.0 if ui_style == "vinyl" else 24.0) * home_menu._reference_scale()))
		if current_language == "en":
			var caption_font := FontVariation.new()
			caption_font.base_font = theme.default_font
			caption_font.spacing_glyph = {"ticket": 1, "vinyl": 0, "staff": 1}.get(ui_style, 0)
			button.add_theme_font_override("font", caption_font)
		else:
			button.remove_theme_font_override("font")
		button.add_theme_font_size_override("font_size", font_size)
		if ui_style == "staff": button.add_theme_constant_override("h_separation", 1)
		elif ui_style != "vinyl": button.remove_theme_constant_override("h_separation")
		home_menu.apply_caption_color(button, smoothstep(0.0, 1.0, float(button.get_meta("selection_progress", 0.0))))
	home_menu._queue_ticket_refresh()
	if home_menu.uses_rehearsal_layout(): home_menu._queue_layout()


func _apply_ui_colors(node: Node, colors: Dictionary = {}) -> void:
	if colors.is_empty(): colors = _ui_colors()
	if node is Label and node.has_meta("ui_color_role"):
		node.add_theme_color_override("font_color", colors[str(node.get_meta("ui_color_role"))])
	elif node is RichTextLabel and node.has_meta("ui_color_role"):
		node.add_theme_color_override("default_color", colors[str(node.get_meta("ui_color_role"))])
	if node is PanelContainer and node.has_meta("ui_panel"):
		var panel_style: StyleBox = UIThemeLibrary.settings_panel_style(ui_style, ui_color_overrides) if node.has_meta("settings_panel") else UIThemeLibrary.panel_style(ui_style, ui_color_overrides)
		if node.has_meta("pause_panel"):
			panel_style = UIThemeLibrary.pause_panel_style(ui_style, ui_color_overrides, node.has_meta("translucent_pause_panel"))
		if node.has_meta("onboarding_surface") and ui_style in ["ticket", "staff", "vinyl"]:
			panel_style.fill = Color(panel_style.fill, 0.96)
		node.add_theme_stylebox_override("panel", panel_style)
	if node == game_progress:
		node.queue_redraw()
	for child in node.get_children(): _apply_ui_colors(child, colors)


func _label(text: String, font_size := 16, color := INK) -> Label:
	var label := Label.new()
	_set_text(label, text)
	label.add_theme_font_size_override("font_size", font_size)
	var role := "accent" if color == BLUE else ("muted" if color == MUTED else "ink")
	label.set_meta("ui_color_role", role)
	label.add_theme_color_override("font_color", _ui_colors()[role])
	return label


func _wrap(text: String, font_size := 14) -> Label:
	var label := _label(text, font_size, MUTED)
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	return label


func _column(parent: Node) -> VBoxContainer:
	var box := VBoxContainer.new()
	box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	parent.add_child(box)
	return box


func _row(parent: Node) -> HBoxContainer:
	var box := HBoxContainer.new()
	parent.add_child(box)
	return box


func _button(text: String, parent: Node, action: Callable, row_scene: PackedScene = null) -> Button:
	var navigation_action := "back" if "返回上一页" in text else ("home" if "返回主菜单" in text else "")
	if not navigation_action.is_empty():
		var navigation_button := NavigationButton.instantiate() as Button
		parent.add_child(navigation_button)
		_bind_navigation_button(navigation_button, navigation_action)
		return navigation_button
	var button := row_scene.instantiate() as Button if row_scene != null else Button.new()
	button.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	_bind_action_button(button, text, action)
	parent.add_child(button)
	return button


func _bind_action_button(button: Button, text: String, action: Callable) -> void:
	UISelection.bind_pointer(button)
	button.resized.connect(func() -> void: _style_action_button(button))
	_set_text(button, text)
	button.pressed.connect(func() -> void:
		_play_menu_button_sound(button)
		action.call())
	_style_action_button.call_deferred(button)


func _bind_navigation_button(button: Button, action: String) -> void:
	if button.get_meta("navigation_bound", false): return
	button.set_meta("navigation_bound", true)
	button.set_meta("navigation_action", action)
	button.theme_type_variation = "NavigationButton"
	button.custom_minimum_size.y = 60
	button.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	if action == "settings": button.set_meta("string_shortcut", 5)
	UISelection.bind_pointer(button)
	button.resized.connect(func() -> void: _style_action_button.call_deferred(button))
	_set_text(button, "返回上一页 · 4弦" if action == "back" else ("设置 · 5弦" if action == "settings" else "返回主菜单 · 6弦"))
	button.pressed.connect(func() -> void:
		_play_menu_button_sound(button)
		if action == "back": _go_back()
		elif action == "settings": _open_pause_settings()
		else: _show_page("home"))
	_style_action_button.call_deferred(button)


func _play_menu_button_sound(button: Button) -> void:
	if _guitar_menu_activation or button.disabled or not button.is_visible_in_tree() or not is_instance_valid(menu_string_sound): return
	if not menu_string_sound.play_string(_button_sound_string(button)): return
	if current_page == "song_detail" and button.get_meta("navigation_action", "") == "back" and _has_backing():
		backing_player.hold_loading(true)
		await menu_string_sound.wait_until_finished()
		backing_player.hold_loading(false)


func _button_sound_string(button: BaseButton) -> int:
	match str(button.get_meta("navigation_action", "")):
		"back": return 4
		"home": return 6
	return int(button.get_meta("string_shortcut", 0))


func _register_unmarked_button_sound(node: Node) -> void:
	if not node is BaseButton or not is_ancestor_of(node): return
	var button := node as BaseButton
	button.pressed.connect(func() -> void:
		if not is_instance_valid(button) or button.disabled or _guitar_menu_activation or not is_instance_valid(menu_string_sound): return
		if _button_sound_string(button) == 0:
			menu_string_sound.play_soft())
	if button is OptionButton:
		(button as OptionButton).item_selected.connect(func(_index: int) -> void:
			if not button.disabled and not _guitar_menu_activation and is_instance_valid(menu_string_sound): menu_string_sound.play_soft())


func _activate_guitar_menu_button(button: Button) -> void:
	if is_instance_valid(button) and button.is_visible_in_tree() and not button.disabled:
		var previous := _guitar_menu_activation
		_guitar_menu_activation = true
		button.pressed.emit()
		_guitar_menu_activation = previous


func _focus_visible_button(button: Button) -> void:
	if is_instance_valid(button) and button.is_visible_in_tree() and not button.disabled:
		UISelection.focus(button)


func _option(parent: Node, items: Array) -> OptionButton:
	var option := OptionButton.new()
	option.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	# Width is measured across both languages below, rather than inherited from
	# the popup menu's extra checkmark column.
	option.fit_to_longest_item = false
	option.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	for item in items:
		option.add_item("")
		_set_item_text(option, option.item_count - 1, str(item))
	parent.add_child(option)
	return option


func _panel(parent: Node) -> VBoxContainer:
	var panel := PanelContainer.new()
	panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	panel.set_meta("ui_panel", true)
	panel.add_theme_stylebox_override("panel", UIThemeLibrary.panel_style(ui_style, ui_color_overrides))
	parent.add_child(panel)
	return _column(panel)


func _space(parent: Node, height := 16) -> void:
	var space := Control.new()
	space.custom_minimum_size.y = height
	parent.add_child(space)


func _bpm_field(parent: Node) -> SpinBox:
	var row := _row(parent)
	row.alignment = BoxContainer.ALIGNMENT_CENTER
	row.add_child(_label("BPM", 18, BLUE))
	var field := BpmSpinBox.new()
	field.min_value = 30
	field.max_value = 999
	field.step = 1
	field.value = _selected_bpm
	field.custom_minimum_size.x = 110
	_button("−", row, func() -> void: field.value -= 1)
	row.add_child(field)
	_button("+", row, func() -> void: field.value += 1)
	field.value_changed.connect(_set_selected_bpm)
	return field


func _set_selected_bpm(value: float) -> void:
	if current_page in ["game", "calibration"] and interaction_state == InteractionState.TESTING: return
	_stop_track_preview()
	_selected_bpm = clampf(value, 30, 999)
	if is_instance_valid(song_bpm): song_bpm.set_value_no_signal(_selected_bpm)
	if is_instance_valid(pause_bpm): pause_bpm.set_value_no_signal(_selected_bpm)
	if is_instance_valid(calibration_bpm): calibration_bpm.set_value_no_signal(_selected_bpm)
	if is_instance_valid(calibration_setup_bpm): calibration_setup_bpm.set_value_no_signal(_selected_bpm)
	_update_calibration_info()
	if interaction_state == InteractionState.PAUSED and feel.paused:
		_pause_snapshot = {}
		feel.set_paused_bpm(_selected_bpm)
		if career != null:
			career.note_tempo(_selected_bpm, feel.beat_at_time(feel._now()))
	if not selected_song.is_empty():
		_update_song_info()
		_refresh_score_preview()
	_request_backing_preparation()


func _song_default_bpm() -> float:
	return clampf(float(selected_song.get("backing", {}).get("bpm", _selected_song_track().get("bpm", 60))), 30, 999)


func _restore_default_bpm() -> void:
	if current_page not in ["song_detail", "calibration_setup"]: return
	var field := song_bpm if current_page == "song_detail" else calibration_setup_bpm
	var default_bpm := _song_default_bpm() if current_page == "song_detail" else 60.0
	# A focused SpinBox retains pending text even when its value is set again.
	field.get_line_edit().text = str(roundi(default_bpm))
	_set_selected_bpm(default_bpm)


func _bind_bpm_reset(button: Button) -> void:
	_set_text(button, "恢复默认 BPM · 1弦")
	UISelection.bind_pointer(button)
	button.resized.connect(func() -> void: _style_action_button.call_deferred(button))
	button.pressed.connect(func() -> void:
		_play_menu_button_sound(button)
		_restore_default_bpm())
	_style_action_button.call_deferred(button)


func _scaled_track(track: Dictionary) -> Dictionary:
	# Scaling tempo never changes the imported notes or notation.
	var result := track.duplicate()
	result["tempo_map"] = track.get("tempo_map", []).duplicate(true)
	var ratio := _selected_bpm / float(track.get("bpm", 60))
	result["bpm"] = _selected_bpm
	for entry in result.get("tempo_map", []): entry["bpm"] = float(entry["bpm"]) * ratio
	return result


func _backing_song() -> Dictionary:
	if _lab_return_page == "game" or _lab_settings_return_page == "game": return active_song
	if current_page == "calibration" or (current_page == "settings" and _settings_return_page == "calibration"): return {}
	if current_page == "game" or (current_page == "settings" and _settings_return_page == "game"): return active_song
	return selected_song if current_page == "song_detail" or _lab_return_page == "song_detail" else {}


func _has_backing() -> bool:
	return not str(_backing_song().get("backing", {}).get("import_manifest", "")).is_empty()


func _backing_key_for(song: Dictionary, bpm: float) -> String:
	var backing: Dictionary = song.get("backing", {})
	var manifest := str(backing.get("import_manifest", ""))
	if manifest.is_empty(): return ""
	if _backing_generation.is_empty():
		for path in ["res://tools/prepare_backing.py", "res://tools/backing_render.c", "res://tools/auto_backing_alignment.py", "res://tools/alignment_features.c", "res://assets/audio/soundfonts/sonivox.sf2"]:
			var source := AppIdentity.file_path(path)
			if FileAccess.file_exists(source): _backing_generation += FileAccess.get_sha256(source)
	var audio: Dictionary = backing.get("external_audio", {})
	return (manifest + "|" + JSON.stringify(audio) + "|" + str(bpm) + "|" + _backing_generation).sha256_text()


func _backing_key() -> String:
	return _backing_key_for(_backing_song(), _selected_bpm)


func _backing_is_ready() -> bool:
	return not _has_backing() or (is_instance_valid(backing_player) and _backing_ready_key == _backing_key() and backing_player.is_prepared_for(_selected_bpm))


func _backing_can_play() -> bool:
	if _backing_is_ready(): return true
	for track: Dictionary in _backing_song().get("backing", {}).get("tracks", []):
		var state: Dictionary = _mix_settings.get(str(track["id"]), {})
		if bool(state.get("enabled", not track.get("muted", false))) and float(state.get("volume", 1.0)) > 0:
			return false
	return true


func _backing_python() -> String:
	if OS.has_feature(AppIdentity.WINDOWS_PLAYTEST):
		return AppIdentity.file_path("res://runtime/python/python.exe")
	var configured := OS.get_environment("GUGU_GROOVE_PYTHON")
	if not configured.is_empty(): return configured
	return "python" if OS.get_name() == "Windows" else "/usr/bin/python3"


func _prepared_backing_path(key: String) -> String:
	return ProjectSettings.globalize_path(backing_cache_root.path_join(key).path_join("backing.json"))


func _prepared_backing(key: String) -> Dictionary:
	var path := _prepared_backing_path(key)
	if not FileAccess.file_exists(path): return {}
	var value: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	if not value is Dictionary or not bool(value.get("ok", false)) or int(value.get("version", 0)) != 5: return {}
	for track: Dictionary in value.get("tracks", []):
		if not FileAccess.file_exists(str(track.get("audio_path", ""))): return {}
	return value


func _clear_library_backing() -> void:
	if _backing_preview_key.is_empty(): return
	_backing_preview_key = ""
	_backing_preview_alignment.clear()
	_backing_loading_key = ""
	_backing_ready_key = ""
	if is_instance_valid(backing_player): backing_player.clear()


func _preload_library_backing(song: Dictionary) -> void:
	if current_page != "songs" or not is_instance_valid(backing_player): return
	var bpm := clampf(float(song.get("backing", {}).get("bpm", 60)), 30, 999)
	var key := _backing_key_for(song, bpm)
	if key == _backing_preview_key: return
	# Returning from song detail keeps the selected song's stems in the player.
	# Reloading large WAVs here stalls the output mixer during the navigation cue.
	if not key.is_empty() and (key == _backing_loading_key or key == _backing_ready_key):
		_backing_preview_key = key
		_backing_preview_alignment = _backing_alignment.duplicate(true)
		_backing_loading_key = ""
		_backing_ready_key = ""
		return
	_clear_library_backing()
	if key.is_empty(): return
	var cached := _prepared_backing(key)
	if cached.is_empty(): return
	_backing_preview_key = key
	_backing_preview_alignment = cached.get("alignment", {}).duplicate(true)
	_backing_loading_key = ""
	_backing_ready_key = ""
	backing_player.clear()
	backing_player.request_prepared(cached)


func _enqueue_backing(song: Dictionary, priority := false, bpm := 0.0) -> void:
	var backing: Dictionary = song.get("backing", {})
	if str(backing.get("import_manifest", "")).is_empty(): return
	if bpm <= 0: bpm = float(backing.get("bpm", 60))
	var key := _backing_key_for(song, bpm)
	if key == _backing_job_key and _backing_pid > 0: return
	if _backing_background_failures.has(key) or not _prepared_backing(key).is_empty(): return
	for index in range(_backing_queue.size() - 1, -1, -1):
		if _backing_queue[index].key == key:
			if not priority: return
			_backing_queue.remove_at(index)
	var job := {"key": key, "manifest": str(backing["import_manifest"]), "bpm": bpm}
	if priority: _backing_queue.push_front(job)
	else: _backing_queue.append(job)


func _start_backing_job() -> void:
	if _backing_pid > 0 or _backing_queue.is_empty(): return
	if current_page in ["game", "calibration"] and not feel.paused and feel.phase != "complete": return
	var job: Dictionary = _backing_queue.pop_front()
	_backing_job_key = str(job.key)
	_backing_job_folder = ProjectSettings.globalize_path(backing_cache_root.path_join(_backing_job_key))
	_backing_pid = OS.create_process(_backing_python(), PackedStringArray([
		AppIdentity.file_path("res://tools/prepare_backing.py"),
		"--song-import", str(job.manifest), "--bpm", str(job.bpm), "--output", _backing_job_folder]))
	if _backing_pid < 0:
		_backing_background_failures[_backing_job_key] = true
		if _backing_job_key == _backing_key():
			_backing_failed_key = _backing_job_key
			_backing_error = "无法启动伴奏准备程序，请检查 Python 和 C 编译器配置。"


func _request_backing_preparation() -> void:
	if not _has_backing() or not is_instance_valid(backing_player):
		_update_backing_status()
		return
	var key := _backing_key()
	if (key == _backing_ready_key and backing_player.is_prepared_for(_selected_bpm)) or key == _backing_loading_key or key == _backing_failed_key:
		_update_backing_status()
		return
	if _backing_background_failures.has(key):
		_backing_failed_key = key
		_backing_error = "伴奏准备失败，请检查本地组件和曲谱文件。"
		_update_backing_status()
		return
	var cached := _prepared_backing(key)
	if not cached.is_empty():
		_backing_loading_key = key
		_backing_alignment = cached.get("alignment", {}).duplicate(true)
		_backing_error = ""
		backing_player.request_prepared(cached)
	else:
		_enqueue_backing(_backing_song(), true, _selected_bpm)
		_start_backing_job()
	_update_backing_status()
	if is_instance_valid(song_start) and current_page == "song_detail": song_start.disabled = not _backing_can_play() or not bool(_selected_song_track().get("playable", false))


func _poll_backing_preparation() -> void:
	if is_instance_valid(backing_player): backing_player.poll_preparation()
	if not _backing_loading_key.is_empty() and not backing_player.is_loading():
		var key := _backing_loading_key
		_backing_loading_key = ""
		if key == _backing_key() and _has_backing():
			if backing_player.is_prepared_for(_selected_bpm):
				_backing_ready_key = key
				_apply_backing_mix()
				_sync_mixer_tracks()
			else:
				_backing_failed_key = key
				_backing_error = "伴奏准备失败，请检查本地组件和曲谱文件。"
				push_warning("Backing audio load failed: %s" % backing_player.error)
			_update_song_info()
	if _backing_pid > 0 and not OS.is_process_running(_backing_pid):
		_backing_pid = -1
		var result := _prepared_backing(_backing_job_key)
		if result.is_empty():
			_backing_background_failures[_backing_job_key] = true
			var path := _prepared_backing_path(_backing_job_key)
			var failure: Variant = JSON.parse_string(FileAccess.get_file_as_string(path)) if FileAccess.file_exists(path) else {}
			var detail := str(failure.get("error", "")) if failure is Dictionary else ""
			push_warning("Backing preparation failed (%s): %s" % [_backing_job_key, detail if not detail.is_empty() else "No valid prepared backing manifest."])
		if _backing_job_key == _backing_key() and _has_backing():
			if not result.is_empty():
				_backing_loading_key = _backing_job_key
				_backing_alignment = result.get("alignment", {}).duplicate(true)
				_backing_error = ""
				backing_player.request_prepared(result)
			else:
				_backing_failed_key = _backing_job_key
				_backing_error = "伴奏准备失败，请检查本地组件和曲谱文件。"
			if not selected_song.is_empty(): _update_song_info()
		_request_backing_preparation()
		if current_page == "songs": _update_library_preview()
	if _restart_when_backing_ready:
		if current_page != "game" or (interaction_state != InteractionState.PAUSED and feel.phase != "complete") or _backing_failed_key == _backing_key():
			_restart_when_backing_ready = false
		elif feel.capture_active and not feel.calibrating and _backing_can_play():
			_restart_game()
	_start_backing_job()


func _on_mix_changed(id: String, enabled: bool, volume: float) -> void:
	# Compatibility for callers that explicitly edit both fields. UI controls
	# use field-specific edits so changing a volume never freezes a default mute.
	_on_mix_edited({id: {"enabled": enabled, "volume": volume}})


func _on_mix_edited(changes: Dictionary) -> void:
	var edited := {}
	for id: String in changes:
		if not _mix_settings.has(id) or not changes[id] is Dictionary: continue
		var fields := {}
		for key: String in changes[id]:
			if key == "enabled": fields[key] = bool(changes[id][key])
			elif key in ["volume", "last_nonzero_volume"]:
				var value := float(changes[id][key])
				if is_finite(value) and (key == "volume" or value > 0): fields[key] = maxf(value, 0.0)
		if fields.is_empty(): continue
		if fields.has("volume") and float(fields.volume) > 0: fields["last_nonzero_volume"] = fields.volume
		_mix_settings[id].merge(fields, true)
		if not _mix_overrides.has(id): _mix_overrides[id] = {}
		_mix_overrides[id].merge(fields, true)
		edited[id] = fields
		var state: Dictionary = _mix_settings[id]
		for mixer: GuitarSongTrackMixer in [detail_mixer, pause_mixer]:
			if is_instance_valid(mixer): mixer.set_track_state(id, bool(state.enabled), float(state.volume), float(state.get("last_nonzero_volume", 1.0)))
	if edited.is_empty(): return
	_apply_backing_mix()
	if not _mix_song_key.is_empty():
		_interface_settings.set_value("song_mix", _mix_song_key, _mix_overrides.duplicate(true))
		_save_audio_preferences()
	if current_page == "song_detail": _update_song_info()
	else: _update_backing_status()
	_write_game_event("backing_mix", {"changes": edited})


func _connect_mixer(mixer: GuitarSongTrackMixer) -> void:
	mixer.mix_edited.connect(_on_mix_edited)
	mixer.preview_requested.connect(_preview_mix_track)
	mixer.mix_preview_requested.connect(_preview_mix)
	mixer.preview_stop_requested.connect(_stop_track_preview)
	if not backing_player.preview_changed.is_connected(_on_backing_preview_changed):
		backing_player.preview_changed.connect(_on_backing_preview_changed)
	if not backing_player.mix_preview_changed.is_connected(_on_mix_preview_changed):
		backing_player.mix_preview_changed.connect(_on_mix_preview_changed)


func _preview_mix_track(id: String, volume: float) -> void:
	var preparing := current_page == "song_detail" and interaction_state == InteractionState.MENU
	var paused_song := current_page == "game" and interaction_state == InteractionState.PAUSED and feel.paused
	if not (preparing or paused_song) or not _has_backing() or not _backing_is_ready():
		if is_instance_valid(backing_player): _on_backing_preview_changed(backing_player.preview_track_id)
		return
	if backing_player.preview_track_id == id:
		_stop_track_preview()
		return
	var from_seconds: float = score_preview.selected_start_seconds() if preparing else _paused_song_seconds()
	if not backing_player.start_preview(id, from_seconds, volume):
		_on_backing_preview_changed(backing_player.preview_track_id)


func _stop_track_preview() -> void:
	if is_instance_valid(backing_player): backing_player.stop_preview()
	if is_instance_valid(score_preview): score_preview.set_playback_position(-1.0)


func _preview_mix(restart_at_selection := false) -> void:
	var preparing := current_page == "song_detail" and interaction_state == InteractionState.MENU
	var paused_song := current_page == "game" and interaction_state == InteractionState.PAUSED and feel.paused
	if not (preparing or paused_song) or not _has_backing() or not _backing_is_ready():
		_on_mix_preview_changed(false)
		return
	var from_seconds: float = score_preview.selected_start_seconds() if preparing else _paused_song_seconds()
	var restarting := preparing and restart_at_selection and from_seconds >= 0.0
	if not restarting and (backing_player.mix_preview_active or (preparing and not backing_player.preview_track_id.is_empty())):
		_stop_track_preview()
		return
	if not backing_player.start_mix_preview(from_seconds):
		_on_mix_preview_changed(false)


func _paused_song_seconds() -> float:
	return maxf(0.0, float(feel._now() - feel.chart_start_usec) / 1000000.0)


func _on_mix_preview_changed(active: bool) -> void:
	if is_instance_valid(detail_mixer): detail_mixer.set_mix_preview_active(active)
	if is_instance_valid(pause_mixer): pause_mixer.set_mix_preview_active(active)
	_sync_score_preview_play_state()


func _on_backing_preview_changed(id: String) -> void:
	if is_instance_valid(detail_mixer): detail_mixer.set_preview_track(id)
	if is_instance_valid(pause_mixer): pause_mixer.set_preview_track(id)
	_sync_score_preview_play_state()


func _sync_score_preview_play_state() -> void:
	if not is_instance_valid(score_preview): return
	var active := backing_player.mix_preview_active or not backing_player.preview_track_id.is_empty()
	score_preview.set_preview_active(active)
	if active and current_page == "song_detail":
		score_preview.set_playback_position(backing_player.preview_position_seconds())


func _sync_mixer_tracks() -> void:
	var song := _backing_song()
	var tracks: Array = song.get("backing", {}).get("tracks", []).duplicate(true)
	if _backing_is_ready():
		var prepared := {}
		for track: Dictionary in backing_player.track_snapshot(): prepared[str(track["id"])] = track
		for track: Dictionary in tracks:
			if prepared.has(str(track["id"])): track.merge(prepared[str(track["id"])], true)
	if _is_bundled_song(song):
		for track: Dictionary in tracks: track["name"] = tr(str(track["name"]))
	for track: Dictionary in tracks:
		if track.get("kind", "") == "audio_file": track["name"] = tr(str(track["name"]))
	if is_instance_valid(detail_mixer):
		detail_mixer.set_tracks(tracks, _mix_settings)
		detail_backing_panel.show()
	if is_instance_valid(pause_mixer): pause_mixer.set_tracks(tracks, _mix_settings)
	if is_instance_valid(backing_player): _on_backing_preview_changed(backing_player.preview_track_id)
	_queue_typography()


func _apply_backing_mix() -> void:
	if not is_instance_valid(backing_player): return
	if _has_backing() and _backing_is_ready():
		# The initial selection has no PCM peak yet. Resolve untouched defaults
		# after preparation so both the fader and playback start at 50 percent.
		for track: Dictionary in backing_player.track_snapshot():
			var id := str(track["id"])
			if _mix_settings.has(id) and not _mix_overrides.get(id, {}).has("volume"):
				_mix_settings[id]["volume"] = GuitarAudioVolume.default_backing_gain(track)
	backing_player.set_mix(_mix_settings)


func _update_backing_status() -> void:
	var has_backing := _has_backing()
	var can_preview := has_backing and _backing_is_ready()
	if current_page == "song_detail" and is_instance_valid(score_preview):
		score_preview.set_preview_availability(has_backing, can_preview)
	if is_instance_valid(detail_mixer): detail_mixer.set_preview_available(can_preview)
	if is_instance_valid(pause_mixer): pause_mixer.set_preview_available(can_preview)
	var message := "伴奏已就绪" if _backing_is_ready() else ("导入音频…" if _backing_error.is_empty() else _backing_error)
	if has_backing and not _backing_is_ready() and _backing_can_play(): message = "伴奏已静音"
	if _backing_is_ready():
		for state: Dictionary in _backing_alignment.values():
			if state.get("status", "") == "uncertain": message = "伴奏已就绪 · 无法确认录音起点"
	if is_instance_valid(backing_status):
		_set_text(backing_status, message if has_backing else "")
	if is_instance_valid(pause_backing_status):
		pause_backing_status.visible = has_backing and current_page == "game"
		_set_text(pause_backing_status, message)


func _build_tuner(parent: Node) -> void:
	tuner = Tuner.new()
	tuner.size_flags_vertical = Control.SIZE_EXPAND_FILL
	parent.add_child(tuner)


func _on_selected_pitch(lane: int, pitch: Dictionary) -> void:
	if lane != 0: return
	var revises_attack := bool(pitch.get("attack_revision_only", false))
	if not revises_attack and not bool(pitch.get("simulation", false)) and bool(pitch.get("clipping", false)):
		_input_clip_until_usec = Time.get_ticks_usec() + INPUT_CLIP_HOLD_USEC
	if current_page == "tuner" and interaction_state == InteractionState.TESTING and not revises_attack:
		tuner.handle_pitch(lane, pitch)
	if _game_recording != null: _write_game_event("pitch", pitch)


func _on_chord_voice_omitted(note: Dictionary) -> void:
	if _game_recording == null: return
	var id := int(note["id"])
	if not _recorded_target_ids.has(id):
		for scheduled in feel.target_notes:
			if int(scheduled["id"]) != id: continue
			var target := scheduled.duplicate()
			target["loop_round"] = feel.loop_round
			target["wait_mode"] = feel.wait_mode
			target["chart_due_usec"] = note["due_usec"]
			target["due_usec"] = int(note["due_usec"]) + feel._wait_shift_usec
			target["arrival_wall_usec"] = target["due_usec"]
			_write_game_event("target", {"note": target})
			_recorded_target_ids[id] = true
			break
	var event := note.duplicate()
	event["chart_due_usec"] = note["due_usec"]
	_write_game_event("chord_voice_omitted", event)


func _on_judged(event: Dictionary) -> void:
	if _game_recording == null: return
	if not feel.uses_practice_transport:
		_write_game_event("judge", event)
		return
	_write_recording_targets()
	var value := event.duplicate()
	var chart_due := int(event.get("due_usec", feel._now()))
	value["chart_due_usec"] = chart_due
	value["due_usec"] = chart_due + feel._wait_shift_usec
	value["loop_round"] = feel.loop_round
	value["wait_mode"] = feel.wait_mode
	var id := int(event.get("id", -1))
	# Log resolved targets using actual scheduled IDs. Pending future waits
	# have no predictable wall-clock due time, even if the beat is known.
	if id >= 0 and event.get("grade") != "WRONG" and not _recorded_target_ids.has(id):
		for target in feel.target_notes:
			if int(target["id"]) != id: continue
			var note := target.duplicate()
			note["chart_due_usec"] = chart_due
			note["arrival_wall_usec"] = value["due_usec"]
			note["wait_mode"] = feel.wait_mode
			note["loop_round"] = feel.loop_round
			# A wait never grades arrival lateness. Use the accepted pitch/onset
			# as the WAV inspection anchor, keeping the original arrival separately.
			note["due_usec"] = value["due_usec"]
			if feel.wait_mode and event.get("reason") != "score_conflict":
				note["due_usec"] = int(event.get("input_wall_usec", int(feel.clock_usec.call())))
			_write_game_event("target", {"note": note})
			_recorded_target_ids[id] = true
			break
	_write_game_event("judge", value)


func _write_game_event(type: String, event: Dictionary = {}) -> void:
	if _game_recording == null: return
	var value := event.duplicate()
	if type == "pitch" and event.has("received_usec"):
		value["input_received_usec"] = event["received_usec"]
	if type == "pitch" and value.get("causal_model", {}).has("logits"):
		# This dictionary is also consumed by live judgment. Copy its model
		# before removing only the vector already saved by the native recorder.
		var model: Dictionary = value["causal_model"].duplicate()
		model.erase("logits")
		value["causal_model"] = model
	value["type"] = type
	value["received_usec"] = Time.get_ticks_usec()
	var line := JSON.stringify(value, "", false)
	if _recording_header_thread != null:
		_recording_queued_lines.append(line)
	else:
		_game_recording.store_line(line)


static func _write_recording_header(file: FileAccess, header: Dictionary, directory: String, chart: Dictionary) -> String:
	var error := RecordingSession.write_chart_snapshot(directory, chart) if not chart.is_empty() else ""
	file.store_line(JSON.stringify(header, "", false))
	file.flush()
	if file.get_error() != OK:
		return "Could not write %s: %s" % [file.get_path().get_file(), error_string(file.get_error())]
	return error


func _poll_recording_header(wait := false) -> void:
	if _recording_header_thread == null or (not wait and _recording_header_thread.is_alive()): return
	var error: String = _recording_header_thread.wait_to_finish()
	_recording_header_thread = null
	# Main owns all later writes. Drain the short prefix in the order in which
	# events arrived, including the initial practice transport anchor.
	for line in _recording_queued_lines:
		_game_recording.store_line(line)
	if not _recording_queued_lines.is_empty(): _game_recording.flush()
	_recording_queued_lines.clear()
	if _recording_active_acknowledged:
		_recording_active_acknowledged = false
		_recording_busy = false
		_set_text(calibration_record_status, "诊断录音中")
	if not error.is_empty(): _report_recording_write_error(error)


func _report_recording_write_error(error: String) -> void:
	_set_text(calibration_record_status, "无法创建判定诊断文件")
	_set_text(diagnostic_settings_status, "无法创建判定诊断文件")
	push_warning(error)


func _close_recording_trace() -> void:
	_recording_active_acknowledged = false
	_poll_recording_header(true)
	if _game_recording == null: return
	_game_recording.close()
	_game_recording = null


func _flush_unclaimed_recording_chart() -> void:
	# If allocation of a take or of its sidecar fails, still preserve the
	# attempt's chart alongside its manifest.
	if _recording_initial_chart.is_empty(): return
	var error := RecordingSession.write_chart_snapshot(_recording_attempt.folder, _recording_initial_chart)
	_recording_initial_chart = {}
	if not error.is_empty(): _report_recording_write_error(error)


func _open_recordings_folder() -> void:
	var folder := ProjectSettings.globalize_path(diagnostic_recordings_folder)
	DirAccess.make_dir_recursive_absolute(folder)
	OS.shell_open(folder)


func _launch_take_analysis(path: String) -> void:
	var report := path.get_basename() + ".analysis.md"
	if _analysis_jobs.has(report): return
	var process := OS.create_process(_backing_python(), PackedStringArray([AppIdentity.file_path("res://tools/analyze_calibration_recording.py"), path, "--game", path.get_basename() + ".game.jsonl"]))
	_analysis_jobs[report] = process


func _recover_recording_reports() -> void:
	var base := ProjectSettings.globalize_path(diagnostic_recordings_folder)
	var directory := DirAccess.open(base)
	if directory == null: return
	# Snapshot pre-existing folders. A new attempt in this game owns a new folder.
	_recovery_folders.clear()
	_recovery_next = 0
	for folder_name in directory.get_directories():
		_recovery_folders.append(base.path_join(folder_name))
	_recovery_folders.reverse() # Recently interrupted takes get repaired first.


func _poll_recording_recovery() -> void:
	# Apply repairs and launch offline analysis only when the player is free.
	if current_page in ["game", "calibration", "latency", "tuner"]: return
	if is_instance_valid(backing_player) and backing_player.is_loading(): return
	if _recovery_thread != null:
		if _recovery_thread.is_alive(): return
		var plan: Dictionary = _recovery_thread.wait_to_finish()
		_recovery_thread = null
		if not plan.is_empty():
			var session := RecordingSession.new()
			session.folder = _recovery_folder
			session.manifest = plan.manifest
			for repair: Dictionary in plan.finalizations:
				session.finish_take(repair.path, repair.status)
			for path: String in plan.analyses: _launch_take_analysis(path)
			_session_reports_pending[_recovery_folder] = true
	if _recovery_next >= _recovery_folders.size(): return
	# A scan reads one historical report at a time. Give the current song, its
	# backing preparation and fresh analyses priority over unrelated history.
	if not _analysis_jobs.is_empty(): return
	_recovery_folder = _recovery_folders[_recovery_next]
	_recovery_next += 1
	# The live attempt and its subprocesses finalize their own reports.
	if _recording_attempt != null and _recording_attempt.folder == _recovery_folder: return
	for path: String in _recording_owners:
		if path.get_base_dir() == _recovery_folder: return
	var worker := Thread.new()
	if worker.start(RecordingSession.inspect_reports.bind(_recovery_folder), Thread.PRIORITY_LOW) == OK:
		_recovery_thread = worker
	else:
		_recovery_next -= 1


func _recording_summary() -> Dictionary:
	var result: Dictionary = (feel.summary if feel.phase == "complete" else feel.performance_result()).duplicate()
	result.merge({"combo": feel.combo, "phase": feel.phase, "beat": feel.beat_at_time(feel._now()),
		"scoring": feel.scoring_snapshot()}, true)
	return result


func _ensure_recording_attempt() -> bool:
	if _recording_attempt != null: return true
	var title := "延迟校准" if current_page == "calibration" else str(active_song.get("title", "曲目信息"))
	var config: Dictionary = input_settings[0]
	var device: OptionButton = config["device"]
	var selected: Dictionary = device.get_item_metadata(device.selected) if device.selected >= 0 else {}
	var input := {"device": selected.duplicate(true), "channel": config["channel"].selected,
		"sample_rate_requested": _capture_rate_requested, "sample_rate_actual": _selected_rate(),
		"buffer_requested": CAPTURE_BUFFERS[buffer_select.selected],
		"analysis_window": [2048, 4096, 1024][window_select.selected], "noise_gate": _gate_settings()[0],
		"extended_guitar": _capture_extended_guitar}
	var attempt = RecordingSession.new()
	var metadata := {"mode": current_page, "song_path": active_song.get("path", "") if current_page == "game" else "",
		"app_version": ProjectSettings.get_setting("application/config/version"), "simulation": probe.simulation,
		"game_pitch_native_only_fields": GAME_PITCH_NATIVE_ONLY_FIELDS,
		"game_pitch_clock_fields": GAME_PITCH_CLOCK_FIELDS,
		"input": input, "bpm": feel.bpm, "timing_offset_ms": feel.active_timing_offset_ms,
		"scoring": feel.scoring_snapshot(),
		"backing": {"source_format": _backing_song().get("format", ""), "mix": _mix_settings.duplicate(true) if _has_backing() else {},
			"prepared_bpm": backing_player.target_bpm if _has_backing() and is_instance_valid(backing_player) else 0.0,
			"alignment": _backing_alignment.duplicate(true)},
		"chart": {"notes": feel._song_notes if feel.uses_practice_transport else feel._chart, "tempo_map": feel._tempo_map,
			"meter_map": feel.meter_map, "string_count": feel.string_count,
			"tuning": feel.tuning, "practice_start_beat": feel.practice_start_beat,
			"bpm": feel.bpm, "beats_per_bar": feel.beats_per_bar, "length_beats": feel._loop_beats,
			"looping": feel._looping, "song_title": title}}
	if feel.uses_practice_transport:
		metadata["chart"]["length_beats"] = feel._song_end
		metadata["chart"]["practice_start_beat"] = feel._song_start
	var source: Array = metadata["chart"]["notes"]
	var defer_chart := not _recording_busy and source.size() >= RECORDING_WORKER_MIN_NOTES
	if not attempt.begin(ProjectSettings.globalize_path(diagnostic_recordings_folder), title, metadata, defer_chart):
		_set_text(calibration_record_status, "无法创建录音文件夹")
		_set_text(diagnostic_settings_status, "无法创建录音文件夹")
		push_warning(attempt.error)
		return false
	_recording_attempt = attempt
	if defer_chart:
		_recording_initial_chart = metadata["chart"]
		_recording_initial_chart["tempo_map"] = feel._tempo_map.duplicate(true)
		_recording_initial_chart["meter_map"] = feel.meter_map.duplicate()
		_recording_initial_chart["tuning"] = feel.tuning.duplicate()
		var snapshot: Array[Dictionary] = []
		# Judgment changes only the note dictionaries' top-level fields. The
		# nested score annotations are read-only for both playback and recording.
		for note: Dictionary in source: snapshot.append(note.duplicate())
		_recording_initial_chart["notes"] = snapshot
	return true


func _recording_targets() -> Array[Dictionary]:
	var targets: Array[Dictionary] = []
	if feel.uses_practice_transport: return targets
	var completed: Dictionary = {}
	for scheduled in feel.target_notes:
		if str(scheduled.get("status", "pending")) != "pending": completed[int(scheduled["id"])] = true
	var source: Array = feel.target_notes if feel._looping else feel._chart
	var earliest := feel._now() - int((feel.active_timing_offset_ms + feel.active_hit_window_ms + Feel.DELIVERY_GRACE_MS) * 1000)
	for index in range(source.size()):
		var original: Dictionary = source[index]
		var id := int(original.get("id", index))
		if completed.has(id) or _recorded_target_ids.has(id): continue
		var due_usec := feel.time_at_beat(float(original["beat"]))
		if due_usec < earliest: continue
		var note := original.duplicate()
		note["id"] = id
		note["due_usec"] = due_usec
		note["duration_usec"] = feel.time_at_beat(float(note["beat"]) + float(note["duration_beats"])) - due_usec
		targets.append(note)
		_recorded_target_ids[id] = true
	return targets


func _write_recording_targets() -> void:
	if _game_recording == null: return
	if feel.uses_practice_transport:
		var key := [feel.chart_revision, feel.waiting_for_input, feel._wait_shift_usec]
		if key == _recorded_transport_key: return
		_recorded_transport_key = key
		var anchor := {"wall_usec": int(feel.clock_usec.call()), "chart_usec": feel._now(),
			"chart_beat": feel.beat_at_time(feel._now()), "wait_shift_usec": feel._wait_shift_usec,
			"wait_mode": feel.wait_mode, "loop_round": feel.loop_round, "loop_enabled": feel.loop_enabled,
			"waiting": feel.waiting_for_input, "chart_revision": feel.chart_revision}
		if feel.waiting_for_input:
			anchor["wait_started_wall_usec"] = feel._wait_started_wall
			var group: Array = []
			for note in feel._next_wait_group(true):
				group.append({"id": note["id"], "beat": note["beat"], "midi": note["midi"], "string": note["string"]})
			anchor["waiting_targets"] = group
		_write_game_event("practice_transport", anchor)
	elif feel._looping:
		for note in _recording_targets(): _write_game_event("target", {"note": note})


func _begin_diagnostic_recording() -> void:
	if current_page not in ["game", "calibration"] or not diagnostic_record_switch.button_pressed or feel.paused or not feel.follow_active or feel.phase == "complete": return
	if not _diagnostic_wav_path.is_empty(): return
	if not _ensure_recording_attempt(): return
	if _recording_busy:
		_pending_recording_start = true
		return
	_recorded_target_ids.clear()
	_recorded_transport_key.clear()
	var targets := _recording_targets()
	var metadata := {"chart_start_usec": feel.chart_start_usec,
		"count_in_until": feel.count_in_until, "clock_offset_seconds": probe.clock_offset_seconds,
		"game_pitch_native_only_fields": GAME_PITCH_NATIVE_ONLY_FIELDS,
		"game_pitch_clock_fields": GAME_PITCH_CLOCK_FIELDS,
		"clock_ready": probe.clock_ready, "bpm": feel.bpm, "timing_offset_ms": feel.active_timing_offset_ms,
		"tempo_map": feel._tempo_map.duplicate(true), "timing_scale": feel.active_timing_scale,
		"meter_map": feel.meter_map.duplicate(true), "string_count": feel.string_count,
		"tuning": feel.tuning.duplicate(), "practice_start_beat": feel.practice_start_beat,
		"hit_window_ms": feel.active_hit_window_ms, "delivery_grace_ms": Feel.DELIVERY_GRACE_MS,
		"targets": targets, "recording_start_usec": Time.get_ticks_usec(), "phase": current_page,
		"song_title": _recording_attempt.manifest["song_title"], "session_folder": _recording_attempt.folder,
		"simulation": probe.simulation, "scoring": feel.scoring_snapshot(),
		"backing": {"mix": _mix_settings.duplicate(true) if _has_backing() else {},
			"prepared_bpm": backing_player.target_bpm if _has_backing() and is_instance_valid(backing_player) else 0.0,
			"alignment": _backing_alignment.duplicate(true)}}
	if feel.uses_practice_transport:
		metadata["practice_transport"] = true
		metadata["wait_mode"] = feel.wait_mode
		metadata["loop_enabled"] = feel.loop_enabled
		metadata["loop_round"] = feel.loop_round
		metadata["practice_end_beat"] = feel._loop_beats
		metadata["chart_start_usec"] = feel.chart_start_usec + feel._wait_shift_usec
		metadata["count_in_until"] = feel.count_in_until + feel._wait_shift_usec
		if feel.wait_mode: metadata["timing_offset_ms"] = 0.0
	if current_page == "calibration":
		metadata["metronome_output"] = {"device": AudioServer.output_device, "driver": AudioServer.get_driver_name(),
			"driver_latency_ms": 1000.0 * AudioServer.get_output_latency(), "enabled_after_count_in": metronome.enabled}
	# The game sidecar is the source of per-take targets. Keep the manifest
	# small so each start, pause and status update can replace it promptly.
	var take_metadata := metadata.duplicate()
	take_metadata.erase("targets")
	_diagnostic_wav_path = _recording_attempt.next_take(take_metadata)
	if _diagnostic_wav_path.is_empty():
		_flush_unclaimed_recording_chart()
		_set_text(diagnostic_settings_status, "无法创建判定诊断文件")
		return
	_recording_owners[_diagnostic_wav_path] = _recording_attempt
	metadata["wav_path"] = _diagnostic_wav_path
	_game_recording = FileAccess.open(_diagnostic_wav_path.get_basename() + ".game.jsonl", FileAccess.WRITE)
	if _game_recording == null:
		_flush_unclaimed_recording_chart()
		_recording_attempt.finish_take(_diagnostic_wav_path, {"ok": false, "error": "Could not create game event file"})
		_recording_owners.erase(_diagnostic_wav_path)
		_diagnostic_wav_path = ""
		_set_text(calibration_record_status, "无法创建判定诊断文件")
		_set_text(diagnostic_settings_status, "无法创建判定诊断文件")
		return
	var header := metadata.duplicate()
	header["type"] = "session"
	header["received_usec"] = Time.get_ticks_usec()
	var directory := _diagnostic_wav_path.get_base_dir()
	if not _recording_initial_chart.is_empty() or targets.size() >= RECORDING_WORKER_MIN_NOTES:
		var writer := Thread.new()
		if writer.start(_write_recording_header.bind(_game_recording, header, directory, _recording_initial_chart), Thread.PRIORITY_LOW) == OK:
			_recording_header_thread = writer
	if _recording_header_thread == null:
		var error := _write_recording_header(_game_recording, header, directory, _recording_initial_chart)
		if not error.is_empty(): _report_recording_write_error(error)
	_recording_initial_chart = {}
	if feel.uses_practice_transport: _write_recording_targets()
	if _recording_header_thread == null: _game_recording.flush()
	_recording_busy = true
	_set_text(calibration_record_status, "正在准备诊断录音…")
	calibration_record_status.show()
	# The full chart is already in the local game header/session. macOS rejects
	# client UDP datagrams above its small default send limit (about 9 KB).
	var native_metadata := {"game_events_path": _diagnostic_wav_path.get_basename() + ".game.jsonl"}
	for key in ["song_title", "phase", "bpm", "session_folder", "recording_start_usec", "simulation",
		"clock_offset_seconds", "clock_ready", "timing_offset_ms", "timing_scale", "hit_window_ms",
		"delivery_grace_ms", "chart_start_usec", "count_in_until", "game_pitch_native_only_fields", "game_pitch_clock_fields"]:
		native_metadata[key] = metadata[key]
	probe.record_start(_diagnostic_wav_path, native_metadata)


func _stop_diagnostic_recording(reason: String) -> void:
	_pending_recording_start = false
	if _recording_attempt != null and reason != "pause":
		_recording_attempt.end(reason, _recording_summary())
		_session_reports_pending[_recording_attempt.folder] = true
		_recording_attempt = null
	if _diagnostic_wav_path.is_empty(): return
	_write_recording_targets()
	_write_game_event("end", {"reason": reason, "summary": _recording_summary()})
	var path := _diagnostic_wav_path
	_diagnostic_wav_path = ""
	_waiting_recording_path = path
	_recording_busy = true
	if is_instance_valid(probe): probe.record_stop(reason, path)
	_close_recording_trace()
	_set_text(calibration_record_status, "正在保存诊断录音…")


func _on_recording(status: Dictionary) -> void:
	var path := str(status.get("wav_path", ""))
	var active := bool(status.get("active", false))
	var recording_session = _recording_owners.get(path)
	if recording_session != null: recording_session.finish_take(path, status)
	if active:
		if path != _diagnostic_wav_path:
			probe.record_stop("cancelled", path)
			return
		if _recording_header_thread != null:
			_recording_active_acknowledged = true
		else:
			_recording_busy = false
			_set_text(calibration_record_status, "诊断录音中")
	elif bool(status.get("finalized", false)) and bool(status.get("ok", false)):
		if path == _waiting_recording_path:
			_waiting_recording_path = ""
			_recording_busy = false
		if path == _diagnostic_wav_path:
			_write_game_event("end", {"reason": status.get("reason", "capture_stopped")})
			_close_recording_trace()
			_diagnostic_wav_path = ""
			_recording_busy = false
		if _finalized_recordings.has(path): return
		_finalized_recordings[path] = true
		_recording_owners.erase(path)
		_last_recording = status.duplicate()
		_launch_take_analysis(path)
		_set_text(calibration_record_status, "录音已保存，正在分析…")
		_set_text(diagnostic_settings_status, "录音已保存：%s", path.get_file())
	elif not bool(status.get("ok", true)):
		_recording_owners.erase(path)
		if recording_session != null: _session_reports_pending[recording_session.folder] = true
		if path == _waiting_recording_path:
			_waiting_recording_path = ""
			_recording_busy = false
		if path == _diagnostic_wav_path:
			_recording_busy = false
			_write_game_event("end", {"reason": "recording_error"})
			_close_recording_trace()
			_diagnostic_wav_path = ""
		var error := probe.localize_native_message(str(status.get("error", "")))
		_set_text(calibration_record_status, "录音未保存：%s", error)
		_set_text(diagnostic_settings_status, "录音未保存：%s", error)
	if _pending_recording_start and not _recording_busy:
		_pending_recording_start = false
		_begin_diagnostic_recording()
	if current_page == "calibration" and calibration_results.visible: _update_calibration_results()


func _update_recording_analysis_status() -> void:
	_poll_recording_recovery()
	for path: String in _analysis_jobs.keys():
		if int(_analysis_jobs[path]) > 0 and OS.is_process_running(int(_analysis_jobs[path])): continue
		_analysis_jobs.erase(path)
		if FileAccess.file_exists(path):
			_set_text(calibration_record_status, "诊断已生成：%s", path.get_file())
			_set_text(diagnostic_settings_status, "诊断已生成：%s", path.get_base_dir().get_file() + "/" + path.get_file())
		else:
			_set_text(calibration_record_status, "分析未完成，请检查录音文件夹")
			_set_text(diagnostic_settings_status, "分析未完成，请检查录音文件夹")
		if path.get_file() != "report.md": _session_reports_pending[path.get_base_dir()] = true
	for folder: String in _session_reports_pending.keys():
		var pending := false
		for path: String in _recording_owners:
			if path.get_base_dir() == folder: pending = true
		for path: String in _analysis_jobs:
			if path.get_base_dir() == folder: pending = true
		if pending: continue
		_session_reports_pending.erase(folder)
		var process := OS.create_process(_backing_python(), PackedStringArray([AppIdentity.file_path("res://tools/summarize_recording_session.py"), folder]))
		_analysis_jobs[folder.path_join("report.md")] = process


func _exit_tree() -> void:
	UIThemeLibrary.PanelGrain.finish_preload()
	for path in _audio_lab_texture_requests:
		ResourceLoader.load_threaded_get(path)
	if _recovery_thread != null: _recovery_thread.wait_to_finish()
	_finish_career_attempt("app_exit")
	_library_queue.clear()
	if _library_import_thread != null: _library_import_thread.wait_to_finish()
	if _library_watch_thread != null: _library_watch_thread.wait_to_finish()
	if _chart_load_thread != null: _chart_load_thread.wait_to_finish()
	if _recording_attempt != null:
		_recording_attempt.end("app_exit", _recording_summary())
	if _game_recording != null:
		_write_game_event("end", {"reason": "app_exit", "summary": _recording_summary()})
		_close_recording_trace()


func _build_ui() -> void:
	add_child(TransientScrollbars.new())
	jazz_background = JazzBackground.instantiate()
	jazz_background.set_background_choice(background_video)
	jazz_background.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(jazz_background)
	var margin := MarginContainer.new()
	margin.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	for side in ["left", "right", "top", "bottom"]:
		margin.add_theme_constant_override("margin_" + side, 36)
	add_child(margin)
	var layout := _column(margin)
	header = NavigationHeader.instantiate()
	layout.add_child(header)
	back_button = header.get_node("BackButton")
	home_button = header.get_node("HomeButton")
	_bind_navigation_button(back_button, "back")
	_bind_navigation_button(home_button, "home")
	page_title = header.get_node("PageTitle")
	page_title.set_meta("ui_color_role", "ink")
	pause_button = header.get_node("PauseButton")
	_set_text(pause_button, "暂停 · 空格")
	pause_button.pressed.connect(_pause_test)
	UISelection.bind_pointer(pause_button)
	pause_button.resized.connect(func() -> void: _style_action_button.call_deferred(pause_button))
	for page_key in ["home", "songs", "song_detail", "calibration_setup", "latency", "game", "settings", "tuner"]:
		var page := VBoxContainer.new()
		page.size_flags_vertical = Control.SIZE_EXPAND_FILL
		layout.add_child(page)
		pages[page_key] = page
	_build_home(pages["home"])
	_build_song_library(pages["songs"])
	_build_song_detail(pages["song_detail"])
	_build_calibration_setup(pages["calibration_setup"])
	_initialize_effects()
	_build_game(pages["game"])
	_build_settings(pages["settings"])
	_build_tuner(pages["tuner"])
	_build_pause_overlay()
	_build_calibration_results()
	_build_exit_overlay()
	_build_player_ui()
	_build_monitor_bar(layout)
	var status_notice := StatusNotice.instantiate()
	notice = status_notice.get_node("%Message")
	_set_text(notice, "")
	notice.hide()
	add_child(status_notice)
	_onboarding_guide = OnboardingGuide.instantiate()
	_onboarding_guide.hide()
	_onboarding_guide.get_node("Placement/Card").set_meta("onboarding_surface", true)
	_onboarding_guide.previous_requested.connect(_move_onboarding.bind(-1))
	_onboarding_guide.next_requested.connect(_move_onboarding.bind(1))
	_onboarding_guide.skipped.connect(_finish_onboarding)
	_onboarding_guide.input_settings_requested.connect(func() -> void:
		if _onboarding_device_page() and current_page == "home": _show_page("settings"))
	_onboarding_guide.library_requested.connect(_browse_onboarding_library)
	for button: Button in [_onboarding_guide.get_node("%Previous"), _onboarding_guide.get_node("%Next")]:
		UISelection.bind_pointer(button)
		button.pressed.connect(_play_menu_button_sound.bind(button))
	add_child(_onboarding_guide)


func _build_home(parent: Node) -> void:
	var layout := HomeLayout.instantiate()
	parent.add_child(layout)
	home_menu = layout.get_node("HomeMenu")
	_set_text(home_menu.get_node("Title"), AppIdentity.DISPLAY_NAME)
	var actions := [
		["Play", "1弦 · 开始游戏", "songs"], ["AudioLab", "2弦 · 音频实验室", "latency"],
		["Calibration", "3弦 · 延迟校准", "calibration_setup"], ["Tuner", "4弦 · 调音器", "tuner"],
		["Settings", "5弦 · 设置", "settings"], ["Exit", "6弦 · 退出游戏", "exit"]
	]
	for item in actions:
		var button: Button = home_menu.get_node(item[0])
		var destination: String = item[2]
		_bind_action_button(button, item[1], func() -> void:
			if destination == "exit": _show_exit_confirmation()
			else: _show_page(destination))
		if destination == "songs": home_start = button


func _build_exit_overlay() -> void:
	exit_overlay = Control.new()
	exit_overlay.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(exit_overlay)
	var shade := ColorRect.new()
	shade.color = Color(0.015, 0.02, 0.03, 0.45)
	shade.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	exit_overlay.add_child(shade)
	var center := CenterContainer.new()
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	exit_overlay.add_child(center)
	var body := _panel(center)
	body.set_meta("button_group_alignment", Control.SIZE_SHRINK_CENTER)
	body.get_parent().custom_minimum_size.x = 360
	var title := _label("退出游戏？", 31, BLUE)
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	body.add_child(title)
	_space(body, 8)
	exit_confirm_button = _button("1弦 · 确定退出", body, _confirm_exit)
	exit_cancel_button = _button("6弦 · 取消", body, _cancel_exit)
	for button in [exit_confirm_button, exit_cancel_button]:
		button.custom_minimum_size.y = 60
		button.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	exit_overlay.hide()


func _show_exit_confirmation() -> void:
	if current_page != "home" or interaction_state != InteractionState.MENU: return
	_set_home_buttons_enabled(false)
	exit_overlay.show()
	navigation.force_release()
	_set_interaction_state(InteractionState.EXIT_CONFIRM)
	exit_cancel_button.grab_focus()


func _cancel_exit() -> void:
	if interaction_state != InteractionState.EXIT_CONFIRM or _exit_pending: return
	exit_overlay.hide()
	_set_home_buttons_enabled(true)
	navigation.force_release()
	_set_interaction_state(InteractionState.MENU)
	home_start.grab_focus()


func _confirm_exit() -> void:
	if interaction_state != InteractionState.EXIT_CONFIRM or _exit_pending: return
	_exit_pending = true
	exit_confirm_button.disabled = true
	exit_cancel_button.disabled = true
	if not _guitar_menu_activation and is_instance_valid(menu_string_sound):
		await menu_string_sound.wait_until_finished()
	_exit_application()


func _exit_application() -> void:
	get_tree().quit()


func _set_home_buttons_enabled(enabled: bool) -> void:
	for button in pages["home"].find_children("*", "Button", true, false):
		button.disabled = not enabled


func _build_pause_overlay() -> void:
	pause_overlay = SessionPause.instantiate()
	add_child(pause_overlay)
	_pause_monitor_volume_slot = pause_overlay.get_node("%MonitorVolumeSlot")
	_bind_monitor_volume(pause_overlay.get_node("%MonitorVolume"))
	pause_practice = pause_overlay.get_node("%PracticeControls")
	pause_practice.options_changed.connect(_edit_practice_options)
	pause_title = pause_overlay.get_node("%Title")
	pause_rating = pause_overlay.get_node("%Rating")
	pause_percentage = pause_overlay.get_node("%Percentage")
	pause_result = pause_overlay.get_node("%Result")
	pause_breakdown = pause_overlay.get_node("%Breakdown")
	_set_text(pause_title, "已暂停")
	_set_text(pause_overlay.get_node("%RatingCaption"), "演奏评分")
	_set_text(pause_percentage, "全 Good 且延音完整 = 100%；Perfect 可超过 100%。", null, "tooltip_text")
	pause_bpm = pause_overlay.get_node("%Bpm")
	pause_bpm.value = _selected_bpm
	pause_bpm.value_changed.connect(_set_selected_bpm)
	_bind_pause_button(pause_overlay.get_node("%BpmMinus"), "−", func() -> void: pause_bpm.value -= 1)
	_bind_pause_button(pause_overlay.get_node("%BpmPlus"), "+", func() -> void: pause_bpm.value += 1)
	pause_mixer = pause_overlay.get_node("%Mixer")
	pause_mixer.set_tracks([])
	_connect_mixer(pause_mixer)
	pause_backing_status = pause_overlay.get_node("%BackingStatus")
	pause_continue = pause_overlay.get_node("%Continue")
	_bind_pause_button(pause_continue, "继续 · 3弦", _continue_session)
	pause_restart = pause_overlay.get_node("%Restart")
	_bind_pause_button(pause_restart, "重新开始 · 2弦", _restart_session)
	_bind_pause_button(pause_overlay.get_node("%Settings"), "设置 · 5弦", _open_pause_settings)
	_bind_pause_button(pause_overlay.get_node("%AudioLab"), "音频实验室 · 1弦", _open_pause_lab)
	_bind_navigation_button(pause_overlay.get_node("%Back"), "back")
	_bind_navigation_button(pause_overlay.get_node("%Home"), "home")
	pause_overlay.hide()


func _bind_pause_button(button: Button, caption: String, action: Callable) -> void:
	_set_text(button, caption)
	UISelection.bind_pointer(button)
	button.resized.connect(func() -> void: _style_action_button.call_deferred(button))
	button.pressed.connect(func() -> void:
		_play_menu_button_sound(button)
		action.call())
	_style_action_button.call_deferred(button)


func _build_calibration_results() -> void:
	calibration_results = CalibrationResults.instantiate()
	add_child(calibration_results)
	calibration_result_apply = calibration_results.get_node("%Apply")
	calibration_result_retry = calibration_results.get_node("%Retry")
	var content := calibration_result_apply.get_parent()
	calibration_bpm = _bpm_field(content)
	content.move_child(calibration_bpm.get_parent(), calibration_result_apply.get_index())
	apply_calibration_button = calibration_result_apply
	recalibrate_button = calibration_result_retry
	for button in [calibration_result_apply, calibration_result_retry]:
		UISelection.bind_pointer(button)
		button.resized.connect(func() -> void: _style_action_button.call_deferred(button))
	calibration_result_apply.pressed.connect(func() -> void:
		_play_menu_button_sound(calibration_result_apply)
		_apply_calibration())
	calibration_result_retry.pressed.connect(func() -> void:
		_play_menu_button_sound(calibration_result_retry)
		_retry_calibration_result())
	_bind_navigation_button(calibration_results.get_node("%Back"), "back")
	_bind_navigation_button(calibration_results.get_node("%Home"), "home")
	_bind_navigation_button(calibration_results.get_node("%Settings"), "settings")
	_set_text(calibration_results.get_node("%Title"), "校准完成")
	_set_text(calibration_results.get_node("%LatencyCaption"), "延迟补偿")
	_style_calibration_results()
	calibration_results.hide()


func _style_calibration_results() -> void:
	if not is_instance_valid(calibration_results): return
	for button in [calibration_result_apply, calibration_result_retry]:
		button.theme_type_variation = "PauseButton" if ui_style == "vinyl" else ""
		_style_action_button(button)
	_apply_ui_colors(calibration_results)
	_refresh_button_widths(calibration_results)


func _retry_calibration_result() -> void:
	if current_page != "calibration" or feel.phase != "complete" or calibration_result_retry.disabled: return
	if calibration_bpm.get_line_edit().has_focus(): calibration_bpm.apply()
	navigation.force_release()
	_restart_game()


func _update_calibration_results() -> void:
	if calibration_bpm.value != _selected_bpm: calibration_bpm.set_value_no_signal(_selected_bpm)
	var mapped_count := int(feel.summary.get("mapped_count", 0))
	# This page only reports the raw total compensation. Existing compensation
	# is intentionally not subtracted here; applying it belongs to gameplay.
	if mapped_count > 0: _set_text(calibration_results.get_node("%Latency"), "%+.1f ms", float(feel.summary["mapped_timing_mean_ms"]))
	else: _set_text(calibration_results.get_node("%Latency"), "— ms")
	calibration_result_retry.disabled = not feel.capture_active or feel.calibrating or _recording_busy
	_set_button_caption(calibration_result_retry, "重新校准 · 2弦")


func _style_pause_controls() -> void:
	if not is_instance_valid(pause_continue): return
	for field in pause_overlay.find_children("*", "LineEdit", true, false):
		field.theme_type_variation = "SettingsLineEdit" if ui_style == "vinyl" else ""
	for button in find_children("*", "Button", true, false):
		_style_action_button(button)


func _style_action_button(button: Button) -> void:
	if not is_instance_valid(button) or button.is_queued_for_deletion(): return
	if button.has_meta("player_avatar") or button.has_meta("layout_owned_style"): return
	if button is OptionButton or button is CheckBox or button is ColorPickerButton: return
	if button.get_parent() == home_menu: return
	var is_navigation := button.has_meta("navigation_action")
	if is_navigation: button.theme_type_variation = "NavigationButton"
	var header_navigation := button in [back_button, home_button]
	var compact := is_navigation or header_navigation or button.text in ["+", "−", "-"]
	compact = compact or (is_instance_valid(pause_overlay) and pause_overlay.is_ancestor_of(button))
	compact = compact or (is_instance_valid(exit_overlay) and exit_overlay.is_ancestor_of(button))
	var font_size := _role_size(str(button.get_meta("font_role"))) if button.has_meta("font_role") else (16 if compact else 18)
	if button.get_theme_font_size("font_size") != font_size:
		button.add_theme_font_size_override("font_size", font_size)
	if button.has_meta("string_shortcut"): _position_string_badge(button)
	if not is_navigation and is_instance_valid(pause_overlay) and pause_overlay.is_ancestor_of(button):
		button.theme_type_variation = "PauseButton" if ui_style == "vinyl" else ""
	var type := str(button.theme_type_variation) if not button.theme_type_variation.is_empty() else "Button"
	var feedback := button.get_node_or_null("_StateFeedback") as ButtonFeedback
	if feedback == null:
		feedback = ButtonFeedback.new()
		feedback.name = "_StateFeedback"
		button.add_child(feedback)
		feedback.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var normal := theme.get_stylebox("normal", type)
	var safe_left := 0.0
	var safe_right := 0.0
	if ui_style == "ticket" and type in ["Button", "NavigationButton"]:
		var badge := button.get_node_or_null("StringBadge") as Control
		var diameter := badge.size.x if badge != null and button.has_meta("string_shortcut") else 0.0
		var geometry := UIThemeLibrary.ticket_button_geometry(button.size, diameter)
		safe_left = float(geometry.text_start) if diameter > 0.0 else float(geometry.perforation_x) + 12.0
		safe_right = maxf(16.0, float(geometry.text_end_inset)) if header_navigation else safe_left
	elif button.has_meta("string_shortcut"):
		var badge := button.get_node("StringBadge") as Control
		safe_left = 12.0 + badge.size.x + 16.0
		safe_right = 16.0 if header_navigation else safe_left
	if button in [library_next, library_previous, library_confirm] or button.has_meta("compact_shortcut_padding"):
		# Reserve the badge on the left and only the frame or notch on the right.
		safe_right = maxf(16.0, button.size.y * 0.22 + 8.0)
	var best_result := button.get_node_or_null("BestResult") as Label
	if best_result != null and best_result.visible:
		best_result.add_theme_font_size_override("font_size", font_size)
		var width := ceilf(best_result.get_theme_font("font").get_string_size("888.8%", HORIZONTAL_ALIGNMENT_LEFT, -1, font_size).x)
		var inset := maxf(normal.get_content_margin(SIDE_RIGHT), safe_right)
		best_result.offset_right = -inset
		best_result.offset_left = -inset - width
		safe_right = inset + width + font_size * 0.65
	var hover := theme.get_stylebox("focus" if ui_style == "staff" and type in ["Button", "NavigationButton"] else "hover", type)
	var pedalboard_pressed := theme.get_stylebox("pressed", type) if ui_style == "pedalboard" and type != "OnboardingPrimary" else null
	feedback.configure(normal, hover, theme.get_stylebox("disabled", type), safe_left, safe_right, pedalboard_pressed)
	_fit_button_width.call_deferred(button)


func _set_interaction_state(state: InteractionState) -> void:
	_stop_track_preview()
	_stop_metronome_preview()
	interaction_state = state
	if current_page == "latency": _clear_lab_reading()
	if is_instance_valid(jazz_background):
		jazz_background.motion_enabled = state not in [InteractionState.PAUSED, InteractionState.EXIT_CONFIRM]
	_sync_session_overlay()
	_sync_onboarding_guide()
	_update_note_button_labels()
	_configure_navigation()
	_sync_monitor_access()
	_refresh_player_ui(false)


func _sync_session_overlay() -> void:
	var complete := current_page == "game" and feel.phase == "complete"
	var calibration_complete := current_page == "calibration" and feel.phase == "complete" and interaction_state != InteractionState.PAUSED
	if is_instance_valid(calibration_results):
		var newly_visible := calibration_complete and not calibration_results.visible
		calibration_results.visible = calibration_complete
		if calibration_complete:
			_update_calibration_results()
			if newly_visible:
				if calibration_result_apply.disabled: _focus_visible_button.call_deferred(calibration_result_retry)
				else: _focus_visible_button.call_deferred(calibration_result_apply)
	_update_pause_monitor_clearance()
	pause_overlay.reserve_song_slots(current_page == "game")
	if complete and not pause_overlay.visible:
		pause_practice.set_options(_practice_bars.size(), _practice_options)
	pause_overlay.visible = (interaction_state == InteractionState.PAUSED and not calibration_complete) or complete
	pause_restart.visible = current_page in ["game", "calibration"] and not complete
	pause_overlay.get_node("%AudioLab").visible = _can_open_pause_lab()
	var song := current_page == "game"
	_pause_monitor_volume_slot.visible = song and interaction_state == InteractionState.PAUSED and not complete
	pause_rating.visible = song
	pause_result.visible = not _pause_returns_to_page()
	pause_breakdown.visible = song
	pause_practice.visible = song
	_update_wait_controls()
	if not pause_overlay.visible: return
	_update_pause_actions(feel.capture_active and not feel.calibrating)
	pause_mixer.set_editable(not complete)
	if is_instance_valid(pause_mixer): pause_mixer.visible = current_page == "game" and _has_backing() and not pause_mixer.track_snapshot().is_empty()
	pause_overlay.get_node("%Tracks").visible = pause_mixer.visible
	_update_backing_status()
	pause_bpm.get_parent().visible = current_page in ["game", "calibration"]
	pause_bpm.set_value_no_signal(_selected_bpm)
	pause_bpm.editable = interaction_state == InteractionState.PAUSED or complete
	for control in pause_bpm.get_parent().get_children():
		if control is Button: control.disabled = not pause_bpm.editable
	if complete:
		_set_text(pause_title, "演奏完成")
	else:
		_set_text(pause_title, "已暂停")
	if song:
		if not complete and _pause_snapshot.is_empty(): _pause_snapshot = feel.performance_result(true)
		PracticeResultView.present(pause_overlay, feel.summary if complete else _pause_snapshot, _set_text, not complete, _resume_needs_restart)
	else:
		if _resume_needs_restart:
			_set_text(pause_result, "输入设置已更改，本轮将重新开始。")
		else:
			_set_text(pause_result, "得分 %d · 连击 %d", [feel.score, feel.combo])
	_set_button_caption(pause_continue, "返回校准 · 3弦" if current_page == "calibration" and feel.phase == "complete" else ("再来一次 · 3弦" if complete else ("重新开始 · 3弦" if _resume_needs_restart and not _pause_returns_to_page() else "继续 · 3弦")))
	_set_button_caption(pause_restart, "重新校准 · 2弦" if current_page == "calibration" else "重新开始 · 2弦")


func _update_pause_actions(input_ready: bool) -> void:
	var backing_ready := current_page != "game" or _backing_can_play()
	pause_continue.disabled = not _pause_returns_to_page() and (not input_ready or not backing_ready)
	pause_restart.disabled = not input_ready or not backing_ready


func _pause_returns_to_page() -> bool:
	return current_page not in ["game", "calibration", "latency", "tuner"] or (current_page == "calibration" and feel.phase == "complete")


func _continue_session() -> void:
	_restart_when_backing_ready = false
	if _pause_returns_to_page():
		if pause_bpm.is_visible_in_tree() and pause_bpm.get_line_edit().has_focus(): pause_bpm.apply()
		navigation.force_release()
		_set_interaction_state(InteractionState.MENU)
		if is_instance_valid(_pause_return_focus) and _pause_return_focus.is_visible_in_tree(): _pause_return_focus.grab_focus()
		return
	if current_page == "game" and pause_practice.visible: pause_practice.apply_pending_edit()
	if current_page == "game" and feel.phase == "complete":
		_restart_session()
		return
	if pause_bpm.editable and pause_bpm.get_line_edit().has_focus(): pause_bpm.apply()
	_resume_test()


func _restart_session() -> void:
	_restart_when_backing_ready = false
	if current_page not in ["game", "calibration"]: return
	if interaction_state != InteractionState.PAUSED and not (current_page == "game" and feel.phase == "complete"): return
	if current_page == "game" and pause_practice.visible: pause_practice.apply_pending_edit()
	if pause_bpm.get_line_edit().has_focus(): pause_bpm.apply()
	if not feel.capture_active or feel.calibrating: return
	navigation.force_release()
	if not _backing_can_play():
		_restart_when_backing_ready = _backing_failed_key != _backing_key()
		return
	_restart_game()


func _open_pause_settings() -> void:
	if interaction_state != InteractionState.PAUSED and not (
		(current_page == "game" or current_page == "calibration") and feel.phase == "complete"
	): return
	if current_page == "settings":
		_continue_session()
		return
	_restart_when_backing_ready = false
	_settings_return_page = current_page
	current_page = "settings"
	_set_settings_header_style(true)
	if _settings_return_page == "calibration" and is_instance_valid(settings_view):
		settings_view.select_section("advanced")
	for key in pages: pages[key].visible = key == "settings"
	header.show()
	_set_text(page_title, "设置")
	notice.hide()
	navigation.force_release()
	_set_interaction_state(InteractionState.MENU)
	_update_calibration_controls()
	_refresh_input_labels(probe.last_frame, false)


func _can_open_pause_lab() -> bool:
	return _lab_return_page.is_empty() and current_page not in ["home", "latency"] and (
		interaction_state == InteractionState.PAUSED or (current_page == "game" and feel.phase == "complete"))


func _open_pause_lab() -> void:
	if not _can_open_pause_lab(): return
	if not _ensure_audio_lab(): return
	if pause_practice.is_visible_in_tree(): pause_practice.apply_pending_edit()
	if pause_bpm.is_visible_in_tree() and pause_bpm.get_line_edit().has_focus(): pause_bpm.apply()
	_restart_when_backing_ready = false
	_lab_return_page = current_page
	_lab_settings_return_page = _settings_return_page
	_lab_started_capture = probe.state in ["idle", "stopping"]
	current_page = "latency"
	for key in pages: pages[key].visible = key == "latency"
	_place_monitor_bar(true)
	header.show()
	_update_page_title()
	notice.hide()
	navigation.force_release()
	_set_interaction_state(InteractionState.TESTING)
	_sync_analysis_modes()
	effects_editor.select_pedalboard()
	if _lab_started_capture:
		pending_start = true
		if probe.state == "idle": _begin_capture()


func _return_from_pause_lab() -> void:
	current_page = _lab_return_page
	_lab_return_page = ""
	_settings_return_page = _lab_settings_return_page
	_lab_settings_return_page = ""
	var visible_page := "game" if current_page == "calibration" else current_page
	for key in pages: pages[key].visible = key == visible_page
	_place_monitor_bar(false)
	var performance := current_page in ["game", "calibration"]
	header.visible = not performance
	_update_page_title()
	notice.hide()
	navigation.force_release()
	var complete := current_page == "game" and feel.phase == "complete"
	if performance and feel.phase != "complete" and not feel.paused: _resume_needs_restart = true
	_set_interaction_state(InteractionState.MENU if complete else InteractionState.PAUSED)
	_sync_analysis_modes()
	_update_game()
	pause_continue.grab_focus()
	var needs_capture := (note_control_enabled or performance or current_page == "tuner"
		or _settings_return_page in ["game", "calibration", "tuner"])
	if _lab_started_capture and not needs_capture:
		pending_start = false
		if probe.state in ["running", "starting"]: probe.stop_capture()
	_lab_started_capture = false


func _return_from_pause_settings() -> void:
	current_page = _settings_return_page
	_settings_return_page = ""
	_set_settings_header_style(false)
	for key in pages: pages[key].visible = key == ("game" if current_page == "calibration" else current_page)
	header.visible = current_page not in ["game", "calibration"]
	_update_page_title()
	notice.hide()
	navigation.force_release()
	if current_page in ["game", "calibration"] and feel.phase != "complete" and not feel.paused:
		_resume_needs_restart = true
	_set_interaction_state(InteractionState.MENU if current_page in ["game", "calibration"] and feel.phase == "complete" else InteractionState.PAUSED)
	_sync_analysis_modes()
	_update_game()


func _pause_test() -> void:
	if current_page == "home" or interaction_state not in [InteractionState.MENU, InteractionState.TESTING]: return
	if current_page == "song_detail" and _chart_load_pending_start:
		_chart_load_pending_start = false
		_update_song_info()
	_pause_return_focus = get_viewport().gui_get_focus_owner()
	if interaction_state == InteractionState.TESTING:
		_stop_diagnostic_recording("pause")
		if feel.follow_active and feel.phase != "complete": feel.pause_follow()
	_pause_snapshot = {}
	if current_page == "game":
		pause_practice.set_options(_practice_bars.size(), _practice_options)
	navigation.force_release()
	_set_interaction_state(InteractionState.PAUSED)
	pause_continue.grab_focus()


func _resume_test() -> void:
	_stop_track_preview()
	if interaction_state != InteractionState.PAUSED or not feel.capture_active or feel.calibrating: return
	if current_page == "game" and not _backing_can_play(): return
	if current_page in ["latency", "tuner"]: pass
	elif _resume_needs_restart:
		_restart_game()
		return
	else:
		if current_page == "game":
			if career != null and not career.retry_pending_round():
				_player_error(career.error)
				return
			var previous_wait_mode := feel.wait_mode
			if _playing_options != _practice_options and not feel.set_practice_options(_transport_options()): return
			_playing_options = _practice_options.duplicate()
			if career != null and feel.wait_mode != previous_wait_mode:
				career.discard_attempt()
		if not feel.resume_follow(metronome.resume_calibration_clicks if current_page == "calibration" else Callable()): return
	_input_interrupted = false
	_set_interaction_state(InteractionState.TESTING)
	if current_page in ["game", "calibration"]: _begin_diagnostic_recording()


func _update_note_button_labels() -> void:
	if not is_instance_valid(back_button): return
	var menu := interaction_state == InteractionState.MENU and not _onboarding_visible()
	_set_button_caption(back_button, "返回上一页 · 4弦" if menu else "返回上一页")
	_set_button_caption(home_button, "返回主菜单 · 6弦" if menu else "返回主菜单")
	pause_button.visible = interaction_state == InteractionState.TESTING and current_page != "game"


func _set_button_caption(button: Button, caption: String, values: Variant = null) -> void:
	_set_text(button, caption, values)


func _build_song_library(parent: Node) -> void:
	var view := SongLibraryScene.instantiate()
	parent.add_child(view)
	var open: Button = view.get_node("%OpenFolder")
	var refresh: Button = view.get_node("%Refresh")
	_set_text(open, "打开曲谱文件夹")
	_set_text(refresh, "刷新曲库")
	open.pressed.connect(func() -> void:
		_open_song_folder(library_folder if _library_collection.is_empty() else _library_collection))
	refresh.pressed.connect(_force_refresh_song_library)
	var controls := view.get_node("%Navigation")
	_library_navigation_grid = controls
	(controls.get_parent() as Control).resized.connect(_update_library_navigation_columns)
	library_next = controls.get_node("%Next")
	library_previous = controls.get_node("%Previous")
	library_confirm = controls.get_node("%Confirm")
	var bindings := [
		[library_next, "下一个 · 1弦", _move_library_selection.bind(1)],
		[library_previous, "上一个 · 2弦", _move_library_selection.bind(-1)],
		[library_confirm, "确定 · 3弦", _confirm_library_selection],
	]
	for binding in bindings:
		var button: Button = binding[0]
		var action: Callable = binding[2]
		UISelection.bind_pointer(button)
		button.resized.connect(func() -> void: _style_action_button.call_deferred(button))
		_set_text(button, binding[1])
		button.pressed.connect(func() -> void:
			_play_menu_button_sound(button)
			action.call())
		_style_action_button.call_deferred(button)
	library_status = view.get_node("%Status")
	song_list = view.get_node("%SongList")
	library_info_card = view.get_node("%SongInfoCard")
	library_preview_title = library_info_card.get_node("%Title")
	library_preview_kind = library_info_card.get_node("%Kind")
	library_preview_info = library_info_card.get_node("%Summary")


func _build_song_detail(parent: Node) -> void:
	var detail := SongDetail.instantiate()
	parent.add_child(detail)
	song_info_card = detail.get_node("%SongInfoCard")
	song_info = detail.get_node("%Title")
	song_track = detail.get_node("%PracticeTrack")
	detail_practice = detail.get_node("%PracticeControls")
	detail_practice.options_changed.connect(_edit_practice_options)
	song_track.item_selected.connect(_on_practice_track_selected)
	_set_text(detail.get_node("%TrackCaption"), "演奏轨道")
	song_track_info = detail.get_node("%TrackInfo")
	song_bpm = detail.get_node("%Bpm")
	song_bpm.value_changed.connect(_set_selected_bpm)
	detail.get_node("%BpmMinus").pressed.connect(func() -> void: song_bpm.value -= 1)
	detail.get_node("%BpmPlus").pressed.connect(func() -> void: song_bpm.value += 1)
	song_bpm_reset = detail.get_node("%RestoreBpm")
	_bind_bpm_reset(song_bpm_reset)
	detail_backing_panel = detail.get_node("BackingPanel")
	score_tabs = detail.get_node("%ScoreTabs")
	score_preview = detail.get_node("%乐谱预览")
	detail_mixer = score_preview.get_node("%Mixer")
	detail_mixer.set_tracks([])
	_connect_mixer(detail_mixer)
	score_preview.preview_requested.connect(_preview_mix)
	score_preview.mixer_toggled.connect(detail_mixer.set_panel_expanded)
	score_tabs.tab_changed.connect(func(index: int) -> void:
		if index != 0: _stop_track_preview())
	backing_status = detail.get_node("%BackingStatus")
	song_start = detail.get_node("%Start")
	_set_text(song_start, "开始跟弹 · 3弦")
	UISelection.bind_pointer(song_start)
	song_start.resized.connect(func() -> void: _style_action_button.call_deferred(song_start))
	song_start.pressed.connect(func() -> void:
		_play_menu_button_sound(song_start)
		_start_selected_song())
	_style_action_button.call_deferred(song_start)


func _build_calibration_setup(parent: Node) -> void:
	var detail := SongDetail.instantiate()
	parent.add_child(detail)
	calibration_setup_detail = detail
	detail.get_node("%PracticeTrack").get_parent().hide()
	detail.get_node("%PracticeControls").hide()
	detail.get_node("%BackingStatus").hide()
	detail.get_node("%TrackInfo").set("reserved_lines", 2)
	calibration_score_tabs = detail.get_node("%ScoreTabs")
	calibration_score_tabs.current_tab = 0
	_set_text(detail.get_node("%Title"), "延迟校准")
	calibration_setup_bpm = detail.get_node("%Bpm")
	calibration_setup_bpm.value_changed.connect(_set_selected_bpm)
	detail.get_node("%BpmMinus").pressed.connect(func() -> void: calibration_setup_bpm.value -= 1)
	detail.get_node("%BpmPlus").pressed.connect(func() -> void: calibration_setup_bpm.value += 1)
	calibration_bpm_reset = detail.get_node("%RestoreBpm")
	_bind_bpm_reset(calibration_bpm_reset)
	calibration_start = detail.get_node("%Start")
	_set_text(calibration_start, "开始校准 · 3弦")
	UISelection.bind_pointer(calibration_start)
	calibration_start.resized.connect(func() -> void: _style_action_button.call_deferred(calibration_start))
	calibration_start.pressed.connect(func() -> void:
		_play_menu_button_sound(calibration_start)
		_start_calibration())
	_style_action_button.call_deferred(calibration_start)
	_update_calibration_info()


func _update_calibration_info() -> void:
	if not is_instance_valid(calibration_setup_detail): return
	var track := Feel.calibration_chart(_selected_bpm)
	track["name"] = tr("一弦空弦 E4")
	track["score_bars"] = ChartLibrary.Midi.score_bars(track)
	var song := {"title": tr("延迟校准"), "composer": "Gugu Groove",
		"description": tr("先 8 个四分音符，再 16 个八分音符 · 四拍预备")}
	var info := _song_info_fields(song, track)
	var seconds := roundi(info.duration_seconds)
	@warning_ignore("integer_division")
	var duration := "%d:%02d" % [seconds / 60, seconds % 60]
	_set_text(calibration_setup_detail.get_node("%TrackInfo"), "%d BPM · %s 拍\n%d 个音符 · 时长 %s",
		[roundi(track.bpm), "4/4", track.note_count, duration])
	calibration_setup_detail.get_node("%乐谱预览").set_score(song, track)
	calibration_setup_detail.get_node("%SongInfoCard").show_song(track, song.title, info)


func _start_calibration() -> void:
	if probe.state == "error":
		_problem(probe.state_detail)
		return
	if calibration_setup_bpm.get_line_edit().has_focus(): calibration_setup_bpm.apply()
	_show_page("calibration")


func _refresh_songs(force_reload := false, stamp := "") -> void:
	if stamp.is_empty() and force_reload:
		stamp = ChartLibrary.fingerprint(library_folder)
		_library_catalog = ChartLibrary.list_entries(library_folder)
	elif stamp.is_empty():
		stamp = _library_stamp
	if force_reload or stamp != _library_stamp:
		_library_stamp = stamp
		_library_rendered_collection = null
		_library_cache.clear()
		_library_queue.clear()
		# Discard a result started before the refresh and queue its path again.
		_library_import_path = ""
		_backing_queue.clear()
		_library_errors.clear()
		_library_pending_open = ""
	var collections := {}
	if _library_catalog != null:
		for entry: Dictionary in _library_catalog:
			if entry.kind == "collection": collections[entry.path] = entry.files
		if not _library_collection.is_empty() and not collections.has(_library_collection): _library_collection = ""
	elif not _library_collection.is_empty() and not DirAccess.dir_exists_absolute(_library_collection):
		_library_collection = ""
	if _library_rendered_collection == _library_collection:
		if not is_instance_valid(library_primary):
			library_primary = _library_rows.get(_library_root_selection, _library_rows.values().front() if not _library_rows.is_empty() else null)
		_present_library_list()
		return
	var previous := _library_root_selection if _library_collection.is_empty() else ""
	if is_instance_valid(library_primary):
		previous = str(library_primary.get_meta("entry", {}).get("path", previous))
	for child in song_list.get_children():
		song_list.remove_child(child)
		child.queue_free()
	_library_rows.clear()
	_library_rendered_collection = _library_collection
	var entries: Array[Dictionary]
	if _library_catalog == null:
		entries = ChartLibrary.list_entries(library_folder, _library_collection)
	elif _library_collection.is_empty():
		entries = _library_catalog
	else:
		entries = ChartLibrary.collection_entries(_library_collection, collections[_library_collection])
	var first: Button = null
	var selected: Button
	for entry: Dictionary in entries:
		var button := _button("", song_list, _open_library_entry.bind(entry), SongLibraryRow)
		_library_rows[entry.path] = button
		button.set_meta("entry", entry)
		if entry.kind == "song": button.set_meta("song_id", ChartLibrary.history_id(entry.path))
		button.set_meta("layout_owned_width", true)
		button.set_meta("font_role", "list")
		button.set_meta("caption_secondary_ratio", 20.0 / 26.0)
		button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		button.clip_text = true
		button.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		button.alignment = HORIZONTAL_ALIGNMENT_LEFT
		button.custom_minimum_size.y = 88
		if entry.kind == "song" and _library_cache.has(entry.path): _set_library_song(button, _library_cache[entry.path])
		button.tooltip_text = ""
		_bind_library_item(button)
		if str(entry.path) == previous: selected = button
		if first == null: first = button
		if entry.kind == "collection":
			for path: String in entry.files: _queue_library_import(path)
		else:
			_queue_library_import(str(entry.path))
	library_primary = selected if selected != null else first
	_library_count = entries.size()
	_refresh_library_captions()
	_apply_font_roles(song_list)
	_refresh_button_widths(song_list)
	_present_library_list()


func _present_library_list() -> void:
	_update_library_status()
	_update_library_preview()
	_configure_navigation()
	if current_page == "songs":
		if _library_collection.is_empty(): _set_text(page_title, "选择曲谱")
		else: _set_text(page_title, "%s", _library_collection.get_file())
		_focus_visible_button.call_deferred(library_primary)


func _set_library_song(button: Button, song: Dictionary) -> void:
	if not bool(song.get("ok", false)): return
	button.set_meta("song", song)


func _open_library_entry(entry: Dictionary) -> void:
	if entry.kind == "collection":
		_library_pending_open = ""
		_library_root_selection = str(entry.path)
		_library_collection = str(entry.path)
		library_primary = null
		_refresh_songs()
		return
	var path := str(entry.path)
	if _library_cache.has(path):
		var song: Dictionary = _library_cache[path]
		if bool(song.get("ok", false)): _select_song(song)
		return
	_library_pending_open = path
	_queue_library_import(path, true)
	_update_library_preview()


func _bind_library_item(button: Button) -> void:
	button.focus_entered.connect(func() -> void:
		if current_page == "songs" and is_instance_valid(library_primary) and library_primary != button and not _guitar_menu_activation and is_instance_valid(menu_string_sound):
			menu_string_sound.play_soft(true)
		if str(button.get_meta("entry", {}).get("path", "")) != _library_pending_open: _library_pending_open = ""
		library_primary = button
		var scroll := song_list.get_parent() as ScrollContainer
		scroll.ensure_control_visible.call_deferred(button)
		_update_library_preview())


func _queue_library_import(path: String, priority := false) -> void:
	if _library_cache.has(path) or path == _library_import_path: return
	if _library_queue.has(path):
		if not priority: return
		_library_queue.erase(path)
	if priority: _library_queue.push_front(path)
	else: _library_queue.append(path)


func _poll_library_import() -> void:
	if interaction_state == InteractionState.PAUSED or current_page not in ["home", "songs", "song_detail", "settings"]: return
	if _library_import_thread != null:
		if _library_import_thread.is_alive(): return
		var song: Dictionary = _library_import_thread.wait_to_finish()
		_library_import_thread = null
		var path := _library_import_path
		_library_import_path = ""
		if path.is_empty() or not FileAccess.file_exists(path): return
		_library_cache[path] = song
		if bool(song.get("ok", false)):
			_enqueue_backing(song)
			if current_page == "song_detail" and selected_song.get("path") == path:
				var backing: Dictionary = song.get("backing", {})
				if selected_song.get("backing", {}).get("external_audio", {}) != backing.get("external_audio", {}):
					# A companion file can arrive after the score while this page is open.
					_stop_track_preview()
					backing_player.clear()
					selected_song["backing"] = backing.duplicate(true)
					_backing_ready_key = ""
					_backing_loading_key = ""
					_backing_failed_key = ""
					_backing_alignment.clear()
					_backing_error = ""
					_mix_settings = BackingPlayer.selection_mix_for_tracks(backing.get("tracks", []), _mix_overrides, str(_selected_song_track().get("id", "")))
					_apply_backing_mix()
					_sync_mixer_tracks()
					_request_backing_preparation()
				# Credits alone do not reset the selected track or tempo.
				if song.has("metadata"): selected_song["metadata"] = song.metadata
				else: selected_song.erase("metadata")
				_update_song_info()
				_refresh_score_preview()
			var row: Button = _library_rows.get(path)
			if is_instance_valid(row):
				_set_library_song(row, song)
				_refresh_library_captions(row)
		elif not _library_errors.has(path + ": " + str(song.get("error", ""))):
			_library_errors.append(path + ": " + str(song.get("error", "")))
		_update_library_status()
		var entry: Dictionary = library_primary.get_meta("entry", {}) if is_instance_valid(library_primary) else {}
		if current_page == "songs" and entry.get("path", "") == path:
			_update_library_preview()
		elif current_page == "songs" and path in entry.get("files", []):
			_refresh_library_preview_text()
		if _library_pending_open == path:
			_library_pending_open = ""
			if current_page == "songs" and bool(song.get("ok", false)): _select_song(song)
	if not _library_queue.is_empty() and current_page in ["home", "songs", "song_detail", "settings"]:
		_library_import_path = _library_queue.pop_front()
		_library_import_thread = Thread.new()
		_library_import_thread.start(ChartLibrary.load_song.bind(_library_import_path))


func _import_dropped_scores(paths: PackedStringArray) -> void:
	if current_page not in ["home", "songs", "song_detail"]: return
	var target := ProjectSettings.globalize_path(library_folder if _library_collection.is_empty() else _library_collection)
	var result := LibraryFileImport.import_paths(paths, target)
	_show_page("songs")
	_check_library_changes(true)
	_library_drop_errors.assign(result.errors)
	_update_library_status()


func _open_song_folder(folder: String) -> void:
	OS.shell_open(ProjectSettings.globalize_path(folder))


func _force_refresh_song_library() -> void:
	_library_drop_errors.clear()
	_check_library_changes(true)


func _check_library_changes(force_reload := false) -> void:
	_library_force_refresh = _library_force_refresh or force_reload
	if current_page not in ["home", "songs", "song_detail"] and not (current_page == "settings" and _library_force_refresh): return
	if not is_instance_valid(song_list) or _library_watch_thread != null: return
	_library_watch_thread = Thread.new()
	if _library_watch_thread.start(_scan_library_catalog.bind(library_folder, _library_stamp, _library_force_refresh), Thread.PRIORITY_LOW) == OK:
		_library_force_refresh = false
	else:
		_library_watch_thread = null


static func _scan_library_catalog(folder: String, previous_stamp: String, force_reload: bool) -> Dictionary:
	var stamp := ChartLibrary.fingerprint(folder)
	var result := {"folder": folder, "stamp": stamp, "force": force_reload}
	if force_reload or stamp != previous_stamp: result["entries"] = ChartLibrary.list_entries(folder)
	return result


func _poll_library_watch() -> void:
	if _library_watch_thread == null or _library_watch_thread.is_alive(): return
	if current_page not in ["home", "songs", "song_detail", "settings"] or interaction_state == InteractionState.PAUSED: return
	var catalog: Dictionary = _library_watch_thread.wait_to_finish()
	_library_watch_thread = null
	if catalog.folder == library_folder and catalog.has("entries"):
		_library_catalog = catalog.entries
		_refresh_songs(catalog.force, catalog.stamp)
	if _library_force_refresh: _check_library_changes()


func _update_library_preview() -> void:
	var entry: Dictionary = library_primary.get_meta("entry", {}) if is_instance_valid(library_primary) else {}
	var path := str(entry.get("path", ""))
	var song: Dictionary = _library_cache.get(path, {})
	var loaded := bool(song.get("ok", false))
	_preload_library_backing(song if loaded else {})
	if loaded: _enqueue_backing(song, true)
	elif entry.get("kind") == "song": _queue_library_import(path, true)
	_refresh_library_preview_text()


func _refresh_library_preview_text() -> void:
	if not is_instance_valid(library_info_card): return
	if not is_instance_valid(library_primary):
		library_info_card.show_status(tr("选择曲谱"), "", tr("放入曲谱后将自动显示。"))
		return
	var entry: Dictionary = library_primary.get_meta("entry", {})
	var title := str(entry.get("title", ""))
	if entry.get("kind") == "collection":
		var names: Array[String] = []
		for path: String in entry.files:
			var collection_song: Dictionary = _library_cache.get(path, {})
			names.append(_song_title(collection_song) if bool(collection_song.get("ok", false)) else path.get_file().get_basename())
		library_info_card.show_status(title, tr("曲集 · %d 首曲目") % entry.files.size(), "\n".join(names))
		return
	var path := str(entry.get("path", ""))
	var song: Dictionary = _library_cache.get(path, {})
	if song.is_empty():
		library_info_card.show_status(title, path.get_extension().to_upper(), tr("读取曲谱…"))
	elif not bool(song.get("ok", false)):
		library_info_card.show_status(title, tr("无法读取曲谱"), str(song.get("error", "")))
	else:
		var track := _preview_track(song)
		library_info_card.show_song(track, _song_title(song), _song_info_fields(song, track))


func _preview_track(song: Dictionary) -> Dictionary:
	var tracks: Array = song.get("tracks", [])
	var key := _song_preferences_key(song)
	var saved := str(_interface_settings.get_value("song_practice_track", key, "")) if not key.is_empty() else ""
	var index := Instruments.preferred_track_index(tracks, str(_manual_practice_track_ids.get(key, "")), saved)
	if index >= 0: return tracks[index]
	return tracks.front() if not tracks.is_empty() else {}


func _song_preferences_key(song: Dictionary) -> String:
	var path := str(song.get("path", ""))
	return FileAccess.get_sha256(path) if FileAccess.file_exists(path) else ""


func _song_info_fields(song: Dictionary, track: Dictionary) -> Dictionary:
	var source := {}
	var timeline: Dictionary = track if not track.is_empty() else song.get("backing", {})
	if timeline.has("bpm"): source["bpm"] = timeline.bpm
	if timeline.has("length_beats") and not timeline.get("tempo_map", []).is_empty():
		source["duration_seconds"] = Feel.seconds_at_chart_beat(timeline.tempo_map, timeline.length_beats)
	if track.has("note_count"): source["note_count"] = track.note_count
	if not track.get("tuning", []).is_empty():
		var names: Array[String] = []
		for pitch: int in track.tuning: names.append(Feel.note_name(pitch))
		source["tuning"] = names
	return ChartLibrary.song_info(song, source)


func _move_library_selection(direction: int) -> void:
	var items: Array[Button] = []
	for child in song_list.get_children():
		if child is Button and not child.disabled and not child.is_queued_for_deletion(): items.append(child)
	if items.is_empty(): return
	var index := items.find(library_primary)
	var target := items[0] if index < 0 else items[posmod(index + direction, items.size())]
	UISelection.focus(target)


func _confirm_library_selection() -> void:
	if is_instance_valid(library_primary) and not library_primary.is_queued_for_deletion() and not library_primary.disabled:
		library_primary.pressed.emit()


func _update_library_status() -> void:
	var errors := _library_errors + _library_drop_errors
	var details := tr(" · %d 个文件无法读取") % errors.size() if not errors.is_empty() else ""
	if _library_count == 0: details += " · " + tr("放入曲谱后将自动显示。")
	_set_text(library_status, "%d 个项目%s" if _library_collection.is_empty() else "%d 首曲目%s", [_library_count, details])
	library_status.tooltip_text = library_status.text + "\n" + "\n".join(errors) if not errors.is_empty() else ""


func _select_song(song: Dictionary) -> void:
	var preview_bpm := clampf(float(song.get("backing", {}).get("bpm", 60)), 30, 999)
	var preview_key := _backing_key_for(song, preview_bpm)
	var promoted := not preview_key.is_empty() and preview_key == _backing_preview_key \
		and (backing_player.is_loading() or backing_player.is_prepared_for(preview_bpm))
	var preview_alignment := _backing_preview_alignment.duplicate(true)
	_backing_preview_key = ""
	_backing_preview_alignment.clear()
	# Keep the current paper when reopening the same catalog entry. A loaded
	# replacement receives its own working copy and releases stale payloads.
	if not is_same(song, _selected_catalog_song):
		if not selected_song.is_empty(): _release_song_payloads(selected_song)
		selected_song = song.duplicate(true)
		_selected_catalog_song = song
	_chart_load_pending_start = false
	_chart_failed_key = []
	_preview_note_source = []
	_preview_note_plan = {}
	_preview_staff_source = {}
	_preview_staff_plan = {}
	_backing_alignment.clear()
	_backing_ready_key = ""
	_backing_loading_key = ""
	_backing_failed_key = ""
	_backing_error = ""
	if is_instance_valid(backing_player) and not promoted: backing_player.clear()
	var tracks: Array = song.get("backing", {}).get("tracks", [])
	_mix_song_key = _song_preferences_key(song)
	_mix_overrides = (_interface_settings.get_value("song_mix", _mix_song_key, {}) as Dictionary).duplicate(true) if not _mix_song_key.is_empty() else {}
	song_track.clear()
	song_track.set_meta("i18n_items", {})
	var choices: Array = []
	for track: Dictionary in selected_song.get("tracks", []):
		var playable := bool(track.get("playable", false))
		if str(song.get("format", "")) in ["guitar_pro", "musicxml", "midi"] and not playable: continue
		song_track.add_item("")
		song_track.set_item_metadata(song_track.item_count - 1, track)
		choices.append(track)
	var saved_track := str(_interface_settings.get_value("song_practice_track", _mix_song_key, "")) if not _mix_song_key.is_empty() else ""
	var preferred := Instruments.preferred_track_index(choices, str(_manual_practice_track_ids.get(_mix_song_key, "")), saved_track)
	if preferred >= 0:
		song_track.select(preferred)
	_mix_settings = BackingPlayer.selection_mix_for_tracks(tracks, _mix_overrides, str(_selected_song_track().get("id", "")))
	_apply_backing_mix()
	song_track.disabled = song_track.item_count == 0
	score_preview.close_mixer()
	score_tabs.current_tab = 0
	_selected_bpm = _song_default_bpm()
	song_bpm.set_value_no_signal(_selected_bpm)
	song_bpm.get_line_edit().text = str(roundi(_selected_bpm))
	_backing_background_failures.erase(_backing_key_for(song, _selected_bpm))
	_show_page("song_detail")
	_refresh_track_captions()
	if promoted:
		_backing_alignment = preview_alignment
		if backing_player.is_loading(): _backing_loading_key = preview_key
		else:
			_backing_ready_key = preview_key
			_apply_backing_mix()
	_sync_mixer_tracks()
	_request_backing_preparation()
	_update_song_info()
	if not song_start.disabled: _focus_visible_button.call_deferred(song_start)


func _selected_song_track() -> Dictionary:
	if song_track.selected < 0: return {}
	return song_track.get_item_metadata(song_track.selected)


func _on_practice_track_selected(_index: int) -> void:
	_chart_load_pending_start = false
	_preview_note_source = []
	_preview_note_plan = {}
	_preview_staff_source = {}
	_preview_staff_plan = {}
	_stop_track_preview()
	var id := str(_selected_song_track().get("id", ""))
	if not _mix_song_key.is_empty() and not id.is_empty():
		_manual_practice_track_ids[_mix_song_key] = id
		_interface_settings.set_value("song_practice_track", _mix_song_key, id)
		_save_audio_preferences()
	_mix_settings = BackingPlayer.selection_mix_for_tracks(selected_song.get("backing", {}).get("tracks", []), _mix_overrides, id)
	_apply_backing_mix()
	_sync_mixer_tracks()
	_reset_practice_selection()
	_refresh_score_preview()
	_update_song_info()


func _reset_practice_selection() -> void:
	_practice_bars = PracticeBars.ranges(_selected_song_track())
	_practice_options = {"loop_enabled": false, "start_bar": 1, "end_bar": maxi(1, _practice_bars.size()), "count_in": true, "wait_mode": false}
	detail_practice.set_options(_practice_bars.size(), _practice_options)


func _edit_practice_options(options: Dictionary) -> void:
	_practice_options = options.duplicate()


func _transport_options() -> Dictionary:
	var options := {"wait_mode": _practice_options.get("wait_mode", false),
		"loop_enabled": _practice_options.get("loop_enabled", false), "loop_count_in": _practice_options.get("count_in", true)}
	if options.loop_enabled and not _practice_bars.is_empty():
		options["start_beat"] = _practice_bars[int(_practice_options.start_bar) - 1].start_beat
		options["end_beat"] = _practice_bars[int(_practice_options.end_bar) - 1].end_beat
	return options


func _update_song_info() -> void:
	_set_text(song_info, "%s", _song_title(selected_song))
	var original := _selected_song_track()
	var info_track := original if not original.is_empty() else _preview_track(selected_song)
	var info := _song_info_fields(selected_song, info_track)
	song_info_card.show_song(info_track, _song_title(selected_song), info)
	var track := _scaled_track(original) if not original.is_empty() else {}
	var chart_failed: bool = not _chart_failed_key.is_empty() and _chart_key(original) == _chart_failed_key \
		and original.get("notes", []).is_empty()
	song_start.disabled = track.is_empty() or not bool(track.get("playable", false)) or _chart_load_pending_start or chart_failed
	if track.is_empty():
		_set_text(song_track_info, "这首曲目只有伴奏音轨。" if str(selected_song.get("format", "")) in ["guitar_pro", "musicxml", "midi"] else "这个文件没有可用旋律轨。")
		_update_backing_status()
		return
	var tempos: Array = track.get("tempo_map", [])
	var seconds := roundi(Feel.seconds_at_chart_beat(tempos, float(track.get("length_beats", 0.0))))
	@warning_ignore("integer_division")
	var duration := "%d:%02d" % [seconds / 60, seconds % 60]
	var meters: Array[String] = []
	for meter: Dictionary in track.get("meter_map", []):
		var caption := "%d/%d" % [int(meter.get("numerator", track.get("beats_per_bar", 4))), int(meter.get("denominator", 4))]
		if not meters.has(caption): meters.append(caption)
	if meters.is_empty(): meters.append("%d/4" % int(track["beats_per_bar"]))
	_set_text(song_track_info, "%d BPM · %s 拍 · %d 个音符\n时长 %s", [roundi(track["bpm"]), " → ".join(meters), track["note_count"], duration])
	if not bool(track.get("playable", false)):
		var code := str(track.get("reason_code", ""))
		var reason := str(ChartLibrary.GuitarPro.REASONS.get(code, track.get("reason", "无法演奏此轨道")))
		_set_text(song_track_info, "%s\n%s", [song_track_info.text, tr(reason)])
	var import_notes: Array[String] = []
	if bool(track.get("fingering_inferred", false)):
		import_notes.append(tr("指法由游戏分配"))
	var backing_only_notes := 0
	for warning: Dictionary in track.get("warnings", []):
		if str(warning.get("code", "")) in ["OUTSIDE_FRETTED_RANGE", "UNASSIGNABLE_FINGERING"]:
			backing_only_notes += int(warning.get("note_count", 0))
	if backing_only_notes > 0:
		import_notes.append(tr("%d 个音无法安排弦品，仅保留伴奏") % backing_only_notes)
	if not import_notes.is_empty():
		_set_text(song_track_info, "%s\n%s", [song_track_info.text, " · ".join(import_notes)])
	song_start.disabled = song_start.disabled or not _backing_can_play()
	_update_backing_status()


func _start_selected_song() -> void:
	_stop_track_preview()
	if probe.state == "error":
		_problem(probe.state_detail)
		return
	if song_bpm.get_line_edit().has_focus(): song_bpm.apply()
	detail_practice.apply_pending_edit()
	if not _backing_can_play(): return
	var track := _selected_song_track()
	if not bool(track.get("playable", false)): return
	if _needs_chart_load(track) and _chart_key(track) != _chart_failed_key:
		_chart_load_pending_start = _begin_chart_load(track)
		if _chart_load_pending_start:
			song_start.disabled = true
			return
	if not track.has("notes") or (track.get("notes", []) as Array).is_empty():
		_problem("谱面数据未加载，请返回曲库重新选择这首曲目。")
		return
	active_song = selected_song.duplicate(true)
	# The song snapshot already owns a copy of this track's notes and notation.
	# Keep standalone/overridden track metadata independent of the catalog too.
	var index := _track_index(selected_song, str(track.get("id", "")))
	if index >= 0 and is_same(track, selected_song.tracks[index]):
		active_track = active_song.tracks[index].duplicate()
	else:
		active_track = track.duplicate(true)
	# The worker validated this exact source array, before the active session
	# took its own snapshot. Feel takes the plan once and owns its mutable notes.
	_active_note_plan = _preview_note_plan if is_same(track["notes"], _preview_note_source) else {}
	# Staff preparation is display-only and travels with this selected track.
	var staff_plan := _preview_staff_plan if is_same(track, _preview_staff_source) else {}
	game_highway.set_score_track(active_track, staff_plan)
	_show_page("game")


func _track_index(song: Dictionary, track_id: String) -> int:
	for index in range((song.get("tracks", []) as Array).size()):
		if str(song.tracks[index].get("id", "")) == track_id: return index
	return -1


func _release_song_payloads(song: Dictionary) -> void:
	for track: Dictionary in song.get("tracks", []):
		track.erase("notes")
		track.erase("score_bars")
		track.erase("score_marks")


func _needs_chart_load(track: Dictionary) -> bool:
	return not track.is_empty() and selected_song.get("format", "") == "guitar_pro" and (
		not track.has("notes") or (not track.has("score_bars") and not str(track.get("score_file", "")).is_empty()))


func _chart_key(track: Dictionary) -> Array:
	return [selected_song.get("path", ""), selected_song.get("cache_directory", ""),
		track.get("id", ""), track.get("chart_file", ""), track.get("score_file", "")]


static func _load_chart_payload(song: Dictionary, track: Dictionary, prepare_staff := false, staff_only := false) -> Dictionary:
	var loaded := track if staff_only else ChartLibrary.load_track_score(song, ChartLibrary.load_track_chart(song, track))
	return {"track": loaded, "staff_only": staff_only,
		"note_plan": {} if staff_only else Feel.prepare_song_notes(loaded),
		"staff_plan": PerformanceStaff.prepare_track(loaded) if prepare_staff and not loaded.get("notes", []).is_empty() else {}}


func _begin_chart_load(track: Dictionary, staff_only := false) -> bool:
	if _chart_load_thread != null: return true
	_chart_load_key = _chart_key(track)
	var prepare_staff := _song_notation_mode(selected_song) != "tab"
	_chart_load_thread = Thread.new()
	if _chart_load_thread.start(_load_chart_payload.bind(selected_song.duplicate(), track.duplicate(), prepare_staff, staff_only)) == OK:
		return true
	_chart_load_thread = null
	if staff_only: return false
	_chart_failed_key = _chart_load_key
	_problem("无法启动谱面加载。")
	return false


func _poll_chart_load() -> void:
	if _chart_load_thread == null or _chart_load_thread.is_alive(): return
	# Leave the button response and any newly opened pause card free of paper layout.
	if current_page == "song_detail":
		if interaction_state == InteractionState.PAUSED: return
	elif "song_detail" in [_settings_return_page, _lab_return_page, _lab_settings_return_page]:
		return
	var payload: Dictionary = _chart_load_thread.wait_to_finish()
	_chart_load_thread = null
	if current_page != "song_detail": return
	var loaded: Dictionary = payload.track
	var track := _selected_song_track()
	if _chart_load_key != _chart_key(track):
		_refresh_score_preview()
		return
	if payload.staff_only:
		if is_same(track.get("notes"), payload.track.get("notes")) and is_same(track.get("score_bars"), payload.track.get("score_bars")):
			_preview_staff_source = track
			_preview_staff_plan = payload.staff_plan
		else:
			_refresh_score_preview()
		return
	var start := _chart_load_pending_start
	_chart_load_pending_start = false
	if _needs_chart_load(loaded): _chart_failed_key = _chart_load_key
	var index := _track_index(selected_song, str(loaded.get("id", "")))
	if index >= 0:
		_release_song_payloads(selected_song)
		selected_song["tracks"][index] = loaded
		if song_track.selected >= 0: song_track.set_item_metadata(song_track.selected, loaded)
		_preview_note_source = loaded.get("notes", [])
		_preview_note_plan = payload.note_plan
		if not payload.staff_plan.is_empty():
			_preview_staff_source = loaded
			_preview_staff_plan = payload.staff_plan
	_update_song_info()
	if start:
		_start_selected_song()
		if current_page != "song_detail": return
	_refresh_score_preview()


func _build_monitor_bar(layout: Control) -> void:
	_monitor_footer = Control.new()
	_monitor_footer.mouse_filter = Control.MOUSE_FILTER_IGNORE
	layout.add_child(_monitor_footer)
	_monitor_footer.hide()
	# Reserve space in the normal layout. Draw the matching controls above the
	# pause/completion overlay so that the original footer stays clickable.
	_game_monitor_layer = VBoxContainer.new()
	_game_monitor_layer.name = "GameMonitorLayer"
	_game_monitor_layer.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_game_monitor_layer)
	_game_monitor_layer.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_WIDE)
	_game_monitor_layer.offset_left = 36.0
	_game_monitor_layer.offset_right = -36.0
	_game_monitor_layer.offset_top = -36.0
	_game_monitor_layer.offset_bottom = -36.0
	_game_monitor_layer.grow_vertical = Control.GROW_DIRECTION_BEGIN
	_game_monitor_layer.hide()
	monitor_bar = _row(_game_monitor_layer)
	monitor_bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	monitor_bar.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	monitor_bar.size_flags_vertical = Control.SIZE_EXPAND_FILL
	monitor_bar.alignment = BoxContainer.ALIGNMENT_END
	monitor_bar.hide()
	monitor_status_label = _wrap("")
	# The Audio Lab shares a compact header; status text must not grow it vertically.
	monitor_status_label.autowrap_mode = TextServer.AUTOWRAP_OFF
	monitor_status_label.clip_text = true
	monitor_status_label.max_lines_visible = 1
	monitor_status_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	monitor_status_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	monitor_status_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	monitor_bar.add_child(monitor_status_label)
	monitor_switch = CheckBox.new()
	monitor_switch.theme_type_variation = &"MonitorCheckBox"
	monitor_switch.focus_entered.connect(func() -> void: monitor_switch.theme_type_variation = &"FocusedMonitorCheckBox")
	monitor_switch.focus_exited.connect(func() -> void: monitor_switch.theme_type_variation = &"MonitorCheckBox")
	_set_text(monitor_switch, "吉他监听")
	monitor_switch.button_pressed = bool(_interface_settings.get_value("audio", "guitar_monitor", true))
	monitor_switch.toggled.connect(_on_monitor_toggled)
	monitor_bar.add_child(monitor_switch)
	monitor_switch.minimum_size_changed.connect(_fit_monitor_footer)
	monitor_switch.theme_changed.connect(_fit_monitor_footer.call_deferred)
	_fit_monitor_footer()
	monitor_switch.hide()
	monitor_status_label.hide()


func _fit_monitor_footer() -> void:
	var button_height := monitor_switch.get_combined_minimum_size().y
	monitor_bar.custom_minimum_size.y = button_height
	# Keep the footer aligned independently of the checkbox's paint states.
	var reference_height := 32.0 if ui_style == "staff" else 44.0
	var footer_height := maxf(reference_height, button_height)
	_monitor_footer.custom_minimum_size.y = footer_height
	_game_monitor_layer.custom_minimum_size.y = footer_height
	_update_pause_monitor_clearance()


func _update_pause_monitor_clearance() -> void:
	if not is_instance_valid(pause_overlay): return
	var footer_clearance := _monitor_footer.custom_minimum_size.y + 46.0 if current_page == "game" and is_instance_valid(_monitor_footer) else 0.0
	pause_overlay.set_footer_clearance(footer_clearance)


func _place_monitor_bar(in_lab: bool) -> void:
	var parent: Control = _lab_monitor_slot if in_lab else _game_monitor_layer
	if monitor_bar.get_parent() != parent:
		monitor_bar.reparent(parent, false)


func _sync_monitor_access() -> void:
	if not is_instance_valid(probe) or not is_instance_valid(monitor_bar): return
	var in_game := current_page == "game"
	var in_lab := current_page == "latency"
	var allowed := in_game or (in_lab and interaction_state == InteractionState.TESTING)
	if is_instance_valid(_monitor_footer):
		_monitor_footer.visible = in_game
		_game_monitor_layer.visible = in_game
	monitor_bar.visible = in_game or in_lab
	var visibility_changed := monitor_switch.visible != allowed
	monitor_switch.visible = allowed
	probe.set_monitoring_enabled(allowed and monitor_switch.button_pressed)
	_sync_denoise_capture_access()
	if visibility_changed: _refresh_monitor_status()


func _sync_denoise_capture_access() -> void:
	if is_instance_valid(effects_editor):
		effects_editor.set_denoise_capture_available(interaction_state == InteractionState.TESTING \
				and current_page == "latency" and monitor_switch.button_pressed \
				and probe.state == "running" and not probe.simulation \
				and bool(probe.monitor_statistics().get("active", false)) and probe.effects_status.is_empty())


func _on_monitor_toggled(enabled: bool) -> void:
	monitor_switch.set_pressed_no_signal(enabled)
	_interface_settings.set_value("audio", "guitar_monitor", enabled)
	_save_audio_preferences()
	_sync_monitor_access()
	_refresh_monitor_status()


func _stored_monitor_volume() -> float:
	return _stored_audio_level("guitar_monitor_volume")


func _bind_monitor_volume(row: HBoxContainer, caption := "监听音量") -> void:
	_monitor_volume_rows.append(row)
	_bind_volume_row(row, caption, _stored_monitor_volume(), _on_monitor_volume_changed)


func _bind_sound_volume(rows: Array[HBoxContainer], caption: String, key: String, sound: Node) -> void:
	if not is_instance_valid(sound):
		for row in rows: row.hide()
		return
	_bind_audio_level(rows, caption, key, func(level: float) -> void: sound.volume = level)


func _stored_audio_level(key: String) -> float:
	var level := float(_interface_settings.get_value("audio", key, DEFAULT_SETTINGS_VOLUME))
	return clampf(level, 0.0, 1.0) if is_finite(level) else DEFAULT_SETTINGS_VOLUME


func _bind_audio_level(rows: Array[HBoxContainer], caption: String, key: String, apply: Callable) -> void:
	var level := _stored_audio_level(key)
	apply.call(level)
	var change_volume := func(percent: float, save := true) -> void:
		var updated_level := percent / 100.0
		apply.call(updated_level)
		_interface_settings.set_value("audio", key, updated_level)
		for row in rows: _set_volume_row_value(row, percent)
		if save: _save_audio_preferences()
	_audio_level_handlers.append(change_volume)
	for row in rows: _bind_volume_row(row, caption, level, change_volume)


func _apply_master_volume(level: float) -> void:
	if level > 0.0: AudioServer.set_bus_volume_db(0, linear_to_db(level))
	AudioServer.set_bus_mute(0, level == 0.0)
	if is_instance_valid(probe): probe.set_monitor_master_volume(level)


func _bind_metronome_meter_settings() -> void:
	_apply_metronome_preferences()
	metronome_meter_settings.meter_changed.connect(_on_metronome_meter_changed)
	metronome_meter_settings.bpm_changed.connect(_on_metronome_preview_bpm_changed)
	metronome_meter_settings.pattern_changed.connect(_on_metronome_pattern_changed)
	metronome_meter_settings.preview_toggled.connect(_on_metronome_preview_toggled)


func _apply_metronome_preferences() -> void:
	metronome.enabled = bool(_interface_settings.get_value("audio", "metronome_enabled", true))
	metronome_switch.set_pressed_no_signal(metronome.enabled)
	metronome_meter_settings.set_meter(
		int(_interface_settings.get_value("audio", "metronome_numerator", 4)),
		int(_interface_settings.get_value("audio", "metronome_denominator", 4)))
	var meter: Vector2i = metronome_meter_settings.get_meter()
	metronome.set_default_meter(meter.x, meter.y)
	metronome_meter_settings.set_bpm(float(_interface_settings.get_value("audio", "metronome_preview_bpm", 60.0)))
	var accents: Variant = _interface_settings.get_value("audio", "metronome_accents", [])
	metronome_meter_settings.set_pattern(accents if accents is Array else [],
		str(_interface_settings.get_value("audio", "metronome_subdivision", "beat")))
	metronome.set_preview_pattern(metronome_meter_settings.get_accents(), metronome_meter_settings.get_subdivision())


func _on_metronome_meter_changed(numerator: int, denominator: int) -> void:
	var playing: bool = metronome.is_preview_playing()
	metronome.stop_preview()
	metronome.set_default_meter(numerator, denominator)
	metronome.set_preview_pattern(metronome_meter_settings.get_accents(), metronome_meter_settings.get_subdivision())
	if playing:
		metronome_meter_settings.set_preview_playing(metronome.start_preview(metronome_meter_settings.get_bpm()))
	_save_metronome_preferences()


func _on_metronome_preview_bpm_changed(value: float) -> void:
	_save_metronome_preferences()
	if metronome.is_preview_playing(): metronome.start_preview(value)


func _on_metronome_pattern_changed(accents: Array, subdivision: String) -> void:
	metronome.set_preview_pattern(accents, subdivision)
	_save_metronome_preferences()


func _save_metronome_preferences() -> void:
	var meter: Vector2i = metronome_meter_settings.get_meter()
	_interface_settings.set_value("audio", "metronome_numerator", meter.x)
	_interface_settings.set_value("audio", "metronome_denominator", meter.y)
	_interface_settings.set_value("audio", "metronome_preview_bpm", metronome_meter_settings.get_bpm())
	_interface_settings.set_value("audio", "metronome_accents", metronome_meter_settings.get_accents())
	_interface_settings.set_value("audio", "metronome_subdivision", metronome_meter_settings.get_subdivision())
	_save_audio_preferences()


func _on_metronome_beat(index: int, _audible: bool) -> void:
	game_beat_lights.set_beat(index, 1.0, metronome.beat_count)
	if is_instance_valid(metronome_meter_settings) and metronome.is_preview_playing():
		metronome_meter_settings.set_active_beat(index)


func _on_metronome_preview_toggled(playing: bool, tempo: float) -> void:
	if not playing or current_page != "settings" or interaction_state != InteractionState.MENU \
			or (is_instance_valid(settings_view) and settings_view.current_section() != "gameplay"):
		_stop_metronome_preview()
		return
	_stop_track_preview()
	metronome_meter_settings.set_preview_playing(metronome.start_preview(tempo))


func _stop_metronome_preview() -> void:
	if is_instance_valid(metronome): metronome.stop_preview()
	if is_instance_valid(metronome_meter_settings):
		metronome_meter_settings.set_preview_playing(false)
		metronome_meter_settings.set_active_beat(-1)


func _bind_volume_row(row: HBoxContainer, caption: String, volume: float, changed: Callable) -> void:
	_set_text(row.get_node("Caption"), caption)
	var slider: HSlider = row.get_node("Level")
	_set_text(slider, caption, null, "tooltip_text")
	_set_volume_row_value(row, 100.0 * volume)
	slider.value_changed.connect(changed)


func _set_volume_row_value(row: HBoxContainer, percent: float) -> void:
	var slider: HSlider = row.get_node("Level")
	slider.set_value_no_signal(percent)
	row.get_node("Value").text = "%d%%" % roundi(slider.value)


func _on_monitor_volume_changed(percent: float, save := true) -> void:
	var volume := percent / 100.0
	probe.set_monitor_volume(volume)
	_interface_settings.set_value("audio", "guitar_monitor_volume", volume)
	for row in _monitor_volume_rows: _set_volume_row_value(row, percent)
	if save: _save_audio_preferences()


func _reset_settings_volume() -> void:
	_apply_default_audio_levels()
	_save_audio_preferences()


func _apply_default_audio_levels() -> void:
	var percent := DEFAULT_SETTINGS_VOLUME * 100.0
	for change_volume in _audio_level_handlers: change_volume.call(percent, false)
	_on_monitor_volume_changed(percent, false)


func _restore_default_settings() -> void:
	var defaults := ConfigFile.new()
	defaults.parse(_interface_settings.encode_to_text())
	for section in defaults.get_sections():
		if section in ["interface", "audio", "gameplay", "diagnostics"] or section.begins_with("ui_colors_"):
			defaults.erase_section(section)
	if _interface_settings.has_section_key("interface", "onboarding_seen"):
		defaults.set_value("interface", "onboarding_seen", _interface_settings.get_value("interface", "onboarding_seen"))
	if defaults.save(settings_store_path) != OK:
		_set_text(notice, "无法保存默认设置。")
		notice.show()
		return
	_interface_settings = defaults
	output_settings.settings_config = defaults
	_stop_metronome_preview()
	output_settings.reload_preference()
	_apply_default_audio_levels()
	_apply_metronome_preferences()
	monitor_switch.set_pressed_no_signal(true)
	_sync_monitor_access()
	feel_tolerance.set_value_no_signal(100.0)
	feel.timing_scale = feel_tolerance.value / 100.0
	_update_tolerance_hint()
	diagnostic_record_switch.set_pressed_no_signal(false)
	_stop_diagnostic_recording("disabled")
	_apply_interface_preferences()
	ui_font_field.text = ui_font_family
	ui_text_scale_select.select(0)
	window_mode_select.select(0)
	settings_view.get_node("%BackgroundVideo").select(BACKGROUND_VIDEOS.find(background_video))
	jazz_background.set_background_choice(background_video)
	notation_mode_select.select(NOTATION_MODES.find(notation_mode))
	notation_order_select.select(NOTATION_ORDERS.find(notation_order))
	accept_song_notation_switch.set_pressed_no_signal(accept_song_notation)
	settings_view.get_node("%HideStaffStringColors").set_pressed_no_signal(hide_staff_string_colors)
	game_highway.staff_string_colors_enabled = not hide_staff_string_colors
	_apply_game_notation()
	score_scroll_select.select(SCORE_SCROLL_MODES.find(score_scroll_mode))
	settings_view.get_node("%ScoreScrollPreview").set_selected_mode(score_scroll_mode)
	game_highway.set_scroll_mode(score_scroll_mode)
	_restore_default_input_format()
	_apply_window_mode()
	_apply_ui_theme()
	_refresh_localized_ui()
	_set_text(notice, "已恢复默认设置。")
	notice.show()


func _restore_default_input_format() -> void:
	# Reopening capture would end the current take if Settings was opened from a pause.
	if feel.follow_active and feel.phase != "complete": return
	var before := _current_profile_key()
	var device: OptionButton = input_settings[0]["device"]
	var devices: Array[Dictionary] = []
	for index in device.item_count: devices.append(device.get_item_metadata(index))
	_manual_input_uid = ""
	_reconnect_uid = ""
	buffer_select.select(_default_input_format.x)
	window_select.select(_default_input_format.y)
	var preferred := InputDeviceConfig.preferred_index(devices)
	if device.selected != preferred:
		device.select(preferred)
		_update_channels(0)
	else:
		_update_sample_rates()
	var channel: OptionButton = input_settings[0]["channel"]
	channel.select(0)
	if _current_profile_key() != before: _input_config_changed()


func _save_audio_preferences() -> void:
	if _interface_settings.save(settings_store_path) != OK:
		push_warning("Could not save audio preference.")


func _refresh_monitor_status() -> void:
	_sync_denoise_capture_access()
	_set_text(monitor_status_label, probe.monitor_status)
	monitor_status_label.tooltip_text = probe.monitor_status
	monitor_status_label.visible = monitor_switch.visible and monitor_switch.button_pressed and not probe.monitor_status.is_empty()


func _apply_monitor_effects() -> void:
	if is_instance_valid(probe): probe.set_monitor_effects(effects_chain.processing_state())


func _refresh_effects_status() -> void:
	_sync_denoise_capture_access()
	if is_instance_valid(effects_editor): effects_editor.set_status(probe.effects_status)


func _initialize_effects() -> void:
	if effects_chain == null:
		effects_chain = EffectsChain.new(settings_store_path.get_base_dir().path_join("effects_presets.json"))
		effects_chain.changed.connect(_apply_monitor_effects)
	noise_learning = NoiseFloorLearning.new(effects_chain)
	noise_learning.configuration_changed.connect(_configure_noise_learning)


func _warm_audio_lab_textures() -> void:
	# GDScript can choose these pedal scenes at runtime, outside the lab scene's
	# declared dependencies. Preload only their textures while building the menu.
	var scenes: Array[String] = [AUDIO_LAB_PATH, "res://scenes/noise_gate_face.tscn",
		"res://scenes/pixel_effect_face.tscn", "res://scenes/effect_wide_hardware_face.tscn"]
	var seen := {}
	while not scenes.is_empty():
		var scene: String = scenes.pop_back()
		if seen.has(scene): continue
		seen[scene] = true
		for dependency in ResourceLoader.get_dependencies(scene):
			# Godot returns either a path or a UID::type::fallback_path.
			var path := dependency.get_slice("::", 2) if "::" in dependency else dependency
			if path.ends_with(".tscn"):
				scenes.append(path)
			elif path.ends_with(".png") and not seen.has(path):
				seen[path] = true
				if ResourceLoader.load_threaded_request(path, "Texture2D") == OK:
					_audio_lab_texture_requests.append(path)


func _ensure_audio_lab() -> bool:
	if is_instance_valid(effects_editor): return true
	# Hold the decoded textures until the loaded scene owns its references.
	var textures: Array[Resource] = []
	for path in _audio_lab_texture_requests:
		textures.append(ResourceLoader.load_threaded_get(path))
	_audio_lab_texture_requests.clear()
	var scene := load(AUDIO_LAB_PATH) as PackedScene
	if scene == null:
		_problem(tr("无法打开音频实验室。"))
		return false
	var lab := scene.instantiate()
	pages["latency"].add_child(lab)
	effects_editor = lab.get_node("%EffectsEditor")
	effects_editor.bind_chain(effects_chain)
	effects_editor.bind_noise_learning(noise_learning)
	var effects_library := lab.get_node("%EffectsLibrary")
	effects_library.bind_chain(effects_chain)
	effects_library.pedal_added.connect(effects_editor.select_pedal)
	_lab_monitor_slot = lab.get_node("%MonitorSlot")
	lab_tabs = lab.get_node("%Tools")
	_refresh_tab_titles()
	_set_text(lab.get_node("%InputTitle"), "当前输入")
	_set_text(lab.get_node("%LevelCaption"), "输入端音量")
	var card := {}
	for key in ["device", "note", "frequency", "recognition", "level", "poly", "chord"]:
		var label: Label = lab.get_node("%" + key)
		_set_text(label, label.text)
		card[key] = label
	pitch_cards.append(card)
	lab.get_node("%Input").theme_changed.connect(_fit_lab_reading_rows.call_deferred)
	_fit_lab_reading_rows()
	_apply_ui_colors(lab)
	_apply_font_roles(lab)
	_refresh_button_widths(lab)
	_refresh_effects_status()
	return true


func _fit_lab_reading_rows() -> void:
	if pitch_cards.is_empty(): return
	var card := pitch_cards[0]
	var note: Label = card.note
	var font := note.get_theme_font("font")
	var font_size := note.get_theme_font_size("font_size")
	var note_width := 0.0
	for note_label in ["C#-1", "D♭8", "A#4"]:
		note_width = maxf(note_width, font.get_string_size(note_label, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size).x)
	# Allow the sharp/flat glyph to come from a slightly taller fallback font.
	note.custom_minimum_size = Vector2(ceilf(note_width) + 8, ceilf(font.get_height(font_size)) + 2)
	for key in ["device", "frequency", "chord", "poly", "recognition", "level"]:
		var label: Label = card[key]
		var lines := 1 if key in ["device", "level"] else 2
		var line_height := label.get_theme_font("font").get_height(label.get_theme_font_size("font_size"))
		label.custom_minimum_size.y = ceilf(line_height * lines + label.get_theme_constant("line_spacing") * (lines - 1)) + 2
	var level: Label = card.level
	level.custom_minimum_size.x = ceilf(level.get_theme_font("font").get_string_size(
		"-120.0 dBFS", HORIZONTAL_ALIGNMENT_LEFT, -1, level.get_theme_font_size("font_size")).x)


func _build_game(parent: Node) -> void:
	wait_controls = PracticeControls.instantiate()
	add_child(wait_controls)
	wait_controls.hide()
	previous_note = wait_controls.get_node("Previous")
	skip_note = wait_controls.get_node("Skip")
	for button in [previous_note, skip_note]:
		var caption: String = button.tooltip_text
		_set_text(button, caption, null, "tooltip_text")
		_set_text(button, caption, null, "accessibility_name")
	previous_note.pressed.connect(_on_previous_note_pressed)
	skip_note.pressed.connect(feel.skip_wait_target)
	game_hud = CenterContainer.new()
	parent.add_child(game_hud)
	var stack := _column(game_hud)
	game_progress = GameProgress.instantiate()
	_set_text(game_progress, "曲目进度", null, "tooltip_text")
	var hud := _row(stack)
	game_score_value = _label("0 分", 30, BLUE)
	game_score_value.set_script(StableReadout)
	game_score_value.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	game_beat_lights = BeatLights.new()
	game_combo_value = _label("0 连击", 30, BLUE)
	game_combo_value.set_script(StableReadout)
	for reading in [game_score_value, game_combo_value]:
		reading.custom_minimum_size.x = 270
		reading.mouse_filter = Control.MOUSE_FILTER_PASS
	hud.add_child(game_score_value)
	hud.add_child(game_beat_lights)
	hud.add_child(game_combo_value)
	stack.add_child(game_progress)
	game_highway = Highway.new()
	game_highway.controller = feel
	game_highway.progress_anchor = game_progress
	game_highway.custom_minimum_size.y = 340
	game_highway.size_flags_vertical = Control.SIZE_EXPAND_FILL
	parent.add_child(game_highway)
	game_highway.set_notation_display(notation_mode, notation_order)
	game_highway.staff_string_colors_enabled = not hide_staff_string_colors
	game_highway.set_scroll_mode(score_scroll_mode)
	calibration_readout_slot = Control.new()
	calibration_readout_slot.mouse_filter = Control.MOUSE_FILTER_IGNORE
	parent.add_child(calibration_readout_slot)
	calibration_info = _column(calibration_readout_slot)
	calibration_info.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	calibration_info.minimum_size_changed.connect(func() -> void:
		calibration_readout_slot.custom_minimum_size.y = calibration_info.get_combined_minimum_size().y)
	calibration_detail = _label("", 17, MUTED)
	calibration_detail.set_script(StableReadout)
	calibration_detail.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	calibration_info.add_child(calibration_detail)
	calibration_record_status = _label("", 14, MUTED)
	calibration_record_status.set_script(StableReadout)
	calibration_record_status.reserved_lines = 2
	calibration_record_status.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	calibration_info.add_child(calibration_record_status)
	calibration_readout_slot.hide()


func _build_settings(parent: Node) -> void:
	settings_view = SettingsPage.instantiate()
	# Configure the authored child before its _ready() reads output preferences.
	output_settings = settings_view.get_node("%OutputSettings")
	output_settings.settings_store_path = settings_store_path
	output_settings.settings_config = _interface_settings
	parent.add_child(settings_view)
	about_view = settings_view.get_node("%AboutPage")
	about_view.layout_updated.connect(_queue_typography)
	settings_view.section_changed.connect(_on_settings_section_changed)
	settings_view.get_node("%StartOnboarding").pressed.connect(_start_onboarding)
	settings_view.get_node("%RestoreDefaultSettings").pressed.connect(_restore_default_settings)
	notation_mode_select = settings_view.get_node("%NotationMode")
	notation_order_select = settings_view.get_node("%NotationOrder")
	accept_song_notation_switch = settings_view.get_node("%AcceptSongNotation")
	_set_text(accept_song_notation_switch, "曲谱未指定谱式时，使用这里选择的显示方式。", null, "tooltip_text")
	accept_song_notation_switch.set_pressed_no_signal(accept_song_notation)
	accept_song_notation_switch.toggled.connect(_set_accept_song_notation)
	var hide_staff_colors: CheckBox = settings_view.get_node("%HideStaffStringColors")
	hide_staff_colors.set_pressed_no_signal(hide_staff_string_colors)
	hide_staff_colors.toggled.connect(_set_hide_staff_string_colors)
	notation_mode_select.select(NOTATION_MODES.find(notation_mode))
	notation_order_select.select(NOTATION_ORDERS.find(notation_order))
	_update_notation_order_access()
	notation_mode_select.item_selected.connect(func(index: int) -> void:
		set_notation_display(NOTATION_MODES[index], notation_order))
	notation_order_select.item_selected.connect(func(index: int) -> void:
		set_notation_display(notation_mode, NOTATION_ORDERS[index]))
	score_scroll_select = settings_view.get_node("%ScoreScrollMode")
	score_scroll_select.select(SCORE_SCROLL_MODES.find(score_scroll_mode))
	settings_view.get_node("%ScoreScrollPreview").set_selected_mode(score_scroll_mode)
	score_scroll_select.item_selected.connect(func(index: int) -> void:
		set_score_scroll_mode(SCORE_SCROLL_MODES[index]))

	language_select = settings_view.get_node("%Language")
	language_select.select(1 if current_language == "en" else 0)
	language_select.item_selected.connect(func(index: int) -> void: set_language("en" if index == 1 else "zh_CN"))
	ui_style_select = settings_view.get_node("%UiStyle")
	ui_style_select.select(UIThemeLibrary.STYLES.find(ui_style))
	ui_style_select.item_selected.connect(func(index: int) -> void: set_ui_style(UIThemeLibrary.STYLES[index]))
	var background_select: OptionButton = settings_view.get_node("%BackgroundVideo")
	background_select.select(BACKGROUND_VIDEOS.find(background_video))
	background_select.item_selected.connect(_on_background_video_selected)
	ui_text_scale_select = settings_view.get_node("%TextScale")
	ui_text_scale_select.select(UITypography.USER_SCALES.find(ui_text_scale) if ui_text_scale in UITypography.USER_SCALES else 0)
	ui_text_scale_select.item_selected.connect(func(index: int) -> void: set_ui_text_scale(float(UITypography.USER_SCALES[index])))
	settings_view.get_node("%OpenSongFolder").pressed.connect(func() -> void: _open_song_folder(library_folder))
	settings_view.get_node("%RefreshSongLibrary").pressed.connect(_force_refresh_song_library)
	window_mode_select = settings_view.get_node("%DisplayMode")
	window_mode_select.select(1 if window_mode == "fullscreen" else 0)
	window_mode_select.item_selected.connect(func(index: int) -> void: set_window_mode("fullscreen" if index == 1 else "windowed"))
	ui_font_field = settings_view.get_node("%FontFamily")
	ui_font_field.text = ui_font_family
	settings_view.get_node("%ApplyFont").pressed.connect(func() -> void: set_ui_font_family(ui_font_field.text))
	for setting in [["InkColor", "ink"], ["AccentColor", "accent"], ["PanelColor", "panel"]]:
		var color_button: ColorPickerButton = settings_view.get_node("%" + setting[0])
		color_button.color = _ui_colors()[setting[1]]
		ui_color_buttons[setting[1]] = color_button
		var role: String = setting[1]
		color_button.color_changed.connect(func(value: Color) -> void: set_ui_color(role, value))
	settings_view.get_node("%ResetColors").pressed.connect(reset_ui_colors)

	settings_calibration_status = settings_view.get_node("%CalibrationStatus")
	settings_clear_calibration = settings_view.get_node("%ClearCalibration")
	settings_clear_calibration.pressed.connect(_clear_calibration)
	settings_manual_offset = settings_view.get_node("%ManualOffset")
	settings_apply_manual = settings_view.get_node("%ApplyManual")
	settings_apply_manual.pressed.connect(_apply_manual_calibration)
	_bind_audio_level([settings_view.get_node("%MasterVolume")], "总音量", "master_volume", _apply_master_volume)
	_bind_audio_level([settings_view.get_node("%BackingVolume")], "伴奏", "backing_volume", backing_player.set_global_volume)
	_bind_monitor_volume(settings_view.get_node("%MonitorVolume"), "吉他监听")
	_bind_sound_volume([settings_view.get_node("%MetronomeVolume"), settings_view.get_node("%GameMetronomeVolume")],
		"节拍器音量", "metronome_volume", metronome)
	_bind_sound_volume([settings_view.get_node("%MenuVolume")], "菜单提示音量", "menu_cue_volume", menu_string_sound)
	settings_view.get_node("%ResetVolume").pressed.connect(_reset_settings_volume)
	output_settings.problem.connect(_problem)
	UISelection.bind_pointer(output_settings.refresh_button)
	output_settings.refresh_button.resized.connect(func() -> void: _style_action_button(output_settings.refresh_button))

	metronome_switch = settings_view.get_node("%MetronomeSwitch")
	_set_text(metronome_switch, "四拍预备使用设定的节拍器音量。关闭此开关后，演奏中只显示节拍灯。", null, "tooltip_text")
	metronome_switch.toggled.connect(func(enabled: bool) -> void:
		metronome.enabled = enabled
		_interface_settings.set_value("audio", "metronome_enabled", enabled)
		_save_audio_preferences())
	metronome_meter_settings = settings_view.get_node("%MetronomeSettings")
	_bind_metronome_meter_settings()
	feel_tolerance = settings_view.get_node("%Tolerance")
	feel_tolerance_preset = settings_view.get_node("%TolerancePreset")
	for caption: String in ["严格", "标准", "宽松", "自定义"]:
		feel_tolerance_preset.add_item("")
		_set_item_text(feel_tolerance_preset, feel_tolerance_preset.item_count - 1, caption)
	feel_tolerance_preset.item_selected.connect(func(index: int) -> void:
		if index < TIMING_TOLERANCE_PRESETS.size():
			feel_tolerance.value = TIMING_TOLERANCE_PRESETS[index]
		else:
			feel_tolerance.get_line_edit().grab_focus())
	feel_tolerance.set_value_no_signal(float(_interface_settings.get_value("gameplay", "timing_tolerance_percent", 100.0)))
	feel.timing_scale = feel_tolerance.value / 100.0
	feel_tolerance.value_changed.connect(func(value: float) -> void:
		feel.timing_scale = value / 100.0
		_interface_settings.set_value("gameplay", "timing_tolerance_percent", value)
		_save_audio_preferences()
		_update_tolerance_hint())
	_update_tolerance_hint()

	var device: OptionButton = settings_view.get_node("%InputDevice")
	var channel: OptionButton = settings_view.get_node("%InputChannel")
	channel.item_selected.connect(func(_channel: int) -> void: _input_config_changed())
	device.item_selected.connect(func(_item: int) -> void:
		_manual_input_uid = str(device.get_item_metadata(device.selected).get("uid", ""))
		_reconnect_uid = ""
		_update_channels(0)
		_input_config_changed())
	input_settings.append({"device": device, "channel": channel,
		"meter": settings_view.get_node("%InputMeter"), "level": settings_view.get_node("%InputLevel")})
	rate_select = settings_view.get_node("%Rate")
	buffer_select = settings_view.get_node("%Buffer")
	buffer_select.item_selected.connect(func(_index: int) -> void: _input_config_changed())
	rate_select.item_selected.connect(func(_index: int) -> void:
		_refresh_buffer_labels()
		_input_config_changed())
	_refresh_buffer_labels()
	window_select = settings_view.get_node("%WindowSize")
	_default_input_format = Vector2i(buffer_select.selected, window_select.selected)
	window_select.item_selected.connect(func(_index: int) -> void: _input_config_changed())
	settings_capture = settings_view.get_node("%Capture")
	settings_capture.pressed.connect(func() -> void:
		if probe.state == "running":
			note_control_enabled = false
			probe.stop_capture()
		else:
			note_control_enabled = true
			_begin_capture())
	settings_view.get_node("%RefreshInputs").pressed.connect(_refresh_inputs)

	diagnostic_record_switch = settings_view.get_node("%RecordSwitch")
	_set_text(diagnostic_record_switch, "每次开始按时间与曲名保存原始输入、曲谱、识别和判定。暂停后分段续录，结束后自动分析。", null, "tooltip_text")
	diagnostic_record_switch.set_pressed_no_signal(bool(_interface_settings.get_value("diagnostics", "record_sessions", false)))
	diagnostic_record_switch.toggled.connect(func(enabled: bool) -> void:
		_interface_settings.set_value("diagnostics", "record_sessions", enabled)
		_interface_settings.save(settings_store_path)
		if not enabled: _stop_diagnostic_recording("disabled"))
	diagnostic_settings_status = settings_view.get_node("%RecordStatus")
	settings_view.get_node("%OpenRecordings").pressed.connect(_open_recordings_folder)
	_style_settings_controls(settings_view)


func set_notation_display(mode: String, order: String) -> void:
	notation_mode = mode if mode in NOTATION_MODES else "tab"
	notation_order = order if order in NOTATION_ORDERS else "staff_top"
	notation_mode_select.select(NOTATION_MODES.find(notation_mode))
	notation_order_select.select(NOTATION_ORDERS.find(notation_order))
	_interface_settings.set_value("interface", "notation_mode", notation_mode)
	_interface_settings.set_value("interface", "notation_order", notation_order)
	if _interface_settings.save(settings_store_path) != OK:
		push_warning("Could not save notation display preferences.")
	# Display preferences never restart or rejudge the paused performance.
	_apply_game_notation()


func set_score_scroll_mode(mode: String) -> void:
	if mode not in SCORE_SCROLL_MODES or score_scroll_mode == mode: return
	score_scroll_mode = mode
	score_scroll_select.select(SCORE_SCROLL_MODES.find(mode))
	settings_view.get_node("%ScoreScrollPreview").set_selected_mode(mode)
	game_highway.set_scroll_mode(mode)
	_interface_settings.set_value("interface", "score_scroll_mode", mode)
	if _interface_settings.save(settings_store_path) != OK:
		push_warning("Could not save the score scrolling preference.")


func _set_accept_song_notation(enabled: bool) -> void:
	accept_song_notation = enabled
	_interface_settings.set_value("interface", "accept_song_notation", enabled)
	if _interface_settings.save(settings_store_path) != OK:
		push_warning("Could not save song notation preference.")
	_apply_game_notation()


func _set_hide_staff_string_colors(hidden: bool) -> void:
	hide_staff_string_colors = hidden
	game_highway.staff_string_colors_enabled = not hidden
	_interface_settings.set_value("interface", "hide_staff_string_colors", hidden)
	if _interface_settings.save(settings_store_path) != OK:
		push_warning("Could not save the staff string color preference.")


func _update_notation_order_access() -> void:
	notation_order_select.disabled = notation_mode != "both" and _game_notation_mode() != "both"


func _game_notation_mode() -> String:
	if current_page == "game" or _settings_return_page == "game" or _lab_return_page == "game" or _lab_settings_return_page == "game":
		return _song_notation_mode(active_song)
	return notation_mode


func _song_notation_mode(song: Dictionary) -> String:
	if accept_song_notation:
		var song_mode := str(song.get("metadata", {}).get("default_notation", ""))
		if song_mode in NOTATION_MODES: return song_mode
	return notation_mode


func _apply_game_notation() -> void:
	var mode := _game_notation_mode()
	if mode != game_highway.notation_mode or notation_order != game_highway.notation_order:
		game_highway.set_notation_display(mode, notation_order)
	_update_notation_order_access()


func _refresh_game_score_track() -> void:
	var track := Feel.calibration_chart(_selected_bpm) if current_page == "calibration" else active_track
	# A lazy/unloaded track cannot provide notation yet. Do not let the
	# notation fallback abort page entry and leave the previous result visible.
	if current_page != "calibration" and (track.is_empty() or not track.has("notes")):
		return
	game_highway.set_score_track(track)


func _on_settings_section_changed(section: String) -> void:
	if section != "gameplay": _stop_metronome_preview()
	if current_page == "settings":
		var tabs: TabBar = settings_view.get_node("%Pages").get_tab_bar()
		var keep_tab_focus := tabs.has_focus()
		if navigation != null: navigation.force_release()
		_configure_navigation()
		if keep_tab_focus: tabs.grab_focus()


func _style_settings_controls(node: Node) -> void:
	if node is PanelContainer and node.has_meta("ui_panel"):
		node.set_meta("settings_panel", true)
		node.add_theme_stylebox_override("panel", UIThemeLibrary.settings_panel_style(ui_style, ui_color_overrides))
	elif node is OptionButton:
		node.theme_type_variation = "SettingsOption"
	elif node is CheckBox:
		node.theme_type_variation = "SettingsCheckBox"
	elif node is Button and not node.has_meta("navigation_action"):
		node.theme_type_variation = "OnboardingPrimary" if node.has_meta("onboarding_primary") else "SettingsButton"
	elif node is LineEdit:
		node.theme_type_variation = "SettingsLineEdit"
	for child in node.get_children(): _style_settings_controls(child)


func _set_settings_header_style(_active: bool) -> void:
	for button in [back_button, home_button]:
		if not is_instance_valid(button): continue
		button.theme_type_variation = "NavigationButton"
		_set_string_badge(button, int(button.get_meta("string_shortcut", 0)))
		_style_action_button(button)
		_fit_button_width(button)


func _start_onboarding_if_needed(fresh_settings: bool) -> void:
	if bool(_interface_settings.get_value("interface", "onboarding_seen", not fresh_settings)): return
	_interface_settings.set_value("interface", "onboarding_seen", false)
	if _interface_settings.save(settings_store_path) != OK:
		push_warning("Could not save onboarding progress.")
	_start_onboarding.call_deferred()


func _start_onboarding() -> void:
	if _onboarding_step >= 0 or not _settings_return_page.is_empty(): return
	_onboarding_auto_device = true
	_onboarding_scan_due = 0
	_onboarding_device_name = ""
	_onboarding_profile_prompted = false
	_onboarding_library_explained = false
	_open_onboarding_step(OnboardingStep.DEVICE)
	if _onboarding_input_uid().is_empty() and probe.state in ["starting", "running"]:
		_refresh_inputs()


func _open_onboarding_step(step: int) -> void:
	_onboarding_step = step
	match step:
		OnboardingStep.DEVICE, OnboardingStep.STRING_CONTROLS: _show_page("home", true)
		OnboardingStep.TUNER: _show_page("tuner")
		OnboardingStep.SONG:
			if not _onboarding_profile_prompted and not career.store.has_profile(career.active_id):
				_show_page("home", true)
			else:
				_show_page("songs")
		OnboardingStep.CALIBRATION: _show_page("calibration_setup")
		OnboardingStep.LAB: _show_page("latency")
		OnboardingStep.SETTINGS:
			_show_page("settings")
			settings_view.select_section("general")


func _onboarding_visible() -> bool:
	return is_instance_valid(_onboarding_guide) and _onboarding_guide.is_visible_in_tree()


func _onboarding_device_page() -> bool:
	return _onboarding_step == OnboardingStep.DEVICE and current_page in ["home", "settings"] and _settings_return_page.is_empty()


func _onboarding_profile_page() -> bool:
	return _onboarding_step == OnboardingStep.SONG and current_page == "home"


func _onboarding_input_uid() -> String:
	var device: OptionButton = input_settings[0]["device"]
	if device.selected < 0: return ""
	var selected: Dictionary = device.get_item_metadata(device.selected)
	var uid := str(selected.get("uid", ""))
	return uid if uid == _manual_input_uid or InputDeviceConfig.is_instrument_candidate(selected) else ""


func _poll_onboarding_input() -> void:
	if not _onboarding_device_page() or not _onboarding_auto_device: return
	if probe.state != "idle" and not probe.can_retry_capture(): return
	var now := Time.get_ticks_msec()
	if now < _onboarding_scan_due: return
	_onboarding_scan_due = now + 1500
	probe.refresh_devices()


func _check_onboarding_input(lane: Dictionary) -> void:
	if not _onboarding_device_page() or not _onboarding_auto_device or not _onboarding_visible(): return
	if probe.state != "running" or probe.simulation or int(lane.get("received_frames", 0)) <= 0: return
	var uid := _onboarding_input_uid()
	if uid.is_empty() or uid != str(lane.get("uid", "")): return
	var device: OptionButton = input_settings[0]["device"]
	_onboarding_device_name = device.get_item_text(device.selected)
	_onboarding_auto_device = false
	_advance_onboarding_from_device.call_deferred()


func _advance_onboarding_from_device() -> void:
	if _onboarding_device_page(): _move_onboarding(1)


func _onboarding_practice_path() -> String:
	if current_page != "songs": return ""
	var path := library_folder.path_join(ONBOARDING_SONG)
	return path if FileAccess.file_exists(path) and bool(_library_cache.get(path, {}).get("ok", true)) else ""


func _browse_onboarding_library(action: Button = null) -> void:
	if _onboarding_step != OnboardingStep.SONG or current_page != "songs": return
	_onboarding_library_explained = true
	_sync_onboarding_guide()
	_update_note_button_labels()
	_configure_navigation()
	if action != null: _activate_guitar_menu_button(action)
	else: _focus_visible_button(library_primary)


func _move_onboarding(direction: int) -> void:
	if not _onboarding_visible() or _onboarding_step + direction < 0: return
	if direction > 0 and _onboarding_step == OnboardingStep.SONG:
		if _onboarding_profile_page():
			if _onboarding_profile_prompted: _show_page("songs")
			else: _open_player_career()
			return
		var path := _onboarding_practice_path()
		if not path.is_empty():
			navigation.force_release()
			if _library_pending_open != path: _open_library_entry({"kind": "song", "path": path})
			return
	if direction > 0 and _onboarding_step == OnboardingStep.SETTINGS:
		_finish_onboarding()
		return
	if _onboarding_step == OnboardingStep.DEVICE: _onboarding_auto_device = false
	_open_onboarding_step(_onboarding_step + direction)


func _finish_onboarding() -> void:
	if _onboarding_step < 0: return
	_onboarding_step = -1
	_interface_settings.set_value("interface", "onboarding_seen", true)
	if _interface_settings.save(settings_store_path) != OK:
		push_warning("Could not save onboarding progress.")
	_show_page("home")


func _sync_onboarding_guide() -> void:
	if not is_instance_valid(_onboarding_guide): return
	settings_view.get_node("%StartOnboarding").disabled = _onboarding_step >= 0 or not _settings_return_page.is_empty()
	if interaction_state in [InteractionState.PAUSED, InteractionState.EXIT_CONFIRM] or (is_instance_valid(player_panel) and player_panel.visible):
		_onboarding_guide.hide()
		return
	var heading := ""
	var body := ""
	var next_label := ""
	var status := ""
	var target: Control
	var region := Callable()
	var welcome := _onboarding_device_page() and current_page == "home"
	var string_intro := _onboarding_step == OnboardingStep.STRING_CONTROLS and current_page == "home"
	var library_intro := false
	var string_hint := ""
	match _onboarding_step:
		OnboardingStep.DEVICE:
			if _onboarding_device_page():
				heading = tr("接入设备")
				if welcome:
					body = tr("请把声卡接到电脑，并把吉他接到声卡。连接成功后会自动进入下一步。")
					string_hint = tr("一弦最细，六弦最粗。弹第 6 弦空弦，或点击下一步。")
					if _onboarding_auto_device: status = tr("正在等待声卡连接…")
				else:
					body = tr("选择声卡。列表里还没有时，点「刷新设备」。")
					target = input_settings[0]["device"]
		OnboardingStep.STRING_CONTROLS:
			if string_intro:
				heading = tr("用琴弦操作")
				body = tr("吉他接好并启动采集后，带圈数字的按钮都能用琴弦操作。圈里的数字就是弦号，弹对应的空弦就等于点这个按钮。")
				string_hint = tr("试一试：不按琴品，拨最粗的第 6 弦，就能进入调音器。")
				if not _onboarding_device_name.is_empty(): status = tr("声卡已连接：%s") % _onboarding_device_name
		OnboardingStep.TUNER:
			if current_page == "tuner":
				heading = tr("调音器")
				body = tr("弹一弦空弦，观察音高偏高还是偏低。")
				if not _onboarding_device_name.is_empty(): status = tr("声卡已连接：%s") % _onboarding_device_name
		OnboardingStep.SONG:
			if _onboarding_profile_page():
				heading = tr("创建玩家档案")
				body = tr("点首页左上角的加号，建立自己的玩家档案。档案会记录你的练习和成绩。")
				target = player_corner.get_node("AvatarButton")
				if not _onboarding_profile_prompted: next_label = tr("创建档案")
			elif current_page == "songs" and not _onboarding_library_explained:
				library_intro = true
				heading = tr("选择曲谱")
				body = tr("可以点选一首曲谱，或用一弦选下一首、二弦选上一首、三弦确认。")
			elif current_page == "song_detail":
				heading = tr("准备跟弹")
				target = song_start
				body = "\n".join([
					tr("普通演奏：跟着节拍走。"),
					tr("等待模式：弹对才继续。"),
					tr("小节循环：反复练习指定小节。"),
					tr("点「开始跟弹」或弹三弦试弹。")])
		OnboardingStep.CALIBRATION:
			if current_page == "calibration_setup":
				heading = tr("延迟校准")
				body = tr("点开始校准或弹三弦。跟着节拍弹一弦空弦，结束后可应用建议补偿值。")
				target = calibration_start
		OnboardingStep.LAB:
			if current_page == "latency":
				heading = tr("音频实验室")
				body = tr("查看音高、和弦和识别耗时。打开吉他监听，拖入效果器，就能试听音色。")
				target = monitor_switch
		OnboardingStep.SETTINGS:
			if current_page == "settings" and _settings_return_page.is_empty():
				heading = tr("设置")
				var tabs := settings_view.get_node("%Pages").get_tab_bar() as TabBar
				target = tabs
				region = func() -> Rect2: return tabs.get_tab_rect(0).merge(tabs.get_tab_rect(tabs.tab_count - 1))
				body = "\n".join([
					tr("通用：音量、语言、主题和曲库。"),
					tr("音频设备：输入、输出和采样率。"),
					tr("游戏：谱面、节拍器、判定和新手引导。"),
					tr("高级：延迟补偿、识别参数和开发录音。"),
					tr("关于：评分系统、制作人员和素材来源。")])
	_onboarding_guide.visible = not heading.is_empty()
	if _onboarding_visible():
		var alignment := Control.SIZE_SHRINK_CENTER
		if current_page == "tuner": alignment = Control.SIZE_SHRINK_BEGIN
		elif current_page in ["home", "settings"]: alignment = Control.SIZE_SHRINK_END
		var wide := _onboarding_step == OnboardingStep.SETTINGS or (current_page == "tuner" and ui_text_scale > 1.0)
		var last := _onboarding_step == OnboardingStep.SETTINGS
		var action := tr("完成引导") if last else tr("下一步")
		if not next_label.is_empty(): action = next_label
		_set_text(_onboarding_guide.previous_button, "4弦 · 第 4 弦 · 上一步")
		_set_text(_onboarding_guide.previous_button, "4弦 · 上一步", null, "accessibility_name")
		_set_text(_onboarding_guide.next_button, "6弦 · 第 6 弦 · %s", action)
		_set_text(_onboarding_guide.next_button, "6弦 · %s", action, "accessibility_name")
		_onboarding_guide.present(_onboarding_step + 1, OnboardingStep.size(), heading, body, _onboarding_step > 0,
			alignment, welcome or string_intro or library_intro, status, wide, string_hint, welcome, library_intro)
		_onboarding_guide.get_node("Spotlight").present(target, _ui_colors()["accent"], region)


func _show_page(page_key: String, keep_onboarding := false) -> void:
	if page_key == "latency" and not _ensure_audio_lab(): return
	var previous_page := current_page
	if not _finish_career_attempt("page_changed"): return
	_input_interrupted = false
	if is_instance_valid(player_panel): player_panel.hide()
	_restart_when_backing_ready = false
	if is_instance_valid(backing_player): backing_player.stop()
	if is_instance_valid(exit_overlay): exit_overlay.hide()
	_set_home_buttons_enabled(true)
	_stop_diagnostic_recording("page_changed")
	if is_instance_valid(tuner): tuner.reset()
	_settings_return_page = ""
	_lab_return_page = ""
	_lab_settings_return_page = ""
	_lab_started_capture = false
	_resume_needs_restart = false
	current_page = page_key
	# Clear the previous performance state before any page-specific refresh.
	# A failed refresh must not leave the old completion overlay on screen.
	feel.silence()
	if page_key in ["game", "calibration"]: _refresh_game_score_track()
	_apply_game_notation()
	if page_key != "song_detail":
		_chart_load_pending_start = false
		_preview_note_source = []
		_preview_note_plan = {}
		_preview_staff_source = {}
		_preview_staff_plan = {}
	if page_key != "game": _active_note_plan = {}
	_place_monitor_bar(page_key == "latency")
	if page_key == "song_detail": _reset_practice_selection()
	if page_key not in ["songs", "song_detail"]: _clear_library_backing()
	if page_key == "calibration_setup": calibration_setup_bpm.set_value_no_signal(_selected_bpm)
	if page_key == "home": _library_collection = ""
	if page_key == "home" and not keep_onboarding: _onboarding_step = -1
	if page_key == "home" and keep_onboarding:
		_set_home_buttons_enabled(false)
	if page_key != "songs": _library_pending_open = ""
	# A stopped prepared stream would restart when another chart uses the same
	# BPM. Unaccompanied exercises own no backing, including calibration.
	if page_key in ["game", "calibration"] and not _has_backing():
		if is_instance_valid(backing_player): backing_player.clear()
		_backing_ready_key = ""
		_mix_settings.clear()
		_sync_mixer_tracks()
	_set_settings_header_style(page_key == "settings")
	var visible_page := "game" if page_key == "calibration" else page_key
	for key in pages:
		pages[key].visible = key == visible_page
	song_bpm.editable = page_key == "song_detail"
	game_highway.single_string = false
	header.visible = page_key not in ["home", "game", "calibration"]
	_update_page_title()
	_set_text(notice, "")
	notice.hide()
	pending_start = page_key in ["game", "calibration", "latency", "tuner"]
	pending_game = page_key in ["game", "calibration"]
	navigation.force_release()
	if page_key == "songs": _refresh_songs()
	_set_interaction_state(InteractionState.TESTING if page_key in ["game", "calibration", "latency", "tuner"] else InteractionState.MENU)
	if page_key == "settings":
		if _onboarding_device_page(): settings_view.select_section("audio")
		_refresh_input_labels(probe.last_frame, false)
	if page_key == "calibration_setup" and previous_page not in ["calibration", "calibration_setup"]:
		_restore_default_bpm()
	if page_key == "home": _focus_visible_button.call_deferred(home_start)
	elif page_key == "song_detail" and not song_start.disabled: _focus_visible_button.call_deferred(song_start)
	elif page_key == "calibration_setup": _focus_visible_button.call_deferred(calibration_start)
	_sync_analysis_modes()
	if probe.state == "error" and (pending_start or page_key in ["settings", "calibration_setup"]):
		_problem(probe.state_detail)
	elif page_key in ["home", "songs", "song_detail", "calibration_setup", "settings"]:
		if note_control_enabled or _onboarding_visible():
			if probe.state == "idle": _begin_capture()
		elif probe.state in ["running", "starting"]: probe.stop_capture()
	elif pending_start:
		if probe.state == "running":
			pending_start = false
			if pending_game: _restart_game()
		elif probe.state == "idle":
			_begin_capture()
	_update_game()


func _update_page_title() -> void:
	if current_page == "game" and not active_song.is_empty():
		_set_text(page_title, "%s", _song_title(active_song))
	else:
		_set_text(page_title, str({"songs": "选择曲谱", "song_detail": "曲目信息", "calibration_setup": "校准准备", "game": "曲目信息", "calibration": "延迟校准 · 一弦空弦", "latency": "音频实验室", "settings": "设置", "tuner": "调音器"}.get(current_page, "")))


func _go_back() -> void:
	if current_page == "settings" and not _settings_return_page.is_empty(): _return_from_pause_settings()
	elif current_page == "settings" and _onboarding_device_page(): _show_page("home", true)
	elif current_page == "latency" and not _lab_return_page.is_empty(): _return_from_pause_lab()
	elif current_page == "calibration": _show_page("calibration_setup")
	elif current_page == "song_detail": _show_page("songs")
	elif current_page == "songs" and not _library_collection.is_empty():
		_library_pending_open = ""
		_library_collection = ""
		library_primary = null
		_set_interaction_state(InteractionState.MENU)
		_refresh_songs()
	elif current_page == "game":
		_show_page("song_detail" if not active_song.is_empty() else "songs")
		if current_page == "song_detail":
			_refresh_score_preview()
			_request_backing_preparation()
			_update_song_info()
	else: _show_page("home")


func _configure_navigation() -> void:
	if navigation == null: return
	if _onboarding_visible():
		var actions := {4: _move_onboarding.bind(-1), 6: _move_onboarding.bind(1)}
		match current_page:
			"songs":
				actions[1] = _browse_onboarding_library.bind(library_next)
				actions[2] = _browse_onboarding_library.bind(library_previous)
				actions[3] = _browse_onboarding_library.bind(library_confirm)
			"song_detail": actions[3] = _activate_guitar_menu_button.bind(song_start)
			"calibration_setup": actions[3] = _activate_guitar_menu_button.bind(calibration_start)
		navigation.configure(self, null, Callable(), actions)
		return
	var navigation_root: Control = self
	var primary: Control = home_start
	if interaction_state == InteractionState.EXIT_CONFIRM:
		navigation_root = exit_overlay
		primary = exit_confirm_button
	elif interaction_state == InteractionState.PAUSED or (current_page == "game" and feel.phase == "complete"):
		navigation_root = pause_overlay
		primary = pause_continue
	elif current_page == "calibration" and feel.phase == "complete":
		navigation_root = calibration_results
		primary = calibration_result_apply if not calibration_result_apply.disabled else calibration_result_retry
	elif current_page == "song_detail": primary = song_start
	elif current_page == "calibration_setup": primary = calibration_start
	elif current_page == "songs": primary = library_primary
	elif current_page == "settings": primary = settings_view.primary_control()
	# Guitar input activates the same visible button, with its confirmation cue muted.
	var direct_actions: Dictionary = {}
	for button: Button in navigation_root.find_children("*", "Button", true, false):
		var number := int(button.get_meta("string_shortcut", 0))
		if number > 0 and button.is_visible_in_tree():
			direct_actions[number] = _activate_guitar_menu_button.bind(button)
	navigation.configure(navigation_root, primary, _go_back, direct_actions)


func _sync_analysis_modes() -> void:
	if probe.state != "running": return
	var chords := current_page == "latency"
	var tuning := current_page == "tuner"
	var extended_track := str(active_song.get("format", "")) in ["guitar_pro", "musicxml"]
	if str(active_song.get("format", "")) == "midi":
		extended_track = _midi_track_requires_extended_analysis()
	var extended := extended_track and (current_page == "game" or _lab_return_page == "game"
		or _settings_return_page == "game" or _lab_settings_return_page == "game")
	if chords == _capture_chords and tuning == _capture_tuning and extended == _capture_extended_guitar: return
	_capture_chords = chords
	_capture_tuning = tuning
	_capture_extended_guitar = extended
	probe.set_analysis_modes(chords, tuning, extended)


func _midi_track_requires_extended_analysis() -> bool:
	var onset_midis := {}
	for note: Dictionary in active_track.get("notes", []):
		var midi := int(note["midi"])
		if midi < 40 or midi > 88 or note.get("pitch_curve", []).any(
			func(point: Dictionary) -> bool: return float(point["midi"]) < 40 or float(point["midi"]) > 88):
			return true
		# The ordinary path emits a single foreground attack even when its
		# sustained spectrum contains the complete in-range MIDI chord.
		var beat := float(note["beat"])
		if onset_midis.has(beat) and int(onset_midis[beat]) != midi: return true
		onset_midis[beat] = midi
	return false


func _handle_navigation_pitch(lane: int, pitch: Dictionary) -> void:
	if navigation == null: return
	navigation.enabled = _note_navigation_ready()
	navigation.handle_pitch(lane, pitch, 0)


func _note_navigation_ready() -> bool:
	if not feel.capture_active or feel.calibrating: return false
	var onboarding_library := _onboarding_step == OnboardingStep.SONG and current_page == "songs"
	return _onboarding_visible() or ((note_control_enabled or onboarding_library or interaction_state == InteractionState.PAUSED) and _allows_note_navigation())


func _allows_note_navigation() -> bool:
	return interaction_state != InteractionState.TESTING \
		and not (is_instance_valid(player_panel) and player_panel.visible)


func _initialize_career() -> void:
	career = Career.new()
	# Custom settings paths used by checks also isolate their player files.
	if player_store_root.is_empty():
		if settings_store_path == "user://app_settings.cfg":
			player_store_root = "res://player_saves" if OS.has_feature("editor") else "user://players"
		else:
			player_store_root = settings_store_path.get_basename() + "_players"
	# Git may remove a primary while this computer still has an ignored backup.
	# A missing repository primary means deletion; corrupt existing files recover.
	career.store.recover_missing_profiles = player_store_root != "res://player_saves"
	career.initialize(player_store_root, str(_interface_settings.get_value("player", "active_id", "")))


func _build_player_ui() -> void:
	player_corner = PlayerCornerScene.instantiate()
	add_child(player_corner)
	player_corner.opened.connect(_open_player_career)
	player_panel = PlayerCareerScene.instantiate()
	add_child(player_panel)
	player_panel.hide()
	player_panel.closed.connect(_close_player_career)
	player_panel.create_requested.connect(_create_player)
	player_panel.delete_requested.connect(_delete_player)
	player_panel.switch_requested.connect(_switch_player)
	player_panel.import_requested.connect(_import_player)
	player_panel.export_requested.connect(_export_player)
	player_panel.import_choice.connect(_resolve_profile_import)
	player_panel.avatar_requested.connect(_import_player_avatar)
	player_panel.avatar_cropped.connect(_save_player_avatar)
	player_panel.avatar_cleared.connect(func(id: String) -> void:
		if _can_manage_players():
			if not career.store.set_avatar(id, PackedByteArray()): _player_error(career.store.error)
			_refresh_player_ui())
	_refresh_player_ui()


func _can_manage_players() -> bool:
	return career != null and current_page == "home" and _settings_return_page.is_empty() and interaction_state == InteractionState.MENU


func _refresh_player_ui(refresh_ratings := true) -> void:
	if refresh_ratings: _refresh_library_captions()
	if is_instance_valid(player_corner):
		player_corner.visible = current_page == "home" and interaction_state == InteractionState.MENU \
			and not _onboarding_device_page() and not (is_instance_valid(player_panel) and player_panel.visible)
		if player_corner.visible:
			var stats := {"songs": career.active_stats().songs} if career != null else {}
			var profile := career.store.profile_header(career.active_id) if career != null else {}
			player_corner.refresh(profile, stats, _ui_colors(), ui_style, ui_color_overrides)
	if is_instance_valid(player_panel) and player_panel.visible and career != null:
		player_panel.refresh(career.store.list_profiles(), career.active_id, career.all_stats(), _can_manage_players())
		player_panel.apply_colors(_ui_colors())


func _open_player_career() -> void:
	if not _can_manage_players(): return
	if _onboarding_profile_page(): _onboarding_profile_prompted = true
	_player_return_focus = get_viewport().gui_get_focus_owner()
	navigation.force_release()
	pages["home"].hide()
	player_panel.show()
	_sync_onboarding_guide()
	if not career.pending_record.is_empty(): _finish_career_attempt("retry_save")
	_refresh_player_ui()
	player_panel.get_node("%Close").grab_focus()
	player_panel.get_node("%ContentScroll").scroll_vertical = 0
	_apply_ui_colors(player_panel)
	_refresh_button_widths(player_panel)
	if not career.store.notices.is_empty(): player_panel.show_message("\n".join(career.store.notices))
	if career.store.list_profiles().is_empty(): player_panel.begin_create()


func _close_player_career() -> void:
	player_panel.hide()
	if current_page == "home": pages["home"].show()
	_pending_profile_import = ""
	_refresh_player_ui()
	navigation.force_release()
	if _onboarding_return_from_profile:
		_onboarding_return_from_profile = false
		_onboarding_step = OnboardingStep.SONG
		_show_page("song_detail")
		_refresh_score_preview()
		_request_backing_preparation()
		_update_song_info()
		return
	if _onboarding_profile_page():
		if career.store.has_profile(career.active_id):
			_show_page("songs")
			return
	_sync_onboarding_guide()
	_configure_navigation()
	if is_instance_valid(_player_return_focus) and _player_return_focus.is_visible_in_tree(): _player_return_focus.grab_focus()
	else: _focus_visible_button.call_deferred(home_start)


func _save_active_player() -> void:
	_interface_settings.set_value("player", "active_id", career.active_id)
	if _interface_settings.save(settings_store_path) != OK: _player_error(tr("无法保存当前玩家选择。"))
	elif is_instance_valid(player_panel): player_panel.show_message("")
	_refresh_player_ui()


func _switch_player(id: String) -> void:
	if not _can_manage_players(): return
	if not career.select_player(id):
		_player_error(career.error)
		return
	_save_active_player()


func _create_player(player_name: String) -> void:
	if not _can_manage_players(): return
	if not career.pending_record.is_empty():
		_player_error(tr("上一轮成绩尚未保存，请先处理存档错误。"))
		return
	var id: String = career.store.create_profile(player_name)
	if id.is_empty(): _player_error(career.store.error)
	else: _switch_player(id)


func _delete_player(id: String) -> void:
	if not _can_manage_players(): return
	if not career.pending_record.is_empty():
		_player_error(tr("上一轮成绩尚未保存，请先处理存档错误。"))
		return
	if not career.store.delete_profile(id):
		_player_error(career.store.error)
		return
	if career.active_id == id:
		career.active_id = ""
		var remaining: Array[Dictionary] = career.store.list_profiles()
		if not remaining.is_empty(): career.select_player(str(remaining[0]["id"]))
	_save_active_player()


func _import_player(path: String, action := "") -> void:
	if not _can_manage_players(): return
	if not career.pending_record.is_empty():
		_player_error(tr("上一轮成绩尚未保存，请先处理存档错误。"))
		return
	var result: Dictionary = career.store.import_profile(path, action)
	if result.has("conflict_id"):
		_pending_profile_import = path
		player_panel.show_import_conflict()
	elif bool(result.get("ok", false)):
		_pending_profile_import = ""
		_switch_player(str(result["id"]))
		player_panel.show_message(tr("玩家存档已导入。"))
	else:
		_player_error(str(result.get("error", career.store.error)))


func _resolve_profile_import(action: String) -> void:
	if not _pending_profile_import.is_empty() and action in ["replace", "copy"]: _import_player(_pending_profile_import, action)
	else: _pending_profile_import = ""


func _export_player(id: String, path: String) -> void:
	if career == null: return
	if not career.store.export_profile(id, path): _player_error(career.store.error)
	else: player_panel.show_message(tr("玩家存档已导出，可复制到其他电脑导入。"))


func _import_player_avatar(id: String, path: String) -> void:
	if not _can_manage_players(): return
	if path.get_extension().to_lower() not in ["png", "jpg", "jpeg", "webp"]:
		_player_error(tr("头像请选择 PNG、JPEG 或 WebP 图片。"))
		return
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null or file.get_length() > 16 * 1024 * 1024:
		_player_error(tr("头像图片无法读取或超过 16 MB。"))
		return
	var image := Image.new()
	var bytes := file.get_buffer(file.get_length())
	var extension := path.get_extension().to_lower()
	var result := image.load_png_from_buffer(bytes) if extension == "png" else (image.load_webp_from_buffer(bytes) if extension == "webp" else image.load_jpg_from_buffer(bytes))
	if result != OK or image.is_empty() or image.get_width() > 8192 or image.get_height() > 8192:
		_player_error(tr("头像图片无效或尺寸过大。"))
		return
	player_panel.edit_avatar(id, image)
	_apply_ui_colors(player_panel)
	_refresh_button_widths(player_panel)


func _save_player_avatar(id: String, png: PackedByteArray) -> void:
	if not _can_manage_players(): return
	if not career.store.set_avatar(id, png): _player_error(career.store.error)
	else: player_panel.show_message(tr("玩家头像已更新。"))
	_refresh_player_ui()


func _player_error(message: String) -> void:
	var text := tr("玩家存档：%s") % tr(message)
	if is_instance_valid(player_panel) and player_panel.visible: player_panel.show_message(text)
	elif is_instance_valid(notice):
		_set_text(notice, "%s", text)
		notice.show()
	else: push_warning(text)


func _begin_career_attempt() -> void:
	if career == null or probe.simulation: return
	if active_track.is_empty(): return
	var path := str(active_song.get("path", ""))
	var song_id := ChartLibrary.history_id(path)
	if song_id.is_empty():
		song_id = "chart:" + JSON.stringify({"title": active_song.get("title", ""), "notes": active_track.get("notes", [])}).sha256_text()
	var context := {"kind": "song", "song_id": song_id, "title": _song_title(active_song),
		"track_name": str(active_track.get("name", "")), "bpm_start": _selected_bpm, "mode": "normal",
		"simulation": false, "timing_scale": feel.active_timing_scale, "score_version": Feel.Score.SCORE_VERSION}
	if not career.begin_attempt(context) and not career.error.is_empty(): _player_error(career.error)


func _practice_snapshot(result: Dictionary) -> Dictionary:
	var snapshot := result.duplicate()
	snapshot["bpm_end"] = _selected_bpm
	snapshot["end_beat"] = result.get("position_beat", feel.beat_at_time(feel._now()))
	snapshot["mode"] = "wait" if bool(result.get("wait_mode", false)) else ("loop" if bool(result.get("loop_enabled", false)) else "normal")
	if bool(result.get("loop_enabled", false)):
		snapshot["start_bar"] = _playing_options.get("start_bar", 1)
		snapshot["end_bar"] = _playing_options.get("end_bar", _practice_bars.size())
	return snapshot


func _on_loop_round_completed(result: Dictionary) -> void:
	var snapshot := _practice_snapshot(result)
	_write_game_event("loop_complete", snapshot)
	if career != null and not career.attempt.is_empty() and not career.save_loop_round(snapshot):
		_pause_test.call_deferred()
		_player_error(career.error)


func _finish_career_attempt(reason: String) -> bool:
	if career == null or career.attempt.is_empty() or not is_instance_valid(feel): return true
	if not career.retry_pending_round():
		_player_error(career.error)
		return false
	var complete := feel.phase == "complete"
	# A cancelled four-beat count-in has no performance history.
	if feel.phase == "count_in" and career.pending_record.is_empty():
		career.discard_attempt()
		return true
	var result := feel.summary if complete else feel.performance_result()
	var snapshot := _practice_snapshot(result)
	if not career.finish_attempt("complete" if complete else "unfinished", snapshot, reason):
		_player_error(career.error)
		return false
	if is_instance_valid(player_panel) and player_panel.visible: player_panel.show_message("")
	_refresh_player_ui()
	return true


func _refresh_inputs() -> void:
	if probe.state == "idle" or probe.can_retry_capture(): probe.refresh_devices()
	elif probe.state in ["running", "starting", "stopping"]:
		_refresh_devices_pending = true
		if probe.state != "stopping": probe.stop_capture()


func _input_config_changed() -> void:
	_stop_diagnostic_recording("input_changed")
	_restore_input_calibration()
	_update_game()
	if probe.state in ["running", "starting", "stopping"]:
		_restart_capture = true
		if probe.state != "stopping": probe.stop_capture()


func _begin_capture() -> void:
	if probe.state != "idle" and not probe.can_retry_capture(): return
	if _onboarding_device_page() and _onboarding_input_uid().is_empty(): return
	_restart_capture = false
	var config: Dictionary = input_settings[0]
	var device: OptionButton = config["device"]
	if device.selected < 0:
		_problem("请在设置中选择输入设备。")
		return
	var metadata: Dictionary = device.get_item_metadata(device.selected)
	if str(metadata.get("uid", "")).is_empty(): return
	if _selected_rate() <= 0:
		_problem("尚未读取设备采样率，请刷新设备。")
		return
	var lanes: Array[Dictionary] = [{"uid": metadata["uid"], "channel": config["channel"].selected,
		"gate_db": noise_learning.manual_db, "auto_gate": noise_learning.automatic, "gate_margin_db": noise_learning.margin_db}]
	pending_start = false
	_capture_chords = current_page == "latency"
	_capture_tuning = current_page == "tuner"
	_capture_extended_guitar = false
	_capture_rate_requested = _selected_rate()
	probe.start_capture(lanes, _capture_rate_requested, CAPTURE_BUFFERS[buffer_select.selected], [2048, 4096, 1024][window_select.selected], -48, _capture_chords, _capture_tuning)


func _restart_game() -> void:
	_restart_when_backing_ready = false
	if current_page == "game" and not _backing_can_play(): return
	if not _finish_career_attempt("restart"): return
	if current_page == "game" and career != null and not career.store.has_profile(career.active_id):
		_onboarding_return_from_profile = _onboarding_step == OnboardingStep.SONG
		_show_page("home")
		_open_player_career()
		player_panel.show_message(tr("请先创建或选择玩家。"))
		return
	if is_instance_valid(backing_player): backing_player.stop()
	_stop_diagnostic_recording("restart")
	_input_interrupted = false
	_resume_needs_restart = false
	if feel.paused: feel.stop_follow()
	if interaction_state != InteractionState.TESTING: _set_interaction_state(InteractionState.TESTING)
	pending_game = true
	if feel.capture_active and not feel.calibrating and not probe.last_frame.is_empty():
		feel.timing_scale = feel_tolerance.value / 100.0
		_restore_input_calibration()
		if current_page == "calibration":
			_calibration_result_key = _current_profile_key()
			_applied_result_start = -1
			# Calibration always samples the raw clock. Applying compensation
			# only changes gameplay, never this calibration run.
			feel.start_calibration(_selected_bpm, metronome.start_calibration_clicks)
		else:
			var started := feel.start_song(_scaled_track(active_track), _transport_options(), _active_note_plan)
			_active_note_plan = {}
			if not started:
				_problem("曲谱无法开始，请返回选曲检查旋律轨。")
				pending_game = false
				return
		_refresh_game_score_track()
		if current_page == "game" and feel.follow_active and feel.phase != "complete":
			_playing_options = _practice_options.duplicate()
			_begin_career_attempt()
		_begin_diagnostic_recording()
		pending_game = false


func _update_tolerance_hint() -> void:
	var preset := TIMING_TOLERANCE_PRESETS.find(feel_tolerance.value)
	feel_tolerance_preset.select(preset if preset >= 0 else TIMING_TOLERANCE_PRESETS.size())
	var timing_scale := feel_tolerance.value / 100.0
	_set_text(feel_tolerance, "数值越大越宽松，下一局生效。\nPERFECT ±%.0f ms，GOOD ±%.0f ms，最外层 ±%.0f ms。",
		[Feel.PERFECT_MS * timing_scale, Feel.GOOD_MS * timing_scale, Feel.HIT_WINDOW_MS * timing_scale], "tooltip_text")


func _on_devices(devices: Array) -> void:
	for index in range(1):
		var option: OptionButton = input_settings[index]["device"]
		var channel: OptionButton = input_settings[index]["channel"]
		var previous_channel := channel.selected
		var previous := ""
		if option.selected >= 0: previous = str(option.get_item_metadata(option.selected).get("uid", ""))
		option.clear()
		var choice := InputDeviceConfig.preferred_index(devices, _manual_input_uid, previous)
		if not _reconnect_uid.is_empty():
			choice = -1
			for i in range(devices.size()):
				if str(devices[i].get("uid", "")) == _reconnect_uid: choice = i
		for device: Dictionary in devices:
			option.add_item(str(device.get("name", tr("未知设备"))))
			option.set_item_metadata(option.item_count - 1, device)
		option.select(choice)
		_update_channels(index)
		if choice >= 0 and not _reconnect_uid.is_empty():
			channel.select(clampi(_reconnect_channel, 0, channel.item_count - 1))
		elif choice >= 0 and str(option.get_item_metadata(choice).get("uid", "")) == previous:
			channel.select(clampi(previous_channel, 0, channel.item_count - 1))
		_fit_button_width(option)
	_restore_input_calibration()
	_update_game()
	if not _reconnect_uid.is_empty() and input_settings[0]["device"].selected < 0:
		_problem("原吉他输入设备尚未找到。请重新连接后刷新；若设备标识已改变，请手动选择。")
		return
	if pending_start or note_control_enabled or _onboarding_device_page(): _begin_capture()


func _update_channels(index: int) -> void:
	var config := input_settings[index]
	var channel: OptionButton = config["channel"]
	var option: OptionButton = config["device"]
	channel.clear()
	var count := 1
	if option.selected >= 0: count = int(option.get_item_metadata(option.selected).get("channels", 1))
	channel.set_meta("i18n_items", {})
	for i in range(count):
		channel.add_item("")
		_set_item_text(channel, i, "通道 %d", i + 1)
	channel.disabled = count <= 1
	_update_sample_rates()
	_update_game()


func _update_sample_rates() -> void:
	var option: OptionButton = input_settings[0]["device"]
	var metadata: Dictionary = option.get_item_metadata(option.selected) if option.selected >= 0 else {}
	var rates := InputDeviceConfig.sample_rates(metadata)
	rate_select.clear()
	rate_select.set_meta("i18n_items", {})
	for rate in rates:
		rate_select.add_item(str(float(rate) / 1000.0) + " kHz")
		rate_select.set_item_metadata(rate_select.item_count - 1, rate)
	var current := int(round(float(metadata.get("rate", 0))))
	if rates.has(current): rate_select.select(rates.find(current))
	var locked := probe.state in ["running", "starting", "stopping"] and not note_control_enabled
	rate_select.disabled = locked or not InputDeviceConfig.rate_adjustable(metadata)
	_fit_button_width(rate_select)
	_refresh_buffer_labels()


func _sync_actual_input_rate(lane: Dictionary) -> void:
	# A stopped capture's queued frame must not overwrite a pending rate edit.
	if probe.state != "running": return
	var option: OptionButton = input_settings[0]["device"]
	if option.selected < 0: return
	var metadata: Dictionary = option.get_item_metadata(option.selected)
	if str(lane.get("uid", "")) != str(metadata.get("uid", "")): return
	var actual := int(round(float(lane.get("rate", 0))))
	if actual <= 0 or (actual == int(round(float(metadata.get("rate", 0)))) and actual == _selected_rate()): return
	metadata["rate"] = actual
	option.set_item_metadata(option.selected, metadata)
	_update_sample_rates()
	_restore_input_calibration()
	if current_page in ["settings", "calibration"]: _update_calibration_controls()


func _selected_rate() -> int:
	return int(rate_select.get_item_metadata(rate_select.selected)) if rate_select.selected >= 0 else 0


func _refresh_buffer_labels() -> void:
	var rate := _selected_rate()
	for i in range(CAPTURE_BUFFERS.size()):
		var samples: int = CAPTURE_BUFFERS[i]
		if rate > 0: _set_item_text(buffer_select, i, "%d 采样点 · %.2f ms", [samples, 1000.0 * samples / rate])
		else: _set_item_text(buffer_select, i, "%d 采样点", samples)
	_set_text(buffer_select, "每通道采样点数（Samples）。设备实际采用值见采集时的输入提示。", null, "tooltip_text")


func _gate_changed() -> void:
	_gate_dirty = true
	_gate_age = 0


func _gate_settings() -> Array[Dictionary]:
	return noise_learning.settings()


func _configure_noise_learning(recalibrate: bool) -> void:
	if recalibrate:
		_gate_dirty = false
		if probe.state == "running": probe.configure_gates(_gate_settings(), 0)
	else:
		_gate_changed()


func _on_state(state: String, detail: String) -> void:
	if current_page == "latency" and state in ["stopping", "error", "idle"]: _clear_lab_reading()
	var retryable := state == "error" and probe.can_retry_capture()
	if retryable and _reconnect_uid.is_empty():
		var device: OptionButton = input_settings[0]["device"]
		if device.selected >= 0: _reconnect_uid = str(device.get_item_metadata(device.selected).get("uid", ""))
		_reconnect_channel = maxi(0, input_settings[0]["channel"].selected)
	if retryable:
		_input_interrupted = true
		pending_game = false
		navigation.force_release()
		if interaction_state == InteractionState.TESTING: _pause_test()
	var preserve_result := feel.phase == "complete" and (
		current_page in ["game", "calibration"] or _lab_return_page in ["game", "calibration"]
		or _settings_return_page in ["game", "calibration"] or _lab_settings_return_page in ["game", "calibration"])
	var preserve := preserve_result or (_input_interrupted and feel.follow_active and feel.paused)
	if state in ["stopping", "error", "idle"]:
		if not preserve: _finish_career_attempt("capture_stopped")
		_stop_diagnostic_recording("input_unavailable" if preserve else "capture_stopped")
	feel.set_capture(state == "running" and not probe.simulation, preserve)
	noise_learning.set_capture_active(state == "running" and not probe.simulation)
	if current_page in ["settings", "calibration"]: _update_game()
	if state != "running":
		_gate_dirty = false
		_input_clip_until_usec = 0
	if state == "running":
		_reconnect_uid = ""
		_sync_analysis_modes()
	var locked := state in ["running", "starting", "stopping"]
	for config in input_settings:
		config["device"].disabled = locked and not note_control_enabled
		config["channel"].disabled = (locked and not note_control_enabled) or config["channel"].item_count < 2
	for option in [buffer_select, window_select]: option.disabled = locked and not note_control_enabled
	var input: OptionButton = input_settings[0]["device"]
	var metadata: Dictionary = input.get_item_metadata(input.selected) if input.selected >= 0 else {}
	rate_select.disabled = (locked and not note_control_enabled) or not InputDeviceConfig.rate_adjustable(metadata)
	_set_button_caption(settings_capture, "停止采集" if state == "running" else ("重新连接" if probe.can_retry_capture() else "启动采集"))
	settings_capture.disabled = state not in ["idle", "running"] and not probe.can_retry_capture()
	if current_page != "home":
		if state in ["starting", "error"]:
			_set_text(notice, detail)
		else:
			_set_text(notice, "")
		notice.visible = not notice.text.is_empty() and (current_page not in ["game", "calibration"] or state == "error")
	if state == "idle" and _refresh_devices_pending:
		_refresh_devices_pending = false
		probe.refresh_devices.call_deferred()
		return
	if state == "idle" and (pending_start or _restart_capture or (_onboarding_visible() and not _onboarding_device_page())):
		_begin_capture.call_deferred()


func _problem(message: String) -> void:
	_set_text(notice, message)
	notice.show()
	pending_start = false
	pending_game = false


func _input_reason(lane: Dictionary) -> String:
	var gate: Dictionary = lane.get("noise_gate", {})
	if bool(gate.get("calibrating", false)): return tr("正在校准底噪")
	if not bool(gate.get("gate_open", false)): return tr("低于开启线")
	if float(lane.get("frequency", 0)) > 0: return tr("正在识别") if float(lane.get("rms_db", -120)) >= float(gate.get("effective_db", -48)) else tr("尾音识别中")
	return tr("新音低于开启线") if lane.get("pitch_rejection", "") == "below_open_new_note" else tr("周期性不足")


func _refresh_input_labels(frame: Dictionary, new_frame := true) -> void:
	var lanes: Array = frame.get("lanes", [])
	for index in range(mini(1, lanes.size())):
		var lane: Dictionary = lanes[index]
		if current_page == "settings":
			var config := input_settings[index]
			var db := float(lane.get("rms_db", -120))
			config["meter"].value = db
			_set_text(config["level"], "当前 %.1f dBFS · %s\n实际缓冲 %d 采样点 / %.2f ms", [db, _input_reason(lane), int(lane.get("buffer_frames", 0)), float(lane.get("buffer_ms", 0))])
		if new_frame and current_page == "latency" and interaction_state == InteractionState.TESTING:
			var now := float(frame.get("host_seconds", Time.get_ticks_msec() / 1000.0))
			_lab_reading.update(lane, now)
	if current_page == "latency": _paint_lab_reading()


func _clear_lab_reading() -> void:
	_lab_reading = LabInputReading.new()
	_paint_lab_reading()


func _paint_lab_reading() -> void:
	var card := pitch_cards[0]
	var device: OptionButton = input_settings[0].device
	var device_name := device.get_item_text(device.selected) if device.selected >= 0 else "—"
	_set_text(card["device"], "%s", device_name)
	_set_text(card["device"], "%s", device_name, "tooltip_text")
	var lane := _lab_reading.latest_lane
	if lane.is_empty(): _set_text(card["level"], "— dBFS")
	else: _set_text(card["level"], "%.1f dBFS", float(lane.get("rms_db", -120)))
	var ms := float(lane.get("recognition_latency_ms", -1))
	if bool(lane.get("recognition_measured", false)) and ms >= 0:
		_set_text(card["recognition"], "单音识别延迟 %.1f ms", ms)
	else: _set_text(card["recognition"], "单音识别延迟 — ms")
	var single := _lab_reading.single.value
	_set_text(card["note"], "%s", single.get("note", "—"))
	if single.is_empty(): _set_text(card["frequency"], "— Hz")
	else: _set_text(card["frequency"], "%.2f Hz · %+.0f 音分", [float(single.frequency), float(single.get("cents", 0))])
	card["frequency"].tooltip_text = card["frequency"].text
	card["recognition"].tooltip_text = card["recognition"].text
	var harmony := _lab_reading.harmony.value
	var notes := str(harmony.get("notes", ""))
	_set_text(card["poly"], "识别到的音 %s", notes if not notes.is_empty() else "—")
	_set_text(card["poly"], "%s", notes, "tooltip_text")
	var chord: Dictionary = harmony.get("chord", {})
	var ambiguous := bool(chord.get("ambiguous", false))
	_set_text(card["chord"], "和弦 %s", ChordFingerings.recognized_name(chord))
	var chord_window := float(chord.get("window_ms", 0))
	if chord_window > 0:
		var explanation := tr("候选不唯一 · 分析窗 %.0f ms" if ambiguous else "实验性识别 · 分析窗 %.0f ms") % chord_window
		card["chord"].tooltip_text = card["chord"].text + "\n" + explanation
	else:
		_set_text(card["chord"], "和弦使用较长的分析窗；这是窗口时长，不是实测识别延迟。频谱匹配分数也不是准确率。", null, "tooltip_text")


func _on_frame(frame: Dictionary) -> void:
	var lanes: Array = frame.get("lanes", [])
	if not lanes.is_empty():
		_check_onboarding_input(lanes[0])
		_sync_actual_input_rate(lanes[0])
		noise_learning.update_lane(lanes[0])
	var learning := not lanes.is_empty() and bool(lanes[0].get("noise_gate", {}).get("calibrating", false))
	_refresh_input_labels(frame)
	var learning_changed := learning != feel.calibrating
	feel.set_calibrating(learning)
	if learning:
		_set_text(notice, "请安静 2 秒，正在识别底噪…")
		notice.visible = current_page not in ["game", "calibration"]
	else:
		var input_clipping := _input_clip_until_usec > Time.get_ticks_usec() \
			and current_page in ["settings", "latency", "tuner", "game", "calibration"]
		if input_clipping:
			_set_text(notice, "吉他输入过大，容易破音。请调低吉他音量或声卡输入增益。")
			notice.show()
		else:
			_set_text(notice, "  ".join(frame.get("warnings", [])))
			notice.visible = not notice.text.is_empty() and current_page not in ["game", "calibration"]
		if pending_game and interaction_state != InteractionState.PAUSED and current_page in ["game", "calibration"]: _restart_game()
	if interaction_state == InteractionState.PAUSED and current_page in ["game", "calibration"] \
			and not feel.follow_active and not _resume_needs_restart:
		_resume_needs_restart = true
		_sync_session_overlay()
	if learning_changed: _update_game()


func _update_game_progress() -> void:
	game_progress.value = feel.playback_progress()


func _update_wait_controls() -> void:
	wait_controls.visible = current_page == "game" and interaction_state == InteractionState.TESTING and feel.waiting_for_input
	if not wait_controls.visible: return
	var disabled := not feel.can_rewind_wait_target()
	if previous_note.disabled == disabled: return
	previous_note.disabled = disabled
	previous_note.focus_mode = Control.FOCUS_NONE if disabled else Control.FOCUS_ALL
	previous_note.mouse_default_cursor_shape = Control.CURSOR_ARROW if disabled else Control.CURSOR_POINTING_HAND
	var glyph := previous_note.get_node("Glyph") as Node2D
	glyph.modulate.a = 0.35 if disabled else 1.0


func _on_previous_note_pressed() -> void:
	if not wait_controls.is_visible_in_tree(): return
	var from_beat := feel.beat_at_time(feel._now())
	if not feel.rewind_wait_target(): return
	_write_game_event("practice_rewind", {"from_beat": from_beat, "to_beat": feel.beat_at_time(feel._now()),
		"loop_round": feel.loop_round})
	_write_recording_targets()


func _update_game() -> void:
	if not is_instance_valid(game_hud): return
	var calibration := current_page == "calibration"
	game_hud.show()
	game_progress.show()
	_update_game_progress()
	game_highway.single_string = false
	calibration_readout_slot.visible = calibration
	calibration_info.visible = calibration and feel.phase != "complete"
	if calibration or current_page == "settings": _update_calibration_controls()
	if calibration:
		var mapped_count := feel.mapped_hit_count if feel.follow_active else 0
		if feel.follow_active and feel.has_timing_result and feel.last_grade not in ["WRONG", "MISS"] and feel.last_measurement.get("timing_mapped", false):
			_set_text(game_score_value, "本音偏差 %+.1f ms", feel.last_mapped_timing_ms)
		else: _set_text(game_score_value, "本音偏差 — ms")
		if mapped_count > 0: _set_text(game_combo_value, "延迟补偿 %+.1f ms", feel.mapped_timing_mean_ms)
		else: _set_text(game_combo_value, "延迟补偿 — ms")
		var recognition := float(feel.last_measurement.get("input_ms", -1))
		var latency := tr("识别 %.1f ms") % recognition if recognition >= 0 else tr("识别 — ms")
		_set_text(calibration_detail, "%s · 有效 %d / 24 · 漏弹 %d", [latency, mapped_count, feel.missed])
		if not feel.follow_active: _set_text(calibration_detail, "正在准备输入…")
		recalibrate_button.disabled = not feel.capture_active or feel.calibrating or _recording_busy
		_set_button_caption(recalibrate_button, "重新校准 · 2弦" if feel.phase == "complete" else "重新校准")
	else:
		_set_text(game_score_value, "%d 分", feel.score)
		_set_text(game_combo_value, "%d 连击", feel.combo)
	_sync_session_overlay()


func _current_profile_key() -> String:
	if input_settings.is_empty() or not is_instance_valid(window_select): return ""
	var config := input_settings[0]
	var device: OptionButton = config["device"]
	if device.selected < 0: return ""
	var metadata: Dictionary = device.get_item_metadata(device.selected)
	var uid := str(metadata.get("uid", ""))
	if uid.is_empty(): return ""
	return JSON.stringify([uid, config["channel"].selected, _selected_rate(), CAPTURE_BUFFERS[buffer_select.selected], [2048, 4096, 1024][window_select.selected]]).sha256_text()


func _saved_calibration(key: String) -> Dictionary:
	if key.is_empty() or not _calibration_profiles.has_section(key): return {}
	var value: Variant = _calibration_profiles.get_value(key, "offset_ms", null)
	if not (value is float or value is int) or not is_finite(float(value)): return {}
	if absf(float(value)) > MAX_SAVED_CALIBRATION_MS: return {}
	return {"offset_ms": float(value)}


func _restore_input_calibration() -> void:
	feel.timing_offset_ms = float(_saved_calibration(_current_profile_key()).get("offset_ms", 0.0))


func _update_calibration_controls() -> void:
	if not is_instance_valid(settings_calibration_status): return
	var key := _current_profile_key()
	var saved := _saved_calibration(key)
	var applied := not saved.is_empty()
	var offset := float(saved.get("offset_ms", 0))
	if applied: _set_text(settings_calibration_status, "当前延迟补偿：%+.1f ms", offset)
	else: _set_text(settings_calibration_status, "当前延迟补偿：未设置")
	if is_instance_valid(settings_manual_offset) and not settings_manual_offset.get_line_edit().has_focus():
		settings_manual_offset.set_value_no_signal(offset)
	settings_clear_calibration.disabled = not applied
	var valid := current_page == "calibration" and feel.phase == "complete" and int(feel.summary.get("mapped_count", 0)) > 0 and key == _calibration_result_key
	var result_applied := valid and _applied_result_start == feel.chart_start_usec and applied
	apply_calibration_button.disabled = not valid or result_applied
	_set_button_caption(apply_calibration_button, "已应用延迟补偿 · 3弦" if result_applied else "应用延迟补偿 · 3弦")


func _apply_calibration() -> void:
	var key := _current_profile_key()
	if current_page != "calibration" or feel.phase != "complete" or key.is_empty() or key != _calibration_result_key or int(feel.summary.get("mapped_count", 0)) <= 0: return
	if _applied_result_start == feel.chart_start_usec and not _saved_calibration(key).is_empty(): return
	var offset := float(feel.summary["mapped_timing_mean_ms"])
	if not is_finite(offset): return
	_calibration_profiles.set_value(key, "offset_ms", offset)
	_calibration_profiles.set_value(key, "sample_count", int(feel.summary["mapped_count"]))
	_applied_result_start = feel.chart_start_usec
	var saved := _calibration_profiles.save(calibration_store_path)
	_restore_input_calibration()
	_update_game()
	if saved != OK: _problem("校准已在本次运行中应用，但保存失败；重启后需重新应用。")


func _apply_manual_calibration() -> void:
	if not is_instance_valid(settings_manual_offset): return
	if settings_manual_offset.get_line_edit().has_focus(): settings_manual_offset.apply()
	var key := _current_profile_key()
	if key.is_empty():
		_problem("请先选择有效的输入设备。")
		return
	var offset := clampf(float(settings_manual_offset.value), -MAX_SAVED_CALIBRATION_MS, MAX_SAVED_CALIBRATION_MS)
	if not is_finite(offset): return
	# Manual values are stored per input profile. They are only used by
	# gameplay; calibration always samples the raw, uncompensated clock.
	_calibration_profiles.set_value(key, "offset_ms", offset)
	_calibration_profiles.set_value(key, "sample_count", 0)
	_calibration_profiles.set_value(key, "manual", true)
	_applied_result_start = -1
	var saved := _calibration_profiles.save(calibration_store_path)
	_restore_input_calibration()
	_update_calibration_controls()
	_sync_session_overlay()
	if saved != OK: _problem("延迟补偿已应用，但保存失败；重启后需重新填写。")


func _clear_calibration() -> void:
	var key := _current_profile_key()
	if key.is_empty() or not _calibration_profiles.has_section(key): return
	_calibration_profiles.erase_section(key)
	_applied_result_start = -1
	var saved := _calibration_profiles.save(calibration_store_path)
	_restore_input_calibration()
	_update_game()
	if saved != OK: _problem("本次运行已清除校准，但保存失败。")
