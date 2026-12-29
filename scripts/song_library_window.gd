extends Control
## Keeps a large song list scrollable with only a screenful of actual buttons.

const ROW_GAP := 10.0
const OVERSCAN := 2

var _rows: Dictionary[String, Button] = {}
var _spares: Array[Button] = []
var _entries: Array[Dictionary] = []
var _make_row: Callable
var _fill_row: Callable
var _scroll: ScrollContainer
var _row_step := 0.0


func setup(scroll: ScrollContainer, rows: Dictionary[String, Button], make_row: Callable, fill_row: Callable) -> void:
	_scroll = scroll
	_rows = rows
	_make_row = make_row
	_fill_row = fill_row
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	resized.connect(_position_rows)


func set_entries(entries: Array[Dictionary]) -> void:
	for path: String in _rows.keys(): _release(path)
	_entries = entries
	if entries.is_empty():
		custom_minimum_size.y = 0
		return
	ensure_row(0)
	update_rows()


func update_rows(selected_path := "") -> void:
	if _entries.is_empty(): return
	var first := clampi(floori(_scroll.scroll_vertical / _row_step) - OVERSCAN, 0, _entries.size())
	var end := mini(_entries.size(), ceili((_scroll.scroll_vertical + _scroll.size.y) / _row_step) + OVERSCAN)
	var wanted := {}
	for index in range(first, end): wanted[str(_entries[index].path)] = index
	# A focused or previously selected row can stay offscreen while the player scrolls.
	for path: String in _rows.keys():
		if not wanted.has(path) and path != selected_path: _release(path)
	for path: String in wanted:
		if not _rows.has(path): _add_row(wanted[path])
	_position_rows()


func ensure_row(index: int) -> void:
	# Focus must have a button even if the next selection is outside the window.
	if not _rows.has(_entries[index].path):
		_add_row(index)
		_position_rows()


func _add_row(index: int) -> void:
	var entry := _entries[index]
	var row: Button
	if _spares.is_empty():
		row = _make_row.call(self)
		row.minimum_size_changed.connect(_position_rows)
	else:
		row = _spares.pop_back()
	_rows[entry.path] = row
	row.set_meta("library_row_index", index)
	_fill_row.call(row, entry)
	row.show()


func _position_rows() -> void:
	# Use the actual two-line buttons, including the player's text scale.
	if _rows.is_empty(): return
	var height := 0.0
	for row: Button in _rows.values():
		height = maxf(height, row.get_combined_minimum_size().y)
	_row_step = height + ROW_GAP
	custom_minimum_size.y = _entries.size() * _row_step - ROW_GAP
	for row: Button in _rows.values():
		row.position = Vector2(0, int(row.get_meta("library_row_index")) * _row_step)
		row.size = Vector2(size.x, height)


func _release(path: String) -> void:
	var row: Button = _rows[path]
	_rows.erase(path)
	row.hide()
	_spares.append(row)
