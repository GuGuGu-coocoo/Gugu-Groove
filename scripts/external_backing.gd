extends RefCounted
## All score importers use the same local companion-audio contract.

const AUDIO_EXTENSIONS := ["wav", "ogg", "mp3", "flac", "m4a"]
const SCORE_EXTENSIONS := ["mid", "midi", "gp3", "gp4", "gp5", "gpx", "gp", "xml", "musicxml", "mxl"]
const ScoreIssue = preload("res://scripts/score_issue.gd")
const AudioTimeline := preload("res://scripts/score_audio_timeline.gd")
const TrackLevel = preload("res://scripts/track_level.gd")


static func is_score(path: String) -> bool:
	var extension := path.get_extension().to_lower()
	if extension in ["xml", "musicxml"]:
		var parser := XMLParser.new()
		if parser.open(path) != OK: return false
		while parser.read() == OK:
			if parser.get_node_type() == XMLParser.NODE_ELEMENT:
				return parser.get_node_name().get_slice(":", parser.get_node_name().get_slice_count(":") - 1) in ["score-partwise", "score-timewise"]
		return false
	return extension in SCORE_EXTENSIONS


static func metadata_path(score: String) -> String:
	var paths := metadata_paths(score)
	return paths[0] if not paths.is_empty() else ""


static func metadata_paths(score: String) -> Array[String]:
	var paths: Array[String] = []
	var specific := score + ".json"
	if FileAccess.file_exists(specific): paths.append(specific)
	var folder := score.get_base_dir()
	var shared := folder.path_join("song.json")
	if not FileAccess.file_exists(shared): return paths
	for name in DirAccess.get_files_at(folder):
		if name != score.get_file() and is_score(folder.path_join(name)): return paths
	paths.append(shared)
	return paths


static func bundle_companions(score: String, cover_allowed: Callable) -> Array[String]:
	var root := score.get_base_dir()
	var files: Array[String] = []
	for path: String in metadata_paths(score):
		files.append(path.get_file())
		var data: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
		var cover: String = str(data.get("cover", "")) if data is Dictionary else ""
		if cover.is_valid_filename() and cover_allowed.call(cover) \
				and not files.has(cover) and FileAccess.file_exists(root.path_join(cover)):
			files.append(cover)
	var timing := score.get_basename() + ".backing.json"
	if FileAccess.file_exists(timing): files.append(timing.get_file())
	var backing := str(_resolve_audio(score).get("path", ""))
	var recordings := _level_recordings(score)
	if not backing.is_empty(): recordings.append(backing)
	for recording: String in recordings:
		var relative := recording.trim_prefix(root + "/")
		if not files.has(relative): files.append(relative)
	return files


static func attach(song: Dictionary, path: String, full_document := false) -> Dictionary:
	var resolved := _resolve_audio(path)
	if resolved.has("issue"): return resolved
	var audio := str(resolved.get("path", ""))
	var recordings: Array[String] = []
	if not audio.is_empty(): recordings.append(audio)
	var backing: Dictionary = song["backing"]
	var has_levels: bool = backing["tracks"].any(func(track: Dictionary) -> bool:
		return track.get("kind", "") != "audio_file" and not TrackLevel.from_track(track).is_empty())
	if has_levels:
		for companion in _level_recordings(path):
			if companion not in recordings: recordings.append(companion)
	# Split MusicXML cues are only needed by the editor and by the external
	# recording aligner. Restore them before writing its standalone manifest.
	if backing.has("alignment_file") and (full_document or not recordings.is_empty()):
		var cues := JSON.new()
		var file := str(song.cache_directory).path_join(backing.alignment_file)
		if not FileAccess.file_exists(file) or cues.parse(FileAccess.get_file_as_string(file)) != OK \
				or not cues.data is Dictionary or not cues.data.get("notes") is Array or not cues.data.get("chords") is Array:
			return ScoreIssue.failure("MUSICXML_EMPTY", "MusicXML 导入未生成有效曲谱。")
		backing["alignment_reference"] = cues.data
		song.erase("_backing_manifest_sha256")
	if recordings.is_empty():
		if AudioTimeline.attach(song, path): return _write_audio_manifest(song)
		return song
	var has_plain_recording := not audio.is_empty() and TrackLevel.from_name(audio.get_file()).is_empty()
	var keep_embedded := not has_plain_recording and backing.has("external_audio")
	has_levels = has_levels or not has_plain_recording
	var offset := 0.0
	var mode := "auto"
	var config_path := path.get_basename() + ".backing.json"
	if FileAccess.file_exists(config_path):
		var config: Variant = JSON.parse_string(FileAccess.get_file_as_string(config_path))
		if not config is Dictionary: return ScoreIssue.failure("BACKING_TIMING", "伴奏时间配置无效。")
		var value: Variant = config.get("offset_seconds", 0.0)
		if not (value is float or value is int) or not is_finite(float(value)): return ScoreIssue.failure("BACKING_TIMING", "伴奏时间配置无效。")
		offset = float(value)
		mode = "manual"
	if not keep_embedded:
		backing["tracks"] = backing["tracks"].filter(func(track: Dictionary) -> bool: return track.get("kind", "") != "audio_file")
	if not has_levels:
		for track: Dictionary in backing["tracks"]:
			track["muted"] = true
			track["solo"] = false
	for recording in recordings:
		var absolute_audio := ProjectSettings.globalize_path(recording)
		var filename := recording.get_file()
		var digest := FileAccess.get_sha256(recording)
		var id := "external-audio"
		if not TrackLevel.from_name(filename).is_empty():
			var relative := recording.trim_prefix(path.get_base_dir().trim_suffix("/") + "/")
			id += "-" + relative.sha256_text()
		var track := {"id": id, "kind": "audio_file", "name": filename.get_basename(),
			"audio_path": absolute_audio, "volume": 1.0, "muted": false, "solo": false, "program": -1}
		if recording == recordings[0] and not keep_embedded:
			backing["external_audio"] = {"path": absolute_audio, "offset_seconds": offset, "offset_mode": mode, "sha256": digest}
		else:
			track["source_sha256"] = digest
			track["offset_seconds"] = offset
			track["offset_mode"] = mode
		backing["tracks"].append(track)
	AudioTimeline.attach(song, path)
	return _write_audio_manifest(song)


