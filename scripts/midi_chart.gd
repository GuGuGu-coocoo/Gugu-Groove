class_name GuitarMidiChart
extends RefCounted
## Standard MIDI File importer. MIDI pitch is mapped to standard guitar tuning;
## original timing is preserved and simultaneous different pitches are not reduced.

const ScoreIssue = preload("res://scripts/score_issue.gd")
const ExternalBacking = preload("res://scripts/external_backing.gd")
const EditorRevision = preload("res://scripts/score_editor_midi_revision.gd")
const NoteOwnership = preload("res://scripts/midi_note_ownership.gd")
const OPEN_STRINGS := [40, 45, 50, 55, 59, 64]
const MAX_FILE_BYTES := 16 * 1024 * 1024
const MAX_EVENTS := 500000
const FINGERING_MAGIC := "GIL1"
const MAX_EXPLICIT_FRET := 15
const FINGERING_EDITS_MAGIC := "GIL2"
const EDITOR_TRACK_MAGIC := "GGTE"
const FINGERING_EDITS_HEADER_SIZE := 36 # Magic and SHA-256 of the original MTrk bytes.
const FINGERING_EDIT_SIZE := 5 # Three bytes for the Note On ordinal, then string and fret.
const MAX_FRET := 24
const IMPORT_VERSION := "midi-v3"


class Reader:
	extends RefCounted
	var data: PackedByteArray
	var position := 0
	var end := 0
	var error := ""
	var error_code := ""

	func _init(bytes: PackedByteArray) -> void:
		data = bytes
		end = bytes.size()

	func take(count: int) -> PackedByteArray:
		if count < 0 or position + count > end:
			error = "文件截断，事件或区块长度超出文件。"
			error_code = "MIDI_TRUNCATED"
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
		error = "MIDI 可变长度数值超过四字节。"
		error_code = "MIDI_VLQ"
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


static func load_file(path: String, cache_root: String = "user://midi_cache") -> Dictionary:
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null: return ScoreIssue.failure("SCORE_OPEN", "文件无法打开。")
	if file.get_length() > MAX_FILE_BYTES: return ScoreIssue.failure("SCORE_SIZE", "文件超过 16 MB，请拆分曲谱。")
	var decoded := _decode(file.get_buffer(file.get_length()), path)
	if not decoded.has("song"): return decoded
	var song: Dictionary = decoded.song
	var result := _write_backing(song, decoded.parsed_tracks, decoded.division, decoded.length_beats, cache_root)
	if not result.is_empty(): return ScoreIssue.failure("BACKING_SAVE", result)
	return ExternalBacking.attach(song, path)


## The library needs the first track's name, without converting the score or backing.
static func catalog_title(path: String) -> String:
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null or file.get_length() > MAX_FILE_BYTES: return ""
	var source := Reader.new(file.get_buffer(file.get_length()))
	if not _read_header(source).get("ok", false): return ""
	var chunk := _read_track_chunk(source, 0)
	if not chunk.get("ok", false): return ""
	var reader := Reader.new(chunk.bytes)
	var title := ""
	var running := 0
	while reader.position < reader.end and reader.error.is_empty():
		reader.vlq()
		var status := reader.number(1)
		if status < 128:
			if running == 0: break
			reader.position -= 1
			status = running
		elif status < 240:
			running = status
		else:
			running = 0
		if status == 255:
			var kind := reader.number(1)
			var length := reader.vlq()
			if kind == 47: break
			if kind == 3: title = reader.take(length).get_string_from_utf8().strip_edges()
			else: reader.position += length
		elif status == 240 or status == 247:
			var length := reader.vlq()
			reader.position += length
		elif status < 240:
			reader.position += 1 if status >> 4 in [12, 13] else 2
		else:
			break
	return title


## The editor reads the same chart as play mode, without preparing backing files.
static func preview_track(bytes: PackedByteArray, path: String, track_id: String) -> Dictionary:
	if track_id.is_empty() or bytes.is_empty() or bytes.size() > MAX_FILE_BYTES: return {}
	var decoded := _decode(bytes, path)
	if not decoded.has("song"): return {}
	for track: Dictionary in decoded.song.tracks:
		if track.id == track_id: return track
	return {}


## Render the staged score's backing stems with the same channel events and tempo as play mode.
static func editor_audition_song(bytes: PackedByteArray, path: String, track_id: String) -> Dictionary:
	if track_id.is_empty() or bytes.is_empty() or bytes.size() > MAX_FILE_BYTES: return {}
	var decoded := _decode(bytes, path)
	var song: Dictionary = decoded.get("song", {})
	if song.is_empty(): return {}
	if not song.tracks.any(func(track: Dictionary) -> bool: return track.id == track_id): return {}
	var error := _write_backing(song, decoded.parsed_tracks, decoded.division, decoded.length_beats,
		"user://score_editor_midi_cache")
	return song if error.is_empty() else {}


