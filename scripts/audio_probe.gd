class_name GuitarAudioProbe
extends Node
## Reusable event source. No game/UI dependencies. Timestamps use the native monotonic clock.
signal devices_updated(devices: Array)
signal frame_received(frame: Dictionary)
signal state_changed(state: String, detail: String)
signal problem(message: String)
## Emitted at native 256-sample hops; independent of the 30 Hz diagnostic UI.
signal pitch_received(lane: int, pitch: Dictionary)
signal onset_received(lane: int, onset: Dictionary)
signal score_points_received(lane: int, evidence: Dictionary)
signal public_onset_voice_received(lane: int, evidence: Dictionary)
signal group_query_received(lane: int, evidence: Dictionary)
signal polyphonic_witness_received(lane: int, evidence: Dictionary)
signal slow_roll_received(lane: int, evidence: Dictionary)
signal joint_pitch_set_received(lane: int, evidence: Dictionary)
signal recording_updated(status: Dictionary)
signal recording_observation(kind: String, packet: Dictionary, received_usec: int)
signal monitor_status_changed
signal effects_status_changed

const MonitorOutput = preload("res://scripts/guitar_monitor_output.gd")
const Locale = preload("res://scripts/ui_locale.gd")
const ENGLISH_TEXT = preload("res://locales/en.po")
const DEFAULT_MONITOR_VOLUME := 0.5
const RECORDING_COMMANDS := ["record_start", "record_audio_only", "record_stop"]
const WINDOWS_WITNESS_RETRY_MSEC := 5000
var input_display := false
var input_waveform := false
var input_bins := false
var monitor_status := ""
var effects_status := ""
var _effects_config: Dictionary = {"bypass": false, "nodes": []}
var _effects_request := -1
var _effects_send_at := 0
var _monitor_wanted := false
var _monitor_volume := DEFAULT_MONITOR_VOLUME
var _monitor_master_volume := 1.0
var _monitor: MonitorOutput
var _native_monitor_stream := 0
var _native_monitor_serial := 0
var _native_monitor_stats: Dictionary = {}
var _monitor_request := -1
var _polyphonic_witness_pid := -1
var _polyphonic_witness_port := 0
var polyphonic_stream_available := false
var _witness_requested := false
var _witness_port_sent := false
var _witness_request_state := "idle"
var _polyphonic_witness_retry_at := 0
var _monitor_started_usec := 0
var _monitor_device := ""
var _monitor_mix_rate := 0.0
const WINDOWS_MONITOR_RETRY_MSEC := [250, 750, 2000]
var _monitor_retry_at := 0
var _monitor_retry_count := 0

var devices: Array = []
var last_frame: Dictionary = {}
var state := "offline"
var state_detail: String:
	get:
		if state != "error" or _failure_code.is_empty(): return Locale.message(_state_source)
		var detail := (_input_failure_message(_state_source, failure_diagnostics) if _retryable_capture
			else localize_native_message(_state_source))
		if _state_values != null:
			detail = Locale.render(detail, _state_values)
		elif detail == _state_source and ENGLISH_TEXT.get_message(_state_source).is_empty():
			detail = Locale.message("audio.capture.retry" if _retryable_capture else "audio.engine.retry")
		return Locale.issue(detail, _failure_code)
var _state_source := ""
var _state_values: Variant = null
var _failure_code := ""
var simulation := false
var permission := "not_determined"
var _peer := PacketPeerUDP.new()
var _pid := -1
var _port := 0
var _token := ""
var _request_id := 0
var _pending: Dictionary = {}
var _analysis_modes_request := -1
var _public_onset_request := -1
var _score_point_request := -1
var slide_pair_span := 0
var _bend_pair_request := -1
var _bend_pair_revision := 0
var _group_query_request := -1
var _group_query_revision := 0
var _group_query_unavailable := ""
var _score_point_serial := 0
var _heartbeat := 0.0
var _boot_age := 0.0
var _last_receive := 0.0
var _last_receive_usec := 0
var _connected := false
var clock_offset_seconds := 0.0
var _restore_whole_ticks := true
var clock_rtt_ms := INF
var clock_ready := false
var recording_status: Dictionary = {}
var record_observations := false
var failure_diagnostics: Dictionary = {}
var _retryable_capture := false
var _capture_session := ""
const RECORDING_COMMAND_TIMEOUT_SECONDS := 5.0


# Windows keeps the previous executable and witness as an independent fallback.
# Resolve once, before launch, so diagnostics and About describe the same session.
var _use_integrated := false


func _init() -> void:
	if ProjectSettings.has_setting("audio/recognition/fallback_engine_version"):
		_use_integrated = OS.get_name() == "Windows" and not FileAccess.file_exists("res://build/windows-prepare/use-1211.flag") \
				and FileAccess.file_exists(GuguGrooveIdentity.file_path("res://bin/guitar-audio-integrated.exe"))
		if not _use_integrated:
			ProjectSettings.set_setting("audio/recognition/engine_version", ProjectSettings.get_setting("audio/recognition/fallback_engine_version"))
	# Drain already received evidence before consumers expire this frame's notes.
	# Main creates Feel before this node; default tree order would judge first.
	process_priority = -100


