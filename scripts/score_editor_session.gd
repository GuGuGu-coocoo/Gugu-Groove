extends Node
## Owns the loaded editor document, file dialogs and background format loaders.

signal document_changed
signal track_ready
signal preferred_track_selected(path: String, track_id: String)

const Library := preload("res://scripts/chart_library.gd")
const Issue := preload("res://scripts/score_issue.gd")
const LegacyGP := preload("res://scripts/score_editor_legacy_gp.gd")
const ImportRuntime := preload("res://scripts/node_score_import.gd")
const LEGACY_LOSS_LABELS := {
	"credits": "editor.legacy.loss_credits",
	"tracks": "editor.legacy.loss_tracks",
	"layout": "editor.legacy.loss_layout",
	"written_marks": "editor.legacy.loss_written_marks",
	"techniques": "editor.legacy.loss_techniques",
	"mix": "editor.legacy.loss_mix",
	"embedded_audio": "editor.legacy.loss_embedded_audio",
}

# FileAccess and DirAccess don't expose exclusive publication. Use the Node
# runtime already required for legacy conversion to publish without replacing.
const PUBLISH_GP_COPY := """
const fs = require('node:fs');
const [staged, destination] = process.argv.slice(1);
try {
    try { fs.linkSync(staged, destination); }
    catch (error) {
        if (!['ENOSYS', 'ENOTSUP', 'EOPNOTSUPP', 'EPERM', 'EXDEV'].includes(error.code)) throw error;
        fs.copyFileSync(staged, destination, fs.constants.COPYFILE_EXCL);
    }
} catch (error) {
    console.log(error.code);
    process.exitCode = 1;
}
"""

var song: Dictionary = {}
var track: Dictionary = {}
var library_root := "res://songs"
var title_for_display: Callable
var before_open_document: Callable
var preferred_track_for_path: Callable
var _workspace: Control
var _open_dialog: FileDialog
var _legacy_dialog: FileDialog
var _legacy_confirm: ConfirmationDialog
var _legacy_loss_confirm: ConfirmationDialog
var _legacy_stage := ""
var _legacy_destination := ""
var _legacy_source := ""
var _legacy_source_sha := ""
var _worker: Thread
var _job_kind := ""
var _pending_document := ""
var _requested_track_id := ""
var _track_index := 0


func bind_workspace(workspace: Control) -> void:
	_workspace = workspace
	_workspace.track_selected.connect(select_track)
	_workspace.legacy_copy_requested.connect(_confirm_legacy_copy)
	_open_dialog = FileDialog.new()
	_open_dialog.access = FileDialog.ACCESS_FILESYSTEM
	_open_dialog.file_mode = FileDialog.FILE_MODE_OPEN_FILE
	_open_dialog.use_native_dialog = true
	_open_dialog.file_selected.connect(func(path: String) -> void:
		if before_open_document.is_valid(): before_open_document.call(path)
		else: load_document(path))
	add_child(_open_dialog)
	_legacy_dialog = FileDialog.new()
	_legacy_dialog.access = FileDialog.ACCESS_FILESYSTEM
	_legacy_dialog.file_mode = FileDialog.FILE_MODE_SAVE_FILE
	_legacy_dialog.use_native_dialog = true
	_legacy_dialog.file_selected.connect(_convert_legacy)
	add_child(_legacy_dialog)
	_legacy_confirm = ConfirmationDialog.new()
	_legacy_confirm.confirmed.connect(_open_legacy_copy_picker)
	add_child(_legacy_confirm)
	_legacy_loss_confirm = ConfirmationDialog.new()
	_legacy_loss_confirm.confirmed.connect(_publish_legacy_copy)
	_legacy_loss_confirm.canceled.connect(_cancel_legacy_copy)
	add_child(_legacy_loss_confirm)
	set_process(false)


func has_open_dialog() -> bool:
	return _open_dialog.visible or _legacy_dialog.visible or _legacy_confirm.visible or _legacy_loss_confirm.visible


func is_loading() -> bool:
	return _worker != null


func open_picker() -> void:
	if _worker != null or not _legacy_stage.is_empty(): return
	_open_dialog.title = tr("editor.open_external")
	_open_dialog.current_dir = ProjectSettings.globalize_path(library_root if song.is_empty() else str(song.path).get_base_dir())
	var patterns := PackedStringArray()
	for extension: String in Library.SCORE_EXTENSIONS: patterns.append("*." + extension)
	_open_dialog.clear_filters()
	_open_dialog.add_filter(",".join(patterns), tr("library.score_filter"))
	_open_dialog.popup_centered_ratio(0.6)


