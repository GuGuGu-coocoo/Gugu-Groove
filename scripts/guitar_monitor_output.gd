extends AudioStreamPlayer
## Receives one native mono PCM stream on loopback. Only this bus is for guitar monitoring.
const BUS := &"Guitar Monitor"
const HEADER_BYTES := 32
const MAX_FRAMES := 512
const MAGIC := 0x504d4747 # GGMP in little endian
const MAX_PACKET_AGE_USEC := 80000

var stream_id := 0
var _peer := PacketPeerUDP.new()
var _wake := PacketPeerUDP.new()
var _worker := Thread.new()
var _finish := Semaphore.new()
var _lock := Mutex.new()
var _stats: Dictionary = {}
var _clock_offset := NAN
var _gain := 0.5
var _queue_target_seconds := 0.0
var _smoothed_depth := 0.0
var _mix_period := 0.0
var _queue_ceiling := 0.0
var _last_mix_skips := -1
var _wasapi_queue_floor := 0.0
var _wasapi_stable_seconds := 0.0


func set_host_clock(offset: float) -> void:
	_lock.lock()
	_clock_offset = offset
	_lock.unlock()


func set_level(level: float) -> void:
	# Match the native fader for simulated inputs on this legacy route.
	_lock.lock()
	_gain = level if level <= 0.5 else 0.5 * pow(2.0, 6.0 * (level - 0.5))
	_lock.unlock()


func _ready() -> void:
	if AudioServer.get_bus_index(BUS) < 0:
		AudioServer.add_bus()
		var index := AudioServer.bus_count - 1
		AudioServer.set_bus_name(index, BUS)
		AudioServer.set_bus_send(index, &"Master")
	bus = BUS
	set_process(false)


func _process(delta: float) -> void:
	# Independent input/output clocks can slowly fill or empty the ring even
	# with perfect packet delivery. Steer Godot's existing resampler gradually.
	var current := statistics()
	if current.get("frames_pushed", 0) == 0: return
	var rate := float(current.sample_rate)
	var depth := float(current.queue_frames) / rate
	if _mix_period > 0.0:
		var skips := int(current.mix_underruns)
		if _last_mix_skips >= 0 and skips > _last_mix_skips:
			# A route that actually underruns gets more headroom. Smooth rate
			# correction builds it without inserting another silent block.
			_queue_target_seconds = minf(_queue_target_seconds + _mix_period, _queue_ceiling)
			_wasapi_stable_seconds = 0.0
		elif _wasapi_queue_floor > 0.0:
			_wasapi_stable_seconds += delta
			if _wasapi_stable_seconds >= 2.0:
				_queue_target_seconds = move_toward(_queue_target_seconds, _wasapi_queue_floor, delta * 0.002)
		_last_mix_skips = skips
	_smoothed_depth = lerpf(_smoothed_depth, depth, 1.0 - exp(-delta / 0.5))
	var correction := clampf((_smoothed_depth - _queue_target_seconds) / 2.0, -0.004, 0.004)
	(stream as AudioStreamGenerator).mix_rate = rate * (1.0 + correction)


func open_route() -> int:
	if _peer.bind(0, "127.0.0.1", 131072) != OK: return 0
	# The worker sleeps in wait() even if the helper dies. A private loopback
	# packet wakes it immediately on pause/exit so we can join before stopping audio.
	if _wake.bind(0, "127.0.0.1") != OK or _wake.set_dest_address("127.0.0.1", _peer.get_local_port()) != OK:
		_wake.close()
		_peer.close()
		return 0
	stream_id = maxi(1, OS.get_entropy(4).decode_u32(0) & 0x7fffffff)
	_stats = {}
	return _peer.get_local_port()


