class_name GuitarNoteNavigation
extends RefCounted
## Standard-tuning open-string pitches operate menus; scoring keeps its own input path.

const HINT := "1弦 上一个 · 2弦 下一个 · 3弦 确认 · 4弦 返回 · 5弦 减少 · 6弦 增加"
const HOLD_USEC := 200000
const MAX_EVENT_GAP_USEC := 100000
const OPEN_STRING_MIDI := {64: 1, 59: 2, 55: 3, 50: 4, 45: 5, 40: 6}
const MAX_ONSET_AGE_MS := 300.0
const MAX_CENTS := 35.0
const MENU_START_MARGIN_DB := 6.0
const EXIT_MIN_MARGIN_DB := 12.0
const EXIT_BELOW_MEAN_DB := 10.0
# First stable RMS per played attack, not an average over silence and tails.
# The two Spark capture paths have different input gains.
const PLAYING_MEAN_DBFS := {
	"Line (Spark MINI USB)": -20.01,
	"Spark MINI USB": -25.48,
	"AB13X USB Audio": -17.53,
	"MacBook Pro Microphone": -31.02,
}
const INTERFACE_MEAN_DBFS := -19.75
const UISelection = preload("res://scripts/ui_selection.gd")

## The home shortcut, relative to the first pitch.
## Keep only a matching suffix so a wrong note can start a new attempt.
class HomePhrase:
	const OFFSETS := [0, 2, 3, 5, 2, -2, 0]
	const WINDOW_USEC := 5000000
	var _notes: Array[int] = []
	var _times: Array[int] = []
	var _session := ""
	var last_key := ""

	func reset() -> void:
		_notes.clear()
		_times.clear()
		last_key = ""

	func advance(session: String, key: String, midi: int, time_usec: int) -> int:
		if session != _session:
			reset()
			_session = session
		if not _times.is_empty() and time_usec < _times.back(): return 0
		last_key = key
		_notes.append(midi)
		_times.append(time_usec)
		while time_usec - _times[0] > WINDOW_USEC or not _matches():
			_notes.pop_front()
			_times.pop_front()
		return _notes.size()

	func _matches() -> bool:
		for i in range(1, _notes.size()):
			if _notes[i] - _notes[0] != OFFSETS[i]: return false
		return true


var _phrase := HomePhrase.new()
var _on_home_phrase: Callable
var enabled := true:
	set(value):
		if enabled and not value: _phrase.reset()
		if not value: _clear_hold()
		enabled = value
var direct_only := false
var input_device := ""
var clock_usec: Callable = Time.get_ticks_usec
var _root: Control
var _primary: Control
var _back: Callable
var _direct_actions: Dictionary = {}
var _sixth_string_exits := false
var _used_onsets: Dictionary = {}
var _onset_strings: Dictionary = {}
var _candidate_onsets: Dictionary = {}
var _candidate_class := -1
var _candidate_lane := -1
var _candidate_session := ""
var _hold_started_usec := -1
var _last_pitch_usec := -1
var _last_onset_key := ""


func configure(root_control: Control, primary_control: Control, back_action: Callable,
		direct_actions: Dictionary = {}, sixth_string_exits := false, on_home_phrase := Callable()) -> void:
	_root = root_control
	_primary = primary_control
	_back = back_action
	_direct_actions = direct_actions.duplicate()
	_sixth_string_exits = sixth_string_exits
	_on_home_phrase = on_home_phrase
	_phrase.reset()
	_clear_hold()
	var controls := _controls()
	if not controls.is_empty() and _focused(controls) == null:
		_focus(controls[0])


