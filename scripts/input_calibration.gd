extends ConfigFile
## One latency offset for each requested capture configuration. Calibration
## measures the raw input clock. Only gameplay consumes the stored offset.

const MAX_OFFSET_MS := 500.0


static func profile_key(uid: String, channel: int, rate: int, buffer: int, window: int) -> String:
	return JSON.stringify([uid, channel, rate, buffer, window]).sha256_text()


func saved(key: String) -> Dictionary:
	if key.is_empty() or not has_section(key): return {}
	var value: Variant = get_value(key, "offset_ms", null)
	if not (value is float or value is int) or not is_finite(float(value)): return {}
	if absf(float(value)) > MAX_OFFSET_MS: return {}
	return {"offset_ms": float(value)}


func set_measured(key: String, summary: Dictionary) -> bool:
	var offset := float(summary["mapped_timing_mean_ms"])
	if not is_finite(offset): return false
	set_value(key, "offset_ms", offset)
	set_value(key, "sample_count", int(summary["mapped_count"]))
	return true


func set_manual(key: String, value: float) -> bool:
	var offset := clampf(value, -MAX_OFFSET_MS, MAX_OFFSET_MS)
	if not is_finite(offset): return false
	set_value(key, "offset_ms", offset)
	set_value(key, "sample_count", 0)
	set_value(key, "manual", true)
	return true


func clear_profile(key: String) -> bool:
	if key.is_empty() or not has_section(key): return false
	erase_section(key)
	return true
