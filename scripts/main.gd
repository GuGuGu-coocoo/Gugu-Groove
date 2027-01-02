extends Control

const AppIdentity = preload("res://scripts/app_identity.gd")
const Probe = preload("res://scripts/audio_probe.gd")
const CAPTURE_BUFFERS := [16, 32, 64, 128, 256, 512]
const InputCalibration = preload("res://scripts/input_calibration.gd")
const ANALYSIS_WINDOWS := [2048, 4096, 1024]
const InputDeviceConfig = preload("res://scripts/input_device_config.gd")
const Feel = preload("res://scripts/feel_lab.gd")
const PerformanceInput = preload("res://scenes/performance_input.tscn")
const InputVisuals = preload("res://scripts/performance_input.gd")
const PracticeTrackMenu = preload("res://scripts/practice_track_menu.gd")
const Highway = preload("res://scripts/note_highway.gd")
const JudgmentText = preload("res://scripts/judgment_text.gd")
const PerformanceStaff = preload("res://scripts/performance_staff.gd")
const Midi = preload("res://scripts/midi_chart.gd")
const Navigation = preload("res://scripts/note_navigation.gd")
const Metronome = preload("res://scripts/beat_metronome.gd")
const MetronomeMeterSettings = preload("res://scenes/metronome_meter_settings.tscn")
const MenuStringSound = preload("res://scripts/menu_string_sound.gd")
const BeatLights = preload("res://scripts/beat_lights.gd")
const Tuner = preload("res://scripts/tuner.gd")
const RecordingReports = preload("res://scripts/recording_reports.gd")
const RecordingSession = preload("res://scripts/recording_session.gd")
const RecordingTrace = preload("res://scripts/recording_trace.gd")
const RECORDING_ERROR_NOTICE_USEC := 6000000
# Full model vectors are recorded once in each take's native .events.jsonl.
const GAME_PITCH_NATIVE_ONLY_FIELDS := ["causal_model.logits"]
const GAME_PITCH_CLOCK_FIELDS := {"input_received_usec": "AudioProbe packet receipt", "received_usec": "game event timestamp after callbacks and before disk writes"}
const JazzBackground = preload("res://scenes/jazz_background_video.tscn")
const BackgroundPlayer = preload("res://scripts/jazz_background.gd")
const UIThemeLibrary = preload("res://scripts/ui_theme_library.gd")
const ThemePackStore = preload("res://scripts/theme_pack_store.gd")
const ExternalUiStyle = preload("res://scripts/external_ui_style.gd")
const UITypography = preload("res://scripts/ui_typography.gd")
const StringBadge = preload("res://scripts/string_badge.gd")
const OpenStringControlSettings = preload("res://scripts/open_string_control_settings.gd")
const ButtonFeedback = preload("res://scripts/ui_button_feedback.gd")
const TransientScrollbars = preload("res://scripts/transient_scrollbars.gd")
const PressMotion = preload("res://scripts/ui_press_motion.gd")
const UISelection = preload("res://scripts/ui_selection.gd")
const GameProgress = preload("res://scenes/game_progress.tscn")
const PreferenceChanges = preload("res://scripts/preference_changes.gd")
const SongMix = preload("res://scripts/song_mix.gd")
const SongPreferences = preload("res://scripts/song_preferences.gd")
const PracticeBars = preload("res://scripts/practice_bars.gd")
const PracticeResultView = preload("res://scripts/practice_result_view.gd")
const SongTransportControls = preload("res://scenes/practice_skip.tscn")
const CalibrationResults = preload("res://scenes/calibration_results.tscn")
const SessionPause = preload("res://scenes/session_pause.tscn")
const HomeLayout = preload("res://scenes/home_menu.tscn")
const NavigationHeader = preload("res://scenes/navigation_header.tscn")
const StableReadout = preload("res://scripts/stable_readout.gd")
const StatusNotice = preload("res://scenes/status_notice.tscn")
const SettingsPage = preload("res://scenes/settings_page.tscn")
const OnboardingGuide = preload("res://scenes/onboarding_guide.tscn")
const ONBOARDING_SONG := "练习/空弦练习/空弦练习.musicxml"
const DEFAULT_SETTINGS_VOLUME := 0.5
const TIMING_TOLERANCE_PRESETS := [80.0, 100.0, 150.0]
const SongLibraryNavigation = preload("res://scenes/song_library_navigation.tscn")
const SongLibraryScene = preload("res://scenes/song_library.tscn")
const BpmSpinBox = preload("res://scripts/bpm_spin_box.gd")
const LibraryFileImport = preload("res://scripts/library_file_import.gd")
const ChartLibrary = preload("res://scripts/chart_library.gd")
const LibraryCatalogIndex := preload("res://scripts/library_catalog_index.gd")
const PREVIEW_DWELL_MSEC := 120
const CollectionCatalog = preload("res://scripts/collection_catalog.gd")
const ScoreIssue = preload("res://scripts/score_issue.gd")
const BackingPreparation = preload("res://scripts/backing_preparation.gd")
const BackingPlayer = preload("res://scripts/backing_player.gd")
const AUDIO_LAB_PATH := "res://scenes/audio_lab.tscn"
const EffectsChain = preload("res://scripts/effects_chain.gd")
const NoiseFloorLearning = preload("res://scripts/noise_floor_learning.gd")
const LabInputReading = preload("res://scripts/lab_input_reading.gd")
const ChordFingerings = preload("res://scripts/chord_fingerings.gd")
const SongDetail = preload("res://scenes/song_detail.tscn")
const ScalePractice := preload("res://scripts/position_scale_practice.gd")
const ScaleKeyRow := preload("res://scripts/scale_key_row.gd")
const SCORE_EDITOR_SHELL_PATH := "res://scenes/score_editor_shell.tscn"
const SCORE_EDITOR_FINGERINGS_PATH := "res://scenes/midi_fingering_panel.tscn"
const SCORE_EDITOR_SESSION_PATH := "res://scripts/score_editor_session.gd"
const SCORE_EDITOR_AUDITION_PATH := "res://scripts/score_editor_audition.gd"
const SCORE_EDITOR_COLLECTIONS_PATH := "res://scripts/score_collection_dialogs.gd"
const Instruments = preload("res://scripts/midi_instruments.gd")
const Career = preload("res://scripts/player_career.gd")
const SongLibraryRow = preload("res://scenes/song_library_row.tscn")
const LibraryActionsScene = preload("res://scenes/song_library_actions.tscn")
const SongLibraryActions = preload("res://scripts/song_library_actions.gd")
const SongLibraryDrag = preload("res://scripts/song_library_drag.gd")
const SongLibraryWindow = preload("res://scripts/song_library_window.gd")
const SongCollectionTitles = preload("res://scripts/song_collection_titles.gd")
const PlayerCareerScene = preload("res://scenes/player_career.tscn")
const PlayerCornerScene = preload("res://scenes/player_corner.tscn")
const UIMessages = preload("res://scripts/ui_messages.gd")
const Locale = preload("res://scripts/ui_locale.gd")
const MusicDisplay = preload("res://scripts/music_display.gd")
const ENGLISH_TEXT = preload("res://locales/en.po")
const CHINESE_TEXT = preload("res://locales/zh_CN.po")
const LANGUAGES := Locale.LANGUAGES
const SONG_FOLDER := "res://songs"
const APP_EXERCISES := {
	"res://songs/练习/空弦练习/空弦练习.musicxml": ["空弦练习", "从一弦到六弦，每根空弦弹四拍，熟悉六根弦的音高与逐弦切换。", "exercise.open_strings.description"],
	"res://songs/热身/爬格子_1234组合_1至12把位/爬格子_1234组合_1至12把位.musicxml": ["爬格子 · 1234组合（1–12把位）", "每根弦依次弹奏 1234、4321、1434、2434，逐把位上移并交替换弦方向，完成 12–15 品后结束。", "exercise.finger_patterns.description"],
}
const NOTATION_MODES := ChartLibrary.NOTATION_MODES
const DEFAULT_SHOW_FRETBOARD := false
const SCORE_SCROLL_MODES := ["fixed", "adaptive"]
const BACKGROUND_VIDEOS := ["jazz_bar", "rehearsal_studio"]
const NOTATION_ORDERS := ["staff_top", "tab_top"]
enum InteractionState { MENU, TESTING, PAUSED, EXIT_CONFIRM }
enum OnboardingStep { DEVICE, STRING_CONTROLS, TUNER, TECHNIQUES, SONG, CALIBRATION, LAB, SETTINGS }
enum AudioLabTab { EFFECTS, CHORDS }
const AUDIO_LAB_TABS := ["effects", "chords"]
const BG := Color("17151a")
const PANEL := Color(0.065, 0.075, 0.095, 0.88)
const LINE := Color(0.56, 0.64, 0.74, 0.28)
const INK := Color("dedfdc")
const MUTED := Color("a9aeb5")
const BLUE := Color("a4bfd9")
const AMBER := Color("d5b286")
const INPUT_CLIP_HOLD_USEC := 1500000
# Largest supported approximate window; earlier saved offsets remain valid.
var probe: GuitarAudioProbe
var feel: GuitarFeelLab
var pages: Dictionary = {}
var current_page := "home"
var _midi_fingering_panel: Control
var _fingering_save_thread: Thread
var _fingering_exit := "score_editor"
var _game_shell: MarginContainer
var _score_shell: PanelContainer
var _score_editor: Node
var _score_workspace: Control
var _score_metadata: Control
var _score_notes: Control
var _score_collections: Node
var _metadata_exit := "score_editor"
var _score_metadata_return := "score_editor"
var _after_editor_close: Callable
var _keep_editor_open_after_close := false
var _editor_trial_preparing := false
var _input_clip_until_usec := 0
var pending_start := false
var pending_game := false
var header: HBoxContainer
var back_button: Button
var home_button: Button
var pause_button: Button
var page_title: Label
var notice: Label
var _status_notice: Control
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
var _input_visuals: InputVisuals
var _missing_display_frames := 0
var _performance_preview: Control
var _adjusting_spectrum := false
var _adjusting_notation := false
var _show_spectrum := true
var _show_input_name := true
var _spectrum_opacity := InputVisuals.DEFAULT_OPACITY
var _spectrum_height := InputVisuals.DEFAULT_HEIGHT
var _spectrum_style := InputVisuals.DEFAULT_STYLE
var _spectrum_position := "bottom"
var notation_mode := "tab"
var notation_order := "staff_top"
var score_scroll_mode := "fixed"
var score_scroll_select: OptionButton
var judgment_style := JudgmentText.DEFAULT_STYLE
var accept_song_notation := true
var hide_staff_string_colors := false
var show_fretboard := DEFAULT_SHOW_FRETBOARD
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
var _calibration_profiles := InputCalibration.new()
var _calibration_result_key := ""
var _applied_result_start := -1
var _gate_dirty := false
var _gate_age := 0.0
var song_list: VBoxContainer
var library_status: Label
var song_info: Label
var song_track_best: Label
var song_info_card: VBoxContainer
var song_track: OptionButton
var song_start: Button
var detail_practice: Control
var pause_practice: Control
var song_transport_controls: HBoxContainer
var previous_note: Button
var skip_note: Button
var _practice_bars: Array[Dictionary] = []
var _practice_first_bar := 1
var _practice_options: Dictionary = {}
var _playing_options: Dictionary = {}
var _pause_snapshot: Dictionary = {}
var _new_track_record := false
var song_track_info: Label
var selected_song: Dictionary = {}
var active_song: Dictionary = {}
var active_track: Dictionary = {}
var navigation: GuitarNoteNavigation
var note_control_enabled := true
var _open_string_pages: Dictionary = {}
var _open_string_settings: Control
var _restart_capture := false
var _capture_chords := false
var _capture_tuning := false
var _capture_extended_guitar := false
# Last start attempt; actual-rate telemetry never rewrites the requested value.
var _capture_rate_requested := 0
var _refresh_devices_pending := false
var _manual_input_uid := ""
const FIRST_INPUT_RESCAN_MS := 5000
const INPUT_RESCAN_MS := 30000
const INPUT_RESCAN_LIMIT := 5
var _input_rescan_due := 0
var _input_rescan_count := 0
var _background_scan := false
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
var library_import_cache_root := ""
var _library_collection := ""
var _library_root_selection := ""
var _song_search: LineEdit
# Set when leaving a player's list and consumed after its layout is visible again.
var _song_list_return: Dictionary = {}
var _library_needs_position := true
var _library_save_timer: Timer
# The editor shares the library screen and keeps its own browsing position.
var _editor_library_search: LineEdit
var _editor_search_restore_path := ""
var _editor_return_page := "home"
var _editor_library_return: Dictionary = {}
var _editor_library_location: Dictionary = {}
var _library_restore_selection := ""
var _library_cache: Dictionary = {}
var _library_localized_songs: Dictionary = {}
var _library_queue: Array[String] = []
var _library_preview_due := 0
var _library_import_thread: Thread
var _library_open_thread: Thread
var _library_open_path := ""
var _library_import_path := ""
var _library_watch_thread: Thread
var _library_index := LibraryCatalogIndex.new()
var _library_watch_request: ChartLibrary.CatalogScan
var _library_watch_stale := false
var _library_force_refresh := false
var _library_catalog: Variant = null
var _library_captions := {}
var _library_collections := {}
var _library_entries: Array[Dictionary] = []
var _library_visible_entries: Array[Dictionary] = []
var _library_visible_indices := {}
var _library_search_titles := {}
var _library_search_locale := ""
var _library_window: Control
var _library_drag: SongLibraryDrag
var _library_actions: SongLibraryActions
var _library_collection_titles: Control
var _library_bests := {}
var _library_rating_rows := {}
var _library_rating_thread: Thread
var _library_rating_stamp := ""
var _library_ratings_dirty := false
var _library_drop_errors: Array[Dictionary] = []
var _library_drop_thread: Thread
var _library_drop_queue: Array[Callable] = []
var _score_picker_destination := ""
var _library_rows: Dictionary[String, Button] = {}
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
var pause_song_title: Label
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
var _press_motion: PressMotion
var _string_buttons: Dictionary[int, Button] = {}
var _exit_pending := false
var _closing_audio := false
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
var recognition_gate := preload("res://scripts/recognition_gate.gd").new()
var effects_editor: Control
var _audio_lab_save_timer: Timer
var _audio_lab_preferences_dirty := false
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
var _onboarding_capture_stopped := false
var _onboarding_scan_due := 0
var _onboarding_device_name := ""
var _onboarding_profile_skipped := false
var _pause_return_focus: Control
var _resume_needs_restart := false
var _restart_when_backing_ready := false
var settings_store_path := "user://app_settings.cfg"
var current_language := "en"
var language_preference := "system"
var language_select: OptionButton
var music_display := MusicDisplay.new()
var _chord_dictionary: Control
var ui_style := "staff"
var ui_font_family := ""
var ui_color_overrides: Dictionary = {}
var ui_style_select: OptionButton
var ui_font_field: LineEdit
var ui_text_scale := 1.0
var ui_text_scale_select: OptionButton
var window_mode := "windowed"
var window_mode_select: OptionButton
var background_video := "jazz_bar"
var _theme_packs := ThemePackStore.new()
var _theme_style_id := "staff"
var _background_playback := "shuffle"
var _external_style: Dictionary = {}
var _external_layout := ExternalUiStyle.new()
var _theme_import_thread: Thread
var _theme_select: OptionButton
var _playback_select: OptionButton
enum TypographyRefresh { NONE, MIXERS, ALL }
var _typography_pending := TypographyRefresh.NONE
var _library_navigation_grid: GridContainer
var ui_color_buttons: Dictionary = {}
var home_menu: VBoxContainer
var _interface_settings := ConfigFile.new()
var _preference_changes := PreferenceChanges.new()
var _language_ready := false
var _library_count := 0
var _library_errors: Array[Dictionary] = []
var recalibrate_button: Button
var diagnostic_record_switch: CheckBox
var _prep_record_song: CheckBox
var _calibration_record_song: CheckBox
var _prep_monitor_switch: CheckBox
var _game_record_song: CheckBox
var _record_next_song := false
var _record_this_song := false
var _record_replay_song := false
var _song_attempt_started := false
var diagnostic_settings_status: Label
var _recording_analysis_dialog: FileDialog
var diagnostic_recordings_folder := "res://recordings"
var _diagnostic_wav_path := ""
var _game_recording: RecordingTrace
var _recording_traces: Dictionary = {}
var _recording_initial_chart: Dictionary = {}
var _recorded_transport_anchor: Dictionary = {}
var _recording_busy := false
var _recording_error_until_usec := 0
var _recording_reports := RecordingReports.new()
var _pending_recording_start := false
var _waiting_recording_path := ""
var _finalized_recordings: Dictionary = {}
var _recording_attempt
var _recording_owners: Dictionary = {}
var _recorded_target_ids: Dictionary = {}
var song_bpm: SpinBox
var song_bpm_reset: Button
var _scale_key_row: ScaleKeyRow
var _scale_practice := ScalePractice.new()
var pause_bpm: SpinBox
var calibration_bpm: SpinBox
var calibration_setup_bpm: SpinBox
var calibration_setup_detail: Control
var calibration_practice: Control
var calibration_score_tabs: TabContainer
var calibration_bpm_reset: Button
var calibration_start: Button
var _selected_bpm := 60.0
var tuner: Control
var jazz_background: Control
var backing_player: GuitarBackingPlayer
var _audio_lab_texture_requests: Array[String] = []
var lab_tabs: TabContainer
var _routing_audio_lab := false
var score_tabs: TabContainer
var score_preview: Control
var _calibration_score_preview: Control
var _fullscreen_score_preview: Control
var _restoring_score_reading := false
var _reading_save_pending := false
var _score_preview_parent: Node
var _score_preview_owner: Node
var _score_reading_view: PanelContainer
var _song_track_parent: Node
var _song_track_owner: Node
var _song_track_style: StringName
var _song_track_height: float
var detail_mixer: GuitarSongTrackMixer
var detail_backing_panel: Control
var pause_mixer: GuitarSongTrackMixer
var pause_track: OptionButton
var _pending_pause_track := -1
var backing_status: Label
var pause_backing_status: Label
var _mix_song_key := ""
var _selected_song_history_id := ""
var _song_mix := SongMix.new()
var _song_preferences := SongPreferences.new()
var _backing_preparation := BackingPreparation.new()
var _backing_ready_key := ""
var _backing_loading_key := ""
var _backing_preview_key := ""
var _backing_preview_alignment: Dictionary = {}
var _backing_error := ""
var _backing_failed_key := ""
var backing_cache_root: String:
	get: return _backing_preparation.cache_root
	set(value): _backing_preparation.cache_root = value
var _backing_alignment: Dictionary = {}
var player_store_root := ""
var career: PlayerCareer
var player_panel: Control
var player_corner: Control
var _player_return_focus: Control
var _pending_profile_import := ""
var _pending_save_conflict_id := ""


func _init() -> void:
	_backing_preparation.finished.connect(_on_backing_preparation_finished)
	_backing_preparation.launch_failed.connect(_on_backing_launch_failed)
	_recording_reports.report_finished.connect(_on_recording_report_finished)
	_recording_reports.archive_finished.connect(_on_recording_archive_finished)


func _create_playback() -> void:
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


func _ready() -> void:
	var starts_in_score_editor := "--score-editor" in OS.get_cmdline_user_args()
	if diagnostic_recordings_folder == "res://recordings" and not AppIdentity.mac_recording_runtime().is_empty():
		diagnostic_recordings_folder = "user://recordings"
	if not starts_in_score_editor:
		if DisplayServer.get_name() != "headless": _backing_preparation.prewarm_tools()
		_warm_audio_lab_textures()
	var fresh_settings := not FileAccess.file_exists(settings_store_path)
	_theme_packs.style_validator = ExternalUiStyle.validate_style
	_theme_packs.load_installed()
	_load_language()
	# The worker only reads the folder and locale. Its deferred result cannot
	# reach the page until _ready returns, so overlap scanning with UI setup.
	if not starts_in_score_editor: _start_library_scan()
	_apply_window_mode()
	if ui_style == "ticket": UIThemeLibrary.PanelGrain.prepare()
	_initialize_career()
	_calibration_profiles.load(calibration_store_path)
	_build_theme()
	feel = Feel.new()
	add_child(feel)
	_create_playback()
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
	probe.problem.connect(_probe_problem)
	probe.pitch_received.connect(feel.handle_pitch)
	probe.public_onset_voice_received.connect(feel.handle_public_onset_voice)
	probe.joint_pitch_set_received.connect(feel.handle_joint_pitch_set)
	probe.score_points_received.connect(feel.handle_score_points)
	probe.pitch_received.connect(_handle_navigation_pitch)
	probe.pitch_received.connect(_on_selected_pitch)
	probe.recording_updated.connect(_on_recording)
	probe.recording_observation.connect(_write_game_event)
	probe.monitor_status_changed.connect(_refresh_monitor_status)
	probe.effects_status_changed.connect(_refresh_effects_status)
	_apply_monitor_effects()
	_connect_performance_signals()
	add_child(probe)
	_show_page("score_editor" if starts_in_score_editor else "home")
	if not career.error.is_empty(): _player_error(career.error)
	_recording_reports.scan_existing(_recordings_path())
	_set_text(get_window(), AppIdentity.DISPLAY_NAME, null, "title")
	_language_ready = true
	resized.connect(_queue_typography)
	get_window().focus_entered.connect(_check_library_changes)
	get_window().files_dropped.connect(_import_dropped_scores)
	if not starts_in_score_editor: _start_onboarding_if_needed(fresh_settings)


func _connect_performance_signals() -> void:
	feel.loop_round_completed.connect(_on_loop_round_completed)
	feel.judged.connect(_on_judged)
	feel.chord_judged.connect(func(event: Dictionary) -> void: _write_game_event("chord_judged", event))
	feel.chord_voice_omitted.connect(_on_chord_voice_omitted)
	feel.completed.connect(_on_performance_completed)
	feel.changed.connect(_update_game)


func _on_performance_completed() -> void:
	_finish_career_attempt("complete")
	if current_page == "game" and not _song_mix.performing_id.is_empty():
		_finish_take_mix()


func _load_language() -> void:
	_interface_settings.load(settings_store_path)
	_preference_changes.loaded(_interface_settings)
	_apply_interface_preferences()


func _save_settings(config: ConfigFile = _interface_settings) -> Error:
	return _preference_changes.save(config, settings_store_path)


func _apply_interface_preferences() -> void:
	var saved_open_string_pages: Variant = _interface_settings.get_value("gameplay", "open_string_pages", {})
	_open_string_pages = {}
	for page: String in OpenStringControlSettings.PAGE_IDS:
		var enabled: Variant = saved_open_string_pages.get(page, true) if saved_open_string_pages is Dictionary else true
		_open_string_pages[page] = enabled if enabled is bool else true
	var default_background := "jazz_bar"
	var saved := str(_interface_settings.get_value("interface", "language", "system"))
	var saved_background := str(_interface_settings.get_value("interface", "background_video", default_background))
	background_video = saved_background if saved_background in BACKGROUND_VIDEOS or _theme_packs.packs.has(saved_background) else default_background
	_load_background_style(str(_interface_settings.get_value("interface", "style", "")))
	_load_background_playback()
	ui_font_family = str(_interface_settings.get_value("interface", "font_family", ""))
	ui_text_scale = clampf(float(_interface_settings.get_value("interface", "text_scale", 1.0)), 1.0, 1.5)
	window_mode = "fullscreen" if str(_interface_settings.get_value("interface", "window_mode", "windowed")) == "fullscreen" else "windowed"
	var saved_notation := str(_interface_settings.get_value("interface", "notation_mode", "tab"))
	var saved_order := str(_interface_settings.get_value("interface", "notation_order", "staff_top"))
	notation_mode = saved_notation if saved_notation in NOTATION_MODES else "tab"
	notation_order = saved_order if saved_order in NOTATION_ORDERS else "staff_top"
	var saved_scroll := str(_interface_settings.get_value("interface", "score_scroll_mode", "fixed"))
	score_scroll_mode = saved_scroll if saved_scroll in SCORE_SCROLL_MODES else "fixed"
	judgment_style = JudgmentText.normalize_style(str(_interface_settings.get_value("interface", "judgment_style", JudgmentText.DEFAULT_STYLE)))
	accept_song_notation = bool(_interface_settings.get_value("interface", "accept_song_notation", true))
	hide_staff_string_colors = bool(_interface_settings.get_value("interface", "hide_staff_string_colors", false))
	show_fretboard = bool(_interface_settings.get_value("interface", "show_fretboard", DEFAULT_SHOW_FRETBOARD))
	_show_spectrum = bool(_interface_settings.get_value("interface", "show_spectrum", true))
	_spectrum_style = str(_interface_settings.get_value("interface", "spectrum_style", InputVisuals.DEFAULT_STYLE))
	if _spectrum_style not in InputVisuals.STYLES: _spectrum_style = InputVisuals.DEFAULT_STYLE
	_spectrum_position = str(_interface_settings.get_value("interface", "spectrum_position", "bottom"))
	if _spectrum_position not in InputVisuals.POSITIONS: _spectrum_position = "bottom"
	_show_input_name = bool(_interface_settings.get_value("interface", "show_input_name", true))
	_spectrum_opacity = clampi(int(_interface_settings.get_value("interface", "spectrum_opacity", InputVisuals.DEFAULT_OPACITY)), 0, 100)
	_spectrum_height = clampi(int(_interface_settings.get_value("interface", "spectrum_height", InputVisuals.DEFAULT_HEIGHT)),
		InputVisuals.MIN_HEIGHT, InputVisuals.MAX_HEIGHT)
	language_preference = Locale.resolve(saved, "system")
	current_language = Locale.resolve(OS.get_locale()) if language_preference == "system" else language_preference
	var note_system := str(_interface_settings.get_value("interface", "note_system", "letters"))
	var accidentals := str(_interface_settings.get_value("interface", "accidentals", "symbols"))
	music_display.note_system = note_system if note_system in MusicDisplay.NOTE_SYSTEMS else "letters"
	music_display.accidentals = accidentals if accidentals in MusicDisplay.ACCIDENTALS else "symbols"
	TranslationServer.set_locale(current_language)


func set_language(locale: String) -> void:
	var preference := Locale.resolve(locale, "system") if locale != "system" else locale
	if preference == "system" and locale != "system": return
	if preference == language_preference: return
	language_preference = preference
	_interface_settings.set_value("interface", "language", language_preference)
	if _save_settings() != OK:
		push_warning("Could not save interface language preference.")
	var selected := Locale.resolve(OS.get_locale()) if preference == "system" else preference
	if selected != current_language:
		current_language = selected
		theme.default_font = _ui_system_font()
		tuner.set_ui_font(theme.default_font)
		game_highway.set_ui_font(theme.default_font)
		TranslationServer.set_locale(current_language)
	_refresh_localized_ui()


func _notification(what: int) -> void:
	if what == NOTIFICATION_TRANSLATION_CHANGED and _language_ready:
		_refresh_localized_ui()
	elif what == NOTIFICATION_WM_CLOSE_REQUEST and current_page == "midi_fingering":
		_request_fingering_exit("quit")
	elif what == NOTIFICATION_WM_CLOSE_REQUEST and current_page in ["score_editor_metadata", "score_editor_notes"]:
		_request_editor_form_exit("quit")
	elif what == NOTIFICATION_WM_CLOSE_REQUEST and is_instance_valid(backing_player) and backing_player.needs_playback_drain():
		get_tree().auto_accept_quit = false
		_exit_application()


func _set_text(target: Object, source: String, values: Variant = null, property := "text") -> void:
	if target == notice and property == "text": notice.remove_meta("probe_status")
	var changed := UIMessages.apply(target, source, values, property)
	if changed and property == "text" and target is Button and target.is_inside_tree():
		_fit_button_width(target)
		if target.has_node("_StateFeedback"): _style_action_button(target)


# The scene declares the string. Page state controls when it can activate the button.
func _enable_menu_string(button: Button, enabled := true) -> void:
	var number := int(button.get_meta("menu_string", 0)) if enabled else 0
	if number == int(button.get_meta("string_shortcut", 0)): return
	_set_string_badge(button, number)
	if button.is_inside_tree():
		_fit_button_width(button)
		_style_action_button(button)


func _set_string_badge(button: Button, number: int) -> void:
	var badge := button.get_node_or_null("StringBadge") as StringBadge
	if number <= 0:
		if badge != null: badge.hide_on_button()
		if button.has_meta("string_shortcut"): button.remove_meta("string_shortcut")
		if button.has_meta("unbound_icon"): button.icon = button.get_meta("unbound_icon")
		return
	button.set_meta("string_shortcut", number)
	if badge == null:
		badge = StringBadge.new()
		badge.name = "StringBadge"
		button.add_child(badge)
		button.resized.connect(badge.position_in_button)
	badge.show_on_button(number, ui_style, is_instance_valid(home_menu) and button.get_parent() == home_menu)


func _set_item_text(option: OptionButton, index: int, source: String, values: Variant = null) -> void:
	UIMessages.apply_item(option, index, source, values)
	if option.is_inside_tree(): _fit_button_width(option)


func _english_text(source: String, values: Variant = null, context := &"") -> String:
	var translated := String(ENGLISH_TEXT.get_message(source, context))
	if translated.is_empty(): translated = source
	return Locale.render(translated, values)


func _width_captions(source: String, values: Variant = null, context := &"") -> Array[String]:
	var chinese := String(CHINESE_TEXT.get_message(source, context))
	return [_english_text(source, values, context), Locale.render(chinese if not chinese.is_empty() else source, values),
		Locale.render(String(tr(source, context)), values)]


func _button_captions(button: Button) -> Array[String]:
	var captions: Array[String] = []
	if button is OptionButton:
		if button == song_track:
			for index in range(button.item_count):
				var track: Dictionary = button.get_item_metadata(index)
				if _is_generic_guitar_track(track):
					captions.append(_practice_track_caption(track))
					var guitar_name := Instruments.part_name_source(track)
					captions.append_array(_width_captions(guitar_name))
					continue
				var track_name := Instruments.part_name_source(track)
				var english_name := _english_text(track_name)
				if str(selected_song.get("format", "")) in ["guitar_pro", "musicxml", "midi"]:
					var instrument_key := Instruments.source_name(track)
					captions.append(track_name + " · " + instrument_key)
					captions.append(english_name + " · " + _english_text(instrument_key))
					captions.append(_practice_track_caption(track))
					continue
				var suffix := "" if bool(track.get("playable", false)) else "（暂不支持）"
				captions.append(track_name + suffix)
				captions.append(english_name + _english_text(suffix))
				captions.append(_practice_track_caption(track))
			return captions
		var items: Dictionary = button.get_meta("i18n_items", {})
		for index in range(button.item_count):
			var item_entry: Dictionary = items.get(index, {"source": button.get_item_text(index), "values": null})
			var item_source := str(item_entry["source"])
			var item_values: Variant = item_entry["values"]
			captions.append_array(_width_captions(item_source, item_values))
		return captions
	if button.has_meta("song"):
		var song: Dictionary = button.get_meta("song")
		var canonical := _song_title(song, false)
		var english_info := ChartLibrary.localized_metadata(song, "en")
		var english_title := str(english_info.get("title", _english_text(canonical) if _is_bundled_song(song) else canonical))
		return [_song_row_caption(song, canonical, ""), _song_row_caption(song, english_title, "en"),
			_song_row_caption(song, _song_title(song), _song_metadata_locale())]
	var entry: Dictionary = button.get_meta("i18n_text", {"source": button.text, "values": null})
	var source := str(entry["source"])
	var values: Variant = entry["values"]
	var context := StringName(button.get_meta("caption_context", &""))
	captions.assign(_width_captions(source, values, context))
	for variant: String in button.get_meta("layout_caption_variants", []):
		captions.append_array(_width_captions(variant, null, context))
	return captions


func _button_width(button: Button) -> float:
	if button.get_parent() == home_menu and ui_style == "vinyl": return ceilf(260.0 * home_menu.reference_scale())
	var font := button.get_theme_font("font")
	var font_size := button.get_theme_font_size("font_size")
	var text_width := 0.0
	for caption in _button_captions(button):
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


func _fit_button_width(candidate: Variant) -> void:
	if not is_instance_valid(candidate): return
	var button := candidate as Button
	if button == null or button.is_queued_for_deletion(): return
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
		if ui_style == "external" and bool(button.get_meta("layout_owned_width", false)): continue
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


func _refresh_tab_titles() -> void:
	for tabs: TabContainer in [score_tabs, calibration_score_tabs]:
		if not is_instance_valid(tabs): continue
		for i in tabs.get_tab_count():
			tabs.set_tab_title(i, tr(str(tabs.get_tab_control(i).name)))


func _refresh_localized_ui() -> void:
	_refresh_tab_titles()
	_sync_input_settings()
	_sync_notation_size()
	_sync_scale_key_row()
	UIMessages.refresh_tree(self)
	_set_text(get_window(), AppIdentity.DISPLAY_NAME, null, "title")
	if is_instance_valid(language_select):
		language_select.select(LANGUAGES.size() if language_preference == "system" else LANGUAGES.keys().find(language_preference))
		_refresh_music_display()
	_refresh_library_captions()
	if is_instance_valid(_song_search) and not _is_editor_library(): _filter_song_list()
	_update_library_status()
	_refresh_library_preview_text()
	if current_page == "songs" and not _library_collection.is_empty():
		_set_text(page_title, "%s", _collection_display_name(_library_collection))
	elif current_page == "game":
		_update_page_title()
	_sync_onboarding_guide()
	if not selected_song.is_empty():
		_refresh_track_captions()
		_update_song_info()
	_update_calibration_info()
	if is_instance_valid(probe):
		_set_text(settings_capture, "停止采集" if probe.state == "running" else ("重新连接" if probe.can_retry_capture() else "启动采集"))
		_refresh_input_labels(probe.last_frame, false)
		if notice.get_meta("probe_status", false): _show_probe_status(probe.state_detail)
	_update_game()
	_sync_header_shortcuts()
	if is_instance_valid(output_settings): output_settings.refresh_translation()
	if is_instance_valid(settings_view): settings_view.refresh_translation()
	if is_instance_valid(about_view): about_view.refresh_translation()
	_sync_mixer_tracks()
	_update_backing_status()
	_update_calibration_controls()
	_style_home_typography()
	_apply_typography()
	_refresh_player_ui(false)
	game_highway.queue_redraw()


func _song_metadata_locale() -> String:
	return OS.get_locale() if language_preference == "system" else current_language


func _song_title(song: Dictionary, localized := true) -> String:
	var metadata: Dictionary = song.get("metadata", {})
	if localized and metadata.has("translations"):
		var translated := ChartLibrary.translated_fields(song, _song_metadata_locale())
		if translated.has("title"): return translated.title
	if metadata.has("title"):
		var exercise: Array = APP_EXERCISES.get(AppIdentity.project_path(str(song.get("path", ""))), [])
		var metadata_title: String = metadata.title
		return tr(metadata_title) if localized and not exercise.is_empty() and metadata_title == exercise[0] else metadata_title
	var title := str(song.get("title", "曲目信息"))
	return tr(title) if localized and _is_bundled_song(song) else title


func _score_display_song(song: Dictionary) -> Dictionary:
	var displayed := song.duplicate()
	var info := ChartLibrary.localized_metadata(song, _song_metadata_locale())
	displayed["title"] = _song_title(song)
	for field: String in ["subtitle", "artist", "album"]:
		if info.has(field): displayed[field] = info[field]
	if info.has("author"): displayed["composer"] = info.author
	return displayed


func _is_bundled_song(song: Dictionary) -> bool:
	var path := AppIdentity.project_path(str(song.get("path", "")))
	return APP_EXERCISES.has(path)


func _song_row_caption(song: Dictionary, title: String, locale: String) -> String:
	var author := str(ChartLibrary.song_info(song, {}, locale).get("author", ""))
	return title if author.is_empty() else title + "\n" + author


func _collection_display_name(path: String, entry := {}) -> String:
	if entry.is_empty() and _library_catalog != null:
		for collection: Dictionary in _library_catalog:
			if collection.kind == "collection" and collection.path == path:
				entry = collection
				break
	if entry.is_empty(): entry = {"metadata": ChartLibrary.collection_metadata(path)}
	return str(ChartLibrary.localized_metadata(entry, _song_metadata_locale()).get("title", path.get_file()))


func _refresh_library_captions(only_button: Button = null, previous_titles: Dictionary = {}) -> void:
	if not is_instance_valid(song_list): return
	if only_button == null:
		_library_bests.clear()
	if only_button == null and career != null:
		for record: Dictionary in career.active_stats().best_by_song:
			_library_bests[str(record.song_id)] = Career.primary_rating(record)
		_library_ratings_dirty = not _library_bests.is_empty()
	var accent: Color = _ui_colors().accent
	for child: Button in ([only_button] if only_button != null else _library_rows.values()):
		var best_result := child.get_node_or_null("BestResult") as Label
		if best_result != null:
			best_result.visible = child.get_meta("entry", {}).get("kind", "") == "song"
			var path := str(child.get_meta("entry", {}).get("path", ""))
			var badge: Dictionary = _library_rating_rows.get(path, {})
			var song_id := str(child.get_meta("song_id", badge.get("id", "")))
			var rating := float(_library_bests.get(song_id, -1.0))
			var loaded: Dictionary = child.get_meta("song", badge.get("song", {}))
			if career != null and loaded.has("_track_song_origins"):
				rating = _edited_song_library_rating(loaded, song_id)
			var caption := Locale.percent(rating, 1) if rating >= 0.0 else "—"
			if best_result.text != caption: best_result.text = caption
			if best_result.get_theme_color("font_color") != accent:
				best_result.add_theme_color_override("font_color", accent)
		if child.has_meta("song"):
			var song: Dictionary = child.get_meta("song")
			_set_library_caption(child, _song_row_caption(song, _song_title(song), _song_metadata_locale()))
		elif child.get_meta("entry", {}).get("kind", "") == "collection":
			var entry: Dictionary = child.get_meta("entry")
			_set_library_caption(child, "%s\n%s" % [_collection_display_name(entry.path, entry), Locale.count("library.collection_tracks", entry.files.size())])
		else:
			var entry: Dictionary = child.get_meta("entry")
			var indexed: Dictionary = _library_captions.get(entry.path, {})
			var text := str(previous_titles.get(entry.path, entry.title))
			if not indexed.is_empty(): text = _song_row_caption(indexed, _song_title(indexed), _song_metadata_locale())
			_set_library_caption(child, ScalePractice.legacy_caption(text, _song_metadata_locale()))


func _set_library_caption(button: Button, text: String) -> void:
	if not button.has_meta("library_virtual_row"):
		_set_text(button, "%s", text)
		return
	UIMessages.apply(button, "%s", text)
	var feedback := button.get_node_or_null("_StateFeedback") as ButtonFeedback
	if feedback != null: feedback.refresh_caption()


func _edited_song_library_rating(song: Dictionary, song_id: String) -> float:
	# Only surviving parts can lend a record to the revised library row.
	# An old record without a track still belongs to its actual song version.
	var best := career.best_track_rating(song_id, "", [], "library")
	var tracks: Array = song.get("tracks", [])
	for index in tracks.size():
		var track: Dictionary = tracks[index]
		var origin := ChartLibrary.track_song_id(song, track, song_id)
		var key := ChartLibrary.record_track_id(song, track)
		best = maxf(best, career.best_track_rating(origin, key, _unique_track_names_in(tracks, track, index), "library"))
	return best


func _is_generic_guitar_track(track: Dictionary) -> bool:
	# A generic part name identifies the playable instrument; its backing GM
	# timbre does not restrict the guitar the player uses. Keep authored names.
	return Instruments.is_guitar_track(track) \
		and int(track.get("name_channel_number", 0)) == 0 \
		and Instruments.part_name_source(track) in ["吉他", "吉他1", "吉他2"]


