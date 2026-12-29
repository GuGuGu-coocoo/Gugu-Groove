extends RefCounted
## Rebase the measure addresses in an authored GP8 score view. Change local
## curve positions only if the edit changes their system's musical spacing.

const Wire := preload("res://scripts/score_editor_gp_score_view.gd")
const DRAWING_PREFIX := "type.googleapis.com/gp.core.view.protobuf."
const DRAWING_TYPES := ["BendView", "SlideView", "SlurView"]

# An integer specifies the protobuf wire type for a scalar or opaque leaf.
# Named messages are visited only where the GP8 layout stores references.
const VIEW_RECORDS := {
	"spacing": {1: "beat spacing"},
	"beat spacing": {1: "beat offset", 2: 5},
	"beat offset": {1: 0, 2: 0},
	"measure width": {1: 5, 2: 0},
	"staff address": {1: 0, 2: 0, 3: 0},
	"note index": {1: 0},
	"note path": {1: 0, 2: "note index"},
	"address": {1: 2, 2: "staff address", 3: 0, 5: "note index", 6: "note path"},
	"location": {1: "address"},
	"staff": {9: "staff address", 10: "system drawing", 11: "system columns", 12: "staff formats"},
	"system drawing": {1: "location", 9: 0, 11: "drawing type"},
	"drawing type": {1: 2, 2: "curve geometry"},
	"curve geometry": {1: "point"},
	"point": {1: 5, 2: 5},
	"system columns": {11: "system column"},
	"system column": {9: "annotation"},
	"annotation": {1: "location", 9: 0},
	"staff formats": {11: "staff format"},
	"staff format": {9: "default layout"},
	"default layout": {},
	"staff measure": {1: "location", 13: "positioned mark", 14: "positioned mark", 15: "positioned mark",
		16: "measure attachments", 17: "measure attachments", 18: "default layout"},
	"positioned mark": {1: "location", 18: 0, 19: 0},
	"measure attachments": {12: "default layout", 13: "default layout", 16: "positioned mark", 18: "positioned mark"},
}
const DRAWINGS := ["system drawing", "annotation", "positioned mark"]


static func rebase(bytes: PackedByteArray, count: int, bar: int, insert: bool) -> Dictionary:
	var view: Variant = _message(bytes, {2: 2, 3: 2, 4: 2, 5: 2})
	if view == null or count < 1 or bar < 0 or bar >= count: return {}
	var geometry: Variant = _geometry_plan(view, bar, insert)
	if geometry == null: return {}
	var layouts := 0
	var next_system := 0
	var staff_count := 0
	var output := PackedByteArray()
	for field: Dictionary in view:
		var payload: Variant
		match int(field.number):
			3:
				if insert and layouts == bar:
					var blank := _number_field(1, bar) + _number_field(2, bar + 1)
					if not geometry.is_empty():
						blank.append_array(Wire._length_field(4, _float_field(1, geometry.inserted_width)))
					output.append_array(Wire._length_field(3, blank + Wire._length_field(6, PackedByteArray())))
				payload = _measure(field.payload, layouts, bar, insert, geometry)
				layouts += 1
			4:
				var system := _system(field.payload, next_system, count, bar, insert, geometry)
				if system.is_empty(): return {}
				next_system += int(system.width)
				payload = system.bytes
			5:
				payload = _staff(field.payload, count, bar, insert)
				staff_count += 1
			_:
				output.append_array(field.bytes)
				continue
		if payload == null: return {}
		if payload.is_empty(): continue
		output.append_array(_replace(field, payload))
	if layouts == 0 and next_system == 0 and staff_count == 0: return {"bytes": bytes}
	if layouts != count or next_system != count or staff_count == 0: return {}
	return {"bytes": output}


