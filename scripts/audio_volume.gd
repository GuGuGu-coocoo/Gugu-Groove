class_name GuitarAudioVolume
extends RefCounted
## Faders share a software peak ceiling; device/system volume is unchanged.
const PEAK_CEILING := 0.841395141645195 # -1.5 dBFS, the backing bus ceiling.
const PCM16_SCALE := 32768.0
const PCM16_ENCODE_SCALE := 32767.0
const DEFAULT_BACKING_PERCENT := 50.0


static func pcm16_peak(data: PackedByteArray) -> float:
	# For short menu/click samples only. Long stems use preparation metadata.
	var peak := 0
	for offset in range(0, data.size() - 1, 2):
		peak = maxi(peak, absi(data.decode_s16(offset)))
	return peak / PCM16_SCALE


static func maximum_gain(peak: float) -> float:
	if not is_finite(peak) or peak < 0: return 1.0
	if peak < 0.5 / PCM16_SCALE: return 0.0
	return PEAK_CEILING / peak


static func cue_gain(level: float, reference_gain: float, peak: float) -> float:
	if not is_finite(level) or not is_finite(reference_gain): return 0.0
	level = clampf(level, 0.0, 1.0)
	var midpoint := maxf(0.0, reference_gain) * 0.5
	if level <= 0.5: return level * maxf(0.0, reference_gain)
	return lerpf(midpoint, maximum_gain(peak), (level - 0.5) * 2.0)


static func prepared_peak(track: Dictionary) -> float:
	# -1 means not prepared yet. A measured zero means irrecoverable silence.
	if track.has("pcm_peak"):
		var pcm := float(track["pcm_peak"])
		return pcm if is_finite(pcm) and pcm >= 0 else -1.0
	if not track.has("peak"): return -1.0
	var peak := float(track["peak"])
	if not is_finite(peak) or peak < 0: return -1.0
	if peak < 0.5 / PCM16_ENCODE_SCALE: return 0.0
	# backing_render.c writes lrintf(value * 32767). Round the bound upward,
	# allowing one PCM quantum, instead of rescanning minutes of PCM in GDScript.
	return minf(1.0, ceilf(peak * PCM16_ENCODE_SCALE + 0.5) / PCM16_SCALE)


static func max_gain(track: Dictionary) -> float:
	var peak := prepared_peak(track)
	if peak < 0: return 1.0
	if peak == 0: return 0.0
	# Keep the original prepared mix at gain 1, including its limiter headroom.
	return maxf(1.0, maximum_gain(peak))


static func clamp_gain(track: Dictionary, gain: float) -> float:
	return clampf(gain, 0.0, max_gain(track)) if is_finite(gain) else 0.0


static func percent_for_gain(track: Dictionary, gain: float) -> float:
	var maximum := max_gain(track)
	return clamp_gain(track, gain) / maximum * 100.0 if maximum > 0 else 0.0


static func gain_for_percent(track: Dictionary, percent: float) -> float:
	return clampf(percent, 0.0, 100.0) * 0.01 * max_gain(track) if is_finite(percent) else 0.0


static func default_backing_gain(track: Dictionary) -> float:
	return gain_for_percent(track, DEFAULT_BACKING_PERCENT)
