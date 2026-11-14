extends VBoxContainer
## Song details and pause edit the same one-based, inclusive playback-bar range.
signal options_changed(options: Dictionary)

var _loading := false
var _bars := 0


func _ready() -> void:
	%Mode.item_selected.connect(func(_index: int) -> void: _publish())
	%Loop.toggled.connect(func(on: bool) -> void:
		%LoopDetails.visible = on
		_publish())
	%StartBar.value_changed.connect(func(value: float) -> void:
		if _loading: return
		if value > %EndBar.value: %EndBar.set_value_no_signal(value)
		_publish())
	%EndBar.value_changed.connect(func(value: float) -> void:
		if _loading: return
		if value < %StartBar.value: %StartBar.set_value_no_signal(value)
		_publish())
	%CountIn.toggled.connect(func(_on: bool) -> void: _publish())
	_refresh_labels()


func set_options(bar_count: int, options: Dictionary) -> void:
	_loading = true
	_bars = maxi(0, bar_count)
	%Loop.disabled = _bars == 0
	var enabled := bool(options.get("loop_enabled", false)) and _bars > 0
	%Loop.set_pressed_no_signal(enabled)
	%LoopDetails.visible = enabled
	%Mode.select(1 if options.get("wait_mode", false) else 0)
	var last := maxi(1, _bars)
	var first := clampi(int(options.get("start_bar", 1)), 1, last)
	%StartBar.max_value = last
	%EndBar.max_value = last
	%StartBar.set_value_no_signal(first)
	%EndBar.set_value_no_signal(clampi(int(options.get("end_bar", last)), first, last))
	%CountIn.set_pressed_no_signal(bool(options.get("count_in", true)))
	_refresh_labels()
	_loading = false


func apply_pending_edit() -> void:
	for field: SpinBox in [%StartBar, %EndBar]:
		if field.get_line_edit().has_focus():
			field.apply()
			return


func _notification(what: int) -> void:
	if what == NOTIFICATION_TRANSLATION_CHANGED and is_node_ready():
		_refresh_labels()


func _refresh_labels() -> void:
	%BarCount.text = tr("共 %d 小节") % _bars if _bars > 0 else ""
	%Mode.tooltip_text = tr("逐音符模式会在当前音符停下，弹对后继续。")


func _publish() -> void:
	if _loading: return
	options_changed.emit({
		"wait_mode": %Mode.selected == 1, "loop_enabled": %Loop.button_pressed,
		"start_bar": int(%StartBar.value), "end_bar": int(%EndBar.value),
		"count_in": %CountIn.button_pressed,
	})