func _practice_track_name(song: Dictionary, track: Dictionary) -> String:
	var track_name := Instruments.part_name(track)
	return tr(track_name) if _is_bundled_song(song) else track_name


func _practice_track_caption(track: Dictionary) -> String:
	if _is_generic_guitar_track(track): return Instruments.part_name(track)
	var track_name := _practice_track_name(selected_song, track)
	if str(selected_song.get("format", "")) in ["guitar_pro", "musicxml", "midi"]:
		var instrument := Instruments.track_name(track)
		if track_name == instrument and not track.get("playable", false): return track_name
		return Locale.message("%s · %s", [track_name, instrument])
	return Locale.message("%s%s", [track_name, "" if bool(track.get("playable", false)) else tr("（暂不支持）")])


func _refresh_track_captions() -> void:
	_refresh_practice_track_labels(song_track.get_popup().visible)
	if is_instance_valid(pause_track) and pause_track.is_visible_in_tree():
		_refresh_practice_track_labels(pause_track.get_popup().visible, pause_track)
	_refresh_score_preview()


func _refresh_score_preview() -> void:
	var track := _selected_song_track()
	var loading := current_page == "song_detail" and _chart_load_thread != null \
		and _needs_chart_load(track) and _chart_key(track) != _chart_failed_key
	if loading: track = {}
	score_preview.set_score_loading(loading)
	if not track.is_empty():
		# Practice tempo and translated titles belong only to the preview.
		track = track.duplicate()
		track["score_bpm"] = track.get("score_bpm", track.get("bpm", 60))
		track["bpm"] = _selected_bpm
	var song := _score_display_song(selected_song)
	if _is_bundled_song(song) and track.has("name"): track["name"] = tr(str(track["name"]))
	score_preview.set_score(song, track, false, _practice_first_bar - 1 if _practice_first_bar > 1 else -1)


func _process(delta: float) -> void:
	_poll_onboarding_input()
	if _input_rescan_due > 0: _poll_input_recovery(Time.get_ticks_msec())
	_poll_recording_traces()
	_poll_midi_fingering_save()
	_poll_library_drop()
	_poll_library_import()
	if current_page == "song_detail" and _scale_practice.pending() and interaction_state == InteractionState.MENU:
		_poll_scale_key()
	_poll_library_ratings()
	_poll_chart_load()
	if _library_watch_request != null and current_page in ["game", "calibration"]:
		_library_watch_request.cancel()
		_library_watch_request = null
	_poll_library_watch()
	_library_watch_age += delta
	if _library_watch_age >= (4.0 if not _library_captions.is_empty() else 1.0) and current_page in ["home", "songs", "song_detail"]:
		_library_watch_age = 0.0
		_check_library_changes()
	_poll_backing_preparation()
	if backing_player.mix_preview_active or not backing_player.preview_track_id.is_empty():
		var mixer := detail_mixer if current_page == "song_detail" else pause_mixer
		backing_player.update_preview_meter(mixer.set_meter_levels if mixer.is_visible_in_tree() else Callable())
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
			_record_this_song = false
			_set_interaction_state(InteractionState.MENU)
	_update_recording_analysis_status()
	navigation.enabled = _note_navigation_ready()
	if pause_overlay.visible: _update_pause_actions()
	pause_button.disabled = current_page in ["game", "calibration"] and (
		not feel.capture_active or feel.calibrating or not feel.follow_active)


func _input(event: InputEvent) -> void:
	if event is InputEventKey:
		var entry := get_viewport().gui_get_focus_owner()
		if entry is TextEdit and entry.has_meta("song_memo"): return
		if entry is LineEdit and entry.has_meta("mixer_gain_input"): return
	if not event is InputEventKey or not event.pressed or event.echo: return
	if is_instance_valid(_recording_analysis_dialog) and _recording_analysis_dialog.visible: return
	if is_instance_valid(player_panel) and player_panel.visible: return
	if is_instance_valid(effects_editor) and effects_editor.has_open_dialog(): return
	var escape: bool = event.keycode == KEY_ESCAPE or event.physical_keycode == KEY_ESCAPE
	var space: bool = event.keycode == KEY_SPACE or event.physical_keycode == KEY_SPACE
	if is_instance_valid(_library_actions) and _library_actions.enabled:
		if _library_actions.has_popup(): return
		if not _library_drag.is_dragging() and not get_viewport().gui_get_focus_owner() is LineEdit:
			if event.is_command_or_control_pressed() and event.keycode == KEY_A:
				_library_actions.select_all()
				get_viewport().set_input_as_handled()
				return
			if escape and _library_actions.clear_selection():
				get_viewport().set_input_as_handled()
				return
	if _fullscreen_score_preview != null:
		if escape:
			_close_score_fullscreen()
			get_viewport().set_input_as_handled()
		return
	if current_page == "song_detail" and interaction_state == InteractionState.MENU and ScaleKeyRow.is_reset_shortcut(event) \
			and _scale_key_row.is_visible_in_tree() and not _onboarding_visible():
		var focus := get_viewport().gui_get_focus_owner()
		if focus is LineEdit or focus is TextEdit: return
		_scale_key_row.reset_to_default()
		get_viewport().set_input_as_handled()
		return
	if current_page in ["score_editor", "score_editor_notes"]:
		var collection_dialog_open: bool = is_instance_valid(_score_collections) and _score_collections.has_open_dialog()
		var notes_open := current_page == "score_editor_notes"
		if not _score_editor.has_open_dialog() and not _score_workspace.has_preview_dialog() and not collection_dialog_open \
				and (not notes_open or not _score_notes.has_open_dialog()):
			if escape:
				if not notes_open or not _score_notes.cancel_surface_action(): _go_back()
				get_viewport().set_input_as_handled()
			elif _score_workspace.handle_file_shortcut(event):
				get_viewport().set_input_as_handled()
		return
	if _is_editor_library():
		var collection_dialog_open: bool = is_instance_valid(_score_collections) and _score_collections.has_open_dialog()
		if not _score_picker_destination.is_empty() or collection_dialog_open: return
		if event.is_command_or_control_pressed() and event.keycode == KEY_F:
			_editor_library_search.grab_focus()
			_editor_library_search.select_all()
			get_viewport().set_input_as_handled()
		elif event.keycode in [KEY_DOWN, KEY_UP] and (_editor_library_search.has_focus() or get_viewport().gui_get_focus_owner() == library_primary):
			_move_library_selection(1 if event.keycode == KEY_DOWN else -1)
			get_viewport().set_input_as_handled()
		elif escape:
			if not _editor_library_search.text.is_empty():
				_editor_library_search.clear()
				_editor_search_changed("")
			else: _go_back()
			get_viewport().set_input_as_handled()
		return
	if current_page == "midi_fingering":
		if escape and not _midi_fingering_panel.has_open_dialog():
			_request_fingering_exit("score_editor")
			get_viewport().set_input_as_handled()
		return
	if current_page == "score_editor_metadata":
		if escape and not _active_editor_form().has_open_dialog():
			_request_editor_form_exit("score_editor")
			get_viewport().set_input_as_handled()
		return
	if interaction_state == InteractionState.EXIT_CONFIRM:
		if escape:
			_cancel_exit()
			if interaction_state != InteractionState.EXIT_CONFIRM and is_instance_valid(menu_string_sound): menu_string_sound.play_soft()
		else: return
		get_viewport().set_input_as_handled()
		return
	if current_page == "songs" and is_instance_valid(_library_window) and is_instance_valid(library_primary) \
			and get_viewport().gui_get_focus_owner() == library_primary and event.keycode in [KEY_DOWN, KEY_UP]:
		_move_library_selection(1 if event.keycode == KEY_DOWN else -1)
		get_viewport().set_input_as_handled()
		return
	if not escape and not space: return
	if current_page == "home": return
	var paused := interaction_state == InteractionState.PAUSED
	if space and not paused:
		if current_page not in ["game", "calibration", "latency", "tuner"]: return
		if current_page == "latency" and get_viewport().gui_get_focus_owner() is LineEdit:
			return # Allow spaces while entering a chord name.
	if current_page == "game" and feel.phase == "complete":
		get_viewport().set_input_as_handled()
		return
	var previous_state := interaction_state
	if paused: _continue_session()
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


func _ui_system_font() -> SystemFont:
	return Locale.ui_font(current_language, ui_font_family)


func _build_theme() -> void:
	theme = UIThemeLibrary.build_theme(ui_style, _ui_system_font(), _current_palette_overrides())
	if not _external_style.is_empty(): ExternalUiStyle.apply_to_theme(theme, _external_style)


func _load_ui_colors() -> void:
	ui_color_overrides = {}
	var section := _theme_color_section()
	for role in ["ink", "accent", "panel"]:
		if _interface_settings.has_section_key(section, role):
			var value: Variant = _interface_settings.get_value(section, role)
			if value is Color: ui_color_overrides[role] = value


func _ui_colors() -> Dictionary:
	return UIThemeLibrary.resolved_palette(ui_style, _current_palette_overrides())


func _current_palette_overrides() -> Dictionary:
	return ExternalUiStyle.palette(_external_style).merged(ui_color_overrides, true)


func _theme_color_section() -> String:
	return "ui_colors_" + (ui_style if _external_style.is_empty() else background_video + "/" + _theme_style_id)


func _load_background_style(legacy_style := "") -> void:
	var saved := str(_interface_settings.get_value("interface", "style_" + background_video, legacy_style))
	if background_video == "rehearsal_studio" and saved == "skylight": saved = "pedalboard"
	var pack: Dictionary = _theme_packs.packs.get(background_video, {})
	var default_id: String = UIThemeLibrary.BACKGROUND_STYLES[background_video].default if pack.is_empty() else pack.default_style
	var choices := _theme_style_choices()
	_select_theme_style(saved if choices.has(saved) else default_id)


func _theme_style_choices() -> Dictionary:
	var choices := {}
	if background_video in BACKGROUND_VIDEOS:
		for style_id: String in UIThemeLibrary.BACKGROUND_STYLES[background_video].choices:
			choices[style_id] = UIThemeLibrary.STYLE_CAPTIONS[style_id]
	else:
		for style: Dictionary in _theme_packs.packs[background_video].styles:
			choices[style.id] = style.name
	return choices


func _select_theme_style(style_id: String) -> void:
	_theme_style_id = style_id
	_external_style = {}
	ui_style = style_id
	if background_video not in BACKGROUND_VIDEOS:
		var pack: Dictionary = _theme_packs.packs[background_video]
		for style: Dictionary in pack.styles:
			if style.id != style_id: continue
			var prepared := ExternalUiStyle.prepare(style, pack.asset_root)
			if prepared.ok:
				_external_style = prepared.style
			else:
				push_warning(str(prepared.error))
			break
		ui_style = "external"
	_load_ui_colors()


func _remember_background_style() -> void:
	_interface_settings.set_value("interface", "style_" + background_video, _theme_style_id)


func _refresh_style_options() -> void:
	ui_style_select.clear()
	ui_style_select.remove_meta("i18n_items")
	var choices := _theme_style_choices()
	for style_id: String in choices:
		_add_theme_option(ui_style_select, style_id, choices[style_id], background_video in BACKGROUND_VIDEOS, _theme_style_id)


func set_ui_style(style_id: String) -> void:
	if not _theme_style_choices().has(style_id): return
	_select_theme_style(style_id)
	_remember_background_style()
	if _save_settings() != OK:
		push_warning("Could not save interface style preference.")
	_apply_ui_theme()


func set_ui_color(role: String, color: Color) -> void:
	if role not in ["ink", "accent", "panel"]: return
	ui_color_overrides[role] = color
	_interface_settings.set_value(_theme_color_section(), role, color)
	if _save_settings() != OK:
		push_warning("Could not save interface colors.")
	_apply_ui_theme()


func reset_ui_colors() -> void:
	var section := _theme_color_section()
	for role in ["ink", "accent", "panel"]:
		if _interface_settings.has_section_key(section, role):
			_interface_settings.erase_section_key(section, role)
	ui_color_overrides = {}
	if _save_settings() != OK:
		push_warning("Could not save interface colors.")
	_apply_ui_theme()


func set_ui_font_family(family: String) -> void:
	ui_font_family = family.strip_edges()
	_interface_settings.set_value("interface", "font_family", ui_font_family)
	if _save_settings() != OK:
		push_warning("Could not save interface font preference.")
	_apply_ui_theme()


func set_ui_text_scale(value: float) -> void:
	ui_text_scale = clampf(value, 1.0, 1.5) if is_finite(value) else 1.0
	_interface_settings.set_value("interface", "text_scale", ui_text_scale)
	if _save_settings() != OK: push_warning("Could not save text size preference.")
	if is_instance_valid(ui_text_scale_select):
		ui_text_scale_select.select(UITypography.USER_SCALES.find(ui_text_scale) if ui_text_scale in UITypography.USER_SCALES else 0)
	_apply_typography()
	if _onboarding_visible(): _sync_onboarding_guide()


func set_window_mode(mode: String) -> void:
	window_mode = "fullscreen" if mode == "fullscreen" else "windowed"
	_interface_settings.set_value("interface", "window_mode", window_mode)
	if _save_settings() != OK:
		push_warning("Could not save window mode preference.")
	if is_instance_valid(window_mode_select): window_mode_select.select(1 if window_mode == "fullscreen" else 0)
	_apply_window_mode()


func _apply_window_mode() -> void:
	# Windowed keeps the existing maximized-window default; fullscreen uses
	# the platform's regular fullscreen mode rather than exclusive fullscreen.
	get_window().mode = Window.MODE_FULLSCREEN if window_mode == "fullscreen" else Window.MODE_MAXIMIZED


func _on_background_video_selected(index: int) -> void:
	if index < 0 or index >= _theme_select.item_count: return
	var choice := str(_theme_select.get_item_metadata(index))
	if choice != background_video: _activate_theme_pack(choice)


func _activate_theme_pack(id: String, reload := false) -> void:
	_remember_background_style()
	background_video = id
	_load_background_style()
	_load_staff_colors()
	_load_background_playback()
	_refresh_theme_pack_controls()
	_apply_background_playback(reload)
	_interface_settings.set_value("interface", "background_video", background_video)
	if _save_settings() != OK:
		push_warning("Could not save theme pack preference.")
	_apply_ui_theme()


func _add_theme_option(option: OptionButton, id: String, caption: String, translated: bool, selected: String) -> void:
	var index := option.item_count
	option.add_item(caption)
	option.set_item_metadata(index, id)
	if translated: _set_item_text(option, index, caption)
	if id == selected: option.select(index)


func _refresh_theme_pack_controls() -> void:
	_theme_select.clear()
	_theme_select.remove_meta("i18n_items")
	_add_theme_option(_theme_select, "jazz_bar", "爵士酒吧", true, background_video)
	_add_theme_option(_theme_select, "rehearsal_studio", "排练棚", true, background_video)
	var installed := _theme_packs.packs.keys()
	installed.sort()
	for id: String in installed:
		_add_theme_option(_theme_select, id, _theme_packs.packs[id].name, false, background_video)
	_refresh_style_options()
	_refresh_background_playback_options()


func _theme_videos() -> Array:
	if background_video == "rehearsal_studio":
		var videos := []
		for path: String in BackgroundPlayer.REHEARSAL_CLIPS:
			videos.append({"file": path.get_file(), "path": path, "name": ""})
		return videos
	return _theme_packs.packs.get(background_video, {}).get("videos", [])


func _load_background_playback() -> void:
	var saved := str(_interface_settings.get_value("interface", "playback_" + background_video, "shuffle"))
	_background_playback = "shuffle"
	if saved in ["shuffle", "sequential"]:
		_background_playback = saved
		return
	for video: Dictionary in _theme_videos():
		if saved == "video:" + str(video.file):
			_background_playback = saved
			return


func _refresh_background_playback_options() -> void:
	var videos := _theme_videos()
	_playback_select.get_parent().visible = videos.size() > 1
	_playback_select.clear()
	_playback_select.remove_meta("i18n_items")
	if videos.size() < 2: return
	_add_theme_option(_playback_select, "shuffle", "随机播放", true, _background_playback)
	_add_theme_option(_playback_select, "sequential", "按顺序播放", true, _background_playback)
	for video: Dictionary in videos:
		var id := "video:" + str(video.file)
		var caption := str(video.name)
		_add_theme_option(_playback_select, id, caption if not caption.is_empty() else str(video.file).get_file(), false, _background_playback)
		if background_video == "rehearsal_studio":
			_set_item_text(_playback_select, _playback_select.item_count - 1, "视频 %d", _playback_select.item_count - 2)


func _on_background_playback_selected(index: int) -> void:
	_background_playback = str(_playback_select.get_item_metadata(index))
	_interface_settings.set_value("interface", "playback_" + background_video, _background_playback)
	if _save_settings() != OK:
		push_warning("Could not save background playback preference.")
	_apply_background_playback()


func _apply_background_playback(reload := false) -> void:
	var clips: Array[String] = []
	var single := _background_playback.begins_with("video:")
	for video: Dictionary in _theme_videos():
		if not single or _background_playback == "video:" + str(video.file): clips.append(video.path)
	jazz_background.set_background_choice(background_video, clips, "single" if single else _background_playback, reload)


func _open_theme_pack_picker() -> void:
	var dialog: FileDialog = settings_view.get_node("%ThemePackFile")
	dialog.popup_centered_ratio(0.60)


func _import_theme_pack(path: String) -> void:
	if _theme_import_thread != null: return
	var button: Button = settings_view.get_node("%ImportThemePack")
	button.disabled = true
	_set_text(settings_view.get_node("%ThemePackStatus"), "正在导入主题包…")
	_theme_import_thread = Thread.new()
	if _theme_import_thread.start(_install_theme_archive.bind(path, _theme_packs.root_path)) != OK:
		_theme_import_thread = null
		_finish_theme_import({"ok": false, "error": ThemePackStore.ERROR_INSTALL}, {})


func _install_theme_archive(path: String, install_root: String) -> void:
	var installer := ThemePackStore.new()
	installer.root_path = install_root
	installer.style_validator = ExternalUiStyle.validate_style
	var result := installer.import_zip(path)
	_finish_theme_import.call_deferred(result, installer.packs.get(result.get("id", ""), {}))


func _finish_theme_import(result: Dictionary, pack: Dictionary) -> void:
	if _theme_import_thread != null:
		_theme_import_thread.wait_to_finish()
		_theme_import_thread = null
	settings_view.get_node("%ImportThemePack").disabled = false
	var status: Label = settings_view.get_node("%ThemePackStatus")
	if not result.ok:
		_set_text(status, result.error)
		return
	_theme_packs.packs[pack.id] = pack
	_activate_theme_pack(pack.id, pack.id == background_video)
	var layout_error := ExternalUiStyle.validate_layout(self, _external_style)
	if layout_error.is_empty(): _set_text(status, "已导入：%s", pack.name)
	else: _set_text(status, layout_error)


func _role_size(role: String) -> int:
	return UITypography.size(StringName(role), get_viewport_rect().size, ui_text_scale)


func _queue_typography(scope := TypographyRefresh.ALL) -> void:
	if _typography_pending == TypographyRefresh.NONE:
		_flush_typography.call_deferred()
	if _typography_pending != TypographyRefresh.ALL:
		_typography_pending = scope


func _flush_typography() -> void:
	if _typography_pending == TypographyRefresh.ALL:
		_apply_typography()
	elif _typography_pending == TypographyRefresh.MIXERS:
		_typography_pending = TypographyRefresh.NONE
		for mixer in [detail_mixer, pause_mixer]:
			_apply_font_roles(mixer)
			_refresh_button_widths(mixer)


func _apply_typography() -> void:
	_typography_pending = TypographyRefresh.NONE
	var caption_size := _role_size("caption")
	for variation: StringName in [&"ChordLabel", &"ChordLink", &"TooltipLabel"]:
		if theme.get_font_size("font_size", variation) != caption_size:
			theme.set_font_size("font_size", variation, caption_size)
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
		var bar := _library_navigation_grid.get_parent() as HBoxContainer
		var available := bar.size.x
		var columns := clampi(floori((available + 12.0) / maxf(widest + 12.0, 1.0)), 1, 3)
		_library_navigation_grid.columns = columns


func _apply_font_roles(node: Node) -> void:
	if node.has_meta("font_role") and node is Control:
		var role := str(node.get_meta("font_role"))
		if node == song_track and node.theme_type_variation == &"ScorePreviewTrack": role = "caption"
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
			if node.name == "Value" and not node.get_meta("layout_owned_width", false):
				node.custom_minimum_size.x = ceilf(node.get_theme_font("font").get_string_size("100%", HORIZONTAL_ALIGNMENT_LEFT, -1, role_size).x) + 4
		elif node is OptionButton:
			node.get_popup().add_theme_font_size_override("font_size", role_size)
			if node == ui_text_scale_select: node.custom_minimum_size.x = _button_width(node)
			if node == ui_style_select and ui_style != "external": node.custom_minimum_size.x = maxf(235.0, _button_width(node))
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
	_external_layout.restore_layout()
	if rebuild: _build_theme()
	_apply_ui_colors(self)
	_sync_scale_key_row()
	if is_instance_valid(_score_shell): _style_score_editor_shell(_ui_colors())
	if is_instance_valid(_score_collections): _score_collections.apply_theme(theme)
	_apply_judgment_contrast()
	if is_instance_valid(pause_song_title):
		# Leave the clipboard clip and the pedalboard's lowered corner clear.
		pause_song_title.set_anchor(SIDE_RIGHT, {"clipboard": 0.33, "pedalboard": 0.72}.get(ui_style, 1.0), true)
	if is_instance_valid(tuner): tuner.set_ui_font(theme.default_font)
	if is_instance_valid(game_highway): game_highway.set_ui_font(theme.default_font)
	if is_instance_valid(home_menu):
		home_menu.custom_minimum_size.x = 1000 if ui_style == "vinyl" else 500
		home_menu.set_meta("button_group_min_width", {"ticket": 443.0, "vinyl": 260.0, "staff": 488.0}.get(ui_style, 390.0))
		home_menu.set("style_id", ui_style)
		for button in home_menu.get_children():
			if button is Button: _set_string_badge(button, int(button.get_meta("string_shortcut", 0)))
	if is_instance_valid(ui_style_select): ui_style_select.select(_theme_style_choices().keys().find(_theme_style_id))
	for role in ui_color_buttons:
		ui_color_buttons[role].color = _ui_colors()[role]
	_style_home_typography()
	_style_calibration_results()
	_apply_typography()
	_refresh_player_ui()
	if _onboarding_visible(): _sync_onboarding_guide()
	if not _external_style.is_empty():
		var layout_error := _external_layout.apply_layout(self, _external_style)
		if not layout_error.is_empty(): push_warning(layout_error)


func _style_home_typography() -> void:
	if not is_instance_valid(home_menu): return
	# Keep old font resources alive until all affected text caches have been
	# invalidated by the overrides below.
	var previous_fonts: Array[Font] = []
	for button in home_menu._buttons():
		previous_fonts.append(button.get_theme_font("font"))
		var font_size := _role_size("button") if ui_style == "external" else maxi(1, floori((20.0 if ui_style == "vinyl" else 24.0) * home_menu.reference_scale()))
		if current_language in ["en", "fr", "es", "fi"]:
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
	if node == player_panel and ui_style == "laminated":
		colors = colors.duplicate()
		colors.accent = theme.get_color("accent_ink", "RehearsalSettings")
	if node is Label and node.has_meta("ui_color_role"):
		node.add_theme_color_override("font_color", colors[str(node.get_meta("ui_color_role"))])
	elif node is RichTextLabel and node.has_meta("ui_color_role"):
		node.add_theme_color_override("default_color", colors[str(node.get_meta("ui_color_role"))])
	if node is PanelContainer and node.has_meta("ui_panel"):
		var panel_style := _ui_panel_style(node)
		if node.has_meta("onboarding_surface") and ui_style in ["ticket", "staff", "vinyl"]:
			panel_style.fill = Color(panel_style.fill, 0.96)
		node.add_theme_stylebox_override("panel", panel_style)
	if node == game_progress:
		node.queue_redraw()
	for child in node.get_children(): _apply_ui_colors(child, colors)


func _ui_panel_style(node: Control) -> StyleBox:
	var in_settings := node.has_meta("settings_panel")
	if not _external_style.is_empty():
		var custom_panel := ExternalUiStyle.panel_style(_external_style, "settings" if in_settings else "panel")
		if custom_panel != null: return custom_panel
	var overrides := _current_palette_overrides()
	if in_settings or (node.has_meta("career_surface") and ui_style == "laminated"):
		return UIThemeLibrary.settings_panel_style(ui_style, overrides)
	if node.has_meta("pause_panel"):
		return UIThemeLibrary.pause_panel_style(ui_style, overrides, node.has_meta("translucent_pause_panel"))
	return UIThemeLibrary.panel_style(ui_style, overrides)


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


func _button(text: String, parent: Node, action: Callable, menu_string := 0, row_scene: PackedScene = null) -> Button:
	var button := row_scene.instantiate() as Button if row_scene != null else Button.new()
	button.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	if menu_string > 0: button.set_meta("menu_string", menu_string)
	button.text = text
	_bind_action_button(button, action, 0)
	parent.add_child(button)
	return button


func _bind_action_button(button: Button, action: Callable, resize_flags: int = CONNECT_DEFERRED) -> void:
	UISelection.bind_pointer(button)
	_enable_menu_string(button)
	button.resized.connect(_style_action_button.bind(button), resize_flags)
	# Scene text may already be localized when the button is bound.
	var caption: Dictionary = button.get_meta("i18n_text", {})
	_set_text(button, str(caption.get("source", button.text)), caption.get("values"))
	button.pressed.connect(func() -> void:
		_confirm_menu_button(button)
		action.call())
	_style_action_button.call_deferred(button)


func _bind_navigation_button(button: Button) -> void:
	if button.get_meta("navigation_bound", false): return
	button.set_meta("navigation_bound", true)
	button.theme_type_variation = "NavigationButton"
	button.custom_minimum_size.y = 60
	button.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	match button.get_meta("navigation_action"):
		"back": _bind_action_button(button, _go_back)
		"settings": _bind_action_button(button, _open_pause_settings)
		"home": _bind_action_button(button, _show_page.bind("home"))


func _confirm_menu_button(button: Button) -> void:
	if _guitar_menu_activation or button.disabled or not button.is_visible_in_tree(): return
	_press_motion.confirm(button)
	if not is_instance_valid(menu_string_sound): return
	if not menu_string_sound.play_string(_button_sound_string(button)): return
	if current_page == "song_detail" and button.get_meta("navigation_action", "") == "back" and _has_backing():
		backing_player.hold_loading(true)
		await menu_string_sound.wait_until_finished()
		backing_player.hold_loading(false)


func _button_sound_string(button: BaseButton) -> int:
	if _is_editor_library(): return 0
	if button.get_meta("navigation_action", "") in ["back", "home"]:
		return int(button.get_meta("menu_string", 0))
	return int(button.get_meta("string_shortcut", 0))


func _register_unmarked_button_sound(node: Node) -> void:
	if not node is BaseButton or not is_ancestor_of(node): return
	var button := node as BaseButton
	if button.has_meta("menu_cue_bound"): return
	button.set_meta("menu_cue_bound", true)
	button.pressed.connect(func() -> void:
		if not is_instance_valid(button) or button.disabled or _guitar_menu_activation or not is_instance_valid(menu_string_sound): return
		if _button_sound_string(button) == 0:
			menu_string_sound.play_soft())
	if button is OptionButton:
		(button as OptionButton).item_selected.connect(func(_index: int) -> void:
			if not button.disabled and not _guitar_menu_activation and is_instance_valid(menu_string_sound): menu_string_sound.play_soft())


func _activate_guitar_menu_button(button: Button, action := Callable()) -> void:
	if is_instance_valid(button) and button.is_visible_in_tree() and not button.disabled:
		var previous := _guitar_menu_activation
		_guitar_menu_activation = true
		_press_motion.confirm(button, true)
		if action.is_valid(): action.call()
		else: button.pressed.emit()
		_guitar_menu_activation = previous


func _focus_visible_button(candidate: Variant) -> void:
	if not is_instance_valid(candidate): return
	var button := candidate as Button
	if button != null and not button.is_queued_for_deletion() and button.is_visible_in_tree() and not button.disabled:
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
	panel.add_theme_stylebox_override("panel", _ui_panel_style(panel))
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


func _set_selected_bpm(value: float, remember := true) -> void:
	if current_page in ["game", "calibration"] and interaction_state == InteractionState.TESTING: return
	_stop_track_preview()
	_selected_bpm = clampf(value, 30, 999)
	if remember and current_page in ["song_detail", "game"]:
		_save_song_bpm(_selected_bpm)
	if is_instance_valid(song_bpm): song_bpm.set_value_no_signal(_selected_bpm)
	if is_instance_valid(pause_bpm): pause_bpm.set_value_no_signal(_selected_bpm)
	if is_instance_valid(calibration_bpm): calibration_bpm.set_value_no_signal(_selected_bpm)
	if is_instance_valid(calibration_setup_bpm): calibration_setup_bpm.set_value_no_signal(_selected_bpm)
	_update_calibration_info()
	if interaction_state == InteractionState.PAUSED and feel.paused:
		_pause_snapshot = {}
		feel.set_paused_bpm(_selected_bpm)
		if career != null:
			career.note_tempo(_selected_bpm, feel.current_beat())
	if not selected_song.is_empty():
		_update_song_info()
		_refresh_score_preview()
	_request_backing_preparation()


func _song_default_bpm() -> float:
	return ChartLibrary.default_bpm(selected_song, _selected_song_track())


func _save_song_bpm(value: Variant) -> void:
	if not SongPreferences.set_bpm(_interface_settings, _song_practice_key(), value): return
	if _save_settings() != OK:
		push_warning("Could not save song practice BPM.")


func _restore_default_bpm() -> void:
	if current_page not in ["song_detail", "calibration_setup"]: return
	var field := song_bpm if current_page == "song_detail" else calibration_setup_bpm
	var default_bpm := _song_default_bpm() if current_page == "song_detail" else 60.0
	# A focused SpinBox retains pending text even when its value is set again.
	field.get_line_edit().text = str(roundi(default_bpm))
	if current_page == "song_detail": _save_song_bpm(null)
	_set_selected_bpm(default_bpm, false)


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


func _backing_key() -> String:
	return _backing_preparation.key_for(_backing_song(), _selected_bpm)


func _backing_is_ready() -> bool:
	if current_page == "song_detail" and _scale_practice.pending(): return false
	return not _has_backing() or (is_instance_valid(backing_player) and _backing_ready_key == _backing_key() and backing_player.is_prepared_for(_selected_bpm))


func _backing_can_play(starting_take := false) -> bool:
	if _backing_is_ready(): return true
	var muted_id := str(_selected_song_track().get("id", "")) if starting_take else ""
	if _song_mix.manually_enabled(muted_id) and _switching_performance_track(): muted_id = ""
	for track: Dictionary in _backing_song().get("backing", {}).get("tracks", []):
		if not muted_id.is_empty() and str(track.id) == muted_id: continue
		var state: Dictionary = _song_mix.effective.get(str(track["id"]), {})
		if bool(state.get("enabled", not track.get("muted", false))) and float(state.get("volume", 1.0)) > 0:
			return false
	return true


func _backing_can_begin_count_in() -> bool:
	if current_page == "song_detail" and _scale_practice.pending(): return false
	return _backing_can_play(true) or _backing_failed_key != _backing_key()


func _finish_pending_song_start() -> void:
	if not feel.awaiting_start_backing or current_page != "game" or interaction_state != InteractionState.TESTING or not feel.follow_active:
		return
	var ready := _backing_can_play()
	if not ready and _backing_failed_key == _backing_key():
		_show_page("song_detail")
		_update_song_info()
		return
	if feel.hold_for_start_backing() and _recording_attempt != null and not _recording_attempt.audio_only:
		_stop_diagnostic_recording("backing_start_wait", true)
	if ready:
		if feel.end_backing_wait(true):
			notice.hide()
			_begin_diagnostic_recording()
	elif feel.paused and not notice.visible:
		_set_text(notice, "导入音频…")
		notice.show()


func _clear_library_backing() -> void:
	if _backing_preview_key.is_empty(): return
	_backing_preview_key = ""
	_backing_preview_alignment.clear()
	_backing_loading_key = ""
	_backing_ready_key = ""
	if is_instance_valid(backing_player): backing_player.clear()


func _has_retained_backing(key: String, bpm: float) -> bool:
	if key.is_empty(): return false
	if backing_player.is_loading(): return key in [_backing_preview_key, _backing_loading_key]
	return key in [_backing_preview_key, _backing_ready_key] and backing_player.is_prepared_for(bpm)


func _preload_library_backing(song: Dictionary) -> void:
	if current_page != "songs" or not is_instance_valid(backing_player): return
	var bpm := SongPreferences.bpm(_interface_settings, song, _preview_track(song))
	_warm_cached_backing(_backing_preparation.key_for(song, bpm), bpm)


func _warm_cached_backing(key: String, bpm: float) -> void:
	if key == _backing_preview_key: return
	# Returning from song detail keeps the selected song's stems in the player.
	# Reloading large WAVs here stalls the output mixer during the navigation cue.
	if _has_retained_backing(key, bpm):
		_backing_preview_key = key
		_backing_preview_alignment = _backing_alignment.duplicate(true)
		_backing_loading_key = ""
		_backing_ready_key = ""
		return
	_clear_library_backing()
	if key.is_empty(): return
	var cached := _backing_preparation.prepared_manifest(key)
	if cached.is_empty(): return
	_backing_preview_key = key
	_backing_preview_alignment = cached.get("alignment", {}).duplicate(true)
	_backing_loading_key = ""
	_backing_ready_key = ""
	backing_player.clear()
	backing_player.request_prepared(cached)


func _start_backing_job() -> void:
	if current_page in ["game", "calibration"] and not feel.paused and feel.phase != "complete" and not feel.awaiting_start_backing: return
	_backing_preparation.start_next()


func _on_backing_launch_failed(key: String) -> void:
	if key == _backing_key():
		_backing_failed_key = key
		_backing_error = "无法启动伴奏准备程序，请检查 Python 和 C 编译器配置。"


func _request_backing_preparation() -> void:
	# This player loads only the active song and tempo. A queued request for a
	# previous song or BPM should never become the next render.
	_backing_preparation.clear_queue()
	if not _has_backing() or not is_instance_valid(backing_player):
		_update_backing_status()
		return
	var key := _backing_key()
	if (key == _backing_ready_key and backing_player.is_prepared_for(_selected_bpm)) or key == _backing_loading_key or key == _backing_failed_key:
		_update_backing_status()
		return
	if _backing_preparation.has_failed(key):
		_backing_failed_key = key
		_backing_error = "伴奏准备失败，请检查本地组件和曲谱文件。"
		_update_backing_status()
		return
	var cached := _backing_preparation.prepared_manifest(key)
	if not cached.is_empty():
		_backing_loading_key = key
		_backing_alignment = cached.get("alignment", {}).duplicate(true)
		_backing_error = ""
		backing_player.request_prepared(cached)
	else:
		_backing_preparation.enqueue(_backing_song(), true, _selected_bpm)
		_start_backing_job()
	_update_backing_status()
	if is_instance_valid(song_start) and current_page == "song_detail": song_start.disabled = not _backing_can_begin_count_in() or not bool(_selected_song_track().get("playable", false))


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
			if current_page == "song_detail": _update_song_info()
			else: _update_backing_status()
	_backing_preparation.poll()
	_finish_pending_song_start()
	if _restart_when_backing_ready:
		if current_page != "game" or (interaction_state != InteractionState.PAUSED and feel.phase != "complete") or _backing_failed_key == _backing_key():
			_restart_when_backing_ready = false
		elif feel.capture_active and not feel.calibrating and _backing_can_play(true):
			_restart_game()
	_start_backing_job()


func _on_backing_preparation_finished(key: String, result: Dictionary) -> void:
	if key == _backing_key() and _has_backing():
		if not result.is_empty():
			_backing_loading_key = key
			_backing_alignment = result.get("alignment", {}).duplicate(true)
			_backing_error = ""
			backing_player.request_prepared(result)
		else:
			_backing_failed_key = key
			_backing_error = "伴奏准备失败，请检查本地组件和曲谱文件。"
		if current_page == "song_detail" and not selected_song.is_empty(): _update_song_info()
	_request_backing_preparation()
	if current_page == "songs": _prepare_library_selection()


func _on_mix_changed(id: String, enabled: bool, volume: float) -> void:
	# Compatibility for callers that explicitly edit both fields. UI controls
	# use field-specific edits so changing a volume never freezes a default mute.
	_on_mix_edited({id: {"enabled": enabled, "volume": volume}})


func _sync_mix_states(ids: Array) -> void:
	for id: String in ids:
		var state: Dictionary = _song_mix.effective[id]
		for mixer: GuitarSongTrackMixer in [detail_mixer, pause_mixer]:
			if is_instance_valid(mixer): mixer.set_track_state(id, bool(state.enabled), float(state.volume), float(state.get("last_nonzero_volume", 1.0)))
	_apply_backing_mix()


func _finish_take_mix() -> void:
	var restored := _song_mix.finish_take()
	if not restored.is_empty(): _sync_mix_states(restored)


func _on_mix_edited(changes: Dictionary) -> void:
	var edited := _song_mix.edit(changes)
	if edited.is_empty(): return
	_sync_mix_states(edited.keys())
	if SongPreferences.set_mix_overrides(_interface_settings, _mix_song_key, _song_mix.overrides):
		_save_audio_preferences()
	if current_page == "song_detail": _update_song_start_access(_selected_song_track())
	_update_backing_status()
	if current_page == "game" and pause_overlay.visible: _update_pause_actions()
	_write_game_event("backing_mix", {"changes": edited})


func _connect_mixer(mixer: GuitarSongTrackMixer) -> void:
	mixer.mix_edited.connect(_on_mix_edited)
	mixer.linked_tracks_changed.connect(_remember_mixer_links)
	mixer.preview_requested.connect(_preview_mix_track)
	mixer.mix_preview_requested.connect(_preview_mix)
	mixer.preview_stop_requested.connect(_stop_track_preview)
	if not backing_player.preview_changed.is_connected(_on_backing_preview_changed):
		backing_player.preview_changed.connect(_on_backing_preview_changed)
	if not backing_player.mix_preview_changed.is_connected(_on_mix_preview_changed):
		backing_player.mix_preview_changed.connect(_on_mix_preview_changed)


func _remember_mixer_links(ids: PackedStringArray) -> void:
	if not SongPreferences.set_mixer_links(_interface_settings, _backing_song(), ids): return
	for mixer: GuitarSongTrackMixer in [detail_mixer, pause_mixer]:
		if is_instance_valid(mixer): mixer.set_linked_tracks(ids)
	_save_audio_preferences()


func _can_audition_mix() -> bool:
	if not _has_backing() or not _backing_is_ready(): return false
	if current_page == "song_detail": return interaction_state == InteractionState.MENU
	return current_page == "game" and pause_overlay.visible and (
		feel.phase == "complete" or (interaction_state == InteractionState.PAUSED and feel.paused))


func _audition_start_seconds() -> float:
	if current_page == "song_detail": return score_preview.preview_start_seconds()
	# Results have no remaining playback position. Start at the first audible sample.
	if feel.phase == "complete": return -1.0
	return feel.current_song_seconds()


