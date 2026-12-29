class_name PlayerCareerView
extends Control

const Locale = preload("res://scripts/ui_locale.gd")
const UIMessages = preload("res://scripts/ui_messages.gd")
## Profile selection and career view. Data and persistence belong to the caller.

signal create_requested(player_name: String)
signal delete_requested(id: String)
signal switch_requested(id: String)
signal import_requested(path: String)
signal export_requested(id: String, path: String)
signal import_choice(action: String)
signal save_conflict_choice(action: String)
signal avatar_requested(id: String, path: String)
signal avatar_cropped(id: String, png: PackedByteArray)
signal avatar_cleared(id: String)
signal closed

const UISelection = preload("res://scripts/ui_selection.gd")
const RehearsalStyle = preload("res://scripts/ui_rehearsal_style.gd")
const Career = preload("res://scripts/player_career.gd")
const ShareData = preload("res://scripts/player_share_data.gd")
const SongRow = preload("res://scenes/player_song_row.tscn")
const RecordRow = preload("res://scenes/player_record_row.tscn")
const SAVE_CONFLICT_SIZE := Vector2i(620, 240)

enum Action { NEW, AVATAR, CLEAR_AVATAR, IMPORT, EXPORT, DELETE }
const MENU_ICONS := {
	Action.NEW: preload("res://assets/ui/actions/user-round-plus.svg"),
	Action.AVATAR: preload("res://assets/ui/actions/image.svg"),
	Action.CLEAR_AVATAR: preload("res://assets/ui/actions/rotate-ccw.svg"),
	Action.IMPORT: preload("res://assets/ui/actions/upload.svg"),
	Action.EXPORT: preload("res://assets/ui/actions/download.svg"),
	Action.DELETE: preload("res://assets/ui/actions/trash.svg"),
}
var selected_id := ""
var song_title_for_id: Callable
var song_author_for_id: Callable
var _style_id := "staff"
var _share_origin: Button
var _profiles: Array[Dictionary] = []
var _active_id := ""
var _stats: Dictionary = {}
var _can_switch := true
var _song_id := ""
var _song_groups: Dictionary = {}
var _avatar_crop_id := ""
var _delete_id := ""
var _export_id := ""
var _avatar_id := ""
var _copy_button: Button
var _merge_button: Button
var _conflict_mode := "import"
var _import_merge_conflict := false
var _save_conflict_disk_time := ""
var _save_conflict_pending_time := ""
var _notice_store: PlayerProfileStore
var _save_error := ""

@onready var player_list: OptionButton = %Players
@onready var name_edit: LineEdit = %PlayerName
@onready var history_list: ScrollContainer = %History
@onready var _switch_slot_min: Vector2 = %Switch.get_parent().custom_minimum_size
var _colors: Dictionary = {}


