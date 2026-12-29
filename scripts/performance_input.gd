extends Control
## Read-only visuals. A chart target is never evidence of a played pitch.
const MusicDisplay = preload("res://scripts/music_display.gd")
const Reading = preload("res://scripts/lab_input_reading.gd").Reading
const Fallback = preload("res://scripts/performance_input_fallback.gd")
const BANDS := Fallback.BANDS
# Keep the saved "waveform" ID for the spectrum line. All styles share a log frequency axis.
const STYLES := ["bars", "waveform", "analyzer"]
const POSITIONS := ["bottom", "center", "top"]
const CHORD_FONT_PATH := "res://assets/notation/MuseJazzText.otf"
const DEFAULT_OPACITY := 24
const DEFAULT_HEIGHT := 18
const MIN_HEIGHT := 5
const MAX_HEIGHT := 50

@onready var _strip: ColorRect = $Spectrum
var highway: Control
var music: MusicDisplay
var _show_name := true
var _accent: Color
var _single := Reading.new()
var _harmony := Reading.new()
var _caption := ""
var _is_chord := false
var spectrum_style := "bars"
# Local Y at zero amplitude, shared by the two shader styles and the FFT line.
var _baseline := 1.0
var _peaks := PackedFloat32Array()
var _hold := PackedFloat32Array()
var _target := PackedFloat32Array()
var _levels := PackedFloat32Array()
var _line := PackedFloat32Array()
var _bin_hz := 0.0
var _age := 0.0
var _elapsed := 0.0
var _fresh := false
static var _chord_font: Font


static func _load_chord_font(path: String) -> Font:
	# A pull while the editor is open can leave the .import sidecar ahead
	# of the local font cache. A missing optional face must not stop Main.
	if FileAccess.file_exists(path):
		var face := FontFile.new()
		if face.load_dynamic_font(path) == OK: return face
	elif ResourceLoader.exists(path, "Font"):
		return ResourceLoader.load(path, "Font") as Font
	return null


func _ready() -> void:
	if _chord_font == null: _chord_font = _load_chord_font(CHORD_FONT_PATH)
	_levels.resize(BANDS)
	_target.resize(BANDS)
	_peaks.resize(BANDS)
	_hold.resize(BANDS)
	_strip.resized.connect(_resize_strip)
	resized.connect(queue_redraw)
	_resize_strip()
	clear()


func _resize_strip() -> void:
	_strip.material.set_shader_parameter("extent", _strip.size)


func configure(board: Control, names: MusicDisplay, accent: Color, opacity: int, show_name: bool,
		height_percent: int, style := "bars", placement := "bottom") -> void:
	if style != spectrum_style or opacity == 0:
		_reset_spectrum()
		spectrum_style = style
		_strip.material.set_shader_parameter("style", STYLES.find(style))
	_show_name = show_name
	highway = board
	music = names
	_accent = accent
	_strip.color = Color(accent, opacity / 100.0)
	_baseline = 0.5 if placement == "center" else (0.0 if placement == "top" else 1.0)
	var fraction := height_percent / 100.0
	var top := _baseline * (1.0 - fraction)
	_strip.set_anchor(SIDE_TOP, top, true)
	_strip.set_anchor(SIDE_BOTTOM, top + fraction, true)
	_strip.material.set_shader_parameter("baseline", _baseline)
	queue_redraw()


func _reset_spectrum() -> void:
	_levels.fill(0.0)
	_target.fill(0.0)
	_peaks.fill(0.0)
	_hold.fill(0.0)
	_line = PackedFloat32Array()
	_strip.hide()


func clear() -> void:
	_reset_spectrum()
	_single = Reading.new()
	_harmony = Reading.new()
	_caption = ""
	_is_chord = false
	_elapsed = 0.0
	_fresh = false
	set_process(false)
	queue_redraw()


func _single_name(lane: Dictionary) -> String:
	var midi := -1
	for note: Dictionary in lane.get("notes", []):
		if not note.get("stable", false): continue
		if midi >= 0 and midi != int(note.midi): return ""
		midi = int(note.midi)
	if midi == -1 and lane.get("pitch_stable", false):
		midi = int(lane.get("midi", -1))
	return music.pitch(midi) if midi >= 0 else ""


