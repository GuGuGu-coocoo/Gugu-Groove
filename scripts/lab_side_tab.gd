extends Button
## Vertical Chinese title or rotated English title, with a native button hit target.
@export var page: Control
@export var caption_key := ""
@onready var caption: Label = $Caption
@onready var tabs := page.get_parent() as TabContainer


func _ready() -> void:
	pressed.connect(func(): tabs.current_tab = tabs.get_tab_idx_from_control(page))
	tabs.tab_changed.connect(_sync_selection)
	_sync_selection(tabs.current_tab)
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
	var upright := TranslationServer.get_locale().begins_with("zh")
	caption.text = "\n".join(title.split("")) if upright else title
	caption.rotation = 0.0 if upright else PI * 0.5
	var text_size := caption.get_combined_minimum_size()
	if not upright: text_size = Vector2(text_size.y, text_size.x)
	custom_minimum_size = text_size.ceil() + Vector2(12, 12)
	_place_caption()


func _place_caption() -> void:
	var upright := is_zero_approx(caption.rotation)
	caption.position = Vector2.ZERO if upright else Vector2(size.x, 0)
	caption.size = size if upright else Vector2(size.y, size.x)
