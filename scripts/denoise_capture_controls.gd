extends VBoxContainer
## Requests a real DSP sample capture; the native processor owns its duration.
var _chain: RefCounted
var _selected_id := ""
var _capture_available := false


func _ready() -> void:
	%Capture.pressed.connect(func():
		if _chain != null and not %Capture.disabled:
			_chain.capture_denoise_profile(_selected_id))
	%Adaptive.toggled.connect(func(enabled: bool):
		if _chain != null: _chain.set_parameter(_selected_id, "adaptive", 1.0 if enabled else 0.0))
	_translate()
	_refresh()


func bind_chain(model: RefCounted) -> void:
	if _chain != null and _chain.changed.is_connected(_refresh): _chain.changed.disconnect(_refresh)
	_chain = model
	if _chain != null: _chain.changed.connect(_refresh)
	_refresh()


func set_selected_effect(id: String) -> void:
	_selected_id = id
	_refresh()


func set_capture_available(available: bool) -> void:
	if _capture_available == available: return
	_capture_available = available
	_refresh()


func _refresh() -> void:
	if not is_node_ready(): return
	var node: Dictionary = _chain.get_node(_selected_id) if _chain != null else {}
	var selected := not node.is_empty() and str(node.get("type", "")) == "denoise"
	%Capture.disabled = not (selected and _capture_available and bool(node.get("enabled", false)) and not bool(_chain.state.bypass))
	%Adaptive.disabled = not selected
	%Adaptive.set_pressed_no_signal(selected and float(node.get("params", {}).get("adaptive", 0)) >= 0.5)


func _notification(what: int) -> void:
	if is_node_ready() and what in [NOTIFICATION_TRANSLATION_CHANGED, NOTIFICATION_THEME_CHANGED]: _translate()


func _translate() -> void:
	%Capture.text = tr("采集底噪（2秒）")
	%Capture.tooltip_text = tr("保持安静 2 秒，采集噪声特征；采集时不要弹奏。")
	%Adaptive.text = tr("自动跟踪底噪")
	%Adaptive.tooltip_text = tr("只在接近已采底噪的安静片段更新。需要先采集底噪；突增的噪声请重新采集。")
	%Hint.text = tr("先采集底噪，再开始弹奏。")
	var font_size := maxi(14, roundi(get_theme_font_size("font_size", "ChordLabel") * 0.8))
	for control: Control in [%Capture, %Adaptive, %Hint]:
		if control.get_theme_font_size("font_size") != font_size: control.add_theme_font_size_override("font_size", font_size)