func _ready() -> void:
	resized.connect(_fit_panel)
	_fit_panel()
	player_list.item_selected.connect(_select_player)
	for button: Button in [%Manage, %Close, %BackToCareer, %Switch, %Share, %CreatePlayer]:
		UISelection.bind_pointer(button)
	%Share.pressed.connect(_share)
	%SharePreview.closed.connect(_restore_after_share)
	%Manage.get_popup().id_pressed.connect(_manage)
	%Portrait.pressed.connect(_choose_avatar)
	%Switch.minimum_size_changed.connect(_reserve_switch_slot)
	%Switch.pressed.connect(func() -> void:
		if _can_switch and not selected_id.is_empty(): switch_requested.emit(selected_id))
	%CreatePlayer.pressed.connect(begin_create)
	%AvatarCrop.applied.connect(func(png: PackedByteArray) -> void:
		var id := _avatar_crop_id
		_avatar_crop_id = ""
		if not id.is_empty(): avatar_cropped.emit(id, png))
	%AvatarCrop.canceled.connect(func() -> void:
		_avatar_crop_id = ""
		if is_visible_in_tree() and not selected_id.is_empty(): %Portrait.grab_focus())
	%BackToCareer.pressed.connect(func() -> void: _show_song(""))
	%NameDialog.confirmed.connect(func() -> void:
		var value := name_edit.text.strip_edges()
		if value.is_empty(): return
		create_requested.emit(value))
	name_edit.text_changed.connect(func(value: String) -> void: %NameDialog.get_ok_button().disabled = value.strip_edges().is_empty())
	name_edit.text_submitted.connect(func(_value: String) -> void:
		if not %NameDialog.get_ok_button().disabled:
			%NameDialog.hide()
			%NameDialog.confirmed.emit())
	%AvatarDialog.file_selected.connect(func(path: String) -> void:
		if not _avatar_id.is_empty(): avatar_requested.emit(_avatar_id, path)
		_avatar_id = "")
	%Close.pressed.connect(_close)
	%DeleteDialog.confirmed.connect(func() -> void:
		if _can_switch and not _delete_id.is_empty(): delete_requested.emit(_delete_id)
		_delete_id = "")
	%ImportDialog.file_selected.connect(func(path: String) -> void:
		if _can_switch: import_requested.emit(path))
	%ExportDialog.file_selected.connect(func(path: String) -> void:
		if not _export_id.is_empty(): export_requested.emit(_export_id, path)
		_export_id = "")
	%ConflictDialog.confirmed.connect(func() -> void:
		if _can_switch and _conflict_mode == "import": _choose_conflict("replace"))
	%ConflictDialog.custom_action.connect(func(action: StringName) -> void:
		%ConflictDialog.hide()
		if _can_switch: _choose_conflict(str(action)))
	%ConflictDialog.canceled.connect(func() -> void: _choose_conflict("cancel"))
	_copy_button = %ConflictDialog.add_button(tr("另存新玩家"), false, "copy")
	_merge_button = %ConflictDialog.add_button(tr("合并演奏记录"), false, "merge")
	visibility_changed.connect(func() -> void:
		if not visible:
			if %SharePreview.visible: %SharePreview.cancel()
			if %AvatarCrop.visible: %AvatarCrop.cancel()
			for dialog in _dialogs(): dialog.hide()
			_avatar_crop_id = "")
	_refresh_labels()
	_reserve_switch_slot()
	_update_actions()


func refresh(profiles: Array[Dictionary], active_id: String, stats_by_id: Dictionary, can_switch: bool) -> void:
	var previous := selected_id if active_id == _active_id else active_id
	if active_id != _active_id: _song_id = ""
	_profiles = profiles.duplicate(true)
	_active_id = active_id
	_stats = stats_by_id.duplicate(true)
	_can_switch = can_switch
	if not is_node_ready(): return
	player_list.clear()
	var selected_index := -1
	for profile: Dictionary in _profiles:
		var id := str(profile.get("id", ""))
		var index := player_list.item_count
		player_list.add_item(str(profile.get("name", "")))
		player_list.set_item_metadata(index, id)
		if id == previous: selected_index = index
	if selected_index < 0:
		for index in range(player_list.item_count):
			if str(player_list.get_item_metadata(index)) == active_id:
				selected_index = index
				break
	if selected_index < 0 and player_list.item_count > 0: selected_index = 0
	selected_id = ""
	if selected_index >= 0:
		player_list.select(selected_index)
		selected_id = str(player_list.get_item_metadata(selected_index))
	_refresh_labels()
	_refresh_selected()


func apply_colors(colors: Dictionary, style_id := "staff", ui_theme: Theme = null) -> void:
	_colors = colors
	_style_id = style_id
	%SharePreview.theme = ui_theme
	_tint_menu()
	_style_conflict_dialog(colors)
	for row in %HistoryRows.get_children(): _color_record(row)
	for row in %SongRows.get_children():
		if row is Button: _color_song(row)
	player_list.add_theme_stylebox_override("normal", StyleBoxEmpty.new())
	player_list.add_theme_color_override("font_color", colors.ink)
	player_list.add_theme_color_override("font_focus_color", colors.ink)
	for state in ["normal", "hover", "pressed", "focus", "disabled"]:
		var box := StyleBoxFlat.new()
		box.bg_color = colors.panel
		box.set_border_width_all(0)
		box.set_corner_radius_all(40)
		box.corner_detail = 20
		box.anti_aliasing = true
		box.anti_aliasing_size = 1.5
		%Portrait.add_theme_stylebox_override(state, box)
	%PortraitRim.color = colors.accent


