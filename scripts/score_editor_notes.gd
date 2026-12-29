extends VBoxContainer
## Serial draft writing and direct source pitch edits with explicit save.

signal closed
signal close_canceled
signal saved(path: String)
signal audition_source_changed
signal draft_document_changed
signal active_source_track_changed(track: Dictionary)
signal notation_preference_changed(mode: String)

const SongMetadata := preload("res://scripts/song_metadata.gd")
const Midi := preload("res://scripts/midi_chart.gd")
const MusicDisplay := preload("res://scripts/music_display.gd")
const Issue := preload("res://scripts/score_issue.gd")
const Locale := preload("res://scripts/ui_locale.gd")
const MusicXMLWriter := preload("res://scripts/score_editor_musicxml.gd")
const ExtParts := preload("res://scripts/score_editor_extract_parts.gd")
const AudioTimeline := preload("res://scripts/score_audio_timeline.gd")
const GuitarProWriter := preload("res://scripts/score_editor_gp.gd")
const GuitarProBendDialog := preload("res://scripts/score_editor_gp_bend_dialog.gd")
const LegacyBendDialog := preload("res://scripts/score_editor_legacy_bend_dialog.gd")
const NativeHarmonicDialog := preload("res://scripts/score_editor_native_harmonic_dialog.gd")
const LegacyGuitarProWriter := preload("res://scripts/score_editor_legacy_gp_binary.gd")
const MidiWriter := preload("res://scripts/score_editor_midi.gd")
const VoicePaper := preload("res://scripts/score_editor_voice_paper.gd")
const DraftTimeline := preload("res://scripts/score_editor_draft_timeline.gd")
const EditHistory := preload("res://scripts/score_editor_history.gd")
const Tuplets := preload("res://scripts/score_editor_tuplets.gd")
const TupletDialog := preload("res://scripts/score_editor_tuplet_dialog.gd")
const MeasureMap := preload("res://scripts/score_editor_measure_map.gd")
const MeasureDialog := preload("res://scripts/score_editor_measure_dialog.gd")
const Repeats := preload("res://scripts/score_editor_repeats.gd")
const GuitarMarks := preload("res://scripts/score_editor_guitar_marks.gd")
const RHYTHM_HEADS := ["", "slash", "slash_stem", "diamond"]
const MidiPhrase := preload("res://scripts/score_editor_midi_phrase.gd")
const GeneratedAccompaniment := preload("res://scripts/score_editor_generated_accompaniment.gd")
const ChordShapes := preload("res://scripts/score_editor_chord_shapes.gd")
const ChordSymbol := preload("res://scripts/score_editor_chord_symbol.gd")
const NotationLines := preload("res://scripts/score_editor_notation_lines.gd")
const Phrase := preload("res://scripts/score_editor_phrase.gd")
const DraftWriter := preload("res://scripts/score_editor_create.gd")
const ScorePaper := preload("res://scripts/score_paper.gd")
const PitchSpelling := preload("res://scripts/score_pitch_spelling.gd")
const Preview := preload("res://scripts/score_preview.gd")
const PaperSource := preload("res://scripts/score_editor_paper_source.gd")
const AuthoredText := preload("res://scripts/score_editor_authored_text.gd")
const CompanionCopy := preload("res://scripts/score_editor_companion_copy.gd")
const Revision := preload("res://scripts/score_editor_musicxml_revision.gd")
const Techniques := preload("res://scripts/score_editor_techniques.gd")
const BEATS := [1.0, 0.5, 0.25, 2.0, 4.0, 1.5, 0.75, 0.375, 3.0, 6.0, 0.125, 0.1875, 1.0 / 3.0, 2.0 / 3.0, 1.0 / 6.0]
const NOTE_LENGTHS := ["editor.notes.quarter", "editor.notes.eighth", "editor.notes.sixteenth", "editor.notes.half", "editor.notes.whole",
	"editor.notes.dotted_quarter", "editor.notes.dotted_eighth", "editor.notes.dotted_sixteenth", "editor.notes.dotted_half", "editor.notes.dotted_whole",
	"editor.notes.thirty_second", "editor.notes.dotted_thirty_second", "editor.notes.eighth_triplet",
	"editor.notes.quarter_triplet", "editor.notes.sixteenth_triplet"]
const TRIPLET_DURATION := {0: 13, 1: 12, 2: 14}
const INSTRUMENTS := ["guitar", "bass", "keyboard", "drums"]
const INSTRUMENT_LABELS := ["吉他", "editor.notes.bass", "editor.notes.keyboard", "editor.notes.drums"]
const INSTRUMENT_PITCHES := [Vector2i(40, 88), Vector2i(28, 67), Vector2i(21, 108), Vector2i(35, 81)]
const DEFAULT_PITCHES := [64, 40, 60, 36]
const BASS_TUNING := [28, 33, 38, 43]
const TUNING_LETTERS := {"C": 0, "D": 2, "E": 4, "F": 5, "G": 7, "A": 9, "B": 11}
const METERS := [Vector2i(4, 4), Vector2i(2, 4), Vector2i(3, 4), Vector2i(5, 4), Vector2i(2, 2),
	Vector2i(3, 8), Vector2i(6, 8), Vector2i(7, 8), Vector2i(9, 8), Vector2i(12, 8)]
const MEASURE_COMMANDS := ["editor.measure.select", "editor.measure.insert", "editor.measure.delete", "editor.measure.settings",
	"editor.measure.copy", "editor.measure.cut", "editor.measure.paste"]
const DURATION_TOOLS := [4, 3, 0, 1, 2, 10]
const MIDI_FORMAT_WARNINGS := [
	"editor.marks.musicxml", "editor.rhythm.musicxml",
	"editor.accidental.musicxml", "editor.lines.musicxml", "editor.setup.pickup_midi", "editor.repeat.midi", "editor.chord.symbol_midi",
	"editor.notes.strum_midi_unsupported", "editor.technique.midi_unsupported",
	"score_editor.draft_tuning_unsupported", "score_editor.draft_fingering_unsupported",
]
const KEY_COUNT_PER_MODE := 15
const C_MAJOR_INDEX := 7
const DURATION_GLYPHS := ["\uE1D2", "\uE1D3", "\uE1D5", "\uE1D7", "\uE1D9", "\uE1DB"]
const DurationButton := preload("res://scripts/score_editor_duration_button.gd")
const LETTER_KEYS := [KEY_C, KEY_D, KEY_E, KEY_F, KEY_G, KEY_A, KEY_B]

var _song: Dictionary = {}
var _track: Dictionary = {}
var _source: Dictionary = {}
var _source_rows: Array = []
var _source_paper := {"heads": {}, "rows": {}, "beats": {}}
var _audition_source_paper: Dictionary
var _edited_paper: Dictionary
var _paper_pending := false
var _pending_repeat_bars := Vector2i(-1, -1)
var _writer: GDScript
var _draft: Array[Dictionary] = []
var _draft_metadata := {}
var _draft_tracks: Array[Dictionary] = []
var _draft_paper_heads: Array[Vector2i] = []
var _draft_generation := 0
var _revision_serial := 0
var _preferred_notation := "both"
var _draft_history: Array[EditHistory.Stack] = []
var _typing_track_name := false
var _repeat_marks: Dictionary = {}
var _measure_changes: Dictionary = {}
var _measure_dialog := MeasureDialog.new()
var _tuplet_dialog := TupletDialog.new()
var _measure_being_edited := -1
var _draft_clipboard: Array[Dictionary] = []
var _range_anchor := -1
var _whole_bar_selection := false
var _source_history := EditHistory.Stack.new()
var _draft_track_index := 0
var _draft_voice := 0
var _library_root := ""
var _display := MusicDisplay.new()
var _creating := false
var _authored_path := ""
var _browsing := true
var _document_loading := false
var _discarded_edits := false
var _dirty := false
var _save_path := ""
var _history_id := ""
var _base_hash := ""
var _bar_pivot := -1
var _selected := -1:
	set(value):
		_clear_marked_bars()
		_selected = value
var _tone_index := 0
var _worker: Thread
var _job := ""
var _status_key := ""
var _populating := false
var _pending_copy_path := ""
var _midi_preview: Dictionary = {}
var _midi_paper_indices := {}
var _midi_rows_by_id := {}
var _duration_buttons: Array[Button] = []
var _slur_origin := Vector2i(-1, -1)
var _insert_mode := false
var _lifted_note := {}
var _fret_target := {}
var _source_clipboard := {}
var _midi_phrase: Array[Dictionary] = []
var _xml_measures: Array[Dictionary] = []
var _gp_measures: Dictionary = {}
var _insert_at_beat := -1.0
var _harmony_rest := Vector2i(-1, -1)
var _harmony_mark := Vector3i(-1, -1, -1)
var _harmony_choice := -1
var _source_harmony := {}
var _next_rhythm_head := ""

@onready var _track_title: LineEdit = %TrackTitle
@onready var _tempo: SpinBox = %Bpm
@onready var _key: OptionButton = %ScoreKey
@onready var _strum: OptionButton = %StrumDirection
@onready var _meter: OptionButton = %Meter
@onready var _format: OptionButton = %Format
@onready var _notation_picker: OptionButton = %Notation
@onready var _pitch: OptionButton = %Pitch
@onready var _length: OptionButton = %Length
@onready var _draft_track_picker: OptionButton = %DraftTrack
@onready var _draft_track_name: LineEdit = %DraftTrackName
@onready var _instrument: OptionButton = %Instrument
@onready var _tuning_field: LineEdit = %Tuning
@onready var _tone: OptionButton = %Tone
@onready var _technique: OptionButton = %Technique
var _gp_bend_dialog := GuitarProBendDialog.new()
var _legacy_bend_dialog := LegacyBendDialog.new()
var _native_harmonic_dialog := NativeHarmonicDialog.new()
@onready var _preview: Control = %Preview
@onready var _fret_entry: LineEdit = _preview.get_node("%FretEntry")
@onready var _editor_paper: Control = _preview.get_node("%Paper")
@onready var _picker: FileDialog = %SaveFile
@onready var _discard: ConfirmationDialog = %Discard
@onready var _record_change: ConfirmationDialog = %RecordChange
@onready var _midi_projection: Node = %MidiProjection


func _ready() -> void:
	%DraftVoice.item_selected.connect(_choose_draft_voice)
	%SharpQuick.pressed.connect(_apply_accidental.bind(1))
	%FlatQuick.pressed.connect(_apply_accidental.bind(-1))
	%NaturalQuick.pressed.connect(_apply_accidental.bind(0))
	%CourtesyQuick.toggled.connect(_set_guitar_mark.bind("courtesy"))
	%RestQuick.pressed.connect(_insert_rest)
	%TieQuick.pressed.connect(_quick_tie)
	%SlurQuick.pressed.connect(_begin_slur)
	%RepeatEntry.pressed.connect(_open_repeats)
	%RhythmHead.item_selected.connect(_choose_rhythm_head)
	%PartKind.item_selected.connect(_choose_part_kind)
	%RepeatChord.pressed.connect(_apply_chord.bind(true))
	%NewPart.confirmed.connect(_confirm_new_part)
	%ManagePart.confirmed.connect(_confirm_manage_track)
	%TrackNameEdit.text_changed.connect(func(value: String) -> void: %ManagePart.get_ok_button().disabled = value.strip_edges().is_empty())
	%ManagePart.register_text_enter(%TrackNameEdit)
	%PartName.text_submitted.connect(func(_name: String) -> void:
		if not %PartName.text.strip_edges().is_empty():
			_confirm_new_part())
	%PartName.text_changed.connect(func(value: String) -> void: %NewPart.get_ok_button().disabled = value.strip_edges().is_empty())
	%RepeatDialog.marks_changed.connect(_change_repeats)
	_track_title.text_changed.connect(_draft_header_changed.unbind(1))
	_tempo.value_changed.connect(_draft_header_changed.unbind(1))
	%PrintTempo.toggled.connect(_draft_header_changed.unbind(1))
	%BeamGrouping.item_selected.connect(_draft_header_changed.unbind(1))
	%BreakBeam.toggled.connect(_set_beam_break)
	_meter.item_selected.connect(_draft_meter_changed.unbind(1))
	%Pickup.value_changed.connect(_pickup_changed.unbind(1))
	for meter: Vector2i in METERS: _meter.add_item("%d/%d" % [meter.x, meter.y])
	_key.item_selected.connect(_draft_header_changed.unbind(1))
	%TuningQuick.pressed.connect(_focus_tuning)
	%StandardTuning.pressed.connect(_restore_standard_tuning)
	%ChordEntry.pressed.connect(_focus_chord)
	%ChangeString.toggled.connect(_show_fingering_choices)
	%HandPosition.item_selected.connect(_choose_hand_position)
	%LeftFinger.item_selected.connect(_set_guitar_mark.bind("fingers"))
	%CircleString.toggled.connect(_set_guitar_mark.bind("circle_strings"))
	%FineMark.toggled.connect(_set_guitar_mark.bind("fine"))
	_format.item_selected.connect(_draft_format_changed.unbind(1))
	%ApplyChord.pressed.connect(_apply_chord)
	%SetHarmony.pressed.connect(_set_harmony)
	%HarmonyName.text_submitted.connect(_submit_harmony)
	for field: LineEdit in %ChordFrets.get_children(): field.text_submitted.connect(_apply_chord.unbind(1))
	_pitch.item_selected.connect(_change_note.unbind(1))
	_length.item_selected.connect(_choose_duration)
	_draft_track_picker.item_selected.connect(_select_draft_track)
	_draft_track_name.text_changed.connect(_rename_draft_track)
	_draft_track_name.focus_exited.connect(func() -> void: _typing_track_name = false)
	_instrument.item_selected.connect(_change_instrument)
	_notation_picker.item_selected.connect(_select_notation)
	_tuning_field.text_submitted.connect(_apply_tuning.unbind(1))
	_tuning_field.focus_exited.connect(_apply_tuning)
	%AddTrack.pressed.connect(_add_draft_track)
	%DeleteTrack.pressed.connect(manage_track.bind(true))
	_tone.item_selected.connect(_select_tone)
	_technique.item_selected.connect(_select_technique)
	add_child(_gp_bend_dialog)
	_gp_bend_dialog.curve_accepted.connect(_edit_gp_bend)
	add_child(_legacy_bend_dialog)
	_legacy_bend_dialog.points_accepted.connect(_edit_legacy_bend)
	add_child(_native_harmonic_dialog)
	_native_harmonic_dialog.harmonic_accepted.connect(_edit_native_harmonic)
	%AddTone.pressed.connect(_add_tone)
	%DeleteTone.pressed.connect(_delete_tone)
	%Add.pressed.connect(_insert)
	%AddRest.pressed.connect(_insert_rest)
	%Delete.pressed.connect(_remove_selected)
	%Undo.pressed.connect(_step_history.bind(false))
	%Redo.pressed.connect(_step_history.bind(true))
	%MeasureEdit.get_popup().id_pressed.connect(_measure_command)
	%MeasureEdit.get_popup().about_to_popup.connect(_refresh_measure_commands)
	add_child(_measure_dialog)
	_measure_dialog.changes_accepted.connect(_update_measure_changes)
	add_child(_tuplet_dialog)
	_tuplet_dialog.ratio_accepted.connect(_apply_tuplet)
	_tuplet_dialog.group_removed.connect(_remove_tuplet)
	%InspectorToggle.toggled.connect(func(open: bool) -> void:
		%Inspector.visible = open
		if open and _editing_xml_harmony():
			_refresh_chord_editor()
			_refresh_actions())
	%InsertNote.toggled.connect(_set_note_entry)
	%Dotted.pressed.connect(_toggle_dotted)
	%EighthTriplet.pressed.connect(_toggle_triplet)
	%TupletGroup.pressed.connect(_open_tuplet)
	for index in DURATION_TOOLS.size():
		var button := DurationButton.new()
		button.custom_minimum_size = Vector2(32, 30)
		button.symbol = DURATION_GLYPHS[index]
		button.has_stem = index > 0
		button.toggle_mode = true
		button.focus_mode = Control.FOCUS_NONE
		button.theme_type_variation = &"ScoreEditorButton"
		button.set_meta("layout_owned_height", true)
		button.set_meta("layout_owned_width", true)
		button.set_meta("layout_owned_style", true)
		button.pressed.connect(_choose_duration.bind(DURATION_TOOLS[index]))
		%Durations.add_child(button)
		_duration_buttons.append(button)
	%Save.pressed.connect(_save)
	closed.connect(func() -> void: _authored_path = "")
	_picker.file_selected.connect(_save_as)
	_discard.confirmed.connect(func() -> void:
		_discarded_edits = true
		closed.emit())
	_discard.canceled.connect(func() -> void: close_canceled.emit())
	_record_change.confirmed.connect(_confirm_new_record)
	_record_change.canceled.connect(func() -> void: _pending_copy_path = "")
	_preview.set_preview_availability(false, false)
	_preview.editor_note_selected.connect(_select_paper_note)
	_preview.editor_staff_note_selected.connect(_select_staff_note)
	_preview.editor_selection_extended.connect(_extend_paper_selection)
	_preview.editor_drag_selected.connect(_select_drag_range)
	_preview.editor_measure_selected.connect(select_measures)
	_preview.editor_selection_loop_requested.connect(toggle_selection_loop)
	_preview.editor_rest_selected.connect(_select_written_rest)
	_preview.editor_step_to_rest = _step_to_rest
	_preview.editor_fingering_selected.connect(_apply_draft_fingering)
	_preview.editor_pitch_step_requested.connect(_step_selected_pitch)
	_preview.editor_hear_note_requested.connect(audition_pitch.bind(false))
	_preview.preview_requested.connect(%PitchPreview.stop.unbind(1))
	_preview.editor_play_from_start_requested.connect(%PitchPreview.stop)
	visibility_changed.connect(func() -> void:
		if not is_visible_in_tree(): %PitchPreview.stop())
	_preview.editor_lifted_step_requested.connect(_step_lifted_pitch)
	_preview.editor_release_lift_requested.connect(cancel_surface_action)
	_preview.editor_duration_step_requested.connect(_step_draft_duration)
	_preview.editor_rest_requested.connect(_insert_rest)
	_preview.editor_surface_action.connect(_on_surface_action)
	_preview.authored_text_selected.connect(_select_harmony_mark)
	%HarmonyChoice.item_selected.connect(_choose_harmony)
	_fret_entry.text_submitted.connect(_confirm_fret)
	_fret_entry.focus_exited.connect(func() -> void: _hide_fret_entry())
	_midi_projection.prepared.connect(_apply_midi_preview)
	_setup_formats()
	_translate()
	show_browsing_score({}, {}, "both")
	set_process(false)


func _notification(what: int) -> void:
	if what == NOTIFICATION_TRANSLATION_CHANGED and is_node_ready(): _translate()


func open_draft(library_root: String, display: MusicDisplay, notation := "both") -> void:
	_display = display
	_library_root = library_root
	_creating = true
	_authored_path = ""
	_browsing = false
	_draft_generation += 1
	_next_rhythm_head = ""
	_preferred_notation = notation
	_song = {}
	_track = {}
	_source = {}
	_draft_tracks.clear()
	_draft_history.clear()
	_repeat_marks = {}
	_measure_changes = {}
	_draft_metadata.clear()
	_append_empty_track()
	_draft_track_index = 0
	_draft = _draft_tracks[0]["notes"]
	_draft_voice = 0
	%DraftVoice.select(0)
	_draft_track_picker.clear()
	_refresh_draft_tracks()
	_instrument.select(0)
	_draft_track_name.clear()
	_refresh_tuning()
	_selected = -1
	_save_path = ""
	_track_title.clear()
	_tempo.set_value_no_signal(120)
	%PrintTempo.set_pressed_no_signal(true)
	%BeamGrouping.select(0)
	_meter.select(0)
	%Pickup.max_value = 4.0 - %Pickup.step
	%Pickup.set_value_no_signal(0.0)
	_track_title.placeholder_text = tr("editor.workbench.untitled")
	_key.select(C_MAJOR_INDEX)
	_format.select(0)
	_length.select(0)
	_pitch_choices(64)
	_open_document()
	_set_note_entry(true)


func open_score(song: Dictionary, track: Dictionary, display: MusicDisplay, history_id: String, notation: String) -> void:
	_display = display
	_creating = false
	_browsing = false
	_song = song
	_track = track
	_source = {}
	_save_path = str(song.get("path", ""))
	if ProjectSettings.globalize_path(_save_path).simplify_path() != _authored_path: _authored_path = ""
	_history_id = history_id
	_preferred_notation = notation
	match str(song.get("format", "")):
		"midi": _writer = MidiWriter
		"guitar_pro": _writer = GuitarProWriter if _save_path.get_extension().to_lower() == "gp" else LegacyGuitarProWriter
		_: _writer = MusicXMLWriter
	_open_document()
	_start_job("open", _writer.open_score.bind(_save_path))
	_base_hash = FileAccess.get_sha256(_save_path)


func _open_document() -> void:
	_cancel_slur()
	_range_anchor = -1
	_editor_paper.set_selected_heads({})
	_harmony_rest = Vector2i(-1, -1)
	_harmony_mark = Vector3i(-1, -1, -1)
	_harmony_choice = -1
	_source_harmony.clear()
	%ChangeString.set_pressed_no_signal(false)
	_selected = -1
	_tone_index = 0
	_pending_copy_path = ""
	_dirty = false
	_discarded_edits = false
	_preview.set_editor_empty_key("")
	_reset_midi_preview()
	_edited_paper.clear()
	_preview.set_editor_note_editing(true)
	_preview.set_editor_draft_shortcuts(true)
	_lifted_note.clear()
	_hide_fret_entry()
	_set_note_entry(false)
	_insert_at_beat = -1.0
	_source_rows.clear()
	_source_paper = {"heads": {}, "rows": {}, "beats": {}}
	_editor_paper.restrict_selection_to({}, not _creating and not _edits_midi_paper())
	_source_history.clear()
	%NoteActions.visible = _creating
	if not _creating: _refresh_loaded_score_setup()
	%Tracks.visible = _creating
	%ChordTools.visible = _creating
	%Inspector.visible = false
	%InspectorToggle.set_pressed_no_signal(false)
	_set_status("")
	_refresh_preview()
	_refresh_actions()


func show_browsing_score(song: Dictionary, track: Dictionary, notation: String) -> void:
	_browsing = true
	_creating = false
	_song = song
	_track = track
	_source = {}
	_save_path = str(song.get("path", ""))
	_preferred_notation = notation
	_open_document()
	_preview.set_editor_empty_key("score_editor_empty" if song.is_empty() else "")
	_preview.set_editor_note_editing(false)
	_preview.set_editor_surface_input(false)
	_preview.set_editor_draft_shortcuts(false)
	_tempo.set_value_no_signal(float(track.get("bpm", 120.0)))


func set_document_loading(loading: bool) -> void:
	_document_loading = loading
	_refresh_actions()


func can_save_document(copy: bool) -> bool:
	if not copy: return not %Save.disabled
	if _worker != null or _document_loading or _browsing: return false
	return _draft_can_write() if _creating else bool(_source.get("ok", false))


func save_document(copy: bool) -> void:
	if copy: _show_copy_picker()
	else: _save()


func draft_track_labels() -> PackedStringArray:
	var labels := PackedStringArray()
	for track in _draft_tracks: labels.append(_draft_track_title(track))
	return labels


func draft_track_index() -> int:
	return _draft_track_index


func draft_document_title() -> String:
	var title := _track_title.text.strip_edges()
	return tr("editor.workbench.untitled") if title.is_empty() else title


func draft_metadata() -> Dictionary:
	var info := _draft_metadata.duplicate(true)
	var title := _track_title.text.strip_edges()
	if title.is_empty(): info.erase("title")
	else: info["title"] = title
	return info


func apply_draft_metadata(info: Dictionary, snapshot := {}) -> void:
	if not metadata_working_document().is_empty():
		var updated := _source.duplicate(true)
		updated["_working_metadata"] = {"data": info.duplicate(true), "parts": _source.parts.duplicate()}
		if not updated.has("_metadata_snapshot"): updated["_metadata_snapshot"] = snapshot
		_commit_source_edit({"field": "document", "before": {"data": _source, "selection": _selected},
			"after": {"data": updated, "selection": _selected}})
		return
	if not _creating or info == draft_metadata(): return
	_draft_metadata = info.duplicate(true)
	_track_title.text = str(info.get("title", ""))
	_draft_header_changed()


func metadata_paper_track() -> Dictionary:
	return _editor_paper._track


func metadata_working_document() -> Dictionary:
	if _writer != MusicXMLWriter: return {}
	return _source if has_track_changes() or _source.has("_working_metadata") else {}


func can_add_track() -> bool:
	if _document_loading or _worker != null or _browsing: return false
	if _creating: return _draft_tracks.size() < 8
	if _writer == MidiWriter: return MidiWriter.can_add_track(_source)
	if _writer == GuitarProWriter: return GuitarProWriter.can_add_track(_source)
	if _writer == LegacyGuitarProWriter: return LegacyGuitarProWriter.can_add_track(_source)
	return _source.get("ok", false) and _song.get("format", "") == "musicxml" and _save_path.get_extension().to_lower() in ["xml", "musicxml", "mxl"]


func can_manage_track(remove: bool, track: Dictionary = {}) -> bool:
	if _browsing or _document_loading or _worker != null: return false
	var required_count := 2 if remove else 1
	if _creating: return _draft_tracks.size() >= required_count
	var id := _source_track_id(track)
	if _writer == MidiWriter:
		return MidiWriter.can_remove_track(_source, id) if remove else MidiWriter.can_rename_track(_source, id)
	if _writer == GuitarProWriter:
		return GuitarProWriter.can_remove_track(_source, id) if remove else GuitarProWriter.can_rename_track(_source, id)
	if _writer == LegacyGuitarProWriter:
		return LegacyGuitarProWriter.can_remove_track(_source, id) if remove else LegacyGuitarProWriter.can_rename_track(_source, id)
	return _writer == MusicXMLWriter and _source.get("ok", false) \
		and _source.parts.size() >= required_count and _source.parts.has(id)


func can_duplicate_track(track: Dictionary = {}) -> bool:
	if _browsing or _document_loading or _worker != null: return false
	if _creating: return can_add_track()
	var writer := ExtParts if _writer == MusicXMLWriter else _writer
	return writer != null and writer.has_method("can_duplicate_track") and writer.can_duplicate_track(_source, _source_track_id(track))


func duplicate_track(index: int, track: Dictionary = {}) -> void:
	if not can_duplicate_track(track): return
	if _creating and index not in range(_draft_tracks.size()): return
	var title := _draft_track_title(_draft_tracks[index]) if _creating else _source_track_name(track)
	if title.is_empty(): title = tr("editor.workbench.track")
	var suffix_length := Locale.message("editor.track.copy_name", {"name": ""}).length()
	title = title.left(%TrackNameEdit.max_length - suffix_length)
	var name := Locale.message("editor.track.copy_name", {"name": title})
	if _writer == LegacyGuitarProWriter and _save_path.get_extension().to_lower() in ["gp3", "gp4", "gp5"]:
		while not title.is_empty() and name.to_utf8_buffer().size() > 40:
			title = title.left(-1)
			name = Locale.message("editor.track.copy_name", {"name": title})
	if _creating:
		var copied := _draft_tracks[index].duplicate(true)
		copied["name"] = name
		var history := EditHistory.Stack.new()
		history.record({"copied_track": true})
		_append_draft_copy(copied, history)
		manage_track(false)
		return
	var writer := ExtParts if _writer == MusicXMLWriter else _writer
	_start_job("duplicate_track", _stage_track_copy.bind(writer, _source.duplicate(true), _source_track_id(track), name))


static func _stage_track_copy(writer: GDScript, document: Dictionary, id: String, name: String) -> Dictionary:
	var result: Dictionary = writer.duplicate_track(document, id, name)
	if result.ok: result.document = document
	return result


func _apply_track_copy(result: Dictionary) -> void:
	var after: Dictionary = result.document
	var by_part := result.has("part_id")
	var id := str(result.get("part_id", result.get("track_id", "")))
	for track: Dictionary in working_tracks(after):
		if str(track.get("editor_source_part_id" if by_part else "id", "")) != id: continue
		if _commit_source_edit({"field": "document", "before": {"data": _source, "selection": _selected, "track": _track},
				"after": {"data": after, "selection": -1, "track": track}}):
			manage_track(false)
		return
	_set_status("editor.notes.structure_unavailable")


func manage_track(remove: bool) -> void:
	if not can_manage_track(remove): return
	var name := _draft_track_title(_draft_tracks[_draft_track_index]) if _creating else _source_track_name()
	%ManagePart.title = tr("editor.track.delete" if remove else "editor.track.rename")
	%ManagePart.dialog_text = Locale.message("editor.track.confirm_delete", {"name": name}) if remove else ""
	%ManagePart.ok_button_text = tr("删除" if remove else "确定")
	%ManagePart.cancel_button_text = tr("取消")
	%TrackNameEdit.text = name
	%TrackNameEdit.visible = not remove
	%ManagePart.get_ok_button().disabled = false
	%ManagePart.reset_size()
	%ManagePart.popup_centered()
	if remove: %ManagePart.get_cancel_button().grab_focus()
	else:
		%TrackNameEdit.grab_focus()
		%TrackNameEdit.select_all()


