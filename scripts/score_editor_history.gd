extends RefCounted
## One stack per draft track or per opened source document. The editor checks
## whether the pending edit can be applied before advancing the stack.

class Stack:
	const LIMIT := 32
	var _undo: Array[Dictionary] = []
	var _redo: Array[Dictionary] = []

	func clear() -> void:
		_undo.clear()
		_redo.clear()

	func undo_count() -> int:
		return _undo.size()

	func redo_count() -> int:
		return _redo.size()

	func record(action: Dictionary) -> void:
		_undo.append(action)
		if _undo.size() > LIMIT: _undo.pop_front()
		_redo.clear()

	func record_name(before: String, after: String, typing: bool) -> void:
		if typing and not _undo.is_empty() and _undo[-1].has("track_name"):
			_undo[-1].after = after
			_redo.clear()
		else:
			record({"track_name": true, "before": before, "after": after})

	func _actions(redo: bool) -> Array[Dictionary]:
		return _redo if redo else _undo

	func peek(redo: bool) -> Dictionary:
		var actions := _actions(redo)
		return {} if actions.is_empty() else actions[-1]

	func advance(redo: bool) -> void:
		_actions(not redo).append(_actions(redo).pop_back())

	# Undoing a copy and redoing a deletion both remove the active track.
	# Carry its remaining history on the action until the track returns.
	func detach(redo: bool) -> Dictionary:
		var action: Dictionary = _actions(redo).pop_back()
		action.detached_history = self
		return action

	func receive(action: Dictionary, redo: bool) -> void:
		_actions(not redo).append(action)

	func restore(redo: bool) -> Stack:
		var action: Dictionary = _actions(redo).pop_back()
		var restored: Stack = action.detached_history
		action.erase("detached_history")
		restored.receive(action, redo)
		return restored


static func record_measure(tracks: Array[Stack], before: Dictionary, after: Dictionary) -> void:
	var action := {"measure_before": before, "measure_after": after}
	for history in tracks:
		history.record(action)


static func advance_measure(tracks: Array[Stack], action: Dictionary, redo: bool) -> bool:
	# A later edit on any track must be undone first. Check all stacks before
	# moving even one, since note indices depend on the shared measure layout.
	for history in tracks:
		if not is_same(history.peek(redo), action): return false
	for history in tracks:
		history.advance(redo)
	return true