func _ready() -> void:
	var windows := OS.get_name() == "Windows"
	if not windows and OS.get_name() != "macOS":
		_fail("当前原生采集模块支持 macOS 和 Windows。Godot 界面和组件源码可以复用到其他平台。", {}, "AUDIO_PLATFORM")
		return
	var result := _peer.bind(0, "127.0.0.1", 1048576)
	if result != OK:
		_fail("本机通信端口无法打开（%s）。", {}, "AUDIO_PORT", error_string(result))
		return
	_token = OS.get_entropy(24).hex_encode()
	var helper := _native_engine_path()
	if not FileAccess.file_exists(helper):
		_fail(("缺少 Windows 音频引擎。请先运行 scripts/build_native_windows.ps1，再重新打开项目。" if windows
			else "缺少音频引擎。请先运行 scripts/build_native.sh，再重新打开项目。"), {}, "AUDIO_ENGINE_MISSING")
		return
	_pid = OS.create_process(helper, PackedStringArray([
		"--client-port", str(_peer.get_local_port()), "--token", _token,
		"--parent-pid", str(OS.get_process_id())]))
	if _pid <= 0:
		_fail("音频引擎未能启动，请重新构建原生模块。", {}, "AUDIO_ENGINE_START")
		return
	_set_state("connecting", "正在连接本机音频引擎…")


# Source-level backend selection. An adapter implements the same control events
# and raw PCM route; game pages do not select or open capture devices themselves.
func _native_engine_path() -> String:
	if OS.get_name() == "Windows":
		return GuguGrooveIdentity.file_path("res://bin/guitar-audio-integrated.exe" if _use_integrated else "res://bin/guitar-audio-engine.exe")
	var bundled := OS.get_executable_path().get_base_dir().path_join("../Helpers/guitar-audio-engine").simplify_path()
	return bundled if FileAccess.file_exists(bundled) else ProjectSettings.globalize_path("res://bin/guitar-audio-engine")


func recording_build_identity() -> Dictionary:
	var path := _native_engine_path()
	var binary := FileAccess.open(path, FileAccess.READ)
	if binary == null: return {}
	return {"binary": path.get_file(), "modified_unix": FileAccess.get_modified_time(path),
		"bytes": binary.get_length(), "process_id": _pid if _pid > 0 else null}


