extends RefCounted
## A MIDI phrase occupies the ticks from its first attack to its last release.
## Keep the rest of the performance and its controller timeline in place.

const Writer := preload("res://scripts/score_editor_midi.gd")


static func can_repeat(rows: Array, indices: Array[int]) -> bool:
	if indices.is_empty(): return false
	for index in indices:
		if index < 0 or index >= rows.size(): return false
		var note: Dictionary = rows[index]
		# The current insert writer addresses a track/channel on the default
		# port. Do not silently move an external part to a different route.
		if note.part_id != rows[indices[0]].part_id: return false
		if not note.structural_editable or note._port != 0 or note._end_tick <= note._tick: return false
	return true


static func capture(rows: Array, indices: Array[int]) -> Array[Dictionary]:
	var origin := INF
	for index in indices: origin = minf(origin, rows[index].beat)
	var phrase: Array[Dictionary] = []
	for index in indices:
		var note: Dictionary = rows[index]
		phrase.append({"midi": note.midi, "start": float(note.beat) - origin, "beats": note.duration_beats,
			"position": note._position.duplicate(), "velocity": note._velocity,
			"release_velocity": note._release_data[2] if note._release_data.size() == 3 else 0})
	return phrase


static func repeat_selection(document: Dictionary, rows: Array, indices: Array[int]) -> Dictionary:
	if not can_repeat(rows, indices):
		return {"ok": false, "error": "editor.notes.structure_unavailable"}
	var first: Dictionary = rows[indices[0]]
	var begin := int(first._tick)
	var end := int(first._end_tick)
	for index in indices:
		begin = mini(begin, rows[index]._tick)
		end = maxi(end, rows[index]._end_tick)
	var width := end - begin
	for note: Dictionary in rows:
		if note.part_id != first.part_id: continue
		if note._tick < end + width and note._end_tick > end:
			return {"ok": false, "error": "editor.notes.occupied"}

	var staged := document.duplicate(true)
	var result := Writer.insert_phrase(staged, first.part_id, end / float(document._division), capture(rows, indices))
	if not result.ok: return result

	var local_index := 0
	var anchor := -1
	var selected := -1
	for note: Dictionary in staged.notes:
		if note.part_id != first.part_id: continue
		if note._tick >= end and note._tick < end + width:
			if anchor < 0: anchor = local_index
			selected = local_index
		local_index += 1
	return {"ok": true, "after": {"data": staged, "selection": selected,
		"anchor": anchor if selected != anchor else -1}}
