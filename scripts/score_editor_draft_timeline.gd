extends RefCounted
## Edit a sequential draft without shifting the notes around a placed event.

const TRIPLET_TICKS := {80: 16, 160: 8, 320: 4}
const Phrase := preload("res://scripts/score_editor_phrase.gd")
const Tuplets := preload("res://scripts/score_editor_tuplets.gd")


static func event_range(events: Array[Dictionary], begin: float, end: float) -> Vector2i:
	var cursor := 0.0
	var first := -1
	var last := -1
	for index in events.size():
		if cursor >= end - 0.000001: break
		if cursor >= begin - 0.000001:
			if first < 0: first = index
			last = index
		cursor += float(events[index].beats)
	return Vector2i(first, last)


## A measure edit may split a plain rest. Reject a cut through a held note or
## an authored rest with a chord/mark, whose musical attachment is ambiguous.
static func edit_measure(events: Array[Dictionary], begin: float, width: float, insert: bool) -> Variant:
	var result := events.duplicate(true)
	var first := _split_rest_at(result, begin)
	if first < 0 or Tuplets.crosses(result, first): return null
	if insert:
		var rests := _rests(width)
		if rests.is_empty(): return null
		Phrase.split_boundary(result, first)
		for index in rests.size(): result.insert(first + index, rests[index])
	else:
		var last := _split_rest_at(result, begin + width)
		if last < 0 or Tuplets.crosses(result, last): return null
		Phrase.detach_range(result, first, last)
		for index in range(last - 1, first - 1, -1): result.remove_at(index)
	return result


static func _split_rest_at(events: Array[Dictionary], beat: float) -> int:
	var cursor := 0.0
	for index in events.size():
		var event := events[index]
		var end := cursor + float(event.beats)
		if is_equal_approx(beat, cursor): return index
		if beat < end - 0.000001:
			if int(event.midi) >= 0 or event.size() > 2: return -1
			var before := _rests(beat - cursor)
			var after := _rests(end - beat)
			if before.is_empty() or after.is_empty(): return -1
			events.remove_at(index)
			var rests := before + after
			for rest in rests.size(): events.insert(index + rest, rests[rest])
			return index + before.size()
		cursor = end
	if beat > cursor + 0.000001:
		var gap := _rests(beat - cursor)
		if gap.is_empty(): return -1
		events.append_array(gap)
	return events.size()


## Paste onto a written rest (or blank measure) in time. Refuse to cover live
## music or a separate written instruction. Normal insert-after stays in Phrase.
static func fill_rests(events: Array[Dictionary], phrase: Array[Dictionary], at: float) -> Dictionary:
	var end := at
	for event in phrase: end += float(event.beats)
	var result := events.duplicate(true)
	var first := _split_rest_at(result, at)
	if first < 0: return {}
	var last := _split_rest_at(result, end)
	if last <= first or Tuplets.crosses(result, first) or Tuplets.crosses(result, last): return {}
	for i in range(first, last):
		var row: Dictionary = result[i]
		if int(row.midi) >= 0: return {}
		for field in row:
			if field not in ["midi", "beats", "written_beats", "tuplet_stack"]: return {}
	var inserted := Phrase.for_insertion(phrase, result)
	Tuplets.remap_for_insertion(inserted, result)
	return {"events": result.slice(0, first) + inserted + result.slice(last), "first": first}


static func place(events: Array[Dictionary], event: Dictionary, at: float, stack_tone := false) -> int:
	var cursor := 0.0
	for index in events.size():
		var existing: Dictionary = events[index]
		var ending := cursor + float(existing.beats)
		if at < ending - 0.0001:
			if stack_tone and int(existing.midi) >= 0 and is_equal_approx(at, cursor):
				return index if Phrase.add_tone(existing, event) else -1
			if existing.has("tuplet_stack"):
				if int(existing.midi) >= 0 or not is_equal_approx(at, cursor): return -1
				var member := event.duplicate(true)
				member.beats = existing.beats
				member.erase("written_beats")
				member.erase("tuplet_stack")
				Tuplets.copy_rhythm(existing, member)
				if existing.has("harmony") and not member.has("harmony"): member.harmony = existing.harmony
				events[index] = member
				return index
			if event.has("tuplet_stack"): return -1
			var occupied_until := at + float(event.beats)
			var last := index
			while ending + 0.0001 < occupied_until and int(events[last].midi) < 0 and last + 1 < events.size():
				last += 1
				ending += float(events[last].beats)
			if int(existing.midi) >= 0 or int(events[last].midi) >= 0: return -1
			# A label at the insertion point can follow the new note. A change
			# later inside the held note cannot be represented on either endpoint.
			for covered in range(index + 1, last + 1):
				if events[covered].has("harmony") or events[covered].has("tuplet_stack"): return -1
			var before := _rests(at - cursor)
			var after := _rests(ending - occupied_until, true)
			if at > cursor + 0.0001 and before.is_empty(): return -1
			if ending > occupied_until + 0.0001 and after.is_empty(): return -1
			for rest in range(last, index - 1, -1): events.remove_at(rest)
			if existing.has("harmony"):
				if not before.is_empty(): before[0]["harmony"] = existing.harmony
				elif not event.has("harmony"):
					event = event.duplicate()
					event["harmony"] = existing.harmony
			var destination := index
			for rest: Dictionary in before:
				events.insert(destination, rest)
				destination += 1
			events.insert(destination, event)
			for rest: int in after.size(): events.insert(destination + rest + 1, after[rest])
			return destination
		cursor = ending
	if event.has("tuplet_stack"): return -1
	var gap := _rests(at - cursor)
	if at > cursor + 0.0001 and gap.is_empty(): return -1
	events.append_array(gap)
	events.append(event)
	return events.size() - 1