func _preview_mix_track(id: String, volume: float) -> void:
	if not _can_audition_mix():
		if is_instance_valid(backing_player): _on_backing_preview_changed(backing_player.preview_track_id)
		return
	if backing_player.preview_track_id == id:
		_stop_track_preview()
		return
	if not backing_player.start_preview(id, _audition_start_seconds(), volume):
		_on_backing_preview_changed(backing_player.preview_track_id)


func _stop_track_preview() -> void:
	if is_instance_valid(backing_player): backing_player.stop_preview()
	if is_instance_valid(score_preview): score_preview.set_playback_position(-1.0)


func _preview_mix(restart_at_selection := false) -> void:
	if not _can_audition_mix():
		_on_mix_preview_changed(false)
		return
	var preparing := current_page == "song_detail"
	var restarting: bool = preparing and restart_at_selection and score_preview.selected_start_seconds() >= 0.0
	if not restarting and (backing_player.mix_preview_active or (preparing and not backing_player.preview_track_id.is_empty())):
		_stop_track_preview()
		return
	if not backing_player.start_mix_preview(_audition_start_seconds()):
		_on_mix_preview_changed(false)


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
	var links := SongPreferences.mixer_links(_interface_settings, song)
	if is_instance_valid(detail_mixer):
		detail_mixer.set_tracks(tracks, _song_mix.effective)
		detail_mixer.set_linked_tracks(links)
		detail_backing_panel.show()
	if is_instance_valid(pause_mixer):
		pause_mixer.set_tracks(tracks, _song_mix.effective)
		pause_mixer.set_linked_tracks(links)
	if is_instance_valid(backing_player): _on_backing_preview_changed(backing_player.preview_track_id)
	_queue_typography(TypographyRefresh.MIXERS)


func _apply_backing_mix() -> void:
	if not is_instance_valid(backing_player): return
	if _has_backing() and _backing_is_ready():
		_song_mix.apply_prepared_gains(backing_player.track_snapshot())
		backing_player.set_loudness_reference(_loudness_cache_root(), _song_mix.reference_ids)
	backing_player.set_mix(_song_mix.effective)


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
		for id: String in _backing_alignment:
			if bool(_song_mix.effective.get(id, {}).get("enabled", false)) and _backing_alignment[id].get("status", "") == "uncertain":
				message = "伴奏已就绪 · 无法确认录音起点"
				break
	if is_instance_valid(backing_status):
		_set_text(backing_status, message if has_backing else "")
	if is_instance_valid(pause_backing_status):
		pause_backing_status.visible = has_backing and current_page == "game"
		_set_text(pause_backing_status, message)


func _build_tuner(parent: Node) -> void:
	tuner = Tuner.new()
	tuner.music_display = music_display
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
		var target: Dictionary = feel.recording_target_for_event(id, int(note["due_usec"]))
		if not target.is_empty():
			_write_game_event("target", {"note": target})
			_recorded_target_ids[id] = true
	var event := note.duplicate()
	event["chart_due_usec"] = note["due_usec"]
	_write_game_event("chord_voice_omitted", event)


func _on_judged(event: Dictionary) -> void:
	if _game_recording == null: return
	if not feel.uses_practice_transport:
		_write_game_event("judge", event)
		return
	_write_recording_targets()
	var value: Dictionary = feel.recording_practice_judgment(event)
	var id := int(event.get("id", -1))
	# Log resolved targets using actual scheduled IDs. Pending future waits
	# have no predictable wall-clock due time, even if the beat is known.
	if id >= 0 and event.get("grade") != "WRONG" and not _recorded_target_ids.has(id):
		var note: Dictionary = feel.recording_target_for_event(id, int(value["chart_due_usec"]), event)
		if not note.is_empty():
			_write_game_event("target", {"note": note})
			_recorded_target_ids[id] = true
	_write_game_event("judge", value)


func _write_game_event(type: String, event: Dictionary = {}, packet_received_usec := -1) -> void:
	if _game_recording == null: return
	var tick := Time.get_ticks_usec()
	var value := event.duplicate(true)
	value.erase("token")
	if packet_received_usec >= 0:
		value["input_received_usec"] = packet_received_usec
	elif event.has("received_usec"):
		value["input_received_usec"] = event["received_usec"]
	if type == "pitch" and value.get("causal_model", {}).has("logits"):
		# This dictionary is also consumed by live judgment. Copy its model
		# before removing only the vector already saved by the native recorder.
		value["causal_model"].erase("logits")
	value["type"] = type
	value["received_usec"] = tick
	_game_recording.append(value)


func _poll_recording_traces(wait := false) -> void:
	if _recording_traces.is_empty(): return
	for path: String in _recording_traces.keys():
		var entry: Dictionary = _recording_traces[path]
		var writer: RecordingTrace = entry["writer"]
		if not wait and writer.is_writing(): continue
		var error := writer.join()
		_recording_traces.erase(path)
		if writer == _game_recording:
			_game_recording = null
			probe.record_observations = false
		if not error.is_empty():
			entry["session"].mark_trace_error(path, error)
			_report_recording_write_error(error)


func _report_recording_write_error(error: String) -> void:
	_set_text(diagnostic_settings_status, "recording.archive.incomplete")
	push_warning(error)


func _close_recording_trace() -> void:
	if is_instance_valid(probe): probe.record_observations = false
	if _game_recording == null: return
	_game_recording.seal()
	_game_recording = null


func _flush_unclaimed_recording_chart() -> void:
	# If allocation of a take or of its sidecar fails, still preserve the
	# attempt's chart alongside its manifest.
	if _recording_initial_chart.is_empty(): return
	var error := RecordingSession.write_chart_snapshot(_recording_attempt.folder, _recording_initial_chart)
	_recording_initial_chart = {}
	if not error.is_empty(): _report_recording_write_error(error)


func _open_recordings_folder() -> void:
	var folder := _recordings_path()
	if DirAccess.make_dir_recursive_absolute(folder) == OK: OS.shell_open(folder)


func _recordings_path() -> String:
	return ProjectSettings.globalize_path(diagnostic_recordings_folder)


func _recording_summary() -> Dictionary:
	return feel.recording_result_snapshot()


func _select_recording_to_analyze() -> void:
	if not is_instance_valid(_recording_analysis_dialog):
		_recording_analysis_dialog = FileDialog.new()
		_recording_analysis_dialog.file_mode = FileDialog.FILE_MODE_OPEN_DIR
		_recording_analysis_dialog.access = FileDialog.ACCESS_FILESYSTEM
		_recording_analysis_dialog.use_native_dialog = true
		_recording_analysis_dialog.dir_selected.connect(_request_recording_analysis)
		add_child(_recording_analysis_dialog)
	_set_text(_recording_analysis_dialog, "recording.analysis.choose", null, "title")
	_recording_analysis_dialog.current_dir = _recordings_path()
	_recording_analysis_dialog.popup_centered_ratio(0.65)


func _request_recording_analysis(folder: String) -> void:
	if _recording_reports.request_analysis(folder):
		_set_text(diagnostic_settings_status, "recording.analysis.requested")
	else:
		_set_text(diagnostic_settings_status, "recording.analysis.unavailable")


func _ensure_recording_attempt() -> bool:
	if _recording_attempt != null: return true
	var title := "延迟校准" if current_page == "calibration" else str(active_song.get("title", "曲目信息"))
	var config: Dictionary = input_settings[0]
	var device: OptionButton = config["device"]
	var selected: Dictionary = device.get_item_metadata(device.selected) if device.selected >= 0 else {}
	var attempt := RecordingSession.new()
	if not diagnostic_record_switch.button_pressed:
		if not attempt.begin(_recordings_path(), title, {"input": {"device": selected}}, false, true):
			_show_recording_error(tr("无法创建录音文件夹"))
			push_warning(attempt.error)
			return false
		_recording_attempt = attempt
		return true
	var lanes: Array = probe.last_frame.get("lanes", [])
	var lane: Dictionary = lanes[0] if not lanes.is_empty() else {}
	var input := {"device": selected.duplicate(true), "channel": config["channel"].selected,
		"driver": "simulation" if probe.simulation else "Core Audio" if OS.get_name() == "macOS" else "WASAPI" if OS.get_name() == "Windows" else null,
		"sample_rate_requested": _capture_rate_requested, "sample_rate_actual": lane.get("rate"),
		"buffer_requested": CAPTURE_BUFFERS[buffer_select.selected],
		"buffer_actual": lane.get("buffer_frames"), "channel_actual": lane.get("channel"),
		"analysis_window": ANALYSIS_WINDOWS[window_select.selected], "noise_gate": _gate_settings()[0],
		"extended_guitar": _capture_extended_guitar}
	var chart: Dictionary = feel.recording_chart_snapshot()
	chart["song_title"] = title
	var song_session := current_page == "game"
	var track := {"id": active_track.get("id"), "name": active_track.get("name")} if song_session else {}
	var metadata := {"mode": current_page, "song_path": active_song.get("path", "") if current_page == "game" else "",
		"song_id": _selected_song_history_id if song_session else null, "track": track,
		"practice": feel.recording_take_timing(),
		"app_version": ProjectSettings.get_setting("application/config/version"), "simulation": probe.simulation,
		"runtime": {"platform": OS.get_name(), "godot": Engine.get_version_info().get("string"), "native": probe.recording_build_identity()},
		"recognition_engine_version": ProjectSettings.get_setting("audio/recognition/engine_version"),
		"recognition": {"chords": _capture_chords, "low_legato_witness_requested": Probe.wait_low_legato_enabled(),
			"low_legato_witness_active": lane.get("low_legato_witness"), "polyphonic_witness_requested": ProjectSettings.get_setting("audio/recognition/polyphonic_witness", true)},
		"game_pitch_native_only_fields": GAME_PITCH_NATIVE_ONLY_FIELDS,
		"game_pitch_clock_fields": GAME_PITCH_CLOCK_FIELDS,
		"input": input, "bpm": feel.bpm, "timing_offset_ms": feel.active_timing_offset_ms,
		"scoring": feel.scoring_snapshot(),
		"backing": {"source_format": _backing_song().get("format", ""), "mix": _song_mix.effective.duplicate(true) if _has_backing() else {},
			"prepared_bpm": backing_player.target_bpm if _has_backing() and is_instance_valid(backing_player) else 0.0,
			"alignment": _backing_alignment.duplicate(true)},
		"chart": chart}
	if not attempt.begin(_recordings_path(), title, metadata, true):
		_set_text(diagnostic_settings_status, "无法创建录音文件夹")
		if _is_performance_page(): _show_recording_error(tr("无法创建录音文件夹"))
		push_warning(attempt.error)
		return false
	_recording_attempt = attempt
	_recording_initial_chart = chart
	return true


func _recording_targets() -> Array[Dictionary]:
	var targets: Array[Dictionary] = feel.recording_pending_targets(_recorded_target_ids)
	for note in targets: _recorded_target_ids[note["id"]] = true
	return targets


func _write_recording_targets() -> void:
	if _game_recording == null: return
	if feel.uses_practice_transport:
		var anchor: Dictionary = feel.recording_transport_anchor_after(_recorded_transport_anchor)
		if anchor.is_empty(): return
		_recorded_transport_anchor = anchor
		_write_game_event("practice_transport", anchor)
	elif feel.has_repeating_schedule():
		for note in _recording_targets(): _write_game_event("target", {"note": note})


func _begin_diagnostic_recording() -> void:
	if current_page not in ["game", "calibration"] or not _recording_requested() or feel.paused or not feel.follow_active or feel.phase == "complete": return
	if not _diagnostic_wav_path.is_empty(): return
	if not _ensure_recording_attempt(): return
	if _recording_busy:
		_pending_recording_start = true
		return
	if _recording_attempt.audio_only:
		_diagnostic_wav_path = _recording_attempt.next_take()
		if _diagnostic_wav_path.is_empty():
			_show_recording_error(tr("无法创建录音文件夹"))
			return
		_recording_owners[_diagnostic_wav_path] = _recording_attempt
		_recording_busy = true
		probe.record_audio_only(_diagnostic_wav_path)
		return
	_recorded_target_ids.clear()
	_recorded_transport_anchor.clear()
	var targets := _recording_targets()
	var metadata: Dictionary = feel.recording_take_timing()
	metadata.merge({"clock_offset_seconds": probe.clock_offset_seconds,
		"clock_rtt_ms": probe.clock_rtt_ms if probe.clock_ready and is_finite(probe.clock_rtt_ms) else null,
		"recognition_engine_version": ProjectSettings.get_setting("audio/recognition/engine_version"),
		"game_pitch_native_only_fields": GAME_PITCH_NATIVE_ONLY_FIELDS,
		"game_pitch_clock_fields": GAME_PITCH_CLOCK_FIELDS,
		"clock_ready": probe.clock_ready,
		"targets": targets, "recording_start_usec": Time.get_ticks_usec(), "phase": current_page,
		"song_title": _recording_attempt.manifest["song_title"], "session_folder": _recording_attempt.folder,
		"simulation": probe.simulation, "scoring": feel.scoring_snapshot(),
		"backing": {"mix": _song_mix.effective.duplicate(true) if _has_backing() else {},
			"prepared_bpm": backing_player.target_bpm if _has_backing() and is_instance_valid(backing_player) else 0.0,
			"alignment": _backing_alignment.duplicate(true)}})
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
		if _is_performance_page(): _show_recording_error(tr("无法创建判定诊断文件"))
		return
	_recording_owners[_diagnostic_wav_path] = _recording_attempt
	metadata["wav_path"] = _diagnostic_wav_path
	var event_header := metadata.duplicate()
	event_header["type"] = "session"
	event_header["received_usec"] = Time.get_ticks_usec()
	var writer := RecordingTrace.new()
	var error := writer.begin(_diagnostic_wav_path.get_basename() + ".game.jsonl", event_header, _recording_initial_chart)
	if not error.is_empty():
		_flush_unclaimed_recording_chart()
		_recording_attempt.mark_trace_error(_diagnostic_wav_path, error)
		_report_recording_write_error(error)
	else:
		_game_recording = writer
		_recording_traces[_diagnostic_wav_path] = {"writer": writer, "session": _recording_attempt}
		_recording_initial_chart = {}
		probe.record_observations = true
		if feel.uses_practice_transport: _write_recording_targets()
	_recording_busy = true
	_set_text(diagnostic_settings_status, "正在准备诊断录音…")
	# The full chart is already in the local game header/session. macOS rejects
	# client UDP datagrams above its small default send limit (about 9 KB).
	var native_metadata := {"game_events_path": _diagnostic_wav_path.get_basename() + ".game.jsonl"}
	for key in ["song_title", "phase", "bpm", "session_folder", "recording_start_usec", "simulation",
		"recognition_engine_version",
		"clock_offset_seconds", "clock_ready", "timing_offset_ms", "timing_scale", "hit_window_ms",
		"delivery_grace_ms", "chart_start_usec", "count_in_until", "game_pitch_native_only_fields", "game_pitch_clock_fields"]:
		native_metadata[key] = metadata[key]
	probe.record_start(_diagnostic_wav_path, native_metadata)


func _recording_requested() -> bool:
	return diagnostic_record_switch.button_pressed or (_is_performance_page() and _record_this_song)


func _sync_song_recording_controls() -> void:
	if not is_instance_valid(_game_record_song): return
	var developer := diagnostic_record_switch.button_pressed
	var hint_values := {"folder": _recordings_path()}
	for checkbox in [_prep_record_song, _calibration_record_song]:
		if not is_instance_valid(checkbox): continue
		checkbox.set_pressed_no_signal(developer or _record_next_song)
		checkbox.disabled = developer
		_set_text(checkbox, "recording.developer.locked_hint" if developer else "recording.once.prep_hint", hint_values, "tooltip_text")
	var result := _is_performance_page() and feel.phase == "complete"
	_game_record_song.set_pressed_no_signal(developer or (_record_replay_song if result else _record_this_song))
	_game_record_song.disabled = developer
	var hint := "recording.once.replay_hint" if result else "recording.once.game_hint"
	_set_text(_game_record_song, "recording.developer.locked_hint" if developer else hint, hint_values, "tooltip_text")
	_game_record_song.visible = _is_performance_page()


func _on_song_recording_toggled(enabled: bool) -> void:
	if diagnostic_record_switch.button_pressed:
		_game_record_song.set_pressed_no_signal(true)
		return
	if _is_performance_page() and feel.phase == "complete":
		_record_replay_song = enabled
		return
	_record_this_song = enabled
	if enabled:
		_begin_diagnostic_recording()
	else:
		_stop_diagnostic_recording("unchecked", true)


func _apply_developer_recording_preference(enabled: bool) -> void:
	if _recording_attempt != null and _recording_attempt.audio_only == enabled:
		_stop_diagnostic_recording("mode_changed")
	_sync_song_recording_controls()
	_begin_diagnostic_recording()


func _stop_diagnostic_recording(reason: String, keep_attempt := false) -> void:
	_pending_recording_start = false
	if _recording_attempt != null and not keep_attempt:
		if not _recording_attempt.audio_only:
			_flush_unclaimed_recording_chart()
			_recording_attempt.end(reason, _recording_summary())
			_recording_reports.queue_archive(_recording_attempt.folder)
		_recording_attempt = null
	if _diagnostic_wav_path.is_empty(): return
	var recording_session = _recording_owners.get(_diagnostic_wav_path)
	var diagnostic: bool = recording_session != null and not recording_session.audio_only
	if _game_recording != null:
		_write_recording_targets()
		_write_game_event("end", {"reason": reason, "summary": _recording_summary()})
	var path := _diagnostic_wav_path
	_diagnostic_wav_path = ""
	_waiting_recording_path = path
	_recording_busy = true
	if is_instance_valid(probe): probe.record_stop(reason, path)
	_close_recording_trace()
	if diagnostic: _set_text(diagnostic_settings_status, "正在保存诊断录音…")


func _on_recording(status: Dictionary) -> void:
	var path := str(status.get("wav_path", ""))
	var active := bool(status.get("active", false))
	var recording_session = _recording_owners.get(path)
	var diagnostic: bool = recording_session != null and not recording_session.audio_only
	if diagnostic: recording_session.finish_take(path, status)
	if active:
		if path != _diagnostic_wav_path:
			probe.record_stop("cancelled", path)
			return
		_recording_error_until_usec = 0
		_recording_busy = false
		if diagnostic: _set_text(diagnostic_settings_status, "诊断录音中")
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
		if diagnostic:
			_set_text(diagnostic_settings_status, "录音已保存：%s", path.get_file())
	elif not bool(status.get("ok", true)):
		_recording_owners.erase(path)
		if path == _waiting_recording_path:
			_waiting_recording_path = ""
			_recording_busy = false
		if path == _diagnostic_wav_path:
			_recording_busy = false
			_write_game_event("end", {"reason": "recording_error"})
			_close_recording_trace()
			_diagnostic_wav_path = ""
		var error := probe.localize_native_message(str(status.get("error", "")))
		if diagnostic:
			_set_text(diagnostic_settings_status, "录音未保存：%s", error)
		if _is_performance_page() and recording_session != null: _show_recording_error(error)
	if _pending_recording_start and not _recording_busy:
		_pending_recording_start = false
		_begin_diagnostic_recording()
	if current_page == "calibration" and calibration_results.visible: _update_calibration_results()


func _show_recording_error(detail: String) -> void:
	_recording_error_until_usec = Time.get_ticks_usec() + RECORDING_ERROR_NOTICE_USEC
	_set_text(notice, "录音未保存：%s", detail)
	notice.show()


func _update_recording_analysis_status() -> void:
	if _recording_reports.is_idle(): return
	var showing_result := current_page in ["game", "calibration"] and feel.phase == "complete"
	var idle_page := showing_result or current_page not in ["game", "calibration", "latency", "tuner"]
	var allow_work := idle_page and (not is_instance_valid(backing_player) or not backing_player.is_loading())
	var active_folder: String = _recording_attempt.folder if _recording_attempt != null else ""
	_recording_reports.poll(allow_work, active_folder, _recording_owners, _recording_traces)


func _on_recording_archive_finished(folder: String, state: String) -> void:
	var messages := {"ready": "recording.archive.ready", "incomplete": "recording.archive.incomplete", "codec_unavailable": "recording.archive.codec_unavailable"}
	var caption: String = messages.get(state, "recording.archive.pending")
	_set_text(diagnostic_settings_status, caption)
	if state != "ready": push_warning("Recording archive %s: %s" % [state, folder.get_file()])


func _on_recording_report_finished(path: String, success: bool) -> void:
	if success:
		_set_text(diagnostic_settings_status, "诊断已生成：%s", path.get_base_dir().get_file() + "/" + path.get_file())
	else:
		_set_text(diagnostic_settings_status, "分析未完成，请检查录音文件夹")


func _exit_tree() -> void:
	_save_library_position()
	_backing_preparation.shutdown()
	_scale_practice.finish()
	_save_audio_lab_preferences()
	_save_score_reading_preferences()
	if "latency" in [current_page, _settings_return_page]: _remember_audio_lab_tab()
	if _theme_import_thread != null: _theme_import_thread.wait_to_finish()
	UIThemeLibrary.PanelGrain.finish_preload()
	for path in _audio_lab_texture_requests:
		ResourceLoader.load_threaded_get(path)
	_recording_reports.finish_scan()
	_finish_career_attempt("app_exit")
	_library_queue.clear()
	if _library_drop_thread != null: _library_drop_thread.wait_to_finish()
	if _library_import_thread != null: _library_import_thread.wait_to_finish()
	if _library_open_thread != null: _library_open_thread.wait_to_finish()
	if _fingering_save_thread != null: _fingering_save_thread.wait_to_finish()
	if _library_watch_request != null: _library_watch_request.cancel()
	if _library_watch_thread != null: _library_watch_thread.wait_to_finish()
	if _library_rating_thread != null: _library_rating_thread.wait_to_finish()
	if _chart_load_thread != null: _chart_load_thread.wait_to_finish()
	if _recording_attempt != null and not _recording_attempt.audio_only:
		_flush_unclaimed_recording_chart()
		_recording_attempt.end("app_exit", _recording_summary())
	if _game_recording != null:
		_write_game_event("end", {"reason": "app_exit", "summary": _recording_summary()})
		_close_recording_trace()
	_poll_recording_traces(true)


func _configure_tooltip(node: Node) -> void:
	if not node is Label or node.theme_type_variation != &"TooltipLabel": return
	var popup := node.get_parent() as PopupPanel
	if popup == null or not is_ancestor_of(popup): return
	# Some engine-created tooltip windows have no Control theme owner.
	if popup.get_theme_stylebox("panel") != theme.get_stylebox("panel", "TooltipPanel"):
		popup.theme = theme
	# Godot sizes the popup immediately after adding this label to the tree.
	var width := minf(580.0, get_viewport_rect().size.x * 0.55)
	if node.get_minimum_size().x > width:
		node.custom_minimum_size.x = width
		node.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		node.reset_size()


func _build_ui() -> void:
	get_tree().node_added.connect(_configure_tooltip)
	_press_motion = PressMotion.new()
	add_child(_press_motion)
	add_child(TransientScrollbars.new())
	jazz_background = JazzBackground.instantiate()
	_apply_background_playback()
	jazz_background.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(jazz_background)
	_input_visuals = PerformanceInput.instantiate()
	_input_visuals.hide()
	add_child(_input_visuals)
	_game_shell = MarginContainer.new()
	_game_shell.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	for side in ["left", "right", "top", "bottom"]:
		_game_shell.add_theme_constant_override("margin_" + side, 36)
	add_child(_game_shell)
	var layout := _column(_game_shell)
	header = NavigationHeader.instantiate()
	layout.add_child(header)
	back_button = header.get_node("BackButton")
	home_button = header.get_node("HomeButton")
	_bind_navigation_button(back_button)
	_bind_navigation_button(home_button)
	page_title = header.get_node("PageTitle")
	page_title.set_meta("ui_color_role", "ink")
	pause_button = header.get_node("PauseButton")
	_set_text(pause_button, "action.pause", null, "tooltip_text")
	_set_text(pause_button, "action.pause", null, "accessibility_name")
	pause_button.pressed.connect(_pause_test)
	UISelection.bind_pointer(pause_button)
	for page_key in ["home", "songs", "song_detail", "calibration_setup", "latency", "game", "settings", "tuner"]:
		var page := VBoxContainer.new()
		page.size_flags_vertical = Control.SIZE_EXPAND_FILL
		layout.add_child(page)
		pages[page_key] = page
	_build_home(pages["home"])
	_build_song_library(pages["songs"])
	_build_song_detail(pages["song_detail"])
	_initialize_effects()
	_build_game(pages["game"])
	pages["settings"].hide()
	_build_settings(pages["settings"])
	_build_tuner(pages["tuner"])
	_build_pause_overlay()
	_build_calibration_results()
	_build_exit_overlay()
	_build_player_ui()
	_build_monitor_bar(layout)
	_status_notice = StatusNotice.instantiate()
	notice = _status_notice.get_node("%Message")
	_set_text(notice, "")
	notice.hide()
	add_child(_status_notice)
	_onboarding_guide = OnboardingGuide.instantiate()
	_onboarding_guide.hide()
	_onboarding_guide.get_node("Placement/Card").set_meta("onboarding_surface", true)
	_onboarding_guide.previous_requested.connect(_move_onboarding.bind(-1))
	_onboarding_guide.next_requested.connect(_move_onboarding.bind(1))
	_onboarding_guide.skipped.connect(_finish_onboarding)
	_onboarding_guide.profile_skipped.connect(_skip_onboarding_profile)
	_onboarding_guide.input_settings_requested.connect(func() -> void:
		if _onboarding_device_page() and current_page == "home": _show_page("settings"))
	_onboarding_guide.library_requested.connect(_browse_onboarding_library)
	for button: Button in [_onboarding_guide.get_node("%Previous"), _onboarding_guide.get_node("%Next")]:
		UISelection.bind_pointer(button)
		_enable_menu_string(button)
		button.pressed.connect(_confirm_menu_button.bind(button))
	add_child(_onboarding_guide)
	_score_reading_view = preload("res://scenes/score_reading_view.tscn").instantiate()
	add_child(_score_reading_view)


func _build_home(parent: Node) -> void:
	var layout := HomeLayout.instantiate()
	parent.add_child(layout)
	home_menu = layout.get_node("HomeMenu")
	_set_text(home_menu.get_node("Title"), AppIdentity.DISPLAY_NAME)
	var pages_by_button := {"Play": "songs", "AudioLab": "latency", "Calibration": "calibration_setup",
		"Tuner": "tuner", "Settings": "settings"}
	for node_name: String in pages_by_button:
		_bind_action_button(home_menu.get_node(node_name), _show_page.bind(pages_by_button[node_name]), 0)
	_bind_action_button(home_menu.get_node("Exit"), _show_exit_confirmation, 0)
	home_start = home_menu.get_node("Play")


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
	exit_confirm_button = _button("确定退出", body, _confirm_exit, 1)
	exit_cancel_button = _button("取消", body, _cancel_exit, 6)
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
	if _closing_audio: return
	_closing_audio = true
	if is_instance_valid(backing_player):
		await backing_player.finish_playback()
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
	pause_song_title = pause_overlay.get_node("%SongTitle")
	pause_rating = pause_overlay.get_node("%Rating")
	pause_percentage = pause_overlay.get_node("%Percentage")
	pause_result = pause_overlay.get_node("%Result")
	pause_breakdown = pause_overlay.get_node("%Breakdown")
	_set_text(pause_title, "已暂停")
	_set_text(pause_overlay.get_node("%RatingCaption"), "演奏评分")
	_set_text(pause_percentage, "全 Good、延音完整且技巧全部完成 = 100%；Perfect 可超过 100%。", null, "tooltip_text")
	pause_bpm = pause_overlay.get_node("%Bpm")
	pause_bpm.value = _selected_bpm
	pause_bpm.value_changed.connect(_set_selected_bpm)
	_bind_action_button(pause_overlay.get_node("%BpmMinus"), func() -> void: pause_bpm.value -= 1)
	_bind_action_button(pause_overlay.get_node("%BpmPlus"), func() -> void: pause_bpm.value += 1)
	pause_mixer = pause_overlay.get_node("%Mixer")
	pause_mixer.set_tracks([])
	_connect_mixer(pause_mixer)
	pause_track = pause_overlay.get_node("%PracticeTrack")
	_bind_track_picker(pause_track, _on_pause_track_selected)
	_set_text(pause_overlay.get_node("%TrackCaption"), "演奏轨道")
	pause_backing_status = pause_overlay.get_node("%BackingStatus")
	pause_continue = pause_overlay.get_node("%Continue")
	_bind_action_button(pause_continue, _continue_session)
	pause_restart = pause_overlay.get_node("%Restart")
	_bind_action_button(pause_restart, _restart_session)
	_bind_action_button(pause_overlay.get_node("%Settings"), _open_pause_settings)
	_bind_action_button(pause_overlay.get_node("%AudioLab"), _open_pause_lab)
	_bind_navigation_button(pause_overlay.get_node("%Back"))
	_bind_navigation_button(pause_overlay.get_node("%Home"))
	pause_overlay.hide()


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
	_bind_action_button(calibration_result_apply, _apply_calibration)
	_bind_action_button(calibration_result_retry, _retry_calibration_result)
	_bind_navigation_button(calibration_results.get_node("%Back"))
	_bind_navigation_button(calibration_results.get_node("%Home"))
	_bind_navigation_button(calibration_results.get_node("%Settings"))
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
	_set_text(calibration_results.get_node("%LatencyCaption"), "calibration.wait_mode_hint" if feel.wait_mode else "延迟补偿")
	calibration_result_retry.disabled = not feel.capture_active or feel.calibrating or _recording_busy
	_enable_menu_string(calibration_result_retry)


func _style_pause_controls() -> void:
	if not is_instance_valid(pause_continue): return
	for field in pause_overlay.find_children("*", "LineEdit", true, false):
		field.theme_type_variation = "SettingsLineEdit" if ui_style == "vinyl" else ""
	for button in find_children("*", "Button", true, false):
		_style_action_button(button)


func _style_action_button(candidate: Variant) -> void:
	if not is_instance_valid(candidate): return
	var button := candidate as Button
	if button == null or button.is_queued_for_deletion(): return
	if button.has_meta("player_avatar") or button.has_meta("layout_owned_style"): return
	if button is OptionButton or button is CheckBox or button is CheckButton or button is ColorPickerButton: return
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
	if button.has_meta("string_shortcut"): button.get_node("StringBadge").position_in_button()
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
	var metal_ink := ui_style == "pedalboard" and type != "OnboardingPrimary"
	var show_pressed := metal_ink or ui_style == "external" or bool(button.get_meta("show_pressed_state", false))
	var pressed := theme.get_stylebox("pressed", type) if show_pressed else null
	feedback.configure(normal, hover, theme.get_stylebox("disabled", type), safe_left, safe_right, pressed, metal_ink)
	_fit_button_width.call_deferred(button)


func _set_interaction_state(state: InteractionState) -> void:
	_stop_track_preview()
	_stop_metronome_preview()
	interaction_state = state
	if is_instance_valid(_library_drag):
		_library_drag.enabled = current_page == "songs" and state == InteractionState.MENU and not _is_editor_library()
		_library_actions.enabled = _library_drag.enabled
	if current_page == "latency": _clear_lab_reading()
	if is_instance_valid(jazz_background):
		jazz_background.motion_enabled = not _is_score_editor_page(current_page) \
			and state not in [InteractionState.PAUSED, InteractionState.EXIT_CONFIRM]
	_sync_session_overlay()
	_sync_onboarding_guide()
	_sync_header_shortcuts()
	_configure_navigation()
	_sync_song_recording_controls()
	_sync_monitor_access()
	_refresh_player_ui(false)


# Both entry points display pages["game"]. Keep song identity for persistence,
# backing and results, never for deciding which live controls to draw.
func _is_performance_page() -> bool:
	return current_page in ["game", "calibration"]


func _sync_session_overlay() -> void:
	_sync_input_visibility()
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
	var opening := not pause_overlay.visible
	if complete and opening:
		pause_practice.set_options(_practice_bars.size(), _practice_options, _practice_first_bar)
	pause_overlay.visible = (interaction_state == InteractionState.PAUSED and not calibration_complete) or complete
	pause_restart.visible = current_page in ["game", "calibration"] and not complete
	pause_overlay.get_node("%AudioLab").visible = _can_open_pause_lab()
	var song := current_page == "game"
	var calibration_restart := current_page == "calibration" and not calibration_complete and _resume_needs_restart
	_pause_monitor_volume_slot.visible = song and interaction_state == InteractionState.PAUSED and not complete
	pause_rating.visible = song
	pause_result.get_parent().visible = song or calibration_restart
	pause_overlay.set_new_record(complete and _new_track_record)
	pause_breakdown.visible = song
	pause_practice.visible = song
	_update_song_transport_controls()
	if not pause_overlay.visible: return
	var song_name := _song_title(active_song) if song and not active_song.is_empty() else ""
	pause_song_title.visible = not song_name.is_empty()
	if pause_song_title.visible:
		var track_name := _practice_track_name(active_song, active_track)
		if not track_name.is_empty(): song_name += "· " + track_name
		_set_text(pause_song_title, "%s", song_name)
	_update_pause_actions()
	if is_instance_valid(pause_mixer): pause_mixer.visible = current_page == "game" and _has_backing() and not pause_mixer.track_snapshot().is_empty()
	pause_overlay.get_node("%Tracks").visible = pause_mixer.visible
	if opening and pause_mixer.visible: _sync_pause_track_picker()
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
	elif calibration_restart:
		_set_text(pause_result, "输入设置已更改，本轮将重新开始。")
	var continue_caption := "继续"
	if current_page == "calibration" and feel.phase == "complete":
		continue_caption = "返回校准"
	elif complete:
		continue_caption = "再来一次"
	elif _resume_needs_restart and current_page in ["game", "calibration"]:
		continue_caption = "重新开始"
	_set_text(pause_continue, continue_caption)
	_set_text(pause_restart, "重新校准" if current_page == "calibration" else "重新开始")


func _update_pause_actions() -> void:
	var performance := current_page == "game" or (current_page == "calibration" and feel.phase != "complete")
	var performance_ready := performance and _paused_performance_ready()
	pause_continue.disabled = performance and not performance_ready
	pause_restart.disabled = not performance_ready


func _paused_performance_ready() -> bool:
	return feel.capture_active and not feel.calibrating and (current_page != "game" or (
		_pending_pause_track < 0 and _backing_can_play(feel.phase == "complete")))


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
	if _pending_pause_track >= 0: return
	if current_page not in ["game", "calibration"]: return
	if interaction_state != InteractionState.PAUSED and not (current_page == "game" and feel.phase == "complete"): return
	if current_page == "game" and pause_practice.visible: pause_practice.apply_pending_edit()
	if pause_bpm.get_line_edit().has_focus(): pause_bpm.apply()
	if not feel.capture_active or feel.calibrating: return
	navigation.force_release()
	if not _backing_can_play(true):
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
	var section := "advanced" if _settings_return_page == "calibration" else str(_interface_settings.get_value("interface", "settings_section", "general"))
	settings_view.select_section(section)
	for key in pages: pages[key].visible = key == "settings"
	header.show()
	_set_text(page_title, "设置")
	notice.hide()
	navigation.force_release()
	_set_interaction_state(InteractionState.MENU)
	_update_calibration_controls()
	_refresh_input_labels(probe.last_frame, false)


