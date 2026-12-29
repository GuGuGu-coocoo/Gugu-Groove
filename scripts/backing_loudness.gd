extends RefCounted
## One integrated measurement per rendered timeline and default mix.
const Identity = preload("res://scripts/app_identity.gd")
const TARGET_LUFS := -18.0
const TRUE_PEAK_DB := -1.5

var gain_db := 0.0
var _key := ""
var _pending := {}
var _thread: Thread
var _cancel: Semaphore


func select_mix(root: String, render_key: String, tracks: Array, reference: PackedStringArray) -> void:
	if root.is_empty() or render_key.is_empty() or reference.is_empty():
		clear()
		return
	var key := JSON.stringify(["ebu-r128-v1", render_key, Array(reference)]).sha256_text()
	if key == _key: return
	clear()
	var paths := PackedStringArray()
	for track: Dictionary in tracks:
		if str(track.id) in reference: paths.append(ProjectSettings.globalize_path(track.audio_path))
	if paths.size() != reference.size(): return
	_key = key
	var folder := ProjectSettings.globalize_path(root.path_join("loudness"))
	_pending = {"key": key, "paths": Array(paths), "output": folder.path_join(key + ".json"),
		"parent_pid": OS.get_process_id()}
	_start_pending()


func clear() -> void:
	if _cancel != null: _cancel.post()
	_key = ""
	_pending = {}
	gain_db = 0.0


func _start_pending() -> void:
	if _pending.is_empty() or _thread != null: return
	_cancel = Semaphore.new()
	_thread = Thread.new()
	var run := _measure.bind(_pending, _cancel, Identity.python_executable(),
		Identity.file_path("res://tools/backing_loudness.py"))
	_pending = {}
	if _thread.start(run, Thread.PRIORITY_LOW) != OK:
		_thread = null
		_cancel = null


func poll() -> void:
	if _thread == null or _thread.is_alive(): return
	var result: Dictionary = _thread.wait_to_finish()
	_thread = null
	_cancel = null
	if not _key.is_empty() and result.get("key", "") == _key and not result.silent:
		gain_db = minf(TARGET_LUFS - float(result.lufs), TRUE_PEAK_DB - float(result.true_peak_db))
	_start_pending()


func shutdown() -> void:
	clear()
	if _thread != null: _thread.wait_to_finish()
	_thread = null
	_cancel = null


static func _cached(job: Dictionary) -> Dictionary:
	if not FileAccess.file_exists(job.output): return {}
	var result: Variant = JSON.parse_string(FileAccess.get_file_as_string(job.output))
	if not result is Dictionary or result.get("key") != job.key or not result.get("silent") is bool: return {}
	for field in ["lufs", "true_peak_db"]:
		if typeof(result.get(field)) not in [TYPE_INT, TYPE_FLOAT] or not is_finite(result[field]): return {}
	return result


static func _measure(job: Dictionary, cancel: Semaphore, python: String, worker: String) -> Dictionary:
	var hit := _cached(job)
	if not hit.is_empty(): return hit
	# Avoid launching FFmpeg while the player clicks through parts.
	for step in 6:
		if cancel.try_wait(): return {}
		OS.delay_msec(40)
	var folder: String = job.output.get_base_dir()
	if DirAccess.make_dir_recursive_absolute(folder) != OK or cancel.try_wait(): return {}
	var path := folder.path_join("request-%d-%d.json" % [job.parent_pid, cancel.get_instance_id()])
	var request := FileAccess.open(path, FileAccess.WRITE)
	if request == null: return {}
	request.store_string(JSON.stringify(job))
	request.close()
	var pid := OS.create_process(python, PackedStringArray(["-B", worker, "--request", path]))
	# Removing the request tells the worker to reap its FFmpeg child.
	while pid > 0 and OS.is_process_running(pid):
		if cancel.try_wait():
			DirAccess.remove_absolute(path)
			return {}
		OS.delay_msec(50)
	DirAccess.remove_absolute(path)
	return _cached(job)
