class_name GuitarMetronomeMeterSettings
extends VBoxContainer
## Independent audition preferences; chart meters belong to the score controller.
signal meter_changed(numerator: int, denominator: int)
signal preview_toggled(playing: bool, bpm: float)
signal bpm_changed(value: float)
signal pattern_changed(accents: Array, subdivision: String)

const Metronome = preload("res://scripts/beat_metronome.gd")
const DENOMINATORS := [1, 2, 4, 8, 16]
const SUBDIVISIONS := ["beat", "duplet", "triplet", "quadruplet", "swing"]
const SUBDIVISION_LABELS := ["每拍", "二等分", "三连音", "四等分", "摇摆 2:1"]
const ACCENT_NAMES := ["静音", "弱", "次强", "强"]
const ACCENT_MARKS := ["×", "·", "◉", "●"]
var tap_clock_usec: Callable = func() -> int: return Time.get_ticks_usec()
var _meter := Vector2i(4, 4)
var _bpm := 60.0
var _playing := false
var _accents: Array[int] = [3, 1, 1, 1]
var _subdivision := "beat"
var _active_beat := -1
var _chips: Array[Button] = []
var _tap_intervals: Array[int] = []
var _last_tap_usec := -1


func _ready() -> void:
	for child in %Accents.get_children():
		if not child is Button: continue
		var chip := child as Button
		var index := _chips.size()
		_chips.append(chip)
		chip.pressed.connect(_on_accent_pressed.bind(index))
	%Numerator.value_changed.connect(func(_value: float) -> void: _on_meter_edited())
	%Denominator.item_selected.connect(func(_index: int) -> void: _on_meter_edited())
	%Tempo.value_changed.connect(_on_bpm_changed)
	%Subdivision.item_selected.connect(_on_subdivision_selected)
	%Tap.pressed.connect(_on_tap)
	%Preview.toggled.connect(_on_preview_toggled)
	%Preview.theme_changed.connect(_fit_preview_button)
	%ResetAccents.pressed.connect(_on_reset_accents)
	_sync_controls()
	refresh_translation()


func _notification(what: int) -> void:
	if what == NOTIFICATION_TRANSLATION_CHANGED and is_node_ready(): refresh_translation()


func set_meter(numerator: int, denominator: int) -> void:
	var value := Vector2i(clampi(numerator, 1, 16), denominator if denominator in DENOMINATORS else 4)
	if value != _meter:
		_meter = value
		_accents = Metronome.default_accents(_meter.x, _meter.y)
		_active_beat = -1
	if is_node_ready(): _sync_controls()


func get_meter() -> Vector2i:
	return _meter


func set_bpm(value: float) -> void:
	_bpm = roundf(clampf(value, 30.0, 999.0)) if is_finite(value) else 60.0
	if is_node_ready(): %Tempo.set_value_no_signal(_bpm)


func get_bpm() -> float:
	return _bpm


func set_pattern(accents: Array, subdivision: String) -> void:
	var valid := accents.size() == _meter.x
	for value: Variant in accents:
		if not value is int or int(value) < 0 or int(value) > 3: valid = false
	_accents.assign(accents if valid else Metronome.default_accents(_meter.x, _meter.y))
	_subdivision = subdivision if subdivision in SUBDIVISIONS else "beat"
	if is_node_ready(): _sync_controls()


func get_accents() -> Array[int]:
	return _accents.duplicate()


func get_subdivision() -> String:
	return _subdivision


func set_preview_playing(value: bool) -> void:
	_playing = value
	if not value: _active_beat = -1
	if is_node_ready():
		%Preview.set_pressed_no_signal(value)
		_refresh_chips()
		refresh_translation()


func is_preview_playing() -> bool:
	return _playing


func set_active_beat(index: int) -> void:
	_active_beat = index if _playing and index >= 0 and index < _meter.x else -1
	if is_node_ready(): _refresh_chips()


func _sync_controls() -> void:
	%Numerator.set_value_no_signal(_meter.x)
	%Denominator.select(DENOMINATORS.find(_meter.y))
	%Tempo.set_value_no_signal(_bpm)
	%Subdivision.select(SUBDIVISIONS.find(_subdivision))
	%Preview.set_pressed_no_signal(_playing)
	_refresh_chips()