static func _decode(bytes: PackedByteArray, path: String) -> Dictionary:
	var reader := Reader.new(bytes)
	var header := _read_header(reader)
	if not header["ok"]: return header
	var division: int = header["division"]
	var original := PackedByteArray()
	var original_cursor := 0
	var parsed_tracks: Array[Dictionary] = []
	var tempo_events: Array[Dictionary] = []
	var meter_events: Array[Dictionary] = []
	var key_events: Array[Dictionary] = []
	var song_end_tick := 0
	var title := path.get_file().get_basename()
	for index in range(header["track_count"]):
		var chunk_start := reader.position
		var chunk := _read_track_chunk(reader, index)
		if not chunk["ok"]: return chunk
		var track := _parse_track(chunk["bytes"], index)
		if not bool(track.get("ok", false)):
			track.issue["track"] = index + 1
			track["error"] = ScoreIssue.describe(track.issue, "", false)
			return track
		if track.has("original_bytes"):
			original.append_array(reader.data.slice(original_cursor, chunk_start))
			original.append_array(_track_chunk_bytes(track["original_bytes"]))
			original_cursor = reader.position
			track.erase("original_bytes")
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
	var source_sha256 := _sha256(reader.data).hex_encode()
	var original_sha256 := source_sha256
	if original_cursor > 0:
		original.append_array(reader.data.slice(original_cursor))
		original_sha256 = _sha256(original).hex_encode()
	var tempo_map := _make_tempo_map(tempo_events, division)
	var meter := _read_meter(meter_events, division)
	if not str(meter["reason"]).is_empty(): return ScoreIssue.failure("MIDI_METER", meter["reason"])
	var length_beats := _song_length(float(song_end_tick) / division, meter["map"])
	NoteOwnership.resolve(parsed_tracks)
	key_events.sort_custom(_event_before)
	var tracks: Array[Dictionary] = []
	for index in range(parsed_tracks.size()):
		var track := parsed_tracks[index]
		var channels: Dictionary = track["channels"]
		var part_name := str(track["name"])
		var editor_channel := int(track.get("editor_track_channel", -1)) if not part_name.is_empty() else -1
		if editor_channel >= 0 and not channels.has(editor_channel):
			channels = channels.duplicate()
			channels[editor_channel] = {"notes": [], "reason": ""}
		var channel_ids := channels.keys()
		channel_ids.sort()
		for channel: int in channel_ids:
			var part: Dictionary = channels[channel]
			var empty: bool = part["notes"].is_empty() and str(part["reason"]).is_empty()
			if empty and channel != editor_channel: continue
			var ports: Array = part.get("ports", {}).keys()
			if ports.is_empty(): ports.append(0)
			var pitch_changes := _channel_pitch_changes(parsed_tracks, channel, ports)
			var source_notes: Array = part["notes"] if channel == 9 else _transpose_source_notes(part["notes"], pitch_changes)
			var converted := _convert_notes(source_notes, division, track["fingering_edits"]) if channel != 9 else {"notes": [], "reason": "打击乐伴奏音轨。"}
			var track_name := part_name
			var unnamed_track_number := index + 1 if track_name.is_empty() else 0
			if unnamed_track_number > 0: track_name = "音轨 %d" % unnamed_track_number
			var reason := str(meter["reason"])
			if reason.is_empty(): reason = str(part["reason"])
			if reason.is_empty(): reason = str(converted["reason"])
			var notes: Array[Dictionary] = []
			notes.assign(converted["notes"])
			if reason.is_empty() and notes.is_empty(): reason = "此音轨没有可演奏的音符。"
			var beats_per_bar := int(meter["beats_per_bar"])
			# A conductor or another part may continue past this part's last note.
			# Preserve explicit trailing rests on the shared song timeline.
			_apply_pitch_curves(notes, pitch_changes, division)
			var programs := _channel_programs(parsed_tracks, channel, ports)
			var program := _initial_program(programs, part["notes"], index)
			tracks.append({"id": "midi-track-%d-channel-%d" % [index, channel],
				"source_track_index": index, "source_channel": channel, "channel": channel,
				"source_ports": ports,
				"program": program, "program_changes": programs, "percussion": channel == 9,
				"role": "practice" if reason.is_empty() else "backing",
				"name": track_name, "unnamed_track_number": unnamed_track_number,
				"name_channel_number": channel + 1 if channels.size() > 1 else 0,
				"notes": notes, "bpm": float(tempo_map[0]["bpm"]),
				"tempo_map": tempo_map.duplicate(true), "beats_per_bar": beats_per_bar,
				"meter_map": meter["map"].duplicate(true), "source_note_count": track["events"].filter(func(e: Dictionary) -> bool: return e["channel"] == channel and e["kind"] is int and e["kind"] == 9 and e["data"][2] > 0).size(),
				"length_beats": length_beats, "note_count": notes.size(),
				"playable": reason.is_empty(), "reason_key": reason, "reason": TranslationServer.translate(reason)})
			if empty: tracks[-1]["editor_empty_track"] = true
			elif not reason.is_empty():
				# Use every source voice for reading, including pitches outside the guitar range.
				tracks[-1]["string_count"] = 0
				var printed: Dictionary = tracks[-1].duplicate()
				printed["notes"] = _staff_notes(source_notes, division)
				tracks[-1]["score_bars"] = score_bars(printed, key_events, division)
	if tracks.is_empty(): return ScoreIssue.failure("MIDI_NO_NOTES", "此音轨没有可演奏的音符。")
	for track in tracks:
		if track["playable"]:
			track["max_fret"] = 0
			for note: Dictionary in track["notes"]: track["max_fret"] = maxi(int(track["max_fret"]), int(note["fret"]))
			track["first_note_beat"] = track["notes"][0]["beat"]
			track["string_count"] = OPEN_STRINGS.size()
			track["tuning"] = OPEN_STRINGS
		elif track.get("editor_empty_track", false) and int(track["program"]) in range(24, 32):
			track["string_count"] = OPEN_STRINGS.size()
			track["tuning"] = OPEN_STRINGS
		if track["playable"] or track.get("editor_empty_track", false):
			track["score_bars"] = score_bars(track, key_events, division)
		if track.has("score_bars"):
			track["score_bpm"] = track["bpm"]
			track["score_marks"] = _score_marks(track, parsed_tracks, division)
	var song := {"ok": true, "error": "", "format": "midi", "title": title, "tracks": tracks, "path": path,
		"source_sha256": source_sha256, "original_sha256": original_sha256}
	return {"song": song, "parsed_tracks": parsed_tracks, "division": division, "length_beats": length_beats}


