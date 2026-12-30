extends Control
## Flat tablature with duration-sized bricks and a fixed timing line.
const ThemeLibrary = preload("res://scripts/ui_theme_library.gd")
const BLUE := Color("bee3fa")
const MUTED := Color("a2b1bf")
const DEAD_NOTE_INK := Color("ed7d89")
const BRICK_HEIGHT := 36.0
const TAB_MARGIN := 24.0
const TAB_DEFAULT_INSET := 108.5
const HEIGHT_RANGE := 0.4
const BOARD_LEFT := 42.0
const FEEDBACK_USEC := 500000
const HIT_FLASH_USEC := 150000
const MAX_SPARE_GLASS := 32
const NO_PASSED_NOTE_X := -1.0e20
const MIN_HEAD_FONT_SIZE := 14
const VIBRATO_WAVELENGTH := 96.0
const BOARD_VIBRATO_PERIOD_USEC := 480000.0
const GLASS_SHADER := preload("res://shaders/note_glass.gdshader")
const NumberMetrics = preload("res://scripts/string_badge.gd")
const SlideGlass = preload("res://scripts/slide_glass_fx.gd")
const GlassCues = preload("res://scripts/note_glass_cues.gd")
const LegatoImpact = preload("res://scripts/legato_impact_fx.gd")
const BendGlass = preload("res://scripts/bend_glass_fx.gd")
const BendPitch = preload("res://scripts/bend_pitch_tracker.gd")
const SustainGroups = preload("res://scripts/sustain_visual_groups.gd")
const StaffScene = preload("res://scenes/performance_staff.tscn")
const Spacing = preload("res://scripts/performance_spacing.gd")
const FretboardWindow = preload("res://scripts/fretboard_window.gd")
const RetainedGlass = preload("res://scripts/retained_tab_glass.gd")
const JudgmentText = preload("res://scripts/judgment_text.gd")
const Score = preload("res://scripts/performance_score.gd")

class GlassMaterial extends ShaderMaterial:
	var applied := {}

	func apply(parameter: StringName, value: Variant) -> void:
		if applied.get(parameter) == value: return
		applied[parameter] = value
		set_shader_parameter(parameter, value)

class Foreground extends Control:
	var draw_content: Callable
	func _draw() -> void:
		draw_content.call(self)

var controller: GuitarFeelLab
var progress_anchor: Control
var notation_mode := "tab"
var notation_order := "staff_top"
var notation_scale := Vector2.ONE
var staff_string_colors_enabled := true:
	set(value):
		if staff_string_colors_enabled == value: return
		staff_string_colors_enabled = value
		if _staff != null: _staff.queue_redraw()
var scroll_mode := "fixed"
@export var fretboard_bounds := Rect2()
var show_fretboard := true:
	set(value):
		if show_fretboard == value: return
		show_fretboard = value
		if show_fretboard: _past_score_notes.clear()
		_invalidate_paused_frame()
		if is_node_ready(): _process(0.0)
@export var show_judgment_text := true
var judgment_style := JudgmentText.DEFAULT_STYLE:
	set(value):
		var selected := JudgmentText.normalize_style(value)
		if judgment_style == selected: return
		judgment_style = selected
		_invalidate_paused_frame()
var judgment_contrast := JudgmentText.DARK_CONTRAST:
	set(value):
		if judgment_contrast == value: return
		judgment_contrast = value
		_invalidate_paused_frame()
var _score_track: Dictionary = {}
var _staff_prepared: Dictionary = {}
var _staff_track_dirty := false
var _staff: Control
var _judgment_line: Foreground
var _tab_horizon_s := 6.0
var _scroll_speed := 0.0
var _spacing_key := ""
var _spacing_layout := []
var _adaptive_spacing := Spacing.new()
var _adaptive_reference_usec := -1
var _adaptive_reference_origin := -1
var _adaptive_reference_distance := 0.0
var single_string := false:
	set(value):
		if single_string != value:
			single_string = value
			_paused_frame_ready = false
var _paused_frame_ready := false
var _boxes: Dictionary = {}
var _bricks: Dictionary = {}
var _spare_bricks: Array[ColorRect] = []
var _glass_layer: Control
var _retained_glass: Node2D
var _retained_chart: Array = []
var _retained_layout: Array = []
var _retained_rects: Array[Rect2] = []
var _visible_retained_bricks := {}
var use_retained_tab_glass := true
var _line_contacts := {}
var _slide_heads := {}
var _spare_slide_heads: Array[ColorRect] = []
var _slide_levels := {}
var _tie_groups := {}
var _joined_by_score_index := {}
var _tie_rendered := {}
var _visual_notes: Array[Dictionary] = []
var _chart_end_prefix := PackedFloat64Array()
var _past_score_notes := {}
var visible_score_targets: Array[Dictionary] = []
var _score_visible_since := 0
var _note_details: Foreground
var passed_ink := GlassMaterial.new()
var _passed_before_x := NO_PASSED_NOTE_X
var _vibrato_profiles := {}
var _bend_routes := {}
var _bend_profiles := {}
var _bend_states: Array[Dictionary] = []
var _slide_head_layer: Control
var _slide_connectors: Foreground
var _board_glass_layer: Control
var _board_tiles := {}
var _spare_board_tiles: Array[ColorRect] = []
var _board_vibrato_contacts := {}
var _legato_destinations := {}
var _board_impacts: Foreground
var _tile_lights: Array[Dictionary] = []
var _halo_texture: GradientTexture2D
var _foreground: Foreground
var _background_copy: BackBufferCopy
var _default_judgment_font := SystemFont.new()
var _judgment_font: Font = _default_judgment_font
var _tab_fret_font: FontVariation
var _feedback: Dictionary = {}
var _pending_feedback: Dictionary = {}
var _chord_feedback: Dictionary = {}
var _latest_string_feedback: Dictionary = {}
var _active_chart := -1
var _active_chart_revision := -1
var _slide_states: Array[Dictionary] = []
var _board_slide_states: Array[Dictionary] = []
var _slide_routes: Dictionary = {}
var _slide_destinations: Dictionary = {}
var _slide_draw_routes: Array[Dictionary] = []
var _slide_end_prefix := PackedInt64Array()
var _slide_end_offsets := {}
var _slide_draw_bpm := NAN
var _visual_chart: Array = []
var _board_number_metrics: Dictionary = {}
var _note_text_widths: Dictionary = {}
var _inside_captions: Dictionary = {}
var _board_window := FretboardWindow.new()
var _board_presses: Array[Array] = []
var _board_bends := {}


func _init() -> void:
	_default_judgment_font.font_names = PackedStringArray(["Arial Rounded MT Bold", "Chalkboard SE", "Helvetica Neue"])
	_default_judgment_font.font_weight = 700


func set_ui_font(font: Font) -> void:
	_paused_frame_ready = false
	_spacing_key = ""
	_judgment_font = font if font != null else _default_judgment_font
	_board_number_metrics.clear()
	_note_text_widths.clear()
	queue_redraw()
	if _foreground != null: _foreground.queue_redraw()


func _ready() -> void:
	if controller != null: _tab_horizon_s = controller.scroll_horizon_s
	# One copy, after the board/grid but before every glass brick and its labels.
	# The shader therefore sees future background art without feeding back itself.
	_background_copy = BackBufferCopy.new()
	_background_copy.copy_mode = BackBufferCopy.COPY_MODE_VIEWPORT
	_background_copy.hide()
	add_child(_background_copy)
	_glass_layer = Control.new()
	_glass_layer.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_glass_layer.clip_contents = true
	add_child(_glass_layer)
	_retained_glass = RetainedGlass.new()
	_glass_layer.add_child(_retained_glass)
	_slide_connectors = Foreground.new()
	_slide_connectors.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_slide_connectors.draw_content = _draw_slide_connectors
	passed_ink.shader = preload("res://shaders/passed_note_ink.gdshader")
	_note_details = Foreground.new()
	_note_details.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_note_details.draw_content = _draw_note_details
	add_child(_note_details)
	_foreground = Foreground.new()
	_foreground.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_foreground.draw_content = _draw_foreground
	add_child(_foreground)
	_slide_head_layer = Control.new()
	_slide_head_layer.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_slide_head_layer.clip_contents = true
	add_child(_slide_head_layer)
	add_child(_slide_connectors)
	_board_glass_layer = Control.new()
	_board_glass_layer.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_board_glass_layer)
	_board_impacts = Foreground.new()
	_board_impacts.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_board_impacts.draw_content = _draw_legato_impacts.bind(true)
	add_child(_board_impacts)
	_staff = StaffScene.instantiate()
	_staff.highway = self
	add_child(_staff)
	_sync_notation_layout()
	_judgment_line = Foreground.new()
	_judgment_line.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_judgment_line.draw_content = _draw_judgment_line
	add_child(_judgment_line)
	_halo_texture = GradientTexture2D.new()
	_halo_texture.fill = GradientTexture2D.FILL_RADIAL
	_halo_texture.fill_from = Vector2(0.5, 0.5)
	_halo_texture.fill_to = Vector2(1.0, 0.5)
	var falloff := Gradient.new()
	falloff.offsets = PackedFloat32Array([0.0, 0.35, 0.68, 1.0])
	falloff.colors = PackedColorArray([Color.WHITE, Color(1, 1, 1, 0.56), Color(1, 1, 1, 0.12), Color(1, 1, 1, 0.0)])
	_halo_texture.gradient = falloff
	resized.connect(_invalidate_paused_frame)
	visibility_changed.connect(_invalidate_paused_frame)
	theme_changed.connect(_invalidate_paused_frame)
	if is_instance_valid(progress_anchor): progress_anchor.item_rect_changed.connect(_invalidate_paused_frame)
	if controller != null:
		controller.judged.connect(_on_judged)
		controller.chord_judged.connect(_on_chord_judged)
		controller.changed.connect(_invalidate_paused_frame)


func _notification(what: int) -> void:
	if what == NOTIFICATION_THEME_CHANGED:
		_note_text_widths.clear()
		_spacing_key = ""
	if what == NOTIFICATION_TRANSLATION_CHANGED:
		_paused_frame_ready = false


func _invalidate_paused_frame() -> void:
	_paused_frame_ready = false
	if _staff != null: _staff.queue_redraw()


func set_staff_colors(lines: Color, ink: Color, auxiliary: Color) -> void:
	_staff.set_colors(lines, ink, auxiliary)
	_invalidate_paused_frame()


func set_score_track(track: Dictionary, prepared_staff: Dictionary = {}) -> void:
	if is_same(_score_track, track): return
	_score_track = track
	_staff_prepared = prepared_staff
	_staff_track_dirty = true
	_spacing_key = ""
	_invalidate_paused_frame()


func set_notation_display(mode: String, order: String = "staff_top") -> void:
	notation_mode = mode if mode in ["tab", "staff", "both"] else "tab"
	notation_order = order if order in ["staff_top", "tab_top"] else "staff_top"
	_sync_notation_layout()
	_invalidate_paused_frame()
	if is_node_ready(): _process(0.0)


func set_notation_size(levels: Vector2i) -> void:
	# Both slider midpoints mean the original layout. The low end must
	# still leave room for a readable note and the fret number.
	var factors := Vector2.ONE + (Vector2(levels) - Vector2(50, 50)) / 50.0 * Vector2(0.5, HEIGHT_RANGE)
	if notation_scale == factors: return
	notation_scale = factors
	_spacing_key = ""
	_invalidate_paused_frame()
	if is_node_ready(): _sync_notation_layout()


func set_scroll_mode(mode: String) -> void:
	var selected := "adaptive" if mode == "adaptive" else "fixed"
	if selected == scroll_mode: return
	scroll_mode = selected
	_spacing_key = ""
	_retained_layout.clear()
	_invalidate_paused_frame()
	if is_node_ready(): _process(0.0)


func tab_rect() -> Rect2:
	if notation_mode != "both": return Rect2(Vector2.ZERO, size)
	var bands := _dual_rule_bands()
	return Rect2(Vector2(0, bands.tab_top - TAB_MARGIN), Vector2(size.x, bands.tab_height + 2.0 * TAB_MARGIN))


func score_vertical_bounds() -> Vector2:
	if not is_instance_valid(progress_anchor): return Vector2(0, size.y)
	var inverse := get_global_transform().affine_inverse()
	var top := (inverse * (progress_anchor.get_global_transform() * Vector2(0, progress_anchor.size.y))).y
	return Vector2(top, (inverse * get_viewport_rect().end).y)


func _scaled_height(base: float, limit: float) -> float:
	if notation_scale.y <= 1.0: return base * notation_scale.y
	# Use the full slider travel even when the viewport limits expansion.
	var maximum := clampf(limit, base, base * (1.0 + HEIGHT_RANGE))
	return lerpf(base, maximum, (notation_scale.y - 1.0) / HEIGHT_RANGE)


func _dual_rule_bands() -> Dictionary:
	# Anchor the two outer rules to the original 50% layout. Both panes
	# grow into the gap, including when the player swaps their order.
	var bounds := score_vertical_bounds()
	var available := maxf(1.0, bounds.y - bounds.x)
	var base := clampf(available / 36.0, 6.0, 26.0)
	var tab_spaces := maxf(0, _string_count() - 1) * 2.0
	var span := (4.0 + tab_spaces + 8.0) * base
	var first := (bounds.x + bounds.y - span) * 0.5
	var last := first + span
	var staff_first := notation_order == "staff_top"
	var line_space := base * notation_scale.y
	var tab_space := line_space
	if notation_scale.y > 1.0:
		# Reserve room for the most distant head in the whole track.
		# Never move the rules as individual pitches scroll past.
		var ledger: Vector2 = _staff.ledger_spaces if _staff != null else Vector2.ZERO
		var inner := maxf(2.0, (ledger.y if staff_first else ledger.x) + 0.6)
		var outer := maxf(2.0, (ledger.x if staff_first else ledger.y) + 0.6)
		var limit := (span - TAB_MARGIN) / (4.0 + tab_spaces + inner)
		tab_space = _scaled_height(base, limit)
		line_space = _scaled_height(base, minf(limit, (first - bounds.x) / outer))
	var staff_height := line_space * 4.0
	var tab_height := tab_spaces * tab_space
	return {"space": line_space, "staff_height": staff_height, "tab_height": tab_height,
		"staff_top": first if staff_first else last - staff_height,
		"tab_top": last - tab_height if staff_first else first}


