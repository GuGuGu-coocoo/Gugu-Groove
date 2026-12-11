extends HBoxContainer
## The editor owns transient selection and confirmations; the model owns sound state.
signal stage_changed

const Chain = preload("res://scripts/effects_chain.gd")
const Locale = preload("res://scripts/ui_locale.gd")
const PedalRow = preload("res://scenes/pedal_parameter_row.tscn")
const Pedal = preload("res://scenes/effects_pedal.tscn")
const STAGES := ["踏板板", "音箱设计", "通道均衡"]
const STAGE_IDS := ["pedals", "amp", "eq"]
var chain: RefCounted
var _selected := ""
var _inspected_type := ""
var _pedal_signature := ""
var _cards := {}
var _parameters: Dictionary = {}
var _pending: Dictionary = {}
var _pending_save: Dictionary = {}
var _after_save := false
var _native_open := false
var _external_status := ""
var _local_status := ""
var _storage_status := ""
var _discard: Button


func _ready() -> void:
	%Stages.tab_changed.connect(func(_index: int) -> void: stage_changed.emit())
	%InspectorColumn.resized.connect(_fit_inspector)
	%InspectorPane.minimum_size_changed.connect(_fit_inspector.call_deferred)
	%NoiseFloorControls.minimum_size_changed.connect(_fit_inspector.call_deferred)
	%DenoiseCaptureControls.minimum_size_changed.connect(_fit_inspector.call_deferred)
	%Preset.item_selected.connect(func(index: int): _request_transition("load", str(%Preset.get_item_metadata(index))))
	%Save.pressed.connect(func(): _save_current(false))
	%SaveAs.pressed.connect(func(): _open_save_name(false))
	%Import.pressed.connect(func(): _open_file(false))
	%Export.pressed.connect(func(): _open_file(true))
	%Bypass.toggled.connect(func(enabled: bool):
		if chain != null: chain.set_bypass(enabled))
	%InspectorEnabled.toggled.connect(func(enabled: bool):
		if not _selected.is_empty(): _enable(_selected, enabled))
	%AmpEnabled.toggled.connect(func(enabled: bool): _enable("amp", enabled))
	%EqEnabled.toggled.connect(func(enabled: bool): _enable("eq", enabled))
	%Pedals.effect_dropped.connect(_drop_effect)
	_discard = %Unsaved.add_button(tr("不保存"), false, "discard")
	%Unsaved.confirmed.connect(func(): _save_current(true))
	%Unsaved.custom_action.connect(func(action: StringName):
		if action == &"discard":
			%Unsaved.hide()
			_finish_transition())
	%Unsaved.canceled.connect(_cancel_pending)
	%SaveName.confirmed.connect(_save_named)
	%SaveName.canceled.connect(_cancel_pending)
	%PresetName.text_submitted.connect(func(_text: String):
		%SaveName.hide()
		_save_named())
	%Overwrite.confirmed.connect(_commit_save)
	%Overwrite.canceled.connect(_cancel_pending)
	%PresetFile.file_selected.connect(_file_selected)
	%PresetFile.canceled.connect(func(): _native_open = false)
	_translate()
	%NoiseFloorControls.hide()
	%DenoiseCaptureControls.hide()


func bind_chain(model: RefCounted) -> void:
	if chain != null:
		chain.editor_changed.disconnect(_on_chain_edited)
		chain.presets_changed.disconnect(_refresh_presets)
	chain = model
	_storage_status = str(chain.storage_error)
	chain.editor_changed.connect(_on_chain_edited)
	chain.presets_changed.connect(_refresh_presets)
	%DenoiseCaptureControls.bind_chain(chain)
	var catalog: Dictionary = Chain.catalog()
	_build_parameters(%AmpParameters, "amp", catalog.amp)
	_build_parameters(%EqParameters, "eq", catalog.eq)
	for id: String in ["amp", "eq"]:
		var face: Control = %AmpFace if id == "amp" else %EqFace
		var node: Dictionary = chain.get_node(id)
		face.configure(id, catalog[id], node.params, node.enabled)
		face.set_interactive(true)
		if not face.has_meta("chain_bound"):
			face.set_meta("chain_bound", true)
			face.parameter_edited.connect(func(key: String, value: float): chain.set_parameter(id, key, value))
			face.toggled.connect(func(enabled: bool): _enable(id, enabled))
	_refresh_presets()
	_refresh()


