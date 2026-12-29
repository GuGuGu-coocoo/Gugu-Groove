extends RefCounted
## Each list owns one collection.json. Keys are paths relative to that list,
## never localized captions or absolute machine-specific paths.

const FILE := "collection.json"
const LibraryTitle := preload("res://scripts/library_title.gd")

# ZIP imports, loose score imports and drag-and-drop can publish from different
# threads. Serialize each table read/modify/write, not the score parsing.
static var _writer := Mutex.new()


static func key_for(folder: String, path: String) -> String:
	return path.trim_prefix(folder.trim_suffix("/") + "/")


static func number(value: Variant) -> Variant:
	if value is int or (value is float and is_finite(value)): return value
	return null


static func read_table(folder: String) -> Dictionary:
	var path := folder.path_join(FILE)
	if not FileAccess.file_exists(path): return {}
	var data: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	return data.order if data is Dictionary and data.get("order") is Dictionary else {}


static func before(a: Dictionary, b: Dictionary) -> bool:
	var left: Variant = a.get("order")
	var right: Variant = b.get("order")
	if left == null and right != null: return false
	if left != null and right == null: return true
	if left != right: return left < right
	var natural := str(a.get("sort_name", a.path)).naturalnocasecmp_to(str(b.get("sort_name", b.path)))
	return natural < 0 if natural != 0 else str(a.path) < str(b.path)


static func append_paths(folder: String, paths: Array[String]) -> Error:
	_writer.lock()
	var table := read_table(folder)
	var last := -INF
	for value: Variant in table.values():
		if number(value) != null: last = maxf(last, value)
	var next := last + 1 if is_finite(last) else 1.0
	var changed := false
	for path in paths:
		var key := key_for(folder, path)
		if number(table.get(key)) != null: continue
		table[key] = next
		next += 1
		changed = true
	var status := _save({folder: table}) if changed else OK
	_writer.unlock()
	return status


static func remove_path(folder: String, path: String) -> Error:
	_writer.lock()
	var table := read_table(folder)
	var status := _save({folder: table}) if table.erase(key_for(folder, path)) else OK
	_writer.unlock()
	return status


static func replace_path(folder: String, previous: String, current: String) -> Error:
	if previous == current: return OK
	_writer.lock()
	var table := read_table(folder)
	var old_key := key_for(folder, previous)
	var status := OK
	if table.has(old_key):
		table[key_for(folder, current)] = table[old_key]
		table.erase(old_key)
		status = _save({folder: table})
	_writer.unlock()
	return status


## A collection's display name and its order share the same document. Read it
## under the existing writer lock so a concurrent import keeps its new ranks.
static func rename_title(path: String, title: String, locale: String, collection: bool) -> Error:
	title = title.strip_edges()
	if title.is_empty(): return ERR_INVALID_PARAMETER
	_writer.lock()
	var data: Variant = JSON.parse_string(FileAccess.get_file_as_string(path)) if FileAccess.file_exists(path) else {}
	var status := ERR_FILE_CORRUPT
	if data is Dictionary:
		var text := LibraryTitle.encode(data, title, locale, collection)
		status = _replace(path, text.to_utf8_buffer())
	_writer.unlock()
	return status


## Build the new order from the complete list, even if the player searched.
## Unnumbered items after the drop stay eligible for natural ordering.
static func _rank(folder: String, rows: Array[Dictionary], index: int) -> Dictionary:
	var table := {}
	var last := index
	for i in range(rows.size() - 1, index, -1):
		if rows[i].get("order") != null:
			last = i
			break
	for i in last + 1:
		table[key_for(folder, rows[i].path)] = i + 1
	# Keep keys for temporarily unavailable scores or a concurrent import.
	table.merge(read_table(folder))
	return table


static func _insertion(rows: Array[Dictionary], target: String, after: bool) -> int:
	if target.is_empty(): return rows.size()
	for i in rows.size():
		if rows[i].path == target: return i + int(after)
	return -1


static func move(folder: String, entries: Array[Dictionary], source: String, target: String, after: bool) -> Error:
	return move_many(folder, entries, [source], target, after or target.is_empty())


