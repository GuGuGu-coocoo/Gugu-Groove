extends RefCounted
## Join written tie segments for the performance view without changing scoring.


static func build(notes: Array) -> Dictionary:
	var lanes := {}
	var sources := {}
	var groups: Array[Dictionary] = []
	for note: Dictionary in notes:
		var lane := _lane(note)
		var previous: Dictionary = lanes.get(lane, {})
		var tied := bool(note.get("tie_continuation", note.get("techniques", []).has("tie") and not bool(note.get("attack_required", true))))
		var origin: Variant = note.get("tie_origin_id")
		if origin != null:
			previous = sources.get(_source(note, origin), {})
		var join := tied and not bool(note.get("attack_required", true)) and not previous.is_empty()
		if join:
			var before: Dictionary = previous.note
			var latest: Dictionary = lanes.get(_lane(before), {})
			var adjacent := is_equal_approx(float(before.beat) + float(before.duration_beats), float(note.beat))
			# The importer explicitly marks held ties that cross a written rest.
			var held_end := float(previous.group.origin.get("score_assist_end_beat", -1.0))
			var held_rest := (bool(before.get("score_assist", false)) and bool(note.get("score_assist", false))
				and float(note.beat) < held_end)
			join = (int(before.midi) == int(note.midi) and int(before.fret) == int(note.fret)
				and float(note.beat) > float(before.beat) and (adjacent or held_rest)
				and not latest.is_empty() and _key(latest.note) == _key(before))
		var group: Dictionary
		if join:
			group = previous.group
			group.members.append(note)
			group.last = note
			group.end_beat = maxf(group.end_beat, float(note.beat) + float(note.duration_beats))
		else:
			group = {"origin": note, "last": note, "members": [note],
				"end_beat": float(note.beat) + float(note.duration_beats)}
			groups.append(group)
		var entry := {"note": note, "group": group}
		lanes[lane] = entry
		if note.get("source_note_id") != null:
			sources[_source(note, note.source_note_id)] = entry
	var result := {}
	for group: Dictionary in groups:
		if group.members.size() < 2: continue
		for note: Dictionary in group.members:
			result[_key(note)] = group
	return result


static func _key(note: Dictionary) -> String:
	return "%d:%d:%d:%.9f" % [int(note.get("staff_id", 0)), int(note.get("source_voice_index", 0)), int(note.string), float(note.beat)]


static func _lane(note: Dictionary) -> String:
	return "%d:%d:%d" % [int(note.get("staff_id", 0)), int(note.get("source_voice_index", 0)), int(note.string)]


static func _source(note: Dictionary, source_id: Variant) -> String:
	# Explicit source IDs also resolve the legitimate cross-voice MusicXML tie.
	return "%d:%d:%s" % [int(note.get("staff_id", 0)), int(note.string), str(source_id)]
