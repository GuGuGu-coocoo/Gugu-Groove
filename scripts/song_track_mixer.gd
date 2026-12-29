class_name GuitarSongTrackMixer
extends VBoxContainer

const Fader = preload("res://scripts/mixer_fader.gd")
## Both views share effective mix values. Only explicit user edits are saved.
signal mix_changed(track_id: String, enabled: bool, volume: float)
signal mix_edited(changes: Dictionary)
signal linked_tracks_changed(ids: PackedStringArray)
signal preview_requested(track_id: String, volume: float)
signal mix_preview_requested
signal preview_stop_requested

const Row = preload("res://scenes/song_track_mixer_row.tscn")
const CompactRow = preload("res://scenes/song_track_mixer_compact_row.tscn")
const Instruments = preload("res://scripts/midi_instruments.gd")
const SongMix = preload("res://scripts/song_mix.gd")
const AudioVolume = preload("res://scripts/audio_volume.gd")
const FLAT_IDLE := Color(0.72, 0.68, 0.61, 0.9)
const FLAT_BRIGHT := Color(1.0, 0.92, 0.78, 1.0)
@export var compact := false
var _rows: Dictionary = {}
var _mix: Dictionary = {}
var _linked: Dictionary = {}
var _drag_volumes: Dictionary = {}
var _drag_track := ""
var _preview_track := ""
var _preview_available := false
var _mix_preview_active := false
var _panel_expanded := false
var _was_visible := false
var _mix_preview: Button
var _reset_all: Button
var _link_all: Button


func _ready() -> void:
	_ensure_toolbar()
	_was_visible = is_visible_in_tree()
	visibility_changed.connect(_visibility_changed)
	refresh_translation()


func _notification(what: int) -> void:
	if what == NOTIFICATION_TRANSLATION_CHANGED and is_node_ready():
		refresh_translation()


func _ensure_toolbar() -> void:
	if is_instance_valid(_reset_all): return
	var actions: HBoxContainer
	if compact:
		actions = $MixActions
	else:
		var toolbar := HFlowContainer.new()
		toolbar.name = "MixActions"
		toolbar.add_theme_constant_override("h_separation", 8)
		toolbar.add_theme_constant_override("v_separation", 4)
		add_child(toolbar)
		move_child(toolbar, 0)
		var heading := HBoxContainer.new()
		heading.add_theme_constant_override("separation", 8)
		toolbar.add_child(heading)
		var caption: Label = %Caption
		caption.reparent(heading)
		caption.size_flags_horizontal = Control.SIZE_FILL
		# Align the master audition button with each track's audition button.
		caption.custom_minimum_size.x = 298
		# Leave room for the translated toolbar to wrap in a short pause panel.
		$Scroll.custom_minimum_size.y = 68
		_mix_preview = _flat_button("MixPreview")
		heading.add_child(_mix_preview)
		_mix_preview.pressed.connect(func() -> void:
			if _mix_preview_active: preview_stop_requested.emit()
			else: mix_preview_requested.emit())
		actions = HBoxContainer.new()
		actions.add_theme_constant_override("separation", 8)
		actions.alignment = BoxContainer.ALIGNMENT_END
		actions.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		toolbar.add_child(actions)
	_reset_all = _action_button("ResetAll")
	actions.add_child(_reset_all)
	_reset_all.pressed.connect(reset_all_volumes)
	_link_all = _action_button("LinkAll")
	actions.add_child(_link_all)
	_link_all.pressed.connect(toggle_all_linked)
	_link_all.minimum_size_changed.connect(_reserve_link_width)
	_reserve_link_width()


func _action_button(node_name: String) -> Button:
	var button := Button.new()
	button.name = node_name
	button.theme_type_variation = "SettingsButton"
	button.set_meta("font_role", "caption")
	button.set_meta("layout_owned_style", true)
	button.set_meta("layout_owned_width", true)
	if compact: button.set_meta("layout_owned_height", true)
	button.custom_minimum_size = Vector2(40, 34)
	button.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	return button


func _flat_button(node_name: String, label := "") -> Button:
	var button := Button.new()
	button.name = node_name
	button.flat = true
	button.focus_mode = Control.FOCUS_NONE
	button.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	button.set_meta("layout_owned_style", true)
	button.set_meta("flat_active", false)
	button.text = label
	button.custom_minimum_size = Vector2(26, 26)
	button.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	button.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	button.add_theme_font_size_override("font_size", 20)
	for state: String in ["normal", "hover", "pressed", "hover_pressed", "disabled", "focus"]:
		button.add_theme_stylebox_override(state, StyleBoxEmpty.new())
	button.modulate = FLAT_IDLE
	button.mouse_entered.connect(func() -> void: _refresh_flat_brightness(button))
	button.mouse_exited.connect(func() -> void: _refresh_flat_brightness(button))
	button.button_down.connect(func() -> void: _refresh_flat_brightness(button))
	button.button_up.connect(func() -> void: _refresh_flat_brightness(button))
	return button