func _process(delta: float) -> void:
	_boot_age += delta
	_heartbeat += delta
	var newest: Dictionary = {}
	# Keep draining in order when the engine publishes another observation
	# during dispatch. A snapshot of the pending count defers it by a frame.
	for _packet in 120:
		var bytes := _peer.get_packet()
		if bytes.is_empty():
			if _peer.get_packet_error() != OK: break
			continue
		if _peer.get_packet_ip() != "127.0.0.1":
			continue
		var parsed: Variant = JSON.parse_string(bytes.get_string_from_utf8())
		if not parsed is Dictionary or parsed.get("token", "") != _token:
			continue
		_last_receive = _boot_age
		_last_receive_usec = Time.get_ticks_usec()
		if _port == 0:
			_port = _peer.get_packet_port()
			_peer.set_dest_address("127.0.0.1", _port)
		if not _connected:
			_connected = true
			_send_effects_config()
			_set_state("idle", "音频引擎已就绪 · 尚未开启输入")
		var message: Dictionary = parsed
		var ack := int(message.get("request_id", -1))
		var acknowledged: Dictionary = _pending.get(ack, {}).get("message", {})
		_pending.erase(ack)
		if acknowledged.get("command") == "set_bend_pair":
			continue
		if acknowledged.get("command") == "set_group_queries":
			if message.get("type") == "error": _group_query_unavailable = str(acknowledged.get("session_id", ""))
			continue
		if acknowledged.get("command") == "set_score_points":
			if message.get("type") == "error": push_warning(str(message.get("message", "Score point observer unavailable")))
			continue
		if acknowledged.get("command") == "observe_public_onsets":
			if ack == _public_onset_request:
				_witness_request_state = "ack" if message.get("type") == "public_onsets_updated" else "error"
			if str(message.get("type", "")) == "error":
				if ack == _public_onset_request: polyphonic_stream_available = false
				push_warning(str(message.get("message", "Optional public onset head unavailable")))
			continue
		if acknowledged.get("command") == "effects":
			if ack == _effects_request and _effects_send_at == 0:
				if bool(message.get("ok", false)):
					_set_effects_status("")
				elif str(message.get("type", "")) == "error":
					_set_effects_status("当前音频引擎不支持效果器，请重新构建音频引擎后重新打开游戏。")
				else:
					_set_effects_status("效果器未能应用，请检查参数。")
					push_warning(str(message.get("message", "Effects configuration failed")))
			continue
		if acknowledged.get("command") == "monitor":
			if ack == _monitor_request: _on_monitor_reply(message)
			continue
		var kind := str(message.get("type", ""))
		if record_observations and (kind == "error" or (kind in ["frame", "onset", "score_points",
				"public_onset_voice", "group_query_witness", "polyphonic_witness", "slow_roll_witness", "joint_pitch_set"] and _current_capture_event(message))):
			if kind == "frame":
				# Only the diagnostic record needs these fields. An ack does not
				# prove that the receiver actually accepted a single snapshot.
				var diagnostic := message.duplicate()
				diagnostic["witness_request_v1"] = {"requested": _witness_requested,
					"port_sent": _witness_port_sent, "control": _witness_request_state}
				if _use_integrated: diagnostic["integrated_engine"] = true
				recording_observation.emit(kind, diagnostic, _last_receive_usec)
			else:
				recording_observation.emit(kind, message, _last_receive_usec)
		match kind:
			"devices":
				devices = message.get("devices", [])
				permission = str(message.get("permission", "not_determined"))
				devices_updated.emit(devices)
			"started":
				if ack > 0 and acknowledged.is_empty(): continue
				simulation = bool(message.get("simulation", false))
				_capture_session = str(message.get("session_id", ""))
				last_frame = {}
				_send({"command": "ping", "client_usec": Time.get_ticks_usec()})
				_set_state("starting", "设备已打开，正在等待输入音频…")
			"stopped":
				if ack > 0 and acknowledged.is_empty(): continue
				_capture_session = ""
				simulation = false
				_set_state("idle", "采集已停止 · 保留本次结果供导出")
			"frame":
				if not _current_capture_event(message): continue
				newest = message
				# Establish readiness before dispatching the next attack in this
				# same receive batch; display coalescing must not drop that attack.
				if state == "starting" and bool(message.get("active", false)):
					var lanes: Array = message.get("lanes", [])
					var has_samples := not lanes.is_empty() and (simulation or int(lanes[0].get("received_frames", 0)) > 0)
					if has_samples:
						_retryable_capture = false
						failure_diagnostics = {}
						_set_state("running", "合成演示正在运行 · 未测量硬件" if simulation else "正在同时分析输入")
			"pitch":
				if state != "running" or not _current_capture_event(message): continue
				var pitch: Dictionary = message.get("pitch", {})
				pitch["received_usec"] = Time.get_ticks_usec()
				pitch_received.emit(int(message.get("lane", 0)), pitch)
			"score_points":
				if state != "running" or not _current_capture_event(message): continue
				message["received_usec"] = Time.get_ticks_usec()
				score_points_received.emit(int(message.get("lane", 0)), message)
			"public_onset_voice":
				if state != "running" or not _current_capture_event(message): continue
				message["received_usec"] = Time.get_ticks_usec()
				public_onset_voice_received.emit(int(message.get("lane", 0)), message)
			"group_query_witness":
				if state == "running" and _current_capture_event(message):
					message["received_usec"] = Time.get_ticks_usec()
					group_query_received.emit(int(message.get("lane", 0)), message)
			"polyphonic_witness":
				if state != "running" or not _current_capture_event(message): continue
				message["received_usec"] = Time.get_ticks_usec()
				polyphonic_witness_received.emit(int(message.get("lane", 0)), message)
			"slow_roll_witness":
				if state != "running" or not _current_capture_event(message): continue
				message["received_usec"] = _last_receive_usec
				slow_roll_received.emit(int(message.get("lane", 0)), message)
			"joint_pitch_set":
				if state != "running" or not _current_capture_event(message): continue
				message["received_usec"] = _last_receive_usec
				joint_pitch_set_received.emit(int(message.get("lane", 0)), message)
			"onset":
				if state != "running" or not _current_capture_event(message): continue
				onset_received.emit(int(message.get("lane", 0)), message.get("onset", {}))
			"monitor_updated":
				if ack > 0 and acknowledged.is_empty(): continue
				# A send failure can arrive between commands; a previous route may
				# already have been replaced when its event reaches the client.
				if not message.get("ok", false) and _current_monitor_stream() != 0 \
						and int(message.get("stream_id", 0)) == _current_monitor_stream():
					_monitor_connection_failed()
			"recording":
				recording_status = message.duplicate()
				recording_status.erase("token")
				recording_updated.emit(recording_status)
			"pong":
				var received := Time.get_ticks_usec()
				var sent := int(message.get("client_usec", 0))
				var rtt := float(received - sent) / 1000.0
				if sent > 0 and rtt >= 0 and rtt < clock_rtt_ms:
					clock_rtt_ms = rtt
					clock_offset_seconds = float(message["host_seconds"]) - float(sent + received) / 2000000.0
					clock_ready = true
					if is_instance_valid(_monitor): _monitor.set_host_clock(clock_offset_seconds)
			"error":
				if ack > 0 and acknowledged.is_empty(): continue # already handled or superseded command
				if acknowledged.get("command") == "record_audio_only":
					_recording_command_failed(acknowledged, Locale.message("recording.engine_update"))
					continue
				var diagnostics: Dictionary = message.get("diagnostics", {}) if message.get("diagnostics", {}) is Dictionary else {}
				_fail(str(message.get("message", "")), diagnostics, "AUDIO_ENGINE_ERROR")
	if not newest.is_empty():
		# Only the new session can make the reopened input live.
		if bool(newest.get("active", false)) and state == "running":
			last_frame = newest
			var monitor: Dictionary = newest.get("monitor", {})
			if _native_monitor_stream != 0 and int(monitor.get("stream_id", 0)) == _native_monitor_stream:
				_native_monitor_stats = monitor.duplicate()
			var display_frame := newest.duplicate()
			var warnings: Array[String] = []
			for warning in newest.get("warnings", []):
				warnings.append(localize_native_message(str(warning)))
			display_frame["warnings"] = warnings
			frame_received.emit(display_frame)
	if _connected and _heartbeat >= 1.0:
		_heartbeat = 0
		_send({"command": "ping", "client_usec": Time.get_ticks_usec()})
	if state != "error" and _pid > 0 and _boot_age > 6 and not _connected:
		_fail("音频引擎无响应。请检查是否已构建，或重新打开游戏。", {}, "AUDIO_ENGINE_TIMEOUT")
	if _connected and _boot_age - _last_receive > 8 and state != "error":
		_fail("音频引擎连接中断。请重新打开游戏。", {}, "AUDIO_ENGINE_DISCONNECTED")
	for key in _pending.keys():
		if not _pending.has(key): continue
		var item: Dictionary = _pending[key]
		item["age"] = float(item["age"]) + delta
		item["retry"] = float(item["retry"]) + delta
		if item["message"].get("command") in ["observe_public_onsets", "set_score_points", "set_group_queries", "set_bend_pair"] and float(item["age"]) > 2.5:
			if key == _public_onset_request and _witness_request_state == "pending":
				_witness_request_state = "timeout"
			_pending.erase(key)
		elif item["message"].get("command") == "effects" and (key != _effects_request or float(item["age"]) > 2.5):
			if key == _effects_request: _set_effects_status("效果器设置未收到确认，请重试。")
			_pending.erase(key)
		elif item["message"].get("command") == "monitor" and (key != _monitor_request or float(item["age"]) > 2.5):
			if key == _monitor_request and _current_monitor_stream() != 0:
				_monitor_connection_failed()
			_pending.erase(key)
		elif item["message"].get("command", "") in RECORDING_COMMANDS and float(item["age"]) > RECORDING_COMMAND_TIMEOUT_SECONDS:
			_recording_command_failed(item["message"], TranslationServer.translate("录音命令未收到确认，请重新开始。"))
		elif float(item["age"]) > 120:
			_pending.erase(key)
			_fail("操作等待超时。请完成系统麦克风权限提示后重试。", {}, "AUDIO_COMMAND_TIMEOUT")
		elif float(item["retry"]) > 0.8:
			item["retry"] = 0.0
			_send(item["message"])

	if _effects_send_at > 0 and Time.get_ticks_msec() >= _effects_send_at:
		_send_effects_config()
	if _monitor_retry_at > 0 and Time.get_ticks_msec() >= _monitor_retry_at:
		_monitor_retry_at = 0
		_sync_monitor()
	if _monitor_started_usec > 0:
		# A new output can have a different mixer period or sample rate. Discard
		# the old device's queue and start a fresh route without touching capture.
		if AudioServer.output_device != _monitor_device or AudioServer.get_mix_rate() != _monitor_mix_rate:
			_stop_monitor_route()
			_sync_monitor()
			return
		var stats := monitor_statistics()
		var now := Time.get_ticks_usec()
		if _native_monitor_stream != 0:
			if int(stats.get("output_frames", 0)) > 0:
				if now - _monitor_started_usec > 2000000: _monitor_retry_count = 0
				_set_monitor_status("")
			return
		if stats.get("receive_failed", false):
			_monitor_connection_failed()
		elif now - maxi(_monitor_started_usec, int(stats.get("last_packet_usec", 0))) > 750000:
			if OS.get_name() == "Windows":
				_monitor_failed("没有收到吉他声音，请检查输入设备。")
			else:
				_set_monitor_status("没有收到吉他声音，请检查设备或重新构建音频引擎。")
		elif int(stats.get("last_issue_usec", 0)) > 0 and now - int(stats.last_issue_usec) < 500000:
			_set_monitor_status("吉他声音断断续续")
		elif int(stats.get("frames_pushed", 0)) > 0:
			if now - _monitor_started_usec > 2000000: _monitor_retry_count = 0
			_set_monitor_status("")


