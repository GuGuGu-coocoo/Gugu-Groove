extends HSlider
## The thumb edits gain. During audition, the same rail shows signal peaks.
const Volume = preload("res://scripts/audio_volume.gd")
const Locale = preload("res://scripts/ui_locale.gd")

signal reset_requested

var ceiling := Volume.BOOST_GAIN
var peak := 0.0
var _metering := false
var _allow_reset := true
var _gain := 1.0
var _prepared := false
var _fine_drag := false
var _start_position := Vector2.ZERO
var _start_value := 0.0
var _display: Label
var _entry: LineEdit
var _entry_start := ""


func _init() -> void:
	step = 0.01
	custom_minimum_size.y = 26.0
	gui_input.connect(_on_pointer)
	visibility_changed.connect(_clear_transient_state)


func bind_display(label: Label) -> void:
	_display = label
	_display.set_meta("layout_owned_width", true)
	_display.mouse_filter = Control.MOUSE_FILTER_STOP
	_display.clip_text = true
	_display.gui_input.connect(_open_entry)
	_display.mouse_entered.connect(_hover.bind(true))
	_display.mouse_exited.connect(_hover.bind(false))
	_display.theme_changed.connect(_reserve_width)
	_reserve_width()
	_refresh_controls()


func _reserve_width() -> void:
	var font := _display.get_theme_font("font")
	var height := _display.get_theme_font_size("font_size")
	var width := font.get_string_size("−100.0 dB", HORIZONTAL_ALIGNMENT_LEFT, -1, height).x
	_display.custom_minimum_size.x = ceilf(width) + 3.0


static func db_text(gain: float) -> String:
	if gain <= 0.0: return "−∞ dB"
	var db := snappedf(linear_to_db(gain), 0.1)
	var sign_text := "−" if db < 0.0 else ("+" if db > 0.0 else "")
	return sign_text + Locale.render("%.1f", absf(db)) + " dB"


func set_gain(gain: float, prepared: bool) -> void:
	_gain = gain
	_prepared = prepared
	ceiling = maxf(ceiling, gain)
	set_value_no_signal(Volume.fader_for_gain(gain, ceiling))
	_display.text = db_text(gain) if prepared else "—"


func configure_controls(can_edit: bool, can_reset: bool) -> void:
	if editable == can_edit and _allow_reset == can_reset: return
	editable = can_edit
	_allow_reset = can_reset
	_refresh_controls()


func _refresh_controls() -> void:
	mouse_default_cursor_shape = CURSOR_HSIZE if editable else CURSOR_ARROW
	_display.mouse_default_cursor_shape = CURSOR_IBEAM if editable else CURSOR_ARROW
	if not editable: _clear_transient_state()
	refresh_translation()
	queue_redraw()


func refresh_translation() -> void:
	tooltip_text = tr("拖动调节音量，按住 Shift 微调，双击恢复 0 dB") if _allow_reset and editable else tr("音轨音量")
	_display.tooltip_text = tr("点击输入增益（dB）") if editable else ""
	_display.text = db_text(_gain) if _prepared else "—"


func _clear_transient_state() -> void:
	if editable and is_visible_in_tree(): return
	if _fine_drag:
		_fine_drag = false
		drag_ended.emit(value != _start_value)
	if is_instance_valid(_entry): _entry.hide()
	if is_instance_valid(_display): _display.self_modulate = Color.WHITE
	set_peak(0.0)


func _accent() -> Color:
	var style := get_parent_control().get_theme_stylebox("grabber_area", "HSlider") as StyleBoxFlat
	return style.bg_color if style else get_theme_color("font_color", "Label")


func _hover(on: bool) -> void:
	if on and editable: _display.add_theme_color_override("font_color", _accent())
	else: _display.remove_theme_color_override("font_color")


