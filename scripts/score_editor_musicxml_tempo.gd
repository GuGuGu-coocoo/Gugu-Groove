extends RefCounted
## Reads absolute MusicXML tempos while retaining the byte spans of their values.

const UNITS := {"whole": 4.0, "half": 2.0, "quarter": 1.0,
	"eighth": 0.5, "16th": 0.25, "32nd": 0.125, "64th": 0.0625, "128th": 0.03125,
	"256th": 0.015625}
const TEMPO_TOLERANCE := 0.001

var _xml: PackedByteArray
var _attributes := RegEx.create_from_string("""([^[:space:]=<>/]+)[[:space:]]*=[[:space:]]*(?:"([^"]*)"|'([^']*)')""")
var _decimal := RegEx.create_from_string("^[+-]?(?:[0-9]+(?:\\.[0-9]*)?|\\.[0-9]+)$")
var _bar := -1
var _position := 0.0
var _divisions := 1.0
var _duration := 0.0
var _auxiliary_note := false
var _direction: Dictionary
var _sound: Dictionary
var _metronome: Dictionary
var _fields: Array[Dictionary] = []
var _playback := {}
var _has_timed_notes := false
var _unambiguous := true


func _init(xml: PackedByteArray) -> void:
	_xml = xml


func begin(name: String, parent: String, parser: XMLParser, sound_tag_end: int) -> void:
	if name == "part" and parent == "score-partwise":
		_bar = -1
		_divisions = 1.0
	elif name == "measure" and parent == "part":
		_bar += 1
		_position = 0.0
	elif parent == "measure":
		if name in ["note", "backup", "forward"]:
			_duration = 0.0
			_auxiliary_note = false
		elif name == "direction":
			_direction = {"printed": [], "start": parser.get_node_offset(),
				"plain": parser.get_attribute_count() == 0}
	if not _direction.is_empty() and parent == "direction" and name not in ["direction-type", "sound"]: _direction.plain = false
	if not _direction.is_empty() and parent == "direction-type" and name != "metronome": _direction.plain = false
	if not _direction.is_empty() and parent == "metronome" and name not in ["beat-unit", "beat-unit-dot", "per-minute"]: _direction.plain = false
	if not _direction.is_empty() and parent == "sound": _direction.plain = false
	if parent == "note" and name in ["chord", "grace"]: _auxiliary_note = true
	if name == "metronome" and parent == "direction-type" and not _direction.is_empty():
		_metronome = {"units": [], "dots": 0}
	elif name == "beat-unit-dot" and parent == "metronome" and not _metronome.is_empty():
		_metronome["dots"] += 1
	elif name == "offset" and parent == "direction":
		_direction["offset_applies_to_sound"] = parser.get_named_attribute_value_safe("sound") == "yes"
	elif name == "sound" and parent in ["measure", "direction"] and parser.has_attribute("tempo"):
		_sound = _sound_field(parser.get_node_offset(), sound_tag_end)
		if _sound.is_empty():
			_unambiguous = false
		else:
			_sound["remove_from"] = parser.get_node_offset()
			_sound["remove_to"] = sound_tag_end
			_sound["plain"] = parser.get_attribute_count() == 1 and parser.is_empty()
			if not _direction.is_empty() and not _sound.plain: _direction.plain = false
			if parser.is_empty(): _finish_sound(parent)


func finish(name: String, parent: String, value: String, body_start: int, close: int) -> void:
	if name == "duration" and parent in ["note", "backup", "forward"]:
		_duration = _timing_units(value)
	elif name == "divisions" and parent == "attributes":
		var parsed := _timing_units(value)
		if parsed > 0.0: _divisions = parsed
		else: _unambiguous = false
	elif name == "offset":
		if parent == "direction": _direction["offset"] = _timing_units(value)
		elif parent == "sound" and not _sound.is_empty(): _sound["offset"] = _timing_units(value)
	elif parent == "metronome" and not _metronome.is_empty():
		if name == "beat-unit": _metronome.units.append(value)
		elif name == "per-minute": _metronome["per_minute"] = _number_field(body_start, close)
	elif name == "metronome" and not _metronome.is_empty():
		_finish_metronome()
	elif name == "sound" and not _sound.is_empty():
		_finish_sound(parent)
	elif parent == "measure":
		if name == "direction": _finish_direction(close)
		elif name == "note" and not _auxiliary_note:
			_position += _duration / _divisions
			_has_timed_notes = _has_timed_notes or _duration > 0.0
		elif name == "forward": _position += _duration / _divisions
		elif name == "backup": _position -= _duration / _divisions


