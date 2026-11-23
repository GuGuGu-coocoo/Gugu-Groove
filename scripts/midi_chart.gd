class_name GuitarMidiChart
extends RefCounted
## Standard MIDI File importer. MIDI pitch is mapped to standard guitar tuning;
## original timing is preserved and simultaneous different pitches are not reduced.

const ExternalBacking = preload("res://scripts/external_backing.gd")
const OPEN_STRINGS := [40, 45, 50, 55, 59, 64]
const MAX_FILE_BYTES := 16 * 1024 * 1024
const MAX_EVENTS := 500000
const FINGERING_MAGIC := "GIL1"
const MAX_EXPLICIT_FRET := 15
const IMPORT_VERSION := "midi-v2"


class Reader:
	extends RefCounted
	var data: PackedByteArray
	var position := 0
	var end := 0
	var error := ""

	func _init(bytes: PackedByteArray) -> void:
		data = bytes
		end = bytes.size()

	func take(count: int) -> PackedByteArray:
		if count < 0 or position + count > end:
			error = TranslationServer.translate("文件截断，事件或区块长度超出文件。")
			position = end
			return PackedByteArray()
		var result := data.slice(position, position + count)
		position += count
		return result

	func number(count: int) -> int:
		var bytes := take(count)
		var result := 0
		for byte in bytes: result = (result << 8) | byte
		return result

	func vlq() -> int:
		var result := 0
		for index in range(4):
			var byte := number(1)
			if not error.is_empty(): return 0
			result = (result << 7) | (byte & 127)
			if byte < 128: return result
		error = TranslationServer.translate("MIDI 可变长度数值超过四字节。")
		return 0


static func scan_folder(path: String, cache_root: String = "user://midi_cache") -> Dictionary:
	var songs: Array[Dictionary] = []
	var errors: Array[String] = []
	_scan(path, songs, errors, 0, cache_root)
	songs.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return str(a["path"]).naturalnocasecmp_to(str(b["path"])) < 0)
	return {"songs": songs, "errors": errors}


static func _scan(path: String, songs: Array[Dictionary], errors: Array[String], depth: int, cache_root: String) -> void:
	if depth > 16:
		errors.append(TranslationServer.translate("目录层级过深：") + path)
		return
	var directory := DirAccess.open(path)
	if directory == null:
		errors.append(TranslationServer.translate("无法读取曲谱文件夹：") + path)
		return
	for folder in directory.get_directories():
		if not folder.begins_with("."): _scan(path.path_join(folder), songs, errors, depth + 1, cache_root)
	for filename in directory.get_files():
		if filename.get_extension().to_lower() not in ["mid", "midi"]: continue
		var filepath := path.path_join(filename)
		var song := load_file(filepath, cache_root)
		if bool(song.get("ok", false)):
			song["path"] = filepath
			songs.append(song)
		else:
			errors.append("%s：%s" % [filename, song.get("error", TranslationServer.translate("无法解析"))])


static func _failure(message: String) -> Dictionary:
	return {"ok": false, "error": message, "title": "", "tracks": []}


