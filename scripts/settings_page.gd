class_name GuitarSettingsPage
extends VBoxContainer
## Pages and controls are authored in the scene; this script only selects them.
signal section_changed(id: String)
signal section_preference_changed(id: String)

const UIMessages = preload("res://scripts/ui_messages.gd")
const Locale = preload("res://scripts/ui_locale.gd")
const SECTIONS := ["general", "audio", "gameplay", "advanced", "about"]
const TITLES := ["通用", "音频设备", "游戏", "高级", "关于"]
const PRIMARY := {"general": "Language", "audio": "Capture",
	"gameplay": "NotationMode", "advanced": "RecordSwitch"}
var _section := "general"
var _selecting_section := false

@onready var _pages: TabContainer = %Pages


class FieldSurface extends Node2D:
	@onready var row: Control = get_parent()

	func _ready() -> void:
		show_behind_parent = true
		row.theme_changed.connect(queue_redraw)
		row.item_rect_changed.connect(queue_redraw)
		for field in row.get_children():
			if field is Control: field.item_rect_changed.connect(queue_redraw)

	func _draw() -> void:
		if row is Label:
			if row.has_theme_color("rule", "RehearsalSettings"):
				var requested := row.get_theme_constant("rule_length", "RehearsalSettings")
				var length := minf(requested, row.size.x) if requested > 0 else row.size.x
				var start := Vector2(0, row.size.y + 3.0)
				var color := row.get_theme_color("rule", "RehearsalSettings")
				if requested > 0:
					draw_polyline_colors(PackedVector2Array([start, start + Vector2(length * 0.66, 0), start + Vector2(length, 0)]),
						PackedColorArray([color.lightened(0.74), color, Color(color, 0.0)]), 2.1, true)
				else:
					draw_line(start, start + Vector2(length, 0), color, 1.2, true)
			return
		if row.has_theme_color("row_rule", "RehearsalSettings") and row is HBoxContainer:
			var fields := row.get_parent() as VBoxContainer
			if fields != null and row.get_index() < fields.get_child_count() - 1:
				var y := row.size.y + fields.get_theme_constant("separation") * 0.5
				draw_line(Vector2(0, y), Vector2(row.size.x, y), row.get_theme_color("row_rule", "RehearsalSettings"), 0.9, true)
		if row.has_theme_stylebox("panel", "SettingsRow"):
			var width := 0.0
			if row is CheckBox:
				width = row.get_combined_minimum_size().x
			else:
				for sibling in row.get_parent().get_children():
					for field in sibling.get_children():
						if field is Control and field.visible: width = maxf(width, field.position.x + field.size.x)
			if width > 0.0:
				var strip := Rect2(Vector2.ZERO, Vector2(width, row.size.y)).grow_individual(8.0, 1.5, 8.0, 1.5)
				draw_style_box(row.get_theme_stylebox("panel", "SettingsRow"), strip)
		if row.has_theme_stylebox("panel", "SettingsCaption") and row.get_child_count() > 0:
			var caption := row.get_child(0) as Label
			if caption != null:
				var label_rect := Rect2(caption.position, caption.size).grow_individual(6.0, 4.0, 6.0, 4.0)
				draw_style_box(row.get_theme_stylebox("panel", "SettingsCaption"), label_rect)


func _ready() -> void:
	%ThemeActions.resized.connect(func() -> void:
		%BackgroundVideoCaption.custom_minimum_size.y = %ThemeActions.size.y)
	_pages.tab_changed.connect(_on_tab_changed)
	_pages.theme_changed.connect(_sync_tab_theme.call_deferred)
	_pages.get_tab_bar().auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	_pages.current_tab = SECTIONS.find(_section)
	_sync_tab_theme()
	refresh_translation()
	# The controls supply preferences at startup. Only their painted row
	# backgrounds and separator lines can wait for the first visit.
	for page: Control in _pages.get_children():
		if page.is_visible_in_tree():
			_add_field_surfaces(page)
		else:
			page.visibility_changed.connect(_add_field_surfaces.bind(page), CONNECT_ONE_SHOT)


func _add_field_surfaces(page: Control) -> void:
	for fields in page.find_children("*", "VBoxContainer"):
		if fields.get_meta("settings_aligned_rows", false):
			for field in fields.get_children(): field.add_child(FieldSurface.new(), false, Node.INTERNAL_MODE_BACK)
	for label in page.find_children("Heading", "Label"):
		label.add_child(FieldSurface.new(), false, Node.INTERNAL_MODE_BACK)
	if page.name == &"gameplay":
		$Pages/gameplay/Content/Metronome/Body/MetronomeSwitch.add_child(FieldSurface.new(), false, Node.INTERNAL_MODE_BACK)


