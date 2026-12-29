extends RefCounted
## Read the prepared stems at the audible preview clock, before mixer gain.
## One pending request replaces older ones; neither seeking nor stopping waits for disk.

const STALE_SECONDS := 0.2

var _thread := Thread.new()
var _reader := Reader.new()


func sample(seconds: float, paths: Dictionary) -> Dictionary:
	if paths.is_empty() or not is_finite(seconds) or seconds < 0.0:
		clear()
		return {}
	if not _thread.is_started() and _thread.start(_reader.run, Thread.PRIORITY_LOW) != OK:
		return {}
	return _reader.request(seconds, paths)


func clear() -> void:
	if _thread.is_started(): _reader.request(0.0, {})


func shutdown() -> void:
	if not _thread.is_started(): return
	_reader.stop()
	_thread.wait_to_finish()
	_reader = Reader.new()


func _notification(what: int) -> void:
	# A RefCounted can no longer call methods on itself after its last release.
	if what == NOTIFICATION_PREDELETE and _thread.is_started():
		_reader.stop()
		_thread.wait_to_finish()


class Reader:
	var lock := Mutex.new()
	var wake := Semaphore.new()
	var pending := false
	var closing := false
	var paths := {}
	var seconds := 0.0
	var peaks := {}
	var measured_at := -1.0

	func request(at: float, tracks: Dictionary) -> Dictionary:
		lock.lock()
		if tracks != paths:
			# Replace the snapshot rather than mutating one the reader may be using.
			paths = tracks.duplicate()
			peaks = {}
		elif tracks.is_empty():
			lock.unlock()
			return {}
		seconds = at
		if not pending:
			pending = true
			wake.post()
		var result := peaks.duplicate() if absf(at - measured_at) <= STALE_SECONDS else {}
		lock.unlock()
		return result

	func stop() -> void:
		lock.lock()
		closing = true
		wake.post()
		lock.unlock()

	func run() -> void:
		var sources := {}
		var previous := {}
		while true:
			wake.wait()
			lock.lock()
			if closing:
				lock.unlock()
				return
			var tracks := paths
			var at := seconds
			pending = false
			lock.unlock()

			if not is_same(tracks, previous):
				sources.clear()
				previous = tracks
			var levels := {}
			var by_path := {}
			for id: String in tracks:
				var path: String = tracks[id]
				if not sources.has(path): sources[path] = _open(path)
				if not by_path.has(path): by_path[path] = _peak(sources[path], at)
				levels[id] = by_path[path]
			lock.lock()
			if is_same(tracks, paths):
				peaks = levels
				measured_at = at
			lock.unlock()

	# The stem renderer and Godot's PCM16 WAV exporter both use 44-byte headers.
	func _open(path: String) -> Dictionary:
		var file := FileAccess.open(path, FileAccess.READ)
		if file == null: return {}
		var header := file.get_buffer(44)
		if header.size() != 44 or header.slice(0, 4).get_string_from_ascii() != "RIFF" \
				or header.slice(8, 16).get_string_from_ascii() != "WAVEfmt " \
				or header.decode_u16(20) != 1 or header.decode_u16(34) != 16 \
				or header.slice(36, 40).get_string_from_ascii() != "data":
			return {}
		var channels := header.decode_u16(22)
		var rate := header.decode_u32(24)
		if channels not in [1, 2] or rate < 1 or rate > 192000: return {}
		return {"file": file, "stride": channels * 2, "rate": rate,
			"length": mini(header.decode_u32(40), file.get_length() - 44)}

	func _peak(source: Dictionary, at: float) -> float:
		if source.is_empty(): return 0.0
		var file: FileAccess = source.file
		var offset: int = floori(maxf(0.0, at - 0.04) * source.rate) * source.stride
		if offset >= source.length: return 0.0
		file.seek(44 + offset)
		var data := file.get_buffer(mini(ceili(source.rate * 0.05) * source.stride, source.length - offset))
		var peak := 0
		for i in range(0, data.size() - 1, 2):
			peak = maxi(peak, absi(data.decode_s16(i)))
		return peak / 32768.0
