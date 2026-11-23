class_name MusicXMLChart
extends RefCounted
## MusicXML is converted at import time into the same gameplay and backing contract as GP.
const ExternalBacking = preload("res://scripts/external_backing.gd")
const GP = preload("res://scripts/guitar_pro_chart.gd")
const IMPORT_SCRIPT := "res://tools/musicxml/import_musicxml.mjs"
const CONVERTER := "res://tools/guitar_pro/import_guitar_pro.mjs"
const NOTATION_SCRIPT := "res://tools/musicxml/score_notation.mjs"
const VERSION := "musicxml-v13"
const EXTENSIONS := ["xml", "musicxml", "mxl"]
const MAX_FILE_BYTES := 16 * 1024 * 1024

static func load_file(path: String, cache_root: String = "user://musicxml_cache") -> Dictionary:
	if path.get_extension().to_lower() not in EXTENSIONS: return _failure("不支持此 MusicXML 文件扩展名。")
	var source := FileAccess.open(path, FileAccess.READ)
	if source == null: return _failure("文件无法打开。")
	if source.get_length() > MAX_FILE_BYTES: return _failure("文件超过 16 MB，请拆分曲谱。")
	var absolute_path := ProjectSettings.globalize_path(path)
	var importer := GuguGrooveIdentity.file_path(IMPORT_SCRIPT)
	var converter := GuguGrooveIdentity.file_path(CONVERTER)
	var notation := GuguGrooveIdentity.file_path(NOTATION_SCRIPT)
	var gp_notation := GuguGrooveIdentity.file_path(GP.NOTATION_SCRIPT)
	var prepare := GuguGrooveIdentity.file_path(GP.PREPARE_SCRIPT)
	var key := (VERSION + absolute_path + FileAccess.get_sha256(absolute_path) + FileAccess.get_sha256(importer) + FileAccess.get_sha256(converter) + FileAccess.get_sha256(notation) + FileAccess.get_sha256(gp_notation) + FileAccess.get_sha256(prepare)).sha256_text()
	var directory := ProjectSettings.globalize_path(cache_root.path_join(key))
	var manifest := directory.path_join("song.json")
	var song := _read(manifest)
	if not song.is_empty(): return _localize(song, path, true)
	var node := GP._find_node()
	if node.is_empty(): return _failure("未找到 Node.js，请安装 Node.js 或设置 GUGU_GROOVE_NODE。")
	var output: Array = []
	if OS.execute(node, PackedStringArray(["--require", prepare, importer, absolute_path, directory]), output, true) != 0:
		push_warning("MusicXML importer: " + "\n".join(output))
		if "NOT_MUSICXML_SCORE" in "\n".join(output):
			return _failure("此文件不是 MusicXML 曲谱。")
		return _failure("MusicXML 曲谱无法解析，文件可能损坏或包含暂不支持的记谱。")
	song = _read(manifest)
	if song.is_empty(): return _failure("MusicXML 导入未生成有效曲谱。")
	return _localize(song, path, false)

static func _read(path: String) -> Dictionary:
	if not FileAccess.file_exists(path): return {}
	var value: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	if not value is Dictionary or not value.get("ok", false) or value.get("importer_version", "") != VERSION: return {}
	var backing: Dictionary = value.get("backing", {})
	var tracks: Array = backing.get("tracks", [])
	if tracks.is_empty(): return {}
	for track: Dictionary in tracks:
		var source := str(track.get("audio_path", "")) if track.get("kind", "") == "audio_file" else str(track.get("midi_path", ""))
		if not FileAccess.file_exists(source): return {}
	return value

static func _localize(song: Dictionary, path: String, cached: bool) -> Dictionary:
	song["path"] = path
	song["cache_hit"] = cached
	for track: Dictionary in song.get("tracks", []):
		var reason := str(track.get("reason_code", ""))
		track["reason"] = TranslationServer.translate(str(GP.REASONS.get(reason, "")))
	return ExternalBacking.attach(song, path)

static func _failure(message: String) -> Dictionary:
	return {"ok": false, "error": TranslationServer.translate(message), "title": "", "tracks": []}
