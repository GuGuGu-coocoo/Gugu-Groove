extends "res://scripts/score_editor_musicxml_rhythm.gd"
## Builds a silent standard-guitar part against the written bars of a reference part.
## Only inserts at the two enclosing end tags. Existing parts retain their original bytes.

var _reference: String
var _list_end := -1
var _root_end := -1
var _root_prefix := ""
var _ids := {}
var _line: Dictionary
var _mode := "major"


func _init(xml: PackedByteArray, reference: String) -> void:
	super(xml)
	_reference = reference


func reserve_saved_ids(ids: PackedStringArray) -> void:
	for id in ids: _ids[id] = true


func plan(name: String) -> Dictionary:
	scan()
	if _list_end < 0 or _root_end < 0 or name.strip_edges().is_empty(): return {}
	var suffix := 1
	while _ids.has("GGPart%d" % suffix) or _ids.has("GGPart%d-I" % suffix): suffix += 1
	var id := "GGPart%d" % suffix
	var instrument := id + "-I"
	var definition := '<score-part id="%s"><part-name>%s</part-name><score-instrument id="%s"><instrument-name>Acoustic Guitar</instrument-name></score-instrument><midi-instrument id="%s"><midi-program>25</midi-program></midi-instrument></score-part>' % [id, name.strip_edges().xml_escape(), instrument, instrument]
	var measures := PackedStringArray()
	for bar: Dictionary in _measures:
		if bar.part != _reference: continue
		var divisions := maxi(1, int(bar.divisions)) * 32
		var duration := _whole_units((float(bar.end_beat) - float(bar.begin)) * divisions)
		if duration <= 0 or bool(bar.get("ambiguous", false)): return {}
		var attributes := "<divisions>%d</divisions>" % divisions
		if measures.is_empty() or bar.get("key_change", false):
			attributes += "<key><fifths>%d</fifths><mode>%s</mode></key>" % [bar.key_fifths, str(bar.mode).xml_escape()]
		if not str(bar.time).is_empty():
			attributes += "<time>%s</time>" % bar.time
		elif measures.is_empty(): attributes += "<time><beats>4</beats><beat-type>4</beat-type></time>"
		if measures.is_empty():
			attributes += "<clef><sign>G</sign><line>2</line></clef><staff-details><staff-lines>6</staff-lines>"
			for i in STANDARD_TUNING.size():
				attributes += '<staff-tuning line="%d"><tuning-step>%s</tuning-step><tuning-octave>%d</tuning-octave></staff-tuning>' % [i + 1, "EADGBE"[i], floori(STANDARD_TUNING[i] / 12.0) - 1]
			attributes += "</staff-details><transpose><diatonic>0</diatonic><chromatic>0</chromatic><octave-change>-1</octave-change></transpose>"
		var measure := '<measure number="%s"%s>' % [str(bar.number).xml_escape(true), ' implicit="yes"' if bar.implicit else ""]
		measure += "<attributes>%s</attributes>" % attributes + str(bar.left)
		var content := _measure_content(bar, divisions, duration)
		if content.is_empty(): return {}
		measure += content
		measures.append(measure + str(bar.right) + "</measure>")
	if measures.is_empty(): return {}
	var body := '<part id="%s">%s</part>' % [id, "\n".join(measures)]
	return {"id": id, "patches": [_patch(_list_end, _list_end, _qualified(definition)), _patch(_root_end, _root_end, _qualified(body))]}


func _measure_content(_measure: Dictionary, _units_per_beat: int, duration: int) -> String:
	return '<note><rest measure="yes"/><duration>%d</duration><voice>1</voice></note>' % duration


func _qualified(fragment: String) -> String:
	if _root_prefix.is_empty(): return fragment + "\n"
	var tags := RegEx.create_from_string("<(/?)([a-z])")
	return tags.sub(fragment, "<$1" + _root_prefix + "$2", true) + "\n"


func _begin(node: Dictionary, parent: String, parser: XMLParser) -> void:
	super(node, parent, parser)
	if parser.has_attribute("id"): _ids[parser.get_named_attribute_value("id")] = true
	if parent.is_empty(): _root_prefix = node.prefix
	if _part != _reference: return
	var name := str(node.name)
	if name == "part" and parent == "score-partwise": _mode = "major"
	elif name == "measure" and parent == "part":
		_bar.merge({"number": parser.get_named_attribute_value_safe("number"), "time": "", "left": "", "right": ""})
	elif parent == "attributes" and name in ["key", "time"]:
		if _bar.position > 0.0 or parser.get_named_attribute_value_safe("number") not in ["", "1"]:
			_bar.ambiguous = true
		if name == "key": _bar.key_change = true
	elif parent == "measure" and name == "barline":
		_line = {"location": parser.get_named_attribute_value_safe("location"), "xml": ""}
	elif parent == "barline" and name in ["repeat", "ending"]:
		var attrs := ""
		var allowed := ["direction", "times", "after-jump", "winged"] if name == "repeat" else ["number", "type"]
		for a: String in allowed:
			if parser.has_attribute(a): attrs += ' %s="%s"' % [a, parser.get_named_attribute_value(a).xml_escape(true)]
		_line.xml += "<%s%s/>" % [name, attrs]


func _end(node: Dictionary, parent: String, close: int, empty: bool) -> void:
	var name := str(node.name)
	if name == "part-list" and parent == "score-partwise" and not empty: _list_end = close
	elif name == "score-partwise" and parent.is_empty(): _root_end = close
	if _part == _reference and not _bar.is_empty():
		var value := str(node.text).strip_edges()
		if parent == "time" and name in ["beats", "beat-type"]:
			_bar.time += _element("", name, value.xml_escape())
		elif parent == "time" and name == "senza-misura": _bar.ambiguous = true
		elif parent == "key" and name == "mode": _mode = value
		elif parent == "key" and name in ["key-step", "key-alter"]: _bar.ambiguous = true
		elif parent == "barline" and name == "bar-style": _line.xml = _element("", name, value.xml_escape()) + str(_line.xml)
		elif parent == "measure" and name == "barline":
			var side := str(_line.location) if not str(_line.location).is_empty() else "right"
			if side in ["left", "right"] and not str(_line.xml).is_empty():
				_bar[side] += '<barline location="%s">%s</barline>' % [side, _line.xml]
			_line = {}
		elif parent == "part" and name == "measure":
			_bar.mode = _mode
			if posmod(_transposition, 12) != 0: _bar.ambiguous = true
	super(node, parent, close, empty)
