class_name GuitarAudioVolume
extends RefCounted
## Track faders store linear gain relative to the authored mix.
const PEAK_CEILING := 0.841395141645195 # -1.5 dBFS, the backing bus ceiling.
const PCM16_SCALE := 32768.0
const PCM16_ENCODE_SCALE := 32767.0
const UNITY_POSITION := 75.0
const BOOST_GAIN := 1.9952623149688795 # +6 dB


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
	# Old low-level stems could have saved boosts above the new +6 dB range.
	var peak := prepared_peak(track)
	return 0.0 if peak == 0.0 else maxf(BOOST_GAIN, maximum_gain(peak))


static func clamp_gain(track: Dictionary, gain: float) -> float:
	if not is_finite(gain) or gain <= 0.0: return 0.0
	# Until PCM arrives we cannot infer a ceiling for a saved legacy gain.
	return gain if prepared_peak(track) < 0 else minf(gain, max_gain(track))


static func default_backing_gain(track: Dictionary) -> float:
	return 0.0 if prepared_peak(track) == 0.0 else 1.0


## Quadratic taper below unity, then equal dB per unit of travel above it.
static func gain_for_fader(position: float, ceiling := BOOST_GAIN) -> float:
	if not is_finite(position) or position <= 0.0 or ceiling <= 0.0: return 0.0
	if position <= UNITY_POSITION: return (position / UNITY_POSITION) ** 2
	return pow(ceiling, inverse_lerp(UNITY_POSITION, 100.0, minf(position, 100.0)))


static func fader_for_gain(gain: float, ceiling := BOOST_GAIN) -> float:
	if not is_finite(gain) or gain <= 0.0 or ceiling <= 0.0: return 0.0
	if gain <= 1.0: return sqrt(gain) * UNITY_POSITION
	return lerpf(UNITY_POSITION, 100.0, minf(log(gain) / log(ceiling), 1.0))
