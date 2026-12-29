extends RefCounted
## Points and opportunities available in a round, or up to a playback position.
## Reads the prepared chart without retaining notes, changing grades or reading a clock.

const Score = preload("res://scripts/performance_score.gd")
const TechniqueBonus = preload("res://scripts/technique_bonus.gd")

class Totals:
	var gradeable_count := 0
	var attack_targets := 0
	var required_seconds := 0.0
	var technique_opportunities := 0
	var good_reference := 0.0
	var score_max := 0


static func measure(chart: Array[Dictionary], chords: Dictionary, techniques: TechniqueBonus,
		seconds_at: Callable, stop: float = INF, started := true) -> Totals:
	var totals := Totals.new()
	var reached_only := stop != INF
	var accepted_indices := {}
	var maximum := 0.0
	for note in chart:
		var index := int(note.score_index)
		# A technique can use any accepted string. A chord only scores once.
		if reached_only and note.accepted: accepted_indices[index] = true
		if int(note.get("score_chord", index)) != index: continue
		if reached_only and (float(note.beat) > stop or not started):
			var judged_early := note.has("bucket_grade") if note.has("score_chord") else bool(note.accepted)
			if not judged_early: continue
		if not note.get("carry_in", false) and not note.get("continuous_tie", false): totals.gradeable_count += 1
		var duration := target_seconds(note, chart, chords, seconds_at, stop)
		totals.required_seconds += duration

		# Preserve the score's floating-point order. Full rounds add sustain
		# per target. Partial results add it once after all reached attacks.
		if note.attack_scored:
			totals.attack_targets += 1
			var weight := float(note.score_weight)
			if reached_only:
				totals.good_reference += Score.onset_points("GOOD", weight)
				maximum += Score.onset_points("PERFECT", weight)
			else:
				totals.good_reference += Score.good_reference_points(duration, weight)
				maximum += Score.note_max_points(duration, weight)
		elif not reached_only:
			totals.good_reference += Score.sustain_points(duration)
			maximum += Score.sustain_points(duration)
	if reached_only:
		totals.good_reference += Score.sustain_points(totals.required_seconds)
		maximum += Score.sustain_points(totals.required_seconds)
		if started: totals.technique_opportunities = techniques.opportunities_at(stop, accepted_indices)
	else:
		totals.technique_opportunities = techniques.opportunity_count()
	var technique_points := totals.technique_opportunities * Score.TECHNIQUE_POINTS
	totals.good_reference += technique_points
	totals.score_max = roundi(maximum + technique_points)
	return totals


static func target_seconds(note: Dictionary, chart: Array[Dictionary], chords: Dictionary,
		seconds_at: Callable, stop: float = INF) -> float:
	if note.has("score_chord"):
		return chord_seconds(chart, chords[int(note.score_index)], seconds_at, stop)
	if stop == INF: return float(note.required_seconds)
	return elapsed_seconds(note, stop, seconds_at) if note.get("pitch_required", true) else 0.0


# A tempo edit changes the remaining time, not the seconds already played.
static func elapsed_seconds(note: Dictionary, position: float, seconds_at: Callable) -> float:
	var beat := float(note.beat)
	var end := beat + float(note.duration_beats)
	var remaining := maxf(0, float(seconds_at.call(end)) - float(seconds_at.call(maxf(position, beat))))
	return clampf(float(note.required_seconds) - remaining, 0.0, float(note.required_seconds))


# Overlapping chord voices contribute the union of their sustain intervals.
static func chord_seconds(chart: Array[Dictionary], indices: Array, seconds_at: Callable, position: float) -> float:
	var total := 0.0
	var covered_to := -INF
	for index: int in indices:
		var note := chart[index]
		if not note.get("pitch_required", true): continue
		var start := float(note.beat)
		var end := minf(position, start + float(note.duration_beats))
		if end <= maxf(start, covered_to): continue
		var seconds := elapsed_seconds(note, end, seconds_at)
		if covered_to > start: seconds -= elapsed_seconds(note, covered_to, seconds_at)
		total += maxf(seconds, 0.0)
		covered_to = end
	return total
