class_name GuitarEffectsChain
extends RefCounted
## Current monitoring sound and explicitly saved presets. Neither touches player saves.

signal changed
signal editor_changed(node_id: String, parameter: String)
signal presets_changed

const VERSION := 2
const MAX_PEDALS := 13 # Two fixed stages occupy the rest of the native 15-node chain.
const V1_MAX_PEDALS := 12
const MAX_FILE_BYTES := 1024 * 1024
const MAX_MODIFIED_MS := 253_402_300_799_999 # End of year 9999 UTC.
const PEDAL_TYPES := ["gate", "volume", "compressor", "overdrive", "distortion", "fuzz", "delay", "reverb", "chorus", "chiptune", "denoise"]
const FIXED_TYPES := ["amp", "eq"]

var state: Dictionary
var current_preset_id := "builtin:clean"
var current_preset_name := "清音"
var dirty := false
var storage_error := ""
var _storage_path: String
var _users: Array[Dictionary] = []
var _builtins: Array[Dictionary] = []
var _saved_state: Dictionary = {}
static var _catalog: Dictionary = {}
var _denoise_captures: Dictionary = {} # Live requests, never noise profiles in presets.


func _init(storage_path := "user://effects_presets.json") -> void:
	_storage_path = storage_path
	_builtins = _make_builtins()
	_load_users()
	state = _builtins[0]["state"].duplicate(true)
	_saved_state = state.duplicate(true)


static func _parameter(key: String, title: String, minimum: float, maximum: float, step: float, initial: float, unit := "", hint := "") -> Dictionary:
	return {"name": key, "title": title, "min": minimum, "max": maximum, "step": step, "default": initial, "unit": unit, "hint": hint}


static func catalog() -> Dictionary:
	return _definitions().duplicate(true)


static func _definitions() -> Dictionary:
	if _catalog.is_empty(): _catalog = _build_catalog()
	return _catalog


static func definition(type: String) -> Dictionary:
	return _definitions().get(type, {}).duplicate(true)


