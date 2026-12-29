class_name GuitarBeatMetronome
extends Node
## Chart-synchronised reference clicks; never synthesises detected input notes.
signal beat(beat_in_bar: int, audible: bool)

const AudioVolume = preload("res://scripts/audio_volume.gd")
const SAMPLE_RATE := 48000
const CLICK_SECONDS := 0.03
const RESET_GAP_USEC := 100000
const DEFAULT_METER := Vector2i(4, 4)
const SUBDIVISIONS := {"beat": [0.0], "duplet": [0.0, 0.5],
	"triplet": [0.0, 1.0 / 3.0, 2.0 / 3.0], "quadruplet": [0.0, 0.25, 0.5, 0.75],
	"swing": [0.0, 2.0 / 3.0]}

var controller: GuitarFeelLab:
	set(value):
		if controller == value: return
		if is_instance_valid(controller) and controller.changed.is_connected(_on_controller_changed):
			controller.changed.disconnect(_on_controller_changed)
		controller = value
		if is_instance_valid(controller): controller.changed.connect(_on_controller_changed)
		_reset_transport()

var enabled := false:
	set(value):
		if _calibration_revision >= 0 and enabled == value: return
		enabled = value
		if _preview_playing: return
		if _calibration_revision >= 0 and _active():
			# The count-in samples and playback position survive either setting.
			_player.stream.data = _with_clicks if enabled else _count_in_only
		elif not enabled and is_instance_valid(controller) and controller.playhead_usec >= controller.count_in_until:
			_stop_click()

var volume := 0.5:
	set(value):
		volume = clampf(value, 0.0, 1.0)
		if is_instance_valid(_player): _apply_volume()

var playback_bus := &""
var beat_index := -1
var beat_count := 4
var accent_level := 0
var beat_flash_usec := -1
var audible_count := 0
var preview_bpm := 60.0
var preview_clock_usec: Callable = func() -> int: return Time.get_ticks_usec()
var _default_meter := DEFAULT_METER
var _preview_playing := false
var _preview_start_usec := 0
var _preview_last_pulse := -1
var _preview_accents: Array[int] = [3, 1, 1, 1]
var _preview_subdivision := "beat"
var _preview_pulse_usec := 1000000.0
var _player: AudioStreamPlayer
var _accent: AudioStreamWAV
var _secondary: AudioStreamWAV
var _ordinary: AudioStreamWAV
var _subdivision_click: AudioStreamWAV
var _source_peak := 0.0
var _mix_bus := &""
var _last_beat := -INF
var _chart_revision := -1
var _transport_paused := false
var _calibration_revision := -1
var _with_clicks := PackedByteArray()
var _count_in_only := PackedByteArray()


func _ready() -> void:
	_accent = make_click(true)
	_ordinary = make_click(false)
	_secondary = _make_click(1100.0, 0.85)
	_subdivision_click = _make_click(750.0, 0.35, 0.012)
	# All three accents share one output gain and retain their relative levels.
	_source_peak = AudioVolume.pcm16_peak(_accent.data)
	if playback_bus == &"":
		# A standalone metronome owns its own output protection.
		_mix_bus = StringName("Metronome_%d" % get_instance_id())
		AudioServer.add_bus()
		var bus := AudioServer.bus_count - 1
		AudioServer.set_bus_name(bus, _mix_bus)
		AudioServer.set_bus_send(bus, &"Master")
		var limiter := AudioEffectHardLimiter.new()
		limiter.ceiling_db = -1.5
		limiter.release = 0.05
		AudioServer.add_bus_effect(bus, limiter)
	_player = AudioStreamPlayer.new()
	# During songs the same limiter protects the sum of the backing and click.
	_player.bus = _mix_bus if playback_bus == &"" else playback_bus
	_apply_volume()
	add_child(_player)


func _exit_tree() -> void:
	_stop_click()
	if _mix_bus == &"": return
	var bus := AudioServer.get_bus_index(_mix_bus)
	if bus > 0: AudioServer.remove_bus(bus)


func _apply_volume() -> void:
	_player.volume_linear = AudioVolume.cue_gain(volume, db_to_linear(-8.0), _source_peak)


