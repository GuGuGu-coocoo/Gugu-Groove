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
	"es335": "https://sketchfab.com/3d-models/guitar-gibson-es-335-studio-5d5e8d3259bd46a6ae1a63c8d9497727",
	"ccby": "https://creativecommons.org/licenses/by/4.0/",
	"piano": "https://www.innerscene.com/tools/library/3d-parts/grand-piano-open-lid-b0c88240",
	"drums": "https://www.innerscene.com/tools/library/3d-parts/five-piece-drum-kit-daff10f4",
	"table_lamp": "https://www.innerscene.com/tools/library/3d-parts/orb-globe-table-lamp-1eaf6301",
	"bass": "https://grab3d.com/models/music/double-bass/",
	"velvet": "https://polyhaven.com/a/velour_velvet",
	"flooring": "https://polyhaven.com/a/plank_flooring",
	"dark_wood": "https://polyhaven.com/a/dark_wood",
	"brick": "https://polyhaven.com/a/red_brick",
	"chair": "https://polyhaven.com/a/dining_chair_02",
	"polyhaven_license": "https://polyhaven.com/license",
}
const DOCUMENTS := {
	"alphatab": ["alphaTab · MPL-2.0", ["res://tools/guitar_pro/ALPHATAB-LICENSE.txt"]],
	"specbleach": ["libspecbleach · LGPL-2.1-or-later", ["res://native/third_party/libspecbleach/GUGU-GROOVE-NOTICE.md", "res://native/third_party/libspecbleach/LICENSE"]],
	"jit_mpe": ["JIT-MPE · MIT", ["res://native/third_party/jit_mpe/LICENSE", "res://native/third_party/jit_mpe/README.md"]],
	"cjson": ["cJSON · MIT", ["res://native/third_party/cjson/LICENSE"]],
	"tinysoundfont": ["TinySoundFont · MIT", ["res://tools/vendor/tiny_soundfont/LICENSE"]],
	"tinymidiloader": ["TinyMidiLoader · zlib", ["res://tools/vendor/tiny_soundfont/LICENSE-ZLIB.txt"]],
	"pffft": ["PFFFT", ["res://native/third_party/libspecbleach/thirdparty/pffft/LICENSE.txt"]],
	"bravura": ["Bravura · SIL OFL 1.1", ["res://assets/notation/Bravura-OFL.txt"]],
	"sonivox": ["SONiVOX · Apache-2.0", ["res://assets/audio/soundfonts/SONiVOX-LICENSE.txt", "res://assets/audio/soundfonts/APACHE-2.0.txt"]],
	"menu_strings": ["Meta Steel Guitar · CC0-1.0", ["res://assets/audio/menu_strings/LICENSE-CC0.txt"]],
	"airwindows": ["Airwindows Cabs · MIT", ["res://native/third_party/airwindows_cabs/LICENSE", "res://native/third_party/airwindows_cabs/README.md"]],
	"freeverb": ["Freeverb · Public domain", ["res://native/third_party/freeverb/LICENSE.txt", "res://native/third_party/freeverb/PROVENANCE.md"]],
	"es335": ["Guitar, Gibson ES-335 Studio · CC BY 4.0", ["res://assets/jazz_stage/es335/ATTRIBUTION.md"]],
	"stage": ["舞台来源记录", ["res://docs/stage-assets-manifest.md"]],
}
const SECTIONS := ["Components", "Audio", "Stage"]
var _document_title := ""


func _ready() -> void:
	for section: String in SECTIONS:
		var button := get_node("%" + section + "Toggle") as Button
		button.toggled.connect(_on_section_toggled.bind(section))
		_on_section_toggled(button.button_pressed, section)
	for section: String in ["Components", "Audio", "Stage"]:
		var text := get_node(section + "/" + section + "Body/" + section + "Text") as RichTextLabel
		text.meta_clicked.connect(_on_meta_clicked)
	%LicenseDialog.close_requested.connect(close_dialog)
	%LicenseDialog.window_input.connect(_on_dialog_input)
	%LicenseClose.pressed.connect(close_dialog)
	refresh_translation()


func _notification(what: int) -> void:
	if what == NOTIFICATION_TRANSLATION_CHANGED and is_node_ready(): refresh_translation()
	if what == NOTIFICATION_VISIBILITY_CHANGED and is_node_ready() and not is_visible_in_tree(): close_dialog()


func refresh_translation() -> void:
	if not is_node_ready(): return
	_translate_content(self)
	var version := str(ProjectSettings.get_setting("application/config/version", "")).strip_edges()
	if version.is_empty():
		_set_text(%Version, "开发版")
	else:
		_set_text(%Version, "开发版 · %s", version)
	_set_text(%LicenseClose, "关闭")
	if not _document_title.is_empty(): _set_text(%LicenseTitle, _document_title)
	layout_updated.emit()


func has_open_dialog() -> bool:
	return is_node_ready() and %LicenseDialog.visible


func close_dialog() -> void:
	if is_node_ready(): %LicenseDialog.hide()


func _on_dialog_input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and event.keycode == KEY_ESCAPE:
		close_dialog()
		%LicenseDialog.set_input_as_handled()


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
	if key.begins_with("source:"):
		var source := key.trim_prefix("source:")
		if SOURCE_URLS.has(source): OS.shell_open(SOURCE_URLS[source])
	elif key.begins_with("license:"):
		_show_document(key.trim_prefix("license:"))


func _show_document(key: String) -> void:
	var contents := PackedStringArray()
	if key == "godot":
		_document_title = "Godot Engine · MIT"
		contents.append(Engine.get_license_text())
	elif key == "godot_third_party":
		_document_title = "Godot Engine · Third-party licenses"
		var notices := Engine.get_license_info()
		for license_name: String in notices:
			contents.append(license_name + "\n\n" + str(notices[license_name]))
	elif DOCUMENTS.has(key):
		var document: Array = DOCUMENTS[key]
		_document_title = document[0]
		for path: String in document[1]:
			if FileAccess.file_exists(path): contents.append(FileAccess.get_file_as_string(path))
	else:
		return
	_set_text(%LicenseTitle, _document_title)
	%LicenseText.text = "\n\n────────\n\n".join(contents) if not contents.is_empty() else tr("此版本未包含该许可文件。")
	%LicenseText.scroll_to_line(0)
	# A popup Window does not inherit a Control ancestor's explicit Theme.
	var ancestor: Node = self
	while ancestor != null:
		if ancestor is Control and ancestor.theme != null:
			%LicenseDialog.theme = ancestor.theme
			break
		ancestor = ancestor.get_parent()
	layout_updated.emit()
	_open_dialog.call_deferred()


func _open_dialog() -> void:
	if not is_visible_in_tree(): return
	var area := get_viewport_rect().size
	%LicenseDialog.popup_centered(Vector2i(int(minf(840.0, area.x * 0.94)), int(minf(640.0, area.y * 0.88))))