func _confirm_manage_track() -> void:
	var remove: bool = not %TrackNameEdit.visible
	if not can_manage_track(remove): return
	var name: String = %TrackNameEdit.text.strip_edges()
	if not remove and name.is_empty(): return
	if _creating:
		if remove: _delete_draft_track()
		else:
			_rename_draft_track(name)
			_draft_track_name.text = name
		return
	var id := _source_track_id()
	if not remove and name == _source_track_name(): return
	var after := _source.duplicate(true)
	var result: Dictionary
	if _writer == MusicXMLWriter: result = ExtParts.edit_part(after, id, name, remove)
	elif remove: result = _writer.call("remove_track", after, id)
	else: result = _writer.call("rename_track", after, id, name)
	if not result.ok:
		_set_status(result.error)
		return
	var tracks := working_tracks(after)
	var selected := _track
	if remove and _writer == MidiWriter:
		var previous := working_tracks().find_custom(func(candidate: Dictionary) -> bool: return candidate.id == id)
		selected = tracks[clampi(previous, 0, tracks.size() - 1)] if not tracks.is_empty() else {}
	elif _writer != MusicXMLWriter:
		var target := str(result.get("track_id", id))
		for candidate: Dictionary in tracks:
			if candidate.id == target:
				selected = candidate
				break
	else:
		var destination := mini(int(_track.get("source_track_index", 0)), tracks.size() - 1)
		selected = tracks[destination]
	_commit_source_edit({"field": "document", "before": {"data": _source, "selection": _selected, "track": _track},
		"after": {"data": after, "selection": -1 if remove else _selected, "track": selected}})


func add_track() -> void:
	if not can_add_track(): return
	if not _creating:
		%NewPart.title = tr("editor.notes.add_track")
		%NewPart.ok_button_text = tr("确定")
		%NewPart.cancel_button_text = tr("取消")
		%PartNameLabel.text = tr("editor.notes.track_name")
		%SourceLabel.text = tr("editor.rhythm.source")
		%RhythmLabel.text = tr("editor.rhythm.pattern")
		%PartKind.select(0)
		%PartKind.visible = _writer == MusicXMLWriter
		%AccompanimentOptions.hide()
		%PartError.hide()
		%PartSource.clear()
		%PartRhythm.clear()
		%PartRhythm.add_item(tr("editor.rhythm.written"))
		%PartRhythm.add_item(tr("editor.rhythm.each_beat"))
		var xml_parts: Array = working_tracks() if _writer == MusicXMLWriter else []
		for part: Dictionary in xml_parts:
			var index := int(part.get("source_track_index", -1))
			if index not in range(_source.parts.size()): continue
			var label := str(part.get("name", _source.parts[index]))
			%PartSource.add_item(label)
			%PartSource.set_item_metadata(%PartSource.item_count - 1, _source.parts[index])
			if _source.parts[index] == _source_track_id(): %PartSource.select(%PartSource.item_count - 1)
			%PartRhythm.add_item(Locale.message("editor.rhythm.copy_part", {"name": label}))
			%PartRhythm.set_item_metadata(%PartRhythm.item_count - 1, _source.parts[index])
		%PartName.text = _new_part_name(false)
		%NewPart.reset_size()
		%NewPart.get_ok_button().disabled = false
		%NewPart.popup_centered()
		%PartName.grab_focus()
		%PartName.select_all()
		return
	_add_draft_track()
	_focus_inspector(_draft_track_name, _draft_track_name)


func _new_part_name(accompaniment: bool) -> String:
	return tr("editor.rhythm.accompaniment") if accompaniment else "%s %d" % [tr("吉他"), working_tracks().size() + 1]


func _choose_part_kind(index: int) -> void:
	var accompaniment := index == 1
	if %PartName.text == _new_part_name(not accompaniment): %PartName.text = _new_part_name(accompaniment)
	%AccompanimentOptions.visible = accompaniment
	%PartError.hide()
	%NewPart.reset_size()


func _confirm_new_part() -> void:
	if not can_add_track() or _creating: return
	var document := _source.duplicate(true)
	var accompaniment: bool = %PartKind.selected == 1
	var result: Dictionary
	if _writer in [MidiWriter, GuitarProWriter, LegacyGuitarProWriter]: result = _writer.call("add_guitar_track", document, %PartName.text)
	elif accompaniment:
		var reference := str(%PartRhythm.get_selected_metadata()) if %PartRhythm.selected >= 2 else ""
		var part_id := str(%PartSource.get_selected_metadata())
		result = GeneratedAccompaniment.add_to_document(document, %PartName.text, part_id, %PartRhythm.selected != 1, reference)
	else:
		result = MusicXMLWriter.add_guitar_part(document, %PartName.text, _source_track_id())
	if not result.ok:
		%PartError.text = tr(result.error)
		%PartError.show()
		%NewPart.reset_size()
		_set_status(str(result.error))
		return
	%NewPart.hide()
	var added := {}
	if _writer in [MidiWriter, GuitarProWriter, LegacyGuitarProWriter]:
		for candidate: Dictionary in working_tracks(document):
			if candidate.id == result.track_id:
				added = candidate
				break
	else:
		var index: int = document.parts.find(result.part_id)
		added = _guitar_part_summary(index, result.part_id, %PartName.text.strip_edges())
	if added.is_empty(): return
	_commit_source_edit({"field": "document", "before": {"data": _source, "selection": _selected, "track": _track},
		"after": {"data": document, "selection": -1, "track": added}})
	_insert_at_beat = -1.0 if accompaniment else 0.0
	_set_note_entry(not accompaniment)


static func _guitar_part_summary(index: int, id: String, name: String) -> Dictionary:
	return {"id": "gp-track-%d" % index, "editor_source_part_id": id, "source_track_index": index,
		"name": name, "string_count": 6, "tuning": Midi.OPEN_STRINGS, "notes": []}


func has_track_changes() -> bool:
	return not _creating and (_source.get("_track_list_edited", false) or not _source.get("_new_guitar_parts", {}).is_empty())


func working_tracks(document: Dictionary = {}) -> Array:
	if document.is_empty(): document = _source
	var source_tracks: Array = _song.get("tracks", [])
	if _writer == MidiWriter and document.get("ok", false): return MidiWriter.working_tracks(document, source_tracks)
	if _writer == GuitarProWriter and document.get("ok", false): return GuitarProWriter.working_tracks(document, source_tracks)
	if _writer == LegacyGuitarProWriter: return LegacyGuitarProWriter.working_tracks(document, source_tracks)
	if not document.has("_original_parts"): return source_tracks
	var by_part := {}
	for track: Dictionary in source_tracks:
		var index := int(track.get("source_track_index", -1))
		if index in range(document._original_parts.size()):
			by_part[track.get("editor_source_part_id", document._original_parts[index])] = track
	var tracks := []
	for index in document.parts.size():
		var id: String = document.parts[index]
		var name := str(document.part_names.get(id, id))
		var original := str(document.get("_duplicated_parts", {}).get(id, id))
		var track: Dictionary = by_part[original].duplicate() if by_part.has(original) else _guitar_part_summary(index, id, name)
		track.merge({"name": name, "editor_source_part_id": id, "source_track_index": index, "id": "gp-track-%d" % index}, true)
		tracks.append(track)
	return tracks


func active_source_track_id() -> String:
	return str(_track.get("id", ""))


func choose_working_track(track: Dictionary) -> bool:
	if _creating or _browsing or not _source.get("ok", false) or _worker != null or track.id == _track.id: return false
	_set_source_track(track)
	_select_source_rows()
	_refresh_actions()
	_request_midi_preview(true)
	audition_source_changed.emit()
	draft_document_changed.emit()
	return true


func _set_source_track(track: Dictionary) -> void:
	_midi_projection.cancel()
	_range_anchor = -1
	_harmony_rest = Vector2i(-1, -1)
	_harmony_mark = Vector3i(-1, -1, -1)
	_harmony_choice = -1
	_editor_paper.set_selected_heads({})
	_edited_paper.clear()
	_source_paper = {"heads": {}, "rows": {}, "beats": {}}
	_selected = -1
	_insert_at_beat = -1.0
	_track = track
	if not has_track_changes(): active_source_track_changed.emit(track)
	%ChangeString.set_pressed_no_signal(false)
	_set_note_entry(false)
	_refresh_preview()


func choose_draft_track(index: int) -> void:
	if not _creating or _document_loading or _worker != null or index not in range(_draft_tracks.size()): return
	if index == _draft_track_index: return
	_draft_track_picker.select(index)
	_select_draft_track(index)


func refresh_saved_paper(song: Dictionary, track: Dictionary) -> void:
	if _creating or song.get("path", "") != _save_path: return
	_song = song
	_track = track
	if not _dirty:
		_source.erase("_new_guitar_parts")
		_source.erase("_duplicated_parts")
		_source.erase("_track_list_edited")
		_source.erase("_working_metadata")
		_source.erase("_metadata_snapshot")
	_refresh_loaded_score_setup()
	_reset_midi_preview()
	_edited_paper.clear()
	if _dirty: _request_midi_preview()
	_rebuild_source_paper()
	_refresh_preview()


func show_audition_paper(projection: Dictionary) -> void:
	_audition_source_paper = projection.mapping
	_show_revision_paper(projection.track)
	_editor_paper.restrict_selection_to(_audition_source_paper.heads, true)
	_refresh_source_paper_selection()


func clear_audition_paper() -> void:
	if _audition_source_paper.is_empty(): return
	_audition_source_paper = {}
	_editor_paper.restrict_selection_to(_visible_source_paper().heads, true)
	_refresh_preview()


func _visible_source_paper() -> Dictionary:
	if not _audition_source_paper.is_empty(): return _audition_source_paper
	return _edited_paper.get("mapping", _source_paper)


func has_open_dialog() -> bool:
	return (_discard.visible or _record_change.visible or _picker.visible or %RepeatDialog.visible or %NewPart.visible
		or %ManagePart.visible or _measure_dialog.visible or _tuplet_dialog.visible or _preview.has_editor_dialog())


func is_new_score() -> bool:
	return _creating


func editor_audition_tracks() -> Array:
	if not _creating:
		var stems: Array = _song.get("backing", {}).get("tracks", [])
		if _edits_midi_paper() or not _source.get("ok", false): return stems
		if has_track_changes(): return working_tracks()
		return stems.filter(func(stem: Dictionary) -> bool: return stem.get("kind", "midi") != "audio_file")
	var stems: Array = []
	for track: Dictionary in _draft_tracks:
		if VoicePaper.has_notes(track):
			stems.append({"id": "gp-track-%d" % stems.size(), "name": _draft_track_title(track)})
	return stems


func is_editing(song: Dictionary, track: Dictionary) -> bool:
	return is_editing_document(song) and track.get("id") == _track.get("id")


func is_editing_document(song: Dictionary) -> bool:
	return not (_creating or _browsing or _discarded_edits) and song.get("path") == _save_path


func can_request_close() -> bool:
	return not _document_loading and _worker == null and not has_open_dialog()


func require_saved_score() -> bool:
	if not _dirty: return true
	_set_status("editor.notes.save_before_export")
	return false


func part_extraction_source() -> Dictionary:
	var result := {"id": _source_track_id(), "xml": null}
	if _dirty and _writer == MusicXMLWriter:
		var working := MusicXMLWriter._working_xml(_source)
		result.xml = working.get("xml", PackedByteArray())
	return result


func editor_audition_request() -> Dictionary:
	if _worker != null or _document_loading: return {}
	if _browsing:
		return {"song": _song, "track": _track} if not _song.is_empty() else {}
	var beat := maxf(0.0, audition_start_beat())
	if _edits_midi_paper():
		var bytes := MidiWriter.preview_input(_source)
		if bytes.is_empty(): return {}
		return {"kind": "midi", "bytes": bytes, "path": _save_path, "track_id": _track.get("id", ""), "beat": beat}
	if not _creating:
		if not _source.get("ok", false):
			return {} if _song.is_empty() else {"kind": "saved", "song": _song, "track": _track, "original_only": true, "beat": 0.0}
		var track_id := str(_track.get("id", ""))
		var version := JSON.stringify([_save_path, _base_hash, track_id,
			_source_history.undo_count(), _source_history.redo_count(), _revision_serial]).sha256_text()
		return {"kind": "revision", "writer": _writer, "document": _source,
			"extension": _save_path.get_extension().to_lower(), "track_id": track_id,
			"fingerprint": version, "beat": beat}
	var title := _track_title.text.strip_edges()
	var draft := _draft_snapshot(title if not title.is_empty() else "Score audition", true)
	if draft.tracks.is_empty(): return {}
	return {"kind": "draft", "draft": draft, "audition_track_name": _draft_track_title(_draft_tracks[_draft_track_index]), "beat": beat}


## The edit head can be at either end of a drag. Listen from the beginning
## of the phrase without moving that head or reversing its keyboard direction.
func audition_start_beat() -> float:
	var current := editor_audition_selection_beat()
	if not _creating and not _edits_midi_paper() and current >= 0.0 and (_selected < 0 or _harmony_mark.x >= 0):
		var played: float = _preview.editor_played_beat(current)
		return played if played >= 0.0 else current
	if _range_anchor not in range(_rows().size()) or _range_anchor == _selected: return current
	var anchor := -1.0
	if _creating: anchor = _draft_beat(_range_anchor)
	elif _edits_midi_paper(): anchor = _source_row_beat(_range_anchor)
	else: anchor = float(_visible_source_paper().beats.get(_range_anchor, -1.0))
	return minf(current, anchor) if anchor >= 0.0 and current >= 0.0 else maxf(current, anchor)


func editor_audition_selection_beat() -> float:
	if _editing_xml_harmony() and _harmony_mark.x in range(_editor_paper.bars.size()):
		return _editor_paper.bar_start_beat(_harmony_mark.x) + float(_harmony_mark.y) / 960.0
	if _editing_xml_harmony() and _harmony_rest.x in range(_editor_paper.bars.size()):
		return _editor_paper.bar_start_beat(_harmony_rest.x) + float(_harmony_rest.y) / 960.0
	if _selected < 0 or _selected >= _rows().size():
		return _insert_at_beat
	if _creating: return _draft_beat(_selected)
	if _edits_midi_paper(): return float(_source_rows[_selected].beat)
	return float(_visible_source_paper().beats.get(_selected, -1.0))


func editing_notation_mode() -> String:
	return Preview.NOTATIONS[_notation_picker.selected] if _notation_picker.selected >= 0 else "both"


func request_close() -> void:
	if not can_request_close(): return
	if _dirty: _discard.popup_centered()
	else: closed.emit()


func _shortcut_input(event: InputEvent) -> void:
	if _browsing or _document_loading or not is_visible_in_tree() or has_open_dialog() or not event is InputEventKey: return
	if not event.pressed or event.echo or event.alt_pressed: return
	var command: bool = event.is_command_or_control_pressed()
	var key: Key = event.keycode if event.keycode != KEY_NONE else event.physical_keycode
	if command and key == KEY_S:
		if can_save_document(event.shift_pressed): save_document(event.shift_pressed)
		get_viewport().set_input_as_handled()
		return
	if _worker != null: return
	var focus := get_viewport().gui_get_focus_owner()
	if focus != null and (not is_ancestor_of(focus) or focus is LineEdit or focus is TextEdit): return
	if command:
		match key:
			KEY_A: select_all_notes()
			KEY_D: repeat_selection()
			KEY_K:
				if %ChordEntry.disabled: return
				_focus_chord()
			KEY_C, KEY_X: copy_selection(key == KEY_X)
			KEY_V: paste_selection()
			KEY_Z: _step_history(event.shift_pressed)
			KEY_Y:
				if OS.has_feature("macos"): return
				_step_history(true)
			_: return
	elif not _note_input_key(key, event.shift_pressed):
		return
	get_viewport().set_input_as_handled()


func _setup_formats() -> void:
	for row: Array in [["MusicXML", "musicxml"], ["Guitar Pro 7", "gp"], ["MIDI", "mid"], ["MusicXML (.mxl)", "mxl"]]:
		if row[1] not in DraftWriter.FORMATS: continue
		_format.add_item(row[0])
		_format.set_item_metadata(_format.item_count - 1, row[1])


func _draft_format_changed() -> void:
	if _creating and _format.get_selected_metadata() not in DraftWriter.XML_FORMATS:
		for track: Dictionary in _draft_tracks:
			for lane: Array in VoicePaper.lanes(track):
				if lane.any(func(note: Dictionary) -> bool: return note.has("rhythm_head")):
					_set_status("editor.rhythm.musicxml")
					return
	if _creating and _format.get_selected_metadata() not in ["mid", "midi"] and _status_key in MIDI_FORMAT_WARNINGS:
		_set_status("")


static func _fill_translated_options(button: OptionButton, keys: Array) -> void:
	var selection := maxi(0, button.selected)
	button.clear()
	for key: String in keys: button.add_item(button.tr(key))
	button.select(selection)


func _translate() -> void:
	%DraftVoice.clear()
	for voice in VoicePaper.MAX_VOICES:
		%DraftVoice.add_item(tr("editor.voices.number %d") % (voice + 1))
	%DraftVoice.select(_draft_voice)
	%DraftVoice.tooltip_text = tr("editor.voices.choose")
	%MeasureEdit.text = tr("editor.measure.title")
	%MeasureEdit.tooltip_text = tr("editor.measure.selection_hint %s") % ("Command" if OS.has_feature("macos") else "Ctrl")
	var length_index := _length.selected
	_length.clear()
	for key: String in NOTE_LENGTHS: _length.add_item(tr(key))
	_length.select(maxi(0, length_index))
	var instrument_index := _instrument.selected
	_instrument.clear()
	for key: String in INSTRUMENT_LABELS: _instrument.add_item(tr(key))
	_instrument.select(maxi(0, instrument_index))
	_refresh_draft_tracks()
	_pitch.tooltip_text = tr("editor.notes.pitch")
	_length.tooltip_text = tr("editor.notes.length")
	_format.tooltip_text = tr("editor.notes.format")
	%PositionLabel.text = tr("editor.marks.position")
	%FingerLabel.text = tr("editor.marks.left_hand")
	%CircleString.text = tr("editor.marks.circle")
	%FineMark.text = tr("editor.marks.fine")
	%CourtesyQuick.tooltip_text = tr("editor.marks.courtesy_hint")
	%HandPosition.clear()
	%HandPosition.add_item(tr("editor.marks.auto"))
	for numeral: String in GuitarMarks.POSITIONS.slice(1): %HandPosition.add_item(numeral)
	%LeftFinger.clear()
	%LeftFinger.add_item("—")
	for digit: String in GuitarMarks.FINGERS.slice(1): %LeftFinger.add_item(digit)
	%HandPosition.tooltip_text = tr("editor.marks.position_hint")
	%LeftFinger.tooltip_text = tr("editor.marks.finger_hint")
	%CircleString.tooltip_text = tr("editor.marks.circle_hint")
	%FineMark.tooltip_text = tr("editor.marks.fine_hint")
	_meter.tooltip_text = tr("editor.notes.meter")
	_notation_picker.clear()
	for key: String in Preview.NOTATION_LABELS: _notation_picker.add_item(tr(key))
	_notation_picker.tooltip_text = tr("谱面显示")
	_apply_notation()
	_tone.tooltip_text = tr("editor.notes.select_tone")
	_technique.tooltip_text = tr("editor.technique.help")
	_technique.clear()
	_technique.add_item(tr("editor.technique.none"))
	_technique.allow_reselect = true
	for technique: String in Techniques.KEYS:
		_technique.add_item(tr(Techniques.label(technique)))
		_technique.get_popup().set_item_as_checkable(_technique.item_count - 1, true)
	_refresh_technique_selection()
	_tuning_field.tooltip_text = tr("editor.notes.tuning_hint")
	_tuning_field.placeholder_text = tr("editor.notes.tuning")
	%SetupTitleLabel.text = tr("editor.metadata.title")
	%SetupKeyLabel.text = tr("editor.notes.key")
	%SetupMeterLabel.text = tr("editor.notes.meter")
	%PrintTempo.text = tr("editor.setup.print_tempo")
	_fill_translated_options(%RhythmHead, ["editor.rhythm.normal", "editor.rhythm.slash", "editor.rhythm.slash_stem", "editor.rhythm.diamond"])
	%RhythmHead.tooltip_text = tr("editor.rhythm.head_hint")
	_fill_translated_options(%PartKind, ["editor.rhythm.blank", "editor.rhythm.accompaniment"])
	%RepeatChord.text = tr("editor.rhythm.repeat")
	%RepeatChord.tooltip_text = tr("editor.chord.append_help")
	%BreakBeam.text = tr("editor.notes.break_beam")
	%BreakBeam.tooltip_text = tr("editor.notes.break_beam_hint")
	var beam_index := maxi(%BeamGrouping.selected, 0)
	%BeamGrouping.clear()
	%BeamGrouping.add_item(tr("editor.setup.beams_one"))
	%BeamGrouping.add_item(tr("editor.setup.beams_two"))
	%BeamGrouping.select(beam_index)
	%PickupLabel.text = tr("editor.setup.pickup")
	%Pickup.tooltip_text = tr("editor.setup.pickup_hint")
	%Pickup.get_line_edit().tooltip_text = %Pickup.tooltip_text
	%PickupLabel.tooltip_text = %Pickup.tooltip_text
	%TuningLabel.text = tr("editor.notes.tuning")
	%StandardTuning.text = tr("editor.notes.standard_tuning")
	%SharpQuick.tooltip_text = tr("editor.accidental.sharp")
	%FlatQuick.tooltip_text = tr("editor.accidental.flat")
	%NaturalQuick.tooltip_text = tr("editor.accidental.natural")
	%RestQuick.text = tr("editor.notes.rest")
	%RestQuick.tooltip_text = "%s (R)" % tr("editor.layout.insert_rest")
	%TieQuick.text = tr("editor.lines.tie")
	%TieQuick.tooltip_text = "%s (T)" % tr("editor.lines.tie_hint")
	%SlurQuick.text = tr("editor.lines.slur")
	%SlurQuick.tooltip_text = "%s (S)" % tr("editor.lines.slur_hint")
	%ChordEntry.text = tr("editor.chord.entry")
	%ChordEntry.tooltip_text = "%s (%sK)" % [%ChordEntry.text, "⌘" if OS.has_feature("macos") else "Ctrl+"]
	%ChangeString.text = tr("editor.fingering.change_string")
	%ChangeString.tooltip_text = tr("editor.fingering.change_string_hint")
	%RepeatEntry.text = tr("editor.repeat.title")
	%EighthTriplet.text = tr("editor.notes.triplet")
	%TupletGroup.text = tr("editor.tuplets.ratio")
	%TupletGroup.tooltip_text = tr("editor.tuplets.tooltip")
	%HarmonyHeading.text = tr("editor.chord.symbol")
	%HarmonyName.placeholder_text = tr("editor.chord.symbol_example")
	%SetHarmony.text = tr("editor.chord.label_only")
	%ChordEditorHeading.text = tr("editor.chord.frets")
	%ApplyChord.text = tr("editor.chord.apply")
	%ApplyChord.tooltip_text = tr("editor.chord.apply_help")
	_track_title.placeholder_text = tr("editor.workbench.untitled") if _creating else ""
	_refresh_title_tooltip()
	_refresh_key_choices()
	_refresh_strum_choices()
	_refresh_tuning_summary()
	_refresh_chord_editor()
	if _creating: _refresh_preview()
	_draft_track_name.placeholder_text = tr("editor.notes.track_name")
	%TrackHeading.text = tr("editor.layout.track")
	%NoteHeading.text = tr("editor.notes.title")
	%NoteHeading.mouse_filter = Control.MOUSE_FILTER_PASS
	var file_modifier := "⌘" if OS.has_feature("macos") else "Ctrl+"
	_refresh_entry_button()
	%Dotted.tooltip_text = "%s (.)" % tr("editor.notes.dotted")
	for index in _duration_buttons.size():
		var label := tr(NOTE_LENGTHS[DURATION_TOOLS[index]])
		_duration_buttons[index].accessibility_name = label
		_duration_buttons[index].tooltip_text = "%s (Shift+%d)" % [label, index + 1]
	var octave_shortcut := _octave_shortcut_hint()
	%NoteHeading.tooltip_text = "← / →  %s\n↑ / ↓  %s\n%s\n%s← / %s→  %s\n%sG  %s" % [
		tr("editor.shortcuts.adjacent_notes"), tr("editor.shortcuts.chord_tones"),
		octave_shortcut, file_modifier, file_modifier, tr("editor.shortcuts.adjacent_measures"), file_modifier, tr("editor.goto_measure")]
	%PitchLabel.text = tr("editor.notes.pitch")
	_pitch.tooltip_text = "%s (%s ↑ / ↓)\n%s" % [%PitchLabel.text, "⌥" if OS.has_feature("macos") else "Alt+", octave_shortcut]
	%LengthLabel.text = tr("editor.notes.length")
	_length.tooltip_text = "%s (+ / −)" % %LengthLabel.text
	%TechniqueLabel.text = tr("editor.layout.technique")
	%ChordLabel.text = tr("editor.layout.chord_tones")
	%InspectorToggle.text = tr("editor.layout.tools")
	%Undo.text = tr("editor.layout.undo")
	%Redo.text = tr("editor.layout.redo")
	%AddTrack.tooltip_text = tr("editor.notes.add_track")
	%DeleteTrack.tooltip_text = tr("editor.notes.remove_track")
	%Add.text = tr("editor.layout.add_note")
	%Add.tooltip_text = tr("editor.notes.insert")
	%AddRest.text = tr("editor.notes.rest")
	%AddRest.tooltip_text = "%s (R)" % tr("editor.layout.insert_rest")
	%Delete.tooltip_text = tr("editor.notes.remove")
	%AddTone.tooltip_text = tr("editor.notes.add_tone")
	%DeleteTone.tooltip_text = tr("editor.notes.remove_tone")
	for button: Button in [%AddTrack, %DeleteTrack, %AddTone, %DeleteTone, %Delete, %AddRest]:
		button.accessibility_name = button.tooltip_text
	%Save.text = tr("保存")
	_picker.title = tr("保存")
	_discard.title = tr("editor.notes.discard")
	_discard.dialog_text = _discard.title
	_discard.ok_button_text = tr("midi.fingering.discard")
	_discard.cancel_button_text = tr("取消")
	_refresh_actions()
	_set_status(_status_key)


func _pitch_choices(selected: int) -> void:
	_pitch.clear()
	var spellings := _selection_spellings()
	if _creating and (_selected < 0 or _selected >= _draft.size() or _draft_pitches(_draft[_selected]).size() <= 1): _append_pitch(-1, spellings)
	var allowed := _draft_pitch_range() if _creating else Vector2i(0, 127)
	if selected >= 0 and selected < allowed.x: _append_pitch(selected, spellings)
	for pitch in range(allowed.x, allowed.y + 1): _append_pitch(pitch, spellings)
	if selected > allowed.y: _append_pitch(selected, spellings)
	for index in _pitch.item_count:
		if int(_pitch.get_item_metadata(index)) == selected:
			_pitch.select(index)
			return


func _append_empty_track() -> void:
	var notes: Array[Dictionary] = []
	var extra: Array = []
	for voice in range(1, VoicePaper.MAX_VOICES):
		var rows: Array[Dictionary] = []
		extra.append(rows)
	_draft_tracks.append({"instrument": "guitar", "notes": notes, "extra_voices": extra})
	_draft_history.append(EditHistory.Stack.new())


func _refresh_draft_tracks() -> void:
	_draft_track_picker.clear()
	for index in _draft_tracks.size():
		var track: Dictionary = _draft_tracks[index]
		var title := _draft_track_title(track)
		_draft_track_picker.add_item(title if _draft_tracks.size() == 1 else "%s · %s" % [index + 1, title])
	if not _draft_tracks.is_empty():
		_draft_track_picker.select(_draft_track_index)
		_draft_track_picker.tooltip_text = _draft_track_title(_draft_tracks[_draft_track_index])
	draft_document_changed.emit()


func _choose_draft_voice(index: int) -> void:
	if not _creating or index == _draft_voice or index not in range(VoicePaper.MAX_VOICES): return
	_cancel_slur()
	_hide_fret_entry()
	if not _lifted_note.is_empty(): _set_note_entry(false)
	%ChangeString.set_pressed_no_signal(false)
	_selected = -1
	_tone_index = 0
	_range_anchor = -1
	_insert_at_beat = -1.0
	_draft_voice = index
	%DraftVoice.select(index)
	_draft = VoicePaper.lanes(_draft_tracks[_draft_track_index])[index]
	_refresh_chord_editor()
	_pitch_choices(DEFAULT_PITCHES[_instrument.selected])
	_refresh_preview()
	_refresh_actions()
	_preview.grab_focus()


