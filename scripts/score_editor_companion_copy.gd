extends RefCounted
## Stage authored metadata when publishing an edited score under a new filename.

const SongMetadata := preload("res://scripts/song_metadata.gd")
const Library := preload("res://scripts/chart_library.gd")
const Parts := preload("res://scripts/score_editor_extract_parts.gd")
const XML := preload("res://scripts/score_editor_musicxml.gd")
const GP := preload("res://scripts/score_editor_gp.gd")
const Midi := preload("res://scripts/score_editor_midi.gd")
const TrackMetadata := preload("res://scripts/score_editor_track_metadata.gd")

static func plan(source: String, destination: String, score: Dictionary) -> Dictionary:
	var directory := DirAccess.open(destination.get_base_dir())
	var sidecar := destination + ".json"
	if directory.is_link(sidecar.get_file()) or directory.file_exists(sidecar.get_file()) or directory.dir_exists(sidecar.get_file()):
		return {"error": "library.file_exists"}
	var files := {}
	# Adding a second score changes how the library resolves a shared song.json.
	# Pin that existing score's metadata before publishing the new manuscript.
	if directory.file_exists("song.json"):
		for filename: String in directory.get_files():
			var sibling := directory.get_current_dir().path_join(filename)
			if Library._is_score(sibling) and Library.ExternalBacking.metadata_path(sibling).get_file() == "song.json":
				var raw := FileAccess.get_file_as_bytes(directory.get_current_dir().path_join("song.json"))
				var pinned: Variant = SongMetadata.decode(raw.get_string_from_utf8())
				files[sibling + ".json"] = SongMetadata.encode(pinned).to_utf8_buffer() if pinned is Dictionary else raw
				break
	var original := Library.ExternalBacking.metadata_path(source)
	var disk := {}
	if not original.is_empty():
		var data: Variant = SongMetadata.decode(FileAccess.get_file_as_string(original))
		if not data is Dictionary: return {"error": "editor.metadata.read_error"}
		disk = data
	if score.has("_measure_labels") and score._measure_labels.before != disk.get("notation_occurrences"):
		return {"error": TrackMetadata.CHANGED}
	if score.has("_original_parts"): disk = Parts.working_metadata(score, disk)
	elif score.has("_original_track_refs"):
		disk = GP.working_metadata(score, disk)
	elif score.has("_measure_labels"):
		# Legacy GP track indices are remapped after the writer supplies the saved slots.
		disk = TrackMetadata.remap_parts(disk, [], {}, score._measure_labels)
	elif score.has("_original_metadata_part_ids"):
		disk = TrackMetadata.remap_parts(disk, Midi.original_metadata_track_ids(score), Midi.metadata_track_map(score))
	# Keep author extensions, but let the new manuscript supply its own
	# timing and tuning. Its writer handles any new history receipt.
	var copied := disk.duplicate()
	for key: String in Library.SCORE_INFO_FIELDS + ["legacy_gp_history", "single_score_bundle", "order"]:
		copied.erase(key)
	if ProjectSettings.globalize_path(source).get_base_dir() != ProjectSettings.globalize_path(destination).get_base_dir():
		copied.erase("cover")
		copied.erase("backing_audio")
	files[sidecar] = SongMetadata.encode(copied).to_utf8_buffer()
	return {"files": files}


static func publish(files: Dictionary, scratch: String, output: String) -> String:
	var created := {}
	var error := ""
	for path: String in files:
		var dir := DirAccess.open(path.get_base_dir())
		if dir.is_link(path.get_file()) or dir.dir_exists(path.get_file()) or dir.file_exists(path.get_file()):
			error = "library.file_exists"
			break
		var temporary := scratch + ".manifest.tmp"
		if XML._write_bytes(temporary, files[path]) != OK or DirAccess.rename_absolute(temporary, path) != OK:
			if FileAccess.file_exists(temporary): DirAccess.remove_absolute(temporary)
			error = "editor.metadata.write_error"
			break
		created[path] = files[path]
	if error.is_empty() and DirAccess.rename_absolute(scratch, output) != OK: error = "editor.metadata.write_error"
	if not error.is_empty():
		for path: String in created:
			if FileAccess.get_file_as_bytes(path) == created[path]: DirAccess.remove_absolute(path)
	return error
