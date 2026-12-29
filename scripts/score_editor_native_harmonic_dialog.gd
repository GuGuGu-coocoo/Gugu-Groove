extends ConfirmationDialog

signal harmonic_accepted(specification: Dictionary)

const Native := preload("res://scripts/score_editor_gp_techniques.gd")

const HARMONIC_LABELS := {
	"Natural": "editor.technique.harmonic_natural", "Artificial": "editor.technique.harmonic_artificial",
	"Pinch": "editor.technique.harmonic_pinch", "Tap": "editor.technique.harmonic_tap",
	"Semi": "editor.technique.harmonic_semi", "Feedback": "editor.technique.harmonic_feedback",
}

var _types := OptionButton.new()
var _position := SpinBox.new()
var _label := Label.new()
var _options := {}


func _ready() -> void:
	var rows := VBoxContainer.new()
	rows.custom_minimum_size.x = 280.0
	add_child(rows)
	rows.add_child(_types)
	rows.add_child(_label)
	rows.add_child(_position)
	_position.min_value = 0.001
	_position.max_value = 36.0
	_position.step = 0.001
	register_text_enter(_position.get_line_edit())
	_types.item_selected.connect(_type_changed)
	_position.value_changed.connect(_refresh_acceptance.unbind(1))
	confirmed.connect(_apply)


func present(specification: Dictionary, fret: int, options := {}) -> void:
	title = tr("editor.technique.native_harmonic")
	_label.text = tr("editor.technique.harmonic_node")
	ok_button_text = tr("确定")
	cancel_button_text = tr("取消")
	_types.clear()
	_options = options
	_types.add_item(tr("editor.technique.none"))
	for harmonic: String in Native.HARMONIC_TYPES:
		_types.add_item(tr(HARMONIC_LABELS[harmonic]))
		if not options.is_empty() and not options.has(harmonic): _types.set_item_disabled(_types.item_count - 1, true)
	var selected := Native.HARMONIC_TYPES.find(str(specification.get("HarmonicType", ""))) + 1
	_types.select(selected)
	_position.set_value_no_signal(float(specification.get("HarmonicFret", fret if fret in [5, 7, 12] else 12)))
	_type_changed(selected)
	popup_centered()


func _type_changed(index: int) -> void:
	var allowed: Array = _options.get(_harmonic_type(), [])
	if not allowed.is_empty() and not _matches_allowed(allowed): _position.set_value_no_signal(allowed[0])
	_position.editable = index > 0 and allowed.size() != 1
	_refresh_acceptance()


func _harmonic_type() -> String:
	return Native.HARMONIC_TYPES[_types.selected - 1] if _types.selected > 0 else ""


func _matches_allowed(allowed: Array) -> bool:
	return allowed.is_empty() or allowed.any(func(position: float) -> bool: return is_equal_approx(position, _position.value))


func _refresh_acceptance() -> void:
	get_ok_button().disabled = not _matches_allowed(_options.get(_harmonic_type(), []))


func _apply() -> void:
	_position.apply()
	if _types.selected <= 0: harmonic_accepted.emit({})
	elif _matches_allowed(_options.get(_harmonic_type(), [])):
		harmonic_accepted.emit({"HarmonicType": _harmonic_type(), "HarmonicFret": _position.value})