static func _read_header(reader: Reader) -> Dictionary:
	if reader.take(4).get_string_from_ascii() != "MThd": return ScoreIssue.failure("MIDI_HEADER", "不是标准 MIDI 文件（缺少 MThd 文件头）。")
	var header_length := reader.number(4)
	if header_length < 6 or reader.position + header_length > reader.end: return ScoreIssue.failure("MIDI_HEADER_LENGTH", "MIDI 文件头长度无效。")
	var format := reader.number(2)
	var track_count := reader.number(2)
	var division := reader.number(2)
	reader.take(header_length - 6)
	if not reader.error.is_empty(): return ScoreIssue.failure(reader.error_code, reader.error)
	if format not in [0, 1]: return ScoreIssue.failure("MIDI_TYPE", "仅支持同步的 MIDI Type 0 / Type 1，暂不支持 Type 2。")
	if track_count <= 0 or (format == 0 and track_count != 1): return ScoreIssue.failure("MIDI_TRACK_COUNT", "MIDI 音轨数量与文件类型不符。")
	if division & 32768: return ScoreIssue.failure("MIDI_TIME_CODE", "暂不支持 SMPTE 时间码，请导出为 PPQN 拍点格式。")
	if division == 0: return ScoreIssue.failure("MIDI_TICK_DIVISION", "MIDI 每四分音符的 tick 数不能为零。")
	return {"ok": true, "track_count": track_count, "division": division}


static func _read_track_chunk(reader: Reader, index: int) -> Dictionary:
	if reader.take(4).get_string_from_ascii() != "MTrk": return ScoreIssue.failure("MIDI_TRACK_CHUNK", "音轨 %d 缺少 MTrk 区块。", index + 1)
	var length := reader.number(4)
	var bytes := reader.take(length)
	if not reader.error.is_empty(): return ScoreIssue.failure(reader.error_code, reader.error)
	return {"ok": true, "bytes": bytes}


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


