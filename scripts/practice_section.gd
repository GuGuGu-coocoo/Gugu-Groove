extends RefCounted
## Clip playable evidence to a half-open range on the unfolded song timeline.

static func notes(source: Array[Dictionary], first: float, end: float) -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	var previous_inside := {}
	for original in source:
		var attack := float(original["beat"])
		if attack >= end: break
		# A tied chain inherits the side of the boundary that owned its attack.
		var voice := Vector2i(int(original.get("staff_id", 0)), int(original["string"]))
		var tie := bool(original.get("tie_continuation", original.get("techniques", []).has("tie") and not bool(original.get("attack_required", true))))
		var inherited: bool = tie and not previous_inside.get(voice, false)
		var boundary_legato: bool = not previous_inside.get(voice, false) and not bool(original.get("attack_required", true))
		previous_inside[voice] = attack >= first and not inherited
		var release := attack + float(original["duration_beats"])
		var start := maxf(first, attack)
		if release <= start: continue
		var note := original.duplicate()
		note["beat"] = start
		note["duration_beats"] = minf(release, end) - start
		if boundary_legato: note["boundary_legato"] = true
		if attack < first or inherited:
			if not bool(original.get("pitch_required", true)): continue
			note["carry_in"] = true
			note["attack_required"] = false
		if note.has("pitch_curve") and (attack < first or release > end):
			note["pitch_curve"] = _clip_curve(original["pitch_curve"], start - attack, minf(release, end) - attack)
		result.append(note)
	return result


static func _clip_curve(curve: Array, start: float, end: float) -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	if curve.is_empty(): return result
	result.append({"beat": 0.0, "midi": _interpolate(curve, start)})
	for point: Dictionary in curve:
		var beat := float(point["beat"])
		if beat > start and beat < end:
			result.append({"beat": beat - start, "midi": float(point["midi"])})
	result.append({"beat": end - start, "midi": _interpolate(curve, end)})
	return result


static func _interpolate(curve: Array, beat: float) -> float:
	var previous: Dictionary = curve[0]
	for point: Dictionary in curve:
		if beat <= float(point["beat"]):
			var span := float(point["beat"]) - float(previous["beat"])
			return lerpf(float(previous["midi"]), float(point["midi"]), clampf((beat - float(previous["beat"])) / span, 0, 1)) if span > 0 else float(point["midi"])
		previous = point
	return float(previous["midi"])
