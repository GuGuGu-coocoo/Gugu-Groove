extends RefCounted
## Project only the visible fields. A card never receives the save, IDs or paths.
const Locale = preload("res://scripts/ui_locale.gd")
const Career = preload("res://scripts/player_career.gd")
const Instruments = preload("res://scripts/midi_instruments.gd")


static func overview(songs: Dictionary) -> Dictionary:
	return {"kind": "career", "stats": [
		[str(int(songs.get("song_count", 0))), Locale.message("player.share.songs")],
		[str(int(songs.get("completed_count", 0))), Locale.message("player.share.plays")],
		[str(int(songs.get("best_combo", 0))), Locale.message("最长连击")],
		[_percent(songs.get("best_performance_percent", -1.0)), Locale.message("生涯最高评分")],
	]}


static func song(group: Dictionary) -> Dictionary:
	var best: bool = not group.best_record.is_empty()
	var record: Dictionary = group.best_record if best else group.records.front()
	var data := _music(record)
	data.kind = "song"
	data.context = Locale.message("player.share.best_run" if best else "player.share.latest") + "  ·  " + mode(record)
	if not best: data.context += "  ·  " + status(record)
	data.stats = [
		[_percent(group.best_rating), Locale.message("player.share.best")],
		[str(group.sessions.size()), Locale.message("player.share.plays")],
		[str(int(group.best_combo)), Locale.message("最长连击")],
	]
	return data


static func performance(record: Dictionary) -> Dictionary:
	var data := _music(record)
	var wait: bool = record.get("mode") == "wait" and record.has("fluency_percent")
	data.kind = "record"
	data.context = mode(record) + "  ·  " + status(record)
	data.stats = [
		[_percent(Career.primary_rating(record)), Locale.message("流畅度" if wait else "演奏评分")],
		[_percent(record.get("accuracy_percent", -1.0)), Locale.message("player.share.accuracy")] if wait else
			[str(int(record.score)), Locale.message("player.share.points")],
		[str(int(record.best_combo)), Locale.message("最长连击")],
	]
	return data


static func _music(record: Dictionary) -> Dictionary:
	var count := str(int(record.track_note_count)) if record.has("track_note_count") else "—"
	var seconds := _duration(float(record.played_seconds)) if record.has("played_seconds") else "—"
	return {
		"date": Locale.date_time(str(record.get("ended_at", ""))),
		"track": track_label(record),
		"conditions": [
			[tempo(record), "BPM"],
			[count, Locale.message("player.share.notes")],
			[seconds, Locale.message("player.share.time")],
		],
	}


static func track_label(record: Dictionary, compact := false) -> String:
	var number := int(record.get("track_number", 0))
	var name := str(record.get("track_name", "")).strip_edges()
	if number > 0 and name == "音轨 %d" % number: name = ""
	var label := Instruments.part_name({"name": name})
	if number > 0:
		var prefix := Locale.message("音轨 %d", number)
		label = prefix + ("  ·  " + label if not label.is_empty() else "")
	elif not compact:
		label = Locale.message("player.share.track", {"name": label if not label.is_empty() else "—"})
	if record.has("track_channel"): label += Locale.message(" · 通道 %d", int(record.track_channel))
	return label


static func status(record: Dictionary) -> String:
	var title := Locale.message("未完成")
	if record.get("status") == "complete":
		title = Locale.message("片段完成" if record.get("partial_song", false) else "完成")
	if record.get("loop_enabled", false) and record.has_all(["loop_round", "start_bar", "end_bar"]):
		title += " · " + Locale.message("第 %d 轮 · 第 %d–%d 小节", [int(record.loop_round), int(record.start_bar), int(record.end_bar)])
	return title


static func mode(record: Dictionary) -> String:
	var wait: bool = record.get("mode") == "wait"
	if record.get("loop_enabled", false) or record.get("mode") == "loop":
		return Locale.message("循环练习") + (" · " + Locale.message("等待模式") if wait else "")
	return Locale.message("等待模式" if wait else "普通演奏")


static func tempo(record: Dictionary, with_unit := false) -> String:
	var start := float(record.get("round_bpm_start", record.get("bpm_start", 0.0)))
	if start <= 0: return "—"
	var end := float(record.get("bpm_end", start))
	var changed := not is_equal_approx(start, end) or bool(record.get("round_tempo_changed", not record.get("tempo_changes", []).is_empty()))
	if with_unit:
		return Locale.message("变速 %.1f → %.1f BPM", [start, end]) if changed else Locale.render("%.1f BPM", start)
	if not changed: return _bpm(start)
	return _bpm(start) + " → " + _bpm(end)


static func _bpm(value: float) -> String:
	return str(roundi(value)) if is_equal_approx(value, roundf(value)) else Locale.decimal(value)


static func _percent(value: float) -> String:
	return Locale.percent(value, 1) if value >= 0.0 else "—"


static func _duration(seconds: float) -> String:
	var total := roundi(seconds)
	@warning_ignore("integer_division")
	var minutes := total / 60
	if minutes < 60: return "%d:%02d" % [minutes, total % 60]
	@warning_ignore("integer_division")
	return "%d:%02d:%02d" % [minutes / 60, minutes % 60, total % 60]
