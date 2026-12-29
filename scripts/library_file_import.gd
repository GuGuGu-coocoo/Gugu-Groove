class_name GuitarLibraryFileImport
extends RefCounted
## Import scores and bundles without changing originals or overwriting songs.
const SongMetadata := preload("res://scripts/song_metadata.gd")
const ChartLibrary = preload("res://scripts/chart_library.gd")
const LibraryOrder = preload("res://scripts/library_order.gd")
const ExternalBacking = preload("res://scripts/external_backing.gd")
const FORMATS := ChartLibrary.SCORE_EXTENSIONS + ["wav", "mp3", "ogg", "flac", "m4a", "json", "png", "jpg", "jpeg", "md", "txt", "pdf"]
const ScoreIssue = preload("res://scripts/score_issue.gd")
const Locale = preload("res://scripts/ui_locale.gd")
const MAX_FOLDER_NAME_BYTES := 255

static func import_paths(paths: PackedStringArray, destination: String, package_each_score := false,
		cache_root := "", library_root := "") -> Dictionary:
	var result := {"copied": 0, "errors": [], "issues": [], "published": []}
	DirAccess.make_dir_recursive_absolute(destination)
	var added: Array[String] = []
	if package_each_score or (paths.size() == 1 and _is_score_file(paths[0])):
		for source in sorted_paths(paths):
			if _is_score_file(source): _copy_single_score(source, destination, result, cache_root)
			else: _append_issue(result, source, "SCORE_FORMAT", "score.unsupported_format")
		for entry: Dictionary in result.published: added.append(entry.path)
	else:
		var top_level := library_root.is_empty() or library_root == destination
		var table := LibraryOrder.read_table(destination) if top_level else {}
		var imports := {}
		for source in sorted_paths(paths):
			_copy_drop(source, destination, top_level, table, added, result, imports)
		# Wait for any accompanying JSONs in the same drop. Never replace
		# metadata already present in a folder we're merging into.
		for path: String in imports:
			if ExternalBacking.is_score(path) and complete_import(path, imports) != OK:
				_append_issue(result, path, "SCORE_COPY", "library.copy_failed")
	if not added.is_empty() and LibraryOrder.append_paths(destination, added) != OK:
		_append_issue(result, destination.path_join(LibraryOrder.FILE), "SCORE_COPY", "library.copy_failed")
	return result


static func _copy_drop(source: String, destination: String, top_level: bool, table: Dictionary,
		added: Array[String], result: Dictionary, imports: Dictionary) -> void:
	var folder := DirAccess.dir_exists_absolute(source)
	if not folder and source.get_extension().to_lower() not in FORMATS:
		_append_issue(result, source, "SCORE_FORMAT", "score.unsupported_format")
		return
	var target := destination.path_join(source.trim_suffix("/").get_file())
	var previous := ""
	if folder and top_level and DirAccess.dir_exists_absolute(target): previous = catalog_path(target, table)
	var copied: Array[String] = []
	_copy(source, target, result, copied, imports, 0)
	if copied.is_empty(): return
	if copied.size() > 1:
		copied.sort_custom(func(a: String, b: String) -> bool: return a.naturalnocasecmp_to(b) < 0)
	if not folder or not top_level:
		added.append_array(copied)
		return
	# New folders keep their own metadata intact. Merging files into an
	# existing collection appends only the newly copied scores inside it.
	var entry := catalog_path(target, table, copied) if previous.is_empty() else catalog_path(target, table)
	if previous.is_empty(): added.append(entry)
	elif previous != entry and LibraryOrder.replace_path(destination, previous, entry) != OK:
		_append_issue(result, target, "SCORE_COPY", "library.copy_failed")
	if not previous.is_empty() and entry == target:
		if previous != target: copied.push_front(previous)
		if LibraryOrder.append_paths(target, copied) != OK:
			_append_issue(result, target.path_join(LibraryOrder.FILE), "SCORE_COPY", "library.copy_failed")


static func catalog_path(folder: String, table: Dictionary, scores := ChartLibrary.score_paths(folder)) -> String:
	return scores[0] if ChartLibrary.is_root_song(folder, scores, table) else folder


static func sorted_paths(paths: PackedStringArray) -> PackedStringArray:
	var sorted := Array(paths)
	sorted.sort_custom(func(a: String, b: String) -> bool:
		var natural := a.trim_suffix("/").get_file().naturalnocasecmp_to(b.trim_suffix("/").get_file())
		return natural < 0 if natural != 0 else a < b)
	return PackedStringArray(sorted)


static func _is_score_file(path: String) -> bool:
	return not DirAccess.dir_exists_absolute(path) and path.get_extension().to_lower() in ChartLibrary.SCORE_EXTENSIONS


