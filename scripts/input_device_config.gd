class_name GuitarInputDeviceConfig
extends RefCounted
## Capability metadata comes from the input driver; absent fields never imply support.
const DeviceNames = preload("res://scripts/input_device_names.gd")


static func sample_rates(device: Dictionary) -> Array[int]:
	var actual := int(round(float(device.get("rate", 0))))
	var result: Array[int] = []
	if actual <= 0: return result
	result.append(actual)
	if not bool(device.get("rate_settable", false)): return result
	for rate in device.get("rates", []):
		var value := int(round(float(rate)))
		# The current backend offers these two rates for explicit switching. A
		# different current device rate can be retained without requesting a change.
		if value in [44100, 48000] and not result.has(value): result.append(value)
	result.sort()
	return result


static func rate_adjustable(device: Dictionary) -> bool:
	return bool(device.get("rate_settable", false)) and sample_rates(device).size() > 1


static func preferred_index(devices: Array, manual_uid := "", previous_uid := "") -> int:
	var choice := -1
	var highest := -INF
	for index in range(devices.size()):
		var device: Dictionary = devices[index]
		var uid := str(device.get("uid", ""))
		if uid.is_empty() or int(device.get("channels", 1)) < 1: continue
		if not manual_uid.is_empty() and uid == manual_uid: return index
		var score := _input_priority(device)
		if score > highest or (score == highest and uid == previous_uid):
			choice = index
			highest = score
	return choice


static func is_instrument_candidate(device: Dictionary) -> bool:
	return _input_priority(device) >= 200.0


static func _input_priority(device: Dictionary) -> float:
	var name := str(device.get("name", "")).to_lower().replace("（", "(").replace("）", ")")
	var transport := str(device.get("transport", "unknown"))
	var kind := str(device.get("input_kind", "unknown"))
	var priority := 50.0
	# Windows may call a guitar cable "Microphone (USB Audio Device)".
	# Inspect the product name separately from that endpoint's port label.
	var product := name
	var parenthesis := name.find("(")
	if parenthesis >= 0 and name.ends_with(")") and _is_port_label(name.left(parenthesis).strip_edges()):
		product = name.substr(parenthesis + 1, name.length() - parenthesis - 2)
	var microphone_product := _contains_any(product, ["microphone", "mic array", "usb mic", "headset", "headphone", "麦克风", "麦克風", "话筒", "話筒", "耳机", "耳機", "耳麦", "耳麥"]) \
		or product.replace("-", " ").replace("_", " ").split(" ", false).has("mic")
	if transport == "virtual" or DeviceNames.is_loopback(name) or _contains_any(name, ["blackhole", "soundflower", "loopback", "virtual", "vb-audio", "voicemeeter", "虚拟", "虛擬"]):
		priority = -100
	elif DeviceNames.is_microphone(name):
		priority = 0
	elif DeviceNames.is_spark(name) or DeviceNames.is_spark(product):
		priority = 400
	elif transport != "builtin" and (DeviceNames.is_interface(name) or DeviceNames.is_interface(product)):
		priority = 300
	elif microphone_product:
		priority = 0
	elif kind == "line" or _contains_any(name, ["audio interface", "line in", "line-in", "line input", "instrument", "guitar", "hi-z", "sound card", "soundcard", "声卡", "聲卡", "吉他", "线路", "線路", "6.35", "6.5"]):
		priority = 200 if transport == "builtin" else 300
	elif transport == "usb" or "usb" in name:
		# A generic USB audio endpoint may be a cable or a microphone. Prefer
		# it to a built-in mic, without claiming its physical connector type.
		priority = 250
	elif kind == "microphone" or transport == "builtin" or _contains_any(name, ["microphone", "麦克风", "麦克風", "话筒", "話筒"]):
		priority = 0
	return priority + (1 if bool(device.get("is_default_input", false)) else 0)


static func _contains_any(value: String, terms: Array) -> bool:
	for term: String in terms:
		if term in value: return true
	return false


static func _is_port_label(value: String) -> bool:
	for prefix: String in ["microphone", "mic", "line", "line-in", "input", "analogue", "analog", "recording"]:
		if value == prefix or value.begins_with(prefix + " "): return true
	for prefix: String in ["麦克风", "麥克風", "线路", "線路", "输入", "輸入", "录音", "錄音"]:
		if value.begins_with(prefix): return true
	return false
