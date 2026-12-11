extends AcceptDialog
## Editor transport preferences alongside the open score's temporary loop and mix.

const Instruments = preload("res://scripts/midi_instruments.gd")
const Locale = preload("res://scripts/ui_locale.gd")
const AudioVolume = preload("res://scripts/audio_volume.gd")
const RATES := [50, 60, 70, 80, 90, 100, 110, 125, 150]
const DEFAULT_RATE := 5

signal loop_changed
signal rate_changed
signal mix_changed

var _tracks: Array = []
var _mix: Dictionary = {}
var _rows: Dictionary = {}
var _prepared_tracks := false
var _range_initialized := false
var _preferred_rate := DEFAULT_RATE

@onready var _loop: CheckBox = %Loop
@onready var _first: SpinBox = %First
@onready var _last: SpinBox = %Last
@onready var _rate: OptionButton = %Rate


func _ready() -> void:
	for rate: int in RATES: _rate.add_item(Locale.percent(rate))
	_rate.selected = DEFAULT_RATE
	_rate.item_selected.connect(_select_rate)
	_loop.toggled.connect(func(_enabled: bool) -> void: _change_range())
	_first.value_changed.connect(func(value: float) -> void:
		if value > _last.value: _last.set_value_no_signal(value)
		_change_range())
	_last.value_changed.connect(func(value: float) -> void:
		if value < _first.value: _first.set_value_no_signal(value)
		_change_range())
	for field: SpinBox in [_first, _last]:
		field.get_line_edit().theme_type_variation = &"ScoreEditorField"
		field.get_line_edit().alignment = HORIZONTAL_ALIGNMENT_CENTER
	%AllTracks.pressed.connect(_select_tracks.bind(""))
	refresh_translation()


func _notification(what: int) -> void:
	if what == NOTIFICATION_TRANSLATION_CHANGED and is_node_ready():
		refresh_translation()


func refresh_translation() -> void:
	title = tr("editor.audition.options")
	get_ok_button().text = tr("关闭")
	_first.get_line_edit().tooltip_text = tr("editor.audition.first_measure")
	_last.get_line_edit().tooltip_text = tr("editor.audition.last_measure")
	for i in RATES.size(): _rate.set_item_text(i, Locale.percent(RATES[i]))
	for id: String in _rows: _translate_row(id)


func open(measure_count: int, start_measure: int) -> void:
	set_measure_count(measure_count)
	if not _range_initialized and measure_count > 0:
		_first.set_value_no_signal(clampi(start_measure + 1, 1, measure_count))
		_last.set_value_no_signal(_first.value)
	popup_centered(Vector2i(410, 0))


func reset_score() -> void:
	_loop.set_pressed_no_signal(false)
	_range_initialized = false
	_prepared_tracks = false
	_mix.clear()
	set_tracks([])


func set_measure_count(count: int) -> void:
	_loop.disabled = count <= 0
	if count <= 0: _loop.set_pressed_no_signal(false)
	_first.max_value = maxi(1, count)
	_last.max_value = maxi(1, count)
	_first.editable = count > 0
	_last.editable = count > 0


func audition_range() -> Vector2i:
	if not _loop.button_pressed: return Vector2i(-1, -1)
	return Vector2i(roundi(_first.value) - 1, roundi(_last.value) - 1)


func rate_percent() -> int:
	return RATES[_rate.selected]


func set_preferred_rate_percent(percent: int) -> void:
	var index := RATES.find(percent)
	_preferred_rate = index if index >= 0 else DEFAULT_RATE
	_apply_preferred_rate()


func _select_rate(index: int) -> void:
	_preferred_rate = index
	rate_changed.emit()


func set_source_bpm(bpm: float) -> void:
	for index in RATES.size():
		var target := bpm * int(RATES[index]) * 0.01
		_rate.set_item_disabled(index, target < 30.0 or target > 999.0)
	_apply_preferred_rate()


func _apply_preferred_rate() -> void:
	_rate.select(DEFAULT_RATE if _rate.is_item_disabled(_preferred_rate) else _preferred_rate)


func mix_settings() -> Dictionary:
	return _mix


func set_tracks(tracks: Array, prepared := false) -> void:
	# A source estimate can lack the final stem IDs and peak measurements.
	# Keep measured stems until the edition's list of parts changes.
	if not prepared and _prepared_tracks and _same_part_names(tracks): return
	_prepared_tracks = prepared
	if _tracks == tracks: return
	var old_tracks := _tracks
	var old_mix := _mix
	_tracks = tracks.duplicate(true)
	_mix = {}
	for index in _tracks.size():
		var track: Dictionary = _tracks[index]
		var id := str(track.id)
		var old_id := id
		if not old_mix.has(id) and index < old_tracks.size() and track.get("name") == old_tracks[index].get("name"):
			old_id = str(old_tracks[index].id)
		_mix[id] = old_mix.get(old_id, {"enabled": true, "percent": AudioVolume.DEFAULT_BACKING_PERCENT}).duplicate()
	for child in %Rows.get_children():
		%Rows.remove_child(child)
		child.queue_free()
	_rows.clear()
	for track: Dictionary in _tracks: _add_row(track)
	%TrackControls.visible = not _tracks.is_empty()
	%TrackScroll.custom_minimum_size.y = mini(6, _tracks.size()) * 34.0


func _same_part_names(tracks: Array) -> bool:
	if tracks.size() != _tracks.size(): return false
	for index in tracks.size():
		if tracks[index].get("name") != _tracks[index].get("name"): return false
	return true


func _change_range() -> void:
	_range_initialized = true
	loop_changed.emit()


func _add_row(track: Dictionary) -> void:
	var id := str(track.id)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 8)
	%Rows.add_child(row)
	var enabled := CheckBox.new()
	enabled.theme_type_variation = &"ScoreEditorCheck"
	enabled.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	enabled.clip_text = true
	enabled.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	enabled.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	enabled.set_pressed_no_signal(bool(_mix[id].enabled))
	enabled.toggled.connect(func(on: bool) -> void:
		_mix[id].enabled = on
		mix_changed.emit())
	row.add_child(enabled)
	var solo := Button.new()
	solo.theme_type_variation = &"ScoreEditorButton"
	solo.pressed.connect(_select_tracks.bind(id))
	row.add_child(solo)
	var volume := HSlider.new()
	volume.custom_minimum_size.x = 78.0
	volume.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	volume.max_value = 100.0
	volume.set_value_no_signal(float(_mix[id].percent))
	volume.editable = AudioVolume.prepared_peak(track) != 0.0
	row.add_child(volume)
	var level := Label.new()
	level.custom_minimum_size.x = 46.0
	level.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	row.add_child(level)
	volume.value_changed.connect(func(percent: float) -> void:
		_mix[id].percent = percent
		level.text = Locale.percent(percent)
		mix_changed.emit())
	_rows[id] = {"track": track, "enabled": enabled, "solo": solo, "volume": volume, "level": level}
	_translate_row(id)


func _translate_row(id: String) -> void:
	var row: Dictionary = _rows[id]
	row.enabled.text = Instruments.part_name(row.track)
	row.enabled.tooltip_text = row.enabled.text
	row.solo.text = tr("editor.audition.solo")
	row.solo.tooltip_text = tr("editor.audition.solo_help")
	row.volume.tooltip_text = tr("音轨音量")
	row.level.text = Locale.percent(float(_mix[id].percent))


func _select_tracks(solo: String) -> void:
	for id: String in _mix:
		var enabled := solo.is_empty() or solo == id
		_mix[id].enabled = enabled
		_rows[id].enabled.set_pressed_no_signal(enabled)
	mix_changed.emit()