func _select_draft_track(index: int) -> void:
	_hide_fret_entry()
	if not _lifted_note.is_empty(): _set_note_entry(false)
	_typing_track_name = false
	_range_anchor = -1
	_cancel_slur()
	_insert_at_beat = -1.0
	%ChangeString.set_pressed_no_signal(false)
	_draft_track_index = index
	var track: Dictionary = _draft_tracks[index]
	_draft_voice = 0
	%DraftVoice.select(0)
	_draft = track.notes
	_set_status("")
	_draft_track_picker.tooltip_text = _draft_track_title(track)
	var instrument_index := INSTRUMENTS.find(track.instrument)
	_instrument.select(instrument_index)
	_draft_track_name.text = str(track.get("name", ""))
	_selected = -1
	_tone_index = 0
	_refresh_tuning()
	_pitch_choices(DEFAULT_PITCHES[instrument_index])
	_refresh_preview()
	_refresh_actions()
	draft_document_changed.emit()
	audition_source_changed.emit()


func _draft_track_title(track: Dictionary) -> String:
	var name := str(track.get("name", "")).strip_edges()
	return tr(INSTRUMENT_LABELS[INSTRUMENTS.find(track.instrument)]) if name.is_empty() else name


func _rename_draft_track(value: String) -> void:
	if not _creating or _draft_tracks.is_empty(): return
	var before := str(_draft_tracks[_draft_track_index].get("name", ""))
	if before == value: return
	_draft_history[_draft_track_index].record_name(before, value, _typing_track_name)
	_typing_track_name = _draft_track_name.has_focus()
	_apply_draft_track_name(value)


func _apply_draft_track_name(value: String) -> void:
	_draft_tracks[_draft_track_index]["name"] = value
	if _draft_track_name.text != value: _draft_track_name.text = value
	_refresh_draft_tracks()
	_draft_header_changed()
	_refresh_history_controls()
	audition_source_changed.emit()


func _add_draft_track() -> void:
	_append_empty_track()
	_dirty = true
	_draft_track_index = _draft_tracks.size() - 1
	_refresh_draft_tracks()
	_select_draft_track(_draft_track_index)


func _append_draft_copy(track: Dictionary, history: EditHistory.Stack) -> void:
	_draft_tracks.append(track)
	_draft_history.append(history)
	_dirty = true
	_draft_track_index = _draft_tracks.size() - 1
	_refresh_draft_tracks()
	_select_draft_track(_draft_track_index)


func _delete_draft_track() -> void:
	if _draft_tracks.size() < 2: return
	var index := _draft_track_index
	var action := {"deleted_track": _draft_tracks[index], "detached_history": _draft_history[index],
		"after_neighbor": index == _draft_tracks.size() - 1, "labels": {}}
	var key := "gp-track-%d" % index
	for field: String in ["track_translations", "notation_occurrences"]:
		if _draft_metadata.get(field, {}).has(key): action.labels[field] = _draft_metadata[field][key]
	_remove_draft_track()
	_draft_history[_draft_track_index].record(action)
	_refresh_history_controls()


func _remove_draft_track() -> void:
	var previous := range(_draft_tracks.size())
	var next := previous.duplicate()
	next.remove_at(_draft_track_index)
	_draft_metadata = ExtParts.remap_track_metadata(_draft_metadata, previous, next)
	_draft_tracks.remove_at(_draft_track_index)
	_draft_history.remove_at(_draft_track_index)
	_dirty = true
	_draft_track_index = mini(_draft_track_index, _draft_tracks.size() - 1)
	_refresh_draft_tracks()
	_select_draft_track(_draft_track_index)


func _change_instrument(index: int) -> void:
	if not _creating: return
	var track: Dictionary = _draft_tracks[_draft_track_index]
	var previous_instrument: String = track.instrument
	var previous_tuning: Array = track.get("tuning", [])
	track["instrument"] = INSTRUMENTS[index]
	track.erase("tuning")
	if not VoicePaper.lanes(track).all(func(lane: Array) -> bool: return lane.all(_event_fits_track)):
		track["instrument"] = previous_instrument
		if not previous_tuning.is_empty(): track["tuning"] = previous_tuning
		_instrument.select(INSTRUMENTS.find(previous_instrument))
		_set_status("editor.notes.chord_unplayable")
		return
	_refresh_tuning()
	_refresh_draft_tracks()
	_pitch_choices(_selected_pitch() if _selected >= 0 else DEFAULT_PITCHES[index])
	_draft_header_changed()


func _standard_tuning() -> Array:
	return Midi.OPEN_STRINGS if _instrument.selected == 0 else (BASS_TUNING if _instrument.selected == 1 else [])


func _current_tuning() -> Array:
	if not _creating or _draft_tracks.is_empty(): return []
	return _draft_tracks[_draft_track_index].get("tuning", _standard_tuning())


func _refresh_key_choices() -> void:
	var index := C_MAJOR_INDEX if _key.item_count == 0 else _key.selected
	_key.clear()
	for minor: bool in [false, true]:
		var names: Array = ScorePaper.LA_NAMES if minor else ScorePaper.DO_NAMES
		for name: String in names: _key.add_item(Locale.message("editor.notes.key_minor" if minor else "editor.notes.key_major", {"note": name}))
	_key.add_item("—")
	_key.select(clampi(index, 0, _key.item_count - 1))
	_key.tooltip_text = tr("editor.notes.key")


func _draft_key_signature() -> Dictionary:
	return {"key_fifths": _key.selected % KEY_COUNT_PER_MODE - C_MAJOR_INDEX,
		"key_mode": "minor" if _key.selected >= KEY_COUNT_PER_MODE else "major"}


func _refresh_loaded_score_setup() -> void:
	_track_title.text = str(_song.get("title", ""))
	_track_title.placeholder_text = ""
	_tempo.set_value_no_signal(float(_track.get("bpm", 120.0)))
	var bars: Array = _track.get("score_bars", [])
	var bar: Dictionary = bars[0] if not bars.is_empty() else {}
	var meter := Vector2i(int(bar.get("numerator", 0)), int(bar.get("denominator", 0)))
	var index := METERS.find(meter)
	while _meter.item_count > METERS.size(): _meter.remove_item(_meter.item_count - 1)
	if index < 0:
		_meter.add_item("%d/%d" % [meter.x, meter.y] if meter.y > 0 else "—")
		index = _meter.item_count - 1
	_meter.select(index)
	var full_length := 4.0 * meter.x / maxi(meter.y, 1)
	var first_length := float(bar.get("length_beats", full_length))
	%Pickup.max_value = maxf(0.0, full_length - %Pickup.step)
	%Pickup.set_value_no_signal(first_length if bar.get("pickup", false) else 0.0)
	var key_index := int(bar.get("key_fifths", -KEY_COUNT_PER_MODE)) + C_MAJOR_INDEX
	var minor_offset := KEY_COUNT_PER_MODE if bar.get("key_mode") == "minor" else 0
	_key.select(key_index + minor_offset if key_index in range(KEY_COUNT_PER_MODE) else _key.item_count - 1)
	_refresh_loaded_format()
	_refresh_tuning_summary()


func _refresh_loaded_format() -> void:
	var extension := _save_path.get_extension().to_lower()
	_format.select(-1)
	if extension == "gp":
		var version := str(_source.get("_index", {}).get("version", "")).get_slice(".", 0)
		_format.text = "Guitar Pro" if version.is_empty() else "Guitar Pro " + version
		return
	if extension in ["gp3", "gp4", "gp5", "gpx"]:
		_format.text = "Guitar Pro " + ("6" if extension == "gpx" else extension.substr(2))
		return
	if extension == "xml": extension = "musicxml"
	if extension == "midi": extension = "mid"
	for format_index: int in _format.item_count:
		if _format.get_item_metadata(format_index) == extension:
			_format.select(format_index)
			break


func _refresh_tuning_summary() -> void:
	var tuning := _editing_tuning()
	var labels := PackedStringArray()
	for pitch: int in tuning: labels.append(ScorePaper.TONES[posmod(pitch, 12)])
	var caption := tr("editor.notes.tuning")
	%TuningQuick.text = "%s · %s" % [caption, " ".join(labels)] if not labels.is_empty() else "%s · —" % caption
	var standard := tuning == _standard_tuning() if _creating else tuning in [Midi.OPEN_STRINGS, BASS_TUNING]
	%TuningQuick.tooltip_text = tr("editor.notes.standard_tuning") if standard and not tuning.is_empty() else caption
	if _creating and not tuning.is_empty(): %TuningQuick.tooltip_text += "\n" + tr("editor.notes.tuning_hint")


func _focus_inspector(field: Control, focus: Control) -> void:
	%InspectorToggle.button_pressed = true
	%InspectorScroll.ensure_control_visible.call_deferred(field)
	focus.grab_focus()


func _focus_tuning() -> void:
	if _creating and not _current_tuning().is_empty():
		_focus_inspector(%TuningLabel, _tuning_field)
		_tuning_field.select_all()


func _restore_standard_tuning() -> void:
	var names := PackedStringArray()
	var note_names := MusicDisplay.new()
	note_names.accidentals = "ascii"
	for pitch: int in _standard_tuning(): names.append(note_names.pitch(pitch))
	_tuning_field.text = " ".join(names)
	_apply_tuning()


func _refresh_strum_choices() -> void:
	var selection := maxi(0, _strum.selected)
	_strum.clear()
	for choice: Array in [["editor.chord.simultaneous", ""], ["editor.chord.down", "down"], ["editor.chord.up", "up"]]:
		_strum.add_item(tr(choice[0]))
		_strum.set_item_metadata(_strum.item_count - 1, choice[1])
	_strum.select(selection)
	_strum.tooltip_text = tr("editor.chord.strum")


func _focus_chord() -> void:
	_refresh_chord_editor()
	_refresh_actions()
	_focus_inspector(%HarmonyHeading, %HarmonyName if %HarmonyName.editable else %ChordEntry)
	if %ChordEditor.visible: %ChordVoicings.reveal.call_deferred()


func _choose_harmony(index: int) -> void:
	_harmony_choice = index
	_refresh_chord_editor()
	_refresh_actions()


func _select_harmony_mark(key: String) -> void:
	if _worker != null or _document_loading or not _editing_xml_harmony() or not key.begins_with("harmony:"): return
	var fields := key.split(":")
	if fields.size() != 4: return
	var mark := Vector3i(int(fields[1]), int(fields[2]), int(fields[3]))
	if MusicXMLWriter.harmony_choices(_source, _source_track_id(), -1, Vector2i(-1, -1), mark).is_empty(): return
	_selected = -1
	_range_anchor = -1
	_harmony_rest = Vector2i(-1, -1)
	_harmony_mark = mark
	_harmony_choice = -1
	_source_harmony.clear()
	%ChangeString.set_pressed_no_signal(false)
	_refresh_source_paper_selection()
	_focus_chord()


func _submit_harmony(text: String) -> void:
	# Enter on a blank guitar beat keeps the direct chord-entry shortcut.
	if _creating and _selected < 0 and not _current_tuning().is_empty() and not text.strip_edges().is_empty():
		_apply_chord()
	else:
		_set_harmony()


func _set_harmony() -> void:
	if _worker != null or not %HarmonyName.editable: return
	var name_value := (%HarmonyName as LineEdit).text.strip_edges()
	if not name_value.is_empty() and ChordSymbol.parts(name_value) == null:
		_set_status("editor.chord.symbol_invalid")
		return
	if not _creating:
		if _source_harmony.is_empty() or name_value == str(_source_harmony.name): return
		var index := int(_source_rows[_selected].index) if _selected in range(_source_rows.size()) else -1
		_edit_structure("set_harmony", [_source_track_id(), index, _harmony_rest, name_value, _harmony_choice, _harmony_mark])
		_refresh_chord_editor()
		_refresh_actions()
		return
	if _selected not in range(_draft.size()):
		if name_value.is_empty(): return
		# An empty slot needs a silent rhythmic anchor. The draft timeline
		# carries its label onto a note later written at that exact beat.
		var rest := {"midi": -1, "harmony": name_value, "beats": _current_duration()}
		if _insert_at_beat >= 0.0: _place_draft_event(rest, _insert_at_beat)
		else: _insert_event(rest)
		return
	var previous := _draft[_selected]
	var event := previous.duplicate(true)
	if name_value.is_empty(): event.erase("harmony")
	else: event["harmony"] = name_value
	_commit_draft_event(_selected, previous, event, _selected)


func _refresh_chord_editor() -> void:
	var tuning := _current_tuning()
	var event: Dictionary = _draft[_selected] if _creating and _selected in range(_draft.size()) else {}
	%HarmonyName.text = str(event.get("harmony", ""))
	%HarmonyChoice.hide()
	if _editing_xml_harmony():
		var index := int(_source_rows[_selected].index) if _selected in range(_source_rows.size()) else -1
		var choices := MusicXMLWriter.harmony_choices(_source, _source_track_id(), index, _harmony_rest, _harmony_mark)
		if choices.size() > 1:
			%HarmonyChoice.clear()
			for option in choices.size():
				var label := str(choices[option].get("name", ""))
				%HarmonyChoice.add_item("%d · %s" % [option + 1, "—" if label.is_empty() else label])
				%HarmonyChoice.set_item_disabled(option, choices[option].is_empty())
			if _harmony_choice >= choices.size(): _harmony_choice = -1
			%HarmonyChoice.select(_harmony_choice)
			if _harmony_choice < 0: %HarmonyChoice.text = tr("editor.chord.symbol")
			%HarmonyChoice.show()
		else:
			_harmony_choice = -1
		_source_harmony = MusicXMLWriter.harmony_context(_source, _source_track_id(), index, _harmony_rest, _harmony_choice, _harmony_mark)
		%HarmonyName.text = str(_source_harmony.get("name", ""))
	var positions: Array = []
	if not event.is_empty() and not tuning.is_empty():
		var pitches := _draft_pitches(event)
		positions = DraftWriter.draft_fingering(pitches, INSTRUMENTS[_instrument.selected], tuning, event.get("positions", {}))
	for string: int in %ChordFrets.get_child_count():
		var field: LineEdit = %ChordFrets.get_child(string)
		field.visible = string < tuning.size()
		field.text = ""
		if not field.visible: continue
		field.tooltip_text = Locale.message("editor.chord.string", {"string": tuning.size() - string})
		field.accessibility_name = field.tooltip_text
		for position: Vector2i in positions:
			if position.x == string:
				field.text = str(position.y)
				break
	var stroke := str(event.get("strum", ""))
	_strum.select(1 if stroke == "down" else (2 if stroke == "up" else 0))
	%ChordVoicings.refresh(tuning)


func _choose_rhythm_head(index: int) -> void:
	var style: String = RHYTHM_HEADS[index]
	if _creating:
		_next_rhythm_head = style
		if _selected in range(_draft.size()) and int(_draft[_selected].midi) >= 0:
			var previous := _draft[_selected]
			var event := previous.duplicate(true)
			if style.is_empty(): event.erase("rhythm_head")
			else: event.rhythm_head = style
			_commit_draft_event(_selected, previous, event, _selected)
		if not style.is_empty() and _format.get_selected_metadata() not in DraftWriter.XML_FORMATS:
			_set_status("editor.rhythm.musicxml")
	elif _selected in range(_source_rows.size()) and _editing_xml_harmony():
		var row := int(_source_rows[_selected].index)
		if MusicXMLWriter.rhythm_head(_source, row) != style: _edit_structure("set_rhythm_head", [row, style])


func _refresh_rhythm_head(busy: bool, selected: bool) -> void:
	var style := "unsupported"
	if _creating:
		if not selected or int(_draft[_selected].midi) >= 0:
			style = str(_draft[_selected].get("rhythm_head", "")) if selected else _next_rhythm_head
	elif selected and _editing_xml_harmony() and not busy:
		style = MusicXMLWriter.rhythm_head(_source, int(_source_rows[_selected].index))
	%RhythmHead.select(maxi(0, RHYTHM_HEADS.find(style)))
	%RhythmHead.disabled = busy or style == "unsupported"


func _apply_chord(append := false) -> void:
	if not _creating or _document_loading or _worker != null: return
	var tuning := _current_tuning()
	var positions := {}
	var pitches: Array[int] = []
	for string: int in tuning.size():
		var field: LineEdit = %ChordFrets.get_child(string)
		var value := field.text.strip_edges().to_lower()
		if value in ["", "x", "×", "-"]: continue
		if not value.is_valid_int() or int(value) not in range(Midi.MAX_FRET + 1):
			_set_status("editor.chord.invalid")
			return
		var fret := int(value)
		var pitch := int(tuning[string]) + fret
		if positions.has(pitch):
			_set_status("editor.notes.chord_unplayable")
			return
		positions[pitch] = Vector2i(string, fret)
		pitches.append(pitch)
	var symbol := (%HarmonyName as LineEdit).text.strip_edges()
	if not symbol.is_empty() and ChordSymbol.parts(symbol) == null:
		_set_status("editor.chord.symbol_invalid")
		return
	var previous: Dictionary = _draft[_selected] if _selected in range(_draft.size()) else {}
	# Typing a new chord name and appending should not replay the old voicing.
	if append and not symbol.is_empty() and symbol != str(previous.get("harmony", "")) \
			and positions == previous.get("positions", {}) and not %ChordVoicings.has_explicit_grip():
		pitches.clear()
		positions.clear()
	if pitches.is_empty() and tuning == Midi.OPEN_STRINGS and not %ChordVoicings.has_explicit_grip():
		var frets: PackedInt32Array = %ChordVoicings.first_frets(symbol)
		for string: int in frets.size():
			var fret := frets[string]
			var pitch := int(tuning[string]) + fret
			if fret < 0 or positions.has(pitch): continue
			pitches.append(pitch)
			positions[pitch] = Vector2i(string, fret)
	if pitches.size() < 2 or not _usable_chord(pitches, positions):
		_set_status("editor.chord.invalid")
		return
	var event := {"midi": pitches[0], "pitches": pitches, "positions": positions,
		"beats": _current_duration() if append or previous.is_empty() else previous.beats}
	if not symbol.is_empty() and (not append or symbol != str(previous.get("harmony", ""))): event.harmony = symbol
	if not append:
		for field in ["notation_id", "written_lines", "written_beats", "tuplet_stack", "beam_break"]:
			if previous.has(field): event[field] = previous[field]
		event.accidentals = _filter_tone_values(previous.get("accidentals", {}), pitches)
		event.techniques = _filter_tone_values(previous.get("techniques", {}), pitches)
		_keep_guitar_marks(previous, event, pitches)
	var head := str(previous.get("rhythm_head", _next_rhythm_head))
	if not head.is_empty(): event.rhythm_head = head
	var stroke := str(_strum.get_selected_metadata())
	if not stroke.is_empty(): event["strum"] = stroke
	_tone_index = 0
	if previous.is_empty() and _insert_at_beat >= 0.0:
		_place_draft_event(event, _insert_at_beat)
	elif previous.is_empty() or append:
		_insert_event(event)
		if _insert_mode: _insert_at_beat = _next_note_beat()
	else: _commit_draft_event(_selected, previous, event, _selected)
	if not stroke.is_empty() and str(_format.get_selected_metadata()) in ["mid", "midi"]:
		_set_status("editor.notes.strum_midi_unsupported")


func _draft_pitch_range() -> Vector2i:
	var tuning := _current_tuning()
	if tuning.is_empty(): return INSTRUMENT_PITCHES[_instrument.selected]
	return Vector2i(int(tuning.min()), mini(127, int(tuning.max()) + 24))


func _refresh_tuning() -> void:
	var tuning := _current_tuning()
	_tuning_field.visible = not tuning.is_empty()
	%TuningLabel.visible = _tuning_field.visible
	%StandardTuning.visible = _tuning_field.visible
	var names := PackedStringArray()
	var note_names := MusicDisplay.new()
	note_names.accidentals = "ascii"
	for pitch: int in tuning: names.append(note_names.pitch(pitch))
	_tuning_field.text = " ".join(names)
	_refresh_tuning_summary()
	_refresh_chord_editor()


func _apply_tuning() -> bool:
	if not is_inside_tree() or is_queued_for_deletion(): return true
	var tuning := _current_tuning()
	if tuning.is_empty() or _worker != null: return true
	var entered: Array[int] = []
	var tokens := _tuning_field.text.strip_edges().split(" ", false)
	for token: String in tokens:
		var pitch := _parse_tuning_pitch(token)
		if pitch < 0: break
		entered.append(pitch)
	if tokens.size() != tuning.size() or entered.size() != tuning.size():
		_set_status("editor.notes.tuning_invalid")
		_refresh_tuning()
		return false
	if entered == tuning: return true
	for lane: Array in VoicePaper.lanes(_draft_tracks[_draft_track_index]):
		for row: Dictionary in lane:
			var pitches := _draft_pitches(row)
			if pitches.is_empty(): continue
			if DraftWriter.draft_fingering(pitches, INSTRUMENTS[_instrument.selected], entered, row.get("positions", {})).size() != pitches.size():
				_set_status("editor.notes.chord_unplayable")
				_refresh_tuning()
				return false
	_draft_tracks[_draft_track_index]["tuning"] = entered
	_refresh_tuning()
	_pitch_choices(_selected_pitch())
	_dirty = true
	_set_status("")
	audition_source_changed.emit()
	_refresh_preview()
	_refresh_actions()
	return true


static func _parse_tuning_pitch(text: String) -> int:
	if text.length() < 2: return -1
	var letter := text[0].to_upper()
	if not TUNING_LETTERS.has(letter): return -1
	var suffix := text.substr(1)
	var accidental := 0
	match suffix[0]:
		"#", "♯": accidental = 1
		"b", "♭": accidental = -1
	if accidental != 0: suffix = suffix.substr(1)
	if not suffix.is_valid_int() or suffix.length() > 2: return -1
	var pitch := (int(suffix) + 1) * 12 + int(TUNING_LETTERS[letter]) + accidental
	return pitch if pitch >= 12 and pitch <= 127 - Midi.MAX_FRET else -1


func _selection_spellings() -> Array[Vector2i]:
	var fifths := 0
	if _creating and _key.selected >= 0:
		fifths = _editor_paper.key_fifths_at(maxf(0.0, editor_audition_selection_beat())) if not _editor_paper.bars.is_empty() else int(_draft_key_signature().key_fifths)
	elif _selected in range(_source_rows.size()):
		fifths = int(_source_rows[_selected].get("_key_fifths", _editor_paper.key_fifths_at(editor_audition_selection_beat())))
	var spellings := PitchSpelling.pitch_classes(fifths)
	if _creating and _selected in range(_draft.size()):
		var row: Dictionary = _draft[_selected]
		var symbol := str(row.get("harmony", ""))
		if symbol.is_empty() and row.get("pitches", []).size() > 1:
			symbol = ChordShapes.spelling_symbols(_draft).get(_selected, "")
		var signs := ChordShapes.written_spellings(symbol, _draft_pitches(row), row.get("accidentals", {}), fifths)
		for pitch: int in signs: spellings[posmod(pitch, 12)] = signs[pitch]
	return spellings


func _append_pitch(pitch: int, spellings: Array[Vector2i]) -> void:
	var label := tr("editor.notes.rest")
	if pitch >= 0:
		label = _display.spelling(PitchSpelling.name_with_octave(pitch, spellings[pitch % 12]))
		if not _creating and _song.get("format") == "musicxml" and _selected in range(_source_rows.size()):
			var source: Dictionary = _source_rows[_selected]
			if source.midi == pitch: label = _display.spelling(str(source.pitch))
	_pitch.add_item(label)
	_pitch.set_item_metadata(_pitch.item_count - 1, pitch)


func _selected_pitch() -> int:
	return int(_pitch.get_selected_metadata()) if _pitch.selected >= 0 else 64


func _rows() -> Array:
	return _draft if _creating else _source_rows


func _select_source_rows() -> void:
	var part_id := str(_track.get("id", ""))
	if _song.get("format", "") == "musicxml":
		var parts: PackedStringArray = _source.get("parts", PackedStringArray())
		var index := int(_track.get("source_track_index", -1))
		part_id = str(_track.get("editor_source_part_id", ""))
		if part_id.is_empty() and index >= 0 and index < parts.size(): part_id = parts[index]
	_source_rows = _source.get("notes", []).filter(func(note: Dictionary) -> bool:
		return part_id.is_empty() or note.get("part_id", "") == part_id)
	_midi_rows_by_id.clear()
	if _edits_midi_paper():
		for index in _source_rows.size(): _midi_rows_by_id[int(_source_rows[index].source_note_id)] = index
	else: _rebuild_source_paper()


func _rebuild_source_paper() -> void:
	if _creating or _edits_midi_paper(): return
	var format := str(_song.get("format", ""))
	var snapshot: PackedByteArray = _source.get("_input" if format == "musicxml" else "_source", PackedByteArray())
	var parts: PackedStringArray = _source.get("parts", PackedStringArray())
	var part_id := str(_track.get("editor_source_part_id", ""))
	var known_part := format == "guitar_pro" or (format == "musicxml" and not part_id.is_empty() and parts.has(part_id))
	_source_paper = {"heads": {}, "rows": {}, "beats": {}}
	if known_part and not snapshot.is_empty():
		_source_paper = PaperSource.match_notes(_song, _track, _source_rows, Revision.digest(snapshot))
	_editor_paper.restrict_selection_to(_source_paper.heads, true)
	_refresh_source_paper_selection()


func _select_note(index: int, tone_index := 0, extend := false, whole_bars := false) -> void:
	var rows := _rows()
	if index < 0 or index >= rows.size(): return
	_whole_bar_selection = whole_bars
	if extend and _range_anchor < 0: _range_anchor = _selected
	if not extend: _range_anchor = -1
	%ChangeString.set_pressed_no_signal(false)
	_selected = index
	_harmony_rest = Vector2i(-1, -1)
	_harmony_mark = Vector3i(-1, -1, -1)
	_harmony_choice = -1
	_source_harmony.clear()
	_tone_index = tone_index
	_insert_at_beat = -1.0
	var note: Dictionary = rows[index]
	_populating = true
	_pitch_choices(int(note.midi))
	if _creating and not _insert_mode: _length.select(BEATS.find(float(note.get("written_beats", note.beats))))
	_populating = false
	if _creating:
		_refresh_tones()
		_refresh_draft_paper_selection()
	else:
		_refresh_source_paper_selection()
		if %Inspector.visible: _refresh_chord_editor()
	_refresh_actions()


func _choose_duration(length_index: int) -> void:
	var beats: float = BEATS[length_index]
	_length.select(length_index)
	if _selected >= 0 and not _insert_mode:
		if _creating:
			var bounds := _draft_selection()
			for index in range(bounds.x, bounds.y + 1):
				if _draft[index].has("tuplet_stack"):
					_set_status("editor.tuplets.duration")
					_refresh_duration_buttons()
					return
			if bounds.x == bounds.y:
				var event := _draft[_selected].duplicate(true)
				event.beats = beats
				_commit_draft_event(_selected, _draft[_selected], event, _selected)
			else:
				var changed := _draft.duplicate(true)
				for index in range(bounds.x, bounds.y + 1): changed[index].beats = beats
				_commit_draft_rows(changed, _selected, _range_anchor)
		else:
			if _range_anchor >= 0 and _range_anchor != _selected: _edit_source_range(&"set_duration", beats)
			else: _edit_structure("set_duration", [int(_source_rows[_selected].index), beats])
	_refresh_duration_buttons()


func _toggle_dotted() -> void:
	var duration := _current_duration()
	var dotted := _is_dotted(duration)
	var index := BEATS.find(duration / 1.5 if dotted else duration * 1.5)
	if index >= 0: _choose_duration(index)
	else: _refresh_duration_buttons()


func _toggle_triplet() -> void:
	var duration := BEATS.find(_current_duration())
	var regular: Variant = TRIPLET_DURATION.find_key(duration)
	_choose_duration(int(regular) if regular != null else int(TRIPLET_DURATION.get(duration, 12)))


func _open_tuplet() -> void:
	if not _creating:
		var bounds := _source_tuplet_bounds()
		if bounds.x < 0: return
		var context: Dictionary = _writer.tuplet_context(_source, bounds.x, bounds.y)
		if not context.get("available", false):
			_set_status("editor.tuplets.selection")
			return
		_tuplet_dialog.present(int(context.count), false)
		return
	var bounds := _draft_selection()
	if not _creating or bounds.x < 0: return
	var ratio := Tuplets.selected_ratio(_draft, bounds)
	if ratio == Vector2i.ZERO and bounds.y - bounds.x + 1 > Tuplets.MAX_NUMBER: return
	_set_note_entry(false)
	_tuplet_dialog.present(bounds.y - bounds.x + 1, _draft[_selected].has("tuplet_stack"), ratio)


