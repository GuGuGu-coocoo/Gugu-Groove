extends Node
## Print the editor's current part from its paginated notation, without UI.

const Paper = preload("res://scripts/score_paper.gd")
const VectorCanvas = preload("res://scripts/score_editor_pdf_canvas.gd")
const ExportLayout = preload("res://scripts/score_editor_pdf_layout.gd")
enum PaperSize { A4, LETTER }
const SIZES := [
	{"pixels": Vector2i(2480, 3508), "points": Vector2(595.276, 841.89)},
	{"pixels": Vector2i(2550, 3300), "points": Vector2(612.0, 792.0)},
] # A4 and US Letter, both portrait at 300 DPI.
const MM_TO_POINTS := 72.0 / 25.4
const DEFAULT_MARGINS := Vector4(6.8, 6.8, 6.8, 6.8) # Left, top, right, bottom in millimetres.

signal status_changed(message_key: String)

var _picker: FileDialog
var _projection: Dictionary
var _exporting := false
var _paper_size := PaperSize.A4
var _page_breaks: Dictionary
var _margins := DEFAULT_MARGINS
var _use_vectors := true
var _raster_fallback := false
@onready var _layout: ExportLayout = $PrintLayout


func _ready() -> void:
	_picker = FileDialog.new()
	_picker.access = FileDialog.ACCESS_FILESYSTEM
	_picker.file_mode = FileDialog.FILE_MODE_SAVE_FILE
	_picker.use_native_dialog = true
	_picker.file_selected.connect(_save_selected)
	_picker.canceled.connect(_clear_projection)
	add_child(_picker)
	_layout.canceled.connect(_clear_projection)
	_layout.layout_chosen.connect(_layout_chosen)


func dialog_open() -> bool:
	return _layout.visible or _picker.visible


func ready_to_export() -> bool:
	return not _exporting and not dialog_open() and DisplayServer.get_name() != "headless"


func choose_destination(projection: Dictionary) -> void:
	if not ready_to_export(): return
	_projection = projection
	_layout.present(projection.track.get("score_bars", []).size())


func _layout_chosen(paper_size: int, page_breaks: Dictionary, margins: Vector4, vectors: bool) -> void:
	_margins = margins
	_use_vectors = vectors
	_paper_size = paper_size as PaperSize
	_page_breaks = page_breaks
	_open_save_picker.call_deferred()


func _open_save_picker() -> void:
	if _projection.is_empty(): return
	var song: Dictionary = _projection.song
	var track: Dictionary = _projection.track
	var title := str(song.get("title", "")).strip_edges()
	var part := str(track.get("editor_display_name", track.get("name", ""))).strip_edges()
	_picker.title = tr("editor.print.export")
	_picker.filters = PackedStringArray(["*.pdf ; PDF"])
	var filename := title if part.is_empty() or part == title else "%s - %s" % [title, part]
	if filename.is_empty(): filename = tr("editor.notes.new")
	_picker.current_file = filename.validate_filename() + ".pdf"
	_picker.popup_centered_ratio(0.65)


func _clear_projection() -> void:
	_projection = {}


func _save_selected(path: String) -> void:
	var projection := _projection
	_clear_projection()
	if projection.is_empty(): return
	if path.get_extension().to_lower() != "pdf":
		path += ".pdf"
		if FileAccess.file_exists(path):
			status_changed.emit("editor.print.failed")
			return
	status_changed.emit("editor.print.exporting")
	var result := await export_pdf(projection, path, _paper_size, _page_breaks, _margins, _use_vectors)
	if result != OK: status_changed.emit("editor.print.failed")
	elif _raster_fallback: status_changed.emit("editor.print.raster_fallback")
	else: status_changed.emit("editor.print.saved")