static func _measure(bytes: PackedByteArray, ordinal: int, bar: int, insert: bool, geometry: Dictionary) -> Variant:
	var fields: Variant = _message(bytes, {1: 0, 2: 0, 4: 2, 6: 2})
	if fields == null or _integer(fields, 1, 0) != ordinal or _integer(fields, 2) != ordinal + 1: return null
	var next := _shift(ordinal, bar, insert)
	for field: Dictionary in fields:
		if field.number not in [4, 6]: continue
		var parsed: Variant = _rewrite(field.payload, "measure width" if field.number == 4 else "spacing", 0, 0, true)
		if parsed == null: return null
		if field.number == 4 and next >= 0 and geometry.get("widths", {}).has(ordinal):
			field.payload = _scaled_width(field.payload, float(geometry.widths[ordinal]))
			field.bytes = Wire._length_field(4, field.payload)
	return PackedByteArray() if next < 0 else _numbers(fields, {1: next, 2: next + 1})


static func _system(bytes: PackedByteArray, expected_start: int, count: int, bar: int, insert: bool, geometry: Dictionary) -> Dictionary:
	var fields: Variant = _message(bytes, {1: 2, 10: 0, 11: 0, 13: 2, 15: 2, 16: 2})
	if fields == null: return {}
	var first := _integer(fields, 10, 0)
	var width := _integer(fields, 11)
	if first != expected_start or width < 1 or first + width > count: return {}
	var contains := bar in range(first, first + width)
	var delta := 1 if insert else -1
	var next_first := first + (delta if first > bar else 0)
	var next_width := width + (delta if contains else 0)
	var output := PackedByteArray()
	var anchors := 0
	var staves := 0
	for field: Dictionary in fields:
		match int(field.number):
			1:
				var bounds: Variant = _system_bounds(field.payload, first, width, next_first, next_width)
				if bounds == null: return {}
				output.append_array(_replace(field, bounds))
				anchors += 1
			13:
				var staff: Variant = _rewrite(field.payload, "staff", count, bar, insert, geometry if contains else {})
				if staff == null: return {}
				output.append_array(_replace(field, staff.bytes))
				staves += 1
			_:
				output.append_array(field.bytes)
	if anchors != 1 or staves == 0: return {}
	if next_width == 0: return {"width": width, "bytes": PackedByteArray()}
	var rewritten: Array = Wire._fields(output)
	return {"width": width, "bytes": _numbers(rewritten, {10: next_first, 11: next_width})}


static func _system_bounds(bytes: PackedByteArray, first: int, width: int, next_first: int, next_width: int) -> Variant:
	var bounds: Variant = _message(bytes, {1: 2})
	if bounds == null or bounds.size() != 2: return null
	var output := PackedByteArray()
	for index in 2:
		var fields: Variant = _message(bounds[index].payload, {2: 2, 3: 0})
		var staff := Wire._unique(fields, 2) if fields != null else {}
		if staff.is_empty() or _message(staff.payload, VIEW_RECORDS["staff address"]) == null: return null
		if _integer(fields, 3, 0) != (first if index == 0 else width): return null
		output.append_array(_replace(bounds[index], _numbers(fields, {3: next_first if index == 0 else next_width})))
	return output


static func _staff(bytes: PackedByteArray, count: int, bar: int, insert: bool) -> Variant:
	var fields: Variant = _message(bytes, {1: 2, 2: 2})
	var staff := Wire._unique(fields, 1) if fields != null else {}
	if staff.is_empty() or _message(staff.payload, VIEW_RECORDS["staff address"]) == null: return null
	var ordinal := 0
	var output := PackedByteArray()
	for field: Dictionary in fields:
		if field.number != 2:
			output.append_array(field.bytes)
			continue
		var source := _staff_bar_address(field.payload)
		if source.is_empty() or source.staff != staff.payload or source.bar != ordinal: return null
		if insert and ordinal == bar: output.append_array(Wire._length_field(2, _blank_staff_bar(staff.payload, bar)))
		var measure: Variant = _rewrite(field.payload, "staff measure", count, bar, insert)
		if measure == null: return null
		if not measure.get("deleted", false): output.append_array(_replace(field, measure.bytes))
		ordinal += 1
	return output if ordinal == count else null


