extends HBoxContainer
signal effect_dropped(data: Dictionary, index: int)


func _can_drop_data(_position: Vector2, data: Variant) -> bool:
	return data is Dictionary and (data.has("gugu_effect_type") or data.has("gugu_effect_id"))


func _drop_data(drop_position: Vector2, data: Variant) -> void:
	var index := 0
	for card: Control in get_children():
		if card.has_meta("effect_id"):
			if drop_position.x < card.position.x + card.size.x * 0.5: break
			index += 1
	effect_dropped.emit(data, index)