static func _build_catalog() -> Dictionary:
	var adaptive := _parameter("adaptive", "自动跟踪底噪", 0, 1, 1, 0)
	adaptive["integer"] = true
	adaptive["internal"] = true # A checkbox in the inspector, not a physical knob.
	var cabinet := _parameter("cabinet", "箱体", 0, 2, 1, 1)
	cabinet["choices"] = ["关闭", "开放式", "封闭式"]
	var waveform := _parameter("waveform", "波形", 0, 2, 1, 0, "",
		"将吉他输入转换为芯片合成音色，可同时保留最多六个不同音高。\n选择 50% 方波、较细亮的 25% 方波或柔和的三角波。\n每个音独立合成；清晰琴声更利于分离和弦，较弱音和强泛音仍可能有歧义。")
	waveform["choices"] = ["方波 50%", "方波 25%", "三角波"]
	var octave := _parameter("octave", "八度", -1, 1, 1, 0, "",
		"改变合成音的音区。\n−1 比输入低一个八度，0 保持原音高，+1 高一个八度。")
	octave["integer"] = true
	return {
		"denoise": {"title": "降噪", "params": [
			_parameter("reduction_db", "降噪量", 0, 36, 1, 18, "dB",
				"降低噪声样本中识别出的频率成分，弹奏期间也会处理。\n数值越大，底噪越低，但过高可能损失细节。\n此踏板增加约 11 毫秒算法延迟；旁通可跳过。"),
			_parameter("sensitivity_db", "灵敏度", -12, 12, 0.5, 0, "dB",
				"调整采集噪声谱的判断门槛。\n调高会更积极降噪，也更容易影响轻音。\n调低更保守，保留较多原声细节。"),
			_parameter("protection", "音色保护", 0, 1, 0.01, 0.75, "",
				"保护拨弦开头和能够掩盖底噪的音乐成分。\n调高更偏向保留音色，可能留下较多噪声。\n调低会加强处理，但可能让声音不够自然。"), adaptive]},
		"gate": {"title": "噪声门", "params": [
			_parameter("threshold_db", "门限", -80, -6, 1, -55, "dB",
				"决定多响的声音能通过。\n调高（靠近 0 dB）能挡住更多底噪，轻拨也可能被挡住。\n调低能保留更轻的音，底噪也更容易通过。"),
			_parameter("attack_ms", "开启时间", 0.1, 30, 0.1, 2, "ms",
				"琴声超过门限后，决定开门有多快。\n时间短，拨弦开头更清楚。\n时间长，起音更柔和，也可能削弱快速拨弦的开头。"),
			_parameter("release_ms", "释放时间", 20, 500, 1, 120, "ms",
				"琴声降到门限以下后，决定关门有多快。\n时间短，停音干净，但尾音可能被截短。\n时间长，尾音更自然，底噪也会多留一会儿。") ]},
		"volume": {"title": "音量", "params": [_parameter("gain_db", "增益", -24, 12, 0.5, 0, "dB")]},
		"compressor": {"title": "压缩", "params": [
			_parameter("threshold_db", "阈值", -48, 0, 1, -18, "dB"),
			_parameter("ratio", "压缩比", 1, 10, 0.1, 4, ":1"),
			_parameter("attack_ms", "启动时间", 1, 50, 1, 10, "ms"),
			_parameter("release_ms", "释放时间", 20, 500, 1, 120, "ms"),
			_parameter("makeup_db", "补偿增益", 0, 18, 0.5, 0, "dB")]},
		"overdrive": {"title": "过载", "params": _drive_parameters(0.35, -6)},
		"distortion": {"title": "失真", "params": _drive_parameters(0.45, -9)},
		"fuzz": {"title": "法兹", "params": _drive_parameters(0.5, -12)},
		"delay": {"title": "延迟", "params": [
			_parameter("time_ms", "时间", 30, 1000, 1, 250, "ms"),
			_parameter("feedback", "反馈", 0, 0.85, 0.01, 0.25),
			_parameter("mix", "混合", 0, 1, 0.01, 0.2)]},
		"reverb": {"title": "混响", "params": [
			_parameter("room", "空间", 0, 1, 0.01, 0.5),
			_parameter("damp", "阻尼", 0, 1, 0.01, 0.5),
			_parameter("mix", "混合", 0, 1, 0.01, 0.15)]},
		"chorus": {"title": "合唱", "params": [
			_parameter("rate_hz", "速率", 0.1, 5, 0.1, 1.2, "Hz"),
			_parameter("depth_ms", "深度", 0, 10, 0.1, 4, "ms"),
			_parameter("mix", "混合", 0, 1, 0.01, 0.3)]},
		"chiptune": {"title": "8-bit 合成", "params": [waveform,
			octave,
			_parameter("mix", "混合", 0, 1, 0.01, 1, "",
				"调整原始琴声与芯片音的比例。\n0 只有原始琴声，1 只有芯片合成音。"),
			_parameter("level_db", "输出", -24, 6, 0.5, -6, "dB")]},
		"amp": {"title": "音箱设计", "params": [
			_parameter("gain_db", "前级增益", 0, 36, 0.5, 12, "dB"),
			_parameter("bass_db", "低音", -12, 12, 0.5, 0, "dB"),
			_parameter("mid_db", "中音", -12, 12, 0.5, 0, "dB"),
			_parameter("treble_db", "高音", -12, 12, 0.5, 0, "dB"),
			_parameter("master_db", "主音量", -24, 6, 0.5, -6, "dB"), cabinet]},
		"eq": {"title": "通道均衡", "params": [
			_parameter("low_db", "低频", -18, 18, 0.5, 0, "dB"),
			_parameter("mid_db", "中频", -18, 18, 0.5, 0, "dB"),
			_parameter("high_db", "高频", -18, 18, 0.5, 0, "dB"),
			_parameter("mid_hz", "中频频率", 200, 4000, 10, 1000, "Hz"),
			_parameter("highpass_hz", "低切", 20, 1000, 5, 20, "Hz"),
			_parameter("lowpass_hz", "高切", 2000, 20000, 100, 18000, "Hz")]}
	}


