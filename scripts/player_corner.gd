class_name PlayerCorner
extends Control
## Home-only player avatar. The caller controls its visibility and current profile.

signal opened

const ThemeLibrary = preload("res://scripts/ui_theme_library.gd")

var _profile: Dictionary = {}
var _stats: Dictionary = {}
var _colors: Dictionary = {}
var _style_id := "ticket"
var _overrides: Dictionary = {}


func _ready() -> void:
	%AvatarButton.pressed.connect(func() -> void:
		%Preview.hide()
		opened.emit())
	%AvatarButton.mouse_entered.connect(func() -> void: %Preview.visible = not _profile.is_empty())
	%AvatarButton.mouse_exited.connect(func() -> void: %Preview.hide())
	%AvatarButton.focus_entered.connect(func() -> void: %Preview.visible = not _profile.is_empty())
	%AvatarButton.focus_exited.connect(func() -> void: %Preview.hide())
	visibility_changed.connect(func() -> void:
		if not visible: %Preview.hide())
	_apply()


func refresh(profile: Dictionary, stats: Dictionary, colors: Dictionary, style_id := "ticket", overrides: Dictionary = {}) -> void:
	_profile = profile.duplicate(true)
	_stats = stats.duplicate(true)
	_colors = colors.duplicate(true)
	_style_id = style_id
	_overrides = overrides.duplicate()
	if is_node_ready(): _apply()


func _notification(what: int) -> void:
	if what == NOTIFICATION_TRANSLATION_CHANGED and is_node_ready(): _apply()


func _apply() -> void:
	var player_name := str(_profile.get("name", "")).strip_edges()
	%Initial.text = player_name.left(1).to_upper() if not player_name.is_empty() else "+"
	if _profile.is_empty(): %Preview.hide()
	%Initial.set_meta("i18n_text", {"source": "%s", "values": %Initial.text})
	var songs: Dictionary = _stats.get("songs", {})
	%SongCount.text = tr("生涯歌曲 %d 首") % int(songs.get("song_count", 0))
	%CompletedCount.text = tr("生涯演奏 %d 次") % int(songs.get("completed_count", 0))
	%BestCombo.text = tr("最长连击 %d 次") % int(songs.get("best_combo", 0))
	var rating := float(songs.get("best_performance_percent", -1.0))
	%BestScore.text = tr("生涯最高评分 %.1f%%") % rating if rating >= 0.0 else tr("生涯最高评分 —")
	var accent: Color = _colors.get("accent", Color("d5ad73"))
	var ink: Color = _colors.get("ink", Color("f0e7d9"))
	var panel: Color = _colors.get("panel", Color("211b17"))
	for state in ["normal", "hover", "pressed", "focus", "disabled"]:
		var box := StyleBoxFlat.new()
		box.bg_color = panel.lightened(0.12) if state in ["hover", "focus"] else panel
		box.set_border_width_all(0)
		box.set_corner_radius_all(34)
		box.corner_detail = 20
		box.anti_aliasing = true
		box.anti_aliasing_size = 1.5
		%AvatarButton.add_theme_stylebox_override(state, box)
	%AvatarRim.color = accent
	%Initial.add_theme_color_override("font_color", accent)
	for label in [%SongCount, %CompletedCount, %BestCombo, %BestScore]: label.add_theme_color_override("font_color", ink)
	var preview_style := ThemeLibrary.pause_panel_style(_style_id, _overrides)
	preview_style.content_margin_left = 20
	preview_style.content_margin_right = 20
	preview_style.content_margin_top = 18
	preview_style.content_margin_bottom = 18
	%Preview.add_theme_stylebox_override("panel", preview_style)
	%AvatarImage.texture = null
	var encoded := str(_profile.get("avatar_png", ""))
	if not encoded.is_empty():
		var image := Image.new()
		if image.load_png_from_buffer(Marshalls.base64_to_raw(encoded)) == OK:
			%AvatarImage.texture = ImageTexture.create_from_image(image)
	%AvatarImage.visible = %AvatarImage.texture != null
	%Initial.visible = not %AvatarImage.visible
