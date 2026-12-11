class_name GuitarLibraryFileImport
extends RefCounted
## Import scores and bundles without changing originals or overwriting songs.
const ChartLibrary = preload("res://scripts/chart_library.gd")
const ExternalBacking = preload("res://scripts/external_backing.gd")
const FORMATS := ChartLibrary.SCORE_EXTENSIONS + ["wav", "mp3", "ogg", "flac", "m4a", "json", "png", "jpg", "jpeg", "md", "txt", "pdf"]
const ScoreIssue = preload("res://scripts/score_issue.gd")
const Locale = preload("res://scripts/ui_locale.gd")
const MAX_FOLDER_NAME_BYTES := 255

static func import_paths(paths: PackedStringArray, destination: String, package_each_score := false, cache_root := "") -> Dictionary:
	var result := {"copied": 0, "errors": [], "issues": [], "published": []}
	DirAccess.make_dir_recursive_absolute(destination)
	if package_each_score or (paths.size() == 1 and _is_score_file(paths[0])):
		for source in paths:
			if _is_score_file(source): _copy_single_score(source, destination, result, cache_root)
			else: _append_issue(result, source, "SCORE_FORMAT", "score.unsupported_format")
		return result
	for source in paths:
		if not DirAccess.dir_exists_absolute(source) and source.get_extension().to_lower() not in FORMATS:
			_append_issue(result, source, "SCORE_FORMAT", "score.unsupported_format")
			continue
		_copy(source, destination.path_join(source.trim_suffix("/").get_file()), result, 0)
	return result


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
		var song := ChartLibrary.load_song(score, cache_root)
		if not song.get("ok", false):
			_append_failure(result, source_filename, song)
		elif _write_song_metadata(manifest, song) and DirAccess.remove_absolute(pending) == OK:
			result.copied += 1
			result.published.append({"path": score, "title": song.title, "metadata": song.get("metadata", {})})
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
	var authored: Variant = JSON.parse_string(FileAccess.get_file_as_string(path)) if FileAccess.file_exists(path) else null
	var info: Dictionary = authored if authored is Dictionary else {}
	if not authored is Dictionary:
		for field: String in ChartLibrary.TEXT_FIELDS:
			var value: Variant = song.get(field)
			if field == "author" and (value == null or value is String and value.strip_edges().is_empty()):
				value = song.get("composer")
			if value is String and not value.strip_edges().is_empty(): info[field] = value.strip_edges()
	info[ChartLibrary.SINGLE_SCORE_BUNDLE] = true
	if not info.has("bpm"): info["bpm"] = ChartLibrary.default_bpm(song)
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file == null: return false
	file.store_string(JSON.stringify(info, "\t") + "\n")
	file.flush()
	var status := file.get_error()
	file.close()
	return status == OK


static func _copy(source: String, destination: String, result: Dictionary, depth: int) -> void:
	if depth > 16: return
	if DirAccess.dir_exists_absolute(source):
		if destination.begins_with(source.trim_suffix("/") + "/"): return
		var directory := DirAccess.open(source)
		if directory == null:
			_append_issue(result, source, "SCORE_FOLDER", "library.folder_unreadable")
			return
		for folder in directory.get_directories():
			if not folder.begins_with("."): _copy(source.path_join(folder), destination.path_join(folder), result, depth + 1)
		for filename in directory.get_files():
			if not filename.begins_with("."): _copy(source.path_join(filename), destination.path_join(filename), result, depth + 1)
		return
	if source.get_extension().to_lower() not in FORMATS: return
	if source == destination: return
	if FileAccess.file_exists(destination):
		if FileAccess.get_sha256(source) != FileAccess.get_sha256(destination):
			_append_issue(result, source.get_file(), "SCORE_EXISTS", "library.file_exists")
		return
	DirAccess.make_dir_recursive_absolute(destination.get_base_dir())
	if DirAccess.copy_absolute(source, destination) == OK: result.copied += 1
	else: _append_issue(result, source.get_file(), "SCORE_COPY", "library.copy_failed")


static func _append_issue(result: Dictionary, file: String, code: String, key: String) -> void:
	_append_failure(result, file, ScoreIssue.failure(code, key))


static func _append_failure(result: Dictionary, file: String, failure: Dictionary) -> void:
	result.issues.append({"file": file, "issue": failure.issue})
	result.errors.append(Locale.message("library.issue_file", {"file": file, "message": failure.error}))
