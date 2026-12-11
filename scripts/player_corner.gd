class_name PlayerCorner
extends Control

const Locale = preload("res://scripts/ui_locale.gd")
## Home-only player avatar. The caller controls its visibility and current profile.

signal opened

const ThemeLibrary = preload("res://scripts/ui_theme_library.gd")
const UISelection = preload("res://scripts/ui_selection.gd")
const AVATAR_DIAMETER := 68.0
const CREATE_MARK_HALF_EXTENT := 18.0
const CREATE_MARK_STROKE := 6.0
const REHEARSAL_AVATAR_POSITIONS := {
	"pedalboard": Vector2(36, 33),
	"clipboard": Vector2(28, 23),
	"laminated": Vector2(31, 29),
	"wayfinding": Vector2(26, 25)
}

var _profile: Dictionary = {}
var _stats: Dictionary = {}
var _colors: Dictionary = {}
var _style_id := "ticket"
var _overrides: Dictionary = {}
var _create_mark_arm := StyleBoxFlat.new()


func _ready() -> void:
	UISelection.bind_pointer(%AvatarButton)
	_create_mark_arm.set_corner_radius_all(roundi(CREATE_MARK_STROKE * 0.5))
	%AvatarButton.draw.connect(_draw_create_mark)
	%AvatarButton.pressed.connect(func() -> void:
		%Preview.hide()
		opened.emit())
	%AvatarButton.mouse_entered.connect(func() -> void: %Preview.visible = not _profile.is_empty())
	%AvatarButton.mouse_exited.connect(func() -> void: %Preview.hide())
	%AvatarButton.focus_entered.connect(func() -> void: %Preview.visible = not _profile.is_empty())
	%AvatarButton.focus_exited.connect(func() -> void: %Preview.hide())
	visibility_changed.connect(func() -> void:
		if not visible: %Preview.hide())
	get_viewport().size_changed.connect(_layout_avatar)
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


func _layout_avatar() -> void:
	var origin: Vector2 = REHEARSAL_AVATAR_POSITIONS.get(_style_id, Vector2(22, 22))
	if _style_id in REHEARSAL_AVATAR_POSITIONS:
		var viewport := get_viewport_rect().size
		origin *= minf(viewport.x / 1672.0, viewport.y / 941.0)
	position = origin
	size = Vector2.ONE * AVATAR_DIAMETER
	%Initial.add_theme_font_size_override("font_size", roundi(AVATAR_DIAMETER * 0.44))
	%Preview.offset_top = AVATAR_DIAMETER + 10.0
	%Preview.offset_bottom = AVATAR_DIAMETER + 124.0


func _draw_create_mark() -> void:
	if not _profile.is_empty(): return
	var button: Button = %AvatarButton
	var center := button.size * 0.5
	var horizontal := Vector2(CREATE_MARK_HALF_EXTENT * 2.0, CREATE_MARK_STROKE)
	var vertical := Vector2(horizontal.y, horizontal.x)
	button.draw_style_box(_create_mark_arm, Rect2(center - horizontal * 0.5, horizontal))
	button.draw_style_box(_create_mark_arm, Rect2(center - vertical * 0.5, vertical))


func _apply() -> void:
	_layout_avatar()
	var player_name := str(_profile.get("name", "")).strip_edges()
	%Initial.text = player_name.left(1).to_upper() if not player_name.is_empty() else "+"
	if _profile.is_empty(): %Preview.hide()
	%Initial.set_meta("i18n_text", {"source": "%s", "values": %Initial.text})
	var songs: Dictionary = _stats.get("songs", {})
	%SongCount.text = tr("生涯歌曲 %d 首") % int(songs.get("song_count", 0))
	%CompletedCount.text = tr("生涯演奏 %d 次") % int(songs.get("completed_count", 0))
	%BestCombo.text = tr("最长连击 %d 次") % int(songs.get("best_combo", 0))
	var rating := float(songs.get("best_performance_percent", -1.0))
	%BestScore.text = Locale.message("生涯最高评分 %.1f%%", rating) if rating >= 0.0 else tr("生涯最高评分 —")
	var accent: Color = _colors.get("accent", Color("d5ad73"))
	var ink: Color = _colors.get("ink", Color("f0e7d9"))
	var panel: Color = _colors.get("panel", Color("211b17"))
	var initial_color := accent
	var rim_color := accent
	if _style_id in REHEARSAL_AVATAR_POSITIONS:
		panel = Color(panel, maxf(panel.a, 0.86))
		initial_color = ink
		rim_color = Color(ink, 0.38)
	for state in ["normal", "hover", "pressed", "focus", "disabled"]:
		var box := StyleBoxFlat.new()
		box.bg_color = panel.lightened(0.12) if state in ["hover", "focus"] else panel
		box.set_border_width_all(0)
		box.set_corner_radius_all(roundi(size.x * 0.5))
		box.corner_detail = 20
		box.anti_aliasing = true
		box.anti_aliasing_size = 1.5
		%AvatarButton.add_theme_stylebox_override(state, box)
	%AvatarRim.color = rim_color
	_create_mark_arm.bg_color = initial_color
	%Initial.add_theme_color_override("font_color", initial_color)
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
	%Initial.visible = not _profile.is_empty() and not %AvatarImage.visible
	%AvatarButton.queue_redraw()