static func _parse_track(bytes: PackedByteArray, track_index: int, capture_source_offsets := false, capture_editor_events := false) -> Dictionary:
	var reader := Reader.new(bytes)
	var tick := 0
	var running := 0
	var port := 0
	var name := ""
	var channels: Dictionary = {}
	var active: Dictionary = {}
	var fingerings: Dictionary = {}
	var tempos: Array[Dictionary] = []
	var meters: Array[Dictionary] = []
	var keys: Array[Dictionary] = []
	var notations: Array[Dictionary] = []
	var event_count := 0
	var note_on_count := 0
	var end_event_offset := bytes.size()
	var edits_offset := -1
	var edits_end := -1
	var edits_digest_offset := -1
	var edits_payload := PackedByteArray()
	var editor_track_channel := -1
	var unowned_meta := false
	var events: Array[Dictionary] = []
	var editor_events: Array[Dictionary] = []
	while reader.position < reader.end and reader.error.is_empty():
		var event_offset := reader.position
		event_count += 1
		if event_count > MAX_EVENTS: return ScoreIssue.failure("MIDI_EVENT_LIMIT", "事件数量过多，请拆分曲谱。")
		var delta := reader.vlq()
		var status_offset := reader.position
		tick += delta
		if not reader.error.is_empty(): break
		for fingering: Dictionary in fingerings.values():
			if int(fingering["tick"]) != tick:
				return ScoreIssue.failure("MIDI_FINGERING_ORDER", "吉他指法标记必须紧接同拍点、同通道的 Note On。")
		var status := reader.number(1)
		if status < 128:
			if running == 0: return ScoreIssue.failure("MIDI_RUNNING_STATUS", "遇到没有前置状态的 running status 数据。")
			reader.position -= 1
			status = running
		elif status < 240:
			running = status
		else:
			running = 0
		var editor_event := {}
		if capture_editor_events:
			editor_event = {"offset": event_offset, "status_offset": status_offset, "body": reader.position,
				"tick": tick, "status": status, "order": event_count}
			editor_events.append(editor_event)
		if status == 255:
			var type := reader.number(1)
			var length := reader.vlq()
			var payload_offset := reader.position
			var payload := reader.take(length)
			if not reader.error.is_empty(): break
			if type != 47 and type != 127:
				events.append({"tick": tick, "order": event_count, "channel": -1, "kind": "meta", "data": PackedByteArray([255, type]) + _vlq(length) + payload})
			if capture_source_offsets and type == 127 and (payload.size() < 4 or payload.slice(0, 4).get_string_from_ascii() not in [EDITOR_TRACK_MAGIC, FINGERING_MAGIC, FINGERING_EDITS_MAGIC]):
				unowned_meta = true
			if type == 47:
				if length != 0: return ScoreIssue.failure("MIDI_END_EVENT", "End of Track 事件长度无效。")
				end_event_offset = event_offset
				if capture_editor_events: editor_event["eot_end"] = reader.position
				reader.position = reader.end
			elif type == 3:
				name = payload.get_string_from_utf8().strip_edges()
			elif type == 33 and length == 1:
				port = int(payload[0])
			elif type in [1, 5, 6, 7]:
				var text := payload.get_string_from_utf8().strip_edges()
				if not text.is_empty():
					notations.append({"tick": tick, "kind": "lyric" if type == 5 else ("rehearsal" if type == 6 else "text"), "text": text})
			elif type == 81:
				if length != 3: return ScoreIssue.failure("MIDI_TEMPO_EVENT", "Set Tempo 事件长度必须为三字节。")
				var micros := (int(payload[0]) << 16) | (int(payload[1]) << 8) | int(payload[2])
				if micros == 0: return ScoreIssue.failure("MIDI_ZERO_TEMPO", "MIDI 速度不能为零。")
				tempos.append({"tick": tick, "bpm": 60000000.0 / micros})
				if capture_source_offsets:
					tempos[-1]["micros"] = micros
					tempos[-1]["payload_offset"] = payload_offset
			elif type == 88:
				if length != 4: return ScoreIssue.failure("MIDI_METER_EVENT", "Time Signature 事件长度必须为四字节。")
				meters.append({"tick": tick, "numerator": int(payload[0]), "denominator_power": int(payload[1])})
			elif type == 89 and length == 2:
				var fifths := payload.decode_s8(0)
				if absi(fifths) <= 7 and payload[1] <= 1:
					keys.append({"tick": tick, "signature": {"key_fifths": fifths,
						"key_mode": "minor" if payload[1] else "major"}})
			elif type == 127 and payload.size() >= 4:
				var magic := payload.slice(0, 4).get_string_from_ascii()
				if magic == EDITOR_TRACK_MAGIC and tick == 0 and payload.size() == 5 and payload[4] < 16:
					editor_track_channel = int(payload[4])
				elif magic == FINGERING_MAGIC:
					if length != 7 or payload[4] > 15 or payload[5] > 5 or payload[6] > MAX_EXPLICIT_FRET:
						return ScoreIssue.failure("MIDI_FINGERING_TAG", "吉他指法标记无效：需要 GIL1、通道、弦号和 0–15 品。")
					var channel := int(payload[4])
					if fingerings.has(channel):
						return ScoreIssue.failure("MIDI_FINGERING_DUPLICATE", "同一通道的吉他指法标记重复，缺少对应的 Note On。")
					fingerings[channel] = {"tick": tick, "string": int(payload[5]), "fret": int(payload[6])}
					if capture_source_offsets: fingerings[channel]["source_offset"] = event_offset
				elif magic == FINGERING_EDITS_MAGIC and delta == 0 and length >= FINGERING_EDITS_HEADER_SIZE \
						and (length - FINGERING_EDITS_HEADER_SIZE) % FINGERING_EDIT_SIZE == 0:
					edits_offset = event_offset
					edits_end = reader.position
					edits_digest_offset = payload_offset + FINGERING_EDITS_MAGIC.length()
					edits_payload = payload
		elif status in [240, 247]:
			var payload := reader.take(reader.vlq())
			events.append({"tick": tick, "order": event_count, "channel": -1, "kind": "sysex", "data": PackedByteArray([status]) + _vlq(payload.size()) + payload})
		elif status >= 240:
			return ScoreIssue.failure("MIDI_SYSTEM_STATUS", "包含不支持的系统状态 0x%02X。", status)
		else:
			var kind := status >> 4
			var channel := status & 15
			var key_offset := reader.position
			var first := reader.number(1)
			var second := 0 if kind in [12, 13] else reader.number(1)
			if first > 127 or second > 127: return ScoreIssue.failure("MIDI_CHANNEL_DATA", "MIDI 通道事件的数据字节无效。")
			var data := PackedByteArray([status, first])
			if kind not in [12, 13]: data.append(second)
			events.append({"tick": tick, "order": event_count, "port": port, "channel": channel, "kind": kind, "data": data})
			if capture_source_offsets and kind in [8, 9, 10]: events[-1]["key_offset"] = key_offset
			if kind == 11 and NoteOwnership.releases_channel(first):
				for active_key: int in active:
					if active_key >> 7 != port * 16 + channel: continue
					for attack: Dictionary in active[active_key]:
						if tick <= int(attack["tick"]): continue
						channels[channel]["notes"].append(_released_note(attack, tick, active_key & 127))
					active[active_key].clear()
			if kind not in [8, 9]: continue
			if not channels.has(channel): channels[channel] = {"notes": [], "reason": ""}
			var key := (port * 16 + channel) * 128 + first
			if kind == 9 and second > 0:
				var ports: Dictionary = channels[channel].get_or_add("ports", {})
				ports[port] = true
				if not active.has(key): active[key] = []
				note_on_count += 1
				var attack := {"tick": tick, "velocity": second, "order": event_count, "port": port, "midi_source_note_id": note_on_count}
				if capture_source_offsets:
					attack["on_offset"] = key_offset
				if capture_editor_events: editor_event["note_id"] = note_on_count
				if fingerings.has(channel):
					var fingering: Dictionary = fingerings[channel]
					if int(OPEN_STRINGS[int(fingering["string"])]) + int(fingering["fret"]) != first:
						return ScoreIssue.failure("MIDI_FINGERING_PITCH", "吉他指法与 MIDI 音高不一致，无法按指定弦位演奏。")
					attack["string"] = fingering["string"]
					attack["fret"] = fingering["fret"]
					if capture_source_offsets: attack["gil1_offset"] = fingering.source_offset
					fingerings.erase(channel)
				events[-1]["attack"] = attack
				active[key].append(attack)
			elif active.has(key) and not active[key].is_empty():
				var attack: Dictionary = active[key].pop_front()
				events[-1]["release_owner"] = track_index
				var start := int(attack["tick"])
				if tick <= start:
					channels[channel]["reason"] = "存在零时长音符，请在 MIDI 中设置音符结束时间。"
				else:
					var released := _released_note(attack, tick, first)
					if capture_source_offsets:
						released["off_offset"] = key_offset
						released["release_data"] = data
					channels[channel]["notes"].append(released)
	if not reader.error.is_empty(): return ScoreIssue.failure(reader.error_code, reader.error)
	if not fingerings.is_empty(): return ScoreIssue.failure("MIDI_FINGERING_ORDER", "吉他指法标记必须紧接同拍点、同通道的 Note On。")
	var pending := {}
	for key: int in active:
		if active[key].is_empty(): continue
		pending[key] = active[key]
		var part: Dictionary = channels[(key >> 7) & 15]
		if str(part.reason).is_empty(): part.reason = NoteOwnership.MISSING_RELEASE
	var track := {"ok": true, "name": name, "channels": channels, "tempos": tempos, "meters": meters, "keys": keys, "notations": notations,
		"end_tick": tick, "index": track_index, "events": events, "fingering_edits": {}, "edits_offset": end_event_offset,
		"editor_track_channel": editor_track_channel, "pending_attacks": pending}
	if capture_source_offsets:
		track["has_gil2"] = edits_offset >= 0
		track["unowned_meta"] = unowned_meta
	if capture_editor_events: track["editor_events"] = editor_events
	# The private event carries no time and is the final event before EOT.
	# A file edited elsewhere may retain it. Apply its ordinals only if the source track still matches.
	if edits_offset >= 0 and edits_end == end_event_offset:
		var original_bytes := bytes.slice(0, edits_offset) + bytes.slice(edits_end)
		track["original_bytes"] = original_bytes
		track["edits_offset"] = edits_offset
		if _sha256(original_bytes) == edits_payload.slice(4, FINGERING_EDITS_HEADER_SIZE):
			track["fingering_edits"] = _decode_fingering_edits(edits_payload, note_on_count)
			if capture_source_offsets:
				track["fingering_offsets"] = {"start": edits_offset, "end": edits_end, "digest": edits_digest_offset}
	return track