func _apply_tuplet(actual: int, normal: int) -> void:
	if not _creating:
		var source_bounds := _source_tuplet_bounds()
		if source_bounds.x >= 0:
			_start_job("repeats", _stage_source_tuplet.bind(_writer, _source.duplicate(true), source_bounds, actual, normal))
		return
	var bounds := _draft_selection()
	if not _creating or bounds.x < 0: return
	var id := Time.get_ticks_usec()
	var changes_ratio := Tuplets.selected_ratio(_draft, bounds) != Vector2i.ZERO
	var rows: Array[Dictionary]
	if changes_ratio: rows = Tuplets.change_ratio(_draft, bounds, actual, normal)
	elif bounds.x == bounds.y:
		var source := _draft.duplicate(true)
		Phrase.split_boundary(source, bounds.x + 1)
		rows = Tuplets.subdivide(source, bounds.x, actual, normal, id)
	else: rows = Tuplets.group(_draft, bounds, actual, normal, id)
	if rows.is_empty() or not _tuplets_fit_measures(rows):
		_set_status("editor.tuplets.invalid")
		return
	_commit_draft_rows(rows, bounds.x, bounds.y if changes_ratio else bounds.x + actual - 1)
	_set_status("")


func _source_tuplet_bounds() -> Vector2i:
	if _writer == null or not _writer.has_method("tuplet_context"): return Vector2i(-1, -1)
	var rows := _source_range_rows()
	if rows.size() < 2: return Vector2i(-1, -1)
	var first := int(_source_rows[rows[0]].index)
	var last := int(_source_rows[rows[-1]].index)
	return Vector2i(mini(first, last), maxi(first, last))


static func _stage_source_tuplet(writer: GDScript, document: Dictionary, bounds: Vector2i, actual: int, normal: int) -> Dictionary:
	var result: Dictionary = writer.set_tuplet(document, bounds.x, bounds.y, actual, normal)
	if result.ok: result.document = document
	return result


func _remove_tuplet() -> void:
	var rows := Tuplets.remove(_draft, _selected)
	if not rows.is_empty(): _commit_draft_rows(rows, _selected)


func _tuplets_fit_measures(rows: Array[Dictionary], check_quick_groups := false) -> bool:
	var total := 0.0
	var scale := 1
	for row: Dictionary in rows:
		total += float(row.beats)
		if not row.has("tuplet_stack"): continue
		var fraction := Tuplets.fraction(row)
		if fraction.y <= 0: return false
		scale = Tuplets.common_scale(scale, fraction.y)
		if scale > Tuplets.MAX_SCALE: return false
	var division := Tuplets.GRID * scale
	var measures := _draft_measures(total)
	if measures.is_empty(): return false
	for measure: Dictionary in measures:
		measure.start_units = roundi(float(measure.start) * division)
		measure.width_units = roundi(float(measure.width) * division)
	var timed := rows.duplicate(true)
	for row: Dictionary in timed: row.units = roundi(float(row.beats) * division)
	if not Tuplets.mark_lane(timed, measures, scale): return false
	# An unfinished quick triplet may still be completed by duplicating its first note.
	if check_quick_groups and not DraftWriter._group_triplets(timed, {"measures": measures, "scale": scale}):
		var previous := _draft.duplicate(true)
		for row: Dictionary in previous: row.units = roundi(float(row.beats) * division)
		return not DraftWriter._group_triplets(previous, {"measures": measures, "scale": scale})
	return true


static func _is_dotted(duration: float) -> bool:
	return DURATION_TOOLS.any(func(index: int) -> bool: return is_equal_approx(duration, float(BEATS[index]) * 1.5))


func _current_duration() -> float:
	if _selected < 0 or _insert_mode: return float(BEATS[maxi(0, _length.selected)])
	if _creating and _draft[_selected].has("written_beats"): return float(_draft[_selected].written_beats)
	if not _creating and _writer == GuitarProWriter and _source_rows[_selected].has("written_beats"):
		return float(_source_rows[_selected].written_beats)
	return _selected_duration()


func _selected_duration() -> float:
	return _row_duration(_selected)


func _row_duration(row_index: int) -> float:
	if _creating: return float(_draft[row_index].beats)
	var row: Dictionary = _source_rows[row_index]
	var index := int(_visible_source_paper().rows.get(row_index, -1))
	var paper_track: Dictionary = _edited_paper.get("track", _track)
	if _edits_midi_paper():
		index = int(_midi_paper_indices.get(int(row.source_note_id), -1))
		paper_track = _midi_preview
	var notes: Array = paper_track.get("score_notes", paper_track.get("notes", []))
	var projected := float(notes[index].get("duration_beats", 0.0)) if index >= 0 and index < notes.size() else 0.0
	return float(row.get("duration_beats", row.get("beats", projected)))


func _refresh_duration_buttons() -> void:
	var duration := _current_duration()
	if not _lifted_note.is_empty():
		# The printed head carries its actual notated length, including in
		# imported scores whose editable row has no standalone duration.
		duration = float(_lifted_note.get("duration_beats", duration))
	var entering := (_insert_mode or not _lifted_note.is_empty()) and not _document_loading and _worker == null
	var voice := _draft_voice if _creating else -1
	if entering and not _creating and _writer == GuitarProWriter:
		voice = _source_rows[_selected].paper_address.z if _selected in range(_source_rows.size()) else 0
	_editor_paper.set_entry_voice(voice)
	_editor_paper.set_entry_cursor(duration if entering else 0.0, _lifted_note)
	var triplet := BEATS.find(duration) in TRIPLET_DURATION.values()
	%EighthTriplet.set_pressed_no_signal(triplet)
	%EighthTriplet.visible = _creating
	%EighthTriplet.disabled = _document_loading or _worker != null
	var source_tuplets := _writer != null and _writer.has_method("tuplet_context")
	%TupletGroup.visible = _creating or source_tuplets
	var bounds := _draft_selection() if _creating else Vector2i(-1, -1)
	var tuplet_selected := (_selected >= 0 and (bounds.y - bounds.x + 1 <= Tuplets.MAX_NUMBER \
			or Tuplets.selected_ratio(_draft, bounds) != Vector2i.ZERO)) \
		if _creating else (source_tuplets and _range_anchor >= 0 and _range_anchor != _selected and _selected >= 0)
	%TupletGroup.disabled = _document_loading or _worker != null or not tuplet_selected
	%EighthTriplet.tooltip_text = tr("editor.notes.triplet_tooltip")
	%Dotted.set_pressed_no_signal(_is_dotted(duration))
	var legacy_duration := not _creating and _writer == LegacyGuitarProWriter
	var choices: Array = _source_rows[_selected].get("duration_values", []) if legacy_duration and _selected in range(_source_rows.size()) else []
	var dot_duration := duration / 1.5 if _is_dotted(duration) else duration * 1.5
	%Dotted.disabled = triplet or _document_loading or _worker != null or (not _creating and not _source.get("ok", false)) \
		or (legacy_duration and not entering and dot_duration not in choices)
	for index in _duration_buttons.size():
		var button := _duration_buttons[index]
		var uses_base := is_equal_approx(duration, BEATS[DURATION_TOOLS[index]]) \
			or is_equal_approx(duration, float(BEATS[DURATION_TOOLS[index]]) * 1.5)
		button.set_pressed_no_signal(uses_base or (triplet and TRIPLET_DURATION.get(DURATION_TOOLS[index], -1) == BEATS.find(duration)))
		button.disabled = _document_loading or _worker != null or (not _creating and not _source.get("ok", false)) \
			or (legacy_duration and not entering and not uses_base and float(BEATS[DURATION_TOOLS[index]]) not in choices)


func _set_note_entry(entering: bool) -> void:
	# On leaving step entry the inspector again belongs to the selected note.
	if _insert_mode and not entering and _selected in range(_rows().size()):
		var length_index := BEATS.find(_selected_duration())
		if length_index >= 0: _length.select(length_index)
	if entering and not _insert_mode:
		_clear_marked_bars()
		# A written rest is a slot to fill. A pitched event advances to its end.
		# A blank-paper click already chose the position, so retain it on entry.
		if _creating and _selected in range(_draft.size()):
			_insert_at_beat = _draft_beat(_selected) if _draft[_selected].midi < 0 else _next_note_beat()
		elif _creating and _insert_at_beat < 0.0: _insert_at_beat = 0.0
		_cancel_slur()
		%ChangeString.button_pressed = false
	_insert_mode = entering
	_lifted_note.clear()
	%InsertNote.set_pressed_no_signal(entering)
	_refresh_entry_button()
	if _creating and _draft.is_empty() and _status_key.is_empty(): _set_status("")
	_preview.set_editor_surface_input(true)
	_refresh_duration_buttons()
	if entering: _preview.grab_focus()


func _refresh_entry_button() -> void:
	var button: Button = %InsertNote
	var idle := tr("editor.notes.note_entry")
	var active := tr("editor.notes.entry_active")
	button.text = active if _insert_mode else idle
	button.tooltip_text = "%s (N)\n%s\n%s" % [button.text, tr("editor.notes.note_entry_help"), _octave_shortcut_hint()]
	if _creating and _instrument.selected != 3: button.tooltip_text += "\n" + tr("editor.chord.stack_hint")
	_reserve_button_text(button, idle, active)


func _reserve_button_text(button: Button, idle: String, active: String) -> void:
	var font := button.get_theme_font("font")
	var font_size := button.get_theme_font_size("font_size")
	var text_width := maxf(font.get_string_size(idle, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size).x,
		font.get_string_size(active, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size).x)
	button.custom_minimum_size.x = ceilf(text_width + button.get_theme_stylebox("normal").get_minimum_size().x)


func _octave_shortcut_hint() -> String:
	var shortcut := "⌘↑ / ⌘↓" if OS.has_feature("macos") else "Ctrl+↑ / Ctrl+↓"
	return "%s  %s" % [shortcut, tr("editor.shortcuts.shift_octave")]


func cancel_surface_action() -> bool:
	if _preview.cancel_loop_drag(): return true
	if _bar_pivot >= 0:
		_select_blank_beat(_bar_pivot, 0.0)
		return true
	if %SlurQuick.button_pressed:
		_cancel_slur()
		_set_status("")
		return true
	if %ChangeString.button_pressed:
		%ChangeString.button_pressed = false
		_preview.grab_focus()
		return true
	if _fret_entry.visible:
		_hide_fret_entry()
		_preview.grab_focus()
		return true
	if not _lifted_note.is_empty() or _insert_mode:
		_set_note_entry(false)
		_set_status("")
		return true
	if %Inspector.visible:
		%InspectorToggle.button_pressed = false
		_preview.grab_focus()
		return true
	return false


func _on_surface_action(action: String, target: Dictionary) -> void:
	if _document_loading or _worker != null or (not _creating and not _source.get("ok", false)): return
	if _paper_pending:
		# Note IDs can shift before the paper redraws. An empty slot is addressed
		# by written beat (and string on TAB), directly in the working score.
		var empty_slot := int(target.get("head", -1)) < 0 and _lifted_note.is_empty()
		if not empty_slot or not (action == "place_tab" or (action == "place_staff" and _insert_mode)): return
	match action:
		"edit_tab", "pick_staff":
			if not _select_paper_note(int(target.head)): return
			if _selected < 0 or (not _creating and not _source_rows[_selected].get("editable", false)): return
			if action == "edit_tab": _open_fret_entry(target)
			else:
				_set_note_entry(false)
				_lifted_note = target.duplicate()
				_preview.set_editor_surface_input(true, true)
				_refresh_duration_buttons()
				_set_status("editor.notes.place_pitch")
		"place_staff":
			if not _lifted_note.is_empty(): _place_lifted_note(target)
			elif _insert_mode: _insert_at(int(target.midi), _surface_beat(target))
			elif _creating and _select_written_rest(target.bar, target.beat): return
			elif _editing_xml_harmony(): _select_harmony_rest(target)
			else: _select_blank_beat(target.bar, target.beat)
		"place_tab":
			if _writer == GuitarProWriter and not _creating and not _insert_mode and not _gp_measures.is_empty():
				_select_blank_beat(target.bar, target.beat)
				return
			if _lifted_note.is_empty(): _open_fret_entry(target)


func _editing_xml_harmony() -> bool:
	return not _creating and _song.get("format") == "musicxml" and _source.get("ok", false)


func _draft_beat(index: int) -> float:
	var beat := 0.0
	for i in index: beat += float(_draft[i].beats)
	return beat


func _draft_rest_index(bar: int, local_beat: float) -> int:
	if not _creating: return -1
	var at: float = _editor_paper.bar_start_beat(bar) + local_beat
	var end := 0.0
	for i in _draft.size():
		end += float(_draft[i].beats)
		if at < end - 0.00001: return i if int(_draft[i].midi) < 0 else -1
	return -1


func _select_written_rest(bar: int, local_beat: float, extend := false, preserve_range := false) -> bool:
	if _paper_pending or _worker != null or %SlurQuick.button_pressed: return false
	var index := _draft_rest_index(bar, local_beat)
	if index < 0: return false
	var bounds := _draft_selection()
	if preserve_range and index >= bounds.x and index <= bounds.y: return true
	if _insert_mode: _set_note_entry(false)
	_select_note(index, 0, extend)
	_preview.grab_focus()
	return true


func _step_to_rest(direction: int, extend: bool) -> bool:
	if not _creating or _selected < 0 or _worker != null or %SlurQuick.button_pressed: return false
	var next := _selected + direction
	if next not in range(_draft.size()) or int(_draft[next].midi) >= 0: return false
	if _insert_mode: _set_note_entry(false)
	_select_note(next, 0, extend)
	_preview.reveal_editor_entry(editor_audition_selection_beat())
	return true


func _select_harmony_rest(target: Dictionary) -> void:
	_selected = -1
	_range_anchor = -1
	_harmony_rest = Vector2i(-1, -1)
	_harmony_mark = Vector3i(-1, -1, -1)
	_harmony_choice = -1
	_source_harmony.clear()
	_insert_at_beat = -1.0
	var bar: Dictionary = _editor_paper.bars[int(target.bar)]
	# Clicks are continuous paper positions; a rest occupies its full written duration.
	for event: Dictionary in bar.events:
		var local := float(target.beat) - float(event.beat)
		if event.notes.is_empty() and local >= -0.03125 and local < float(event.duration_beats):
			_harmony_rest = Vector2i(int(target.bar), roundi(float(event.beat) * 960))
			_insert_at_beat = _editor_paper.bar_start_beat(target.bar) + float(event.beat)
			break
	_refresh_source_paper_selection()
	if %Inspector.visible: _refresh_chord_editor()
	_refresh_actions()


func _open_fret_entry(target: Dictionary) -> void:
	var tuning := _editing_tuning()
	if int(target.string) not in range(tuning.size()): return
	_fret_target = target.duplicate()
	_fret_entry.text = str(target.fret) if int(target.fret) >= 0 else ""
	_fret_entry.placeholder_text = tr("editor.notes.fret")
	_fret_entry.position = Vector2(target.position) - _fret_entry.size * 0.5
	_fret_entry.show()
	_fret_entry.grab_focus()
	_fret_entry.edit()
	_fret_entry.caret_column = _fret_entry.text.length()
	_fret_entry.select_all()


func _hide_fret_entry() -> void:
	_fret_target.clear()
	_fret_entry.hide()


func _confirm_fret(value: String) -> void:
	if _fret_target.is_empty() or not value.is_valid_int(): return
	var fret := int(value)
	if fret not in range(Midi.MAX_FRET + 1): return
	var target := _fret_target.duplicate()
	var string := int(target.string)
	var tuning := _editing_tuning()
	if string not in range(tuning.size()): return
	var midi := int(tuning[string]) + fret
	_hide_fret_entry()
	_preview.grab_focus()
	if int(target.head) >= 0:
		_replace_selected_pitch(midi, int(target.midi), Vector2i(string, fret))
	else:
		var beat := _surface_beat(target)
		if not _insert_mode: beat = snappedf(beat, Preview.EditorPaper.MOVE_GRID)
		_insert_at(midi, beat, Vector2i(string, fret))


func _editing_tuning() -> Array:
	if _creating: return _current_tuning()
	return Array(_track.get("tuning", []))


func _place_lifted_note(target: Dictionary) -> void:
	var origin := _lifted_note.duplicate()
	_set_note_entry(false)
	_set_status("")
	var pitch := int(target.midi)
	var beat := _surface_beat(target)
	var spelling := Vector2i(int(target.get("written_step", -1)), int(target.get("written_alter", 0)))
	var respell := spelling.x >= 0 and spelling.x != int(origin.get("written_step", spelling.x))
	if not is_equal_approx(beat, _surface_beat(origin)):
		if _creating:
			_move_draft_note(pitch, beat, _staff_spelling_override(pitch, beat, spelling), respell)
			return
		var args := [int(_source_rows[_selected].index), beat, pitch]
		if _writer == MusicXMLWriter: args.append(spelling)
		_edit_structure("move_note", args)
		return
	if pitch != int(origin.midi) or respell:
		_replace_selected_pitch(pitch, int(origin.midi), Vector2i(-1, -1), _staff_spelling_override(pitch, beat, spelling), false)


func _staff_spelling_override(midi: int, beat: float, spelling: Vector2i) -> Vector2i:
	# The draft writer infers ordinary spelling from pitch and key in each format.
	# Only a different written letter needs an explicit MusicXML accidental.
	if _creating and spelling.x >= 0:
		var key: int = _editor_paper.key_fifths_at(beat)
		if PitchSpelling.pitch_classes(key)[posmod(midi, 12)] == spelling: return Vector2i(-1, 0)
	return spelling


func _step_lifted_pitch(direction: int) -> void:
	var target: Dictionary = _editor_paper.adjacent_lifted_pitch(direction)
	if target.is_empty(): return
	var midi := int(target.midi)
	var allowed := _draft_pitch_range() if _creating else Vector2i(0, 127)
	if midi < allowed.x or midi > allowed.y:
		_set_status("editor.notes.octave_range")
		return
	var spelling := _staff_spelling_override(midi, _surface_beat(target), Vector2i(target.written_step, target.written_alter))
	if not _replace_selected_pitch(midi, _lifted_note.midi, Vector2i(-1, -1), spelling, false): return
	_lifted_note = target
	_refresh_duration_buttons()
	_editor_paper.pin_keyboard_target(target)
	_set_status("editor.notes.place_pitch")


func _replace_selected_pitch(midi: int, previous_sounding: int, fingering := Vector2i(-1, -1),
		spelling := Vector2i(-1, 0), keep_octave_spelling := true) -> bool:
	if midi < 0 or _selected < 0: return false
	if not _creating:
		var note: Dictionary = _source_rows[_selected]
		if fingering.x < 0:
			var position := _tab_target_for_selected_note()
			var tuning := _editing_tuning()
			if not position.is_empty() and (midi - int(tuning[position.string])) not in range(Midi.MAX_FRET + 1):
				fingering = _closest_source_fingering(midi, int(position.get("paper_index", -1)), Vector2i(position.string, position.fret))
		if fingering.x >= 0 and _writer.has_method("set_fingering"):
			var args := [int(note.index), fingering.x, fingering.y]
			if _song.get("format") == "musicxml": args.append_array([midi, _editing_tuning().size(), spelling])
			elif _writer == LegacyGuitarProWriter: args.append(midi)
			return _edit_structure("set_fingering", args)
		var target := int(note.midi) + midi - previous_sounding
		if _writer == MusicXMLWriter and spelling.x >= 0 and not MusicXMLWriter.matches_staff_spelling(note, target, spelling):
			return _edit_structure("set_staff_pitch", [int(note.index), target, spelling])
		if target != int(note.midi):
			return _commit_source_edit({"field": "pitch", "row": _selected, "before": int(note.midi), "after": target})
		return true
	var event := _draft[_selected].duplicate(true)
	var pitches := _draft_pitches(event)
	if _tone_index >= pitches.size(): return false
	var old_pitch := int(pitches[_tone_index])
	pitches[_tone_index] = midi
	var positions := _selected_positions(pitches)
	if fingering.x >= 0:
		positions[midi] = fingering
	elif event.get("positions", {}).has(old_pitch):
		var origin: Vector2i = event.positions[old_pitch]
		var same_string := Vector2i(origin.x, origin.y + midi - old_pitch)
		positions[midi] = same_string
		if not _usable_chord(pitches, positions): positions.erase(midi)
	if not _usable_chord(pitches, positions):
		_set_status("editor.notes.chord_unplayable")
		return false
	var techniques: Dictionary = event.get("techniques", {}).duplicate()
	if techniques.has(old_pitch):
		var marks: Variant = techniques[old_pitch]
		var assigned := DraftWriter.draft_fingering(pitches, INSTRUMENTS[_instrument.selected], _current_tuning(), positions)
		if _tone_index not in range(assigned.size()) or not Techniques.valid_position(marks, assigned[_tone_index]):
			_show_technique_position_issue(marks)
			return false
		var connection := Techniques.connection(marks)
		if not connection.is_empty() and (old_pitch != midi or not _can_connect_to_next(connection, assigned[_tone_index])):
			marks = Techniques.toggle(marks, connection)
		techniques.erase(old_pitch)
		if not Techniques.keys(marks).is_empty(): techniques[midi] = marks
	event["midi"] = pitches[0]
	event["pitches"] = pitches
	event["positions"] = positions
	event["techniques"] = techniques
	_remap_guitar_marks(event, old_pitch, midi)
	var signs: Dictionary = event.get("accidentals", {}).duplicate()
	if signs.has(old_pitch):
		if keep_octave_spelling and spelling.x < 0 and posmod(midi - old_pitch, 12) == 0: spelling = signs[old_pitch]
		signs.erase(old_pitch)
	if spelling.x >= 0: signs[midi] = spelling
	if signs.is_empty(): event.erase("accidentals")
	else: event["accidentals"] = signs
	_commit_draft_event(_selected, _draft[_selected], event, _selected)
	return true


func _surface_beat(target: Dictionary) -> float:
	var bars: Array = _editor_paper.bars
	var bar := int(target.bar)
	return _editor_paper.bar_start_beat(bar) + float(target.beat) if bar >= 0 and bar < bars.size() else 0.0


func can_audition_pitch(whole_chord: bool) -> bool:
	if not can_select_notes() or not has_event_selection() or not _lifted_note.is_empty(): return false
	return _editor_paper.selected_pitches(whole_chord).size() >= (2 if whole_chord else 1)


func audition_pitch(whole_chord: bool) -> void:
	if not can_audition_pitch(whole_chord): return
	_preview.grab_focus()
	%PitchPreview.play_pitches(_editor_paper.selected_pitches(whole_chord))


func _note_input_key(key: Key, shifted: bool) -> bool:
	if has_marked_bars() and key in [KEY_DELETE, KEY_BACKSPACE]:
		var actions := measure_actions()
		var index := actions.get_item_index(2)
		if index >= 0 and not actions.is_item_disabled(index): _measure_command(2)
		return true
	if key in [KEY_HOME, KEY_END] and _preview.has_focus() and can_select_notes():
		var edges := _interval_edges(0, _rows().size() - 1)
		var index := edges.x if key == KEY_HOME else edges.y
		if index < 0: return false
		_cancel_slur()
		_set_note_entry(false)
		_select_note(index, 0, shifted)
		_preview.reveal_editor_entry(_draft_beat(index) if _creating else _source_row_beat(index))
		return true
	if key == KEY_Q:
		audition_pitch(shifted)
		return true
	if not shifted and key in [KEY_L, KEY_F9]:
		return toggle_selection_loop()
	if not shifted and key == KEY_T and not %TieQuick.disabled:
		_quick_tie()
		return true
	if not shifted and key == KEY_S and not %SlurQuick.disabled:
		%SlurQuick.button_pressed = not %SlurQuick.button_pressed
		_begin_slur()
		return true
	if key == KEY_N and not shifted:
		_set_note_entry(not _insert_mode)
		return true
	if key in [KEY_DELETE, KEY_BACKSPACE]:
		_remove_selected()
		return true
	if key == KEY_PERIOD and not shifted:
		_toggle_dotted()
		return true
	if key in [KEY_1, KEY_2, KEY_3, KEY_4, KEY_5, KEY_6] and (shifted or editing_notation_mode() == "staff"):
		_choose_duration(DURATION_TOOLS[key - KEY_1])
		_preview.grab_focus()
		return true
	if not shifted and key in [KEY_0, KEY_1, KEY_2, KEY_3, KEY_4, KEY_5, KEY_6, KEY_7, KEY_8, KEY_9] \
			and editing_notation_mode() != "staff":
		var target := _tab_target_for_selected_note()
		if target.is_empty(): return false
		_open_fret_entry(target)
		_fret_entry.text = str(key - KEY_0)
		_fret_entry.caret_column = 1
		return true
	if _insert_mode and editing_notation_mode() != "tab" and key in LETTER_KEYS:
		if shifted and _creating and _instrument.selected != 3:
			_stack_pitch(LETTER_KEYS.find(key))
			return true
		var beat := _insert_at_beat if _insert_at_beat >= 0.0 else _next_note_beat()
		var letter := LETTER_KEYS.find(key)
		var pitch_class: int = _editor_paper.diatonic_pitch_class_at(letter, beat)
		var reference := _entry_reference_pitch()
		var midi := -1
		if reference < 0 and _creating:
			midi = GuitarMarks.first_pitch(pitch_class, _current_tuning(), _active_hand_position(), Midi.MAX_FRET)
		if midi < 0:
			if reference < 0: reference = DEFAULT_PITCHES[_instrument.selected] if _creating else 64
			# At a tritone either octave is equally close. Prefer the upper one.
			midi = reference + posmod(pitch_class - reference + 5, 12) - 5
		var allowed := _draft_pitch_range() if _creating else Vector2i(12, 127)
		if midi < allowed.x: midi += 12
		elif midi > allowed.y: midi -= 12
		_insert_at(midi, beat, Vector2i(-1, -1), 0.0, letter)
		_preview.grab_focus()
		return true
	return false


## Extend the current chord upwards without advancing the note input cursor.
func _stack_pitch(letter: int) -> void:
	if _selected not in range(_draft.size()) or int(_draft[_selected].midi) < 0:
		_set_status("editor.chord.stack_first")
		return
	var pitches := _draft_pitches(_draft[_selected])
	var top := int(pitches.max())
	var pitch_class: int = _editor_paper.diatonic_pitch_class_at(letter, editor_audition_selection_beat())
	var added := top + 1 + posmod(pitch_class - top - 1, 12)
	if added > _draft_pitch_range().y or pitches.size() >= 6 or not _usable_chord(pitches + [added], _selected_positions(pitches)):
		_set_status("editor.notes.chord_unplayable")
		return
	_tone_index = pitches.size()
	_set_draft_event(pitches + [added])
	_preview.grab_focus()


func _entry_reference_pitch() -> int:
	var rows := _rows()
	if _selected not in range(rows.size()): return -1
	# The picker reflects the staged edit immediately. The source paper can still
	# be displaying the previous revision while its projection is rebuilt.
	if _selected_pitch() >= 0: return _selected_pitch()
	for index in range(_selected - 1, -1, -1):
		if int(rows[index].midi) >= 0: return int(rows[index].midi)
	return -1


func _tab_target_for_selected_note() -> Dictionary:
	if _selected < 0 or _selected >= _rows().size(): return {}
	var note: Dictionary = _rows()[_selected]
	var tuning := _editing_tuning()
	var midi := int(note.midi)
	var string := -1
	var fret := -1
	var paper_index := -1
	if _creating:
		var pitches := _draft_pitches(note)
		if _tone_index >= pitches.size() or tuning.is_empty(): return {}
		midi = int(pitches[_tone_index])
		var positions := DraftWriter.draft_fingering(pitches, INSTRUMENTS[_instrument.selected], tuning, note.get("positions", {}))
		if _tone_index >= positions.size(): return {}
		string = positions[_tone_index].x
		fret = positions[_tone_index].y
	elif _writer == LegacyGuitarProWriter:
		paper_index = int(_visible_source_paper().rows.get(_selected, -1))
		if paper_index < 0 or not note.get("editable", false): return {}
		# The GP paper projection holds written heads, not the playback note array.
		# The verified native writer already mapped this head to its physical string.
		string = int(note.paper_string)
		fret = int(note._fret) + midi - int(note._original_midi)
	else:
		var track: Dictionary = _midi_preview if _edits_midi_paper() else _edited_paper.get("track", _track)
		var heads: Array = track.get("score_notes", track.get("notes", []))
		var head := int(_midi_paper_indices.get(int(note.get("source_note_id", -1)), -1)) if _edits_midi_paper() else int(_visible_source_paper().rows.get(_selected, -1))
		if head not in range(heads.size()): return {}
		paper_index = head
		var played: Dictionary = heads[head]
		string = int(played.get("string", -1))
		fret = int(played.get("fret", -1))
		midi = int(played.midi)
	if string not in range(tuning.size()) or fret < 0: return {}
	var scroll: Control = _preview.get_node("Scroll")
	var anchor := scroll.get_global_rect().get_center()
	var paper_position: Vector2 = _editor_paper.selected_tab_position()
	if paper_position.is_finite():
		var head_position := _editor_paper.get_global_transform() * paper_position
		if scroll.get_global_rect().has_point(head_position):
			anchor = head_position
	return {"head": 0, "paper_index": paper_index, "string": string, "fret": fret,
		"midi": midi, "position": _preview.get_global_transform().affine_inverse() * anchor}


func _drag_address(hit: Dictionary) -> Vector2i:
	if hit.head >= 0: return _paper_address(hit.head)
	return Vector2i(_draft_rest_index(hit.bar, hit.beat), 0)


