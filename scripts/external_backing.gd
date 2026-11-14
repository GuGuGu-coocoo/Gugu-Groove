extends RefCounted
## All score importers use the same local companion-audio contract.

const AUDIO_EXTENSIONS := ["wav", "ogg", "mp3", "flac", "m4a"]
const SCORE_EXTENSIONS := ["mid", "midi", "gp3", "gp4", "gp5", "gpx", "gp", "xml", "musicxml", "mxl"]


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
	var paths := _metadata_paths(score)
	return paths[0] if not paths.is_empty() else ""


static func _metadata_paths(score: String) -> Array[String]:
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


static func attach(song: Dictionary, path: String) -> Dictionary:
	var resolved := _resolve_audio(path)
	if not resolved.get("error", "").is_empty(): return _failure(resolved.error)
	var audio := str(resolved.get("path", ""))
	if audio.is_empty(): return song
	var offset := 0.0
	var mode := "auto"
	var config_path := path.get_basename() + ".backing.json"
	if FileAccess.file_exists(config_path):
		var config: Variant = JSON.parse_string(FileAccess.get_file_as_string(config_path))
		if not config is Dictionary: return _failure("伴奏时间配置无效。")
		var value: Variant = config.get("offset_seconds", 0.0)
		if not (value is float or value is int) or not is_finite(float(value)): return _failure("伴奏时间配置无效。")
		offset = float(value)
		mode = "manual"
	var backing: Dictionary = song["backing"]
	backing["tracks"] = backing["tracks"].filter(func(track: Dictionary) -> bool: return track.get("kind", "") != "audio_file")
	for track: Dictionary in backing["tracks"]:
		track["muted"] = true
		track["solo"] = false
	var absolute_audio := ProjectSettings.globalize_path(audio)
	backing["external_audio"] = {"path": absolute_audio, "offset_seconds": offset, "offset_mode": mode,
		"sha256": FileAccess.get_sha256(audio)}
	backing["tracks"].append({"id": "external-audio", "kind": "audio_file", "name": audio.get_file().get_basename(),
		"audio_path": absolute_audio, "volume": 1.0, "muted": false, "solo": false, "program": -1})
	var manifest := str(backing["import_manifest"]).get_base_dir().path_join("with_external_audio.json")
	backing["import_manifest"] = manifest
	var persistent := song.duplicate(true)
	persistent.erase("cache_hit")
	var contents := JSON.stringify(persistent)
	if not FileAccess.file_exists(manifest) or FileAccess.get_file_as_string(manifest) != contents:
		var file := FileAccess.open(manifest, FileAccess.WRITE)
		if file == null: return _failure("无法保存伴奏关联。")
		file.store_string(contents)
	return song


static func _resolve_audio(score: String) -> Dictionary:
	for sidecar: String in _metadata_paths(score):
		var json := JSON.new()
		if json.parse(FileAccess.get_file_as_string(sidecar)) != OK: continue
		var metadata: Variant = json.data
		# Bad descriptive JSON keeps its existing harmless fallback behaviour.
		if metadata is Dictionary and metadata.has("backing_audio"):
			var value: Variant = metadata.backing_audio
			if not value is String or value.strip_edges().is_empty():
				return {"error": "伴奏文件配置无效，请将 backing_audio 设为曲包内的相对文件名。"}
			var relative: String = value.strip_edges().replace("\\", "/")
			if relative.is_absolute_path() or relative.begins_with("res://") or relative.begins_with("user://") or ".." in relative.split("/"):
				return {"error": "伴奏文件必须位于当前曲包内，请使用相对路径。"}
			if relative.get_extension().to_lower() not in AUDIO_EXTENSIONS:
				return {"error": "伴奏文件格式不受支持，请使用 WAV、OGG、MP3、FLAC 或 M4A。"}
			var audio := score.get_base_dir().path_join(relative).simplify_path()
			if not FileAccess.file_exists(audio): return {"error": TranslationServer.translate("指定的伴奏文件不存在：%s") % relative}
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


static func _failure(message: String) -> Dictionary:
	return {"ok": false, "error": TranslationServer.translate(message), "title": "", "tracks": []}
