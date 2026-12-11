class_name GuitarMidiInstruments
extends RefCounted
## GM program numbers are zero-based; author track names remain independent.
const Locale = preload("res://scripts/ui_locale.gd")
const NAMES := [
	"原声大钢琴",
	"明亮钢琴",
	"电声大钢琴",
	"酒吧钢琴",
	"电钢琴一",
	"电钢琴二",
	"羽管键琴",
	"击弦古钢琴",
	"钢片琴",
	"钟琴",
	"八音盒",
	"颤音琴",
	"马林巴",
	"木琴",
	"管钟",
	"扬琴",
	"拉杆风琴",
	"打击式风琴",
	"摇滚风琴",
	"管风琴",
	"簧风琴",
	"手风琴",
	"口琴",
	"探戈手风琴",
	"尼龙弦原声吉他",
	"钢弦原声吉他",
	"爵士电吉他",
	"清音电吉他",
	"闷音电吉他",
	"过载电吉他",
	"失真电吉他",
	"吉他泛音",
	"原声贝斯",
	"指弹电贝斯",
	"拨片电贝斯",
	"无品贝斯",
	"击弦贝斯一",
	"击弦贝斯二",
	"合成贝斯一",
	"合成贝斯二",
	"小提琴",
	"中提琴",
	"大提琴",
	"低音提琴",
	"颤音弦乐",
	"拨奏弦乐",
	"竖琴",
	"定音鼓",
	"弦乐合奏一",
	"弦乐合奏二",
	"合成弦乐一",
	"合成弦乐二",
	"合唱人声",
	"柔声人声",
	"合成人声",
	"管弦乐打击",
	"小号",
	"长号",
	"大号",
	"弱音小号",
	"圆号",
	"铜管合奏",
	"合成铜管一",
	"合成铜管二",
	"高音萨克斯",
	"中音萨克斯",
	"次中音萨克斯",
	"上低音萨克斯",
	"双簧管",
	"英国管",
	"巴松管",
	"单簧管",
	"短笛",
	"长笛",
	"竖笛",
	"排箫",
	"吹瓶音",
	"尺八",
	"哨笛",
	"陶笛",
	"方波主奏合成器",
	"锯齿波主奏合成器",
	"汽笛主奏合成器",
	"吹管主奏合成器",
	"弦乐主奏合成器",
	"人声主奏合成器",
	"五度主奏合成器",
	"低音与主奏合成器",
	"新时代铺底合成器",
	"温暖铺底合成器",
	"复音铺底合成器",
	"合唱铺底合成器",
	"弓弦铺底合成器",
	"金属铺底合成器",
	"光环铺底合成器",
	"扫频铺底合成器",
	"雨滴音效",
	"原声音效",
	"水晶音效",
	"氛围音效",
	"明亮音效",
	"精灵音效",
	"回声音效",
	"科幻音效",
	"西塔琴",
	"班卓琴",
	"三味线",
	"日本筝",
	"卡林巴",
	"风笛",
	"民乐小提琴",
	"唢呐",
	"叮当铃",
	"阿果果钟",
	"钢鼓",
	"木鱼",
	"太鼓",
	"旋律通鼓",
	"合成鼓",
	"反向镲",
	"吉他品丝噪声",
	"呼吸音",
	"海浪声",
	"鸟鸣声",
	"电话铃声",
	"直升机声",
	"掌声",
	"枪声",
]
const ENGLISH = preload("res://locales/en.po")
const GENERIC_NAMES := ["吉他", "吉他1", "吉他2", "原声吉他", "电吉他", "主奏吉他", "节奏吉他", "钢琴", "贝斯", "打击乐", "音频伴奏"]
# Common source-score spellings differ from the existing GM translation names.
# Match complete names only; never guess from part-name fragments or GM program.
const SOURCE_GM_ALIASES := {
	"acousticguitarnylon": 24, "acousticguitarsteel": 25,
	"electricguitarjazz": 26, "electricguitarclean": 27, "electricguitarmuted": 28,
	"electricbassfinger": 33, "electricbasspick": 34,
}
static var _name_keys: Dictionary = {}


static func _normalized_name(value: String) -> String:
	return value.to_lower().replace(" ", "").replace("\u00a0", "").replace("-", "").replace("(", "").replace(")", "")