static func load_file(path: String, cache_root: String = "user://midi_cache") -> Dictionary:
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null: return _failure(TranslationServer.translate("文件无法打开。"))
	if file.get_length() > MAX_FILE_BYTES: return _failure(TranslationServer.translate("文件超过 16 MB，请拆分曲谱。"))
	var reader := Reader.new(file.get_buffer(file.get_length()))
	if reader.take(4).get_string_from_ascii() != "MThd": return _failure(TranslationServer.translate("不是标准 MIDI 文件（缺少 MThd 文件头）。"))
	var header_length := reader.number(4)
	if header_length < 6 or reader.position + header_length > reader.end: return _failure(TranslationServer.translate("MIDI 文件头长度无效。"))
	var format := reader.number(2)
	var track_count := reader.number(2)
	var division := reader.number(2)
	reader.take(header_length - 6)
	if not reader.error.is_empty(): return _failure(reader.error)
	if format not in [0, 1]: return _failure(TranslationServer.translate("仅支持同步的 MIDI Type 0 / Type 1，暂不支持 Type 2。"))
	if track_count <= 0 or (format == 0 and track_count != 1): return _failure(TranslationServer.translate("MIDI 音轨数量与文件类型不符。"))
	if division & 32768: return _failure(TranslationServer.translate("暂不支持 SMPTE 时间码，请导出为 PPQN 拍点格式。"))
	if division == 0: return _failure(TranslationServer.translate("MIDI 每四分音符的 tick 数不能为零。"))
	var parsed_tracks: Array[Dictionary] = []
	var tempo_events: Array[Dictionary] = []
	var meter_events: Array[Dictionary] = []
	var key_events: Array[Dictionary] = []
	var song_end_tick := 0
	var title := path.get_file().get_basename()
	for index in range(track_count):
		if reader.take(4).get_string_from_ascii() != "MTrk": return _failure(TranslationServer.translate("音轨 %d 缺少 MTrk 区块。") % (index + 1))
		var length := reader.number(4)
		var bytes := reader.take(length)
		if not reader.error.is_empty(): return _failure(reader.error)
		var track := _parse_track(bytes, index)
		if not bool(track.get("ok", false)): return _failure(TranslationServer.translate("音轨 %d：%s") % [index + 1, track.get("error", TranslationServer.translate("事件无效"))])
		parsed_tracks.append(track)
		song_end_tick = maxi(song_end_tick, int(track["end_tick"]))
		for event: Dictionary in track["tempos"]:
			event["order"] = tempo_events.size()
			tempo_events.append(event)
		for event: Dictionary in track["meters"]:
			event["order"] = meter_events.size()
			meter_events.append(event)
		for event: Dictionary in track["keys"]:
			event["order"] = key_events.size()
			key_events.append(event)
		if index == 0 and not str(track["name"]).is_empty(): title = str(track["name"])
	var tempo_map := _make_tempo_map(tempo_events, division)
	var meter := _read_meter(meter_events, division)
	if not str(meter["reason"]).is_empty(): return _failure(str(meter["reason"]))
	var length_beats := _song_length(float(song_end_tick) / division, meter["map"])
	key_events.sort_custom(_event_before)
	var tracks: Array[Dictionary] = []
	for index in range(parsed_tracks.size()):
		var track := parsed_tracks[index]
		var channels: Dictionary = track["channels"]
		var channel_ids := channels.keys()
		channel_ids.sort()
		for channel: int in channel_ids:
			var part: Dictionary = channels[channel]
			if part["notes"].is_empty() and str(part["reason"]).is_empty(): continue
			var pitch_changes := _channel_pitch_changes(parsed_tracks, channel)
			var converted := _convert_notes(_transpose_source_notes(part["notes"], pitch_changes), division) if channel != 9 else {"notes": [], "reason": TranslationServer.translate("打击乐伴奏音轨。")}
			var track_name := str(track["name"])
			if track_name.is_empty(): track_name = TranslationServer.translate("音轨 %d") % (index + 1)
			if channels.size() > 1: track_name += TranslationServer.translate(" · 通道 %d") % (channel + 1)
			var reason := str(meter["reason"])
			if reason.is_empty(): reason = str(part["reason"])
			if reason.is_empty(): reason = str(converted["reason"])
			var notes: Array[Dictionary] = []
			notes.assign(converted["notes"])
			if reason.is_empty() and notes.is_empty(): reason = TranslationServer.translate("此音轨没有可演奏的音符。")
			var beats_per_bar := int(meter["beats_per_bar"])
			# A conductor or another part may continue past this part's last note.
			# Preserve explicit trailing rests on the shared song timeline.
			_apply_pitch_curves(notes, pitch_changes, division)
			var programs := _channel_programs(parsed_tracks, channel)
			var program := _initial_program(programs, part["notes"], index)
			tracks.append({"id": "midi-track-%d-channel-%d" % [index, channel],
				"source_track_index": index, "source_channel": channel, "channel": channel,
				"program": program, "program_changes": programs, "percussion": channel == 9,
				"role": "practice" if reason.is_empty() else "backing",
				"name": track_name, "notes": notes, "bpm": float(tempo_map[0]["bpm"]),
				"tempo_map": tempo_map.duplicate(true), "beats_per_bar": beats_per_bar,
				"meter_map": meter["map"].duplicate(true), "source_note_count": track["events"].filter(func(e: Dictionary) -> bool: return e["channel"] == channel and e["kind"] is int and e["kind"] == 9 and e["data"][2] > 0).size(),
				"length_beats": length_beats, "note_count": notes.size(),
				"playable": reason.is_empty(), "reason": reason})
	if tracks.is_empty(): return _failure(TranslationServer.translate("此音轨没有可演奏的音符。"))
	for track in tracks:
		if track["playable"]:
			track["max_fret"] = 0
			for note: Dictionary in track["notes"]: track["max_fret"] = maxi(int(track["max_fret"]), int(note["fret"]))
			track["first_note_beat"] = track["notes"][0]["beat"]
			track["string_count"] = OPEN_STRINGS.size()
			track["tuning"] = OPEN_STRINGS
			track["score_bars"] = score_bars(track, key_events, division)
			track["score_bpm"] = track["bpm"]
			track["score_marks"] = _score_marks(track, parsed_tracks, division)
	var song := {"ok": true, "error": "", "format": "midi", "title": title, "tracks": tracks, "path": path}
	var result := _write_backing(song, parsed_tracks, division, length_beats, cache_root)
	if not result.is_empty(): return _failure(result)
	return ExternalBacking.attach(song, path)


