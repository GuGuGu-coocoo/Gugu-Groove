extends RefCounted
## Lead-sheet harmony is independent of the notes played by the selected part.

const KINDS := {"": "major", "maj": "major", "M": "major", "m": "minor", "-": "minor", "min": "minor",
	"7": "dominant", "maj7": "major-seventh", "M7": "major-seventh", "Δ7": "major-seventh",
	"m7": "minor-seventh", "-7": "minor-seventh", "min7": "minor-seventh", "mMaj7": "major-minor",
	"6": "major-sixth", "m6": "minor-sixth", "-6": "minor-sixth", "dim": "diminished", "°": "diminished",
	"dim7": "diminished-seventh", "°7": "diminished-seventh", "ø": "half-diminished",
	"ø7": "half-diminished", "m7b5": "half-diminished", "m7♭5": "half-diminished",
	"aug": "augmented", "+": "augmented", "sus2": "suspended-second", "sus4": "suspended-fourth",
	"9": "dominant-ninth", "maj9": "major-ninth", "m9": "minor-ninth", "-9": "minor-ninth",
	"11": "dominant-11th", "maj11": "major-11th", "m11": "minor-11th", "-11": "minor-11th",
	"13": "dominant-13th", "maj13": "major-13th", "m13": "minor-13th", "-13": "minor-13th",
	"5": "power"}
static var _pattern := RegEx.create_from_string("^([A-Ga-g])([#♯b♭]?)([a-zA-Z0-9♭♯∆Δø°+()#−-]*(?:/[0-9]+)?)(?:/([A-Ga-g])([#♯b♭]?))?$")


static func parts(symbol: String) -> RegExMatch:
	if symbol.is_empty() or symbol.length() > 48: return null
	return _pattern.search(symbol)


static func musicxml(symbol: String, prefix := "") -> String:
	var parsed := parts(symbol)
	if parsed == null: return ""
	var quality := parsed.get_string(3)
	var kind: String = KINDS.get(quality.replace("−", "-"), "other")
	var display := ' text="%s"' % quality.xml_escape(true) if not quality.is_empty() else ""
	var root := _pitch("root", parsed.get_string(1), parsed.get_string(2))
	var bass := _pitch("bass", parsed.get_string(4), parsed.get_string(5))
	var xml := "<harmony>%s<kind%s>%s</kind>%s</harmony>" % [root, display, kind, bass]
	return xml if prefix.is_empty() else xml.replace("<", "<" + prefix).replace("<" + prefix + "/", "</" + prefix)


static func _pitch(element: String, step: String, accidental: String) -> String:
	if step.is_empty(): return ""
	var inner := "<%s-step>%s</%s-step>" % [element, step.to_upper(), element]
	if not accidental.is_empty():
		inner += "<%s-alter>%d</%s-alter>" % [element, -1 if accidental in ["b", "♭"] else 1, element]
	return "<%s>%s</%s>" % [element, inner, element]