func _style_conflict_dialog(colors: Dictionary) -> void:
	var dialog: ConfirmationDialog = %ConflictDialog
	var frame := StyleBoxFlat.new()
	frame.bg_color = Color(colors.panel, 1.0)
	frame.border_color = colors.line
	frame.set_border_width_all(1)
	frame.set_expand_margin(SIDE_TOP, dialog.get_theme_constant("title_height"))
	dialog.add_theme_stylebox_override("embedded_border", frame)
	dialog.add_theme_stylebox_override("embedded_unfocused_border", frame)
	dialog.add_theme_color_override("title_color", colors.ink)
	dialog.add_theme_stylebox_override("panel", get_theme_stylebox("panel", "PanelContainer"))
	%SaveConflictArchive.add_theme_color_override("font_color", colors.accent)
	%SaveConflictTime.add_theme_color_override("font_color", colors.accent)


func show_message(message: String) -> void:
	_notice_store = null
	_save_error = ""
	UIMessages.apply(%Message, message)
	%Message.visible = not %Message.text.is_empty()


func show_notices(store: PlayerProfileStore) -> void:
	show_message("")
	_notice_store = store
	_refresh_message()


func show_save_error(source: String) -> void:
	show_message("")
	_save_error = source
	_refresh_message()


func _refresh_message() -> void:
	if _notice_store != null:
		%Message.text = "\n".join(_notice_store.notices)
	elif not _save_error.is_empty():
		%Message.text = Locale.issue(Locale.message("玩家存档：%s", tr(_save_error)), "PLAYER_SAVE")
	else:
		UIMessages.refresh(%Message)
	%Message.visible = not %Message.text.is_empty()


func show_import_conflict(merge_conflict := false) -> void:
	if not _can_switch: return
	_conflict_mode = "import"
	_import_merge_conflict = merge_conflict
	_refresh_conflict_labels()
	%ConflictDialog.popup_centered(Vector2i(620, 220))


func show_save_conflict(disk_time := "", pending_time := "") -> void:
	if not _can_switch: return
	_conflict_mode = "save"
	_save_conflict_disk_time = disk_time
	_save_conflict_pending_time = pending_time
	_refresh_conflict_labels()
	%ConflictDialog.popup_centered(SAVE_CONFLICT_SIZE)
	%ConflictDialog.get_cancel_button().grab_focus()


func _choose_conflict(action: String) -> void:
	if _conflict_mode == "save": save_conflict_choice.emit("replace" if action == "merge" else action)
	else: import_choice.emit(action)


func _refresh_conflict_labels() -> void:
	var dialog: ConfirmationDialog = %ConflictDialog
	var saving := _conflict_mode == "save"
	dialog.get_ok_button().visible = not saving
	dialog.get_label().visible = not saving
	dialog.ok_button_text = tr("覆盖当前存档")
	dialog.cancel_button_text = tr("player.save_conflict.later" if saving else "取消")
	%SaveConflictDetails.visible = saving
	if _copy_button != null:
		_copy_button.text = tr("player.save_conflict.copy" if saving else "另存新玩家")
	if _merge_button != null:
		_merge_button.disabled = not saving and _import_merge_conflict
		_merge_button.text = tr("player.save_conflict.merge" if saving else "合并演奏记录")
	if saving:
		dialog.title = tr("player.save_conflict.title")
		dialog.dialog_text = ""
		%SaveConflictArchive.text = tr("player.save_conflict.archive")
		%SaveConflictTime.text = tr("player.save_conflict.time")
		%SaveConflictExisting.text = tr("player.save_conflict.existing")
		%SaveConflictDiskTime.text = _conflict_time_text(_save_conflict_disk_time)
		%SaveConflictPending.text = tr("player.save_conflict.pending")
		%SaveConflictPendingTime.text = _conflict_time_text(_save_conflict_pending_time)
		# Measure wrapped text at the popup width before its initial layout.
		var margins := dialog.get_theme_stylebox("panel").get_minimum_size().x
		%SaveConflictBody.size.x = SAVE_CONFLICT_SIZE.x - margins
		%SaveConflictBody.text = tr("player.save_conflict.body")
		return
	dialog.title = tr("玩家存档已存在")
	dialog.dialog_text = tr("同一演奏记录或玩家信息存在差异，无法直接合并。请选择覆盖或另存。") if _import_merge_conflict else tr("已存在同一玩家的存档。可合并互不冲突的演奏记录；覆盖将采用导入版本，另存将建立独立玩家。")


func _conflict_time_text(iso: String) -> String:
	return tr("player.save_conflict.unknown_time") if iso.is_empty() else Locale.date_time(iso, true)