func bind_noise_learning(model: RefCounted) -> void:
	%NoiseFloorControls.bind_model(model)
	%NoiseFloorControls.set_selected_effect(_selected if _inspected_type == "gate" else "")


func set_denoise_capture_available(available: bool) -> void:
	%DenoiseCaptureControls.set_capture_available(available)


func set_status(message: String) -> void:
	_external_status = message
	_show_status()


func has_open_dialog() -> bool:
	return _native_open or %Unsaved.visible or %SaveName.visible or %Overwrite.visible or %PresetFile.visible


func select_pedalboard() -> void:
	%Stages.current_tab = 0


func stage_preference() -> String:
	return STAGE_IDS[%Stages.current_tab]


func restore_stage(preference: String) -> void:
	var index := STAGE_IDS.find(preference)
	if index >= 0: %Stages.current_tab = index


func select_pedal(id: String) -> void:
	select_pedalboard()
	_select_pedal(id)


func _enable(id: String, enabled: bool) -> void:
	if chain != null: chain.set_enabled(id, enabled)


func _build_parameters(container: BoxContainer, id: String, definition: Dictionary) -> void:
	for child in container.get_children():
		container.remove_child(child)
		child.queue_free()
	var controls: Array = []
	var node: Dictionary = chain.get_node(id)
	for parameter: Dictionary in definition.params:
		if bool(parameter.get("internal", false)): continue
		var control := PedalRow.instantiate()
		container.add_child(control)
		control.configure(parameter, float(node.params[parameter.name]))
		control.edited.connect(func(key: String, value: float): chain.set_parameter(id, key, value))
		controls.append(control)
	_parameters[id] = controls


func _sync_dirty() -> void:
	%Dirty.text = "●" if chain.dirty else ""
	%Dirty.tooltip_text = tr("未保存的修改") if chain.dirty else ""
	%Save.disabled = not chain.dirty


func _on_chain_edited(id: String, key: String) -> void:
	if id.is_empty():
		_refresh()
		return
	var node: Dictionary = chain.get_node(id)
	if id == "amp" or id == "eq":
		var face: Control = %AmpFace if id == "amp" else %EqFace
		face.sync_values(node.params, node.enabled)
		var enabled: BaseButton = %AmpEnabled if id == "amp" else %EqEnabled
		enabled.set_pressed_no_signal(node.enabled)
	elif _cards.has(id):
		_cards[id].sync_node(node)
	if id == _selected: %InspectorEnabled.set_pressed_no_signal(node.enabled)
	if not key.is_empty():
		for parameter in _parameters.get(id, []):
			if parameter.definition.name == key:
				parameter.sync_value(node.params[key])
				break
	_sync_dirty()


func _refresh() -> void:
	if chain == null or not is_node_ready(): return
	%Bypass.set_pressed_no_signal(bool(chain.state.bypass))
	%AmpEnabled.set_pressed_no_signal(bool(chain.state.amp.enabled))
	%EqEnabled.set_pressed_no_signal(bool(chain.state.eq.enabled))
	%AmpFace.sync_values(chain.state.amp.params, chain.state.amp.enabled)
	%EqFace.sync_values(chain.state.eq.params, chain.state.eq.enabled)
	_sync_dirty()
	var ids: Array[String] = []
	var shapes: Array[String] = []
	for node: Dictionary in chain.state.pedals:
		ids.append(str(node.id))
		shapes.append(str(node.id) + ":" + str(node.type))
	var signature := "|".join(shapes)
	if signature != _pedal_signature:
		_pedal_signature = signature
		_sync_pedals()
	var selected_id := _selected if _selected in ids else (ids[0] if not ids.is_empty() else "")
	if selected_id != _selected or str(chain.get_node(selected_id).get("type", "")) != _inspected_type:
		_select_pedal(selected_id)
		return
	for card in %Pedals.get_children():
		if card.has_meta("effect_id"):
			card.sync_node(chain.get_node(str(card.get_meta("effect_id"))))
			card.set_selected(str(card.get_meta("effect_id")) == _selected)
	for id: String in _parameters:
		var node: Dictionary = chain.get_node(id)
		if node.is_empty(): continue
		for parameter in _parameters[id]:
			if is_instance_valid(parameter): parameter.sync_value(float(node.params[parameter.definition.name]))
	%Empty.visible = ids.is_empty()
	%InspectorEnabled.visible = not _selected.is_empty()
	%InspectorEnabled.set_pressed_no_signal(bool(chain.get_node(_selected).get("enabled", false)))
	%InspectorScroll.visible = not _selected.is_empty()
	%NoiseFloorControls.visible = _inspected_type == "gate"
	%NoiseFloorControls.set_selected_effect(_selected if _inspected_type == "gate" else "")
	%DenoiseCaptureControls.visible = _inspected_type == "denoise"
	%DenoiseCaptureControls.set_selected_effect(_selected if _inspected_type == "denoise" else "")
	_fit_inspector()
	_sync_preset_selection()
	_show_status()