static func _drive_parameters(drive: float, level: float) -> Array:
	return [_parameter("drive", "驱动", 0, 1, 0.01, drive),
		_parameter("tone", "音色", 0, 1, 0.01, 0.5),
		_parameter("level_db", "输出", -24, 6, 0.5, level, "dB")]


static func _new_node(type: String, id: String, enabled := false) -> Dictionary:
	var params := {}
	for item: Dictionary in _definitions()[type]["params"]: params[item["name"]] = item["default"]
	return {"id": id, "type": type, "enabled": enabled, "params": params}


static func clean_state() -> Dictionary:
	return {"version": VERSION, "bypass": false, "pedals": [],
		"amp": _new_node("amp", "amp"), "eq": _new_node("eq", "eq")}


static func _make_builtins() -> Array[Dictionary]:
	var jazz := clean_state()
	jazz["amp"]["enabled"] = true
	jazz["amp"]["params"].merge({"gain_db": 8.0, "bass_db": 2.0, "mid_db": 1.0, "treble_db": -2.0}, true)
	var reverb := _new_node("reverb", "jazz-reverb", true)
	reverb["params"]["mix"] = 0.1
	jazz["pedals"] = [reverb]
	var crunch := clean_state()
	crunch["amp"]["enabled"] = true
	crunch["amp"]["params"]["gain_db"] = 6.0
	crunch["pedals"] = [_new_node("overdrive", "crunch-overdrive", true)]
	return [{"id": "builtin:clean", "name": "清音", "builtin": true, "state": clean_state()},
		{"id": "builtin:jazz", "name": "爵士清音", "builtin": true, "state": jazz},
		{"id": "builtin:crunch", "name": "轻过载", "builtin": true, "state": crunch}]


func processing_state() -> Dictionary:
	var nodes: Array = state["pedals"].duplicate(true)
	for node: Dictionary in nodes:
		if node.type == "denoise": node["learn_serial"] = int(_denoise_captures.get(node.id, 0))
	nodes.append(state["amp"].duplicate(true))
	nodes.append(state["eq"].duplicate(true))
	return {"bypass": state["bypass"], "nodes": nodes}


func _find_node(id: String) -> Dictionary:
	for key: String in FIXED_TYPES:
		if id == key: return state[key]
	for node: Dictionary in state["pedals"]:
		if node["id"] == id: return node
	return {}


func get_node(id: String) -> Dictionary:
	return _find_node(id).duplicate(true)


func _notify(node_id := "", parameter := "") -> void:
	for id: String in _denoise_captures.keys():
		if _find_node(id).get("type") != "denoise": _denoise_captures.erase(id)
	dirty = state != _saved_state
	changed.emit()
	editor_changed.emit(node_id, parameter)


func capture_denoise_profile(id: String) -> bool:
	var node := _find_node(id)
	if node.get("type") != "denoise" or not bool(node.enabled) or bool(state.bypass): return false
	# Noise is environmental data. A saved sound never silently starts learning.
	node.params.adaptive = 0.0
	_denoise_captures[id] = int(_denoise_captures.get(id, 0)) + 1
	_notify(id, "adaptive")
	return true


func set_parameter(id: String, key: String, value: float) -> bool:
	var node := _find_node(id)
	if node.is_empty() or not is_finite(value): return false
	for item: Dictionary in _definitions()[node.type].params:
		if item["name"] != key: continue
		var bounded := clampf(value, float(item["min"]), float(item["max"]))
		if item.has("choices") or item.get("integer", false): bounded = roundf(bounded)
		if is_equal_approx(float(node["params"][key]), bounded): return true
		node["params"][key] = bounded
		_notify(id, key)
		return true
	return false


