extends Control
## Chromatic A440 display; the green tolerance is a UI rule, not an accuracy claim.
const Locale = preload("res://scripts/ui_locale.gd")
const MusicDisplay = preload("res://scripts/music_display.gd")
const IN_TUNE_CENTS := 3.0
const EXIT_TUNE_CENTS := 5.0
const STALE_USEC := 250000
const TAIL_ABOVE_FLOOR_DB := 2.0
const TAIL_DROP_DB := 36.0
const TAIL_RELEASE_USEC := 150000
const NOTE_CONFIRM_USEC := 60000
const MEDIAN_USEC := 120000
const READING_SECONDS := 0.10
const BLUE := Color("9bc3e9")
const GREEN := Color("83cfb1")
const AMBER := Color("d9b581")
const INK := Color("dedfdc")
const MUTED := Color("a9aeb5")

var clock_usec: Callable = Time.get_ticks_usec
var music_display := MusicDisplay.new()
var display_midi := -1
var display_cents := 0.0
var display_frequency := 0.0
var needle_cents := 0.0
var status_key := "等待拨弦"
var _last_packet_usec := -1
var _last_input_usec := -1
var _last_tuning_host := -INF
var _candidate_midi := -1
var _candidate_since := -1
var _samples: Array[Dictionary] = []
var _target_cents := 0.0
var _confirmed_level_db := -120.0
var _tail_below_since := 0
var _default_note_font := SystemFont.new()
var _note_font: Font = _default_note_font
var _segment_styles: Dictionary = {}


func _init() -> void:
	custom_minimum_size = Vector2(500, 460)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	_default_note_font.font_names = PackedStringArray(["Avenir Next", "Helvetica Neue", "Arial"])
	_default_note_font.font_weight = 600


func set_ui_font(font: Font) -> void:
	_note_font = font if font != null else _default_note_font
	queue_redraw()


func reset() -> void:
	display_midi = -1
	display_cents = 0.0
	display_frequency = 0.0
	needle_cents = 0.0
	status_key = "等待拨弦"
	_last_packet_usec = -1
	_last_input_usec = -1
	_last_tuning_host = -INF
	_candidate_midi = -1
	_candidate_since = -1
	_samples.clear()
	_target_cents = 0.0
	_confirmed_level_db = -120.0
	_tail_below_since = 0
	queue_redraw()


func handle_pitch(lane: int, event: Dictionary) -> void:
	if lane != 0: return
	var now := int(clock_usec.call())
	_expire(now)
	var gate: Dictionary = event.get("noise_gate", {})
	var received := mini(now, int(event.get("received_usec", now)))
	if received < _last_input_usec or now - received >= STALE_USEC: return
	if bool(gate.get("calibrating", false)):
		reset()
		return
	# A high string can decay below the shared gate while still audible.
	# Retain a confirmed note only while the measured level still contains
	# acoustic tail energy; silence clears immediately. The gate is not
	# bypassed for pitch analysis or game input.
	if not bool(gate.get("gate_open", false)):
		if _hold_tail(event, gate, received):
			return
		reset()
		return
	# Prefer the independent steady estimate. Invalid steady data must never
	# fall back to a fast attack/harmonic result. Legacy packets are filtered too.
	var reading: Dictionary = event.get("tuning", event)
	var stable := bool(reading.get("stable", reading.get("pitch_stable", false)))
	if not stable:
		if not event.has("tuning"):
			# Legacy packets have no independent steady field; retain their
			# existing short-gap behavior until the normal stale expiry.
			return
		if _hold_tail(event, gate, received):
			return
		reset()
		return
	var midi := int(reading.get("midi", -1))
	var cents := float(reading.get("cents", 0))
	if midi < 0 or midi > 127 or not is_finite(cents): return
	if event.has("tuning"):
		var host := float(reading.get("sample_host_seconds", -INF))
		if not is_finite(host) or host <= _last_tuning_host: return
		_last_tuning_host = host
	var interrupted := _last_input_usec >= 0 and received - _last_input_usec >= STALE_USEC
	_last_input_usec = received
	_confirmed_level_db = float(event.get("rms_db", _confirmed_level_db))
	_tail_below_since = 0
	if midi != _candidate_midi or interrupted:
		_candidate_midi = midi
		_candidate_since = received
		_samples.clear()
	_samples.append({"usec": received, "cents": cents})
	while not _samples.is_empty() and received - int(_samples[0]["usec"]) > MEDIAN_USEC:
		_samples.pop_front()
	# A short wrong-octave burst cannot replace the established note.
	if midi != display_midi and (received - _candidate_since < NOTE_CONFIRM_USEC or _samples.size() < 3): return
	var values: Array[float] = []
	for sample in _samples: values.append(float(sample["cents"]))
	values.sort()
	# The center of a sorted array is an integer index.
	@warning_ignore("integer_division")
	var middle := values.size() / 2
	_target_cents = values[middle] if values.size() % 2 else (values[middle - 1] + values[middle]) / 2.0
	if midi != display_midi:
		display_midi = midi
		display_cents = _target_cents
		status_key = "等待拨弦"
		_update_reading()
	_last_packet_usec = received
	queue_redraw()


