extends RefCounted
## A physical Note On owns the part. When the local stream has an unfinished
## attack and an orphan release exists elsewhere, pair the affected key in SMF
## order. At each release prefer the writer's own active part, then the oldest
## active attack on the same port and channel.

const MISSING_RELEASE := "存在没有 Note Off 的音符，请重新导出完整 MIDI。"


static func releases_channel(controller: int) -> bool:
	return controller == 120 or controller in range(123, 128)


static func is_release(event: Dictionary) -> bool:
	return event.kind is int and (event.kind == 8 or (event.kind == 9 and event.data[2] == 0))


static func resolve(tracks: Array[Dictionary]) -> void:
	var keys := {}
	var routes := {}
	for track: Dictionary in tracks:
		for key: int in track.pending_attacks:
			keys[key] = true
			var route := key >> 7
			if not routes.has(route): routes[route] = {}
			routes[route][key] = true
	if keys.is_empty(): return
	var streams := _cross_chunk_keys(tracks, keys)
	var timeline: Array[Dictionary] = []
	var pending := {}
	for track: Dictionary in tracks:
		var slot: int = track.index
		for channel: int in track.channels:
			var part: Dictionary = track.channels[channel]
			part.notes = part.notes.filter(func(note: Dictionary) -> bool:
				return not streams.has((int(note.port) * 16 + channel) * 128 + int(note.midi)))
			if part.reason == MISSING_RELEASE: part.reason = ""
		for key: int in track.pending_attacks:
			if streams.has(key): continue
			for attack: Dictionary in track.pending_attacks[key]:
				_append_attack(timeline, pending, slot, key, attack)
		for event: Dictionary in track.events:
			if event.channel < 0: continue
			var route := int(event.port) * 16 + int(event.channel)
			if not routes.has(route): continue
			var key := route * 128 + int(event.data[1])
			if streams.has(key) and event.has("attack"):
				_append_attack(timeline, pending, slot, key, event.attack)
			elif streams.has(key) and is_release(event):
				event.erase("release_owner")
				timeline.append({"slot": slot, "key": key, "event": event})
			elif event.kind == 11 and releases_channel(event.data[1]):
				timeline.append({"slot": slot, "route": route, "event": event})
	timeline.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		if a.event.tick != b.event.tick: return a.event.tick < b.event.tick
		if a.slot != b.slot: return a.slot < b.slot
		return a.event.order < b.event.order)
	var queues := {}
	for item: Dictionary in timeline:
		if item.get("attack", false):
			var by_track: Dictionary = queues.get_or_add(item.key, {})
			var queue: Dictionary = by_track.get_or_add(item.slot, {"head": 0, "items": []})
			queue.items.append(item)
		elif item.has("route"):
			for key: int in routes[item.route]:
				while _release(tracks, pending, queues, key, item): pass
		else:
			_release(tracks, pending, queues, item.key, item)
	for part: Vector2i in pending:
		if pending[part] == 0: continue
		var channel: Dictionary = tracks[part.x].channels[part.y]
		if str(channel.reason).is_empty(): channel.reason = MISSING_RELEASE


static func _cross_chunk_keys(tracks: Array[Dictionary], pending: Dictionary) -> Dictionary:
	var streams := {}
	for track: Dictionary in tracks:
		for event: Dictionary in track.events:
			if event.channel < 0 or not is_release(event) or event.has("release_owner"): continue
			var key := (int(event.port) * 16 + int(event.channel)) * 128 + int(event.data[1])
			if pending.has(key): streams[key] = true
	return streams


static func _append_attack(timeline: Array[Dictionary], pending: Dictionary, slot: int, key: int, attack: Dictionary) -> void:
	var part := Vector2i(slot, (key >> 7) & 15)
	pending[part] = int(pending.get(part, 0)) + 1
	timeline.append({"slot": slot, "key": key, "event": attack, "attack": true})


static func _release(tracks: Array[Dictionary], pending: Dictionary, queues: Dictionary, key: int, release: Dictionary) -> bool:
	var by_track: Dictionary = queues.get(key, {})
	var queue: Dictionary = by_track.get(release.slot, {}) if not release.has("route") else {}
	if not _active_before(queue, release.event.tick):
		queue = {}
		var earliest: Dictionary = {}
		for candidate: Dictionary in by_track.values():
			if not _active_before(candidate, release.event.tick): continue
			var first: Dictionary = candidate.items[candidate.head]
			if earliest.is_empty() or first.event.tick < earliest.event.tick or (first.event.tick == earliest.event.tick and first.slot < earliest.slot):
				queue = candidate
				earliest = first
	if queue.is_empty(): return false
	var original: Dictionary = queue.items[queue.head]
	queue.head += 1
	var part := Vector2i(original.slot, (key >> 7) & 15)
	var note: Dictionary = original.event.duplicate()
	note.merge({"end_tick": release.event.tick, "midi": key & 127})
	if not release.has("route"):
		release.event["release_owner"] = part.x
		if release.event.has("key_offset"):
			note["off_offset"] = release.event.key_offset
			note["release_track"] = release.slot
			note["release_data"] = release.event.data
	tracks[part.x].channels[part.y].notes.append(note)
	pending[part] -= 1
	return true


static func _active_before(queue: Dictionary, tick: int) -> bool:
	return not queue.is_empty() and int(queue.head) < queue.items.size() and int(queue.items[queue.head].event.tick) < tick
