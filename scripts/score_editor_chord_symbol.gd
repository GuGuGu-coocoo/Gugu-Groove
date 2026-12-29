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
# Base kind, degree number, semitone change, operation. The added seventh
# in a suspended chord is a minor seventh under MusicXML's degree rules.
const DEGREES := {
	"7b5": ["dominant", 5, -1, "alter"], "7#5": ["dominant", 5, 1, "alter"],
	"7b9": ["dominant", 9, -1, "add"], "7#9": ["dominant", 9, 1, "add"],
	"add9": ["major", 9, 0, "add"], "madd9": ["minor", 9, 0, "add"],
	"6/9": ["major-sixth", 9, 0, "add"], "7sus4": ["suspended-fourth", 7, 0, "add"],
}
static var _pattern := RegEx.create_from_string("^([A-Ga-g])([#♯b♭]?)([a-zA-Z0-9♭♯∆Δø°+()#−-]*(?:/[0-9]+)?)(?:/([A-Ga-g])([#♯b♭]?))?$")


static func parts(symbol: String) -> RegExMatch:
	if symbol.is_empty() or symbol.length() > 48: return null
	return _pattern.search(symbol)


## Keep the typed spelling on paper. Normalize only for sound and interchange.
static func quality_key(text: String) -> String:
	var key := text.replace("♭", "b").replace("♯", "#").replace("−", "-").replace("∆", "Δ")
	if key.begins_with("-"): key = "m" + key.substr(1)
	if key in ["mM7", "mΔ7"]: return "mMaj7"
	if key in ["M", "M7", "M9", "M11", "M13", "Δ", "Δ7", "Δ9", "Δ11", "Δ13"]:
		return "maj" + key.substr(1)
	if key in ["7(b5)", "7(#5)", "7(b9)", "7(#9)"]: return "7" + key.substr(2, 2)
	return key


static func musicxml(symbol: String, prefix := "") -> String:
	var parsed := parts(symbol)
	if parsed == null: return ""
	var quality := parsed.get_string(3)
	var key := quality_key(quality)
	var kind: String = KINDS.get(key, "other")
	var degree := ""
	if DEGREES.has(key):
		var spec: Array = DEGREES[key]
		kind = spec[0]
		# The alteration is already visible in kind/@text. Record its meaning
		# without asking other renderers to print the suffix twice.
		degree = ('<degree print-object="no"><degree-value>%d</degree-value>' +
			'<degree-alter>%d</degree-alter><degree-type>%s</degree-type></degree>') % [spec[1], spec[2], spec[3]]
	var display := ' text="%s"' % quality.xml_escape(true) if not quality.is_empty() else ""
	var root := _pitch("root", parsed.get_string(1), parsed.get_string(2))
	var bass := _pitch("bass", parsed.get_string(4), parsed.get_string(5))
	var xml := "<harmony>%s<kind%s>%s</kind>%s%s</harmony>" % [root, display, kind, bass, degree]
	return xml if prefix.is_empty() else xml.replace("<", "<" + prefix).replace("<" + prefix + "/", "</" + prefix)


static func _pitch(element: String, step: String, accidental: String) -> String:
	if step.is_empty(): return ""
	var inner := "<%s-step>%s</%s-step>" % [element, step.to_upper(), element]
	if not accidental.is_empty():
		inner += "<%s-alter>%d</%s-alter>" % [element, -1 if accidental in ["b", "♭"] else 1, element]
	return "<%s>%s</%s>" % [element, inner, element]
