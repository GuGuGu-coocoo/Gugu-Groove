extends Node2D
## One foreground animation for the current interaction. The Control's rect,
## anchors, focus and mouse hit area stay unchanged while its artwork moves.

const PRESS_SECONDS := 0.055
const RELEASE_SECONDS := 0.17
const RIPPLE_SECONDS := 0.21

var _button: BaseButton
var _held := false
var _elapsed := 0.0
var _depth := 0.0
var _ripple_age := RIPPLE_SECONDS
var _center := Vector2.ZERO
var _start_radius := 0.0
var _radius := 0.0
var _accent := Color.WHITE


func _ready() -> void:
	z_index = 100
	set_process(false)
	get_tree().node_added.connect(_watch)
	get_window().focus_exited.connect(_reset)


func _watch(node: Node) -> void:
	if not (node is Button or node is TextureButton or node is TabBar): return
	if not get_parent().is_ancestor_of(node): return
	if node is TabBar:
		var clicked := _tab_clicked.bind(node)
		if not node.tab_clicked.is_connected(clicked): node.tab_clicked.connect(clicked)
		return
	var button := node as BaseButton
	var down := _press.bind(button)
	if button.button_down.is_connected(down): return
	button.button_down.connect(down)
	button.button_up.connect(_release.bind(button))


func _press(button: BaseButton) -> void:
	if button.disabled or not button.is_visible_in_tree(): return
	_reset()
	_button = button
	_elapsed = 0.0
	_held = true
	# Even a quick tap gets a visible first frame.
	_paint(0.58)
	set_process(true)


func _release(button: BaseButton) -> void:
	if _button != button or not _held: return
	_held = false


func confirm(button: BaseButton, from_string := false) -> void:
	if button.disabled or not button.is_visible_in_tree(): return
	if from_string:
		_press(button)
		_release(button)
	elif _button != button: return
	if not (button.has_meta("menu_string") or button.has_meta("library_row") or from_string): return
	var at := button.size * 0.5
	var radius := clampf(button.size.y * 0.45, 18.0, 34.0)
	var badge := button.get_node_or_null("StringBadge") as Control
	if badge == null and from_string: badge = button.get_node_or_null("ModeString") as Control
	if not from_string and button.is_hovered():
		var pointer := button.get_local_mouse_position()
		if Rect2(Vector2.ZERO, button.size).has_point(pointer): at = pointer
	elif badge != null and badge.visible:
		# A shortcut already has a ring. Let its edge expand without covering the numeral.
		_ripple(button, badge.get_rect().get_center(), badge.size.y * 0.86, badge.size.y * 0.49)
		return
	_ripple(button, at, radius)


func _tab_clicked(index: int, tabs: TabBar) -> void:
	if index not in range(tabs.tab_count) or tabs.is_tab_disabled(index): return
	var area := tabs.get_tab_rect(index)
	var at := tabs.get_local_mouse_position()
	_ripple(tabs, at if area.has_point(at) else area.get_center(), 17.0)


func _ripple(control: Control, at: Vector2, radius: float, start_radius := 4.0) -> void:
	if control.get_viewport() != get_viewport(): return
	_center = to_local(control.get_global_transform() * at)
	_accent = control.get_theme_color("caret_color", "LineEdit")
	_start_radius = start_radius
	_radius = radius
	_ripple_age = 0.0
	queue_redraw()
	set_process(true)


func _paint(depth: float) -> void:
	_depth = depth
	var size := _button.size
	var compact := _button is CheckBox or _button is CheckButton or _button is OptionButton or _button is MenuButton
	var amount := 0.014 if compact else 0.042
	var shrink := minf(amount, 16.0 / maxf(size.x, 1.0)) * depth
	var travel := clampf(size.y * 0.042, 1.0, 3.0) * depth
	var origin := size * (0.5 * shrink) + Vector2.DOWN * travel
	var local := Transform2D(0.0, Vector2.ONE * (1.0 - shrink), 0.0, origin)
	RenderingServer.canvas_item_set_transform(_button.get_canvas_item(), _button.get_transform() * local)
	# Rehearsal home plates are drawn by the menu behind their Button nodes.
	var parent := _button.get_parent()
	if parent != null and parent.has_method("set_home_press"): parent.set_home_press(_button, local)


func _reset() -> void:
	if is_instance_valid(_button): _paint(0.0)
	_button = null
	_held = false


func _process(delta: float) -> void:
	if _ripple_age < RIPPLE_SECONDS:
		_ripple_age += minf(delta, 1.0 / 30.0) if _ripple_age == 0.0 else delta
		queue_redraw()
	if not is_instance_valid(_button) or _button.disabled or not _button.is_visible_in_tree():
		_reset()
	elif _elapsed < PRESS_SECONDS:
		# Finish the visual stroke even on a down/up pair in the same frame.
		# The action itself has already run. Stop repainting while held.
		_elapsed = minf(_elapsed + delta, PRESS_SECONDS)
		var t := _elapsed / PRESS_SECONDS
		_paint(1.0 - 0.42 * (1.0 - t) * (1.0 - t))
		# Popup buttons may transfer mouse capture before button_up.
		if t >= 1.0 and _button.action_mode == BaseButton.ACTION_MODE_BUTTON_PRESS: _release(_button)
	elif not _held:
		_elapsed += delta
		var release_time := _elapsed - PRESS_SECONDS
		if release_time >= RELEASE_SECONDS:
			_reset()
		else:
			_paint(Tween.interpolate_value(1.0, -1.0, release_time, RELEASE_SECONDS,
				Tween.TRANS_BACK, Tween.EASE_OUT))
	if _button == null and _ripple_age >= RIPPLE_SECONDS: set_process(false)


func _draw() -> void:
	if _ripple_age >= RIPPLE_SECONDS: return
	var t := _ripple_age / RIPPLE_SECONDS
	var radius := lerpf(_radius, _start_radius, pow(1.0 - t, 2.4))
	var fade := (1.0 - t) * (1.0 - t)
	var edge := _accent.darkened(0.64) if _accent.get_luminance() > 0.4 else _accent.lightened(0.8)
	draw_circle(_center, radius, Color(_accent, 0.10 * fade), true, -1, true)
	draw_arc(_center, radius, 0.0, TAU, 48, Color(edge, 0.40 * fade), 4.2, true)
	draw_arc(_center, radius, 0.0, TAU, 48, Color(_accent, 0.96 * fade), 2.2 - t, true)
