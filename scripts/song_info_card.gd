extends VBoxContainer
## The library and preparation tab present the same unscaled score information.


func show_song(track: Dictionary, title: String, info: Dictionary) -> void:
	%Kind.hide()
	_field(%Title, title)
	var author := str(info.get("author", ""))
	_field(%Author, tr("作者 · %s") % author if not author.is_empty() else "")
	var image: Image = info.get("cover")
	if image != null and not image.has_meta("display_texture"):
		image.set_meta("display_texture", ImageTexture.create_from_image(image))
	%Cover.texture = image.get_meta("display_texture") if image != null else null
	%Cover.visible = image != null

	var tempo := String.num(info.bpm, 2).trim_suffix(".0") if info.has("bpm") else ""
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


func show_status(title: String, kind: String, message: String) -> void:
	_field(%Title, title)
	_field(%Kind, kind)
	_field(%Author, "")
	%Cover.texture = null
	%Cover.hide()
	$Release.hide()
	$DescriptionGroup.hide()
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


func _metric(label: Label, value: String, reserve_column := true) -> void:
	_field(label, value)
	var column := label.get_parent()
	column.get_child(0).visible = label.visible
	column.visible = reserve_column or label.visible


func _field(label: Label, value: String) -> void:
	label.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	label.text = value
	label.visible = not value.is_empty()
