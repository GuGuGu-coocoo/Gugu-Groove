extends AcceptDialog
## Editor transport preferences alongside the open score's temporary loop and mix.

const Instruments = preload("res://scripts/midi_instruments.gd")
const Locale = preload("res://scripts/ui_locale.gd")
const AudioVolume = preload("res://scripts/audio_volume.gd")
const Fader = preload("res://scripts/mixer_fader.gd")
const RATES := [50, 60, 70, 80, 90, 100, 110, 125, 150]
const DEFAULT_RATE := 5

signal loop_changed
signal rate_changed
signal mix_changed

var _tracks: Array = []
var _bars: Array = []
var _mix: Dictionary = {}
var _solo_id := ""
var _rows: Dictionary = {}
var _prepared_tracks := false
var _range_initialized := false
var loop_from_selection := false
## Written quarter-note beats excluded at the first and last edges. Manual
## measure fields always refer to complete measures and clear these offsets.
var loop_trim := Vector2.ZERO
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


func open(start_measure: int) -> void:
	if not _range_initialized and not _bars.is_empty():
		_first.set_value_no_signal(clampi(start_measure + 1, 1, _bars.size()))
		_last.set_value_no_signal(_first.value)
	popup_centered(Vector2i(410, 0))


func reset_score() -> void:
	_loop.set_pressed_no_signal(false)
	_range_initialized = false
	loop_from_selection = false
	loop_trim = Vector2.ZERO
	_prepared_tracks = false
	_solo_id = ""
	_mix.clear()
	set_tracks([])


func set_score_bars(bars: Array) -> void:
	_bars = bars
	var invalid := _loop.button_pressed and not _fits_score(audition_range(), loop_trim)
	_loop.disabled = bars.is_empty()
	for field: SpinBox in [_first, _last]:
		# Shrinking max_value can otherwise seek twice, to intermediate bars.
		var limit := maxi(1, bars.size())
		if field.value > limit: field.set_value_no_signal(limit)
		field.max_value = limit
		field.editable = not bars.is_empty()
	if invalid:
		_loop.set_pressed_no_signal(false)
		_change_range()
		_range_initialized = false


func _fits_score(bounds: Vector2i, trim: Vector2) -> bool:
	if bounds.x < 0 or bounds.y < bounds.x or bounds.y >= _bars.size(): return false
	if not trim.is_finite() or trim.x < 0 or trim.y < 0: return false
	var first := float(_bars[bounds.x].length_beats)
	var last := float(_bars[bounds.y].length_beats)
	if bounds.x == bounds.y: return trim.x + trim.y < first - 0.00001
	return trim.x < first - 0.00001 and trim.y < last - 0.00001


func audition_range() -> Vector2i:
	if not _loop.button_pressed: return Vector2i(-1, -1)
	return Vector2i(roundi(_first.value) - 1, roundi(_last.value) - 1)


## The two fields are one-based, while the editor works in written, zero-based bars.
## Publish the completed range once, so a playing transport doesn't seek twice.
func toggle_selection(bounds: Vector2i, trim := Vector2.ZERO) -> bool:
	if not _fits_score(bounds, trim): return false
	var enable := audition_range() != bounds or not trim.is_equal_approx(loop_trim)
	_first.set_value_no_signal(bounds.x + 1)
	_last.set_value_no_signal(bounds.y + 1)
	_loop.set_pressed_no_signal(enable)
	_change_range(enable, trim)
	return true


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
	if _solo_id.is_empty(): return _mix
	# Solo is a listening override. Keep the mix underneath it intact, including
	# fader changes made while comparing two tracks.
	var solo_mix := _mix.duplicate(true)
	for id: String in solo_mix: solo_mix[id].enabled = id == _solo_id
	return solo_mix


