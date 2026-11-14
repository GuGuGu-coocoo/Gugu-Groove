extends RefCounted
## Convert a written hammer/pull link into a cue on its played destination.

static func legato_destinations(chart: Array) -> Dictionary:
	var destinations := {}
	var linked_frets := {}
	for note: Dictionary in chart:
		var staff := int(note.get("staff_id", 0))
		var origin: Variant = note.get("hammer_origin_id")
		var destination: Variant = note.get("hammer_destination_id")
		var marks: Array = note.get("techniques", [])
		var kind := ""
		if origin != null and linked_frets.has(Vector2i(staff, int(origin))):
			var prior := int(linked_frets[Vector2i(staff, int(origin))])
			if prior != int(note.fret):
				kind = "hammer_on" if int(note.fret) > prior else "pull_off"
		elif origin != null or destination == null:
			if marks.has("hammer_on"): kind = "hammer_on"
			elif marks.has("pull_off"): kind = "pull_off"
		if not kind.is_empty():
			destinations[int(note.score_index)] = kind
		if destination != null and note.get("source_note_id") != null:
			linked_frets[Vector2i(staff, int(note.source_note_id))] = int(note.fret)
	return destinations


static func fade_edges(note: Dictionary, board: bool) -> Vector4:
	var slide_in := int(note.get("slide_in_type", 0))
	var members: Array = note.get("_visual_members", [])
	var tail: Dictionary = note if members.is_empty() else members.back()
	var slide_out := int(tail.get("slide_out_type", 0))
	if board:
		# The nut is at the top. A higher-fret approach fades the lower edge.
		return Vector4(0, 0, float(slide_in == 1 or slide_out in [4, 5]),
			float(slide_in == 2 or slide_out in [3, 6]))
	return Vector4(float(slide_in in [1, 2]), float(slide_out in [3, 4, 5, 6]), 0, 0)
