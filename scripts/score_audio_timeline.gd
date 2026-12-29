extends RefCounted
## A written bar keeps its source number across saves. Playback occurrences
## (including repeated endings) are matched only when rendering the audio.

const MEMBER := "Content/GuguGroove/AudioTimeline.json"
const MAX_BARS := 16000
const MAX_BYTES := 4 * 1024 * 1024
const Revision := preload("res://scripts/score_editor_musicxml_revision.gd")


static func encode(timeline: Dictionary, xml: PackedByteArray) -> PackedByteArray:
	return JSON.stringify(timeline.merged({"gpif": Revision.digest(xml)}, true)).to_utf8_buffer()


static func decode(bytes: PackedByteArray, xml: PackedByteArray) -> Dictionary:
	if bytes.is_empty() or bytes.size() > MAX_BYTES: return {}
	var value: Variant = JSON.parse_string(bytes.get_string_from_utf8())
	if not valid(value) or value.get("gpif") != Revision.digest(xml): return {}
	value.erase("gpif")
	return value


static func valid(value: Variant) -> bool:
	if not value is Dictionary or value.get("version") != 1: return false
	for key: String in ["bars", "route"]:
		var rows: Variant = value.get(key)
		if not rows is Array or rows.is_empty() or rows.size() > MAX_BARS: return false
		for n: Variant in rows:
			if not (n is float or n is int) or n < -1 or n >= MAX_BARS or n != int(n): return false
	if not value.get("bar_starts") is Array or value.bar_starts.size() != value.route.size(): return false
	if not _number(value.get("bpm")) or value.bpm <= 0 or not _number(value.get("length_beats")): return false
	if value.has("native_offset") and not _number(value.native_offset): return false
	var last := -1.0
	for beat: Variant in value.bar_starts:
		if not _number(beat) or beat <= last or beat >= value.length_beats: return false
		last = beat
	if value.bar_starts[0] != 0 or not value.get("tempo_map") is Array: return false
	last = 0.0
	for event: Variant in value.tempo_map:
		if not event is Dictionary or not _number(event.get("beat")) or event.beat < last: return false
		if not _number(event.get("bpm")) or event.bpm <= 0: return false
		last = event.beat
	var cues: Variant = value.get("alignment_reference")
	if not cues is Dictionary: return false
	for key: String in ["notes", "chords"]:
		if not cues.get(key) is Array: return false
		for cue: Variant in cues[key]:
			if not cue is Dictionary or not _number(cue.get("beat")): return false
			if key == "chords" and not cue.get("label") is String: return false
			if key == "notes" and (not _number(cue.get("duration_beats")) or not _number(cue.get("midi"))): return false
	return true


static func _number(value: Variant) -> bool:
	return (value is int or value is float) and is_finite(value)


## GP can generate slightly different tempi from the original frame anchors.
## Compare musical timing only. A changed note ID or page layout is irrelevant.
static func _native_clock(xml: PackedByteArray) -> String:
	var parser := XMLParser.new()
	if parser.open_buffer(xml) != OK: return ""
	var clock := PackedStringArray()
	var stack: Array[String] = []
	var tags := ["Anacrusis", "MasterBar", "Time", "FreeTime", "Repeat", "AlternateEndings", "Directions"]
	while parser.read() == OK:
		match parser.get_node_type():
			XMLParser.NODE_ELEMENT:
				var name := parser.get_node_name()
				if ("MasterTrack" in stack and (name == "Automations" or "Automations" in stack)
					or "MasterBars" in stack and (name in tags or "Directions" in stack)
					or "MasterTrack" in stack and name == "Anacrusis"):
					clock.append("<" + name + ">")
					for i in parser.get_attribute_count():
						clock.append(parser.get_attribute_name(i) + "=" + parser.get_attribute_value(i))
				if not parser.is_empty(): stack.append(name)
			XMLParser.NODE_ELEMENT_END:
				if stack.is_empty(): return ""
				stack.pop_back()
			XMLParser.NODE_TEXT, XMLParser.NODE_CDATA:
				if not (("MasterTrack" in stack and "Automations" in stack)
					or "MasterBars" in stack and (stack.back() in tags or "Directions" in stack)): continue
				var value := parser.get_node_data() if parser.get_node_type() == XMLParser.NODE_TEXT else parser.get_node_name()
				if not value.strip_edges().is_empty(): clock.append(value.strip_edges())
	return JSON.stringify(clock).sha256_text() if not clock.is_empty() else ""


static func restored(timeline: Dictionary, xml: PackedByteArray) -> bool:
	if not timeline.has("native_clock") or timeline.native_clock == "": return false
	for i in timeline.bars.size():
		if timeline.bars[i] != i: return false
	return timeline.native_clock == _native_clock(xml)


static func attach(song: Dictionary, path: String) -> bool:
	var backing: Dictionary = song.backing
	if not backing.tracks.any(func(t: Dictionary) -> bool: return t.get("kind") == "audio_file"): return false
	var track: Dictionary = song.tracks[0] if not song.tracks.is_empty() else {}
	# MIDI tempo edits affect the entire recording, with no written repeats.
	backing["audio_route"] = track.get("playback_bar_sources", [0])
	backing["audio_starts"] = track.get("bar_starts", [0.0])
	var timeline: Variant
	if path.get_extension().to_lower() == "gp":
		timeline = GuitarChartLibrary.GuitarProRecord.read_audio_timeline(path)
	else:
		timeline = GuitarChartLibrary._edited_identity(path).get("audio_timeline")
	if not valid(timeline): return false
	backing["audio_timeline"] = timeline
	return true


static func stage(document: Dictionary, backing: Dictionary, bar := -1, insert := false, count := 0) -> void:
	var native_gp := document.has("_original_track_refs")
	var holder: Dictionary = document if native_gp else document._track_record_ledger
	var key := "_audio_timeline" if native_gp else "audio_timeline"
	var candidate: Variant = holder.get(key, backing.get("audio_timeline"))
	var timeline: Dictionary = candidate if valid(candidate) else {}
	if timeline.is_empty():
		if not backing.has("audio_route") or backing.audio_route.is_empty(): return
		var reference: Dictionary = backing.get("alignment_reference", {})
		# Keep the original alignment cues, never the recording or a local file path.
		var cues := {"chords": reference.get("chords", []).slice(0, 1024),
			"notes": reference.get("notes", []).slice(0, 3200)}
		count = maxi(count, int(backing.audio_route.max()) + 1)
		timeline = {"version": 1, "bars": range(count), "route": backing.audio_route,
			"bar_starts": backing.audio_starts, "tempo_map": backing.tempo_map,
			"length_beats": backing.length_beats, "bpm": backing.bpm, "alignment_reference": cues}
		var audio: Dictionary = backing.get("external_audio", {})
		if audio.get("offset_mode") == "native":
			timeline["native_offset"] = audio.offset_seconds
			if native_gp: timeline["native_clock"] = _native_clock(document._archive["Content/score.gpif"])
	if bar >= 0:
		var bars: Array = timeline.bars.duplicate()
		while bars.size() < maxi(count, bar + 1): bars.append(bars.size())
		if insert: bars.insert(bar, -1)
		else: bars.remove_at(bar)
		timeline = timeline.merged({"bars": bars}, true)
	holder[key] = timeline
