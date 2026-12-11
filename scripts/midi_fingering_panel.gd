extends VBoxContainer
## Owns a draft of the selected track while the original remains available to gameplay.

signal save_requested(changes: Dictionary)
signal closed

const Chart := preload("res://scripts/midi_chart.gd")
const MusicDisplay := preload("res://scripts/music_display.gd")
const Locale := preload("res://scripts/ui_locale.gd")
const Paper := preload("res://scripts/midi_fingering_paper.gd")
const UISelection := preload("res://scripts/ui_selection.gd")

var _song: Dictionary = {}
var _source: Dictionary = {}
var _draft: Dictionary = {}
var _source_notes: Array = []
var _heads: Dictionary = {}
var _note_bars: Dictionary = {}
var _changes: Dictionary = {}
var _selected := -1
var _saving := false
var _status := ""
var _message := ""
var _music_display := MusicDisplay.new()

@onready var _scroll: ScrollContainer = %Scroll
@onready var _paper: Paper = %Paper
@onready var _discard: ConfirmationDialog = %Discard


func _ready() -> void:
	for button: Button in [%PreviousNote, %NextNote, %Save]: UISelection.bind_pointer(button)
	%PreviousNote.pressed.connect(_move_selection.bind(-1))
	%NextNote.pressed.connect(_move_selection.bind(1))
	%Save.pressed.connect(_save)
	_paper.note_selected.connect(_select_note)
	_paper.fingering_selected.connect(_apply_fingering)
	_scroll.resized.connect(_resize_paper)
	_scroll.get_v_scroll_bar().value_changed.connect(_update_visible_region)
	_discard.confirmed.connect(func() -> void: closed.emit())
	_refresh_translation()


func open_score(song: Dictionary, track: Dictionary, display: MusicDisplay = null) -> void:
	if display != null: _music_display = display
	show_save_notice("")
	_load_score(song, track, false)


func _load_score(song: Dictionary, track: Dictionary, preserve_position: bool) -> void:
	_song = song
	_source = track
	_source_notes = track.get("notes", [])
	_draft = track.duplicate()
	_draft["score_bars"] = track.get("score_bars", []).duplicate(true)
	_draft["notes"] = _source_notes.duplicate(true)
	_changes.clear()
	_heads.clear()
	_note_bars.clear()
	var bars: Array = _draft["score_bars"]
	for bar_index in bars.size():
		for event: Dictionary in bars[bar_index].events:
			for head: Dictionary in event.notes:
				var note_index := int(head.note_index)
				if not _heads.has(note_index):
					_heads[note_index] = []
					_note_bars[note_index] = bar_index
				_heads[note_index].append(head)
	if not preserve_position:
		_selected = 0
		_scroll.scroll_vertical = 0
		_scroll.scroll_horizontal = 0
	_selected = clampi(_selected, 0, _source_notes.size() - 1) if not _source_notes.is_empty() else -1
	_paper.set_track(_song, _draft, true)
	_resize_paper()
	_refresh_note()


func request_close() -> void:
	if _saving: return
	if _changes.is_empty(): closed.emit()
	elif not _discard.visible: _discard.popup_centered()


func has_open_dialog() -> bool:
	return _discard.visible


func finish_save(error: String = "", saved_track: Dictionary = {}, saved_song: Dictionary = {}) -> void:
	_saving = false
	if not error.is_empty():
		show_save_notice(error)
		_refresh_controls()
		return
	_load_score(_song if saved_song.is_empty() else saved_song,
		_draft if saved_track.is_empty() else saved_track, true)
	_status = "midi.fingering.saved"
	_message = ""
	_refresh_status()


func show_save_notice(message: String) -> void:
	_status = ""
	_message = message
	_refresh_status()


func _save() -> void:
	if _saving or _changes.is_empty(): return
	_saving = true
	show_save_notice("")
	_refresh_controls()
	save_requested.emit(_changes.duplicate(true))


func _shortcut_input(event: InputEvent) -> void:
	if not is_visible_in_tree() or _discard.visible: return
	if event is InputEventKey and event.pressed and not event.echo and event.keycode == KEY_S:
		if not (event.meta_pressed if OS.has_feature("macos") else event.ctrl_pressed): return
		_save()
		get_viewport().set_input_as_handled()


func _move_selection(offset: int) -> void:
	_select_note(_selected + offset)