func _confirm_legacy_copy() -> void:
	if _worker != null or not _legacy_stage.is_empty() or song.is_empty(): return
	_legacy_confirm.title = tr("editor.legacy.convert")
	_legacy_confirm.dialog_text = tr("editor.legacy.warning")
	_legacy_confirm.ok_button_text = tr("另存为")
	_legacy_confirm.cancel_button_text = tr("取消")
	_legacy_confirm.popup_centered()
	_legacy_confirm.get_cancel_button().grab_focus()


func _open_legacy_copy_picker() -> void:
	_legacy_dialog.title = tr("editor.legacy.convert")
	_legacy_dialog.current_dir = ProjectSettings.globalize_path(str(song.path).get_base_dir())
	_legacy_dialog.clear_filters()
	_legacy_dialog.add_filter("*.gp", "Guitar Pro 7")
	_legacy_dialog.current_file = str(song.path).get_file().get_basename() + ".gp"
	_legacy_dialog.popup_centered_ratio(0.6)


func _convert_legacy(destination: String) -> void:
	if _worker != null or not _legacy_stage.is_empty(): return
	if destination.get_extension().to_lower() != "gp": destination += ".gp"
	destination = ProjectSettings.globalize_path(destination)
	var directory := DirAccess.open(destination.get_base_dir())
	if directory == null:
		_workspace.set_status(tr("score_editor.draft_write_failed"))
		return
	var filename := destination.get_file()
	if directory.file_exists(filename) or directory.dir_exists(filename) or directory.is_link(filename):
		_workspace.set_status(tr("library.file_exists"))
		return
	var stage := destination.get_base_dir().path_join(".legacy-gp-%d-%d" % [OS.get_process_id(), Time.get_ticks_usec()])
	if DirAccess.make_dir_absolute(stage) != OK:
		_workspace.set_status(tr("score_editor.draft_write_failed"))
		return
	_legacy_stage = stage
	_legacy_destination = destination
	_legacy_source = str(song.path)
	_legacy_source_sha = FileAccess.get_sha256(_legacy_source)
	if not _start_job("legacy_stage", LegacyGP.convert.bind(_legacy_source, _staged_legacy_path())):
		_discard_staged_copy()


func _staged_legacy_path() -> String:
	return _legacy_stage.path_join("converted.gp")


func _show_legacy_changes(fields: Array) -> void:
	var lines := PackedStringArray()
	for field: String in fields:
		lines.append("• " + tr(LEGACY_LOSS_LABELS.get(field, field)))
	_workspace.set_busy(true)
	_legacy_loss_confirm.title = tr("editor.legacy.loss_title")
	_legacy_loss_confirm.dialog_text = "\n".join(lines)
	_legacy_loss_confirm.ok_button_text = tr("另存为")
	_legacy_loss_confirm.cancel_button_text = tr("取消")
	_legacy_loss_confirm.popup_centered()
	_legacy_loss_confirm.get_cancel_button().grab_focus()


func _publish_legacy_copy() -> void:
	if _legacy_stage.is_empty(): return
	if not _start_job("legacy_publish", _publish_gp_file.bind(_staged_legacy_path(), _legacy_destination, _legacy_source, _legacy_source_sha)):
		_discard_staged_copy()


static func _publish_gp_file(staged: String, destination: String, source: String, source_sha: String) -> Dictionary:
	if source_sha.is_empty() or FileAccess.get_sha256(source) != source_sha:
		return Issue.failure("GP_CONVERSION_CHANGED", "editor.metadata.changed")
	var node := ImportRuntime.find_node()
	if node.is_empty(): return Issue.failure("GP_NODE_MISSING", "未找到 Node.js，请安装 Node.js 或设置 GUGU_GROOVE_NODE。")
	var output: Array = []
	if OS.execute(node, PackedStringArray(["-e", PUBLISH_GP_COPY, "--", staged, destination]), output, true) == 0:
		return {"ok": true, "path": destination}
	if "\n".join(output).strip_edges() in ["EEXIST", "EISDIR"]:
		return Issue.failure("GP_CONVERSION_EXISTS", "library.file_exists")
	return Issue.failure("GP_CONVERSION_WRITE", "score_editor.draft_write_failed")


func _discard_staged_copy() -> void:
	if _legacy_stage.is_empty(): return
	if FileAccess.file_exists(_staged_legacy_path()): DirAccess.remove_absolute(_staged_legacy_path())
	DirAccess.remove_absolute(_legacy_stage)
	_legacy_stage = ""
	_legacy_destination = ""
	_legacy_source = ""
	_legacy_source_sha = ""