func _can_open_pause_lab() -> bool:
	return _lab_return_page.is_empty() and current_page not in ["home", "latency", "calibration_setup"] and (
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
	_set_audio_lab_tab(_saved_audio_lab_tab())
	current_page = "latency"
	_show_page_container()
	_set_settings_header_style(false)
	_place_monitor_bar(true)
	header.show()
	_update_page_title()
	notice.hide()
	navigation.force_release()
	_set_interaction_state(InteractionState.TESTING)
	_sync_analysis_modes()
	if _lab_started_capture:
		pending_start = true
		if probe.state == "idle": _begin_capture()


func _return_from_pause_lab() -> void:
	_remember_audio_lab_tab()
	current_page = _lab_return_page
	_lab_return_page = ""
	_settings_return_page = _lab_settings_return_page
	_lab_settings_return_page = ""
	_show_page_container()
	_set_settings_header_style(current_page == "settings")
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
	_show_page_container()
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
		_stop_diagnostic_recording("pause", true)
		if feel.follow_active and feel.phase != "complete": feel.pause_follow()
	_pause_snapshot = {}
	if current_page == "game":
		pause_practice.set_options(_practice_bars.size(), _practice_options, _practice_first_bar)
	navigation.force_release()
	_set_interaction_state(InteractionState.PAUSED)
	pause_continue.grab_focus()


func _resume_test() -> void:
	_stop_track_preview()
	if interaction_state != InteractionState.PAUSED: return
	if current_page in ["game", "calibration"]:
		if not _paused_performance_ready(): return
		if _resume_needs_restart or _switching_performance_track():
			_restart_game()
			return
		if current_page == "game":
			if career != null and not career.retry_pending_round():
				_player_error(career.error)
				return
			var previous_wait_mode := feel.wait_mode
			if _playing_options != _practice_options and not feel.set_practice_options(_transport_options()): return
			_playing_options = _practice_options.duplicate()
			if career != null and feel.wait_mode != previous_wait_mode:
				career.discard_attempt()
		var resume_reference: Callable = metronome.resume_calibration_clicks if current_page == "calibration" and not feel.wait_mode else Callable()
		if not feel.resume_follow(resume_reference): return
	_input_interrupted = false
	_set_interaction_state(InteractionState.TESTING)
	if current_page in ["game", "calibration"]: _begin_diagnostic_recording()


func _sync_header_shortcuts() -> void:
	if not is_instance_valid(back_button): return
	var editor_library := _is_editor_library()
	var menu := interaction_state == InteractionState.MENU and not _onboarding_visible() and not editor_library
	_enable_menu_string(back_button, menu)
	_enable_menu_string(home_button, menu)
	for button: Button in [library_next, library_previous, library_confirm]:
		if is_instance_valid(button): _enable_menu_string(button, not editor_library)
	pause_button.visible = interaction_state == InteractionState.TESTING and not _is_performance_page()


func _build_song_library(parent: Node) -> void:
	var view := SongLibraryScene.instantiate()
	parent.add_child(view)
	_song_search = view.get_node("%SongSearch")
	_set_text(_song_search, "library.search", null, "placeholder_text")
	_set_text(_song_search, "library.search", null, "accessibility_name")
	_song_search.text_changed.connect(_song_search_changed)
	_song_search.text_submitted.connect(_confirm_library_selection.unbind(1))
	_editor_library_search = view.get_node("%EditorSearch")
	_set_text(_editor_library_search, "editor.library.search", null, "placeholder_text")
	_set_text(_editor_library_search, "editor.library.search", null, "accessibility_name")
	_editor_library_search.text_changed.connect(_editor_search_changed)
	_editor_library_search.text_submitted.connect(_confirm_library_selection.unbind(1))
	var open: Button = view.get_node("%OpenFolder")
	var add_scores: Button = view.get_node("%AddScores")
	var picker: FileDialog = view.get_node("%ScoreFileDialog")
	var open_recordings: Button = view.get_node("%OpenRecordings")
	_set_text(open, "打开曲谱文件夹")
	_set_text(add_scores, "library.add_scores")
	_set_text(picker, "library.add_scores", null, "title")
	_set_text(open_recordings, "打开录音文件夹")
	_set_text(open_recordings, "recording.folder_hint", {"folder": _recordings_path()}, "tooltip_text")
	open.pressed.connect(func() -> void: _open_song_folder(_current_library_folder()))
	add_scores.pressed.connect(_open_score_picker.bind(picker))
	picker.files_selected.connect(_import_picked_scores)
	picker.canceled.connect(func() -> void: _score_picker_destination = "")
	open_recordings.pressed.connect(_open_recordings_folder)
	var controls := view.get_node("%Navigation")
	_library_navigation_grid = controls
	(controls.get_parent() as Control).resized.connect(_update_library_navigation_columns)
	library_next = controls.get_node("%Next")
	library_previous = controls.get_node("%Previous")
	library_confirm = controls.get_node("%Confirm")
	_bind_action_button(library_next, _move_library_selection.bind(1))
	_bind_action_button(library_previous, _move_library_selection.bind(-1))
	_bind_action_button(library_confirm, _confirm_library_selection)
	library_status = view.get_node("%Status")
	song_list = view.get_node("%SongList")
	var song_scroll := song_list.get_parent() as ScrollContainer
	song_scroll.get_v_scroll_bar().value_changed.connect(_update_library_window.unbind(1))
	song_scroll.resized.connect(_update_library_window)
	_library_save_timer = Timer.new()
	_library_save_timer.one_shot = true
	_library_save_timer.wait_time = 0.4
	add_child(_library_save_timer)
	_library_save_timer.timeout.connect(_save_library_position)
	song_scroll.get_v_scroll_bar().value_changed.connect(func(_value: float) -> void:
		if current_page == "songs" and not _is_editor_library(): _library_save_timer.start())
	_library_actions = LibraryActionsScene.instantiate()
	add_child(_library_actions)
	_library_actions.setup(_library_rows, _visible_library_entries)
	_library_actions.rename_requested.connect(_rename_library_entry)
	_library_actions.delete_requested.connect(_request_library_song_delete, CONNECT_DEFERRED)
	_library_actions.move_requested.connect(func(paths: Array[String], last: bool) -> void: _reorder_library(paths, "", last))
	_library_drag = SongLibraryDrag.new()
	add_child(_library_drag)
	_library_drag.setup(song_scroll, func() -> Color: return _ui_colors().accent, _library_actions.drag_entries)
	_library_drag.setup_navigation(back_button)
	_library_drag.back_requested.connect(_go_back)
	_library_drag.target_changed.connect(_refresh_library_preview_text)
	_library_drag.transfer_requested.connect(_transfer_library_song)
	_library_drag.move_requested.connect(_reorder_library)
	library_info_card = view.get_node("%SongInfoCard")
	library_preview_title = library_info_card.get_node("%Title")
	library_preview_kind = library_info_card.get_node("%Kind")
	library_preview_info = library_info_card.get_node("%Summary")
	_library_collection_titles = SongCollectionTitles.new()
	_library_collection_titles.hide()
	_library_collection_titles.setup(library_info_card.get_parent(), _library_caption_for_path)
	library_info_card.add_child(_library_collection_titles)


func _bind_preparation_recording(checkbox: CheckBox) -> void:
	_bind_audio_checkbox(checkbox, "recording.once")
	checkbox.toggled.connect(func(enabled: bool) -> void:
		if diagnostic_record_switch.button_pressed: checkbox.set_pressed_no_signal(true)
		else: _record_next_song = enabled)


func _build_song_detail(parent: Node) -> void:
	var detail := SongDetail.instantiate()
	parent.add_child(detail)
	_prep_record_song = detail.get_node("%RecordSong")
	_prep_monitor_switch = detail.get_node("%GuitarSound")
	_bind_audio_checkbox(_prep_monitor_switch, "吉他声音")
	_prep_monitor_switch.toggled.connect(_on_monitor_toggled)
	_bind_preparation_recording(_prep_record_song)
	song_info_card = detail.get_node("%SongInfoCard")
	song_info = detail.get_node("%Title")
	song_track_best = detail.get_node("%BestResult")
	song_track = detail.get_node("%PracticeTrack")
	_song_track_parent = song_track.get_parent()
	_song_track_owner = song_track.owner
	_bind_track_picker(song_track, _on_practice_track_selected)
	detail_practice = detail.get_node("%PracticeControls")
	detail_practice.options_changed.connect(_edit_practice_options)
	_set_text(detail.get_node("%TrackCaption"), "演奏轨道")
	song_track_info = detail.get_node("%TrackInfo")
	song_bpm = detail.get_node("%Bpm")
	song_bpm.value_changed.connect(_set_selected_bpm)
	var minus := detail.get_node("%BpmMinus") as Button
	var plus := detail.get_node("%BpmPlus") as Button
	# The ticket notch depends on the button's own size. Keep its padding
	# current even when mixer rows are the only controls being laid out.
	for step: Button in [minus, plus]:
		step.resized.connect(_style_action_button.bind(step), CONNECT_DEFERRED)
	minus.pressed.connect(func() -> void: song_bpm.value -= 1)
	plus.pressed.connect(func() -> void: song_bpm.value += 1)
	song_bpm_reset = detail.get_node("%RestoreBpm")
	_scale_key_row = detail.get_node("%ScaleKeyRow")
	_scale_key_row.key_requested.connect(_request_scale_key)
	_bind_action_button(song_bpm_reset, _restore_default_bpm)
	detail_backing_panel = detail.get_node("BackingPanel")
	score_tabs = detail.get_node("%ScoreTabs")
	score_preview = detail.get_node("%乐谱预览")
	detail_mixer = score_preview.get_node("%Mixer")
	detail_mixer.set_tracks([])
	_connect_mixer(detail_mixer)
	score_preview.preview_requested.connect(_preview_mix)
	score_preview.fullscreen_requested.connect(_toggle_score_fullscreen.bind(score_preview))
	score_preview.reading_preferences_changed.connect(_remember_score_reading.bind(score_preview))
	score_preview.mixer_toggled.connect(detail_mixer.set_panel_expanded)
	score_preview.mixer_preference_changed.connect(func(expanded: bool) -> void:
		_set_score_reading_preference(score_preview, {"mixer": expanded}))
	score_tabs.tab_changed.connect(func(index: int) -> void:
		if index != 0: _stop_track_preview()
		_set_score_reading_preference(score_preview, {"tab": index}))
	backing_status = detail.get_node("%BackingStatus")
	song_start = detail.get_node("%Start")
	_bind_action_button(song_start, _start_selected_song)


func _score_reading_key(preview: Control) -> String:
	return "calibration" if preview == _calibration_score_preview else SongPreferences.entry_key(selected_song)


func _restore_score_reading(preview: Control, tabs: TabContainer, has_mixer: bool) -> void:
	var saved := SongPreferences.reading(_interface_settings, _score_reading_key(preview))
	_restoring_score_reading = true
	preview.set_reading_preferences(saved)
	preview.restore_mixer_preference(has_mixer and saved.get("mixer", false) == true)
	var tab: Variant = saved.get("tab", 0)
	tabs.current_tab = tab if tab is int and tab >= 0 and tab < tabs.get_tab_count() else 0
	_restoring_score_reading = false


func _remember_score_reading(preview: Control) -> void:
	_set_score_reading_preference(preview, preview.reading_preferences())


func _set_score_reading_preference(preview: Control, changes: Dictionary) -> void:
	var key := _score_reading_key(preview)
	if _restoring_score_reading or key.is_empty(): return
	SongPreferences.update_reading(_interface_settings, key, changes)
	# A pinch can deliver several events in one frame. Save once per batch.
	if _reading_save_pending: return
	_reading_save_pending = true
	get_tree().create_timer(0.3).timeout.connect(_save_score_reading_preferences)


func _save_score_reading_preferences() -> void:
	if not _reading_save_pending: return
	_reading_save_pending = false
	if _save_settings() != OK: push_warning("Could not save score reading preferences.")


func _toggle_score_fullscreen(preview: Control) -> void:
	if _fullscreen_score_preview != null:
		_close_score_fullscreen()
		return
	if not preview.is_visible_in_tree(): return
	_fullscreen_score_preview = preview
	_score_preview_parent = preview.get_parent()
	_score_preview_owner = preview.owner
	preview.reparent(_score_reading_view.get_node("Inset"), false)
	if preview == score_preview and song_track.item_count > 1:
		var track_slot: Control = preview.get_node("%FullscreenTrackSlot")
		_song_track_style = song_track.theme_type_variation
		_song_track_height = song_track.custom_minimum_size.y
		song_track.reparent(track_slot, false)
		song_track.theme_type_variation = &"ScorePreviewTrack"
		song_track.custom_minimum_size.y = preview.get_node("%PreviewPlay").custom_minimum_size.y
		_apply_font_roles(song_track)
		track_slot.show()
	preview.set_fullscreen_preview(true)
	_score_reading_view.show()
	_show_page_container()
	_sync_onboarding_guide()
	navigation.force_release()
	_focus_visible_button.call_deferred(preview.get_node("%Fullscreen"))


func _close_score_fullscreen(restore_focus := true) -> void:
	var preview := _fullscreen_score_preview
	if preview == null: return
	_fullscreen_score_preview = null
	_score_reading_view.hide()
	var track_slot: Control = preview.get_node("%FullscreenTrackSlot")
	if song_track.get_parent() == track_slot:
		song_track.get_popup().hide()
		song_track.reparent(_song_track_parent, false)
		song_track.owner = _song_track_owner
		song_track.theme_type_variation = _song_track_style
		song_track.custom_minimum_size.y = _song_track_height
		_apply_font_roles(song_track)
		track_slot.hide()
	preview.reparent(_score_preview_parent, false)
	# Restore the preparation scene's unique-name lookup after reparenting.
	preview.owner = _score_preview_owner
	_score_preview_parent = null
	_score_preview_owner = null
	preview.set_fullscreen_preview(false)
	_show_page_container()
	_sync_onboarding_guide()
	navigation.force_release()
	if restore_focus: _focus_visible_button.call_deferred(preview.get_node("%Fullscreen"))


func _request_fingering_exit(target: String) -> void:
	_fingering_exit = target
	_midi_fingering_panel.request_close()


func _close_midi_fingering() -> void:
	get_tree().auto_accept_quit = true
	current_page = "song_detail"
	if _fingering_exit == "quit":
		_exit_application()
		return
	_score_editor.accept_saved_document(selected_song, str(_selected_song_track().get("id", "")))
	_show_page(_fingering_exit)


func _save_midi_fingerings(changes: Dictionary) -> void:
	if _fingering_save_thread != null: return
	var path := str(selected_song.get("path", ""))
	var source_hash := str(selected_song.get("source_sha256", ""))
	_fingering_save_thread = Thread.new()
	if _fingering_save_thread.start(_save_and_load_midi.bind(path, _selected_song_track(), changes.duplicate(true), source_hash)) != OK:
		_fingering_save_thread = null
		_midi_fingering_panel.finish_save(tr("无法保存弦品，请确认曲谱文件可写。"))


static func _save_and_load_midi(path: String, track: Dictionary, changes: Dictionary, source_hash: String) -> Dictionary:
	var saved := Midi.save_fingerings(path, track, changes, source_hash)
	if not bool(saved.get("ok", false)): return saved
	var song := ChartLibrary.load_song(path)
	if not bool(song.get("ok", false)) or song.get("source_sha256", "") != saved.get("source_sha256", ""):
		return {"ok": false, "saved": true}
	return {"ok": true, "song": song}


func _poll_midi_fingering_save() -> void:
	if _fingering_save_thread == null or _fingering_save_thread.is_alive(): return
	var result: Dictionary = _fingering_save_thread.wait_to_finish()
	_fingering_save_thread = null
	if not bool(result.get("ok", false)):
		if result.get("saved", false):
			_library_cache.erase(str(selected_song.get("path", "")))
			_selected_catalog_song = {}
			_midi_fingering_panel.finish_save()
			_midi_fingering_panel.show_save_notice(tr("midi.fingering.reload_failed"))
		else: _midi_fingering_panel.finish_save(ScoreIssue.describe(result.get("issue", {}), str(result.get("error", "")), false))
		return
	var song: Dictionary = result.song
	var path := str(song["path"])
	_library_cache[path] = song
	_selected_catalog_song = song
	selected_song = _copy_song_tracks(song)
	var tracks_by_id := {}
	for track: Dictionary in selected_song["tracks"]: tracks_by_id[track["id"]] = track
	for index in song_track.item_count:
		var previous: Dictionary = song_track.get_item_metadata(index)
		song_track.set_item_metadata(index, tracks_by_id[previous["id"]])
	_preview_note_source = []
	_preview_note_plan = {}
	_preview_staff_source = {}
	_preview_staff_plan = {}
	_backing_preparation.refresh_render_sources(selected_song)
	var row: Button = _library_rows.get(path)
	if is_instance_valid(row): _set_library_song(row, song)
	_midi_fingering_panel.finish_save("", _selected_song_track(), _score_display_song(selected_song))


func _ensure_score_editor() -> void:
	if is_instance_valid(_score_editor): return
	_score_shell = (load(SCORE_EDITOR_SHELL_PATH) as PackedScene).instantiate()
	_score_shell.hide()
	add_child(_score_shell)
	_midi_fingering_panel = (load(SCORE_EDITOR_FINGERINGS_PATH) as PackedScene).instantiate()
	_score_shell.get_node("%Fingering").add_child(_midi_fingering_panel)
	_midi_fingering_panel.save_requested.connect(_save_midi_fingerings)
	_midi_fingering_panel.closed.connect(_close_midi_fingering)
	var editor_back: Button = _score_shell.get_node("%BackButton")
	var editor_home: Button = _score_shell.get_node("%HomeButton")
	_bind_action_button(editor_back, _go_back)
	_bind_action_button(editor_home, _show_page.bind("home"))
	_score_workspace = _score_shell.get_node("%Workspace")
	_score_metadata = _score_shell.get_node("%Metadata")
	_score_notes = _score_workspace.note_workspace()
	_score_workspace.bind_chrome(_score_shell)
	var editor_preview: Control = _score_notes.get_node("%Preview")
	_score_notes.notation_preference_changed.connect(func(mode: String) -> void:
		_score_workspace.preferred_notation = mode
		_save_score_editor_preference(mode, "notation"))
	editor_preview.reading_preferences_changed.connect(func() -> void:
		_save_score_editor_preference(editor_preview.reading_zoom(), "zoom"))
	editor_preview.editor_audition_metronome_toggled.connect(_save_score_editor_preference.bind("audition_metronome"))
	editor_preview.editor_audition_rate_changed.connect(func() -> void:
		_save_score_editor_preference(editor_preview.editor_audition_rate_percent(), "audition_rate"))
	_score_metadata.proof_locale_selected.connect(_save_score_editor_preference.bind("proof_locale"))
	_apply_score_editor_preferences()
	_score_notes.close_canceled.connect(func() -> void:
		_after_editor_close = Callable()
		_keep_editor_open_after_close = false)
	pages["score_editor"] = _score_workspace
	pages["score_editor_metadata"] = _score_metadata
	_apply_ui_colors(_score_shell)
	_apply_font_roles(_score_shell)
	_score_editor = load(SCORE_EDITOR_SESSION_PATH).new()
	add_child(_score_editor)
	_score_editor.title_for_display = _song_title
	_score_editor.preferred_track_for_path = _preferred_score_editor_track
	_score_editor.preferred_track_selected.connect(_remember_score_editor_track)
	_score_editor.bind_workspace(_score_workspace)
	# bind_workspace creates the legacy conversion dialogs.
	_style_score_editor_shell(_ui_colors())
	_score_workspace.before_change = func(action: Callable) -> void: _run_editor_action(action, true)
	_score_workspace.open_requested.connect(_run_editor_action.bind(_open_editor_library))
	_score_workspace.external_open_requested.connect(_score_editor.open_picker)
	_score_editor.before_open_document = func(path: String) -> void:
		_run_editor_action(_score_editor.load_document.bind(path), true)
	_score_editor.document_changed.connect(_refresh_editor_collection_action)
	_score_editor.track_ready.connect(_edit_loaded_score)
	_score_notes.active_source_track_changed.connect(_score_editor.restore_editor_track)
	var audition: Node = load(SCORE_EDITOR_AUDITION_PATH).new()
	audition.name = "ScoreEditorAudition"
	add_child(audition)
	audition.setup(_backing_preparation, _stored_audio_level.bind("metronome_volume"), _loudness_cache_root)
	var backing_level := _stored_audio_level.bind("backing_volume")
	_score_notes.get_node("%PitchPreview").audition_level = backing_level
	var editor_shortcut_blocked := func() -> bool:
		return _score_editor.has_open_dialog() or _score_workspace.has_preview_dialog() \
			or (is_instance_valid(_score_collections) and _score_collections.has_open_dialog())
	audition.bind(editor_preview, _score_notes.editor_audition_request, backing_level,
		editor_shortcut_blocked, _score_notes.audition_start_beat, _score_notes.editor_audition_tracks)
	_score_notes.audition_source_changed.connect(func() -> void: audition.stop())
	audition.revision_paper_ready.connect(_score_notes.show_audition_paper)
	audition.revision_paper_closed.connect(_score_notes.clear_audition_paper)
	_score_editor.document_changed.connect(func() -> void: audition.stop())
	_score_workspace.track_selected.connect(func(_index: int) -> void: audition.stop())
	_score_workspace.fingering_requested.connect(_run_editor_action.bind(_open_editor_fingering))
	_score_workspace.new_requested.connect(_run_editor_action.bind(_open_editor_notes.bind(true), true))
	_score_workspace.metadata_requested.connect(_open_editor_metadata)
	_score_metadata.draft_applied.connect(func(info: Dictionary) -> void:
		_score_notes.apply_draft_metadata(info, _score_metadata.source_snapshot()))
	_score_workspace.trial_requested.connect(_run_editor_action.bind(_prepare_editor_trial))
	_score_workspace.export_requested.connect(_export_editor_score.bind(false))
	_score_workspace.export_collection_requested.connect(_export_editor_score.bind(true))
	for form: Control in [_score_metadata, _score_notes]:
		form.closed.connect(_close_editor_form)
		form.saved.connect(_reload_saved_editor_song)
	for control: Control in [_score_workspace, _score_metadata, _score_notes]:
		_apply_ui_colors(control)
		_apply_font_roles(control)
		_refresh_button_widths(control)


func _apply_score_editor_preferences() -> void:
	if not is_instance_valid(_score_notes): return
	var notation := str(_interface_settings.get_value("score_editor", "notation", "both"))
	_score_workspace.preferred_notation = notation if notation in NOTATION_MODES else "both"
	_score_notes.set_preferred_notation(_score_workspace.preferred_notation)
	var preview: Control = _score_notes.get_node("%Preview")
	var zoom: Variant = _interface_settings.get_value("score_editor", "zoom", 1.0)
	preview.set_reading_zoom(float(zoom) if zoom is float or zoom is int else 1.0)
	var rate: Variant = _interface_settings.get_value("score_editor", "audition_rate", 100)
	var metronome_enabled: Variant = _interface_settings.get_value("score_editor", "audition_metronome", false)
	preview.set_editor_audition_preferences(rate if rate is int else 100, metronome_enabled is bool and metronome_enabled)
	_score_metadata.set_preferred_proof_locale(_interface_settings.get_value("score_editor", "proof_locale", false))


func _save_score_editor_preference(value: Variant, key: String) -> void:
	if _interface_settings.has_section_key("score_editor", key) and _interface_settings.get_value("score_editor", key) == value: return
	_interface_settings.set_value("score_editor", key, value)
	if _save_settings() != OK: push_warning("Could not save score editor preferences.")


func _preferred_score_editor_track(path: String) -> String:
	var key := SongPreferences.entry_key({"path": path})
	return str(_interface_settings.get_value("score_editor_tracks", key, "")) if not key.is_empty() else ""


func _remember_score_editor_track(path: String, track_id: String) -> void:
	var key := SongPreferences.entry_key({"path": path})
	if key.is_empty() or track_id.is_empty() or _interface_settings.get_value("score_editor_tracks", key, "") == track_id: return
	_interface_settings.set_value("score_editor_tracks", key, track_id)
	if _save_settings() != OK: push_warning("Could not save score editor track preference.")


func _editor_collection_source() -> String:
	var score := ProjectSettings.globalize_path(str(_score_editor.song.get("path", ""))).simplify_path()
	var root := ProjectSettings.globalize_path(library_folder).simplify_path().trim_suffix("/")
	if not score.begins_with(root + "/"): return ""
	var relative := score.trim_prefix(root + "/")
	if not relative.contains("/"): return ""
	var folder := root.path_join(relative.get_slice("/", 0))
	if score.get_base_dir() == folder and ChartLibrary._is_single_score_bundle(folder): return ""
	return folder


func _refresh_editor_collection_action() -> void:
	_score_workspace.set_collection_available(not _score_editor.song.is_empty())


func _export_editor_score(collection: bool) -> void:
	if current_page not in ["score_editor", "score_editor_notes"] or (current_page == "score_editor_notes" and _score_notes.is_new_score()): return
	if current_page == "score_editor_notes" and not _score_notes.require_saved_score(): return
	var score := str(_score_editor.song.get("path", ""))
	if score.is_empty(): return
	var source := _editor_collection_source() if collection else score
	if source.is_empty():
		_collection_dialogs().choose_collection_source(score.get_base_dir())
		return
	var filename := source.get_file() if collection else source.get_file().get_basename()
	_collection_dialogs().choose_export(source, filename + ".zip", collection)


func _collection_dialogs() -> Node:
	if not is_instance_valid(_score_collections):
		_score_collections = load(SCORE_EDITOR_COLLECTIONS_PATH).new()
		add_child(_score_collections)
		_score_collections.apply_theme(theme)
		_score_collections.imported.connect(_on_collection_imported)
		_score_collections.exported.connect(_on_collection_exported)
	_score_collections.library_root = library_folder
	return _score_collections


func _on_collection_imported(result: Dictionary) -> void:
	if result.get("ok", false):
		_library_drop_errors.clear()
		_check_library_changes(true)
	else:
		_library_drop_errors = [{"file": result.get("name", ""), "issue": result.get("issue", {}),
			"fallback": result.get("error", "")}]
	_update_library_status()


func _on_collection_exported(result: Dictionary) -> void:
	if result.get("ok", false):
		var copied: bool = result.get("to_library", false)
		if copied: _check_library_changes(true)
		_score_workspace.set_status(tr("editor.archive.copied_to_library" if copied else "editor.archive.exported"))
	else: _score_workspace.set_status(ScoreIssue.describe(result.get("issue", {}), str(result.get("error", "")), false))


func _open_editor_fingering() -> void:
	if not _prepare_editor_selection(false): return
	var track := _selected_song_track()
	if selected_song.get("format") != "midi" or track.get("notes", []).is_empty():
		_show_page("score_editor")
		return
	_fingering_exit = "score_editor"
	_midi_fingering_panel.open_score(_score_display_song(selected_song), track, music_display)
	current_page = "midi_fingering"
	get_tree().auto_accept_quit = false
	_show_page_container()
	navigation.force_release()
	_set_interaction_state(InteractionState.MENU)


func _prepare_editor_trial() -> void:
	_prepare_editor_selection(true)


func _prepare_editor_selection(trial: bool) -> bool:
	if current_page != "score_editor" or not _score_editor.track.get("playable", false): return false
	var track_id := str(_score_editor.track.get("id", ""))
	_select_song(_score_editor.song, trial)
	if current_page != "song_detail": return false
	for index in song_track.item_count:
		var track: Dictionary = song_track.get_item_metadata(index)
		if str(track.get("id", "")) != track_id or index == song_track.selected: continue
		song_track.select(index)
		_on_practice_track_selected(index)
		break
	return str(_selected_song_track().get("id", "")) == track_id


func _open_editor_metadata() -> void:
	if current_page not in ["score_editor", "score_editor_notes"] or _score_editor.is_loading(): return
	if current_page == "score_editor_notes" and not _score_notes.can_request_close(): return
	if current_page == "score_editor_notes" and _score_notes.is_new_score():
		_score_metadata.open_draft(_score_notes.draft_metadata(), _score_notes.metadata_paper_track())
	else:
		if _score_editor.song.is_empty(): return
		_score_metadata.open(_score_editor.song, _score_notes.metadata_paper_track(), _score_notes.metadata_working_document())
	_score_metadata_return = current_page
	_metadata_exit = "score_editor"
	current_page = "score_editor_metadata"
	_show_page_container()
	get_tree().auto_accept_quit = false


func _edit_loaded_score() -> void:
	if current_page not in ["score_editor", "score_editor_notes"] or _score_editor.is_loading(): return
	var song: Dictionary = _score_editor.song
	var track: Dictionary = _score_editor.track
	var format := str(song.get("format", ""))
	var writable := not track.is_empty() and (format in ["midi", "musicxml"] or (
		format == "guitar_pro" and str(song.get("path", "")).get_extension().to_lower() in ChartLibrary.GUITAR_PRO_EDIT_EXTENSIONS))
	if not writable:
		current_page = "score_editor"
		_score_workspace.show_browser()
		_show_page_container()
		get_tree().auto_accept_quit = true
		return
	if _score_notes.is_editing(song, track):
		_score_notes.refresh_saved_paper(_score_display_song(song), track)
		current_page = "score_editor_notes"
		_show_page_container()
		get_tree().auto_accept_quit = false
		return
	if current_page == "score_editor_notes" and _score_notes.is_editing_document(song) and _score_notes.choose_working_track(track):
		return
	_open_editor_notes(false)


func _run_editor_action(action: Callable, keep_open := false) -> void:
	if current_page != "score_editor_notes":
		action.call()
		return
	if not _score_notes.can_request_close(): return
	_after_editor_close = action
	_keep_editor_open_after_close = keep_open
	_request_editor_form_exit("score_editor")


func _open_editor_notes(create: bool) -> void:
	if current_page not in ["score_editor", "score_editor_notes"]: return
	_metadata_exit = "score_editor"
	if create: _score_notes.open_draft(library_folder, music_display, _score_workspace.preferred_notation)
	else:
		var song: Dictionary = _score_editor.song
		if song.is_empty(): return
		var history_id := ChartLibrary.history_id(str(song.path), str(song.get("original_sha256", "")))
		_score_notes.open_score(_score_display_song(song), _score_editor.track, music_display, history_id,
			_score_workspace.preferred_notation)
	if current_page == "score_editor": _show_page("score_editor_notes")
	else: _show_page_container()
	_score_notes.get_node("%Preview").grab_focus()
	get_tree().auto_accept_quit = false


func _reload_saved_editor_song(path: String) -> void:
	var track_id: String = _score_notes.active_source_track_id() if current_page == "score_editor_notes" else str(_score_editor.track.get("id", ""))
	# The background catalog refresh waits until we leave the editor. An
	# immediate reopen must see the saved track list before that refresh.
	var absolute := ProjectSettings.globalize_path(path).simplify_path()
	for key: String in [path, absolute, ProjectSettings.localize_path(absolute)]:
		_library_cache.erase(key)
		if _library_import_path == key: _library_import_path = ""
	_score_editor.load_document(path, track_id)
	_check_library_changes(true)


func _active_editor_form() -> Control:
	return _score_metadata if current_page == "score_editor_metadata" else _score_notes


func _request_editor_form_exit(target: String) -> void:
	_metadata_exit = target
	_active_editor_form().request_close()


func _close_editor_form() -> void:
	if current_page == "score_editor_metadata":
		var destination := _metadata_exit
		current_page = _score_metadata_return
		_show_page_container()
		get_tree().auto_accept_quit = current_page != "score_editor_notes"
		if destination == "score_editor":
			if not _score_notes.is_new_score() and not _score_notes.has_track_changes(): _edit_loaded_score()
		elif current_page == "score_editor_notes":
			_request_editor_form_exit(destination)
		elif destination == "quit":
			_exit_application()
		else:
			_show_page(destination)
		return
	var action := _after_editor_close
	var keep_open := _keep_editor_open_after_close
	_after_editor_close = Callable()
	_keep_editor_open_after_close = false
	if action.is_valid() and keep_open:
		action.call()
		return
	get_tree().auto_accept_quit = true
	current_page = "score_editor"
	if action.is_valid():
		_show_page_container()
		action.call()
		return
	if _metadata_exit == "quit": _exit_application()
	else: _show_page(_metadata_exit)


func _ensure_calibration_setup() -> void:
	if is_instance_valid(calibration_setup_detail): return
	var detail: Control = (load("res://scenes/calibration_setup.tscn") as PackedScene).instantiate()
	pages["calibration_setup"].add_child(detail)
	_bind_calibration_setup(detail)
	_refresh_tab_titles()
	_apply_ui_colors(detail)
	_apply_font_roles(detail)
	_refresh_button_widths(detail)


func _bind_calibration_setup(detail: Control) -> void:
	calibration_setup_detail = detail
	_calibration_record_song = detail.get_node("%RecordSong")
	_bind_preparation_recording(_calibration_record_song)
	var guitar_sound: CheckBox = detail.get_node("%GuitarSound")
	_bind_audio_checkbox(guitar_sound, "吉他声音")
	guitar_sound.disabled = true
	guitar_sound.set_pressed_no_signal(false)
	_set_text(guitar_sound, "calibration.monitor_muted", null, "tooltip_text")
	calibration_score_tabs = detail.get_node("%ScoreTabs")
	_calibration_score_preview = detail.get_node("%乐谱预览")
	_calibration_score_preview.fullscreen_requested.connect(_toggle_score_fullscreen.bind(_calibration_score_preview))
	_calibration_score_preview.reading_preferences_changed.connect(_remember_score_reading.bind(_calibration_score_preview))
	calibration_score_tabs.tab_changed.connect(func(index: int) -> void:
		_set_score_reading_preference(_calibration_score_preview, {"tab": index}))
	_restore_score_reading(_calibration_score_preview, calibration_score_tabs, false)
	_set_text(detail.get_node("%Title"), "延迟校准")
	calibration_practice = detail.get_node("%PracticeControls")
	calibration_practice.options_changed.connect(_update_calibration_hint.unbind(2))
	calibration_setup_bpm = detail.get_node("%Bpm")
	calibration_setup_bpm.value_changed.connect(func(value: float) -> void:
		if _lab_return_page.is_empty(): _set_selected_bpm(value))
	detail.get_node("%BpmMinus").pressed.connect(func() -> void: calibration_setup_bpm.value -= 1)
	detail.get_node("%BpmPlus").pressed.connect(func() -> void: calibration_setup_bpm.value += 1)
	calibration_bpm_reset = detail.get_node("%RestoreBpm")
	_bind_action_button(calibration_bpm_reset, _restore_default_bpm)
	calibration_start = detail.get_node("%Start")
	calibration_start.text = "开始校准"
	_bind_action_button(calibration_start, _start_calibration)
	_update_calibration_info()


func _update_calibration_hint() -> void:
	var hint := calibration_setup_detail.get_node("%BackingStatus") as Label
	_set_text(hint, "calibration.wait_mode_hint" if calibration_practice.is_wait_mode() else "")


func _update_calibration_info() -> void:
	if not is_instance_valid(calibration_setup_detail): return
	var track := Feel.calibration_chart(calibration_setup_bpm.value)
	track["name"] = Locale.message("calibration.open_first", {"pitch": music_display.pitch(64)})
	track["score_bars"] = ChartLibrary.Midi.score_bars(track)
	var song := {"title": tr("延迟校准"), "composer": "Gugu Groove",
		"description": tr("先 8 个四分音符，再 16 个八分音符 · 四拍预备")}
	var info := _song_info_fields(song, track)
	var seconds := roundi(info.duration_seconds)
	@warning_ignore("integer_division")
	var duration := "%d:%02d" % [seconds / 60, seconds % 60]
	_set_text(calibration_setup_detail.get_node("%TrackInfo"), "%d BPM · %s 拍\n%d 个音符 · 时长 %s",
		[roundi(track.bpm), "4/4", track.note_count, duration])
	_calibration_score_preview.set_score(song, track)
	calibration_setup_detail.get_node("%SongInfoCard").show_song(track, song.title, info)


func _start_calibration() -> void:
	if current_page != "calibration_setup" or not _lab_return_page.is_empty(): return
	if probe.state == "error":
		_probe_problem(probe.state_detail)
		return
	if calibration_setup_bpm.get_line_edit().has_focus(): calibration_setup_bpm.apply()
	_selected_bpm = calibration_setup_bpm.value
	_show_page("calibration")


func _refresh_songs(force_reload := false, stamp := "") -> void:
	if stamp.is_empty() and force_reload:
		stamp = ChartLibrary.fingerprint(library_folder)
		_library_catalog = ChartLibrary.list_entries(library_folder)
		_library_collections.clear()
	elif stamp.is_empty():
		stamp = _library_stamp
	var catalog_changed := force_reload or stamp != _library_stamp
	if catalog_changed:
		var refresh := not _library_stamp.is_empty() or force_reload
		_library_stamp = stamp
		if refresh:
			_library_cache.clear()
			_library_localized_songs.clear()
			_library_rating_rows.clear()
			if is_instance_valid(player_panel) and player_panel.visible: player_panel.refresh_song_titles()
			_library_queue.clear()
			# Let displaced workers finish, then load the current contents.
			_library_import_path = ""
			_library_open_path = ""
			_backing_preparation.clear_queue()
			_library_errors.clear()
			if FileAccess.file_exists(_library_pending_open): _queue_library_import(_library_pending_open)
			else: _library_pending_open = ""
	if _library_catalog == null and not ChartLibrary.can_read_small_catalog(library_folder):
		_check_library_changes()
		_update_library_status()
		return
	var collections := {}
	if _library_catalog != null:
		for entry: Dictionary in _library_catalog:
			if entry.kind == "collection":
				collections[entry.path] = entry.files
				if entry.has("rows"): _library_collections[entry.path] = entry.rows
		if not _library_collection.is_empty() and not collections.has(_library_collection):
			_library_collection = ""
			if not _is_editor_library(): _reset_song_search()
	elif not _library_collection.is_empty() and not DirAccess.dir_exists_absolute(_library_collection):
		_library_collection = ""
		if not _is_editor_library(): _reset_song_search()
	if _library_drag.current_collection() != _library_collection: _library_actions.reset()
	_library_drag.collection_path(_library_collection)
	var query := _editor_library_search.text.strip_edges().to_lower() if _is_editor_library() else ""
	var list_key := _library_collection if query.is_empty() else _library_collection + "\n" + query
	var same_list: bool = _library_rendered_collection == list_key
	if same_list and not catalog_changed:
		_apply_library_selection_and_filter()
		return
	var previous_titles := {}
	if same_list and not _is_editor_library():
		if current_page == "songs" and not _library_needs_position and _song_list_return.is_empty(): _remember_song_list()
		if not _song_search.text.strip_edges().is_empty():
			# File names can differ from imported titles. Keep matching rows in
			# place while the refreshed metadata is loading in the background.
			for path: String in _library_rows:
				var row: Button = _library_rows[path]
				previous_titles[path] = row.text.get_slice("\n", 0)
	var previous := _library_restore_selection
	if previous.is_empty() and _library_collection.is_empty(): previous = _library_root_selection
	if _library_restore_selection.is_empty() and is_instance_valid(library_primary):
		previous = str(library_primary.get_meta("entry", {}).get("path", previous))
	_library_restore_selection = ""
	_library_rendered_collection = list_key
	var entries: Array[Dictionary]
	if _library_catalog == null:
		entries = ChartLibrary.list_entries(library_folder, _library_collection)
	elif _library_collection.is_empty():
		entries = _library_catalog
	else:
		if _library_collections.has(_library_collection): entries = _library_collections[_library_collection]
		else: entries = ChartLibrary.collection_entries(_library_collection, collections[_library_collection])
	if not query.is_empty():
		entries = _editor_search_results(entries, query)
	_library_entries = entries
	if entries.size() > ChartLibrary.LARGE_CATALOG_SIZE:
		if not is_instance_valid(_library_window):
			_clear_library_rows()
			_library_window = SongLibraryWindow.new()
			_library_window.setup(song_list.get_parent(), _library_rows, _make_library_row, _fill_virtual_library_row)
			song_list.add_child(_library_window)
		library_primary = null
		_filter_virtual_library(previous)
		_apply_library_selection_and_filter()
		return
	_clear_library_rows()
	var first: Button = null
	var selected: Button
	for entry: Dictionary in entries:
		var button := _make_library_row(song_list)
		_library_rows[entry.path] = button
		_fill_library_row(button, entry)
		if str(entry.path) == previous: selected = button
		if first == null: first = button
	library_primary = selected if selected != null else first
	_library_count = entries.size()
	_refresh_library_captions(null, previous_titles)
	_apply_font_roles(song_list)
	_refresh_button_widths(song_list)
	_apply_library_selection_and_filter()


func _clear_library_rows() -> void:
	for child in song_list.get_children():
		song_list.remove_child(child)
		child.queue_free()
	_library_rows.clear()
	_library_window = null


func _make_library_row(parent: Node) -> Button:
	var button := SongLibraryRow.instantiate() as Button
	if parent == _library_window: button.set_meta("library_virtual_row", true)
	_bind_action_button(button, func() -> void: _open_library_entry(button.get_meta("entry")), 0)
	parent.add_child(button)
	_library_drag.bind_row(button)
	_library_actions.bind_row(button)
	_bind_library_item(button)
	if parent == _library_window: _apply_font_roles(button)
	return button


func _fill_library_row(button: Button, entry: Dictionary) -> void:
	button.set_meta("entry", entry)
	_library_actions.paint_row(button, entry.path)
	button.remove_meta("song")
	button.remove_meta("song_id")
	button.remove_meta("library_search_query")
	if entry.kind != "song": return
	if _library_cache.has(entry.path): _set_library_song(button, _library_cache[entry.path])
	if not button.has_meta("song_id"): _library_ratings_dirty = not _library_bests.is_empty()


func _fill_virtual_library_row(button: Button, entry: Dictionary) -> void:
	_fill_library_row(button, entry)
	if not _is_editor_library(): button.set_meta("library_search_query", _song_search.text.strip_edges())
	_refresh_library_captions(button)
	# The theme and typography survive reuse. Width is fitted by the normal
	# resize hook, except when a recycled row changes between song/collection.
	if bool(button.get_meta("library_was_song", false)) != (entry.kind == "song"):
		button.set_meta("library_was_song", entry.kind == "song")
		_style_action_button(button)


func _filter_virtual_library(previous: String) -> void:
	var query := "" if _is_editor_library() else _song_search.text.strip_edges().to_lower()
	_library_visible_entries = _library_entries
	if not query.is_empty():
		_ensure_library_search_locale()
		_library_visible_entries = _library_entries.filter(func(entry: Dictionary) -> bool:
			return entry.kind == "song" and _library_search_title(entry).contains(query))
	_library_visible_indices.clear()
	for index in _library_visible_entries.size():
		_library_visible_indices[_library_visible_entries[index].path] = index
	_library_count = _library_visible_entries.size()
	_library_window.set_entries(_library_visible_entries)
	library_primary = null
	if _library_count > 0:
		var index: int = _library_visible_indices.get(previous, 0)
		var entry := _library_visible_entries[index]
		_library_window.ensure_row(index)
		library_primary = _library_rows[entry.path]


func _update_library_window() -> void:
	if is_instance_valid(_library_window) and current_page == "songs":
		_library_window.update_rows(str(_library_location().selected))


func _ensure_library_search_locale() -> void:
	var locale := _song_metadata_locale()
	if locale != _library_search_locale:
		_library_search_locale = locale
		_library_search_titles.clear()


func _library_search_title(entry: Dictionary) -> String:
	if not _library_search_titles.has(entry.path):
		var song: Dictionary = _library_cache.get(entry.path, _library_captions.get(entry.path, {}))
		_library_search_titles[entry.path] = (_song_title(song) if song.get("ok", not song.is_empty()) else str(entry.title)).to_lower()
	return _library_search_titles[entry.path]


func _song_search_changed(_value: String) -> void:
	_library_drag.cancel()
	_library_actions.reset()
	_library_pending_open = ""
	_song_list_return.clear()
	var previous := str(_library_location().selected)
	library_primary = null # A fresh query starts on the first matching song.
	_filter_song_list()
	_library_actions.update_list(str(_library_location().selected))
	(song_list.get_parent() as ScrollContainer).scroll_vertical = 0
	_update_library_status()
	if previous != str(_library_location().selected): _prepare_library_selection()
	elif library_primary == null: _refresh_library_preview_text()


func _filter_song_list() -> void:
	if is_instance_valid(_library_window):
		_filter_virtual_library(str(_library_location().selected))
		_update_library_navigation_enabled()
		return
	var query := _song_search.text.strip_edges()
	var first: Button
	_library_count = 0
	for row: Button in _library_rows.values():
		row.visible = _matches_song_query(row, query)
		if not row.visible: continue
		if str(row.get_meta("library_search_query", "")) != query:
			row.set_meta("library_search_query", query)
			_style_action_button(row)
		if first == null: first = row
		_library_count += 1
	if not is_instance_valid(library_primary) or not library_primary.visible: library_primary = first
	_update_library_navigation_enabled()


func _matches_song_query(row: Button, query: String) -> bool:
	return query.is_empty() or (row.get_meta("entry").kind == "song" and row.text.get_slice("\n", 0).containsn(query))


func _update_library_navigation_enabled() -> void:
	for button: Button in [library_previous, library_next, library_confirm]:
		button.disabled = not is_instance_valid(library_primary)


func _library_position_key() -> String:
	return "root" if _library_collection.is_empty() else _library_collection.get_file().sha256_text()


func _save_library_position() -> void:
	if current_page != "songs" or _is_editor_library() or _library_needs_position: return
	if _library_rendered_collection != _library_collection or not _song_list_return.is_empty(): return
	if not _song_search.text.strip_edges().is_empty() or _library_rows.is_empty(): return
	var scroll := (song_list.get_parent() as ScrollContainer).scroll_vertical
	# Only mounted rows are examined, including in a virtualized collection.
	var first: Button
	for row: Button in _library_rows.values():
		if not row.visible or row.position.y + row.size.y <= scroll: continue
		if first == null or row.position.y < first.position.y: first = row
	if first == null or first.size.y <= 0: return
	var bookmark := {
		"anchor": str(first.get_meta("entry").path),
		"index": int(first.get_meta("library_row_index", first.get_index())),
		"offset": (scroll - first.position.y) / first.size.y,
		"path": _library_location().selected,
	}
	var key := _library_position_key()
	if _interface_settings.get_value("library_view", key, {}) == bookmark: return
	_interface_settings.set_value("library_view", key, bookmark)
	if _save_settings() != OK: push_warning("Could not save library position.")


func _library_row(path: String) -> Button:
	if is_instance_valid(_library_window) and _library_visible_indices.has(path):
		_library_window.ensure_row(_library_visible_indices[path])
	return _library_rows.get(path)


func _library_scroll_target(bookmark: Dictionary) -> int:
	if bookmark.has("scroll"): return int(bookmark.scroll)
	if _library_entries.is_empty() or not bookmark.has("anchor"): return 0
	var row := _library_row(str(bookmark.anchor))
	if row == null:
		var index := clampi(int(bookmark.index), 0, _library_entries.size() - 1)
		row = _library_row(_library_entries[index].path)
	return roundi(row.position.y + row.size.y * float(bookmark.offset))


func _reset_song_search() -> void:
	_library_needs_position = true
	_song_list_return.clear()
	_song_search.text = ""
	(song_list.get_parent() as ScrollContainer).scroll_vertical = 0


func _remember_song_list() -> void:
	_song_list_return = {
		"path": _library_location().selected,
		"scroll": (song_list.get_parent() as ScrollContainer).scroll_vertical,
	}


func _editor_search_changed(value: String) -> void:
	if not _is_editor_library(): return
	if not value.strip_edges().is_empty() and _editor_search_restore_path.is_empty() and is_instance_valid(library_primary):
		_editor_search_restore_path = str(library_primary.get_meta("entry").path)
	elif value.strip_edges().is_empty():
		_library_restore_selection = _editor_search_restore_path
		_editor_search_restore_path = ""
	_library_pending_open = ""
	_refresh_songs()


func _editor_search_results(entries: Array[Dictionary], query: String) -> Array[Dictionary]:
	_ensure_library_search_locale()
	var matches: Array[Dictionary] = []
	for entry: Dictionary in entries:
		var songs: Array[Dictionary] = []
		if entry.kind == "collection":
			if _library_collections.has(entry.path): songs = _library_collections[entry.path]
			else: songs = ChartLibrary.collection_entries(entry.path, entry.files)
		else: songs.append(entry)
		for song: Dictionary in songs:
			var path: String = song.path
			var text := str(song.title) + " " + path.get_file().get_basename()
			if _library_cache.has(path) or _library_captions.has(path): text += " " + _library_search_title(song)
			if text.to_lower().contains(query): matches.append(song)
	return matches


func _visible_library_entries() -> Array[Dictionary]:
	if is_instance_valid(_library_window): return _library_visible_entries
	if _song_search.text.strip_edges().is_empty(): return _library_entries
	return _library_entries.filter(func(entry: Dictionary) -> bool: return _library_rows[entry.path].visible)


func _apply_library_selection_and_filter() -> void:
	if _is_editor_library() or is_instance_valid(_library_window):
		_update_library_navigation_enabled()
	else:
		_filter_song_list()
	_library_actions.update_list(str(_library_location().selected))
	_update_library_status()
	_prepare_library_selection()
	if current_page != "songs" or not _song_search.has_focus(): _configure_navigation()
	if current_page == "songs":
		if _library_collection.is_empty(): _set_text(page_title, "选择曲谱")
		else: _set_text(page_title, "%s", _collection_display_name(_library_collection))
		if not _is_editor_library():
			# Navigation can focus a row before the scroll container has a height.
			# Restore only after layout and coalesce catalog updates in this frame.
			if not get_tree().process_frame.is_connected(_focus_song_list):
				get_tree().process_frame.connect(_focus_song_list, CONNECT_ONE_SHOT)


func _focus_song_list() -> void:
	if current_page != "songs" or _is_editor_library(): return
	if _library_needs_position and _song_list_return.is_empty():
		_song_list_return = _interface_settings.get_value("library_view", _library_position_key(), {}).duplicate()
		if _song_list_return.is_empty(): _song_list_return = {"scroll": 0}
	_library_needs_position = false
	if _song_list_return.is_empty():
		if not _song_search.has_focus(): _focus_visible_button(library_primary)
		return
	var row := _library_row(str(_song_list_return.get("path", "")))
	if is_instance_valid(row) and row.visible and row != library_primary:
		library_primary = row
		_prepare_library_selection()
	if not _song_search.has_focus(): _focus_visible_button(library_primary)
	# Row focus ordinarily reveals the whole button. The player's viewport can
	# deliberately cut through a row or be scrolled away from the selection.
	(song_list.get_parent() as ScrollContainer).scroll_vertical = _library_scroll_target(_song_list_return)
	_song_list_return.clear()


func _set_library_song(button: Button, song: Dictionary) -> void:
	if not bool(song.get("ok", false)): return
	button.set_meta("song", song)
	if song.has("original_sha256"):
		button.set_meta("song_id", str(song._record_song_id) if song.has("_record_song_id") else ChartLibrary.history_id(str(song["path"]), str(song["original_sha256"])))


func _is_editor_library() -> bool:
	return current_page == "songs" and not _editor_library_return.is_empty()


func _library_location() -> Dictionary:
	var entry: Dictionary = library_primary.get_meta("entry", {}) if is_instance_valid(library_primary) else {}
	return {"collection": _library_collection, "root_selection": _library_root_selection,
		"selected": entry.get("path", _library_restore_selection)}


func _set_library_location(location: Dictionary) -> void:
	_library_collection = str(location.get("collection", ""))
	_library_root_selection = str(location.get("root_selection", ""))
	_library_restore_selection = str(location.get("selected", ""))
	_library_pending_open = ""
	_library_rendered_collection = null
	library_primary = null


func _open_editor_library() -> void:
	if current_page != "score_editor": return
	_editor_library_return = _library_location()
	_set_library_location(_editor_library_location)
	_editor_library_search.clear()
	_editor_search_restore_path = ""
	_show_page("songs")
	if current_page == "songs": _editor_library_search.grab_focus.call_deferred()
	if current_page != "songs":
		_set_library_location(_editor_library_return)
		_editor_library_return = {}


func _choose_library_song(song: Dictionary) -> void:
	if not _is_editor_library():
		_select_song(song)
		return
	var track_id := str(_score_editor.track.get("id", "")) if _score_editor.song.get("path", "") == song.get("path", "") else ""
	_show_page("score_editor")
	if current_page != "score_editor": return
	# The library caches lightweight playback parts. Editing also needs the
	# written source heads and all parts, even on a previously played song.
	if song.get("format") == "musicxml" and not song.tracks.is_empty() and not song.tracks[0].has("source_notes"):
		_score_editor.load_document(str(song.path), track_id)
	else:
		_score_editor.accept_saved_document(song, track_id)


func _open_library_entry(entry: Dictionary) -> void:
	if entry.kind == "collection":
		if not _is_editor_library():
			_save_library_position()
			_reset_song_search()
		_library_pending_open = ""
		_library_root_selection = str(entry.path)
		_library_collection = str(entry.path)
		library_primary = null
		_refresh_songs()
		if _is_editor_library(): _editor_library_search.grab_focus()
		return
	var path := str(entry.path)
	if not _library_rows.has(path) and is_instance_valid(_library_window) and _library_visible_indices.has(path):
		_library_window.ensure_row(_library_visible_indices[path])
	if _library_rows.has(path): library_primary = _library_rows[path]
	if _library_cache.has(path):
		var song: Dictionary = _library_cache[path]
		if bool(song.get("ok", false)): _choose_library_song(song)
		return
	_library_pending_open = path
	_start_library_open()
	_prepare_library_selection()


func _start_library_open() -> void:
	var path := _library_pending_open
	if path.is_empty(): return
	# Confirmation bypasses the focus timer. A preview already reading this
	# file runs at normal priority and owns the same import cache, so join it
	# through the regular poll instead of starting a second importer.
	_library_queue.clear()
	if path == _library_import_path or _library_open_thread != null: return
	var worker := Thread.new()
	if worker.start(ChartLibrary.load_song_for_playback.bind(path, library_import_cache_root), Thread.PRIORITY_HIGH) == OK:
		_library_open_thread = worker
		_library_open_path = path
	else:
		_queue_library_import(path)
		_library_preview_due = 0


func _bind_library_item(button: Button) -> void:
	button.focus_entered.connect(func() -> void:
		if _library_drag.is_dragging(): return
		if current_page == "songs" and is_instance_valid(library_primary) and library_primary != button and not _guitar_menu_activation and is_instance_valid(menu_string_sound):
			menu_string_sound.play_soft(true)
		if str(button.get_meta("entry", {}).get("path", "")) != _library_pending_open: _library_pending_open = ""
		library_primary = button
		if not _is_editor_library() and (_library_needs_position or not _song_list_return.is_empty()): return
		var scroll := song_list.get_parent() as ScrollContainer
		# Several inputs can change selection before ScrollContainer moves its
		# content. Row coordinates already reflect the new selection.
		var top := floori(button.position.y)
		var bottom := ceili(button.position.y + button.size.y)
		if top < scroll.scroll_vertical:
			scroll.scroll_vertical = top
		elif bottom > scroll.scroll_vertical + scroll.size.y:
			scroll.scroll_vertical = bottom - floori(scroll.size.y)
		_prepare_library_selection())


func _queue_library_import(path: String) -> void:
	if _library_cache.has(path) or path == _library_import_path or path == _library_open_path: return
	if path in _library_queue: return
	# Focus precedes a click. Avoid importing every transient row while
	# scrolling and leave the confirmed worker first choice of the file.
	_library_queue.assign([path])
	_library_preview_due = Time.get_ticks_msec() + PREVIEW_DWELL_MSEC


func _poll_library_import() -> void:
	if interaction_state == InteractionState.PAUSED or current_page not in ["home", "songs", "song_detail", "settings"]: return
	var completed: Thread
	var path := ""
	if _library_open_thread != null and not _library_open_thread.is_alive():
		completed = _library_open_thread
		path = _library_open_path
		_library_open_thread = null
		_library_open_path = ""
	elif _library_import_thread != null and not _library_import_thread.is_alive():
		completed = _library_import_thread
		path = _library_import_path
		_library_import_thread = null
		_library_import_path = ""
	if completed != null:
		var song: Dictionary = completed.wait_to_finish()
		if path.is_empty() or not FileAccess.file_exists(path): return
		_library_cache[path] = song
		_library_search_titles.erase(path)
		if bool(song.get("ok", false)):
			# A late catalog load only carries the backing in the file's key.
			if current_page == "song_detail" and selected_song.get("path") == path and _scale_practice.current == _scale_practice.source_index:
				_backing_preparation.refresh_render_sources(song)
				var backing: Dictionary = song.get("backing", {})
				var previous_backing: Dictionary = selected_song.get("backing", {})
				var key := _backing_preparation.key_for(song, _selected_bpm)
				var loaded_key := _backing_ready_key if not _backing_ready_key.is_empty() else _backing_loading_key
				if previous_backing.get("import_manifest", "") != backing.get("import_manifest", "") \
						or previous_backing.get("external_audio", {}) != backing.get("external_audio", {}) \
						or previous_backing.get("tracks", []) != backing.get("tracks", []) \
						or (not loaded_key.is_empty() and key != loaded_key):
					# The backing can change while the song details remain open.
					_stop_track_preview()
					backing_player.clear()
					selected_song["backing"] = backing.duplicate(true)
					_backing_ready_key = ""
					_backing_loading_key = ""
					_backing_failed_key = ""
					_backing_alignment.clear()
					_backing_error = ""
					_select_practice_mix(backing.get("tracks", []))
					_apply_backing_mix()
					_sync_mixer_tracks()
					_request_backing_preparation()
				# Credits alone do not reset the selected track or tempo.
				if song.has("metadata"): selected_song["metadata"] = song.metadata
				else: selected_song.erase("metadata")
				_prepare_selected_chart()
				_update_song_info()
				_refresh_score_preview()
			var row: Button = _library_rows.get(path)
			if is_instance_valid(row):
				_set_library_song(row, song)
				_refresh_library_captions(row)
				if not _is_editor_library() and not is_instance_valid(_library_window) and row.visible != _matches_song_query(row, _song_search.text.strip_edges()):
					var previous := library_primary
					_filter_song_list()
					if previous != library_primary: _prepare_library_selection()
			if song.get("metadata", {}).has("translations") or _is_bundled_song(song):
				var history_id := str(song.get("_record_song_id", ""))
				if not history_id.is_empty():
					_library_localized_songs[history_id] = {"path": path, "title": song.get("title", ""),
						"metadata": song.get("metadata", {}), "author": ChartLibrary.song_info(song).get("author", "")}
			if is_instance_valid(player_panel) and player_panel.visible: player_panel.refresh_song_titles()
		else:
			var entry_error := {"file": path, "issue": song.get("issue", {}), "fallback": str(song.get("error", ""))}
			if not _library_errors.has(entry_error): _library_errors.append(entry_error)
		_update_library_status()
		var entry: Dictionary = library_primary.get_meta("entry", {}) if is_instance_valid(library_primary) else {}
		if current_page == "songs" and entry.get("path", "") == path and (_library_pending_open != path or not song.get("ok", false)):
			_prepare_library_selection()
		elif current_page == "songs" and _library_captions.is_empty() and path in entry.get("files", []):
			_refresh_library_preview_text()
		if _library_pending_open == path:
			_library_pending_open = ""
			if current_page == "songs" and bool(song.get("ok", false)): _choose_library_song(song)
	if current_page == "songs": _start_library_open()
	if _library_import_thread == null and _library_open_thread == null and not _library_queue.is_empty() \
			and Time.get_ticks_msec() >= _library_preview_due \
			and current_page in ["home", "songs", "song_detail", "settings"]:
		_library_import_path = _library_queue.pop_front()
		_library_import_thread = Thread.new()
		if _library_import_thread.start(ChartLibrary.load_song_for_playback.bind(_library_import_path, library_import_cache_root)) != OK:
			_library_import_thread = null
			_library_import_path = ""


func _poll_library_ratings() -> void:
	if current_page != "songs" or interaction_state == InteractionState.PAUSED: return
	if _library_rating_thread != null:
		if _library_rating_thread.is_alive(): return
		var badges: Dictionary = _library_rating_thread.wait_to_finish()
		_library_rating_thread = null
		if _library_rating_stamp == _library_stamp:
			_library_rating_rows.merge(badges, true)
			for path: String in badges:
				var caption: Dictionary = _library_captions.get(path, {})
				if caption.get("metadata", {}).has("translations") and _library_bests.has(badges[path].id):
					_library_localized_songs[badges[path].id] = caption
				if _library_rows.has(path): _refresh_library_captions(_library_rows[path])
	if not _library_ratings_dirty or _library_captions.is_empty(): return
	_library_ratings_dirty = false
	var paths: Array[String] = []
	for path: String in _library_rows:
		var row: Button = _library_rows[path]
		if row.visible and _library_captions.has(path) and not row.has_meta("song_id") and not _library_rating_rows.has(path):
			paths.append(path)
			if paths.size() == 16:
				_library_ratings_dirty = true
				break
	if paths.is_empty(): return
	_library_rating_stamp = _library_stamp
	_library_rating_thread = Thread.new()
	if _library_rating_thread.start(ChartLibrary.catalog_history.bind(paths, library_import_cache_root), Thread.PRIORITY_LOW) != OK:
		_library_rating_thread = null


func _import_dropped_scores(paths: PackedStringArray) -> void:
	if paths.is_empty() or current_page not in ["home", "songs", "song_detail"]: return
	_queue_library_files(paths, _current_library_folder())
	_show_page("songs")


func _current_library_folder() -> String:
	return library_folder if _library_collection.is_empty() else _library_collection


func _open_score_picker(picker: FileDialog) -> void:
	_score_picker_destination = _current_library_folder()
	var patterns := PackedStringArray()
	for extension: String in ChartLibrary.SCORE_EXTENSIONS: patterns.append("*." + extension)
	picker.clear_filters()
	picker.add_filter(",".join(patterns), tr("library.score_filter"))
	picker.add_filter("*.zip", tr("editor.archive.zip_filter"))
	picker.popup_centered_ratio(0.60)


func _import_picked_scores(paths: PackedStringArray) -> void:
	var destination := _score_picker_destination
	_score_picker_destination = ""
	if paths.is_empty() or destination.is_empty(): return
	_queue_library_files(paths, destination, true)


func _queue_library_files(paths: PackedStringArray, destination: String, package_each_score := false) -> void:
	var scores := PackedStringArray()
	var packages := PackedStringArray()
	for path: String in paths:
		if path.get_extension().to_lower() == "zip" and not DirAccess.dir_exists_absolute(path): packages.append(path)
		else: scores.append(path)
	if not packages.is_empty(): _collection_dialogs().import_paths(LibraryFileImport.sorted_paths(packages))
	if scores.is_empty(): return
	var target := ProjectSettings.globalize_path(destination)
	_library_drop_queue.append(LibraryFileImport.import_paths.bind(scores, target, package_each_score,
		library_import_cache_root, ProjectSettings.globalize_path(library_folder)))


func _poll_library_drop() -> void:
	if current_page in ["game", "calibration"] or _library_drag.is_dragging(): return
	if _library_drop_thread != null:
		if _library_drop_thread.is_alive(): return
		var result: Dictionary = _library_drop_thread.wait_to_finish()
		_library_drop_thread = null
		_finish_library_drop(result)
	if _library_drop_queue.is_empty(): return
	var job: Callable = _library_drop_queue.pop_front()
	_library_drop_thread = Thread.new()
	if _library_drop_thread.start(job, Thread.PRIORITY_LOW) != OK:
		_library_drop_thread = null
		_finish_library_drop(job.call())


func _finish_library_drop(result: Dictionary) -> void:
	_library_drop_errors.assign(result.issues)
	_update_library_status()
	if current_page == "songs" and interaction_state == InteractionState.MENU and not _library_captions.is_empty() \
			and not result.get("published", []).is_empty():
		_publish_library_scores(result.published)
	_check_library_changes(true)
	var imported: Dictionary = result.get("warm_song", {})
	if not imported.is_empty() and current_page in ["songs", "home"] and _library_pending_open.is_empty():
		# The import worker already captured the render inputs. Share the same
		# keyed job if the player opens this song while its audio is rendering.
		var bpm := SongPreferences.bpm(_interface_settings, imported, _preview_track(imported))
		_backing_preparation.refresh_render_sources(imported)
		_backing_preparation.enqueue(imported, false, bpm)
		_start_backing_job()


func _publish_library_scores(songs: Array) -> void:
	var absolute_root := ProjectSettings.globalize_path(library_folder).trim_suffix("/") + "/"
	var entries: Array[Dictionary] = _library_catalog
	var changed := false
	var tables := {}
	for source: Dictionary in songs:
		if not str(source.path).begins_with(absolute_root): continue
		var relative := str(source.path).trim_prefix(absolute_root)
		var path := library_folder.path_join(relative)
		if _library_captions.has(path): continue
		var caption := source.duplicate()
		caption.path = path
		var root_song := relative.get_slice_count("/") == 2
		var parent := library_folder if root_song else library_folder.path_join(relative.get_slice("/", 0))
		if not tables.has(parent): tables[parent] = ChartLibrary.Order.read_table(parent)
		var entry := ChartLibrary.song_entry(path, parent, tables[parent], root_song)
		if root_song:
			entries.append(entry)
		else:
			var matching := entries.filter(func(item: Dictionary) -> bool: return item.kind == "collection" and item.path == parent)
			if matching.is_empty(): continue
			var rows: Array[Dictionary] = matching[0].rows
			var index := rows.bsearch_custom(entry, ChartLibrary.Order.before)
			rows.insert(index, entry)
			matching[0].files.insert(index, path)
		_library_captions[path] = caption
		changed = true
	if not changed: return
	entries.sort_custom(ChartLibrary.Order.before)
	_discard_pending_catalog()
	if current_page == "songs" and not _is_editor_library(): _remember_song_list()
	_library_rendered_collection = null
	_refresh_songs()


func _discard_pending_catalog() -> void:
	# A scan started before mouse-up still holds the previous order.
	if _library_watch_request != null:
		_library_watch_request.cancel()
		_library_watch_stale = true


func _rename_library_entry(path: String, collection: bool, title: String) -> void:
	if not _library_actions.enabled or not _library_entries.any(func(row: Dictionary) -> bool: return row.path == path): return
	var sidecar := path.path_join("collection.json") if collection else ChartLibrary.ExternalBacking.metadata_path(path)
	if sidecar.is_empty(): sidecar = path + ".json"
	if ChartLibrary.Order.rename_title(sidecar, title, _song_metadata_locale(), collection) != OK:
		_problem("editor.metadata.write_error")
		return
	_library_actions.clear_selection()
	# Invalidate only this caption while the filesystem watcher refreshes the
	# catalog. A worker that parsed the old title must not publish it later.
	_discard_pending_catalog()
	if collection:
		for entry: Dictionary in _library_entries:
			if entry.path == path: entry.metadata = ChartLibrary.collection_metadata(path)
	else:
		if _library_import_path == path: _library_import_path = ""
		if _library_open_path == path: _library_open_path = ""
		var metadata := ChartLibrary._read_metadata(sidecar)
		_library_captions[path] = {"path": path, "title": title, "metadata": metadata}
		if _library_cache.has(path): _library_cache[path].metadata = metadata
		_library_search_titles.erase(path)
	_library_pending_open = ""
	_library_restore_selection = path
	_library_rendered_collection = null
	_remember_song_list()
	_refresh_songs()
	_check_library_changes()


func _request_library_song_delete(path: String, title: String) -> void:
	if not _library_actions.enabled: return
	if not _library_entries.any(func(row: Dictionary) -> bool: return row.kind == "song" and row.path == path): return
	var folder := _current_library_folder()
	var target := ChartLibrary.SongTransfer.deletion_target(library_folder, folder, path)
	if target.is_empty():
		_library_actions.show_delete_error("library.delete_song_unsafe")
		return
	var whole_folder := target != ProjectSettings.globalize_path(path).simplify_path()
	var relative := ChartLibrary.Order.key_for(library_folder, path)
	if whole_folder: relative = relative.get_base_dir() + "/"
	_library_actions.ask_delete(title, relative, whole_folder, _delete_library_song.bind(folder, path, target))


func _trash_library_item(target: String) -> Error:
	return OS.move_to_trash(target)


func _delete_library_song(folder: String, path: String, target: String) -> void:
	if not _library_actions.enabled or folder != _current_library_folder(): return
	var visible_rows := _visible_library_entries()
	var index := visible_rows.find_custom(func(row: Dictionary) -> bool: return row.kind == "song" and row.path == path)
	if index < 0 or target.is_empty() or target != ChartLibrary.SongTransfer.deletion_target(library_folder, folder, path):
		_library_actions.show_delete_error("library.delete_song_unsafe")
		return
	if _trash_library_item(target) != OK:
		_library_actions.show_delete_error("library.delete_song_failed")
		return
	var status := ChartLibrary.Order.remove_path(folder, path)
	var neighbor := ""
	if index + 1 < visible_rows.size(): neighbor = visible_rows[index + 1].path
	elif index > 0: neighbor = visible_rows[index - 1].path
	_library_entries.erase(visible_rows[index])
	if _library_catalog != null and not _library_collection.is_empty():
		for entry: Dictionary in _library_catalog:
			if entry.path == folder:
				ChartLibrary.sync_collection_paths(entry)
				break
	_library_actions.reset()
	_forget_library_item(path)
	if _library_root_selection == path: _library_root_selection = ""
	_show_library_drop(neighbor)
	_check_library_changes(true)
	if status != OK: _library_actions.show_delete_error("library.delete_song_order_failed")


func _forget_library_item(path: String) -> void:
	_library_cache.erase(path)
	_library_queue.erase(path)
	_library_captions.erase(path)
	_library_search_titles.erase(path)
	_library_rating_rows.erase(path)
	if _library_import_path == path: _library_import_path = ""
	if _library_open_path == path: _library_open_path = ""


func _reorder_library(sources: Array[String], target: String, after: bool) -> void:
	if not _library_drag.enabled or sources.is_empty(): return
	if not target.is_empty() and not _library_rows.has(target): return
	if _library_collection.is_empty() and not _library_entries.any(func(row: Dictionary) -> bool: return row.path == sources[0]):
		# The pointer carried songs out of their collection via Back.
		_transfer_library_song(sources, "", target, after)
		return
	if ChartLibrary.Order.move_many(_current_library_folder(), _library_entries, sources, target, after) != OK:
		_problem("editor.metadata.write_error")
		_check_library_changes(true)
		return
	if _library_catalog != null and not _library_collection.is_empty():
		for entry: Dictionary in _library_catalog:
			if entry.path == _library_collection:
				ChartLibrary.sync_collection_paths(entry)
				break
	if target.is_empty():
		var edge: Dictionary = _library_entries.back() if after else _library_entries.front()
		_show_library_drop(edge.path, true)
	else:
		_show_library_drop(sources[0])


func _transfer_library_song(sources: Array[String], destination: String, target := "", after := false) -> void:
	if not _library_drag.enabled or sources.is_empty(): return
	var roots: Array[Dictionary] = _library_catalog if _library_catalog != null else ChartLibrary.list_entries(library_folder)
	var result := ChartLibrary.transfer_songs(library_folder, roots, sources, destination, target, after)
	if not result.ok:
		_problem("editor.metadata.write_error")
		_check_library_changes(true)
		return
	if not _library_collection.is_empty():
		_library_collection = ""
		_reset_song_search()
	_library_actions.reset()
	for source in sources: _forget_library_item(source)
	_library_open_path = ""
	_show_library_drop(result.paths[sources[0]] if destination.is_empty() else destination)
	_check_library_changes(true)


func _show_library_drop(path: String, reveal := false) -> void:
	_discard_pending_catalog()
	_library_pending_open = ""
	_library_restore_selection = path
	_song_list_return = {} if reveal else {"path": path, "scroll": (song_list.get_parent() as ScrollContainer).scroll_vertical}
	_library_rendered_collection = null
	_refresh_songs()


func _open_song_folder(folder: String) -> void:
	OS.shell_open(ProjectSettings.globalize_path(folder))


func _check_library_changes(force_reload := false) -> void:
	_library_force_refresh = _library_force_refresh or force_reload
	if current_page not in ["home", "songs", "song_detail"] and not (current_page == "settings" and _library_force_refresh): return
	if not is_instance_valid(song_list) or _library_watch_thread != null: return
	_start_library_scan()


func _start_library_scan() -> void:
	_library_watch_thread = Thread.new()
	_library_watch_request = ChartLibrary.CatalogScan.new()
	var publish_entries := Callable()
	if _library_catalog == null:
		var scan := _library_watch_request
		var folder := library_folder
		publish_entries = func(entries: Array[Dictionary]) -> void:
			_accept_initial_library_entries.call_deferred(scan, folder, entries)
	var priority := Thread.PRIORITY_NORMAL if _library_stamp.is_empty() else Thread.PRIORITY_LOW
	if _library_watch_thread.start(_library_index.snapshot.bind(library_folder, _library_stamp, _library_force_refresh,
			_song_metadata_locale(), _library_watch_request, publish_entries, library_import_cache_root), priority) == OK:
		_library_force_refresh = false
	else:
		_library_watch_thread = null
		_library_watch_request = null


func _accept_initial_library_entries(scan: ChartLibrary.CatalogScan, folder: String, entries: Array[Dictionary]) -> void:
	if scan != _library_watch_request or scan.canceled() or folder != library_folder or _library_catalog != null: return
	if current_page not in ["home", "songs", "song_detail", "settings"] or interaction_state == InteractionState.PAUSED: return
	_library_catalog = entries
	if current_page == "songs" and _library_entries.is_empty():
		_library_rendered_collection = null
		_refresh_songs()


func _poll_library_watch() -> void:
	if _library_watch_thread == null or _library_watch_thread.is_alive() or _library_drag.is_dragging(): return
	if current_page not in ["home", "songs", "song_detail", "settings"] or interaction_state == InteractionState.PAUSED: return
	var catalog: Dictionary = _library_watch_thread.wait_to_finish()
	_library_watch_thread = null
	_library_watch_request = null
	_library_watch_age = 0.0
	if _library_watch_stale:
		_library_watch_stale = false
		_check_library_changes(true)
		return
	if catalog.get("canceled", false):
		_library_force_refresh = _library_force_refresh or bool(catalog.force)
		return
	if catalog.folder == library_folder and catalog.has("entries"):
		_library_catalog = catalog.entries
		_library_captions = catalog.get("captions", {})
		_library_collections = catalog.get("collections", {})
		_library_search_titles = catalog.get("titles", {})
		_library_search_locale = str(catalog.get("locale", ""))
		_refresh_songs(catalog.force, catalog.stamp)
		if is_instance_valid(player_panel) and player_panel.visible: player_panel.refresh_song_titles()
	# A restored catalog is usable immediately. Check for edits made while
	# the game was closed now, without waiting for the next watch interval.
	if _library_force_refresh or catalog.get("restored", false): _check_library_changes()


func _prepare_library_selection() -> void:
	var entry: Dictionary = library_primary.get_meta("entry", {}) if is_instance_valid(library_primary) else {}
	var path := str(entry.get("path", ""))
	var song: Dictionary = _library_cache.get(path, {})
	var loaded := bool(song.get("ok", false))
	if not _is_editor_library():
		# Promote existing stems on confirmation. Browsing must not put a new
		# render ahead of the song the player actually opens.
		_preload_library_backing(song if loaded else {})
	if not loaded and entry.get("kind") == "song": _queue_library_import(path)
	_refresh_library_preview_text()


func _refresh_library_preview_text() -> void:
	if not is_instance_valid(library_info_card): return
	_library_collection_titles.hide()
	var row := _library_drag.hovered_collection()
	if row == null: row = library_primary
	if not is_instance_valid(row):
		library_info_card.show_status(tr("选择曲谱"), "", _empty_library_hint())
		return
	var entry: Dictionary = row.get_meta("entry", {})
	var title := ScalePractice.legacy_caption(str(entry.get("title", "")), _song_metadata_locale())
	if entry.get("kind") == "collection":
		var collection_title := _collection_display_name(entry.path, entry)
		var count := Locale.count("library.collection_tracks", entry.files.size())
		if entry.files.size() > ChartLibrary.LARGE_CATALOG_SIZE:
			library_info_card.show_status(collection_title, count, "")
			_library_collection_titles.show_paths(entry.files, library_preview_info.get_theme_font_size("font_size"),
				library_preview_info.get_theme_constant("line_spacing"))
			return
		var names: Array[String] = []
		for path: String in entry.files: names.append(_library_caption_for_path(path))
		library_info_card.show_status(collection_title, count, "\n".join(names))
		return
	var path := str(entry.get("path", ""))
	var song: Dictionary = _library_cache.get(path, {})
	if song.is_empty():
		var indexed: Dictionary = _library_captions.get(path, {})
		library_info_card.show_status(_song_title(indexed) if not indexed.is_empty() else title, path.get_extension().to_upper(), tr("读取曲谱…"))
	elif not bool(song.get("ok", false)):
		library_info_card.show_status(title, tr("无法读取曲谱"), ScoreIssue.describe(song.get("issue", {}), str(song.get("error", ""))))
	else:
		var track := _preview_track(song)
		library_info_card.show_song(track, _song_title(song), _song_info_fields(song, track), _song_metadata_locale())


func _library_caption_for_path(path: String) -> String:
	var song: Dictionary = _library_cache.get(path, _library_captions.get(path, {}))
	if song.get("ok", not song.is_empty()): return _song_title(song)
	return ScalePractice.legacy_caption(path.get_file().get_basename(), _song_metadata_locale())


func _preview_track(song: Dictionary) -> Dictionary:
	var tracks: Array = song.get("tracks", [])
	var key := SongPreferences.content_key(song)
	var index := _song_preferences.preferred_track_index(_interface_settings, key, tracks)
	if index >= 0: return tracks[index]
	return tracks.front() if not tracks.is_empty() else {}


func _song_info_fields(song: Dictionary, track: Dictionary) -> Dictionary:
	var source := {}
	var timeline: Dictionary = track if not track.is_empty() else song.get("backing", {})
	if timeline.has("bpm"): source["bpm"] = timeline.bpm
	if timeline.has("length_beats") and not timeline.get("tempo_map", []).is_empty():
		source["duration_seconds"] = Feel.seconds_at_chart_beat(timeline.tempo_map, timeline.length_beats)
	if track.has("note_count"): source["note_count"] = track.note_count
	if not track.get("tuning", []).is_empty():
		var names: Array[String] = []
		for pitch: int in track.tuning: names.append(music_display.pitch(pitch))
		source["tuning"] = names
	var locale := _song_metadata_locale()
	var info := ChartLibrary.song_info(song, source, locale)
	var exercise: Array = APP_EXERCISES.get(AppIdentity.project_path(str(song.get("path", ""))), [])
	if not exercise.is_empty() and info.get("description") == exercise[1] \
			and not ChartLibrary.translated_fields(song, locale).has("description"):
		info["description"] = tr(exercise[2])
	if not source.has("tuning") and info.has("tuning"):
		info["tuning"] = info.tuning.map(func(pitch_name: String) -> String: return music_display.spelling(pitch_name))
	return info


func _move_library_selection(direction: int) -> void:
	if is_instance_valid(_library_window):
		if _library_visible_entries.is_empty():
			return
		var selected := str(_library_location().selected)
		var current := int(_library_visible_indices.get(selected, -1))
		var index := current + direction
		if current < 0: index = 0 if direction > 0 else -1
		index = posmod(index, _library_visible_entries.size())
		_library_window.ensure_row(index)
		UISelection.focus(_library_rows[_library_visible_entries[index].path])
		return
	var items: Array[Button] = []
	for child in song_list.get_children():
		if child is Button and child.visible and not child.disabled and not child.is_queued_for_deletion(): items.append(child)
	if items.is_empty(): return
	var index := items.find(library_primary)
	var target := items[0] if index < 0 else items[posmod(index + direction, items.size())]
	UISelection.focus(target)


func _confirm_library_selection() -> void:
	if is_instance_valid(library_primary) and library_primary.visible and not library_primary.is_queued_for_deletion() and not library_primary.disabled:
		library_primary.pressed.emit()


func _empty_library_hint() -> String:
	var field := _editor_library_search if _is_editor_library() else _song_search
	return tr("editor.library.no_match") if not field.text.strip_edges().is_empty() else tr("library.import_hint")


func _update_library_status() -> void:
	var errors := _library_errors + _library_drop_errors
	var caption := Locale.count("library.items" if _library_collection.is_empty() else "library.songs", _library_count)
	if not errors.is_empty(): caption += " · " + Locale.count("library.unreadable", errors.size())
	if _library_count == 0:
		caption += " · " + (tr("读取曲谱…") if _library_catalog == null and _library_watch_thread != null else _empty_library_hint())
	_set_text(library_status, "%s", caption)
	var lines := PackedStringArray()
	for entry: Dictionary in errors:
		var detail := ScoreIssue.describe(entry.issue, entry.get("fallback", ""))
		lines.append(Locale.message("library.issue_file", {"file": entry.file, "message": detail}))
	library_status.tooltip_text = library_status.text + "\n" + "\n".join(lines) if not lines.is_empty() else ""


func _select_song(song: Dictionary, from_editor_trial := false) -> void:
	_editor_trial_preparing = from_editor_trial
	song_info_card.bind_memo("" if from_editor_trial else str(song.get("path", "")))
	_scale_practice.open({} if from_editor_trial else song, library_import_cache_root)
	if _scale_practice.position >= 0:
		_scale_practice.requested = SongPreferences.scale_key(_interface_settings, _scale_player(), song)
	_sync_scale_key_row()
	_library_queue.clear()
	var preview_bpm := SongPreferences.bpm(_interface_settings, song, _preview_track(song))
	_backing_preparation.refresh_render_sources(song)
	var preview_key := _backing_preparation.key_for(song, preview_bpm)
	# A direct click can skip the library preview altogether. Let the PCM
	# worker run alongside chart loading and page layout in that case too.
	if not _scale_practice.pending() and is_instance_valid(backing_player):
		_warm_cached_backing(preview_key, preview_bpm)
	var library_preload := preview_key == _backing_preview_key
	var promoted := _has_retained_backing(preview_key, preview_bpm)
	if not _scale_practice.pending() and not promoted and not preview_key.is_empty():
		# Start the confirmed song's render before laying out its detail page.
		_backing_preparation.clear_queue()
		_backing_preparation.allow_retry(preview_key)
		_backing_preparation.enqueue(song, true, preview_bpm)
		_start_backing_job()
	var preview_alignment := (_backing_preview_alignment if library_preload else _backing_alignment).duplicate(true)
	_backing_preview_key = ""
	_backing_preview_alignment.clear()
	# Keep the current paper when reopening the same catalog entry. A loaded
	# replacement receives its own working copy and releases stale payloads.
	if _scale_practice.position >= 0 or not is_same(song, _selected_catalog_song):
		if not selected_song.is_empty(): _release_song_payloads(selected_song)
		selected_song = _copy_song_tracks(song)
		_selected_catalog_song = song
	if from_editor_trial: selected_song["editor_trial_notation"] = _score_workspace.notation_mode
	else: selected_song.erase("editor_trial_notation")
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
	_mix_song_key = SongPreferences.content_key(song)
	_selected_song_history_id = str(song.get("_record_song_id", ""))
	if _selected_song_history_id.is_empty():
		_selected_song_history_id = ChartLibrary.history_id(str(song.get("path", "")), _mix_song_key)
	_song_mix = SongMix.new(SongPreferences.mix_overrides(_interface_settings, _mix_song_key))
	song_track.clear()
	var choices: Array = []
	for track: Dictionary in selected_song.get("tracks", []):
		# A written part can be read even when it has no guitar targets.
		if track.get("kind", "") == "audio_file": continue
		song_track.add_item("")
		song_track.set_item_metadata(song_track.item_count - 1, track)
		choices.append(track)
	var preferred := _song_preferences.preferred_track_index(_interface_settings, _mix_song_key, choices)
	if preferred >= 0:
		song_track.select(preferred)
	_select_practice_mix(tracks)
	var selected_track := _selected_song_track()
	_prepare_selected_chart(selected_track)
	_apply_backing_mix()
	song_track.disabled = song_track.item_count == 0
	_restore_score_reading(score_preview, score_tabs, not preview_key.is_empty())
	_selected_bpm = SongPreferences.bpm(_interface_settings, selected_song, selected_track)
	song_bpm.set_value_no_signal(_selected_bpm)
	song_bpm.get_line_edit().text = str(roundi(_selected_bpm))
	_show_page("song_detail")
	_refresh_score_preview()
	if promoted:
		_backing_alignment = preview_alignment
		if backing_player.is_loading(): _backing_loading_key = preview_key
		else:
			_backing_ready_key = preview_key
			_apply_backing_mix()
	_sync_mixer_tracks()
	if not _scale_practice.pending(): _request_backing_preparation()
	_update_song_info()
	if not song_start.disabled: _focus_visible_button.call_deferred(song_start)


func _scale_player() -> String:
	return career.active_id if career != null else ""


func _sync_scale_key_row() -> void:
	if not is_instance_valid(_scale_key_row): return
	var role := "button" if _scale_practice.position >= 0 else "compact_button"
	if song_bpm_reset.get_meta("font_role") != role:
		song_bpm_reset.set_meta("font_role", role)
		_apply_font_roles(song_bpm_reset)
	if _scale_practice.position < 0:
		_scale_key_row.hide()
		return
	var colors := _ui_colors()
	_scale_key_row.configure(_scale_practice.requested, current_language, colors.accent, colors.muted, _scale_practice.default_index)


func _request_scale_key(index: int) -> void:
	if current_page != "song_detail" or _scale_practice.position < 0: return
	_stop_track_preview()
	_scale_practice.requested = index
	_save_scale_key()
	if not _scale_practice.pending(): _request_backing_preparation()
	_update_song_info()
	_poll_scale_key()


func _save_scale_key() -> void:
	SongPreferences.set_scale_key(_interface_settings, _scale_player(), _scale_practice.source, _scale_practice.requested)
	if _save_settings() != OK: push_warning("Could not save scale practice key.")


func _poll_scale_key() -> void:
	var song := _scale_practice.poll()
	if song.is_empty(): return
	if not song.get("ok", false):
		_save_scale_key()
		_sync_scale_key_row()
		_request_backing_preparation()
		_update_song_info()
		_problem("谱面数据未加载，请返回曲库重新选择这首曲目。")
		return
	# Swap this single-track exercise in place. Reopening the page would also
	# reset the player's loop, recording checkbox and current mix.
	selected_song = _copy_song_tracks(song)
	song_track.set_item_metadata(0, selected_song.tracks[0])
	_backing_preparation.refresh_render_sources(selected_song)
	backing_player.clear()
	_backing_ready_key = ""
	_backing_loading_key = ""
	_backing_failed_key = ""
	_backing_alignment.clear()
	_backing_error = ""
	_apply_backing_mix()
	_refresh_practice_bars()
	_prepare_selected_chart()
	_refresh_track_captions()
	_sync_mixer_tracks()
	_request_backing_preparation()
	_update_song_info()
	_configure_navigation()


func _selected_song_track() -> Dictionary:
	if song_track.selected < 0: return {}
	return song_track.get_item_metadata(song_track.selected)


func _legacy_track_names(track: Dictionary) -> PackedStringArray:
	var track_name := str(track.get("name", ""))
	var aliases := PackedStringArray()
	if not track_name.is_empty(): aliases.append(track_name)
	# MusicXML may turn ordinary spaces in a legacy MIDI part name into nonbreaking spaces.
	if "\u00a0" in track_name: aliases.append(track_name.replace("\u00a0", " "))
	# Before generated MIDI labels were localized only in the UI, saves
	# could contain the generated name and channel suffix in either language.
	var unnamed := int(track.get("unnamed_track_number", 0))
	var channel := int(track.get("name_channel_number", 0))
	var name_en := _english_text("音轨 %d", unnamed) if unnamed > 0 else track_name
	if channel > 0:
		aliases.append(track_name + (" · 通道 %d" % channel))
		name_en += _english_text(" · 通道 %d", channel)
	if name_en != track_name: aliases.append(name_en)
	return aliases


func _bind_track_picker(picker: OptionButton, select: Callable) -> void:
	_set_text(picker, "演奏轨道", null, "accessibility_name")
	picker.get_popup().about_to_popup.connect(_refresh_practice_track_labels.bind(true, picker))
	picker.get_popup().popup_hide.connect(_refresh_practice_track_labels.bind(false, picker))
	picker.item_selected.connect(select)


func _sync_pause_track_picker() -> void:
	pause_track.clear()
	for index in song_track.item_count:
		var track: Dictionary = song_track.get_item_metadata(index)
		pause_track.add_item("")
		pause_track.set_item_disabled(index, not track.get("playable", false))
	pause_track.select(_pending_pause_track if _pending_pause_track >= 0 else song_track.selected)
	pause_track.disabled = pause_track.item_count == 0
	_refresh_practice_track_labels(false, pause_track)


func _refresh_practice_track_labels(show_records := false, picker: OptionButton = null) -> void:
	if picker == null: picker = song_track
	var popup := picker.get_popup()
	if show_records: PracticeTrackMenu.fit_popup(picker)
	var has_history := career != null and not _selected_song_history_id.is_empty()
	var mode := "wait" if _practice_options.get("wait_mode", false) else "normal"
	var selected_caption := ""
	var selected_rating := -1.0
	for index in range(song_track.item_count):
		var track: Dictionary = song_track.get_item_metadata(index)
		var caption := _practice_track_caption(track)
		var record := ""
		var is_selected := index == picker.selected
		if is_selected: selected_caption = caption
		if has_history and track.get("playable", false) and (is_selected or show_records):
			var rating := career.best_track_rating(ChartLibrary.track_song_id(selected_song, track, _selected_song_history_id), ChartLibrary.record_track_id(selected_song, track),
				_unique_legacy_track_names(track, index), mode)
			if is_selected: selected_rating = rating
			if show_records and rating >= 0.0: record = " · " + Locale.percent(rating, 1)
		if show_records: PracticeTrackMenu.set_choice(popup, index, caption, record)
		else: popup.set_item_text(index, caption)
	picker.tooltip_text = selected_caption
	picker.text = selected_caption
	if picker != song_track: return
	song_track_best.visible = not selected_song.is_empty()
	song_track_best.text = Locale.percent(selected_rating, 1) if selected_rating >= 0.0 else "—"
	if selected_rating >= 0.0: _set_text(song_track_best, "最高成绩 %.1f%%", selected_rating, "tooltip_text")
	else: _set_text(song_track_best, "最高成绩 —", null, "tooltip_text")


func _unique_legacy_track_names(track: Dictionary, track_index: int) -> PackedStringArray:
	var tracks := []
	for index in range(song_track.item_count): tracks.append(song_track.get_item_metadata(index))
	return _unique_track_names_in(tracks, track, track_index)


func _unique_track_names_in(tracks: Array, track: Dictionary, track_index: int) -> PackedStringArray:
	var aliases := _legacy_track_names(track)
	for index in tracks.size():
		if index == track_index: continue
		for name in _legacy_track_names(tracks[index]):
			var alias_index := aliases.find(name)
			if alias_index >= 0: aliases.remove_at(alias_index)
	return aliases


func _select_practice_mix(tracks: Array) -> void:
	var track := _selected_song_track()
	_song_mix.select_track(tracks, str(track.get("id", "")))


func _on_practice_track_selected(_index: int) -> void:
	_apply_track_selection()
	_reset_practice_selection()
	_refresh_practice_track_labels()
	_prepare_selected_chart()
	_refresh_score_preview()
	_update_song_info()


func _apply_track_selection(payload: Dictionary = {}) -> void:
	_chart_load_pending_start = false
	_preview_note_source = []
	_preview_note_plan = {}
	_preview_staff_source = {}
	_preview_staff_plan = {}
	_stop_track_preview()
	if not payload.is_empty(): _install_chart_payload(payload)
	var track := _selected_song_track()
	var id := str(track.get("id", ""))
	if _song_preferences.remember_track(_interface_settings, _mix_song_key, id):
		_save_audio_preferences()
	var tracks: Array = selected_song.get("backing", {}).get("tracks", [])
	if current_page == "game" and feel.phase != "complete":
		_song_mix.switch_in_pause(tracks, active_track, track)
	else:
		_song_mix.select_track(tracks, id)
	_apply_backing_mix()
	_sync_mixer_tracks()


func _on_pause_track_selected(index: int) -> void:
	if current_page != "game" or not pause_overlay.visible: return
	_restart_when_backing_ready = false
	_pending_pause_track = -1
	if index == song_track.selected or pause_track.is_item_disabled(index):
		pause_track.select(song_track.selected)
		_update_pause_actions()
		return
	pause_practice.apply_pending_edit()
	_stop_track_preview()
	var track: Dictionary = song_track.get_item_metadata(index)
	if _needs_chart_load(track):
		if _begin_chart_load(track):
			_pending_pause_track = index
			_update_pause_actions()
		else:
			pause_track.select(song_track.selected)
		return
	_commit_pause_track(index)


func _finish_pause_track_load(payload: Dictionary) -> void:
	var index := _pending_pause_track
	_pending_pause_track = -1
	# The shared worker may still have been loading a previous choice.
	if _chart_load_key != _chart_key(song_track.get_item_metadata(index)):
		_on_pause_track_selected(index)
		return
	_commit_pause_track(index, payload)


func _commit_pause_track(index: int, payload: Dictionary = {}) -> void:
	var track: Dictionary = payload.get("track", song_track.get_item_metadata(index))
	if _needs_chart_load(track) or track.get("notes", []).is_empty() or (not payload.is_empty() and payload.note_plan.is_empty()):
		pause_track.select(song_track.selected)
		_refresh_practice_track_labels(false, pause_track)
		_update_pause_actions()
		_problem("谱面数据未加载，请返回曲库重新选择这首曲目。")
		return
	# Update the mix immediately. The current take and its results still belong
	# to active_track until Continue, Restart or Play Again commits the change.
	song_track.select(index)
	_apply_track_selection(payload)
	_refresh_practice_bars()
	pause_practice.set_options(_practice_bars.size(), _practice_options, _practice_first_bar)
	_refresh_practice_track_labels()
	_refresh_practice_track_labels(false, pause_track)
	_update_backing_status()
	_update_pause_actions()


func _song_practice_key() -> String:
	return SongPreferences.entry_key(active_song if current_page == "game" else selected_song)


func _reset_practice_selection() -> void:
	var wait_mode := SongPreferences.wait_mode(_interface_settings, selected_song)
	_practice_options = {"loop_enabled": false, "count_in": true, "wait_mode": wait_mode}
	_refresh_practice_bars()


func _refresh_practice_bars() -> void:
	var track := _selected_song_track()
	_practice_bars = PracticeBars.ranges(track)
	var span := PracticeBars.solo_span(track, _practice_bars)
	_practice_first_bar = span.x + 1 if span.x >= 0 else 1
	if span.y >= 0: _practice_bars.resize(span.y + 1)
	var last := maxi(1, _practice_bars.size())
	var first := _practice_first_bar
	if _practice_options.get("loop_enabled", false):
		first = clampi(int(_practice_options.get("start_bar", first)), first, last)
		last = clampi(int(_practice_options.get("end_bar", last)), first, last)
	_practice_options.merge({"start_bar": first, "end_bar": last}, true)
	detail_practice.set_options(_practice_bars.size(), _practice_options, _practice_first_bar)


func _edit_practice_options(options: Dictionary, mode_selected: bool) -> void:
	var wait_mode := bool(_practice_options.get("wait_mode", false))
	if mode_selected and options.wait_mode != wait_mode:
		wait_mode = options.wait_mode
		if SongPreferences.set_wait_mode(_interface_settings, _song_practice_key(), wait_mode):
			if _save_settings() != OK:
				push_warning("Could not save song practice mode preference.")
	_practice_options = options.duplicate()
	_practice_options["wait_mode"] = wait_mode
	if current_page == "song_detail": _refresh_practice_track_labels(song_track.get_popup().visible)


func _transport_options() -> Dictionary:
	var options := {"wait_mode": _practice_options.get("wait_mode", false),
		"loop_enabled": _practice_options.get("loop_enabled", false), "loop_count_in": _practice_options.get("count_in", true)}
	if options.loop_enabled and not _practice_bars.is_empty():
		options["start_beat"] = _practice_bars[int(_practice_options.start_bar) - 1].start_beat
		options["end_beat"] = _practice_bars[int(_practice_options.end_bar) - 1].end_beat
	return options


func _update_song_start_access(track: Dictionary) -> void:
	var chart_failed: bool = not _chart_failed_key.is_empty() and _chart_key(track) == _chart_failed_key \
		and track.get("notes", []).is_empty()
	song_start.disabled = track.is_empty() or not bool(track.get("playable", false)) \
		or _chart_load_pending_start or chart_failed or not _backing_can_begin_count_in()


func _update_song_info() -> void:
	var title := _song_title(selected_song)
	_set_text(song_info, "%s", title)
	var original := _selected_song_track()
	var info_track := original if not original.is_empty() else _preview_track(selected_song)
	var info := _song_info_fields(selected_song, info_track)
	song_info_card.show_song(info_track, title, info, _song_metadata_locale())
	var track := _scaled_track(original) if not original.is_empty() else {}
	_update_song_start_access(original)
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
	var note_count := int(track.get("note_count", 0))
	if not track.get("playable", false): note_count = int(track.get("source_note_count", note_count))
	_set_text(song_track_info, "%d BPM · %s 拍 · %d 个音符\n时长 %s", [roundi(track["bpm"]), " → ".join(meters), note_count, duration])
	if not bool(track.get("playable", false)):
		var code := str(track.get("reason_code", ""))
		var reason := str(ChartLibrary.GuitarPro.REASONS.get(code, track.get("reason_key", track.get("reason", "无法演奏此轨道"))))
		if not reason.is_empty(): _set_text(song_track_info, "%s\n%s", [song_track_info.text, tr(reason)])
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
	_update_backing_status()


func _start_selected_song() -> void:
	_stop_track_preview()
	if _career_conflict_blocks_play(): return
	if probe.state == "error":
		_probe_problem(probe.state_detail)
		return
	if song_bpm.get_line_edit().has_focus(): song_bpm.apply()
	detail_practice.apply_pending_edit()
	if not _backing_can_begin_count_in(): return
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
	_activate_song_track(track)
	_show_page("game")


func _activate_song_track(track: Dictionary) -> void:
	active_song = _copy_song_tracks(selected_song)
	if _scale_practice.position >= 0: active_song.title = _song_title(selected_song)
	var index := _track_index(selected_song, str(track.get("id", "")))
	if index >= 0 and is_same(track, selected_song.tracks[index]):
		active_track = active_song.tracks[index].duplicate()
	else:
		active_track = track.duplicate()
	if not _practice_bars.is_empty() and (_practice_first_bar > 1
			or float(_practice_bars.back().end_beat) < float(track.length_beats)):
		# Use the original track's absolute beats so the full backing can seek
		# to the same measure. Only the active practice copy gets these limits.
		active_track["start_beat"] = _practice_bars[_practice_first_bar - 1].start_beat
		active_track["length_beats"] = _practice_bars.back().end_beat
	# The worker validated this exact source array, before the active session
	# took its own snapshot. Feel takes the plan once and owns its mutable notes.
	_active_note_plan = _preview_note_plan if is_same(track["notes"], _preview_note_source) else {}
	# Staff preparation is display-only and travels with this selected track.
	var staff_plan := _preview_staff_plan if is_same(track, _preview_staff_source) else {}
	game_highway.set_score_track(active_track, staff_plan)


func _track_index(song: Dictionary, track_id: String) -> int:
	for index in range((song.get("tracks", []) as Array).size()):
		if str(song.tracks[index].get("id", "")) == track_id: return index
	return -1


static func _copy_song_tracks(song: Dictionary) -> Dictionary:
	# Selection replaces whole track dictionaries or their payload fields.
	# The imported notation and note arrays stay read-only. Feel owns a
	# separate mutable chart, and tempo edits copy the original tempo map.
	var copy := song.duplicate()
	var tracks: Array[Dictionary] = []
	for track: Dictionary in song.get("tracks", []): tracks.append(track.duplicate())
	copy["tracks"] = tracks
	return copy


func _release_song_payloads(song: Dictionary) -> void:
	for track: Dictionary in song.get("tracks", []):
		track.erase("notes")
		track.erase("score_bars")
		track.erase("score_marks")
		if track.has("chords_file"): track.erase("chords")


func _needs_chart_load(track: Dictionary) -> bool:
	return not track.is_empty() and selected_song.get("format", "") in ["guitar_pro", "musicxml"] and (
		not track.has("notes") or (not track.has("score_bars") and not str(track.get("score_file", "")).is_empty()))


func _chart_key(track: Dictionary) -> Array:
	return [selected_song.get("path", ""), selected_song.get("cache_directory", ""),
		track.get("id", ""), track.get("chart_file", ""), track.get("score_file", "")]


static func _load_chart_payload(song: Dictionary, track: Dictionary, prepare_staff := false, already_loaded := false) -> Dictionary:
	var loaded := track if already_loaded else ChartLibrary.load_track_score(song, ChartLibrary.load_track_chart(song, track))
	return {"track": loaded, "already_loaded": already_loaded,
		"note_plan": Feel.prepare_song_notes(loaded),
		"staff_prepared": prepare_staff,
		"staff_plan": PerformanceStaff.prepare_track(loaded) if prepare_staff and not loaded.get("notes", []).is_empty() else {}}


## Selection and completed imports own the worker. Painting the paper or
## changing the displayed tempo never starts a load.
func _prepare_selected_chart(track: Dictionary = _selected_song_track()) -> void:
	if _chart_load_thread != null: return
	if _needs_chart_load(track):
		if _chart_key(track) != _chart_failed_key: _begin_chart_load(track)
	elif not track.get("notes", []).is_empty() and (not is_same(track.notes, _preview_note_source) \
			or (not is_same(track, _preview_staff_source) and _song_notation_mode(selected_song) != "tab")):
		_begin_chart_load(track, true)


func _begin_chart_load(track: Dictionary, already_loaded := false) -> bool:
	if _chart_load_thread != null: return true
	_chart_load_key = _chart_key(track)
	var prepare_staff := _song_notation_mode(selected_song) != "tab"
	_chart_load_thread = Thread.new()
	if _chart_load_thread.start(_load_chart_payload.bind(selected_song.duplicate(), track.duplicate(), prepare_staff, already_loaded)) == OK:
		return true
	_chart_load_thread = null
	if already_loaded: return false
	_chart_failed_key = _chart_load_key
	_problem("无法启动谱面加载。")
	return false


func _poll_chart_load() -> void:
	if _chart_load_thread == null or _chart_load_thread.is_alive(): return
	if _pending_pause_track >= 0 and current_page != "game": return
	# Leave the button response and any newly opened pause card free of paper layout.
	if current_page == "song_detail":
		if interaction_state == InteractionState.PAUSED: return
	elif "song_detail" in [_settings_return_page, _lab_return_page, _lab_settings_return_page]:
		return
	var payload: Dictionary = _chart_load_thread.wait_to_finish()
	_chart_load_thread = null
	if _pending_pause_track >= 0:
		_finish_pause_track_load(payload)
		return
	if current_page != "song_detail": return
	var loaded: Dictionary = payload.track
	var track := _selected_song_track()
	if _chart_load_key != _chart_key(track):
		_prepare_selected_chart()
		_refresh_score_preview()
		return
	if payload.already_loaded:
		if is_same(track.get("notes"), payload.track.get("notes")) and is_same(track.get("score_bars"), payload.track.get("score_bars")):
			_preview_note_source = track.notes
			_preview_note_plan = payload.note_plan
			if payload.staff_prepared:
				_preview_staff_source = track
				_preview_staff_plan = payload.staff_plan
		else:
			_prepare_selected_chart()
			_refresh_score_preview()
		return
	var start := _chart_load_pending_start
	_chart_load_pending_start = false
	if _needs_chart_load(loaded): _chart_failed_key = _chart_load_key
	_install_chart_payload(payload)
	if PracticeBars.is_solo_track(loaded): _refresh_practice_bars()
	_update_song_info()
	if start:
		_start_selected_song()
		if current_page != "song_detail": return
	_prepare_selected_chart()
	_refresh_score_preview()


func _install_chart_payload(payload: Dictionary) -> void:
	var loaded: Dictionary = payload.track
	var index := _track_index(selected_song, str(loaded.get("id", "")))
	if index >= 0:
		_release_song_payloads(selected_song)
		selected_song["tracks"][index] = loaded
		if song_track.selected >= 0: song_track.set_item_metadata(song_track.selected, loaded)
		_preview_note_source = loaded.get("notes", [])
		_preview_note_plan = payload.note_plan
		if payload.staff_prepared:
			_preview_staff_source = loaded
			_preview_staff_plan = payload.staff_plan


func _bind_audio_checkbox(button: CheckBox, caption: String) -> void:
	button.theme_type_variation = &"MonitorCheckBox"
	button.focus_entered.connect(func() -> void: button.theme_type_variation = &"FocusedMonitorCheckBox")
	button.focus_exited.connect(func() -> void: button.theme_type_variation = &"MonitorCheckBox")
	_set_text(button, caption)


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
	_game_record_song = CheckBox.new()
	_game_record_song.name = "GameRecordSong"
	_game_record_song.set_meta("layout_owned_width", true)
	_bind_audio_checkbox(_game_record_song, "recording.once")
	_game_record_song.toggled.connect(_on_song_recording_toggled)
	monitor_bar.add_child(_game_record_song)
	_game_record_song.hide()
	monitor_switch = CheckBox.new()
	_bind_audio_checkbox(monitor_switch, "吉他声音")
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
	var footer_clearance := _monitor_footer.custom_minimum_size.y + 46.0 if _is_performance_page() and is_instance_valid(_monitor_footer) else 0.0
	pause_overlay.set_footer_clearance(footer_clearance)


func _place_monitor_bar(in_lab: bool) -> void:
	var parent: Control = _game_monitor_layer
	if in_lab: parent = _lab_monitor_slot
	if monitor_bar.get_parent() != parent:
		monitor_bar.reparent(parent, false)


func _sync_monitor_access() -> void:
	if not is_instance_valid(probe) or not is_instance_valid(monitor_bar): return
	# Keep the shared preference intact while the raw calibration clock is active.
	var performance := _is_performance_page()
	var in_lab := current_page == "latency"
	var calibration := current_page == "calibration"
	var mute_changed := monitor_switch.disabled != calibration
	if mute_changed:
		monitor_switch.disabled = calibration
		monitor_switch.set_pressed_no_signal(not calibration and bool(_interface_settings.get_value("audio", "guitar_monitor", true)))
		_set_text(monitor_switch, "calibration.monitor_muted" if calibration else "", null, "tooltip_text")
	if is_instance_valid(_prep_monitor_switch):
		_prep_monitor_switch.set_pressed_no_signal(monitor_switch.button_pressed)
	if is_instance_valid(_monitor_footer):
		_monitor_footer.visible = performance
		_game_monitor_layer.visible = performance
	monitor_bar.visible = performance or in_lab
	var show_switch := performance or (in_lab and interaction_state == InteractionState.TESTING)
	var monitor_visibility_changed := monitor_switch.visible != show_switch or mute_changed
	monitor_switch.visible = show_switch
	probe.set_monitoring_enabled(show_switch and not calibration and monitor_switch.button_pressed)
	_sync_denoise_capture_access()
	if monitor_visibility_changed: _refresh_monitor_status()


func _sync_denoise_capture_access() -> void:
	if is_instance_valid(effects_editor):
		effects_editor.set_denoise_capture_available(interaction_state == InteractionState.TESTING \
				and current_page == "latency" and _audio_lab_tab() == AudioLabTab.EFFECTS and monitor_switch.button_pressed \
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


func _bind_monitor_volume(row: HBoxContainer, caption := "吉他音量") -> void:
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


func _loudness_cache_root() -> String:
	return backing_cache_root if _interface_settings.get_value("audio", "backing_loudness_enabled", true) else ""


func _apply_loudness_preference() -> void:
	var enabled := bool(_interface_settings.get_value("audio", "backing_loudness_enabled", true))
	settings_view.get_node("%AutoBackingLoudness").set_pressed_no_signal(enabled)
	backing_player.set_loudness_reference(_loudness_cache_root(), _song_mix.reference_ids)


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
	_set_text(row.get_node("Value"), "%d%%", roundi(slider.value))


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
		if section in ["interface", "audio", "gameplay", "diagnostics", "score_editor"] or section.begins_with("ui_colors_"):
			defaults.erase_section(section)
	for key in ["onboarding_seen", "onboarding_profile_skipped"]:
		if _interface_settings.has_section_key("interface", key):
			defaults.set_value("interface", key, _interface_settings.get_value("interface", key))
	if _save_settings(defaults) != OK:
		_set_text(notice, "无法保存默认设置。")
		notice.show()
		return
	_interface_settings = defaults
	_apply_score_editor_preferences()
	settings_view.select_section("general")
	output_settings.settings_config = defaults
	_stop_metronome_preview()
	output_settings.reload_preference()
	_apply_default_audio_levels()
	_apply_loudness_preference()
	_apply_metronome_preferences()
	monitor_switch.set_pressed_no_signal(true)
	_sync_monitor_access()
	feel_tolerance.set_value_no_signal(100.0)
	feel.timing_scale = feel_tolerance.value / 100.0
	_update_tolerance_hint()
	diagnostic_record_switch.set_pressed_no_signal(false)
	_apply_developer_recording_preference(false)
	_apply_interface_preferences()
	_open_string_settings.set_enabled_pages(_open_string_pages)
	navigation.force_release()
	_configure_navigation()
	ui_font_field.text = ui_font_family
	ui_text_scale_select.select(0)
	window_mode_select.select(0)
	_refresh_theme_pack_controls()
	_apply_background_playback()
	notation_mode_select.select(NOTATION_MODES.find(notation_mode))
	notation_order_select.select(NOTATION_ORDERS.find(notation_order))
	accept_song_notation_switch.set_pressed_no_signal(accept_song_notation)
	settings_view.get_node("%HideStaffStringColors").set_pressed_no_signal(hide_staff_string_colors)
	_load_staff_colors()
	game_highway.staff_string_colors_enabled = not hide_staff_string_colors
	settings_view.get_node("%ShowFretboard").set_pressed_no_signal(show_fretboard)
	game_highway.show_fretboard = show_fretboard
	_sync_input_settings()
	_apply_game_notation()
	score_scroll_select.select(SCORE_SCROLL_MODES.find(score_scroll_mode))
	_performance_preview.set_selected_mode(score_scroll_mode)
	game_highway.set_scroll_mode(score_scroll_mode)
	_apply_judgment_style()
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
	_cancel_input_recovery()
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
	if _save_settings() != OK:
		push_warning("Could not save audio preference.")


func _refresh_monitor_status() -> void:
	_sync_denoise_capture_access()
	_set_text(monitor_status_label, probe.monitor_status)
	_set_text(monitor_status_label, probe.monitor_status, null, "tooltip_text")
	monitor_status_label.visible = monitor_switch.visible and monitor_switch.button_pressed and not probe.monitor_status.is_empty()


func _apply_monitor_effects() -> void:
	if is_instance_valid(probe): probe.set_monitor_effects(effects_chain.processing_state())


func _refresh_effects_status() -> void:
	_sync_denoise_capture_access()
	if is_instance_valid(effects_editor): effects_editor.set_status(probe.effects_status)


func _initialize_effects() -> void:
	if effects_chain == null:
		effects_chain = EffectsChain.new(settings_store_path.get_base_dir().path_join("effects_presets.json"))
		effects_chain.restore_active_preference(_interface_settings.get_value("audio_lab", "effects", {}))
		effects_chain.changed.connect(_apply_monitor_effects)
		effects_chain.changed.connect(_queue_audio_lab_preference_save)
		_audio_lab_save_timer = Timer.new()
		_audio_lab_save_timer.one_shot = true
		_audio_lab_save_timer.timeout.connect(_save_audio_lab_preferences)
		add_child(_audio_lab_save_timer)
	noise_learning = NoiseFloorLearning.new(effects_chain)
	recognition_gate.restore(_interface_settings)
	recognition_gate.configuration_changed.connect(_configure_noise_learning)


func _queue_audio_lab_preference_save() -> void:
	_audio_lab_preferences_dirty = true
	_audio_lab_save_timer.start(0.4)


func _save_audio_lab_preferences() -> void:
	if not _audio_lab_preferences_dirty: return
	var preferences := {"effects": effects_chain.active_preference()}
	if is_instance_valid(effects_editor): preferences["stage"] = effects_editor.stage_preference()
	if is_instance_valid(_chord_dictionary): preferences["chord"] = _chord_dictionary.selection_preference()
	var changed := false
	for key: String in preferences:
		var saved: Variant = _interface_settings.get_value("audio_lab", key, {})
		if typeof(saved) == typeof(preferences[key]) and saved == preferences[key]: continue
		_interface_settings.set_value("audio_lab", key, preferences[key])
		changed = true
	if changed and _save_settings() != OK:
		push_warning("Could not save audio lab preferences.")
	_audio_lab_preferences_dirty = false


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
	effects_editor.restore_stage(str(_interface_settings.get_value("audio_lab", "stage", "pedals")))
	effects_editor.stage_changed.connect(_queue_audio_lab_preference_save)
	var effects_library := lab.get_node("%EffectsLibrary")
	effects_library.bind_chain(effects_chain)
	effects_library.pedal_added.connect(effects_editor.select_pedal)
	_lab_monitor_slot = lab.get_node("%MonitorSlot")
	lab_tabs = lab.get_node("%LabPages")
	lab.get_node("%EditorTab").pressed.connect(_open_lab_editor)
	lab_tabs.tab_changed.connect(_on_audio_lab_tab_changed)
	_chord_dictionary = lab.get_node("%ChordDictionary")
	_chord_dictionary.music_display = music_display
	_chord_dictionary.refresh_music_display()
	_chord_dictionary.restore_selection(_interface_settings.get_value("audio_lab", "chord", {}))
	_chord_dictionary.selection_changed.connect(_queue_audio_lab_preference_save)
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


func _open_lab_editor() -> void:
	if current_page != "latency" or interaction_state != InteractionState.TESTING: return
	_editor_return_page = "latency"
	_show_page("score_editor")


func _audio_lab_tab() -> int:
	return lab_tabs.current_tab if is_instance_valid(lab_tabs) else AudioLabTab.CHORDS


func _saved_audio_lab_tab() -> int:
	# Old preferences can still point to calibration, now a standalone page.
	var saved := str(_interface_settings.get_value("interface", "audio_lab_tab", "effects"))
	return maxi(AudioLabTab.EFFECTS, AUDIO_LAB_TABS.find(saved))


func _remember_audio_lab_tab() -> void:
	if _onboarding_step >= 0 or not is_instance_valid(lab_tabs): return
	var tab: String = AUDIO_LAB_TABS[_audio_lab_tab()]
	if _interface_settings.get_value("interface", "audio_lab_tab", "") == tab: return
	_interface_settings.set_value("interface", "audio_lab_tab", tab)
	if _save_settings() != OK: push_warning("Could not remember the audio lab tab.")


func _set_audio_lab_tab(index: int) -> void:
	_routing_audio_lab = true
	lab_tabs.current_tab = index
	_routing_audio_lab = false


func _on_audio_lab_tab_changed(index: int) -> void:
	if _routing_audio_lab or current_page != "latency": return
	_sync_onboarding_guide()
	_sync_monitor_access()
	if index == AudioLabTab.CHORDS: _clear_lab_reading()
	_remember_audio_lab_tab()
	_sync_analysis_modes()
	if probe.state == "idle":
		pending_start = true
		_begin_capture()


func _fit_lab_reading_rows() -> void:
	if pitch_cards.is_empty(): return
	var card := pitch_cards[0]
	var note: Label = card.note
	var font := note.get_theme_font("font")
	var font_size := note.get_theme_font_size("font_size")
	var note_width := 0.0
	for midi in range(12):
		var note_label := music_display.pitch(midi)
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
	song_transport_controls = SongTransportControls.instantiate()
	add_child(song_transport_controls)
	song_transport_controls.hide()
	previous_note = song_transport_controls.get_node("Previous")
	var song_pause: Button = song_transport_controls.get_node("Pause")
	skip_note = song_transport_controls.get_node("Skip")
	for button in [previous_note, song_pause, skip_note]:
		var caption: String = button.tooltip_text
		_set_text(button, caption, null, "tooltip_text")
		_set_text(button, caption, null, "accessibility_name")
	previous_note.pressed.connect(_on_previous_note_pressed)
	song_pause.pressed.connect(_pause_test)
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
	# The input label is anchored to the board. Its first note may arrive
	# before containers have finished positioning the shared page.
	game_highway.item_rect_changed.connect(_input_visuals.queue_redraw)
	game_highway.set_notation_display(notation_mode, notation_order)
	game_highway.staff_string_colors_enabled = not hide_staff_string_colors
	game_highway.show_fretboard = show_fretboard
	game_highway.set_scroll_mode(score_scroll_mode)
	game_highway.judgment_style = judgment_style


func _build_settings(parent: Node) -> void:
	settings_view = SettingsPage.instantiate()
	# Configure the authored child before its _ready() reads output preferences.
	output_settings = settings_view.get_node("%OutputSettings")
	output_settings.settings_store_path = settings_store_path
	output_settings.settings_config = _interface_settings
	parent.add_child(settings_view)
	_performance_preview = settings_view.get_node("%ScoreScrollPreview")
	about_view = settings_view.get_node("%AboutPage")
	about_view.layout_updated.connect(func() -> void:
		if about_view.is_visible_in_tree():
			_apply_font_roles(about_view)
			_refresh_button_widths(about_view))
	settings_view.section_changed.connect(_on_settings_section_changed)
	settings_view.section_preference_changed.connect(func(section: String) -> void:
		_interface_settings.set_value("interface", "settings_section", section)
		if _save_settings() != OK: push_warning("Could not save settings page preference."))
	_open_string_settings = settings_view.get_node("%OpenStringControls")
	_open_string_settings.set_enabled_pages(_open_string_pages)
	_open_string_settings.pages_changed.connect(_set_open_string_pages)
	settings_view.get_node("%StartOnboarding").pressed.connect(_start_onboarding)
	settings_view.get_node("%RestoreDefaultSettings").pressed.connect(_restore_default_settings)
	notation_mode_select = settings_view.get_node("%NotationMode")
	notation_order_select = settings_view.get_node("%NotationOrder")
	for axis in ["Width", "Height"]:
		var slider: HSlider = settings_view.get_node("%Notation" + axis)
		slider.value_changed.connect(_on_notation_size_changed.bind(axis.to_lower()))
		slider.drag_started.connect(func() -> void: _adjusting_notation = true)
		slider.drag_ended.connect(func(changed: bool) -> void:
			_adjusting_notation = false
			if changed: _save_notation_size())
	accept_song_notation_switch = settings_view.get_node("%AcceptSongNotation")
	_set_text(accept_song_notation_switch, "曲谱未指定谱式时，使用这里选择的显示方式。", null, "tooltip_text")
	accept_song_notation_switch.set_pressed_no_signal(accept_song_notation)
	accept_song_notation_switch.toggled.connect(_set_accept_song_notation)
	var hide_staff_colors: CheckBox = settings_view.get_node("%HideStaffStringColors")
	hide_staff_colors.set_pressed_no_signal(hide_staff_string_colors)
	hide_staff_colors.toggled.connect(_set_hide_staff_string_colors)
	_load_staff_colors()
	for id in ["%StaffLinesColor", "%StaffInkColor"]:
		var picker: ColorPickerButton = settings_view.get_node(id)
		picker.color_changed.connect(func(_color: Color) -> void: _apply_staff_colors())
		picker.popup_closed.connect(_save_staff_colors)
	settings_view.get_node("%ResetStaffColors").pressed.connect(_reset_staff_colors)
	var fretboard_switch: CheckBox = settings_view.get_node("%ShowFretboard")
	fretboard_switch.set_pressed_no_signal(show_fretboard)
	fretboard_switch.toggled.connect(_set_show_fretboard)
	settings_view.get_node("%ShowSpectrum").toggled.connect(_set_input_visibility.bind("show_spectrum"))
	settings_view.get_node("%SpectrumStyle").item_selected.connect(func(index: int) -> void:
		_spectrum_style = InputVisuals.STYLES[index]
		_sync_input_settings()
		_interface_settings.set_value("interface", "spectrum_style", _spectrum_style)
		if _save_settings() != OK: push_warning("Could not save spectrum style."))
	settings_view.get_node("%SpectrumPosition").item_selected.connect(func(index: int) -> void:
		_spectrum_position = InputVisuals.POSITIONS[index]
		_sync_input_settings()
		_interface_settings.set_value("interface", "spectrum_position", _spectrum_position)
		if _save_settings() != OK: push_warning("Could not save spectrum position."))
	settings_view.get_node("%ShowInputName").toggled.connect(_set_input_visibility.bind("show_input_name"))
	for slider: HSlider in [settings_view.get_node("%SpectrumOpacity"), settings_view.get_node("%SpectrumHeight")]:
		slider.value_changed.connect(_on_spectrum_changed)
		slider.drag_started.connect(func() -> void: _adjusting_spectrum = true)
		slider.drag_ended.connect(func(changed: bool) -> void:
			_adjusting_spectrum = false
			if changed: _save_spectrum_settings())
	_sync_input_settings()
	notation_mode_select.select(NOTATION_MODES.find(notation_mode))
	notation_order_select.select(NOTATION_ORDERS.find(notation_order))
	_update_notation_order_access()
	_sync_preview_notation()
	notation_mode_select.item_selected.connect(func(index: int) -> void:
		set_notation_display(NOTATION_MODES[index], notation_order))
	notation_order_select.item_selected.connect(func(index: int) -> void:
		set_notation_display(notation_mode, NOTATION_ORDERS[index]))
	score_scroll_select = settings_view.get_node("%ScoreScrollMode")
	score_scroll_select.select(SCORE_SCROLL_MODES.find(score_scroll_mode))
	_performance_preview.set_selected_mode(score_scroll_mode)
	score_scroll_select.item_selected.connect(func(index: int) -> void:
		set_score_scroll_mode(SCORE_SCROLL_MODES[index]))
	var judgment_style_select: OptionButton = settings_view.get_node("%JudgmentStyle")
	judgment_style_select.item_selected.connect(func(index: int) -> void:
		judgment_style = JudgmentText.STYLE_IDS[index]
		_apply_judgment_style()
		_interface_settings.set_value("interface", "judgment_style", judgment_style)
		if _save_settings() != OK:
			push_warning("Could not save the judgment text style."))
	_apply_judgment_style()

	language_select = settings_view.get_node("%Language")
	for language: String in LANGUAGES:
		language_select.add_item(LANGUAGES[language])
	language_select.add_item("")
	_set_item_text(language_select, LANGUAGES.size(), "locale.follow_system")
	language_select.get_popup().auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	language_select.select(LANGUAGES.size() if language_preference == "system" else LANGUAGES.keys().find(language_preference))
	language_select.item_selected.connect(func(index: int) -> void:
		set_language("system" if index == LANGUAGES.size() else LANGUAGES.keys()[index]))
	var note_system: OptionButton = settings_view.get_node("%NoteSystem")
	_set_text(note_system, "notation.display_hint", null, "tooltip_text")
	note_system.select(MusicDisplay.NOTE_SYSTEMS.find(music_display.note_system))
	note_system.item_selected.connect(func(index: int) -> void:
		_set_music_display(MusicDisplay.NOTE_SYSTEMS[index], music_display.accidentals))
	var accidentals: OptionButton = settings_view.get_node("%Accidentals")
	_set_text(accidentals, "notation.display_hint", null, "tooltip_text")
	accidentals.select(MusicDisplay.ACCIDENTALS.find(music_display.accidentals))
	accidentals.item_selected.connect(func(index: int) -> void:
		_set_music_display(music_display.note_system, MusicDisplay.ACCIDENTALS[index]))
	ui_style_select = settings_view.get_node("%UiStyle")
	ui_style_select.item_selected.connect(func(index: int) -> void: set_ui_style(str(ui_style_select.get_item_metadata(index))))
	_theme_select = settings_view.get_node("%BackgroundVideo")
	_theme_select.item_selected.connect(_on_background_video_selected)
	_playback_select = settings_view.get_node("%BackgroundPlayback")
	_playback_select.item_selected.connect(_on_background_playback_selected)
	_refresh_theme_pack_controls()
	var import_theme_button: Button = settings_view.get_node("%ImportThemePack")
	_bind_action_button(import_theme_button, _open_theme_pack_picker, 0)
	settings_view.get_node("%ThemePackFile").file_selected.connect(_import_theme_pack)
	ui_text_scale_select = settings_view.get_node("%TextScale")
	ui_text_scale_select.select(UITypography.USER_SCALES.find(ui_text_scale) if ui_text_scale in UITypography.USER_SCALES else 0)
	ui_text_scale_select.item_selected.connect(func(index: int) -> void: set_ui_text_scale(float(UITypography.USER_SCALES[index])))
	settings_view.get_node("%OpenSongFolder").pressed.connect(func() -> void: _open_song_folder(library_folder))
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
	settings_manual_offset.value_changed.connect(func(_value: float) -> void: _refresh_manual_offset_display())
	settings_manual_offset.get_line_edit().editing_toggled.connect(func(_editing: bool) -> void:
		_refresh_manual_offset_display.call_deferred())
	settings_apply_manual = settings_view.get_node("%ApplyManual")
	settings_apply_manual.pressed.connect(_apply_manual_calibration)
	_bind_audio_level([settings_view.get_node("%MasterVolume")], "总音量", "master_volume", _apply_master_volume)
	_bind_audio_level([settings_view.get_node("%BackingVolume")], "曲目伴奏", "backing_volume", backing_player.set_global_volume)
	_apply_loudness_preference()
	settings_view.get_node("%AutoBackingLoudness").toggled.connect(func(enabled: bool) -> void:
		_interface_settings.set_value("audio", "backing_loudness_enabled", enabled)
		_apply_loudness_preference()
		_save_audio_preferences())
	_bind_monitor_volume(settings_view.get_node("%MonitorVolume"), "吉他声音")
	_bind_sound_volume([settings_view.get_node("%MetronomeVolume"), settings_view.get_node("%GameMetronomeVolume")],
		"节拍器音量", "metronome_volume", metronome)
	_bind_sound_volume([settings_view.get_node("%MenuVolume")], "菜单提示音", "menu_cue_volume", menu_string_sound)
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
		_cancel_input_recovery()
		_update_channels(0)
		_input_config_changed())
	input_settings.append({"device": device, "channel": channel,
		"meter": settings_view.get_node("%InputMeter"), "level": settings_view.get_node("%InputLevel")})
	rate_select = settings_view.get_node("%Rate")
	buffer_select = settings_view.get_node("%Buffer")
	buffer_select.item_selected.connect(func(index: int) -> void:
		_remember_input_format("buffer", CAPTURE_BUFFERS[index])
		_input_config_changed())
	rate_select.item_selected.connect(func(_index: int) -> void:
		_remember_input_format("rate", _selected_rate())
		_refresh_buffer_labels()
		_input_config_changed())
	_refresh_buffer_labels()
	window_select = settings_view.get_node("%WindowSize")
	_default_input_format = Vector2i(buffer_select.selected, window_select.selected)
	window_select.item_selected.connect(func(index: int) -> void:
		_remember_input_format("window", index)
		_input_config_changed())
	settings_view.get_node("%RecognitionControls").bind_model(recognition_gate, true)
	var fixed: SpinBox = settings_view.get_node("%RecognitionFixed")
	fixed.value_changed.connect(recognition_gate.set_fixed)
	recognition_gate.changed.connect(_refresh_recognition_gate)
	_refresh_recognition_gate()
	settings_capture = settings_view.get_node("%Capture")
	settings_capture.pressed.connect(func() -> void:
		if probe.state == "running":
			note_control_enabled = false
			_onboarding_capture_stopped = _onboarding_step >= 0
			if _interface_settings.has_section_key("audio", "guided_menu_input"):
				_interface_settings.erase_section_key("audio", "guided_menu_input")
				_save_audio_preferences()
			probe.stop_capture()
		else:
			_onboarding_capture_stopped = false
			note_control_enabled = true
			_begin_capture())
	settings_view.get_node("%RefreshInputs").pressed.connect(_refresh_inputs)

	diagnostic_record_switch = settings_view.get_node("%RecordSwitch")
	_set_text(diagnostic_record_switch, "recording.developer.auto")
	_set_text(diagnostic_record_switch, "recording.developer.hint", null, "tooltip_text")
	diagnostic_record_switch.set_pressed_no_signal(bool(_interface_settings.get_value("diagnostics", "record_sessions", false)))
	diagnostic_record_switch.toggled.connect(func(enabled: bool) -> void:
		_interface_settings.set_value("diagnostics", "record_sessions", enabled)
		_save_settings()
		_apply_developer_recording_preference(enabled))
	diagnostic_settings_status = settings_view.get_node("%RecordStatus")
	var open_recordings: Button = settings_view.get_node("%OpenRecordings")
	_set_text(open_recordings, "recording.folder_hint", {"folder": _recordings_path()}, "tooltip_text")
	open_recordings.pressed.connect(_open_recordings_folder)
	var analyze_recording: Button = settings_view.get_node("%AnalyzeRecording")
	_set_text(analyze_recording, "recording.analysis.action")
	analyze_recording.pressed.connect(_select_recording_to_analyze)
	_style_settings_controls(settings_view)


func _set_music_display(note_system: String, accidentals: String) -> void:
	music_display.note_system = note_system
	music_display.accidentals = accidentals
	_interface_settings.set_value("interface", "note_system", note_system)
	_interface_settings.set_value("interface", "accidentals", accidentals)
	if _save_settings() != OK:
		push_warning("Could not save note display preferences.")
	_refresh_music_display()
	_refresh_library_preview_text()
	if not selected_song.is_empty(): _update_song_info()
	_update_calibration_info()
	_sync_header_shortcuts()
	if current_page == "latency" and not pitch_cards.is_empty(): _paint_lab_reading()


func _refresh_music_display() -> void:
	settings_view.get_node("%NoteSystem").select(MusicDisplay.NOTE_SYSTEMS.find(music_display.note_system))
	settings_view.get_node("%Accidentals").select(MusicDisplay.ACCIDENTALS.find(music_display.accidentals))
	tuner.queue_redraw()
	if is_instance_valid(_chord_dictionary):
		_chord_dictionary.refresh_music_display()
		_fit_lab_reading_rows()


func _sync_input_visibility() -> void:
	if not is_instance_valid(_input_visuals): return
	var active := _is_performance_page() and interaction_state == InteractionState.TESTING \
		and feel.phase != "complete" and (_show_input_name or (_show_spectrum and _spectrum_opacity > 0))
	if _input_visuals.visible == active:
		if active and is_instance_valid(probe) and probe.input_bins != _input_visuals.wants_bins():
			_sync_analysis_modes()
		return
	_input_visuals.visible = active
	_missing_display_frames = 0
	if not active: _input_visuals.clear()
	if is_instance_valid(probe): _sync_analysis_modes()


func _sync_input_settings() -> void:
	if not is_instance_valid(settings_view): return
	settings_view.get_node("%ShowSpectrum").set_pressed_no_signal(_show_spectrum)
	var style: OptionButton = settings_view.get_node("%SpectrumStyle")
	style.select(InputVisuals.STYLES.find(_spectrum_style))
	style.disabled = not _show_spectrum
	var placement: OptionButton = settings_view.get_node("%SpectrumPosition")
	placement.select(InputVisuals.POSITIONS.find(_spectrum_position))
	placement.disabled = not _show_spectrum
	settings_view.get_node("%ShowInputName").set_pressed_no_signal(_show_input_name)
	var opacity_slider: HSlider = settings_view.get_node("%SpectrumOpacity")
	var height_slider: HSlider = settings_view.get_node("%SpectrumHeight")
	opacity_slider.set_value_no_signal(_spectrum_opacity)
	height_slider.set_value_no_signal(_spectrum_height)
	opacity_slider.editable = _show_spectrum
	height_slider.editable = _show_spectrum
	settings_view.get_node("%SpectrumValue").text = Locale.percent(_spectrum_opacity)
	settings_view.get_node("%SpectrumHeightValue").text = Locale.percent(_spectrum_height)
	var tint: Color = _ui_colors().accent
	var opacity := _spectrum_opacity if _show_spectrum else 0
	_input_visuals.configure(game_highway, music_display, tint, opacity, _show_input_name, _spectrum_height, _spectrum_style, _spectrum_position)
	_performance_preview.configure(jazz_background.presentation, theme, music_display, tint, opacity, _show_input_name, _spectrum_height, _spectrum_style, _spectrum_position)
	_sync_input_visibility()


func _set_input_visibility(enabled: bool, key: String) -> void:
	if key == "show_spectrum": _show_spectrum = enabled
	else: _show_input_name = enabled
	_interface_settings.set_value("interface", key, enabled)
	if _save_settings() != OK: push_warning("Could not save input visibility.")
	_sync_input_settings()


func _on_spectrum_changed(_percent: float) -> void:
	_spectrum_opacity = roundi(settings_view.get_node("%SpectrumOpacity").value)
	_spectrum_height = roundi(settings_view.get_node("%SpectrumHeight").value)
	_sync_input_settings()
	if not _adjusting_spectrum: _save_spectrum_settings()


func _save_spectrum_settings() -> void:
	_interface_settings.set_value("interface", "spectrum_opacity", _spectrum_opacity)
	_interface_settings.set_value("interface", "spectrum_height", _spectrum_height)
	if _save_settings() != OK: push_warning("Could not save spectrum settings.")


func set_notation_display(mode: String, order: String) -> void:
	notation_mode = mode if mode in NOTATION_MODES else "tab"
	notation_order = order if order in NOTATION_ORDERS else "staff_top"
	notation_mode_select.select(NOTATION_MODES.find(notation_mode))
	notation_order_select.select(NOTATION_ORDERS.find(notation_order))
	_interface_settings.set_value("interface", "notation_mode", notation_mode)
	_interface_settings.set_value("interface", "notation_order", notation_order)
	if _save_settings() != OK:
		push_warning("Could not save notation display preferences.")
	# Display preferences never restart or rejudge the paused performance.
	_apply_game_notation()


func set_score_scroll_mode(mode: String) -> void:
	if mode not in SCORE_SCROLL_MODES or score_scroll_mode == mode: return
	score_scroll_mode = mode
	score_scroll_select.select(SCORE_SCROLL_MODES.find(mode))
	_performance_preview.set_selected_mode(mode)
	game_highway.set_scroll_mode(mode)
	_interface_settings.set_value("interface", "score_scroll_mode", mode)
	if _save_settings() != OK:
		push_warning("Could not save the score scrolling preference.")


func _on_notation_size_changed(value: float, axis: String) -> void:
	# A song can override the preferred mode while its pause menu is open.
	var key := "notation_" + axis + "_" + _game_notation_mode()
	_interface_settings.set_value("interface", key, roundi(value))
	_sync_notation_size()
	if not _adjusting_notation: _save_notation_size()


func _save_notation_size() -> void:
	if _save_settings() != OK: push_warning("Could not save the notation size.")


func _sync_notation_size() -> void:
	if not is_instance_valid(_performance_preview): return
	var mode := _game_notation_mode()
	var values := Vector2i(
		clampi(int(_interface_settings.get_value("interface", "notation_width_" + mode, 50)), 0, 100),
		clampi(int(_interface_settings.get_value("interface", "notation_height_" + mode, 50)), 0, 100))
	settings_view.get_node("%NotationWidth").set_value_no_signal(values.x)
	settings_view.get_node("%NotationHeight").set_value_no_signal(values.y)
	settings_view.get_node("%NotationWidthValue").text = Locale.percent(values.x)
	settings_view.get_node("%NotationHeightValue").text = Locale.percent(values.y)
	_performance_preview.highway.set_notation_size(values)
	game_highway.set_notation_size(values)


func _apply_judgment_style() -> void:
	game_highway.judgment_style = judgment_style
	settings_view.get_node("%JudgmentStyle").select(JudgmentText.STYLE_IDS.find(judgment_style))
	settings_view.get_node("%JudgmentStylePreview").style_id = judgment_style
	_performance_preview.highway.judgment_style = judgment_style


func _apply_judgment_contrast() -> void:
	if not is_instance_valid(settings_view): return
	var colors := _ui_colors()
	var backdrop: Color = colors.background
	var panel: Color = colors.panel
	game_highway.judgment_contrast = JudgmentText.contrast_color(backdrop)
	_performance_preview.highway.judgment_contrast = game_highway.judgment_contrast
	settings_view.get_node("%JudgmentStylePreview").contrast_color = JudgmentText.contrast_color(backdrop.blend(panel))
	_sync_input_settings()


func _set_accept_song_notation(enabled: bool) -> void:
	accept_song_notation = enabled
	_interface_settings.set_value("interface", "accept_song_notation", enabled)
	if _save_settings() != OK:
		push_warning("Could not save song notation preference.")
	_apply_game_notation()


const STAFF_PALETTES := {
	"jazz_bar": {"lines": Color("efc990"), "ink": Color("ffe1a8")},
	"rehearsal_studio": {"lines": Color("284e4b"), "auxiliary": Color("59807d"), "ink": Color("476864")},
}


func _load_staff_colors() -> void:
	var defaults: Dictionary = STAFF_PALETTES.get(background_video, {"lines": PerformanceStaff.RULE, "ink": PerformanceStaff.INK})
	var saved: Variant = _interface_settings.get_value("interface", "staff_colors_" + background_video, {})
	for key in ["lines", "ink"]:
		var color: Variant = saved.get(key) if saved is Dictionary else null
		var picker: ColorPickerButton = settings_view.get_node("%StaffLinesColor" if key == "lines" else "%StaffInkColor")
		picker.color = Color(color if color is Color else defaults[key], 1.0)
	_apply_staff_colors()


func _apply_staff_colors() -> void:
	var lines: Color = settings_view.get_node("%StaffLinesColor").color
	var palette: Dictionary = STAFF_PALETTES.get(background_video, {})
	# Only the default palette distinguishes staff rules from barlines and ledger lines.
	var auxiliary: Color = palette.get("auxiliary", lines) if lines.is_equal_approx(palette.get("lines", lines)) else lines
	var ink: Color = settings_view.get_node("%StaffInkColor").color
	game_highway.set_staff_colors(Color(lines, 0.88), ink, auxiliary)
	_performance_preview.highway.set_staff_colors(Color(lines, 0.88), ink, auxiliary)


func _save_staff_colors() -> void:
	_interface_settings.set_value("interface", "staff_colors_" + background_video, {
		"lines": settings_view.get_node("%StaffLinesColor").color,
		"ink": settings_view.get_node("%StaffInkColor").color,
	})
	if _save_settings() != OK:
		push_warning("Could not save staff colors.")


func _reset_staff_colors() -> void:
	var key := "staff_colors_" + background_video
	if _interface_settings.has_section_key("interface", key):
		_interface_settings.erase_section_key("interface", key)
	_load_staff_colors()
	if _save_settings() != OK:
		push_warning("Could not reset staff colors.")


func _set_hide_staff_string_colors(hide_colors: bool) -> void:
	hide_staff_string_colors = hide_colors
	game_highway.staff_string_colors_enabled = not hide_colors
	_sync_preview_notation()
	_interface_settings.set_value("interface", "hide_staff_string_colors", hide_colors)
	if _save_settings() != OK:
		push_warning("Could not save the staff string color preference.")


func _set_show_fretboard(enabled: bool) -> void:
	show_fretboard = enabled
	game_highway.show_fretboard = enabled
	_sync_preview_notation()
	_interface_settings.set_value("interface", "show_fretboard", enabled)
	if _save_settings() != OK:
		push_warning("Could not save the fretboard display preference.")


func _update_notation_order_access() -> void:
	notation_order_select.disabled = notation_mode != "both" and _game_notation_mode() != "both"


func _game_notation_mode() -> String:
	if current_page == "game" or _settings_return_page == "game" or _lab_return_page == "game" or _lab_settings_return_page == "game":
		return _song_notation_mode(active_song)
	return notation_mode


func _song_notation_mode(song: Dictionary) -> String:
	if song.has("editor_trial_notation"): return str(song["editor_trial_notation"])
	if accept_song_notation:
		var song_mode := str(song.get("metadata", {}).get("default_notation", ""))
		if song_mode in NOTATION_MODES: return song_mode
	return notation_mode


func _apply_game_notation() -> void:
	var mode := _game_notation_mode()
	if mode != game_highway.notation_mode or notation_order != game_highway.notation_order:
		game_highway.set_notation_display(mode, notation_order)
	_update_notation_order_access()
	_sync_preview_notation()


func _sync_preview_notation() -> void:
	var board: Control = _performance_preview.highway
	var mode := _game_notation_mode()
	if board.notation_mode != mode or board.notation_order != notation_order:
		board.set_notation_display(mode, notation_order)
	board.staff_string_colors_enabled = not hide_staff_string_colors
	board.show_fretboard = show_fretboard
	_sync_notation_size()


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
	# The live performance preview owns its transport and monitor variations.
	if node is SubViewport: return
	if node is PanelContainer and node.has_meta("ui_panel"):
		node.set_meta("settings_panel", true)
		node.add_theme_stylebox_override("panel", _ui_panel_style(node))
	elif node is ColorPickerButton:
		node.theme_type_variation = &"SettingsButton"
		node.picker_created.connect(_style_color_picker.bind(node))
	elif node is OptionButton:
		node.theme_type_variation = "SettingsOption"
	elif node is CheckBox:
		node.theme_type_variation = "SettingsCheckBox"
	elif node is Button and not node.has_meta("navigation_action"):
		node.theme_type_variation = "OnboardingPrimary" if node.has_meta("onboarding_primary") else "SettingsButton"
	elif node is LineEdit:
		node.theme_type_variation = "SettingsLineEdit"
	for child in node.get_children(): _style_settings_controls(child)


func _style_color_picker(source: ColorPickerButton) -> void:
	# The picker owns its tabs, swatches and icon geometry. A page-wide
	# refresh must not add a second full-size button underneath each one.
	for button: Button in source.get_picker().find_children("*", "Button", true, false):
		button.set_meta("layout_owned_style", true)
		button.set_meta("layout_owned_width", true)
		button.theme_type_variation = &"PickerControl"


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
	if _save_settings() != OK:
		push_warning("Could not save onboarding progress.")
	_start_onboarding.call_deferred(true)


func _start_onboarding(automatic := false) -> void:
	if _onboarding_step >= 0 or not _settings_return_page.is_empty(): return
	_onboarding_capture_stopped = false
	_onboarding_auto_device = true
	_onboarding_scan_due = 0
	_onboarding_device_name = ""
	_onboarding_profile_skipped = automatic and bool(_interface_settings.get_value("interface", "onboarding_profile_skipped", false))
	_onboarding_library_explained = false
	_open_onboarding_step(OnboardingStep.DEVICE)
	if _onboarding_input_uid().is_empty() and probe.state in ["starting", "running"]:
		_refresh_inputs()


func _open_onboarding_step(step: int) -> void:
	_onboarding_step = step
	match step:
		OnboardingStep.DEVICE, OnboardingStep.STRING_CONTROLS: _show_page("home", true)
		OnboardingStep.TUNER: _show_page("tuner")
		OnboardingStep.TECHNIQUES: _show_page("home", true)
		OnboardingStep.SONG:
			if not _onboarding_profile_skipped and not career.store.has_profile(career.active_id):
				_show_page("home", true)
			else:
				_show_page("songs")
		OnboardingStep.CALIBRATION: _show_page("calibration_setup")
		OnboardingStep.LAB: _show_page("latency", false, AudioLabTab.EFFECTS)
		OnboardingStep.SETTINGS:
			_show_page("settings")
			settings_view.select_section("general")


func _onboarding_visible() -> bool:
	return is_instance_valid(_onboarding_guide) and _onboarding_guide.is_visible_in_tree()


func _onboarding_device_page() -> bool:
	return _onboarding_step == OnboardingStep.DEVICE and current_page in ["home", "settings"] and _settings_return_page.is_empty()


func _onboarding_profile_page() -> bool:
	return _onboarding_step == OnboardingStep.SONG and current_page == "home"


func _skip_onboarding_profile() -> void:
	if not _onboarding_profile_page(): return
	_onboarding_profile_skipped = true
	# An interrupted first tour can restart without asking for a profile again.
	_interface_settings.set_value("interface", "onboarding_profile_skipped", true)
	if _save_settings() != OK: push_warning("Could not save onboarding progress.")
	_show_page("songs")


func _onboarding_input_uid() -> String:
	var device: OptionButton = input_settings[0]["device"]
	if device.selected < 0: return ""
	var selected: Dictionary = device.get_item_metadata(device.selected)
	var uid := str(selected.get("uid", ""))
	return uid if uid == _manual_input_uid or InputDeviceConfig.is_instrument_candidate(selected) else ""


func _poll_onboarding_input() -> void:
	if not _onboarding_device_page() or not _onboarding_auto_device or _onboarding_capture_stopped: return
	if not _reconnect_uid.is_empty(): return
	if probe.state != "idle" and not probe.can_retry_capture(): return
	var now := Time.get_ticks_msec()
	if now < _onboarding_scan_due: return
	_onboarding_scan_due = now + 1500
	probe.refresh_devices()


func _check_onboarding_input(lane: Dictionary) -> void:
	if not _onboarding_auto_device or _onboarding_capture_stopped: return
	if not _onboarding_device_page() or not _onboarding_visible(): return
	if probe.state != "running" or probe.simulation or lane.get("simulation", false): return
	if int(lane.get("received_frames", 0)) <= 0: return
	var uid := _onboarding_input_uid()
	if uid.is_empty() or uid != str(lane.get("uid", "")): return
	var device: OptionButton = input_settings[0]["device"]
	_onboarding_device_name = device.get_item_text(device.selected)
	_onboarding_auto_device = false
	if InputDeviceConfig.is_instrument_candidate(device.get_item_metadata(device.selected)):
		# Keep the running stream. Switching menu control must not reopen the device.
		note_control_enabled = true
		_update_input_access(true)
		var channel: OptionButton = input_settings[0]["channel"]
		var selected := {"uid": uid, "channel": channel.selected}
		if _interface_settings.get_value("audio", "guided_menu_input", {}) != selected:
			_interface_settings.set_value("audio", "guided_menu_input", selected)
			_save_audio_preferences()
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
	_sync_header_shortcuts()
	_configure_navigation()
	if action != null: _activate_guitar_menu_button(action)
	else: _focus_visible_button(library_primary)


func _move_onboarding(direction: int) -> void:
	if not _onboarding_visible() or _onboarding_step + direction < 0: return
	if direction > 0 and _onboarding_step == OnboardingStep.SONG:
		if _onboarding_profile_page():
			_open_player_career()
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
	if _save_settings() != OK:
		push_warning("Could not save onboarding progress.")
	_show_page("home")


func _sync_onboarding_guide() -> void:
	if not is_instance_valid(_onboarding_guide): return
	settings_view.get_node("%StartOnboarding").disabled = _onboarding_step >= 0 or not _settings_return_page.is_empty()
	if (_fullscreen_score_preview != null
			or interaction_state in [InteractionState.PAUSED, InteractionState.EXIT_CONFIRM]
			or (is_instance_valid(player_panel) and player_panel.visible)):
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
	var technique_intro := _onboarding_step == OnboardingStep.TECHNIQUES and current_page == "home"
	var profile_intro := _onboarding_profile_page()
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
				body = tr("onboarding.string_badges")
				string_hint = tr("onboarding.guide_shortcuts")
				if not _onboarding_device_name.is_empty(): status = tr("声卡已连接：%s") % _onboarding_device_name
		OnboardingStep.TUNER:
			if current_page == "tuner":
				heading = tr("调音器")
				body = tr("onboarding.tune")
				if not _onboarding_device_name.is_empty(): status = tr("声卡已连接：%s") % _onboarding_device_name
		OnboardingStep.TECHNIQUES:
			if technique_intro:
				heading = tr("读懂特殊音符")
				body = tr("这些是六线谱上的技巧提示。选择下方的技巧，看它在游戏里怎样出现。")
		OnboardingStep.SONG:
			if profile_intro:
				heading = tr("创建玩家档案")
				body = tr("onboarding.profile_optional")
				target = player_corner.get_node("AvatarButton")
				next_label = tr("创建档案")
			elif current_page == "songs" and not _onboarding_library_explained:
				library_intro = true
				heading = tr("选择曲谱")
				body = tr("onboarding.library")
				string_hint = tr("onboarding.next_calibration") if _onboarding_practice_path().is_empty() else tr("onboarding.next_practice")
			elif current_page == "song_detail":
				heading = tr("准备跟弹")
				target = song_start
				body = tr("onboarding.practice")
				string_hint = tr("onboarding.start_playing")
		OnboardingStep.CALIBRATION:
			if current_page == "calibration_setup":
				heading = tr("延迟校准")
				body = tr("onboarding.calibration")
				target = calibration_start
		OnboardingStep.LAB:
			if current_page == "latency":
				heading = tr("工具", "home menu")
				body = tr("onboarding.tools")
				if _audio_lab_tab() == AudioLabTab.EFFECTS: target = monitor_switch
		OnboardingStep.SETTINGS:
			if current_page == "settings" and _settings_return_page.is_empty():
				heading = tr("设置")
				var tabs := settings_view.get_node("%Pages").get_tab_bar() as TabBar
				target = tabs
				region = func() -> Rect2: return tabs.get_tab_rect(0).merge(tabs.get_tab_rect(tabs.tab_count - 1))
				body = "\n".join([
					tr("通用：音量、语言、主题和曲库。"),
					tr("音频设备：输入、输出和采样率。"),
					tr("onboarding.game_settings"),
					tr("高级：延迟补偿、识别参数和开发录音。"),
					tr("关于：评分系统、制作人员和素材来源。")])
	_onboarding_guide.visible = not heading.is_empty()
	if _onboarding_visible():
		var alignment := Control.SIZE_SHRINK_CENTER
		if current_page == "tuner": alignment = Control.SIZE_SHRINK_BEGIN
		elif current_page in ["home", "settings"]: alignment = Control.SIZE_SHRINK_END
		var wide := profile_intro or _onboarding_step == OnboardingStep.SETTINGS or (current_page == "tuner" and ui_text_scale > 1.0)
		var last := _onboarding_step == OnboardingStep.SETTINGS
		var action := tr("完成引导") if last else tr("下一步")
		if not next_label.is_empty(): action = next_label
		_set_text(_onboarding_guide.previous_button, "第 4 弦 · 上一步")
		_set_text(_onboarding_guide.previous_button, "4弦 · 上一步", null, "accessibility_name")
		_set_text(_onboarding_guide.next_button, "第 6 弦 · %s", action)
		_set_text(_onboarding_guide.next_button, "6弦 · %s", action, "accessibility_name")
		_onboarding_guide.skip_profile_button.visible = profile_intro
		_onboarding_guide.present(_onboarding_step + 1, OnboardingStep.size(), heading, body, _onboarding_step > 0,
			alignment, welcome or string_intro or library_intro or technique_intro, status, wide, string_hint,
			welcome, library_intro, technique_intro)
		_onboarding_guide.get_node("Spotlight").present(target, _ui_colors()["accent"], region)


func _is_score_editor_page(page_key: String) -> bool:
	return page_key in ["score_editor", "score_editor_notes", "score_editor_metadata", "midi_fingering"]


func _style_score_editor_shell(colors: Dictionary) -> void:
	# This overlay is a Node2D to keep it out of the score's VBox layout.
	_score_notes.get_node("%Preview").get_node("%FretEntry").theme = theme
	var surface: StyleBoxFlat = _score_shell.get_theme_stylebox("panel")
	var toolbar: StyleBoxFlat = _score_shell.get_node("%Navigation").get_theme_stylebox("panel")
	var inspector: StyleBoxFlat = _score_notes.get_node("%Inspector").get_theme_stylebox("panel")
	var panel := Color(colors.panel, 1.0)
	surface.bg_color = panel
	toolbar.bg_color = panel.lerp(colors.ink, 0.06)
	toolbar.border_color = Color(colors.ink, 0.22)
	inspector.bg_color = Color(panel, 0.98)
	inspector.border_color = Color(colors.ink, 0.26)
	# Script-created notation dialogs and the separate file session have no
	# inherited Window theme. Refresh both on every theme change.
	for branch: Node in [_score_shell, _score_editor]:
		for dialog: AcceptDialog in branch.find_children("*", "AcceptDialog", true, false):
			if dialog is FileDialog and dialog.use_native_dialog: continue
			dialog.theme = theme
			dialog.theme_type_variation = &"ScoreEditorConfirmation"
			dialog.get_ok_button().theme_type_variation = &"ScoreEditorButton"
			if dialog is ConfirmationDialog: dialog.get_cancel_button().theme_type_variation = &"ScoreEditorButton"
			for field: Control in dialog.find_children("*", "Control", true, false):
				if not field.theme_type_variation.is_empty(): continue
				if field is OptionButton: field.theme_type_variation = &"ScoreEditorOption"
				elif field is CheckBox: field.theme_type_variation = &"ScoreEditorCheck"
				elif field is SpinBox:
					field.theme_type_variation = &"ScoreEditorSpin"
					field.get_line_edit().theme_type_variation = &"ScoreEditorField"
				elif field is LineEdit: field.theme_type_variation = &"ScoreEditorField"
				elif field is Button: field.theme_type_variation = &"ScoreEditorButton"


func _show_page_container() -> void:
	var visible_page := current_page
	if current_page == "calibration": visible_page = "game"
	var editor_mode := _is_score_editor_page(current_page)
	# The full-width editor owns its status row. Capture notices would cover its menu.
	_status_notice.visible = not editor_mode
	var show_game_shell := not editor_mode and _fullscreen_score_preview == null
	_game_shell.visible = show_game_shell
	jazz_background.visible = show_game_shell
	if is_instance_valid(_score_shell):
		_score_shell.visible = editor_mode
		_score_shell.get_node("%Fingering").visible = editor_mode and visible_page == "midi_fingering"
	for key in pages:
		pages[key].visible = key == visible_page or (key == "score_editor" and visible_page == "score_editor_notes")
	if is_instance_valid(_score_workspace):
		_score_workspace.set_workbench_visible(visible_page in ["score_editor", "score_editor_notes"], visible_page == "score_editor_notes")


func _reset_page_session(page_key: String, previous_page: String) -> void:
	if previous_page == "game": _finish_take_mix()
	_pending_pause_track = -1
	_new_track_record = false
	_input_interrupted = false
	if is_instance_valid(player_panel): player_panel.hide()
	_restart_when_backing_ready = false
	if is_instance_valid(backing_player): backing_player.stop()
	if is_instance_valid(exit_overlay): exit_overlay.hide()
	_set_home_buttons_enabled(true)
	_stop_diagnostic_recording("page_changed")
	_recording_error_until_usec = 0
	_record_this_song = _record_next_song and ((page_key == "game" and previous_page == "song_detail") \
		or (page_key == "calibration" and previous_page == "calibration_setup"))
	_record_next_song = false
	_record_replay_song = false
	_song_attempt_started = false
	if is_instance_valid(tuner): tuner.reset()
	_settings_return_page = ""
	_lab_return_page = ""
	_lab_settings_return_page = ""
	_lab_started_capture = false
	_resume_needs_restart = false
	# A failed refresh must not leave the old completion overlay on screen.
	feel.silence()


func _show_page(page_key: String, keep_onboarding := false, preferred_lab_tab := -1) -> void:
	if current_page == "midi_fingering":
		_request_fingering_exit(page_key)
		return
	if current_page in ["score_editor_metadata", "score_editor_notes"]:
		_request_editor_form_exit(page_key)
		return
	if page_key == "score_editor":
		_ensure_score_editor()
		_score_editor.library_root = library_folder
		(func() -> void:
			if current_page == "score_editor": _edit_loaded_score()).call_deferred()
	var opening_lab := page_key == "latency"
	if opening_lab and not _ensure_audio_lab(): return
	if page_key == "calibration_setup": _ensure_calibration_setup()
	var previous_page := current_page
	# Visiting the editor (including its song picker) via pause must not end the performance.
	var keep_lab_session := not _lab_return_page.is_empty() and (
		opening_lab or _is_score_editor_page(page_key) or (page_key == "songs" and not _editor_library_return.is_empty()))
	if not keep_lab_session and not _finish_career_attempt("page_changed"): return
	_close_score_fullscreen(false)
	if _is_editor_library() and page_key != "songs":
		_editor_library_location = _library_location()
		_set_library_location(_editor_library_return)
		_editor_library_return = {}
	elif previous_page == "songs" and page_key != "songs":
		_save_library_position()
		if page_key != "home": _remember_song_list()
	if "latency" in [previous_page, _settings_return_page]: _remember_audio_lab_tab()
	if opening_lab:
		_set_audio_lab_tab(preferred_lab_tab if preferred_lab_tab >= 0 else _saved_audio_lab_tab())
	if page_key == "home": _editor_return_page = "home"
	if not keep_lab_session: _reset_page_session(page_key, previous_page)
	current_page = page_key
	if page_key == "calibration_setup":
		if previous_page == "calibration":
			calibration_setup_bpm.set_value_no_signal(_selected_bpm)
		else:
			calibration_setup_bpm.set_value_no_signal(60.0)
			calibration_practice.set_wait_mode(false)
		_update_calibration_hint()
	if page_key in ["game", "calibration"]: _refresh_game_score_track()
	_apply_game_notation()
	if not keep_lab_session and page_key != "song_detail":
		_chart_load_pending_start = false
		_preview_note_source = []
		_preview_note_plan = {}
		_preview_staff_source = {}
		_preview_staff_plan = {}
	if not keep_lab_session and page_key != "game": _active_note_plan = {}
	_place_monitor_bar(opening_lab)
	if page_key == "song_detail":
		_reset_practice_selection()
		_refresh_practice_track_labels()
	if not keep_lab_session and page_key not in ["songs", "song_detail"]: _clear_library_backing()
	if page_key == "home":
		_library_collection = ""
		_reset_song_search()
	if page_key == "home" and not keep_onboarding: _onboarding_step = -1
	if page_key == "home" and keep_onboarding:
		_set_home_buttons_enabled(false)
	if page_key != "songs": _library_pending_open = ""
	# A stopped prepared stream would restart when another chart uses the same
	# BPM. Unaccompanied exercises own no backing, including calibration.
	if page_key in ["game", "calibration"] and not _has_backing():
		if is_instance_valid(backing_player): backing_player.clear()
		_backing_ready_key = ""
		_song_mix.clear_tracks()
		_sync_mixer_tracks()
	_set_settings_header_style(page_key == "settings")
	_show_page_container()
	song_bpm.editable = page_key == "song_detail"
	game_highway.single_string = false
	header.visible = not _is_score_editor_page(page_key) and page_key not in ["home", "game", "calibration"]
	_update_page_title()
	_set_text(notice, "")
	notice.hide()
	pending_start = page_key in ["game", "calibration", "latency", "tuner"]
	pending_game = page_key in ["game", "calibration"]
	navigation.force_release()
	_editor_library_search.visible = _is_editor_library()
	_song_search.visible = not _is_editor_library()
	if page_key == "songs": _refresh_songs()
	_set_interaction_state(InteractionState.TESTING if page_key in ["game", "calibration", "latency", "tuner"] else InteractionState.MENU)
	if page_key == "settings":
		_sync_preview_notation()
		_performance_preview.set_footer(_game_record_song.button_pressed, monitor_switch.button_pressed)
		if _onboarding_device_page(): settings_view.select_section("audio")
		else: settings_view.select_section(str(_interface_settings.get_value("interface", "settings_section", "general")))
		_refresh_input_labels(probe.last_frame, false)
	if page_key == "calibration_setup":
		if previous_page != "calibration": _restore_default_bpm()
		else: _set_selected_bpm(calibration_setup_bpm.value)
	if page_key == "home": _focus_visible_button.call_deferred(home_start)
	elif page_key == "song_detail" and not song_start.disabled: _focus_visible_button.call_deferred(song_start)
	elif page_key == "calibration_setup": _focus_visible_button.call_deferred(calibration_start)
	_sync_analysis_modes()
	if probe.state == "error" and (pending_start or page_key in ["settings", "calibration_setup"]):
		_probe_problem(probe.state_detail)
	elif page_key in ["home", "songs", "song_detail", "calibration_setup", "settings"] and not _is_editor_library():
		if note_control_enabled or (_onboarding_visible() and not _onboarding_capture_stopped):
			if probe.state == "idle": _begin_capture()
		elif page_key != "calibration_setup" and probe.state in ["running", "starting"]: probe.stop_capture()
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
		var titles := {"songs": "选择曲谱", "song_detail": "曲目信息",
			"calibration_setup": "延迟校准", "game": "曲目信息", "calibration": "延迟校准 · 一弦空弦",
			"latency": "音频实验室", "settings": "设置", "tuner": "调音器"}
		_set_text(page_title, str(titles.get(current_page, "")))


func _go_back() -> void:
	if current_page == "midi_fingering": _request_fingering_exit("score_editor")
	elif current_page == "score_editor_metadata": _request_editor_form_exit("score_editor")
	elif current_page == "score_editor_notes": _request_editor_form_exit(_editor_return_page)
	elif current_page == "score_editor": _show_page(_editor_return_page)
	elif current_page == "settings" and not _settings_return_page.is_empty(): _return_from_pause_settings()
	elif current_page == "settings" and _onboarding_device_page(): _show_page("home", true)
	elif current_page == "latency" and not _lab_return_page.is_empty(): _return_from_pause_lab()
	elif current_page == "calibration": _show_page("calibration_setup")
	elif current_page == "song_detail": _show_page("score_editor" if _editor_trial_preparing else "songs")
	elif current_page == "songs" and not _library_collection.is_empty():
		_library_pending_open = ""
		if not _is_editor_library():
			_save_library_position()
			_reset_song_search()
		_library_collection = ""
		library_primary = null
		_set_interaction_state(InteractionState.MENU)
		_refresh_songs()
	elif _is_editor_library():
		_show_page("score_editor")
		_edit_loaded_score()
	elif current_page == "game":
		if active_song.has("editor_trial_notation"):
			_show_page("score_editor")
			return
		_show_page("song_detail" if not active_song.is_empty() else "songs")
		if current_page == "song_detail":
			_prepare_selected_chart()
			_refresh_score_preview()
			_request_backing_preparation()
			_update_song_info()
	else: _show_page("home")


func _set_open_string_pages(pages_enabled: Dictionary) -> void:
	_open_string_pages = pages_enabled.duplicate()
	_interface_settings.set_value("gameplay", "open_string_pages", _open_string_pages)
	if _save_settings() != OK:
		push_warning("Could not save open-string control preferences.")
	navigation.force_release()
	_configure_navigation()


func _open_string_page() -> String:
	if _is_score_editor_page(current_page) or _is_editor_library(): return ""
	if interaction_state == InteractionState.EXIT_CONFIRM: return "exit_confirmation"
	if interaction_state == InteractionState.PAUSED: return "pause"
	if current_page in ["game", "calibration"] and feel.phase == "complete": return "results"
	if _onboarding_visible(): return "onboarding"
	if interaction_state == InteractionState.MENU and current_page in OpenStringControlSettings.PAGE_IDS: return current_page
	return ""


func _configure_navigation() -> void:
	if navigation == null: return
	_string_buttons.clear()
	if _is_editor_library():
		navigation.configure(null, null, Callable(), {})
		return
	if _is_score_editor_page(current_page):
		navigation.configure(_score_shell, null, Callable(), {})
		return
	var page := _open_string_page()
	var page_enabled := bool(_open_string_pages.get(page, true))
	for badge: Control in get_tree().get_nodes_in_group(StringBadge.SHORTCUT_GROUP):
		if is_ancestor_of(badge): badge.set_disabled(not page_enabled)
	if not page_enabled:
		navigation.configure(null, null, Callable())
		return
	var practice_controls: Control
	if interaction_state == InteractionState.MENU:
		if current_page == "song_detail": practice_controls = detail_practice
		elif current_page == "calibration_setup": practice_controls = calibration_practice
	var direct_actions: Dictionary = {}
	if practice_controls != null:
		_string_buttons[2] = practice_controls.get_node("%Mode")
		direct_actions[2] = _activate_guitar_menu_button.bind(_string_buttons[2], practice_controls.cycle_mode)
	if _onboarding_visible():
		for button: Button in [_onboarding_guide.previous_button, _onboarding_guide.next_button]:
			_string_buttons[button.get_meta("menu_string")] = button
		match current_page:
			"songs":
				for button: Button in [library_next, library_previous, library_confirm]:
					_string_buttons[button.get_meta("menu_string")] = button
					direct_actions[button.get_meta("menu_string")] = _browse_onboarding_library.bind(button)
			"song_detail": _string_buttons[song_start.get_meta("menu_string")] = song_start
			"calibration_setup": _string_buttons[calibration_start.get_meta("menu_string")] = calibration_start
		for number: int in _string_buttons:
			if not direct_actions.has(number): direct_actions[number] = _activate_guitar_menu_button.bind(_string_buttons[number])
		navigation.configure(self, null, Callable(), direct_actions)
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
	var sixth_string_exits := false
	for button: Button in navigation_root.find_children("*", "Button", true, false):
		var number := int(button.get_meta("string_shortcut", 0))
		if number > 0 and button.is_visible_in_tree():
			_string_buttons[number] = button
			direct_actions[number] = _activate_guitar_menu_button.bind(button)
			if number == 6:
				sixth_string_exits = button.get_meta("navigation_action", "") == "home" or button == home_menu.get_node("Exit")
	var phrase_action := _on_home_phrase if page == "home" else Callable()
	navigation.configure(navigation_root, primary, _go_back, direct_actions, sixth_string_exits, phrase_action)


func _on_home_phrase() -> void:
	if background_video != "jazz_bar":
		_activate_theme_pack("jazz_bar")


func _sync_analysis_modes() -> void:
	if probe.state != "running": return
	var chords := _audio_lab_reads_chords()
	var tuning := current_page == "tuner"
	var extended_track := str(active_song.get("format", "")) in ["guitar_pro", "musicxml"]
	if str(active_song.get("format", "")) == "midi":
		extended_track = _midi_track_requires_extended_analysis()
	var extended := extended_track and (current_page == "game" or _lab_return_page == "game"
		or _settings_return_page == "game" or _lab_settings_return_page == "game")
	var display := is_instance_valid(_input_visuals) and _input_visuals.visible
	var bins := display and _input_visuals.wants_bins()
	if chords == _capture_chords and tuning == _capture_tuning and extended == _capture_extended_guitar \
		and display == probe.input_display and bins == probe.input_bins: return
	probe.input_display = display
	probe.input_bins = bins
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
		var beat := float(note["beat"])
		if onset_midis.has(beat) and int(onset_midis[beat]) != midi: return true
		onset_midis[beat] = midi
	return false


func _handle_navigation_pitch(lane: int, pitch: Dictionary) -> void:
	if navigation == null: return
	navigation.enabled = _note_navigation_ready()
	navigation.handle_pitch(lane, pitch, 0)


func _note_navigation_ready() -> bool:
	if current_page == "song_detail" and is_instance_valid(song_info_card) and song_info_card.memo.has_focus(): return false
	if is_instance_valid(_library_drag) and (_library_drag.is_dragging() or _library_actions.has_popup()): return false
	if _fullscreen_score_preview != null or not feel.capture_active or feel.calibrating: return false
	var page := _open_string_page()
	if page.is_empty() or not bool(_open_string_pages.get(page, true)): return false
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
	player_panel.song_title_for_id = _career_song_title
	player_panel.song_author_for_id = _career_song_author
	add_child(player_panel)
	player_panel.hide()
	player_panel.closed.connect(_close_player_career)
	player_panel.create_requested.connect(_create_player)
	player_panel.delete_requested.connect(_delete_player)
	player_panel.switch_requested.connect(_switch_player)
	player_panel.import_requested.connect(_import_player)
	player_panel.export_requested.connect(_export_player)
	player_panel.import_choice.connect(_resolve_profile_import)
	player_panel.save_conflict_choice.connect(_resolve_player_save_conflict)
	player_panel.avatar_requested.connect(_import_player_avatar)
	player_panel.avatar_cropped.connect(_save_player_avatar)
	player_panel.avatar_cleared.connect(func(id: String) -> void:
		if _can_manage_players():
			if not career.store.set_avatar(id, PackedByteArray()): _player_error(career.store.error)
			_refresh_player_ui())
	_refresh_player_ui()


func _career_song_title(song_id: String, saved_title: String) -> String:
	var current_id := str(CollectionCatalog.history_entry(song_id).get("id", song_id))
	var song: Dictionary = _library_localized_songs.get(current_id, {})
	return ScalePractice.legacy_caption(saved_title, _song_metadata_locale()) if song.is_empty() else _song_title(song)


func _career_song_author(song_id: String, saved_title: String, saved_author: String) -> String:
	var current_id := str(CollectionCatalog.history_entry(song_id).get("id", song_id))
	var song: Dictionary = _library_localized_songs.get(current_id, {})
	if song.is_empty():
		for cached: Dictionary in _library_cache.values():
			if cached.get("_record_song_id", "") == current_id:
				song = cached
				break
	if song.is_empty():
		# Before the first visit to the library only its light index is loaded.
		# A title shortlists files. Only a matching history ID can supply a credit.
		for path: String in _library_captions:
			var caption: Dictionary = _library_captions[path]
			var metadata: Dictionary = caption.get("metadata", {})
			if metadata.get("title", caption.title) != saved_title: continue
			if not saved_author.is_empty() and not metadata.has("translations"): continue
			var id := str(_library_rating_rows.get(path, {}).get("id", ""))
			if id.is_empty(): id = ChartLibrary.history_id(path)
			if id == current_id:
				song = caption
				break
	var info := ChartLibrary.song_info(song, {}, _song_metadata_locale())
	var author := str(info.get("author", "")).strip_edges()
	return saved_author if author.is_empty() else author


func _can_manage_players() -> bool:
	return career != null and current_page == "home" and _settings_return_page.is_empty() and interaction_state == InteractionState.MENU


func _refresh_player_ui(refresh_ratings := true) -> void:
	if refresh_ratings:
		_refresh_library_captions()
		if current_page == "song_detail": _refresh_practice_track_labels(song_track.get_popup().visible)
	if is_instance_valid(player_corner):
		player_corner.visible = current_page == "home" and interaction_state == InteractionState.MENU \
			and not _onboarding_device_page() and not (is_instance_valid(player_panel) and player_panel.visible)
		if player_corner.visible:
			var stats := {"songs": career.active_stats().songs} if career != null else {}
			var profile := career.store.profile_header(career.active_id) if career != null else {}
			player_corner.refresh(profile, stats, _ui_colors(), ui_style)
	if is_instance_valid(player_panel) and player_panel.visible and career != null:
		player_panel.refresh(career.store.list_profiles(), career.active_id, career.all_stats(), _can_manage_players())
		player_panel.apply_colors(_ui_colors(), ui_style, theme)


func _open_player_career() -> void:
	if not _can_manage_players(): return
	career.refresh_profiles()
	_player_return_focus = get_viewport().gui_get_focus_owner()
	navigation.force_release()
	pages["home"].hide()
	player_panel.show()
	player_panel.show_notices(career.store)
	_sync_onboarding_guide()
	if not career.pending_record.is_empty(): _finish_career_attempt("retry_save")
	_apply_ui_colors(player_panel)
	_refresh_player_ui()
	player_panel.get_node("%Close").grab_focus()
	_refresh_button_widths(player_panel)
	if not _show_player_save_conflict() and career.store.list_profiles().is_empty():
		player_panel.begin_create(_onboarding_profile_page())


func _close_player_career() -> void:
	player_panel.hide()
	if current_page == "home": pages["home"].show()
	_pending_profile_import = ""
	_pending_save_conflict_id = ""
	_refresh_player_ui()
	navigation.force_release()
	if _onboarding_profile_page():
		if career.store.has_profile(career.active_id): _show_page("songs")
		else: _skip_onboarding_profile()
		return
	_sync_onboarding_guide()
	_configure_navigation()
	if is_instance_valid(_player_return_focus) and _player_return_focus.is_visible_in_tree(): _player_return_focus.grab_focus()
	else: _focus_visible_button.call_deferred(home_start)


func _save_active_player() -> void:
	_interface_settings.set_value("player", "active_id", career.active_id)
	if _save_settings() != OK: _player_error("无法保存当前玩家选择。")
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
	if career.has_pending_save():
		_player_error(tr("上一轮成绩尚未保存，请先处理存档错误。"))
		return
	var id: String = career.store.create_profile(player_name)
	if id.is_empty(): _player_error(career.store.error)
	else:
		_switch_player(id)
		if _onboarding_profile_page() and career.active_id == id: _close_player_career()


func _delete_player(id: String) -> void:
	if not _can_manage_players(): return
	if career.has_pending_save():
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
	if career.has_pending_save():
		_player_error(tr("上一轮成绩尚未保存，请先处理存档错误。"))
		return
	var result: Dictionary = career.store.import_profile(path, action)
	if result.has("conflict_id"):
		_pending_profile_import = path
		player_panel.show_import_conflict(bool(result.get("merge_conflict", false)))
	elif bool(result.get("ok", false)):
		_pending_profile_import = ""
		_switch_player(str(result["id"]))
		player_panel.show_message("玩家存档已导入。")
	else:
		_player_error(str(result.get("error", career.store.error)))


func _resolve_profile_import(action: String) -> void:
	if not _pending_profile_import.is_empty() and action in ["replace", "copy", "merge"]: _import_player(_pending_profile_import, action)
	else: _pending_profile_import = ""


func _show_player_save_conflict() -> bool:
	if not is_instance_valid(player_panel) or not player_panel.visible: return false
	var ids := career.store.conflict_ids()
	if ids.is_empty(): return false
	_pending_profile_import = ""
	_pending_save_conflict_id = career.active_id if career.active_id in ids else ids[0]
	var times := career.store.conflict_save_times(_pending_save_conflict_id)
	player_panel.show_save_conflict(_local_save_time(times.disk), _local_save_time(times.pending))
	return true


func _local_save_time(utc: String) -> String:
	if utc.length() != 19 or utc[10] != "T": return ""
	var seconds := Time.get_unix_time_from_datetime_string(utc)
	if Time.get_datetime_string_from_unix_time(seconds) != utc: return ""
	var offset := int(Time.get_time_zone_from_system().get("bias", 0)) * 60
	return Time.get_datetime_string_from_unix_time(seconds + offset)


func _resolve_player_save_conflict(action: String) -> void:
	if action == "cancel":
		_pending_save_conflict_id = ""
		return
	if not _can_manage_players() or _pending_save_conflict_id.is_empty(): return
	var result: Dictionary = career.resolve_save_conflict(_pending_save_conflict_id, action)
	if not result.get("ok", false):
		_player_error(career.error)
		_show_player_save_conflict()
		return
	_pending_save_conflict_id = ""
	_save_active_player()
	_show_player_save_conflict()


func _export_player(id: String, path: String) -> void:
	if career == null: return
	if not career.store.export_profile(id, path): _player_error(career.store.error)
	else: player_panel.show_message("玩家存档已导出，可复制到其他电脑导入。")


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
	_apply_ui_colors(player_panel.get_node("%AvatarCrop"))
	_refresh_button_widths(player_panel)


func _save_player_avatar(id: String, png: PackedByteArray) -> void:
	if not _can_manage_players(): return
	if not career.store.set_avatar(id, png): _player_error(career.store.error)
	else: player_panel.show_message("玩家头像已更新。")
	_refresh_player_ui()


func _player_error(message: String) -> void:
	var text := Locale.issue(Locale.message("玩家存档：%s", tr(message)), "PLAYER_SAVE")
	if is_instance_valid(player_panel) and player_panel.visible: player_panel.show_save_error(message)
	elif is_instance_valid(notice):
		_set_text(notice, "%s", text)
		notice.show()
	else: push_warning(text)
	_show_player_save_conflict()


func _begin_career_attempt() -> void:
	# A guest still gets the in-game score and results, without a saved attempt.
	if career == null or probe.simulation or career.active_id.is_empty(): return
	if active_track.is_empty(): return
	var path := str(active_song.get("path", ""))
	var song_id := str(active_song.get("_record_song_id", ""))
	if song_id.is_empty():
		song_id = ChartLibrary.history_id(path, str(active_song.get("original_sha256", "")))
	if song_id.is_empty():
		song_id = "chart:" + JSON.stringify({"title": active_song.get("title", ""), "notes": active_track.get("notes", [])}).sha256_text()
	var context := {"kind": "song", "song_id": song_id, "title": _song_title(active_song, false),
		"track_id": ChartLibrary.record_track_id(active_song, active_track), "track_name": str(active_track.get("name", "")),
		"track_note_count": int(active_track.get("note_count", active_track.get("notes", []).size())),
		"bpm_start": _selected_bpm, "mode": "normal",
		"simulation": false, "timing_scale": feel.active_timing_scale, "score_version": Feel.Score.SCORE_VERSION}
	var author := str(ChartLibrary.song_info(active_song).get("author", "")).strip_edges()
	if not author.is_empty(): context["song_author"] = author
	var track_number := int(active_track.get("unnamed_track_number", 0))
	if track_number < 1: track_number = _track_index(active_song, str(active_track.get("id", ""))) + 1
	if track_number > 0: context["track_number"] = track_number
	if int(active_track.get("name_channel_number", 0)) > 0:
		context["track_channel"] = int(active_track.name_channel_number)
	var track_song_id := ChartLibrary.track_song_id(active_song, active_track, song_id)
	if track_song_id != song_id: context["track_song_id"] = track_song_id
	if not career.begin_attempt(context) and not career.error.is_empty(): _player_error(career.error)


func _career_conflict_blocks_play() -> bool:
	if career == null or probe.simulation or career.active_id.is_empty(): return false
	if not career.store.has_profile(career.active_id) and not career.store.has_conflict(career.active_id): return false
	career.refresh_profiles()
	if not career.store.has_conflict(career.active_id): return false
	_show_page("home")
	_open_player_career()
	_player_error("存档存在未处理的差异，两方数据均已保留，请在玩家页面选择。")
	return true


func _practice_snapshot(result: Dictionary) -> Dictionary:
	var snapshot := result.duplicate()
	snapshot["bpm_end"] = _selected_bpm
	snapshot["end_beat"] = result.get("position_beat", feel.current_beat())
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
	var player_id := str(career.attempt.get("player_id", ""))
	var attempt_id := str(career.attempt.get("id", ""))
	if not career.finish_attempt("complete" if complete else "unfinished", snapshot, reason):
		_player_error(career.error)
		return false
	if complete:
		_new_track_record = career.is_new_track_record(player_id, attempt_id, _unique_legacy_track_names(active_track, song_track.selected))
	if is_instance_valid(player_panel) and player_panel.visible: player_panel.show_message("")
	_refresh_player_ui()
	return true


func _cancel_input_recovery() -> void:
	_reconnect_uid = ""
	_input_rescan_due = 0
	_input_rescan_count = 0


func _poll_input_recovery(now: int) -> void:
	if _input_rescan_due == 0 or now < _input_rescan_due or not probe.can_retry_capture(): return
	if _reconnect_uid.is_empty(): return
	_input_rescan_count += 1
	_input_rescan_due = now + INPUT_RESCAN_MS if _input_rescan_count < INPUT_RESCAN_LIMIT else 0
	_background_scan = true
	probe.refresh_devices()


func _refresh_inputs() -> void:
	_background_scan = false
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
		"gate_db": recognition_gate.manual_db, "auto_gate": recognition_gate.automatic, "gate_margin_db": recognition_gate.margin_db}]
	pending_start = false
	_capture_chords = _audio_lab_reads_chords()
	_capture_tuning = current_page == "tuner"
	_capture_extended_guitar = false
	probe.input_display = _input_visuals.visible
	probe.input_bins = _input_visuals.visible and _input_visuals.wants_bins()
	_capture_rate_requested = _selected_rate()
	probe.start_capture(lanes, _capture_rate_requested, CAPTURE_BUFFERS[buffer_select.selected], ANALYSIS_WINDOWS[window_select.selected], -48, _capture_chords, _capture_tuning)