func staff_rules() -> Vector2:
	if notation_mode == "both":
		var bands := _dual_rule_bands()
		return Vector2(bands.staff_top, bands.space)
	var bounds := score_vertical_bounds()
	var available := bounds.y - bounds.x
	var line_space := clampf(available / 32.0, 6.0, 20.0)
	# Single staff: fixed rules with 40% of the free space above and 60% below.
	if notation_mode == "staff":
		var ledger: Vector2 = _staff.ledger_spaces if _staff != null else Vector2.ZERO
		var margin := maxf((ledger.x + 0.6) / 0.4, (ledger.y + 0.6) / 0.6)
		line_space = _scaled_height(1.5 * line_space, available / (4.0 + margin))
	return Vector2(bounds.x + (available - line_space * 4.0) * 0.4, line_space)


func staff_rect() -> Rect2:
	var left := board_rect().end.x + 8.0 if show_fretboard else score_left_x()
	var bounds := score_vertical_bounds()
	# One fixed pixel of font antialiasing bleed; visible rule anchors stay exact.
	var top := bounds.x - 1.0
	var bottom := bounds.y
	if notation_mode == "both":
		var bands := _dual_rule_bands()
		if notation_order == "staff_top": bottom = bands.tab_top - TAB_MARGIN
		else: top = bands.tab_top + bands.tab_height + TAB_MARGIN
	return Rect2(Vector2(left, top), Vector2(maxf(1.0, score_end_x() - left), maxf(1.0, bottom - top)))


func _sync_notation_layout() -> void:
	var tab_visible := notation_mode != "staff"
	for layer in [_glass_layer, _note_details, _foreground, _slide_head_layer, _slide_connectors]:
		if layer != null: layer.visible = tab_visible
	if _board_glass_layer != null: _board_glass_layer.visible = show_fretboard
	if _board_impacts != null: _board_impacts.visible = show_fretboard
	if _staff != null:
		_staff.visible = notation_mode != "tab"
		if not _staff.visible: return
		if _staff_track_dirty and is_visible_in_tree():
			_staff_track_dirty = false
			_staff.set_track(_score_track, _staff_prepared)
			_staff_prepared = {}
		var area := staff_rect()
		_staff.position = area.position
		_staff.size = area.size


func _sync_spacing() -> void:
	if controller == null or _staff == null: return
	if not controller.follow_active:
		_spacing_key = ""
		_scroll_speed = 0.0
		return
	var width := maxf(1.0, score_end_x() - _hit_x())
	var line_space: float = 0.0 if notation_mode == "tab" else _staff.line_spacing()
	var layout := [notation_mode, scroll_mode, width, line_space, _staff.size,
		controller.bpm, controller.practice_start_beat, controller.playback_end_beat]
	if not _spacing_key.is_empty() and layout == _spacing_layout and is_same(_visual_chart, controller.playback_chart): return
	_spacing_layout = layout
	_spacing_key = str(layout)
	var start := controller.practice_start_beat
	var end := controller.playback_end_beat
	var base_horizon := _tab_horizon_s
	if notation_mode != "tab":
		var meter := controller.bar_at_beat(start)
		var four_bars := float(meter.numerator) * 16.0 / float(meter.denominator)
		base_horizon = maxf(0.1, float(controller.time_at_beat(start + four_bars)
			- controller.time_at_beat(start)) / 1000000.0)
	# Tighten the beat grid and padding, never the width of a printed
	# accidental, flag or dot. Use the same limits for both scroll modes.
	_scroll_speed = width / base_horizon * notation_scale.x
	var tab_columns: Array[Dictionary] = []
	var staff_columns: Array[Dictionary] = []
	var tab_padding := 8.0 * notation_scale.x
	var staff_padding := maxf(8.0, line_space * 0.4)
	if notation_scale.x < 1.0: staff_padding = lerpf(1.0, staff_padding, 2.0 * notation_scale.x - 1.0)
	else: staff_padding *= notation_scale.x
	if notation_mode != "staff":
		tab_columns = _tab_spacing_columns()
	if notation_mode != "tab":
		var unit := line_space * maxf(1.0, notation_scale.x)
		_staff.opening_left_spaces = 0.0
		for column: Dictionary in _staff.spacing_columns():
			var beat := float(column.beat)
			if beat < start or beat >= end: continue
			if is_equal_approx(beat, start): _staff.opening_left_spaces = float(column.left_spaces)
			staff_columns.append({"seconds": controller.local_beat_seconds(beat),
				"left_px": float(column.left_spaces) * unit,
				"right_px": float(column.right_spaces) * unit})
	if scroll_mode == "adaptive":
		_adaptive_spacing.configure(tab_columns, tab_padding, _scroll_speed, staff_columns, staff_padding)
		_adaptive_reference_usec = -1
	else:
		_scroll_speed = maxf(_scroll_speed, Spacing.minimum_speed(tab_columns, tab_padding))
		_scroll_speed = maxf(_scroll_speed, Spacing.minimum_speed(staff_columns, staff_padding))
	# A narrower score needs more scheduled notes, never an earlier beat.
	controller.set_visible_horizon(base_horizon / minf(1.0, notation_scale.x))
	_bend_profiles.clear()
	_vibrato_profiles.clear()


func _tab_spacing_columns() -> Array[Dictionary]:
	var columns: Array[Dictionary] = []
	var groups := {}
	var previous_beat := -1.0
	var right := (_note_text_width("12", 24) + 12.0) * notation_scale.x
	if notation_scale.x < 1.0 or notation_scale.y > 1.0:
		right = maxf(right, _note_text_width("12", maxi(MIN_HEAD_FONT_SIZE, roundi(20.0 * notation_scale.y))) + 4.0)
	for note: Dictionary in controller.playback_chart:
		var marks: Array = note.get("techniques", [])
		if note.get("tie_continuation", false) or note.get("carry_in", false) or int(note.get("grace_type", 0)) > 0 or marks.has("grace"): continue
		if marks.has("legato_slide") and not note.get("attack_required", true): continue
		var beat := float(note.beat)
		if absf(beat - previous_beat) < 0.000001: continue
		var group := str(note.get("attack_group", ""))
		if not group.is_empty():
			if groups.has(group): continue
			groups[group] = true
		columns.append({"seconds": controller.local_beat_seconds(beat), "left_px": 0.0, "right_px": right})
		previous_beat = beat
	return columns


func _process(delta: float) -> void:
	if not is_visible_in_tree(): return
	var frozen := controller == null or not controller.follow_active or controller.paused
	if frozen and _paused_frame_ready: return
	_sync_notation_layout()
	_sync_spacing()
	_update_slide_routes()
	if controller != null and controller.follow_active:
		_slide_states = controller.slide_visual_states()
	else:
		_slide_states.clear()
	if controller != null and controller.follow_active:
		_bend_states = controller.bend_visual_states()
	else:
		_bend_states.clear()
	if controller != null:
		_sync_feedback_chart()
		var now := controller.playhead_usec
		var wall := int(controller.clock_usec.call())
		for string_index in _pending_feedback.keys():
			if now >= int(_pending_feedback[string_index]["visible_usec"]):
				_display_note_feedback(string_index, _pending_feedback[string_index], wall)
				_pending_feedback.erase(string_index)
		if not _chord_feedback.is_empty() and wall - int(_chord_feedback.visible_wall) >= FEEDBACK_USEC:
			_chord_feedback = {}
		for string_index in _feedback.keys():
			if wall - int(_feedback[string_index]["visible_wall"]) >= FEEDBACK_USEC:
				_feedback.erase(string_index)
	if not show_fretboard:
		_passed_before_x = (get_global_transform() * Vector2(_hit_x(), 0)).x
		passed_ink.apply("judgment_x", _passed_before_x)
	else:
		_passed_before_x = NO_PASSED_NOTE_X
	var ink_material: ShaderMaterial = null if show_fretboard else passed_ink
	if _note_details.material != ink_material:
		_note_details.material = ink_material
		_slide_connectors.material = ink_material
	_sync_visual_notes()
	if show_fretboard:
		var board_focus := _board_focus_notes()
		_sync_board_slide_states(board_focus)
		_board_window.update(controller, board_focus, _board_slide_states, _visible_string_range(), delta)
		_sync_board_tiles(board_focus)
	else:
		_clear_unused(_board_tiles, {}, _spare_board_tiles)
	_sync_bricks()
	_sync_slide_heads()
	# There's no screen texture consumer when all three glass layers are empty.
	_background_copy.visible = not (_bricks.is_empty() and _visible_retained_bricks.is_empty()
		and _slide_heads.is_empty() and _board_tiles.is_empty())
	if _staff != null and _staff.visible: _staff.queue_redraw()
	if _judgment_line != null: _judgment_line.queue_redraw()
	_board_impacts.queue_redraw()
	queue_redraw()
	_note_details.queue_redraw()
	if _foreground != null: _foreground.queue_redraw()
	if _slide_connectors != null: _slide_connectors.queue_redraw()
	# The chart is frozen under the pause menu. Leave wall-clock animations
	# running for feedback, played technique cursors and pull-off flex.
	_paused_frame_ready = frozen and _feedback.is_empty() and _chord_feedback.is_empty() and _slide_states.is_empty() and _bend_states.is_empty()
	if _paused_frame_ready and not _legato_destinations.is_empty():
		for note: Dictionary in _visual_notes:
			if _legato_destinations.get(int(note.score_index), "") == "pull_off":
				_paused_frame_ready = false
				break


func _sync_feedback_chart() -> void:
	if not controller.follow_active or _active_chart != controller.chart_start_usec or _active_chart_revision != controller.chart_revision:
		_feedback.clear()
		_pending_feedback.clear()
		_latest_string_feedback.clear()
		_chord_feedback = {}
		_past_score_notes.clear()
		_active_chart = controller.chart_start_usec
		_active_chart_revision = controller.chart_revision


func _on_judged(event: Dictionary) -> void:
	if event.get("sustain_only", false): return
	_paused_frame_ready = false
	if controller == null or not controller.follow_active: return
	_sync_feedback_chart()
	var string_index := int(event.get("string", -1))
	if string_index < 0 or string_index >= _string_count():
		return
	var feedback := event.duplicate()
	if int(event.get("id", -1)) >= 0 and event.get("reason", "") != "score_conflict":
		for note: Dictionary in controller.target_notes:
			if note.id == event.get("id", -1):
				feedback["chord_member"] = not controller.chord_feedback_group(note).is_empty()
				if str(event.grade) in ["PERFECT", "GOOD", "EARLY", "LATE"]:
					feedback["gesture"] = _legato_destinations.get(int(note.score_index), "")
				break
	var now := controller.playhead_usec
	var due := int(event.get("due_usec", now))
	feedback["due_usec"] = due
	feedback["visible_usec"] = maxi(now, due)
	var pending: Dictionary = _pending_feedback.get(string_index, {})
	if due > now:
		if _note_feedback_may_follow(pending, feedback): _pending_feedback[string_index] = feedback
	else:
		var displayed := _display_note_feedback(string_index, feedback, int(controller.clock_usec.call()))
		if displayed and not pending.is_empty() and int(pending.due_usec) <= due:
			_pending_feedback.erase(string_index)
	queue_redraw()


func _same_note_feedback_attempt(previous: Dictionary, next: Dictionary) -> bool:
	if previous.is_empty() or int(previous.get("id", -1)) != int(next.get("id", -1)): return false
	var previous_onset := int(previous.get("onset_id", 0))
	var next_onset := int(next.get("onset_id", 0))
	if previous_onset <= 0 and previous.get("grade", "") == "MISS": return true
	if next_onset <= 0 and next.get("grade", "") == "MISS": return true
	return previous_onset == next_onset and previous.get("session_id", "") == next.get("session_id", "")


func _note_feedback_may_follow(previous: Dictionary, next: Dictionary) -> bool:
	if previous.is_empty(): return true
	if int(next.due_usec) < int(previous.due_usec): return false
	var previous_grade := Score.grade_multiplier(str(previous.grade))
	var same_slot := int(previous.get("id", -1)) >= 0 and int(previous.id) == int(next.get("id", -1))
	if _same_note_feedback_attempt(previous, next) or (same_slot and previous_grade > 0.0):
		return Score.grade_multiplier(str(next.grade)) > previous_grade
	return true


func _display_note_feedback(string_index: int, feedback: Dictionary, wall: int) -> bool:
	var previous: Dictionary = _latest_string_feedback.get(string_index, {})
	if not _note_feedback_may_follow(previous, feedback): return false
	var visible: Dictionary = _feedback.get(string_index, {})
	feedback["visible_wall"] = int(visible.visible_wall) if _same_note_feedback_attempt(visible, feedback) else wall
	_feedback[string_index] = feedback
	_latest_string_feedback[string_index] = feedback
	return true


func _on_chord_judged(event: Dictionary) -> void:
	if controller == null or not controller.follow_active: return
	_paused_frame_ready = false
	_sync_feedback_chart()
	if int(event.get("chart_revision", controller.chart_revision)) != controller.chart_revision: return
	var wall := int(controller.clock_usec.call())
	var display_at := wall
	if event.get("revision", false):
		if _chord_feedback.is_empty() or event.due_usec != _chord_feedback.due_usec \
				or int(event.get("group_id", -1)) != int(_chord_feedback.get("group_id", -1)) \
				or event.get("previous_onset_key", event.get("onset_key", "")) != _chord_feedback.get("onset_key", "") \
				or wall - int(_chord_feedback.visible_wall) >= FEEDBACK_USEC: return
		if Score.grade_multiplier(str(event.grade)) <= Score.grade_multiplier(str(_chord_feedback.grade)): return
		display_at = int(_chord_feedback.visible_wall)
	elif not _chord_feedback.is_empty() and int(event.due_usec) < int(_chord_feedback.due_usec):
		return
	_chord_feedback = event.duplicate()
	_chord_feedback["visible_wall"] = display_at
	if _judgment_line != null: _judgment_line.queue_redraw()


