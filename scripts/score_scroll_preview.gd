extends TextureRect
## Silent, isolated performance. Only the renderer and display preferences are shared.
const Score = preload("res://scripts/performance_score.gd")
const Midi = preload("res://scripts/midi_chart.gd")
const Messages = preload("res://scripts/ui_messages.gd")
const MusicDisplay = preload("res://scripts/music_display.gd")
const InputVisuals = preload("res://scripts/performance_input.gd")
const Spectrum = preload("res://scripts/performance_input_fallback.gd")

# Offline spectra of the menu plucks. Never start playback or open an input for the demo.
const PLUCKS := preload("res://assets/audio/menu_strings/preview_spectrum.tres")
const BPM := 96.0
const BEATS := 16.0
const GRADES := ["PERFECT", "GOOD", "PERFECT", "GOOD", "EARLY", "LATE", "MISS"]
const FRAME_SECONDS := 1.0 / 30.0
# Sixteenth offset, string index, and fret. Two bars of sixteenths
# between quarter-note bars make the change in spacing easy to follow.
const NOTES := [
	[0, 4, 3], [4, 3, 2], [8, 2, 0], [12, 1, 1],
	[16, 4, 0], [17, 4, 2], [18, 4, 3], [19, 3, 0],
	[20, 3, 2], [21, 3, 3], [22, 2, 0], [23, 2, 2],
	[24, 2, 4], [25, 1, 0], [26, 1, 1], [27, 1, 3],
	[28, 0, 0], [29, 0, 2], [30, 0, 3], [31, 0, 5],
	[32, 0, 3], [33, 0, 2], [34, 0, 0], [35, 1, 3],
	[36, 1, 1], [37, 1, 0], [38, 2, 4], [39, 2, 2],
	[40, 2, 0], [41, 3, 3], [42, 3, 2], [43, 3, 0],
	[44, 4, 3], [45, 4, 2], [46, 4, 0], [47, 5, 3],
	[48, 3, 2], [52, 3, 0], [56, 4, 3], [60, 4, 0],
]

@onready var highway: Control = $Canvas/Highway
@onready var _timeline: GuitarFeelLab = $Timeline
@onready var _canvas: SubViewport = $Canvas
@onready var _input: InputVisuals = $Canvas/Input

var _backdrop: TextureRect
var _scroll: ScrollContainer
var _now_usec := 0
var _elapsed := 0.0
var _next := 0
var _score := 0.0
var _combo := 0
var _rng := RandomNumberGenerator.new()
var _notes: Array[Dictionary] = []
var _bands := PackedFloat32Array()
var _last_midi := -1
var _last_hit := 0


func _enter_tree() -> void:
	var timeline: GuitarFeelLab = $Timeline
	timeline.clock_usec = func() -> int: return _now_usec
	$Canvas/Highway.controller = timeline
	$Canvas/Highway.progress_anchor = $Canvas/Progress


func _ready() -> void:
	texture = _canvas.get_texture()
	var ancestor := get_parent_control()
	while ancestor and not ancestor is ScrollContainer:
		ancestor = ancestor.get_parent_control()
	_scroll = ancestor
	if _scroll != null:
		# ScrollContainer moves an ancestor after the scrollbar signal fires.
		# Compare the final rectangles once that transform reaches this preview.
		set_notify_transform(true)
		_scroll.resized.connect(_sync_visibility)
		resized.connect(_sync_visibility)
	$Canvas/Transport/Previous.hide()
	$Canvas/Transport/Skip.hide()
	$Canvas/Transport/Pause.focus_mode = Control.FOCUS_NONE
	_timeline.set_capture(true)
	_bands.resize(InputVisuals.BANDS)
	visibility_changed.connect(_sync_visibility)
	_sync_visibility()


func configure(backdrop: TextureRect, ui_theme: Theme, names: MusicDisplay, accent: Color, opacity: int, show_name: bool, height_percent: int, style := InputVisuals.DEFAULT_STYLE, placement := "bottom") -> void:
	_backdrop = backdrop
	_input.configure(highway, names, accent, opacity, show_name, height_percent, style, placement)
	if $Canvas/Hud.theme != ui_theme:
		for item in [$Canvas/Footer, $Canvas/Hud, $Canvas/Progress, $Canvas/Transport, highway, _input]:
			item.theme = ui_theme
		highway.set_ui_font(ui_theme.default_font)
	for label in [$Canvas/Hud/Score, $Canvas/Hud/Combo]:
		label.add_theme_color_override("font_color", accent)


func set_footer(recording: bool, monitoring: bool) -> void:
	$Canvas/Footer/Record.set_pressed_no_signal(recording)
	$Canvas/Footer/Monitor.set_pressed_no_signal(monitoring)


func set_selected_mode(mode: String) -> void:
	highway.set_scroll_mode(mode)


func _notification(what: int) -> void:
	if what == NOTIFICATION_TRANSFORM_CHANGED and is_node_ready() and is_inside_tree():
		_sync_visibility()


func _sync_visibility() -> void:
	var on_screen := _scroll == null or _scroll.size.y == 0 or get_global_rect().intersects(_scroll.get_global_rect())
	var active := is_visible_in_tree() and on_screen
	if active == is_processing() and active == (_canvas.process_mode == Node.PROCESS_MODE_INHERIT): return
	set_process(active)
	_canvas.process_mode = Node.PROCESS_MODE_INHERIT if active else Node.PROCESS_MODE_DISABLED
	if not active:
		_canvas.render_target_update_mode = SubViewport.UPDATE_DISABLED
		_input.clear()


