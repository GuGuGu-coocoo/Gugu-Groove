extends Control
## Keeps a large song list scrollable with only a screenful of actual buttons.

const ROW_HEIGHT := 88.0
const ROW_GAP := 10.0
const ROW_STEP := ROW_HEIGHT + ROW_GAP
const OVERSCAN := 2

var _rows: Dictionary[String, Button] = {}
var _spares: Array[Button] = []
var _entries: Array[Dictionary] = []
var _make_row: Callable
var _fill_row: Callable
var _scroll: ScrollContainer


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
	custom_minimum_size.y = maxf(0, entries.size() * ROW_STEP - ROW_GAP)
	update_rows()


func update_rows(selected_path := "") -> void:
	var first := clampi(floori(_scroll.scroll_vertical / ROW_STEP) - OVERSCAN, 0, _entries.size())
	var end := mini(_entries.size(), ceili((_scroll.scroll_vertical + _scroll.size.y) / ROW_STEP) + OVERSCAN)
	var wanted := {}
	for index in range(first, end): wanted[str(_entries[index].path)] = index
	# A focused or previously selected row can stay offscreen while the player scrolls.
	for path: String in _rows.keys():
		if not wanted.has(path) and path != selected_path: _release(path)
	for path: String in wanted:
		if _rows.has(path): continue
		var index: int = wanted[path]
		var row: Button = _spares.pop_back() if not _spares.is_empty() else _make_row.call(self)
		_rows[path] = row
		row.set_meta("library_row_index", index)
		_fill_row.call(row, _entries[index])
		row.show()
	_position_rows()


func reveal(index: int, scroll_into_view := true) -> void:
	var top := index * ROW_STEP
	var bottom := top + ROW_HEIGHT
	if scroll_into_view:
		if top < _scroll.scroll_vertical: _scroll.set_deferred("scroll_vertical", int(top))
		elif bottom > _scroll.scroll_vertical + _scroll.size.y:
			_scroll.set_deferred("scroll_vertical", ceili(bottom - _scroll.size.y))
	# A keyboard or guitar selection must be materialized before the next frame.
	var entry := _entries[index]
	if not _rows.has(entry.path):
		var row: Button = _spares.pop_back() if not _spares.is_empty() else _make_row.call(self)
		_rows[entry.path] = row
		row.set_meta("library_row_index", index)
		_fill_row.call(row, entry)
		row.show()
		_position_rows()


func _position_rows() -> void:
	for row: Button in _rows.values():
		row.position = Vector2(0, int(row.get_meta("library_row_index")) * ROW_STEP)
		row.size = Vector2(size.x, ROW_HEIGHT)


func _release(path: String) -> void:
	var row: Button = _rows[path]
	_rows.erase(path)
	row.hide()
	_spares.append(row)
