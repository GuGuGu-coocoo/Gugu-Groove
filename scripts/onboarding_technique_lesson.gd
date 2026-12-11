extends VBoxContainer

const UIMessages = preload("res://scripts/ui_messages.gd")

const EXPLANATIONS := {
	"slide": "沿同一根弦滑到目标品，途中保持按弦。",
	"hammer_on": "拨响第一个音，再用按弦手敲到较高品。",
	"pull_off": "先按住两个品，拨响后用按弦手勾离高品，让低品发声。",
	"bend": "拨响后把琴弦推向一侧，让音高升高。",
	"vibrato": "按住音符，轻轻来回摆动琴弦，让音高起伏。",
	"palm_mute": "拨弦时用拨弦手掌根轻贴琴桥，让声音短而闷。",
	"harmonic": "以自然泛音为例：轻触品丝正上方，拨弦后放开。",
	"dead_note": "用按弦手轻搭琴弦再拨，弹出没有固定音高的短音。",
	"let_ring": "拨响后保持按弦，继续让琴弦振动。",
}

var _selected := "slide"

@onready var preview: Control = %Preview
@onready var description: Label = %Description
@onready var choices: GridContainer = %Choices


func _ready() -> void:
	for button: Button in choices.get_children():
		UIMessages.apply(button, button.text)
		button.pressed.connect(_select_technique.bind(String(button.get_meta("technique"))))
	description.theme_changed.connect(_reserve_description_height)
	_reserve_description_height()
	preview.set_technique(_selected)
	refresh_description()


func selectors() -> Array[Node]:
	return choices.get_children()


func refresh_description() -> void:
	description.text = tr(EXPLANATIONS[_selected])


func _select_technique(technique: String) -> void:
	_selected = technique
	preview.set_technique(_selected)
	refresh_description()


func _reserve_description_height() -> void:
	var line_height := description.get_theme_font("font").get_height(description.get_theme_font_size("font_size"))
	description.custom_minimum_size.y = ceilf(line_height * 2.0 + description.get_theme_constant("line_spacing"))
