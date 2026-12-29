extends RefCounted
## Shared read-only catalogue and record metadata. Importing a chart must not load the editor.

const TrackRevision := preload("res://scripts/score_track_revision.gd")
const MAX_SOURCE_BYTES := 16 * 1024 * 1024
const MAX_ARCHIVE_BYTES := 64 * 1024 * 1024
const MAX_ARCHIVE_ENTRIES := 256
const CONTAINER_PATH := "META-INF/container.xml"
const Revision := preload("res://scripts/score_editor_musicxml_revision.gd")


static func read_record_identity(path: String) -> Dictionary:
	var extension := path.get_extension().to_lower()
	if extension == "mxl":
		var absolute := ProjectSettings.globalize_path(path)
		var bytes := _read_bytes(absolute)
		if bytes.is_empty(): return {}
		var xml := _read_archive_score(absolute, bytes)
		return _identity_from_xml(xml, bytes)
	if extension not in ["xml", "musicxml"]: return {}
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null: return {}
	var length := file.get_length()
	if length > MAX_SOURCE_BYTES or length <= Revision.SUFFIX.length(): return {}
	file.seek(length - Revision.SUFFIX.length())
	if file.get_buffer(Revision.SUFFIX.length()) != Revision.SUFFIX.to_ascii_buffer(): return {}
	var offset := maxi(0, length - Revision.MAX_FOOTER_BYTES)
	file.seek(offset)
	if Revision.find_footer(file.get_buffer(length - offset)) < 0: return {}
	file.seek(0)
	var xml := file.get_buffer(length)
	return _identity_from_xml(xml, xml)


static func _identity_from_xml(xml: PackedByteArray, source: PackedByteArray) -> Dictionary:
	var split := Revision.split(xml)
	if not split["found"]: return {}
	if split.has("id"): return TrackRevision.identity(split)
	# A stale footer must not fall back to a prior fixed or bundled identity.
	return {"id": "score:" + Revision.digest(source)}


static func _local_name(name: String) -> String:
	return name.get_slice(":", name.get_slice_count(":") - 1)


static func _read_bytes(path: String) -> PackedByteArray:
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null or file.get_length() > MAX_SOURCE_BYTES: return PackedByteArray()
	return file.get_buffer(file.get_length())


static func _read_archive_score(path: String, input: PackedByteArray) -> PackedByteArray:
	# History lookup only needs the main XML member, not backing or extras.
	var sizes := _zip_sizes(input)
	if not sizes.has(CONTAINER_PATH): return PackedByteArray()
	var reader := ZIPReader.new()
	if reader.open(path) != OK: return PackedByteArray()
	var container := reader.read_file(CONTAINER_PATH, true)
	if container.size() != sizes[CONTAINER_PATH]: return PackedByteArray()
	var root := _mxl_root(container)
	if root.is_empty() or not sizes.has(root) or root == CONTAINER_PATH: return PackedByteArray()
	var contents := reader.read_file(root, true)
	return contents if contents.size() == sizes[root] else PackedByteArray()


static func _zip_sizes(input: PackedByteArray) -> Dictionary:
	# Inspect sizes before ZIPReader allocates uncompressed entries.
	var end := _zip_end_offset(input)
	if end < 0 or input.decode_u32(end + 4) != 0: return {}
	var total := input.decode_u16(end + 10)
	var size := input.decode_u32(end + 12)
	var cursor := input.decode_u32(end + 16)
	if total != input.decode_u16(end + 8) or total > MAX_ARCHIVE_ENTRIES or cursor + size != end: return {}
	var length_sum := 0
	var sizes := {}
	for _index in range(total):
		if cursor + 46 > end or input.decode_u32(cursor) != 0x02014b50: return {}
		var flags := input.decode_u16(cursor + 8)
		var method := input.decode_u16(cursor + 10)
		var length := input.decode_u32(cursor + 24)
		var name_size := input.decode_u16(cursor + 28)
		var next := cursor + 46 + name_size + input.decode_u16(cursor + 30) + input.decode_u16(cursor + 32)
		length_sum += length
		if flags & 1 or method not in [0, 8] or next > end or length_sum > MAX_ARCHIVE_BYTES: return {}
		var name := input.slice(cursor + 46, cursor + 46 + name_size).get_string_from_utf8()
		if not _safe_archive_path(name) or sizes.has(name): return {}
		sizes[name] = length
		cursor = next
	return sizes if cursor == end else {}


static func _zip_end_offset(input: PackedByteArray) -> int:
	for offset in range(input.size() - 22, maxi(0, input.size() - 65557) - 1, -1):
		if input.decode_u32(offset) == 0x06054b50 and offset + 22 + input.decode_u16(offset + 20) == input.size(): return offset
	return -1


static func _safe_archive_path(path: String) -> bool:
	if path.is_empty() or path.begins_with("/") or "\\" in path or ":" in path: return false
	return not ".." in path.split("/")


static func _mxl_root(container: PackedByteArray) -> String:
	var parser := XMLParser.new()
	if parser.open_buffer(container) != OK: return ""
	while parser.read() == OK:
		if parser.get_node_type() == XMLParser.NODE_ELEMENT and _local_name(parser.get_node_name()) == "rootfile":
			return parser.get_named_attribute_value_safe("full-path")
	return ""