func _refresh_chips() -> void:
	for index in range(_chips.size()):
		var chip := _chips[index]
		chip.visible = index < _meter.x
		if not chip.visible: continue
		var accent := _accents[index]
		chip.text = str(index + 1) + " " + ACCENT_MARKS[accent]
		chip.set_pressed_no_signal(index == _active_beat)
		chip.self_modulate = Color(1, 1, 1, 0.55 if accent == 0 else (0.8 if accent == 1 else 1.0))
		chip.tooltip_text = tr("第 %d 拍：%s。点击切换重音。") % [index + 1, tr(ACCENT_NAMES[accent])]


func refresh_translation() -> void:
	_set_text(%Caption, "拍号")
	_set_text(%SubdivisionCaption, "细分")
	_set_text(%AccentCaption, "重音")
	_set_text(%Tap, "轻点测速")
	_set_text(%Preview, "停止" if _playing else "试听")
	_fit_preview_button()
	_set_text(%ResetAccents, "重置重音")
	_tooltip(%Tempo, "速度按四分音符计")
	_tooltip(%Tap, "按四分音符连续轻点至少五次，测得速度。")
	_tooltip(%ResetAccents, "恢复当前拍号的默认重音")
	var items := {}
	for index in range(SUBDIVISIONS.size()):
		%Subdivision.set_item_text(index, tr(SUBDIVISION_LABELS[index]))
		items[index] = {"source": SUBDIVISION_LABELS[index], "values": null}
	%Subdivision.set_meta("i18n_items", items)
	_refresh_chips()


func _fit_preview_button() -> void:
	var button: Button = %Preview
	var font := button.get_theme_font("font")
	var size := button.get_theme_font_size("font_size")
	var width := maxf(font.get_string_size(tr("试听"), HORIZONTAL_ALIGNMENT_LEFT, -1, size).x,
		font.get_string_size(tr("停止"), HORIZONTAL_ALIGNMENT_LEFT, -1, size).x)
	button.custom_minimum_size.x = maxf(80.0, ceilf(width + button.get_theme_stylebox("normal").get_minimum_size().x))


func _set_text(node: Control, source: String) -> void:
	node.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	node.set_meta("i18n_text", {"source": source, "values": null})
	node.set("text", tr(source))


func _tooltip(node: Control, source: String) -> void:
	node.tooltip_text = tr(source)
	node.set_meta("i18n_tooltip_text", {"source": source, "values": null})


func _on_meter_edited() -> void:
	set_meter(roundi(%Numerator.value), DENOMINATORS[%Denominator.selected])
	meter_changed.emit(_meter.x, _meter.y)


func _on_bpm_changed(value: float) -> void:
	set_bpm(value)
	_tap_intervals.clear()
	_last_tap_usec = -1
	bpm_changed.emit(_bpm)


func _on_subdivision_selected(index: int) -> void:
	_subdivision = SUBDIVISIONS[index]
	pattern_changed.emit(get_accents(), _subdivision)


func _on_accent_pressed(index: int) -> void:
	_accents[index] = posmod(_accents[index] - 1, 4)
	_refresh_chips()
	pattern_changed.emit(get_accents(), _subdivision)


func _on_reset_accents() -> void:
	_accents = Metronome.default_accents(_meter.x, _meter.y)
	_refresh_chips()
	pattern_changed.emit(get_accents(), _subdivision)


func _on_tap() -> void:
	var now := int(tap_clock_usec.call())
	if _last_tap_usec < 0:
		_last_tap_usec = now
		return
	var interval := now - _last_tap_usec
	if interval > 3000000:
		_tap_intervals.clear()
		_last_tap_usec = now
		return
	if interval < 60000000.0 / 999.0: return
	_last_tap_usec = now
	if interval > 2000000: return
	_tap_intervals.append(interval)
	if _tap_intervals.size() > 6: _tap_intervals.pop_front()
	if _tap_intervals.size() < 4: return
	var sorted := _tap_intervals.duplicate()
	sorted.sort()
	var middle := sorted.size() >> 1
	var median := float(sorted[middle]) if sorted.size() % 2 else (float(sorted[middle - 1]) + float(sorted[middle])) * 0.5
	set_bpm(60000000.0 / median)
	bpm_changed.emit(_bpm)


func _on_preview_toggled(value: bool) -> void:
	_playing = value
	if not value: _active_beat = -1
	refresh_translation()
	preview_toggled.emit(value, _bpm)
