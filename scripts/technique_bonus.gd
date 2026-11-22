extends RefCounted
## Chart-technique opportunities. A successful target, rather than an acoustic
## gesture classification, is the player's chosen condition for this bonus.

const KINDS := ["bend", "vibrato", "palm_mute", "dead_note", "harmonic", "let_ring",
	"staccato", "trill", "tremolo", "tap", "slap", "pop", "rasgueado", "grace",
	"whammy", "ornament", "accent", "brush"]
const LINKED_MARKS := [["hammer_origin_id", "hammer"], ["slide_origin_id", "slide"]]

var _events: Array[Dictionary] = []
var _event_keys: Dictionary = {}
var _by_index: Dictionary = {}
var _note_keys: Dictionary = {}
var _hits: Dictionary = {}
var _completed: Dictionary = {}


func configure(notes: Array[Dictionary], preserve_completed := false) -> void:
	if not preserve_completed: reset_round()
	_events.clear()
	_event_keys.clear()
	_by_index.clear()
	_note_keys.clear()
	var units: Array[Dictionary] = []
	var heads: Dictionary = {}
	for offset in range(notes.size()):
		var note := notes[offset]
		if bool(note.get("carry_in", false)): continue
		var index := int(note.get("score_index", offset))
		var note_key := _note_key(note)
		_note_keys[index] = note_key
		var head_key := str(note.get("source_head_id", note_key))
		if not heads.has(head_key):
			heads[head_key] = units.size()
			units.append({"key": head_key, "note": note, "indices": [], "marks": {},
				"beat": float(note.beat), "chain": head_key})
		var unit: Dictionary = units[int(heads[head_key])]
		unit.indices.append(index)
		unit.beat = maxf(float(unit.beat), float(note.beat))
		for mark: String in note.get("techniques", []): unit.marks[mark] = true
	var previous: Dictionary = {}
	var last_in_lane: Dictionary = {}
	var linked_kinds: Dictionary = {}
	for unit in units:
		var note: Dictionary = unit.note
		var lane := _lane(note)
		var source := _source_key(note)
		var tie_origin: Variant = note.get("tie_origin_id")
		var tie_previous: Dictionary = previous.get(lane + str(tie_origin), {}) if tie_origin != null else {}
		if tie_previous.is_empty() and bool(note.get("tie_continuation", note.get("techniques", []).has("tie") and not bool(note.get("attack_required", true)))):
			var adjacent: Dictionary = last_in_lane.get(lane, {})
			if not adjacent.is_empty() and int(adjacent.note.midi) == int(note.midi): tie_previous = adjacent
		if not tie_previous.is_empty(): unit.chain = tie_previous.chain
		for relation in LINKED_MARKS:
			var origin_id: Variant = note.get(relation[0])
			if origin_id == null: continue
			var origin: Dictionary = previous.get(lane + str(origin_id), {})
			if origin.is_empty(): continue
			var kind := "slide" if relation[1] == "slide" else ("hammer_on" if int(note.midi) >= int(origin.note.midi) else "pull_off")
			_add_event(kind + ":" + str(origin.key) + ":" + str(unit.key), kind, [origin, unit])
			for endpoint: Dictionary in [origin, unit]:
				if not linked_kinds.has(endpoint.key): linked_kinds[endpoint.key] = {}
				linked_kinds[endpoint.key][relation[1]] = true
		previous[lane + source] = unit
		last_in_lane[lane] = unit
	# Ordinary markings, including markings propagated across a tie, share one
	# event per continuous source chain. Source playback subdivisions share one
	# unit and must all succeed before the source-head technique is complete.
	for unit in units:
		var marks: Dictionary = unit.marks
		if marks.is_empty(): continue
		var links: Dictionary = linked_kinds.get(unit.key, {})
		for kind: String in KINDS:
			if marks.has(kind) or (kind == "dead_note" and marks.has("dead_slap")):
				_add_event(kind + ":" + str(unit.chain), kind, [unit])
		if not links.has("hammer"):
			var has_connection := unit.note.get("hammer_origin_id") != null or unit.note.get("hammer_destination_id") != null
			if not has_connection:
				for kind in ["hammer_on", "pull_off"]:
					if marks.has(kind): _add_event(kind + ":" + str(unit.chain), kind, [unit])
		if not links.has("slide"):
			var has_connection := unit.note.get("slide_origin_id") != null or unit.note.get("slide_target_id") != null
			var open_slide := marks.has("slide_in") or (marks.has("slide_out") and int(unit.note.get("slide_out_type", 0)) not in [1, 2])
			if open_slide or (not has_connection and (marks.has("legato_slide") or marks.has("shift_slide") or marks.has("slide"))):
				_add_event("slide:" + str(unit.chain), "slide", [unit])
	for event_index in range(_events.size()):
		for index: int in _events[event_index].indices:
			if not _by_index.has(index): _by_index[index] = []
			_by_index[index].append(event_index)
	# Expanding a loop range preserves earned bonuses and real hit identities.
	# It never fills these identities from the controller's Perfect conversion.
	var current: Dictionary = {}
	for event in _events:
		if _completed.has(event.key): current[event.key] = true
	_completed = current


func reset_round() -> void:
	_hits.clear()
	_completed.clear()


func rewind_from(first_index: int) -> void:
	for score_index: int in _note_keys:
		if score_index >= first_index: _hits.erase(_note_keys[score_index])
	for event in _events:
		if _completed.has(event.key) and event.indices.any(func(index: int) -> bool: return index >= first_index):
			_completed.erase(event.key)


func award_hit(score_index: int) -> int:
	if not _note_keys.has(score_index): return 0
	_hits[_note_keys[score_index]] = true
	var added := 0
	for event_index: int in _by_index.get(score_index, []):
		var event: Dictionary = _events[event_index]
		if _completed.has(event.key): continue
		var complete := true
		for index: int in event.indices:
			if not _hits.has(_note_keys[index]):
				complete = false
				break
		if complete:
			_completed[event.key] = true
			added += 1
	return added


func opportunity_count() -> int:
	return _events.size()


func completed_count() -> int:
	return _completed.size()


func opportunities_at(position_beat: float, accepted_indices: Dictionary) -> int:
	var count := 0
	for event in _events:
		if float(event.beat) <= position_beat or _completed.has(event.key):
			count += 1
			continue
		var accepted := true
		for index: int in event.indices:
			if not accepted_indices.get(index, false):
				accepted = false
				break
		if accepted: count += 1
	return count


func _add_event(key: String, kind: String, units: Array) -> void:
	var event: Dictionary = _event_keys.get(key, {})
	if event.is_empty():
		event = {"key": key, "kind": kind, "indices": [], "beat": 0.0}
		_events.append(event)
		_event_keys[key] = event
	for unit: Dictionary in units:
		event.beat = maxf(float(event.beat), float(unit.beat))
		for index: int in unit.indices:
			if not event.indices.has(index): event.indices.append(index)


static func _lane(note: Dictionary) -> String:
	return "%s:%s:%s:" % [note.get("staff_id", 0), note.get("source_voice_index", 0), note.get("string", 0)]


static func _source_key(note: Dictionary) -> String:
	return str(note.get("source_note_id", note.get("id", "")))


static func _note_key(note: Dictionary) -> String:
	return _lane(note) + str(note.get("id", _source_key(note))) + "@" + str(float(note.beat))