static func _known_name_key(value: String) -> String:
	if _name_keys.is_empty():
		for key: String in NAMES + GENERIC_NAMES:
			_name_keys[_normalized_name(key)] = key
			var english := String(ENGLISH.get_message(key))
			if not english.is_empty(): _name_keys[_normalized_name(english)] = key
		for alias: String in SOURCE_GM_ALIASES:
			_name_keys[alias] = NAMES[SOURCE_GM_ALIASES[alias]]
		_name_keys["drums"] = "打击乐"
		_name_keys["drumkit"] = "打击乐"
	return str(_name_keys.get(_normalized_name(value.strip_edges()), ""))


static func part_name_source(track: Dictionary) -> String:
	var original := str(track.get("name", track.get("id", "")))
	var key := _known_name_key(original)
	return key if not key.is_empty() else original


static func part_name(track: Dictionary) -> String:
	var authored := Locale.authored_label(track.get("name_translations", {}), TranslationServer.get_locale(), "")
	if not authored.is_empty(): return authored
	var original := str(track.get("name", track.get("id", "")))
	var key := _known_name_key(original)
	var unnamed := int(track.get("unnamed_track_number", 0))
	var channel_number := int(track.get("name_channel_number", 0))
	var name := original
	if unnamed > 0: name = TranslationServer.translate("音轨 %d") % unnamed
	elif not key.is_empty(): name = TranslationServer.translate(key)
	if channel_number > 0: name += TranslationServer.translate(" · 通道 %d") % channel_number
	return name


static func name_for(program: int, percussion := false) -> String:
	if percussion: return TranslationServer.translate("打击乐")
	if program < 0 or program >= NAMES.size(): return TranslationServer.translate("未指定乐器")
	return TranslationServer.translate(NAMES[program])


static func track_name(track: Dictionary) -> String:
	if track.get("kind", "") == "audio_file": return TranslationServer.translate("音频文件")
	var original := str(track.get("instrument", {}).get("source_name", "")).strip_edges()
	if not original.is_empty():
		var key := _known_name_key(original)
		return String(TranslationServer.translate(key)) if not key.is_empty() else original
	return name_for(int(track.get("program", -1)), bool(track.get("percussion", false)))


static func source_name(track: Dictionary) -> String:
	if track.get("kind", "") == "audio_file": return "音频文件"
	var original := str(track.get("instrument", {}).get("source_name", "")).strip_edges()
	if not original.is_empty():
		var key := _known_name_key(original)
		return key if not key.is_empty() else original
	if bool(track.get("percussion", false)): return "打击乐"
	var program := int(track.get("program", -1))
	return NAMES[program] if program >= 0 and program < NAMES.size() else "未指定乐器"


static func preferred_track_index(tracks: Array, manual_id := "", saved_id := "") -> int:
	# IDs survive lazy loading and translated captions. An explicit valid choice
	# wins; equal-priority instruments retain the author's source order.
	for preferred: String in [manual_id, saved_id]:
		if preferred.is_empty(): continue
		for index in range(tracks.size()):
			var track: Dictionary = tracks[index]
			if bool(track.get("playable", false)) and str(track.get("id", "")) == preferred:
				return index
	var fallback := -1
	for index in range(tracks.size()):
		var track: Dictionary = tracks[index]
		if not bool(track.get("playable", false)): continue
		if fallback < 0: fallback = index
		if is_guitar_track(track): return index
	return fallback


static func is_guitar_track(track: Dictionary) -> bool:
	if not bool(track.get("playable", false)): return false
	var instrument: Dictionary = track.get("instrument", {})
	if bool(track.get("percussion", instrument.get("percussion", false))): return false
	var program := int(track.get("program", instrument.get("program", -1)))
	var family := str(instrument.get("family", "")).to_lower()
	if family == "guitar" or (program >= 24 and program <= 31): return true
	# A piano or bass does not become a guitar merely because an importer maps
	# its pitches to six playable strings. Use original fingering only when the
	# source has no specified instrument, never the author's free-text track name.
	var playback_fallback := bool(instrument.get("playback_fallback", false))
	if not playback_fallback and (program >= 0 or family not in ["", "unknown"]): return false
	if bool(track.get("fingering_inferred", false)): return false
	var source_tuning: Array = track.get("source_tuning", [])
	if source_tuning.size() < 6 or source_tuning.size() > 8: return false
	for staff: Dictionary in track.get("staves", []):
		if not bool(staff.get("percussion", false)) and int(staff.get("practice_note_count", 0)) > 0 \
				and int(staff.get("string_count", 0)) in [6, 7, 8]:
			return true
	return false
