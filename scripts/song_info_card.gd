extends VBoxContainer

const Locale = preload("res://scripts/ui_locale.gd")
const ChordDiagram = preload("res://scripts/chord_diagram.gd")
const SongMetadata := preload("res://scripts/song_metadata.gd")
const ChartLibrary = preload("res://scripts/chart_library.gd")
## The library and preparation tab present the same unscaled score information.

var _chord_shapes: Array = []
var _metadata_locale := ""
var _memo_score := ""
var _saved_memo := ""
@onready var memo: TextEdit = %Memo


func _ready() -> void:
	visibility_changed.connect(_reload_memo)
	memo.gui_input.connect(_memo_input)
	memo.focus_entered.connect(_refresh_memo_surface)
	memo.focus_exited.connect(_leave_memo)
	memo.mouse_entered.connect(_refresh_memo_surface.bind(true))
	memo.mouse_exited.connect(_refresh_memo_surface)
	_refresh_memo_surface()


func _notification(what: int) -> void:
	if what == NOTIFICATION_TRANSLATION_CHANGED and is_node_ready():
		_translate_chord_diagrams()
		_translate_memo()


func _translate_memo() -> void:
	%MemoCaption.text = tr("备注")
	memo.tooltip_text = tr("song.memo.edit")
	%MemoError.text = tr("song.memo.save_error")


# Only the preparation tab binds a score. Keep the original path when the
# active track, tempo or transposed preview changes.
func bind_memo(score: String) -> void:
	_memo_score = score
	$MemoGroup.visible = not score.is_empty()
	_reload_memo()


func _reload_memo() -> void:
	if _memo_score.is_empty() or not is_visible_in_tree(): return
	_saved_memo = SongMetadata.read_memo(_memo_score)
	_translate_memo()
	_leave_memo()


func _refresh_memo_surface(hovered := false) -> void:
	if memo.has_focus():
		memo.remove_theme_stylebox_override("normal")
		return
	var surface := StyleBoxFlat.new()
	surface.bg_color = Color(memo.get_theme_color("caret_color"), 0.06 if hovered else 0.0)
	memo.add_theme_stylebox_override("normal", surface)


func _leave_memo() -> void:
	%MemoError.hide()
	memo.deselect()
	if memo.text != _saved_memo: memo.text = _saved_memo
	memo.clear_undo_history()
	_refresh_memo_surface()


func _memo_input(event: InputEvent) -> void:
	if not event is InputEventKey or not event.pressed or memo.has_ime_text(): return
	if event.keycode not in [KEY_ENTER, KEY_KP_ENTER, KEY_ESCAPE]: return
	memo.accept_event()
	if event.echo: return
	if event.keycode == KEY_ESCAPE:
		memo.release_focus()
		return
	if event.shift_pressed:
		memo.insert_text_at_caret("\n")
		return
	var value := "" if memo.text.strip_edges().is_empty() else memo.text
	if value != _saved_memo and SongMetadata.save_memo(_memo_score, value) != OK:
		%MemoError.show()
		return
	_saved_memo = value
	memo.release_focus()