func _current_capture_event(message: Dictionary) -> bool:
	return state in ["starting", "running"] and not _capture_session.is_empty() \
		and str(message.get("session_id", "")) == _capture_session


func can_retry_capture() -> bool:
	return state == "error" and _retryable_capture and _connected \
		and (_pid <= 0 or OS.is_process_running(_pid))


func _prepare_capture() -> void:
	_pending.erase(_analysis_modes_request)
	_capture_session = ""
	last_frame = {}
	clock_ready = false
	clock_rtt_ms = INF
	_monitor_retry_at = 0
	_monitor_retry_count = 0


func set_monitor_effects(config: Dictionary) -> void:
	_effects_config = config.duplicate(true)
	_set_effects_status("正在应用效果器…")
	# Coalesce this frame's knob events; dispatch at the next process pass.
	if _connected and _effects_send_at == 0: _effects_send_at = maxi(1, Time.get_ticks_msec())


func _send_effects_config() -> void:
	_effects_send_at = 0
	if not _connected: return
	# An older knob value must not be retried after its replacement.
	_pending.erase(_effects_request)
	_effects_request = _request_id + 1
	var message := _effects_config.duplicate(true)
	message["command"] = "effects"
	_set_effects_status("正在应用效果器…")
	_command(message)


func _set_effects_status(detail: String) -> void:
	if effects_status == detail: return
	effects_status = detail
	effects_status_changed.emit()


func set_monitoring_enabled(enabled: bool) -> void:
	if enabled == _monitor_wanted: return
	_monitor_wanted = enabled
	_sync_monitor()


func set_monitor_volume(volume: float) -> void:
	if not is_finite(volume): return
	_monitor_volume = clampf(volume, 0.0, 1.0)
	if is_instance_valid(_monitor): _monitor.set_level(_monitor_volume)
	if _native_monitor_stream != 0: _send_native_monitor(true)


func set_monitor_master_volume(level: float) -> void:
	if not is_finite(level): return
	_monitor_master_volume = clampf(level, 0.0, 1.0)
	if _native_monitor_stream != 0: _send_native_monitor(true)