func _select_note(index: int) -> void:
	if _saving or index < 0 or index >= _source_notes.size() or index == _selected: return
	_selected = index
	_refresh_note()
	_reveal_note()


func _apply_fingering(string_index: int, fret: int) -> void:
	if _saving or _selected < 0: return
	var original: Dictionary = _source_notes[_selected]
	var source_id := int(original.midi_source_note_id)
	if string_index == int(original.string) and fret == int(original.fret):
		_changes.erase(source_id)
	else:
		_changes[source_id] = {"string": string_index, "fret": fret}
	var note: Dictionary = _draft["notes"][_selected]
	note["string"] = string_index
	note["fret"] = fret
	for head: Dictionary in _heads.get(_selected, []):
		head["string"] = string_index
		head["fret"] = fret
	_paper.set_track(_song, _draft, true)
	_update_visible_region()
	show_save_notice("")
	_refresh_note()
	_reveal_note()


func _refresh_note() -> void:
	_paper.set_selection(_selected, Chart.fingering_choices(_source, _selected, _changes) if _selected >= 0 else [])
	_refresh_controls()


func _refresh_controls() -> void:
	%PreviousNote.disabled = _saving or _selected <= 0
	%NextNote.disabled = _saving or _selected < 0 or _selected + 1 >= _source_notes.size()
	%Save.disabled = _saving or _changes.is_empty()
	if _selected < 0:
		%Position.text = "—"
		%Current.text = ""
		return
	var note: Dictionary = _draft["notes"][_selected]
	%Position.text = Locale.message("midi.fingering.position", {"current": _selected + 1, "total": _source_notes.size()})
	%Current.text = Locale.message("midi.fingering.current", {"note": _music_display.pitch(int(note.midi)),
		"string": _draft.get("string_count", 6) - int(note.string), "fret": note.fret})


func _refresh_status() -> void:
	%Status.text = _message if _status.is_empty() else tr(_status)
	%Status.tooltip_text = %Status.text


func _notification(what: int) -> void:
	if what == NOTIFICATION_TRANSLATION_CHANGED and is_node_ready(): _refresh_translation()


func _refresh_translation() -> void:
	%PreviousNote.tooltip_text = tr("上一个音符")
	%NextNote.tooltip_text = tr("midi.fingering.next")
	%Save.text = tr("保存")
	%Help.text = tr("midi.fingering.help")
	_discard.title = tr("midi.fingering.unsaved")
	_discard.dialog_text = _discard.title
	_discard.ok_button_text = tr("midi.fingering.discard")
	_discard.cancel_button_text = tr("取消")
	_refresh_controls()
	_refresh_status()


func _resize_paper() -> void:
	if _scroll.size.x <= 0.0: return
	# Keep printed notes easy to click even when the window is narrow.
	var zoom := clampf((_scroll.size.x - 20.0) / _paper.PAGE_WIDTH, 1.0, 1.55)
	var previous_zoom: float = _paper.sheet_scale
	if not is_equal_approx(previous_zoom, zoom):
		var relative_top := float(_scroll.scroll_vertical) / previous_zoom
		_paper.set_zoom(zoom)
		_scroll.set_deferred("scroll_vertical", roundi(relative_top * zoom))
	_update_visible_region()


func _update_visible_region(_value: float = 0.0) -> void:
	_paper.set_visible_region(float(_scroll.scroll_vertical), _scroll.size.y)


func _reveal_note() -> void:
	if not _note_bars.has(_selected): return
	var bar_index := int(_note_bars[_selected])
	var note: Dictionary = _source_notes[_selected]
	var beat := float(note.beat) - float(_draft["score_bars"][bar_index].beat)
	var rect := _paper.fingering_region(bar_index, beat)
	if not rect.has_area(): return
	var bottom := float(_scroll.scroll_vertical) + _scroll.size.y
	if rect.position.y < _scroll.scroll_vertical:
		_scroll.set_deferred("scroll_vertical", floori(rect.position.y))
	elif rect.end.y > bottom:
		_scroll.set_deferred("scroll_vertical", ceili(rect.end.y - _scroll.size.y))
	if _paper.size.x <= _scroll.size.x: return
	var x := _paper.position.x + rect.get_center().x
	if x < _scroll.scroll_horizontal + 24 or x > float(_scroll.scroll_horizontal) + _scroll.size.x - 24:
		_scroll.set_deferred("scroll_horizontal", roundi(x - _scroll.size.x * 0.5))