func set_enabled(id: String, enabled: bool) -> bool:
	var node := _find_node(id)
	if node.is_empty(): return false
	if bool(node["enabled"]) != enabled:
		node["enabled"] = enabled
		_notify(id)
	return true


func set_bypass(bypass: bool) -> bool:
	if bool(state["bypass"]) != bypass:
		state["bypass"] = bypass
		_notify()
	return true


func add_pedal(type: String, index := -1) -> String:
	if type not in PEDAL_TYPES or state["pedals"].size() >= MAX_PEDALS: return ""
	var id := "pedal-" + OS.get_entropy(12).hex_encode()
	# A new denoiser learns the input before an earlier gate can silence it.
	# An explicit drag/drop position always remains the player's choice.
	var position: int = (0 if type == "denoise" else state["pedals"].size()) if index < 0 else mini(index, state["pedals"].size())
	state["pedals"].insert(position, _new_node(type, id, true))
	_notify()
	return id


func move_pedal(id: String, index: int) -> bool:
	var pedals: Array = state["pedals"]
	for current in pedals.size():
		if pedals[current]["id"] != id: continue
		var destination := clampi(index, 0, pedals.size() - 1)
		if destination == current: return true
		var node: Dictionary = pedals.pop_at(current)
		pedals.insert(destination, node)
		_notify()
		return true
	return false


func remove_pedal(id: String) -> bool:
	for index in state["pedals"].size():
		if state["pedals"][index]["id"] != id: continue
		state["pedals"].remove_at(index)
		_notify()
		return true
	return false


func list_presets() -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	for preset: Dictionary in _builtins + _users:
		result.append({"id": preset["id"], "name": preset["name"], "builtin": preset["builtin"]})
	return result


func preset_modified_ms(id: String) -> int:
	for preset in _users:
		if preset.id == id: return preset.get("modified_ms", 0)
	return 0


func active_preference() -> Dictionary:
	var preference := {"preset_id": current_preset_id}
	if dirty:
		preference["draft"] = state.duplicate(true)
		preference["draft_name"] = current_preset_name
	return preference


func restore_active_preference(preference: Variant) -> void:
	if not preference is Dictionary or preference.is_empty(): return
	var id := str(preference.get("preset_id", ""))
	var selected := bool(load_preset(id).ok)
	var draft := validate_state(preference.get("draft"))
	if not draft.ok: return
	if not selected:
		current_preset_id = ""
		current_preset_name = str(preference.get("draft_name", "")).strip_edges().left(80)
		_saved_state = {}
	state = draft.state
	_denoise_captures.clear()
	_notify()


func load_preset(id: String) -> Dictionary:
	for preset: Dictionary in _builtins + _users:
		if preset["id"] != id: continue
		state = preset["state"].duplicate(true)
		current_preset_id = id
		current_preset_name = preset["name"]
		_saved_state = state.duplicate(true)
		_notify()
		return {"ok": true}
	return _failure("找不到这个效果器预设。")


func save_preset(name: String, overwrite_id := "") -> Dictionary:
	name = name.strip_edges()
	if name.is_empty() or name.length() > 80: return _failure("预设名称需为 1–80 个字符。")
	if not storage_error.is_empty(): return _failure(storage_error)
	if overwrite_id.begins_with("builtin:"): return _failure("自带预设不可覆盖，请另存为。")
	var position := -1
	for index in _users.size():
		if _users[index]["id"] == overwrite_id: position = index
		if _users[index]["name"] == name and _users[index]["id"] != overwrite_id:
			return {"ok": false, "error": "已有同名预设，请确认是否覆盖。", "needs_overwrite": _users[index]["id"]}
	if not overwrite_id.is_empty() and position < 0: return _failure("找不到这个效果器预设。")
	var id := overwrite_id if position >= 0 else "user:" + OS.get_entropy(12).hex_encode()
	var next := _users.duplicate(true)
	if position < 0 or _users[position].name != name or _users[position].state != state:
		var saved := {"id": id, "name": name, "builtin": false, "state": state.duplicate(true),
			"modified_ms": int(Time.get_unix_time_from_system() * 1000.0)}
		if position >= 0: next[position] = saved
		else: next.append(saved)
	var result := _write_json(_storage_path, {"version": VERSION, "presets": next})
	if not result["ok"]: return result
	_users.assign(next)
	current_preset_id = id
	current_preset_name = name
	_saved_state = state.duplicate(true)
	presets_changed.emit()
	_notify()
	return {"ok": true, "id": id}