func _notification(what: int) -> void:
	if what == NOTIFICATION_TRANSLATION_CHANGED and is_node_ready(): refresh_translation()


func select_section(id: String) -> void:
	var index := SECTIONS.find(id)
	if index < 0: return
	if not is_node_ready():
		_section = id
		return
	_selecting_section = true
	_pages.current_tab = index
	_selecting_section = false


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


func align_fields() -> void:
	if has_theme_color("accent_ink", "RehearsalSettings"):
		var accent_ink := get_theme_color("accent_ink", "RehearsalSettings")
		for label in find_children("*", "Label"):
			if label.get_meta("ui_color_role", "") == "accent":
				label.add_theme_color_override("font_color", accent_ink)
	if has_theme_color("heading_ink", "RehearsalSettings"):
		for label in find_children("Heading", "Label"):
			label.add_theme_color_override("font_color", get_theme_color("heading_ink", "RehearsalSettings"))
	var rows := %VolumeRows.get_children()
	for label: Label in [%NotationWidthValue, %NotationHeightValue]:
		label.custom_minimum_size.x = ceilf(label.get_theme_font("font").get_string_size(
			Locale.percent(100), HORIZONTAL_ALIGNMENT_LEFT, -1, label.get_theme_font_size("font_size")).x)
	for row in rows:
		var slider: HSlider = row.get_node("Level")
		slider.custom_minimum_size.x = 260.0
		slider.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		var value: Label = row.get_node("Value")
		value.custom_minimum_size.x = ceilf(value.get_theme_font("font").get_string_size(
			Locale.percent(100), HORIZONTAL_ALIGNMENT_LEFT, -1, value.get_theme_font_size("font_size")).x)
	for fields in find_children("*", "VBoxContainer"):
		if fields.get_meta("settings_aligned_rows", false):
			if fields == %NotationSelectors or fields == %SpectrumControls: continue
			var aligned := fields.get_children()
			if fields == %NotationDetails:
				aligned.append_array(%NotationSelectors.get_children())
				aligned.append_array(%SpectrumControls.get_children())
			_align_captions(aligned)


func _align_captions(rows: Array[Node]) -> void:
	var width := 0.0
	for row in rows:
		var caption: Label = row.get_child(0)
		width = maxf(width, caption.get_minimum_size().x)
	for row in rows:
		var caption: Label = row.get_child(0)
		caption.custom_minimum_size.x = width
		if has_theme_color("font_color", "SettingsCaption"):
			caption.add_theme_color_override("font_color", get_theme_color("font_color", "SettingsCaption"))
		elif not caption.has_meta("ui_color_role"):
			caption.remove_theme_color_override("font_color")


func refresh_translation() -> void:
	UIMessages.refresh_tree(self)
	if is_node_ready():
		for index in range(TITLES.size()): _pages.set_tab_title(index, tr(TITLES[index]))
		_sync_tab_theme()


func _sync_tab_theme() -> void:
	if not is_node_ready(): return
	var bar := _pages.get_tab_bar()
	var font_size := _pages.get_theme_font_size("font_size")
	if bar.get_theme_font_size("font_size") != font_size:
		bar.add_theme_font_size_override("font_size", font_size)
	# Match the Audio Lab tabs using the same live theme resources.
	var states := {"tab_selected": "pressed", "tab_unselected": "normal",
		"tab_hovered": "hover", "tab_disabled": "disabled", "tab_focus": "focus"}
	var ink_states := {"selected": "font_pressed_color", "unselected": "font_color",
		"hovered": "font_hover_color", "disabled": "font_disabled_color"}
	var resource := "SettingsTab" if has_theme_stylebox("normal", "SettingsTab") else "SettingsButton"
	for target in [_pages, bar]:
		for state: String in states:
			var style := _pages.get_theme_stylebox(states[state], resource)
			if target.get_theme_stylebox(state) != style:
				target.add_theme_stylebox_override(state, style)
		for state: String in ink_states:
			var color := _pages.get_theme_color("font_color", "Label")
			if resource == "SettingsTab":
				color = _pages.get_theme_color(ink_states[state], resource)
			elif state == "disabled":
				color = _pages.get_theme_color("font_disabled_color", "Button")
			for prefix in ["font_", "icon_"]:
				var color_name: String = prefix + state + "_color"
				if target.get_theme_color(color_name) != color:
					target.add_theme_color_override(color_name, color)


func _on_tab_changed(index: int) -> void:
	var next: String = SECTIONS[index]
	var changed := next != _section
	_section = next
	if changed:
		section_changed.emit(_section)
		if not _selecting_section: section_preference_changed.emit(_section)
