extends VBoxContainer
## A manual chord chart, independent of the live input on the left of the lab.
signal selection_changed

const Chords = preload("res://scripts/chord_fingerings.gd")
const Voicing = preload("res://scenes/chord_voicing.tscn")
const MusicDisplay = preload("res://scripts/music_display.gd")
const Locale = preload("res://scripts/ui_locale.gd")

var music_display := MusicDisplay.new()

@onready var tonic: OptionButton = %Root
@onready var chord_index: OptionButton = %ChordIndex
@onready var search: LineEdit = %Search
@onready var gallery: GridContainer = %Voicings
@onready var gallery_scroll: ScrollContainer = %GalleryScroll


func _ready() -> void:
	for root_index in Chords.ROOTS.size():
		tonic.add_item(Chords.ROOTS[root_index])
	for symbol: String in Chords.MOVABLE:
		chord_index.add_item("")
		chord_index.set_item_metadata(chord_index.item_count - 1, symbol)
	tonic.item_selected.connect(func(_index: int) -> void: _refresh_chord_names())
	chord_index.item_selected.connect(func(_index: int) -> void: _select_chord())
	search.text_submitted.connect(_search_for)
	search.text_changed.connect(func(_text: String) -> void:
		_set_search_error(false)
		selection_changed.emit())
	%Find.pressed.connect(func() -> void: _search_for(search.text))
	gallery.minimum_size_changed.connect(_fit_first_row, CONNECT_DEFERRED)
	gallery_scroll.resized.connect(_fit_card_widths)
	_style_controls()
	_translate_controls()
	_refresh_chord_names()


func selection_preference() -> Dictionary:
	return {"root": Chords.ROOTS[tonic.selected], "quality": chord_index.get_item_metadata(chord_index.selected), "search": search.text}


func restore_selection(preference: Variant) -> void:
	if not preference is Dictionary: return
	var saved_search: Variant = preference.get("search", "")
	if saved_search is String: search.text = saved_search
	var root: int = Chords.ROOTS.find(preference.get("root", ""))
	var quality := Chords.MOVABLE.keys().find(preference.get("quality", ""))
	if root < 0 or quality < 0: return
	tonic.select(root)
	chord_index.select(quality)
	_refresh_chord_names()


func _notification(what: int) -> void:
	if not is_node_ready(): return
	if what == NOTIFICATION_THEME_CHANGED:
		_style_controls()
	if what == NOTIFICATION_TRANSLATION_CHANGED:
		_translate_controls()
		refresh_music_display()
		_translate_cards()


func _style_controls() -> void:
	var font_size := get_theme_font_size("font_size", "ChordLabel")
	var symbol_font: Font = %Name.get_theme_font("font")
	for picker: OptionButton in [tonic, chord_index]:
		var popup := picker.get_popup()
		picker.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		popup.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		if popup.get_theme_font("font") != symbol_font:
			popup.add_theme_font_override("font", symbol_font)
		for control in [picker, popup]:
			if control.get_theme_font_size("font_size") != font_size:
				control.add_theme_font_size_override("font_size", font_size)
	var root_width := 0.0
	var chord_width := 0.0
	for root_index in Chords.ROOTS.size():
		var root_name := music_display.spelling(Chords.ROOTS[root_index])
		root_width = maxf(root_width, symbol_font.get_string_size(root_name, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size).x)
		for symbol: String in Chords.MOVABLE:
			var chord_name := music_display.spelling(Chords.chord_name(root_index, symbol))
			chord_width = maxf(chord_width, symbol_font.get_string_size(chord_name, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size).x)
	_fit_picker(tonic, root_width)
	_fit_picker(chord_index, chord_width)
	var search_size := roundi(font_size * 0.8)
	for control in [search, %Find]:
		if control.get_theme_font_size("font_size") != search_size:
			control.add_theme_font_size_override("font_size", search_size)
	search.custom_minimum_size.x = ceilf(search_size * 5.75)
	var footnote_size := maxi(12, roundi(font_size * 0.65))
	for control in [%Legend, %SearchError]:
		if control.get_theme_font_size("font_size") != footnote_size:
			control.add_theme_font_size_override("font_size", footnote_size)
	# One upright symbol per line keeps even a single C readable from the side.
	%Name.custom_minimum_size.x = ceilf(symbol_font.get_string_size("M", HORIZONTAL_ALIGNMENT_LEFT, -1, font_size).x) + 4