static func _released_note(attack: Dictionary, end_tick: int, midi: int) -> Dictionary:
	var note := attack.duplicate()
	note["end_tick"] = end_tick
	note["midi"] = midi
	return note


static func _decode_fingering_edits(payload: PackedByteArray, note_on_count: int) -> Dictionary:
	var edits := {}
	for offset in range(FINGERING_EDITS_HEADER_SIZE, payload.size(), FINGERING_EDIT_SIZE):
		var source_id := (int(payload[offset]) << 16) | (int(payload[offset + 1]) << 8) | int(payload[offset + 2])
		var string_index := int(payload[offset + 3])
		var fret := int(payload[offset + 4])
		if source_id < 1 or source_id > note_on_count or edits.has(source_id) or string_index >= OPEN_STRINGS.size() or fret > MAX_FRET:
			return {}
		edits[source_id] = {"string": string_index, "fret": fret}
	return edits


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
			return {"reason": "MIDI 拍号超出支持范围。"}
		var item := {"beat": float(event["tick"]) / division, "numerator": numerator, "denominator": 1 << power}
		if is_equal_approx(float(map[-1]["beat"]), float(item["beat"])): map[-1] = item
		elif map[-1]["numerator"] != numerator or map[-1]["denominator"] != item["denominator"]: map.append(item)
	return {"beats_per_bar": int(map[0]["numerator"]), "reason": "", "map": map}