func monitor_statistics() -> Dictionary:
	if _native_monitor_stream != 0: return _native_monitor_stats.duplicate()
	return _monitor.statistics() if is_instance_valid(_monitor) else {}


func _current_monitor_stream() -> int:
	return _native_monitor_stream if _native_monitor_stream != 0 else (_monitor.stream_id if is_instance_valid(_monitor) else 0)


func _stop_monitor_route() -> void:
	if _native_monitor_stream != 0:
		_native_monitor_stream = 0
		_native_monitor_stats = {}
		if _connected: _send_native_monitor(false)
	if is_instance_valid(_monitor) and _monitor.stream_id != 0:
		_monitor.close_route()
		if _connected: _send_monitor_route(0)
	_monitor_started_usec = 0


func _send_native_monitor(enabled: bool) -> void:
	_pending.erase(_monitor_request)
	_monitor_request = _request_id + 1
	_command({"command": "monitor", "backend": "native", "enabled": enabled,
		"stream_id": _native_monitor_stream, "output_device": AudioServer.output_device,
		"volume": _monitor_volume, "master_volume": _monitor_master_volume})


func _sync_monitor() -> void:
	if not _monitor_wanted or state != "running":
		_monitor_retry_at = 0
		_monitor_retry_count = 0
		_stop_monitor_route()
		_set_monitor_status("")
		return
	if not _connected: return
	if not simulation:
		if _native_monitor_stream != 0: return
		_native_monitor_serial = _native_monitor_serial % 2147483646 + 1
		_native_monitor_stream = _native_monitor_serial
		_set_monitor_status("正在等待吉他声音…")
		_send_effects_config()
		_send_native_monitor(true)
		return
	if not is_instance_valid(_monitor):
		_monitor = MonitorOutput.new()
		_monitor.set_level(_monitor_volume)
		add_child(_monitor)
	if _monitor.stream_id != 0: return
	var port := _monitor.open_route()
	if port == 0:
		_monitor_connection_failed()
		return
	_set_monitor_status("正在等待吉他声音…")
	_send_effects_config()
	_send_monitor_route(port)


func _send_monitor_route(port: int) -> void:
	_pending.erase(_monitor_request)
	_monitor_request = _request_id + 1
	_command({"command": "monitor", "backend": "legacy", "port": port, "stream_id": _monitor.stream_id})


func _on_monitor_reply(message: Dictionary) -> void:
	if _native_monitor_stream != 0:
		if int(message.get("stream_id", 0)) != _native_monitor_stream: return
		if not message.get("ok", false):
			_monitor_failed(localize_native_message(str(message.get("message", "吉他声音暂不可用，请检查声音输出设备。"))))
			return
		_native_monitor_stats = message.duplicate()
		_monitor_device = AudioServer.output_device
		_monitor_mix_rate = AudioServer.get_mix_rate()
		_monitor_started_usec = Time.get_ticks_usec()
		_set_monitor_status("")
		return
	if not is_instance_valid(_monitor) or _monitor.stream_id == 0: return
	if not message.get("ok", false) or int(message.get("stream_id", 0)) != _monitor.stream_id:
		if OS.get_name() == "Windows" and message.get("type") == "error" and message.get("message") == "Unknown input command.":
			# An older local helper can capture and score but has no monitor command.
			_monitor.close_route()
			_set_monitor_status("当前 Windows 音频引擎版本过旧，无法播放吉他声音。请运行 scripts/build_native_windows.ps1 后重新打开游戏。")
		else:
			_monitor_connection_failed()
	elif not _monitor.begin_playback(int(message.get("sample_rate", 0)), clock_ready, clock_offset_seconds,
			int(message.get("buffer_frames", 0))):
		_monitor_failed("吉他声音暂不可用，请检查声音输出设备。")
	else:
		_monitor_device = AudioServer.output_device
		_monitor_mix_rate = AudioServer.get_mix_rate()
		_monitor_started_usec = Time.get_ticks_usec()


func _monitor_connection_failed() -> void:
	_monitor_failed("吉他声音已断开，请检查声音输出设备。" if OS.get_name() == "Windows" else "无法播放吉他声音，请重新构建音频引擎后再试。")


func _monitor_failed(detail: String) -> void:
	_stop_monitor_route()
	if OS.get_name() == "Windows" and _monitor_wanted and state == "running" and _monitor_retry_count < WINDOWS_MONITOR_RETRY_MSEC.size():
		_monitor_retry_at = Time.get_ticks_msec() + int(WINDOWS_MONITOR_RETRY_MSEC[_monitor_retry_count])
		_monitor_retry_count += 1
		_set_monitor_status("正在恢复吉他声音…")
	else:
		_set_monitor_status(detail)


func _set_monitor_status(detail: String) -> void:
	if monitor_status == detail: return
	monitor_status = detail
	monitor_status_changed.emit()


static func wait_low_legato_enabled() -> bool:
	return bool(ProjectSettings.get_setting("audio/recognition/wait_low_legato", false))


static func phase_legato_short_vibrato_enabled() -> bool:
	return not ProjectSettings.has_setting("audio/recognition/phase_legato_witness") \
		and bool(ProjectSettings.get_setting("audio/recognition/phase_legato_short_written_vibrato", false))


static func phase_legato_enabled() -> bool:
	return bool(ProjectSettings.get_setting("audio/recognition/phase_legato_witness", phase_legato_short_vibrato_enabled()))


