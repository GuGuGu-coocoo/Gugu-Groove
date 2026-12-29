extends RefCounted
## Native MIDI chunks are positional. Keep source slots for the open editor and
## stable performance IDs for the player's records when a chunk is removed.

const SongMetadata := preload("res://scripts/song_metadata.gd")
const Backing := preload("res://scripts/external_backing.gd")
const Midi := preload("res://scripts/midi_chart.gd")
const MAX_DELTA := 0x0fffffff


static func id(slot: int, channel: int) -> String:
	return "midi-track-%d-channel-%d" % [slot, channel]


static func part_ids(tracks: Array[Dictionary]) -> Array[String]:
	var result: Array[String] = []
	for track: Dictionary in tracks:
		var channels: Array = track.channels.keys().filter(func(channel: int) -> bool:
			return not track.channels[channel].notes.is_empty() or not str(track.channels[channel].reason).is_empty())
		if track.editor_track_channel >= 0 and track.editor_track_channel not in channels: channels.append(track.editor_track_channel)
		for channel: int in channels: result.append(id(track.index, channel))
	return result


static func copyable_parts(tracks: Array[Dictionary]) -> Dictionary:
	var result := {}
	for track: Dictionary in tracks:
		if track.has_gil2 and not track.has("fingering_offsets"): continue
		for part_id: String in part_ids([track]):
			var channel := part_id.get_slice("-", 4).to_int()
			var part: Dictionary = track.channels.get(channel, {})
			if not str(part.get("reason", "")).is_empty(): continue
			var ports: Dictionary = part.get("ports", {})
			result[part_id] = ports.keys() if not ports.is_empty() else [0]
	return result


static func copy_part(tracks: Array[Dictionary], slot: int, channel: int, destination: Dictionary,
		notes: Array, name: PackedByteArray) -> PackedByteArray:
	var events: Array[Dictionary] = []
	var positions := {}
	for note: Dictionary in notes:
		if not note._position.is_empty(): positions[note.source_note_id] = note._position
	for track: Dictionary in tracks:
		for event: Dictionary in track.events:
			var data: PackedByteArray = event.data
			if event.kind is int:
				# Program, bend and controller state are shared across chunks in SMF1.
				if event.channel != channel or not destination.ports.has(event.port): continue
				if event.kind == 9 and event.has("attack") and track.index != slot: continue
				if Midi.NoteOwnership.is_release(event) and event.get("release_owner", -1) != slot: continue
				data = data.duplicate()
				data[0] = (data[0] & 0xf0) | int(destination.channel)
				events.append({"tick": event.tick, "order": events.size(), "data": data,
					"port": destination.ports[event.port], "attack": event.get("attack", {})})
			elif track.index == slot and event.kind == "meta" and data[1] in [1, 2, 4, 5, 6, 7]:
				# Local text follows the part. Global timing and key events stay
				# in their original chunks and continue to apply to both parts.
				events.append({"tick": event.tick, "order": events.size(), "data": data})
	events.sort_custom(Midi._event_before)
	return _write_copied_part(events, name, destination.channel, positions, tracks[slot].end_tick)


static func _write_copied_part(events: Array[Dictionary], name: PackedByteArray, channel: int,
		positions: Dictionary, end_tick: int) -> PackedByteArray:
	var output := PackedByteArray([0, 255, 3]) + Midi._vlq(name.size()) + name
	output.append_array(PackedByteArray([0, 255, 127, 5]) + Midi.EDITOR_TRACK_MAGIC.to_ascii_buffer() + PackedByteArray([channel]))
	var previous_tick := 0
	var current_port := 0
	var ordinal := 0
	var fingerings := PackedByteArray()
	for event: Dictionary in events:
		var delta: int = event.tick - previous_tick
		if delta > MAX_DELTA: return PackedByteArray()
		var port: int = event.get("port", current_port)
		if port != current_port:
			output.append_array(Midi._vlq(delta) + PackedByteArray([255, 33, 1, port]))
			current_port = port
			delta = 0
		output.append_array(Midi._vlq(delta) + event.data)
		previous_tick = event.tick
		var attack: Dictionary = event.get("attack", {})
		if not attack.is_empty():
			ordinal += 1
			var position: Dictionary = positions.get(attack.midi_source_note_id, {})
			if not position.is_empty():
				fingerings.append_array(Midi._be(ordinal, 3) + PackedByteArray([position.string, position.fret]))
	var end_delta := maxi(0, end_tick - previous_tick)
	if end_delta > MAX_DELTA: return PackedByteArray()
	var trailer := Midi._vlq(end_delta) + PackedByteArray([255, 47, 0])
	if not fingerings.is_empty():
		var payload := Midi.FINGERING_EDITS_MAGIC.to_ascii_buffer() + Midi._sha256(output + trailer) + fingerings
		output.append_array(PackedByteArray([0, 255, 127]) + Midi._vlq(payload.size()) + payload)
	return output + trailer