func _switching_performance_track() -> bool:
	if current_page != "game" or not is_instance_valid(song_track): return false
	var selected := _selected_song_track()
	return not selected.is_empty() and selected.get("id") != active_track.get("id")


func _restart_game() -> void:
	_restart_when_backing_ready = false
	if _pending_pause_track >= 0: return
	feel.end_backing_wait(false)
	if current_page == "game" and not _backing_can_begin_count_in(): return
	if not _finish_career_attempt("restart"): return
	if current_page == "game" and _career_conflict_blocks_play(): return
	if is_instance_valid(backing_player): backing_player.stop()
	_stop_diagnostic_recording("restart")
	_new_track_record = false
	var replay := _is_performance_page() and feel.phase == "complete"
	if _song_attempt_started: _record_this_song = replay and _record_replay_song
	_record_replay_song = false
	_song_attempt_started = false
	_input_interrupted = false
	_resume_needs_restart = false
	if feel.paused or replay: feel.stop_follow()
	var switching := _switching_performance_track()
	if switching:
		_activate_song_track(_selected_song_track())
		_sync_analysis_modes()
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
			feel.start_calibration(_selected_bpm, metronome.start_calibration_clicks, calibration_practice.is_wait_mode())
		else:
			# Commit the effective switch to the player even for a part that
			# was already selected in pause. Only a manual check can opt in.
			var id := str(active_track.get("id", ""))
			_song_mix.begin_take(id, switching)
			if not _song_mix.performing_id.is_empty(): _sync_mix_states([id])
			var started := feel.start_song(_scaled_track(active_track), _transport_options(), _active_note_plan, _backing_can_play())
			_active_note_plan = {}
			if not started:
				_finish_take_mix()
				_problem("曲谱无法开始，请返回选曲检查旋律轨。")
				pending_game = false
				return
		_refresh_game_score_track()
		_song_attempt_started = feel.follow_active and feel.phase != "complete"
		if current_page == "game" and _song_attempt_started:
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
	var recovering := _background_scan
	_background_scan = false
	if recovering:
		# A scan can finish after a manual restart. Never replace a live selection.
		if not probe.can_retry_capture() or _reconnect_uid.is_empty(): return
		if not devices.any(func(device: Dictionary) -> bool:
			return device.get("uid") == _reconnect_uid and int(device.get("channels", 0)) > _reconnect_channel):
			return
	for index in range(1):
		var option: OptionButton = input_settings[index]["device"]
		var channel: OptionButton = input_settings[index]["channel"]
		var previous_channel := channel.selected
		var previous := ""
		if option.selected >= 0: previous = str(option.get_item_metadata(option.selected).get("uid", ""))
		option.clear()
		# A remembered menu input is local to this computer. An explicit selection
		# or a reconnect in progress always takes priority.
		var guided := _guided_menu_input()
		var choice := InputDeviceConfig.preferred_index(devices, guided.get("uid", _manual_input_uid), previous)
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
		elif not guided.is_empty():
			var resume_channel: int = guided.channel
			if note_control_enabled and previous == guided.uid and previous_channel >= 0:
				resume_channel = previous_channel
			note_control_enabled = choice >= 0 and devices[choice].get("uid") == guided.uid \
				and InputDeviceConfig.is_instrument_candidate(devices[choice]) and resume_channel < channel.item_count
			if note_control_enabled: channel.select(resume_channel)
		elif choice >= 0 and str(option.get_item_metadata(choice).get("uid", "")) == previous:
			channel.select(clampi(previous_channel, 0, channel.item_count - 1))
		_fit_button_width(option)
	_restore_input_calibration()
	_update_game()
	if not _reconnect_uid.is_empty() and input_settings[0]["device"].selected < 0:
		_problem("原吉他输入设备尚未找到。请重新连接后刷新；若设备标识已改变，请手动选择。")
		return
	var guide_needs_input := _onboarding_device_page() and not _onboarding_capture_stopped
	if recovering or pending_start or note_control_enabled or guide_needs_input: _begin_capture()