func data(has_pitch: bool) -> Dictionary:
	var opening := float(_playback.get(Vector2i.ZERO, 0.0))
	return {"bpm": opening if opening > 0.0 else 120.0,
		"tempo_editable": _unambiguous and _has_timed_notes and has_pitch and opening > 0.0,
		"_header_tempo_usable": _unambiguous and _has_timed_notes and has_pitch,
		"_base_bpm": opening, "_tempo_fields": _fields, "_tempo_edits": [], "_playback_tempos": _playback}


func _finish_metronome() -> void:
	if _metronome.has("per_minute"):
		var field: Dictionary = _metronome.per_minute
		var units: Array = _metronome.units
		if field.is_empty() or units.size() != 1 or not UNITS.has(units[0]):
			_unambiguous = false
		else:
			field["unit"] = float(UNITS[units[0]]) * (2.0 - pow(0.5, int(_metronome.dots)))
			_direction.printed.append(field)
	_metronome = {}


func _finish_sound(parent: String) -> void:
	_sound["unit"] = 1.0
	if parent == "measure": _register_playback(_sound, float(_sound.get("offset", 0.0)))
	else:
		if _direction.has("sound"): _unambiguous = false
		_direction["sound"] = _sound
	_sound = {}


func _finish_direction(close: int) -> void:
	var sound: Dictionary = _direction.get("sound", {})
	if sound.is_empty():
		for mark: Dictionary in _direction.get("printed", []):
			_register_playback(mark, float(_direction.get("offset", 0.0)))
	else:
		var direction_offset := float(_direction.get("offset", 0.0)) if _direction.get("offset_applies_to_sound", false) else 0.0
		_register_playback(sound, float(sound.get("offset", direction_offset)))
		for mark: Dictionary in _direction.printed:
			# The explicit sound tempo controls playback. Keep a matching printed
			# metronome marking in sync without treating its visual offset as audio.
			if absf(float(mark.value) * float(mark.unit) - float(sound.value)) > TEMPO_TOLERANCE:
				_unambiguous = false
			mark.position = sound.get("position")
			_fields.append(mark)
	if _direction.plain:
		var after := _xml.find(62, close)
		if after >= 0:
			var fields: Array = _direction.printed.duplicate()
			if not sound.is_empty(): fields.append(sound)
			for field: Dictionary in fields:
				field.merge({"plain": true, "remove_from": _direction.start, "remove_to": after + 1}, true)
	else:
		for field: Dictionary in _direction.printed: field.plain = false
		if not sound.is_empty(): sound.plain = false
	_direction = {}


func _register_playback(field: Dictionary, offset: float) -> void:
	var beat := _position + offset / _divisions
	var bpm := float(field.value) * float(field.unit)
	if not is_finite(beat) or beat < -0.0000005 or beat > 2000.0 or not is_finite(bpm):
		_unambiguous = false
		return
	# A bar and a sub-tick position identify copies of the same global marker.
	var position := Vector2i(_bar, roundi(beat * 1000000.0))
	field["position"] = position
	if _playback.has(position) and absf(float(_playback[position]) - bpm) > TEMPO_TOLERANCE:
		_unambiguous = false
	else:
		_playback[position] = bpm
	_fields.append(field)


func _timing_units(value: String) -> float:
	if value.is_valid_float() and is_finite(float(value)): return float(value)
	_unambiguous = false
	return 0.0


func _sound_field(start: int, end: int) -> Dictionary:
	if end <= start: return {}
	var tag := _xml.slice(start, end).get_string_from_utf8()
	for attribute: RegExMatch in _attributes.search_all(tag):
		if attribute.get_string(1) != "tempo": continue
		var group := 2 if attribute.get_start(2) >= 0 else 3
		var value_start := tag.substr(0, attribute.get_start(group)).to_utf8_buffer().size()
		return _number_field(start + value_start, start + value_start + attribute.get_string(group).to_utf8_buffer().size())
	return {}


func _number_field(start: int, end: int) -> Dictionary:
	if start < 0 or end <= start: return {}
	while start < end and _xml[start] in [9, 10, 13, 32]: start += 1
	while end > start and _xml[end - 1] in [9, 10, 13, 32]: end -= 1
	var text := _xml.slice(start, end).get_string_from_utf8()
	if _decimal.search(text) == null: return {}
	var value := float(text)
	if not is_finite(value) or value <= 0.0: return {}
	return {"from": start, "to": end, "text": text, "value": value}
