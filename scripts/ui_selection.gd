extends RefCounted
## Mouse, keyboard and note navigation share one focus owner for selection.

static func bind_pointer(button: Button) -> void:
	var entered := _on_pointer_entered.bind(button)
	if not button.mouse_entered.is_connected(entered):
		button.mouse_entered.connect(entered)


static func _on_pointer_entered(button: Button) -> void:
	if not button.disabled and button.focus_mode != Control.FOCUS_NONE and button.is_visible_in_tree():
		button.grab_focus()


static func is_selected(button: BaseButton) -> bool:
	return button != null and not button.disabled and button.has_focus()