func _refresh_flat_brightness(button: Button) -> void:
	if not is_instance_valid(button): return
	var active := bool(button.get_meta("flat_active", false)) or button.is_hovered() or button.button_pressed
	button.modulate = FLAT_BRIGHT if active else FLAT_IDLE


func _set_flat_active(button: Button, active: bool) -> void:
	if not is_instance_valid(button): return
	button.set_meta("flat_active", active)
	_refresh_flat_brightness(button)


func set_tracks(tracks: Array, settings: Dictionary = {}) -> void:
	_ensure_toolbar()
	var mix := SongMix.mix_for_tracks(tracks, settings)
	if mix == _mix and _drag_track.is_empty() and tracks.size() == _rows.size():
		var matched := true
		var ids := _rows.keys()
		for index in tracks.size():
			var track: Dictionary = tracks[index]
			if str(track["id"]) != ids[index] or track != _rows[ids[index]]["track"]:
				matched = false
				break
		if matched:
			_refresh_panel_visibility()
			return
	for child in %Rows.get_children():
		child.hide()
		child.queue_free()
	_rows.clear()
	_linked.clear()
	_drag_volumes.clear()
	_drag_track = ""
	_mix = mix
	for track: Dictionary in tracks:
		var id := str(track["id"])
		var state: Dictionary = _mix[id]
		var row := (CompactRow if compact else Row).instantiate()
		%Rows.add_child(row)
		var enabled: CheckBox = row.get_node("%Enabled")
		var volume: Fader = row.get_node("%Volume")
		var value: Label = row.get_node("%Value")
		volume.bind_display(value)
		volume.reset_requested.connect(reset_track_volume.bind(id))
		var instrument: Label = row.get_node("%Instrument")
		enabled.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		enabled.text = Instruments.part_name(track)
		enabled.tooltip_text = enabled.text
		_bind_track_switch(enabled, instrument)
		var track_row: HBoxContainer = row.get_node("Track")
		var preview := _flat_button("Preview")
		preview.toggle_mode = true
		track_row.add_child(preview)
		if not compact:
			var spacer := Control.new()
			spacer.name = "TrackSpacer"
			spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			track_row.add_child(spacer)
		preview.pressed.connect(func() -> void: preview_requested.emit(id, preview_volume(id)))
		var reset := _flat_button("ResetVolume", "↺")
		volume.get_parent().add_child(reset)
		reset.pressed.connect(reset_track_volume.bind(id))
		var linked := CheckBox.new()
		linked.name = "Linked"
		linked.set_meta("font_role", "caption")
		linked.set_meta("layout_owned_width", true)
		if compact: linked.set_meta("layout_owned_height", true)
		linked.custom_minimum_size = Vector2(62 if compact else 64, 0)
		linked.size_flags_horizontal = Control.SIZE_FILL
		volume.get_parent().add_child(linked)
		linked.toggled.connect(func(on: bool) -> void:
			if on: _linked[id] = true
			else: _linked.erase(id)
			_refresh_link_all_button()
			linked_tracks_changed.emit(PackedStringArray(_linked.keys())))
		_rows[id] = {"enabled": enabled, "volume": volume, "value": value, "instrument": instrument,
			"preview": preview, "reset": reset, "linked": linked, "track": track.duplicate()}
		set_track_state(id, bool(state["enabled"]), float(state["volume"]))
		enabled.toggled.connect(func(on: bool) -> void: _apply_user_edits({id: {"enabled": on}}))
		volume.value_changed.connect(_volume_changed.bind(id))
		volume.drag_started.connect(_begin_volume_drag.bind(id))
		volume.drag_ended.connect(func(_changed: bool) -> void:
			_drag_volumes.clear()
			_drag_track = "")
	_refresh_panel_visibility()
	set_preview_available(_preview_available)
	set_preview_track(_preview_track)
	set_mix_preview_active(_mix_preview_active)
	_refresh_link_all_button()
	refresh_translation()