func show_song(track: Dictionary, title: String, info: Dictionary, metadata_locale := "") -> void:
	_metadata_locale = metadata_locale
	%Kind.hide()
	_field(%Title, title)
	var author := str(info.get("author", ""))
	_field(%Author, author)
	var image: Image = info.get("cover")
	if image != null and not image.has_meta("display_texture"):
		image.set_meta("display_texture", ImageTexture.create_from_image(image))
	%Cover.texture = image.get_meta("display_texture") if image != null else null
	%Cover.visible = image != null

	var tempo := Locale.decimal(float(info.bpm), 2) if info.has("bpm") else ""
	var length_text := ""
	if info.has("duration_seconds"):
		var seconds := roundi(info.duration_seconds)
		@warning_ignore("integer_division")
		length_text = "%d:%02d" % [seconds / 60, seconds % 60]
	_metric(%Tempo, tempo)
	_metric(%Duration, length_text)
	_metric(%Summary, str(int(info.note_count)) if info.has("note_count") else "")
	%DuraCaption.text = tr("时长")
	%NotesCaption.text = tr("音符数")
	$Score/Metrics.visible = %Tempo.visible or %Duration.visible or %Summary.visible
	_field(%Tuning, tr("调弦（低 → 高） · %s") % "  ".join(info.tuning) if info.has("tuning") else "")
	_field(%Capo, tr("变调夹 · %d 品") % int(track.capo) if track.has("capo") else "")
	var has_score: bool = %Tempo.visible or %Duration.visible or %Summary.visible or %Tuning.visible or %Capo.visible
	$Score.visible = has_score
	_field(%Section, tr("原谱"))
	$Rule.visible = has_score

	for entry in [[%Artist, "artist", "艺人 · %s"], [%Album, "album", "专辑 · %s"], [%Genre, "genre", "风格 · %s"]]:
		var value := str(info.get(entry[1], ""))
		if entry[1] == "artist" and value == author: value = ""
		_field(entry[0], tr(entry[2]) % value if not value.is_empty() else "")
	$Release.visible = %Artist.visible or %Album.visible or %Genre.visible
	_field(%Description, str(info.get("description", "")))
	%AboutCaption.text = tr("简介")
	$DescriptionGroup.visible = %Description.visible
	_show_chord_diagrams(info.get("chord_diagrams", []))
	_translate_chord_diagrams()


func show_status(title: String, kind: String, message: String) -> void:
	_field(%Title, title)
	_field(%Kind, kind)
	_field(%Author, "")
	%Cover.texture = null
	%Cover.hide()
	$Release.hide()
	$DescriptionGroup.hide()
	_show_chord_diagrams([])
	$Rule.hide()
	$Score.show()
	$Score/Metrics.show()
	%Section.hide()
	_metric(%Tempo, "", false)
	_metric(%Duration, "", false)
	_metric(%Summary, message)
	%NotesCaption.hide()
	%Tuning.hide()
	%Capo.hide()


func _show_chord_diagrams(value: Variant) -> void:
	var shapes: Array = value if value is Array else []
	if shapes == _chord_shapes: return
	_chord_shapes = shapes
	var flow: HFlowContainer = %ChordDiagramFlow
	for card in flow.get_children():
		flow.remove_child(card)
		card.queue_free()
	$ChordDiagrams.visible = not shapes.is_empty()
	for shape: Dictionary in shapes:
		var card := VBoxContainer.new()
		card.add_theme_constant_override("separation", 4)
		card.mouse_filter = Control.MOUSE_FILTER_PASS
		var caption := Label.new()
		caption.theme_type_variation = &"ChordLabel"
		caption.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		caption.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		caption.mouse_filter = Control.MOUSE_FILTER_PASS
		card.add_child(caption)
		var diagram := ChordDiagram.new()
		diagram.shape = shape
		diagram.mouse_filter = Control.MOUSE_FILTER_IGNORE
		card.add_child(diagram)
		flow.add_child(card)


func _translate_chord_diagrams() -> void:
	_field(%ChordDiagramCaption, tr("和弦指法表"))
	var locale := Locale.resolve(TranslationServer.get_locale())
	var metadata_locale := _metadata_locale if not _metadata_locale.is_empty() else TranslationServer.get_locale()
	for index in _chord_shapes.size():
		var shape: Dictionary = _chord_shapes[index]
		var name := ChartLibrary.chord_diagram_name(shape, metadata_locale)
		if shape.has("source_page"):
			var source_format: String = {"zh_CN": "第 %d 页", "zh_TW": "第 %d 頁"}.get(locale, "p. %d")
			name += " · " + source_format % int(shape.source_page)
		var caption: Label = %ChordDiagramFlow.get_child(index).get_child(0)
		_field(caption, name)
		caption.tooltip_text = name


func _metric(label: Label, value: String, reserve_column := true) -> void:
	_field(label, value)
	var column := label.get_parent()
	column.get_child(0).visible = label.visible
	column.visible = reserve_column or label.visible


func _field(label: Label, value: String) -> void:
	label.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	label.text = value
	label.visible = not value.is_empty()
