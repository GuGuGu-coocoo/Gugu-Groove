class_name MusicXMLChart
extends RefCounted
## MusicXML is converted at import time into the same gameplay and backing contract as GP.
const ScoreIssue = preload("res://scripts/score_issue.gd")
const ImportRuntime = preload("res://scripts/node_score_import.gd")
const IMPORT_SCRIPT := "res://tools/musicxml/import_musicxml.mjs"
const NOTATION_SCRIPT := "res://tools/musicxml/score_notation.mjs"
const VERSION := "musicxml-v20"
const EXTENSIONS := ["xml", "musicxml", "mxl"]


static func load_file(path: String, cache_root: String = "user://musicxml_cache") -> Dictionary:
	if path.get_extension().to_lower() not in EXTENSIONS:
		return ScoreIssue.failure("MUSICXML_EXTENSION", "不支持此 MusicXML 文件扩展名。")
	var source_error := ImportRuntime.source_error(path)
	if not source_error.is_empty(): return source_error
	var absolute_path := ProjectSettings.globalize_path(path)
	var importer := GuguGrooveIdentity.file_path(IMPORT_SCRIPT)
	var converter := GuguGrooveIdentity.file_path(ImportRuntime.ALPHATAB_IMPORT_SCRIPT)
	var notation := GuguGrooveIdentity.file_path(NOTATION_SCRIPT)
	var gp_notation := GuguGrooveIdentity.file_path(ImportRuntime.ALPHATAB_NOTATION_SCRIPT)
	var prepare := GuguGrooveIdentity.file_path(ImportRuntime.PREPARE_SCRIPT)
	var manifest := ImportRuntime.manifest_path(VERSION, absolute_path, cache_root,
		[importer, converter, notation, gp_notation, prepare])
	var song := ImportRuntime.read_manifest(manifest, VERSION)
	if not song.is_empty(): return ImportRuntime.attach_source(song, path, true)
	var node := ImportRuntime.find_node()
	if node.is_empty(): return ScoreIssue.failure("MUSICXML_NODE_MISSING", "未找到 Node.js，请安装 Node.js 或设置 GUGU_GROOVE_NODE。")
	var output: Array = []
	if OS.execute(node, PackedStringArray(["--require", prepare, importer, absolute_path, manifest.get_base_dir()]), output, true) != 0:
		var message := "\n".join(output)
		push_warning("MusicXML importer: " + message)
		if "NOT_MUSICXML_SCORE" in message:
			return ScoreIssue.failure("MUSICXML_ROOT", "此文件不是 MusicXML 曲谱。")
		return ScoreIssue.failure("MUSICXML_PARSE", "MusicXML 曲谱无法解析，文件可能损坏或包含暂不支持的记谱。")
	song = ImportRuntime.read_manifest(manifest, VERSION)
	if song.is_empty(): return ScoreIssue.failure("MUSICXML_EMPTY", "MusicXML 导入未生成有效曲谱。")
	return ImportRuntime.attach_source(song, path, false)
