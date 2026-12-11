extends Control
## Fit the full preparation form without scrolling the sheet or clipping controls.

@onready var body: VBoxContainer = $Body
@onready var song_title: Label = $Body/Info/TitleRow/Title
@onready var best_result: Label = $Body/Info/TitleRow/BestResult
var _fit_pending := false


func _ready() -> void:
	resized.connect(_queue_fit)
	visibility_changed.connect(_queue_fit)
	body.minimum_size_changed.connect(_queue_fit)
	song_title.theme_changed.connect(_queue_fit)
	_queue_fit()


func _queue_fit() -> void:
	if _fit_pending or not is_visible_in_tree(): return
	_fit_pending = true
	_fit_form.call_deferred()


func _fit_form() -> void:
	_fit_pending = false
	if not is_visible_in_tree(): return
	# The title reserves two lines. Center the percentage within its first line.
	var title_font := song_title.get_theme_font("font")
	best_result.custom_minimum_size.y = ceilf(title_font.get_height(song_title.get_theme_font_size("font_size")))
	var available := size.max(Vector2.ONE)
	var minimum := body.get_combined_minimum_size().max(Vector2.ONE)
	# Keep layout width stable while fitting height, so the loop controls
	# never alternate between wrapping and unwrapping during resize.
	var width := maxf(available.x, minimum.x)
	var fit := minf(available.x / width, available.y / minimum.y)
	body.scale = Vector2.ONE * fit
	body.size = Vector2(width, available.y / fit)