func _notification(what: int) -> void:
	if what == NOTIFICATION_TRANSLATION_CHANGED and is_node_ready(): refresh(_profiles, _active_id, _stats, _can_switch)


func _dialogs() -> Array:
	return [%NameDialog, %ImportDialog, %ExportDialog, %AvatarDialog, %DeleteDialog, %ConflictDialog, %AvatarCrop, %SharePreview]


func _unhandled_key_input(event: InputEvent) -> void:
	if not visible or not event.is_action_pressed("ui_cancel"): return
	for dialog in _dialogs():
		if dialog.visible: return
	if _song_id.is_empty(): _close()
	else: _show_song("")
	get_viewport().set_input_as_handled()


func _refresh_labels() -> void:
	_refresh_message()
	%Title.text = tr("玩家生涯")
	_icon_label(%Manage, "管理玩家")
	%CreatePlayer.text = tr("创建玩家")
	%SongsCaption.text = tr("我的歌曲")
	_icon_label(%BackToCareer, "返回生涯")
	%SongsEmpty.text = tr("暂无演奏记录")
	%HistoryCaption.text = tr("成绩记录")
	_icon_label(%Switch, "切换到此玩家")
	%Portrait.tooltip_text = tr("更换头像")
	_icon_label(%Close, "关闭")
	%NameDialog.title = tr("新增玩家")
	%NameDialog.ok_button_text = tr("创建")
	name_edit.placeholder_text = tr("输入玩家名称")
	%NameDialog.cancel_button_text = tr("取消")
	%AvatarDialog.title = tr("选择玩家头像")
	%AvatarDialog.filters = PackedStringArray(["*.png, *.jpg, *.jpeg, *.webp ; " + tr("图片")])
	%ImportDialog.title = tr("导入玩家存档")
	%ExportDialog.title = tr("导出玩家存档")
	var save_filter := PackedStringArray(["*.ggsave ; " + tr("Gugu Groove 玩家存档")])
	%ImportDialog.filters = save_filter
	%ExportDialog.filters = save_filter
	%DeleteDialog.title = tr("删除玩家")
	if not _delete_id.is_empty():
		%DeleteDialog.dialog_text = tr("删除玩家“%s”及其本地生涯记录？此操作不能撤销。") % _player_name(_delete_id)
	%DeleteDialog.ok_button_text = tr("删除")
	%DeleteDialog.cancel_button_text = tr("取消")
	_refresh_conflict_labels()
	var menu: PopupMenu = %Manage.get_popup()
	menu.clear()
	for item in [["新增玩家", Action.NEW], ["更换头像", Action.AVATAR], ["恢复默认头像", Action.CLEAR_AVATAR],
			["导入存档", Action.IMPORT], ["导出存档", Action.EXPORT], ["删除玩家", Action.DELETE]]:
		if item[1] in [Action.IMPORT, Action.DELETE]: menu.add_separator()
		menu.add_icon_item(MENU_ICONS[item[1]], tr(item[0]), item[1])
	_tint_menu()


func _tint_menu() -> void:
	var menu: PopupMenu = %Manage.get_popup()
	for i in menu.item_count:
		if not menu.is_item_separator(i):
			menu.set_item_icon_modulate(i, menu.get_theme_color("font_color"))


func _icon_label(button: Button, key: String) -> void:
	button.tooltip_text = tr(key)
	button.accessibility_name = button.tooltip_text


func _select_player(index: int) -> void:
	selected_id = str(player_list.get_item_metadata(index))
	_song_id = ""
	_refresh_selected()


