extends RefCounted
## Keep the indexed full-score and single-track engraving views in step with GPIF.

const PARTS := "Content/PartConfiguration"
const LAYOUT := "Content/LayoutConfiguration"
const VIEWS := "Content/ScoreViews/"
const STYLES := "Content/Stylesheets/scoreview"
const ORIGINALS := "Content/GuguGroove/OriginalLayouts/"
const MAX_VIEWS := 256 # Bounded by the native writer's ZIP member limit.
const ScoreView := preload("res://scripts/score_editor_gp_score_view.gd")
const MeasureView := preload("res://scripts/score_editor_gp_measure_view.gd")


static func with_members(archive: Dictionary, changes: Dictionary) -> Dictionary:
	var updated := archive.duplicate()
	for path: String in changes:
		if changes[path] == null: updated.erase(path)
		else: updated[path] = changes[path]
	# GP ZIPs may omit directory entries. Godot's ZIPPacker recreates the
	# immediate parent when writing a file. Include it before byte verification.
	var ordered := {}
	for path: String in updated:
		if not path.ends_with("/") and path.contains("/"):
			var directory := path.get_base_dir() + "/"
			if not ordered.has(directory): ordered[directory] = PackedByteArray()
		ordered[path] = updated[path]
	return ordered


static func measure_members(archive: Dictionary, xml: PackedByteArray, count: int, bar: int, insert: bool) -> Dictionary:
	if count < 1 or bar < 0 or bar >= count or (not insert and count == 1): return {}
	var replacements := {}
	for row: Dictionary in _score_views(xml).get("rows", []):
		var path := VIEWS + str(row.id) + ".gpsv"
		var data: PackedByteArray = archive.get(path, PackedByteArray())
		var result := MeasureView.rebase(data, count, bar, insert) if not data.is_empty() else {}
		if result.is_empty():
			_reflow(archive, replacements, path)
		elif result.bytes != data:
			replacements[path] = result.bytes
	return {"members": replacements}


# Retain an unprojectable resource in the same ZIP, outside the active view
# namespace. An existing recovery payload always belongs to an earlier edit.
static func _preserve(archive: Dictionary, changes: Dictionary, path: String, original: Variant = null) -> void:
	if original == null: original = archive.get(path)
	if original == null: return
	var backup := ORIGINALS + path + ".bin"
	var version := 1
	while archive.has(backup):
		if archive[backup] == original: return
		version += 1
		backup = ORIGINALS + path + ".%d.bin" % version
	changes[backup] = original


static func _reflow(archive: Dictionary, changes: Dictionary, path: String) -> void:
	_preserve(archive, changes, path)
	# A title-only view lets GP regenerate positional data using its original
	# stylesheet. Only this view is reset, never the musical record or siblings.
	var fields: Variant = ScoreView._fields(archive.get(path, PackedByteArray()))
	var title := ScoreView._unique(fields, 2) if fields != null else {}
	changes[path] = title.get("bytes", _named_view(""))