static func _rests(beats: float, triplets_first := false) -> Array[Dictionary]:
	var rests: Array[Dictionary] = []
	var ticks := maxi(0, roundi(beats * 480.0))
	# Prefer the familiar eighth-triplet remainder. A sixteenth triplet fills
	# shorter precise gaps while binary rests still use multiples of 30 ticks.
	var ternary: Array[Dictionary] = []
	if ticks % 10 != 0: return rests
	if ticks % 30 != 0:
		var count := posmod(roundi(float(ticks) / 10.0), 3)
		var size := 160
		if ticks < count * size:
			size = 80
			count = 3 - count
		if ticks < count * size: return rests
		for index in count: ternary.append({"midi": -1, "beats": float(size) / 480.0})
		ticks -= count * size
	if triplets_first: rests.append_array(ternary)
	for length: float in [4.0, 3.0, 2.0, 1.5, 1.0, 0.75, 0.5, 0.375, 0.25, 0.1875, 0.125, 0.0625]:
		var count := roundi(length * 480.0)
		while count <= ticks:
			rests.append({"midi": -1, "beats": length})
			ticks -= count
	if not triplets_first: rests.append_array(ternary)
	return rests


## The pitched projection combines adjacent rests. Reinsert each authored tuplet
## slot with its written value while keeping its exact sounding duration.
static func written_triplets(bars: Array, rows: Array[Dictionary]) -> Array[Dictionary]:
	var spans: Array[Dictionary] = []
	if bars.is_empty(): return spans
	var slots_by_bar := {}
	var explicit := {}
	var implicit: Array[Dictionary] = []
	var implicit_unit := 0
	var beat := 0.0
	var bar := 0
	for row: Dictionary in rows:
		while bar + 1 < bars.size() and float(bars[bar + 1].beat) <= beat + 0.000001:
			bar += 1
			implicit.clear()
		var point := {"bar": bar, "beat": beat - float(bars[bar].beat)}
		var length := float(row.beats)
		var groups: Array = row.get("tuplet_stack", [])
		var notation := {}
		if not groups.is_empty():
			implicit.clear()
			var inner: Dictionary = groups.back()
			notation = _written_value(float(row.written_beats))
			notation.merge({"tuplet_numerator": inner.actual, "tuplet_denominator": inner.normal})
			for level in groups.size():
				var group: Dictionary = groups[level]
				if not explicit.has(group.id):
					var span := {"kind": "tuplet", "number": group.actual, "normal": group.normal, "level": level,
						"staff": 0, "voice": 0, "start": point, "end": point}
					explicit[group.id] = span
					spans.append(span)
				explicit[group.id].end = point
		else:
			var units := roundi(length * 480.0)
			if TRIPLET_TICKS.has(units) and is_equal_approx(length, float(units) / 480.0):
				notation = {"denominator": TRIPLET_TICKS[units], "tuplet_numerator": 3, "tuplet_denominator": 2}
				if implicit_unit != units: implicit.clear()
				implicit_unit = units
				implicit.append(point)
				if implicit.size() == 3:
					spans.append({"kind": "tuplet", "number": 3, "normal": 2, "staff": 0, "voice": 0,
						"start": implicit[0], "end": point})
					implicit.clear()
			else: implicit.clear()
		if not notation.is_empty():
			if not slots_by_bar.has(bar): slots_by_bar[bar] = []
			slots_by_bar[bar].append({"beat": point.beat, "end": point.beat + length, "notation": notation})
		beat += length
	for index: int in slots_by_bar: _write_slots(bars[index], slots_by_bar[index])
	return spans


static func _written_value(beats: float) -> Dictionary:
	for denominator: int in [1, 2, 4, 8, 16, 32, 64]:
		var plain := 4.0 / denominator
		if is_equal_approx(beats, plain): return {"denominator": denominator, "dots": 0}
		if is_equal_approx(beats, plain * 1.5): return {"denominator": denominator, "dots": 1}
	return {}


static func _write_slots(bar: Dictionary, slots: Array) -> void:
	var output: Array[Dictionary] = []
	var next := 0
	for event: Dictionary in bar.events:
		var start := float(event.beat)
		var end := start + float(event.duration_beats)
		while next < slots.size() and float(slots[next].beat) < start - 0.000001: next += 1
		if not event.notes.is_empty():
			if next < slots.size() and absf(float(slots[next].beat) - start) < 0.000001:
				event.merge(slots[next].notation, true)
				next += 1
			output.append(event)
			continue
		var cursor := start
		while next < slots.size() and float(slots[next].beat) < end - 0.000001:
			var slot: Dictionary = slots[next]
			if float(slot.beat) - cursor > 0.000001: output.append(_paper_rest(cursor, slot.beat))
			cursor = minf(end, slot.end)
			output.append(_paper_rest(slot.beat, cursor).merged(slot.notation))
			next += 1
		if end - cursor > 0.000001: output.append(_paper_rest(cursor, end))
	bar.events = output


static func _paper_rest(start: float, stop: float) -> Dictionary:
	return {"beat": start, "duration_beats": stop - start, "voice": 0, "notes": []}
