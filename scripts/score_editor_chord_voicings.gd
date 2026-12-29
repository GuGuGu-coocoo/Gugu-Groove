extends HBoxContainer
## The panel stages fingering changes. Only the existing Apply or Append action
## commits them to the draft and its undo history.

const Shapes := preload("res://scripts/score_editor_chord_shapes.gd")
const Midi := preload("res://scripts/midi_chart.gd")
const MUTED := [-1, -1, -1, -1, -1, -1]

var _choices: Array[Dictionary] = []
var _tuning: Array = []
var _original := PackedInt32Array()
var _manual := false
var _chosen := false
var _busy := false

@onready var _symbol: LineEdit = %HarmonyName
@onready var _picker: OptionButton = %VoicingChoice
@onready var _hear: Button = %HearChord
@onready var _player := %PitchPreview
@onready var _diagram: Control = %VoicingDiagram


func _ready() -> void:
	_picker.item_selected.connect(_pick)
	_symbol.text_changed.connect(_suggest)
	for field: LineEdit in %ChordFrets.get_children(): field.text_changed.connect(_on_fret_changed.unbind(1))
	_hear.pressed.connect(_play)
	_diagram.fret_changed.connect(_on_diagram_changed)
	visibility_changed.connect(func() -> void:
		if not is_visible_in_tree(): _player.stop())


func refresh(tuning: Array) -> void:
	_tuning = tuning
	_manual = false
	_chosen = false
	_original = _read_frets()
	_diagram.tooltip_text = tr("editor.chord.diagram_help")
	_hear.accessibility_name = tr("editor.chord.hear")
	_picker.accessibility_name = tr("editor.chord.voicings")
	_update_options(_symbol.text)
	# A lead-sheet label can sit over one melody note or a rest. Offer a
	# playable grip in the inspector without changing the underlying beat.
	if not _choices.is_empty() and _pitches(_original).size() < 2:
		_fill(_choices[0].frets)
	_update_preview()


func set_busy(busy: bool) -> void:
	if _busy == busy: return
	_busy = busy
	_update_preview()


func reveal() -> void:
	var scroll: ScrollContainer = %InspectorScroll
	var top: Control = %HarmonyHeading
	var bottom: Control = %RepeatChord
	if _diagram.visible and _diagram.get_global_rect().end.y - top.global_position.y <= scroll.size.y:
		bottom = _diagram
	scroll.ensure_control_visible(bottom)
	scroll.ensure_control_visible(top)


func first_frets(symbol: String) -> PackedInt32Array:
	var shapes := Shapes.lookup(symbol)
	return PackedInt32Array() if shapes.is_empty() else shapes[0].frets


func has_explicit_grip() -> bool:
	return _manual or _chosen


func _update_options(symbol: String) -> void:
	_choices.clear()
	_picker.clear()
	if _tuning != Midi.OPEN_STRINGS:
		_picker.tooltip_text = tr("editor.chord.standard_only")
		return
	_choices = Shapes.lookup(symbol)
	_picker.tooltip_text = tr("editor.chord.no_shape") if _choices.is_empty() and not symbol.strip_edges().is_empty() else tr("editor.chord.voicings")
	for shape: Dictionary in _choices:
		var labels := PackedStringArray()
		for fret: int in shape.frets: labels.append("×" if fret < 0 else str(fret))
		_picker.add_item("  ".join(labels))


func _suggest(symbol: String) -> void:
	if _tuning.is_empty(): return
	_chosen = false
	_update_options(symbol)
	# The explicit six boxes always win if the player typed them first.
	if not _manual and _tuning == Midi.OPEN_STRINGS:
		if symbol.strip_edges().is_empty(): _fill(_original)
		elif _choices.is_empty(): _fill(PackedInt32Array(MUTED))
		else: _fill(_choices[0].frets)
	_update_preview()


func _pick(index: int) -> void:
	if _busy or index not in range(_choices.size()): return
	_chosen = true
	_manual = false
	_fill(_choices[index].frets)
	_update_preview()


func _fill(frets: PackedInt32Array) -> void:
	for index in frets.size():
		var field: LineEdit = %ChordFrets.get_child(index)
		field.text = "" if frets[index] < 0 else str(frets[index])


func _on_diagram_changed(string: int, fret: int) -> void:
	if _busy or fret > Midi.MAX_FRET: return
	var field: LineEdit = %ChordFrets.get_child(string)
	field.text = "" if fret < 0 else str(fret)
	_on_fret_changed()


func _on_fret_changed() -> void:
	_manual = true
	_chosen = false
	_update_preview(true)


func _read_frets() -> PackedInt32Array:
	var frets := PackedInt32Array()
	for index in _tuning.size():
		var field: LineEdit = %ChordFrets.get_child(index)
		var text := field.text.strip_edges().to_lower()
		if text in ["", "x", "×", "-"]: frets.append(-1)
		elif text.is_valid_int() and int(text) in range(Midi.MAX_FRET + 1): frets.append(int(text))
		else: return PackedInt32Array()
	return frets


func _update_preview(keep_position := false) -> void:
	var frets := _read_frets()
	var index := _choices.find_custom(func(choice: Dictionary) -> bool: return choice.frets == frets)
	_picker.select(index)
	if index < 0: _picker.text = _picker.tooltip_text
	_picker.disabled = _busy or _choices.is_empty()
	var pitches := _pitches(frets)
	_hear.disabled = _busy or pitches.size() < 2
	_hear.tooltip_text = tr("editor.chord.invalid") if pitches.size() < 2 else tr("editor.chord.hear")
	_diagram.enabled = not _busy
	_diagram.visible = _tuning == Midi.OPEN_STRINGS
	if not _diagram.visible: return
	var start := int(_diagram.shape.get("start_fret", 1)) if keep_position else 1
	if frets.is_empty(): frets = PackedInt32Array(MUTED)
	var diagram := Shapes.diagram(frets, start)
	# Only show grips within the compact four-fret window. Unusually wide
	# manually entered shapes keep all six numeric fields and their sound.
	if Array(frets).max() >= int(diagram.start_fret) + 4:
		_diagram.hide()
		return
	_diagram.shape = _choices[index] if index >= 0 else diagram


func _pitches(frets: PackedInt32Array) -> Array[int]:
	var result: Array[int] = []
	for index in frets.size():
		if frets[index] < 0: continue
		var pitch := int(_tuning[index]) + frets[index]
		if result.has(pitch): return []
		result.append(pitch)
	return result


func _play() -> void:
	var pitches := _pitches(_read_frets())
	if _busy or pitches.size() < 2: return
	_player.play_pitches(pitches, str(%StrumDirection.get_selected_metadata()))