static func plan(archive: Dictionary, count: int, remove: int, xml := PackedByteArray(), name := "", track_refs := PackedInt32Array()) -> Dictionary:
	if count < 1 or (remove >= 0 and remove not in range(count)): return {}
	# An orphaned .gpsv in a GP7 ZIP has no binding. Do not edit it or try to
	# infer its owner from the filename.
	var custom := not xml.is_empty()
	var changes := {}
	var patches: Array[Dictionary] = []
	if not custom and not archive.has(PARTS) and not archive.has(LAYOUT):
		return {"members": changes, "patches": patches}
	var rows := []
	if custom:
		var source := _score_views(xml)
		if source.is_empty(): return {}
		if source.valid and source.rows.size() >= count + 1 and source.rows.size() <= MAX_VIEWS:
			rows = source.rows
		patches.append(_edit_index(archive, changes, xml, source, rows, count, remove, name))
	var configs := _configuration(archive, changes, count, maxi(rows.size(), count + 1) if custom else 0)
	for index in configs.views.size():
		var view: Dictionary = configs.views[index]
		if index > 0 and index <= count:
			if not rows.is_empty() and index != remove + 1:
				var path := VIEWS + str(rows[index].id) + ".gpsv"
				if not archive.has(path) or archive[path].is_empty(): _reflow(archive, changes, path)
			continue
		# The full score and additional ensembles each own their own staff
		# selection. Do not disturb the engraving of another ensemble.
		var manual := false
		if not rows.is_empty():
			var path := VIEWS + str(rows[index].id) + ".gpsv"
			manual = _project(archive, changes, path, view.visible, remove, track_refs)
		if remove < 0:
			view.flags.append(3)
			view.visible.append(0 if manual else 255)
		else:
			var removed_visible: bool = view.visible[remove] != 0
			view.flags.remove_at(remove)
			view.visible.remove_at(remove)
			if removed_visible and not view.visible.is_empty() and view.visible.count(0) == view.visible.size():
				view.visible[0] = 255
	if remove >= 0:
		configs.views.remove_at(remove + 1)
	else:
		configs.views.insert(count + 1, {"multi_rest": 0, "flags": PackedByteArray([3]), "visible": PackedByteArray([255])})
	var parts := _encode_integer(configs.views.size())
	var layout: PackedByteArray = configs.header
	for view: Dictionary in configs.views:
		parts.append(view.multi_rest)
		parts.append_array(_encode_integer(view.flags.size()))
		parts.append_array(view.flags)
		layout.append_array(view.visible)
	changes[PARTS] = parts + configs.parts_tail
	if custom or archive.has(LAYOUT): changes[LAYOUT] = layout + configs.layout_tail
	return {"members": changes, "patches": patches}


static func _edit_index(archive: Dictionary, changes: Dictionary, xml: PackedByteArray, source: Dictionary,
		rows: Array, count: int, remove: int, name: String) -> Dictionary:
	if rows.is_empty():
		# An ambiguous GPIF index cannot establish ownership. Keep its original
		# view files untouched and create a new set of unambiguous bindings.
		_preserve(archive, changes, "ScoreViews.xml", xml.slice(source.begin, source.end))
		var rebuilt := ""
		for index in count + 1 + (1 if remove < 0 else -1):
			var id := _add_view(archive, changes, name if remove < 0 and index == count + 1 else "")
			rebuilt += '<ScoreView id="%d"/>\n' % id
		return {"from": source.begin, "to": source.end, "bytes": rebuilt.to_utf8_buffer()}
	if remove < 0:
		var id := _add_view(archive, changes, name, rows)
		var style := STYLES + str(rows[0].id) + ".gpss"
		if archive.has(style): changes[STYLES + str(id) + ".gpss"] = archive[style]
		var at := int(rows[count + 1].begin if rows.size() > count + 1 else source.end)
		return {"from": at, "to": at, "bytes": ('<ScoreView id="%d"/>\n' % id).to_utf8_buffer()}
	var row: Dictionary = rows[remove + 1]
	changes[VIEWS + str(row.id) + ".gpsv"] = null
	var style := STYLES + str(row.id) + ".gpss"
	if archive.has(style): changes[style] = null
	return {"from": row.begin, "to": row.end, "bytes": PackedByteArray()}


static func _project(archive: Dictionary, changes: Dictionary, path: String, visible: PackedByteArray,
		remove: int, refs: PackedInt32Array) -> bool:
	var bytes: PackedByteArray = archive.get(path, PackedByteArray())
	if not bytes.is_empty() and _title_only(bytes): return false
	if not bytes.is_empty() and remove < 0: return true
	if not bytes.is_empty() and refs.size() == visible.size():
		var projected := ScoreView.without_track(bytes, refs, refs[remove])
		if projected.get("changed", false):
			changes[path] = projected.bytes
			return true
		if not projected.is_empty() and visible[remove] == 0: return true
	_reflow(archive, changes, path)
	return false


