extends Control
## The left controls fit in the card. Only the track list owns a scroll area.

const EDGE := 16.0
const COMPACT_HEIGHT := 730.0

@onready var surface: PanelContainer = $Center/Surface
@onready var columns: HBoxContainer = %Columns
@onready var info: VBoxContainer = %Info
@onready var tracks: VBoxContainer = %Tracks
@onready var actions: VBoxContainer = %Actions
@onready var new_record: Label = %NewRecord
var _footer_clearance := 0.0
var _reserve_song_slots := false
var _compact := false
var _fit_pending := false


func _ready() -> void:
	for control: Control in [surface, columns, info, tracks, actions, %RatingCaption, %Percentage, %Result, %Breakdown]:
		control.minimum_size_changed.connect(_queue_fit)
	tracks.visibility_changed.connect(_queue_fit)
	resized.connect(_queue_fit)
	visibility_changed.connect(_queue_fit)
	new_record.theme_changed.connect(_sync_record_stamp_border)
	for button: Button in actions.get_children():
		button.set_meta("font_role", &"compact_button")
		button.set_meta("layout_owned_height", true)
	# The pause form uses its own tighter rows for the two practice checkboxes.
	for check_box: CheckBox in [%PracticeControls.get_node("%Loop"), %PracticeControls.get_node("%CountIn")]:
		check_box.set_meta("layout_owned_height", true)
	_queue_fit()


func _queue_fit() -> void:
	if _fit_pending or not is_visible_in_tree(): return
	_fit_pending = true
	_fit_card.call_deferred()


func _fit_card() -> void:
	_fit_pending = false
	if not is_visible_in_tree(): return
	var bottom_margin := maxf(EDGE, _footer_clearance)
	var available := Vector2(maxf(1.0, size.x - EDGE * 2.0), maxf(1.0, size.y - EDGE - bottom_margin))
	_set_compact(available.y < COMPACT_HEIGHT)
	var bpm: SpinBox = %Bpm
	var field := bpm.get_line_edit()
	var digits := field.get_theme_font("font").get_string_size("999", HORIZONTAL_ALIGNMENT_LEFT, -1,
		field.get_theme_font_size("font_size")).x
	var min_number_width := ceilf(digits + field.get_theme_stylebox("normal").get_minimum_size().x + 4.0)
	bpm.custom_minimum_size.x = maxf(88.0 if _compact else 110.0, min_number_width)
	%PracticeControls.set_inline_choice_alignment_width(actions.get_combined_minimum_size().x)

	# Both halves need enough width for the wider of the two forms.
	var column_width := maxf(info.get_combined_minimum_size().x, tracks.get_combined_minimum_size().x)
	columns.custom_minimum_size.x = 2.0 * column_width + columns.get_theme_constant("separation") if tracks.visible else 0.0
	var metrics_height := 0.0
	if _reserve_song_slots:
		for label: Label in [%RatingCaption, %Percentage, %Result, %Breakdown]:
			metrics_height += label.get_combined_minimum_size().y
		metrics_height += 2.0 * %Metrics.get_theme_constant("separation")
	%Metrics.custom_minimum_size.y = metrics_height

	var natural := surface.get_combined_minimum_size().max(Vector2.ONE)
	var fit := minf(1.0, minf(available.x / natural.x, available.y / natural.y))
	var fitted := natural * fit
	surface.size = natural
	surface.scale = Vector2.ONE * fit
	surface.position = Vector2((size.x - fitted.x) * 0.5,
		clampf((size.y - fitted.y) * 0.5, EDGE, maxf(EDGE, size.y - fitted.y - bottom_margin)))


func _set_compact(value: bool) -> void:
	if _compact == value: return
	_compact = value
	info.add_theme_constant_override("separation", 4 if value else 6)
	actions.add_theme_constant_override("separation", 6 if value else 10)
	for button: Button in actions.get_children():
		button.custom_minimum_size.y = 44 if value else 60
	%BpmRow.add_theme_constant_override("separation", 8 if value else 14)
	%MonitorVolume.get_node("Level").custom_minimum_size.x = 96 if value else 136
	%PracticeControls.add_theme_constant_override("separation", 4 if value else 8)
	%Percentage.add_theme_font_size_override("font_size", 48 if value else 56)
	%Breakdown.reserved_lines = 1 if value else 2


func reserve_song_slots(value: bool) -> void:
	if _reserve_song_slots == value: return
	_reserve_song_slots = value
	_queue_fit()


func set_new_record(value: bool) -> void:
	new_record.visible = value


func _sync_record_stamp_border() -> void:
	var stamp: StyleBoxFlat = new_record.get_theme_stylebox("normal")
	var accent := new_record.get_theme_color("font_color")
	if stamp.border_color != accent: stamp.border_color = accent


func set_footer_clearance(clearance: float) -> void:
	if is_equal_approx(clearance, _footer_clearance): return
	_footer_clearance = clearance
	_queue_fit()
