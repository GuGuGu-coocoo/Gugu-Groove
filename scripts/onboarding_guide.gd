extends Control

signal previous_requested
signal next_requested
signal skipped
signal profile_skipped
signal input_settings_requested
signal library_requested

const COMPACT_WIDTH := 430.0
const WELCOME_WIDTH := 550.0
const TECHNIQUE_WIDTH := 700.0
const LARGE_WIDTH := 810.0

var _modal_active := false

@onready var progress: Label = %Progress
@onready var heading_label: Label = %Heading
@onready var body_label: Label = %Body
@onready var shortcut_hint: Label = %ShortcutHint
@onready var status_label: Label = %Status
@onready var technique_lesson: Control = %TechniqueLesson
@onready var previous_button: Button = %Previous
@onready var next_button: Button = %Next
@onready var skip_button: Button = %Skip
@onready var skip_profile_button: Button = %SkipProfile
@onready var input_settings_button: Button = %InputSettings
@onready var browse_library_button: Button = %BrowseLibrary
@onready var scrim: ColorRect = %Scrim
@onready var card: PanelContainer = $Placement/Card
@onready var placement: MarginContainer = $Placement
@onready var navigation: HFlowContainer = $Placement/Card/Content/Navigation


func _ready() -> void:
	previous_button.pressed.connect(previous_requested.emit)
	next_button.pressed.connect(next_requested.emit)
	skip_button.pressed.connect(skipped.emit)
	skip_profile_button.pressed.connect(profile_skipped.emit)
	input_settings_button.pressed.connect(input_settings_requested.emit)
	browse_library_button.pressed.connect(library_requested.emit)
	visibility_changed.connect(_on_visibility_changed)


func present(step: int, total: int, heading: String, body: String, can_go_back: bool,
		vertical_alignment: int, modal: bool, status: String, wide: bool,
		shortcut_note: String, show_input_settings: bool, library_intro: bool, show_techniques := false) -> void:
	var entering_modal := modal and not _modal_active
	_modal_active = modal
	scrim.visible = modal
	card.size_flags_horizontal = Control.SIZE_SHRINK_CENTER if modal else Control.SIZE_SHRINK_END
	card.size_flags_vertical = Control.SIZE_SHRINK_CENTER if modal else vertical_alignment
	placement.add_theme_constant_override("margin_top", 20 if modal else 88)
	progress.text = tr("新手引导 · %d/%d") % [step, total]
	heading_label.text = heading
	body_label.text = body
	shortcut_hint.text = shortcut_note
	shortcut_hint.visible = not shortcut_note.is_empty()
	status_label.text = status
	status_label.visible = not status.is_empty()
	technique_lesson.visible = show_techniques
	if show_techniques: technique_lesson.refresh_description()
	input_settings_button.text = tr("音频设备设置")
	input_settings_button.visible = show_input_settings
	browse_library_button.text = tr("自行选歌")
	browse_library_button.visible = library_intro
	previous_button.disabled = not can_go_back
	skip_button.text = tr("跳过引导")
	skip_profile_button.text = tr("onboarding.skip_profile")
	card.custom_minimum_size.x = _card_width(modal, wide, show_techniques)
	if entering_modal: _focus_modal_next.call_deferred()


func _card_width(modal: bool, wide: bool, show_techniques: bool) -> float:
	var width := WELCOME_WIDTH if modal or wide else COMPACT_WIDTH
	if show_techniques: width = TECHNIQUE_WIDTH
	if (wide or show_techniques) and body_label.get_theme_font_size("font_size") >= 25:
		width = LARGE_WIDTH
	# Keep related actions together when there is room. Long translations can still wrap.
	var gap := navigation.get_theme_constant("h_separation")
	var row_width := card.get_theme_stylebox("panel").get_minimum_size().x - gap
	for button: Button in navigation.get_children():
		if button.visible: row_width += button.get_combined_minimum_size().x + gap
	var available := size.x - placement.get_theme_constant("margin_left") - placement.get_theme_constant("margin_right")
	if available <= 0: return width
	var row_limit := available if modal else maxf(WELCOME_WIDTH, size.x * 0.5)
	return minf(available, maxf(width, minf(ceilf(row_width), row_limit)))


func _input(event: InputEvent) -> void:
	if not technique_lesson.is_visible_in_tree(): return
	var backwards := event.is_action_pressed("ui_focus_prev")
	if not backwards and not event.is_action_pressed("ui_focus_next"): return
	var ordered: Array[Control] = [skip_button]
	ordered.append_array(technique_lesson.selectors())
	ordered.append_array([previous_button, next_button])
	var current := ordered.find(get_viewport().gui_get_focus_owner())
	var destination := posmod(current + (-1 if backwards else 1), ordered.size())
	if current < 0 and backwards: destination = ordered.size() - 1
	ordered[destination].grab_focus()
	get_viewport().set_input_as_handled()


func _focus_modal_next() -> void:
	if _modal_active and is_visible_in_tree(): next_button.grab_focus()


func _on_visibility_changed() -> void:
	if not is_visible_in_tree(): _modal_active = false
