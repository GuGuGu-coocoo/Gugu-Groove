class_name PlayerCareer
extends RefCounted
## Owns one player's active attempt; only finalized results reach the profile file.

const ProfileStore = preload("res://scripts/player_profile_store.gd")
const ProfileMerge = preload("res://scripts/player_profile_merge.gd")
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
	if store.has_profile(preferred_id) or store.has_conflict(preferred_id):
		active_id = preferred_id
	elif not profiles.is_empty():
		active_id = str(profiles[0]["id"])
	error = store.error
	return loaded


func select_player(id: String) -> bool:
	if not store.has_profile(id): return false
	if has_pending_save():
		error = "上一轮成绩尚未保存，请先处理存档错误。"
		return false
	# A switch explicitly discards this attempt, without touching prior history.
	attempt.clear()
	active_id = id
	return true


func begin_attempt(context: Dictionary) -> bool:
	error = ""
	if bool(context.get("simulation", false)) or str(context.get("kind", "")) != "song": return false
	if store.has_conflict(active_id):
		error = "存档存在未处理的差异，两方数据均已保留，请在玩家页面选择。"
		return false
	if not attempt.is_empty():
		error = "上一轮成绩尚未保存，请先处理存档错误。"
		return false
	if not store.has_profile(active_id):
		error = "请先创建或选择玩家。"
		return false
	var id := Crypto.new().generate_random_bytes(16).hex_encode()
	attempt = context.duplicate(true)
	attempt.merge({"id": id, "session_id": id, "player_id": active_id,
		"started_at": Time.get_datetime_string_from_system(), "tempo_changes": []}, true)
	return true


func has_pending_save() -> bool:
	return not pending_record.is_empty() or not store.conflict_ids().is_empty()


func refresh_profiles() -> bool:
	var loaded := store.load_profiles()
	if attempt.is_empty() and pending_record.is_empty() and not store.has_profile(active_id) and not store.has_conflict(active_id):
		var profiles := store.list_profiles()
		active_id = "" if profiles.is_empty() else str(profiles[0].id)
	error = store.error
	return loaded


func resolve_save_conflict(id: String, action: String) -> Dictionary:
	var result := store.resolve_conflict(id, action)
	if not result.get("ok", false):
		error = store.error
		return result
	var destination := str(result.id)
	var pending_saved := false
	for record: Dictionary in store.get_profile(destination).get("records", []):
		if ProfileMerge.same(record, pending_record):
			pending_saved = true
			break
	if str(pending_record.get("player_id", "")) == id and pending_saved:
		var was_round: bool = pending_record.get("reason", "") == "loop_round"
		pending_record.clear()
		if not was_round: attempt.clear()
		elif not attempt.is_empty(): attempt["player_id"] = destination
	active_id = destination
	error = ""
	return result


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
	for key in ["session_id", "player_id", "kind", "song_id", "title", "song_author", "started_at", "bpm_start",
			"track_id", "track_name", "track_song_id", "track_note_count", "track_number", "track_channel"]:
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


## Read-only projection for the home and song library. Successful store writes
## replace their profile, so idle page changes can reuse the previous result.
func active_stats() -> Dictionary:
	if _stats_player != active_id or _stats_revision != store.revision:
		_active_stats = stats(store.get_profile(active_id))
		_stats_player = active_id
		_stats_revision = store.revision
	return _active_stats


func best_track_rating(song_id: String, track_id: String, legacy_names: PackedStringArray, mode: String) -> float:
	var current_id := _canonical_song_id(song_id)
	var song_bests: Dictionary = active_stats().best_by_track.get(current_id, {})
	var bests: Dictionary = song_bests.get(mode, {})
	var rating := float(bests.get("id:" + track_id, -1.0))
	if _new_editor_part(track_id): return rating
	for name in legacy_names:
		rating = maxf(rating, float(bests.get("name:" + name, -1.0)))
	return rating


static func _canonical_song_id(id: String) -> String:
	return str(CollectionCatalog.history_entry(id).get("id", id))


static func _new_editor_part(id: String) -> bool:
	return id.begins_with("xml-track:") or id.begins_with("gp-editor-track:") or id.begins_with("midi-editor-track:")


## A result is compared with the committed profile after any on-disk merge.
func is_new_track_record(player_id: String, attempt_id: String, legacy_names: PackedStringArray) -> bool:
	var records: Array = store.get_profile(player_id).get("records", [])
	var result: Dictionary = {}
	for record: Dictionary in records:
		if record["id"] == attempt_id:
			result = record
			break
	if not is_complete_song(result): return false
	var mode := _track_record_mode(result)
	var rating := primary_rating(result)
	if mode.is_empty() or rating <= 0.0: return false
	var song_id := _canonical_song_id(result.get("track_song_id", result["song_id"]))
	var track_id := str(result.get("track_id", ""))
	for previous: Dictionary in records:
		if previous["id"] == attempt_id or not is_complete_song(previous) or _track_record_mode(previous) != mode: continue
		if primary_rating(previous) < rating: continue
		var previous_song_id: String = previous.get("track_song_id", previous["song_id"])
		if _canonical_song_id(previous_song_id) != song_id: continue
		var previous_track_id := str(previous.get("track_id", ""))
		if not previous_track_id.is_empty():
			if previous_track_id == track_id: return false
		elif not _new_editor_part(track_id) and str(previous.get("track_name", "")) in legacy_names:
			return false
	return true


static func _track_record_mode(record: Dictionary) -> String:
	if bool(record.get("loop_enabled", false)): return ""
	var mode := str(record.get("mode", ""))
	if mode == "normal" or (mode == "wait" and record.has("fluency_percent")): return mode
	return ""


static func stats(profile: Dictionary) -> Dictionary:
	var result := {"songs": _empty_stats(), "history": [], "best_by_song": [], "best_by_track": {}}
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
			var track_id := str(record.get("track_id", ""))
			var track_name := str(record.get("track_name", ""))
			var mode := _track_record_mode(record)
			var key := "name:" + track_name if track_id.is_empty() and not track_name.is_empty() else "id:" + track_id
			var track_song_id := _canonical_song_id(str(record.track_song_id)) if record.has("track_song_id") else song_id
			var song_bests: Dictionary = result.best_by_track.get_or_add(track_song_id, {})
			# Library captions also count completed modes without a practice-mode
			# record, including historical entries that omitted the instrument.
			var library: Dictionary = song_bests.get_or_add("library", {})
			library[key] = maxf(rating, float(library.get(key, -1.0)))
			if not mode.is_empty() and (not track_id.is_empty() or not track_name.is_empty()):
				var track_bests: Dictionary = song_bests.get_or_add(mode, {})
				track_bests[key] = maxf(rating, float(track_bests.get(key, -1.0)))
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