func export_pdf(projection: Dictionary, path: String, paper_size: int = PaperSize.A4, page_breaks := {},
		margins := DEFAULT_MARGINS, vectors := true) -> Error:
	if not margins.is_finite() or margins[margins.min_axis_index()] < 0: return ERR_INVALID_PARAMETER
	var paper_points: Vector2 = SIZES[clampi(paper_size, PaperSize.A4, PaperSize.LETTER)].points
	if not page_placement(paper_points, Vector2.ONE, margins).has_area(): return ERR_INVALID_PARAMETER
	if _exporting or DisplayServer.get_name() == "headless" or projection.track.get("score_bars", []).is_empty():
		return ERR_UNAVAILABLE
	_exporting = true
	var destination := ProjectSettings.globalize_path(path)
	var original_sha := FileAccess.get_sha256(destination) if FileAccess.file_exists(destination) else ""
	var temporary := destination.get_base_dir().path_join(".gg-print-%d-%d.pdf" % [OS.get_process_id(), Time.get_ticks_usec()])
	var size: Dictionary = SIZES[clampi(paper_size, PaperSize.A4, PaperSize.LETTER)]
	var result := _write_vector_pages(projection, temporary, size, page_breaks, margins) if vectors else ERR_UNAVAILABLE
	_raster_fallback = vectors and result == ERR_UNAVAILABLE
	if result == ERR_UNAVAILABLE:
		result = await _write_rendered_pages(projection, temporary, size, page_breaks, margins)
	if result == OK:
		var current_sha := FileAccess.get_sha256(destination) if FileAccess.file_exists(destination) else ""
		result = DirAccess.rename_absolute(temporary, destination) if original_sha == current_sha else ERR_ALREADY_EXISTS
	if FileAccess.file_exists(temporary): DirAccess.remove_absolute(temporary)
	_exporting = false
	return result


## Margins specify a safe rectangle. Centre the complete score within it while
## keeping the staff and noteheads at their original aspect ratio.
static func page_placement(points: Vector2, dimensions: Vector2, margins: Vector4) -> Rect2:
	var minimum := Vector2(margins.x, margins.y) * MM_TO_POINTS
	var maximum := points - Vector2(margins.z, margins.w) * MM_TO_POINTS
	var available := maximum - minimum
	if available.x <= 0 or available.y <= 0: return Rect2()
	var fitted := dimensions * minf(available.x / dimensions.x, available.y / dimensions.y)
	return Rect2(minimum + (available - fitted) * 0.5, fitted)


func _print_paper(parent: Node, projection: Dictionary, page_breaks: Dictionary) -> Paper:
	var paper := Paper.new()
	paper.compact_editor_header = bool(projection.compact_header)
	paper.print_background = true
	paper.print_page_breaks = page_breaks
	paper.theme = Theme.new()
	paper.theme.default_font = projection.font
	parent.add_child(paper)
	paper.set_notation_mode(str(projection.notation))
	paper.set_track(projection.song, projection.track, true)
	return paper


func _write_vector_pages(projection: Dictionary, path: String, size: Dictionary, page_breaks: Dictionary, margins: Vector4) -> Error:
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file == null: return FileAccess.get_open_error()
	var paper := _print_paper(self, projection, page_breaks)
	paper.hide()
	var dimensions: Vector2 = paper.printed_dimensions()
	var placement := page_placement(size.points, dimensions, margins)
	var scale := placement.size.x / dimensions.x
	var canvas := VectorCanvas.new()
	var offsets := _begin_pdf(file, paper.pages.size(), 2)
	var result := OK
	for page in paper.pages.size():
		paper.print_vector_page(page, canvas)
		if not canvas.glyphs.supported:
			result = ERR_UNAVAILABLE
			break
		# PDF uses a lower-left origin. Flip once for every drawing primitive.
		var content := ("q %.6f 0 0 %.6f %.4f %.4f cm\n" % [scale, -scale, placement.position.x,
			size.points.y - placement.position.y]).to_ascii_buffer()
		content.append_array(canvas.take_page())
		content.append_array("Q\n".to_ascii_buffer())
		var stream := content.compress(FileAccess.COMPRESSION_DEFLATE)
		var object_id: int = 3 + 2 * page
		_start_object(file, offsets, object_id)
		file.store_string("<< /Type /Page /Parent 2 0 R /MediaBox [0 0 %.3f %.3f] /Resources << >> /Contents %d 0 R >>\nendobj\n" % [size.points.x, size.points.y, object_id + 1])
		_start_object(file, offsets, object_id + 1)
		file.store_string("<< /Length %d /Filter /FlateDecode >>\nstream\n" % stream.size())
		file.store_buffer(stream)
		file.store_string("\nendstream\nendobj\n")
		result = file.get_error()
		if result != OK: break
	if result == OK:
		_finish_pdf(file, offsets)
		file.flush()
		result = file.get_error()
	file.close()
	paper.queue_free()
	return result


