extends RefCounted
## Keep the indexed full-score and single-track engraving views in step with GPIF.

const PARTS := "Content/PartConfiguration"
const LAYOUT := "Content/LayoutConfiguration"
const VIEWS := "Content/ScoreViews/"
const STYLES := "Content/Stylesheets/scoreview"
const ScoreView := preload("res://scripts/score_editor_gp_score_view.gd")
const MeasureView := preload("res://scripts/score_editor_gp_measure_view.gd")


static func with_members(archive: Dictionary, changes: Dictionary) -> Dictionary:
	var updated := archive.duplicate()
	for path: String in changes:
		if changes[path] == null: updated.erase(path)
		else: updated[path] = changes[path]
	return updated


static func measure_members(archive: Dictionary, xml: PackedByteArray, count: int, bar: int, insert: bool) -> Dictionary:
	var source := _score_views(xml)
	if source.is_empty() and archive.keys().any(_is_view_file): return {}
	var referenced := {}
	for row: Dictionary in source.get("rows", []): referenced[VIEWS + str(row.id) + ".gpsv"] = true
	var replacements := {}
	for path: String in archive:
		if path.get_extension().nocasecmp_to("gpsv") != 0: continue
		if not referenced.erase(path): return {}
		var result := MeasureView.rebase(archive[path], count, bar, insert)
		if result.is_empty(): return {}
		if result.bytes != archive[path]: replacements[path] = result.bytes
	return {"members": replacements} if referenced.is_empty() else {}


static func plan(archive: Dictionary, count: int, remove: int, xml := PackedByteArray(), name := "", track_refs := PackedInt32Array()) -> Dictionary:
	if count < 1 or (remove >= 0 and remove not in range(count)): return {}
	var has_view_files := archive.keys().any(_is_view_file)
	var custom := has_view_files or not xml.is_empty()
	var views := _view_members(archive, xml, count, remove, name, track_refs) if custom else {"members": {}, "patches": []}
	if views.is_empty(): return {}
	if not archive.has(PARTS):
		return {} if archive.has(LAYOUT) or custom else views
	var parts: PackedByteArray = archive[PARTS]
	if parts.size() < 4 or _integer(parts, 0) != count + 1: return {}
	var layout: PackedByteArray = archive.get(LAYOUT, PackedByteArray())
	if archive.has(LAYOUT) and layout.size() < 6 + count * 2: return {}
	var position := 4
	var layout_position := 6
	var view_count := count + 1 + (1 if remove < 0 else -1)
	var new_parts := _encode_integer(view_count)
	var new_layout := layout.slice(0, layout_position)
	for view in range(count + 1):
		if parts.size() < position + 5: return {}
		var groups := _integer(parts, position + 1)
		if groups != (count if view == 0 else 1) or parts.size() < position + 5 + groups: return {}
		var flags := parts.slice(position + 5, position + 5 + groups)
		var visible := layout.slice(layout_position, layout_position + groups)
		var multi_rest := parts[position]
		position += 5 + groups
		layout_position += groups
		if view == 0:
			if remove < 0:
				flags.append(3)
				# Keep the new staff out of a hand-engraved full score. It
				# receives its own visible track view just below.
				visible.append(0 if custom and not views.full_reflows else 255)
			else:
				if custom and not views.full_reflows and not views.full_changed and (visible.is_empty() or visible[remove] != 0):
					return {}
				flags.remove_at(remove)
				if not visible.is_empty(): visible.remove_at(remove)
		elif remove >= 0 and view == remove + 1: continue
		new_parts.append_array(PackedByteArray([multi_rest]) + _encode_integer(flags.size()) + flags)
		new_layout.append_array(visible)
	if remove < 0:
		new_parts.append_array(PackedByteArray([0, 0, 0, 0, 1, 3]))
		new_layout.append(255)
	new_parts.append_array(parts.slice(position))
	var members: Dictionary = views.members
	members[PARTS] = new_parts
	if archive.has(LAYOUT): members[LAYOUT] = new_layout + layout.slice(layout_position)
	return views


static func _is_view_file(path: String) -> bool:
	return path.get_extension().nocasecmp_to("gpsv") == 0 or path.to_lower().begins_with(STYLES.to_lower())