static func _write_audio_manifest(song: Dictionary) -> Dictionary:
	var backing: Dictionary = song.backing
	var manifest := str(backing["import_manifest"]).get_base_dir().path_join("with_external_audio.json")
	backing["import_manifest"] = manifest
	# The renderer only consumes these two fields, including the alignment
	# reference and audio timeline inside backing. Keep notation out of this file.
	song.erase("_backing_manifest_sha256")
	var contents := JSON.stringify({"ok": song.ok, "backing": backing})
	if not FileAccess.file_exists(manifest) or FileAccess.get_file_as_string(manifest) != contents:
		var file := FileAccess.open(manifest, FileAccess.WRITE)
		if file == null: return ScoreIssue.failure("BACKING_SAVE", "无法保存伴奏关联。")
		file.store_string(contents)
	return song


static func _level_recordings(score: String) -> Array[String]:
	var folder := score.get_base_dir()
	var recordings: Array[String] = []
	for name in DirAccess.get_files_at(folder):
		var path := folder.path_join(name)
		if name != score.get_file() and is_score(path): return []
		if name.get_extension().to_lower() in AUDIO_EXTENSIONS and not TrackLevel.from_name(name).is_empty():
			recordings.append(path)
	return recordings


static func _resolve_audio(score: String) -> Dictionary:
	for sidecar: String in metadata_paths(score):
		var json := JSON.new()
		if json.parse(FileAccess.get_file_as_string(sidecar)) != OK: continue
		var metadata: Variant = json.data
		# Bad descriptive JSON keeps its existing harmless fallback behaviour.
		if metadata is Dictionary and metadata.get("backing_audio") != null:
			var value: Variant = metadata.backing_audio
			if not value is String or value.strip_edges().is_empty():
				return ScoreIssue.failure("BACKING_PATH", "伴奏文件配置无效，请将 backing_audio 设为曲包内的相对文件名。")
			var relative: String = value.strip_edges().replace("\\", "/")
			if relative.is_absolute_path() or relative.begins_with("res://") or relative.begins_with("user://") or ".." in relative.split("/"):
				return ScoreIssue.failure("BACKING_PATH", "伴奏文件必须位于当前曲包内，请使用相对路径。")
			if relative.get_extension().to_lower() not in AUDIO_EXTENSIONS:
				return ScoreIssue.failure("BACKING_FORMAT", "伴奏文件格式不受支持，请使用 WAV、OGG、MP3、FLAC 或 M4A。")
			var audio := score.get_base_dir().path_join(relative).simplify_path()
			if not FileAccess.file_exists(audio): return ScoreIssue.failure("BACKING_MISSING", "指定的伴奏文件不存在：%s", relative)
			return {"path": audio}
	return {"path": companion_audio(score)}


static func companion_audio(score: String) -> String:
	var stem := score.get_basename()
	for extension: String in AUDIO_EXTENSIONS:
		for suffix in [" 伴奏", " backing", ""]:
			var candidate: String = stem + suffix + "." + extension
			if FileAccess.file_exists(candidate): return candidate
	var folder := score.get_base_dir()
	var directory := DirAccess.open(folder)
	if directory == null: return ""
	var scores := 0
	var recordings: Array[String] = []
	for file: String in directory.get_files():
		if is_score(folder.path_join(file)): scores += 1
		if file.get_extension().to_lower() in AUDIO_EXTENSIONS:
			recordings.append(folder.path_join(file))
	return recordings[0] if scores == 1 and recordings.size() == 1 else ""