func _open_entry(event: InputEvent) -> void:
	if not editable or not event is InputEventMouseButton or not event.pressed or event.button_index != MOUSE_BUTTON_LEFT: return
	if not is_instance_valid(_entry):
		_entry = LineEdit.new()
		_entry.alignment = HORIZONTAL_ALIGNMENT_RIGHT
		_entry.max_length = 12
		_entry.set_meta("mixer_gain_input", true)
		_entry.add_theme_font_size_override("font_size", _display.get_theme_font_size("font_size"))
		_display.add_child(_entry)
		_entry.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		_entry.grow_horizontal = Control.GROW_DIRECTION_BOTH
		_entry.grow_vertical = Control.GROW_DIRECTION_BOTH
		_entry.text_submitted.connect(func(_text: String) -> void: _entry.release_focus())
		_entry.focus_exited.connect(_commit_entry)
		_entry.gui_input.connect(_cancel_entry)
	_entry_start = _display.text.trim_suffix(" dB").replace("−", "-")
	_entry.text = _entry_start
	_display.self_modulate.a = 0.0
	_entry.show()
	_entry.grab_focus()
	_entry.select_all()
	_display.accept_event()


func _cancel_entry(event: InputEvent) -> void:
	if event.is_action_pressed("ui_cancel"):
		_entry.text = ""
		_entry.release_focus()
		_entry.accept_event()


func _commit_entry() -> void:
	if not _entry.visible: return
	_entry.hide()
	_display.self_modulate.a = 1.0
	if not editable or not is_visible_in_tree() or _entry.text == _entry_start: return
	var typed := _entry.text.strip_edges().trim_suffix(" dB").replace(",", ".").replace("−", "-")
	if typed.to_lower() in ["-∞", "-inf"]:
		value = 0.0
	elif typed.is_valid_float() and is_finite(typed.to_float()):
		var db := clampf(typed.to_float(), -120.0, linear_to_db(ceiling))
		value = Volume.fader_for_gain(db_to_linear(db), ceiling)


func _on_pointer(event: InputEvent) -> void:
	if not editable: return
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
		if event.pressed and event.double_click and _allow_reset:
			accept_event()
			reset_requested.emit()
		elif event.pressed and event.shift_pressed:
			accept_event()
			_fine_drag = true
			_start_position = event.position
			_start_value = value
			drag_started.emit()
		elif not event.pressed and _fine_drag:
			accept_event()
			_fine_drag = false
			drag_ended.emit(value != _start_value)
	elif _fine_drag and event is InputEventMouseMotion:
		accept_event()
		value = _start_value + (event.position.x - _start_position.x) * 10.0 / maxf(size.x, 1.0)


func set_peak(level: float, active := false) -> void:
	active = active and editable
	if _metering != active:
		_metering = active
		# Keep the native track, thumb and hit testing. Only replace its fill.
		for state in [&"grabber_area", &"grabber_area_highlight"]:
			if active: add_theme_stylebox_override(state, StyleBoxEmpty.new())
			else: remove_theme_stylebox_override(state)
	if peak == level: return
	peak = level
	queue_redraw()


func _draw() -> void:
	if not editable: return
	var color := _accent()
	var y := floorf(size.y * 0.5)
	var inset := get_theme_icon("grabber").get_width() * 0.5
	var unity := roundf(lerpf(inset, size.x - inset, Volume.UNITY_POSITION / 100.0))
	draw_rect(Rect2(unity, y - 9, 1, 5), color)
	if not _metering or peak <= 0.0: return
	# Fixed -54..0 dBFS scale. Leave the thumb unobscured even at full scale.
	var height := get_theme_stylebox("slider").get_minimum_size().y
	var thumb := roundf(lerpf(inset, size.x - inset, ratio))
	var end := size.x * clampf(1.0 + linear_to_db(peak) / 54.0, 0.0, 1.0)
	var warn := size.x * 48.0 / 54.0
	var hot := size.x * 53.0 / 54.0
	var rail := Rect2(0, y - height * 0.5, minf(end, warn), height)
	_draw_level(rail, color, thumb, inset)
	if end > warn: _draw_level(Rect2(warn, rail.position.y, minf(end, hot) - warn, height), Color("e7a239"), thumb, inset)
	if end > hot: _draw_level(Rect2(hot, rail.position.y, end - hot, height), Color("e35e4b"), thumb, inset)


func _draw_level(segment: Rect2, color: Color, thumb: float, inset: float) -> void:
	var left := minf(segment.end.x, thumb - inset)
	var right := maxf(segment.position.x, thumb + inset)
	if left > segment.position.x:
		draw_rect(Rect2(segment.position, Vector2(left - segment.position.x, segment.size.y)), color)
	if right < segment.end.x:
		draw_rect(Rect2(right, segment.position.y, segment.end.x - right, segment.size.y), color)
