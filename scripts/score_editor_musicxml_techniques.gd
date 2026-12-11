extends RefCounted
## MusicXML technique fragments and the explicit endpoints of note connections.

const CONNECTIONS := {"hammer_on": "hammer-on", "pull_off": "pull-off", "shift_slide": "slide"}
const Techniques := preload("res://scripts/score_editor_techniques.gd")


static func notation(note: Dictionary, tie_in: bool) -> Dictionary:
	var fragments := _attack_notation(note, tie_in)
	var number := int(note.get("string", -1)) + 1
	if number < 1: return fragments
	# A note can close one connection and open another on the same string.
	_append_endpoint(fragments, str(note.get("connection_in", "")), "stop", number)
	_append_endpoint(fragments, str(note.get("connection_out", "")), "start", number)
	return fragments


static func _attack_notation(note: Dictionary, tie_in: bool) -> Dictionary:
	var fragments := {"technical": "", "notations": "", "play": ""}
	for mark: String in note.get("techniques", []):
		if tie_in and mark not in Techniques.SLIDE_OUTS: continue
		if mark in Techniques.BENDS:
			var amount := 1 if mark.ends_with("_half") else 2
			var pre_bent := mark.begins_with("prebend_")
			fragments.technical += _bend(-amount if pre_bent else amount, "<pre-bend/>" if pre_bent else "")
			if "_release_" in mark: fragments.technical += _bend(-amount, "<release/>")
			continue
		match mark:
			"palm_mute":
				fragments.technical += "<other-technical>P.M.</other-technical>"
				fragments.play = "<play><mute>palm</mute></play>"
			"let_ring":
				fragments.notations += '<tied type="let-ring"/>'
			"vibrato":
				fragments.technical += "<other-technical>Vibrato</other-technical>"
			"natural_harmonic":
				fragments.technical += "<harmonic><natural/><touching-pitch/></harmonic>"
			"slide_in_from_below":
				fragments.technical += "<other-technical>Slide in from below</other-technical>"
			"slide_in_from_above":
				fragments.technical += "<other-technical>Slide in from above</other-technical>"
			"slide_out_up":
				fragments.technical += "<other-technical>Slide out up</other-technical>"
			"slide_out_down":
				fragments.technical += "<other-technical>Slide out down</other-technical>"
	return fragments


static func _bend(amount: int, kind: String) -> String:
	return "<bend><bend-alter>%d</bend-alter>%s</bend>" % [amount, kind]


static func _append_endpoint(fragments: Dictionary, connection: String, direction: String, number: int) -> void:
	if not CONNECTIONS.has(connection): return
	var tag: String = CONNECTIONS[connection]
	if tag == "slide":
		fragments.notations += '<slide type="%s" number="%d"/>' % [direction, number]
	else:
		var text := ""
		if direction == "start": text = "H" if tag == "hammer-on" else "P"
		fragments.technical += '<%s type="%s" number="%d">%s</%s>' % [tag, direction, number, text, tag]
