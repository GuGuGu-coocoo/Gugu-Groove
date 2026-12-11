extends RefCounted
## Expanded playback measures. Beats are absolute quarter notes and unaffected by
## the player's BPM choice. Seconds follow the tempo map of the supplied track.

const MAX_PLAYBACK_BARS := 16000 # Same limit as the Guitar Pro / MusicXML importer.

static func is_solo_track(track: Dictionary) -> bool:
	var pattern := RegEx.create_from_string("(?i)(?<![a-z0-9])solo(?![a-z0-9])|独奏|獨奏")
	var names: Array = [track.get("name", "")]
	names.append_array(track.get("name_translations", {}).values())
	return names.any(func(label: String) -> bool: return pattern.search(label) != null)


## The first and last occupied playback measures, using the original clock.
static func solo_span(track: Dictionary, bars: Array[Dictionary]) -> Vector2i:
	if bars.is_empty() or not is_solo_track(track): return Vector2i(-1, -1)
	var first := INF
	var end := -INF
	for note: Dictionary in track.get("notes", []):
		var beat := float(note.beat)
		first = minf(first, beat)
		end = maxf(end, beat + float(note.duration_beats))
	if not is_finite(first) or end <= first: return Vector2i(-1, -1)
	var first_bar := 0
	while first_bar + 1 < bars.size() and float(bars[first_bar].end_beat) <= first:
		first_bar += 1
	var last_bar := first_bar
	while last_bar + 1 < bars.size() and float(bars[last_bar].end_beat) < end - 0.000001:
		last_bar += 1
	return Vector2i(first_bar, last_bar)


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
