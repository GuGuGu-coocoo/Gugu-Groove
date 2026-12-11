extends RefCounted
## Stores source templates so controls can be refreshed in place upon translation changes.

const PROPERTIES := ["text", "tooltip_text", "prefix", "title", "placeholder_text", "accessibility_name"]
const Locale = preload("res://scripts/ui_locale.gd")


static func format_message(target: Object, source: String, values: Variant = null, property := "text") -> String:
	var context := StringName(target.get_meta("caption_context", &"")) if property == "text" else &""
	var translated := String(target.tr(source, context))
	return Locale.render(translated, values)


## A new source template can have a different translated width even when its
## current caption is identical. Notify the layout owner in either case.
static func apply(target: Object, source: String, values: Variant = null, property := "text") -> bool:
	if target is Node and target.auto_translate_mode != Node.AUTO_TRANSLATE_MODE_DISABLED:
		target.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	var key := "i18n_" + property
	var previous: Dictionary = target.get_meta(key, {})
	var binding_changed: bool = previous.get("source") != source or previous.get("values") != values
	if binding_changed:
		target.set_meta(key, {"source": source, "values": values})
	var display := format_message(target, source, values, property)
	if target.get(property) == display: return binding_changed
	target.set(property, display)
	return true


static func apply_item(option: OptionButton, index: int, source: String, values: Variant = null) -> bool:
	if index < 0 or index >= option.item_count: return false
	var items: Dictionary = option.get_meta("i18n_items", {})
	var previous: Dictionary = items.get(index, {})
	if previous.get("source") != source or previous.get("values") != values:
		items[index] = {"source": source, "values": values}
		option.set_meta("i18n_items", items)
	return _render_item(option, index, source, values)


static func _render_item(option: OptionButton, index: int, source: String, values: Variant) -> bool:
	var display := format_message(option, source, values, "item_text")
	if option.get_item_text(index) == display: return false
	option.set_item_text(index, display)
	return true


static func refresh_items(option: OptionButton) -> void:
	var items: Dictionary = option.get_meta("i18n_items", {})
	for index: int in items:
		if index < 0 or index >= option.item_count: continue
		var entry: Dictionary = items[index]
		_render_item(option, index, str(entry["source"]), entry.get("values"))


static func refresh(target: Node) -> void:
	for property: String in PROPERTIES:
		var key := "i18n_" + property
		if not target.has_meta(key): continue
		var entry: Dictionary = target.get_meta(key)
		apply(target, str(entry["source"]), entry.get("values"), property)
	if target is OptionButton: refresh_items(target)


static func refresh_tree(root: Node) -> void:
	refresh(root)
	for child in root.get_children(): refresh_tree(child)
