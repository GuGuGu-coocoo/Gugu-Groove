extends RefCounted
## Written lines join two specific noteheads. Destination IDs survive inserts and undo.
## An orphaned endpoint (e.g. after deleting its note) never binds to a different beat.

static func pitches(row: Dictionary) -> Array:
	return row.get("pitches", [] if int(row.midi) < 0 else [int(row.midi)])


static func toggle(rows: Array[Dictionary], kind: String, origin: Vector2i, end: Vector2i) -> bool:
	if kind not in ["slur", "tie"] or origin.x < 0 or end.x <= origin.x or end.x >= rows.size(): return false
	if origin.y not in pitches(rows[origin.x]) or end.y not in pitches(rows[end.x]): return false
	if kind == "tie" and (end.x != origin.x + 1 or end.y != origin.y): return false
	var target := rows[end.x]
	if not target.has("notation_id"):
		var next_id := 1
		for row: Dictionary in rows:
			next_id = maxi(next_id, int(row.get("notation_id", 0)) + 1)
			for links: Dictionary in row.get("written_lines", {}).values():
				for address: Vector2i in links.values(): next_id = maxi(next_id, address.x + 1)
		target["notation_id"] = next_id
	var lines: Dictionary = rows[origin.x].get("written_lines", {})
	var by_pitch: Dictionary = lines.get(kind, {})
	var target_address := Vector2i(target.notation_id, end.y)
	if by_pitch.get(origin.y) == target_address:
		by_pitch.erase(origin.y)
	else:
		by_pitch[origin.y] = target_address
	if by_pitch.is_empty(): lines.erase(kind)
	else: lines[kind] = by_pitch
	if lines.is_empty(): rows[origin.x].erase("written_lines")
	else: rows[origin.x]["written_lines"] = lines
	return true


static func resolved(rows: Array) -> Array[Dictionary]:
	var lines: Array[Dictionary] = []
	var destinations := {}
	for i in rows.size():
		if rows[i].has("notation_id"): destinations[rows[i].notation_id] = i
	for i in rows.size():
		var written: Dictionary = rows[i].get("written_lines", {})
		for kind: String in written:
			for pitch: int in written[kind]:
				var target: Vector2i = written[kind][pitch]
				var j := int(destinations.get(target.x, -1))
				if j <= i or pitch not in pitches(rows[i]) or target.y not in pitches(rows[j]): continue
				if kind == "tie" and (j != i + 1 or pitch != target.y): continue
				lines.append({"kind": kind, "first": Vector2i(i, pitch), "last": Vector2i(j, target.y)})
	return lines


## Assign each simultaneous slur its own MusicXML number; adjacent phrases can reuse it.
static func apply_to_voices(rows: Array, events: Array) -> bool:
	var reserved_until := {}
	for line: Dictionary in resolved(rows):
		var first: Vector2i = line.first
		var last: Vector2i = line.last
		var origin := _voice(events[first.x], first.y)
		var target := _voice(events[last.x], last.y)
		if line.kind == "tie":
			origin["written_tie_out"] = true
			target["written_tie_in"] = true
			# GP resolves ties along a string; preserve explicit cross-string notation in MusicXML.
			origin["gp_tie"] = origin.get("string", -1) == target.get("string", -1)
		else:
			var number := 1
			while int(reserved_until.get(number, -1)) > first.x: number += 1
			if number > 16: return false
			reserved_until[number] = last.x
			origin["slur_start"] = number
			if not target.has("slur_stops"): target["slur_stops"] = []
			target.slur_stops.append(number)
			origin["gp_legato"] = last.x == first.x + 1 and events[first.x].voices.size() == 1 and events[last.x].voices.size() == 1
	return true


static func _voice(event: Dictionary, pitch: int) -> Dictionary:
	for voice: Dictionary in event.voices:
		if int(voice.midi) == pitch: return voice
	return {}


static func apply_to_paper(rows: Array, bars: Array, heads: Array[Vector2i], spans: Array) -> void:
	var lines := resolved(rows)
	if lines.is_empty(): return
	var locations := {}
	for bar in bars.size():
		for event: Dictionary in bars[bar].events:
			for head: Dictionary in event.notes:
				var index: int = head.note_index
				var address := Vector2i(heads[index].x, head.midi)
				var point := {"note_index": index, "bar": bar, "beat": event.beat}
				if not locations.has(address):
					locations[address] = {"point": point, "first": head}
				locations[address]["last"] = head
	for line: Dictionary in lines:
		if not locations.has(line.first) or not locations.has(line.last): continue
		var origin: Dictionary = locations[line.first]
		var target: Dictionary = locations[line.last]
		if line.kind == "tie":
			origin.last["tie_out"] = true
			target.first["tie_in"] = true
		else:
			spans.append({"kind": "slur", "placement": "above", "staff": 0, "voice": 0,
				"start": origin.point, "end": target.point})
