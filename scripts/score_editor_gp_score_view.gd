extends RefCounted
## Project GP8's engraving view onto the tracks retained in GPIF. Keep the
## original protobuf fields unless their owning staff (or an anchor) changes.


static func without_track(bytes: PackedByteArray, track_ids: PackedInt32Array, removed_id: int) -> Dictionary:
	var score: Variant = _fields(bytes)
	if score == null: return {}
	var staves: Array[PackedByteArray] = []
	var remaining: Array[PackedByteArray] = []
	for field: Dictionary in score:
		if field.number not in [2, 3, 4, 5] or field.wire != 2: return {}
		if field.number != 5: continue
		var track: Variant = _fields(field.payload)
		if track == null: return {}
		var address := _unique(track, 1)
		if address.is_empty() or address.payload in staves: return {}
		var id := _track_id(address.payload)
		if id not in track_ids: return {}
		staves.append(address.payload)
		if id != removed_id: remaining.append(address.payload)
	if remaining.size() == staves.size(): return {"bytes": bytes, "changed": false}
	if remaining.is_empty(): return {}
	var output := PackedByteArray()
	var staff_index := 0
	for field: Dictionary in score:
		match field.number:
			4:
				var system := _system_without_staves(field.payload, staves, remaining)
				if system.is_empty(): return {}
				output.append_array(_length_field(4, system))
			5:
				if staves[staff_index] in remaining: output.append_array(field.bytes)
				staff_index += 1
			_:
				output.append_array(field.bytes)
	return {"bytes": output, "changed": true}


static func _system_without_staves(bytes: PackedByteArray, before: Array[PackedByteArray], after: Array[PackedByteArray]) -> PackedByteArray:
	var system: Variant = _fields(bytes)
	if system == null: return PackedByteArray()
	var groups := 0
	var row := -1 # The first staff record is score-wide.
	var visibility := 0
	var output := PackedByteArray()
	var system_fields: Array = system.filter(func(field: Dictionary) -> bool: return field.number == 16)
	if not system_fields.is_empty() and system_fields.size() != before.size(): return PackedByteArray()
	for field: Dictionary in system:
		match field.number:
			1:
				if field.wire != 2 or groups > 0: return PackedByteArray()
				groups += 1
				var anchors := _anchors(field.payload, before, after)
				if anchors.is_empty(): return PackedByteArray()
				output.append_array(_length_field(1, anchors))
			10, 11:
				if field.wire != 0: return PackedByteArray()
				output.append_array(field.bytes)
			13:
				if field.wire != 2 or row >= before.size(): return PackedByteArray()
				var staff := _system_staff(field.payload, row, before, after)
				if not staff.get("ok", false): return PackedByteArray()
				if staff.has("bytes"): output.append_array(_length_field(13, staff.bytes))
				row += 1
			15:
				if field.wire != 2 or not field.payload.is_empty(): return PackedByteArray()
				if after.size() > 1: output.append_array(field.bytes)
			16:
				if field.wire != 2 or not field.payload.is_empty(): return PackedByteArray()
				if before[visibility] in after: output.append_array(field.bytes)
				visibility += 1
			_:
				return PackedByteArray()
	return output if groups == 1 and row == before.size() else PackedByteArray()


static func _anchors(bytes: PackedByteArray, before: Array[PackedByteArray], after: Array[PackedByteArray]) -> PackedByteArray:
	var anchors: Variant = _fields(bytes)
	if anchors == null or anchors.size() != 2: return PackedByteArray()
	var output := PackedByteArray()
	for index in anchors.size():
		var anchor: Dictionary = anchors[index]
		if anchor.number != 1 or anchor.wire != 2: return PackedByteArray()
		var address: Variant = _fields(anchor.payload)
		if address == null: return PackedByteArray()
		var ref := _unique(address, 2)
		if ref.is_empty() or ref.payload not in before: return PackedByteArray()
		if ref.payload in after:
			output.append_array(anchor.bytes)
			continue
		var replacement := after[0] if index == 0 else after[-1]
		var rewritten := PackedByteArray()
		for field: Dictionary in address:
			rewritten.append_array(_length_field(2, replacement) if field.number == 2 else field.bytes)
		output.append_array(_length_field(1, rewritten))
	return output


static func _system_staff(bytes: PackedByteArray, index: int, before: Array[PackedByteArray], after: Array[PackedByteArray]) -> Dictionary:
	var staff: Variant = _fields(bytes)
	if staff == null: return {}
	var ref := _unique(staff, 9)
	if ref.is_empty(): return {}
	if index < 0: return {"ok": true, "bytes": bytes} if ref.payload.is_empty() else {}
	if ref.payload != before[index]: return {}
	if ref.payload not in after: return {"ok": true}
	var output := PackedByteArray()
	for field: Dictionary in staff:
		if field.number != 12:
			output.append_array(field.bytes)
			continue
		if field.wire != 2: return {}
		var staff_formats: Variant = _fields(field.payload)
		if staff_formats == null or staff_formats.size() != before.size() - index: return {}
		var kept := PackedByteArray()
		for position in staff_formats.size():
			var format: Dictionary = staff_formats[position]
			if format.number != 11 or format.wire != 2: return {}
			if before[index + position] in after: kept.append_array(format.bytes)
		output.append_array(field.bytes if kept == field.payload else _length_field(12, kept))
	return {"ok": true, "bytes": output}


static func _track_id(bytes: PackedByteArray) -> int:
	var address: Variant = _fields(bytes)
	if address == null: return -1
	var values := {}
	for field: Dictionary in address:
		if field.number not in [1, 2, 3] or field.wire != 0 or values.has(field.number): return -1
		values[field.number] = field.value
	return int(values.get(1, 0))


static func _unique(fields: Array, number: int) -> Dictionary:
	var found := {}
	for field: Dictionary in fields:
		if field.number != number: continue
		if field.wire != 2 or not found.is_empty(): return {}
		found = field
	return found


static func _fields(bytes: PackedByteArray) -> Variant:
	var result: Array[Dictionary] = []
	var position := 0
	while position < bytes.size():
		var start := position
		var tag := _varint(bytes, position, 5)
		if tag.x < 8: return null
		position = tag.y
		var wire := tag.x & 7
		var field := {"number": tag.x >> 3, "wire": wire}
		match wire:
			0:
				var value := _varint(bytes, position, 10)
				if value.y < 0: return null
				field.value = value.x
				position = value.y
			1: position += 8
			2:
				var size := _varint(bytes, position, 5)
				if size.y < 0 or size.x < 0 or size.x > bytes.size() - size.y: return null
				position = size.y + size.x
				field.payload = bytes.slice(size.y, position)
			5: position += 4
			_: return null
		if position > bytes.size(): return null
		field.bytes = bytes.slice(start, position)
		result.append(field)
	return result


static func _varint(bytes: PackedByteArray, from: int, limit: int) -> Vector2i:
	var value := 0
	for offset in mini(limit, bytes.size() - from):
		var byte := int(bytes[from + offset])
		if offset < 5: value |= (byte & 127) << (offset * 7)
		if byte < 128:
			return Vector2i(value if value <= 0x7fffffff and offset < 5 else -1, from + offset + 1)
	return Vector2i(-1, -1)


static func _length_field(number: int, bytes: PackedByteArray) -> PackedByteArray:
	return _encode_varint((number << 3) | 2) + _encode_varint(bytes.size()) + bytes


static func _encode_varint(value: int) -> PackedByteArray:
	var output := PackedByteArray()
	while value >= 128:
		output.append((value & 127) | 128)
		value >>= 7
	output.append(value)
	return output
