extends RefCounted
## Shared by the printed score and drum editor without importing the draft writer.
const DIATONIC_NAMES := ["C", "D", "E", "F", "G", "A", "B"]
const DRUM_STEPS := {35: ["D", 4], 36: ["F", 4], 37: ["C", 5], 38: ["C", 5], 40: ["C", 5],
	41: ["G", 4], 42: ["G", 5], 43: ["A", 4], 44: ["D", 4], 45: ["A", 4], 46: ["G", 5],
	47: ["D", 5], 48: ["E", 5], 49: ["A", 5], 50: ["F", 5], 51: ["F", 5], 52: ["B", 5],
	53: ["F", 5], 55: ["B", 5], 57: ["A", 5], 59: ["F", 5]}
const DRUM_CYMBALS := [42, 44, 46, 49, 51, 52, 53, 55, 57, 59]
const DRUM_PRIMARY := [36, 38, 42] # Prefer kick, snare, and closed hi-hat on shared lines.


static func drum_staff_step(midi: int) -> int:
	var position: Array = DRUM_STEPS.get(midi, ["B", 4])
	return (int(position[1]) + 1) * 7 + DIATONIC_NAMES.find(position[0])


static func drum_at_staff_step(step: int, preferred: int = -1) -> int:
	var closest := DRUM_PRIMARY[0]
	var distance := 999
	for midi: int in [preferred] + DRUM_PRIMARY + DRUM_STEPS.keys():
		if midi < 0: continue
		var candidate := absi(drum_staff_step(midi) - step)
		if candidate >= distance: continue
		closest = midi
		distance = candidate
		if distance == 0: break
	return closest