static func _song_length(end: float, meters: Array) -> float:
	var last: Dictionary = meters[-1]
	var start := float(last["beat"])
	var width := float(last["numerator"]) * 4.0 / float(last["denominator"])
	return start + maxf(1.0, ceil((end - start) / width)) * width


static func _staff_notes(events: Array, division: int) -> Array[Dictionary]:
	var notes: Array[Dictionary] = []
	for event: Dictionary in events:
		notes.append({"beat": float(event.tick) / division, "duration_beats": float(event.end_tick - event.tick) / division,
			"midi": event.midi, "string": -1, "fret": -1})
	notes.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return a.beat < b.beat)
	return notes


static func _convert_notes(raw_notes: Array, division: int, edits: Dictionary) -> Dictionary:
	raw_notes.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		if a["tick"] != b["tick"]: return int(a["tick"]) < int(b["tick"])
		if a["midi"] != b["midi"]: return int(a["midi"]) < int(b["midi"])
		return int(a["order"]) < int(b["order"]))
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
		var assignment := _assign_edited_group(group, edits)
		if assignment.is_empty():
			reason = "此音轨包含无法在标准六弦吉他上同时演奏的音符，作为伴奏保留。"
			continue
		for voice in group.size():
			var raw := group[voice]
			var position: Dictionary = assignment[voice]
			notes.append({"beat": float(tick) / division, "duration_beats": float(int(raw["end_tick"]) - tick) / division,
				"midi": int(raw["midi"]), "string": position["string"], "fret": position["fret"], "midi_source_note_id": raw["midi_source_note_id"]})
			if raw.has("pitch_base_offset"): notes[-1]["pitch_base_offset"] = raw["pitch_base_offset"]
	return {"notes": notes, "reason": reason}


static func _assign_edited_group(group: Array[Dictionary], edits: Dictionary) -> Array:
	var automatic := _assign_strings(group)
	if automatic.is_empty() or edits.is_empty(): return automatic
	var edited: Array[Dictionary] = []
	var used := 0
	for index in range(group.size()):
		var note := group[index]
		var position: Dictionary = automatic[index]
		var edit: Dictionary = edits.get(note["midi_source_note_id"], {})
		if _position_matches(note, edit): position = edit
		var mask := 1 << int(position["string"])
		if used & mask: return automatic
		used |= mask
		edited.append(position)
	return edited


static func _assign_strings(group: Array[Dictionary], index := 0, used := 0, chosen: Array = []) -> Array:
	if index == group.size(): return chosen
	if group.size() > 6: return []
	var note := group[group.size() - index - 1]
	# Keep the established high-string / lowest-fret choice for single notes.
	# Backtrack only when a chord needs a different string assignment.
	for string_index in range(5, -1, -1):
		if used & (1 << string_index): continue
		var fret := int(note["midi"]) - int(OPEN_STRINGS[string_index])
		if note.has("string"):
			if string_index != int(note["string"]): continue
			fret = int(note["fret"])
		if fret < 0 or fret > MAX_FRET: continue
		var result := _assign_strings(group, index + 1, used | (1 << string_index), [{"string": string_index, "fret": fret}] + chosen)
		if not result.is_empty(): return result
	return []


static func fingering_choices(track: Dictionary, note_index: int, changes: Dictionary = {}) -> Array[Dictionary]:
	var choices: Array[Dictionary] = []
	var notes: Array = track.get("notes", [])
	if note_index < 0 or note_index >= notes.size(): return choices
	var note: Dictionary = notes[note_index]
	var first := note_index
	while first > 0 and notes[first - 1]["beat"] == note["beat"]: first -= 1
	var used := 0
	for index in range(first, notes.size()):
		var other: Dictionary = notes[index]
		if other["beat"] != note["beat"]: break
		if index == note_index: continue
		var position: Dictionary = changes.get(other["midi_source_note_id"], other)
		used |= 1 << int(position["string"])
	for string_index in range(OPEN_STRINGS.size() - 1, -1, -1):
		var fret := int(note["midi"]) - int(OPEN_STRINGS[string_index])
		if used & (1 << string_index) or fret < 0 or fret > MAX_FRET: continue
		choices.append({"string": string_index, "fret": fret})
	return choices