func handle_pitch(lane: int, pitch: Dictionary, selected_lane: int) -> void:
	# A late confirmation updates one historical attack, not the current
	# sounding note or the user's continuous menu hold.
	if bool(pitch.get("attack_revision_only", false)): return
	if lane != selected_lane:
		return
	var now := int(clock_usec.call())
	var onset_id := int(pitch.get("onset_id", 0))
	var session := str(pitch.get("session_id", ""))
	var key := "%s/%d/%d" % [session, lane, onset_id]
	if onset_id > 0: _last_onset_key = key
	if not enabled or not is_instance_valid(_root) or not _root.is_visible_in_tree():
		# Playing or tuning may produce valid attacks, but their sustained tail
		# must not become a menu command after returning to an enabled page.
		if onset_id > 0: _consume_onset(key)
		_clear_hold()
		return
	var gate: Dictionary = pitch.get("noise_gate", {})
	if not bool(gate.get("gate_open", false)) or bool(gate.get("calibrating", false)) or not bool(pitch.get("pitch_stable", false)) or not bool(pitch.get("recognition_measured", false)):
		_clear_hold()
		return
	var midi := int(pitch.get("midi", -1))
	if midi < 0 or midi > 127 or onset_id <= 0:
		_clear_hold()
		return
	var cents := float(pitch.get("cents", 0))
	if not is_finite(cents) or absf(cents) > MAX_CENTS:
		_clear_hold()
		return
	if _used_onsets.has(key):
		return
	# Check fretted pitches too, before restricting navigation to open strings.
	if _on_home_phrase.is_valid() and _handle_home_phrase(pitch, gate, session, key, midi):
		return
	var string_number := int(OPEN_STRING_MIDI.get(midi, 0))
	if string_number == 0 or (direct_only and not _direct_actions.has(string_number)):
		_clear_hold()
		return
	if _onset_strings.has(key) and int(_onset_strings[key]) != string_number:
		# Harmonic/octave drift from one ringing attack cannot become another command.
		_consume_onset(key)
		_clear_hold()
		return
	_expire_hold(now)
	var margin := MENU_START_MARGIN_DB
	var minimum_db := -INF
	# Check loudness only when starting. Decay during the hold is normal.
	if string_number == 6 and _sixth_string_exits:
		margin = EXIT_MIN_MARGIN_DB
		minimum_db = float(PLAYING_MEAN_DBFS.get(input_device, INTERFACE_MEAN_DBFS)) - EXIT_BELOW_MEAN_DB
		if not _candidate_onsets.has(key): _clear_hold()
		if not _matches_single_attack(pitch, midi):
			_clear_hold()
			return
	var high_string := string_number == 1 or string_number == 2
	if high_string and absf(cents) <= 15.0 and onset_age_ms(pitch) <= 100.0 \
			and float(pitch.get("clarity", 0.0)) >= 0.90 and _matches_single_attack(pitch, midi):
		margin -= 2.0
	if _candidate_class != string_number or _candidate_lane != lane or _candidate_session != session:
		if not _can_start(pitch, gate, margin, minimum_db):
			# A high string can cross the opening threshold after its first frame.
			if not high_string or onset_age_ms(pitch) > 100.0: _consume_onset(key)
			_clear_hold()
			return
		_clear_hold()
		_candidate_class = string_number
		_candidate_lane = lane
		_candidate_session = session
		_hold_started_usec = now
	elif not _candidate_onsets.has(key) and not _can_start(pitch, gate, margin, minimum_db):
		_consume_onset(key)
		return
	_onset_strings[key] = string_number
	if _onset_strings.size() > 512: _onset_strings.erase(_onset_strings.keys()[0])
	_last_pitch_usec = now
	_candidate_onsets[key] = true
	if now - _hold_started_usec < HOLD_USEC:
		return
	force_release()
	invoke_note(string_number)


func _handle_home_phrase(pitch: Dictionary, gate: Dictionary, session: String, key: String, midi: int) -> bool:
	if key == _phrase.last_key or not _can_start(pitch, gate, MENU_START_MARGIN_DB, -INF):
		return false
	var onset := float(pitch.get("onset_host_seconds", 0.0))
	if onset <= 0: onset = float(pitch.get("onset_available_host_seconds", 0.0))
	var previous := _phrase.last_key
	var count := _phrase.advance(session, key, midi, roundi(onset * 1000000.0))
	if count < 2: return false
	# Neither an open string inside the phrase nor its tail may issue a command.
	_clear_hold()
	_consume_onset(previous)
	_consume_onset(key)
	if count == HomePhrase.OFFSETS.size():
		_phrase.reset()
		_on_home_phrase.call()
	return true


func force_release() -> void:
	# End the current gesture across mouse/page/state changes. A different,
	# confirmed detector onset may begin immediately, without global silence.
	if not _last_onset_key.is_empty(): _consume_onset(_last_onset_key)
	for key: String in _candidate_onsets: _consume_onset(key)
	_phrase.reset()
	_clear_hold()


func require_release() -> void:
	force_release()


static func onset_age_ms(pitch: Dictionary) -> float:
	var sample_time := float(pitch.get("sample_host_seconds", 0))
	var onset_time := float(pitch.get("onset_host_seconds", 0))
	if sample_time > 0 and onset_time > 0:
		return (sample_time - onset_time) * 1000.0
	var decision_time := float(pitch.get("decision_host_seconds", 0))
	var available_time := float(pitch.get("onset_available_host_seconds", 0))
	return (decision_time - available_time) * 1000.0 if decision_time > 0 and available_time > 0 else INF


static func _matches_single_attack(pitch: Dictionary, midi: int) -> bool:
	if int(pitch.get("raw_midi", midi)) != midi: return false
	var attacks: Array = pitch.get("onset_notes", [])
	return attacks.is_empty() or (attacks.size() == 1 and int(attacks[0]) == midi)


static func _can_start(pitch: Dictionary, gate: Dictionary, margin_db: float, minimum_db: float) -> bool:
	var level := float(pitch.get("rms_db", -INF))
	var opening := float(gate.get("effective_db", INF))
	var age := onset_age_ms(pitch)
	return is_finite(level) and is_finite(opening) and level >= maxf(opening + margin_db, minimum_db) \
		and age >= 0 and age <= MAX_ONSET_AGE_MS


