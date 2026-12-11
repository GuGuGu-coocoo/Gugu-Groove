extends SubViewportContainer
## Isolated, silent chart animation for the guide. The ordinary NoteHighway
## paints the cues, with an independent clock and no input or score processing.

const BPM := 120.0
const CHART_LENGTH_BEATS := 4.0
const START_SECONDS := 0.90
const REPEAT_DELAY_USEC := 320000
const STRING_INDEX := 5
const TECHNIQUES := ["slide", "hammer_on", "pull_off", "bend", "vibrato", "palm_mute", "harmonic", "dead_note", "let_ring"]

@onready var _timeline: GuitarFeelLab = $Timeline
@onready var _canvas: SubViewport = $Canvas
@onready var _highway: Control = $Canvas/Highway

var _technique := "slide"
var _elapsed := START_SECONDS
var _restart_usec := 0
var _legato_destination: Dictionary = {}


func _enter_tree() -> void:
	# The renderer binds its timeline signals when it becomes ready.
	var timeline: GuitarFeelLab = $Timeline
	timeline.scroll_horizon_s = 2.7
	timeline.clock_usec = func() -> int: return roundi(_elapsed * 1000000.0)
	$Canvas/Highway.controller = timeline
	$Canvas/Highway.single_string = true


func _ready() -> void:
	_timeline.set_capture(true)
	visibility_changed.connect(_sync_visibility)
	_sync_visibility()


func set_technique(technique: String) -> void:
	if _technique == technique or technique not in TECHNIQUES: return
	_technique = technique
	if is_node_ready() and is_visible_in_tree():
		_start_example()


func _sync_visibility() -> void:
	var active := is_visible_in_tree()
	set_process(active)
	_highway.set_process(active)
	_canvas.render_target_update_mode = SubViewport.UPDATE_ALWAYS if active else SubViewport.UPDATE_DISABLED
	if active:
		_start_example()


func _process(delta: float) -> void:
	_elapsed += delta
	var now := int(_timeline.clock_usec.call())
	if now >= _restart_usec:
		_start_example()
	elif not _legato_destination.is_empty() and now >= int(_legato_destination.due_usec):
		# Play the renderer's touch animation on this isolated demonstration.
		_legato_destination.status = "hit"
		_timeline.judged.emit({"grade": "PERFECT", "id": _legato_destination.id, "string": STRING_INDEX,
			"due_usec": _legato_destination.due_usec, "fret": _legato_destination.fret})
		_legato_destination = {}


func _start_example() -> void:
	# An initial view with the full motif on screen teaches the written cue
	# immediately, then time carries it across the normal judgment line.
	_elapsed = 0.0
	var notes := _example(_technique)
	if not _timeline.start_chart(notes, BPM, CHART_LENGTH_BEATS, false, false, [], 4, 0.0, {}, Callable(),
			{"fast_routes": false, "score_points": false, "public_onset_single": false, "public_onset_dyads": false}):
		push_error("Invalid onboarding technique example: " + _technique)
		set_process(false)
		return
	var last_note: Dictionary = _timeline.target_notes.back()
	_restart_usec = int(last_note.due_usec) + int(last_note.duration_usec) + REPEAT_DELAY_USEC
	_legato_destination = last_note if _technique in ["hammer_on", "pull_off"] else {}
	_elapsed = START_SECONDS


func _note(beat: float, duration: float, fret: int, marks: Array = [], properties: Dictionary = {}) -> Dictionary:
	var note := {"beat": beat, "duration_beats": duration, "fret": fret, "string": STRING_INDEX,
		"midi": GuitarFeelLab.OPEN_STRINGS[STRING_INDEX] + fret, "techniques": marks}
	note.merge(properties, true)
	return note


func _example(technique: String) -> Array[Dictionary]:
	match technique:
		"slide":
			return [_note(0.0, 0.95, 5, ["legato_slide"],
				{"source_note_id": 1, "slide_target_id": 2, "slide_out_type": 2}),
				_note(0.95, 1.05, 7, ["legato_slide"],
				{"source_note_id": 2, "slide_origin_id": 1, "attack_required": false})]
		"hammer_on", "pull_off":
			var higher := technique == "hammer_on"
			var first_fret := 5 if higher else 7
			var second_fret := 7 if higher else 5
			return [_note(0.0, 0.85, first_fret, [technique],
				{"source_note_id": 1, "hammer_destination_id": 2}),
				_note(0.85, 1.15, second_fret, [technique],
				{"source_note_id": 2, "hammer_origin_id": 1, "attack_required": false})]
		"bend":
			return [_note(0.0, 2.0, 7, ["bend"],
				{"bend_type": 1, "bend_points": [{"offset": 0, "semitones": 0.0},
					{"offset": 32, "semitones": 2.0}, {"offset": 60, "semitones": 2.0}]})]
		"vibrato":
			return [_note(0.0, 2.4, 7, ["vibrato"])]
		"palm_mute":
			return [_note(0.0, 0.62, 5), _note(0.82, 0.62, 5, ["palm_mute"]),
				_note(1.64, 0.62, 5, ["palm_mute"])]
		"harmonic":
			return [_note(0.0, 2.4, 12, ["harmonic"])]
		"dead_note":
			return [_note(0.0, 0.46, 5, ["dead_note"], {"pitch_required": false}),
				_note(0.72, 0.75, 5)]
		"let_ring":
			return [_note(0.0, 2.1, 5, ["let_ring"])]
	return []
