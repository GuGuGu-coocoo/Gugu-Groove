class_name GuitarProChart
extends RefCounted
## Import changed Guitar Pro files once. Runtime recognition never invokes Node.

const ScoreIssue = preload("res://scripts/score_issue.gd")
const ImportRuntime = preload("res://scripts/node_score_import.gd")
const EXTENSIONS := ["gp3", "gp4", "gp5", "gpx", "gp"]
const IMPORT_VERSION := "gp-1.8.4-v17"
const REASONS := ImportRuntime.REASONS


static func load_file(path: String, cache_root: String = "user://guitar_pro_cache") -> Dictionary:
	if path.get_extension().to_lower() not in EXTENSIONS:
		return ScoreIssue.failure("GP_EXTENSION", "不支持此 Guitar Pro 文件扩展名。")
	var source_error := ImportRuntime.source_error(path)
	if not source_error.is_empty(): return source_error
	var absolute_path := ProjectSettings.globalize_path(path)
	var manifest_path := _manifest_path(absolute_path, cache_root)
	var cached := ImportRuntime.read_manifest(manifest_path, IMPORT_VERSION)
	if not cached.is_empty(): return ImportRuntime.attach_source(cached, path, true)
	var imported := _import_file(absolute_path, manifest_path)
	return ImportRuntime.attach_source(imported, path, false) if imported.get("ok", false) else imported


static func _manifest_path(absolute_path: String, cache_root: String) -> String:
	var importer_path := GuguGrooveIdentity.file_path(ImportRuntime.ALPHATAB_IMPORT_SCRIPT)
	var notation_path := GuguGrooveIdentity.file_path(ImportRuntime.ALPHATAB_NOTATION_SCRIPT)
	var prepare_path := GuguGrooveIdentity.file_path(ImportRuntime.PREPARE_SCRIPT)
	return ImportRuntime.manifest_path(IMPORT_VERSION, absolute_path, cache_root,
		[importer_path, notation_path, prepare_path])


static func _import_file(absolute_path: String, manifest_path: String) -> Dictionary:
	var dependency_path := GuguGrooveIdentity.file_path("res://tools/guitar_pro/node_modules/@coderline/alphatab/package.json")
	if not FileAccess.file_exists(dependency_path):
		return ScoreIssue.failure("GP_DEPENDENCY", "尚未安装 Guitar Pro 导入组件，请按项目说明安装本地依赖。")
	var node := ImportRuntime.find_node()
	if node.is_empty(): return ScoreIssue.failure("GP_NODE_MISSING", "未找到 Node.js，请安装 Node.js 或设置 GUGU_GROOVE_NODE。")
	var importer_path := GuguGrooveIdentity.file_path(ImportRuntime.ALPHATAB_IMPORT_SCRIPT)
	var prepare_path := GuguGrooveIdentity.file_path(ImportRuntime.PREPARE_SCRIPT)
	var output: Array = []
	var arguments := PackedStringArray(["--require", prepare_path, importer_path, absolute_path, manifest_path.get_base_dir()])
	if absolute_path.get_extension().to_lower() == "gp":
		var timeline := GuitarChartLibrary.GuitarProRecord.read_audio_timeline(absolute_path)
		if timeline.has("native_offset"): arguments.append(str(timeline.native_offset))
	var exit_code := OS.execute(node, arguments, output, true)
	if exit_code != 0:
		push_warning("Guitar Pro importer: " + "\n".join(output))
		return ScoreIssue.failure("GP_PARSE", "Guitar Pro 曲谱无法解析，文件可能损坏或版本不受支持。")
	var imported := ImportRuntime.read_manifest(manifest_path, IMPORT_VERSION)
	if imported.is_empty(): return ScoreIssue.failure("GP_EMPTY", "Guitar Pro 导入未生成有效曲谱。")
	return imported


static func load_track_chart(song: Dictionary, track: Dictionary) -> Dictionary:
	return ImportRuntime.load_track_chart(song, track)


static func load_track_score(song: Dictionary, track: Dictionary) -> Dictionary:
	return ImportRuntime.load_track_score(song, track)
