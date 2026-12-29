extends HBoxContainer
## Choose a tonic without moving the form. Reset follows the exercise's key.
signal key_requested(index: int)

const Score = preload("res://scripts/position_scale_score.gd")
const LABELS := {
	"zh_CN": {"label":"移调", "key":"%s 大调", "original":"原调", "unit":"半音", "reset":"恢复原调", "pick":"选择目标调"},
	"zh_TW": {"label":"移調", "key":"%s 大調", "original":"原調", "unit":"半音", "reset":"恢復原調", "pick":"選擇目標調"},
	"en": {"label":"Key", "key":"%s major", "original":"Original", "unit":"st", "reset":"Reset key", "pick":"Choose key"},
	"fr": {"label":"Ton", "key":"%s majeur", "original":"Origine", "unit":"demi-tons", "reset":"Ton initial", "pick":"Choisir la tonalité"},
	"es": {"label":"Tono", "key":"%s mayor", "original":"Original", "unit":"sem.", "reset":"Restaurar tono", "pick":"Elegir tonalidad"},
	"ja": {"label":"移調", "key":"%s 長調", "original":"原調", "unit":"半音", "reset":"原調に戻す", "pick":"移調先を選択"},
	"fi": {"label":"Säv.", "key":"%s-duuri", "original":"Alkup.", "unit":"puolisäv.", "reset":"Alkusävellaji", "pick":"Valitse sävellaji"},
}

@onready var _bpm: HBoxContainer = $"../BpmRow"
@onready var _chooser: PopupPanel = $Chooser
@onready var _keys: GridContainer = $Chooser/Box/Keys
@onready var _field: Button = $Key
@onready var _original: Button = $Chooser/Box/Heading/Source
@onready var _natural: Button = $Chooser/Box/Heading/Natural
var _buttons: Dictionary[int, Button] = {}
var _index := 0
var _default_index := 0
var _labels: Dictionary = LABELS.zh_CN
var _accent: Color
var _accent_ink: Color
var _muted: Color


func _ready() -> void:
	$Down.pressed.connect(func() -> void: _choose(posmod(Score.pitch_class(_index) - 1, 12)))
	$Up.pressed.connect(func() -> void: _choose((Score.pitch_class(_index) + 1) % 12))
	$Reset.pressed.connect(reset_to_default)
	_field.pressed.connect(_open_chooser)
	_chooser.popup_hide.connect(_field.set_pressed_no_signal.bind(false))
	_chooser.window_input.connect(_chooser_input)
	visibility_changed.connect(_visibility_changed)
	_bpm.sort_children.connect(_align_with_tempo)
	_original.pressed.connect(reset_to_default)
	_natural.pressed.connect(_choose.bind(0))
	_buttons[0] = _natural
	_add_key_row("♯", 1)
	_add_key_row("♭", -1)


func _add_key_row(symbol: String, sign_direction: int) -> void:
	var label := Label.new()
	label.text = symbol
	label.set_meta("font_role", "body")
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	label.custom_minimum_size.x = 24
	_keys.add_child(label)
	for count in range(1, 7):
		var i := Score.FIFTHS.find(sign_direction * count)
		var button := Button.new()
		button.text = Score.KEYS[i]
		button.toggle_mode = true
		button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		button.custom_minimum_size.y = 50
		button.set_meta("layout_owned_width", true)
		button.set_meta("layout_owned_height", true)
		button.set_meta("layout_owned_style", true)
		button.set_meta("font_role", "body")
		button.pressed.connect(_choose.bind(i))
		_keys.add_child(button)
		_buttons[i] = button


func configure(index: int, locale: String, accent: Color, muted: Color, default_index: int = 0) -> void:
	_default_index = default_index
	_labels = LABELS.get(locale, LABELS.en)
	_accent = accent
	_accent_ink = get_theme_color("accent_ink", "RehearsalSettings") if has_theme_color("accent_ink", "RehearsalSettings") else accent
	_muted = muted
	$Title.text = _labels.label
	$Chooser/Box/Heading/Title.text = _labels.pick
	$Chooser/Box/Heading/Title.add_theme_color_override("font_color", _accent_ink)
	var original_name: String = _labels.key % Score.KEYS[_default_index]
	_original.text = _labels.original + "  " + (original_name if _default_index == 0 else Score.KEYS[_default_index])
	_natural.visible = _default_index != 0
	_natural.tooltip_text = _labels.key % "C"
	$Reset.text = _labels.reset + " (C)"
	$Reset.tooltip_text = _labels.original + "  " + original_name
	_style_picker()
	_display(index)
	show()
	_align_with_tempo.call_deferred()


func _visibility_changed() -> void:
	if not is_visible_in_tree(): _chooser.hide()
	else: _align_with_tempo.call_deferred()


func _display(index: int) -> void:
	_index = index
	_field.text = _labels.key % Score.KEYS[index]
	var offset := posmod(Score.pitch_class(index) - Score.pitch_class(_default_index), 12)
	if offset > 6 or (offset == 6 and Score.FIFTHS[index] < Score.FIFTHS[_default_index]): offset -= 12
	var unit: String = _labels.unit
	if unit == "demi-tons" and absi(offset) == 1: unit = "demi-ton"
	# F♯ and G♭ share a pitch but restoring the spelling still matters.
	var original := index == _default_index
	$Delta.text = _labels.original if original else "%+d %s" % [offset, unit]
	$Delta.add_theme_color_override("font_color", _muted if original else _accent_ink)
	$Reset.disabled = original
	_original.set_pressed_no_signal(original)
	for i: int in _buttons:
		_buttons[i].set_pressed_no_signal(i == index)