func _refresh_selected() -> void:
	var player_name := _player_name(selected_id)
	%CurrentPlayer.text = tr("当前玩家") if selected_id == _active_id and not selected_id.is_empty() else tr("尚未创建玩家") if selected_id.is_empty() else ""
	%Initial.text = player_name.left(1).to_upper() if not player_name.is_empty() else "?"
	%Initial.set_meta("i18n_text", {"source": "%s", "values": %Initial.text})
	player_list.set_meta("i18n_text", {"source": "%s", "values": player_name})
	%PortraitImage.texture = null
	for profile: Dictionary in _profiles:
		if str(profile.get("id", "")) != selected_id: continue
		var encoded := str(profile.get("avatar_png", ""))
		if encoded.is_empty(): break
		var image := Image.new()
		if image.load_png_from_buffer(Marshalls.base64_to_raw(encoded)) == OK:
			%PortraitImage.texture = ImageTexture.create_from_image(image)
	%Initial.visible = %PortraitImage.texture == null
	%PortraitImage.visible = not %Initial.visible
	var stats: Dictionary = _stats.get(selected_id, {})
	var values: Dictionary = stats.get("songs", {})
	%SongsLabel.text = tr("生涯歌曲")
	%SongsValue.text = tr("%d 首") % int(values.get("song_count", 0))
	%PlaysLabel.text = tr("生涯演奏")
	%PlaysValue.text = tr("%d 次") % int(values.get("completed_count", 0))
	%ComboLabel.text = tr("最长连击")
	%ComboValue.text = tr("%d 次") % int(values.get("best_combo", 0))
	%HighScoreLabel.text = tr("生涯最高评分")
	var rating := float(values.get("best_performance_percent", -1.0))
	%HighScoreValue.text = Locale.percent(rating, 1) if rating >= 0.0 else "—"
	_refresh_records()
	_update_actions()


func _refresh_records() -> void:
	for row in %SongRows.get_children():
		if row == %SongsEmpty: continue
		%SongRows.remove_child(row)
		row.queue_free()
	_song_groups.clear()
	var stats: Dictionary = _stats.get(selected_id, {})
	for record: Dictionary in stats.get("history", []):
		if str(record.get("kind", "")) != "song": continue
		var id := str(record.get("song_id", ""))
		if not _song_groups.has(id):
			_song_groups[id] = {"title": str(record.get("title", "")), "author": "", "records": [], "sessions": {},
				"best_rating": -1.0, "best_combo": 0, "best_record": {}}
		var group: Dictionary = _song_groups[id]
		if group.author.is_empty(): group.author = str(record.get("song_author", "")).strip_edges()
		group.records.append(record)
		if Career.is_complete_song(record):
			group.sessions[str(record.get("session_id", record.get("id", "")))] = true
			var rating := Career.primary_rating(record)
			if rating > float(group.best_rating):
				group.best_rating = rating
				group.best_record = record
			group.best_combo = maxi(int(group.best_combo), int(record.get("best_combo", 0)))
	for id: String in _song_groups:
		var group: Dictionary = _song_groups[id]
		var row := SongRow.instantiate()
		row.set_meta("song_id", id)
		_set_song_title(row.get_node("%SongTitle"), id)
		row.tooltip_text = row.get_node("%SongTitle").text
		var rating: Label = row.get_node("%BestResult")
		rating.text = Locale.message("最高成绩 %.1f%%", float(group.best_rating)) if float(group.best_rating) >= 0.0 else tr("最高成绩 —")
		row.pressed.connect(_show_song.bind(id))
		%SongRows.add_child(row)
		var sample := Locale.message("最高成绩 %.1f%%", 888.8)
		var width := rating.get_theme_font("font").get_string_size(sample, HORIZONTAL_ALIGNMENT_LEFT, -1, rating.get_theme_font_size("font_size")).x
		rating.custom_minimum_size.x = ceilf(width)
		_color_song(row)
	%SongsEmpty.visible = _song_groups.is_empty()
	%SongScroll.visible = not _song_groups.is_empty()
	_show_song(_song_id)


func refresh_song_titles() -> void:
	for row in %SongRows.get_children():
		if not row.has_meta("song_id"): continue
		var title: Label = row.get_node("%SongTitle")
		_set_song_title(title, row.get_meta("song_id"))
		row.tooltip_text = title.text
	if not _song_id.is_empty(): _refresh_detail_credits()


func _refresh_detail_credits() -> void:
	_set_song_title(%DetailTitle, _song_id)
	var group: Dictionary = _song_groups[_song_id]
	var author: String = group.author
	if song_author_for_id.is_valid(): author = song_author_for_id.call(_song_id, group.title, author)
	UIMessages.apply(%DetailAuthor, "%s", author)
	%DetailAuthor.visible = not author.is_empty()


func _set_song_title(label: Label, id: String) -> void:
	var saved_title: String = _song_groups[id].title
	var title := str(song_title_for_id.call(id, saved_title)) if song_title_for_id.is_valid() else saved_title
	UIMessages.apply(label, "%s", title)