func _fit_inspector() -> void:
	var column: Control = %InspectorColumn
	var font_size := maxi(16, roundi(get_theme_font_size("font_size", "ChordLabel") * 0.9))
	# Reserve both optional control blocks even when the selected pedal hides them.
	var controls_width := maxf(%NoiseFloorControls.get_combined_minimum_size().x,
		%DenoiseCaptureControls.get_combined_minimum_size().x)
	var scrollbar_width: float = %InspectorScroll.get_v_scroll_bar().get_combined_minimum_size().x
	var frame_width: float = %InspectorPane.get_theme_stylebox("panel").get_minimum_size().x
	var inspector_width := maxf(controls_width + scrollbar_width, %InspectorEnabled.get_combined_minimum_size().x) + frame_width
	var required := ceilf(maxf(maxf(192.0, font_size * 10.6), inspector_width))
	if not is_equal_approx(column.custom_minimum_size.x, required): column.custom_minimum_size.x = required
	var status_height := maxf(28.0, ceilf(%Status.get_theme_font("font").get_height(font_size)) + 4.0)
	%Status.offset_bottom = status_height
	%InspectorPane.offset_top = status_height + 6.0
	%InspectorPane.offset_bottom = column.size.y


func _sync_pedals() -> void:
	var existing := _cards
	_cards = {}
	for i in chain.state.pedals.size():
		var node: Dictionary = chain.state.pedals[i]
		var card: Control = existing.get(node.id)
		if card != null and card.get_meta("effect_type") == node.type:
			existing.erase(node.id)
		else:
			card = Pedal.instantiate()
			%Pedals.add_child(card)
			card.set_meta("effect_type", node.type)
			card.configure(node, Chain.definition(node.type))
			card.selected.connect(_select_pedal)
			card.toggled.connect(_enable)
			card.removed.connect(func(id: String): chain.remove_pedal(id))
			card.parameter_edited.connect(func(id: String, key: String, value: float): chain.set_parameter(id, key, value))
			card.effect_dropped.connect(_drop_on_card)
		_cards[node.id] = card
		%Pedals.move_child(card, i + 1) # The empty-state label is the first child.
	for stale: Control in existing.values():
		%Pedals.remove_child(stale)
		stale.queue_free()


func _select_pedal(id: String) -> void:
	if chain == null: return
	var node: Dictionary = chain.get_node(id)
	if not id.is_empty() and node.is_empty(): return
	var type := str(node.get("type", ""))
	if id == _selected and type == _inspected_type: return
	_parameters.erase(_selected)
	_selected = id
	_inspected_type = type
	if not id.is_empty():
		var definition: Dictionary = Chain.definition(type)
		_build_parameters(%Inspector, id, definition)
		%InspectorScroll.scroll_vertical = 0
		_reveal_selected_card()
	else:
		for child in %Inspector.get_children(): child.queue_free()
	_refresh()


func _reveal_selected_card() -> void:
	# The scroll range and card positions update after container layout.
	await get_tree().process_frame
	if not %BoardScroll.is_visible_in_tree(): return
	for card in %Pedals.get_children():
		if card.get_meta("effect_id", "") == _selected and card != %Empty:
			%BoardScroll.ensure_control_visible(card)
			return


func _drop_on_card(data: Dictionary, target: String, after: bool) -> void:
	var ids: Array = chain.state.pedals.map(func(node: Dictionary): return str(node.id))
	_drop_effect(data, ids.find(target) + (1 if after else 0))