func wants_bins() -> bool:
	return spectrum_style == "waveform" and _strip.color.a > 0.0


func observe(lane: Dictionary) -> void:
	var gate: Dictionary = lane.get("noise_gate", {})
	if not gate.get("gate_open", false) or gate.get("calibrating", false): return
	var bands := PackedFloat32Array()
	if _strip.color.a > 0.0:
		bands = PackedFloat32Array(lane.get("input_spectrum", []))
		if bands.size() != BANDS: bands = Fallback.spectrum(lane)
	var chord := ""
	if _show_name:
		chord = str(lane.input_chord) if lane.has("input_chord") else Fallback.chord(lane)
	var bins := PackedFloat32Array()
	if wants_bins() and lane.has("input_bins"):
		bins = PackedFloat32Array(lane.input_bins)
	present(bands, _single_name(lane) if _show_name and chord.is_empty() else "",
		music.spelling(chord), bins, float(lane.get("rate", 0)) / maxf(1.0, lane.get("input_fft_size", 4096)))


func present(bands: PackedFloat32Array, caption: String, chord := "",
		bins := PackedFloat32Array(), bin_hz := 0.0) -> void:
	if wants_bins():
		# Helpers before input_bins supply only log bands.
		_bin_hz = bin_hz if bin_hz > 0 and (bins.size() - 1) * bin_hz >= Fallback.MAX_HZ else 0.0
		_line = bins if _bin_hz > 0 else bands
		queue_redraw()
	elif bands.size() == BANDS: _target = bands.duplicate()
	else: _target.fill(0.0)
	_age = 0.0
	_fresh = true
	_update_caption(caption, chord)
	set_process(true)


func _update_caption(single: String, chord: String) -> void:
	# A strum often starts and ends on a single ringing string. A confirmed
	# chord must not compete with that note for the same debounce window.
	var now := Time.get_ticks_msec() * 0.001
	_single.observe(single, {"name": single}, now)
	_harmony.observe(chord, {"name": chord}, now)
	var caption: String = _harmony.value.get("name", _single.value.get("name", ""))
	var is_chord := not _harmony.value.is_empty()
	if caption == _caption and _is_chord == is_chord: return
	_caption = caption
	_is_chord = is_chord
	queue_redraw()


func _process(delta: float) -> void:
	_elapsed += delta
	if _elapsed < 1.0 / 60.0: return
	# AudioProbe runs first. A long preceding frame must not age out the
	# new snapshot before it has ever been drawn.
	if not _fresh: _age += _elapsed
	_fresh = false
	if _age >= 0.15:
		if not _line.is_empty():
			_line = PackedFloat32Array()
			queue_redraw()
		_target.fill(0.0)
		_update_caption("", "")
	var elapsed := _elapsed
	_elapsed = 0.0
	if wants_bins():
		if _line.is_empty() and _caption.is_empty(): set_process(false)
		return
	var active := _strip.color.a > 0.0 and _advance_spectrum(elapsed)
	_strip.visible = active
	if not active and _caption.is_empty(): set_process(false)


func _advance_spectrum(elapsed: float) -> bool:
	var attack := 1.0 - exp(-elapsed / 0.012)
	var release := 1.0 - exp(-elapsed / 0.105)
	var analyzer := spectrum_style == "analyzer"
	var active := false
	for i in BANDS:
		var current := _levels[i]
		var level := _target[i]
		# Lift quiet bands without raising the floor or clipping loud attacks.
		var height := level + 0.28 * level * (1.0 - level)
		var value := lerpf(current, height, attack if height > current else release)
		_levels[i] = value
		if analyzer:
			if value >= _peaks[i]:
				_peaks[i] = value
				_hold[i] = 0.12
			else:
				var decay := maxf(0.0, elapsed - _hold[i])
				_hold[i] = maxf(0.0, _hold[i] - elapsed)
				_peaks[i] = maxf(value, _peaks[i] - decay * 1.25)
			if _peaks[i] > 0.003: active = true
		if value > 0.003: active = true
	if active:
		_strip.material.set_shader_parameter("bands", _levels)
		if analyzer: _strip.material.set_shader_parameter("peaks", _peaks)
	return active