static func _position_matches(note: Dictionary, position: Dictionary) -> bool:
	var string_index = position.get("string", -1)
	var fret = position.get("fret", -1)
	return string_index is int and fret is int and string_index >= 0 and string_index < OPEN_STRINGS.size() \
		and fret >= 0 and fret <= MAX_FRET and int(OPEN_STRINGS[string_index]) + fret == int(note["midi"])


static func save_fingerings(path: String, track: Dictionary, changes: Dictionary, expected_sha256: String) -> Dictionary:
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null: return ScoreIssue.failure("SCORE_OPEN", "文件无法打开。")
	if file.get_length() > MAX_FILE_BYTES: return ScoreIssue.failure("SCORE_SIZE", "文件超过 16 MB，请拆分曲谱。")
	var source := file.get_buffer(file.get_length())
	file.close()
	if _sha256(source).hex_encode() != expected_sha256:
		return ScoreIssue.failure("MIDI_FINGERING_CHANGED", "曲谱文件已更改，请重新打开后再保存。")
	if changes.is_empty(): return {"ok": true, "error": "", "source_sha256": expected_sha256}
	var reader := Reader.new(source)
	var header := _read_header(reader)
	if not header["ok"]: return header
	var source_index := int(track.get("source_track_index", -1))
	if source_index < 0 or source_index >= int(header["track_count"]) or not track.get("playable", false):
		return ScoreIssue.failure("MIDI_FINGERING_POSITION", "此弦品无法用于所选音符。")
	var chunk_start := reader.position
	var chunk := {}
	for index in range(source_index + 1):
		chunk_start = reader.position
		chunk = _read_track_chunk(reader, index)
		if not chunk["ok"]: return chunk
	var parsed := _parse_track(chunk["bytes"], source_index)
	if not parsed["ok"]: return parsed
	var edits: Dictionary = parsed["fingering_edits"]
	if not _collect_fingering_edits(track["notes"], changes, edits):
		return ScoreIssue.failure("MIDI_FINGERING_POSITION", "此弦品无法用于所选音符。")
	var original_bytes: PackedByteArray = parsed.get("original_bytes", chunk["bytes"])
	var edits_offset := int(parsed["edits_offset"])
	var payload := FINGERING_EDITS_MAGIC.to_ascii_buffer() + _sha256(original_bytes)
	var ids := edits.keys()
	ids.sort()
	for source_id: int in ids:
		var position: Dictionary = edits[source_id]
		payload.append_array(_be(source_id, 3))
		payload.append(position["string"])
		payload.append(position["fret"])
	var track_bytes := original_bytes.slice(0, edits_offset) + PackedByteArray([0, 255, 127]) \
		+ _vlq(payload.size()) + payload + original_bytes.slice(edits_offset)
	var updated := source.slice(0, chunk_start) + _track_chunk_bytes(track_bytes) + source.slice(reader.position)
	updated = EditorRevision.refresh(source, updated)
	if updated.is_empty(): return ScoreIssue.failure("MIDI_FINGERING_SAVE", "无法保存弦品，请确认曲谱文件可写。")
	if updated.size() > MAX_FILE_BYTES: return ScoreIssue.failure("SCORE_SIZE", "文件超过 16 MB，请拆分曲谱。")
	var verified := _parse_track(track_bytes, source_index)
	if not verified["ok"]: return verified
	if verified["fingering_edits"] != edits:
		return ScoreIssue.failure("MIDI_FINGERING_POSITION", "此弦品无法用于所选音符。")
	return _replace_fingering_file(path, updated, expected_sha256)


static func _collect_fingering_edits(notes: Array, changes: Dictionary, edits: Dictionary) -> bool:
	var count := 0
	var beat := -1.0
	var used := 0
	for note: Dictionary in notes:
		if note["beat"] != beat:
			beat = note["beat"]
			used = 0
		var source_id: int = note["midi_source_note_id"]
		var position: Dictionary = changes.get(source_id, note)
		if changes.has(source_id):
			if not _position_matches(note, position): return false
			edits[source_id] = {"string": position["string"], "fret": position["fret"]}
			count += 1
		var mask := 1 << int(position["string"])
		if used & mask: return false
		used |= mask
	return count == changes.size()