func _drop_effect(data: Dictionary, index: int) -> void:
	if chain == null: return
	select_pedalboard()
	if data.has("gugu_effect_type"):
		var id: String = chain.add_pedal(str(data.gugu_effect_type), index)
		if id.is_empty():
			_local_status = "最多添加 %d 个踏板"
			_show_status()
		else:
			_local_status = ""
			_select_pedal(id)
	elif data.has("gugu_effect_id"):
		var ids: Array = chain.state.pedals.map(func(node: Dictionary): return str(node.id))
		var old := ids.find(str(data.gugu_effect_id))
		if old >= 0:
			chain.move_pedal(str(data.gugu_effect_id), index - (1 if old < index else 0))


func _can_drop_data(_position: Vector2, data: Variant) -> bool:
	return data is Dictionary and (data.has("gugu_effect_type") or data.has("gugu_effect_id"))


func _drop_data(_position: Vector2, data: Variant) -> void:
	if chain != null: _drop_effect(data, chain.state.pedals.size())


func _refresh_presets() -> void:
	if chain == null or not is_node_ready(): return
	%Preset.clear()
	for preset: Dictionary in chain.list_presets():
		%Preset.add_item(tr(str(preset.name)) if preset.builtin else str(preset.name))
		%Preset.set_item_metadata(%Preset.item_count - 1, str(preset.id))
	_sync_preset_selection()


func _sync_preset_selection() -> void:
	var found := -1
	for i in %Preset.item_count:
		if %Preset.get_item_metadata(i) == chain.current_preset_id: found = i
	%Preset.select(found)
	if found < 0: %Preset.text = str(chain.current_preset_name) if not str(chain.current_preset_name).is_empty() else tr("未保存预设")


func _request_transition(kind: String, value: String) -> void:
	if chain == null: return
	_pending = {"kind": kind, "value": value}
	if chain.dirty:
		%Unsaved.popup_centered()
	else: _finish_transition()


func _finish_transition() -> void:
	if _pending.is_empty(): return
	var action := _pending.duplicate()
	_pending.clear()
	var result: Dictionary = chain.load_preset(action.value) if action.kind == "load" else chain.import_preset(action.value)
	_handle_result(result)
	_refresh_presets()
	_refresh()


func _cancel_pending() -> void:
	_pending.clear()
	_pending_save.clear()
	_after_save = false
	_sync_preset_selection()


func _save_current(then_continue: bool) -> void:
	if chain == null: return
	_after_save = then_continue
	var id := str(chain.current_preset_id)
	if id.is_empty() or id.begins_with("builtin:"):
		_open_save_name(then_continue)
	else:
		_pending_save = {"name": str(chain.current_preset_name), "id": id}
		%Overwrite.popup_centered()


func _open_save_name(then_continue: bool) -> void:
	if chain == null: return
	_after_save = then_continue
	%PresetName.text = str(chain.current_preset_name) if not str(chain.current_preset_id).begins_with("builtin:") else ""
	%SaveName.popup_centered(Vector2i(380, 150))
	%PresetName.grab_focus()
	%PresetName.select_all()


func _save_named() -> void:
	_pending_save = {"name": %PresetName.text.strip_edges(), "id": ""}
	var result: Dictionary = chain.save_preset(_pending_save.name)
	if result.has("needs_overwrite"):
		_pending_save.id = str(result.needs_overwrite)
		%Overwrite.popup_centered()
	else: _saved(result)


func _commit_save() -> void:
	_saved(chain.save_preset(str(_pending_save.name), str(_pending_save.id)))


func _saved(result: Dictionary) -> void:
	_handle_result(result)
	if bool(result.get("ok", false)):
		_pending_save.clear()
		_storage_status = ""
		_refresh_presets()
		if _after_save: _finish_transition()
		_after_save = false
	_refresh()


func _open_file(exporting: bool) -> void:
	if chain == null: return
	%PresetFile.file_mode = FileDialog.FILE_MODE_SAVE_FILE if exporting else FileDialog.FILE_MODE_OPEN_FILE
	%PresetFile.title = tr("导出效果器预设") if exporting else tr("导入效果器预设")
	%PresetFile.current_file = "gugu-groove-effects.json" if exporting else ""
	_native_open = true
	%PresetFile.popup_centered_ratio(0.65)


func _file_selected(path: String) -> void:
	_native_open = false
	if %PresetFile.file_mode == FileDialog.FILE_MODE_SAVE_FILE:
		_handle_result(chain.export_preset(path))
	else: _request_transition("import", path)