func start_capture(lanes: Array[Dictionary], rate := 44100, buffer := 128,
		window := 2048, gate_db := -48.0, chords := false, tuning := false) -> void:
	if not _connected:
		problem.emit(TranslationServer.translate("音频引擎尚未连接。"))
		return
	_prepare_capture()
	_set_state("starting", "正在打开设备 · 首次使用请允许麦克风权限…")
	var command := {"command": "start", "lanes": lanes, "rate": rate, "buffer": buffer,
		"window": window, "gate_db": gate_db, "chords": chords, "tuning": tuning, "input_display": input_display,
		"input_bins": input_bins, "input_waveform": input_waveform, "compact_pitch": true}
	if wait_low_legato_enabled(): command["low_legato_witness"] = true
	if phase_legato_enabled(): command["phase_legato_witness"] = true
	_command(command)


func start_demo(rate := 44100, tuning := false, single_lane := false) -> void:
	if not _connected:
		return
	_prepare_capture()
	_set_state("starting", "正在生成测试信号…")
	var command := {"command": "demo", "rate": rate, "tuning": tuning, "input_display": input_display,
		"input_bins": input_bins, "input_waveform": input_waveform, "compact_pitch": true}
	if single_lane: command["single_lane"] = true
	if wait_low_legato_enabled(): command["low_legato_witness"] = true
	if phase_legato_enabled(): command["phase_legato_witness"] = true
	_command(command)


func stop_capture() -> void:
	_pending.erase(_analysis_modes_request)
	_set_state("stopping", "正在停止采集…")
	_command({"command": "stop"})


func set_analysis_modes(chords: bool, tuning: bool, extended_guitar := false) -> void:
	# Each request describes the whole mode. A retry from a previous page
	# must not turn off the current page's display after its command succeeded.
	_pending.erase(_analysis_modes_request)
	_command({"command": "set_analysis_modes", "chords": chords, "tuning": tuning, "extended_guitar": extended_guitar,
		"input_display": input_display, "input_bins": input_bins, "input_waveform": input_waveform})
	_analysis_modes_request = _request_id


## Optional chart scheduler hook. Evidence includes pitches outside the chart.
func score_point_session() -> String:
	return _capture_session if state == "running" else ""


func set_score_points(midis: Array[int], root_pc := -1, upper_string_expert := false) -> int:
	if score_point_session().is_empty(): return 0
	_pending.erase(_score_point_request)
	_score_point_request = _request_id + 1
	_score_point_serial += 1
	_command({"command": "set_score_points", "session_id": _capture_session,
		"revision": _score_point_serial, "midis": midis.duplicate(), "root_pc": root_pc,
		"upper_string_expert": upper_string_expert, "slide_pair_span": slide_pair_span})
	return _score_point_serial


func set_bend_pair(bases: Array[int]) -> int:
	if score_point_session().is_empty(): return 0
	_pending.erase(_bend_pair_request)
	_bend_pair_request = _request_id + 1
	_bend_pair_revision += 1
	_command({"command": "set_bend_pair", "session_id": _capture_session,
		"revision": _bend_pair_revision, "bases": bases})
	return _bend_pair_revision


func set_group_queries(targets: Array[Dictionary]) -> int:
	if score_point_session().is_empty() or _group_query_unavailable == _capture_session: return 0
	_pending.erase(_group_query_request)
	_group_query_request = _request_id + 1
	_group_query_revision += 1
	_command({"command": "set_group_queries", "session_id": _capture_session,
		"revision": _group_query_revision, "targets": targets})
	return _group_query_revision


func observe_public_onsets(enabled: bool, witness_enabled := false) -> void:
	if state != "running": return
	_pending.erase(_public_onset_request)
	_public_onset_request = _request_id + 1
	var port := _ensure_polyphonic_witness() if enabled and witness_enabled and _connected and not simulation else 0
	_witness_requested = enabled and witness_enabled
	_witness_port_sent = port > 0
	_witness_request_state = "pending"
	polyphonic_stream_available = port > 0 or (_use_integrated and enabled and witness_enabled)
	_command({"command": "observe_public_onsets", "enabled": enabled, "polyphonic_witness_port": port})


func _ensure_polyphonic_witness() -> int:
	if _use_integrated: return 0
	if not ProjectSettings.get_setting("audio/recognition/polyphonic_witness", true): return 0
	if _polyphonic_witness_pid > 0 and OS.is_process_running(_polyphonic_witness_pid): return _polyphonic_witness_port
	var windows := OS.get_name() == "Windows"
	if windows and Time.get_ticks_msec() < _polyphonic_witness_retry_at: return 0
	var port := _launch_polyphonic_witness()
	# The witness is owned by this probe, so reconnecting the input device does
	# not restart process creation while the optional component is unavailable.
	if windows:
		_polyphonic_witness_retry_at = 0 if port > 0 else Time.get_ticks_msec() + WINDOWS_WITNESS_RETRY_MSEC
	return port


