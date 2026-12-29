extends ColorRect

signal closed
signal configure(settings: Array[Dictionary], lane: int)

const KEYS := {KEY_W:"jump", KEY_UP:"jump", KEY_S:"drop", KEY_DOWN:"drop",
	KEY_J:"light", KEY_K:"heavy", KEY_H:"heal", KEY_U:"parry",
	KEY_I:"flurry", KEY_L:"dodge", KEY_O:"slam"}

@onready var arena = $Stage/Arena
@onready var slider: HSlider = $Stage/Gate
var _last_sample := 0.0
var _learning := false


func _ready() -> void:
	resized.connect(_fit)
	_fit()
	$Stage/Exit.pressed.connect(closed.emit)
	$Stage/Pause.pressed.connect(_pause)
	$Stage/Retry.pressed.connect(_retry)
	slider.value_changed.connect(_adjust)
	capture(false)


func _fit() -> void:
	var ratio := minf(size.x / 1400, size.y / 840)
	$Stage.scale = Vector2.ONE * ratio
	$Stage.position = (size - $Stage.size * ratio) / 2


func capture(active: bool) -> void:
	arena.pad.release()
	arena.slam_state = arena.Slam.IDLE
	arena.source = "vault.quiet" if active else "vault.keys"
	_learning = false
	arena.queue_redraw()
	slider.editable = false
	if active: _configure(0)


func _configure(lane: int) -> void:
	var settings: Array[Dictionary] = [{"gate_db":arena.pad.gate, "automatic":false, "margin_db":10.0}]
	configure.emit(settings, lane)


func _adjust(db: float) -> void:
	arena.pad.gate = db
	arena.queue_redraw()
	arena.pad.release()
	_configure(-1)


func observe(gate: Dictionary) -> void:
	if arena.source != "vault.quiet" or gate.get("automatic", true): return
	if gate.get("calibrating", false):
		_learning = true
	elif _learning and gate.get("noise_floor_measured", false):
		arena.pad.gate = float(gate.effective_db)
		slider.set_value_no_signal(arena.pad.gate)
		slider.editable = true
		arena.source = ""
		arena.queue_redraw()


func pitch(p: Dictionary) -> void:
	if arena.source != "" or arena.frozen or arena.result != "": return
	_last_sample = Time.get_ticks_usec() / 1e6
	var sample_time := float(p.get("sample_host_seconds", _last_sample))
	var action: String = arena.pad.read(p, sample_time)
	if action != "": arena.act(action)


func _process(_delta: float) -> void:
	var stale := Time.get_ticks_usec() / 1e6 - _last_sample
	if stale > 0.12: arena.pad.release()


func _retry() -> void:
	arena.reset()
	slider.hide()
	$Stage/Pause.text = "Ⅱ"


func _pause() -> void:
	if arena.result != "": return
	arena.frozen = not arena.frozen
	slider.visible = arena.frozen
	arena.queue_redraw()
	arena.pad.release()
	arena.slam_state = arena.Slam.IDLE
	$Stage/Pause.text = "▶" if arena.frozen else "Ⅱ"


func handle(event: InputEventKey) -> void:
	if event.keycode in [KEY_ESCAPE, KEY_SPACE]: _pause()
	elif event.keycode == KEY_R: _retry()
	elif event.keycode == KEY_Q: closed.emit()
	elif KEYS.has(event.keycode): arena.act(KEYS[event.keycode])
