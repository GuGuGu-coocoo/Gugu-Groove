@tool
extends RefCounted
## Shared written notation for printed pages and the scrolling staff.

const PitchSpelling := preload("res://scripts/score_pitch_spelling.gd")
const NO_KEY_CHANGES := []
const SHARP_LINES := [0, 3, -1, 2, 5, 1, 4] # Half-spaces below the treble staff's top line.
const FLAT_LINES := [4, 1, 5, 2, 6, 3, 7]

var _spellings := {}


static func is_rhythm_slash_score(bars: Array) -> bool:
	# On a rhythm staff the pitches encode playable voicings, not head positions.
	var has_slash := false
	for bar: Dictionary in bars:
		for event: Dictionary in bar.get("events", []):
			for note: Dictionary in event.get("notes", []):
				match str(note.get("written_notehead", "")):
					"slash": has_slash = true
					"diamond": has_slash = has_slash or note.get("written_staff_middle", false)
					"none", "x": continue
					_: return false
	return has_slash


# Written octaves take precedence. Fretted tracks default to an octave above sound.
func spelling(note: Dictionary, fifths: int, staff_octave_offset := 1) -> Vector2i:
	if note.has("written_octave"):
		return Vector2i((int(note.written_octave) + 1) * 7 + int(note.written_step), int(note.written_alter))
	var midi := int(note.midi)
	if not _spellings.has(fifths):
		_spellings[fifths] = PitchSpelling.pitch_classes(fifths)
	var spelling: Vector2i = _spellings[fifths][posmod(midi, 12)]
	if note.has("written_step"): spelling = Vector2i(note.written_step, note.written_alter)
	var octave := PitchSpelling.octave(midi, spelling) + 1 + staff_octave_offset
	return Vector2i(octave * 7 + spelling.x, spelling.y)


# Use bar-local beats on paper and unfolded beats during performance.
# The query and the bar's changes must use the same timeline.
static func key_at(bar: Dictionary, beat: float) -> int:
	var fifths := int(bar.get("key_fifths", 0))
	for change: Dictionary in bar.get("key_changes", NO_KEY_CHANGES):
		if float(change.beat) > beat: break
		fifths = int(change.get("key_fifths", 0))
	return fifths


static func signature_step(fifths: int, index: int) -> int:
	return SHARP_LINES[index] if fifths > 0 else FLAT_LINES[index]


# Mark positions use the previous order for cancellations, then the new signature.
static func signature(previous: int, current: int) -> Array[Vector2i]:
	var marks: Array[Vector2i] = []
	for i in absi(previous):
		var letter := int(PitchSpelling.SHARP_ORDER[i if previous > 0 else 6 - i])
		if PitchSpelling.key_alter(letter, current) == 0:
			marks.append(Vector2i(signature_step(previous, i), 0))
	for i in absi(current):
		marks.append(Vector2i(signature_step(current, i), signi(current)))
	return marks


# MusicXML display-step/octave position a rest directly in the printed clef.
# The top line is 0. A whole rest hangs below its line, a half rest sits above.
static func rest_line(event: Dictionary, polyphonic: bool, bass: bool, denominator: int) -> float:
	if event.has("rest_step"):
		return 4.0 - (int(event.rest_step) - (25 if bass else 37)) * 0.5
	var line := 2.0
	if polyphonic: line = 1.0 if int(event.get("voice", 0)) == 0 else 3.0
	return line - 1.0 if denominator == 1 else line


# Denominator, augmentation dots and tuplet count. Infer only when the written value is absent.
static func rhythm(event: Dictionary) -> Vector3i:
	if event.has("written_grace_denominator"):
		return Vector3i(event.written_grace_denominator, int(event.get("written_grace_dots", 0)), 0)
	if int(event.get("denominator", 0)) > 0:
		var count := int(event.get("tuplet_numerator", 0))
		return Vector3i(event.denominator, int(event.get("dots", 0)), count if count > 1 else 0)
	var closest := Vector3i(4, 0, 0)
	var error := INF
	var length := float(event.duration_beats)
	for denominator in [1, 2, 4, 8, 16, 32, 64, 128]:
		for shape: Vector3 in [Vector3(1, 0, 0), Vector3(1.5, 1, 0), Vector3(1.75, 2, 0), Vector3(2.0 / 3, 0, 3)]:
			var difference := absf(length - 4.0 * shape.x / denominator)
			if difference < error:
				error = difference
				closest = Vector3i(denominator, int(shape.y), int(shape.z))
	return closest
