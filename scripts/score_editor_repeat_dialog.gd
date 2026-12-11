extends ConfirmationDialog
## Edits score-wide barlines and contiguous first / second endings.

signal marks_changed(marks: Dictionary)

const ENDING_LABELS := ["editor.repeat.keep", "editor.repeat.none", "1.", "2."]

var _marks: Dictionary


func _ready() -> void:
	%Ending.item_count = ENDING_LABELS.size()
	_translate()
	%First.value_changed.connect(_first_changed)
	%Last.value_changed.connect(_refresh_marks.unbind(1))
	confirmed.connect(_apply)


func _notification(what: int) -> void:
	if what == NOTIFICATION_TRANSLATION_CHANGED and is_node_ready(): _translate()


func _translate() -> void:
	title = tr("editor.repeat.title")
	%RangeLabel.text = tr("editor.repeat.measure")
	%RepeatStart.text = tr("editor.repeat.start")
	%RepeatEnd.text = tr("editor.repeat.end")
	%EndingLabel.text = tr("editor.repeat.ending")
	ok_button_text = tr("确定")
	cancel_button_text = tr("取消")
	for i in ENDING_LABELS.size(): %Ending.set_item_text(i, tr(ENDING_LABELS[i]))


func open(marks: Dictionary, bar: int, bar_count: int) -> void:
	_marks = marks
	%First.max_value = bar_count
	%First.set_value_no_signal(clampi(bar + 1, 1, bar_count))
	%Last.min_value = %First.value
	%Last.max_value = bar_count
	%Last.set_value_no_signal(%First.value)
	_refresh_marks()
	popup_centered()


func _first_changed(number: float) -> void:
	%Last.min_value = number
	_refresh_marks()


func _refresh_marks() -> void:
	var first := int(%First.value) - 1
	var last := int(%Last.value) - 1
	%RepeatStart.set_pressed_no_signal(_marks.get(first, {}).get("start", false))
	%RepeatEnd.set_pressed_no_signal(_marks.get(last, {}).get("end", false))
	var ending := int(_marks.get(first, {}).get("ending", 0))
	for i in range(first + 1, last + 1):
		if ending != int(_marks.get(i, {}).get("ending", 0)):
			%Ending.select(0)
			return
	%Ending.select(ending + 1)


func _apply() -> void:
	var first := int(%First.value) - 1
	var last := int(%Last.value) - 1
	var updated := _marks.duplicate()
	for index in range(first, last + 1):
		var mark: Dictionary = updated.get(index, {}).duplicate()
		if index == first: mark["start"] = %RepeatStart.button_pressed
		if index == last: mark["end"] = %RepeatEnd.button_pressed
		if %Ending.selected > 0: mark["ending"] = %Ending.selected - 1
		if mark.get("start", false) or mark.get("end", false) or mark.get("ending", 0): updated[index] = mark
		else: updated.erase(index)
	marks_changed.emit(updated)