func _text(text_position: Vector2, text: String, color: Color, font_size := 16, canvas: Control = null) -> void:
	if canvas == null: canvas = self
	canvas.draw_string_outline(get_theme_default_font(), text_position, text, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size, 1, color)
	canvas.draw_string(get_theme_default_font(), text_position, text, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size, color)


func _string_y(index: int) -> float:
	var count := _string_count()
	if notation_mode == "both":
		var area := tab_rect()
		if single_string or count == 1: return area.get_center().y
		return area.position.y + TAB_MARGIN + (count - 1 - index) * maxf(1.0, area.size.y - 2.0 * TAB_MARGIN) / float(count - 1)
	var bounds := score_vertical_bounds()
	if single_string or count == 1: return (bounds.x + bounds.y) * 0.5
	var span := _tab_span(bounds.y - bounds.x)
	# The lowest string must clear the recording and monitor controls.
	var bottom := minf((bounds.x + bounds.y + span) * 0.5, bounds.y - TAB_DEFAULT_INSET)
	return bottom - index * span / float(count - 1)


func _tab_span(available: float) -> float:
	# Leave enough room for the judgement above the first string.
	var span := maxf(0.0, available - 2.0 * TAB_DEFAULT_INSET)
	return _scaled_height(span, available - TAB_DEFAULT_INSET - 68.0)


func _string_count() -> int:
	return controller.string_count if controller != null else 6


func _visible_string_range() -> Vector2i:
	var count := _string_count()
	return Vector2i(count - 1 if single_string else 0, count)


func _strings() -> Array[int]:
	var bounds := _visible_string_range()
	var result: Array[int] = []
	for index in range(bounds.x, bounds.y): result.append(index)
	return result


func _visible_string(index: int) -> bool:
	var bounds := _visible_string_range()
	return index >= bounds.x and index < bounds.y


func _string_color(index: int) -> Color:
	return ThemeLibrary.string_color(index)


func _hit_x() -> float:
	return board_rect().end.x + 28.0


func score_end_x() -> float:
	# The score enters at the actual viewport edge, including the page margin.
	return (get_global_transform().affine_inverse() * get_viewport_rect().end).x


func score_left_x() -> float:
	return (get_global_transform().affine_inverse() * get_viewport_rect().position).x


func _tab_left_x(hit_x: float) -> float:
	return hit_x if show_fretboard else score_left_x()


func _brick_height() -> float:
	var height := BRICK_HEIGHT * notation_scale.y
	if single_string or _string_count() == 1: return height
	var span := tab_rect().size.y - 2.0 * TAB_MARGIN if notation_mode == "both" else _tab_span(size.y)
	var spacing := span / float(_string_count() - 1)
	return minf(height, maxf(12, spacing * 0.78))


func _draw() -> void:
	if show_fretboard: _draw_board()
	if notation_mode == "staff": return
	var hit_x := _hit_x()
	var end_x := score_end_x()
	var margin := 20.0 if notation_mode == "both" else (90.0 if single_string else (57.0 if not _slide_levels.is_empty() else 25.0))
	var top := _string_y(_string_count() - 1) - margin
	var bottom := _string_y(0) + margin
	if controller != null and controller.follow_active:
		_draw_grid(hit_x, end_x, top, bottom)
	var left := _tab_left_x(hit_x)
	for index in _strings():
		var y := _string_y(index)
		var start := Vector2(left, y)
		draw_line(start, Vector2(end_x, y), Color(_string_color(index), 0.045), 9, true)
		draw_line(start, Vector2(end_x, y), Color(_string_color(index), 0.12), 4, true)
		draw_line(start, Vector2(end_x, y), Color(_string_color(index), 0.82), 1.5, true)


func _draw_foreground(canvas: Control) -> void:
	if notation_mode == "staff": return
	var hit_x := _hit_x()
	var end_x := score_end_x()
	if controller != null and controller.follow_active:
		_draw_hit_flashes(canvas, hit_x)
		var now := controller.playhead_usec
		for id: int in _line_contacts:
			var contact: Dictionary = _line_contacts[id]
			_draw_contact_sparks(canvas, contact.point, contact.color, now, id, contact.strength, contact.height)
		_draw_bend_feedback(canvas, hit_x)
		_draw_legato_impacts(canvas, false)
		if show_judgment_text: _draw_feedback(canvas, hit_x, end_x)


func _draw_judgment_line(canvas: Control) -> void:
	var hit_x := _hit_x()
	var margin := 90.0 if single_string else (57.0 if not _slide_levels.is_empty() else 25.0)
	var top := _string_y(_string_count() - 1) - margin if notation_mode == "tab" else 14.0
	var bottom := _string_y(0) + margin if notation_mode == "tab" else size.y - 14.0
	canvas.draw_line(Vector2(hit_x, top), Vector2(hit_x, bottom), Color(BLUE, 0.055), 15, true)
	canvas.draw_line(Vector2(hit_x, top), Vector2(hit_x, bottom), Color(BLUE, 0.18), 6, true)
	canvas.draw_line(Vector2(hit_x, top), Vector2(hit_x, bottom), BLUE, 2.5, true)
	if show_judgment_text and controller != null and not _chord_feedback.is_empty():
		var age := int(controller.clock_usec.call()) - int(_chord_feedback.visible_wall)
		if age >= 0 and age < FEEDBACK_USEC:
			var staff_on_top := notation_mode == "staff" or (notation_mode == "both" and notation_order == "staff_top")
			var y := staff_rules().x - 26.0 if staff_on_top else _string_y(_string_count() - 1) - 42.0
			var grade := str(_chord_feedback.grade)
			var color := JudgmentText.grade_color(grade, float(_chord_feedback.timing_ms))
			_draw_judgment_caption(canvas, Vector2(hit_x + 38.0, y), grade, color, 32, age)


func _draw_board() -> void:
	var board := board_rect()
	draw_style_box(_box(Color(0.07, 0.09, 0.12, 0.48)), board)
	var fret_count := board_fret_count()
	var step := board.size.y / fret_count
	var inlay_radius := minf(board.size.x / 28.0, step * 0.22)
	var inlay_margin := maxf(9.0, inlay_radius)
	var first_fret := int(floor(_board_window.start_fret))
	var last_fret := int(ceil(_board_window.start_fret + fret_count))
	for fret in range(first_fret, last_fret + 1):
		var y := board.position.y + (fret - _board_window.start_fret) * step
		if y >= board.position.y and y <= board.end.y:
			draw_line(Vector2(board.position.x, y), Vector2(board.end.x, y), Color(0.69, 0.75, 0.82, 0.36), 1.5, true)
		var cy := y - step / 2
		if fret > 0 and cy >= board.position.y + inlay_margin and cy <= board.end.y - inlay_margin and _marked_fret(fret):
			var label := fret_label_layout(fret)
			draw_string(get_theme_default_font(), label.origin, str(fret), HORIZONTAL_ALIGNMENT_LEFT, -1, label.font_size, BLUE)
			if fret % 12 == 0:
				for side in [-1, 1]:
					draw_circle(Vector2(board.get_center().x + side * board.size.x * 0.16, cy), inlay_radius, Color("8d9eac"), true, -1.0, true)
			else:
				draw_circle(Vector2(board.get_center().x, cy), inlay_radius, Color("8d9eac"), true, -1.0, true)
	for index in _strings():
		var x := _board_string_x(index)
		var bend: Dictionary = _board_bends.get(index, {})
		var string_width := 1.3 + (_string_count() - 1 - index) * 0.3
		if not bend.is_empty():
			BendGlass.draw_board_string(self, board, x, fret_marker_layout(int(bend.fret), index), bend,
				_string_color(index), string_width, _board_bend_travel(), _board_bend_direction(index))
		elif _board_vibrato_contacts.has(index):
			BendGlass.draw_board_contact(self, board, x, _board_vibrato_contacts[index], minf(step * 0.22, 18.0),
				_string_color(index), string_width, step * 0.55)
		else:
			draw_line(Vector2(x, board.position.y), Vector2(x, board.end.y), Color(_string_color(index), 0.7), string_width, true)
		var number := _string_count() - index
		var heading := _board_number_layout(number, Vector2(x, board.position.y - 19), 14, Vector2(18, 20))
		draw_string(get_theme_default_font(), heading.origin, str(number), HORIZONTAL_ALIGNMENT_LEFT, -1, heading.font_size, _string_color(index))
	# An open string remains at the nut even while the fretted window is high.
	draw_line(board.position, Vector2(board.end.x, board.position.y), Color(BLUE, 0.65), 2, true)
	for light: Dictionary in _tile_lights:
		draw_texture_rect(_halo_texture, light.rect, false, light.color)
	for state: Dictionary in _board_slide_states:
		if not _visible_string(int(state.string)): continue
		var source := fret_marker_layout(state.from_fret, state.string)
		var target := fret_marker_layout(state.to_fret, state.string)
		if source.visible and target.visible:
			SlideGlass.draw_board(self, state, source, target, _string_color(state.string))


static func _marked_fret(fret: int) -> bool:
	return fret == 1 or fret % 12 in [0, 3, 5, 7, 9]


func _board_focus_notes() -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	if controller == null or not controller.follow_active or controller.phase == "complete": return result
	var now := controller.playhead_usec
	if now < controller.count_in_until: return result
	var position := controller.beat_at_time(now)
	var offset := floorf(position / controller.playback_end_beat) * controller.playback_end_beat if controller.has_repeating_schedule() else 0.0
	# Allow a note rounded to this microsecond to enter the binary search.
	# The exact scheduler timestamp below still owns the start and end tests.
	var search_beat := controller.beat_at_time(now + 1) - offset
	var live_by_string := {}
	for note: Dictionary in controller.target_notes:
		if int(note.due_usec) > now: break
		live_by_string[int(note.string)] = note
	var strings := _visible_string_range()
	for string_index in range(strings.x, strings.y):
		var presses := _board_presses[string_index]
		var index := presses.bsearch_custom(search_beat, _press_before_beat) - 1
		# The last written contact owns the string, even if it has already ended.
		# An old hold cannot reappear after rearticulating that same string.
		while index >= 0:
			var press: Dictionary = presses[index]
			var source: Dictionary = press.note
			var due := controller.time_at_beat(float(source.beat) + offset)
			if due > now:
				index -= 1
				continue
			var release := controller.time_at_beat(float(press.end) + offset)
			if now < release:
				var live: Dictionary = live_by_string.get(string_index, {})
				if int(live.get("score_index", -1)) == int(source.score_index) and int(live.due_usec) == due:
					result.append(live)
				else:
					# A written tie can bridge a rest after its attack left the judgment queue.
					var held := source.duplicate()
					held.beat = float(source.beat) + offset
					held.due_usec = due
					held.duration_usec = release - due
					held.status = "carry"
					result.append(held)
			break
	if controller.waiting_for_input: _add_waiting_arpeggio_contacts(result, now)
	return result


func _add_waiting_arpeggio_contacts(focus: Array[Dictionary], now: int) -> void:
	var grip := controller.waiting_arpeggio()
	if grip.is_empty() or int(grip[0].due_usec) != now: return
	var occupied := 0
	for note: Dictionary in focus: occupied |= 1 << int(note.string)
	# One written arpeggio is a single grip while the playhead waits for its roll.
	for note: Dictionary in grip:
		var index := int(note.string)
		if int(note.due_usec) <= now or not _visible_string(index) or (occupied & (1 << index)) != 0: continue
		focus.append(note)
		occupied |= 1 << index


static func _press_before_beat(press: Dictionary, beat: float) -> bool:
	return float(press.note.beat) < beat


func _index_board_presses(chart: Array) -> void:
	_board_presses.clear()
	for index in _string_count(): _board_presses.append([])
	for note: Dictionary in chart:
		var tie: Dictionary = _tie_groups.get(_slide_key(note), {})
		var end := float(tie.get("end_beat", float(note.beat) + float(note.duration_beats)))
		_board_presses[int(note.string)].append({"note": note, "end": minf(end, controller.playback_end_beat)})

func _sync_board_slide_states(focus: Array[Dictionary]) -> void:
	_board_slide_states.clear()
	for state: Dictionary in _slide_states:
		var route: Dictionary = state.route
		var from_focus := false
		var to_focus := false
		for note: Dictionary in focus:
			if int(note.string) != int(state.string): continue
			if int(note.score_index) == int(route.origin.score_index) and int(note.due_usec) == int(state.origin_due_usec):
				from_focus = true
			if int(note.score_index) == int(route.target.score_index) and int(note.due_usec) == int(state.target_due_usec):
				to_focus = true
		if not (from_focus or to_focus): continue
		var cue := state.duplicate()
		cue["to_focus"] = to_focus
		_board_slide_states.append(cue)


func board_rect() -> Rect2:
	if fretboard_bounds.has_area(): return fretboard_bounds
	var width := clampf(size.x * 0.153, 174.0, 210.0) + maxf(0, _string_count() - 6) * 23.0
	return Rect2(BOARD_LEFT, 44, width, size.y - 112)


func _board_string_x(index: int) -> float:
	var board := board_rect()
	if single_string or _string_count() == 1: return board.get_center().x
	return board.position.x + 12 + index * (board.size.x - 24) / float(_string_count() - 1)


func fret_label_layout(fret: int) -> Dictionary:
	var board := board_rect()
	var step := board.size.y / board_fret_count()
	return _board_number_layout(fret, Vector2(21, board.position.y + (fret - 0.5 - _board_window.start_fret) * step),
		27, Vector2(34, maxf(1, step - 4)))


func fret_marker_layout(fret: int, string_index: int) -> Dictionary:
	var board := board_rect()
	var step := board.size.y / board_fret_count()
	var x := _board_string_x(string_index)
	var y := board.position.y + (fret - 0.5 - _board_window.start_fret) * step if fret > 0 else board.position.y
	var radius := minf(18.0 if fret > 0 else 13.0, step * 0.45)
	if not single_string and _string_count() > 1:
		radius = minf(radius, (board.size.x - 24) / float(_string_count() - 1) * 0.48)
	var layout := _board_number_layout(fret, Vector2(x, y), 20, Vector2.ONE * maxf(1.0, radius * 2 - 3))
	layout["radius"] = radius
	layout["visible"] = fret == 0 or (y >= board.position.y and y <= board.end.y)
	return layout