func _prepare_chart() -> void:
	# A second copy keeps the same density ahead of the cursor across the loop.
	for cycle in 2:
		for item in NOTES:
			var string_index := 5 - int(item[1])
			var fret := int(item[2])
			_notes.append({"beat": cycle * BEATS + item[0] / 4.0,
				"duration_beats": 0.25 if item[0] >= 16 and item[0] < 48 else 1.0,
				"string": string_index, "fret": fret, "midi": GuitarFeelLab.OPEN_STRINGS[string_index] + fret})
	var track := {"id": "display_preview", "beats_per_bar": 4, "length_beats": 2 * BEATS, "bpm": BPM,
		"tuning": GuitarFeelLab.OPEN_STRINGS, "string_count": 6, "notes": _notes}
	track["score_bars"] = Midi.score_bars(track)
	highway.set_score_track(track)


func _restart() -> void:
	# Start with an immediate example. On repeat, demonstrate the moving
	# opening signature when the board would otherwise hide it.
	var show_opening: bool = not _notes.is_empty() and highway.show_fretboard and highway.notation_mode != "tab"
	if _notes.is_empty(): _prepare_chart()
	_next = 0
	_score = 0
	_combo = 0
	_now_usec = 0
	_timeline.start_chart(_notes, BPM, 2 * BEATS, false, false, [], 4, 0.0, {}, Callable(),
		{"fast_routes": false, "score_points": false, "public_onset_single": false, "public_onset_dyads": false})
	if show_opening:
		_last_midi = -1
		_input.clear()
		Messages.apply($Canvas/Hud/Score, "%d 分", 0)
		Messages.apply($Canvas/Hud/Combo, "%d 连击", 0)
	else:
		_now_usec = _timeline.chart_start_usec
	_timeline._schedule(_timeline.time_at_beat(2 * BEATS))


func _play_note(note: Dictionary) -> void:
	var grade: String = "PERFECT" if _next == 0 else GRADES[_rng.randi_range(0, GRADES.size() - 1)]
	note.status = "miss" if grade == "MISS" else "hit"
	note.judgment = grade
	_timeline.judged.emit({"grade": grade, "id": note.id, "string": note.string,
		"due_usec": note.due_usec, "fret": note.fret})
	_combo = 0 if grade == "MISS" else _combo + 1
	_score += Score.onset_points(grade, note.score_weight)
	Messages.apply($Canvas/Hud/Score, "%d 分", roundi(_score))
	Messages.apply($Canvas/Hud/Combo, "%d 连击", _combo)
	_last_midi = note.midi if grade != "MISS" else -1
	_last_hit = _now_usec


func _show_pluck() -> void:
	if _last_midi < 0 or _input.music == null: return
	var age := (_now_usec - _last_hit) * 0.000001
	# Alternate chords and individual notes in the silent settings demo only.
	var chord := ""
	var pitches := [_last_midi]
	if _next == 1:
		chord = "Cmaj7"
		pitches = [48, 52, 55, 59]
	elif _next == NOTES.size() - 2:
		chord = "F#m7"
		pitches = [42, 49, 52, 57]
	var caption := _input.music.pitch(_last_midi) if chord.is_empty() else ""
	var harmony := _input.music.spelling(chord)
	if _input.wants_bins():
		var step: float = PLUCKS.get_meta("bin_hz")
		_input.present(_bands, caption, harmony, _pluck_spectrum(pitches, age, step), step)
		return
	_bands.fill(0.0)
	for midi: int in pitches:
		_add_partials(440.0 * pow(2.0, (midi - 69) / 12.0), age)
	_input.present(_bands, caption, harmony)


static func _pluck_spectrum(pitches: Array, age: float, step: float) -> PackedFloat32Array:
	var bins := PackedFloat32Array()
	bins.resize(ceili(Spectrum.MAX_HZ / step) + 1)
	var frame := floori(age * float(PLUCKS.get_meta("fps")))
	for midi: int in pitches:
		for root: int in [64, 59, 55, 50, 45, 40]:
			if root > midi: continue
			var data: PackedByteArray = PLUCKS.get_meta("m%d" % root)
			var offset := mini(frame * bins.size(), data.size() - bins.size())
			# Shift the nearest lower string's spectrum up to this fret.
			var ratio := pow(2.0, (root - midi) / 12.0)
			for i in bins.size():
				var level := data[offset + roundi(i * ratio)] * (1000.0 / 255.0)
				bins[i] = maxf(bins[i], level)
			break
	return bins


func _add_partials(fundamental: float, age: float) -> void:
	for partial in range(1, floori(Spectrum.MAX_HZ / fundamental) + 1):
		var peak_db := -10.0 - 10.0 * log(partial) - age * (18.0 + 4.0 * partial)
		if peak_db <= -72.0: break
		Spectrum.add_peak(_bands, fundamental * partial, peak_db)


func _process(delta: float) -> void:
	_elapsed += delta
	if _elapsed < FRAME_SECONDS: return
	_now_usec += roundi(_elapsed * 1000000)
	_elapsed = 0.0
	if _notes.is_empty() or _now_usec >= _timeline.time_at_beat(BEATS): _restart()
	if is_instance_valid(_backdrop):
		$Canvas/Backdrop.texture = _backdrop.texture
		$Canvas/Backdrop.material = _backdrop.material
	while _next < _timeline.target_notes.size() and _timeline.target_notes[_next].due_usec <= _now_usec:
		_play_note(_timeline.target_notes[_next])
		_next += 1
	var beat := (_now_usec - _timeline.chart_start_usec) * BPM / 60000000.0
	$Canvas/Hud/Lamps.set_beat(posmod(floori(beat), 4), 1.0)
	$Canvas/Progress.value = beat / BEATS
	_show_pluck()
	_canvas.render_target_update_mode = SubViewport.UPDATE_ONCE