func begin_playback(rate: int, clock_ready: bool, clock_offset: float, input_buffer_frames := 0) -> bool:
	if rate <= 0: return false
	var generator := AudioStreamGenerator.new()
	generator.mix_rate = rate
	# The queue has room for one driver mix plus a short capture burst. It is
	# fed at the input rate, never filled to capacity just to start playback.
	var mix_seconds := maxf(0.0, AudioServer.get_time_since_last_mix() + AudioServer.get_time_to_next_mix())
	var driver := AudioServer.get_driver_name()
	var wasapi := driver == "WASAPI" and input_buffer_frames > 0
	_mix_period = mix_seconds if driver == "CoreAudio" or wasapi else 0.0
	var input_period := float(input_buffer_frames) / rate if _mix_period > 0.0 else 0.0
	generator.buffer_length = maxf(0.06, 2 * maxf(mix_seconds, input_period) + 0.02)
	# The helper can produce samples while the main thread waits for its ACK.
	# Start at the live edge instead of playing that backlog throughout the song.
	for unused in range(_peer.get_available_packet_count()): _peer.get_packet()
	set_host_clock(clock_offset if clock_ready else NAN)
	stream = generator
	play()
	var playback := get_stream_playback() as AudioStreamGeneratorPlayback
	if playback == null: return false
	var capacity := playback.get_frames_available()
	_queue_ceiling = mix_seconds + maxf(0.013, input_period + 0.004)
	_queue_target_seconds = _queue_ceiling
	_last_mix_skips = -1
	if input_period > 0.0:
		# An actual input callback must arrive before the short queue runs dry.
		# Keep the previous reserve on outputs with large mix periods.
		_queue_target_seconds = mix_seconds + maxf(input_period, minf(0.013, mix_seconds + 0.004))
	_wasapi_queue_floor = 0.0
	_wasapi_stable_seconds = 0.0
	if wasapi and mix_seconds > 0.0:
		# Cover a mixer cycle and a capture packet. Fall back to the former
		# 13 ms reserve on fast routes, then shed the extra delay once stable.
		_wasapi_queue_floor = mix_seconds + input_period + 0.002
		_queue_target_seconds = _wasapi_queue_floor
		_queue_ceiling = mix_seconds + maxf(0.013, input_period + 0.006)
	_smoothed_depth = _queue_target_seconds
	var target_limit := mini(capacity, ceili((2 * maxf(mix_seconds, input_period) + 0.040) * rate))
	var lead := PackedVector2Array()
	lead.resize(mini(capacity, ceili(_queue_target_seconds * rate)))
	playback.push_buffer(lead)
	set_process(true)
	return _worker.start(_receive.bind(playback, rate, capacity, target_limit)) == OK


func close_route() -> void:
	set_process(false)
	if _worker.is_started():
		_finish.post()
		_wake.put_packet(PackedByteArray([0]))
		_worker.wait_to_finish()
		# A socket error may already have ended the worker.
		_finish.try_wait()
	stop()
	stream = null
	_wake.close()
	_peer.close()
	stream_id = 0


func statistics() -> Dictionary:
	_lock.lock()
	var current := _stats.duplicate()
	_lock.unlock()
	return current


# The worker is the sole socket reader and Generator writer. It touches no scene
# nodes or game state. Rendering stalls cannot stall the native capture worker.
func _receive(playback: AudioStreamGeneratorPlayback, rate: int, capacity: int, target_limit: int) -> void:
	var expected_frame := -1
	var pushed := 0
	var dropped := 0
	var gaps := 0
	var last_issue := 0
	var last_data := 0
	var last_delivery_ms := -1.0
	var skips := playback.get_skips()
	while not _finish.try_wait():
		var packets := _peer.get_available_packet_count()
		if packets == 0:
			if _peer.wait() != OK:
				_lock.lock()
				_stats["receive_failed"] = true
				_lock.unlock()
				return
			continue
		_lock.lock()
		var offset := _clock_offset
		var gain := _gain
		_lock.unlock()
		for unused in range(packets):
			var packet := _peer.get_packet()
			if _peer.get_packet_ip() != "127.0.0.1" or packet.size() < HEADER_BYTES: continue
			if packet.decode_u32(0) != MAGIC or packet.decode_u32(4) != stream_id or packet.decode_u32(8) != rate: continue
			var count := packet.decode_u32(12)
			if count == 0 or count > MAX_FRAMES or packet.size() != HEADER_BYTES + 4 * count: continue
			var frame := packet.decode_u64(16)
			if expected_frame >= 0 and frame < expected_frame: continue
			var now := Time.get_ticks_usec()
			if expected_frame >= 0 and frame > expected_frame:
				gaps += frame - expected_frame
				last_issue = now
			expected_frame = frame + count
			last_data = now
			if is_finite(offset):
				last_delivery_ms = now / 1000.0 - (packet.decode_double(24) - offset) * 1000.0
			if last_delivery_ms * 1000.0 > MAX_PACKET_AGE_USEC or capacity - playback.get_frames_available() + count > target_limit:
				dropped += count
				last_issue = now
				continue
			var mono := packet.slice(HEADER_BYTES).to_float32_array()
			var stereo := PackedVector2Array()
			stereo.resize(count)
			for i in range(count):
				var sample := mono[i] * gain
				if gain > 1.0 and absf(sample) > 0.85:
					var excess := absf(sample) - 0.85
					sample = signf(sample) * (0.85 + 0.15 * excess / (0.15 + excess))
				stereo[i] = Vector2(sample, sample)
			playback.push_buffer(stereo)
			pushed += count
		var current_skips := playback.get_skips()
		if current_skips > skips and pushed > 0: last_issue = Time.get_ticks_usec()
		skips = current_skips
		_lock.lock()
		_stats = {"sample_rate": rate, "frames_pushed": pushed, "input_gap_frames": gaps,
			"dropped_frames": dropped, "mix_underruns": skips, "queue_frames": capacity - playback.get_frames_available(),
			"queue_limit_frames": target_limit, "delivery_ms": last_delivery_ms, "last_packet_usec": last_data, "last_issue_usec": last_issue}
		_lock.unlock()


func _exit_tree() -> void:
	close_route()