func _launch_polyphonic_witness() -> int:
	var suffix := ".exe" if OS.get_name() == "Windows" else ""
	var helper := ProjectSettings.globalize_path("res://build/polyphonic-witness/gg-polyphonic-witness" + suffix)
	if not FileAccess.file_exists(helper): return 0
	var socket := PacketPeerUDP.new()
	if socket.bind(0, "127.0.0.1") != OK: return 0
	_polyphonic_witness_port = socket.get_local_port()
	socket.close()
	var args := PackedStringArray(["--port", str(_polyphonic_witness_port), "--parent-pid", str(OS.get_process_id())])
	if ProjectSettings.get_setting("audio/recognition/slow_roll_witness", false) or ProjectSettings.get_setting("audio/recognition/wait_ordered_plucks", false):
		args.append("--slow-roll")
	if ProjectSettings.get_setting("audio/recognition/voice_attack_witness", false): args.append("--voice-attacks")
	if ProjectSettings.get_setting("audio/recognition/joint_pitch_sets", true):
		args.append("--joint-pitch-sets")
		if ProjectSettings.get_setting("audio/recognition/stream_experts", false):
			args.append("--stream-experts")
			if ProjectSettings.get_setting("audio/recognition/current_fusion", false):
				args.append("--current-fusion")
				if ProjectSettings.get_setting("audio/recognition/blind_sets", false): args.append("--blind-sets")
		if not ProjectSettings.get_setting("audio/recognition/joint_pitch_set_recovery", true): args.append("--joint-fast-only")
	_polyphonic_witness_pid = OS.create_process(helper, args)
	return _polyphonic_witness_port if _polyphonic_witness_pid > 0 else 0


func refresh_devices() -> void:
	_command({"command": "scan"})


func reset_trials() -> void:
	_command({"command": "reset"})


func record_start(wav_path: String, metadata: Dictionary = {}) -> void:
	_command({"command": "record_start", "path": wav_path, "metadata": metadata})


func record_audio_only(wav_path: String) -> void:
	_command({"command": "record_audio_only", "path": wav_path})


func record_stop(reason := "complete", wav_path := "") -> void:
	_command({"command": "record_stop", "reason": reason, "path": wav_path})


func configure_gates(settings: Array[Dictionary], recalibrate_lane := -1) -> void:
	_command({"command": "gates", "gates": settings, "recalibrate_lane": recalibrate_lane})


func host_to_ticks_usec(host_seconds: float) -> int:
	if not clock_ready: return -1
	var ticks := int((host_seconds - clock_offset_seconds) * 1000000.0)
	# Subtracting a large host offset can turn an exact downbeat into
	# 13539999.99999996 us. Only restore an exact integer round trip.
	if _restore_whole_ticks and host_seconds == clock_offset_seconds + (ticks + 1) / 1000000.0:
		return ticks + 1
	return ticks


func _command(message: Dictionary) -> void:
	_request_id += 1
	message["request_id"] = _request_id
	_pending[_request_id] = {"message": message, "age": 0.0, "retry": 0.0}
	_send(message)


func _send(message: Dictionary) -> void:
	var packet := message.duplicate()
	packet["token"] = _token
	var result := ERR_UNCONFIGURED if _port == 0 else _peer.put_packet(JSON.stringify(packet).to_utf8_buffer())
	if result == OK: return
	if message.get("command", "") in RECORDING_COMMANDS:
		_recording_command_failed(message, TranslationServer.translate("录音命令发送失败（%s）。") % error_string(result))


func _recording_command_failed(message: Dictionary, detail: String) -> void:
	var request := int(message.get("request_id", -1))
	_pending.erase(request)
	recording_status = {"type": "recording", "request_id": request, "active": false,
		"finalized": false, "ok": false, "wav_path": str(message.get("path", "")), "error": detail}
	# Diagnostic failures must release the caller without stopping live input.
	recording_updated.emit(recording_status.duplicate())


func _set_state(value: String, detail: String) -> void:
	if value != "running":
		polyphonic_stream_available = false
		_witness_requested = false
		_witness_port_sent = false
		_witness_request_state = "idle"
	state = value
	_state_source = detail
	_sync_monitor()
	state_changed.emit(state, state_detail)


func _fail(message: String, native_diagnostics: Dictionary = {}, code := "", values: Variant = null) -> void:
	# Keep the cause in the local game log when the user reports a disconnect.
	var reason := str(native_diagnostics.get("reason", ""))
	_failure_code = reason.to_upper() if not reason.is_empty() else code
	_state_values = values
	push_warning("Audio engine failure: " + JSON.stringify({"message": message, "state": state,
		"code": _failure_code, "values": values,
		"native_pid": _pid, "native_running": _pid > 0 and OS.is_process_running(_pid),
		"last_packet_age_ms": (Time.get_ticks_usec() - _last_receive_usec) / 1000.0 if _last_receive_usec > 0 else -1.0,
		"pending_commands": _pending.size(), "native_diagnostics": native_diagnostics}))
	_retryable_capture = (_retryable_capture or state in ["starting", "running"]) \
		and _connected and (_pid <= 0 or OS.is_process_running(_pid))
	failure_diagnostics = native_diagnostics.duplicate(true)
	_capture_session = ""
	last_frame = {}
	clock_ready = false
	clock_rtt_ms = INF
	_pending.clear()
	_set_state("error", message)
	problem.emit(state_detail)