func reset_to_default() -> void:
	_choose(_default_index)


static func is_reset_shortcut(event: InputEvent) -> bool:
	return event is InputEventKey and event.pressed and not event.echo \
			and event.get_modifiers_mask() == 0 and (event.keycode == KEY_C or event.physical_keycode == KEY_C)


func _chooser_input(event: InputEvent) -> void:
	# A popup is a separate window, so the preparation page doesn't get this key.
	if not is_reset_shortcut(event): return
	_chooser.set_input_as_handled()
	reset_to_default()


func _choose(index: int) -> void:
	_chooser.hide()
	if index == _index:
		_display(index)
		return
	_display(index)
	key_requested.emit(index)


func _align_with_tempo() -> void:
	if not is_visible_in_tree(): return
	custom_minimum_size.y = _bpm.size.y
	for pair in [["Title", "Caption"], ["Down", "BpmMinus"], ["Key", "Bpm"], ["Up", "BpmPlus"], ["Reset", "RestoreBpm"]]:
		var cell := get_node(pair[0]) as Control
		cell.custom_minimum_size.x = _bpm.get_node(pair[1]).size.x
	# Keep the form's scale stable between the original and a shifted key.
	var delta_font: Font = $Delta.get_theme_font("font")
	var delta_size: int = $Delta.get_theme_font_size("font_size")
	var widest_delta := 0.0
	for sample in [_labels.original, "+6 " + _labels.unit]:
		widest_delta = maxf(widest_delta, delta_font.get_string_size(sample, HORIZONTAL_ALIGNMENT_LEFT, -1, delta_size).x)
	$Delta.custom_minimum_size.x = ceilf(widest_delta)
	var width := _field.custom_minimum_size.x - _field.icon.get_width() - 26.0
	var font := _field.get_theme_font("font")
	var basis: int = $Title.get_theme_font_size("font_size")
	var widest := font.get_string_size(_labels.key % "D♭", HORIZONTAL_ALIGNMENT_LEFT, -1, basis).x
	_field.add_theme_font_size_override("font_size", floori(basis * minf(1.0, width / widest)))


func _open_chooser() -> void:
	var row := get_global_rect()
	_chooser.min_size = Vector2i(roundi(row.size.x), 0)
	var height := _chooser.get_contents_minimum_size().y
	var y := row.end.y + 8
	if y + height > get_viewport_rect().end.y: y = row.position.y - height - 8
	_chooser.popup(Rect2i(roundi(row.position.x), roundi(y), roundi(row.size.x), height))


func _face(fill: Color, line: Color, width := 1) -> StyleBoxFlat:
	var face := StyleBoxFlat.new()
	face.bg_color = fill
	face.border_color = line
	face.set_border_width_all(width)
	face.set_content_margin_all(4)
	return face


func _style_picker() -> void:
	var surface := get_theme_stylebox("panel", "ScoreEditorConfirmation") as StyleBoxFlat
	var paper := surface.bg_color
	var ink := get_theme_color("font_color", "Label")
	var selected_ink := get_theme_color("font_color", "OnboardingPrimary")
	var background := _face(paper, Color(_accent, 0.74))
	background.set_content_margin_all(16)
	_chooser.add_theme_stylebox_override("panel", background)
	var frame := _face(Color(paper, 0.76), surface.border_color, 2)
	var active := _face(Color(paper, 0.87), _accent, 2)
	for face in [frame, active]:
		face.set_content_margin(SIDE_LEFT, 10)
		face.set_content_margin(SIDE_RIGHT, 10)
	_field.icon = get_theme_icon("arrow", "OptionButton")
	for state in ["font_color", "font_hover_color", "font_focus_color", "font_pressed_color", "font_hover_pressed_color"]:
		_field.add_theme_color_override(state, ink)
	_field.add_theme_stylebox_override("normal", frame)
	for state in ["hover", "pressed", "hover_pressed"]:
		_field.add_theme_stylebox_override(state, active)
	var idle := _face(Color(_accent, 0.05), Color(_accent, 0.35))
	var hover := _face(Color(_accent, 0.22), _accent, 2)
	var chosen := _face(_accent, _accent)
	var highlighted := _face(_accent, ink, 2)
	for button: Button in _buttons.values() + [_original]:
		button.add_theme_stylebox_override("normal", idle)
		button.add_theme_stylebox_override("hover", hover)
		button.add_theme_stylebox_override("pressed", chosen)
		button.add_theme_stylebox_override("hover_pressed", highlighted)
		button.add_theme_color_override("font_color", ink)
		button.add_theme_color_override("font_hover_color", ink)
		button.add_theme_color_override("font_focus_color", ink)
		button.add_theme_color_override("font_pressed_color", selected_ink)
		button.add_theme_color_override("font_hover_pressed_color", selected_ink)