func _write_rendered_pages(projection: Dictionary, path: String, size: Dictionary, page_breaks: Dictionary, margins: Vector4) -> Error:
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file == null: return FileAccess.get_open_error()
	var viewport := SubViewport.new()
	var pixels: Vector2i = size.pixels
	viewport.size = pixels
	viewport.disable_3d = true
	viewport.render_target_update_mode = SubViewport.UPDATE_DISABLED
	add_child(viewport)
	var background := ColorRect.new()
	background.color = Color.WHITE
	background.size = Vector2(pixels)
	viewport.add_child(background)
	var paper := _print_paper(viewport, projection, page_breaks)
	var dimensions: Vector2 = paper.printed_dimensions()
	var placement := page_placement(size.points, dimensions, margins)
	var scale := placement.size.x / dimensions.x * pixels.x / float(size.points.x)
	var origin := placement.position * Vector2(pixels) / Vector2(size.points)
	paper.set_zoom(scale)
	var offsets := _begin_pdf(file, paper.pages.size())
	var result := OK
	for page in paper.pages.size():
		var top := float(paper.page_top(page))
		paper.set_visible_region(top + 0.01, dimensions.y * scale - 0.02)
		paper.position = origin - Vector2(0, top)
		viewport.render_target_update_mode = SubViewport.UPDATE_ONCE
		await RenderingServer.frame_post_draw
		var image := viewport.get_texture().get_image()
		if image == null or image.is_empty():
			result = ERR_CANT_CREATE
			break
		image.convert(Image.FORMAT_RGB8)
		_write_page(file, offsets, page, image, size.points)
		result = file.get_error()
		if result != OK: break
	if result == OK:
		_finish_pdf(file, offsets)
		file.flush()
		result = file.get_error()
	file.close()
	viewport.queue_free()
	return result


func _begin_pdf(file: FileAccess, count: int, objects_per_page := 3) -> PackedInt64Array:
	file.store_string("%PDF-1.4\n%âãÏÓ\n")
	var offsets := PackedInt64Array()
	offsets.resize(3 + count * objects_per_page)
	_start_object(file, offsets, 1)
	file.store_string("<< /Type /Catalog /Pages 2 0 R >>\nendobj\n")
	_start_object(file, offsets, 2)
	var kids := PackedStringArray()
	for page in count: kids.append("%d 0 R" % (3 + page * objects_per_page))
	file.store_string("<< /Type /Pages /Count %d /Kids [%s] >>\nendobj\n" % [count, " ".join(kids)])
	return offsets


func _write_page(file: FileAccess, offsets: PackedInt64Array, page: int, image: Image, points: Vector2) -> void:
	var object_id := 3 + page * 3
	_start_object(file, offsets, object_id)
	var media := "[0 0 %.3f %.3f]" % [points.x, points.y]
	file.store_string("<< /Type /Page /Parent 2 0 R /MediaBox %s /Resources << /XObject << /Paper %d 0 R >> >> /Contents %d 0 R >>\nendobj\n"
		% [media, object_id + 1, object_id + 2])
	var raster := image.get_data().compress(FileAccess.COMPRESSION_DEFLATE)
	_start_object(file, offsets, object_id + 1)
	file.store_string("<< /Type /XObject /Subtype /Image /Width %d /Height %d /ColorSpace /DeviceRGB /BitsPerComponent 8 "
		% [image.get_width(), image.get_height()])
	file.store_string("/Filter /FlateDecode /Length %d >>\nstream\n" % raster.size())
	file.store_buffer(raster)
	file.store_string("\nendstream\nendobj\n")
	var content := "q %.3f 0 0 %.3f 0 0 cm /Paper Do Q\n" % [points.x, points.y]
	_start_object(file, offsets, object_id + 2)
	file.store_string("<< /Length %d >>\nstream\n%sendstream\nendobj\n" % [content.length(), content])


func _start_object(file: FileAccess, offsets: PackedInt64Array, index: int) -> void:
	offsets[index] = file.get_position()
	file.store_string("%d 0 obj\n" % index)


func _finish_pdf(file: FileAccess, offsets: PackedInt64Array) -> void:
	var footer := file.get_position()
	file.store_string("xref\n0 %d\n0000000000 65535 f \n" % offsets.size())
	for index in range(1, offsets.size()):
		file.store_string("%010d 00000 n \n" % offsets[index])
	file.store_string("trailer\n<< /Size %d /Root 1 0 R >>\nstartxref\n%d\n%%%%EOF\n" % [offsets.size(), footer])
