@tool
extends Control
## Status text stays in the window's existing top margin, outside page layout.

@onready var _scroll: ScrollContainer = %Scroll
@onready var _message: Label = %Message


func _ready() -> void:
	_message.visibility_changed.connect(_sync_visibility)
	_sync_visibility()


func _sync_visibility() -> void:
	_scroll.visible = _message.visible