func _color_song(row: Button) -> void:
	_color_row(row, row.get_node("Margin/Body"))


func _fit_panel() -> void:
	var available := get_viewport_rect().size - Vector2(40, 36)
	%Panel.custom_minimum_size = Vector2(minf(560, available.x), minf(720, available.y))


func _reserve_switch_slot() -> void:
	%Switch.get_parent().custom_minimum_size = %Switch.get_combined_minimum_size().max(_switch_slot_min)


func _show_song(id: String) -> void:
	var previous := _song_id
	_song_id = id if _song_groups.has(id) else ""
	var detail := not _song_id.is_empty()
	%BackToCareer.visible = detail
	%Share.visible = not selected_id.is_empty()
	_icon_label(%Share, "player.share.song" if detail else "player.share.career")
	%Overview.visible = not detail and not selected_id.is_empty()
	%Profile.visible = not detail and not selected_id.is_empty()
	%EmptyPlayer.visible = selected_id.is_empty()
	%SongDetail.visible = detail
	for row in %HistoryRows.get_children():
		%HistoryRows.remove_child(row)
		row.queue_free()
	if not detail:
		if not previous.is_empty() and is_visible_in_tree():
			for row in %SongRows.get_children():
				if row is Button and str(row.get_meta("song_id", "")) == previous: row.grab_focus()
		return
	if previous != _song_id and is_visible_in_tree():
		history_list.scroll_vertical = 0
		%BackToCareer.grab_focus()
	var group: Dictionary = _song_groups[_song_id]
	_refresh_detail_credits()
	var best := Locale.message("最高成绩 %.1f%%", float(group.best_rating)) if float(group.best_rating) >= 0.0 else tr("最高成绩 —")
	%DetailSummary.text = best + " · " + tr("完整演奏 %d 次 · 最长连击 %d 次") % [group.sessions.size(), int(group.best_combo)]
	for record: Dictionary in group.records:
		var row := RecordRow.instantiate()
		row.get_node("%RecordTitle").text = ShareData.status(record) + " · " + ShareData.mode(record)
		var share: Button = row.get_node("%ShareRecord")
		_icon_label(share, "player.share.record")
		UISelection.bind_pointer(share)
		share.pressed.connect(_share.bind(record, share))
		var record_button: Button = row.get_node("%RecordButton")
		record_button.pressed.connect(_share.bind(record, record_button))
		record_button.accessibility_name = share.accessibility_name + " · " + Locale.date_time(str(record.get("ended_at", "")))
		if record.get("mode", "") == "wait" and record.has("fluency_percent"):
			row.get_node("%Result").text = Locale.message("流畅度 %.1f%% · 正确率 %.1f%%", [float(record["fluency_percent"]), float(record.get("accuracy_percent", 0.0))])
		else:
			row.get_node("%Result").text = Locale.message("得分 %d · 最长连击 %d · 演奏评分 %.1f%%", [int(record.get("score", 0)), int(record.get("best_combo", 0)), float(record.get("performance_percent", 0.0))])
		var info := PackedStringArray()
		var date := Locale.date_time(str(record.get("ended_at", "")))
		if not date.is_empty(): info.append(date)
		info.append(ShareData.tempo(record, true))
		var track := ShareData.track_label(record, true)
		row.get_node("%Conditions").text = "  ·  ".join(info) + ("\n" + track if not track.is_empty() else "")
		%HistoryRows.add_child(row)
		_color_record(row)
	%HistoryEmpty.hide()
	history_list.show()


func _color_record(row: Node) -> void:
	_color_row(row.get_node("%RecordButton"), row.get_node("Margin/Line/Body"), row.get_node("%ShareRecord"))


func _color_row(button: Button, captions: Control, share: Button = null) -> void:
	UISelection.bind_pointer(button)
	var normal := get_theme_stylebox("normal", "Button")
	var plate := normal as RehearsalStyle.Surface
	var pressed := get_theme_stylebox("pressed", "Button") if plate != null and plate.style_id == "pedalboard" else null
	var feedback := button.get_node("_StateFeedback")
	feedback.configure(normal, get_theme_stylebox("hover", "Button"),
		get_theme_stylebox("disabled", "Button"), 0.0, 0.0, pressed, pressed != null)
	var refresh_ink := _refresh_row_ink.bind(button, captions, share)
	if not feedback.active_ink_changed.is_connected(refresh_ink): feedback.active_ink_changed.connect(refresh_ink)
	refresh_ink.call(feedback.uses_active_ink)