static func _score_marks(track: Dictionary, parsed: Array[Dictionary], division: int) -> Array[Dictionary]:
	var marks: Array[Dictionary] = []
	var timed: Array[Dictionary] = []
	for tempo: Dictionary in track["tempo_map"]:
		timed.append({"beat": tempo["beat"], "kind": "tempo", "bpm": tempo["bpm"], "unit": 4, "dots": 0})
	for source: Dictionary in parsed:
		# A conductor's global text applies to every part; a part's lyrics stay
		# with that selected part. Never infer dynamics from MIDI velocity.
		if int(source["index"]) != int(track["source_track_index"]) and not source["channels"].is_empty(): continue
		for mark: Dictionary in source["notations"]:
			var item := mark.duplicate()
			item["beat"] = float(item["tick"]) / division
			item.erase("tick")
			timed.append(item)
	var bars: Array = track["score_bars"]
	for item in timed:
		var beat := float(item["beat"])
		var bar_index := 0
		while bar_index + 1 < bars.size() and float(bars[bar_index + 1]["beat"]) <= beat: bar_index += 1
		item["bar"] = bar_index
		item["beat"] = beat - float(bars[bar_index]["beat"])
		item["staff"] = 0
		item["voice"] = 0
		marks.append(item)
	return marks


static func score_bars(track: Dictionary, keys: Array[Dictionary] = [], division := 1) -> Array[Dictionary]:
	var bars: Array[Dictionary] = []
	var meters: Array = track.get("meter_map", [{"beat": 0.0, "numerator": track["beats_per_bar"], "denominator": 4}])
	var meter_index := 0
	var position := 0.0
	var end := float(track["length_beats"])
	var key := {}
	var next_key := 0
	while position < end - 0.000001:
		if bars.size() >= 16000: return []
		while meter_index + 1 < meters.size() and float(meters[meter_index + 1]["beat"]) <= position + 0.000001: meter_index += 1
		var meter: Dictionary = meters[meter_index]
		var width := float(meter["numerator"]) * 4.0 / float(meter["denominator"])
		var stop := minf(position + width, end)
		if meter_index + 1 < meters.size(): stop = minf(stop, float(meters[meter_index + 1]["beat"]))
		var bar := {"number": bars.size() + 1, "numerator": meter["numerator"], "denominator": meter["denominator"],
			"beat": position, "length_beats": stop - position, "repeat_start": false, "repeat_count": 0, "alternate_endings": 0, "events": []}
		bar.merge(key)
		while next_key < keys.size() and float(keys[next_key]["tick"]) / division < stop:
			var event := keys[next_key]
			next_key += 1
			if next_key < keys.size() and keys[next_key]["tick"] == event["tick"]: continue
			if key == event["signature"]: continue
			key = event["signature"]
			var beat := float(event["tick"]) / division
			if beat <= position + 0.000001: bar.merge(key, true)
			else:
				if not bar.has("key_changes"): bar["key_changes"] = []
				bar["key_changes"].append(key.merged({"beat": beat - position}))
		bars.append(bar)
		position = stop
	var bar_index := 0
	var notes: Array = track["notes"]
	for index in notes.size():
		var note: Dictionary = notes[index]
		var start := float(note["beat"])
		var stop := start + float(note["duration_beats"])
		var onset := start
		while bar_index + 1 < bars.size() and float(bars[bar_index + 1]["beat"]) <= start: bar_index += 1
		var current := bar_index
		while current < bars.size() and stop - onset > 0.000001:
			var bar: Dictionary = bars[current]
			var bar_start := float(bar["beat"])
			var release := minf(stop, bar_start + float(bar["length_beats"]))
			var duration := release - onset
			var head := {"note_index": index, "midi": note["midi"], "string": note["string"], "fret": note["fret"], "tie_in": onset > start, "tie_out": stop - release > 0.000001}
			var merged := false
			for event: Dictionary in bar["events"]:
				if is_equal_approx(float(event["beat"]), onset - bar_start) and is_equal_approx(float(event["duration_beats"]), duration):
					event["notes"].append(head)
					merged = true
					break
			if not merged: bar["events"].append({"beat": onset - bar_start, "duration_beats": duration, "voice": 0, "notes": [head]})
			onset = release
			current += 1
	for bar in bars:
		var events: Array = bar["events"]
		events.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return a["beat"] < b["beat"])
		var rests: Array = []
		var cursor := 0.0
		for event: Dictionary in events:
			var onset := float(event["beat"])
			if onset - cursor > 0.000001: rests.append({"beat": cursor, "duration_beats": onset - cursor, "voice": 0, "notes": []})
			cursor = maxf(cursor, onset + float(event["duration_beats"]))
		if float(bar["length_beats"]) - cursor > 0.000001: rests.append({"beat": cursor, "duration_beats": float(bar["length_beats"]) - cursor, "voice": 0, "notes": []})
		events.append_array(rests)
		events.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return a["beat"] < b["beat"])
	return bars