static func _copy_single_score(source: String, destination: String, result: Dictionary, cache_root: String) -> void:
	var source_filename := source.get_file()
	var digest := FileAccess.get_sha256(source)
	if digest.is_empty():
		_append_issue(result, source_filename, "SCORE_COPY", "library.copy_failed")
		return
	var basename := source_filename.get_basename().validate_filename().strip_edges().lstrip(".").rstrip(". ")
	if basename.is_empty(): basename = "Score"
	# A leading dot would keep the copied chart out of the catalog.
	var filename := basename + "." + source_filename.get_extension() if source_filename.begins_with(".") else source_filename
	if _matches_score(destination.path_join(filename), digest) or _has_package_copy(destination, basename, filename, digest): return
	var folder := ""
	var suffix := 1
	while folder.is_empty():
		var candidate := destination.path_join(_folder_name(basename, suffix))
		suffix += 1
		if FileAccess.file_exists(candidate): continue
		var status := DirAccess.make_dir_absolute(candidate)
		if status == OK:
			folder = candidate
		elif status == ERR_ALREADY_EXISTS:
			if _package_matches(candidate, filename, digest): return
		else:
			_append_issue(result, source_filename, "SCORE_COPY", "library.copy_failed")
			return

	# The catalog can scan during conversion. Hide the incomplete folder while
	# using the final chart path so its normal parser cache is ready at publish.
	var pending := folder.path_join(ChartLibrary.IMPORT_PENDING)
	var score := folder.path_join(filename)
	var manifest := folder.path_join("song.json")
	var marker := FileAccess.open(pending, FileAccess.WRITE)
	if marker == null:
		DirAccess.remove_absolute(folder)
		_append_issue(result, source_filename, "SCORE_COPY", "library.copy_failed")
		return
	marker.close()
	var copies: Array[String] = [score, manifest]
	if DirAccess.copy_absolute(source, score) == OK and _matches_score(score, digest) \
			and _copy_score_companions(source, score, copies):
		var song := ChartLibrary.load_song_for_playback(score, cache_root)
		if not song.get("ok", false):
			_append_failure(result, source_filename, song)
		elif _write_song_metadata(manifest, song) and DirAccess.remove_absolute(pending) == OK:
			result.copied += 1
			result.published.append({"path": score, "title": song.title, "metadata": song.get("metadata", {})})
			# A batch can contain hundreds of long scores. Warm only a single
			# deliberate import, never every entry on a library rescan.
			if result.published.size() == 1 and not song.get("backing", {}).get("tracks", []).is_empty():
				result["warm_song"] = song
			else:
				result.erase("warm_song")
			return
		else:
			_append_issue(result, source_filename, "SCORE_COPY", "library.copy_failed")
	else:
		_append_issue(result, source_filename, "SCORE_COPY", "library.copy_failed")
	# Keep the marker until any partial copies have been removed.
	var cleaned := true
	for copy: String in copies:
		if FileAccess.file_exists(copy) and DirAccess.remove_absolute(copy) != OK: cleaned = false
		var parent := copy.get_base_dir()
		while parent != folder and DirAccess.remove_absolute(parent) == OK:
			parent = parent.get_base_dir()
	if cleaned:
		DirAccess.remove_absolute(pending)
		DirAccess.remove_absolute(folder)


static func _copy_score_companions(source: String, score: String, copies: Array[String]) -> bool:
	var source_folder := source.get_base_dir()
	var folder := score.get_base_dir()
	var is_cover := func(name: String) -> bool: return name.get_extension().to_lower() in ChartLibrary.COVER_EXTENSIONS
	for relative: String in ExternalBacking.bundle_companions(source, is_cover):
		if relative == source.get_file(): continue
		if relative.is_absolute_path() or ".." in relative.split("/"): return false
		var source_path := source_folder
		for segment: String in relative.split("/", false):
			var directory := DirAccess.open(source_path)
			if directory == null or directory.is_link(segment): return false
			source_path = source_path.path_join(segment)
		var target_name := relative
		if relative == source.get_file() + ".json": target_name = score.get_file() + ".json"
		elif relative == source.get_file().get_basename() + ".backing.json":
			target_name = score.get_file().get_basename() + ".backing.json"
		var target := folder.path_join(target_name)
		if target != folder.path_join("song.json"):
			if copies.has(target): return false
			copies.append(target)
		if DirAccess.make_dir_recursive_absolute(target.get_base_dir()) != OK \
				or DirAccess.copy_absolute(source_path, target) != OK: return false
	return true


static func _folder_name(basename: String, ordinal: int) -> String:
	if ordinal == 1: return basename
	var suffix := " (%d)" % ordinal
	var budget := MAX_FOLDER_NAME_BYTES - suffix.to_utf8_buffer().size()
	while basename.to_utf8_buffer().size() > budget:
		basename = basename.left(basename.length() - 1)
	return basename.rstrip(". ") + suffix


static func _has_package_copy(destination: String, basename: String, filename: String, digest: String) -> bool:
	if _package_matches(destination.path_join(basename), filename, digest): return true
	# An older suffixed copy can still exist after an earlier name is freed.
	for name: String in DirAccess.get_directories_at(destination):
		var suffix_start := name.rfind(" (")
		if suffix_start < 0 or not name.ends_with(")"): continue
		var ordinal := name.substr(suffix_start + 2).trim_suffix(")").to_int()
		if ordinal < 2: continue
		var candidate := _folder_name(basename, ordinal)
		if candidate.nocasecmp_to(name) == 0 and _package_matches(destination.path_join(name), filename, digest): return true
	return false


