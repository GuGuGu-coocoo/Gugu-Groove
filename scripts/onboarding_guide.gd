extends Control

signal previous_requested
signal next_requested
signal skipped
signal input_settings_requested
signal library_requested

const COMPACT_WIDTH := 430.0
const WELCOME_WIDTH := 550.0

var _modal_active := false

@onready var progress: Label = %Progress
@onready var heading_label: Label = %Heading
@onready var body_label: Label = %Body
@onready var shortcut_hint: Label = %ShortcutHint
@onready var status_label: Label = %Status
@onready var previous_button: Button = %Previous
@onready var next_button: Button = %Next
@onready var skip_button: Button = %Skip
@onready var input_settings_button: Button = %InputSettings
@onready var browse_library_button: Button = %BrowseLibrary
@onready var scrim: ColorRect = %Scrim
@onready var card: PanelContainer = $Placement/Card
@onready var placement: MarginContainer = $Placement


func _ready() -> void:
	previous_button.pressed.connect(previous_requested.emit)
	next_button.pressed.connect(next_requested.emit)
	skip_button.pressed.connect(skipped.emit)
	input_settings_button.pressed.connect(input_settings_requested.emit)
	browse_library_button.pressed.connect(library_requested.emit)
	visibility_changed.connect(_on_visibility_changed)


func present(step: int, heading: String, body: String, can_go_back: bool,
		vertical_alignment := Control.SIZE_SHRINK_CENTER, welcome := false,
		status: String = "", wide := false, shortcut_note: String = "", library_intro := false) -> void:
	var modal := welcome or library_intro
	var entering_modal := modal and not _modal_active
	_modal_active = modal
	scrim.visible = modal
	card.custom_minimum_size.x = WELCOME_WIDTH if modal or wide else COMPACT_WIDTH
	card.size_flags_horizontal = Control.SIZE_SHRINK_CENTER if modal else Control.SIZE_SHRINK_END
	card.size_flags_vertical = Control.SIZE_SHRINK_CENTER if modal else vertical_alignment
	placement.add_theme_constant_override("margin_top", 20 if modal else 88)
	progress.text = tr("新手引导 · %d/6") % step
	heading_label.text = heading
	body_label.text = body
	shortcut_hint.text = shortcut_note
	shortcut_hint.visible = not shortcut_note.is_empty()
	status_label.text = status
	status_label.visible = not status.is_empty()
	input_settings_button.text = tr("音频设备设置")
	input_settings_button.visible = welcome
	browse_library_button.text = tr("自行选歌")
	browse_library_button.visible = library_intro
	previous_button.disabled = not can_go_back
	skip_button.text = tr("跳过引导")
	if entering_modal: _focus_modal_next.call_deferred()


func _focus_modal_next() -> void:
	if _modal_active and is_visible_in_tree(): next_button.grab_focus()


func _on_visibility_changed() -> void:
	if not is_visible_in_tree(): _modal_active = false
