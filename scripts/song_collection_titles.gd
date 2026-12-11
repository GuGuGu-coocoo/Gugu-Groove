extends Control
## Window the collection's text in the existing preview scrollbar.

var _scroll: ScrollContainer
var _paths: Array[String] = []
var _labels: Array[Label] = []
var _title_for: Callable
var _font_size := 24
var _row_height := 30.0


func setup(scroll: ScrollContainer, title_for: Callable) -> void:
	_scroll = scroll
	_title_for = title_for
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	_scroll.get_v_scroll_bar().value_changed.connect(_update_rows.unbind(1))
	_scroll.resized.connect(_update_rows)
	resized.connect(_update_rows)


func show_paths(paths: Array[String], font_size: int, spacing: int) -> void:
	_paths = paths
	_font_size = font_size
	_row_height = ceili(get_theme_font("font", "Label").get_height(font_size)) + spacing
	custom_minimum_size.y = _paths.size() * _row_height
	show()
	_update_rows()


func _update_rows() -> void:
	if not is_visible_in_tree(): return
	var top := _scroll.scroll_vertical - position.y
	var first := clampi(floori(top / _row_height) - 1, 0, _paths.size())
	var end := clampi(ceili((top + _scroll.size.y) / _row_height) + 1, first, _paths.size())
	for offset in end - first:
		if offset == _labels.size():
			var label := Label.new()
			label.mouse_filter = Control.MOUSE_FILTER_PASS
			label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
			label.clip_text = true
			label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
			add_child(label)
			_labels.append(label)
		var label := _labels[offset]
		var index := first + offset
		label.add_theme_font_size_override("font_size", _font_size)
		label.text = _title_for.call(_paths[index])
		label.tooltip_text = label.text
		label.position = Vector2(0, index * _row_height)
		label.size = Vector2(size.x, _row_height)
		label.show()
	for offset in range(end - first, _labels.size()): _labels[offset].hide()
