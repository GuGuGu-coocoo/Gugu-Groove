extends RefCounted
## Rename a displayed title without moving the score, breaking relative paths
## or changing its record identity. The caller serializes writes with ordering.

const Metadata := preload("res://scripts/song_metadata.gd")
const Locale := preload("res://scripts/ui_locale.gd")


static func encode(data: Dictionary, title: String, locale: String, collection: bool) -> String:
	data["title"] = title
	# An authored translation takes precedence over title. Change the displayed
	# language only, retaining other titles, credits and every custom property.
	var translations: Variant = data.get("translations")
	if translations is Dictionary and not translations.is_empty():
		var tag := _title_tag(translations, locale)
		if not translations.get(tag) is Dictionary: translations[tag] = {}
		translations[tag]["title"] = title
	if collection: return JSON.stringify(data, "  ", false, true) + "\n"
	return Metadata.encode(data)


static func _title_tag(translations: Dictionary, locale: String) -> String:
	var normalized := locale.replace("-", "_").to_lower()
	for key: String in translations:
		if key.replace("-", "_").to_lower() == normalized: return key
	return Locale.resolve(locale)
