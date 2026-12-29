extends AudioStreamPlayer
## Short, explicit pitch checks share one player. No score rendering, transport,
## input recording or career session is involved.

const Guitar := preload("res://scripts/menu_string_sound.gd")
const STRUM_SECONDS := 0.024

var audition_level: Callable


func play_pitches(source: Array[int], direction := "") -> void:
	if source.is_empty(): return
	var pitches := source.duplicate()
	if direction == "up": pitches.reverse()
	var sound := AudioStreamSynchronized.new()
	sound.stream_count = pitches.size()
	# Schedule all strings against one audio clock. Using a leading silence
	# in each short PCM voice keeps strumming independent of the UI frame rate.
	for i in pitches.size():
		var nearest := 0
		for string in Guitar.STRING_MIDI.size():
			if absi(pitches[i] - Guitar.STRING_MIDI[string]) < absi(pitches[i] - Guitar.STRING_MIDI[nearest]): nearest = string
		var sample: AudioStreamWAV = Guitar.STRING_STREAMS[nearest]
		var voice := AudioStreamWAV.new()
		voice.format = sample.format
		voice.mix_rate = roundi(sample.mix_rate * pow(2.0, (pitches[i] - Guitar.STRING_MIDI[nearest]) / 12.0))
		var pcm := PackedByteArray()
		if not direction.is_empty(): pcm.resize(roundi(i * STRUM_SECONDS * voice.mix_rate) * 2)
		pcm.append_array(sample.data)
		voice.data = pcm
		sound.set_sync_stream(i, voice)
	stop()
	stream = sound
	var level := clampf(float(audition_level.call()), 0.0, 1.0) if audition_level.is_valid() else 0.5
	volume_linear = level / pitches.size()
	play()