func _select_drag_range(first: Dictionary, last: Dictionary) -> void:
	if _paper_pending or _worker != null or not _lifted_note.is_empty() or %SlurQuick.button_pressed: return
	var origin := _drag_address(first)
	var target := _drag_address(last)
	if origin.x < 0 or target.x < 0: return
	if _insert_mode: _set_note_entry(false)
	_range_anchor = origin.x
	_select_note(target.x, target.y, true)
	_preview.grab_focus()


func selected_rest() -> bool:
	return has_event_selection() and int(_rows()[_selected].get("midi", -1)) < 0


func single_note_selected() -> bool:
	return has_event_selection() and not selected_rest() and not has_marked_bars() and (_range_anchor < 0 or _range_anchor == _selected)


func has_event_selection() -> bool:
	return _selected in range(_rows().size())


func _clear_marked_bars() -> void:
	if _bar_pivot < 0: return
	_bar_pivot = -1
	_editor_paper.marked_bars.clear()
	_editor_paper.queue_redraw()


func select_measures(bar: int, extend := false, additive := false) -> void:
	if _document_loading or _browsing or _paper_pending or _worker != null: return
	if not _lifted_note.is_empty() or bar not in range(_editor_paper.bars.size()): return
	var pivot := _bar_pivot if extend and _bar_pivot >= 0 else bar
	var marked: Array[int] = []
	if additive: marked.assign(_editor_paper.marked_bars)
	if not extend and marked.has(bar):
		marked.erase(bar)
		if not marked.is_empty(): pivot = marked.back()
	else:
		for i in range(mini(pivot, bar), maxi(pivot, bar) + 1):
			if not marked.has(i): marked.append(i)
	marked.sort()
	_cancel_slur()
	_set_note_entry(false)
	# Only map adjacent bars to a phrase. Gaps must never silently become
	# editable notes when acting on a non-contiguous selection.
	var edges := Vector2i(-1, -1)
	if not marked.is_empty() and marked[-1] - marked[0] + 1 == marked.size():
		if _creating:
			var begin: float = _editor_paper.bar_start_beat(marked[0])
			var end: float = _editor_paper.bar_start_beat(marked[-1]) + _editor_paper.bars[marked[-1]].length_beats
			edges = DraftTimeline.event_range(_draft, begin, end)
		else:
			edges = _interval_edges(0, _source_rows.size() - 1, Vector2i(marked[0], marked[-1]))
	if edges.x >= 0:
		_range_anchor = edges.x
		_select_note(edges.y, 0, true, true)
	else:
		_select_blank_beat(pivot, 0.0)
	if not marked.is_empty():
		_bar_pivot = pivot
		_editor_paper.marked_bars = marked
		_editor_paper.queue_redraw()
		_refresh_actions()
	_preview.grab_focus()


func has_marked_bars() -> bool:
	return _bar_pivot >= 0


func marked_bar_count() -> int:
	return _editor_paper.marked_bars.size()


func uses_measure_clipboard() -> bool:
	return has_marked_bars() and _source_measure_clipboard()


func _separate_bars() -> bool:
	var bars: Array[int] = _editor_paper.marked_bars
	return not bars.is_empty() and bars[-1] - bars[0] + 1 != bars.size()


func select_context_target(head: int, bar: int, local_beat: float) -> bool:
	if _browsing or _paper_pending or _worker != null or _document_loading: return false
	if not _lifted_note.is_empty() or bar not in range(_editor_paper.bars.size()): return false
	_cancel_slur()
	if _insert_mode: _set_note_entry(false)
	_preview.grab_focus()
	if _editor_paper.marked_bars.has(bar): return true
	if has_marked_bars(): _select_blank_beat(bar, local_beat)
	if head >= 0:
		return _editor_paper.contains_selected_head(head) or _select_paper_note(head)
	if _editor_paper.selection_contains_beat(_editor_paper.bar_start_beat(bar) + local_beat): return true
	if _select_written_rest(bar, local_beat, false, true): return true
	_select_blank_beat(bar, local_beat)
	return true


func _select_blank_beat(bar: int, local_beat: float) -> void:
	# Empty paper addresses a written beat, never a stale note from another bar.
	var duration := float(BEATS[maxi(0, _length.selected)])
	var width := float(_editor_paper.bars[bar].length_beats)
	var last := maxi(0, ceili(width / duration - 0.000001) - 1)
	var beat := clampi(roundi(local_beat / duration), 0, last) * duration
	_selected = -1
	_whole_bar_selection = false
	_range_anchor = -1
	_insert_at_beat = _editor_paper.bar_start_beat(bar) + beat
	_harmony_rest = Vector2i(bar, roundi(beat * 960.0))
	_harmony_mark = Vector3i(-1, -1, -1)
	_harmony_choice = -1
	_source_harmony.clear()
	%ChangeString.set_pressed_no_signal(false)
	if _creating:
		_refresh_tones()
		_refresh_draft_paper_selection()
	else:
		_refresh_source_paper_selection()
		if %Inspector.visible: _refresh_chord_editor()
	_refresh_actions()
	_preview.grab_focus()


func can_select_notes() -> bool:
	return not (_document_loading or _browsing or _paper_pending) and _worker == null and not _rows().is_empty()


func can_remove_selection() -> bool:
	if not can_select_notes() or _selected < 0: return false
	if _creating: return true
	if not _writer.has_method("remove_note"): return false
	var note: Dictionary = _source_rows[_selected]
	return note.get("structural_editable", note.get("editable", false))


func measure_actions() -> PopupMenu:
	_refresh_measure_commands()
	return %MeasureEdit.get_popup()


func append_note_commands(items: Array[Dictionary]) -> void:
	for index in _duration_buttons.size():
		var button := _duration_buttons[index]
		items.append({"group": "duration", "name": button.accessibility_name, "key": "Shift+%d" % (index + 1),
			"enabled": not button.disabled, "action": _choose_duration.bind(DURATION_TOOLS[index])})
	if _technique.visible:
		for index in _technique.item_count:
			items.append({"group": "technique", "name": _technique.get_item_text(index), "checked": _technique.get_popup().is_item_checked(index), "key": "",
				"enabled": not _technique.disabled and not _technique.is_item_disabled(index),
				"action": _select_technique.bind(index)})
	for item in [["editor.selection.up", 1, KEY_UP], ["editor.selection.down", -1, KEY_DOWN],
			["editor.selection.octave_up", 12, KEY_UP], ["editor.selection.octave_down", -12, KEY_DOWN]]:
		var modifier := KEY_MASK_CMD_OR_CTRL if absi(item[1]) == 12 else KEY_MASK_ALT
		items.append({"group": "pitch", "name": tr(item[0]), "key": OS.get_keycode_string(modifier | item[2]),
			"enabled": not _pitch.disabled and _selected >= 0 and _selected_pitch() >= 0,
			"action": _step_selected_pitch.bind(item[1])})
	for index in _notation_picker.item_count:
		items.append({"group": "notation", "name": _notation_picker.get_item_text(index), "key": "",
			"enabled": not _notation_picker.disabled and not _notation_picker.is_item_disabled(index),
			"action": _select_notation.bind(index)})


func select_all_notes() -> void:
	if not can_select_notes(): return
	_select_interval(0, _rows().size() - 1)


func _interval_edges(first: int, last: int, bars := Vector2i(-1, -1)) -> Vector2i:
	# Native polyphonic sources can store voices sequentially instead of chronologically.
	if not _creating:
		var start := INF
		var end := -INF
		for index in range(first, last + 1):
			if bars.x >= 0:
				var measure := _source_written_measure(index)
				if measure < bars.x or measure > bars.y: continue
			var beat := _source_row_beat(index)
			if beat < 0.0: continue
			if beat < start:
				first = index
				start = beat
			if beat >= end:
				last = index
				end = beat
		if end < 0.0: return Vector2i(-1, -1)
	return Vector2i(first, last)


func _select_interval(first: int, last: int, bars := Vector2i(-1, -1)) -> void:
	var edges := _interval_edges(first, last, bars)
	if edges.x < 0: return
	_cancel_slur()
	_set_note_entry(false)
	_range_anchor = edges.x
	_select_note(edges.y, 0, true, true)
	_preview.grab_focus()


func selection_measures() -> Vector2i:
	if has_marked_bars() and _worker == null and not _paper_pending:
		if _separate_bars(): return Vector2i(-1, -1)
		return Vector2i(_editor_paper.marked_bars[0], _editor_paper.marked_bars[-1])
	if _document_loading or _browsing or _paper_pending or _worker != null or _editor_paper.bars.is_empty():
		return Vector2i(-1, -1)
	if not _creating: return _source_measure_bounds()
	if _selected < 0:
		var bar := _editing_measure()
		if bar < 0 or _editor_paper.bar_start_beat(bar) >= VoicePaper.duration(_draft_tracks[_draft_track_index]) - 0.00001:
			return Vector2i(-1, -1)
		return Vector2i(bar, bar)
	var bounds := _draft_selection()
	var onset := _draft_beat(bounds.x)
	var end := onset
	for i in range(bounds.x, bounds.y + 1): end += float(_draft[i].beats)
	return Vector2i(_editor_paper.written_bar_at_beat(onset), _editor_paper.written_bar_at_beat(end - 0.00001))


## A drag loops the written phrase, including rests. A click or an explicit
## measure selection keeps the full bar available, including its pickup silence.
func _selection_span(rows: Array[int] = []) -> Vector2:
	if _whole_bar_selection:
		var bars := selection_measures()
		if bars.x >= 0 and bars.y < _editor_paper.bars.size():
			return Vector2(_editor_paper.bar_start_beat(bars.x),
				_editor_paper.bar_start_beat(bars.y) + float(_editor_paper.bars[bars.y].length_beats))
	if _creating:
		var bounds := _draft_selection()
		return Vector2(_draft_beat(bounds.x), _draft_beat(bounds.y + 1))
	if rows.is_empty(): rows = _source_range_rows()
	var start := INF
	var end := -INF
	for row in rows:
		var beat := _source_row_beat(row)
		var duration := _row_duration(row)
		if beat < 0.0 or duration <= 0.0: return Vector2(-1.0, -1.0)
		start = minf(start, beat)
		end = maxf(end, beat + duration)
	return Vector2(start, end) if start < end else Vector2(-1.0, -1.0)


func _loop_selection() -> Dictionary:
	var bars := selection_measures()
	var whole := {"bars": bars, "trim": Vector2.ZERO}
	if bars.x < 0 or _whole_bar_selection or _range_anchor < 0 or _selected == _range_anchor: return whole
	var span := _selection_span()
	var start := span.x
	var end := span.y
	if start >= end: return whole
	bars.y = _editor_paper.written_bar_at_beat(end - 0.00001)
	if bars.y < bars.x or bars.y >= _editor_paper.bars.size(): return whole
	var trim_left := maxf(0.0, start - _editor_paper.bar_start_beat(bars.x))
	var trim_right := maxf(0.0, _editor_paper.bar_start_beat(bars.y) + float(_editor_paper.bars[bars.y].length_beats) - end)
	return {"bars": bars, "trim": Vector2(trim_left, trim_right)}


func is_selection_looping() -> bool:
	var loop: Vector2i = _preview.editor_loop_measures()
	if loop.x < 0: return false
	var selected := _loop_selection()
	return loop == selected.bars and _preview.editor_loop_trim().is_equal_approx(selected.trim)


func toggle_selection_loop() -> bool:
	var selected := _loop_selection()
	if selected.bars.x < 0: return false
	_preview.grab_focus()
	return _preview.toggle_editor_loop(selected.bars, selected.trim)


func can_repeat_selection() -> bool:
	if _browsing or _document_loading or _worker != null or _selected not in range(_rows().size()): return false
	if _creating: return Phrase.can_repeat(_draft, _draft_selection())
	if _edits_midi_paper(): return MidiPhrase.can_repeat(_source_rows, _source_range_rows())
	if _paper_pending or not _source_measure_clipboard() or not _source_range_covers_measures(): return false
	var span := _source_measure_bounds()
	return span.y + (span.y - span.x + 1) < _editor_paper.bars.size()


func repeat_selection() -> void:
	if not can_repeat_selection():
		_set_status("editor.notes.structure_unavailable")
		return
	_preview.grab_focus()
	if _creating:
		var bounds := _draft_selection()
		var changed := Phrase.repeat_selection(_draft, bounds)
		_accept_phrase(changed, bounds.y + 1, bounds.y - bounds.x + 1)
	elif _edits_midi_paper():
		_start_job("repeat_phrase", MidiPhrase.repeat_selection.bind(_source, _source_rows, _source_range_rows()))
	else:
		_start_job("repeat_phrase", _repeat_measures.bind(_writer, _source, _source_track_id(), _source_measure_bounds()))


static func _repeat_measures(writer: GDScript, source: Dictionary, part: String, span: Vector2i) -> Dictionary:
	var clip: Variant = writer.call("copy_measures", source, part, span.x, span.y)
	if clip.is_empty(): return {"ok": false, "error": "editor.notes.structure_unavailable"}
	var after := source.duplicate(true)
	var result: Dictionary = writer.call("paste_measures", after, part, span.y + 1, clip)
	if not result.ok: return result
	return {"ok": true, "after": {"data": after, "source_index": result.index,
		"repeat_bars": Vector2i(span.y + 1, span.y + 1 + span.y - span.x)}}


func _uses_range_clipboard() -> bool:
	# A whole measure can contain a single note and its original notation.
	return _range_anchor >= 0 and (_range_anchor != _selected or (_whole_bar_selection and _source_measure_clipboard()))


func can_copy_selection(cut: bool) -> bool:
	if _browsing or _document_loading or _worker != null: return false
	if uses_measure_clipboard(): return not _paper_pending and not _separate_bars()
	if _selected not in range(_rows().size()): return false
	if _creating:
		var bounds := _draft_selection()
		return not Tuplets.crosses(_draft, bounds.x) and not Tuplets.crosses(_draft, bounds.y + 1)
	if not _source.get("ok", false): return false
	if _uses_range_clipboard():
		if not _edits_midi_paper(): return _source_measure_clipboard() and _source_range_covers_measures()
		var rows := _source_range_rows()
		return not rows.is_empty() and rows.all(func(index: int) -> bool: return _source_rows[index].get("structural_editable", false))
	if _current_duration() <= 0.0: return false
	if not cut: return true
	var row: Dictionary = _source_rows[_selected]
	return _writer != null and _writer.has_method("remove_note") and row.get("structural_editable", row.get("editable", false))


func copy_selection(cut: bool) -> void:
	if uses_measure_clipboard():
		if can_copy_selection(cut): _copy_source_measures(cut)
		return
	if _selected < 0: return
	if _creating:
		_midi_phrase.clear()
		_xml_measures.clear()
		_gp_measures.clear()
		var bounds := _draft_selection()
		if Tuplets.crosses(_draft, bounds.x) or Tuplets.crosses(_draft, bounds.y + 1):
			_set_status("editor.tuplets.selection")
			return
		_draft_clipboard = Phrase.copy(_draft, bounds)
		_source_clipboard = _draft_clipboard[0].duplicate(true) if _draft_clipboard.size() == 1 else {}
	else:
		if _uses_range_clipboard():
			if _edits_midi_paper(): _copy_midi_phrase(cut)
			elif _source_measure_clipboard() and _source_range_covers_measures(): _copy_source_measures(cut)
			else: _set_status("editor.notes.structure_unavailable")
			return
		var beats := _current_duration()
		if beats <= 0.0: return
		var midi := int(_source_rows[_selected].midi)
		var index := int(_visible_source_paper().rows.get(_selected, -1))
		var notes: Array = _track.get("score_notes", _track.get("notes", []))
		if index >= 0 and index < notes.size(): midi = int(notes[index].midi)
		_midi_phrase.clear()
		_xml_measures.clear()
		_gp_measures.clear()
		_source_clipboard = {"midi": midi, "beats": beats}
		_draft_clipboard.assign([_source_clipboard.duplicate()])
		if _edits_midi_paper() and _source_rows[_selected].get("structural_editable", false):
			_midi_phrase = MidiPhrase.capture(_source_rows, [_selected])
	if cut: _remove_selected(true)


func _copy_midi_phrase(cut: bool) -> void:
	var rows := _source_range_rows()
	if rows.is_empty(): return
	if not rows.all(func(i: int) -> bool: return _source_rows[i].get("structural_editable", false)):
		_set_status("editor.notes.structure_unavailable")
		return
	_midi_phrase = MidiPhrase.capture(_source_rows, rows)
	_xml_measures.clear()
	_gp_measures.clear()
	_source_clipboard.clear()
	_draft_clipboard.clear()
	if cut: _edit_source_range(&"remove_note")


func _draft_selection() -> Vector2i:
	if _range_anchor not in range(_draft.size()) or _selected not in range(_draft.size()):
		return Vector2i(_selected, _selected)
	return Vector2i(mini(_range_anchor, _selected), maxi(_range_anchor, _selected))


func _transpose_draft_range(semitones: int) -> void:
	var bounds := _draft_selection()
	var changed := Phrase.transpose(_draft, bounds, semitones, Midi.MAX_FRET, INSTRUMENTS[_instrument.selected], _current_tuning())
	if changed.is_empty() or not changed.all(_event_fits_track):
		_set_status("editor.notes.chord_unplayable")
		return
	_commit_draft_rows(changed, _selected, _range_anchor)


func can_paste_selection() -> bool:
	if _browsing or _document_loading or _worker != null or _separate_bars(): return false
	if _creating: return not _draft_clipboard.is_empty()
	if not _source.get("ok", false) or _writer == null: return false
	if uses_measure_clipboard() and marked_bar_count() > 1:
		var copied: int = _gp_measures.get("measures", []).size() if _writer == GuitarProWriter else _xml_measures.size()
		return not _paper_pending and copied == marked_bar_count()
	if (_writer == MusicXMLWriter and not _xml_measures.is_empty()) or (_writer == GuitarProWriter and not _gp_measures.is_empty()):
		return _editing_measure() >= 0
	return _writer.has_method("insert_note") and (int(_source_clipboard.get("midi", -1)) >= 0
		or (_edits_midi_paper() and not _midi_phrase.is_empty()))


func paste_selection() -> void:
	if _separate_bars(): return
	if uses_measure_clipboard() and not can_paste_selection(): return
	if _creating:
		_paste_event()
	elif _edits_midi_paper() and not _midi_phrase.is_empty():
		_paste_midi_phrase()
	elif _writer == MusicXMLWriter and not _xml_measures.is_empty():
		_edit_structure("paste_measures", [_source_track_id(), _paste_measure_start(), _xml_measures])
	elif _writer == GuitarProWriter and not _gp_measures.is_empty():
		_edit_structure("paste_measures", [_source_track_id(), _paste_measure_start(), _gp_measures])
	elif int(_source_clipboard.get("midi", -1)) >= 0:
		_insert_at(int(_source_clipboard.midi), _insert_at_beat if _insert_at_beat >= 0.0 else _next_note_beat(),
			Vector2i(-1, -1), float(_source_clipboard.beats))


func _paste_measure_start() -> int:
	return _editor_paper.marked_bars[0] if has_marked_bars() else _editing_measure()


func _paste_midi_phrase() -> void:
	var after := _source.duplicate(true)
	var beat := _insert_at_beat if _insert_at_beat >= 0.0 else _next_note_beat()
	var result := MidiWriter.insert_phrase(after, _source_track_id(), beat, _midi_phrase)
	if not result.ok:
		_set_status(result.error)
		return
	_commit_source_edit({"field": "document", "before": {"data": _source, "selection": _selected, "anchor": _range_anchor},
		"after": {"data": after, "source_index": result.note_index}})


func _remove_selected(keep_time := false) -> void:
	if has_marked_bars() and not keep_time:
		_measure_command(2)
		return
	if _selected < 0: return
	if _creating:
		var bounds := _draft_selection()
		if bounds.x == bounds.y and not keep_time:
			if not _whole_bar_selection and _draft_pitches(_draft[_selected]).size() > 1:
				_delete_tone()
			else: _remove()
		else:
			var changed := _draft.duplicate(true)
			Phrase.detach_range(changed, bounds.x, bounds.y + 1)
			for index in range(bounds.x, bounds.y + 1):
				changed[index] = {"midi": -1, "beats": _draft[index].beats}
				Tuplets.copy_rhythm(_draft[index], changed[index])
			_commit_draft_rows(changed, bounds.x)
	elif _range_anchor >= 0 and _range_anchor != _selected: _edit_source_range(&"remove_note")
	else: _edit_structure("remove_note", [int(_source_rows[_selected].index)])


func _next_note_beat() -> float:
	if _selected < 0: return 0.0
	var onset := editor_audition_selection_beat() if _creating else _source_row_beat(_selected)
	return maxf(0.0, onset + _selected_duration())


func _editing_measure() -> int:
	if has_marked_bars(): return _bar_pivot
	if _editor_paper.bars.is_empty(): return -1
	if _insert_at_beat >= 0.0 and not _insert_mode:
		return _editor_paper.written_bar_at_beat(_insert_at_beat)
	if _harmony_rest.x >= 0: return _harmony_rest.x
	if not _creating and _selected in range(_source_rows.size()):
		return _source_written_measure(_selected)
	var beat := maxf(0.0, editor_audition_selection_beat())
	return maxi(0, _editor_paper.written_bar_at_beat(beat))


func _source_written_measure(row: int) -> int:
	if _writer in [GuitarProWriter, LegacyGuitarProWriter]:
		var address: Vector4i = _source_rows[row].get("paper_address", Vector4i(-1, -1, -1, -1))
		if address.x >= 0: return address.x
	var beat := _source_row_beat(row)
	return _editor_paper.written_bar_at_beat(beat) if beat >= 0.0 else -1


func _refresh_measure_commands() -> void:
	var menu: PopupMenu = %MeasureEdit.get_popup()
	menu.clear()
	var commands := [0, 1, 2, 3] if _creating else ([0, 4, 5, 6, 3] if _source_measure_clipboard() else [0])
	if not _creating and _writer != null and _writer.has_method("edit_measure"): commands.append_array([1, 2])
	var count := marked_bar_count()
	for id: int in commands:
		var caption := tr(MEASURE_COMMANDS[id])
		if count > 1 and id == 1: caption = tr("editor.measure.insert_each %d") % count
		if count > 1 and id == 2: caption = tr("editor.measure.delete_selected %d") % count
		menu.add_item(caption, id)
		var clip_empty := _gp_measures.is_empty() if _writer == GuitarProWriter else _xml_measures.is_empty()
		var disabled := (id == 3 and _editing_measure() < 1) or (id == 6 and clip_empty) \
			or (not _creating and id in [1, 2] and not _writer.has_method("edit_measure"))
		if count > 1 and (id == 3 or (id == 6 and not can_paste_selection()) or (id in [4, 5] and _separate_bars())): disabled = true
		if id == 2 and maxi(count, 1) >= _editor_paper.bars.size(): disabled = true
		menu.set_item_disabled(menu.item_count - 1, disabled)


func _source_measure_bounds() -> Vector2i:
	if has_marked_bars(): return selection_measures()
	var current := _editing_measure()
	if _range_anchor not in range(_source_rows.size()): return Vector2i(current, current)
	var anchor := _source_written_measure(_range_anchor)
	return Vector2i(mini(current, anchor), maxi(current, anchor)) if anchor >= 0 else Vector2i(current, current)


func _source_range_covers_measures() -> bool:
	var bounds := _source_measure_bounds()
	var rows := _source_range_rows()
	if rows.is_empty() or bounds.x < 0: return false
	var selected := {}
	for index in rows: selected[index] = true
	for index in _source_rows.size():
		if selected.has(index): continue
		var bar := _source_written_measure(index)
		if bar >= bounds.x and bar <= bounds.y: return false
	return true


func _source_measure_clipboard() -> bool:
	return _editing_xml_harmony() or (not _creating and _writer == GuitarProWriter and _source.get("ok", false))


func _copy_source_measures(cut: bool) -> void:
	var bounds := _source_measure_bounds()
	var clip: Variant = MusicXMLWriter.copy_measures(_source, _source_track_id(), bounds.x, bounds.y, cut) \
		if _writer == MusicXMLWriter else _writer.call("copy_measures", _source, _source_track_id(), bounds.x, bounds.y)
	if clip.is_empty():
		_set_status("editor.notes.structure_unavailable")
		return
	if cut and not _edit_structure("paste_measures", [_source_track_id(), bounds.x, clip, true]): return
	if _writer == MusicXMLWriter:
		_xml_measures = clip
		_gp_measures.clear()
	else:
		_gp_measures = clip
		_xml_measures.clear()
	_source_clipboard.clear()
	_midi_phrase.clear()
	_draft_clipboard.clear()


func _measure_command(index: int) -> void:
	if _worker != null or _paper_pending: return
	var bar := _editing_measure()
	if bar < 0: return
	match index:
		0: select_measures(bar)
		3: _open_measure_settings(bar)
		4, 5:
			if _source_measure_clipboard() and not _separate_bars(): _copy_source_measures(index == 5)
		6: paste_selection()
		1, 2:
			var targets: Array[int] = [bar]
			if has_marked_bars(): targets.assign(_editor_paper.marked_bars)
			# Work backwards on a copy so all original addresses stay valid.
			# Commit once, or discard the entire batch on any writer error.
			targets.reverse()
			if index == 2 and targets.size() >= _editor_paper.bars.size(): return
			if _creating:
				_edit_draft_measures(targets, index == 1)
			elif _writer != null and _writer.has_method("edit_measure"):
				_start_job("source_timeline", _stage_source_measures.bind(_writer, _source.duplicate(true),
					targets, index == 1, _song.get("backing", {})))


func _edit_draft_measures(targets: Array[int], insert: bool) -> void:
	_set_note_entry(false)
	var prior := _measure_state()
	var following := prior.duplicate(true)
	var begin: float = _editor_paper.bar_start_beat(targets[-1])
	for bar in targets:
		if not _stage_draft_measure(following, bar, insert):
			_set_status("editor.notes.structure_unavailable")
			return
	_commit_measure_state(prior, following)
	_preview.reveal_editor_entry(begin)
	_preview.grab_focus()


func _stage_draft_measure(state: Dictionary, bar: int, insert: bool) -> bool:
	var measure: Dictionary = _editor_paper.bars[bar]
	if measure.get("pickup", false) or (not insert and bar == 0 and state.changes.has(1)): return false
	var begin: float = _editor_paper.bar_start_beat(bar)
	var width := float(measure.length_beats)
	if insert and bar > 0:
		var previous: Dictionary = _editor_paper.bars[bar - 1]
		width = 4.0 * int(previous.numerator) / int(previous.denominator)
	for lanes: Array in state.notes:
		for voice in lanes.size():
			if voice > 0 and lanes[voice].is_empty(): continue
			var edited: Variant = DraftTimeline.edit_measure(lanes[voice], begin, width, insert)
			if edited == null: return false
			lanes[voice] = edited
	state.repeats = _shift_measure_marks(state.repeats, bar, insert)
	var changes := _shift_measure_marks(state.changes, bar, insert)
	if not insert and bar + 1 < _editor_paper.bars.size() and state.changes.has(bar):
		changes[bar] = state.changes[bar].merged(changes.get(bar, {}), true)
	state.changes = changes
	state.metadata = MusicXMLWriter.shift_measure_occurrences(state.metadata, bar, insert)
	return true


func _open_measure_settings(bar: int) -> void:
	if bar < 1: return
	var context := {}
	if _creating:
		var begin: float = _editor_paper.bar_start_beat(bar)
		context = {"change": _measure_changes.get(bar, {}), "display": _draft_measures(begin + 0.001)[bar],
			"options": {"key": true, "meter": true, "bpm": true}}
	elif _writer != null and _writer.has_method("measure_settings"):
		context = _writer.measure_settings(_source, bar, _source_track_id(), _song.get("backing", {}))
	if context.is_empty() or not context.options.values().has(true):
		_set_status("editor.notes.structure_unavailable")
		return
	_set_note_entry(false)
	var names: Array[String] = []
	for key in range(KEY_COUNT_PER_MODE * 2): names.append(_key.get_item_text(key))
	var meters := METERS.duplicate()
	for denominator: int in MeasureMap.DENOMINATORS:
		for numerator in range(1, 13):
			var meter := Vector2i(numerator, denominator)
			if meter not in meters: meters.append(meter)
	_measure_being_edited = bar
	_measure_dialog.present(bar, context.change, context.display, meters, names, context.options)


func _update_measure_changes(changes: Dictionary) -> void:
	var bar := _measure_being_edited
	_measure_being_edited = -1
	if bar < 1: return
	if not _creating:
		if _writer != null and _writer.has_method("set_measure_settings"):
			_start_job("repeats", _stage_source_measure_settings.bind(_writer, _source.duplicate(true), bar,
				_source_track_id(), changes, _song.get("backing", {})))
		return
	var prior := _measure_state()
	var following := prior.duplicate(true)
	if changes.is_empty(): following.changes.erase(bar)
	else: following.changes[bar] = changes
	if prior != following: _commit_measure_state(prior, following)


static func _stage_source_measure_settings(writer: GDScript, document: Dictionary, bar: int, part: String,
		changes: Dictionary, backing: Dictionary) -> Dictionary:
	var result: Dictionary = writer.set_measure_settings(document, bar, part, changes, backing)
	if result.ok: result.document = document
	return result