func _fit_picker(picker: OptionButton, caption_width: float) -> void:
	var arrow := picker.get_theme_icon("arrow")
	var padding := picker.get_theme_stylebox("normal").get_minimum_size().x + picker.get_theme_constant("arrow_margin")
	picker.custom_minimum_size.x = ceilf(caption_width + padding + (arrow.get_width() if arrow != null else 0))


func _translate_controls() -> void:
	tonic.tooltip_text = tr("根音")
	chord_index.tooltip_text = tr("选择和弦")
	tonic.accessibility_name = tonic.tooltip_text
	chord_index.accessibility_name = chord_index.tooltip_text
	%Find.text = tr("查找")
	%SearchError.text = tr("没有找到这个和弦")
	%Legend.text = tr("标准调弦 · O 空弦 · X 不弹")


func _set_search_error(show_error: bool) -> void:
	%SearchError.visible = show_error
	%Legend.visible = not show_error


func _search_for(query: String) -> void:
	var match_chord := Chords.lookup(music_display.chord_query(query))
	if match_chord.is_empty() and music_display.note_system == "fixed_do": match_chord = Chords.lookup(query)
	if match_chord.is_empty():
		_set_search_error(true)
		return
	tonic.select(match_chord.root)
	chord_index.select(Chords.MOVABLE.keys().find(match_chord.quality))
	_refresh_chord_names()


func _refresh_chord_names() -> void:
	refresh_music_display()
	_select_chord()


func refresh_music_display() -> void:
	for i in tonic.item_count:
		tonic.set_item_text(i, music_display.spelling(Chords.ROOTS[i]))
	for i in chord_index.item_count:
		chord_index.set_item_text(i, music_display.spelling(Chords.chord_name(tonic.selected, chord_index.get_item_metadata(i))))
	%Name.text = chord_index.get_item_text(chord_index.selected)
	%Name.tooltip_text = %Name.text
	search.tooltip_text = Locale.message("chords.search_syntax",
		{"major": music_display.spelling("CM7"), "minor": music_display.spelling("Cm7")})
	var tuning := music_display.standard_tuning()
	for card in gallery.get_children(): card.get_node("%Diagram").tuning = tuning
	_style_controls()
	_fit_card_widths()


func _select_chord() -> void:
	_set_search_error(false)
	%Name.text = chord_index.get_item_text(chord_index.selected)
	%Name.tooltip_text = %Name.text
	_set_shapes(Chords.voicings(tonic.selected, chord_index.get_item_metadata(chord_index.selected)))
	selection_changed.emit()


func _set_shapes(shapes: Array[Dictionary]) -> void:
	for card in gallery.get_children():
		gallery.remove_child(card)
		card.queue_free()
	var tuning := music_display.standard_tuning()
	for shape: Dictionary in shapes:
		var card := Voicing.instantiate()
		card.get_node("%Diagram").shape = shape
		card.get_node("%Diagram").tuning = tuning
		gallery.add_child(card)
	gallery_scroll.scroll_vertical = 0
	_translate_cards()
	_fit_card_widths()
	_fit_first_row()


func _fit_card_widths() -> void:
	if gallery.get_child_count() == 0: return
	var gap := gallery.get_theme_constant("h_separation")
	var diagram: Control = gallery.get_child(0).get_node("%Diagram")
	var min_width := diagram.get_combined_minimum_size().x
	var bar_width := gallery_scroll.get_v_scroll_bar().get_combined_minimum_size().x
	gallery_scroll.custom_minimum_size.x = min_width + bar_width
	gallery.columns = clampi(floori((gallery_scroll.size.x - bar_width + gap) / (min_width + gap)), 1, 3)
	var gaps := gap * (gallery.columns - 1)
	var width := maxf(min_width, floorf((gallery_scroll.size.x - gaps - bar_width) / gallery.columns))
	for card: Control in gallery.get_children(): card.custom_minimum_size.x = width


func _fit_first_row() -> void:
	# Leave a whole row visible, even if a translated root caption wraps.
	var row_height := 0.0
	for i in mini(gallery.columns, gallery.get_child_count()):
		row_height = maxf(row_height, gallery.get_child(i).get_combined_minimum_size().y)
	gallery_scroll.custom_minimum_size.y = ceilf(row_height)


func _translate_cards() -> void:
	for card in gallery.get_children():
		var shape: Dictionary = card.get_node("%Diagram").shape
		var numbers := PackedStringArray()
		for string: int in shape.root_strings:
			numbers.append(str(6 - string))
		var strings := tr_n("第 %s 弦", "第 %s 弦", numbers.size()) % tr("、", "chord strings").join(numbers)
		card.get_node("%RootPosition").text = tr("根音在") + " " + strings
