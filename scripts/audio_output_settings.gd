class_name GuitarAudioOutputSettings
extends VBoxContainer
## App-local output routing. The native guitar input and system default stay untouched.

signal preference_changed(device: String)
signal devices_refreshed
signal problem(message: String)

const DEFAULT_DEVICE := "Default"

class SystemOutput extends RefCounted:
	func output_devices() -> PackedStringArray:
		return AudioServer.get_output_device_list()

	func output_device() -> String:
		return AudioServer.output_device

	func select_output(device: String) -> void:
		AudioServer.output_device = device


@export var settings_store_path := "user://app_settings.cfg"
## Share Main's live ConfigFile so a later interface save retains this preference.
var settings_config: ConfigFile
var backend: RefCounted = SystemOutput.new()
var preferred_device := DEFAULT_DEVICE
var active_device := DEFAULT_DEVICE
var _devices := PackedStringArray()
var _save_failed := false
var _load_failed := false

@onready var device_select: OptionButton = %DeviceSelect
@onready var refresh_button: Button = %RefreshButton
@onready var status_label: Label = %StatusLabel


func _ready() -> void:
	device_select.item_selected.connect(_on_device_selected)
	refresh_button.pressed.connect(refresh_devices)
	visibility_changed.connect(_on_visibility_changed)
	%RefreshTimer.timeout.connect(refresh_devices)
	device_select.get_popup().auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	_load_preference()
	refresh_devices()


func _notification(what: int) -> void:
	if what == NOTIFICATION_TRANSLATION_CHANGED and is_node_ready(): refresh_translation()


func _load_preference() -> void:
	var config := settings_config if settings_config != null else ConfigFile.new()
	if settings_config == null:
		var result := config.load(settings_store_path)
		_load_failed = result not in [OK, ERR_FILE_NOT_FOUND]
	var saved: Variant = config.get_value("audio", "output_device", DEFAULT_DEVICE)
	preferred_device = saved if saved is String and not saved.is_empty() else DEFAULT_DEVICE


func refresh_devices() -> void:
	var available: PackedStringArray = backend.output_devices()
	var next := PackedStringArray([DEFAULT_DEVICE])
	for device in available:
		if not device.is_empty() and not next.has(device): next.append(device)
	if next != _devices:
		_devices = next
		device_select.clear()
		for device in _devices:
			device_select.add_item("")
			device_select.set_item_metadata(device_select.item_count - 1, device)
	var requested := preferred_device if _devices.has(preferred_device) else DEFAULT_DEVICE
	if backend.output_device() != requested: backend.select_output(requested)
	active_device = backend.output_device()
	if active_device != requested:
		backend.select_output(DEFAULT_DEVICE)
		active_device = backend.output_device()
	if not _devices.has(active_device):
		backend.select_output(DEFAULT_DEVICE)
		active_device = DEFAULT_DEVICE
	device_select.select(_devices.find(active_device))
	device_select.disabled = _devices.size() <= 1
	refresh_translation()
	devices_refreshed.emit()


func choose_device(device: String) -> bool:
	if not _devices.has(device): return false
	preferred_device = device
	_save_preference()
	refresh_devices()
	preference_changed.emit(preferred_device)
	return active_device == device


func _on_device_selected(index: int) -> void:
	choose_device(str(device_select.get_item_metadata(index)))


func _save_preference() -> void:
	# Reload other sections before writing; never replace preferences owned by Main.
	var config := ConfigFile.new()
	var result := config.load(settings_store_path)
	_save_failed = result not in [OK, ERR_FILE_NOT_FOUND]
	if not _save_failed:
		config.set_value("audio", "output_device", preferred_device)
		_save_failed = config.save(settings_store_path) != OK
	if settings_config != null: settings_config.set_value("audio", "output_device", preferred_device)
	_load_failed = false
	if _save_failed: problem.emit(tr("输出设备已切换，但设置保存失败。"))


func refresh_translation() -> void:
	_set_text(%Heading, "声音输出设备")
	_set_text(refresh_button, "刷新输出设备")
	var items := {}
	for index in range(device_select.item_count):
		var device := str(device_select.get_item_metadata(index))
		var source := "系统默认输出" if device == DEFAULT_DEVICE else device
		device_select.set_item_text(index, tr(source) if device == DEFAULT_DEVICE else source)
		# The parent translation pass translates only the default label, never names.
		if device == DEFAULT_DEVICE: items[index] = {"source": source, "values": null}
	device_select.set_meta("i18n_items", items)
	device_select.tooltip_text = tr("系统默认输出") if active_device == DEFAULT_DEVICE else active_device
	if _save_failed:
		_set_text(status_label, "输出设备已切换，但设置保存失败。")
	elif _load_failed:
		_set_text(status_label, "无法读取输出设备设置，暂用系统默认。")
	elif preferred_device != active_device:
		var source := "所选输出设备不可用，暂用系统默认：%s" if not _devices.has(preferred_device) else "无法使用所选输出设备，暂用系统默认：%s"
		_set_text(status_label, source, preferred_device)
	else:
		_set_text(status_label, "")
	status_label.visible = not status_label.text.is_empty()
	_fit_device_width()


func _set_text(node: Control, source: String, values: Variant = null) -> void:
	node.set_meta("i18n_text", {"source": source, "values": values})
	node.set("text", tr(source) % values if values != null else tr(source))


func _fit_device_width() -> void:
	var font := device_select.get_theme_font("font")
	var font_size := device_select.get_theme_font_size("font_size")
	var width := 0.0
	for index in range(device_select.item_count):
		width = maxf(width, font.get_string_size(device_select.get_item_text(index), HORIZONTAL_ALIGNMENT_LEFT, -1, font_size).x)
	var padding := device_select.get_theme_stylebox("normal").get_minimum_size().x
	if device_select.has_theme_icon("arrow"): padding += device_select.get_theme_icon("arrow").get_width() * 2
	device_select.custom_minimum_size.x = minf(420.0, width + padding + 12.0)


func _on_visibility_changed() -> void:
	if is_node_ready() and is_visible_in_tree(): refresh_devices()