static func _stage_source_measures(writer: GDScript, document: Dictionary, targets: Array[int], insert: bool, backing: Dictionary) -> Dictionary:
	for bar in targets:
		var result: Dictionary = writer.edit_measure(document, bar, insert, backing)
		if not result.ok: return result
		if writer == MusicXMLWriter:
			var metadata := ExtParts.stage_measure_metadata(document, bar, insert)
			if not metadata.ok: return metadata
	return {"ok": true, "document": document}


func _commit_measure_state(prior: Dictionary, following: Dictionary) -> void:
	EditHistory.record_measure(_draft_history, prior, following)
	_apply_measure_state(following)


static func _shift_measure_marks(marks: Dictionary, bar: int, insert: bool) -> Dictionary:
	var shifted := {}
	for index: int in marks:
		if index < bar: shifted[index] = marks[index]
		elif insert: shifted[index + 1] = marks[index]
		elif index > bar: shifted[index - 1] = marks[index]
	return shifted


func _measure_state() -> Dictionary:
	return {"notes": _draft_tracks.map(func(track: Dictionary) -> Array: return VoicePaper.lanes(track).duplicate(true)),
		"repeats": _repeat_marks.duplicate(true), "changes": _measure_changes.duplicate(true), "metadata": _draft_metadata.duplicate(true)}


func _apply_measure_state(state: Dictionary) -> void:
	for index in _draft_tracks.size():
		var lanes := VoicePaper.lanes(_draft_tracks[index])
		for voice in lanes.size(): lanes[voice].assign(state.notes[index][voice].duplicate(true))
	_repeat_marks = state.repeats.duplicate(true)
	_measure_changes = state.changes.duplicate(true)
	_draft_metadata = state.metadata.duplicate(true)
	_selected = -1
	_range_anchor = -1
	_insert_at_beat = -1.0
	_draft_header_changed()


func _open_repeats() -> void:
	if _editor_paper.bars.is_empty(): return
	if _creating:
		%RepeatDialog.open(_repeat_marks, _editing_measure(), mini(_editor_paper.bars.size(), Repeats.MAX_BARS))
	elif _writer in [MusicXMLWriter, GuitarProWriter]:
		var context: Dictionary = (MusicXMLWriter.repeat_context(_source) if _writer == MusicXMLWriter
			else GuitarProWriter.repeat_context(_source, _song.get("backing", {})))
		if context.is_empty(): _set_status("editor.notes.structure_unavailable")
		else: %RepeatDialog.open(context.marks, _editing_measure(), context.count)


func _change_repeats(marks: Dictionary) -> void:
	if not _creating:
		if _writer in [MusicXMLWriter, GuitarProWriter] and _worker == null:
			_start_job("repeats", _stage_source_repeats.bind(_writer, _source.duplicate(true), marks, _song.get("backing", {})))
		return
	if marks == _repeat_marks: return
	var edits := Repeats.changes(_repeat_marks, marks)
	if edits.is_empty(): return
	_draft_history[_draft_track_index].record({"repeat_edits": edits})
	_repeat_marks = marks
	_draft_header_changed()
	if _format.get_selected_metadata() in ["mid", "midi"] and not marks.is_empty():
		_set_status("editor.repeat.midi")


static func _stage_source_repeats(writer: GDScript, document: Dictionary, marks: Dictionary, backing: Dictionary) -> Dictionary:
	var result: Dictionary = writer.set_repeat_marks(document, marks, backing)
	if result.ok: result.document = document
	return result


func _draft_meter_changed() -> void:
	var meter: Vector2i = METERS[_meter.selected]
	%Pickup.max_value = 4.0 * meter.x / meter.y - %Pickup.step
	_draft_header_changed()


func _pickup_changed() -> void:
	_draft_header_changed()
	if _creating and %Pickup.value > 0.0 and str(_format.get_selected_metadata()) in ["mid", "midi"]:
		_set_status("editor.setup.pickup_midi")


func _draft_header_changed() -> void:
	if _document_loading or _browsing: return
	if not _creating:
		if not _source.get("tempo_editable", false) or _worker != null: return
		var previous := float(_source.bpm)
		if not is_equal_approx(previous, _tempo.value):
			_commit_source_edit({"field": "tempo", "before": previous, "after": _tempo.value})
		return
	_dirty = true
	draft_document_changed.emit()
	audition_source_changed.emit()
	_refresh_preview()
	_refresh_actions()


func _insert() -> void:
	var event := {"midi": _selected_pitch(), "beats": BEATS[_length.selected]}
	if _event_fits_track(event): _insert_event(event)
	else: _set_status("editor.notes.chord_unplayable")


func _insert_rest() -> void:
	if _creating and _worker == null:
		if (_insert_mode or _selected < 0) and _insert_at_beat >= 0.0: _insert_at(-1, _insert_at_beat)
		else: _insert_event({"midi": -1, "beats": BEATS[_length.selected]})


func _insert_at(midi: int, beat: float, fingering := Vector2i(-1, -1), duration := 0.0, written_letter := -1) -> void:
	var beats := duration if duration > 0.0 else float(BEATS[_length.selected])
	beat = maxf(0.0, beat)
	if not _creating:
		var args := [_source_track_id(), beat, midi, beats, fingering.x, fingering.y]
		if _song.get("format") == "musicxml":
			var tuning := _editing_tuning()
			args.append_array([tuning.size(), written_letter, tuning, _active_hand_position()])
		elif _writer == GuitarProWriter and _selected in range(_source_rows.size()):
			args.append(int(_source_rows[_selected]._route[1]))
		if midi >= 0 and _edit_structure("insert_note", args):
			_insert_at_beat = beat + (_selected_duration() if _writer == GuitarProWriter and _selected >= 0 else beats)
			_preview.reveal_editor_entry(beat)
		return
	var event := {"midi": midi, "beats": beats}
	var explicit_string := fingering.x >= 0
	var position := _active_hand_position()
	if _draft.is_empty() and position > 0: event.hand_position = position
	if midi >= 0 and not explicit_string:
		fingering = GuitarMarks.best_fret(midi, _current_tuning(), position, Midi.MAX_FRET)
	if fingering.x >= 0: event["positions"] = {midi: fingering}
	if not _event_fits_track(event):
		_set_status("editor.notes.chord_unplayable")
		return
	if explicit_string and _add_draft_tone_at(beat, midi, fingering): return
	_place_draft_event(event, beat)


func _place_draft_event(event: Dictionary, beat: float) -> void:
	var next: Array[Dictionary] = _draft.duplicate(true)
	var selected := DraftTimeline.place(next, event, beat)
	if selected < 0:
		_set_status("editor.notes.occupied")
		return
	_commit_draft_rows(next, selected)
	_insert_at_beat = beat + float(next[selected].beats)
	_preview.reveal_editor_entry(beat)


func _add_draft_tone_at(beat: float, midi: int, fingering: Vector2i) -> bool:
	var cursor := 0.0
	for index in _draft.size():
		var note := _draft[index]
		if is_equal_approx(cursor, beat) and int(note.midi) >= 0:
			var pitches := _draft_pitches(note)
			if midi in pitches: return false
			pitches.append(midi)
			var positions: Dictionary = note.get("positions", {}).duplicate()
			positions[midi] = fingering
			if not _usable_chord(pitches, positions): return false
			var changed := note.duplicate(true)
			changed.merge({"pitches": pitches, "positions": positions}, true)
			_tone_index = pitches.size() - 1
			_commit_draft_event(index, note, changed, index)
			return true
		if cursor > beat: break
		cursor += float(note.beats)
	return false


static func _keep_guitar_marks(previous: Dictionary, event: Dictionary, pitches: Array) -> void:
	if not pitches.is_empty() and previous.has("rhythm_head"): event.rhythm_head = previous.rhythm_head
	var courtesy: Array = previous.get("courtesy", []).filter(func(pitch: int) -> bool: return pitch in pitches)
	if not courtesy.is_empty(): event.courtesy = courtesy
	for field in ["hand_position", "fine"]:
		if previous.has(field): event[field] = previous[field]
	var fingers := _filter_tone_values(previous.get("fingers", {}), pitches)
	if not fingers.is_empty(): event.fingers = fingers
	var circles: Array = previous.get("circle_strings", []).filter(func(pitch: int) -> bool: return pitch in pitches)
	if not circles.is_empty(): event.circle_strings = circles


static func _remap_guitar_marks(event: Dictionary, old_pitch: int, new_pitch: int) -> void:
	if old_pitch == new_pitch: return
	if old_pitch in event.get("courtesy", []):
		event.courtesy.erase(old_pitch)
		event.courtesy.append(new_pitch)
	if event.get("fingers", {}).has(old_pitch):
		event.fingers[new_pitch] = event.fingers[old_pitch]
		event.fingers.erase(old_pitch)
	if old_pitch in event.get("circle_strings", []):
		event.circle_strings.erase(old_pitch)
		event.circle_strings.append(new_pitch)


func _move_draft_note(midi: int, beat: float, spelling: Vector2i, respell: bool) -> void:
	var next: Array[Dictionary] = _draft.duplicate(true)
	var previous: Dictionary = next[_selected]
	var old_pitch := _selected_line_head().y
	if old_pitch < 0: return
	Phrase.detach_head(next, _selected, old_pitch, INSTRUMENTS[_instrument.selected], _current_tuning())
	var event := Phrase.take_tone(previous, old_pitch)
	if midi != old_pitch:
		event.midi = midi
		event.erase("positions")
		_remap_guitar_marks(event, old_pitch, midi)
		if event.has("techniques"): event.techniques = {midi: event.techniques[old_pitch]}
	if midi != old_pitch or respell:
		event.erase("accidentals")
		if spelling.x >= 0: event.accidentals = {midi: spelling}
	var destination := DraftTimeline.place(next, event, beat, true)
	if destination < 0:
		_set_status("editor.notes.occupied")
		return
	var landed := next[destination]
	# Preserve existing chord fingerings. Only the incoming tone may need a free string.
	if not _event_fits_track(landed) and landed.get("positions", {}).has(midi):
		landed.positions.erase(midi)
	if not _event_fits_track(landed):
		_set_status("editor.notes.chord_unplayable")
		return
	_commit_draft_rows(next, destination, -1, _draft_pitches(landed).find(midi))


func _commit_draft_rows(rows: Array[Dictionary], selected_after: int, anchor_after := -1, tone_after := 0) -> void:
	if rows == _draft: return
	_draft_history[_draft_track_index].record({"voice": _draft_voice,
		"rows_before": _draft.duplicate(true), "rows_after": rows.duplicate(true),
		"selected_before": _selected, "selected_after": selected_after,
		"anchor_before": _range_anchor, "anchor_after": anchor_after,
		"tone_before": _tone_index, "tone_after": tone_after})
	_apply_draft_rows(rows, selected_after, anchor_after, tone_after)


func _apply_draft_rows(rows: Array, selection: int, anchor := -1, tone := 0) -> void:
	_draft.assign(rows.duplicate(true))
	_selected = selection
	_range_anchor = anchor
	_whole_bar_selection = false
	_tone_index = tone
	if _selected >= 0 and not _insert_mode: _length.select(maxi(0, BEATS.find(_current_duration())))
	_after_edit()


func _insert_event(event: Dictionary) -> void:
	var position := _active_hand_position()
	if position > 0:
		event = event.duplicate(true)
		if _draft.is_empty() and not event.has("hand_position"): event.hand_position = position
		if int(event.midi) >= 0 and not event.has("positions") and _draft_pitches(event).size() == 1:
			var bound := GuitarMarks.best_fret(event.midi, _current_tuning(), position, Midi.MAX_FRET)
			if bound.x >= 0: event.positions = {int(event.midi): bound}
	var next := _selected + 1 if _selected >= 0 else _draft.size()
	if Tuplets.crosses(_draft, next):
		_set_status("editor.tuplets.selection")
		return
	_tone_index = 0
	_commit_draft_event(next, {}, event, next)
	_preview.reveal_editor_entry(editor_audition_selection_beat())


func _remove() -> void:
	if _selected < 0: return
	_tone_index = 0
	if _draft[_selected].has("tuplet_stack"):
		var rest := {"midi": -1, "beats": _draft[_selected].beats}
		Tuplets.copy_rhythm(_draft[_selected], rest)
		_commit_draft_event(_selected, _draft[_selected], rest, _selected)
		return
	_commit_draft_event(_selected, _draft[_selected], {}, mini(_selected, _draft.size() - 2))


func _paste_event() -> void:
	if _draft_clipboard.is_empty(): return
	if not _draft_clipboard.all(_event_fits_track):
		_set_status("editor.notes.chord_unplayable")
		return
	var bounds := _draft_selection()
	var destination := -1.0
	if bounds.x < 0:
		destination = _insert_at_beat
	elif _draft[bounds.x].midi < 0 and _draft.slice(bounds.x, bounds.y + 1).all(func(row: Dictionary) -> bool: return row.midi < 0):
		destination = _draft_beat(bounds.x)
	if destination >= 0.0:
		var filled := DraftTimeline.fill_rests(_draft, _draft_clipboard, destination)
		if filled.is_empty():
			_set_status("editor.notes.occupied")
			return
		_accept_phrase(filled.events, filled.first, _draft_clipboard.size())
		return
	var start := bounds.y + 1 if bounds.y >= 0 else _draft.size()
	var changed := Phrase.insert_phrase(_draft, start, _draft_clipboard)
	_accept_phrase(changed, start, _draft_clipboard.size())


func _accept_phrase(changed: Array[Dictionary], start: int, count: int) -> void:
	if changed.is_empty():
		_set_status("editor.notes.structure_unavailable")
		return
	var total := 0
	for track in _draft_tracks:
		for lane: Array in VoicePaper.lanes(track):
			for event: Dictionary in (changed if is_same(_draft, lane) else lane):
				total += maxi(1, event.get("pitches", []).size())
	if total > DraftWriter.MAX_NOTES:
		_set_status("editor.notes.score_limit")
		return
	if not _tuplets_fit_measures(changed, true):
		_set_status("editor.tuplets.invalid")
		return
	_insert_at_beat = -1.0
	_commit_draft_rows(changed, start + count - 1, start if count > 1 else -1)
	_preview.reveal_editor_entry(editor_audition_selection_beat())


func _event_fits_track(event: Dictionary) -> bool:
	var pitches := _draft_pitches(event)
	var allowed := _draft_pitch_range()
	var techniques: Dictionary = event.get("techniques", {})
	if _current_tuning().is_empty() and (not techniques.is_empty() or int(event.get("hand_position", 0)) > 0
		or not event.get("fingers", {}).is_empty() or not event.get("circle_strings", []).is_empty()): return false
	var fixed: Dictionary = event.get("positions", {})
	if not pitches.all(func(pitch: int) -> bool: return pitch >= allowed.x and pitch <= allowed.y) or not _usable_chord(pitches, fixed):
		return false
	if techniques.is_empty(): return true
	var fitted := DraftWriter.draft_fingering(pitches, INSTRUMENTS[_instrument.selected], _current_tuning(), fixed)
	for index in pitches.size():
		if not Techniques.valid_position(techniques.get(pitches[index], ""), fitted[index]): return false
	return true


func _commit_draft_event(index: int, before: Dictionary, after: Dictionary, selected_after: int) -> void:
	if before == after: return
	if before.is_empty() and Phrase.links_next(_draft, index):
		var inserted := _draft.duplicate(true)
		Phrase.split_boundary(inserted, index)
		inserted.insert(index, after)
		_commit_draft_rows(inserted, selected_after)
		return
	if not before.is_empty() and (before.has("written_lines") or before.has("notation_id") \
			or before.has("techniques") or (index > 0 and _draft[index - 1].has("techniques"))):
		var removed: Array = []
		var remaining := [] if after.is_empty() else _draft_pitches(after)
		for pitch: int in _draft_pitches(before):
			if pitch not in remaining or _changed_string(before, after, pitch): removed.append(pitch)
		if not removed.is_empty():
			var edited := _draft.duplicate(true)
			for pitch: int in removed:
				Phrase.detach_head(edited, index, pitch, INSTRUMENTS[_instrument.selected], _current_tuning())
			if after.is_empty():
				edited.remove_at(index)
			else:
				var replacement := after.duplicate(true)
				replacement.erase("written_lines")
				if edited[index].has("written_lines"): replacement.written_lines = edited[index].written_lines
				for pitch: int in removed: Phrase.remove_departing_connections(replacement, pitch)
				edited[index] = replacement
			var selected_tone := clampi(_tone_index, 0, maxi(0, remaining.size() - 1))
			_commit_draft_rows(edited, selected_after, -1, selected_tone)
			return
	_draft_history[_draft_track_index].record({"voice": _draft_voice, "index": index,
		"before": before.duplicate(true), "after": after.duplicate(true),
		"selected_before": _selected, "selected_after": selected_after,
		"tone_before": _tone_index, "tone_after": _tone_index})
	_apply_draft_event(index, before, after, selected_after)


func _changed_string(before: Dictionary, after: Dictionary, pitch: int) -> bool:
	if not after.get("positions", {}).has(pitch): return false
	var pitches := _draft_pitches(before)
	var origin := DraftWriter.draft_fingering(pitches, INSTRUMENTS[_instrument.selected], _current_tuning(), before.get("positions", {}))
	var slot := pitches.find(pitch)
	return slot in range(origin.size()) and origin[slot].x != after.positions[pitch].x


func _detach_draft_track(redo: bool) -> void:
	var action := _draft_history[_draft_track_index].detach(redo)
	_remove_draft_track()
	_draft_history[_draft_track_index].receive(action, redo)


func _step_draft_history(redo: bool) -> void:
	var history := _draft_history[_draft_track_index]
	var action := history.peek(redo)
	if action.is_empty(): return
	if action.has("measure_before"):
		var expected: Dictionary = action.measure_before if redo else action.measure_after
		if _measure_state() != expected or not EditHistory.advance_measure(_draft_history, action, redo):
			_set_status("editor.notes.structure_unavailable")
			return
		_apply_measure_state(action.measure_after if redo else action.measure_before)
		return
	if action.has("copied_track"):
		if redo and not can_add_track(): return
		if not redo and _draft_tracks.size() < 2: return
		if redo:
			var restored_history := history.restore(redo)
			var restored_track: Dictionary = action.track
			action.erase("track")
			_append_draft_copy(restored_track, restored_history)
		else:
			action.track = _draft_tracks[_draft_track_index]
			_detach_draft_track(redo)
		_refresh_history_controls()
		return
	if action.has("deleted_track"):
		if redo:
			_detach_draft_track(redo)
		else:
			var index := _draft_track_index + int(action.after_neighbor)
			var previous := range(_draft_tracks.size())
			var next := previous.duplicate()
			next.insert(index, -1)
			_draft_metadata = ExtParts.remap_track_metadata(_draft_metadata, previous, next)
			for field: String in action.labels:
				var labels: Dictionary = _draft_metadata.get(field, {})
				labels["gp-track-%d" % index] = action.labels[field]
				_draft_metadata[field] = labels
			_draft_tracks.insert(index, action.deleted_track)
			_draft_history.insert(index, history.restore(redo))
			_draft_track_index = index
			_refresh_draft_tracks()
			_select_draft_track(index)
		_refresh_history_controls()
		return
	if action.has("track_name"):
		history.advance(redo)
		_apply_draft_track_name(str(action.after if redo else action.before))
		return
	if action.has("repeat_edits"):
		Repeats.apply_changes(_repeat_marks, action.repeat_edits, redo)
		history.advance(redo)
		_draft_header_changed()
		return
	_choose_draft_voice(int(action.get("voice", 0)))
	if action.has("rows_before"):
		var rows: Array = action.rows_after if redo else action.rows_before
		if not rows.all(_event_fits_track):
			_set_status("editor.notes.chord_unplayable")
			return
		history.advance(redo)
		_apply_draft_rows(rows, action.selected_after if redo else action.selected_before,
			int(action.get("anchor_after" if redo else "anchor_before", -1)),
			int(action.get("tone_after" if redo else "tone_before", 0)))
		return
	var restored: Dictionary = action.after if redo else action.before
	if not restored.is_empty() and not _event_fits_track(restored):
		_set_status("editor.notes.chord_unplayable")
		return
	history.advance(redo)
	_tone_index = int(action.get("tone_after" if redo else "tone_before", 0))
	if redo:
		_apply_draft_event(action.index, action.before, action.after, action.selected_after)
	else:
		_apply_draft_event(action.index, action.after, action.before, action.selected_before)


func _step_history(redo: bool) -> void:
	if _worker != null: return
	if not _lifted_note.is_empty(): _set_note_entry(false)
	if _creating: _step_draft_history(redo)
	else: _step_source_history(redo)
	if _insert_mode: _insert_at_beat = -1.0


func _apply_draft_event(index: int, before: Dictionary, after: Dictionary, selection: int) -> void:
	if before.is_empty(): _draft.insert(index, after.duplicate(true))
	elif after.is_empty(): _draft.remove_at(index)
	else: _draft[index] = after.duplicate(true)
	_selected = clampi(selection, -1, _draft.size() - 1)
	_range_anchor = -1
	if _selected >= 0 and not _insert_mode: _length.select(BEATS.find(_current_duration()))
	_after_edit()


func _change_note() -> void:
	if _populating or _worker != null or _selected < 0 or _selected >= _rows().size(): return
	if _creating:
		var pitches := _draft_pitches(_draft[_selected])
		var pitch := _selected_pitch()
		if pitch < 0: pitches.clear()
		elif pitches.is_empty(): pitches.append(pitch)
		else:
			if not _replace_selected_pitch(pitch, _selected_line_head().y): _refresh_tones()
			return
		if not _usable_chord(pitches, _selected_positions(pitches)):
			_set_status("editor.notes.chord_unplayable")
			_refresh_tones()
			return
		_set_draft_event(pitches)
	else:
		var note: Dictionary = _rows()[_selected]
		if int(note.midi) == _selected_pitch(): return
		var position := _tab_target_for_selected_note()
		var sounding := int(position.get("midi", note.midi))
		if not _replace_selected_pitch(sounding + _selected_pitch() - int(note.midi), sounding):
			_pitch_choices(int(note.midi))


func _step_selected_pitch(semitones: int) -> void:
	if _range_anchor >= 0 and _range_anchor != _selected:
		if _creating: _transpose_draft_range(semitones)
		else: _edit_source_range(&"set_pitch", semitones)
		return
	if _pitch.disabled or _selected < 0 or _pitch.selected < 0 or _selected_pitch() < 0: return
	var target := _selected_pitch() + semitones
	if target < 0: return
	if absi(semitones) == 12:
		var actual := _selected_pitch()
		if _creating:
			var allowed := _draft_pitch_range()
			if target < allowed.x or target > allowed.y:
				_set_status("editor.notes.octave_range")
				return
		else:
			if target > 127 or target < 12:
				_set_status("editor.notes.octave_range")
				return
			var position := _tab_target_for_selected_note()
			if not position.is_empty(): actual = int(position.midi)
		var next_beat := _insert_at_beat
		var fingering := Vector2i(-1, -1)
		if _creating and _draft_pitches(_draft[_selected]).size() == 1:
			fingering = GuitarMarks.best_fret(actual + semitones, _current_tuning(), _active_hand_position(), Midi.MAX_FRET)
		_replace_selected_pitch(actual + semitones, actual, fingering)
		if _insert_mode: _insert_at_beat = next_beat
		return
	for index in _pitch.item_count:
		if int(_pitch.get_item_metadata(index)) != target: continue
		_pitch.select(index)
		_change_note()
		return


func _step_draft_duration(factor: float) -> void:
	if _worker != null: return
	var target := BEATS.find(_current_duration() * factor)
	if target >= 0: _choose_duration(target)


func _source_track_id(track: Dictionary = {}) -> String:
	if track.is_empty(): track = _track
	if _song.get("format") != "musicxml": return str(track.get("id", ""))
	var parts: PackedStringArray = _source.get("parts", PackedStringArray())
	var index := int(track.get("source_track_index", -1))
	var part_id := str(track.get("editor_source_part_id", ""))
	return parts[index] if part_id.is_empty() and index in range(parts.size()) else part_id


func _source_track_name(track: Dictionary = {}) -> String:
	if track.is_empty(): track = _track
	var name := str(track.get("name", ""))
	return str(_source.get("part_names", {}).get(_source_track_id(track), name)) if _writer == MusicXMLWriter else name


func _source_range_rows() -> Array[int]:
	var selected: Array[int] = []
	if _selected not in range(_source_rows.size()): return selected
	# Single selection targets just one note, not every note in its chord.
	if _range_anchor < 0 or _range_anchor == _selected:
		selected.append(_selected)
		return selected
	if _range_anchor >= _source_rows.size(): return selected
	var first := _source_row_beat(_range_anchor)
	var last := _source_row_beat(_selected)
	if first < 0.0 or last < 0.0: return selected
	for index in _source_rows.size():
		var beat := _source_row_beat(index)
		if beat >= minf(first, last) and beat <= maxf(first, last): selected.append(index)
	return selected


func _source_row_beat(index: int) -> float:
	if _edits_midi_paper(): return float(_source_rows[index].beat)
	return float(_visible_source_paper().get("written_beats", {}).get(index, -1.0))


func _edit_source_range(method: StringName, value: Variant = null) -> void:
	if _worker != null: return
	if _writer == null or not _writer.has_method(method):
		_set_status("editor.notes.structure_unavailable")
		return
	var indices: Array[int] = []
	for row in _source_range_rows(): indices.append(_source_rows[row].index)
	if indices.is_empty(): return
	_start_job("edit_range", _stage_range_change.bind(_writer, _source, indices, method, value, _selected, _range_anchor))


## Resolve indices before dispatch. Keep a failed operation off the live document,
## and preserve both ends so another keystroke still edits the whole selection.
static func _stage_range_change(writer: GDScript, source: Dictionary, indices: Array[int],
		method: StringName, value: Variant, selected: int, anchor: int) -> Dictionary:
	var changed := source.duplicate(true)
	if writer == MidiWriter:
		var result := MidiWriter.edit_range(changed, indices, method, value)
		if not result.ok or result.get("unchanged", false): return result
	else:
		# Native writers use document ordinals. Remove from the right, or
		# vacate the outermost pitch first when transposing simultaneous notes.
		if method == &"set_pitch":
			indices.sort_custom(func(a: int, b: int) -> bool:
				return (int(source.notes[a].midi) - int(source.notes[b].midi)) * int(value) > 0)
		else:
			indices.sort()
			indices.reverse()
		for index in indices:
			var args := [changed, index]
			if method == &"set_pitch": args.append(int(source.notes[index].midi) + int(value))
			elif method == &"set_duration": args.append(float(value))
			var result: Dictionary = writer.callv(method, args)
			if not result.get("ok", false): return result
	var after := {"data": changed}
	if method != &"remove_note":
		after.selection = selected
		after.anchor = anchor
	return {"ok": true, "after": after}


func _edit_structure(method: StringName, args: Array) -> bool:
	if _worker != null or not _source.get("ok", false): return false
	if not _writer.has_method(method):
		_set_status("editor.notes.structure_unavailable")
		return false
	var after := _source.duplicate(true)
	var result: Dictionary = _writer.callv(method, [after] + args)
	if not result.get("ok", false):
		_set_status(str(result.get("error", "editor.notes.structure_unavailable")))
		return false
	var selection := int(result.get("note_index", result.get("index", -1)))
	var rest := _harmony_rest if method in [&"set_harmony", &"set_guitar_mark"] else Vector2i(-1, -1)
	var mark := _harmony_mark if method == &"set_harmony" else Vector3i(-1, -1, -1)
	var choice := _harmony_choice if method == &"set_harmony" else -1
	_commit_source_edit({"field": "document", "before": {"data": _source, "selection": _selected, "harmony_rest": rest,
		"harmony_mark": mark, "harmony_choice": choice},
		"after": {"data": after, "source_index": selection, "harmony_rest": rest, "harmony_mark": mark,
			"harmony_choice": choice}})
	return true


func _commit_source_edit(action: Dictionary) -> bool:
	action["track"] = _track
	if not _apply_source_edit(action, action.after): return false
	_source_history.record(action)
	_refresh_history_controls()
	return true


func _step_source_history(redo: bool) -> void:
	var action := _source_history.peek(redo)
	if action.is_empty(): return
	if not _apply_source_edit(action, action.after if redo else action.before): return
	_source_history.advance(redo)
	_refresh_history_controls()


