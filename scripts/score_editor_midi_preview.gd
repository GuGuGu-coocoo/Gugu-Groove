extends Node
## Coalesces source-edit requests and decodes the newest snapshot off the UI thread.

signal prepared(track: Dictionary)

const DEBOUNCE_SECONDS := 0.12

var _delay := Timer.new()
var _pending: Callable
var _worker: Thread
var _generation := 0
var _decoding_generation := -1


func _ready() -> void:
	_delay.one_shot = true
	_delay.wait_time = DEBOUNCE_SECONDS
	_delay.timeout.connect(_decode_pending)
	add_child(_delay)
	set_process(false)


func request(capture_job: Callable) -> void:
	_generation += 1
	_pending = capture_job
	_delay.start()


func cancel() -> void:
	_generation += 1
	_pending = Callable()
	_delay.stop()


func _decode_pending() -> void:
	if _worker != null or not _pending.is_valid(): return
	var work: Callable = _pending.call()
	_pending = Callable()
	if not work.is_valid():
		prepared.emit({})
		return
	_worker = Thread.new()
	if _worker.start(work, Thread.PRIORITY_LOW) != OK:
		_worker = null
		prepared.emit({})
		return
	_decoding_generation = _generation
	set_process(true)


func _process(_delta: float) -> void:
	if _worker.is_alive(): return
	var track: Dictionary = _worker.wait_to_finish()
	_worker = null
	set_process(false)
	if _decoding_generation == _generation: prepared.emit(track)
	if _pending.is_valid() and _delay.is_stopped(): _delay.start()


func _exit_tree() -> void:
	if _worker != null: _worker.wait_to_finish()