func set_tracks(tracks: Array, prepared := false) -> void:
	# A source estimate can lack the final stem IDs and peak measurements.
	# Keep measured stems until the edition's list of parts changes.
	if not prepared and _prepared_tracks and _same_part_names(tracks): return
	_prepared_tracks = prepared
	if _tracks == tracks: return
	var old_tracks := _tracks
	var old_mix := _mix
	var old_solo := _solo_id
	_tracks = tracks.duplicate(true)
	_mix = {}
	_solo_id = ""
	for index in _tracks.size():
		var track: Dictionary = _tracks[index]
		var id := str(track.id)
		var old_id := id
		if not old_mix.has(id) and index < old_tracks.size() and track.get("name") == old_tracks[index].get("name"):
			old_id = str(old_tracks[index].id)
		if old_id == old_solo: _solo_id = id
		_mix[id] = old_mix.get(old_id, {"enabled": true, "gain": 1.0}).duplicate()
	for child in %Rows.get_children():
		%Rows.remove_child(child)
		child.queue_free()
	_rows.clear()
	for track: Dictionary in _tracks: _add_row(track)
	_refresh_track_buttons()
	%TrackControls.visible = not _tracks.is_empty()
	%TrackScroll.custom_minimum_size.y = mini(6, _tracks.size()) * 34.0


func _same_part_names(tracks: Array) -> bool:
	if tracks.size() != _tracks.size(): return false
	for index in tracks.size():
		if tracks[index].get("name") != _tracks[index].get("name"): return false
	return true


func _change_range(from_selection := false, trim := Vector2.ZERO) -> void:
	_range_initialized = true
	loop_from_selection = from_selection
	loop_trim = trim if from_selection else Vector2.ZERO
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
	enabled.toggled.connect(func(on: bool) -> void:
		if not _solo_id.is_empty():
			# Directly checking another part builds a new mix from the audible one.
			_mix = mix_settings()
			_solo_id = ""
		_mix[id].enabled = on
		_refresh_track_buttons()
		mix_changed.emit())
	row.add_child(enabled)
	var solo := Button.new()
	solo.theme_type_variation = &"ScoreEditorButton"
	solo.toggle_mode = true
	solo.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	solo.pressed.connect(_select_tracks.bind(id))
	row.add_child(solo)
	var volume := Fader.new()
	volume.custom_minimum_size.x = 78.0
	volume.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	volume.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	volume.max_value = 100.0
	row.add_child(volume)
	var level := Label.new()
	level.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	row.add_child(level)
	volume.bind_display(level)
	var audible := AudioVolume.prepared_peak(track) != 0.0
	volume.configure_controls(audible, true)
	volume.set_gain(_mix[id].gain if audible else 0.0, true)
	volume.reset_requested.connect(func() -> void: volume.value = AudioVolume.UNITY_POSITION)
	volume.value_changed.connect(func(position: float) -> void:
		_mix[id].gain = AudioVolume.gain_for_fader(position, volume.ceiling)
		volume.set_gain(_mix[id].gain, true)
		mix_changed.emit())
	_rows[id] = {"track": track, "enabled": enabled, "solo": solo, "volume": volume, "level": level}


func _translate_row(id: String) -> void:
	var row: Dictionary = _rows[id]
	row.enabled.text = Instruments.part_name(row.track)
	row.enabled.tooltip_text = row.enabled.text
	row.solo.text = tr("editor.audition.solo")
	row.solo.tooltip_text = tr("editor.audition.restore_mix" if _solo_id == id else "editor.audition.solo_help")
	row.volume.refresh_translation()


func set_meter_levels(levels: Dictionary) -> void:
	for id: String in _rows:
		_rows[id].volume.set_peak(levels.get(id, 0.0), not levels.is_empty())


func _select_tracks(solo: String) -> void:
	if solo.is_empty():
		for id: String in _mix: _mix[id].enabled = true
	_solo_id = "" if _solo_id == solo else solo
	_refresh_track_buttons()
	mix_changed.emit()


func _refresh_track_buttons() -> void:
	for id: String in _mix:
		var solo := _solo_id == id
		_rows[id].enabled.set_pressed_no_signal(bool(_mix[id].enabled) if _solo_id.is_empty() else solo)
		_rows[id].solo.set_pressed_no_signal(solo)
		_translate_row(id)