func _board_number_layout(number: int, center: Vector2, maximum_size: int, area: Vector2) -> Dictionary:
	var font := get_theme_default_font()
	var text := str(number)
	var slot := Rect2(center - area * 0.5, area)
	for font_size in range(maximum_size, 0, -1):
		var bounds := _note_ink_bounds(font, font_size, text)
		var origin := (center - bounds.get_center()).round()
		var ink := Rect2(bounds.position + origin, bounds.size)
		if font_size == 1 or slot.encloses(ink):
			return {"center": center, "origin": origin, "font_size": font_size, "ink_rect": ink, "slot_rect": slot}
	return {}


func board_fret_count() -> float:
	return _board_window.span


func _draw_grid(hit_x: float, end_x: float, top: float, bottom: float) -> void:
	var now := controller.playhead_usec
	var now_beat := controller.beat_at_time(now)
	var last_beat := controller.beat_at_time(now + int(_view_horizon_seconds(now) * 1000000))
	var bar := _bar_info_at(maxf(0, now_beat - 1))
	while float(bar["bar_start"]) <= last_beat:
		var unit := 4.0 / int(bar["denominator"])
		for beat_index in range(int(bar["numerator"])):
			var beat := float(bar["bar_start"]) + beat_index * unit
			if beat >= float(bar["bar_end"]): break
			if controller.loop_enabled and beat < controller.practice_start_beat: continue
			if not controller.has_repeating_schedule() and beat >= controller.playback_end_beat: continue
			var caption := tr("%d 小节") % (int(bar["bar"]) + 1) if beat_index == 0 else str(beat_index + 1)
			_draw_grid_tick(beat, caption, beat_index == 0, now, hit_x, end_x, top, bottom)
		var next_bar := float(bar["bar_end"])
		if not controller.has_repeating_schedule() and next_bar >= controller.playback_end_beat: break
		if next_bar <= float(bar["bar_start"]): break
		bar = _bar_info_at(next_bar + 0.00001)
	if not controller.has_repeating_schedule():
		_draw_grid_tick(controller.playback_end_beat, tr("小节循环") if controller.loop_enabled else tr("结束"), true, now, hit_x, end_x, top, bottom)


func _bar_info_at(beat: float) -> Dictionary:
	var bar := controller.bar_at_beat(beat)
	if controller.has_repeating_schedule():
		var cycle := int(floor(maxf(0, beat) / controller.playback_end_beat))
		var offset := cycle * controller.playback_end_beat
		var last := controller.bar_at_beat(controller.playback_end_beat - 0.00001)
		bar["bar_start"] = float(bar["bar_start"]) + offset
		bar["bar_end"] = float(bar["bar_end"]) + offset
		bar["bar"] = int(bar["bar"]) + cycle * (int(last["bar"]) + 1)
	return bar


func _draw_grid_tick(beat: float, caption: String, measure: bool, now: int, hit_x: float, end_x: float, top: float, bottom: float) -> void:
	var x := _time_x(controller.time_at_beat(beat), now, hit_x, end_x)
	if x < hit_x - 20 or x > end_x: return
	var from := Vector2(x, top)
	var to := Vector2(x, bottom)
	if measure:
		draw_line(from, to, Color("8bbde2", 0.10), 7.0, true)
		draw_line(from, to, Color("bcd2e5", 0.52), 1.7, true)
	else:
		draw_line(from, to, Color(0.71, 0.80, 0.91, 0.065), 1.0, true)
	_text(Vector2(x + 5, bottom + 17), caption, MUTED if measure else Color("8293a3"), 13)


func _acquire_glass(parent: Control, spare: Array[ColorRect]) -> ColorRect:
	if not spare.is_empty():
		var reused: ColorRect = spare.pop_back()
		# Keep new pieces after existing ones, as with a newly added child.
		parent.move_child(reused, -1)
		reused.show()
		return reused
	var piece := ColorRect.new()
	piece.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var glass := GlassMaterial.new()
	glass.shader = GLASS_SHADER
	piece.material = glass
	parent.add_child(piece)
	return piece


func _shattered(note: Dictionary) -> bool:
	return note.get("status") == "hit" and controller.playhead_usec >= int(note.due_usec) \
		and _legato_destinations.get(int(note.score_index), "") == "hammer_on" and not note.get("score_assist", false)


func _pull_flex(note: Dictionary) -> float:
	var wall := int(controller.clock_usec.call())
	var phase := TAU * float(wall % 750000) / 750000.0 + float(note.get("id", 0))
	var idle := 0.22 * sin(phase)
	var feedback: Dictionary = _feedback.get(int(note.string), {})
	if feedback.get("id") == note.get("id") and feedback.get("gesture") == "pull_off":
		var age := wall - int(feedback.visible_wall)
		var tug := smoothstep(0.0, 30000.0, float(age))
		var release := smoothstep(320000.0, float(LegatoImpact.REBOUND_USEC), float(age))
		return LegatoImpact.hit_flex(age) + idle * (1.0 - tug + release)
	return idle


func _set_glass_cues(piece: ColorRect, note: Dictionary, board: bool, full_length := 0.0) -> float:
	var gesture: String = _legato_destinations.get(int(note.get("score_index", -1)), "")
	var flex := _pull_flex(note) if gesture == "pull_off" else 0.0
	var material_glass: GlassMaterial = piece.material
	var marks: Array = note.get("techniques", [])
	material_glass.apply("palm_mute", marks.has("palm_mute") and bool(note.get("pitch_required", true)))
	_set_resonance(piece, note, marks, board, full_length)
	var broken := gesture == "hammer_on" and _shattered(note)
	material_glass.apply("hammer_cracks", gesture == "hammer_on" and not broken)
	# The impact layer can shatter over a held fret without erasing that contact.
	material_glass.apply("shattered", broken and not board)
	material_glass.apply("pull_flex", flex)
	material_glass.apply("slide_fade", GlassCues.fade_edges(note, board))
	material_glass.apply("note_length", full_length)
	return flex


func _set_resonance(piece: ColorRect, note: Dictionary, marks: Array, board: bool, full_length: float) -> void:
	var material_glass: GlassMaterial = piece.material
	var display: Dictionary = _tie_rendered.get(_slide_key(note), note) if board and note.has("beat") else note
	var starts: Vector2 = display.get("_resonance_beats", Vector2(-1, -1))
	var harmonic := marks.has("harmonic") or starts.x >= 0.0
	var let_ring := marks.has("let_ring") or starts.y >= 0.0
	if harmonic or let_ring:
		var due := int(display.due_usec)
		var now := controller.playhead_usec
		var end := due + int(display.duration_usec)
		var start_px := Vector2.ZERO
		var visible_beat := maxf(controller.beat_at_time(now), float(note.beat)) if board else 0.0
		for axis in 2:
			if starts[axis] < 0.0: continue
			if board and visible_beat < starts[axis]:
				if axis == 0: harmonic = false
				else: let_ring = false
			elif not board:
				start_px[axis] = full_length * _display_fraction(due, end, controller.time_at_beat(starts[axis]))
		material_glass.apply("cue_start_px", start_px)
		material_glass.apply("cue_on_fretboard", board)
		material_glass.apply("cue_time", float(now - due) / 1000000.0)
		var fade_usec := clampf((end - due) * 0.22, 1.0, 180000.0)
		material_glass.apply("cue_release", smoothstep(0.0, fade_usec, float(end - now)))
		if let_ring:
			var reach := piece.size.y * 1.1
			if board:
				var fret_height := board_rect().size.y / board_fret_count()
				reach = minf(reach, maxf(0, fret_height - piece.size.y))
			else:
				var body_length := full_length if full_length > 0.0 else piece.size.x
				var bar := controller.bar_at_beat(float(display.beat))
				var bar_width := _time_x(controller.time_at_beat(float(bar.bar_end)), now, _hit_x(), score_end_x()) \
					- _time_x(controller.time_at_beat(float(bar.bar_start)), now, _hit_x(), score_end_x())
				reach = minf(body_length * 1.1, maxf(0, bar_width - body_length))
			material_glass.apply("filament_reach", reach)
	material_glass.apply("harmonic_ripples", harmonic)
	material_glass.apply("let_ring_flow", let_ring)


func _board_tile(key: Vector2i, center: Vector2, radius: float, tint: Color, text: String, font_size: int, energy: float, flash: float,
		visible_tiles: Dictionary, note: Dictionary) -> void:
	visible_tiles[key] = true
	var tile: ColorRect = _board_tiles.get(key)
	if tile == null:
		tile = _acquire_glass(_board_glass_layer, _spare_board_tiles)
		_board_tiles[key] = tile
	if tile.get_child_count() == 0:
		var new_caption := Label.new()
		new_caption.mouse_filter = Control.MOUSE_FILTER_IGNORE
		new_caption.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		new_caption.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		new_caption.add_theme_constant_override("outline_size", 2)
		new_caption.add_theme_color_override("font_outline_color", Color("172536"))
		new_caption.add_theme_color_override("font_color", Color.WHITE)
		tile.add_child(new_caption)
		new_caption.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	tile.size = Vector2.ONE * radius * 2.0
	tile.position = center - tile.size * 0.5
	var glass: GlassMaterial = tile.material
	glass.apply("brick_size", tile.size)
	glass.apply("corner_radius", tile.size.y * 0.31)
	glass.apply("glass_tint", tint)
	glass.apply("sounding", energy)
	glass.apply("edge_flash", flash)
	var flex := _set_glass_cues(tile, note, true)
	var caption: Label = tile.get_child(0)
	var lift := LegatoImpact.flex_offset(flex, radius, tile.size.x, tile.size.y) if flex != 0.0 else 0.0
	caption.offset_top = lift
	caption.offset_bottom = lift
	var dead := not bool(note.get("pitch_required", true))
	caption.text = "×" if dead else text
	var font_color := DEAD_NOTE_INK if dead else Color.WHITE
	if caption.get_theme_color("font_color") != font_color: caption.add_theme_color_override("font_color", font_color)
	if caption.get_theme_font("font") != get_theme_default_font(): caption.add_theme_font_override("font", get_theme_default_font())
	if caption.get_theme_font_size("font_size") != font_size: caption.add_theme_font_size_override("font_size", font_size)
	var spread := tile.size * (1.70 + 0.62 * energy + 0.55 * flash)
	_tile_lights.append({"rect": Rect2(center - spread * 0.5, spread), "color": Color(tint, 0.18 + 0.48 * energy + 0.32 * flash)})


func _sync_board_tiles(focus: Array[Dictionary]) -> void:
	if _board_glass_layer == null: return
	var visible_tiles := {}
	_tile_lights.clear()
	_board_vibrato_contacts.clear()
	_board_bends.clear()
	var slide_flashes := {}
	for state: Dictionary in _board_slide_states:
		if state.to_focus: slide_flashes[int(state.string)] = SlideGlass.arrival_strength(state, int(controller.clock_usec.call()))
	for note: Dictionary in focus:
		var index := int(note.string)
		var fret := int(note.fret)
		var marker := fret_marker_layout(fret, index)
		if not marker.visible: continue
		var held: bool = note.status == "hit" and controller.is_note_sounding(note)
		var center: Vector2 = marker.center
		var flash := float(slide_flashes.get(index, 0.0))
		var bend := _bend_for_contact(note)
		if not bend.is_empty():
			_board_bends[index] = bend
			center = BendGlass.contact_position(marker, bend, _board_bend_travel(), _board_bend_direction(index))
		elif _pure_vibrato(note):
			var swing := _board_vibrato_swing(note)
			if not is_zero_approx(swing):
				center.x += swing * _board_bend_travel()
				var contact := center
				if fret == 0: contact.y += 10.0 # The open string stays anchored at the nut.
				_board_vibrato_contacts[index] = contact
				flash = maxf(flash, absf(swing) * (0.52 if held else 0.23))
		_board_tile(Vector2i(index, fret), center, marker.radius, _string_color(index), str(fret), marker.font_size,
			1.0 if held or not bend.is_empty() else 0.2, flash, visible_tiles, note)
	_clear_unused(_board_tiles, visible_tiles, _spare_board_tiles)


func _board_vibrato_swing(note: Dictionary) -> float:
	if controller.paused or controller.phase == "complete": return 0.0
	var age := float(controller.playhead_usec - int(note.due_usec))
	var duration := float(note.duration_usec)
	if duration <= 0.0 or age < -320000.0 or age >= duration: return 0.0
	var fade := minf(110000.0, duration * 0.35)
	var envelope := smoothstep(-320000.0, -80000.0, age) * smoothstep(0.0, fade, duration - age)
	var played_age := age - maxf(0.0, float(note.get("timing_ms", 0.0)) * 1000.0)
	var played := smoothstep(0.0, fade, played_age) if note.status == "hit" else 0.0
	var strength := lerpf(0.18, 0.68, played)
	# An unanswered waiting target still has a quiet cue while the score is stopped.
	var phase_usec := fposmod(float(controller.clock_usec.call()), BOARD_VIBRATO_PERIOD_USEC) if controller.waiting_for_input else age
	return sin(TAU * phase_usec / BOARD_VIBRATO_PERIOD_USEC) * envelope * strength


func _bend_for_contact(note: Dictionary) -> Dictionary:
	if _bend_states.is_empty(): return {}
	var route: Dictionary = _bend_routes.get(_slide_key(_visual_chart[int(note.score_index)]), {})
	for state: Dictionary in _bend_states:
		if bool(state.has_pitch) and is_same(state.route, route): return state
	return {}


func _board_bend_direction(index: int) -> float:
	return 1.0 if _board_string_x(index) <= board_rect().get_center().x else -1.0


func _board_bend_travel() -> float:
	var spacing := absf(_board_string_x(1) - _board_string_x(0)) if not single_string and _string_count() > 1 else board_rect().size.x
	return maxf(0.0, spacing * 0.5 - 5.0)


func _bend_route_for(note: Dictionary) -> Dictionary:
	if _bend_routes.is_empty(): return {}
	var source := note
	# During a chart change the foreground can draw the preceding visual snapshot once.
	var source_index := int(note.get("score_index", -1))
	if source_index >= 0 and source_index < _visual_chart.size(): source = _visual_chart[source_index]
	return _bend_routes.get(_slide_key(source), {})