# Use the FFT points directly, without peak spreading, gain lift, attack/release
# or spline interpolation. Only the stroke edges are antialiased.
func _draw_line_spectrum() -> void:
	# Independent segments avoid beveling or clipping acute tips at subpixel spacing.
	var segments := PackedVector2Array()
	var previous := Vector2.ZERO
	var previous_alpha := 0.0
	var colors := PackedColorArray()
	var area := _strip.get_rect()
	var origin := area.position.y + _baseline * area.size.y
	var span := area.size.y * (0.5 if _baseline == 0.5 else 1.0)
	var direction := 1.0 if _baseline == 0.0 else -1.0
	var ink := 1.0 - pow(1.0 - _strip.color.a, 5.0)
	var active := false
	var start := floori(Fallback.MIN_HZ / _bin_hz) if _bin_hz > 0 else 0
	var end := ceili(Fallback.MAX_HZ / _bin_hz) + 1 if _bin_hz > 0 else _line.size()
	for i in range(start, end):
		var x := (i + 0.5) / BANDS
		var level := _line[i]
		if _bin_hz > 0:
			# Thousands of silent treble bins often share the same baseline.
			# Keep both ends of every flat run and every nonzero measurement.
			if level == 0 and i > start + 1 and i < end - 2 and _line[i - 1] == 0 and _line[i + 1] == 0:
				continue
			var hz := i * _bin_hz
			# Interpolate only at the two screen edges, between adjacent FFT bins.
			var edge := clampf(hz, Fallback.MIN_HZ, Fallback.MAX_HZ)
			if hz != edge:
				var neighbor := i + 1 if hz < edge else i - 1
				level = lerpf(level, _line[neighbor], absf(edge - hz) / _bin_hz)
			x = (Fallback.band_center(edge) + 0.5) / BANDS
			level *= 0.001
		if level > 0.0: active = true
		var height := maxf(1.0, level * span)
		var footer := 0.0
		if _baseline == 1.0:
			footer = smoothstep(0.76, 0.83, x) * (1.0 - smoothstep(52.0, 91.0, height))
		var point := Vector2(area.position.x + x * area.size.x, origin + direction * height)
		var alpha := ink * (1.0 - 0.83 * footer)
		if i > start:
			segments.append(previous)
			segments.append(point)
			colors.append(Color(_accent, 0.5 * (previous_alpha + alpha)))
		previous = point
		previous_alpha = alpha
	if active and not segments.is_empty():
		draw_multiline_colors(segments, colors, 1.25, true)
		if _baseline == 0.5:
			draw_set_transform(Vector2(0, 2.0 * origin), 0.0, Vector2(1, -1))
			draw_multiline_colors(segments, colors, 1.25, true)
			draw_set_transform_matrix(Transform2D.IDENTITY)


func _draw() -> void:
	if wants_bins() and not _line.is_empty(): _draw_line_spectrum()
	if not _show_name or _caption.is_empty() or not is_instance_valid(highway): return
	var board: Rect2 = highway.board_rect()
	var center := highway.global_position + Vector2(board.get_center().x, board.position.y) - global_position
	var handwritten := _is_chord and _chord_font != null
	var font: Font = _chord_font if handwritten else get_theme_default_font()
	var height := maxf(0.0, center.y - 34.0)
	if height < 16.0: return
	var font_size := int(minf(height * 0.66, 68.0))
	if handwritten: font_size = roundi(font_size * 1.22)
	var width := font.get_string_size(_caption, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size).x
	if width > board.size.x: font_size = maxi(12, floori(font_size * board.size.x / width))
	var baseline := (height + font.get_ascent(font_size) - font.get_descent(font_size)) * 0.5
	draw_string(font, Vector2(center.x - board.size.x / 2, baseline), _caption,
		HORIZONTAL_ALIGNMENT_CENTER, board.size.x, font_size, _accent)