func _apply_source_edit(action: Dictionary, value: Variant) -> bool:
	_edited_paper.erase("written")
	var result: Dictionary
	var target: Dictionary = value.get("track", action.track) if value is Dictionary else action.track
	if not is_same(target, _track): _set_source_track(target)
	if action.field == "document":
		_pending_repeat_bars = value.get("repeat_bars", Vector2i(-1, -1))
		_source = value.data.duplicate(true)
		_range_anchor = -1
		_select_source_rows()
		_selected = int(value.get("selection", -1))
		if value.has("source_index"):
			for index in _source_rows.size():
				if int(_source_rows[index].index) != int(value.source_index): continue
				_selected = index
				break
		if _selected >= 0:
			_range_anchor = int(value.get("anchor", -1))
			_select_note(_selected, 0, _range_anchor >= 0)
		else:
			_harmony_rest = value.get("harmony_rest", Vector2i(-1, -1))
		_harmony_mark = value.get("harmony_mark", Vector3i(-1, -1, -1))
		_harmony_choice = value.get("harmony_choice", -1)
		_source_harmony.clear()
		if %Inspector.visible: _refresh_chord_editor()
		result = {"ok": true}
	elif action.field == "tempo":
		result = _writer.set_bpm(_source, float(value))
		if result.ok: AudioTimeline.stage(_source, _song.get("backing", {}))
		_tempo.set_value_no_signal(float(_source.bpm))
	else:
		var index: int = action.row
		if index < 0 or index >= _source_rows.size(): return false
		var note: Dictionary = _source_rows[index]
		result = _writer.set_pitch(_source, int(note.index), int(value))
		_select_note(index)
	_set_status("" if result.get("ok", false) else str(result.get("error", "editor.musicxml.pitch_error")))
	_dirty = bool(_source.get("dirty", false))
	if result.get("ok", false):
		_revision_serial += 1
		audition_source_changed.emit()
		_request_midi_preview(action.field == "document")
		draft_document_changed.emit()
	_refresh_actions()
	return result.get("ok", false)


func _after_edit() -> void:
	_cancel_slur()
	%ChangeString.set_pressed_no_signal(false)
	_dirty = true
	if _creating: audition_source_changed.emit()
	_set_status("")
	if _creating: _refresh_tones()
	_refresh_preview()
	_refresh_actions()


static func _draft_pitches(event: Dictionary) -> Array:
	return event.get("pitches", [] if int(event.midi) < 0 else [int(event.midi)]).duplicate()


func _set_draft_event(pitches: Array) -> void:
	var event := {"midi": -1 if pitches.is_empty() else int(pitches[0]), "beats": _draft[_selected].beats}
	if pitches.size() > 1:
		event["pitches"] = pitches
		if _draft[_selected].has("strum"): event["strum"] = _draft[_selected].strum
	for field in ["notation_id", "written_lines", "written_beats", "tuplet_stack", "beam_break"]:
		if _draft[_selected].has(field): event[field] = _draft[_selected][field]
	if _draft[_selected].has("harmony"): event["harmony"] = _draft[_selected].harmony
	var positions := _selected_positions(pitches)
	if not positions.is_empty(): event["positions"] = positions
	_keep_guitar_marks(_draft[_selected], event, pitches)
	var signs := _filter_tone_values(_draft[_selected].get("accidentals", {}), pitches)
	if not signs.is_empty(): event["accidentals"] = signs
	var techniques := _filter_tone_values(_draft[_selected].get("techniques", {}), pitches)
	if not techniques.is_empty(): event["techniques"] = techniques
	_commit_draft_event(_selected, _draft[_selected], event, _selected)


func _refresh_tones() -> void:
	_refresh_chord_editor()
	_tone.clear()
	if _selected < 0:
		_pitch_choices(DEFAULT_PITCHES[_instrument.selected])
		_refresh_technique_selection()
		return
	var pitches := _draft_pitches(_draft[_selected])
	var spellings := _selection_spellings()
	for pitch: int in pitches: _tone.add_item(_display.spelling(PitchSpelling.name_with_octave(pitch, spellings[pitch % 12])))
	_tone_index = clampi(_tone_index, 0, maxi(0, pitches.size() - 1))
	if pitches.is_empty(): _pitch_choices(-1)
	else:
		_tone.select(_tone_index)
		_pitch_choices(int(pitches[_tone_index]))
	_refresh_technique_selection()


func _select_tone(index: int) -> void:
	%ChangeString.set_pressed_no_signal(false)
	_tone_index = index
	_refresh_tones()
	_refresh_draft_paper_selection()


func _selected_positions(pitches: Array) -> Dictionary:
	return _filter_tone_values(_draft[_selected].get("positions", {}), pitches)


static func _filter_tone_values(previous: Dictionary, pitches: Array) -> Dictionary:
	var values := {}
	for pitch: int in pitches:
		if previous.has(pitch): values[pitch] = previous[pitch]
	return values


func _refresh_technique_selection() -> void:
	var marks := []
	var context := {}
	var source_gp := not _creating and _writer in [GuitarProWriter, LegacyGuitarProWriter]
	var curve_item := Techniques.KEYS.size() + 1
	if source_gp and _technique.item_count == curve_item:
		_technique.add_item(tr("editor.technique.bend_curve"))
		_technique.add_item(tr("editor.technique.native_harmonic"))
		_technique.add_item(tr("editor.technique.legato_slide"))
		_technique.get_popup().set_item_as_checkable(curve_item + 2, true)
	while not source_gp and _technique.item_count > curve_item:
		_technique.remove_item(curve_item)
	if _creating and _selected >= 0 and _selected < _draft.size():
		var pitches := _draft_pitches(_draft[_selected])
		if _tone_index < pitches.size():
			marks = Techniques.keys(_draft[_selected].get("techniques", {}).get(pitches[_tone_index], ""))
	elif not _creating:
		context = _source_technique_context()
		marks = context.get("marks", []).duplicate()
		var link: String = context.get("connection", {}).get("active", "")
		if not link.is_empty() and link not in marks: marks.append(link)
	var selection := Techniques.KEYS.find(marks[0]) + 1 if marks.size() == 1 else 0
	if source_gp and marks == ["legato_slide"]: selection = curve_item + 2
	_technique.select(selection)
	_technique.text = Locale.count("editor.technique.multiple", marks.size()) if marks.size() > 1 else _technique.get_item_text(selection)
	if context.get("custom_bend", false) and marks.is_empty(): _technique.text = tr("editor.technique.bend_curve")
	if source_gp and _technique.item_count > curve_item:
		_technique.set_item_disabled(curve_item, not context.get("editable", false) or not context.get("curve_editable", true))
	if source_gp:
		_technique.set_item_disabled(curve_item + 1, not context.get("harmonic_editable", false))
		_technique.set_item_disabled(curve_item + 2, "legato_slide" not in context.get("connection", {}).get("options", []))
		_technique.get_popup().set_item_checked(curve_item + 2, "legato_slide" in marks)
		if not context.get("harmonic", {}).is_empty() and marks.is_empty():
			_technique.text = tr("editor.technique.native_harmonic")
	for index in range(1, mini(_technique.item_count, curve_item)):
		var technique: String = Techniques.KEYS[index - 1]
		var menu := _technique.get_popup()
		menu.set_item_checked(index, technique in marks)
		var disabled := false
		if not _creating:
			if technique in Techniques.CONNECTIONS:
				disabled = technique not in context.get("connection", {}).get("options", [])
			else:
				disabled = (source_gp and not bool(context.get("editable", false))) \
					or (technique == "natural_harmonic" and bool(context.get("protected_harmonic", false))) \
					or technique in context.get("unavailable", []) and technique not in marks
		if not _creating and _writer == MusicXMLWriter and technique not in Techniques.CONNECTIONS:
			disabled = disabled or context.get("protected", {}).has(Techniques._family(technique))
		menu.set_item_disabled(index, disabled)


func _source_technique_context() -> Dictionary:
	if _writer not in [MusicXMLWriter, GuitarProWriter, LegacyGuitarProWriter] or _selected not in range(_source_rows.size()): return {}
	var current: Dictionary = _edited_paper.get("written", _source)
	return _writer.guitar_technique_context(current, int(_source_rows[_selected].index))


func _edit_gp_bend(curve: Dictionary) -> void:
	if _writer in [GuitarProWriter, LegacyGuitarProWriter] and _selected in range(_source_rows.size()):
		_edit_structure("set_bend_curve", [int(_source_rows[_selected].index), curve])


func _edit_legacy_bend(points: Array) -> void:
	if _writer == LegacyGuitarProWriter and _selected in range(_source_rows.size()):
		_edit_structure("set_legacy_bend_points", [int(_source_rows[_selected].index), points])


func _edit_native_harmonic(specification: Dictionary) -> void:
	if _selected in range(_source_rows.size()):
		_edit_structure("set_native_harmonic", [int(_source_rows[_selected].index), specification])


func _select_technique(index: int) -> void:
	if _worker != null or _selected < 0 or index not in range(_technique.item_count): return
	if not _creating:
		var context := _source_technique_context()
		if not context.is_empty():
			var note_index := int(_source_rows[_selected].index)
			var native_link: String = context.get("connection", {}).get("active", "")
			if index == Techniques.KEYS.size() + 1:
				if _writer == LegacyGuitarProWriter and context.has("points"): _legacy_bend_dialog.present(context.points)
				else: _gp_bend_dialog.present(context.get("bends", {}))
			elif index == Techniques.KEYS.size() + 2:
				var fret := int(_source_rows[_selected].get("paper_fret", 12))
				_native_harmonic_dialog.present(context.get("harmonic", {}), fret, context.get("harmonic_options", {}))
			elif index == Techniques.KEYS.size() + 3:
				_edit_structure("set_guitar_connection", [note_index, "" if native_link == "legato_slide" else "legato_slide"])
			elif index > 0 and Techniques.KEYS[index - 1] in Techniques.CONNECTIONS:
				var mark: String = Techniques.KEYS[index - 1]
				_edit_structure("set_guitar_connection", [note_index, "" if mark == native_link else mark])
			elif index == 0 and not native_link.is_empty():
				_edit_structure("set_guitar_connection", [note_index, ""])
			else:
				var marks: Array = context.marks.filter(func(mark: String) -> bool: return mark not in Techniques.CONNECTIONS and mark != "legato_slide")
				var next := Techniques.toggle(marks, Techniques.KEYS[index - 1]) if index > 0 else []
				if next != marks: _edit_structure("set_guitar_techniques", [note_index, next])
		_refresh_technique_selection()
		return
	var event := _draft[_selected].duplicate(true)
	var pitches := _draft_pitches(event)
	if _tone_index >= pitches.size(): return
	var pitch: int = pitches[_tone_index]
	var techniques: Dictionary = event.get("techniques", {})
	var marks := Techniques.toggle(techniques.get(pitch, ""), Techniques.KEYS[index - 1]) if index > 0 else []
	if marks.is_empty():
		techniques.erase(pitch)
	else:
		var positions := _selected_positions(pitches)
		var assigned := DraftWriter.draft_fingering(pitches, INSTRUMENTS[_instrument.selected], _current_tuning(), positions)
		if assigned.size() != pitches.size() or not Techniques.valid_position(marks, assigned[_tone_index]):
			_show_technique_position_issue(marks)
			_refresh_technique_selection()
			return
		var connection := Techniques.connection(marks)
		if not connection.is_empty() and not _can_connect_to_next(connection, assigned[_tone_index]):
			_set_status("editor.technique.connection_invalid")
			_refresh_technique_selection()
			return
		if "natural_harmonic" in marks or "slide_in_from_below" in marks or "slide_out_down" in marks:
			positions[pitch] = assigned[_tone_index]
			event["positions"] = positions
		techniques[pitch] = marks[0] if marks.size() == 1 else marks
	if techniques.is_empty(): event.erase("techniques")
	else: event["techniques"] = techniques
	_commit_draft_event(_selected, _draft[_selected], event, _selected)
	if index > 0 and _format.get_selected_metadata() == "mid":
		_set_status("editor.technique.midi_unsupported")


func _show_technique_position_issue(marks: Variant) -> void:
	if "natural_harmonic" in Techniques.keys(marks): _set_status("editor.technique.harmonic_frets")
	else: _set_status("editor.technique.slide_lower_fret")


func _selected_line_head() -> Vector2i:
	if _selected < 0 or _selected >= _rows().size(): return Vector2i(-1, -1)
	var event: Dictionary = _rows()[_selected]
	var pitches := NotationLines.pitches(event)
	if pitches.is_empty(): return Vector2i(-1, -1)
	return Vector2i(_selected, pitches[clampi(_tone_index, 0, pitches.size() - 1)])


func _apply_accidental(alter: int) -> void:
	var head := _selected_line_head()
	if head.x < 0: return
	if not _creating:
		_edit_structure("set_accidental", [int(_source_rows[head.x].index), alter])
		_preview.grab_focus()
		return
	var spelling: Vector2i = _selection_spellings()[posmod(head.y, 12)]
	var midi := head.y - spelling.y + alter
	var allowed := _draft_pitch_range()
	if midi not in range(allowed.x, allowed.y + 1):
		_set_status("editor.notes.octave_range")
		return
	var cursor := _insert_at_beat
	_replace_selected_pitch(midi, head.y, Vector2i(-1, -1), Vector2i(spelling.x, alter))
	if _insert_mode: _insert_at_beat = cursor
	_preview.grab_focus()


func _quick_tie() -> void:
	var origin := _selected_line_head()
	if origin.x < 0: return
	_cancel_slur()
	if _creating:
		var rows: Array[Dictionary] = _draft.duplicate(true)
		var extend := origin.x + 1 == rows.size()
		if extend:
			var continuation := {"midi": origin.y, "beats": _current_duration()}
			var positions := _selected_positions([origin.y])
			if not positions.is_empty(): continuation["positions"] = positions
			rows.append(continuation)
		if NotationLines.toggle(rows, "tie", origin, Vector2i(origin.x + 1, origin.y)):
			_commit_draft_rows(rows, origin.x + 1 if extend else origin.x)
			if extend: _insert_at_beat = _next_note_beat()
		else: _set_status("editor.lines.same_pitch")
	else:
		# The writer checks the next onset in this voice and resolves a chord's matching pitch.
		_edit_structure("set_notation_line", ["tie", int(_source_rows[origin.x].index), -1])
	_preview.grab_focus()


func _cancel_slur() -> void:
	_slur_origin = Vector2i(-1, -1)
	%SlurQuick.set_pressed_no_signal(false)


func _begin_slur() -> void:
	if not %SlurQuick.button_pressed:
		_cancel_slur()
		_set_status("")
		return
	_set_note_entry(false)
	_slur_origin = _selected_line_head()
	_set_status("editor.lines.choose_first" if _slur_origin.x < 0 else "editor.lines.choose_last")
	_preview.grab_focus()


func _pick_slur_endpoint() -> void:
	var target := _selected_line_head()
	if target.x < 0: return
	if _slur_origin.x < 0:
		_slur_origin = target
		_set_status("editor.lines.choose_last")
		return
	if target.x <= _slur_origin.x:
		_set_status("editor.lines.choose_last")
		return
	var origin := _slur_origin
	_cancel_slur()
	if _creating:
		var rows: Array[Dictionary] = _draft.duplicate(true)
		if NotationLines.toggle(rows, "slur", origin, target): _commit_draft_rows(rows, target.x)
	else:
		_edit_structure("set_notation_line", ["slur", int(_source_rows[origin.x].index), int(_source_rows[target.x].index)])


func _can_connect_to_next(technique: String, origin: Vector2i) -> bool:
	if _selected + 1 >= _draft.size(): return false
	var following: Dictionary = _draft[_selected + 1]
	var targets := DraftWriter.draft_fingering(_draft_pitches(following), INSTRUMENTS[_instrument.selected],
		_current_tuning(), following.get("positions", {}))
	return targets.any(func(position: Vector2i) -> bool: return Techniques.accepts_connection(technique, origin, position))


func _usable_chord(pitches: Array, positions := {}) -> bool:
	var used := {}
	for pitch: int in pitches:
		if used.has(pitch): return false
		used[pitch] = true
	if pitches.is_empty(): return positions.is_empty()
	if _instrument.selected >= 2: return positions.is_empty()
	return DraftWriter.draft_fingering(pitches, INSTRUMENTS[_instrument.selected], _current_tuning(), positions).size() == pitches.size()


func _add_tone() -> void:
	if _selected < 0: return
	var pitches := _draft_pitches(_draft[_selected])
	if pitches.is_empty(): return
	var pitch_range := _draft_pitch_range()
	var center := int(pitches[0])
	for step: int in [4, 3, 7, 12, -5, -7, -12, 2, -2]:
		var added := center + step
		if added < pitch_range.x or added > pitch_range.y or not _usable_chord(pitches + [added], _selected_positions(pitches)): continue
		pitches.append(added)
		_tone_index = pitches.size() - 1
		_set_draft_event(pitches)
		return
	_set_status("editor.notes.chord_unplayable")


func _delete_tone() -> void:
	if _selected < 0: return
	var pitches := _draft_pitches(_draft[_selected])
	if pitches.size() < 2: return
	pitches.remove_at(_tone_index)
	# Keep the original selection for undo. _refresh_tones clamps it after deletion.
	_set_draft_event(pitches)


func _draft_measures(written: float) -> Array[Dictionary]:
	var key := _draft_key_signature()
	return MeasureMap.build(METERS[_meter.selected], Vector2i(key.key_fifths, int(key.key_mode == "minor")),
		_tempo.value, %Pickup.value, written, maxi(1, Repeats.count(_repeat_marks)), _measure_changes)


func _refresh_preview() -> void:
	if not _creating:
		var track: Dictionary = _midi_preview if _edits_midi_paper() else _edited_paper.get("track", _track)
		if is_same(track, _track) and not _editing_xml_harmony(): _preview.set_score(_song, track)
		else: _show_revision_paper(track)
		_apply_notation()
		_refresh_source_paper_selection()
		return
	var draft_track := _draft_tracks[_draft_track_index]
	var instrument_index := _instrument.selected
	var tuning := _current_tuning()
	var harmony_marks: Array[Dictionary] = []
	var meter: Vector2i = METERS[_meter.selected]
	var pickup: float = %Pickup.value
	var headers := _draft_measures(VoicePaper.duration(draft_track) + 0.000002)
	if headers.is_empty(): return
	var length := float(headers[-1].start) + float(headers[-1].width)
	var meter_map: Array[Dictionary] = []
	var keys: Array[Dictionary] = []
	var speeds: Array[Dictionary] = []
	for index in headers.size():
		var header: Dictionary = headers[index]
		if index == 0 or (index == 1 and pickup > 0.0) or header.change.has("meter"):
			meter_map.append({"beat": header.start, "numerator": header.numerator, "denominator": header.denominator})
		if index == 0 or header.change.has("key"):
			keys.append({"tick": header.start, "signature": {"key_fifths": header.key_fifths, "key_mode": "minor" if header.key_minor else "major"}})
		if index == 0 or header.change.has("bpm"):
			speeds.append({"beat": header.start, "bpm": header.bpm})
			if index > 0:
				harmony_marks.append({"kind": "tempo", "beat": header.start, "staff": 0, "voice": 0,
					"bpm": header.bpm, "unit": 4, "dots": 0, "printed": true})
	var data := {"id": "gp-track-%d" % _draft_track_index, "name": _draft_track_title(draft_track),
		"bpm": _tempo.value, "beats_per_bar": meter.x, "program": [24, 33, 0, 0][instrument_index],
		"meter_map": meter_map, "tempo_map": speeds, "length_beats": length,
		"draft_instrument": draft_track.instrument,
		"string_count": maxi(1, tuning.size()), "tuning": tuning}
	data.score_marks = harmony_marks
	VoicePaper.project(data, draft_track, keys, _draft_voice, %BeamGrouping.selected + 1, _draft_paper_heads)
	if not %PrintTempo.button_pressed:
		harmony_marks.push_front({"kind": "tempo", "beat": 0.0, "staff": 0, "voice": 0,
			"bpm": _tempo.value, "unit": 4, "dots": 0, "printed": false})
	if pickup > 0.0: data.score_bars[0]["pickup"] = true
	harmony_marks.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return a.beat < b.beat)
	var harmony_bar := 0
	for mark: Dictionary in harmony_marks:
		while harmony_bar + 1 < data.score_bars.size():
			var following := float(data.score_bars[harmony_bar + 1].beat)
			if following > mark.beat or (mark.get("duration_end", false) and is_equal_approx(following, mark.beat)): break
			harmony_bar += 1
		mark.bar = harmony_bar
		mark.beat -= float(data.score_bars[harmony_bar].beat)
	data.score_spans.append_array(Repeats.apply_to_paper(_repeat_marks, data.score_bars))
	var song := {"path": "unsaved:%d" % _draft_generation, "title": draft_document_title()}
	if _draft_metadata.is_empty():
		_preview.set_score(song, data)
	else:
		var proof := AuthoredText.preview(song, data, draft_metadata(), TranslationServer.get_locale())
		_preview.set_score(proof.song, proof.track)
	var active_heads := {}
	for index in _draft_paper_heads.size():
		if _draft_paper_heads[index].x >= 0: active_heads[index] = true
	_editor_paper.restrict_selection_to(active_heads, active_heads.size() < _draft_paper_heads.size())
	_apply_notation()
	_refresh_draft_paper_selection()


func _show_revision_paper(track: Dictionary) -> void:
	var info: Dictionary = _song.get("metadata", {})
	if not metadata_working_document().is_empty():
		info = ExtParts.working_metadata(_source, info)
	elif _writer == GuitarProWriter and _source.has("_original_track_refs"):
		info = GuitarProWriter.working_metadata(_source, info)
	elif _writer == LegacyGuitarProWriter and _source.has("_source_slots"):
		info = LegacyGuitarProWriter.remap_track_metadata(info, _source._source_slots, _source._source_track_count,
			_source.get("_measure_labels", {}))
	if info.is_empty() and not _editing_xml_harmony():
		_preview.set_score(_song, track)
		return
	var paper_track := track.duplicate()
	paper_track.score_marks = track.get("score_marks", []).duplicate(true)
	if not info.is_empty(): AuthoredText.Library.apply_score_labels(paper_track, info)
	if _editing_xml_harmony():
		for mark: Dictionary in paper_track.score_marks:
			if mark.get("kind", "") != "chord": continue
			mark["_editor_text_key"] = "harmony:%d:%d:%d" % [int(mark.bar), roundi(float(mark.beat) * 960.0), int(mark.get("staff", 0)) + 1]
	_preview.set_score(_song, paper_track)


func _select_notation(index: int) -> void:
	if index < 0 or index >= Preview.NOTATIONS.size() or _notation_picker.is_item_disabled(index): return
	set_preferred_notation(Preview.NOTATIONS[index])
	notation_preference_changed.emit(_preferred_notation)


func set_preferred_notation(mode: String) -> void:
	_preferred_notation = mode if mode in Preview.NOTATIONS else "both"
	%ChangeString.button_pressed = false
	_apply_notation()
	_refresh_actions()


func _apply_notation() -> void:
	var supports_tab: bool = not _current_tuning().is_empty() if _creating else _preview.can_show_tab()
	var mode := _preferred_notation if supports_tab else "staff"
	_notation_picker.set_item_disabled(0, not supports_tab)
	_notation_picker.set_item_disabled(2, not supports_tab)
	_notation_picker.select(Preview.NOTATIONS.find(mode))
	_preview.set_notation_mode(mode)


func _extend_paper_selection(head_index: int) -> void:
	if %SlurQuick.button_pressed: return
	if _creating and _insert_mode: _set_note_entry(false)
	_select_paper_note(head_index, true)


func _select_staff_note(head_index: int) -> void:
	var selecting_slur: bool = %SlurQuick.button_pressed
	if _select_paper_note(head_index) and not selecting_slur and not %ChangeString.disabled:
		%ChangeString.button_pressed = true


func _paper_address(head_index: int) -> Vector2i:
	if head_index < 0: return Vector2i(-1, 0)
	var selected := Vector2i(-1, 0)
	if _creating and head_index < _draft_paper_heads.size():
		selected = _draft_paper_heads[head_index]
	elif _edits_midi_paper():
		var notes: Array = _midi_preview.get("notes", [])
		if head_index < notes.size():
			selected.x = int(_midi_rows_by_id.get(int(notes[head_index].midi_source_note_id), -1))
	else: selected.x = int(_visible_source_paper().heads.get(head_index, -1))
	return selected


func _select_paper_note(head_index: int, extend := false) -> bool:
	if _document_loading or _worker != null or _paper_pending: return false
	var selected := _paper_address(head_index)
	if selected.x < 0: return false
	_preview.grab_focus()
	_select_note(selected.x, selected.y, extend)
	if %SlurQuick.button_pressed:
		_pick_slur_endpoint()
	return true


func _edits_midi_paper() -> bool:
	return not _creating and _song.get("format", "") == "midi"


func _reset_midi_preview() -> void:
	_midi_projection.cancel()
	_paper_pending = false
	_pending_repeat_bars = Vector2i(-1, -1)
	_set_midi_preview(_track if _edits_midi_paper() else {})


func _set_midi_preview(track: Dictionary) -> void:
	_midi_preview = track
	_midi_paper_indices.clear()
	var notes: Array = track.get("notes", [])
	for index in notes.size(): _midi_paper_indices[int(notes[index].midi_source_note_id)] = index


func _active_hand_position() -> int:
	if not _creating:
		for i in range(mini(_selected, _source_rows.size() - 1), -1, -1):
			var position: int = _source_rows[i].get("_onset_marks", {}).get("hand_position", {}).get("value", 0)
			if position > 0: return position
		return 0
	if _draft_tracks.is_empty(): return 0
	return GuitarMarks.at_event(_draft, _selected, int(_draft_tracks[_draft_track_index].get("entry_position", 0)))


func _choose_hand_position(index: int) -> void:
	if not _creating:
		_edit_selected_guitar_mark("hand_position", index)
		return
	if _current_tuning().is_empty(): return
	if _selected not in range(_draft.size()):
		_draft_tracks[_draft_track_index].entry_position = index
	else:
		var event := _draft[_selected].duplicate(true)
		event.hand_position = index
		var pitches := _draft_pitches(event)
		if pitches.size() == 1 and index > 0:
			var pitch := int(pitches[0])
			var candidate := GuitarMarks.best_fret(pitch, _current_tuning(), index, Midi.MAX_FRET)
			if candidate.x >= 0: event.positions = {pitch: candidate}
		_commit_draft_event(_selected, _draft[_selected], event, _selected)
	_preview.grab_focus()


func _beam_break_context() -> Dictionary:
	if _selected < 0: return {}
	if not _creating:
		if _writer != MusicXMLWriter or _selected >= _source_rows.size(): return {}
		return MusicXMLWriter.beam_break_context(_source, int(_source_rows[_selected].index))
	if _selected >= _draft.size(): return {}
	if _draft[_selected].get("beam_break", false): return {"available": true, "broken": true}
	if _selected == 0: return {}
	for i in [_selected - 1, _selected]:
		if int(_draft[i].midi) < 0 or not is_equal_approx(float(_draft[i].beats), 0.5): return {}
	var beat := editor_audition_selection_beat()
	var bar: int = _editor_paper.written_bar_at_beat(beat)
	if bar < 0: return {}
	var meter: Vector2i = METERS[_meter.selected]
	var length := DraftWriter.Beaming.group_length(meter.x, meter.y, %BeamGrouping.selected + 1)
	var local: float = beat - _editor_paper.bar_start_beat(bar)
	return {"available": fposmod(local + 0.000001, length) >= 0.5}


func _set_beam_break(broken: bool) -> void:
	if _creating:
		var event := _draft[_selected].duplicate(true)
		if broken: event.beam_break = true
		else: event.erase("beam_break")
		_commit_draft_event(_selected, _draft[_selected], event, _selected)
	else:
		_edit_structure("set_beam_break", [int(_source_rows[_selected].index), broken])
	_preview.grab_focus()


func _set_guitar_mark(value: Variant, field: String) -> void:
	if not _creating:
		_edit_selected_guitar_mark(field, GuitarMarks.FINGERS[int(value)] if field == "fingers" else value)
		return
	if _selected not in range(_draft.size()): return
	var event := _draft[_selected].duplicate(true)
	var pitch := _selected_line_head().y
	match field:
		"courtesy":
			if pitch < 0: return
			var marked: Array = event.get("courtesy", [])
			if value and pitch not in marked:
				marked.append(pitch)
				var signs: Dictionary = event.get("accidentals", {})
				signs[pitch] = _selection_spellings()[posmod(pitch, 12)]
				event.accidentals = signs
			elif not value: marked.erase(pitch)
			event.courtesy = marked
		"fine":
			if value: event.fine = true
			else: event.erase("fine")
		"fingers":
			if pitch < 0: return
			var fingers: Dictionary = event.get("fingers", {})
			if int(value) == 0: fingers.erase(pitch)
			else: fingers[pitch] = GuitarMarks.FINGERS[int(value)]
			event.fingers = fingers
		"circle_strings":
			if pitch < 0: return
			var shown: Array = event.get("circle_strings", [])
			if value and pitch not in shown: shown.append(pitch)
			elif not value: shown.erase(pitch)
			event.circle_strings = shown
	_commit_draft_event(_selected, _draft[_selected], event, _selected)
	_preview.grab_focus()