func _guided_menu_input() -> Dictionary:
	if not _manual_input_uid.is_empty() or not _reconnect_uid.is_empty(): return {}
	var saved: Variant = _interface_settings.get_value("audio", "guided_menu_input", {})
	if saved is Dictionary and saved.get("uid") is String and not saved.uid.is_empty() \
			and saved.get("channel") is int and saved.channel >= 0:
		return saved
	return {}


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
	var key := _input_format_key("buffer")
	if not key.is_empty():
		var saved: Variant = _interface_settings.get_value("audio", key, CAPTURE_BUFFERS[_default_input_format.x])
		var selection := CAPTURE_BUFFERS.find(saved)
		buffer_select.select(selection if selection >= 0 else _default_input_format.x)
	var saved_window: Variant = _interface_settings.get_value("audio", _input_format_key("window"), _default_input_format.y)
	window_select.select(saved_window if saved_window is int and saved_window >= 0 and saved_window < window_select.item_count else _default_input_format.y)
	_update_sample_rates()
	_update_game()


func _input_format_key(field: String) -> String:
	var device: OptionButton = input_settings[0]["device"]
	if device.selected < 0: return ""
	var uid := str(device.get_item_metadata(device.selected).get("uid", ""))
	return "input_%s_%s" % [field, uid.sha256_text()] if not uid.is_empty() else ""


