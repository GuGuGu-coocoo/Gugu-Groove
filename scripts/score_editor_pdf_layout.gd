extends ConfirmationDialog
## Settings apply to the next export without modifying the score document.

const Locale = preload("res://scripts/ui_locale.gd")

signal layout_chosen(paper_size: int, page_breaks: Dictionary, margins: Vector4, vectors: bool)

var _measure_count := 0

@onready var _paper: OptionButton = %Paper
@onready var _breaks: LineEdit = %Breaks
@onready var _notice: Label = %Notice


func _ready() -> void:
	confirmed.connect(_choose)
	register_text_enter(_breaks)
	_refresh_translation()


func _notification(what: int) -> void:
	if what == NOTIFICATION_TRANSLATION_CHANGED and is_node_ready(): _refresh_translation()


func _refresh_translation() -> void:
	title = tr("editor.print.settings")
	get_ok_button().text = tr("editor.print.continue")
	get_cancel_button().text = tr("取消")
	_paper.set_item_text(0, tr("editor.print.a4"))
	_paper.set_item_text(1, tr("editor.print.letter"))
	var output_index := maxi(%Output.selected, 0)
	%Output.clear()
	%Output.add_item(tr("editor.print.vector"))
	%Output.add_item(tr("editor.print.bitmap"))
	%Output.select(output_index)
	_breaks.placeholder_text = tr("editor.print.breaks_placeholder")
	if _notice.visible: _show_measure_hint()


func present(measure_count: int) -> void:
	_measure_count = measure_count
	_paper.select(0)
	%Output.select(0)
	for field: SpinBox in [%Left, %Top, %Right, %Bottom]: field.set_value_no_signal(6.8)
	_breaks.clear()
	_breaks.editable = measure_count > 1
	_notice.hide()
	popup_centered(Vector2i(410, 0))
	_paper.grab_focus()


func _choose() -> void:
	if not visible: return
	var breaks: Variant = parse_breaks(_breaks.text, _measure_count)
	if breaks == null:
		_show_measure_hint()
		_breaks.grab_focus()
		return
	hide()
	layout_chosen.emit(_paper.selected, breaks, Vector4(%Left.value, %Top.value, %Right.value, %Bottom.value), %Output.selected == 0)


func _show_measure_hint() -> void:
	_notice.text = Locale.message("editor.print.invalid_breaks", {"last": _measure_count})
	_notice.show()


static func parse_breaks(text: String, measure_count: int) -> Variant:
	var normalized := text
	for separator: String in [",", "，", "、", ";", "；", "\t"]:
		normalized = normalized.replace(separator, " ")
	var result := {}
	for token in normalized.split(" ", false):
		if not token.is_valid_int(): return null
		var measure := int(token)
		if measure < 2 or measure > measure_count: return null
		result[measure - 1] = true
	return result