func _bend_scale(route: Dictionary) -> float:
	var spacing := absf(_string_y(0) - _string_y(1)) if not single_string and _string_count() > 1 else 100.0
	var available := maxf(0.0, spacing * 0.5 - _brick_height() * 0.5 - 1.5)
	var extent := maxf(absf(route.min_semitones), absf(route.max_semitones))
	return available / maxf(0.25, extent)


func _bend_profile(route: Dictionary) -> Dictionary:
	var key := _slide_key(route.origin)
	var first := controller.time_at_beat(float(route.origin.beat))
	var last := controller.time_at_beat(float(route.origin.beat) + float(route.duration_beats))
	var cached: Dictionary = _bend_profiles.get(key, {})
	if not cached.is_empty(): return cached
	var minimum := minf(0.0, route.min_semitones)
	var span := maxf(1.0, float(route.max_semitones) - minimum)
	var points: Array[Vector2] = []
	for point: Vector2 in route.points:
		var progress := _display_fraction(first, last, controller.time_at_beat(float(route.origin.beat) + point.x))
		if not points.is_empty() and is_equal_approx(progress, points[-1].x): points[-1].y = point.y
		else: points.append(Vector2(progress, point.y))
	var offsets := PackedFloat32Array()
	var colors := PackedColorArray()
	for point: Vector2 in _rounded_bend_samples(points, route):
		var value := clampf((point.y - minimum) / span, 0.0, 1.0)
		offsets.append(point.x)
		colors.append(Color(value, value, value))
	var gradient := Gradient.new()
	gradient.offsets = offsets
	gradient.colors = colors
	var texture := GradientTexture1D.new()
	texture.width = 1024
	texture.gradient = gradient
	var profile := {"texture": texture, "minimum": minimum, "span": span}
	_bend_profiles[key] = profile
	return profile


static func _bend_display_amount(route: Dictionary, amount: float) -> float:
	# A quarter-arc height axis, shared by the target and the heard cursor.
	# Sound/score keep their original semitones and timing. Overshoot remains
	# visible beyond the target peak rather than sticking to its endpoint.
	var extent := float(route.max_semitones) if amount >= 0.0 else -float(route.min_semitones)
	if extent <= 0.0 or absf(amount) > extent: return amount
	var progress := absf(amount) / extent
	var height := 1.0 - sqrt(maxf(0.0, 1.0 - progress * progress))
	# Round only the final shoulder into a held peak. The rest stays a single
	# circular arc instead of an S-ramp with a nearly straight middle.
	var shoulder := 0.94
	if progress > shoulder:
		var root := sqrt(1.0 - shoulder * shoulder)
		var t := (progress - shoulder) / (1.0 - shoulder)
		var tangent := (1.0 - shoulder) * shoulder / root
		height = (2 * t * t * t - 3 * t * t + 1) * (1.0 - root) + (t * t * t - 2 * t * t + t) * tangent + (-2 * t * t * t + 3 * t * t)
	return signf(amount) * extent * height


static func _rounded_bend_samples(points: Array[Vector2], route: Dictionary) -> Array[Vector2]:
	if points.size() < 2: return points
	var samples: Array[Vector2] = []
	var segment := 0
	for i in range(1024):
		var x := float(i) / 1023.0
		while segment + 2 < points.size() and x > points[segment + 1].x: segment += 1
		var a := points[segment]
		var b := points[segment + 1]
		var t := clampf((x - a.x) / maxf(0.000001, b.x - a.x), 0.0, 1.0)
		samples.append(Vector2(x, _bend_display_amount(route, lerpf(a.y, b.y, t))))
	# The preview may round across written control-point times. Three symmetric
	# box passes soften both sides of each junction without delaying live input.
	var original_start := samples[0].y
	var original_end := samples[-1].y
	var minimum := INF
	var maximum := -INF
	for point: Vector2 in samples:
		minimum = minf(minimum, point.y)
		maximum = maxf(maximum, point.y)
	var radius := 32
	var last := samples.size() - 1
	for _pass in range(3):
		var source := samples
		samples = []
		var sum := source[0].y * radius
		for i in range(radius + 1): sum += source[i].y
		for i in range(source.size()):
			samples.append(Vector2(source[i].x, sum / (radius * 2 + 1)))
			sum += source[mini(last, i + radius + 1)].y - source[maxi(0, i - radius)].y
	# Keep the original head/tail (especially prebends) with a broad correction,
	# rather than pinning a single endpoint and introducing another hard corner.
	var start_delta := original_start - samples[0].y
	var end_delta := original_end - samples[-1].y
	for i in range(samples.size()):
		var start_weight := 1.0 - smoothstep(0.0, radius * 3.0, float(i))
		var end_weight := 1.0 - smoothstep(0.0, radius * 3.0, float(last - i))
		samples[i].y = clampf(samples[i].y + start_delta * start_weight + end_delta * end_weight, minimum, maximum)
	return samples


func _draw_bend_feedback(canvas: Control, hit_x: float) -> void:
	var now := controller.playhead_usec
	for note: Dictionary in _visual_notes:
		if now < int(note.due_usec) or now >= int(note.due_usec) + int(note.duration_usec): continue
		var route := _bend_route_for(note)
		if route.is_empty() or not _visible_string(int(note.string)): continue
		var bend_scale := _bend_scale(route)
		var center := _string_y(int(note.string))
		# This quiet tick is the glass/chart intersection. Input calibration
		# belongs to measured-source attribution, not to the drawn target shape.
		var relative := controller.beat_at_time(now) - float(note.beat)
		var profile := _bend_profile(route)
		var first := controller.time_at_beat(float(route.origin.beat))
		var duration := maxi(1, controller.time_at_beat(float(route.origin.beat) + float(route.duration_beats)) - first)
		var progress := clampf(float(controller.time_at_beat(float(route.origin.beat) + relative) - first) / duration, 0.0, 1.0)
		var target_amount: float = float(profile.minimum) + profile.texture.gradient.sample(progress).r * float(profile.span)
		var target_y := center - target_amount * bend_scale
		var tint := _string_color(int(note.string))
		canvas.draw_line(Vector2(hit_x - 5, target_y), Vector2(hit_x + 5, target_y), Color(tint, 0.46), 1.2, true)
		for state: Dictionary in _bend_states:
			if not bool(state.get("has_pitch", false)) or _slide_key(state.origin) != _slide_key(route.origin): continue
			var spacing := absf(_string_y(0) - _string_y(1)) if _string_count() > 1 else 100.0
			var limit := maxf(0.0, spacing * 0.5 - 16.0)
			var offset := clampf(-_bend_display_amount(route, float(state.amount)) * bend_scale, -limit, limit)
			var played := Vector2(hit_x, center + offset)
			canvas.draw_line(Vector2(hit_x, target_y), played, Color(tint, 0.48), 1.4, true)
			for halo: Vector2 in [Vector2(15, 0.04), Vector2(9, 0.12), Vector2(5, 0.55)]:
				canvas.draw_circle(played, halo.x, Color(tint, halo.y), true, -1.0, true)
			canvas.draw_circle(played, 2.2, Color.WHITE, true, -1.0, true)
			_draw_contact_sparks(canvas, played, tint, int(state.audio_usec), int(note.id), 0.65, _brick_height(), center - spacing * 0.5, center + spacing * 0.5)


func _clear_unused(pieces: Dictionary, visible_ids: Dictionary, spare: Array[ColorRect]) -> void:
	for id in pieces.keys():
		if not visible_ids.has(id):
			var piece: ColorRect = pieces[id]
			piece.hide()
			if spare.size() < MAX_SPARE_GLASS: spare.append(piece)
			else: piece.queue_free()
			pieces.erase(id)


func drawn_brick_rect(id: int) -> Rect2:
	if _visible_retained_bricks.has(id): return _visible_retained_bricks[id]
	var brick: ColorRect = _bricks.get(id)
	return Rect2(brick.position + _glass_layer.position, brick.size) if brick != null else Rect2()


func _rebuild_retained_bricks() -> void:
	var chart: Array = controller.playback_chart
	_retained_rects.clear()
	_retained_rects.resize(chart.size())
	# Overlapping authored voices can cover one another. Leave those notes on
	# the existing draw path so their ordering remains the same.
	var overlaps := {}
	var lane_tails := {}
	for index in chart.size():
		var note: Dictionary = chart[index]
		var lane := int(note.string)
		var start := float(note.beat)
		var end := start + float(note.duration_beats)
		var previous: Vector2 = lane_tails.get(lane, Vector2(-INF, -1))
		if start < previous.x - 0.000001:
			overlaps[index] = true
			overlaps[int(previous.y)] = true
		if end > previous.x: lane_tails[lane] = Vector2(end, index)
	var rectangles: Array[Rect2] = []
	var colors := PackedColorArray()
	var origin := controller.chart_start_usec
	var height := _brick_height()
	for index in chart.size():
		var note: Dictionary = chart[index]
		var lane := int(note.string)
		if overlaps.has(index) or not _visible_string(lane) or not note.get("pitch_required", true) \
				or note.get("carry_in", false) or not note.get("techniques", []).is_empty(): continue
		var key := _slide_key(note)
		if _slide_routes.has(key) or _slide_destinations.has(key) or _bend_routes.has(key) \
				or _legato_destinations.has(index) or _tie_groups.has(key): continue
		var begin := controller.time_at_beat(float(note.beat))
		var end := controller.time_at_beat(float(note.beat) + float(note.duration_beats))
		var length := float(end - begin) * _scroll_speed / 1000000.0
		var width := length - minf(5.0, length * 0.08)
		if width < 1.0: continue
		var rect := Rect2(float(begin - origin) * _scroll_speed / 1000000.0, _string_y(lane) - height * 0.5, width, height)
		_retained_rects[index] = rect
		rectangles.append(rect)
		colors.append(_string_color(lane))
	_retained_glass.replace(rectangles, colors)


func _update_retained_bricks(now: int, hit_x: float, end_x: float) -> Vector2:
	# Leave an early calibrated judgment just ahead of the line on the live
	# handler, along with the clipped entry and actual note contact.
	var cutoff := hit_x + maxf(0.1, -controller.active_timing_offset_ms * _scroll_speed / 1000.0)
	var layout := [_scroll_speed, controller.bpm, _brick_height(), _string_y(0),
		_string_y(_string_count() - 1), _string_count(), single_string]
	if not is_same(_retained_chart, controller.playback_chart) or layout != _retained_layout:
		_retained_chart = controller.playback_chart
		_retained_layout = layout
		_rebuild_retained_bricks()
	var window := Vector2(cutoff, end_x - 0.1)
	var transform := get_global_transform()
	_retained_glass.scroll(hit_x - _glass_layer.position.x - float(now - controller.chart_start_usec) * _scroll_speed / 1000000.0,
		(transform * Vector2(window.x, 0)).x, (transform * Vector2(window.y, 0)).x)
	_retained_glass.show()
	return window


func _sync_bricks() -> void:
	if _glass_layer == null: return
	_line_contacts.clear()
	_visible_retained_bricks.clear()
	var visible_ids := {}
	var active := controller != null and controller.follow_active
	var hit_x := _hit_x()
	var end_x := score_end_x()
	var left := _tab_left_x(hit_x)
	_glass_layer.position = Vector2(left, 0)
	_glass_layer.size = Vector2(maxf(end_x - left, 0.0), size.y)
	var retain := active and notation_mode != "staff" and use_retained_tab_glass \
		and scroll_mode == "fixed" and not controller.has_repeating_schedule() and _scroll_speed > 0.0
	if not retain: _retained_glass.hide()
	if active and notation_mode != "staff":
		var now := controller.playhead_usec
		var visible_until := now + ceili(_view_horizon_seconds(now) * 1000000.0)
		var window := _update_retained_bricks(now, hit_x, end_x) if retain else Vector2.ZERO
		var batch_offset := _retained_glass.position.x + left
		for note: Dictionary in _visual_notes:
			if int(note.due_usec) >= visible_until or int(note.due_usec) + int(note.duration_usec) <= _score_visible_since: continue
			var id := int(note.id)
			if retain:
				var batch_rect := _retained_rects[int(note.score_index)]
				batch_rect.position.x += batch_offset
				if batch_rect.size.x > 0.0 and batch_rect.position.x > window.x and batch_rect.end.x < window.y:
					_visible_retained_bricks[id] = batch_rect
					continue
			var index := int(note.string)
			if not _visible_string(index) or (not _slide_routes.is_empty() and _slide_routes.has(_slide_key(note))): continue
			var rect := brick_rect(note, now, hit_x, end_x)
			if rect.size.x <= 0: continue
			visible_ids[id] = true
			var brick: ColorRect = _bricks.get(id)
			if brick == null:
				brick = _acquire_glass(_glass_layer, _spare_bricks)
				_bricks[id] = brick
			var glass: GlassMaterial = brick.material
			glass.apply("passed_before_x", _passed_before_x)
			brick.position = rect.position - _glass_layer.position
			brick.size = rect.size
			var status := str(note.get("status", "pending"))
			var color := Color("c7848e") if status == "miss" else _string_color(index)
			var missed := 1.0 if status == "miss" else 0.0
			var original_x := _time_x(int(note.due_usec), now, hit_x, end_x)
			var full_length := _time_x(int(note.due_usec) + int(note.duration_usec), now, hit_x, end_x) - original_x
			var vibrato: GradientTexture1D = _vibrato_profile(note, full_length)
			var amplitude := minf(3.5, rect.size.y * 0.10) if vibrato != null else 0.0
			var wave_offset := rect.position.x - original_x
			var wave_y := 0.0
			if vibrato != null:
				var contact_offset := hit_x - original_x
				var weight := smoothstep(0.0, 1.0, vibrato.gradient.sample(clampf(contact_offset / full_length, 0.0, 1.0)).r)
				wave_y = amplitude * weight * sin(TAU * contact_offset / VIBRATO_WAVELENGTH)
			var bend := _bend_route_for(note)
			var bend_scale := _bend_scale(bend) if not bend.is_empty() else 0.0
			glass.apply("bend_enabled", not bend.is_empty())
			if not bend.is_empty():
				var profile := _bend_profile(bend)
				glass.apply("bend_profile", profile.texture)
				glass.apply("bend_min", profile.minimum)
				glass.apply("bend_span", profile.span)
				glass.apply("bend_scale", bend_scale)
				glass.apply("bend_margin", maxf(absf(bend.min_semitones), absf(bend.max_semitones)) * bend_scale)
			else:
				glass.apply("bend_margin", 0.0)
			glass.apply("vibrato_amount", amplitude)
			glass.apply("vibrato_mask", vibrato)
			glass.apply("vibrato_offset", wave_offset)
			var gutter := _brick_gutter(note, full_length)
			_set_glass_cues(brick, note, false, maxf(1.0, full_length - gutter))
			glass.apply("vibrato_length", maxf(1.0, full_length))
			glass.apply("wave_wavelength", VIBRATO_WAVELENGTH)
			var light := 0.0
			var sounding := 0.0
			if rect.position.x <= hit_x and rect.end.x > hit_x:
				light = 0.60 if status == "miss" else 1.0
				sounding = 1.0 if status == "hit" and controller.is_note_sounding(note.get("_visual_live_note", note)) else 0.0
				_line_contacts[id] = {"point": Vector2(hit_x, rect.get_center().y + wave_y), "color": color, "height": brick.size.y, "strength": light}
				if not bend.is_empty():
					# The quiet shape is the chart. Bright contact belongs to actual sound.
					light = 0.0
					sounding = 0.0
					_line_contacts.erase(id)
			glass.apply("brick_size", brick.size)
			glass.apply("line_contact", light)
			glass.apply("halo_size", 6.0 if light > 0.0 else 0.0)
			glass.apply("glass_tint", color)
			glass.apply("sounding", sounding)
			glass.apply("missed", missed)
			var flash := 0.0
			if light > 0.0:
				for state: Dictionary in _slide_states:
					if index == int(state.string) and note.due_usec == state.target_due_usec and note.fret == state.to_fret:
						flash = maxf(flash, SlideGlass.arrival_strength(state, int(controller.clock_usec.call())))
			glass.apply("edge_flash", flash)
	_clear_unused(_bricks, visible_ids, _spare_bricks)


