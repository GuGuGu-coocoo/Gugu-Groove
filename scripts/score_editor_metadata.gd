extends VBoxContainer
## Edits only authored metadata for the selected score. Original notation and audio stay untouched.

signal saved(score_path: String)
signal draft_applied(metadata: Dictionary)
signal closed
signal proof_locale_selected(locale: String)

const SongMetadata := preload("res://scripts/song_metadata.gd")
const ChartLibrary := preload("res://scripts/chart_library.gd")
const ExternalBacking := preload("res://scripts/external_backing.gd")
const Locale := preload("res://scripts/ui_locale.gd")
const UISelection := preload("res://scripts/ui_selection.gd")
const AuthoredText := preload("res://scripts/score_editor_authored_text.gd")
const Parts := preload("res://scripts/score_editor_extract_parts.gd")

var _score_path := ""
var _metadata_path := ""
var _original_bytes := PackedByteArray()
var _original_exists := false
var _original: Dictionary = {}
var _draft: Dictionary = {}
var _reading_fields := false
var _status_key := ""
var _editing_draft := false
var _placeholders: Dictionary = {}
var _song := {}
var _track := {}
var _targets: Array[Dictionary] = []
var _preferred_proof_locale: Variant = null

@onready var _language: OptionButton = %Language
@onready var _inputs: Dictionary = {
	"title": %SongTitle, "subtitle": %Subtitle, "author": %Author, "artist": %Artist,
	"album": %Album, "genre": %Genre, "description": %Description,
}


func _ready() -> void:
	for field: String in _inputs:
		var input: Control = _inputs[field]
		if input is LineEdit: input.text_changed.connect(_set_text_field.bind(field))
		else: input.text_changed.connect(_description_changed)
	_language.item_selected.connect(_load_fields)
	%TextTarget.item_selected.connect(_show_target.unbind(1))
	%TargetText.text_changed.connect(_target_changed)
	%ProofLanguage.item_selected.connect(func(index: int) -> void:
		var locale := _normalize_locale(str(_language.get_item_metadata(index)))
		set_preferred_proof_locale(locale)
		_language.select(index)
		_load_fields(index)
		_refresh_proof()
		proof_locale_selected.emit(locale))
	%ProofView.item_selected.connect(_refresh_proof.unbind(1))
	%ProofScore.authored_text_selected.connect(_pick_proof_text)
	for button: Button in [%PreviewInfo, %PreviewPaper]:
		UISelection.bind_pointer(button)
		button.pressed.connect(_open_proof.bind(button == %PreviewPaper))
	UISelection.bind_pointer(%Save)
	%Save.pressed.connect(_save)
	%Discard.confirmed.connect(func() -> void: closed.emit())
	_refresh_language()


func open(song: Dictionary, track := {}, working := {}) -> void:
	_editing_draft = false
	_song = song
	_track = track
	_placeholders = {"title": song.get("title", ""), "author": song.get("composer", ""),
		"artist": song.get("artist", ""), "album": song.get("album", ""), "subtitle": song.get("subtitle", "")}
	_score_path = str(song.get("path", ""))
	_metadata_path = _sidecar_for(_score_path)
	_original.clear()
	_original_bytes = PackedByteArray()
	_original_exists = false
	if not _metadata_path.is_empty() and FileAccess.file_exists(_metadata_path):
		_original_exists = true
		var file := FileAccess.open(_metadata_path, FileAccess.READ)
		if file == null:
			_metadata_path = ""
		else:
			_original_bytes = file.get_buffer(file.get_length())
			var data: Variant = SongMetadata.decode(_original_bytes.get_string_from_utf8())
			if data is Dictionary and AuthoredText.can_edit_labels(data):
				_original = data
			else:
				_metadata_path = ""
	if not working.is_empty() and not _metadata_path.is_empty():
		_editing_draft = true
		_original = Parts.working_metadata(working, _original)
	_draft = _original.duplicate(true)
	_build_targets()
	_build_languages(_original.get("translations", {}))
	_load_fields(0)
	_set_status("editor.metadata.read_error" if _metadata_path.is_empty() else "")
	_language.disabled = _metadata_path.is_empty()
	%FormScroll.scroll_vertical = 0


