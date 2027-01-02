extends RefCounted
## Mouse, keyboard and note navigation share one focus owner for selection.

const POINTER_FOCUS := &"pointer_focus"


static func bind_pointer(control: Control) -> void:
	var entered := _on_pointer_entered.bind(control)
	if control.mouse_entered.is_connected(entered): return
	control.mouse_entered.connect(entered)
	control.mouse_exited.connect(_on_pointer_exited.bind(control))
	control.focus_exited.connect(_clear_pointer_focus.bind(control))
	control.gui_input.connect(_on_gui_input.bind(control))


static func focus(control: Control) -> void:
	_clear_pointer_focus(control)
	control.grab_focus()


static func _allows_pointer_focus(control: Control) -> bool:
	return control.focus_mode != Control.FOCUS_NONE and control.is_visible_in_tree() \
		and (not control is BaseButton or not control.disabled)


static func _on_pointer_entered(control: Control) -> void:
	if not _allows_pointer_focus(control) or control.has_focus(): return
	# A passing pointer must not discard a note waiting for Enter.
	var focus := control.get_viewport().gui_get_focus_owner()
	if focus is TextEdit and focus.has_meta("song_memo"): return
	control.set_meta(POINTER_FOCUS, true)
	control.grab_focus()


static func _on_pointer_exited(control: Control) -> void:
	if control.has_meta(POINTER_FOCUS):
		_clear_pointer_focus(control)
		if control.has_focus(): control.release_focus()


static func _on_gui_input(event: InputEvent, control: Control) -> void:
	if event is InputEventMouseMotion:
		_on_pointer_entered(control)
	elif event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT and event.pressed:
		if _allows_pointer_focus(control): control.set_meta(POINTER_FOCUS, true)
	elif event is InputEventKey and event.pressed:
		_clear_pointer_focus(control)


static func _clear_pointer_focus(control: Control) -> void:
	if control.has_meta(POINTER_FOCUS): control.remove_meta(POINTER_FOCUS)


static func is_selected(control: Control) -> bool:
	if control == null or (control is BaseButton and control.disabled): return false
	if control is BaseButton and control.focus_mode == Control.FOCUS_NONE: return control.is_hovered()
	return control.has_focus()
