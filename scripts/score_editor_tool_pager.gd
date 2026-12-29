extends Control
## Adjacent tool rows keep their height. When one overflows, page between
## complete tools, keeping a field and its label on the same page.

@export var strip: ScrollContainer

var _inset: Vector2i
var _side: int
var _gap: int
var _page_offset := -1

@onready var _row := get_parent() as MarginContainer
@onready var _content: HBoxContainer = strip.get_child(0)
@onready var _spacing := _content.get_theme_constant("separation")
@onready var _left: Button = $Left
@onready var _right: Button = $Right


func _ready() -> void:
	_inset = Vector2i(_row.get_theme_constant("margin_left"), _row.get_theme_constant("margin_right"))
	_side = roundi(_right.offset_right)
	_gap = roundi(_right.offset_left)
	_left.pressed.connect(_page.bind(-1))
	_right.pressed.connect(_page.bind(1))
	_row.resized.connect(_layout, CONNECT_DEFERRED)
	_content.minimum_size_changed.connect(_layout, CONNECT_DEFERRED)
	strip.sort_children.connect(_apply_page_offset, CONNECT_DEFERRED)
	strip.get_h_scroll_bar().changed.connect(_refresh_edges)
	strip.get_h_scroll_bar().value_changed.connect(_refresh_edges.unbind(1))
	_layout.call_deferred()
	_translate()


func _notification(what: int) -> void:
	if what == NOTIFICATION_TRANSLATION_CHANGED and is_node_ready(): _translate()


func _translate() -> void:
	_left.accessibility_name = tr("editor.tools.scroll_left")
	_right.accessibility_name = tr("editor.tools.scroll_right")
	_left.tooltip_text = _left.accessibility_name
	_right.tooltip_text = _right.accessibility_name


func _layout() -> void:
	var room := _row.size.x - _inset.x - _inset.y
	if room > 0 and _fit_spacing(room): return
	visible = room > 0.0 and _content.get_combined_minimum_size().x > room
	if visible:
		_page(0)
	else:
		_page_offset = -1
		_set_margins(0, 0)
		strip.scroll_horizontal = 0


## A label can overflow the row by just a few pixels in another language.
## Borrow space from the gaps before putting a single tool on the next page.
func _fit_spacing(room: float) -> bool:
	var gaps := -1
	for child: Control in _content.get_children():
		if child.visible: gaps += 1
	if gaps <= 0: return false
	var current := _content.get_theme_constant("separation")
	var extra := room - _content.get_combined_minimum_size().x
	var fit := current + floori(extra / gaps)
	var spacing := fit if fit >= 3 and fit < _spacing else _spacing
	if current == spacing: return false
	_content.add_theme_constant_override("separation", spacing)
	# minimum_size_changed schedules _layout once the new widths are known.
	return true


func _set_margins(side: int, extra: int) -> void:
	_row.add_theme_constant_override("margin_left", _inset.x + side)
	_row.add_theme_constant_override("margin_right", _inset.y + side + extra)
	# Leave the arrow at the edge of the row, even on a short last page.
	_right.offset_left = _gap + extra
	_right.offset_right = _side + extra


func _refresh_edges() -> void:
	var bar := strip.get_h_scroll_bar()
	_left.disabled = bar.value <= 0.0
	_right.disabled = bar.value + bar.page >= bar.max_value


func _apply_page_offset() -> void:
	if _page_offset < 0: return
	strip.scroll_horizontal = _page_offset
	_page_offset = -1


func _page(direction: int) -> void:
	var room := floori(_row.size.x) - _inset.x - _inset.y - 2 * _side
	var groups: Array[Vector2i] = []
	var begin := -1
	for child: Control in _content.get_children():
		if not child.visible: continue
		if begin < 0: begin = roundi(child.position.x)
		if child is Label or child is VSeparator: continue
		groups.append(Vector2i(begin, roundi(child.position.x + child.size.x)))
		begin = -1
	if groups.is_empty() or room <= 0: return
	# Preserve some context on the next page. Fit the last page from the
	# right so a small overflow never leaves an almost empty strip.
	var target := strip.scroll_horizontal + direction * roundi(room * 0.8)
	var first := 0
	while first + 1 < groups.size() and groups[first].x < target and groups[-1].y - groups[first].x > room:
		if direction > 0 and groups[first].y > strip.scroll_horizontal + room: break
		first += 1
	if direction < 0 and first > 0 and groups[first].x >= strip.scroll_horizontal:
		first -= 1
	var last := first
	while last + 1 < groups.size() and groups[last + 1].y - groups[first].x <= room:
		last += 1
	# Godot clamps the scroll position to the *old* page until the container
	# sorts its children. A shorter last page needs its new maximum first.
	_page_offset = groups[first].x
	_set_margins(_side, maxi(0, room - (groups[last].y - groups[first].x)))
	strip.queue_sort()