func hold_progress() -> float:
	_expire_hold(int(clock_usec.call()))
	if not enabled or _hold_started_usec < 0:
		return 0.0
	return clampf(float(_last_pitch_usec - _hold_started_usec) / HOLD_USEC, 0.0, 1.0)


func cooldown_remaining_ms() -> float:
	# Compatibility for callers from before timed menu cooldowns were removed.
	return 0.0


func candidate_note() -> String:
	_expire_hold(int(clock_usec.call()))
	return tr("%d弦") % _candidate_class if enabled and _candidate_class > 0 else ""


func _clear_hold() -> void:
	_candidate_class = -1
	_candidate_lane = -1
	_candidate_session = ""
	_hold_started_usec = -1
	_last_pitch_usec = -1
	_candidate_onsets.clear()


func _expire_hold(now: int) -> void:
	if _last_pitch_usec >= 0 and now - _last_pitch_usec > MAX_EVENT_GAP_USEC:
		_clear_hold()


func _consume_onset(key: String) -> void:
	_used_onsets[key] = true
	if _used_onsets.size() > 512:
		_used_onsets.erase(_used_onsets.keys()[0])


func invoke_note(string_number: int) -> void:
	if not is_instance_valid(_root) or not _root.is_visible_in_tree():
		return
	if direct_only and not _direct_actions.has(string_number): return
	if _direct_actions.has(string_number):
		var action: Callable = _direct_actions[string_number]
		if action.is_valid():
			action.call()
		return
	var controls := _controls()
	if string_number == 4:
		if _back.is_valid():
			_back.call()
		return
	if controls.is_empty():
		return
	var focused := _focused(controls)
	if focused == null:
		focused = controls[0]
		_focus(focused)
	match string_number:
		1: _move(controls, focused, -1)
		2: _move(controls, focused, 1)
		3: _activate(controls, focused)
		5: _adjust(focused, -1)
		6: _adjust(focused, 1)


func move_focus(direction: int) -> void:
	var controls := _controls()
	if controls.is_empty():
		return
	var focused := _focused(controls)
	if focused == null:
		_focus(controls[0])
	else:
		_move(controls, focused, clampi(direction, -1, 1))


func activate_focused() -> void:
	var controls := _controls()
	if controls.is_empty():
		return
	var focused := _focused(controls)
	if focused == null:
		focused = controls[0]
		_focus(focused)
	_activate(controls, focused)


func _controls() -> Array[Control]:
	var controls: Array[Control] = []
	if is_instance_valid(_root) and _root.is_inside_tree():
		_collect(_root, controls)
	return controls


func _collect(node: Node, controls: Array[Control]) -> void:
	if bool(node.get_meta("note_navigation_skip", false)):
		return
	if node is Control and not node.is_visible_in_tree():
		return
	if node is SpinBox:
		if node.editable:
			node.focus_mode = Control.FOCUS_ALL
			controls.append(node)
		# The internal LineEdit and step buttons belong to this single setting.
		return
	if node is Button and not node.disabled:
		node.focus_mode = Control.FOCUS_ALL
		controls.append(node)
	for child in node.get_children():
		_collect(child, controls)


func _focused(controls: Array[Control]) -> Control:
	var owner := _root.get_viewport().gui_get_focus_owner()
	for control in controls:
		if owner == control or (owner != null and control is SpinBox and control.is_ancestor_of(owner)):
			return control
	return null


func _focus(control: Control) -> void:
	if control is SpinBox:
		UISelection.focus(control.get_line_edit())
	else:
		UISelection.focus(control)
	var ancestor := control.get_parent()
	while ancestor != null:
		if ancestor is ScrollContainer:
			ancestor.ensure_control_visible(control)
		ancestor = ancestor.get_parent()


func _move(controls: Array[Control], focused: Control, direction: int) -> void:
	_focus(controls[posmod(controls.find(focused) + direction, controls.size())])


func _activate(controls: Array[Control], focused: Control) -> void:
	if focused is OptionButton or focused is SpinBox:
		_move(controls, focused, 1)
	elif focused is Button:
		if focused.toggle_mode:
			focused.button_pressed = not focused.button_pressed
		focused.pressed.emit()


func _adjust(focused: Control, direction: int) -> void:
	if focused is SpinBox:
		focused.value += focused.step * direction
	elif focused is OptionButton:
		var count: int = focused.item_count
		if count == 0:
			return
		var index: int = focused.selected
		if index < 0:
			index = -1 if direction > 0 else 0
		for _attempt in range(count):
			index = posmod(index + direction, count)
			if not focused.is_item_disabled(index) and not focused.is_item_separator(index):
				if index != focused.selected:
					focused.select(index)
					focused.item_selected.emit(index)
				return
