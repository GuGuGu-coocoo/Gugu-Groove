class_name MusicXMLChart
extends RefCounted
## MusicXML is converted at import time into the same gameplay and backing contract as GP.
const ScoreIssue = preload("res://scripts/score_issue.gd")
const ImportRuntime = preload("res://scripts/node_score_import.gd")
const IMPORT_SCRIPT := "res://tools/musicxml/import_musicxml.mjs"
const NOTATION_SCRIPT := "res://tools/musicxml/score_notation.mjs"
const VERSION := "musicxml-v24"
const EXTENSIONS := ["xml", "musicxml", "mxl"]


static func load_file(path: String, cache_root: String = "user://musicxml_cache", for_playback := false) -> Dictionary:
	if path.get_extension().to_lower() not in EXTENSIONS:
		return ScoreIssue.failure("MUSICXML_EXTENSION", "不支持此 MusicXML 文件扩展名。")
	var source_error := ImportRuntime.source_error(path)
	if not source_error.is_empty(): return source_error
	var absolute_path := ProjectSettings.globalize_path(path)
	var manifest := _manifest_path(absolute_path, cache_root)
	var song := ImportRuntime.read_manifest(manifest, VERSION)
	var cached := not song.is_empty()
	if not cached:
		song = _import_file(absolute_path, manifest)
		if not song.get("ok", false): return song
	song = ImportRuntime.attach_source(song, path, cached, not for_playback)
	if cached and song.get("issue", {}).get("code") == "MUSICXML_EMPTY":
		song = _import_file(absolute_path, manifest)
		if song.get("ok", false): song = ImportRuntime.attach_source(song, path, false, not for_playback)
	if not song.get("ok", false): return song
	# A single part is already the selected part. Position practice reads
	# its key and written bars before the preparation page is constructed.
	if for_playback and song.tracks.size() > 1: return song
	for i in song.tracks.size():
		var track := ImportRuntime.load_track_chart(song, song.tracks[i])
		track = ImportRuntime.load_track_score(song, track)
		if not track.has_all(["notes", "score_bars"]):
			return ScoreIssue.failure("MUSICXML_EMPTY", "MusicXML 导入未生成有效曲谱。")
		if not for_playback:
			# The editor can change the performed notes independently of the source.
			var source: Variant = track.notes.duplicate(true) if track.source_file == track.chart_file \
				else ImportRuntime._load_track_payload(song, track, "source_file")
			if source == null: return ScoreIssue.failure("MUSICXML_EMPTY", "MusicXML 导入未生成有效曲谱。")
			track["source_notes"] = source
		song.tracks[i] = track
	return song


static func _manifest_path(absolute_path: String, cache_root: String) -> String:
	var importer := GuguGrooveIdentity.file_path(IMPORT_SCRIPT)
	var converter := GuguGrooveIdentity.file_path(ImportRuntime.ALPHATAB_IMPORT_SCRIPT)
	var notation := GuguGrooveIdentity.file_path(NOTATION_SCRIPT)
	var gp_notation := GuguGrooveIdentity.file_path(ImportRuntime.ALPHATAB_NOTATION_SCRIPT)
	var prepare := GuguGrooveIdentity.file_path(ImportRuntime.PREPARE_SCRIPT)
	return ImportRuntime.manifest_path(VERSION, absolute_path, cache_root,
		[importer, converter, notation, gp_notation, prepare])


static func _import_file(absolute_path: String, manifest: String) -> Dictionary:
	var importer := GuguGrooveIdentity.file_path(IMPORT_SCRIPT)
	var prepare := GuguGrooveIdentity.file_path(ImportRuntime.PREPARE_SCRIPT)
	var node := ImportRuntime.find_node()
	if node.is_empty(): return ScoreIssue.failure("MUSICXML_NODE_MISSING", "未找到 Node.js，请安装 Node.js 或设置 GUGU_GROOVE_NODE。")
	var output: Array = []
	if OS.execute(node, PackedStringArray(["--require", prepare, importer, absolute_path, manifest.get_base_dir()]), output, true) != 0:
		var message := "\n".join(output)
		push_warning("MusicXML importer: " + message)
		if "NOT_MUSICXML_SCORE" in message:
			return ScoreIssue.failure("MUSICXML_ROOT", "此文件不是 MusicXML 曲谱。")
		return ScoreIssue.failure("MUSICXML_PARSE", "MusicXML 曲谱无法解析，文件可能损坏或包含暂不支持的记谱。")
	var song := ImportRuntime.read_manifest(manifest, VERSION)
	if song.is_empty(): return ScoreIssue.failure("MUSICXML_EMPTY", "MusicXML 导入未生成有效曲谱。")
	return song