func _draw_note_details(canvas: Control) -> void:
	if controller == null or not controller.follow_active: return
	var hit_x := _hit_x()
	var end_x := score_end_x()
	var now := controller.playhead_usec
	var visible_until := now + ceili(_view_horizon_seconds(now) * 1000000.0)
	for i in range(_visual_notes.size() - 1, -1, -1):
		var note: Dictionary = _visual_notes[i]
		if int(note.due_usec) >= visible_until or int(note.due_usec) + int(note.duration_usec) <= _score_visible_since: continue
		var index := int(note["string"])
		if not _visible_string(index) or _slide_routes.has(_slide_key(note)): continue
		# The glass has already resolved this frame's clipped body. Its ink
		# must use that same rectangle, rather than recomputing it twice.
		var rect := drawn_brick_rect(int(note.id))
		if not rect.has_area(): continue
		_draw_tied_techniques(canvas, note, now, hit_x, end_x)
		var font_size := _note_font_size(note, rect.size.x)
		var label := fret_label_rect(note, now, hit_x, end_x, rect, font_size)
		if label.size.x <= 0: continue
		var area := Rect2(label.position + Vector2(0, 3), Vector2(maxf(0, rect.end.x - label.position.x - 4), label.size.y - 6))
		_draw_note_ink(canvas, note, area, str(note.fret) if bool(note.get("pitch_required", true)) else "×", font_size)


func _note_ink_bounds(font: Font, font_size: int, text: String) -> Rect2:
	var key := "%d:%d:%s" % [font.get_instance_id(), font_size, text]
	if not _board_number_metrics.has(key):
		_board_number_metrics[key] = NumberMetrics.ink_bounds(font, font_size, text)
	return _board_number_metrics[key]


func _inside_technique_caption(note: Dictionary) -> String:
	var key := _slide_key(note)
	if _inside_captions.has(key): return _inside_captions[key]
	var marked := note.duplicate()
	var hidden_techniques := ["bend", "palm_mute", "hammer_on", "pull_off", "dead_note", "harmonic", "let_ring", "grace"]
	if int(note.get("slide_in_type", 0)) in [1, 2] or int(note.get("slide_out_type", 0)) in [3, 4, 5, 6]: hidden_techniques.append_array(["slide_in", "slide_out"])
	if _slide_levels.has(key): hidden_techniques.append_array(["legato_slide", "shift_slide"])
	marked["techniques"] = note.get("techniques", []).filter(func(mark: String) -> bool: return mark not in hidden_techniques)
	var caption := technique_caption(marked)
	_inside_captions[key] = caption
	return caption


func _draw_note_ink(canvas: Control, note: Dictionary, area: Rect2, fret: String, fret_size: int, center_fret: bool = false) -> void:
	var font := get_theme_default_font()
	var fret_font := _note_text_font(fret)
	var bounds := _note_ink_bounds(fret_font, fret_size, fret) if not fret.is_empty() else Rect2()
	var origin := area.position + Vector2(-bounds.position.x, (area.size.y - bounds.size.y) * 0.5 - bounds.position.y)
	if center_fret: origin.x += (area.size.x - bounds.size.x) * 0.5
	var caption := _inside_technique_caption(note)
	var caption_size := mini(12, floori(area.size.y * 0.4))
	var caption_bounds := Rect2()
	var caption_origin := Vector2.ZERO
	while not caption.is_empty() and caption_size >= 8:
		caption_bounds = _note_ink_bounds(font, caption_size, caption)
		if caption_bounds.size.x <= area.size.x and caption_bounds.size.y <= area.size.y: break
		caption_size -= 1
	if caption_size < 8: caption = ""
	if not caption.is_empty():
		var gap := 7.0 if not fret.is_empty() else 0.0
		if bounds.size.x + gap + caption_bounds.size.x <= area.size.x:
			origin.x = area.position.x - bounds.position.x
			caption_origin = area.position + Vector2(bounds.size.x + gap, (area.size.y - caption_bounds.size.y) * 0.5) - caption_bounds.position
		elif bounds.size.y + 2 + caption_bounds.size.y <= area.size.y:
			var top := area.position.y + (area.size.y - bounds.size.y - 2 - caption_bounds.size.y) * 0.5
			origin.y = top - bounds.position.y
			var left := area.position.x + (area.size.x - caption_bounds.size.x) * 0.5
			caption_origin = Vector2(left, top + bounds.size.y + 2) - caption_bounds.position
		else:
			caption = ""
	var missed := str(note.get("status", "pending")) == "miss"
	if not fret.is_empty():
		canvas.draw_string_outline(fret_font, origin, fret, HORIZONTAL_ALIGNMENT_LEFT, -1, fret_size, 3, Color(0.025, 0.04, 0.07, 0.85))
		var ink := Color("bb8f96") if missed else Color("eef4fa")
		if not bool(note.get("pitch_required", true)): ink = DEAD_NOTE_INK
		canvas.draw_string(fret_font, origin, fret, HORIZONTAL_ALIGNMENT_LEFT, -1, fret_size, ink)
	if caption.is_empty(): return
	var tint := Color("bb8f96") if missed else _string_color(int(note.string))
	for layer: Vector2 in [Vector2(5, 0.10), Vector2(3, 0.20), Vector2(1, 0.55)]:
		canvas.draw_string_outline(font, caption_origin, caption, HORIZONTAL_ALIGNMENT_LEFT, -1, caption_size, int(layer.x), Color(tint, layer.y))
	canvas.draw_string(font, caption_origin, caption, HORIZONTAL_ALIGNMENT_LEFT, -1, caption_size, tint.lerp(Color.WHITE, 0.92))


func _draw_tied_techniques(canvas: Control, display: Dictionary, now: int, hit_x: float, end_x: float) -> void:
	var members: Array = display.get("_visual_members", [])
	if members.size() < 2: return
	var beat_offset := float(display.beat) - float(members[0].beat)
	var bend := _bend_route_for(display)
	for i in range(1, members.size()):
		var member: Dictionary = members[i]
		if _inside_technique_caption(member).is_empty(): continue
		var due := controller.time_at_beat(float(member.beat) + beat_offset)
		if show_fretboard and now >= due: continue
		var left := _time_x(due, now, hit_x, end_x) + 4
		var right := _time_x(controller.time_at_beat(float(member.beat) + beat_offset + float(member.duration_beats)), now, hit_x, end_x) - 4
		if left >= end_x or right <= _tab_left_x(hit_x): continue
		var y := _string_y(int(display.string))
		if not bend.is_empty():
			y -= _bend_display_amount(bend, BendPitch.amount_at(bend, float(member.beat) - float(bend.origin.beat))) * _bend_scale(bend)
		var ink_left := maxf(left, hit_x + 3) if show_fretboard else left
		var area := Rect2(ink_left, y - _brick_height() * 0.5 + 3, maxf(0, minf(right, end_x - 3) - ink_left), _brick_height() - 6)
		_draw_note_ink(canvas, member, area, "", 0)


static func technique_caption(note: Dictionary) -> String:
	var marks := {"bend": "b", "slide_in": "/", "slide_out": "/", "legato_slide": "/", "shift_slide": "/",
		"hammer_on": "H", "pull_off": "P", "vibrato": "~", "palm_mute": "PM",
		"dead_note": "×", "harmonic": "◇", "let_ring": "l.r.", "staccato": "·", "trill": "tr",
		"tremolo": "≋", "tap": "T", "slap": "S", "pop": "pop", "rasgueado": "rasg.", "grace": "gr"}
	var result: PackedStringArray = []
	for technique: String in note.get("techniques", []):
		var mark := str(marks.get(technique, ""))
		if technique == "vibrato" and _pure_vibrato(note): continue
		if mark == "/":
			var curve: Array = note.get("pitch_curve", [])
			if curve.size() > 1 and float(curve[-1]["midi"]) < float(curve[0]["midi"]): mark = "\\"
		if not mark.is_empty() and mark not in result: result.append(mark)
	return " ".join(result)


func _note_font_size(note: Dictionary, available_width: float = INF) -> int:
	var text := str(note["fret"]) if bool(note.get("pitch_required", true)) else "×"
	var target := roundi((20.0 if text.length() > 1 else 22.0) * notation_scale.y)
	var font_size := maxi(MIN_HEAD_FONT_SIZE, mini(target, floori(_brick_height() * 0.7)))
	var width := _note_text_width(text, font_size)
	if available_width < width + 10:
		font_size = maxi(MIN_HEAD_FONT_SIZE, mini(font_size, floori(font_size * available_width / maxf(1, width))))
	return font_size


func _note_text_font(text: String) -> Font:
	var font := get_theme_default_font()
	if not text.is_valid_int(): return font
	if _tab_fret_font == null or _tab_fret_font.base_font != font:
		_tab_fret_font = FontVariation.new()
		_tab_fret_font.base_font = font
		_tab_fret_font.variation_embolden = 0.7
	return _tab_fret_font


func _note_text_width(text: String, font_size: int) -> float:
	var font := _note_text_font(text)
	var key := "%d:%d:%s" % [font.get_instance_id(), font_size, text]
	if not _note_text_widths.has(key):
		_note_text_widths[key] = font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size).x
	return _note_text_widths[key]


func _slide_key(note: Dictionary, beat_offset: float = 0.0) -> String:
	return "%d:%d:%d:%.9f" % [int(note.get("staff_id", 0)), int(note.get("source_voice_index", 0)), int(note.string), float(note.beat) + beat_offset]


func _update_slide_routes() -> void:
	var chart: Array = controller.playback_chart if controller != null and controller.follow_active else []
	if is_same(_visual_chart, chart) or (_visual_chart.is_empty() and chart.is_empty()): return
	_visual_chart = chart
	_chart_end_prefix.clear()
	_past_score_notes.clear()
	_slide_routes.clear()
	_slide_destinations.clear()
	_slide_draw_routes.clear()
	_slide_end_prefix.clear()
	_slide_end_offsets.clear()
	_slide_draw_bpm = NAN
	_slide_levels.clear()
	_legato_destinations.clear()
	_tie_groups.clear()
	_joined_by_score_index.clear()
	_inside_captions.clear()
	_vibrato_profiles.clear()
	_bend_routes.clear()
	_bend_profiles.clear()
	if chart.is_empty():
		_board_presses.clear()
		return
	_legato_destinations = GlassCues.legato_destinations(chart)
	_tie_groups = SustainGroups.build(chart)
	_index_board_presses(chart)
	for route: Dictionary in controller.bend_visual_routes():
		for member: Dictionary in route.members:
			_bend_routes[_slide_key(member)] = route
	var groups := {}
	for route: Dictionary in controller.slide_visual_routes():
		var origin := _slide_key(route.origin)
		var target := _slide_key(route.target)
		_slide_routes[origin] = route
		_slide_destinations[target] = route
		# A connected run shares one fret range, keeping every point in its lane.
		var group: Dictionary = groups.get(origin, {"min": int(route.origin.fret), "max": int(route.origin.fret)})
		group.fret = int(route.target.fret)
		group.min = mini(group.min, int(route.target.fret))
		group.max = maxi(group.max, int(route.target.fret))
		groups[origin] = group
		groups[target] = group
	for key: String in groups:
		var group: Dictionary = groups[key]
		var note: Dictionary = _slide_routes[key].origin if _slide_routes.has(key) else _slide_destinations[key].target
		var delta := int(note.fret) - int(group.fret)
		var span := int(group.max) - int(group.fret) if delta > 0 else int(group.fret) - int(group.min)
		_slide_levels[key] = -float(delta) / maxf(1, span)


func _prepare_slide_timing() -> void:
	if _slide_draw_bpm == controller.bpm: return
	_slide_draw_bpm = controller.bpm
	_slide_draw_routes.clear()
	_slide_end_prefix.clear()
	_slide_end_offsets.clear()
	var latest_end := 0
	var chart_origin := controller.chart_start_usec
	# Routes are inserted in source beat order. Use relative times to reuse the
	# index after pauses and repeats. The latest end keeps overlapping slides.
	for key: String in _slide_routes:
		var route: Dictionary = _slide_routes[key]
		var start := controller.time_at_beat(float(route.origin.beat)) - chart_origin
		var end := controller.time_at_beat(float(route.target.beat)) - chart_origin
		latest_end = maxi(latest_end, end)
		_slide_draw_routes.append({"route": route, "start": start, "end": end,
			"linked_target": _slide_routes.has(_slide_key(route.target))})
		_slide_end_prefix.append(latest_end)
		_slide_end_offsets[key] = end


