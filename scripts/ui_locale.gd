extends RefCounted
## Presentation formatting. Files, audio messages and saved values use their original formats.

const LANGUAGES := {
	"zh_CN": "简体中文", "en": "English", "zh_TW": "繁體中文",
	"fr": "Français", "es": "Español", "ja": "日本語", "fi": "Suomi",
}
const COMMA_DECIMAL := ["fr", "es", "fi"]
static var _printf := RegEx.create_from_string("%%|%[-+0-9.]*[dfsxX]")
static var _named := RegEx.create_from_string("\\{([a-z][a-z0-9_]*)\\}")


static func resolve(locale: String, fallback := "en") -> String:
	var parts := locale.to_lower().replace("-", "_").split("_", false)
	if parts.is_empty(): return fallback
	if parts[0] == "zh":
		if "hans" in parts: return "zh_CN"
		for tag in ["hant", "tw", "hk", "mo"]:
			if tag in parts: return "zh_TW"
		return "zh_CN"
	return parts[0] if LANGUAGES.has(parts[0]) else fallback


## Localize text authored by a score or its companion metadata.
static func authored_label(translations: Dictionary, locale: String, source: String) -> String:
	if translations.is_empty(): return source
	var tag := locale.strip_edges().to_lower().replace("-", "_")
	var family := resolve(tag, tag.get_slice("_", 0))
	var same_language := ""
	var english := ""
	var regional_english := ""
	for key: String in translations:
		var value: Variant = translations[key]
		if not value is String or value.strip_edges().is_empty(): continue
		var candidate := key.strip_edges().to_lower().replace("-", "_")
		if candidate.is_empty(): continue
		if candidate == tag: return value
		var language := resolve(candidate, candidate.get_slice("_", 0))
		if language == family and (same_language.is_empty() or candidate == family.to_lower()):
			same_language = value
		if candidate == "en": english = value
		elif language == "en" and regional_english.is_empty(): regional_english = value
	if not same_language.is_empty(): return same_language
	if not english.is_empty(): return english
	if not regional_english.is_empty(): return regional_english
	return source


static func message(key: String, values: Variant = null, context := &"") -> String:
	return render(TranslationServer.translate(key, context), values)


static func count(key: String, amount: int, values: Variant = null) -> String:
	return render(TranslationServer.translate_plural(key, key + ".other", amount),
		{"count": amount} if values == null else values)


static func issue(text: String, code: String) -> String:
	return message("issue.with_code", {"message": text, "code": code})


static func render(template: String, values: Variant = null) -> String:
	if values == null: return template
	if values is Dictionary:
		# Replace only template tokens. A name or path containing braces is literal.
		var rendered := ""
		var cursor := 0
		for token in _named.search_all(template):
			rendered += template.substr(cursor, token.get_start() - cursor)
			rendered += str(values.get(token.get_string(1), token.get_string()))
			cursor = token.get_end()
		return rendered + template.substr(cursor)
	if TranslationServer.get_locale() not in COMMA_DECIMAL or not ("f" in template or "%%" in template):
		return template % values
	# Legacy printf messages keep their argument contract. A user string may contain
	# a dot, percent sign or path separator, so only format the numeric tokens.
	var args: Array = values if values is Array else [values]
	var result := ""
	var offset := 0
	var index := 0
	for match_token in _printf.search_all(template):
		var token := match_token.get_string()
		result += template.substr(offset, match_token.get_start() - offset)
		if token == "%%":
			if not result.is_empty() and result[-1].is_valid_int(): result += " "
			result += "%"
		else:
			if index >= args.size(): return template % values
			var part := token % args[index]
			result += part.replace(".", ",") if token.ends_with("f") else part
			index += 1
		offset = match_token.get_end()
	return result + template.substr(offset) if index == args.size() else template % values


static func decimal(value: float, precision := 1) -> String:
	var text := String.num(value, precision)
	return text.replace(".", ",") if TranslationServer.get_locale() in COMMA_DECIMAL else text


static func percent(value: float, precision := 0) -> String:
	return render("%." + str(precision) + "f%%", value)


static func date_time(iso: String, with_seconds := false) -> String:
	# Career records contain local wall time. Only change order and punctuation.
	if iso.length() < 10 or not iso.substr(0, 4).is_valid_int() or iso[4] != "-" or iso[7] != "-":
		return iso
	var year := iso.left(4)
	var month := iso.substr(5, 2)
	var day := iso.substr(8, 2)
	var time := iso.substr(11, 8 if with_seconds else 5)
	var date := iso.left(10)
	match TranslationServer.get_locale():
		"fr", "es": date = "%s/%s/%s" % [day, month, year]
		"fi":
			date = "%d.%d.%s" % [int(day), int(month), year]
			time = time.replace(":", ".")
		"ja", "zh_CN", "zh_TW": date = "%s/%s/%s" % [year, month, day]
	return date + " " + time if not time.is_empty() else date


static func ui_font(language: String, custom_family := "") -> SystemFont:
	var regional := PackedStringArray()
	match language:
		"zh_CN": regional = PackedStringArray(["Heiti SC", "PingFang SC", "Microsoft YaHei UI", "Microsoft YaHei"])
		"zh_TW": regional = PackedStringArray(["PingFang TC", "Heiti TC", "Microsoft JhengHei UI", "Microsoft JhengHei"])
		"ja": regional = PackedStringArray(["Hiragino Sans", "Yu Gothic UI", "Meiryo"])
	var font := SystemFont.new()
	var names := PackedStringArray([custom_family]) if not custom_family.is_empty() else PackedStringArray()
	names.append_array(regional)
	names.append_array(PackedStringArray(["Helvetica Neue", "Segoe UI", "Arial"]))
	font.font_names = names
	var symbol_font := SystemFont.new()
	symbol_font.font_names = PackedStringArray(["Apple Symbols", "Segoe UI Symbol"])
	# Bravura's score glyphs have very tall line metrics. UI accidentals use
	# the system symbol font so a short label still fits its normal line.
	if not custom_family.is_empty() and not regional.is_empty():
		var regional_font := SystemFont.new()
		regional_font.font_names = regional
		font.fallbacks = [regional_font, symbol_font]
	else:
		font.fallbacks = [symbol_font]
	return font