static func _staff_bar_address(bytes: PackedByteArray) -> Dictionary:
	var fields: Variant = Wire._fields(bytes)
	var key := Wire._unique(fields, 1) if fields != null else {}
	if key.is_empty(): return {}
	var wrapper: Variant = _message(key.payload, {1: 2})
	if wrapper == null or wrapper.size() != 1: return {}
	var address: Variant = _message(wrapper[0].payload, VIEW_RECORDS.address)
	var staff := Wire._unique(address, 2) if address != null else {}
	if staff.is_empty(): return {}
	return {"staff": staff.payload, "bar": _integer(address, 3, 0)}


static func _blank_staff_bar(staff: PackedByteArray, bar: int) -> PackedByteArray:
	var address := Wire._length_field(1, "0".to_utf8_buffer()) + Wire._length_field(2, staff) + _number_field(3, bar)
	var location := Wire._length_field(1, Wire._length_field(1, address))
	var rest_beat := Wire._length_field(1, Wire._length_field(1, address + Wire._length_field(5, PackedByteArray())))
	return location + Wire._length_field(13, rest_beat + _number_field(19, 1))


static func _rewrite(bytes: PackedByteArray, kind: String, count: int, bar: int, insert: bool, geometry := {}) -> Variant:
	var schema: Dictionary = VIEW_RECORDS[kind]
	var fields: Variant = _message(bytes, schema)
	if fields == null: return null
	if kind == "address":
		var index := _integer(fields, 3, 0)
		if index not in range(count): return null
		var updated := _shift(index, bar, insert)
		if updated < 0: return {"deleted": true}
	if kind == "drawing type":
		var type := Wire._unique(fields, 1)
		if type.is_empty(): return null
		var name: String = type.payload.get_string_from_utf8()
		# A drawing's GPIF address belongs to the containing record. A new
		# drawing type can follow that address without decoding its shape.
		if not name.begins_with(DRAWING_PREFIX) or name.trim_prefix(DRAWING_PREFIX) not in DRAWING_TYPES:
			return {"bytes": bytes}
	if kind == "point" and not geometry.is_empty(): return _move_point(fields, geometry)
	var output := PackedByteArray()
	for field: Dictionary in fields:
		var target: Variant = schema.get(int(field.number), -1)
		if target is int:
			output.append_array(field.bytes)
			continue
		var result: Variant = _rewrite(field.payload, target, count, bar, insert, geometry)
		if result == null: return null
		if result.get("deleted", false):
			if target not in DRAWINGS: return {"deleted": true}
			continue
		output.append_array(_replace(field, result.bytes))
	if kind == "address":
		output = _numbers(Wire._fields(output), {3: _shift(_integer(fields, 3, 0), bar, insert)})
	return {"bytes": output}


static func _geometry_plan(view: Array, bar: int, insert: bool) -> Variant:
	var measures: Array = view.filter(func(field: Dictionary) -> bool: return field.number == 3)
	for field: Dictionary in view:
		if field.number != 4: continue
		var system: Variant = Wire._fields(field.payload)
		if system == null: return null
		var first := _integer(system, 10, 0)
		var width := _integer(system, 11)
		if bar < first or bar >= first + width: continue
		if not _pinned_shape(system) or (width == 1 and not insert): return {}
		if first < 0 or first + width > measures.size(): return null
		var widths := {}
		var total := 0.0
		var start := 0.0
		for ordinal in range(first, first + width):
			var measure: Variant = Wire._fields(measures[ordinal].payload)
			if measure == null: return null
			var size := Wire._unique(measure, 4)
			var value := _measure_width(size.get("payload", PackedByteArray()))
			if not is_finite(value) or value <= 0.0: return null
			widths[ordinal] = value
			if ordinal < bar: start += value
			total += value
		var changed := total / float(width) if insert else -float(widths[bar])
		var ratio := total / (total + changed)
		for ordinal: int in widths: widths[ordinal] *= ratio
		return {"boundary": start, "delta": changed, "scale": ratio, "inserted_width": changed * ratio, "widths": widths}
	return {}