func _handle_result(result: Dictionary) -> void:
	_local_status = "" if bool(result.get("ok", false)) else str(result.get("error", "无法保存效果器预设。"))
	_show_status()


func _show_status() -> void:
	if not is_node_ready(): return
	var message := _local_status if not _local_status.is_empty() else (_storage_status if not _storage_status.is_empty() else _external_status)
	var text := tr(message)
	if message == "最多添加 %d 个踏板": text = Locale.render(text, Chain.MAX_PEDALS)
	elif not _local_status.is_empty() or not _storage_status.is_empty():
		text = Locale.issue(text, "EFFECTS_PRESET")
	for label: Label in [%Status, %AmpStatus, %EqStatus]:
		label.text = text
		label.tooltip_text = text


func _notification(what: int) -> void:
	if is_node_ready() and what in [NOTIFICATION_TRANSLATION_CHANGED, NOTIFICATION_THEME_CHANGED]:
		_translate()


func _translate() -> void:
	for i in STAGES.size(): %Stages.set_tab_title(i, tr(STAGES[i]))
	for button: Button in [%Save, %SaveAs, %Import, %Export]:
		button.text = tr({"Save": "保存", "SaveAs": "另存为", "Import": "导入", "Export": "导出"}[str(button.name)])
	%Bypass.text = tr("旁通")
	%Bypass.tooltip_text = tr("跳过整条效果器链")
	for button: Button in [%InspectorEnabled, %AmpEnabled, %EqEnabled]:
		button.text = tr("启用")
		button.tooltip_text = tr("开关效果器")
	%Empty.text = tr("audio_lab.drop_effect")
	%Preset.tooltip_text = tr("选择预设")
	%Unsaved.title = tr("未保存的修改")
	%Unsaved.dialog_text = tr("要先保存当前效果器链吗？")
	%Unsaved.get_ok_button().text = tr("保存")
	%Unsaved.get_cancel_button().text = tr("取消")
	if is_instance_valid(_discard): _discard.text = tr("不保存")
	%SaveName.title = tr("另存为预设")
	%SaveName.get_ok_button().text = tr("保存")
	%SaveName.get_cancel_button().text = tr("取消")
	%PresetName.placeholder_text = tr("预设名称")
	%Overwrite.title = tr("覆盖预设？")
	%Overwrite.dialog_text = tr("保存会覆盖这个预设。")
	%Overwrite.get_ok_button().text = tr("覆盖")
	%Overwrite.get_cancel_button().text = tr("取消")
	%PresetFile.title = tr("导出效果器预设" if %PresetFile.file_mode == FileDialog.FILE_MODE_SAVE_FILE else "导入效果器预设")
	%PresetFile.filters = PackedStringArray(["*.json ; " + tr("Gugu Groove 效果器预设")])
	var font_size := maxi(16, roundi(get_theme_font_size("font_size", "ChordLabel") * 0.9))
	%Preset.custom_minimum_size.x = ceilf(font_size * 12.0)
	%Dirty.custom_minimum_size.x = ceilf(%Dirty.get_theme_font("font").get_string_size("●", HORIZONTAL_ALIGNMENT_LEFT, -1, %Dirty.get_theme_font_size("font_size")).x)
	for parameters: Control in [%AmpParameters, %EqParameters]: parameters.get_parent().custom_minimum_size.x = maxf(300.0, ceilf(font_size * 14.0))
	%InspectorPane.add_theme_stylebox_override("panel", get_theme_stylebox("panel", "EffectsInspector"))
	_fit_inspector()
	for control in [%Preset, %Bypass, %InspectorEnabled, %AmpEnabled, %EqEnabled, %Status, %AmpStatus, %EqStatus, %Empty]:
		if control.get_theme_font_size("font_size") != font_size: control.add_theme_font_size_override("font_size", font_size)
	for label: Label in [%Status, %AmpStatus, %EqStatus]:
		label.custom_minimum_size.y = maxf(28.0, ceilf(label.get_theme_font("font").get_height(font_size)) + 4.0)
	if %Stages.get_tab_bar().get_theme_font_size("font_size") != font_size: %Stages.get_tab_bar().add_theme_font_size_override("font_size", font_size)
	if chain != null:
		_refresh_presets()
	_show_status()
