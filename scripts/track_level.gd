extends RefCounted


static func from_name(track_name: String) -> String:
	var name := track_name.strip_edges()
	if name.substr(0, 3).nocasecmp_to("lv.") != 0: return ""
	var end := 3
	while end < name.length():
		var character := name.unicode_at(end)
		if character < 48 or character > 57: break
		end += 1
	if end == 3: return ""
	var level := name.substr(3, end - 3).lstrip("0")
	return "0" if level.is_empty() else level


static func from_track(track: Dictionary) -> String:
	if track.get("kind", "") == "audio_file":
		var source := str(track.get("source_audio_path", track.get("audio_path", "")))
		if not source.is_empty(): return from_name(source.replace("\\", "/").get_file())
	return from_name(str(track.get("name", "")))
