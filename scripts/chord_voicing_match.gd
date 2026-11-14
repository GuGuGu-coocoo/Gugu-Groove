extends RefCounted
## Score-side harmony only. A plan identifies which written pitch classes
## distinguish this voicing. Actual notes still come from the measured attack.
const INTERVALS := {
	"": [0,4,7], "m": [0,3,7], "dim": [0,3,6], "aug": [0,4,8],
	"sus2": [0,2,7], "sus4": [0,5,7], "6": [0,4,7,9], "m6": [0,3,7,9],
	"7": [0,4,7,10], "maj7": [0,4,7,11], "m7": [0,3,7,10], "mMaj7": [0,3,7,11],
	"dim7": [0,3,6,9], "m7♭5": [0,3,6,10], "7b5": [0,4,6,10], "7#5": [0,4,8,10],
	"add9": [0,2,4,7], "madd9": [0,2,3,7], "7sus4": [0,5,7,10],
	"9": [0,2,4,7,10], "maj9": [0,2,4,7,11], "m9": [0,2,3,7,10],
	"7b9": [0,1,4,7,10], "7#9": [0,3,4,7,10],
}
const LETTERS := {"C":0, "D":2, "E":4, "F":5, "G":7, "A":9, "B":11}
static var _unlabelled := {}


static func _mask(root: int, intervals: Array) -> int:
	var result := 0
	for interval: int in intervals: result |= 1 << ((root + interval) % 12)
	return result


static func _pitch_name(text: String) -> int:
	if text.is_empty() or not LETTERS.has(text[0]): return -1
	var step: int = LETTERS[text[0]]
	if text.ends_with("#"): step += 1
	elif text.ends_with("b"): step -= 1
	return posmod(step, 12)


static func _root_length(text: String) -> int:
	return 2 if text.length() >= 2 and text[1] in ["b", "#"] else 1


static func _named_root(label: String, written: int, bass: int) -> int:
	var parts := label.strip_edges().replace("♯", "#").replace("♭", "b").split("/")
	if parts.size() > 2 or parts[0].is_empty(): return -1
	if parts.size() == 2 and (parts[1].length() != _root_length(parts[1]) or _pitch_name(parts[1]) != bass % 12): return -1
	var n := _root_length(parts[0])
	var root := _pitch_name(parts[0].left(n))
	if root < 0: return -1
	var suffix := parts[0].substr(n)
	var aliases := {"maj":"", "M":"", "M7":"maj7", "M9":"maj9", "min":"m", "-":"m", "sus":"sus4",
		"+":"aug", "°":"dim", "°7":"dim7", "m7b5":"m7♭5", "ø7":"m7♭5", "7+5":"7#5"}
	var quality: String = aliases.get(suffix, suffix)
	if not INTERVALS.has(quality): return -1
	var tones := _mask(root, INTERVALS[quality])
	var fifth := 1 << ((root + 7) % 12)
	# A chart may already omit its natural fifth. Other absent or conflicting
	# defining tones make the label unreliable for this particular attack.
	return root if written == tones or written == (tones & ~fifth) else -1


static func plans(notes: Array[Dictionary]) -> Dictionary:
	var result := {}
	if _unlabelled.is_empty():
		for root in 12:
			for intervals: Array in INTERVALS.values():
				var mask := _mask(root, intervals)
				# Inversions can have competing names, e.g. C6 and Am7.
				if _unlabelled.get(mask, root) != root: _unlabelled[mask] = -1
				else: _unlabelled[mask] = root
	var start := 0
	while start < notes.size():
		var end := start + 1
		while end < notes.size() and notes[end].beat == notes[start].beat: end += 1
		if end - start >= 3:
			var plan := _plan_group(notes, start, end)
			if not plan.is_empty(): result[notes[start].beat] = plan
		start = end
	return result


static func _plan_group(notes: Array[Dictionary], start: int, end: int) -> Dictionary:
	var written := 0
	var bass := 128
	var label := ""
	var group: Variant = notes[start].get("attack_group")
	var pitches: Array[int] = []
	var technique_pitches: Array[int] = []
	for i in range(start, end):
		var note := notes[i]
		if note.get("attack_group") != group or not note.get("attack_required", true) or note.get("score_assist", false): return {}
		if note.get("staff_id", 0) != notes[start].get("staff_id", 0) or note.get("source_voice_index", 0) != notes[start].get("source_voice_index", 0): return {}
		var name := str(note.get("chord_name", "")).strip_edges()
		if not name.is_empty():
			if not label.is_empty() and name != label: return {}
			label = name
		if not note.get("pitch_required", true): continue
		var midi := int(note.midi)
		if not note.get("techniques", []).is_empty() and not technique_pitches.has(midi): technique_pitches.append(midi)
		for p: Dictionary in note.get("pitch_curve", []):
			if absf(float(p.midi) - midi) > 0.01: return {}
		if not pitches.has(midi): pitches.append(midi)
		written |= 1 << (midi % 12)
		bass = mini(bass, midi)
	if pitches.size() < 3: return {}
	var root := _named_root(label, written, bass) if not label.is_empty() else int(_unlabelled.get(written, -1))
	if root < 0: return {}
	return {"root": root, "required": written & ~(1 << ((root + 7) % 12)), "bass": bass, "midis": pitches, "technique_midis": technique_pitches, "voices": end - start}


static func final_attack(pitch: Dictionary) -> bool:
	return bool(pitch.get("recognition_measured", false)) and bool(pitch.get("recognition_final", false)) \
		and pitch.has("onset_notes") and (not pitch.has("onset_evidence") or bool(pitch.get("onset_evidence_complete", false)))


static func covers(plan: Dictionary, observed: Array[int]) -> bool:
	if plan.is_empty() or not observed.has(int(plan.bass)): return false
	for midi: int in plan.technique_midis:
		if not observed.has(midi): return false
	var mask := 0
	for midi in observed: mask |= 1 << (midi % 12)
	return (mask & int(plan.required)) == int(plan.required)