static func _parse_track(bytes: PackedByteArray, track_index: int) -> Dictionary:
	var reader := Reader.new(bytes)
	var tick := 0
	var running := 0
	var name := ""
	var channels: Dictionary = {}
	var active: Dictionary = {}
	var fingerings: Dictionary = {}
	var tempos: Array[Dictionary] = []
	var meters: Array[Dictionary] = []
	var keys: Array[Dictionary] = []
	var notations: Array[Dictionary] = []
	var event_count := 0
	var events: Array[Dictionary] = []
	while reader.position < reader.end and reader.error.is_empty():
		event_count += 1
		if event_count > MAX_EVENTS: return _failure(TranslationServer.translate("事件数量过多，请拆分曲谱。"))
		tick += reader.vlq()
		if not reader.error.is_empty(): break
		for fingering: Dictionary in fingerings.values():
			if int(fingering["tick"]) != tick:
				return _failure(TranslationServer.translate("吉他指法标记必须紧接同拍点、同通道的 Note On。"))
		var status := reader.number(1)
		if status < 128:
			if running == 0: return _failure(TranslationServer.translate("遇到没有前置状态的 running status 数据。"))
			reader.position -= 1
			status = running
		elif status < 240:
			running = status
		else:
			running = 0
		if status == 255:
			var type := reader.number(1)
			var length := reader.vlq()
			var payload := reader.take(length)
			if not reader.error.is_empty(): break
			if type != 47 and type != 127:
				events.append({"tick": tick, "order": event_count, "channel": -1, "kind": "meta", "data": PackedByteArray([255, type]) + _vlq(length) + payload})
			if type == 47:
				if length != 0: return _failure(TranslationServer.translate("End of Track 事件长度无效。"))
				reader.position = reader.end
			elif type == 3:
				name = payload.get_string_from_utf8().strip_edges()
			elif type in [1, 5, 6, 7]:
				var text := payload.get_string_from_utf8().strip_edges()
				if not text.is_empty():
					notations.append({"tick": tick, "kind": "lyric" if type == 5 else ("rehearsal" if type == 6 else "text"), "text": text})
			elif type == 81:
				if length != 3: return _failure(TranslationServer.translate("Set Tempo 事件长度必须为三字节。"))
				var micros := (int(payload[0]) << 16) | (int(payload[1]) << 8) | int(payload[2])
				if micros == 0: return _failure(TranslationServer.translate("MIDI 速度不能为零。"))
				tempos.append({"tick": tick, "bpm": 60000000.0 / micros})
			elif type == 88:
				if length != 4: return _failure(TranslationServer.translate("Time Signature 事件长度必须为四字节。"))
				meters.append({"tick": tick, "numerator": int(payload[0]), "denominator_power": int(payload[1])})
			elif type == 89 and length == 2:
				var fifths := payload.decode_s8(0)
				if absi(fifths) <= 7 and payload[1] <= 1:
					keys.append({"tick": tick, "signature": {"key_fifths": fifths,
						"key_mode": "minor" if payload[1] else "major"}})
			elif type == 127 and payload.size() >= 4 and payload.slice(0, 4).get_string_from_ascii() == FINGERING_MAGIC:
				if length != 7 or payload[4] > 15 or payload[5] > 5 or payload[6] > MAX_EXPLICIT_FRET:
					return _failure(TranslationServer.translate("吉他指法标记无效：需要 GIL1、通道、弦号和 0–15 品。"))
				var channel := int(payload[4])
				if fingerings.has(channel):
					return _failure(TranslationServer.translate("同一通道的吉他指法标记重复，缺少对应的 Note On。"))
				fingerings[channel] = {"tick": tick, "string": int(payload[5]), "fret": int(payload[6])}
		elif status in [240, 247]:
			var payload := reader.take(reader.vlq())
			events.append({"tick": tick, "order": event_count, "channel": -1, "kind": "sysex", "data": PackedByteArray([status]) + _vlq(payload.size()) + payload})
		elif status >= 240:
			return _failure(TranslationServer.translate("包含不支持的系统状态 0x%02X。") % status)
		else:
			var kind := status >> 4
			var channel := status & 15
			var first := reader.number(1)
			var second := 0 if kind in [12, 13] else reader.number(1)
			if first > 127 or second > 127: return _failure(TranslationServer.translate("MIDI 通道事件的数据字节无效。"))
			var data := PackedByteArray([status, first])
			if kind not in [12, 13]: data.append(second)
			events.append({"tick": tick, "order": event_count, "channel": channel, "kind": kind, "data": data})
			if kind == 11 and first in [120, 123]:
				for active_key: int in active:
					if active_key >> 7 != channel: continue
					for attack: Dictionary in active[active_key]:
						if tick <= int(attack["tick"]): continue
						var note := {"tick": attack["tick"], "end_tick": tick, "midi": active_key & 127, "velocity": attack["velocity"], "order": attack["order"]}
						if attack.has("string"):
							note["string"] = attack["string"]
							note["fret"] = attack["fret"]
						channels[channel]["notes"].append(note)
					active[active_key].clear()
			if kind not in [8, 9]: continue
			if not channels.has(channel): channels[channel] = {"notes": [], "reason": ""}
			var key := channel * 128 + first
			if kind == 9 and second > 0:
				if not active.has(key): active[key] = []
				var attack := {"tick": tick, "velocity": second, "order": event_count}
				if fingerings.has(channel):
					var fingering: Dictionary = fingerings[channel]
					if int(OPEN_STRINGS[int(fingering["string"])]) + int(fingering["fret"]) != first:
						return _failure(TranslationServer.translate("吉他指法与 MIDI 音高不一致，无法按指定弦位演奏。"))
					attack["string"] = fingering["string"]
					attack["fret"] = fingering["fret"]
					fingerings.erase(channel)
				active[key].append(attack)
			elif active.has(key) and not active[key].is_empty():
				var attack: Dictionary = active[key].pop_front()
				var start := int(attack["tick"])
				if tick <= start:
					channels[channel]["reason"] = TranslationServer.translate("存在零时长音符，请在 MIDI 中设置音符结束时间。")
				else:
					var note := {"tick": start, "end_tick": tick, "midi": first, "velocity": attack["velocity"], "order": attack["order"]}
					if attack.has("string"):
						note["string"] = attack["string"]
						note["fret"] = attack["fret"]
					channels[channel]["notes"].append(note)
	if not reader.error.is_empty(): return _failure(reader.error)
	if not fingerings.is_empty(): return _failure(TranslationServer.translate("吉他指法标记必须紧接同拍点、同通道的 Note On。"))
	for key: int in active:
		# Each MIDI channel owns exactly 128 note slots.
		@warning_ignore("integer_division")
		if not active[key].is_empty(): channels[key / 128]["reason"] = TranslationServer.translate("存在没有 Note Off 的音符，请重新导出完整 MIDI。")
	return {"ok": true, "name": name, "channels": channels, "tempos": tempos, "meters": meters, "keys": keys, "notations": notations, "end_tick": tick, "index": track_index, "events": events}


