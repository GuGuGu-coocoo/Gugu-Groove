extends RefCounted
## Device-local UTC edit times since the last cross-device sync. No filesystem
## timestamps, other device settings, song scan or Git access during gameplay.

const SECTION := "preference_edits_ms"
const PATH_SECTIONS := [
	"song_practice_bpm", "song_wait_mode", "score_reading", "song_mixer_links", "score_editor_tracks",
]

const FIELDS := {
	"interface": [
		"language", "style", "background_video", "font_family", "text_scale", "window_mode",
		"notation_mode", "notation_order", "score_scroll_mode", "judgment_style",
		"notation_width_tab", "notation_height_tab", "notation_width_staff", "notation_height_staff",
		"notation_width_both", "notation_height_both",
		"accept_song_notation", "hide_staff_string_colors", "show_fretboard", "show_spectrum",
		"show_input_name", "spectrum_style", "spectrum_position", "spectrum_opacity", "spectrum_height", "note_system", "accidentals",
		"onboarding_seen", "onboarding_profile_skipped", "audio_lab_tab", "settings_section",
	],
	"audio": [
		"guitar_monitor", "guitar_monitor_volume", "backing_volume", "master_volume",
		"menu_cue_volume", "metronome_volume", "backing_loudness_enabled", "metronome_enabled",
		"metronome_numerator", "metronome_denominator", "metronome_preview_bpm",
		"metronome_accents", "metronome_subdivision",
	],
	"audio_lab": ["stage", "chord", "effects"],
	"gameplay": ["timing_tolerance_percent", "open_string_pages"],
	"player": ["active_id"],
	"score_editor": ["notation", "zoom", "audition_rate", "audition_metronome", "proof_locale"],
}

var _previous := {}


static func portable(section: String, key: String) -> bool:
	if key in FIELDS.get(section, []): return true
	if section == "interface":
		return key.begins_with("style_") or key.begins_with("playback_") or key.begins_with("staff_colors_")
	if section.begins_with("ui_colors_"): return key in ["ink", "accent", "panel"]
	if section == "library_view" and key == "root": return true
	if section == "score_reading" and key == "calibration": return true
	if section == "scale_key": key = key.get_slice(":", 1)
	if section in PATH_SECTIONS or section in ["scale_key", "song_mix", "song_practice_track", "library_view"]:
		return key.length() == 64 and key.is_valid_hex_number()
	return false


# Match the granularity of merge decisions, including individual mixer controls.
static func levels(section: String, key: String) -> int:
	if section == "song_mix": return 2
	if section == "score_reading" or (section == "gameplay" and key == "open_string_pages"): return 1
	if section == "interface" and key.begins_with("staff_colors_"): return 1
	return 0


static func values(config: ConfigFile) -> Dictionary:
	var result := {}
	for section in config.get_sections():
		var entries := {}
		for key in config.get_section_keys(section):
			if portable(section, key): entries[key] = config.get_value(section, key)
		if not entries.is_empty(): result[section] = entries
	return result


func loaded(config: ConfigFile) -> void:
	_previous = values(config).duplicate(true)


func save(config: ConfigFile, path: String) -> Error:
	var current := values(config)
	if current == _previous: return config.save(path)
	var now := int(Time.get_unix_time_from_system() * 1000.0)
	var sections := _previous.duplicate()
	sections.merge(current)
	var original_times := {}
	for section: String in sections:
		var before: Dictionary = _previous.get(section, {})
		var after: Dictionary = current.get(section, {})
		if before == after: continue
		var previous_times: Variant = config.get_value(SECTION, section) if config.has_section_key(SECTION, section) else null
		original_times[section] = previous_times
		var times: Dictionary = previous_times.duplicate(true) if previous_times is Dictionary else {}
		var keys := before.duplicate()
		keys.merge(after)
		for key: String in keys:
			var old: Variant = before.get(key)
			var value: Variant = after.get(key)
			if same(old, value): continue
			times[key] = _changed(old, value, times.get(key), levels(section, key), now)
		config.set_value(SECTION, section, times)
	var status := config.save(path)
	if status == OK:
		for section: String in original_times:
			if current.has(section): _previous[section] = current[section].duplicate(true)
			else: _previous.erase(section)
	else:
		for section: String in original_times:
			config.set_value(SECTION, section, original_times[section])
	return status


static func same(a: Variant, b: Variant) -> bool:
	return typeof(a) == typeof(b) and a == b


static func _changed(old: Variant, value: Variant, times: Variant, depth: int, now: int) -> Variant:
	if depth == 0: return now
	var previous: Dictionary = old if old is Dictionary else {}
	var current: Dictionary = value if value is Dictionary else {}
	var stamps: Dictionary = times if times is Dictionary else {}
	var keys := previous.duplicate()
	keys.merge(current)
	for key: String in keys:
		if not same(previous.get(key), current.get(key)):
			stamps[key] = _changed(previous.get(key), current.get(key), stamps.get(key), depth - 1, now)
	return stamps