func _cancel_legacy_copy() -> void:
	_discard_staged_copy()
	_workspace.set_busy(false)


func load_document(path: String, preferred_track_id := "") -> void:
	_requested_track_id = preferred_track_id
	if _legacy_loss_confirm.visible:
		_legacy_loss_confirm.hide()
		_cancel_legacy_copy()
	if _worker != null:
		_pending_document = path
		return
	_start_job("document", Library.load_song.bind(path))


func accept_saved_document(document: Dictionary, preferred_track_id := "") -> void:
	song = document
	var tracks: Array = song.get("tracks", [])
	if preferred_track_id.is_empty() and preferred_track_for_path.is_valid():
		preferred_track_id = str(preferred_track_for_path.call(str(song.get("path", ""))))
	_track_index = _preferred_track(tracks, preferred_track_id)
	var displayed := song.duplicate()
	if title_for_display.is_valid(): displayed["title"] = title_for_display.call(song)
	_workspace.present(displayed, tracks, _track_index)
	if not tracks.is_empty(): select_track(_track_index, false)
	else:
		track = {}
		_workspace.set_track(track)
		track_ready.emit()
	document_changed.emit()


func _preferred_track(tracks: Array, preferred_track_id: String) -> int:
	for index in tracks.size():
		if not preferred_track_id.is_empty() and String(tracks[index].get("id", "")) == preferred_track_id: return index
	for index in tracks.size():
		if bool(tracks[index].get("playable", false)): return index
	return 0


func select_track(index: int, remember := true) -> void:
	if _worker != null or not _legacy_stage.is_empty() or index < 0: return
	var tracks: Array = song.get("tracks", [])
	if index >= tracks.size(): return
	_track_index = index
	track = tracks[index]
	if remember: preferred_track_selected.emit(str(song.get("path", "")), str(track.get("id", "")))
	if song.get("format", "") == "guitar_pro" and not str(track.get("score_file", "")).is_empty():
		_workspace.set_track(track, true)
		_start_job("track", Library.load_track_score.bind(song, track))
	else:
		_workspace.set_track(track)
		track_ready.emit()


func restore_editor_track(selection: Dictionary) -> void:
	var tracks: Array = song.get("tracks", [])
	var index := tracks.find_custom(func(candidate: Dictionary) -> bool: return candidate.id == selection.get("id", ""))
	if index < 0 or (_track_index == index and is_same(track, selection)): return
	_track_index = index
	track = selection
	_workspace.set_track(track)


func _start_job(kind: String, operation: Callable) -> bool:
	if _worker != null: return false
	_workspace.set_busy(true)
	_workspace.set_status(tr("读取曲谱…") if kind in ["document", "track", "legacy_result"] else "")
	_worker = Thread.new()
	if _worker.start(operation, Thread.PRIORITY_LOW) != OK:
		_worker = null
		_workspace.set_busy(false)
		_workspace.set_status(tr("editor.open_error"))
		return false
	_job_kind = kind
	set_process(true)
	return true


func _process(_delta: float) -> void:
	if _worker == null or _worker.is_alive(): return
	var result: Dictionary = _worker.wait_to_finish()
	_worker = null
	var job := _job_kind
	_job_kind = ""
	_workspace.set_busy(false)
	_workspace.set_status("")
	set_process(false)
	if not _pending_document.is_empty():
		if job.begins_with("legacy_"): _discard_staged_copy()
		var path := _pending_document
		_pending_document = ""
		load_document(path, _requested_track_id)
		return
	if job == "track":
		track = result
		_workspace.set_track(track)
		document_changed.emit()
		track_ready.emit()
		return
	if not result.get("ok", false):
		if job.begins_with("legacy_"): _discard_staged_copy()
		_workspace.set_status(Issue.describe(result.get("issue", {}), str(result.get("error", "")), false))
		return
	if job == "legacy_stage":
		var fields: Array = result.get("lost_fields", [])
		if fields.is_empty(): _publish_legacy_copy()
		else: _show_legacy_changes(fields)
		return
	if job == "legacy_publish":
		_discard_staged_copy()
		_start_job("legacy_result", Library.load_song.bind(str(result.path)))
		return
	var preferred := str(track.get("id", "")) if result.get("path", "") == song.get("path", "") else ""
	accept_saved_document(result, _requested_track_id if not _requested_track_id.is_empty() else preferred)
	_requested_track_id = ""
	if job == "legacy_result": _workspace.set_status(tr("editor.legacy.saved"))


func _exit_tree() -> void:
	if _worker != null: _worker.wait_to_finish()
	_discard_staged_copy()
