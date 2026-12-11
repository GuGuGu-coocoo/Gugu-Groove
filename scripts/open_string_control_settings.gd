extends PanelContainer
## Displays which pages accept open-string menu actions.
signal pages_changed(enabled_pages: Dictionary)

const UIMessages = preload("res://scripts/ui_messages.gd")
const PAGE_IDS := [
	"home", "songs", "song_detail", "settings", "calibration_setup",
	"pause", "results", "exit_confirmation", "onboarding",
]

@onready var _select_all: CheckBox = $Body/SelectAll
var _page_buttons: Array[CheckBox] = []
var _mixed_selection := false


func _ready() -> void:
	_select_all.toggled.connect(_select_all_pages)
	_select_all.draw.connect(_draw_mixed_mark)
	for page: String in PAGE_IDS:
		var check: CheckBox = $Body/Pages.get_node(page)
		_page_buttons.append(check)
		check.toggled.connect(_page_toggled)
	_update_master()


func set_enabled_pages(pages: Dictionary) -> void:
	for check in _page_buttons:
		check.set_pressed_no_signal(bool(pages.get(str(check.name), true)))
	_update_master()


func _select_all_pages(enabled: bool) -> void:
	for check in _page_buttons:
		check.set_pressed_no_signal(enabled)
	_publish()


func _page_toggled(_enabled: bool) -> void:
	_publish()


func _publish() -> void:
	_update_master()
	var pages := {}
	for check in _page_buttons:
		pages[str(check.name)] = check.button_pressed
	pages_changed.emit(pages)


func _update_master() -> void:
	var all_enabled := _page_buttons.all(_page_is_enabled)
	_select_all.set_pressed_no_signal(all_enabled)
	_mixed_selection = not all_enabled and _page_buttons.any(_page_is_enabled)
	UIMessages.apply(_select_all, "open_strings.mixed" if _mixed_selection else "", null, "tooltip_text")
	_select_all.queue_redraw()


func _page_is_enabled(check: CheckBox) -> bool:
	return check.button_pressed


func _draw_mixed_mark() -> void:
	if not _mixed_selection: return
	# The native checkbox draws its own rim. Add the partial mark inside that icon.
	var icon := _select_all.get_theme_icon("unchecked")
	var inset := _select_all.get_theme_stylebox("normal").get_content_margin(SIDE_LEFT)
	var center_x := inset + icon.get_width() * 0.5
	if _select_all.is_layout_rtl(): center_x = _select_all.size.x - center_x
	var center := Vector2(center_x, _select_all.size.y * 0.5 + _select_all.get_theme_constant("check_v_offset"))
	var half := Vector2(icon.get_width() * 0.2, 0)
	_select_all.draw_line(center - half, center + half, _select_all.get_theme_color("font_color"), 2.0, true)