func export_preset(path: String) -> Dictionary:
	return _write_json(path, {"format": "gugu-groove-effects", "version": VERSION,
		"name": current_preset_name, "state": state})


static func _supported_version(version: Variant) -> bool:
	# Parsed JSON uses floating-point numbers for these integer version fields.
	if not (version is int or version is float): return false
	return version == 1 or version == VERSION


func import_preset(path: String) -> Dictionary:
	var source := _read_json(path)
	if not source["ok"]: return source
	var document: Dictionary = source["document"]
	if document.get("format") != "gugu-groove-effects" or not _supported_version(document.get("version")):
		return _failure("这个文件不是受支持的效果器预设。")
	var checked := validate_state(document.get("state"))
	if not checked["ok"]: return checked
	if not document.get("name") is String or str(document["name"]).strip_edges().is_empty() or str(document["name"]).length() > 80:
		return _failure("预设名称需为 1–80 个字符。")
	state = checked["state"]
	current_preset_id = ""
	current_preset_name = str(document["name"]).strip_edges()
	_saved_state = {}
	_notify()
	return {"ok": true}


static func validate_state(value: Variant) -> Dictionary:
	if not value is Dictionary or not _supported_version(value.get("version")) or not value.get("bypass") is bool:
		return _failure("效果器预设版本或结构无效。")
	var legacy: bool = value.version == 1
	if not value.get("pedals") is Array or value["pedals"].size() > MAX_PEDALS:
		return _failure("效果器预设最多允许 13 个踏板。")
	if legacy and value.pedals.size() > V1_MAX_PEDALS:
		return _failure("效果器预设版本或结构无效。")
	if not legacy and value.has("gate"):
		return _failure("效果器预设版本或结构无效。")
	var clean := {"version": VERSION, "bypass": value["bypass"], "pedals": []}
	var ids := {}
	for key: String in FIXED_TYPES:
		var result := _validate_node(value.get(key), key)
		if not result["ok"]: return result
		var node: Dictionary = result["node"]
		if node["id"] != key: return _failure("效果器预设中的模块标识无效。")
		clean[key] = node
		ids[key] = true
	if legacy:
		# The old fixed gate preceded all pedals. Preserve its sound and any
		# customized bypassed settings, without adding a pedal to old clean boards.
		var result := _validate_node(value.get("gate"), "gate")
		if not result["ok"]: return result
		var gate: Dictionary = result["node"]
		if gate.id != "gate": return _failure("效果器预设中的模块标识无效。")
		ids[gate.id] = true
		if gate.enabled or gate.params != _new_node("gate", "gate").params:
			clean.pedals.append(gate)
	for source: Variant in value["pedals"]:
		var result := _validate_node(source)
		if not result["ok"]: return result
		var node: Dictionary = result["node"]
		if legacy and node.type == "gate": return _failure("效果器预设包含不支持的效果类型。")
		if ids.has(node["id"]): return _failure("效果器预设中有重复模块。")
		ids[node["id"]] = true
		clean["pedals"].append(node)
	return {"ok": true, "state": clean}


