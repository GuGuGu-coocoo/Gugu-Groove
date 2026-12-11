extends RefCounted
## One offline worker at a time. Recovery never rewrites a legacy session.

signal archive_finished(folder: String, state: String)
signal report_finished(path: String, success: bool)

const AppIdentity = preload("res://scripts/app_identity.gd")
const RecordingSession = preload("res://scripts/recording_session.gd")

var _archives: Dictionary = {} # Folder -> whether an interrupted session may be sealed.
var _reports: Dictionary = {}
var _job: Dictionary = {}
var _folders := PackedStringArray()
var _scanner: Thread


func scan_existing(base: String) -> void:
	var directory := DirAccess.open(base)
	if directory == null: return
	for name: String in directory.get_directories():
		_folders.append(base.path_join(name))
	_folders.reverse()


func queue_archive(folder: String) -> void:
	_archives[folder] = false


func request_analysis(folder: String) -> bool:
	var session := RecordingSession.read_manifest(folder)
	if session.is_empty() or int(session.get("schema_version", 1)) not in [1, 2]: return false
	if int(session.get("schema_version", 1)) == 2:
		var writer := int(session.get("writer_pid", -1))
		if session.get("status") == "recording" and writer > 0 and OS.is_process_running(writer): return false
	if _job.get("folder") != folder or _job.get("kind") != "analysis": _reports[folder] = true
	return true


func has_pending_reports() -> bool:
	return not _reports.is_empty() or _job.get("kind") == "analysis"


func is_idle() -> bool:
	return _folders.is_empty() and _scanner == null and _job.is_empty() and _archives.is_empty() and not has_pending_reports()


func poll(allow_work: bool, active_folder: String, open_takes: Dictionary, traces: Dictionary) -> void:
	_poll_job()
	if not allow_work:
		_pause_archive()
		return
	_poll_scan()
	if not _job.is_empty(): return
	for folder: String in _archives.keys():
		if _is_open(folder, active_folder, open_takes, traces): continue
		var recover := bool(_archives[folder])
		_archives.erase(folder)
		_start_archive(folder, recover)
		return
	for folder: String in _reports.keys():
		if _is_open(folder, active_folder, open_takes, traces): continue
		_reports.erase(folder)
		var output := folder.path_join("analysis")
		_start_job("analysis", folder, "summarize_recording_session.py", [folder, "--analysis-dir", output])
		return


func _start_archive(folder: String, recover: bool) -> void:
	var cancel := OS.get_temp_dir().path_join("gugu-archive-%d-%d.cancel" % [OS.get_process_id(), Time.get_ticks_usec()])
	var arguments := PackedStringArray(["archive", folder, "--cancel-file", cancel])
	if recover: arguments.append("--recover")
	_start_job("archive", folder, "recording_archive.py", arguments)
	_job["cancel"] = cancel
	_job["recover"] = recover


func _start_job(kind: String, folder: String, tool: String, arguments: PackedStringArray) -> void:
	var path := AppIdentity.file_path("res://tools/" + tool)
	var python := AppIdentity.python_executable()
	var resources := AppIdentity.mac_recording_runtime()
	if not resources.is_empty():
		path = resources.path_join("tools").path_join(tool)
		python = resources.path_join("runtime/python/bin/python3")
	var command := PackedStringArray([path])
	command.append_array(arguments)
	var pid := OS.create_process(python, command)
	_job = {"kind": kind, "folder": folder, "pid": pid}


func _pause_archive() -> void:
	if _job.get("kind") != "archive" or _job.get("cancelled", false): return
	var file := FileAccess.open(_job["cancel"], FileAccess.WRITE)
	if file == null: return
	file.close()
	_job["cancelled"] = true


func _poll_job() -> void:
	if _job.is_empty(): return
	var pid := int(_job["pid"])
	if pid > 0 and OS.is_process_running(pid): return
	var exit_code := OS.get_process_exit_code(pid) if pid > 0 else -1
	var done := _job
	_job = {}
	var folder: String = done["folder"]
	if done["kind"] == "analysis":
		var report := folder.path_join("analysis/report.md")
		report_finished.emit(report, exit_code == 0 and FileAccess.file_exists(report))
		return
	if FileAccess.file_exists(done["cancel"]): DirAccess.remove_absolute(done["cancel"])
	if exit_code == 75 and done.get("cancelled", false):
		_archives[folder] = done["recover"]
		return
	if not done["recover"]:
		var session := RecordingSession.read_manifest(folder)
		var state := str(session.get("archive_state", "pending")) if exit_code == 0 else ("codec_unavailable" if exit_code == 69 else "pending")
		archive_finished.emit(folder, state)


func _poll_scan() -> void:
	if _scanner != null:
		if _scanner.is_alive(): return
		for folder: String in _scanner.wait_to_finish():
			if not _archives.has(folder) and _job.get("folder") != folder: _archives[folder] = true
		_scanner = null
	if _folders.is_empty(): return
	var worker := Thread.new()
	if worker.start(_find_interrupted.bind(_folders), Thread.PRIORITY_LOW) == OK:
		_folders = PackedStringArray()
		_scanner = worker


static func _find_interrupted(folders: PackedStringArray) -> PackedStringArray:
	var result := PackedStringArray()
	for folder: String in folders:
		var session := RecordingSession.read_manifest(folder)
		if int(session.get("schema_version", 1)) != 2: continue
		var state: String = session.get("archive_state", "")
		var writer := int(session.get("writer_pid", -1))
		if state == "pending" and (writer == OS.get_process_id() or writer <= 0 or not OS.is_process_running(writer)):
			result.append(folder)
		elif state == "ready":
			# Complete cleanup if the process stopped after publishing the manifest.
			for filename: String in session.get("integrity", {}):
				if filename == filename.get_file() and filename.ends_with(".zst") and FileAccess.file_exists(folder.path_join(filename.trim_suffix(".zst"))):
					result.append(folder)
					break
	return result


static func _is_open(folder: String, active_folder: String, takes: Dictionary, traces: Dictionary) -> bool:
	if folder == active_folder: return true
	for paths: Dictionary in [takes, traces]:
		for path: String in paths:
			if path.get_base_dir() == folder: return true
	return false


func finish_scan() -> void:
	if _scanner != null:
		_scanner.wait_to_finish()
		_scanner = null