static func _configuration(archive: Dictionary, changes: Dictionary, count: int, rows: int) -> Dictionary:
	var parts: PackedByteArray = archive.get(PARTS, PackedByteArray())
	var layout: PackedByteArray = archive.get(LAYOUT, PackedByteArray())
	var total := _integer(parts, 0) if parts.size() >= 4 else 0
	# In addition to the full score and one part per track, a project may
	# have further ensemble layouts. Bound untrusted counts by the file size.
	var expected := rows if rows > 0 else count + 1
	if rows == 0 and total > expected and total <= MAX_VIEWS and 4 + 6 * count + (total - count) * (5 + count) <= parts.size():
		expected = total
	var views: Array[Dictionary] = []
	var position := 4
	var visibility := 6
	var parts_ok := total == expected
	var layout_ok := layout.size() >= 6
	for index in expected:
		var width := 1 if index > 0 and index <= count else count
		parts_ok = parts_ok and position + 5 + width <= parts.size() and _integer(parts, position + 1) == width
		layout_ok = layout_ok and visibility + width <= layout.size()
		var flags := parts.slice(position + 5, position + 5 + width) if parts_ok else PackedByteArray()
		var visible := layout.slice(visibility, visibility + width) if layout_ok else PackedByteArray()
		if not parts_ok:
			flags.resize(width)
			flags.fill(3)
		if not layout_ok:
			visible.resize(width)
			visible.fill(255)
		views.append({"multi_rest": parts[position] if parts_ok else 0, "flags": flags, "visible": visible})
		position += 5 + width
		visibility += width
	if not parts_ok: _preserve(archive, changes, PARTS)
	if not layout_ok: _preserve(archive, changes, LAYOUT)
	return {"views": views, "header": layout.slice(0, 6) if layout.size() >= 6 else PackedByteArray([0, 0, 0, 4, 0, 0]),
		"parts_tail": parts.slice(position) if parts_ok else _encode_integer(1),
		"layout_tail": layout.slice(visibility) if layout_ok else PackedByteArray()}


static func _add_view(archive: Dictionary, changes: Dictionary, name: String, rows := []) -> int:
	var id := 1
	var taken := {}
	for row: Dictionary in rows:
		taken[row.id] = true
		id = maxi(id, int(row.id) + 1)
	if id >= 0x7fffffff: id = 1
	while taken.has(id) or archive.has(VIEWS + str(id) + ".gpsv") or archive.has(STYLES + str(id) + ".gpss") \
			or changes.has(VIEWS + str(id) + ".gpsv"):
		id += 1
	changes[VIEWS + str(id) + ".gpsv"] = _named_view(name)
	return id


static func _score_views(xml: PackedByteArray) -> Dictionary:
	var parser := XMLParser.new()
	if xml.is_empty() or parser.open_buffer(xml) != OK: return {}
	var depth := 0
	var begin := -1
	var valid := true
	var ids := {}
	var rows: Array[Dictionary] = []
	while parser.read() == OK:
		var kind := parser.get_node_type()
		if kind == XMLParser.NODE_ELEMENT:
			var tag := parser.get_node_name()
			if depth == 1 and tag == "ScoreViews" and not parser.is_empty():
				begin = xml.find(62, parser.get_node_offset()) + 1
			elif begin >= 0 and depth == 2 and tag == "ScoreView":
				var raw := parser.get_named_attribute_value_safe("id")
				var id := raw.to_int()
				if id < 0 or id >= 0x7fffffff or raw != str(id) or ids.has(id): valid = false
				var at := parser.get_node_offset()
				ids[id] = true
				rows.append({"id": id, "begin": at, "end": xml.find(62, at) + 1})
			if not parser.is_empty(): depth += 1
		elif kind == XMLParser.NODE_ELEMENT_END:
			depth -= 1
			if begin < 0: continue
			if depth == 2 and parser.get_node_name() == "ScoreView":
				rows[-1].end = xml.find(62, parser.get_node_offset()) + 1
			if depth == 1:
				return {"rows": rows, "begin": begin, "end": parser.get_node_offset(), "valid": valid}
	return {}


static func _named_view(name: String) -> PackedByteArray:
	return ScoreView._length_field(2, name.to_utf8_buffer())


static func _title_only(data: PackedByteArray) -> bool:
	var field := ScoreView._varint(data, 1, 5)
	return data.size() > 1 and data[0] == 0x12 and field.x >= 0 and data.size() == field.y + field.x


static func _integer(data: PackedByteArray, at: int) -> int:
	return (int(data[at]) << 24) | (int(data[at + 1]) << 16) | (int(data[at + 2]) << 8) | int(data[at + 3])


static func _encode_integer(value: int) -> PackedByteArray:
	return PackedByteArray([(value >> 24) & 255, (value >> 16) & 255, (value >> 8) & 255, value & 255])