static func _event_before(a: Dictionary, b: Dictionary) -> bool:
	if int(a["tick"]) == int(b["tick"]): return int(a["order"]) < int(b["order"])
	return int(a["tick"]) < int(b["tick"])


static func _make_tempo_map(events: Array[Dictionary], division: int) -> Array[Dictionary]:
	events.sort_custom(_event_before)
	var result: Array[Dictionary] = [{"beat": 0.0, "bpm": 120.0}]
	for event in events:
		var beat := float(event["tick"]) / division
		var entry := {"beat": beat, "bpm": float(event["bpm"])}
		if is_equal_approx(float(result[-1]["beat"]), beat): result[-1] = entry
		elif not is_equal_approx(float(result[-1]["bpm"]), float(event["bpm"])): result.append(entry)
	return result


static func _read_meter(events: Array[Dictionary], division: int) -> Dictionary:
	events.sort_custom(_event_before)
	var map: Array[Dictionary] = [{"beat": 0.0, "numerator": 4, "denominator": 4}]
	for event in events:
		var numerator := int(event["numerator"])
		var power := int(event["denominator_power"])
		if numerator < 1 or numerator > 64 or power < 0 or power > 6:
			return {"reason": TranslationServer.translate("MIDI 拍号超出支持范围。")}
		var item := {"beat": float(event["tick"]) / division, "numerator": numerator, "denominator": 1 << power}
		if is_equal_approx(float(map[-1]["beat"]), float(item["beat"])): map[-1] = item
		elif map[-1]["numerator"] != numerator or map[-1]["denominator"] != item["denominator"]: map.append(item)
	return {"beats_per_bar": int(map[0]["numerator"]), "reason": "", "map": map}


