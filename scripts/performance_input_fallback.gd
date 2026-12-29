extends RefCounted
## Compatibility with capture helpers that send voice measurements but no
## display fields. Never FFT the subsampled scope waveform or invent harmonics.
const INTERVALS = preload("res://scripts/chord_voicing_match.gd").INTERVALS
const MusicDisplay = preload("res://scripts/music_display.gd")
const BANDS := 128
const MIN_HZ := 20.0
const MAX_HZ := 8000.0
static var _chords: Dictionary = {}


static func _index_chords() -> void:
	for root in 12:
		for quality: String in INTERVALS:
			var mask := 0
			for interval: int in INTERVALS[quality]:
				mask |= 1 << ((root + interval) % 12)
			# A second interpretation (e.g. C6 / Am7) makes the set ambiguous.
			_chords[mask] = "" if _chords.has(mask) else MusicDisplay.SHARP_NAMES[root] + quality


static func chord(lane: Dictionary) -> String:
	var mask := 0
	for voice: Dictionary in lane.get("notes", []):
		if voice.get("stable", false): mask |= 1 << (int(voice.midi) % 12)
	if mask == 0 or (mask & (mask - 1)) == 0: return ""
	if _chords.is_empty(): _index_chords()
	return _chords.get(mask, "")


static func spectrum(lane: Dictionary) -> PackedFloat32Array:
	var bands := PackedFloat32Array()
	bands.resize(BANDS)
	var voiced := false
	for voice: Dictionary in lane.get("notes", []):
		if not voice.get("stable", false): continue
		voiced = true
		add_peak(bands, voice.get("frequency", 0.0), voice.get("level_db", -120.0))
	if not voiced and lane.get("pitch_stable", false):
		add_peak(bands, lane.get("frequency", 0.0), lane.get("rms_db", -120.0))
	return bands


static func band_center(hz: float) -> float:
	return log(hz / MIN_HZ) * BANDS / log(MAX_HZ / MIN_HZ) - 0.5


static func display_level(db: float) -> float:
	return clampf(1.0 + db / 72.0, 0.0, 1.0)


static func add_peak(bands: PackedFloat32Array, hz: float, db: float) -> void:
	if hz < MIN_HZ or hz > MAX_HZ or db <= -72.0: return
	var center := band_center(hz)
	var level := display_level(db)
	for i in range(maxi(0, roundi(center) - 2), mini(BANDS, roundi(center) + 3)):
		var distance := (i - center) / 2.5
		bands[i] = maxf(bands[i], level * (1.0 - distance * distance))
