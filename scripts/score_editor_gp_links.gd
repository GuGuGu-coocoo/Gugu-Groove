extends RefCounted
## GPIF shares note records across occurrences. Resolve endpoints on the written
## staff, voice and string, then patch only the occurrence in the edited route.

const IN := 1
const OUT := 2
const LEGATO_IN := 4
const LEGATO_OUT := 8


## The optional boundary chooses which side of an interrupted pair to
## remove. A cut only edits surviving endpoints, a copy only the clipboard.
static func plan(rows: Array, changes: Dictionary, moved: int, landing := {}, boundary := Callable()) -> Dictionary:
	if changes.is_empty() and moved < 0 and landing.is_empty() and not boundary.is_valid(): return {}
	var affected := {}
	var previous := {}
	var open_legato := {}
	# A new tone placed between two same-string endpoints must not inherit
	# the old hammer/slide just because it became the nearest note.
	var arrivals := {}
	if not landing.is_empty():
		arrivals[Vector3i(landing.staff, landing.voice, landing.string)] = [Vector2i(landing.measure, landing.offset)]
	for index: int in changes:
		var row: Dictionary = rows[index]
		if index == moved or row.get("_assigned_string", row.paper_string) == row.paper_string: continue
		var key := Vector3i(row._route[0], row._route[1], row._assigned_string)
		if not arrivals.has(key): arrivals[key] = []
		arrivals[key].append(_position(row))
	for row: Dictionary in rows:
		var route: Array = row._route
		var string := Vector3i(route[0], route[1], row.paper_string)
		var left: Dictionary = previous.get(string, {})
		if not left.is_empty() and (left._link_out or row._link_in):
			var mask := int(boundary.call(left, row)) if boundary.is_valid() else 0
			if _separated(left, row, moved) or _interrupted(arrivals.get(string, []), left, row):
				mask = OUT | IN
			if left._link_out and mask & OUT: _mark(affected, left.index, OUT)
			if row._link_in and mask & IN: _mark(affected, row.index, IN)
		elif row._link_in and (_changed(row, moved) or _trim_orphan(boundary, {}, row)):
			_mark(affected, row.index, IN)
		previous[string] = row
		# Legato belongs to the whole beat. Removing one chord member does
		# not remove the beat or its phrase.
		if route[3] != 0 or not (row._beat_link_in or row._beat_link_out): continue
		var voice := Vector2i(route[0], route[1])
		if row._beat_link_in:
			var origin: Dictionary = open_legato.get(voice, {})
			if not origin.is_empty():
				var mask := int(boundary.call(origin, row)) if boundary.is_valid() else 0
				if _separated(origin, row, moved) and ((not origin._chord and _changed(origin, moved)) \
						or (not row._chord and _changed(row, moved))):
					mask = OUT | IN
				if mask & OUT: _mark(affected, origin.index, LEGATO_OUT)
				if mask & IN: _mark(affected, row.index, LEGATO_IN)
				open_legato.erase(voice)
			elif (_changed(row, moved) and not row._chord) or _trim_orphan(boundary, {}, row):
				_mark(affected, row.index, LEGATO_IN)
		if row._beat_link_out: open_legato[voice] = row
	for last: Dictionary in previous.values():
		if last._link_out and (_changed(last, moved) or _trim_orphan(boundary, last, {})):
			_mark(affected, last.index, OUT)
	for last: Dictionary in open_legato.values():
		if (_changed(last, moved) and not last._chord) or _trim_orphan(boundary, last, {}):
			_mark(affected, last.index, LEGATO_OUT)
	return affected


static func _trim_orphan(boundary: Callable, left: Dictionary, right: Dictionary) -> bool:
	return boundary.is_valid() and int(boundary.call(left, right)) != 0


static func gap_after(left: Dictionary, _right: Dictionary, row: Dictionary) -> int:
	if left.is_empty() or left._route[0] != row._route[0] or left.paper_address != row.paper_address: return 0
	return IN | OUT


static func insert_bar(left: Dictionary, right: Dictionary, bar: int, track := "") -> int:
	if left.is_empty() or right.is_empty() or (not track.is_empty() and left.part_id != track): return 0
	return IN | OUT if left._measure < bar and right._measure >= bar else 0


static func measure_range(left: Dictionary, right: Dictionary, first: int, stop: int, track: String, copy: bool) -> int:
	if not track.is_empty() and left.get("part_id", right.get("part_id")) != track: return 0
	var origin := not left.is_empty() and int(left._measure) >= first and int(left._measure) < stop
	var destination := not right.is_empty() and int(right._measure) >= first and int(right._measure) < stop
	if origin == destination or (not copy and (left.is_empty() or right.is_empty())): return 0
	return OUT if origin == copy else IN


static func _position(row: Dictionary) -> Vector2i:
	return Vector2i(row._measure, row._offset_units)


static func _interrupted(arrivals: Array, left: Dictionary, right: Dictionary) -> bool:
	for position: Vector2i in arrivals:
		if _position(left) < position and position < _position(right): return true
	return false


static func _changed(row: Dictionary, moved: int) -> bool:
	return row.index == moved or row.midi != row._original_midi or row.get("_assigned_string", row.paper_string) != row.paper_string


static func _separated(left: Dictionary, right: Dictionary, moved: int) -> bool:
	if left.index == moved or right.index == moved: return true
	if int(left.midi) - int(left._original_midi) != int(right.midi) - int(right._original_midi): return true
	return left.get("_assigned_string", left.paper_string) != left.paper_string \
		or right.get("_assigned_string", right.paper_string) != right.paper_string


static func _mark(affected: Dictionary, index: int, flags: int) -> void:
	affected[index] = int(affected.get(index, 0)) | flags


static func legato_patch(record: Dictionary, flags: int) -> Dictionary:
	var origin: bool = record.link_out and not (flags & LEGATO_OUT)
	var destination: bool = record.link_in and not (flags & LEGATO_IN)
	var text := '<Legato origin="%s" destination="%s"/>' % [str(origin), str(destination)] if origin or destination else ""
	return {"from": record.legato.x, "to": record.legato.y, "bytes": text.to_utf8_buffer()}