static func _song_length(end: float, meters: Array) -> float:
	var last: Dictionary = meters[-1]
	var start := float(last["beat"])
	var width := float(last["numerator"]) * 4.0 / float(last["denominator"])
	return start + maxf(1.0, ceil((end - start) / width)) * width


static func _convert_notes(raw_notes: Array, division: int) -> Dictionary:
	raw_notes.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		if int(a["tick"]) == int(b["tick"]): return int(a["midi"]) < int(b["midi"])
		return int(a["tick"]) < int(b["tick"]))
	var notes: Array[Dictionary] = []
	var reason := ""
	var index := 0
	while index < raw_notes.size():
		var group: Array[Dictionary] = []
		var tick := int(raw_notes[index]["tick"])
		while index < raw_notes.size() and int(raw_notes[index]["tick"]) == tick:
			var raw: Dictionary = raw_notes[index]
			index += 1
			# Repeated unison MIDI events share one game target, unless explicit
			# fingering identifies different strings. Audio retains every event.
			if not group.is_empty() and raw["midi"] == group[-1]["midi"] and raw.get("string", -1) == group[-1].get("string", -1):
				group[-1]["end_tick"] = maxi(int(group[-1]["end_tick"]), int(raw["end_tick"]))
			else: group.append(raw.duplicate())
		var assignment := _assign_strings(group)
		if assignment.is_empty():
			reason = TranslationServer.translate("此音轨包含无法在标准六弦吉他上同时演奏的音符，作为伴奏保留。")
			continue
		for voice in group.size():
			var raw := group[voice]
			var position: Dictionary = assignment[voice]
			notes.append({"beat": float(tick) / division, "duration_beats": float(int(raw["end_tick"]) - tick) / division,
				"midi": int(raw["midi"]), "string": position["string"], "fret": position["fret"]})
			if raw.has("pitch_base_offset"): notes[-1]["pitch_base_offset"] = raw["pitch_base_offset"]
	return {"notes": notes, "reason": reason}


static func _assign_strings(group: Array[Dictionary], index := 0, used := 0, chosen: Array = []) -> Array:
	if index == group.size(): return chosen
	if group.size() > 6: return []
	var note := group[group.size() - index - 1]
	# Keep the established high-string / lowest-fret choice for single notes.
	# Backtrack only when a chord needs that string for a higher pitch.
	for string_index in range(5, -1, -1):
		if used & (1 << string_index): continue
		var fret := int(note["midi"]) - int(OPEN_STRINGS[string_index])
		if note.has("string"):
			if string_index != int(note["string"]): continue
			fret = int(note["fret"])
		if fret < 0 or fret > (MAX_EXPLICIT_FRET if note.has("string") else 24): continue
		var result := _assign_strings(group, index + 1, used | (1 << string_index), [{"string": string_index, "fret": fret}] + chosen)
		if not result.is_empty(): return result
	return []