func _process(_delta: float) -> void:
	if _preview_playing:
		if _active(): stop_preview()
		else:
			_process_preview()
			return
	if not _active():
		_stop_click()
		return
	if controller.waiting_for_input:
		_stop_click()
		return
	var now := controller.playhead_usec
	# A finite chart has an analysis grace after its last beat, not another beat.
	if not controller.has_repeating_schedule() and now >= controller.time_at_beat(controller.playback_end_beat):
		_stop_click()
		beat_index = -1
		beat_flash_usec = -1
		return
	if _chart_revision != controller.chart_revision:
		_chart_revision = controller.chart_revision
		_last_beat = -INF
	var pulse := _chart_pulse(now)
	var current := float(pulse["quarter_beat"])
	if current < -4 or current <= _last_beat: return
	# After a slow frame, play just the current beat; never replay skipped clicks.
	_last_beat = current
	beat_index = int(pulse["index"])
	beat_count = int(pulse["numerator"])
	accent_level = _accent_at(beat_index, beat_count, int(pulse["denominator"]))
	beat_flash_usec = now
	var audible := now < controller.count_in_until or enabled
	if audible and is_instance_valid(_player):
		if _calibration_revision < 0:
			_player.stream = _click_for_accent(accent_level)
			_player.play()
		audible_count += 1
	beat.emit(beat_index, audible)


func visual_strength() -> float:
	if _preview_playing:
		var elapsed := maxi(0, int(preview_clock_usec.call()) - _preview_start_usec)
		var duration := _preview_pulse_usec
		var preview_pulse := floori(float(elapsed) / duration)
		if posmod(preview_pulse, _default_meter.x) == _default_meter.x - 1 \
				and float(elapsed) >= (preview_pulse + 1) * duration - minf(RESET_GAP_USEC, duration / 5.0): return 0.0
		return 1.0
	if not _active() or beat_flash_usec < 0: return 0.0
	var now := controller.playhead_usec
	if not controller.has_repeating_schedule() and now >= controller.time_at_beat(controller.playback_end_beat): return 0.0
	var pulse := _chart_pulse(now)
	if int(pulse["index"]) == int(pulse["numerator"]) - 1:
		var end := int(pulse["end_usec"])
		var length := end - int(pulse["start_usec"])
		# Keep the last lamp visible, then briefly clear the row before the next
		# downbeat. Short beats reserve no more than their last fifth for this gap.
		# The gap is truncated to whole microseconds.
		@warning_ignore("integer_division")
		var gap := mini(RESET_GAP_USEC, int(length / 5))
		if now >= end - gap: return 0.0
	return 1.0


func _chart_pulse(now: int) -> Dictionary:
	if now < controller.count_in_until:
		var duration := 60000000.0 / controller.count_in_tempo()
		var current := floori(float(now - controller.count_in_until) / duration)
		return {"quarter_beat": float(current), "index": posmod(current, 4), "numerator": 4, "denominator": 4,
			"start_usec": controller.count_in_until + roundi(current * duration),
			"end_usec": controller.count_in_until + roundi((current + 1) * duration)}
	var quarter := controller.beat_at_time(now)
	var bar := controller.bar_at_beat(quarter)
	var numerator := int(bar["numerator"])
	var denominator := int(bar["denominator"])
	var index := clampi(floori(float(bar["beat"]) + 0.0000001), 0, numerator - 1)
	var start := float(bar["bar_start"]) + index * 4.0 / denominator
	var end := minf(start + 4.0 / denominator, float(bar["bar_end"]))
	end = minf(end, controller.playback_end_beat)
	var cycle := floori(quarter / controller.playback_end_beat) if controller.has_repeating_schedule() else 0
	start += cycle * controller.playback_end_beat
	end += cycle * controller.playback_end_beat
	return {"quarter_beat": start, "index": index, "numerator": numerator, "denominator": denominator,
		"start_usec": controller.time_at_beat(start), "end_usec": controller.time_at_beat(end)}


func current_meter() -> Dictionary:
	if not _preview_playing and is_instance_valid(controller) and controller.follow_active:
		var pulse := _chart_pulse(controller.playhead_usec)
		return {"numerator": pulse["numerator"], "denominator": pulse["denominator"]}
	return {"numerator": _default_meter.x, "denominator": _default_meter.y}


func set_default_meter(numerator: int, denominator: int) -> bool:
	if numerator < 1 or numerator > 16 or denominator not in [1, 2, 4, 8, 16]: return false
	var next := Vector2i(numerator, denominator)
	if _default_meter == next: return true
	_default_meter = next
	_preview_accents = default_accents(numerator, denominator)
	if _preview_playing: start_preview(preview_bpm)
	return true


