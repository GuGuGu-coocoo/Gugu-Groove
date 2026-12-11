extends RefCounted
## Records game events off the playback thread. A failed take keeps its written prefix.

const RecordingSession = preload("res://scripts/recording_session.gd")
const EVENT_LIMIT := 4096

var _thread := Thread.new()
var _mutex := Mutex.new()
var _wake := Semaphore.new()
var _events: Array[Dictionary] = []
var _sealed := false
var _failure := ""


func begin(path: String, header: Dictionary, chart: Dictionary) -> String:
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file == null: return error_string(FileAccess.get_open_error())
	var result := _thread.start(_write.bind(file, header, chart), Thread.PRIORITY_LOW)
	if result != OK: file.close()
	return "" if result == OK else error_string(result)


func append(event: Dictionary) -> void:
	_mutex.lock()
	if not _sealed:
		if _events.size() >= EVENT_LIMIT:
			_failure = "The game event recording queue filled up. The saved prefix is retained."
			_sealed = true
			_wake.post()
		else:
			var first := _events.is_empty()
			_events.append(event)
			if first: _wake.post()
	_mutex.unlock()


func seal() -> void:
	_mutex.lock()
	if not _sealed:
		_sealed = true
		_wake.post()
	_mutex.unlock()


func is_writing() -> bool:
	return _thread.is_alive()


func join() -> String:
	return _thread.wait_to_finish()


func _write(file: FileAccess, header: Dictionary, chart: Dictionary) -> String:
	var chart_error := ""
	if not chart.is_empty():
		chart_error = RecordingSession.write_chart_snapshot(file.get_path().get_base_dir(), chart)
	file.store_line(JSON.stringify(header, "", false, true))
	file.flush()
	while file.get_error() == OK:
		_wake.wait()
		_mutex.lock()
		var batch := _events
		_events = []
		var finished := _sealed
		var failure := _failure
		_mutex.unlock()
		for event: Dictionary in batch:
			file.store_line(JSON.stringify(event, "", false, true))
			if file.get_error() != OK: break
		if finished:
			file.flush()
			if file.get_error() != OK: break
			file.close()
			return failure if not failure.is_empty() else chart_error
	var error := error_string(file.get_error())
	file.close()
	return "Could not write the game event recording: " + error