func _remember_input_format(field: String, value: int) -> void:
	var key := _input_format_key(field)
	if key.is_empty(): return
	_interface_settings.set_value("audio", key, value)
	_save_audio_preferences()


func _update_sample_rates(use_preference := true) -> void:
	var option: OptionButton = input_settings[0]["device"]
	var metadata: Dictionary = option.get_item_metadata(option.selected) if option.selected >= 0 else {}
	var rates := InputDeviceConfig.sample_rates(metadata)
	rate_select.clear()
	rate_select.set_meta("i18n_items", {})
	for rate in rates:
		rate_select.add_item(str(float(rate) / 1000.0) + " kHz")
		rate_select.set_item_metadata(rate_select.item_count - 1, rate)
	var current := int(round(float(metadata.get("rate", 0))))
	var adjustable := InputDeviceConfig.rate_adjustable(metadata)
	var saved: Variant = _interface_settings.get_value("audio", _input_format_key("rate"), current)
	if use_preference and adjustable and rates.has(saved): current = saved
	if rates.has(current): rate_select.select(rates.find(current))
	var locked := probe.state in ["running", "starting", "stopping"] and not note_control_enabled
	rate_select.disabled = locked or not adjustable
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
	_update_sample_rates(false)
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
	return recognition_gate.settings()


