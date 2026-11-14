class_name GuitarPerformanceScore
extends RefCounted
## Scoring v3: speed-weighted attacks, correct sustain and chart-technique bonuses.
## Judgment multipliers and speed weights are project policy.

const SCORE_VERSION: String = "3"
const ATTACK_BASE := 100.0
const SUSTAIN_PER_SECOND := 75.0
const TECHNIQUE_POINTS := 50.0


static func speed_weight(interval_seconds: float) -> float:
	if not is_finite(interval_seconds) or interval_seconds <= 0.0:
		return 1.0
	return clampf(1.0 - 0.25 * log(interval_seconds) / log(2.0), 1.0, 2.0)


static func grade_multiplier(grade: String) -> float:
	match grade:
		"PERFECT": return 2.0
		"GOOD": return 1.5
		"EARLY", "LATE": return 1.0
	return 0.0


static func onset_points(grade: String, weight: float = 1.0) -> float:
	return ATTACK_BASE * grade_multiplier(grade) * weight


static func sustain_points(held_seconds: float) -> float:
	return SUSTAIN_PER_SECOND * maxf(0.0, held_seconds)


static func note_points(grade: String, duration_seconds: float, held_seconds: float, weight: float = 1.0) -> float:
	return onset_points(grade, weight) + sustain_points(clampf(held_seconds, 0.0, maxf(0.0, duration_seconds)))


static func note_max_points(duration_seconds: float, weight: float = 1.0) -> float:
	return note_points("PERFECT", duration_seconds, duration_seconds, weight)


static func good_reference_points(duration_seconds: float, weight: float = 1.0) -> float:
	return note_points("GOOD", duration_seconds, duration_seconds, weight)


static func performance_percent(points: float, good_reference: float) -> float:
	return 100.0 * points / good_reference if good_reference > 0.0 else 0.0


# Legacy onset-only diagnostic. Main settlement uses performance_percent so actual
# sustain and the same per-note speed weights enter both points and Good reference.
static func judgment_percent(multiplier_sum: float, target_count: int) -> float:
	return 100.0 * multiplier_sum / (target_count * grade_multiplier("GOOD")) if target_count > 0 else 0.0


static func completion_percent(completed: float, total: float) -> float:
	return clampf(100.0 * completed / total, 0.0, 100.0) if total > 0 else 0.0


## Wait-mode fluency. Wrong counts distinct attacks, so a chord's voices share one opportunity.
static func fluency(wait_seconds: float, normal_seconds: float, errors: int, groups: int, held: float, required: float) -> Dictionary:
	var time_ratio := wait_seconds / normal_seconds if normal_seconds > 0 else (INF if wait_seconds > 0 else 0.0)
	var error_ratio := float(errors) / maxi(1, groups) / 0.3
	var time_score := 100.0 * pow(2.0, -time_ratio * time_ratio)
	var error_score := 100.0 * pow(2.0, -error_ratio * error_ratio)
	var hold_score := -1.0
	var total := time_score * error_score / 100.0
	if required > 0:
		var shortfall := (1.0 - clampf(held / required, 0, 1)) / 0.6
		hold_score = 100.0 * pow(2.0, -shortfall * shortfall)
		total *= hold_score / 100.0
	return {"fluency_percent": total, "time_percent": time_score,
		"error_percent": error_score, "hold_percent": hold_score}
