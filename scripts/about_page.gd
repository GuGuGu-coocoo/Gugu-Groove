class_name GuitarAboutPage
extends VBoxContainer
## Authored in about_page.tscn; only content, disclosure and link behavior live here.
signal layout_updated

const SOURCE_URLS := {
	"godot": "https://godotengine.org/",
	"alphatab": "https://github.com/CoderLine/alphaTab",
	"specbleach": "https://github.com/lucianodato/libspecbleach",
	"jit_mpe": "https://github.com/Frieve-A/jit-mpe",
	"cjson": "https://github.com/DaveGamble/cJSON",
	"tinysoundfont": "https://github.com/schellingb/TinySoundFont",
	"bravura": "https://github.com/steinbergmedia/bravura",
	"sonivox": "https://github.com/CoderLine/alphaTab/tree/v1.8.4/packages/alphatab/font/sonivox",
	"menu_strings": "https://github.com/facebookincubator/Meta-open-sound/blob/251c0be57d5d1b3242b91f53e0cde62ab1cb42d9/systems/instruments/meta-steel-guitar/README.md",
	"airwindows": "https://github.com/airwindows/airwindows/blob/f06250c08225d4040af3addab2026e99779ef42e/plugins/LinuxVST/src/Cabs/CabsProc.cpp",
	"freeverb": "https://github.com/sinshu/freeverb/tree/cfcea55553fb59ac57ebf2a237f72cad4296f2b0",
	"signalsmith": "https://signalsmith-audio.com/writing/2021/lets-write-a-reverb/",
	"es335": "https://sketchfab.com/3d-models/guitar-gibson-es-335-studio-5d5e8d3259bd46a6ae1a63c8d9497727",
	"piano": "https://www.innerscene.com/tools/library/3d-parts/grand-piano-open-lid-b0c88240",
	"drums": "https://www.innerscene.com/tools/library/3d-parts/five-piece-drum-kit-daff10f4",
	"table_lamp": "https://www.innerscene.com/tools/library/3d-parts/orb-globe-table-lamp-1eaf6301",
	"bass": "https://grab3d.com/models/music/double-bass/",
	"velvet": "https://polyhaven.com/a/velour_velvet",
	"flooring": "https://polyhaven.com/a/plank_flooring",
	"dark_wood": "https://polyhaven.com/a/dark_wood",
	"brick": "https://polyhaven.com/a/red_brick",
	"chair": "https://polyhaven.com/a/dining_chair_02",
	"studio_oak": "https://polyhaven.com/a/white_oak_veneer",
	"studio_carpet": "https://polyhaven.com/a/dirty_carpet",
	"studio_sky": "https://polyhaven.com/a/kloofendal_overcast_puresky",
}
const LICENSE_URLS := {
	"godot": "https://godotengine.org/license/",
	"godot_third_party": "https://github.com/godotengine/godot/blob/4.7.2-stable/COPYRIGHT.txt",
	"alphatab": "https://github.com/CoderLine/alphaTab/blob/v1.8.4/LICENSE",
	"specbleach": "https://github.com/lucianodato/libspecbleach/blob/f63b64b660086bc6436753353edffe705599bff8/LICENSE",
	"jit_mpe": "https://github.com/Frieve-A/jit-mpe/blob/08bbd5acbb223962895f847a86c2d47a36179896/LICENSE",
	"cjson": "https://github.com/DaveGamble/cJSON/blob/v1.7.19/LICENSE",
	"tinysoundfont": "https://github.com/schellingb/TinySoundFont/blob/853a0a171759f1ddba0de1442133a75912bbeffa/LICENSE",
	"tinymidiloader": "https://github.com/schellingb/TinySoundFont/blob/853a0a171759f1ddba0de1442133a75912bbeffa/tml.h#L16-L34",
	"pffft": "https://github.com/lucianodato/libspecbleach/blob/f63b64b660086bc6436753353edffe705599bff8/thirdparty/pffft/LICENSE.txt",
	"bravura": "https://github.com/steinbergmedia/bravura/blob/bravura-1.380/LICENSE.txt",
	"sonivox": "https://github.com/CoderLine/alphaTab/blob/v1.8.4/packages/alphatab/font/sonivox/LICENSE",
	"menu_strings": "https://github.com/facebookincubator/Meta-open-sound/blob/251c0be57d5d1b3242b91f53e0cde62ab1cb42d9/systems/instruments/meta-steel-guitar/LICENSE",
	"airwindows": "https://github.com/airwindows/airwindows/blob/f06250c08225d4040af3addab2026e99779ef42e/plugins/LinuxVST/LICENSE",
	"freeverb": "https://github.com/sinshu/freeverb/blob/cfcea55553fb59ac57ebf2a237f72cad4296f2b0/Components/tuning.h#L1-L7",
	"es335": "https://creativecommons.org/licenses/by/4.0/",
	"polyhaven": "https://polyhaven.com/license",
}
const SECTIONS := ["Components", "Audio", "Stage"]


func _ready() -> void:
	for section: String in SECTIONS:
		var button := get_node("%" + section + "Toggle") as Button
		button.toggled.connect(_on_section_toggled.bind(section))
		_on_section_toggled(button.button_pressed, section)
		var text := get_node(section + "/" + section + "Body/" + section + "Text") as RichTextLabel
		text.meta_clicked.connect(_on_meta_clicked)
	refresh_translation()


func _notification(what: int) -> void:
	if what == NOTIFICATION_TRANSLATION_CHANGED and is_node_ready(): refresh_translation()


func refresh_translation() -> void:
	if not is_node_ready(): return
	_translate_content(self)
	var version := str(ProjectSettings.get_setting("application/config/version", "")).strip_edges()
	if version.is_empty():
		_set_text(%Version, "开发版")
	else:
		_set_text(%Version, "开发版 · %s", version)
	layout_updated.emit()


func _translate_content(node: Node) -> void:
	for property: String in ["text", "title"]:
		if node.has_meta("i18n_" + property):
			var entry: Dictionary = node.get_meta("i18n_" + property)
			var translated := tr(str(entry.source))
			node.set(property, translated % entry.values if entry.get("values") != null else translated)
	for child in node.get_children(): _translate_content(child)


func _set_text(node: Control, source: String, values: Variant = null) -> void:
	node.set_meta("i18n_text", {"source": source, "values": values})
	node.set("text", tr(source) % values if values != null else tr(source))


func _on_section_toggled(expanded: bool, section: String) -> void:
	get_node("%" + section + "Body").visible = expanded
	get_node("%" + section + "Arrow").text = "−" if expanded else "+"
	layout_updated.emit()


func _on_meta_clicked(meta: Variant) -> void:
	var key := str(meta)
	var url := ""
	if key.begins_with("source:"):
		url = SOURCE_URLS.get(key.trim_prefix("source:"), "")
	elif key.begins_with("license:"):
		url = LICENSE_URLS.get(key.trim_prefix("license:"), "")
	if not url.is_empty(): OS.shell_open(url)