static func _validate_node(value: Variant, fixed_type := "") -> Dictionary:
	if not value is Dictionary or not value.get("type") is String or not value.get("id") is String \
			or not value.get("enabled") is bool or not value.get("params") is Dictionary:
		return _failure("效果器预设中的模块无效。")
	var type := str(value["type"])
	if (fixed_type.is_empty() and type not in PEDAL_TYPES) or (not fixed_type.is_empty() and type != fixed_type):
		return _failure("效果器预设包含不支持的效果类型。")
	if str(value["id"]).is_empty() or str(value["id"]).to_utf8_buffer().size() > 64: return _failure("效果器预设中的模块标识无效。")
	var node := _new_node(type, value["id"], value["enabled"])
	var definitions := {}
	for item: Dictionary in _definitions()[type]["params"]: definitions[item["name"]] = item
	for key: Variant in value["params"]:
		if not definitions.has(key): return _failure("效果器预设包含不支持的参数。")
		var number: Variant = value["params"][key]
		var item: Dictionary = definitions[key]
		if not (number is float or number is int) or not is_finite(float(number)) \
				or float(number) < float(item["min"]) or float(number) > float(item["max"]):
			return _failure("效果器参数超出允许范围。")
		if (item.has("choices") or item.get("integer", false)) and not is_equal_approx(float(number), roundf(float(number))):
			return _failure("效果器参数超出允许范围。")
		node["params"][key] = float(number)
	return {"ok": true, "node": node}


func _load_users() -> void:
	if not FileAccess.file_exists(_storage_path): return
	var result := _read_json(_storage_path)
	if not result["ok"]:
		storage_error = result["error"]
		return
	var document: Dictionary = result["document"]
	if not _supported_version(document.get("version")) or not document.get("presets") is Array:
		storage_error = "已保存的效果器预设文件无效，未覆盖原文件。"
		return
	var users: Array[Dictionary] = []
	var ids := {}
	var names := {}
	for source: Variant in document["presets"]:
		if not source is Dictionary or not source.get("id") is String or not source.get("name") is String:
			storage_error = "已保存的效果器预设文件无效，未覆盖原文件。"
			return
		var id := str(source["id"])
		var name := str(source["name"]).strip_edges()
		var checked := validate_state(source.get("state"))
		if not id.begins_with("user:") or id.length() > 80 or ids.has(id) or name.is_empty() or name.length() > 80 or names.has(name) or not checked["ok"]:
			storage_error = "已保存的效果器预设文件无效，未覆盖原文件。"
			return
		ids[id] = true
		names[name] = true
		var preset := {"id": id, "name": name, "builtin": false, "state": checked["state"]}
		# A missing or invalid sync timestamp must not make a saved sound unusable.
		var stamp: Variant = source.get("modified_ms")
		if (stamp is int or stamp is float) and stamp > 0 and stamp <= MAX_MODIFIED_MS and stamp == floorf(stamp):
			preset["modified_ms"] = int(stamp)
		users.append(preset)
	_users = users


static func _read_json(path: String) -> Dictionary:
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null: return _failure("无法读取效果器预设文件。")
	if file.get_length() > MAX_FILE_BYTES: return _failure("效果器预设文件超过 1 MB。")
	var json := JSON.new()
	if json.parse(file.get_as_text()) != OK or not json.data is Dictionary:
		return _failure("效果器预设文件不是有效的 JSON。")
	return {"ok": true, "document": json.data}


static func _write_json(path: String, document: Dictionary) -> Dictionary:
	var text := JSON.stringify(document, "\t") + "\n"
	if text.to_utf8_buffer().size() > MAX_FILE_BYTES: return _failure("效果器预设文件超过 1 MB。")
	var absolute := ProjectSettings.globalize_path(path)
	if DirAccess.make_dir_recursive_absolute(absolute.get_base_dir()) != OK: return _failure("无法保存效果器预设。")
	var temporary := absolute + ".tmp"
	var file := FileAccess.open(temporary, FileAccess.WRITE)
	if file == null: return _failure("无法保存效果器预设。")
	file.store_string(text)
	file.flush()
	var error := file.get_error()
	file.close()
	if error != OK or DirAccess.rename_absolute(temporary, absolute) != OK:
		DirAccess.remove_absolute(temporary)
		return _failure("无法保存效果器预设。")
	return {"ok": true}


static func _failure(message: String) -> Dictionary:
	return {"ok": false, "error": message}
