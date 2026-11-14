class_name GuitarSettingsPage
extends VBoxContainer
## Pages and controls are authored in the scene; this script only selects them.
signal section_changed(id: String)

const SECTIONS := ["audio", "gameplay", "appearance", "advanced", "about"]
const TITLES := ["声音与设备", "游戏", "界面", "高级", "关于"]
const PRIMARY := {"audio": "Capture", "gameplay": "NotationMode", "appearance": "Language", "advanced": "RecordSwitch"}
var _section := "audio"

@onready var _pages: TabContainer = %Pages


func _ready() -> void:
	_pages.tab_changed.connect(_on_tab_changed)
	_pages.theme_changed.connect(_sync_tab_theme.call_deferred)
	_pages.get_tab_bar().auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	_pages.current_tab = SECTIONS.find(_section)
	_sync_tab_theme()
	refresh_translation()


func _notification(what: int) -> void:
	if what == NOTIFICATION_TRANSLATION_CHANGED and is_node_ready(): refresh_translation()


func select_section(id: String) -> void:
	var index := SECTIONS.find(id)
	if index < 0: return
	if not is_node_ready():
		_section = id
		return
	_pages.current_tab = index


func current_section() -> String:
	return _section


func primary_control() -> Control:
	if not is_node_ready() or not is_visible_in_tree(): return null
	if PRIMARY.has(_section):
		var control: Control = get_node("%" + str(PRIMARY[_section]))
		if control.is_visible_in_tree() and control.focus_mode != Control.FOCUS_NONE \
				and (not control is BaseButton or not control.disabled): return control
		if _section == "audio" and %RefreshInputs.is_visible_in_tree() and not %RefreshInputs.disabled:
			return %RefreshInputs
	return _pages.get_tab_bar()


func refresh_translation() -> void:
	_translate(self)
	if is_node_ready():
		for index in range(TITLES.size()): _pages.set_tab_title(index, tr(TITLES[index]))
		_sync_tab_theme()


func _translate(node: Node) -> void:
	for property: String in ["text", "placeholder_text", "tooltip_text"]:
		var key := "i18n_" + property
		if not node.has_meta(key): continue
		var entry: Dictionary = node.get_meta(key)
		var translated := tr(str(entry["source"]))
		if entry.get("values") != null: translated = translated % entry["values"]
		node.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		if node.get(property) != translated: node.set(property, translated)
	if node is OptionButton and node.has_meta("i18n_items"):
		var entries: Dictionary = node.get_meta("i18n_items")
		for index: int in entries:
			if index < 0 or index >= node.item_count: continue
			var entry: Dictionary = entries[index]
			var translated := tr(str(entry["source"]))
			if entry.get("values") != null: translated = translated % entry["values"]
			if node.get_item_text(index) != translated: node.set_item_text(index, translated)
	for child in node.get_children(): _translate(child)


func _sync_tab_theme() -> void:
	if not is_node_ready(): return
	var bar := _pages.get_tab_bar()
	var font_size := _pages.get_theme_font_size("font_size")
	if bar.get_theme_font_size("font_size") != font_size:
		bar.add_theme_font_size_override("font_size", font_size)
	# Match the Audio Lab tabs using the same live theme resources.
	var states := {"tab_selected": "pressed", "tab_unselected": "normal",
		"tab_hovered": "hover", "tab_disabled": "disabled", "tab_focus": "focus"}
	for target in [_pages, bar]:
		for state: String in states:
			var style := _pages.get_theme_stylebox(states[state], "SettingsButton")
			if target.get_theme_stylebox(state) != style:
				target.add_theme_stylebox_override(state, style)
		for color_name: String in ["font_selected_color", "font_unselected_color", "font_hovered_color"]:
			var color := _pages.get_theme_color("font_color", "Label")
			if target.get_theme_color(color_name) != color:
				target.add_theme_color_override(color_name, color)


func _on_tab_changed(index: int) -> void:
	var next: String = SECTIONS[index]
	var changed := next != _section
	_section = next
	if changed: section_changed.emit(_section)
