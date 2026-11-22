class_name PlayerCareer
extends RefCounted
## Owns one player's active attempt; only finalized results reach the profile file.

const ProfileStore = preload("res://scripts/player_profile_store.gd")
const CollectionCatalog = preload("res://scripts/collection_catalog.gd")
var store := ProfileStore.new()
var active_id := ""
var attempt: Dictionary = {}
var pending_record: Dictionary = {}
var error := ""
var _active_stats: Dictionary = {}
var _stats_player := ""
var _stats_revision := -1


func initialize(folder: String, preferred_id := "") -> bool:
	store.root_path = folder
	var loaded: bool = store.load_profiles()
	var profiles: Array[Dictionary] = store.list_profiles()
	active_id = ""
	if store.has_profile(preferred_id):
		active_id = preferred_id
	elif not profiles.is_empty():
		active_id = str(profiles[0]["id"])
	error = store.error
	return loaded


func select_player(id: String) -> bool:
	if not store.has_profile(id): return false
	if not pending_record.is_empty():
		error = "上一轮成绩尚未保存，请先处理存档错误。"
		return false
	# A switch explicitly discards this attempt, without touching prior history.
	attempt.clear()
	active_id = id
	return true


func begin_attempt(context: Dictionary) -> bool:
	error = ""
	if not attempt.is_empty():
		error = "上一轮成绩尚未保存，请先处理存档错误。"
		return false
	if bool(context.get("simulation", false)) or str(context.get("kind", "")) != "song":
		return false
	if not store.has_profile(active_id):
		error = "请先创建或选择玩家。"
		return false
	var id := Crypto.new().generate_random_bytes(16).hex_encode()
	attempt = context.duplicate(true)
	attempt.merge({"id": id, "session_id": id, "player_id": active_id,
		"started_at": Time.get_datetime_string_from_system(), "tempo_changes": []}, true)
	return true


func note_tempo(bpm: float, beat: float) -> void:
	if attempt.is_empty(): return
	var changes: Array = attempt["tempo_changes"]
	var previous := float(attempt.get("bpm_start", bpm)) if changes.is_empty() else float(changes[-1]["bpm"])
	if is_equal_approx(previous, bpm): return
	changes.append({"beat": beat, "bpm": bpm})


func _record(id: String, status: String, summary: Dictionary, reason: String) -> Dictionary:
	var record := attempt.duplicate(true)
	record.merge(summary.duplicate(true), true)
	# Start context owns identity, while the mode and BPM can change during play.
	for key in ["session_id", "player_id", "kind", "song_id", "title", "started_at", "bpm_start", "track_name"]:
		if attempt.has(key): record[key] = attempt[key]
	record["tempo_changes"] = attempt["tempo_changes"].duplicate(true)
	record.merge({"id": id, "status": status, "reason": reason, "ended_at": Time.get_datetime_string_from_system()}, true)
	return record


func _write_record(record: Dictionary) -> bool:
	if not store.append_record(str(record["player_id"]), record):
		pending_record = record
		error = store.error
		return false
	pending_record = {}
	error = ""
	return true


func retry_pending_round() -> bool:
	if pending_record.get("reason", "") != "loop_round": return true
	return _write_record(pending_record)


func save_loop_round(snapshot: Dictionary) -> bool:
	if attempt.is_empty(): return true
	if not retry_pending_round(): return false
	if not pending_record.is_empty(): return false # A final result already owns this attempt.
	var round_number := int(snapshot["loop_round"])
	var id := "%s:round:%d" % [attempt["session_id"], round_number]
	return _write_record(_record(id, "complete", snapshot, "loop_round"))


func finish_attempt(status: String, summary: Dictionary, reason := "") -> bool:
	error = ""
	if attempt.is_empty(): return true
	if status not in ["complete", "unfinished"] or not retry_pending_round(): return false
	var record := pending_record
	if record.is_empty(): record = _record(str(attempt["id"]), status, summary, reason)
	if not _write_record(record): return false
	attempt.clear()
	return true


func discard_attempt() -> void:
	attempt.clear()
	pending_record.clear()


func all_stats() -> Dictionary:
	var result := {}
	for profile: Dictionary in store.list_profiles():
		result[str(profile["id"])] = stats(profile)
	return result


## Read-only projection for the home and song list. Successful store writes
## replace their profile, so idle page changes can reuse the previous result.
func active_stats() -> Dictionary:
	if _stats_player != active_id or _stats_revision != store.revision:
		_active_stats = stats(store.get_profile(active_id))
		_stats_player = active_id
		_stats_revision = store.revision
	return _active_stats


static func stats(profile: Dictionary) -> Dictionary:
	var result := {"songs": _empty_stats(), "history": [], "best_by_song": []}
	var songs := {}
	var sessions := {}
	var bests := {}
	var records: Array = profile.get("records", [])
	for saved: Dictionary in records:
		if saved.get("kind", "") not in ["song", "open_strings"]: continue
		# Normalize legacy records for display without rewriting the player file.
		var record := saved.duplicate(true)
		record["kind"] = "song"
		var totals: Dictionary = result["songs"]
		result["history"].append(record)
		if record.get("status", "") != "complete":
			totals["unfinished_count"] += 1
			continue
		if not is_complete_song(record): continue
		var session := str(record.get("session_id", record.get("id", "")))
		sessions[session] = true
		totals["completed_count"] = sessions.size()
		totals["best_score"] = maxi(int(totals["best_score"]), int(record.get("score", 0)))
		totals["best_combo"] = maxi(int(totals["best_combo"]), int(record.get("best_combo", 0)))
		var song_id := str(record.get("song_id", ""))
		var book_score := CollectionCatalog.history_entry(song_id)
		if not book_score.is_empty(): song_id = book_score.id
		songs[song_id] = true
		var rating := primary_rating(record)
		if rating >= 0.0:
			totals["best_performance_percent"] = maxf(float(totals["best_performance_percent"]), rating)
			if not bests.has(song_id) or rating > primary_rating(bests[song_id]):
				var best := record.duplicate(true)
				if not book_score.is_empty():
					best["song_id"] = song_id
					best["title"] = book_score.title
				bests[song_id] = best
	result["songs"]["song_count"] = songs.size()
	result["history"].reverse()
	for record: Dictionary in bests.values(): result["best_by_song"].append(record)
	result["best_by_song"].sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return str(a.get("title", "")).naturalnocasecmp_to(str(b.get("title", ""))) < 0)
	return result


static func is_complete_song(record: Dictionary) -> bool:
	return record.get("status", "") == "complete" and not bool(record.get("partial_song", false))


static func primary_rating(record: Dictionary) -> float:
	if record.get("mode", "") == "wait" and record.has("fluency_percent"): return float(record["fluency_percent"])
	return float(record.get("performance_percent", -1.0))


static func _empty_stats() -> Dictionary:
	return {"song_count": 0, "completed_count": 0, "best_score": 0, "best_performance_percent": -1.0, "best_combo": 0, "unfinished_count": 0}
