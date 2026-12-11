extends RefCounted
## The lab receives 30 Hz snapshots. Keep brief gaps and one-frame replacements
## from making a played note or voicing disappear while the player reads it.
class Reading:
	const CHANGE_SECONDS := 0.06
	const RELEASE_SECONDS := 0.24
	var value: Dictionary = {}
	var _key := ""
	var _last_seen := 0.0
	var _candidate := ""
	var _candidate_since := 0.0

	func observe(key: String, data: Dictionary, now: float) -> void:
		if key != _candidate:
			_candidate = key
			_candidate_since = now
		if key != _key and now - _last_seen >= RELEASE_SECONDS:
			_key = ""
			value = {}
		if key.is_empty(): return
		if _key.is_empty() or key == _key or now - _candidate_since >= CHANGE_SECONDS:
			_key = key
			_last_seen = now
			value = data


var single := Reading.new()
var harmony := Reading.new()
var latest_lane: Dictionary = {}


func update(lane: Dictionary, now: float) -> void:
	latest_lane = lane
	var note := str(lane.get("note", "—"))
	single.observe(note if lane.get("pitch_stable", false) and note != "—" else "", lane, now)
	var voices: Array = lane.get("notes", []).filter(func(voice: Dictionary) -> bool: return voice.get("stable", false))
	voices.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return a.midi < b.midi)
	var notes := " · ".join(voices.map(func(voice: Dictionary) -> String: return str(voice.note)))
	var chord: Dictionary = lane.get("chord", {})
	var name := str(chord.get("name", "—"))
	# The chord and its observed voices must always come from the same snapshot.
	# Carrying individual voices across frames would invent notes in the next grip.
	var key := "" if notes.is_empty() and name in ["—", "已关闭"] else notes + "/" + name
	harmony.observe(key, {"notes": notes, "voices": voices, "chord": chord}, now)