func _hold_tail(event: Dictionary, gate: Dictionary, received: int) -> bool:
	if display_midi < 0 or not event.has("tuning"): return false
	if _tail_is_sounding(event, gate):
		_tail_below_since = 0
		_last_packet_usec = received
		return true
	if _tail_below_since == 0: _tail_below_since = received
	if received - _tail_below_since < TAIL_RELEASE_USEC:
		_last_packet_usec = received
		return true
	return false


func _tail_is_sounding(event: Dictionary, gate: Dictionary) -> bool:
	var level := float(event.get("rms_db", -120))
	var noise_floor := float(gate.get("noise_floor_db", -80))
	if not is_finite(level): return false
	if not is_finite(noise_floor): noise_floor = -80
	var threshold := maxf(noise_floor + TAIL_ABOVE_FLOOR_DB, _confirmed_level_db - TAIL_DROP_DB)
	return level > threshold


func _update_reading() -> void:
	# One value owns the needle, Hz, cents and direction; no state-change snap.
	needle_cents = display_cents
	display_frequency = 440.0 * pow(2.0, (display_midi - 69 + display_cents / 100.0) / 12.0)
	if status_key == "音准正确" and absf(display_cents) <= EXIT_TUNE_CENTS: return
	status_key = "音准正确" if absf(display_cents) <= IN_TUNE_CENTS else ("偏低" if display_cents < 0 else "偏高")


func _expire(now: int) -> bool:
	var latest := _last_packet_usec if _last_packet_usec >= 0 else _last_input_usec
	if latest >= 0 and now - latest >= STALE_USEC:
		reset()
		return true
	return false


func _process(delta: float) -> void:
	if _expire(int(clock_usec.call())) or display_midi < 0: return
	var previous := display_cents
	display_cents = lerpf(display_cents, _target_cents, 1.0 - exp(-maxf(0, delta) / READING_SECONDS))
	_update_reading()
	if absf(previous - display_cents) > 0.0001: queue_redraw()


func _notification(what: int) -> void:
	if what in [NOTIFICATION_TRANSLATION_CHANGED, NOTIFICATION_THEME_CHANGED]: queue_redraw()


func _status_color() -> Color:
	match status_key:
		"音准正确": return GREEN
		"偏低": return BLUE
		"偏高": return AMBER
	return MUTED


func _center_text(text: String, y: float, font_size: int, color: Color) -> void:
	var font := get_theme_default_font()
	var width := font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size).x
	draw_string(font, Vector2((size.x - width) / 2, y), text, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size, color)


