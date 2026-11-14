extends VBoxContainer
## The scroll position is the reading position for both gestures and page turns.

const ZOOM_STEPS := [0.75, 1.0, 1.25, 1.5, 2.0, 2.5, 3.0, 4.0]
var _zoom_factor := 1.0
var _pending_offset := Vector2.INF

@onready var _scroll: ScrollContainer = %Scroll

func _ready() -> void:
	%Previous.pressed.connect(_turn_page.bind(-1))
	%Next.pressed.connect(_turn_page.bind(1))
	%Smaller.pressed.connect(_step_zoom.bind(-1))
	%Larger.pressed.connect(_step_zoom.bind(1))
	_scroll.resized.connect(_resize_paper, CONNECT_DEFERRED)
	_scroll.sort_children.connect(_after_layout, CONNECT_DEFERRED)
	_scroll.gui_input.connect(_on_scroll_input)
	_scroll.get_v_scroll_bar().value_changed.connect(_update_reading_position.unbind(1))
	_resize_paper()
	_refresh_controls()
	refresh_translation()


func _notification(what: int) -> void:
	if what == NOTIFICATION_TRANSLATION_CHANGED and is_node_ready():
		refresh_translation()


func refresh_translation() -> void:
	%Previous.tooltip_text = tr("上一页")
	%Next.tooltip_text = tr("下一页")
	%Smaller.tooltip_text = tr("缩小乐谱")
	%Larger.tooltip_text = tr("放大乐谱")
	%Zoom.tooltip_text = tr("双指捏合缩放，双指滑动浏览")
	%Empty.text = tr("此轨道没有可预览的乐谱")


func set_score(song: Dictionary, track: Dictionary) -> void:
	var bars: Array = track.get("score_bars", [])
	var changed := not is_same(bars, %Paper.bars)
	%Paper.set_track(song, track, changed)
	if changed:
		_pending_offset = Vector2.INF
		_scroll.scroll_horizontal = 0
		_scroll.scroll_vertical = 0
	_resize_paper()
	_refresh_controls()


func _resize_paper(anchor := Vector2.ZERO) -> void:
	var width := _scroll.size.x - _scroll.get_v_scroll_bar().get_combined_minimum_size().x
	var paper_scale: float = width * _zoom_factor / %Paper.PAGE_WIDTH
	if paper_scale <= 0 or is_equal_approx(paper_scale, %Paper.sheet_scale): return
	var offset := _pending_offset
	if offset == Vector2.INF: offset = Vector2(_scroll.scroll_horizontal, _scroll.scroll_vertical)
	_pending_offset = (offset + anchor) * (paper_scale / %Paper.sheet_scale) - anchor
	%Paper.set_zoom(paper_scale)


func _after_layout() -> void:
	# Scroll limits reflect the new document size only after the container lays out.
	if _pending_offset != Vector2.INF and is_equal_approx(_scroll.get_v_scroll_bar().max_value, %Paper.custom_minimum_size.y):
		var target := _pending_offset
		_pending_offset = Vector2.INF
		_scroll.scroll_horizontal = roundi(target.x)
		_scroll.scroll_vertical = roundi(target.y)
	_update_reading_position()


func _current_page() -> int:
	var bar := _scroll.get_v_scroll_bar()
	if bar.value > 0 and bar.value >= bar.max_value - bar.page - 1.0:
		return %Paper.pages.size() - 1
	return %Paper.page_at(bar.value + 0.5)


func _update_reading_position() -> void:
	var count: int = %Paper.pages.size()
	var page := _current_page()
	var bar := _scroll.get_v_scroll_bar()
	%Paper.set_visible_region(bar.value, _scroll.size.y)
	%Page.text = "%d / %d" % [mini(count, page + 1), count]
	%Previous.disabled = page <= 0
	%Next.disabled = page + 1 >= count


func _turn_page(by: int) -> void:
	var target := clampi(_current_page() + by, 0, %Paper.pages.size() - 1)
	_scroll.scroll_vertical = ceili(%Paper.page_top(target))


func _step_zoom(by: int) -> void:
	var steps := ZOOM_STEPS.duplicate()
	if by < 0: steps.reverse()
	for step: float in steps:
		if (step - _zoom_factor) * by > 0.0:
			_set_zoom(step, _scroll.size * 0.5)
			return


func _set_zoom(value: float, anchor: Vector2) -> void:
	_zoom_factor = clampf(value, ZOOM_STEPS.front(), ZOOM_STEPS.back())
	_resize_paper(anchor)
	_refresh_controls()


func _refresh_controls() -> void:
	var has_pages: bool = not %Paper.pages.is_empty()
	%Empty.visible = not has_pages
	%Toolbar.visible = has_pages
	_scroll.visible = has_pages
	%Zoom.text = "%d%%" % roundi(_zoom_factor * 100)
	%Smaller.disabled = is_equal_approx(_zoom_factor, ZOOM_STEPS.front())
	%Larger.disabled = is_equal_approx(_zoom_factor, ZOOM_STEPS.back())
	_update_reading_position()


func _on_scroll_input(event: InputEvent) -> void:
	if event is InputEventMagnifyGesture:
		_set_zoom(_zoom_factor * event.factor, event.position)
		_scroll.accept_event()
	elif event is InputEventMouseMotion and event.button_mask & (MOUSE_BUTTON_MASK_LEFT | MOUSE_BUTTON_MASK_MIDDLE):
		_scroll.scroll_horizontal -= roundi(event.relative.x)
		_scroll.scroll_vertical -= roundi(event.relative.y)
		_scroll.accept_event()
	# Native ScrollContainer handles two-finger pan, momentum and wheel scrolling.