func _bind_track_switch(enabled: CheckBox, instrument: Label) -> void:
	# Both parts of the track label control the same checkbox. Keep the
	# neighbouring audition button independent, even for muted tracks.
	enabled.mouse_default_cursor_shape = CURSOR_POINTING_HAND
	instrument.mouse_filter = MOUSE_FILTER_PASS
	instrument.mouse_default_cursor_shape = CURSOR_POINTING_HAND
	instrument.mouse_entered.connect(func() -> void: instrument.self_modulate.a = 0.72)
	instrument.mouse_exited.connect(func() -> void: instrument.self_modulate.a = 1.0)
	instrument.gui_input.connect(func(event: InputEvent) -> void:
		if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT \
				and not event.pressed and Rect2(Vector2.ZERO, instrument.size).has_point(event.position):
			enabled.button_pressed = not enabled.button_pressed
			instrument.accept_event())


func set_panel_expanded(expanded: bool) -> void:
	_panel_expanded = expanded
	_refresh_panel_visibility()


func _refresh_panel_visibility() -> void:
	visible = not _rows.is_empty() and (not compact or _panel_expanded)


func set_track_state(id: String, enabled: bool, volume: float, last_nonzero_volume := -1.0) -> void:
	if not _rows.has(id): return
	var track: Dictionary = _rows[id]["track"]
	volume = AudioVolume.clamp_gain(track, volume)
	_mix[id]["enabled"] = enabled
	_mix[id]["volume"] = volume
	if last_nonzero_volume > 0: _mix[id]["last_nonzero_volume"] = AudioVolume.clamp_gain(track, last_nonzero_volume)
	_rows[id]["enabled"].set_pressed_no_signal(enabled)
	_rows[id].volume.set_gain(volume, AudioVolume.prepared_peak(track) >= 0.0)


func set_meter_levels(levels: Dictionary) -> void:
	for id: String in _rows:
		_rows[id].volume.set_peak(float(levels.get(id, 0.0)), not levels.is_empty())


func track_snapshot() -> Dictionary:
	return _mix.duplicate(true)


func preview_volume(id: String) -> float:
	var state: Dictionary = _mix.get(id, {})
	var track: Dictionary = _rows[id]["track"]
	var fallback := AudioVolume.default_backing_gain(track)
	var volume := float(state.get("volume", fallback))
	if volume <= 0: volume = float(state.get("last_nonzero_volume", fallback))
	return AudioVolume.clamp_gain(track, volume) if volume > 0 else fallback


func set_preview_available(available: bool) -> void:
	if _preview_available and not available and (not _preview_track.is_empty() or _mix_preview_active):
		preview_stop_requested.emit()
	_preview_available = available
	if is_instance_valid(_mix_preview): _mix_preview.disabled = not available
	for row: Dictionary in _rows.values():
		row["preview"].disabled = not available
		row.volume.configure_controls(available and AudioVolume.prepared_peak(row.track) > 0, true)


func set_preview_track(id: String) -> void:
	if not id.is_empty() and _mix_preview_active:
		_mix_preview_active = false
		if is_instance_valid(_mix_preview): _set_flat_active(_mix_preview, false)
	_preview_track = id if _rows.has(id) else ""
	for key: String in _rows:
		var button: Button = _rows[key]["preview"]
		var playing := key == _preview_track
		button.text = "■" if playing else "▶"
		button.set_pressed_no_signal(playing)
		button.disabled = not _preview_available
		button.tooltip_text = tr("停止试听" if playing else "试听此音轨")
		_set_flat_active(button, playing)


func set_mix_preview_active(active: bool) -> void:
	_mix_preview_active = active
	if active:
		_preview_track = ""
		for row: Dictionary in _rows.values(): _set_flat_active(row["preview"], false)
	_refresh_mix_preview_button()


func _refresh_mix_preview_button() -> void:
	if not is_instance_valid(_mix_preview): return
	_mix_preview.text = "■" if _mix_preview_active else "▶"
	_mix_preview.disabled = not _preview_available
	_mix_preview.tooltip_text = tr("停止试听当前混音" if _mix_preview_active else "试听当前混音")
	_set_flat_active(_mix_preview, _mix_preview_active)


func reset_track_volume(id: String) -> void:
	if not _mix.has(id): return
	_reset_volumes(_linked.keys() if _linked.has(id) else [id])


func reset_all_volumes() -> void:
	_reset_volumes(_mix.keys())


func _reset_volumes(ids: Array) -> void:
	var edits := {}
	for id: String in ids:
		var gain := AudioVolume.default_backing_gain(_rows[id]["track"])
		edits[id] = {"volume": gain, "last_nonzero_volume": gain}
	_apply_user_edits(edits, true)


func toggle_all_linked() -> void:
	set_linked_tracks(PackedStringArray() if _all_linked() else PackedStringArray(_rows.keys()))
	linked_tracks_changed.emit(PackedStringArray(_linked.keys()))


