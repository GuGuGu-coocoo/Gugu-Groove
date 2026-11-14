extends RefCounted
## Expanded playback measures. Beats are absolute quarter notes and unaffected by
## the player's BPM choice. Seconds follow the tempo map of the supplied track.

const MAX_PLAYBACK_BARS := 16000 # Same limit as the Guitar Pro / MusicXML importer.

static func ranges(track: Dictionary) -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	var length := float(track.get("length_beats", 0))
	if length <= 0.0: return result
	var width := float(track.get("quarter_beats_per_bar", track.get("beats_per_bar", 4)))
	var starts: Array = track.get("bar_starts", [])
	var count := starts.size() if not starts.is_empty() else ceili(length / width)
	# A four-byte MIDI delta can encode years of silence. Keep ordinary playback
	# available without materializing an unbounded list of loop selectors.
	if count > MAX_PLAYBACK_BARS: return result
	var tempos: Array = track.get("tempo_map", [])
	var tempo_index := 0
	var bpm := float(tempos[0]["bpm"]) if not tempos.is_empty() else float(track.get("bpm", 120))
	var seconds := 0.0
	var start := 0.0
	for i in range(count):
		var end := length
		if i + 1 < count:
			end = float(starts[i + 1]) if not starts.is_empty() else start + width
		var start_seconds := seconds
		var cursor := start
		while tempo_index + 1 < tempos.size() and float(tempos[tempo_index + 1]["beat"]) <= end:
			tempo_index += 1
			var change := float(tempos[tempo_index]["beat"])
			seconds += (change - cursor) * 60.0 / bpm
			cursor = change
			bpm = float(tempos[tempo_index]["bpm"])
		seconds += (end - cursor) * 60.0 / bpm
		result.append({"start_beat": start, "end_beat": end,
			"start_seconds": start_seconds, "end_seconds": seconds})
		start = end
	return result