# MIDI bends are channel-wide. Reuse their actual RPN range and pitch-wheel
# trajectory for every overlapping game note, just as the synth does.
static func _channel_pitch_changes(parsed: Array[Dictionary], channel: int) -> Array[Dictionary]:
	var events: Array[Dictionary] = []
	for track in parsed:
		for event: Dictionary in track["events"]:
			if event["channel"] == channel and event["kind"] is int and event["kind"] in [11, 14]:
				var copy := event.duplicate()
				copy["order"] = events.size()
				events.append(copy)
	events.sort_custom(_event_before)
	var changes: Array[Dictionary] = [{"tick": 0, "semitones": 0.0, "coarse": 0.0}]
	var rpn_msb := 127
	var rpn_lsb := 127
	var data_msb := 0
	var data_lsb := 0
	var wheel := 8192
	var bend_range := 2.0
	var fine := 0.0
	var coarse := 0.0
	for event in events:
		var bytes: PackedByteArray = event["data"]
		if event["kind"] == 14: wheel = int(bytes[1]) | (int(bytes[2]) << 7)
		else:
			match int(bytes[1]):
				101: rpn_msb = int(bytes[2])
				100: rpn_lsb = int(bytes[2])
				99, 98: rpn_msb = 127; rpn_lsb = 127
				6: data_msb = int(bytes[2])
				38: data_lsb = int(bytes[2])
				121:
					wheel = 8192; bend_range = 2.0; fine = 0.0; coarse = 0.0; data_msb = 0; data_lsb = 0
					rpn_msb = 127; rpn_lsb = 127
			if int(bytes[1]) in [6, 38] and rpn_msb == 0:
				match rpn_lsb:
					0: bend_range = data_msb + data_lsb / 100.0
					1: fine = float((data_msb << 7) | data_lsb) / 8192.0 - 1.0
					2: coarse = float(data_msb - 64)
		var value := (wheel - 8192.0) / 8192.0 * bend_range + fine + coarse
		if is_equal_approx(value, float(changes[-1]["semitones"])) and coarse == changes[-1]["coarse"]: continue
		var change := {"tick": event["tick"], "semitones": value, "coarse": coarse}
		if changes[-1]["tick"] == event["tick"]: changes[-1] = change
		else: changes.append(change)
	return changes


static func _transpose_source_notes(raw: Array, changes: Array[Dictionary]) -> Array:
	var transposed: Array = []
	var ordered := raw.duplicate()
	ordered.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return a["tick"] < b["tick"])
	var cursor := 0
	for source: Dictionary in ordered:
		while cursor + 1 < changes.size() and int(changes[cursor + 1]["tick"]) <= int(source["tick"]): cursor += 1
		var shift := int(changes[cursor]["coarse"])
		var note := source.duplicate()
		if shift != 0:
			note["midi"] = int(source["midi"]) + shift
			note["pitch_base_offset"] = shift
			# Explicit fingering describes the untransposed instrument. A MIDI
			# coarse tuning instruction changes its sounding guitar position.
			note.erase("string")
			note.erase("fret")
		transposed.append(note)
	return transposed


static func _apply_pitch_curves(notes: Array[Dictionary], changes: Array[Dictionary], division: int) -> void:
	var cursor := 0
	for note in notes:
		var onset := float(note["beat"])
		var duration := float(note["duration_beats"])
		while cursor + 1 < changes.size() and float(changes[cursor + 1]["tick"]) / division <= onset: cursor += 1
		var offset := float(changes[cursor]["semitones"])
		var base := float(note["midi"]) - float(note.get("pitch_base_offset", 0))
		note.erase("pitch_base_offset")
		var curve: Array[Dictionary] = [{"beat": 0.0, "midi": base + offset}]
		var next := cursor + 1
		while next < changes.size() and float(changes[next]["tick"]) / division < onset + duration:
			var change := changes[next]
			var beat := float(change["tick"]) / division - onset
			# MIDI holds controller values until the event. Preserve that step
			# instead of interpolating early across a long gap between events.
			var hold := maxf(float(curve[-1]["beat"]), beat - 0.000001)
			if hold > float(curve[-1]["beat"]): curve.append({"beat": hold, "midi": base + offset})
			offset = float(change["semitones"])
			curve.append({"beat": beat, "midi": base + offset})
			next += 1
		if curve.size() > 1 or not is_zero_approx(float(curve[0]["midi"]) - float(note["midi"])):
			curve.append({"beat": duration, "midi": base + offset})
			note["pitch_curve"] = curve
			note["techniques"] = ["bend"]


static func _channel_programs(parsed: Array[Dictionary], channel: int) -> Array[Dictionary]:
	var programs: Array[Dictionary] = []
	for track in parsed:
		for event: Dictionary in track["events"]:
			if event["channel"] == channel and event["kind"] is int and event["kind"] == 12:
				programs.append({"tick": event["tick"], "program": event["data"][1], "order": programs.size(), "source_track": track["index"], "source_order": event["order"]})
	programs.sort_custom(_event_before)
	return programs


