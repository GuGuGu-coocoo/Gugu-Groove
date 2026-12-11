extends RefCounted
## Replace the selected score member without recompressing the rest of an MXL.

const LOCAL := 0x04034b50
const CENTRAL := 0x02014b50
const DESCRIPTOR := 0x08074b50
const DATA_DESCRIPTOR := 8
const LOCAL_BYTES := 30
const CENTRAL_BYTES := 46
const CRC_POLYNOMIAL := 0xedb88320


static func replace_score(zip: PackedByteArray, end: int, root: String, xml: PackedByteArray) -> PackedByteArray:
	if end < 0 or xml.is_empty(): return PackedByteArray()
	var directory := zip.decode_u32(end + 16)
	var entries := _entries(zip, directory, end)
	if not entries.has(root): return PackedByteArray()
	var entry: Dictionary = entries[root]
	var local: int = entry.local
	var header_end: int = entry.header_end
	var old_end: int = entry.data_end
	var method: int = entry.method
	var data := xml
	if method == 8:
		# Godot's DEFLATE is zlib-wrapped. A ZIP member uses raw DEFLATE.
		var wrapped := xml.compress(FileAccess.COMPRESSION_DEFLATE)
		if wrapped.size() <= 6 or (wrapped[0] & 15) != 8 or (wrapped[1] & 32) != 0: return PackedByteArray()
		data = wrapped.slice(2, -4)
	var crc := _crc32(xml)
	var header := zip.slice(local, header_end)
	var descriptor := PackedByteArray()
	if entry.flags & DATA_DESCRIPTOR:
		var fields := _descriptor_fields(zip, entry, directory)
		if fields < 0: return PackedByteArray()
		descriptor = zip.slice(old_end, fields + 12)
		descriptor.encode_u32(fields - old_end, crc)
		descriptor.encode_u32(fields - old_end + 4, data.size())
		descriptor.encode_u32(fields - old_end + 8, xml.size())
		old_end = fields + 12
	_write_sizes(header, 14, crc, data.size(), xml.size(), entry.flags & DATA_DESCRIPTOR)
	for other: Dictionary in entries.values():
		if other.local > local and other.local < old_end: return PackedByteArray()
	var difference := header_end + data.size() + descriptor.size() - old_end
	var central := zip.slice(directory)
	for name: String in entries:
		var item: Dictionary = entries[name]
		var cursor: int = item.central - directory
		if name == root: _write_sizes(central, cursor + 16, crc, data.size(), xml.size())
		elif item.local > local: central.encode_u32(cursor + 42, int(item.local) + difference)
	central.encode_u32(end - directory + 16, directory + difference)
	return zip.slice(0, local) + header + data + descriptor + zip.slice(old_end, directory) + central


static func _entries(zip: PackedByteArray, directory: int, end: int) -> Dictionary:
	var entries := {}
	var cursor := directory
	var locals := {}
	for _index in range(zip.decode_u16(end + 10)):
		if cursor < 0 or cursor + CENTRAL_BYTES > end or zip.decode_u32(cursor) != CENTRAL: return {}
		var size := zip.decode_u16(cursor + 28)
		var name_start := cursor + CENTRAL_BYTES
		var name_end := name_start + size
		var next := name_end + zip.decode_u16(cursor + 30) + zip.decode_u16(cursor + 32)
		if next > end: return {}
		var raw_name := zip.slice(name_start, name_end)
		var name := raw_name.get_string_from_utf8()
		var local := zip.decode_u32(cursor + 42)
		var flags := zip.decode_u16(cursor + 8)
		var method := zip.decode_u16(cursor + 10)
		if entries.has(name) or locals.has(local) or local + LOCAL_BYTES > directory or zip.decode_u32(local) != LOCAL: return {}
		if flags != zip.decode_u16(local + 6) or method != zip.decode_u16(local + 8): return {}
		if flags & 1 or method not in [0, 8] or zip.decode_u16(local + 26) != size: return {}
		var header_end := local + LOCAL_BYTES + size + zip.decode_u16(local + 28)
		var packed := zip.decode_u32(cursor + 20)
		var data_end := header_end + packed
		if data_end > directory or zip.slice(local + LOCAL_BYTES, local + LOCAL_BYTES + size) != raw_name: return {}
		var crc := zip.decode_u32(cursor + 16)
		var unpacked := zip.decode_u32(cursor + 24)
		if ((flags & DATA_DESCRIPTOR) == 0 and
				(zip.decode_u32(local + 14) != crc or zip.decode_u32(local + 18) != packed or zip.decode_u32(local + 22) != unpacked)): return {}
		entries[name] = {"central": cursor, "local": local, "header_end": header_end, "data_end": data_end, "packed": packed,
			"unpacked": unpacked, "crc": crc, "method": method, "flags": flags}
		locals[local] = true
		cursor = next
	var offsets := entries.values()
	offsets.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return a.local < b.local)
	for index in range(1, offsets.size()):
		if offsets[index - 1].data_end > offsets[index].local: return {}
	return entries if cursor == end else {}


static func _descriptor_fields(zip: PackedByteArray, entry: Dictionary, directory: int) -> int:
	var at: int = entry.data_end
	for fields: int in [at, at + 4]:
		if fields + 12 > directory or (fields != at and zip.decode_u32(at) != DESCRIPTOR): continue
		if zip.decode_u32(fields) == entry.crc and zip.decode_u32(fields + 4) == entry.packed and zip.decode_u32(fields + 8) == entry.unpacked:
			return fields
	return -1


static func _write_sizes(header: PackedByteArray, crc_at: int, crc: int, packed: int, unpacked: int, defer := 0) -> void:
	if not defer or header.decode_u32(crc_at) != 0: header.encode_u32(crc_at, crc)
	if not defer or header.decode_u32(crc_at + 4) != 0: header.encode_u32(crc_at + 4, packed)
	if not defer or header.decode_u32(crc_at + 8) != 0: header.encode_u32(crc_at + 8, unpacked)


static func _crc32(data: PackedByteArray) -> int:
	var table := PackedInt64Array()
	table.resize(256)
	for index in table.size():
		var value := index
		for _bit in range(8):
			value = (value >> 1) ^ (CRC_POLYNOMIAL if value & 1 else 0)
		table[index] = value
	var crc := 0xffffffff
	for byte: int in data:
		crc = table[(crc ^ byte) & 255] ^ (crc >> 8)
	return crc ^ 0xffffffff