static func _view_members(archive: Dictionary, xml: PackedByteArray, count: int, remove: int, name: String,
		track_refs: PackedInt32Array) -> Dictionary:
	# GP8 associates these IDs with the indexed PartConfiguration entries.
	# Keep surviving IDs, engraving records and style records byte for byte.
	var source := _score_views(xml)
	var rows: Array = source.get("rows", [])
	if rows.size() != count + 1 or not archive.has(LAYOUT): return {}
	var owned := {}
	var highest := -1
	for row: Dictionary in rows:
		var filename := VIEWS + str(row.id) + ".gpsv"
		var style := STYLES + str(row.id) + ".gpss"
		if not archive.has(filename) or archive[filename].is_empty(): return {}
		owned[filename] = true
		if archive.has(style): owned[style] = true
		highest = maxi(highest, row.id)
	for path: String in archive:
		if _is_view_file(path) and not owned.has(path): return {}
	var full_path := VIEWS + str(rows[0].id) + ".gpsv"
	var full: PackedByteArray = archive[full_path]
	var reflows := _title_only(full)
	var full_changed := false
	var members := {}
	var patch := {}
	if remove < 0:
		if highest >= 0x7ffffffe: return {}
		var id := str(highest + 1)
		members[VIEWS + id + ".gpsv"] = _named_view(name)
		var default_style := STYLES + str(rows[0].id) + ".gpss"
		if archive.has(default_style): members[STYLES + id + ".gpss"] = archive[default_style]
		patch = {"from": source.end, "to": source.end, "bytes": ("<ScoreView id=\"%s\"/>\n" % id).to_utf8_buffer()}
	else:
		var layout: PackedByteArray = archive[LAYOUT]
		if layout.size() < 6 + count: return {}
		var trailing_hidden := remove == count - 1 and layout[6 + remove] == 0
		if not reflows and not trailing_hidden:
			if track_refs.size() != count: return {}
			var projected := ScoreView.without_track(full, track_refs, track_refs[remove])
			if projected.is_empty(): return {}
			full_changed = projected.changed
			if full_changed: members[full_path] = projected.bytes
		var removed: Dictionary = rows[remove + 1]
		members[VIEWS + str(removed.id) + ".gpsv"] = null
		var style := STYLES + str(removed.id) + ".gpss"
		if archive.has(style): members[style] = null
		patch = {"from": removed.begin, "to": removed.end, "bytes": PackedByteArray()}
	return {"members": members, "patches": [patch], "full_reflows": reflows, "full_changed": full_changed}


static func _score_views(xml: PackedByteArray) -> Dictionary:
	var parser := XMLParser.new()
	if xml.is_empty() or parser.open_buffer(xml) != OK: return {}
	var depth := 0
	var inside := false
	var end := -1
	var ids := {}
	var rows: Array[Dictionary] = []
	while parser.read() == OK:
		var kind := parser.get_node_type()
		if kind == XMLParser.NODE_ELEMENT:
			var tag := parser.get_node_name()
			if depth == 1 and tag == "ScoreViews":
				if inside or end >= 0 or parser.is_empty(): return {}
				inside = true
			elif inside:
				if depth != 2 or tag != "ScoreView" or not parser.is_empty() or parser.get_attribute_count() != 1:
					return {}
				var raw := parser.get_named_attribute_value_safe("id")
				var id := raw.to_int()
				if id < 0 or id >= 0x7fffffff or raw != str(id) or ids.has(id): return {}
				var begin := parser.get_node_offset()
				var after := xml.find(62, begin)
				if after <= begin: return {}
				ids[id] = true
				rows.append({"id": id, "begin": begin, "end": after + 1})
			if not parser.is_empty(): depth += 1
		elif kind == XMLParser.NODE_ELEMENT_END:
			depth -= 1
			if inside and depth == 1:
				end = parser.get_node_offset()
				inside = false
				break
	return {"rows": rows, "end": end} if end >= 0 else {}


static func _named_view(name: String) -> PackedByteArray:
	var title := name.to_utf8_buffer()
	var size := title.size()
	# ScoreView's title is length-delimited protobuf field 2.
	var data := PackedByteArray([0x12])
	while size >= 128:
		data.append((size & 127) | 128)
		size >>= 7
	data.append(size)
	return data + title


static func _title_only(data: PackedByteArray) -> bool:
	if data.size() < 2 or data[0] != 0x12: return false
	var size := 0
	for index in range(1, mini(data.size(), 6)):
		var value := int(data[index])
		size |= (value & 127) << ((index - 1) * 7)
		if value < 128: return data.size() == index + 1 + size
	return false


static func _integer(data: PackedByteArray, at: int) -> int:
	return (int(data[at]) << 24) | (int(data[at + 1]) << 16) | (int(data[at + 2]) << 8) | int(data[at + 3])


static func _encode_integer(value: int) -> PackedByteArray:
	return PackedByteArray([(value >> 24) & 255, (value >> 16) & 255, (value >> 8) & 255, value & 255])