func _input_failure_message(message: String, diagnostics: Dictionary) -> String:
	match str(diagnostics.get("reason", "")):
		"device_removed", "device_invalidated":
			return tr("吉他输入设备已断开或不可用。请重新连接，在设置中刷新设备并重试采集。")
		"input_permission_denied":
			return tr("Windows 拒绝访问吉他输入。请在系统的麦克风隐私设置中允许桌面应用访问，再刷新设备并重试采集。")
		"input_device_in_use":
			return tr("吉他输入设备正被其他应用独占。请关闭占用设备的应用，再刷新设备并重试采集。")
		"input_format_unsupported":
			return tr("Windows 不支持该输入设备的当前格式。请检查系统声音设置中的设备默认格式，再刷新设备并重试采集。")
		"capture_open_failed", "capture_start_failed":
			return tr("无法打开吉他输入。请检查设备连接、权限和占用，再刷新设备并重试采集。")
		"capture_queue_overflow":
			return tr("吉他输入缓冲区溢出，采集已停止。请在设置中刷新设备并重试采集。")
		"sample_rate_changed", "buffer_changed":
			return tr("吉他输入设备配置已改变。请在设置中刷新设备并重试采集。")
		"capture_read_failed", "capture_stalled", "capture_render_failed":
			return tr("吉他输入读取失败，采集已停止。请检查设备连接或占用，在设置中刷新并重试。")
	if str(diagnostics.get("reason", "")).begins_with("clock_") or "discontinuous" in message:
		return tr("吉他输入的样本或时间信息不连续，采集已停止。请在设置中刷新设备并重试采集。")
	return localize_native_message(message.replace("请重新打开游戏。", "请在设置中刷新设备并重试采集。"))


func localize_native_message(message: String) -> String:
	var monitor_messages := {
		"Native monitoring is unavailable for this input configuration.": "当前输入配置无法播放吉他声音。",
		"No active input for monitoring.": "请先开启输入，再打开吉他声音。",
		"Invalid native monitor configuration.": "吉他声音的输出配置无效。",
		"The native monitor output stopped.": "吉他声音已中断，请检查声音输出设备。",
		"无法准备原生监听。": "无法准备吉他声音输出。",
		"请先开启输入，并检查监听设备和音量。": "请先开启输入，再检查输出设备和吉他音量。",
		"监听输出中断，请检查声音输出设备。": "吉他声音已中断，请检查声音输出设备。"}
	if monitor_messages.has(message): return tr(monitor_messages[message])
	var windows_prefix := "Unable to open native monitor output ("
	if message.begins_with(windows_prefix) and message.ends_with(")."):
		return tr("无法播放吉他声音（%s），请检查声音输出设备。") % message.trim_prefix(windows_prefix).trim_suffix(").")
	var mac_prefix := "无法打开声音输出设备（Core Audio "
	if message.begins_with(mac_prefix) and message.ends_with("）。"):
		return tr("无法打开声音输出设备（Core Audio %s）。") % message.trim_prefix(mac_prefix).trim_suffix("）。")
	if message == "Windows input clock or sample stream was discontinuous; input stopped.":
		message = "吉他输入的样本或时间信息无法确认连续，采集已停止。请在设置中刷新设备并重试采集。"
	elif message == "Windows input stopped or its capture queue overflowed.":
		message = "吉他输入设备读取失败，采集已停止。请在设置中刷新设备并重试采集。"
	# Already-built helpers on another computer may still send the older wording.
	message = message.replace("重新打开工具", "重新打开游戏").replace("重启工具", "重启游戏")
	var translated := tr(message)
	if translated != message: return translated
	for template in ["录音命令发送失败（%s）。", "本机命令发送失败（%s）。"]:
		var parts := str(template).split("%s")
		if message.begins_with(parts[0]) and message.ends_with(parts[1]):
			return tr(template) % message.trim_prefix(parts[0]).trim_suffix(parts[1])
	# Native protocol text stays untouched in last_frame; translate the few
	# device-specific diagnostics only when presenting them to the interface.
	for pattern in [
		[" 不支持请求的 ", " Hz，将按设备实际采样率分析。", "%s 不支持请求的 %s Hz，将按设备实际采样率分析。"],
		[" 拒绝更改采样率（", "），将读取实际值。", "%s 拒绝更改采样率（%s），将读取实际值。"],
		[" 实际使用 ", " 帧缓冲。", "%s 实际使用 %s 帧缓冲。"],
		[" 实际采样率 ", " Hz。", "%s 实际采样率 %s Hz。"]]:
		var marker := message.rfind(str(pattern[0]))
		if marker >= 0 and message.ends_with(str(pattern[1])):
			return tr(str(pattern[2])) % [message.left(marker), message.substr(marker + str(pattern[0]).length()).trim_suffix(str(pattern[1]))]
	for suffix in [
		" 采样率切换未确认，将读取实际值。",
		" 已断开、采样率或缓冲被更改，或未提供输入。采集已停止，请刷新设备后重试。"]:
		if message.ends_with(suffix): return tr("%s" + suffix) % message.trim_suffix(suffix)
	var channel_marker := message.rfind(" 的通道 ")
	var audio_marker := message.rfind("（Core Audio ")
	var ending := "）。请检查权限、连接和设备占用。"
	if message.begins_with("无法打开 ") and channel_marker >= 0 and audio_marker > channel_marker and message.ends_with(ending):
		return tr("无法打开 %s 的通道 %s（Core Audio %s）。请检查权限、连接和设备占用。") % [
			message.substr(5, channel_marker - 5), message.substr(channel_marker + 5, audio_marker - channel_marker - 5),
			message.substr(audio_marker + 12).trim_suffix(ending)]
	return message


func _exit_tree() -> void:
	_send({"command": "quit"})
	_peer.close()
	if _polyphonic_witness_pid > 0 and OS.is_process_running(_polyphonic_witness_pid):
		OS.kill(_polyphonic_witness_pid)
	# The helper also watches our PID and heartbeat, and releases devices on exit.
