extends VBoxContainer
## Shared value scale for the comparisons in the scoring preview.

const MAX_ROWS := 4

class ChartRow extends VBoxContainer:
	var caption := Label.new()
	var readout := Label.new()
	var bar := ProgressBar.new()

	func _init() -> void:
		mouse_filter = Control.MOUSE_FILTER_IGNORE
		add_theme_constant_override("separation", 4)
		var header := HBoxContainer.new()
		header.mouse_filter = Control.MOUSE_FILTER_IGNORE
		header.add_theme_constant_override("separation", 16)
		add_child(header)
		caption.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		caption.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		readout.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		for item: Label in [caption, readout]:
			item.mouse_filter = Control.MOUSE_FILTER_IGNORE
			item.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
			item.set_meta("font_role", "compact_button")
			item.set_meta("ui_color_role", "ink")
			header.add_child(item)
		bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
		bar.custom_minimum_size.y = 9.0
		bar.show_percentage = false
		bar.step = 0.0
		add_child(bar)

	func update_data(data: Dictionary, axis_max: float) -> void:
		caption.text = str(data["label"])
		readout.text = str(data["text"])
		bar.max_value = axis_max
		bar.set_value_no_signal(float(data["value"]))
		# The active result gets the theme's full accent. Leave the text at
		# normal contrast for the reference values as well.
		bar.self_modulate.a = 1.0 if bool(data.get("emphasis", false)) else 0.52


var _rows: Array[ChartRow] = []


func _ready() -> void:
	add_theme_constant_override("separation", 11)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	for index in MAX_ROWS:
		var row := ChartRow.new()
		row.name = "ScoreRow%d" % (index + 1)
		row.hide()
		add_child(row)
		_rows.append(row)


func set_rows(rows: Array[Dictionary], maximum: float) -> void:
	var axis_max := maxf(maximum, 1.0)
	for index in _rows.size():
		var row := _rows[index]
		row.visible = index < rows.size()
		if row.visible: row.update_data(rows[index], axis_max)
