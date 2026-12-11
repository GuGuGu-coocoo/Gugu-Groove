extends RefCounted
## Promote a legacy Guitar Pro score to a new GP7 file without touching the source.

const EXTENSIONS := ["gp3", "gp4", "gp5", "gpx"]
const CONVERTER := "res://tools/guitar_pro/convert_legacy_score.mjs"
const ImportRuntime := preload("res://scripts/node_score_import.gd")
const ScoreIssue := preload("res://scripts/score_issue.gd")


static func convert(source_path: String, destination_path: String) -> Dictionary:
	if source_path.get_extension().to_lower() not in EXTENSIONS or destination_path.get_extension().to_lower() != "gp":
		return ScoreIssue.failure("GP_CONVERSION_EXTENSION", "score.unsupported_format")
	var source_error := ImportRuntime.source_error(source_path)
	if not source_error.is_empty(): return source_error
	var node := ImportRuntime.find_node()
	if node.is_empty():
		return ScoreIssue.failure("GP_NODE_MISSING", "未找到 Node.js，请安装 Node.js 或设置 GUGU_GROOVE_NODE。")
	var source := ProjectSettings.globalize_path(source_path)
	var destination := ProjectSettings.globalize_path(destination_path)
	var directory := DirAccess.open(destination.get_base_dir())
	if directory == null: return ScoreIssue.failure("GP_CONVERSION_WRITE", "score_editor.draft_write_failed")
	if directory.file_exists(destination.get_file()) or directory.dir_exists(destination.get_file()) or directory.is_link(destination.get_file()):
		return ScoreIssue.failure("GP_CONVERSION_EXISTS", "library.file_exists")
	var prepare := GuguGrooveIdentity.file_path(ImportRuntime.PREPARE_SCRIPT)
	var converter := GuguGrooveIdentity.file_path(CONVERTER)
	var output: Array = []
	var exit_code := OS.execute(node, PackedStringArray(["--require", prepare, converter, source, destination]), output, true)
	var lines := "\n".join(output).strip_edges().split("\n")
	var json := JSON.new()
	var report: Variant = json.data if not lines.is_empty() and json.parse(lines[-1]) == OK else null
	if exit_code == 0 and report is Dictionary and report.get("ok", false) and FileAccess.file_exists(destination):
		return {"ok": true, "path": destination_path, "lost_fields": report.get("lost_fields", [])}
	var reason := str(report.get("error", "")) if report is Dictionary else ""
	match reason:
		"EEXIST": return ScoreIssue.failure("GP_CONVERSION_EXISTS", "library.file_exists")
		"SOURCE_CHANGED": return ScoreIssue.failure("GP_CONVERSION_CHANGED", "editor.metadata.changed")
		"GP_ROUNDTRIP", "GP_PARSE":
			return ScoreIssue.failure("GP_CONVERSION_PARSE", "Guitar Pro 曲谱无法解析，文件可能损坏或版本不受支持。")
	return ScoreIssue.failure("GP_CONVERSION_WRITE", "score_editor.draft_write_failed")