func set_preview_pattern(accents: Array, subdivision: String) -> bool:
	if accents.size() != _default_meter.x or not SUBDIVISIONS.has(subdivision): return false
	for value: Variant in accents:
		if not value is int or value < 0 or value > 3: return false
	_preview_accents.assign(accents)
	_preview_subdivision = subdivision
	if _preview_playing: start_preview(preview_bpm)
	return true


static func default_accents(numerator: int, denominator: int) -> Array[int]:
	var accents: Array[int] = []
	if numerator < 1 or numerator > 16 or denominator not in [1, 2, 4, 8, 16]: return accents
	for index in range(numerator): accents.append(_accent_at(index, numerator, denominator))
	return accents


func start_preview(tempo: float) -> bool:
	if _active() or not is_instance_valid(_player) or not is_finite(tempo) or tempo < 30 or tempo > 999: return false
	_stop_click()
	preview_bpm = tempo
	_preview_playing = true
	_preview_last_pulse = -1
	_player.stream = _make_preview_loop()
	_preview_start_usec = int(preview_clock_usec.call())
	_player.play()
	_process_preview()
	return true


func stop_preview() -> void:
	if not _preview_playing: return
	_preview_playing = false
	_stop_click()
	beat_index = -1
	beat_flash_usec = -1


func is_preview_playing() -> bool:
	return _preview_playing


func _process_preview() -> void:
	var now := int(preview_clock_usec.call())
	var duration := _preview_pulse_usec
	var pulse := floori(float(maxi(0, now - _preview_start_usec)) / duration)
	if pulse <= _preview_last_pulse: return
	_preview_last_pulse = pulse
	beat_count = _default_meter.x
	beat_index = posmod(pulse, beat_count)
	accent_level = _preview_accents[beat_index]
	beat_flash_usec = now
	var audible := accent_level > 0
	if audible: audible_count += 1
	beat.emit(beat_index, audible)


func _make_preview_loop() -> AudioStreamWAV:
	var pulse_frames := SAMPLE_RATE * 60.0 / preview_bpm * 4.0 / _default_meter.y
	var frames := maxi(1, roundi(pulse_frames * _default_meter.x))
	_preview_pulse_usec = float(frames) * 1000000.0 / SAMPLE_RATE / _default_meter.x
	var pcm := PackedByteArray()
	pcm.resize(frames * 2)
	pcm.fill(0)
	var offsets: Array = SUBDIVISIONS[_preview_subdivision]
	for index in range(_default_meter.x):
		if _preview_accents[index] == 0: continue
		for sub_index in range(offsets.size()):
			var click := _click_for_accent(_preview_accents[index]) if sub_index == 0 else _subdivision_click
			var first_frame := roundi((index + float(offsets[sub_index])) * pulse_frames)
			# Wrap each tail into the next bar, including bars shorter than a click.
			# The audio mixer repeats this PCM; drawing only updates the main lamps.
			for sample_index in range(click.data.size() >> 1):
				var offset := posmod(first_frame + sample_index, frames) * 2
				var mixed := pcm.decode_s16(offset) + click.data.decode_s16(sample_index * 2)
				pcm.encode_s16(offset, clampi(mixed, -32767, 32767))
	var stream := AudioStreamWAV.new()
	stream.format = AudioStreamWAV.FORMAT_16_BITS
	stream.mix_rate = SAMPLE_RATE
	stream.loop_mode = AudioStreamWAV.LOOP_FORWARD
	stream.loop_begin = 0
	stream.loop_end = frames
	stream.data = pcm
	return stream


func _click_for_accent(level: int) -> AudioStreamWAV:
	return _accent if level == 3 else (_secondary if level == 2 else _ordinary)


static func _accent_at(index: int, numerator: int, denominator: int) -> int:
	if index == 0: return 3
	if denominator == 8:
		if numerator in [6, 9, 12] and index % 3 == 0: return 2
		if numerator == 7 and index in [2, 4]: return 2
	return 1


func _active() -> bool:
	return is_instance_valid(controller) and controller.follow_active and not controller.paused and controller.phase != "complete"