func _joined_group(score_index: int) -> Dictionary:
	if _joined_by_score_index.has(score_index): return _joined_by_score_index[score_index]
	var key := _slide_key(_visual_chart[score_index])
	var group: Dictionary = _tie_groups.get(key, {})
	var bend: Dictionary = _bend_routes.get(key, {})
	if not bend.is_empty() and bend.members.size() > 1:
		group = {"origin": bend.origin, "members": bend.members, "end_beat": float(bend.origin.beat) + float(bend.duration_beats)}
	elif not group.is_empty() and group.members.any(func(member: Dictionary) -> bool: return _bend_routes.has(_slide_key(member))):
		# A written tie can leave a bend and enter a slide or whammy.
		group = {}
	_joined_by_score_index[score_index] = group
	return group


# The judge retires finished targets after 700 ms. Recreate just the visible
# retired prefix from the written chart; these notes never enter the judge.
func _score_notes_with_history(now: int) -> Array[Dictionary]:
	var targets := controller.target_notes
	var chart := controller.playback_chart
	if chart.is_empty(): return targets
	if _chart_end_prefix.is_empty():
		var longest_end := -INF
		for note: Dictionary in chart:
			longest_end = maxf(longest_end, float(note.beat) + float(note.duration_beats))
			_chart_end_prefix.append(longest_end)
	var left_beat := maxf(0, controller.beat_at_time(_score_visible_since))
	var current_beat := maxf(0, controller.beat_at_time(now))
	var first_cycle := floori(left_beat / controller.playback_end_beat) if controller.has_repeating_schedule() else 0
	var last_cycle := floori(current_beat / controller.playback_end_beat) if controller.has_repeating_schedule() else 0
	var first_live_index := controller.first_live_score_index()
	var first_live_cycle := controller.first_live_cycle()
	var first_live_id := controller.first_live_target_id()
	var first_live_ordinal := first_live_index + first_live_cycle * chart.size()
	var history: Array[Dictionary] = []
	var visible := {}
	for cycle in range(first_cycle, mini(last_cycle, first_live_cycle) + 1):
		var offset := cycle * controller.playback_end_beat
		var first := _chart_end_prefix.bsearch(left_beat - offset, false)
		var last := first_live_index if cycle == first_live_cycle else chart.size()
		for index in range(first, last):
			var source: Dictionary = chart[index]
			var beat := float(source.beat) + offset
			if beat > current_beat: break
			if beat + float(source.duration_beats) <= left_beat: continue
			var ordinal := index + cycle * chart.size()
			var note: Dictionary = _past_score_notes.get(ordinal, {})
			if note.is_empty():
				note = source.duplicate()
				note.id = first_live_id + ordinal - first_live_ordinal
				note.beat = beat
				note.status = "past"
				note.due_usec = controller.time_at_beat(beat)
				note.duration_usec = controller.time_at_beat(beat + float(source.duration_beats)) - int(note.due_usec)
			visible[ordinal] = note
			history.append(note)
	# Reuse the last observed judgment if its target leaves the queue on the
	# next frame. A jump or an option change may have no previous observation.
	for note: Dictionary in targets:
		if int(note.due_usec) > now: break
		if int(note.due_usec) + int(note.duration_usec) > _score_visible_since:
			var cycle := floori(float(note.beat) / controller.playback_end_beat) if controller.has_repeating_schedule() else 0
			visible[int(note.score_index) + cycle * chart.size()] = note
	_past_score_notes = visible
	if history.is_empty(): return targets
	history.append_array(targets)
	return history


func _sync_visual_notes() -> void:
	_visual_notes.clear()
	_tie_rendered.clear()
	if controller == null or not controller.follow_active:
		visible_score_targets = []
		return
	var now := controller.playhead_usec
	_score_visible_since = now
	var notes := controller.target_notes
	if not show_fretboard:
		var speed := _scroll_speed if _scroll_speed > 0.0 else (score_end_x() - _hit_x()) / _tab_horizon_s
		var ink_margin := 32.0 if notation_mode == "tab" else maxf(32.0, 4.0 * staff_rules().y)
		# Adaptive spacing can only increase speed, so this bounds all visible time.
		_score_visible_since -= ceili((_hit_x() - score_left_x() + ink_margin) * 1000000.0 / maxf(1, speed))
		notes = _score_notes_with_history(now)
	visible_score_targets = notes
	var instances := {}
	for note: Dictionary in notes:
		var group := _joined_group(int(note.score_index))
		if group.is_empty():
			_visual_notes.append(note)
			continue
		var source: Dictionary = controller.playback_chart[int(note.score_index)]
		var offset := float(note.beat) - float(source.beat)
		var key := _slide_key(group.origin, offset)
		if not instances.has(key):
			instances[key] = {"group": group, "offset": offset, "notes": []}
		instances[key].notes.append(note)
	for instance: Dictionary in instances.values():
		var group: Dictionary = instance.group
		var live: Dictionary = instance.notes[0]
		for note: Dictionary in instance.notes:
			if int(note.due_usec) <= now: live = note
		var display: Dictionary = group.origin.duplicate()
		display.id = live.id
		display.beat = float(group.origin.beat) + float(instance.offset)
		display.duration_beats = float(group.end_beat) - float(group.origin.beat)
		display.due_usec = controller.time_at_beat(display.beat)
		display.duration_usec = controller.time_at_beat(display.beat + display.duration_beats) - int(display.due_usec)
		display.status = live.status
		display["_visual_live_note"] = live
		display["_visual_members"] = group.members
		display["_joined_tie"] = true
		_visual_notes.append(display)
		var starts := Vector2(-1, -1)
		for note: Dictionary in group.members:
			_tie_rendered[_slide_key(note, instance.offset)] = display
			var beat := float(note.beat) + float(instance.offset)
			var marks: Array = note.get("techniques", [])
			if starts.x < 0.0 and marks.has("harmonic"): starts.x = beat
			if starts.y < 0.0 and marks.has("let_ring"): starts.y = beat
		display["_resonance_beats"] = starts


static func _pure_vibrato(note: Dictionary) -> bool:
	var techniques: Array = note.get("techniques", [])
	if not techniques.has("vibrato"): return false
	if int(note.get("bend_type", 0)) != 0 or not note.get("bend_points", []).is_empty(): return false
	if not note.get("whammy_points", []).is_empty(): return false
	if int(note.get("slide_in_type", 0)) != 0 or int(note.get("slide_out_type", 0)) != 0: return false
	if note.get("slide_origin_id") != null or note.get("slide_target_id") != null: return false
	for technique: String in techniques:
		if technique not in ["vibrato", "tie"]: return false
	return true


func _vibrato_profile(note: Dictionary, full_length: float) -> GradientTexture1D:
	var source: Dictionary = controller.playback_chart[int(note.score_index)]
	if not note.has("_visual_members") and not source.get("techniques", []).has("vibrato"):
		return null
	var key := _slide_key(source)
	var length := maxf(1.0, roundf(full_length))
	var head_width := _note_text_width(str(note.fret), _note_font_size(note)) + 12.0
	var segments: Array = note.get("_visual_members", [source])
	var first := controller.time_at_beat(float(segments[0].beat))
	var last := controller.time_at_beat(float(segments[-1].beat) + float(segments[-1].duration_beats))
	var cached: Dictionary = _vibrato_profiles.get(key, {})
	if cached.get("length", 0.0) == length and cached.get("head_width", 0.0) == head_width:
		return cached.get("texture")
	_vibrato_profiles[key] = {"length": length, "head_width": head_width, "texture": null}
	var spans: Array[Vector2] = []
	for segment: Dictionary in segments:
		if not _pure_vibrato(segment): continue
		var begin := _display_fraction(first, last, controller.time_at_beat(float(segment.beat)))
		var end := _display_fraction(first, last, controller.time_at_beat(float(segment.beat) + float(segment.duration_beats)))
		if not spans.is_empty() and is_equal_approx(spans[-1].y, begin):
			spans[-1].y = end
		else:
			spans.append(Vector2(begin, end))
	if spans.is_empty():
		return null
	var offsets := PackedFloat32Array()
	var colors := PackedColorArray()
	if spans[0].x > 0.0:
		offsets.append(0.0)
		colors.append(Color.BLACK)
	for span: Vector2 in spans:
		var width := span.y - span.x
		# Keep the original head/rounded cap flat, then ease the whole glass
		# cross-section in and out without changing the note's time or thickness.
		var head := minf((head_width if span.x == 0.0 else 8.0) / length, width * 0.20)
		var tail := minf(8.0 / length, width * 0.20)
		var fade := minf(24.0 / length, width * 0.25)
		offsets.append(span.x)
		colors.append(Color.BLACK)
		offsets.append(span.x + head)
		colors.append(Color.BLACK)
		offsets.append(span.x + head + fade)
		colors.append(Color.WHITE)
		offsets.append(span.y - tail - fade)
		colors.append(Color.WHITE)
		offsets.append(span.y - tail)
		colors.append(Color.BLACK)
		offsets.append(span.y)
		colors.append(Color.BLACK)
	if spans[-1].y < 1.0:
		offsets.append(1.0)
		colors.append(Color.BLACK)
	var gradient := Gradient.new()
	gradient.offsets = offsets
	gradient.colors = colors
	var profile := GradientTexture1D.new()
	profile.width = 1024
	profile.gradient = gradient
	_vibrato_profiles[key]["texture"] = profile
	return profile


func _slide_head_height() -> float:
	return _brick_height()


func _slide_note_y(note: Dictionary) -> float:
	var spacing := absf(_string_y(0) - _string_y(1)) if not single_string and _string_count() > 1 else 90.0
	var offset := maxf(0.0, spacing * 0.5 - _slide_head_height() * 0.5)
	return _string_y(int(note.string)) + float(_slide_levels.get(_slide_key(note), 0.0)) * offset


func _slide_head_rect(note: Dictionary, now_usec: int, hit_x: float, end_x: float) -> Rect2:
	var font_size := _note_font_size(note)
	var width := _note_text_width(str(note.fret), font_size) + 12.0
	var center := Vector2(_time_x(int(note.due_usec), now_usec, hit_x, end_x), _slide_note_y(note))
	return Rect2(center - Vector2(width, _slide_head_height()) * 0.5, Vector2(width, _slide_head_height()))


func _sync_slide_heads() -> void:
	var visible_heads := {}
	if notation_mode != "staff" and controller != null and controller.follow_active and not _slide_levels.is_empty():
		_prepare_slide_timing()
		var now := controller.playhead_usec
		var hit_x := _hit_x()
		var end_x := score_end_x()
		var chart_origin := controller.chart_start_usec
		var local_now := now - chart_origin
		_slide_head_layer.position = Vector2(board_rect().end.x + 2.0 if show_fretboard else score_left_x(), 0)
		_slide_head_layer.size = Vector2(maxf(0.0, end_x - _slide_head_layer.position.x), size.y)
		for note: Dictionary in visible_score_targets:
			var key := _slide_key(note)
			if not _visible_string(int(note.string)) or not _slide_levels.has(key): continue
			# The landing is the existing full sustain brick, with its fret ink
			# inside that body. Only a slide origin needs a separate small head.
			if _slide_destinations.has(key) and not _slide_routes.has(key): continue
			var end := int(note.due_usec) + int(note.duration_usec)
			if _slide_end_offsets.has(key): end = chart_origin + int(_slide_end_offsets[key])
			if show_fretboard and now >= end: continue
			var rect := _slide_head_rect(note, now, hit_x, end_x)
			if rect.end.x <= _slide_head_layer.position.x or rect.position.x >= end_x: continue
			var id := int(note.id)
			visible_heads[id] = true
			var head: ColorRect = _slide_heads.get(id)
			if head == null:
				head = _acquire_glass(_slide_head_layer, _spare_slide_heads)
				_slide_heads[id] = head
			if head.get_child_count() == 0:
				head.clip_contents = true
				var new_ink := Foreground.new()
				new_ink.mouse_filter = Control.MOUSE_FILTER_IGNORE
				head.add_child(new_ink)
				new_ink.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
			head.position = rect.position - _slide_head_layer.position
			head.size = rect.size
			var status := str(note.get("status", "pending"))
			var tint := Color("c7848e") if status == "miss" else _string_color(int(note.string))
			var contact := now >= int(note.due_usec) and (show_fretboard or rect.end.x >= hit_x)
			var glass: GlassMaterial = head.material
			glass.apply("passed_before_x", _passed_before_x)
			glass.apply("brick_size", rect.size)
			_set_glass_cues(head, note, false)
			glass.apply("glass_tint", tint)
			glass.apply("line_contact", 1.0 if contact else 0.0)
			glass.apply("halo_size", 5.0 if contact else 0.0)
			var ink: Foreground = head.get_child(0)
			if ink.material != _note_details.material: ink.material = _note_details.material
			ink.draw_content = func(canvas: Control) -> void:
				_draw_note_ink(canvas, note, Rect2(Vector2(4, 3), rect.size - Vector2(8, 6)), str(note.fret), _note_font_size(note), true)
			ink.queue_redraw()
		# The connector outlives its tiny moving head on a slow slide.
		for i in range(_slide_end_prefix.bsearch(local_now, false), _slide_draw_routes.size()):
			var entry := _slide_draw_routes[i]
			var start_time := int(entry.start)
			if local_now < start_time: break
			var end_time := int(entry.end)
			if local_now >= end_time: continue
			var route: Dictionary = entry.route
			if not _visible_string(int(route.origin.string)): continue
			var fraction := float(local_now - start_time) / (end_time - start_time)
			var y := lerpf(_slide_note_y(route.origin), _slide_note_y(route.target), fraction)
			_line_contacts[-2 - i] = {"point": Vector2(hit_x, y), "color": _string_color(int(route.origin.string)),
				"height": _slide_head_height(), "strength": 1.0}
	_clear_unused(_slide_heads, visible_heads, _spare_slide_heads)