func _edit_selected_guitar_mark(field: String, value: Variant) -> void:
	var selected := _selected in range(_source_rows.size())
	if not selected and _harmony_rest.x < 0: return
	var index := int(_source_rows[_selected].index) if selected else -1
	var binding := {}
	if selected and field == "hand_position" and int(value) > 0 and _source_rows[_selected].get("editable", false):
		var head := _tab_target_for_selected_note()
		if not head.is_empty():
			var candidate := GuitarMarks.best_fret(head.midi, _editing_tuning(), value, Midi.MAX_FRET)
			var available := _source_fingering_choices(head.paper_index)
			if available.has({"string": candidate.x, "fret": candidate.y}):
				binding = {"position": candidate, "pitch": head.midi, "strings": _editing_tuning().size()}
	_edit_structure("set_guitar_mark", [index, field, value, _source_track_id(), _harmony_rest, binding])
	_refresh_actions()
	_preview.grab_focus()


func _refresh_guitar_marks(busy: bool) -> void:
	var head := _selected_line_head()
	var event: Dictionary = _rows()[_selected] if _selected in range(_rows().size()) else {}
	if not _creating and _harmony_rest.x >= 0 and _writer == MusicXMLWriter:
		event = MusicXMLWriter.rest_print_context(_source, _source_track_id(), _harmony_rest)
	var available := _creating or (_writer != null and _writer.has_method("set_guitar_mark") and not event.is_empty())
	var fretted := available and not _editing_tuning().is_empty()
	var finger := str(event.get("fingers", {}).get(head.y, ""))
	var circle: bool = head.y in event.get("circle_strings", [])
	var fine: bool = event.get("fine", false)
	var courtesy: bool = head.y in event.get("courtesy", [])
	if not _creating:
		finger = event.get("_printed_marks", {}).get("fingers", {}).get("value", "")
		circle = event.get("_printed_marks", {}).has("circle_strings")
		fine = event.get("_onset_marks", {}).has("fine")
		courtesy = event.get("accidental_parentheses", false)
	var position: int = event.get("_onset_marks", {}).get("hand_position", {}).get("value", 0) if _harmony_rest.x >= 0 else _active_hand_position()
	%HandPosition.select(position)
	%HandPosition.disabled = busy or not fretted
	%LeftFinger.select(maxi(0, GuitarMarks.FINGERS.find(finger)))
	%LeftFinger.disabled = busy or not fretted or head.y < 0
	%CircleString.disabled = %LeftFinger.disabled or (not _creating and not event.get("_elements", {}).has("string"))
	%CircleString.set_pressed_no_signal(circle)
	%FineMark.disabled = busy or not available or event.is_empty()
	%FineMark.set_pressed_no_signal(fine)
	%CourtesyQuick.disabled = busy or not available or head.y < 0 or (_creating and _instrument.selected == 3)
	%CourtesyQuick.set_pressed_no_signal(courtesy)


func _show_fingering_choices(show_choices: bool) -> void:
	if show_choices:
		_set_note_entry(false)
		_hide_fret_entry()
		_preview.grab_focus()
	if _creating: _refresh_draft_paper_selection()
	else: _refresh_source_paper_selection()


func _refresh_source_paper_selection() -> void:
	var index := -1
	var choices: Array[Dictionary] = []
	if _selected >= 0 and _selected < _source_rows.size():
		if _edits_midi_paper(): index = int(_midi_paper_indices.get(int(_source_rows[_selected].source_note_id), -1))
		else: index = int(_visible_source_paper().rows.get(_selected, -1))
		if %ChangeString.button_pressed and index >= 0 and _can_choose_source_fingering():
			choices = _source_fingering_choices(index)
	_preview.set_editor_note_selection(index, choices)
	var range_heads := {}
	if _range_anchor >= 0 and (_range_anchor != _selected or _whole_bar_selection):
		var rows := _source_range_rows()
		_editor_paper.set_selection_span(_selection_span(rows))
		for row: int in rows:
			var head: int = int(_midi_paper_indices.get(int(_source_rows[row].source_note_id), -1)) if _edits_midi_paper() \
				else int(_visible_source_paper().rows.get(row, -1))
			if head >= 0: range_heads[head] = true
	_editor_paper.set_selected_heads(range_heads)
	_editor_paper.set_rest_selection(_harmony_rest)


func _source_fingering_choices(index: int, target_midi := -1) -> Array[Dictionary]:
	var choices: Array[Dictionary] = []
	var tuning := _editing_tuning()
	var played: Dictionary = _editor_paper.editor_fingering_context(index)
	if played.is_empty() or tuning.is_empty(): return choices
	var midi := int(played.midi) if target_midi < 0 else target_midi
	if _writer == LegacyGuitarProWriter and _selected in range(_source_rows.size()):
		return LegacyGuitarProWriter.fingering_options(_source_rows[_selected], midi).filter(func(option: Dictionary) -> bool:
			return not played.blocked.has(int(option.string)))
	for string: int in tuning.size():
		var fret := midi - int(tuning[string])
		if fret in range(Midi.MAX_FRET + 1) and not played.blocked.has(string):
			choices.append({"string": string, "fret": fret})
	return choices


func _can_choose_source_fingering() -> bool:
	if _selected not in range(_source_rows.size()) or _writer == null or not _writer.has_method("set_fingering"): return false
	var selected: Dictionary = _source_rows[_selected]
	if _writer == LegacyGuitarProWriter:
		return LegacyGuitarProWriter.fingering_options(selected).any(func(option: Dictionary) -> bool:
			return int(option.string) != int(selected.paper_string))
	return bool(selected.get("editable", false))


func _closest_source_fingering(midi: int, paper_index: int, origin: Vector2i) -> Vector2i:
	var best := Vector2i(-1, -1)
	var cost := INF
	for choice: Dictionary in _source_fingering_choices(paper_index, midi):
		var distance := absf(float(choice.fret) - origin.y) + absf(float(choice.string) - origin.x) * 0.25
		if distance >= cost: continue
		best = Vector2i(choice.string, choice.fret)
		cost = distance
	return best


func _apply_midi_preview(track: Dictionary) -> void:
	_paper_pending = false
	var repeated := _pending_repeat_bars
	_pending_repeat_bars = Vector2i(-1, -1)
	if _creating or not is_visible_in_tree(): return
	if track.is_empty():
		_set_status("editor.notes.preview_unavailable")
		return
	if _edits_midi_paper(): _set_midi_preview(track)
	else:
		_edited_paper = track
		_editor_paper.restrict_selection_to(_visible_source_paper().heads, true)
		_refresh_technique_selection()
	_refresh_preview()
	# The writer's row IDs have changed. Re-select the complete copy using the
	# newly projected written beats, including any secondary voices.
	if repeated.x >= 0: _select_interval(0, _source_rows.size() - 1, repeated)


func _request_midi_preview(mapping_changed := false) -> void:
	if not _creating and _source.get("ok", false):
		_edited_paper.erase("written")
		_paper_pending = _paper_pending or mapping_changed
		_midi_projection.request(_capture_projection)


func _capture_projection() -> Callable:
	var track_id := str(_track.get("id", ""))
	if _edits_midi_paper():
		var bytes := MidiWriter.preview_input(_source)
		return Callable() if bytes.is_empty() else MidiWriter.preview_track.bind(bytes, _save_path, track_id)
	var path := "user://score_editor_audition/paper-%s-%s.%s" % [
		OS.get_process_id(), Time.get_ticks_usec(), _save_path.get_extension()]
	return PaperSource.preview_written_revision.bind(path, _writer, _source.duplicate(true), track_id)


func _apply_draft_fingering(string_index: int, fret: int) -> void:
	if not %ChangeString.button_pressed: return
	if _worker != null or _paper_pending or _selected < 0: return
	if not _creating:
		var tuning := _editing_tuning()
		if string_index not in range(tuning.size()): return
		var note: Dictionary = _source_rows[_selected]
		%ChangeString.button_pressed = false
		var args := [int(note.index), string_index, fret]
		if _song.get("format") == "musicxml": args.append_array([int(tuning[string_index]) + fret, tuning.size()])
		_edit_structure("set_fingering", args)
		return
	var event := _draft[_selected].duplicate(true)
	var pitches := _draft_pitches(event)
	if _tone_index >= pitches.size(): return
	var positions := _selected_positions(pitches)
	var pitch: int = pitches[_tone_index]
	var position := Vector2i(string_index, fret)
	if not Techniques.valid_position(event.get("techniques", {}).get(pitch, ""), position): return
	positions[pitch] = position
	if not _usable_chord(pitches, positions): return
	%ChangeString.button_pressed = false
	event["positions"] = positions
	_commit_draft_event(_selected, _draft[_selected], event, _selected)


func _refresh_draft_paper_selection() -> void:
	var index := _draft_paper_heads.find(Vector2i(_selected, _tone_index))
	var choices: Array[Dictionary] = []
	var tuning := _current_tuning()
	if %ChangeString.button_pressed and index >= 0 and not tuning.is_empty():
		var pitches := _draft_pitches(_draft[_selected])
		var selected_pitch: int = pitches[_tone_index]
		var marks: Variant = _draft[_selected].get("techniques", {}).get(selected_pitch, "")
		var positions := _selected_positions(pitches)
		for string_index in tuning.size():
			var fret := selected_pitch - int(tuning[string_index])
			if fret < 0 or fret > Midi.MAX_FRET: continue
			var position := Vector2i(string_index, fret)
			if not Techniques.valid_position(marks, position): continue
			positions[selected_pitch] = position
			if _usable_chord(pitches, positions):
				choices.append({"string": string_index, "fret": fret})
	_preview.set_editor_note_selection(index, choices)
	var range_heads := {}
	var bounds := _draft_selection()
	if bounds.x != bounds.y or (_whole_bar_selection and _range_anchor >= 0):
		for head in _draft_paper_heads.size():
			var row := _draft_paper_heads[head].x
			if row >= bounds.x and row <= bounds.y: range_heads[head] = true
		_editor_paper.set_selection_span(_selection_span())
	_editor_paper.set_selected_heads(range_heads)
	if _selected < 0 and _insert_at_beat >= 0.0 and _harmony_rest.x >= 0:
		_editor_paper.set_rest_selection(_harmony_rest, _draft_voice)
	if _selected in range(_draft.size()) and int(_draft[_selected].midi) < 0:
		var beat := editor_audition_selection_beat()
		for bar in _editor_paper.bars.size():
			var start: float = _editor_paper.bar_start_beat(bar)
			if beat < start or beat >= start + float(_editor_paper.bars[bar].length_beats): continue
			for event: Dictionary in _editor_paper.bars[bar].events:
				if event.voice == _draft_voice and event.notes.is_empty() and beat - start >= float(event.beat) and beat - start < float(event.beat) + float(event.duration_beats):
					_editor_paper.set_rest_selection(Vector2i(bar, roundi(float(event.beat) * 960)), _draft_voice)
					return


func _refresh_actions() -> void:
	_refresh_title_tooltip()
	var busy := _worker != null or _document_loading
	%DraftVoice.visible = _creating
	%DraftVoice.disabled = busy
	_refresh_guitar_marks(busy)
	var beam := {} if busy else _beam_break_context()
	%BreakBeam.disabled = not beam.get("available", false)
	%BreakBeam.set_pressed_no_signal(beam.get("broken", false))
	%RepeatEntry.disabled = busy or (not _creating and (_writer not in [MusicXMLWriter, GuitarProWriter]
		or not _source.get("ok", false)))
	var can_edit_measures: bool = _writer != null and _writer.has_method("edit_measure") and _source.get("ok", false)
	%MeasureEdit.disabled = busy or (not _creating and not _source_measure_clipboard() and not can_edit_measures and _source_rows.is_empty()) or _editor_paper.bars.is_empty()
	var selected := _selected >= 0 and _selected < _rows().size()
	_refresh_rhythm_head(busy, selected)
	var lines_available := _creating and _instrument.selected != 3
	if not _creating: lines_available = _writer != null and _writer.has_method("set_notation_line") and _source.get("ok", false)
	var signed_note := _selected_line_head().x >= 0
	var can_spell: bool = _instrument.selected != 3 if _creating else (_writer != null and _writer.has_method("set_accidental")
		and signed_note and _source_rows[_selected].get("editable", false))
	for control: Button in [%SharpQuick, %FlatQuick, %NaturalQuick]:
		control.disabled = busy or not signed_note or not can_spell
	%RestQuick.disabled = busy or not _creating
	%TieQuick.disabled = busy or not lines_available or _selected_line_head().x < 0
	%SlurQuick.disabled = busy or not lines_available or _rows().size() < 2
	var editable := _creating or (selected and bool(_rows()[_selected].get("editable", false)))
	_pitch.disabled = busy or not editable
	_length.disabled = busy
	_format.disabled = busy or not _creating
	_key.disabled = busy or not _creating
	_meter.disabled = busy or not _creating
	%PrintTempo.visible = _creating
	%BeamGrouping.visible = _creating
	%PrintTempo.disabled = busy
	%BeamGrouping.disabled = busy
	%Pickup.editable = _creating and not busy
	%Pickup.visible = _creating or %Pickup.value > 0.0
	%PickupLabel.visible = %Pickup.visible
	_draft_track_picker.disabled = busy
	_draft_track_name.editable = not busy
	_instrument.disabled = busy
	%AddTrack.disabled = busy or _draft_tracks.size() >= 8
	%DeleteTrack.disabled = busy or _draft_tracks.size() < 2
	_track_title.editable = _creating and not busy
	_tuning_field.editable = not busy
	%StandardTuning.disabled = busy
	var xml_harmony := _editing_xml_harmony()
	%InspectorToggle.disabled = busy or not (_creating or xml_harmony)
	var fretted := _creating and not _current_tuning().is_empty()
	%TuningQuick.disabled = busy or not fretted
	%ChordEntry.disabled = busy or not (_creating or xml_harmony)
	%ChangeString.disabled = (busy or not selected or editing_notation_mode() == "staff"
		or _editing_tuning().is_empty() or int(_rows()[_selected].get("midi", -1)) < 0
		or (not _creating and not _can_choose_source_fingering()))
	%HarmonyEditor.visible = _creating or xml_harmony
	%HarmonyName.editable = not busy and (_creating or (xml_harmony and not _source_harmony.is_empty()))
	%SetHarmony.disabled = not %HarmonyName.editable
	%SetHarmony.tooltip_text = tr("editor.chord.blank_label" if _creating and not selected else "editor.chord.label_help")
	if %SetHarmony.disabled: %SetHarmony.tooltip_text = tr("editor.chord.select_beat")
	%HarmonyName.tooltip_text = tr("editor.chord.symbol") if %HarmonyName.editable else tr("editor.chord.select_beat")
	if xml_harmony and not %HarmonyName.editable and (selected or _harmony_rest.x >= 0 or _harmony_mark.x >= 0):
		%HarmonyName.tooltip_text = tr("editor.notes.structure_unavailable")
	%ChordEditor.visible = fretted
	%ApplyChord.disabled = busy or not fretted
	%ChordVoicings.set_busy(busy)
	%RepeatChord.disabled = busy or not fretted or not selected
	_tempo.editable = not busy and (_creating or _source.get("tempo_editable", false))
	%Add.disabled = busy
	%AddRest.disabled = busy
	%Delete.disabled = busy or not selected
	if has_marked_bars():
		var actions := measure_actions()
		var remove := actions.get_item_index(2)
		%Delete.disabled = busy or remove < 0 or actions.is_item_disabled(remove)
	%Selection.text = "%d / %d" % [_selected + 1, _rows().size()] if selected else ""
	var tone_count := _draft_pitches(_draft[_selected]).size() if _creating and selected else 0
	_tone.disabled = busy or tone_count < 2
	var source_techniques := not _creating and _writer in [MusicXMLWriter, GuitarProWriter, LegacyGuitarProWriter] and not _editing_tuning().is_empty()
	var can_edit_technique := not _source_technique_context().is_empty() if source_techniques else tone_count > 0
	_technique.visible = fretted or source_techniques
	%TechniqueLabel.visible = _technique.visible
	_technique.disabled = busy or not can_edit_technique
	_technique.tooltip_text = tr("editor.technique.source_unavailable" if source_techniques and not can_edit_technique else "editor.technique.help")
	_refresh_technique_selection()
	%AddTone.disabled = busy or tone_count == 0 or tone_count >= 6
	%DeleteTone.disabled = busy or tone_count < 2
	%Save.disabled = busy or _browsing or not _dirty or (_creating and not _draft_can_write())
	%InsertNote.disabled = busy or not (_creating or _source.get("ok", false))
	_notation_picker.disabled = _track.is_empty() and not _creating
	_refresh_duration_buttons()
	_refresh_history_controls()


func _refresh_title_tooltip() -> void:
	_track_title.tooltip_text = _track_title.text if not _track_title.text.is_empty() else tr("editor.metadata.title")


func _refresh_history_controls() -> void:
	var history := _draft_history[_draft_track_index] if _creating else _source_history
	%Undo.disabled = _document_loading or _worker != null or history.undo_count() == 0
	%Redo.disabled = _document_loading or _worker != null or history.redo_count() == 0


func _draft_can_write() -> bool:
	return _format.item_count > 0 and _draft_tracks.any(VoicePaper.has_notes)


func _save() -> void:
	if _creating and _tuning_field.has_focus() and not _apply_tuning(): return
	if %Save.disabled: return
	if _creating:
		if _track_title.text.strip_edges().is_empty():
			_track_title.grab_focus()
			_set_status("editor.workbench.enter_title")
			return
		var extension := str(_format.get_selected_metadata())
		_picker.current_dir = ProjectSettings.globalize_path(_library_root)
		_picker.clear_filters()
		_picker.add_filter("*." + extension, _format.text)
		_picker.current_file = _track_title.text.validate_filename() + "." + extension
		_picker.popup_centered_ratio(0.6)
	else:
		_write_existing()


func _write_existing(copy_path := "", confirmed := false) -> void:
	# Saving a draft reloads it in the same workspace. Keep writing silently
	# until that creation session closes, without bypassing record accounting.
	if not _authored_path.is_empty(): confirmed = true
	if not confirmed:
		var outcome: Dictionary = _writer.record_change(_source)
		if not outcome.get("will_inherit", true):
			_pending_copy_path = copy_path
			_record_change.title = tr("editor.musicxml.record_confirmation")
			_record_change.ok_button_text = tr("保存" if copy_path.is_empty() else "另存为")
			_record_change.cancel_button_text = tr("取消")
			if outcome.get("duration_changed", false): _record_change.dialog_text = tr("editor.notes.duration_warning")
			else: _record_change.dialog_text = Locale.message("editor.notes.new_record_warning", {"changed": outcome.changed, "total": outcome.total})
			_record_change.popup_centered()
			_record_change.get_cancel_button().grab_focus()
			return
	_midi_projection.cancel()
	if copy_path.is_empty() and not metadata_working_document().is_empty():
		_start_job("save", ExtParts.save_track_changes.bind(_source, _history_id, confirmed))
	elif copy_path.is_empty(): _start_job("save", _writer.save.bind(_source, _history_id, confirmed))
	else: _start_job("copy", _copy_document.bind(_writer, _source, _save_path, _base_hash, _history_id, copy_path))


func _confirm_new_record() -> void:
	var target := _pending_copy_path
	_pending_copy_path = ""
	_write_existing(target, true)


func _save_as(path: String) -> void:
	if not _creating:
		var extension := _save_path.get_extension()
		if path.get_extension().nocasecmp_to(extension) != 0: path += "." + extension
		_write_existing(path)
		return
	var extension := str(_format.get_selected_metadata())
	if path.get_extension().to_lower() != extension: path += "." + extension
	var draft := _draft_snapshot(_track_title.text.strip_edges())
	_save_path = path
	_start_job("save", _write_new_score.bind(path, draft, draft_metadata()))


static func _write_new_score(path: String, draft: Dictionary, info: Dictionary) -> Dictionary:
	var metadata := info.duplicate()
	if path.get_extension().to_lower() in ["mid", "midi"] and (metadata.has("track_translations") or metadata.has("notation_occurrences")):
		# Draft parts use written order. MIDI adds a conductor track and routes
		# drums to a separate channel, so export the actual writer's IDs.
		var encoded := DraftWriter._validate(draft)
		for field: String in ["track_translations", "notation_occurrences"]:
			if not metadata.has(field): continue
			var by_id := {}
			for index in encoded.get("tracks", []).size():
				var draft_id := "gp-track-%d" % index
				if metadata[field].has(draft_id):
					var track_id := "midi-track-%d-channel-%d" % [index + 1, encoded.tracks[index].channel]
					by_id[track_id] = metadata[field][draft_id]
			metadata[field] = by_id
	metadata["title"] = draft.title
	var sidecar := ProjectSettings.globalize_path(path) + ".json"
	var directory := DirAccess.open(sidecar.get_base_dir())
	if directory == null: return Issue.failure("DRAFT_METADATA_WRITE", "editor.metadata.write_error")
	if _copy_target_exists(directory, sidecar.get_file()):
		return Issue.failure("DRAFT_METADATA_EXISTS", "library.file_exists")
	var temporary := sidecar + ".%d.tmp" % Time.get_ticks_usec()
	var text := SongMetadata.encode(metadata)
	var file := FileAccess.open(temporary, FileAccess.WRITE)
	if file == null: return Issue.failure("DRAFT_METADATA_WRITE", "editor.metadata.write_error")
	file.store_string(text)
	file.flush()
	var error := file.get_error()
	file.close()
	if error != OK or _copy_target_exists(directory, sidecar.get_file()) or DirAccess.rename_absolute(temporary, sidecar) != OK:
		DirAccess.remove_absolute(temporary)
		return Issue.failure("DRAFT_METADATA_WRITE", "editor.metadata.write_error")
	var result := DraftWriter.create_file(path, draft)
	if not result.get("ok", false) and FileAccess.get_file_as_string(sidecar) == text:
		DirAccess.remove_absolute(sidecar)
	return result


func _draft_snapshot(title: String, sounding_tracks_only := false) -> Dictionary:
	var tracks: Array[Dictionary] = []
	for track: Dictionary in _draft_tracks:
		if sounding_tracks_only and not VoicePaper.has_notes(track): continue
		var item := track.duplicate(true)
		VoicePaper.trim_unused(item)
		item["name"] = _draft_track_title(track)
		tracks.append(item)
	var meter: Vector2i = METERS[_meter.selected]
	var key := _draft_key_signature()
	return {"title": title, "bpm": _tempo.value, "tracks": tracks,
		"print_tempo": %PrintTempo.button_pressed, "beam_group_beats": %BeamGrouping.selected + 1,
		"repeat_marks": _repeat_marks.duplicate(true),
		"measure_changes": _measure_changes.duplicate(true),
		"numerator": meter.x, "denominator": meter.y, "pickup_beats": %Pickup.value, "key_fifths": key.key_fifths,
		"key_minor": key.key_mode == "minor", "composer": str(_draft_metadata.get("author", "")),
		"artist": str(_draft_metadata.get("artist", "")), "subtitle": str(_draft_metadata.get("subtitle", _draft_metadata.get("album", "")))}


func _show_copy_picker() -> void:
	if not can_save_document(true): return
	if _creating:
		_save()
		return
	var extension := _save_path.get_extension()
	_picker.title = tr("另存为")
	_picker.current_dir = ProjectSettings.globalize_path(_save_path.get_base_dir())
	_picker.clear_filters()
	_picker.add_filter("*." + extension, extension.to_upper())
	_picker.current_file = ""
	_picker.popup_centered_ratio(0.6)


static func _copy_document(writer: GDScript, source: Dictionary, source_path: String, expected_hash: String, history_id: String, destination: String) -> Dictionary:
	var output := ProjectSettings.globalize_path(destination)
	var directory := DirAccess.open(output.get_base_dir())
	if directory == null: return Issue.failure("EDITOR_COPY_WRITE", "editor.metadata.write_error")
	if _copy_target_exists(directory, output.get_file()):
		return Issue.failure("EDITOR_COPY_EXISTS", "library.file_exists")
	if FileAccess.get_sha256(source_path) != expected_hash:
		return Issue.failure("EDITOR_COPY_CHANGED", "editor.metadata.changed")
	var companions := CompanionCopy.plan(source_path, output, source)
	if companions.has("error"): return Issue.failure("EDITOR_COPY_METADATA", companions.error)
	var scratch := output.get_base_dir().path_join(".gg-editor-copy-%d-%d.%s" % [OS.get_process_id(), Time.get_ticks_usec(), output.get_extension()])
	if DirAccess.copy_absolute(ProjectSettings.globalize_path(source_path), scratch) != OK:
		return Issue.failure("EDITOR_COPY_WRITE", "editor.metadata.write_error")
	var result := _write_copy(writer, source, scratch, expected_hash, history_id, output, directory, companions.files)
	if FileAccess.file_exists(scratch): DirAccess.remove_absolute(scratch)
	if result.get("ok", false): result["path"] = destination
	return result


static func _copy_target_exists(directory: DirAccess, filename: String) -> bool:
	return directory.is_link(filename) or directory.file_exists(filename) or directory.dir_exists(filename)


static func _write_copy(writer: GDScript, source: Dictionary, scratch: String, expected_hash: String, history_id: String, output: String, directory: DirAccess, companions: Dictionary) -> Dictionary:
	if FileAccess.get_sha256(scratch) != expected_hash: return Issue.failure("EDITOR_COPY_CHANGED", "editor.metadata.changed")
	var copied := source.duplicate(true)
	copied.path = scratch
	var saved: Dictionary = writer.save(copied, history_id, true, true)
	if not saved.get("ok", false): return saved
	if writer == LegacyGuitarProWriter and saved.has("history_receipt"):
		var sidecar := output + ".json"
		var prior: PackedByteArray = companions.get(sidecar, PackedByteArray())
		var info: Dictionary = JSON.parse_string(prior.get_string_from_utf8()) if not prior.is_empty() else {}
		info = LegacyGuitarProWriter.remap_track_metadata(info, saved.get("track_slots", []), int(saved.get("source_track_count", 0)))
		info[LegacyGuitarProWriter.METADATA_FIELD] = saved.history_receipt
		companions[sidecar] = SongMetadata.encode(info).to_utf8_buffer()
	if _copy_target_exists(directory, output.get_file()):
		return Issue.failure("EDITOR_COPY_EXISTS", "library.file_exists")
	var error := CompanionCopy.publish(companions, scratch, output)
	if not error.is_empty(): return Issue.failure("EDITOR_COPY_WRITE", error)
	return {"ok": true, "history_id": saved.get("history_id", history_id)}


func _start_job(kind: String, callable: Callable) -> void:
	if _worker != null: return
	_job = kind
	_worker = Thread.new()
	if _worker.start(callable, Thread.PRIORITY_LOW) != OK:
		_worker = null
		_set_status("editor.open_error")
		return
	set_process(true)
	_refresh_actions()


func _process(_delta: float) -> void:
	if _worker == null or _worker.is_alive(): return
	var result: Dictionary = _worker.wait_to_finish()
	_worker = null
	set_process(false)
	if not result.get("ok", false):
		if result.has("issue"):
			var issue_key := str(result.issue.get("key", ""))
			if issue_key in MIDI_FORMAT_WARNINGS: _set_status(issue_key)
			else:
				_set_status("")
				%Status.text = Issue.describe(result.issue, str(result.get("error", "")), false)
				%Status.tooltip_text = %Status.text
		else: _set_status(str(result.get("error", "editor.open_error")))
		if _dirty and _job in ["save", "copy"]: _request_midi_preview()
	elif _job == "open":
		_source = result
		_refresh_loaded_format()
		draft_document_changed.emit()
		_tempo.set_value_no_signal(float(_source.get("bpm", _track.get("bpm", 120.0))))
		_select_source_rows()
		if not _rows().is_empty(): _select_note(0)
		if _editing_xml_harmony(): _refresh_preview()
	elif _job in ["repeats", "source_timeline"]:
		if result.document != _source:
			_commit_source_edit({"field": "document", "before": {"data": _source, "selection": _selected},
				"after": {"data": result.document, "selection": -1 if _job == "source_timeline" else _selected}})
	elif _job in ["repeat_phrase", "edit_range"]:
		if not result.get("unchanged", false):
			_commit_source_edit({"field": "document", "before": {"data": _source, "selection": _selected,
				"anchor": _range_anchor}, "after": result.after})
	elif _job == "duplicate_track": _apply_track_copy(result)
	elif _job == "copy":
		_dirty = false
		_set_status("editor.notes.saved")
		_preview.retain_next_editor_view()
		saved.emit(str(result.path))
	elif _creating:
		_dirty = false
		_authored_path = ProjectSettings.globalize_path(_save_path).simplify_path()
		_preview.retain_next_editor_view()
		saved.emit(_save_path)
	else:
		_dirty = false
		_history_id = str(result.get("history_id", _history_id))
		_base_hash = FileAccess.get_sha256(_save_path)
		_source_history.clear()
		_select_source_rows()
		_set_status("editor.notes.saved")
		saved.emit(_save_path)
	_refresh_actions()


func _set_status(key: String) -> void:
	_status_key = key
	%Status.text = tr(key) if not key.is_empty() else ""
	if key.is_empty() and _creating and _draft.is_empty():
		if _insert_mode: %Status.text = tr("editor.notes.note_entry_help")
		else: %Status.text = tr("editor.notes.first_note_hint %s") % tr("editor.notes.note_entry")
	%Status.tooltip_text = %Status.text


func _exit_tree() -> void:
	if _worker != null: _worker.wait_to_finish()
