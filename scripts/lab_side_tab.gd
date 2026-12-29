extends Button
## Upright CJK title or rotated Latin title, with a native button hit target.
const RehearsalStyle = preload("res://scripts/ui_rehearsal_style.gd")

@export var page: Control
@export var caption_key := ""
@onready var caption: Label = $Caption
@onready var tabs: TabContainer = page.get_parent() as TabContainer if page else null


func _ready() -> void:
	# An entry that opens a separate workspace has a caption but no local page.
	if tabs:
		pressed.connect(func(): tabs.current_tab = tabs.get_tab_idx_from_control(page))
		tabs.tab_changed.connect(_sync_selection)
		_sync_selection(tabs.current_tab)
	draw.connect(_sync_caption_ink)
	resized.connect(_place_caption)
	_update_title()


func _sync_selection(index: int) -> void:
	var selected := index == tabs.get_tab_idx_from_control(page)
	set_pressed_no_signal(selected)
	var scroll := get_parent().get_parent() as ScrollContainer
	if selected and scroll != null: scroll.ensure_control_visible.call_deferred(self)


func _notification(what: int) -> void:
	if what in [NOTIFICATION_TRANSLATION_CHANGED, NOTIFICATION_THEME_CHANGED] and is_node_ready():
		_update_title()


func _update_title() -> void:
	var title := tr(caption_key if not caption_key.is_empty() else str(page.name))
	accessibility_name = title
	tooltip_text = title
	var locale := TranslationServer.get_locale().get_slice("_", 0)
	var upright := locale in ["zh", "ja"]
	caption.text = "\n".join(title.split("")) if upright else title
	caption.rotation = 0.0 if upright else PI * 0.5
	var text_size := caption.get_combined_minimum_size()
	if not upright: text_size = Vector2(text_size.y, text_size.x)
	custom_minimum_size = text_size.ceil() + Vector2(12, 12)
	_place_caption()
	_sync_caption_ink()


func _sync_caption_ink() -> void:
	var plate := get_theme_stylebox("normal") as RehearsalStyle.Surface
	if plate == null or plate.style_id != "pedalboard":
		if caption.has_theme_color_override("font_color"): caption.remove_theme_color_override("font_color")
		return
	var role := "font_focus_color" if has_focus() else "font_color"
	match get_draw_mode():
		DRAW_HOVER: role = "font_hover_color"
		DRAW_PRESSED: role = "font_pressed_color"
		DRAW_HOVER_PRESSED: role = "font_hover_pressed_color"
		DRAW_DISABLED: role = "font_disabled_color"
	var ink := get_theme_color(role)
	if caption.get_theme_color("font_color") != ink: caption.add_theme_color_override("font_color", ink)


func _place_caption() -> void:
	var upright := is_zero_approx(caption.rotation)
	caption.position = Vector2.ZERO if upright else Vector2(size.x, 0)
	caption.size = size if upright else Vector2(size.y, size.x)