static func _initial_program(programs: Array[Dictionary], notes: Array, source_index: int) -> int:
	var first := 0x7FFFFFFF
	var first_order := 0x7FFFFFFF
	for note: Dictionary in notes:
		if int(note["tick"]) < first or (int(note["tick"]) == first and int(note["order"]) < first_order):
			first = int(note["tick"])
			first_order = int(note["order"])
	var program := 0
	for event in programs:
		if int(event["tick"]) > first: break
		if int(event["tick"]) == first and (int(event["source_track"]) > source_index or (int(event["source_track"]) == source_index and int(event["source_order"]) > first_order)): break
		program = int(event["program"])
	return program


static func _be(value: int, count: int) -> PackedByteArray:
	var data := PackedByteArray()
	for shift in range(count - 1, -1, -1): data.append((value >> (shift * 8)) & 255)
	return data


static func _vlq(value: int) -> PackedByteArray:
	var data := PackedByteArray([value & 127])
	value >>= 7
	while value > 0:
		data.insert(0, (value & 127) | 128)
		value >>= 7
	return data


static func _write_backing(song: Dictionary, parsed: Array[Dictionary], division: int, length_beats: float, cache_root: String) -> String:
	var script_path := "res://scripts/midi_chart.gd"
	var revision := FileAccess.get_sha256(script_path) if FileAccess.file_exists(script_path) else str(ProjectSettings.get_setting("application/config/version"))
	var cache_key := (IMPORT_VERSION + ProjectSettings.globalize_path(song["path"]) + FileAccess.get_sha256(song["path"]) + revision).sha256_text()
	var directory := ProjectSettings.globalize_path(cache_root.path_join(cache_key))
	if DirAccess.make_dir_recursive_absolute(directory) != OK: return TranslationServer.translate("无法保存伴奏关联。")
	var stems: Array[Dictionary] = []
	var length_tick := roundi(length_beats * division)
	for track: Dictionary in song["tracks"]:
		var events: Array[Dictionary] = []
		var source_index := int(track["source_track_index"])
		var channel := int(track["channel"])
		for source in parsed:
			for event: Dictionary in source["events"]:
				var kind: Variant = event["kind"]
				var keep := false
				if kind is int:
					# Channel state is shared across SMF1 tracks; notes remain per stem.
					keep = int(event["channel"]) == channel and (kind not in [8, 9] or int(source["index"]) == source_index)
				elif kind == "sysex": keep = true
				elif kind == "meta": keep = int(event["data"][1]) in [81, 88, 89]
				if keep:
					var copy := event.duplicate()
					copy["order"] = events.size()
					events.append(copy)
		events.sort_custom(_event_before)
		var bytes := PackedByteArray()
		var previous := 0
		for event in events:
			bytes.append_array(_vlq(int(event["tick"]) - previous))
			bytes.append_array(event["data"])
			previous = int(event["tick"])
		bytes.append_array(_vlq(maxi(0, length_tick - previous)) + PackedByteArray([255, 47, 0]))
		var midi_path := directory.path_join(str(track["id"]) + ".mid")
		if not FileAccess.file_exists(midi_path):
			var file := FileAccess.open(midi_path, FileAccess.WRITE)
			if file == null: return TranslationServer.translate("无法保存伴奏关联。")
			file.store_buffer("MThd".to_ascii_buffer() + _be(6, 4) + _be(0, 2) + _be(1, 2) + _be(division, 2) + "MTrk".to_ascii_buffer() + _be(bytes.size(), 4) + bytes)
		var stem := track.duplicate()
		for key in ["notes", "score_bars", "score_marks", "score_bpm", "tempo_map", "meter_map", "reason", "program_changes"]: stem.erase(key)
		stem.merge({"kind": "midi", "midi_path": midi_path, "volume": 1.0, "pan": 0.5,
			"muted": song["tracks"].size() == 1 and bool(track["playable"]), "solo": false, "note_count": track["source_note_count"]}, true)
		stems.append(stem)
	var first: Dictionary = song["tracks"][0]
	song["backing"] = {"tracks": stems, "bpm": first["bpm"], "tempo_map": first["tempo_map"],
		"meter_map": first["meter_map"], "length_beats": length_beats, "division": division,
		"import_manifest": directory.path_join("song.json"), "combined_midi_available": true,
		"midi_path": ProjectSettings.globalize_path(song["path"])}
	var text := JSON.stringify(song)
	var manifest: String = song["backing"]["import_manifest"]
	if not FileAccess.file_exists(manifest) or FileAccess.get_file_as_string(manifest) != text:
		var file := FileAccess.open(manifest, FileAccess.WRITE)
		if file == null: return TranslationServer.translate("无法保存伴奏关联。")
		file.store_string(text)
	return ""
