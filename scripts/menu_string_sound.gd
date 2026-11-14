class_name GuitarMenuStringSound
extends Node
## A confirmed menu action plays one recorded open-string cue; never follows input audio.

const AudioVolume = preload("res://scripts/audio_volume.gd")
const SAMPLE_RATE := 48000
const CUE_SECONDS := 0.8
const VOLUME_DB := -12.0
const STRING_MIDI := [64, 59, 55, 50, 45, 40]
const STRING_STREAMS := [
	preload("res://assets/audio/menu_strings/string_1_e4.wav"),
	preload("res://assets/audio/menu_strings/string_2_b3.wav"),
	preload("res://assets/audio/menu_strings/string_3_g3.wav"),
	preload("res://assets/audio/menu_strings/string_4_d3.wav"),
	preload("res://assets/audio/menu_strings/string_5_a2.wav"),
	preload("res://assets/audio/menu_strings/string_6_e2.wav"),
]

var volume := 0.5:
	set(value):
		volume = clampf(value, 0.0, 1.0)
		if is_instance_valid(_player): _apply_volume()

var _streams: Array[AudioStreamWAV] = []
var _player: AudioStreamPlayer
var _selection_player: AudioStreamPlayer
var _soft_stream: AudioStreamWAV
var _source_peak := 0.0
var _mix_bus := &""


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	_streams.assign(STRING_STREAMS)
	# One gain preserves the recorded level differences across all six strings.
	for stream: AudioStreamWAV in _streams:
		_source_peak = maxf(_source_peak, AudioVolume.pcm16_peak(stream.data))
	# A short, softly faded excerpt of the existing licensed guitar recording.
	var source := STRING_STREAMS[0].data
	var length := int(SAMPLE_RATE * 0.12)
	var data := source.slice(0, length * 2)
	for i in range(length):
		var sample := int(data[i * 2]) | (int(data[i * 2 + 1]) << 8)
		if sample >= 32768: sample -= 65536
		var fade := minf(1.0, float(length - i) / float(SAMPLE_RATE * 0.06))
		var scaled := int(round(sample * fade))
		data[i * 2] = scaled & 255
		data[i * 2 + 1] = (scaled >> 8) & 255
	_soft_stream = AudioStreamWAV.new()
	_soft_stream.format = AudioStreamWAV.FORMAT_16_BITS
	_soft_stream.mix_rate = SAMPLE_RATE
	_soft_stream.data = data
	# Limit after resampling and after both cue voices have been summed.
	_mix_bus = StringName("MenuCues_%d" % get_instance_id())
	AudioServer.add_bus()
	var bus := AudioServer.bus_count - 1
	AudioServer.set_bus_name(bus, _mix_bus)
	AudioServer.set_bus_send(bus, &"Master")
	var limiter := AudioEffectHardLimiter.new()
	limiter.ceiling_db = -1.5
	limiter.release = 0.05
	AudioServer.add_bus_effect(bus, limiter)
	_player = AudioStreamPlayer.new()
	_player.bus = _mix_bus
	_player.max_polyphony = 1
	add_child(_player)
	_selection_player = AudioStreamPlayer.new()
	_selection_player.bus = _mix_bus
	_selection_player.max_polyphony = 1
	add_child(_selection_player)
	_apply_volume()


func _exit_tree() -> void:
	if is_instance_valid(_player): _player.stop()
	if is_instance_valid(_selection_player): _selection_player.stop()
	var bus := AudioServer.get_bus_index(_mix_bus)
	if bus > 0: AudioServer.remove_bus(bus)


func _apply_volume() -> void:
	var gain := AudioVolume.cue_gain(volume, db_to_linear(VOLUME_DB), _source_peak)
	_player.volume_linear = gain * (db_to_linear(-12.0) if _player.stream == _soft_stream else 1.0)
	_selection_player.volume_linear = gain * db_to_linear(-18.0)


func play_string(string_number: int) -> bool:
	if string_number < 1 or string_number > STRING_MIDI.size() or not is_instance_valid(_player):
		return false
	# Replacing the current voice gives rapid selections immediate feedback, without a queue.
	_player.stop()
	_player.stream = _streams[string_number - 1]
	_apply_volume()
	_player.play()
	return true


func play_soft(selection := false) -> bool:
	if not is_instance_valid(_player) or _soft_stream == null: return false
	var player := _selection_player if selection else _player
	if not is_instance_valid(player): return false
	player.stop()
	player.stream = _soft_stream
	_apply_volume()
	player.play()
	return true


func wait_until_finished() -> void:
	if is_instance_valid(_player) and _player.playing:
		await _player.finished