static func _replace_fingering_file(path: String, bytes: PackedByteArray, expected_sha256: String) -> Dictionary:
	var absolute := ProjectSettings.globalize_path(path)
	var temporary := absolute.get_base_dir().path_join(".gg-midi-" + Crypto.new().generate_random_bytes(8).hex_encode() + ".tmp")
	var file := FileAccess.open(temporary, FileAccess.WRITE)
	if file == null: return ScoreIssue.failure("MIDI_FINGERING_SAVE", "无法保存弦品，请确认曲谱文件可写。")
	file.store_buffer(bytes)
	file.flush()
	var result := file.get_error()
	file.close()
	if result == OK and FileAccess.get_sha256(absolute) != expected_sha256:
		DirAccess.remove_absolute(temporary)
		return ScoreIssue.failure("MIDI_FINGERING_CHANGED", "曲谱文件已更改，请重新打开后再保存。")
	if result == OK: result = DirAccess.rename_absolute(temporary, absolute)
	if result != OK:
		DirAccess.remove_absolute(temporary)
		return ScoreIssue.failure("MIDI_FINGERING_SAVE", "无法保存弦品，请确认曲谱文件可写。")
	return {"ok": true, "error": "", "source_sha256": _sha256(bytes).hex_encode()}


# MIDI bends are channel-wide. Reuse their actual RPN range and pitch-wheel
# trajectory for every overlapping game note, just as the synth does.
static func _channel_pitch_changes(parsed: Array[Dictionary], channel: int, ports: Array = []) -> Array[Dictionary]:
	var events: Array[Dictionary] = []
	for track in parsed:
		for event: Dictionary in track["events"]:
			if event["channel"] == channel and event["kind"] is int and event["kind"] in [11, 14] \
					and (ports.is_empty() or event.port in ports):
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


static func _channel_programs(parsed: Array[Dictionary], channel: int, ports: Array) -> Array[Dictionary]:
	var programs: Array[Dictionary] = []
	for track in parsed:
		for event: Dictionary in track["events"]:
			if event["channel"] == channel and event["kind"] is int and event["kind"] == 12 and event.port in ports:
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


static func _track_chunk_bytes(bytes: PackedByteArray) -> PackedByteArray:
	return "MTrk".to_ascii_buffer() + _be(bytes.size(), 4) + bytes


static func _sha256(bytes: PackedByteArray) -> PackedByteArray:
	var context := HashingContext.new()
	context.start(HashingContext.HASH_SHA256)
	context.update(bytes)
	return context.finish()


static func _write_backing(song: Dictionary, parsed: Array[Dictionary], division: int, length_beats: float, cache_root: String) -> String:
	var script_path := "res://scripts/midi_chart.gd"
	var revision := FileAccess.get_sha256(script_path) if FileAccess.file_exists(script_path) else str(ProjectSettings.get_setting("application/config/version"))
	var cache_key := (IMPORT_VERSION + ProjectSettings.globalize_path(song["path"]) + str(song["original_sha256"]) + revision).sha256_text()
	var directory := ProjectSettings.globalize_path(cache_root.path_join(cache_key))
	if DirAccess.make_dir_recursive_absolute(directory) != OK: return "无法保存伴奏关联。"
	var stems: Array[Dictionary] = []
	var length_tick := roundi(length_beats * division)
	var stem_tracks: Array = song["tracks"].filter(func(track: Dictionary) -> bool: return not track.get("editor_empty_track", false))
	for track: Dictionary in stem_tracks:
		var events: Array[Dictionary] = []
		var source_index := int(track["source_track_index"])
		var channel := int(track["channel"])
		var ports: Array = track.get("source_ports", [0])
		for source in parsed:
			for event: Dictionary in source["events"]:
				var kind: Variant = event["kind"]
				var keep := false
				if kind is int:
					# Channel state is shared across SMF1 tracks; notes remain per stem.
					keep = int(event["channel"]) == channel and event.port in ports and (kind not in [8, 9] or
						int(event.get("release_owner", source["index"])) == source_index)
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
			if file == null: return "无法保存伴奏关联。"
			file.store_buffer("MThd".to_ascii_buffer() + _be(6, 4) + _be(0, 2) + _be(1, 2) + _be(division, 2) + "MTrk".to_ascii_buffer() + _be(bytes.size(), 4) + bytes)
		var stem := track.duplicate()
		for key in ["notes", "score_bars", "score_marks", "score_bpm", "tempo_map", "meter_map", "reason", "program_changes", "max_fret"]: stem.erase(key)
		stem.merge({"kind": "midi", "midi_path": midi_path, "volume": 1.0, "pan": 0.5,
			"muted": false, "solo": false, "note_count": track["source_note_count"]}, true)
		stems.append(stem)
	var first: Dictionary = song["tracks"][0]
	song["backing"] = {"tracks": stems, "bpm": first["bpm"], "tempo_map": first["tempo_map"],
		"meter_map": first["meter_map"], "length_beats": length_beats, "division": division,
		"import_manifest": directory.path_join("song.json"), "combined_midi_available": true,
		"midi_path": ProjectSettings.globalize_path(song["path"])}
	# MIDI is decoded from the original file. This cache only feeds the renderer.
	var text := JSON.stringify({"ok": song.ok, "backing": song.backing})
	var manifest: String = song["backing"]["import_manifest"]
	if not FileAccess.file_exists(manifest) or FileAccess.get_file_as_string(manifest) != text:
		var file := FileAccess.open(manifest, FileAccess.WRITE)
		if file == null: return "无法保存伴奏关联。"
		file.store_string(text)
	return ""
