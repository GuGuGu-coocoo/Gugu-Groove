extends RefCounted
## Shared draft technique vocabulary for authored tones and their paper preview.

const CONNECTIONS := ["hammer_on", "pull_off", "shift_slide"]
const BENDS := ["bend_half", "bend_full", "prebend_half", "prebend_full",
	"bend_release_half", "bend_release_full", "prebend_release_half", "prebend_release_full"]
const SLIDE_INS := {"slide_in_from_below": 1, "slide_in_from_above": 2}
const SLIDE_OUTS := {"slide_out_up": 3, "slide_out_down": 4}
const KEYS := ["palm_mute", "let_ring", "vibrato", "bend_half", "bend_full", "natural_harmonic"] + CONNECTIONS + [
	"prebend_half", "prebend_full", "bend_release_half", "bend_release_full", "prebend_release_half",
	"prebend_release_full", "slide_in_from_below", "slide_in_from_above", "slide_out_up", "slide_out_down"]
const HARMONIC_FRETS := [5, 7, 12]


static func label(technique: String) -> String:
	return "editor.technique." + technique


static func keys(value: Variant) -> Array:
	if value is Array: return value
	if value is String and not value.is_empty(): return [value]
	return []


static func valid_set(techniques: Array) -> bool:
	var families := {}
	for technique: Variant in techniques:
		if technique not in KEYS: return false
		var family := _family(technique)
		if families.has(family): return false
		families[family] = true
	return true


static func toggle(value: Variant, technique: String) -> Array:
	var current := keys(value).duplicate()
	if technique in current:
		current.erase(technique)
	else:
		var family := _family(technique)
		current = current.filter(func(mark: String) -> bool: return _family(mark) != family)
		current.append(technique)
	return current


static func _family(technique: String) -> String:
	if technique in BENDS: return "bend"
	if technique in SLIDE_INS: return "slide_in"
	if technique in CONNECTIONS or technique in SLIDE_OUTS: return "outgoing"
	if technique in ["palm_mute", "let_ring"]: return "sustain"
	return technique


static func valid_position(value: Variant, position: Vector2i) -> bool:
	for technique: String in keys(value):
		if technique == "natural_harmonic" and position.y not in HARMONIC_FRETS: return false
		if technique in ["slide_in_from_below", "slide_out_down"] and position.y == 0: return false
	return true


static func connection(value: Variant) -> String:
	for technique: String in keys(value):
		if technique in CONNECTIONS: return technique
	return ""


static func accepts_connection(technique: String, from: Vector2i, to: Vector2i) -> bool:
	if from.x != to.x: return false
	match technique:
		"hammer_on": return to.y > from.y
		"pull_off": return to.y < from.y
		"shift_slide": return to.y != from.y
	return false


static func destination(technique: String, origin: Dictionary, next_voices: Array) -> Dictionary:
	var from := Vector2i(origin.string, origin.fret)
	for voice: Dictionary in next_voices:
		if accepts_connection(technique, from, Vector2i(voice.string, voice.fret)): return voice
	return {}


static func link_events(events: Array) -> bool:
	for index in events.size():
		var following: Array = events[index + 1].voices if index + 1 < events.size() else []
		for voice: Dictionary in events[index].voices:
			var technique := str(voice.get("connection_out", ""))
			if technique.is_empty(): continue
			var target := destination(technique, voice, following)
			if target.is_empty(): return false
			target["connection_in"] = technique
	return true


static func bend_points(technique: String) -> Array[Dictionary]:
	var amount := 1.0 if technique.ends_with("_half") else 2.0
	var before := amount if technique.begins_with("prebend_") else 0.0
	var after := 0.0 if "_release_" in technique else amount
	var points: Array[Dictionary] = [{"offset": 0, "semitones": before}]
	if before == 0.0 and after == 0.0: points.append({"offset": 30, "semitones": amount})
	points.append({"offset": 60, "semitones": after})
	return points


static func paper_marks(value: Variant) -> Dictionary:
	var marks := {}
	var flags: Array[String] = []
	for technique: String in keys(value):
		if technique in BENDS:
			flags.append("bend")
			marks.bend_points = bend_points(technique)
		elif technique in SLIDE_INS:
			flags.append("slide_in")
			marks.slide_in_type = SLIDE_INS[technique]
		elif technique in SLIDE_OUTS:
			flags.append("slide_out")
			marks.slide_out_type = SLIDE_OUTS[technique]
		else:
			match technique:
				"palm_mute", "let_ring": flags.append(technique)
				"vibrato":
					flags.append("vibrato")
					marks.vibrato_type = 1
				"natural_harmonic":
					flags.append("harmonic")
					marks.harmonic_type = 1
	if not flags.is_empty(): marks.techniques = flags
	return marks


static func link_paper_notes(value: Variant, origin: Dictionary, following: Array) -> void:
	var technique := connection(value)
	if technique.is_empty(): return
	var target := destination(technique, origin, following)
	if target.is_empty(): return
	if technique == "shift_slide":
		origin["slide_out_type"] = 1
		origin["slide_target_id"] = target.source_note_id
	else:
		origin["hammer_destination_id"] = target.source_note_id