func source_snapshot() -> Dictionary:
	return {"path": _metadata_path, "bytes": _original_bytes, "exists": _original_exists}


func open_draft(metadata: Dictionary, track := {}) -> void:
	_editing_draft = true
	_song = {"title": str(metadata.get("title", tr("editor.workbench.untitled")))}
	_track = track
	_placeholders = {"title": tr("editor.workbench.untitled")}
	_original = metadata.duplicate(true)
	_draft = _original.duplicate(true)
	_build_targets()
	_build_languages(_original.get("translations", {}))
	_load_fields(0)
	_language.disabled = false
	_set_status("")
	%FormScroll.scroll_vertical = 0


func request_close() -> void:
	if _draft == _original:
		closed.emit()
	elif not has_open_dialog():
		%Discard.popup_centered()


func has_open_dialog() -> bool:
	return %Discard.visible or %Proof.visible


func _notification(what: int) -> void:
	if what != NOTIFICATION_TRANSLATION_CHANGED or not is_node_ready(): return
	_refresh_language()


func _refresh_language() -> void:
	%Heading.text = tr("曲目信息")
	if _language.item_count > 0: _language.set_item_text(0, tr("editor.metadata.default"))
	%LanguageLabel.text = tr("editor.metadata.language")
	%SongTitleLabel.text = tr("editor.metadata.title")
	%AuthorLabel.text = tr("作者")
	%ArtistLabel.text = tr("editor.metadata.artist")
	%AlbumLabel.text = tr("editor.metadata.album")
	%GenreLabel.text = tr("editor.metadata.genre")
	%DescriptionLabel.text = tr("简介")
	%Proof.ok_button_text = tr("关闭")
	%ProofView.clear()
	%ProofView.add_item(tr("歌曲信息"))
	%ProofView.add_item(tr("乐谱预览"))
	%Save.text = tr("保存")
	%Discard.title = tr("曲目信息")
	%Discard.dialog_text = tr("editor.metadata.unsaved")
	%Discard.ok_button_text = tr("midi.fingering.discard")
	%Discard.cancel_button_text = tr("取消")
	_set_status(_status_key)


func _shortcut_input(event: InputEvent) -> void:
	if not is_visible_in_tree() or has_open_dialog(): return
	if event is InputEventKey and event.pressed and not event.echo and event.keycode == KEY_S:
		if not (event.meta_pressed if OS.has_feature("macos") else event.ctrl_pressed): return
		_save()
		get_viewport().set_input_as_handled()


func _build_languages(translations: Dictionary) -> void:
	_language.clear()
	_language.add_item(tr("editor.metadata.default"))
	_language.set_item_metadata(0, "")
	var registered := PackedStringArray()
	for code: String in Locale.LANGUAGES:
		var target := code
		for tag: String in translations:
			if _normalize_locale(tag) == _normalize_locale(code):
				target = tag
				break
		_add_language(Locale.LANGUAGES[code], target)
		registered.append(target)
	for tag: String in translations:
		if not registered.has(tag) and not tag.is_empty(): _add_language(tag, tag)
	_language.select(0)
	%ProofLanguage.clear()
	for index in _language.item_count: %ProofLanguage.add_item(_language.get_item_text(index))


func _add_language(caption: String, tag: String) -> void:
	_language.add_item(caption)
	_language.set_item_metadata(_language.item_count - 1, tag)


func _load_fields(index: int) -> void:
	_reading_fields = true
	var tag: String = _language.get_item_metadata(index)
	var fields: Variant = _draft if tag.is_empty() else _draft.get("translations", {}).get(tag, {})
	for field: String in _inputs:
		var value: Variant = fields.get(field, "") if fields is Dictionary else ""
		var input: Control = _inputs[field]
		input.text = value if value is String else ""
		if input is LineEdit:
			input.placeholder_text = str(_draft.get(field, _placeholders.get(field, "")))
	_reading_fields = false
	var valid := fields is Dictionary
	for input: Control in _inputs.values(): input.set("editable", valid and _can_edit())
	if not valid: _set_status("editor.metadata.read_error")
	elif not _metadata_path.is_empty() and _status_key == "editor.metadata.read_error": _set_status("")
	_show_target()
	_update_save_button()