func _on_controller_changed() -> void:
	if _preview_playing:
		if _active(): stop_preview()
		else: return
	if not is_instance_valid(controller) or not controller.follow_active or controller.phase == "complete" \
			or (_calibration_revision >= 0 and controller.chart_revision != _calibration_revision):
		_reset_transport()
	elif controller.paused:
		_transport_paused = true
		_stop_click()
		beat_index = -1
		beat_flash_usec = -1
	elif _transport_paused:
		# Resume shifts chart_start by the pause duration. Retain the current beat
		# as consumed so that the same reference click is not replayed on resume.
		_transport_paused = false
		if _chart_revision == controller.chart_revision:
			var now := controller.playhead_usec
			_last_beat = float(_chart_pulse(now)["quarter_beat"])


func _reset_transport() -> void:
	stop_preview()
	_stop_click()
	if _calibration_revision >= 0:
		_player.stream = null
		_with_clicks = PackedByteArray()
		_count_in_only = PackedByteArray()
		_calibration_revision = -1
	_last_beat = -INF
	_chart_revision = -1
	_transport_paused = false
	beat_index = -1
	beat_count = 4
	beat_flash_usec = -1


func _stop_click() -> void:
	if is_instance_valid(_player): _player.stop()


# One finite PCM track keeps the clicks spaced by samples even if drawing stalls.
func start_calibration_clicks(tempo: float, end_beat: int) -> int:
	_reset_transport()
	_calibration_revision = controller.chart_revision
	return _play_calibration_track(tempo, -4, end_beat, 0.0)


func _output_delay_seconds() -> float:
	return AudioServer.get_output_latency() + maxf(0.0, AudioServer.get_time_to_next_mix())


func resume_calibration_clicks() -> int:
	var frozen := controller.playhead_usec
	var first := maxi(-4, floori(controller.beat_at_time(frozen)) + 1)
	var end := ceili(controller.playback_end_beat)
	if first >= end: return int(controller.clock_usec.call())
	var until_first := (controller.time_at_beat(first) - frozen) / 1000000.0
	return _play_calibration_track(controller.bpm, first, end, until_first)


func _play_calibration_track(tempo: float, first: int, end: int, until_first: float) -> int:
	var pcm := PackedByteArray()
	var accent := _accent.data
	var ordinary := _ordinary.data
	var beat_seconds := 60.0 / tempo
	pcm.resize(2 * roundi(SAMPLE_RATE * (until_first + (end - first - 1) * beat_seconds)) + accent.size())
	pcm.fill(0)
	for beat_number in range(first, end):
		if beat_number == maxi(0, first): _count_in_only = pcm.duplicate()
		var offset := 2 * roundi(SAMPLE_RATE * (until_first + (beat_number - first) * beat_seconds))
		var click := accent if posmod(beat_number, 4) == 0 else ordinary
		for i in range(click.size()): pcm[offset + i] = click[i]
	var stream := AudioStreamWAV.new()
	stream.format = AudioStreamWAV.FORMAT_16_BITS
	stream.mix_rate = SAMPLE_RATE
	_with_clicks = pcm
	stream.data = _with_clicks if enabled else _count_in_only
	_player.stream = stream
	var audible_at := int(controller.clock_usec.call()) + roundi(_output_delay_seconds() * 1000000.0)
	_player.play()
	return audible_at


static func make_click(accent: bool) -> AudioStreamWAV:
	return _make_click(1300.0 if accent else 900.0, 1.0 if accent else 0.7)


static func _make_click(frequency: float, level: float, seconds := CLICK_SECONDS) -> AudioStreamWAV:
	var count := int(SAMPLE_RATE * seconds)
	var bytes := PackedByteArray()
	bytes.resize(count * 2)
	for index in range(count):
		var time := float(index) / SAMPLE_RATE
		var attack := minf(1.0, time / 0.0005)
		var release := minf(1.0, (seconds - time) / 0.005)
		var envelope := 0.65 * level * attack * exp(-time / 0.006) * release
		var wave := sin(TAU * frequency * time) + 0.2 * sin(TAU * frequency * 2.3 * time)
		var sample := roundi(envelope * wave * 32767.0)
		bytes[index * 2] = sample & 255
		bytes[index * 2 + 1] = (sample >> 8) & 255
	var stream := AudioStreamWAV.new()
	stream.format = AudioStreamWAV.FORMAT_16_BITS
	stream.mix_rate = SAMPLE_RATE
	stream.stereo = false
	stream.loop_mode = AudioStreamWAV.LOOP_DISABLED
	stream.data = bytes
	return stream