func set_linked_tracks(ids: PackedStringArray) -> void:
	_linked.clear()
	for id: String in _rows:
		var linked := id in ids
		if linked: _linked[id] = true
		_rows[id]["linked"].set_pressed_no_signal(linked)
	_refresh_link_all_button()


func _all_linked() -> bool:
	if _rows.is_empty(): return false
	for id: String in _rows:
		if not _linked.has(id): return false
	return true


func _refresh_link_all_button() -> void:
	if not is_instance_valid(_link_all): return
	var all := _all_linked()
	_link_all.text = tr("取消全选" if all else "全选联动")
	_link_all.tooltip_text = tr("取消全部音轨的联动，不改音量和开关" if all else "勾选全部音轨的联动，不改音量和开关")
	_reserve_link_width()


func _reserve_link_width() -> void:
	var font := _link_all.get_theme_font("font")
	var font_size := _link_all.get_theme_font_size("font_size")
	var width := 40.0
	for caption in [tr("全选联动"), tr("取消全选")]:
		var text_width := font.get_string_size(caption, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size).x
		width = maxf(width, text_width + _link_all.get_theme_stylebox("normal").get_minimum_size().x)
	_link_all.custom_minimum_size.x = ceilf(width)


func _begin_volume_drag(id: String) -> void:
	_drag_track = id
	_drag_volumes.clear()
	for key: String in _mix: _drag_volumes[key] = float(_mix[key]["volume"])


func _volume_changed(position: float, id: String) -> void:
	var volume := AudioVolume.gain_for_fader(position, _rows[id].volume.ceiling)
	var edits := {}
	if _linked.has(id) and _linked.size() > 1:
		var baseline := _drag_volumes if _drag_track == id else {}
		var original := float(baseline.get(id, _mix[id]["volume"]))
		if original <= 0:
			_rows[id]["volume"].set_value_no_signal(0.0)
			return
		var ratio := volume / original
		for key: String in _linked:
			var level := float(baseline.get(key, _mix[key]["volume"]))
			if level > 0: ratio = minf(ratio, _rows[key].volume.ceiling / level)
		for key: String in _linked:
			var level := float(baseline.get(key, _mix[key]["volume"]))
			edits[key] = _volume_edit(key, level * ratio)
	else:
		edits[id] = _volume_edit(id, volume)
	_apply_user_edits(edits)


func _volume_edit(id: String, volume: float) -> Dictionary:
	var edit := {"volume": volume}
	var previous := float(_mix[id]["volume"])
	if volume > 0: edit["last_nonzero_volume"] = volume
	elif previous > 0: edit["last_nonzero_volume"] = previous
	return edit


func _apply_user_edits(edits: Dictionary, resetting_volume := false) -> void:
	if edits.is_empty(): return
	for id: String in edits:
		_mix[id].merge(edits[id], true)
		var state: Dictionary = _mix[id]
		set_track_state(id, bool(state["enabled"]), float(state["volume"]))
		# A reset before PCM loads should also clear any legacy volume override.
		if resetting_volume and AudioVolume.prepared_peak(_rows[id]["track"]) < 0:
			edits[id]["use_default_volume"] = true
	# One batch lets the host persist a linked gesture without saving defaults.
	mix_edited.emit(edits.duplicate(true))
	for id: String in edits:
		mix_changed.emit(id, bool(_mix[id]["enabled"]), float(_mix[id]["volume"]))


func _visibility_changed() -> void:
	var shown := is_visible_in_tree()
	if not compact and _was_visible and not shown and (not _preview_track.is_empty() or _mix_preview_active):
		preview_stop_requested.emit()
	_was_visible = shown


func refresh_translation() -> void:
	%Caption.text = tr("伴奏音轨")
	if is_instance_valid(_reset_all):
		_reset_all.text = tr("恢复默认")
		_reset_all.tooltip_text = tr("恢复全部音轨默认音量 0 dB，保留音轨开关")
	_refresh_link_all_button()
	for row: Dictionary in _rows.values():
		row["enabled"].text = Instruments.part_name(row["track"])
		row["enabled"].tooltip_text = row["enabled"].text
		row.volume.refresh_translation()
		row["instrument"].text = Instruments.track_name(row["track"])
		row["instrument"].tooltip_text = row["instrument"].text
		row["reset"].tooltip_text = tr("恢复音量为 0 dB，保留音轨开关")
		row["linked"].text = tr("联动")
		row["linked"].tooltip_text = tr("拖动时联动音轨同步增减，−∞ dB 的音轨保持不变。重置时所有联动音轨都恢复到 0 dB。")
	set_preview_track(_preview_track)
	_refresh_mix_preview_button()