func _build_targets() -> void:
	_targets = AuthoredText.targets(_track, _draft)
	%TextTarget.clear()
	for entry: Dictionary in _targets:
		var caption: String = entry.source
		match entry.kind:
			"track": caption = "%s · %s" % [tr("演奏轨道"), caption]
			"diagram": caption = "%s · %s" % [tr("和弦指法表"), caption]
			"mark":
				var mark: Dictionary = entry.mark
				var below: bool = mark.get("placement", "below" if mark.kind == "lyric" else "above") == "below"
				caption = Locale.message("editor.metadata.mark_position", {
					"bar": int(mark.get("bar", 0)) + 1,
					"beat": Locale.decimal(float(mark.get("beat", 0.0)) + 1.0, 3),
					"position": tr("editor.metadata.below" if below else "editor.metadata.above"), "text": caption})
		%TextTarget.add_item(caption.replace("\n", " "))
	for control: Control in [%TargetLabel, %TextTarget, %TranslationLabel, %TargetText]:
		control.visible = not _targets.is_empty()
	%PreviewPaper.disabled = _track.get("score_bars", []).is_empty()


func _show_target() -> void:
	if %TextTarget.selected < 0: return
	var entry: Dictionary = _targets[%TextTarget.selected]
	var language := str(_language.get_selected_metadata())
	var field: TextEdit = %TargetText
	field.text = AuthoredText.read(_draft, entry, language)
	field.placeholder_text = AuthoredText.placeholder(_draft, entry, language)
	field.tooltip_text = entry.source
	field.editable = _can_edit() and not language.is_empty()


func _target_changed() -> void:
	if _reading_fields or not %TargetText.editable or %TextTarget.selected < 0: return
	AuthoredText.write(_draft, _targets[%TextTarget.selected], _language.get_selected_metadata(), %TargetText.text)
	_set_status("")
	_update_save_button()


func _open_proof(paper: bool) -> void:
	%ProofView.select(1 if paper else 0)
	%ProofView.set_item_disabled(1, %PreviewPaper.disabled)
	%ProofLanguage.select(_proof_locale_index())
	%Proof.popup_centered_ratio(0.85)
	_refresh_proof()


func set_preferred_proof_locale(locale: Variant) -> void:
	_preferred_proof_locale = _normalize_locale(locale) if locale is String else null


func _proof_locale_index() -> int:
	if _preferred_proof_locale != null:
		for index in _language.item_count:
			if _normalize_locale(str(_language.get_item_metadata(index))) == _preferred_proof_locale: return index
	return _language.selected


func _refresh_proof() -> void:
	var tag := str(_language.get_item_metadata(%ProofLanguage.selected))
	var proof := AuthoredText.preview(_song, _track, _draft, tag)
	var paper: bool = %ProofView.selected == 1
	%Proof.title = %ProofView.text
	%ProofScore.visible = paper
	%InfoScroll.visible = not paper
	if paper:
		for mark: Dictionary in proof.track.get("score_marks", []):
			var key := ChartLibrary.notation_key(mark)
			if not key.is_empty(): mark["_editor_text_key"] = key
		%ProofScore.set_score(proof.song, proof.track, true)
		if %TextTarget.selected >= 0 and _targets[%TextTarget.selected].kind == "mark":
			%ProofScore.scroll_to_written_measure.call_deferred(int(_targets[%TextTarget.selected].mark.bar))
	else:
		%ProofInfo.show_song(proof.track, str(proof.info.get("title", _song.get("title", ""))), proof.info, tag)


func _pick_proof_text(key: String) -> void:
	for index in _targets.size():
		var entry: Dictionary = _targets[index]
		if entry.kind != "mark" or entry.key != key: continue
		%TextTarget.select(index)
		_language.select(%ProofLanguage.selected)
		_load_fields(_language.selected)
		%Proof.hide()
		if %TargetText.editable: %TargetText.grab_focus()
		else: _language.grab_focus()
		return


