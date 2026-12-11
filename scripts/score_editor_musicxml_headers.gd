extends RefCounted
## Plan measure-level metadata edits while preserving unrelated MusicXML.

const Rhythm := preload("res://scripts/score_editor_musicxml_rhythm.gd")
const Map := preload("res://scripts/score_editor_measure_map.gd")


static func inspect(document: Dictionary, bar: int, reference: String = "") -> Dictionary:
	if bar < 1: return {}
	var scanner := Rhythm.new(document._xml)
	scanner.scan()
	var parts := scanner.measure_headers()
	if parts.is_empty(): return {}
	var reference_bars: Array = parts.get(reference, parts.values()[0])
	if bar >= reference_bars.size(): return {}
	for bars: Array in parts.values():
		if bars.size() != reference_bars.size() or bars[bar].empty or bars[bar].number != reference_bars[bar].number \
				or not is_equal_approx(float(bars[bar].begin), float(reference_bars[bar].begin)): return {}
	var options := {"meter": true, "key": true, "bpm": document.get("_header_tempo_usable", false)}
	var change := {}
	var display := {"bpm": float(document.bpm)}
	for field: String in ["key", "time"]:
		var key := "meter" if field == "time" else "key"
		var starting := Vector2i(4, 4) if field == "time" else Vector2i.ZERO
		for index in range(0, bar + 1):
			var source: Dictionary = reference_bars[index].headers.get(field, {})
			if source.get("supported", false): starting = source.value
		for bars: Array in parts.values():
			var source: Dictionary = bars[bar].headers.get(field, {})
			if source.is_empty(): continue
			var value: Vector2i = source.value
			if (not source.supported or not Map.valid({bar: {key: value}})
					or (change.has(key) and change[key] != value)):
				options[key] = false
			else: change[key] = value
		if field == "time": display.merge({"numerator": starting.x, "denominator": starting.y})
		else: display.merge({"key_fifths": starting.x, "key_minor": bool(starting.y)})
	var tempo: Dictionary = document.get("_playback_tempos", {})
	var ids := tempo.keys()
	ids.sort()
	for point: Vector2i in ids:
		if point.x > bar or (point.x == bar and point.y > 0): break
		display.bpm = float(tempo[point])
		if point.x == bar: change.bpm = display.bpm
	return {"bar": bar, "parts": parts, "change": change, "display": display, "options": options}


static func timeline_changed(context: Dictionary, chosen: Dictionary) -> bool:
	return ["meter", "bpm"].any(func(field: String) -> bool:
		return context.options[field] and chosen.get(field) != context.change.get(field))


static func patches(document: Dictionary, context: Dictionary, chosen: Dictionary) -> Variant:
	var bar: int = context.bar
	if not Map.valid({bar: chosen}): return null
	var edited: Array[Dictionary] = []
	for field: String in context.options:
		if context.options[field] and chosen.get(field) != context.change.get(field): edited.append({"name": field, "value": chosen.get(field)})
	if edited.is_empty(): return []
	var changes := {}
	for edit: Dictionary in edited: changes[edit.name] = edit
	var patches: Array[Dictionary] = []
	var headers := {}
	var rhythm := Rhythm.new(document._xml)
	for bars: Array in context.parts.values():
		var slot: Dictionary = bars[bar]
		var added := ""
		var prefix: String = slot.prefix
		for key: String in ["key", "meter"]:
			if not changes.has(key): continue
			var tag := "time" if key == "meter" else key
			var previous: Dictionary = slot.headers.get(tag, {})
			var value: Variant = changes[key].value
			var replacement := _field(prefix, tag, value) if value != null else ""
			if previous.is_empty(): added += replacement
			else: patches.append(previous.span.merged({"text": replacement}, true))
		if not added.is_empty(): headers[slot.header_at] = Rhythm._element(prefix, "attributes", added)
		if changes.has("meter"):
			var width := _new_width(bars, bar, changes.meter.value)
			for following in range(bar, bars.size()):
				var affected: Dictionary = bars[following]
				if following > bar and affected.headers.has("time"): break
				if is_equal_approx(width, float(affected.measure_width)): continue
				var rest_patches: Variant = rhythm.meter_resize(affected, width)
				if rest_patches == null: return null
				patches.append_array(rest_patches)
	if changes.has("bpm") and not _set_tempo(document, context, changes.bpm.value, headers, patches): return null
	for offset: int in headers:
		var order := patches.find_custom(func(item: Dictionary) -> bool: return item.from == offset and item.to == offset)
		if order >= 0: patches[order].text = headers[offset] + str(patches[order].text)
		else: patches.append(Rhythm._patch(offset, offset, headers[offset]))
	return patches


static func _new_width(bars: Array, bar: int, value: Variant) -> float:
	return float(bars[bar - 1].measure_width) if value == null else 4.0 * value.x / value.y


static func _field(prefix: String, tag: String, value: Vector2i) -> String:
	var children := ""
	if tag == "key":
		children = Rhythm._element(prefix, "fifths", str(value.x)) + Rhythm._element(prefix, "mode", "minor" if value.y else "major")
	else:
		children = Rhythm._element(prefix, "beats", str(value.x)) + Rhythm._element(prefix, "beat-type", str(value.y))
	return Rhythm._element(prefix, tag, children)


static func _set_tempo(document: Dictionary, context: Dictionary, bpm: Variant, headers: Dictionary, patches: Array[Dictionary]) -> bool:
	var fields: Array = document.get("_tempo_fields", []).filter(func(field: Dictionary) -> bool:
		return field.get("position") == Vector2i(context.bar, 0))
	if fields.is_empty() and bpm != null:
		var conductor: Dictionary = context.parts.values()[0][context.bar]
		var prefix: String = conductor.prefix
		var marking := Rhythm._element(prefix, "beat-unit", "quarter") + Rhythm._element(prefix, "per-minute", str(bpm))
		var direction := Rhythm._element(prefix, "direction-type", Rhythm._element(prefix, "metronome", marking))
		direction += '<%ssound tempo="%s"/>' % [prefix, bpm]
		headers[conductor.header_at] = str(headers.get(conductor.header_at, "")) + Rhythm._element(prefix, "direction", direction)
		return true
	var removed := {}
	for field: Dictionary in fields:
		if bpm != null:
			patches.append(Rhythm._patch(field.from, field.to, str(float(bpm) / float(field.unit))))
			continue
		if not field.get("plain", false): return false
		if removed.has(field.remove_from): continue
		removed[field.remove_from] = true
		patches.append(Rhythm._patch(field.remove_from, field.remove_to, ""))
	return true
