extends Control
## Keep the pause card centred at its natural height. With large type or an
## expanded bar range, the content scrolls inside the screen's safe margins.

@onready var body: ScrollContainer = %BodyScroll
@onready var columns: HBoxContainer = %Columns


func _ready() -> void:
	resized.connect(_fit_height)
	columns.minimum_size_changed.connect(_fit_height)
	visibility_changed.connect(_fit_height)
	_fit_height()


func _fit_height() -> void:
	var margins: Vector2 = %Panel.get_theme_stylebox("panel").get_minimum_size()
	body.custom_minimum_size.y = minf(columns.get_combined_minimum_size().y, maxf(1.0, size.y - margins.y - 32.0))