func _refresh_recognition_gate() -> void:
	var fixed: SpinBox = settings_view.get_node("%RecognitionFixed")
	fixed.editable = not recognition_gate.automatic and not recognition_gate.calibrating
	if not is_equal_approx(fixed.value, recognition_gate.manual_db):
		fixed.set_value_no_signal(recognition_gate.manual_db)


func _configure_noise_learning(recalibrate: bool) -> void:
	recognition_gate.save(_interface_settings)
	_save_audio_preferences()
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
	if retryable and not _reconnect_uid.is_empty() and _input_rescan_count < INPUT_RESCAN_LIMIT:
		var delay := FIRST_INPUT_RESCAN_MS if _input_rescan_count == 0 else INPUT_RESCAN_MS
		_input_rescan_due = Time.get_ticks_msec() + delay
	elif state in ["idle", "stopping"] or (state == "error" and not retryable):
		_input_rescan_due = 0
		_input_rescan_count = 0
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
	recognition_gate.set_capture_active(state == "running" and not probe.simulation)
	if current_page in ["settings", "calibration"]: _update_game()
	if state != "running":
		_input_visuals.clear()
		_missing_display_frames = 0
		_gate_dirty = false
		_input_clip_until_usec = 0
	if state == "running":
		if notice.get_meta("probe_status", false):
			_set_text(notice, "")
			notice.hide()
		_cancel_input_recovery()
		_sync_analysis_modes()
	_update_input_access(state in ["running", "starting", "stopping"])
	_set_text(settings_capture, "停止采集" if state == "running" else ("重新连接" if probe.can_retry_capture() else "启动采集"))
	settings_capture.disabled = state not in ["idle", "running"] and not probe.can_retry_capture()
	if current_page != "home" and not (state == "starting" and _input_rescan_count > 0):
		if state in ["starting", "error"]:
			_show_probe_status(detail)
		else:
			_set_text(notice, "")
		notice.visible = not notice.text.is_empty() and (current_page not in ["game", "calibration"] or state == "error")
	if state == "idle" and _refresh_devices_pending:
		_refresh_devices_pending = false
		probe.refresh_devices.call_deferred()
		return
	var guide_needs_input := _onboarding_visible() and not _onboarding_device_page() and not _onboarding_capture_stopped
	if state == "idle" and (pending_start or _restart_capture or guide_needs_input):
		_begin_capture.call_deferred()


func _update_input_access(capture_busy: bool) -> void:
	var locked := capture_busy and not note_control_enabled
	for config in input_settings:
		config["device"].disabled = locked
		config["channel"].disabled = locked or config["channel"].item_count < 2
	for option in [buffer_select, window_select]: option.disabled = locked
	var input: OptionButton = input_settings[0]["device"]
	var metadata: Dictionary = input.get_item_metadata(input.selected) if input.selected >= 0 else {}
	rate_select.disabled = locked or not InputDeviceConfig.rate_adjustable(metadata)


func _problem(message: String) -> void:
	_set_text(notice, message)
	notice.show()
	pending_start = false
	pending_game = false


func _probe_problem(message: String) -> void:
	_problem(message)
	if probe.state == "error": notice.set_meta("probe_status", true)


func _show_probe_status(detail: String) -> void:
	_set_text(notice, "%s", detail)
	notice.set_meta("probe_status", true)


func _input_reason(lane: Dictionary) -> String:
	var gate: Dictionary = lane.get("noise_gate", {})
	if bool(gate.get("calibrating", false)): return tr("正在校准底噪")
	if not bool(gate.get("gate_open", false)): return tr("低于开启线")
	if float(lane.get("frequency", 0)) > 0: return tr("正在识别") if float(lane.get("rms_db", -120)) >= float(gate.get("effective_db", -48)) else tr("尾音识别中")
	return tr("新音低于开启线") if lane.get("pitch_rejection", "") == "below_open_new_note" else tr("周期性不足")


func _refresh_input_labels(frame: Dictionary, new_frame := true) -> void:
	var lanes: Array = frame.get("lanes", [])
	var reading_chords := _audio_lab_reads_chords()
	for index in range(mini(1, lanes.size())):
		var lane: Dictionary = lanes[index]
		if current_page == "settings":
			var config := input_settings[index]
			var db := float(lane.get("rms_db", -120))
			config["meter"].value = db
			_set_text(config["level"], "当前 %.1f dBFS · %s\n实际缓冲 %d 采样点 / %.2f ms", [db, _input_reason(lane), int(lane.get("buffer_frames", 0)), float(lane.get("buffer_ms", 0))])
		if new_frame and reading_chords and interaction_state == InteractionState.TESTING:
			var now := float(frame.get("host_seconds", Time.get_ticks_msec() / 1000.0))
			_lab_reading.update(lane, now)
	if reading_chords: _paint_lab_reading()


func _audio_lab_reads_chords() -> bool:
	return current_page == "latency" and _audio_lab_tab() == AudioLabTab.CHORDS


func _clear_lab_reading() -> void:
	_lab_reading = LabInputReading.new()
	_paint_lab_reading()


func _paint_lab_reading() -> void:
	if pitch_cards.is_empty(): return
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
	_set_text(card["note"], "%s", _detected_pitch_name(single))
	if single.is_empty(): _set_text(card["frequency"], "— Hz")
	else: _set_text(card["frequency"], "%.2f Hz · %+.0f 音分", [float(single.frequency), float(single.get("cents", 0))])
	card["frequency"].tooltip_text = card["frequency"].text
	card["recognition"].tooltip_text = card["recognition"].text
	var harmony := _lab_reading.harmony.value
	var voices: Array = harmony.get("voices", [])
	var notes := " · ".join(voices.map(_detected_pitch_name))
	_set_text(card["poly"], "识别到的音 %s", notes if not notes.is_empty() else "—")
	_set_text(card["poly"], "%s", notes, "tooltip_text")
	var chord: Dictionary = harmony.get("chord", {})
	var ambiguous := bool(chord.get("ambiguous", false))
	_set_text(card["chord"], "和弦 %s", ChordFingerings.recognized_name(chord, music_display.spelling))
	var chord_window := float(chord.get("window_ms", 0))
	if chord_window > 0:
		var explanation := tr("候选不唯一 · 分析窗 %.0f ms" if ambiguous else "实验性识别 · 分析窗 %.0f ms") % chord_window
		card["chord"].tooltip_text = card["chord"].text + "\n" + explanation
	else:
		_set_text(card["chord"], "和弦使用较长的分析窗；这是窗口时长，不是实测识别延迟。频谱匹配分数也不是准确率。", null, "tooltip_text")


func _detected_pitch_name(pitch: Dictionary) -> String:
	var midi := int(pitch.get("midi", -1))
	return music_display.pitch(midi) if midi >= 0 else music_display.spelling(str(pitch.get("note", "—")))


func _observe_performance_input(lane: Dictionary) -> void:
	# Verify delivery, not just the requested mode. Silent frames also carry
	# both keys. Retry once per gap without restarting capture on old helpers.
	if lane.has("input_spectrum") and lane.has("input_chord"):
		_missing_display_frames = 0
	elif probe.state == "running" and probe.input_display:
		_missing_display_frames += 1
		if _missing_display_frames == 3:
			probe.set_analysis_modes(_capture_chords, _capture_tuning, _capture_extended_guitar)
	_input_visuals.observe(lane)


func _on_frame(frame: Dictionary) -> void:
	var lanes: Array = frame.get("lanes", [])
	if not lanes.is_empty():
		navigation.input_device = str(lanes[0].get("device", ""))
		_check_onboarding_input(lanes[0])
		_sync_actual_input_rate(lanes[0])
		noise_learning.update_monitor(lanes[0], Time.get_ticks_usec() / 1e6)
		var prior_fixed := recognition_gate.manual_db
		recognition_gate.update_lane(lanes[0])
		if prior_fixed != recognition_gate.manual_db:
			recognition_gate.save(_interface_settings)
			_save_audio_preferences()
	var learning := not lanes.is_empty() and bool(lanes[0].get("noise_gate", {}).get("calibrating", false))
	if _input_visuals.visible and not lanes.is_empty(): _observe_performance_input(lanes[0])
	_refresh_input_labels(frame)
	var learning_changed := learning != feel.calibrating
	feel.set_calibrating(learning)
	var recording_error_visible := _is_performance_page() and Time.get_ticks_usec() < _recording_error_until_usec
	if learning:
		if not recording_error_visible:
			_set_text(notice, "请安静 2 秒，正在识别底噪…")
			notice.visible = current_page not in ["game", "calibration"]
	else:
		var input_clipping := _input_clip_until_usec > Time.get_ticks_usec() \
			and current_page in ["settings", "latency", "tuner", "game", "calibration"]
		if recording_error_visible:
			notice.show()
		elif input_clipping:
			_set_text(notice, "吉他输入过大，容易破音。请调低吉他音量或声卡输入增益。")
			notice.show()
		elif feel.awaiting_start_backing and feel.paused and current_page == "game" and interaction_state == InteractionState.TESTING:
			_set_text(notice, "导入音频…")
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


func _update_song_transport_controls() -> void:
	song_transport_controls.visible = _is_performance_page() and interaction_state == InteractionState.TESTING and feel.phase != "complete"
	if not song_transport_controls.visible: return
	var wait_mode := feel.wait_mode
	if not feel.follow_active:
		if current_page == "calibration":
			wait_mode = is_instance_valid(calibration_practice) and calibration_practice.is_wait_mode()
		else:
			wait_mode = bool(_practice_options.get("wait_mode", false))
	previous_note.visible = wait_mode
	skip_note.visible = wait_mode
	if not wait_mode: return
	_set_note_navigation_enabled(previous_note, feel.can_rewind_wait_target())
	_set_note_navigation_enabled(skip_note, feel.waiting_for_input)


func _set_note_navigation_enabled(button: Button, enabled: bool) -> void:
	var disabled := not enabled
	if button.disabled == disabled: return
	button.disabled = disabled
	button.focus_mode = Control.FOCUS_ALL if enabled else Control.FOCUS_NONE
	button.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND if enabled else Control.CURSOR_ARROW


func _on_previous_note_pressed() -> void:
	if not previous_note.is_visible_in_tree(): return
	var from_beat: float = feel.current_beat()
	if not feel.rewind_wait_target(): return
	_write_game_event("practice_rewind", {"from_beat": from_beat, "to_beat": feel.current_beat(),
		"loop_round": feel.loop_round})
	_write_recording_targets()


func _update_game() -> void:
	if not is_instance_valid(game_hud): return
	var calibration := current_page == "calibration"
	game_hud.show()
	game_progress.show()
	_update_game_progress()
	game_highway.single_string = false
	_set_text(game_score_value, "%d 分", feel.score)
	_set_text(game_combo_value, "%d 连击", feel.combo)
	if calibration or current_page == "settings": _update_calibration_controls()
	if calibration:
		_update_calibration_tooltips()
	elif not game_score_value.tooltip_text.is_empty():
		for label in [game_score_value, game_combo_value, game_progress]:
			label.tooltip_text = ""
		_set_text(game_progress, "曲目进度", null, "tooltip_text")
	_sync_session_overlay()


func _update_calibration_tooltips() -> void:
	# Measurement details must never change the size or position of the score.
	if feel.wait_mode:
		for label in [game_score_value, game_combo_value, game_progress]:
			label.tooltip_text = tr("calibration.wait_mode_hint")
		return
	var mapped := feel.mapped_hit_count if feel.follow_active else 0
	var measured := feel.follow_active and feel.has_timing_result and feel.last_grade not in ["WRONG", "MISS"] \
		and bool(feel.last_measurement.get("timing_mapped", false))
	game_score_value.tooltip_text = Locale.message("本音偏差 %+.1f ms", feel.last_mapped_timing_ms) if measured else tr("本音偏差 — ms")
	game_combo_value.tooltip_text = Locale.message("延迟补偿 %+.1f ms", feel.mapped_timing_mean_ms) if mapped > 0 else tr("延迟补偿 — ms")
	var recognition := float(feel.last_measurement.get("input_ms", -1))
	var latency := Locale.message("识别 %.1f ms", recognition) if recognition >= 0 else tr("识别 — ms")
	game_progress.tooltip_text = Locale.message("%s · 有效 %d / 24 · 漏弹 %d", [latency, mapped, feel.missed]) if feel.follow_active else tr("正在准备输入…")


func _current_profile_key() -> String:
	if input_settings.is_empty() or not is_instance_valid(window_select): return ""
	var config := input_settings[0]
	var device: OptionButton = config["device"]
	if device.selected < 0: return ""
	var metadata: Dictionary = device.get_item_metadata(device.selected)
	var uid := str(metadata.get("uid", ""))
	if uid.is_empty(): return ""
	return InputCalibration.profile_key(uid, config["channel"].selected, _selected_rate(),
		CAPTURE_BUFFERS[buffer_select.selected], ANALYSIS_WINDOWS[window_select.selected])


func _has_calibration_result(key: String) -> bool:
	return current_page == "calibration" and not feel.wait_mode and feel.phase == "complete" \
		and int(feel.summary.get("mapped_count", 0)) > 0 and key == _calibration_result_key


func _restore_input_calibration() -> void:
	feel.timing_offset_ms = float(_calibration_profiles.saved(_current_profile_key()).get("offset_ms", 0.0))


func _update_calibration_controls() -> void:
	if not is_instance_valid(settings_calibration_status): return
	var key := _current_profile_key()
	var saved := _calibration_profiles.saved(key)
	var applied := not saved.is_empty()
	var offset := float(saved.get("offset_ms", 0))
	if applied: _set_text(settings_calibration_status, "当前延迟补偿：%+.1f ms", offset)
	else: _set_text(settings_calibration_status, "当前延迟补偿：未设置")
	if is_instance_valid(settings_manual_offset) and not settings_manual_offset.get_line_edit().has_focus():
		settings_manual_offset.set_value_no_signal(offset)
		_refresh_manual_offset_display()
	settings_clear_calibration.disabled = not applied
	var valid := _has_calibration_result(key)
	var result_applied := valid and _applied_result_start == feel.chart_start_usec and applied
	apply_calibration_button.disabled = not valid or result_applied
	_set_text(apply_calibration_button, "已应用延迟补偿" if result_applied else "应用延迟补偿")


func _refresh_manual_offset_display() -> void:
	var edit := settings_manual_offset.get_line_edit()
	if not edit.is_editing(): edit.text = Locale.decimal(settings_manual_offset.value) + " ms"


func _apply_calibration() -> void:
	var key := _current_profile_key()
	if key.is_empty() or not _has_calibration_result(key): return
	if _applied_result_start == feel.chart_start_usec and not _calibration_profiles.saved(key).is_empty(): return
	if not _calibration_profiles.set_measured(key, feel.summary): return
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
	if not _calibration_profiles.set_manual(key, settings_manual_offset.value): return
	_applied_result_start = -1
	var saved := _calibration_profiles.save(calibration_store_path)
	_restore_input_calibration()
	_update_calibration_controls()
	_sync_session_overlay()
	if saved != OK: _problem("延迟补偿已应用，但保存失败；重启后需重新填写。")


func _clear_calibration() -> void:
	var key := _current_profile_key()
	if not _calibration_profiles.clear_profile(key): return
	_applied_result_start = -1
	var saved := _calibration_profiles.save(calibration_store_path)
	_restore_input_calibration()
	_update_game()
	if saved != OK: _problem("本次运行已清除校准，但保存失败。")