func _draw_slide_connectors(canvas: Control) -> void:
	if notation_mode == "staff" or controller == null or not controller.follow_active or _slide_draw_routes.is_empty(): return
	var now := controller.playhead_usec
	var chart_origin := controller.chart_start_usec
	var local_now := now - chart_origin
	var hit_x := _hit_x()
	var end_x := score_end_x()
	var visible_until := local_now + ceili(_view_horizon_seconds(now) * 1000000.0)
	var since := _score_visible_since - chart_origin
	var left := _tab_left_x(hit_x)
	for i in range(_slide_end_prefix.bsearch(since, false), _slide_draw_routes.size()):
		var entry := _slide_draw_routes[i]
		if int(entry.start) >= visible_until: break
		if since >= int(entry.end): continue
		var route: Dictionary = entry.route
		var index := int(route.origin.string)
		if not _visible_string(index): continue
		var target_due := chart_origin + int(entry.end)
		var start_time := chart_origin + int(entry.start)
		var start := Vector2(_time_x(start_time, now, hit_x, end_x), _slide_note_y(route.origin))
		var finish := Vector2(_time_x(target_due, now, hit_x, end_x), _slide_note_y(route.target))
		var direction := start.direction_to(finish)
		var inset := minf(17.0, start.distance_to(finish) * 0.35)
		start += direction * inset
		if entry.linked_target: finish -= direction * inset
		if start.x >= end_x or finish.x <= left or finish.x <= start.x: continue
		# Join the landing's continuous brick; its fret number sits inside it.
		var from := clampf((left - start.x) / (finish.x - start.x), 0.0, 1.0)
		var to := clampf((end_x - start.x) / (finish.x - start.x), 0.0, 1.0)
		SlideGlass.draw_connector(canvas, start.lerp(finish, from), start.lerp(finish, to), _string_color(index), now >= start_time)


func fret_label_rect(note: Dictionary, now_usec: int, hit_x: float, end_x: float, body_rect := Rect2(), prepared_font_size := 0) -> Rect2:
	note = _tie_rendered.get(_slide_key(note), note)
	if _slide_routes.has(_slide_key(note)):
		if show_fretboard and now_usec >= int(note.due_usec): return Rect2()
		return _slide_head_rect(note, now_usec, hit_x, end_x)
	if show_fretboard and now_usec >= int(note["due_usec"]):
		if not controller.waiting_for_input or now_usec != int(note["due_usec"]) or note.get("status") != "pending": return Rect2()
	var text := str(note["fret"]) if bool(note.get("pitch_required", true)) else "×"
	var head_x := _time_x(int(note["due_usec"]), now_usec, hit_x, end_x)
	var rect := body_rect if body_rect.size.x > 0.0 else brick_rect(note, now_usec, hit_x, end_x)
	if rect.size.x <= 0: return Rect2()
	var font_size := prepared_font_size if prepared_font_size > 0 else _note_font_size(note, rect.size.x)
	var width := _note_text_width(text, font_size)
	var inset := 10.0 if rect.size.x >= width + 10 else 2.0
	if bool(note.get("pitch_required", true)) and note.get("techniques", []).has("palm_mute"):
		var head_width := minf(rect.size.x, rect.size.y * 1.65)
		inset = maxf(0, (head_width - width) * 0.5)
	if int(note.get("slide_in_type", 0)) in [1, 2]:
		var body_width := _time_x(int(note.due_usec) + int(note.duration_usec), now_usec, hit_x, end_x) - head_x
		var fade_width := minf(body_width * 0.32, rect.size.y * 1.75)
		inset = maxf(inset, minf(fade_width, body_width - width - 4.0))
		if head_x + inset + width > end_x: return Rect2()
	var y := rect.position.y
	if _legato_destinations.get(int(note.get("score_index", -1)), "") == "pull_off":
		var full_width := _time_x(int(note.due_usec) + int(note.duration_usec), now_usec, hit_x, end_x) - head_x
		y += LegatoImpact.flex_offset(_pull_flex(note), inset + 0.5 * width, full_width, rect.size.y)
	var bend := _bend_route_for(note)
	if not bend.is_empty(): y -= _bend_display_amount(bend, BendPitch.amount_at(bend, 0.0)) * _bend_scale(bend)
	return Rect2(minf(head_x + inset, end_x - width), y, width, _brick_height())


func _brick_gutter(note: Dictionary, length_px: float) -> float:
	if _slide_destinations.has(_slide_key(note)) or note.get("_joined_tie", false) or note.get("techniques", []).has("let_ring"): return 0.0
	return minf(5.0, maxf(0.0, length_px) * 0.08)


func brick_rect(note: Dictionary, now_usec: int, hit_x: float, end_x: float) -> Rect2:
	note = _tie_rendered.get(_slide_key(note), note)
	if not _visible_string(int(note.string)): return Rect2()
	var key := _slide_key(note)
	var head_x := _time_x(int(note.due_usec), now_usec, hit_x, end_x)
	if _slide_routes.has(key):
		var target_due := controller.time_at_beat(float(_slide_routes[key].target.beat))
		if show_fretboard and now_usec >= target_due: return Rect2()
		return _slide_head_rect(note, now_usec, hit_x, end_x)
	var tail_x := _time_x(int(note["due_usec"]) + int(note.get("duration_usec", 1000000)), now_usec, hit_x, end_x)
	var gutter := _brick_gutter(note, tail_x - head_x)
	var left := maxf(_tab_left_x(hit_x), head_x)
	var right := minf(end_x, tail_x - gutter)
	var height := _brick_height()
	if _slide_destinations.has(key):
		height = _brick_height()
		return Rect2(left, _slide_note_y(note) - height * 0.5, maxf(0, right - left), height)
	return Rect2(left, _string_y(int(note["string"])) - height / 2, maxf(0, right - left), height)


func _draw_contact_sparks(canvas: Control, point: Vector2, color: Color, now_usec: int, note_id: int, strength: float, height: float,
		minimum_y: float = -INF, maximum_y: float = INF) -> void:
	var spread := Vector2.ONE * minf(32.0, height)
	canvas.draw_texture_rect(_halo_texture, Rect2(point - spread * 0.5, spread), false, Color(color, strength * 0.85))
	var edge := Vector2.DOWN * minf(14.0, height * 0.37)
	canvas.draw_line(point - edge, point + edge, Color(1, 1, 1, strength * 0.8), 2.0, true)
	canvas.draw_circle(point, 2.3, Color(1, 0.96, 0.84, strength), true, -1.0, true)
	for particle in range(8):
		var phase := fposmod(float(now_usec) / 1000000.0 * 3.8 + particle * 0.173 + note_id * 0.317, 1.0)
		var age := phase * 0.28
		var angle := -1.45 + fposmod(particle * 1.71 + note_id * 0.39, 2.9)
		var velocity := Vector2(cos(angle), sin(angle)) * (125 + particle * 9)
		if particle % 2 == 0: velocity.x *= -0.65
		var spark_position := point + velocity * age + Vector2(0, age * age * 90)
		var spark_tail := spark_position - velocity.normalized() * (3 + (1.0 - phase) * 4)
		if minf(spark_position.y, spark_tail.y) - 1.5 < minimum_y or maxf(spark_position.y, spark_tail.y) + 1.5 > maximum_y: continue
		var spark_color := Color("ffca72").lerp(color, 0.18)
		spark_color.a = (1.0 - phase * phase) * strength
		canvas.draw_line(spark_tail, spark_position, spark_color, 2.3, true)
		canvas.draw_circle(spark_position, 1.5, spark_color)
		canvas.draw_circle(spark_position, 0.65, Color(1, 1, 1, spark_color.a))


func _time_x(time_usec: int, now_usec: int, hit_x: float, end_x: float) -> float:
	if scroll_mode == "adaptive" and controller != null and _scroll_speed > 0.0:
		if now_usec != _adaptive_reference_usec or controller.chart_start_usec != _adaptive_reference_origin:
			_adaptive_reference_usec = now_usec
			_adaptive_reference_origin = controller.chart_start_usec
			_adaptive_reference_distance = _adaptive_distance(now_usec)
		return hit_x + (_adaptive_distance(time_usec) - _adaptive_reference_distance)
	var speed := _scroll_speed if _scroll_speed > 0.0 else (end_x - hit_x) / _tab_horizon_s
	return hit_x + float(time_usec - now_usec) * speed / 1000000.0


func _adaptive_distance(time_usec: int) -> float:
	var seconds := float(time_usec - controller.chart_start_usec) / 1000000.0
	if controller.has_repeating_schedule() and seconds >= controller.playback_duration_s:
		var cycle := floorf(seconds / controller.playback_duration_s)
		var local := seconds - cycle * controller.playback_duration_s
		return cycle * _adaptive_spacing.distance_at(controller.playback_duration_s) + _adaptive_spacing.distance_at(local)
	return _adaptive_spacing.distance_at(seconds)


func _display_fraction(first: int, last: int, at: int) -> float:
	if scroll_mode == "adaptive" and _scroll_speed > 0.0:
		var start := _adaptive_distance(first)
		return clampf((_adaptive_distance(at) - start) / maxf(1.0, _adaptive_distance(last) - start), 0.0, 1.0)
	return clampf(float(at - first) / maxf(1.0, float(last - first)), 0.0, 1.0)


func _view_horizon_seconds(_now_usec: int) -> float:
	if _scroll_speed <= 0.0: return _tab_horizon_s
	return maxf(1.0, score_end_x() - _hit_x()) / _scroll_speed


func _draw_feedback(canvas: Control, hit_x: float, _end_x: float) -> void:
	for string_index in _strings():
		if not _feedback.has(string_index): continue
		var feedback: Dictionary = _feedback[string_index]
		if feedback.get("chord_member", false): continue
		var age_usec := int(controller.clock_usec.call()) - int(feedback["visible_wall"])
		if age_usec < 0 or age_usec >= FEEDBACK_USEC: continue
		var grade := str(feedback["grade"])
		var timing := float(feedback.get("timing_ms", 0))
		var color := JudgmentText.grade_color(grade, timing)
		# Pop around one fixed anchor: text only, with no panel behind the grade.
		var font_size := 32
		var above_string := 42.0
		if not single_string and (_string_count() > 6 or notation_mode == "both"):
			var spacing := absf(_string_y(1) - _string_y(0))
			# Keep the grade readable even when the two scores squeeze the TAB lanes.
			var minimum_size := 26 if notation_mode == "both" else 12
			font_size = clampi(floori((spacing - _brick_height()) * 0.82), minimum_size, 32)
			if font_size < 32: above_string = spacing * 0.5
		_draw_judgment_caption(canvas, Vector2(hit_x + 38, _string_y(string_index) - above_string), grade, color, font_size, age_usec)


func _draw_judgment_caption(canvas: Control, origin: Vector2, grade: String, color: Color, font_size: int, age_usec: int) -> void:
	var caption := judgment_caption(grade)
	var width := _judgment_font.get_string_size(caption, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size).x
	canvas.draw_set_transform(origin + Vector2(width / 2, 0), 0, Vector2.ONE * feedback_scale(age_usec))
	var baseline := Vector2(-width / 2, font_size * 0.34375)
	JudgmentText.draw_text(canvas, _judgment_font, baseline, caption, font_size, color, judgment_style, width, judgment_contrast)
	canvas.draw_set_transform(Vector2.ZERO, 0, Vector2.ONE)


static func judgment_caption(grade: String) -> String:
	# Grade tokens stay English, including WRONG in the Chinese interface.
	return grade


static func feedback_scale(age_usec: int) -> float:
	if age_usec < 70000:
		var t := clampf(float(age_usec) / 70000.0, 0, 1)
		return lerpf(0.55, 1.18, 1.0 - pow(1.0 - t, 3))
	if age_usec < 140000:
		var t := float(age_usec - 70000) / 70000.0
		return lerpf(1.18, 1.0, t * (2.0 - t))
	return 1.0


func _draw_legato_impacts(canvas: Control, board: bool) -> void:
	if controller == null or not controller.follow_active: return
	var wall := int(controller.clock_usec.call())
	for index: int in _feedback:
		var hit: Dictionary = _feedback[index]
		var kind: String = hit.get("gesture", "")
		if kind.is_empty() or not _visible_string(index): continue
		var age := wall - int(hit.visible_wall)
		if age < 0 or age >= LegatoImpact.REBOUND_USEC: continue
		var extent := Vector2(_brick_height() * 1.15, _brick_height())
		var center := Vector2(_hit_x() + extent.x * 0.35, _string_y(index))
		var body_visible := _bricks.has(hit.id) and _time_x(int(hit.due_usec), controller.playhead_usec, _hit_x(), score_end_x()) + extent.x > _hit_x()
		if board:
			var marker := fret_marker_layout(int(hit.fret), index)
			if not marker.visible: continue
			extent = Vector2.ONE * float(marker.radius) * 2.0
			center = marker.center
			body_visible = _board_tiles.has(Vector2i(index, int(hit.fret)))
		if kind == "hammer_on":
			LegatoImpact.draw_shatter(canvas, center, extent, _string_color(index), age)
		else:
			LegatoImpact.draw_rebound(canvas, center, extent, _string_color(index), age, not body_visible)


func _draw_hit_flashes(canvas: Control, hit_x: float) -> void:
	for string_index in _strings():
		if not _feedback.has(string_index): continue
		var feedback: Dictionary = _feedback[string_index]
		var grade := str(feedback["grade"])
		if grade in ["MISS", "WRONG"]: continue
		var age_usec := int(controller.clock_usec.call()) - int(feedback["visible_wall"])
		if age_usec < 0 or age_usec >= HIT_FLASH_USEC: continue
		var progress := float(age_usec) / HIT_FLASH_USEC
		var strength := 1.0 - progress
		var contact: Dictionary = _line_contacts.get(feedback.get("id", -1), {})
		var point: Vector2 = contact.get("point", Vector2(hit_x, _string_y(string_index)))
		var color := JudgmentText.grade_color(grade, float(feedback.get("timing_ms", 0)))
		canvas.draw_circle(point, 12, Color(color, strength * 0.14))
		canvas.draw_circle(point, 4, Color(1, 1, 1, strength))


func _box(color: Color) -> StyleBoxFlat:
	if _boxes.has(color):
		return _boxes[color]
	var box := StyleBoxFlat.new()
	box.bg_color = color
	box.set_corner_radius_all(4)
	_boxes[color] = box
	return box