static func _package_matches(folder: String, filename: String, digest: String) -> bool:
	return FileAccess.file_exists(folder.path_join("song.json")) \
		and not FileAccess.file_exists(folder.path_join(ChartLibrary.IMPORT_PENDING)) \
		and _matches_score(folder.path_join(filename), digest)


static func _matches_score(path: String, digest: String) -> bool:
	return FileAccess.file_exists(path) and FileAccess.get_sha256(path) == digest


static func _write_song_metadata(path: String, song: Dictionary) -> bool:
	var specific: String = song.path + ".json"
	if FileAccess.file_exists(specific) and SongMetadata.fill_copy(specific) != OK: return false
	var info := {}
	if FileAccess.file_exists(path):
		var json := JSON.new()
		# An invalid descriptive document must not prevent the score from
		# playing or be replaced with empty data. Keep the copied bytes.
		if json.parse(FileAccess.get_file_as_string(path)) != OK or not json.data is Dictionary: return true
		info = json.data
	else:
		for field: String in ChartLibrary.TEXT_FIELDS:
			var value: Variant = song.get(field)
			if field == "author" and (value == null or value is String and value.strip_edges().is_empty()):
				value = song.get("composer")
			if value is String and not value.strip_edges().is_empty(): info[field] = value.strip_edges()
	info[ChartLibrary.SINGLE_SCORE_BUNDLE] = true
	if not info.has("bpm"): info["bpm"] = ChartLibrary.default_bpm(song)
	return SongMetadata.write(path, info) == OK


## Dropped folders and staged archives may hold more than one score. Use
## a dedicated sidecar when the author did not supply a shared song.json.
static func complete_import(score: String, imports := {}) -> Error:
	var paths := ExternalBacking.metadata_paths(score)
	if paths.is_empty(): return SongMetadata.fill_copy(score + ".json")
	for path: String in paths:
		if not imports.is_empty() and not imports.has(path): continue
		var status := SongMetadata.fill_copy(path)
		if status != OK: return status
	return OK


static func _copy(source: String, destination: String, result: Dictionary, copied: Array[String], imports: Dictionary, depth: int) -> void:
	if depth > 16: return
	if DirAccess.dir_exists_absolute(source):
		if destination.begins_with(source.trim_suffix("/") + "/"): return
		var directory := DirAccess.open(source)
		if directory == null:
			_append_issue(result, source, "SCORE_FOLDER", "library.folder_unreadable")
			return
		for folder in directory.get_directories():
			if not folder.begins_with("."): _copy(source.path_join(folder), destination.path_join(folder), result, copied, imports, depth + 1)
		for filename in directory.get_files():
			if not filename.begins_with("."): _copy(source.path_join(filename), destination.path_join(filename), result, copied, imports, depth + 1)
		return
	if source.get_extension().to_lower() not in FORMATS: return
	if source == destination: return
	if FileAccess.file_exists(destination):
		if FileAccess.get_sha256(source) != FileAccess.get_sha256(destination) \
				and not _same_metadata(source, destination):
			_append_issue(result, source.get_file(), "SCORE_EXISTS", "library.file_exists")
		return
	DirAccess.make_dir_recursive_absolute(destination.get_base_dir())
	if DirAccess.copy_absolute(source, destination) == OK:
		imports[destination] = true
		result.copied += 1
		if source.get_extension().to_lower() in ChartLibrary.SCORE_EXTENSIONS: copied.append(destination)
	else: _append_issue(result, source.get_file(), "SCORE_COPY", "library.copy_failed")


## Re-imports can differ by generated nulls or the local collection order.
static func _same_metadata(source: String, destination: String) -> bool:
	if source.get_file() != LibraryOrder.FILE:
		if source.get_extension() != "json" or (source.get_file() != "song.json" and not _is_score_file(source.get_basename())):
			return false
		var original: Variant = SongMetadata.decode(FileAccess.get_file_as_string(source))
		return original is Dictionary and original == SongMetadata.decode(FileAccess.get_file_as_string(destination))
	var incoming: Variant = JSON.parse_string(FileAccess.get_file_as_string(source))
	var local: Variant = JSON.parse_string(FileAccess.get_file_as_string(destination))
	if not incoming is Dictionary or not local is Dictionary or not local.get("order") is Dictionary:
		return false
	incoming.erase("order")
	local.erase("order")
	return incoming == local


static func _append_issue(result: Dictionary, file: String, code: String, key: String) -> void:
	_append_failure(result, file, ScoreIssue.failure(code, key))


static func _append_failure(result: Dictionary, file: String, failure: Dictionary) -> void:
	result.issues.append({"file": file, "issue": failure.issue})
	result.errors.append(Locale.message("library.issue_file", {"file": file, "message": failure.error}))