func _segment_style(key: String, color: Color) -> StyleBoxFlat:
	if not _segment_styles.has(key):
		var style := StyleBoxFlat.new()
		style.bg_color = color
		style.set_corner_radius_all(4)
		_segment_styles[key] = style
	return _segment_styles[key]


func _draw() -> void:
	var top := maxf(24, (size.y - 440) / 2)
	var center_x := size.x / 2
	if display_midi < 0:
		_center_text("—", top + 140, 128, MUTED)
	else:
		var note := music_display.pitch(display_midi, false)
		# Octaves use the whole-number MIDI group, not a fractional octave.
		@warning_ignore("integer_division")
		var octave := str(display_midi / 12 - 1)
		var note_width := _note_font.get_string_size(note, HORIZONTAL_ALIGNMENT_LEFT, -1, 144).x
		var octave_width := _note_font.get_string_size(octave, HORIZONTAL_ALIGNMENT_LEFT, -1, 56).x
		var note_left := center_x - (note_width + octave_width + 8) / 2
		draw_string(_note_font, Vector2(note_left, top + 140), note, HORIZONTAL_ALIGNMENT_LEFT, -1, 144, INK)
		draw_string(_note_font, Vector2(note_left + note_width + 8, top + 140), octave, HORIZONTAL_ALIGNMENT_LEFT, -1, 56, MUTED)
	_center_text(tr(status_key), top + 202, 34, _status_color())
	if display_midi >= 0:
		_center_text(Locale.message("%.2f Hz · %+.1f 音分", [display_frequency, display_cents]), top + 240, 20, MUTED)

	var width := minf(900, size.x * 0.72)
	var left := center_x - width / 2
	var meter_y := top + 306
	var gap := 6.0
	var segment_width := (width - gap * 20) / 21
	var current := 10 if status_key == "音准正确" else clampi(roundi((needle_cents + 50) / 5), 0, 20)
	for index in range(21):
		var height := 36.0 if index == 10 else 26.0
		var color := Color("35414d")
		var key := "idle"
		if index == 10:
			color = Color("43645b")
			key = "center"
		if display_midi >= 0 and index == current:
			color = _status_color()
			key = status_key
		draw_style_box(_segment_style(key, color), Rect2(left + index * (segment_width + gap), meter_y - height / 2, segment_width, height))
	if display_midi >= 0:
		var needle_x := center_x + clampf(needle_cents, -50, 50) / 50 * (width / 2 - segment_width / 2)
		var color := _status_color()
		draw_line(Vector2(needle_x, meter_y - 34), Vector2(needle_x, meter_y + 24), color, 2, true)
		draw_colored_polygon(PackedVector2Array([Vector2(needle_x - 7, meter_y - 44), Vector2(needle_x + 7, meter_y - 44), Vector2(needle_x, meter_y - 34)]), color)
	var font := get_theme_default_font()
	for cents in [-50, -25, 0, 25, 50]:
		var caption := "%+d" % cents if cents != 0 else "0"
		var text_width := font.get_string_size(caption, HORIZONTAL_ALIGNMENT_LEFT, -1, 16).x
		var x := center_x + float(cents) / 50 * (width / 2 - segment_width / 2)
		draw_string(font, Vector2(x - text_width / 2, meter_y + 55), caption, HORIZONTAL_ALIGNMENT_LEFT, -1, 16, GREEN if cents == 0 else MUTED)
	draw_string(font, Vector2(left, meter_y - 53), tr("偏低"), HORIZONTAL_ALIGNMENT_LEFT, -1, 18, MUTED)
	var sharp := tr("偏高")
	var sharp_width := font.get_string_size(sharp, HORIZONTAL_ALIGNMENT_LEFT, -1, 18).x
	draw_string(font, Vector2(left + width - sharp_width, meter_y - 53), sharp, HORIZONTAL_ALIGNMENT_LEFT, -1, 18, MUTED)
	_center_text(Locale.message("tuner.reference_pitch", {"pitch": music_display.pitch(69)}), top + 410, 18, MUTED)