## Split at the requested gap before removing any selected rows. This makes
## drops next to a selected item unambiguous, even for disjoint selections.
static func move_many(folder: String, entries: Array[Dictionary], sources: Array[String],
		target: String, after: bool) -> Error:
	if sources.is_empty(): return ERR_INVALID_PARAMETER
	var gap := 0 if target.is_empty() and not after else _insertion(entries, target, after)
	if gap < 0: return ERR_DOES_NOT_EXIST
	var selected := {}
	for path in sources: selected[path] = true
	var reordered: Array[Dictionary] = []
	var moved: Array[Dictionary] = []
	var tail: Array[Dictionary] = []
	for i in entries.size():
		var row := entries[i]
		if selected.has(row.path): moved.append(row)
		elif i < gap: reordered.append(row)
		else: tail.append(row)
	if moved.size() != sources.size(): return ERR_DOES_NOT_EXIST
	reordered.append_array(moved)
	var last := reordered.size() - 1
	reordered.append_array(tail)
	if reordered == entries: return OK
	_writer.lock()
	var table := _rank(folder, reordered, last)
	var status := _save({folder: table})
	_writer.unlock()
	if status != OK: return status
	for entry: Dictionary in reordered:
		entry.order = number(table.get(key_for(folder, entry.path)))
	entries.assign(reordered)
	return OK


## Called after the bundle has moved. A failure returns control to the file
## mover so it can put the original bundle back.
static func transfer(source_folder: String, source: String, folder: String, rows: Array[Dictionary],
		target: String, after: bool, new_path: String) -> Error:
	return transfer_many(source_folder, folder, rows, target, after, {source: new_path})


static func transfer_many(source_folder: String, folder: String, rows: Array[Dictionary],
		target: String, after: bool, paths: Dictionary) -> Error:
	if paths.is_empty() or source_folder == folder: return ERR_INVALID_PARAMETER
	var to := _insertion(rows, target, after)
	if to < 0: return ERR_DOES_NOT_EXIST
	var reordered := rows.slice(0, to)
	for source: String in paths: reordered.append({"path": paths[source]})
	reordered.append_array(rows.slice(to))
	_writer.lock()
	var old := read_table(source_folder)
	for source: String in paths: old.erase(key_for(source_folder, source))
	var status := _save({source_folder: old, folder: _rank(folder, reordered, to + paths.size() - 1)})
	_writer.unlock()
	return status


## Validate both documents before publishing either. Preserve all other fields
## (including the book's score IDs and the collection's translations).
static func _save(tables: Dictionary) -> Error:
	var changes: Array[Dictionary] = []
	for folder: String in tables:
		var path := folder.path_join(FILE)
		var exists := FileAccess.file_exists(path)
		var original := FileAccess.get_file_as_bytes(path) if exists else PackedByteArray()
		var data: Variant = JSON.parse_string(original.get_string_from_utf8()) if exists else {}
		if not data is Dictionary: return ERR_FILE_CORRUPT
		data["order"] = tables[folder]
		var bytes := _encode(original.get_string_from_utf8(), data).to_utf8_buffer()
		changes.append({"path": path, "before": original, "after": bytes, "exists": exists})
	for i in changes.size():
		var item := changes[i]
		var error := _replace(item.path, item.after)
		if error == OK: continue
		for j in i:
			var saved := changes[j]
			if saved.exists: _replace(saved.path, saved.before)
			else: DirAccess.remove_absolute(saved.path)
		return error
	return OK


## Bundled collections start with the order table. Leave the book catalog
## and hand-formatted translations byte-for-byte intact on repeated moves.
static func _encode(original: String, data: Dictionary) -> String:
	# For an inline order (e.g. {}), the first multiline brace belongs to
	# another field such as translations, never use it as the end of order.
	if original.begins_with('{\n  "order": {\n'):
		var end := original.find("\n  }")
		if end >= 0:
			var head := JSON.stringify({"order": data.order}, "  ", false, true).trim_suffix("\n}")
			var updated := head + original.substr(end + 4)
			if JSON.new().parse(updated) == OK: return updated
	return JSON.stringify(data, "  ", false, true) + "\n"


static func _replace(path: String, bytes: PackedByteArray) -> Error:
	var temp := path + ".order-%d.tmp" % Time.get_ticks_usec()
	var file := FileAccess.open(temp, FileAccess.WRITE)
	if file == null: return FileAccess.get_open_error()
	file.store_buffer(bytes)
	file.flush()
	var status := file.get_error()
	file.close()
	if status == OK: status = DirAccess.rename_absolute(temp, path)
	if status != OK: DirAccess.remove_absolute(temp)
	return status
