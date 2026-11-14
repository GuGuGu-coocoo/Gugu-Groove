extends VBoxContainer
const Chain = preload("res://scripts/effects_chain.gd")
const Tile = preload("res://scenes/effects_library_tile.tscn")
signal pedal_added(id: String)
var chain: RefCounted


func _ready() -> void:
	visibility_changed.connect(_build_visible_tiles)
	$Scroll.resized.connect(_reflow)
	_translate()
	_build_visible_tiles()


func _build_visible_tiles() -> void:
	if not is_visible_in_tree(): return
	visibility_changed.disconnect(_build_visible_tiles)
	for child in $Scroll/Tiles.get_children(): child.queue_free()
	var catalog: Dictionary = Chain.catalog()
	for type: String in Chain.PEDAL_TYPES:
		var tile := Tile.instantiate()
		$Scroll/Tiles.add_child(tile)
		tile.configure(type, str(catalog[type].title))
		tile.chosen.connect(_add_pedal)
	_reflow.call_deferred()


func bind_chain(model: RefCounted) -> void:
	chain = model


func _add_pedal(type: String) -> void:
	if chain == null: return
	var id: String = chain.add_pedal(type)
	if id.is_empty():
		$Hint.text = tr("最多添加 %d 个踏板") % Chain.MAX_PEDALS
		$Hint.show()
	else:
		$Hint.hide()
		pedal_added.emit(id)


func _notification(what: int) -> void:
	if is_node_ready() and what in [NOTIFICATION_TRANSLATION_CHANGED, NOTIFICATION_THEME_CHANGED]:
		_translate()
		_reflow.call_deferred()


func _translate() -> void:
	$Header.text = tr("效果器")
	if $Hint.visible:
		$Hint.text = tr("最多添加 %d 个踏板") % Chain.MAX_PEDALS
	else:
		$Hint.text = tr("拖入踏板板，或双击添加")
	var font_size := maxi(16, roundi(get_theme_font_size("font_size", "ChordLabel") * 0.9))
	if $Hint.get_theme_font_size("font_size") != font_size: $Hint.add_theme_font_size_override("font_size", font_size)


func _reflow() -> void:
	var width := 122.0
	for tile: Control in $Scroll/Tiles.get_children(): width = maxf(width, tile.get_combined_minimum_size().x)
	$Scroll/Tiles.columns = maxi(1, floori(($Scroll.size.x - 12) / (width + 8.0)))