static func _pinned_shape(system: Array) -> bool:
	for staff: Dictionary in system:
		if staff.number != 13 or staff.wire != 2: continue
		var row: Variant = Wire._fields(staff.payload)
		if row == null: continue
		for drawing: Dictionary in row:
			if drawing.number != 10 or drawing.wire != 2: continue
			var object: Variant = Wire._fields(drawing.payload)
			if object == null: continue
			var shape := Wire._unique(object, 11)
			if shape.is_empty() or shape.wire != 2: continue
			var fields: Variant = Wire._fields(shape.payload)
			if fields == null: continue
			var positions := Wire._unique(fields, 2)
			if not positions.is_empty() and positions.wire == 2 and not positions.payload.is_empty(): return true
	return false


static func _measure_width(bytes: PackedByteArray) -> float:
	var fields: Variant = _message(bytes, VIEW_RECORDS["measure width"])
	if fields == null: return NAN
	for field: Dictionary in fields:
		if field.number == 1: return field.bytes.decode_float(field.bytes.size() - 4)
	return NAN


static func _scaled_width(bytes: PackedByteArray, width: float) -> PackedByteArray:
	var output := PackedByteArray()
	for field: Dictionary in Wire._fields(bytes):
		output.append_array(_float_field(1, width) if field.number == 1 else field.bytes)
	return output


static func _move_point(fields: Array, plan: Dictionary) -> Variant:
	var output := PackedByteArray()
	for field: Dictionary in fields:
		if field.number != 1:
			output.append_array(field.bytes)
			continue
		var x: float = field.bytes.decode_float(field.bytes.size() - 4)
		if not is_finite(x): return null
		if x >= float(plan.boundary):
			if plan.delta > 0: x += float(plan.delta)
			else: x = maxf(float(plan.boundary), x + float(plan.delta))
		output.append_array(_float_field(1, x * float(plan.scale)))
	return {"bytes": output}


static func _message(bytes: PackedByteArray, schema: Dictionary) -> Variant:
	var fields: Variant = Wire._fields(bytes)
	if fields == null: return null
	for field: Dictionary in fields:
		# Protobuf extensions travel with their owner. Only interpret fields
		# whose role is known, and verify their wire type before decoding.
		if not schema.has(int(field.number)): continue
		var expected: Variant = schema[int(field.number)]
		if int(field.wire) != (expected if expected is int else 2): return null
	return fields


static func _integer(fields: Array, name: int, missing := -1) -> int:
	var found := false
	var value := missing
	for field: Dictionary in fields:
		if int(field.number) != name: continue
		if found or int(field.wire) != 0 or int(field.value) < 0: return -1
		found = true
		value = int(field.value)
	return value


static func _shift(ordinal: int, bar: int, insert: bool) -> int:
	if ordinal < bar: return ordinal
	if not insert and ordinal == bar: return -1
	return ordinal + (1 if insert else -1)


static func _numbers(fields: Array, values: Dictionary) -> PackedByteArray:
	var missing := values.duplicate()
	var output := PackedByteArray()
	for field: Dictionary in fields:
		var number := int(field.number)
		if not values.has(number):
			output.append_array(field.bytes)
			continue
		var next := int(values[number])
		missing.erase(number)
		if field.value == next: output.append_array(field.bytes)
		elif next != 0: output.append_array(_number_field(number, next))
	for number: int in missing:
		if int(missing[number]) != 0: output.append_array(_number_field(number, int(missing[number])))
	return output


static func _number_field(number: int, value: int) -> PackedByteArray:
	return Wire._encode_varint(number << 3) + Wire._encode_varint(value)


static func _float_field(number: int, value: float) -> PackedByteArray:
	var bytes := Wire._encode_varint((number << 3) | 5)
	var at := bytes.size()
	bytes.resize(at + 4)
	bytes.encode_float(at, value)
	return bytes


static func _replace(field: Dictionary, bytes: PackedByteArray) -> PackedByteArray:
	return field.bytes if bytes == field.payload else Wire._length_field(int(field.number), bytes)
