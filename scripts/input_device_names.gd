class_name GuitarInputDeviceNames
extends RefCounted
## Official product families and documented OS aliases; not a driver whitelist.
## Sources and exclusions: docs/input-device-names-2026-11-04.md.

const INTERFACE_PATTERNS := [
	r"scarlett\s*(?:solo|2i2|4i4|6i6|8i6|16i16|18i8|18i16|18i20)",
	r"clarett\s*\+?\s*(?:2|4|8)\s*pre",
	r"focusrite\s+usb\s+audio",
	r"ur[\s-]*(?:12|22c?|24[2c]|28m|44c?|816c|824)(?:\s*mk(?:ii|iii|2|3))?",
	r"ur[\s-]*rt\s*[24]",
	r"urx\s*(?:22|44)c",
	r"ixo\s*(?:12|22)",
	r"ag\s*0[368](?:\s*mk(?:ii|2))?",
	r"u[\s-]*phoria",
	r"umc\s*(?:22|202hd|204hd|404hd|1820)",
	r"um2",
	r"id\s*(?:4|14|24|44|48)(?:\s*mk(?:ii|2))?",
	r"evo\s*(?:4|8|16)",
	r"motu\s*(?:m\s*(?:2|4|6)|m\s+series|ultralite(?:[\s-]*mk5)?)",
	r"minifuse\s*(?:1|2|4)(?:\s*otg)?",
	r"audiofuse(?:\s*(?:studio|16rig|8pre))?",
	r"m[\s-]*track\s*(?:solo|duo|2x2m?|8x4m|eight|(?:plus\s*)?ii)(?:\s*hd)?",
	r"air\s*192\s*[|/:\-]?\s*(?:4|6|8|14)",
	r"volt\s*(?:1|2|4|176|276|476p?|876)",
	r"apollo(?:\s*(?:twin|solo|x4|x6|x8p?|x16))?",
	r"audiobox(?:\s*(?:usb\s*)?(?:96|go|ione|itwo))?",
	r"(?:presonus\s+)?quantum\s*(?:es\s*[24]|hd\s*[28])",
	r"(?:presonus\s+)?studio\s*(?:24|26|68|1810|1824)c",
	r"revelator\s*io\s*(?:24|44)",
	r"ssl\s*(?:1|2|12|18)\s*\+?(?:\s*mk(?:ii|2))?",
	r"irig[\s-]*(?:hd(?:\s*(?:2|x))?|usb|pro(?:\s*duo)?(?:\s*i/?o)?|stomp\s*i/?o)",
	r"babyface(?:\s*pro)?(?:\s*fs)?",
	r"fireface",
	r"us[\s-]*(?:1x2|2x2|4x4)(?:hr)?",
	r"(?:nux\s*)?mg[\s-]*(?:30|300)(?:\s*mk(?:ii|2))?",
	r"mighty[\s-]*plug[\s-]*pro",
	r"(?:mooer\s*)?ge[\s-]*(?:200|300|100[\s-]*pro)",
	r"(?:valeton\s*)?gp[\s-]*(?:100|200)",
	r"onyx[\s-]*(?:artist|producer)",
	r"sound\s*blasterx?\s*(?:x[45]|g[68]|gc7)",
	r"rubix\s*(?:22|24|44)",
	r"duo[\s-]*capture[\s-]*ex",
	r"quad[\s-]*capture",
	r"ua[\s-]*(?:22|55)",
	r"go[\s:-]*mixer[\s-]*studio",
	r"(?:r[oø]de\s*)?ai[\s-]*(?:1|micro)",
	r"apogee\s*(?:boom|duet(?:\s*[23])?)",
	r"symphony\s*desktop",
	r"u\s*(?:22\s*xt|24\s*xl)",
	r"maya\s*22\s*usb",
	r"ugm\s*(?:96|192)",
	r"(?:icon\s*)?cube\s*[246]\s*nano(?:\s*prodrive(?:\s*iii)?)?",
	r"(?:icon\s*)?ultra\s*4",
	r"duo\s*(?:22|44)\s*(?:live|dyna)",
	r"zoom[\s-]*(?:uac[\s-]*(?:2|8|232)|ams[\s-]*(?:22|24|44)|u[\s-]*(?:22|24|44))",
	r"komplete[\s-]*audio[\s-]*(?:1|2|6)",
	r"(?:antelope(?:\s*audio)?\s*)?(?:zen\s*(?:go|quadro)(?:\s*synergy\s*core)?|discrete\s*[48]\s*pro(?:\s*synergy\s*core)?)",
	r"lewitt[\s-]*connect[\s-]*[26]",
	r"helix[\s-]*(?:floor|rack|lt)",
	r"hx[\s-]*stomp(?:[\s-]*xl)?",
	r"pod[\s-]*go(?:[\s-]*wireless)?",
	r"(?:boss[\s-]*)?gt[\s-]*(?:1|100|1000(?:[\s-]*core)?)",
	r"(?:boss[\s-]*)?gx[\s-]*(?:1|10|100)",
	r"(?:boss[\s-]*)?me[\s-]*(?:80|90b?)",
	r"katana[\s-]*(?:50|100(?:[\s-]*212)?|head|artist)",
]
static var _interfaces: RegEx = RegEx.create_from_string(
	"(?i)(?<![a-z0-9])(?:" + "|".join(PackedStringArray(INTERFACE_PATTERNS)) + ")(?![a-z0-9])")
static var _microphones: RegEx = RegEx.create_from_string(
	r"(?i)(?<![a-z0-9])(?:ag01(?![a-z0-9])|ssl\s*connex(?![a-z0-9])|irig[\s-]*mic)")
static var _expanders: RegEx = RegEx.create_from_string(
	r"(?i)(?<![a-z0-9])(?:octopre|evo\s*sp8|audiofuse\s*x8)(?![a-z0-9])")
static var _spark: RegEx = RegEx.create_from_string(
	r"(?i)(?<![a-z0-9])spark[\s-]*(?:mini|go|live|40|2)(?:\s*usb(?:\s*audio)?)?(?![a-z0-9])|^(?:positive\s*grid\s+)?spark(?:\s*usb(?:\s*audio)?)?$")
static var _loopback: RegEx = RegEx.create_from_string(
	r"(?i)(?<![a-z0-9])(?:what[\s_-]*u[\s_-]*hear|stereo[\s_-]*mix)(?![a-z0-9])|立体声混音|立體聲混音")


static func is_interface(product: String) -> bool:
	if _expanders.search(product) != null: return false
	# Short product names require the complete field. M2/M4/M6 are documented
	# MOTU macOS aliases; the others are complete product names. This avoids
	# unrelated names such as UE BOOM and Cube Mi5. UAC2 alone is also a USB
	# audio-class name, so only ZOOM context or canonical UAC-2 is recognized.
	return product.strip_edges().to_lower() in [
		"m2", "m4", "m6", "boom", "duet", "duet 2", "duet 3", "icon cube",
		"uac-2", "uac-8", "uac-232", "ams-22", "ams-24", "ams-44",
		"u-22", "u-24", "u-44", "connect2", "connect 2", "connect6", "connect 6",
		"helix", "line6 helix", "line 6 helix",
		"katana mkii", "katana mk ii", "katana mk2",
	] \
		or _interfaces.search(product) != null


static func is_microphone(product: String) -> bool:
	return _microphones.search(product) != null


static func is_spark(product: String) -> bool:
	return _spark.search(product) != null


static func is_loopback(name: String) -> bool:
	return _loopback.search(name) != null
