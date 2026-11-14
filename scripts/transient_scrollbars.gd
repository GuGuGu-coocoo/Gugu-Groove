extends Node
## Install before building the UI. Only a scrollbar's paint fades; its native
## geometry, pointer hit target and scrolling behavior remain available.
const IDLE_SECONDS := 0.60
const FADE_SECONDS := 0.20

var _active: Dictionary[ScrollBar, float] = {}
var _held: ScrollBar


func _ready() -> void:
	set_process(false)
	get_tree().node_added.connect(_watch)


func _watch(node: Node) -> void:
	if not node is ScrollBar or not get_parent().is_ancestor_of(node): return
	var bar := node as ScrollBar
	var on_move := _reveal.bind(bar).unbind(1)
	if bar.value_changed.is_connected(on_move): return
	bar.self_modulate.a = 0.0
	bar.value_changed.connect(on_move)
	bar.gui_input.connect(_bar_input.bind(bar))
	bar.tree_exiting.connect(_clear.bind(bar))


func _bar_input(event: InputEvent, bar: ScrollBar) -> void:
	var primary_click: bool = event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT
	if not primary_click and not event is InputEventScreenTouch: return
	if event.is_pressed():
		_held = bar
	elif _held == bar:
		_held = null
	_reveal(bar)


func _reveal(bar: ScrollBar) -> void:
	if not bar.is_visible_in_tree() or bar.max_value - bar.min_value <= bar.page: return
	bar.self_modulate.a = 1.0
	_active[bar] = 0.0
	set_process(true)


func _clear(bar: ScrollBar) -> void:
	if _held == bar: _held = null
	_active.erase(bar)
	bar.self_modulate.a = 0.0


func _process(delta: float) -> void:
	for bar: ScrollBar in _active.keys():
		if not bar.is_visible_in_tree():
			_clear(bar)
		elif _held != bar:
			var idle := _active[bar] + delta
			if idle >= IDLE_SECONDS + FADE_SECONDS:
				_clear(bar)
			else:
				_active[bar] = idle
				if idle > IDLE_SECONDS:
					bar.self_modulate.a = 1.0 - (idle - IDLE_SECONDS) / FADE_SECONDS
	set_process(not _active.is_empty())