func _description_changed() -> void:
	_set_text_field(%Description.text, "description")


func _set_text_field(text: String, field: String) -> void:
	if _reading_fields or not _can_edit(): return
	var tag: String = _language.get_selected_metadata()
	var trimmed := text.strip_edges()
	if tag.is_empty():
		# An empty legacy introduction explicitly suppresses text from the score.
		_set_field(_draft, _original, field, trimmed, field == "description")
	else:
		var translations: Dictionary = _draft.get("translations", {})
		var entries: Variant = translations.get(tag, {})
		if not entries is Dictionary: return
		var original_entries: Dictionary = _original.get("translations", {}).get(tag, {})
		_set_field(entries, original_entries, field, trimmed, false)
		if not entries.is_empty() or _original.get("translations", {}).has(tag):
			translations[tag] = entries
		else:
			translations.erase(tag)
		if not translations.is_empty() or _original.has("translations"):
			_draft["translations"] = translations
		else:
			_draft.erase("translations")
	_set_status("")
	_update_save_button()


func _save() -> void:
	if %Save.disabled: return
	if _editing_draft:
		_original = _draft.duplicate(true)
		_update_save_button()
		_set_status("editor.metadata.saved")
		draft_applied.emit(_original.duplicate(true))
		return
	if _sidecar_for(_score_path) != _metadata_path or not _unchanged_on_disk():
		_set_status("editor.metadata.changed")
		return
	var temporary := _metadata_path + ".%d.tmp" % Time.get_ticks_usec()
	var text := SongMetadata.encode(_draft)
	var file := FileAccess.open(temporary, FileAccess.WRITE)
	if file == null:
		_set_status("editor.metadata.write_error")
		return
	file.store_string(text)
	file.flush()
	var error := file.get_error()
	file.close()
	if not _unchanged_on_disk():
		DirAccess.remove_absolute(temporary)
		_set_status("editor.metadata.changed")
		return
	if error != OK or DirAccess.rename_absolute(temporary, _metadata_path) != OK:
		DirAccess.remove_absolute(temporary)
		_set_status("editor.metadata.write_error")
		return
	_original_exists = true
	_original_bytes = text.to_utf8_buffer()
	_original = _draft.duplicate(true)
	_update_save_button()
	_set_status("editor.metadata.saved")
	saved.emit(_score_path)


func _unchanged_on_disk() -> bool:
	if FileAccess.file_exists(_metadata_path) != _original_exists: return false
	return not _original_exists or FileAccess.get_file_as_bytes(_metadata_path) == _original_bytes


func _update_save_button() -> void:
	%Save.disabled = not _can_edit() or _draft == _original


func _can_edit() -> bool:
	return _editing_draft or not _metadata_path.is_empty()


func _set_status(key: String) -> void:
	_status_key = key
	%Status.text = tr(key) if not key.is_empty() else ""
	%Status.tooltip_text = %Status.text


static func _set_field(fields: Dictionary, original: Dictionary, field: String, value: String, allow_empty: bool) -> void:
	var previous: Variant = original.get(field)
	if previous is String and previous.strip_edges() == value:
		fields[field] = previous
	elif not value.is_empty() or (allow_empty and original.has(field)):
		fields[field] = value
	else:
		fields.erase(field)


static func _normalize_locale(code: String) -> String:
	return code.to_lower().replace("-", "_")


static func _sidecar_for(score_path: String) -> String:
	if not FileAccess.file_exists(score_path) or not ExternalBacking.is_score(score_path): return ""
	var existing := ExternalBacking.metadata_path(score_path)
	if not existing.is_empty(): return existing
	var folder := score_path.get_base_dir()
	for filename: String in DirAccess.get_files_at(folder):
		if filename != score_path.get_file() and ExternalBacking.is_score(folder.path_join(filename)):
			return score_path + ".json"
	return folder.path_join("song.json")