func _refresh_row_ink(active: bool, button: Button, captions: Control, share: Button) -> void:
	if _colors.is_empty(): return
	var single_ink := active or _style_id == "wayfinding"
	var ink := button.get_theme_color("font_hover_color" if active else "font_color")
	if share != null:
		for state in ["normal", "hover", "focus", "pressed", "hover_pressed"]:
			var key := "icon_%s_color" % state
			if single_ink: share.add_theme_color_override(key, ink)
			else: share.remove_theme_color_override(key)
	for child in captions.get_children():
		if child is TextureRect:
			child.modulate = ink if single_ink else _colors.muted
			continue
		var label := child as Label
		if label == null: continue
		var color: Color = ink if single_ink else _colors[str(label.get_meta("ui_color_role", "ink"))]
		if label.get_theme_color("font_color") != color: label.add_theme_color_override("font_color", color)


func _share(record: Dictionary = {}, origin: Button = null) -> void:
	if selected_id.is_empty() or %SharePreview.visible: return
	var data: Dictionary
	if _song_id.is_empty():
		data = ShareData.overview(_stats.get(selected_id, {}).get("songs", {}))
	else:
		data = ShareData.song(_song_groups[_song_id]) if record.is_empty() else ShareData.performance(record)
		data.title = %DetailTitle.text
		data.author = %DetailAuthor.text
	data.player = _player_name(selected_id)
	data.avatar = %PortraitImage.texture
	_share_origin = origin if origin != null else %Share
	$Margin.hide()
	%SharePreview.present(data, _style_id, _colors, %Panel.get_theme_stylebox("panel"))


func _restore_after_share() -> void:
	$Margin.show()
	if is_visible_in_tree():
		var target: Button = _share_origin if is_instance_valid(_share_origin) else %Share
		target.grab_focus()
	_share_origin = null


func _player_name(id: String) -> String:
	for profile: Dictionary in _profiles:
		if str(profile.get("id", "")) == id: return str(profile.get("name", ""))
	return ""


func _update_actions() -> void:
	var has_player := not selected_id.is_empty()
	%Switch.visible = _can_switch and has_player and selected_id != _active_id
	%Portrait.disabled = not has_player
	var menu: PopupMenu = %Manage.get_popup()
	for index in range(menu.item_count):
		var action := menu.get_item_id(index)
		if action < 0: continue
		menu.set_item_disabled(index, not _can_switch if action in [Action.NEW, Action.IMPORT] else not has_player or (not _can_switch and action != Action.EXPORT))


func _manage(action: int) -> void:
	match action:
		Action.NEW: begin_create()
		Action.AVATAR: _choose_avatar()
		Action.CLEAR_AVATAR: avatar_cleared.emit(selected_id)
		Action.IMPORT: %ImportDialog.popup_centered_ratio(0.7)
		Action.EXPORT: _choose_export()
		Action.DELETE: _confirm_delete()


func begin_create() -> void:
	if not _can_switch: return
	name_edit.text = ""
	%NameDialog.title = tr("新增玩家")
	%NameDialog.ok_button_text = tr("创建")
	%NameDialog.get_ok_button().disabled = true
	%NameDialog.popup_centered(Vector2i(440, 160))
	name_edit.grab_focus()


func edit_avatar(id: String, source: Image) -> void:
	_avatar_crop_id = id
	%AvatarCrop.open_image(source)


func _confirm_delete() -> void:
	if not _can_switch or selected_id.is_empty(): return
	_delete_id = selected_id
	%DeleteDialog.dialog_text = tr("删除玩家“%s”及其本地生涯记录？此操作不能撤销。") % _player_name(selected_id)
	%DeleteDialog.popup_centered(Vector2i(540, 180))


func _choose_export() -> void:
	if selected_id.is_empty(): return
	_export_id = selected_id
	%ExportDialog.current_file = _player_name(selected_id).validate_filename() + ".ggsave"
	%ExportDialog.popup_centered_ratio(0.7)


func _choose_avatar() -> void:
	if selected_id.is_empty(): return
	_avatar_id = selected_id
	%AvatarDialog.popup_centered_ratio(0.7)


func _close() -> void:
	_show_song("")
	hide()
	closed.emit()
