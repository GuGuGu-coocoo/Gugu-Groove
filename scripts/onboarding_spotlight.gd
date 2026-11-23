extends Control
## A visual cue around the live control. Input still goes to the real page.

var _target: Control
var _local_region: Callable
var _bounds := Rect2()
var _edge := StyleBoxFlat.new()
var _halo := StyleBoxFlat.new()


func _ready() -> void:
	for frame: StyleBoxFlat in [_edge, _halo]:
		frame.draw_center = false
		frame.set_corner_radius_all(9)
	_edge.set_border_width_all(2)
	_halo.set_border_width_all(4)
	visibility_changed.connect(_update_visibility)
	_update_visibility()


func present(target: Control, accent: Color, local_region := Callable()) -> void:
	_target = target
	_local_region = local_region
	_edge.border_color = Color(accent, 0.98)
	_halo.border_color = Color(accent, 0.25)
	_update_visibility()


func _update_visibility() -> void:
	set_process(is_visible_in_tree() and is_instance_valid(_target))
	_bounds = _visible_bounds() if is_processing() else Rect2()
	queue_redraw()


func _process(_delta: float) -> void:
	var bounds := _visible_bounds()
	if bounds == _bounds: return
	_bounds = bounds
	queue_redraw()


func _visible_bounds() -> Rect2:
	if not is_instance_valid(_target) or not _target.is_visible_in_tree(): return Rect2()
	var bounds := _target.get_global_rect()
	if _local_region.is_valid():
		var region: Rect2 = _local_region.call()
		bounds = _target.get_global_transform() * region
	var clipped := bounds.grow(7.0)
	var parent := _target.get_parent_control()
	while parent != null:
		if parent.clip_contents or parent is ScrollContainer:
			clipped = clipped.intersection(parent.get_global_rect())
		parent = parent.get_parent_control()
	return get_global_transform().affine_inverse() * clipped if clipped.has_area() else Rect2()


func _draw() -> void:
	if not _bounds.has_area(): return
	draw_style_box(_halo, _bounds)
	draw_style_box(_edge, _bounds.grow(-2.0))