static func removable(tracks: Array[Dictionary]) -> Dictionary:
	var owners := {}
	var plans := {}
	var event_offsets := {}
	var retained_release_chunks := {}
	for track: Dictionary in tracks:
		var channels := {}
		if track.editor_track_channel >= 0: channels[track.editor_track_channel] = true
		# Track zero's label is also the song title in a number of SMF players.
		var independent: bool = not track.get("unowned_meta", false) and (track.index != 0 or track.name.is_empty())
		for event: Dictionary in track.events:
			var channel: int = event.channel
			if channel < 0:
				if event.kind != "meta" or event.data[1] not in [3, 4, 5]: independent = false
				continue
			channels[channel] = true
			if event.kind not in [8, 9]: continue
			var attack: bool = event.kind == 9 and event.data[2] > 0
			var owner := int(track.index) if attack else int(event.get("release_owner", -1))
			if owner != track.index: retained_release_chunks[track.index] = true
			if owner < 0: continue
			var by_chunk: Dictionary = event_offsets.get_or_add(id(owner, channel), {})
			if not by_chunk.has(track.index): by_chunk[track.index] = {}
			by_chunk[track.index][event.key_offset] = true
		for channel: int in channels: owners[channel] = int(owners.get(channel, 0)) + 1
		for part_id: String in part_ids([track]):
			var channel := int(part_id.get_slice("-", 4))
			if track.has_gil2 and not track.has("fingering_offsets"): continue
			plans[part_id] = {"physical": independent and channels.size() == 1,
				"slot": track.index, "channel": channel}
	for part_id: String in plans.keys():
		var plan: Dictionary = plans[part_id]
		var by_chunk: Dictionary = event_offsets.get(part_id, {})
		if by_chunk.keys().any(func(slot: int) -> bool:
			return tracks[slot].has_gil2 and not tracks[slot].has("fingering_offsets")):
			plans.erase(part_id)
			continue
		plan.physical = plan.physical and owners[plan.channel] == 1 and not retained_release_chunks.has(plan.slot)
		plan.offsets = by_chunk
	return plans


static func strip_part(bytes: PackedByteArray, slot: int, channel: int, offsets: Dictionary) -> PackedByteArray:
	var track := Midi._parse_track(bytes, slot, true, true)
	if not track.get("ok", false) or track.editor_events.is_empty(): return PackedByteArray()
	if track.has_gil2 and not track.has("fingering_offsets"): return PackedByteArray()
	var source: Array = track.editor_events
	var eot: Dictionary = source[-1]
	if not eot.has("eot_end"): return PackedByteArray()
	var last_tick := 0
	var output := PackedByteArray()
	var fingerings := {}
	var note_ordinal := 0
	var running_status := 0
	var original_previous := 0
	for index in range(source.size() - 1):
		var event: Dictionary = source[index]
		var status: int = event.status
		var body: int = event.body
		var original_delta := int(event.tick) - original_previous
		original_previous = int(event.tick)
		if offsets.has(body): continue
		if track.has_gil2 and event.offset == track.edits_offset: continue
		if status == 255 and bytes[body] == 127:
			var reader := Midi.Reader.new(bytes)
			reader.position = body + 1
			var length := reader.vlq()
			if length in [5, 7]:
				var tag := bytes.slice(reader.position, reader.position + 4).get_string_from_ascii()
				var owned_tag := tag == Midi.FINGERING_MAGIC if length == 7 else tag == Midi.EDITOR_TRACK_MAGIC
				if owned_tag and bytes[reader.position + 4] == channel:
					continue
		var delta := int(event.tick) - last_tick
		if delta > MAX_DELTA: return PackedByteArray()
		output.append_array(bytes.slice(event.offset, event.status_offset) if delta == original_delta else Midi._vlq(delta))
		if event.status_offset < body or running_status != status: output.append(status)
		output.append_array(bytes.slice(body, int(source[index + 1].offset)))
		running_status = status if status < 240 else 0
		last_tick = event.tick
		if event.has("note_id"):
			note_ordinal += 1
			if track.fingering_edits.has(event.note_id):
				fingerings[note_ordinal] = track.fingering_edits[event.note_id]
	var end_delta := int(eot.tick) - last_tick
	if end_delta > MAX_DELTA: return PackedByteArray()
	var delta_bytes := bytes.slice(eot.offset, eot.status_offset) if last_tick == original_previous else Midi._vlq(end_delta)
	var trailer := delta_bytes + PackedByteArray([255]) + bytes.slice(eot.body)
	if not fingerings.is_empty():
		var payload := Midi.FINGERING_EDITS_MAGIC.to_ascii_buffer() + Midi._sha256(output + trailer)
		for ordinal: int in fingerings:
			var position: Dictionary = fingerings[ordinal]
			payload.append_array(Midi._be(ordinal, 3) + PackedByteArray([position.string, position.fret]))
		output.append_array(PackedByteArray([0, 255, 127]) + Midi._vlq(payload.size()) + payload)
	return output + trailer


static func last_label_slot(path: String) -> int:
	var sidecar := Backing.metadata_path(path)
	if sidecar.is_empty(): return -1
	var data: Variant = SongMetadata.decode(FileAccess.get_file_as_string(sidecar))
	if not data is Dictionary: return 0xffff
	var last := -1
	for field: String in ["track_translations", "notation_occurrences"]:
		var labels: Variant = data.get(field, {})
		if not labels is Dictionary: return 0xffff
		for key: String in labels:
			var parts := key.split("-")
			if parts.size() == 5 and key.begins_with("midi-track-"): last = maxi(last, parts[2].to_int())
	return last


static func stored_keys(ledger: Variant) -> Dictionary:
	if not ledger is Dictionary or not ledger.get("track_keys") is Dictionary: return {}
	var pattern := RegEx.create_from_string("^midi-track-[0-9]+-channel-([0-9]|1[0-5])$")
	var created := RegEx.create_from_string("^midi-editor-track:[0-9a-f]{32}$")
	var seen := {}
	for key: String in ledger.track_keys:
		var value: Variant = ledger.track_keys[key]
		if not value is String or pattern.search(key) == null or seen.has(value): return {}
		if pattern.search(value) == null and created.search(value) == null: return {}
		seen[value] = true
	return ledger.track_keys
