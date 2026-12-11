extends RefCounted
## Keep failures structured when a background import outlives a language choice.
const Locale = preload("res://scripts/ui_locale.gd")


static func failure(code: String, key: String, values: Variant = null) -> Dictionary:
	return {"ok": false, "title": "", "tracks": [], "error": Locale.message(key, values),
		"issue": {"code": code, "key": key, "values": values}}


static func describe(issue: Dictionary, fallback := "", include_code := true) -> String:
	if issue.is_empty(): return fallback
	var text := Locale.message(issue.key, issue.get("values"))
	if issue.has("track"):
		text = Locale.message("音轨 %d：%s", [issue.track, text])
	if include_code: text = Locale.issue(text, issue.code)
	return text
