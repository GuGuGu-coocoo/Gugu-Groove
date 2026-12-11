extends RefCounted
## Data-only UI packs: decode raster art, style the clean built-in Theme, and
## rearrange existing controls without replacing actions, text, or fonts.
## prepare() is the only raw-data boundary. Runtime methods consume its `style`.

const CONFIG_ERROR := "主题包的界面配置无效。"
const IMAGE_ERROR := "主题包的界面图片无法读取。"
const LAYOUT_ERROR := "主题包的界面布局无效。"
const PALETTE_ROLES := ["background", "panel", "ink", "muted", "accent", "line", "disabled", "select", "focus"]
const IMAGE_EXTENSIONS := ["png", "jpg", "jpeg", "webp"]
const BOX_KEYS := ["texture", "slice", "modulate", "draw_center", "axis_stretch_horizontal", "axis_stretch_vertical", "background", "border_color", "border_width", "corner_radius", "shadow_color", "shadow_size", "shadow_offset", "content_margins", "expand_margins"]
const LAYOUT_KEYS := ["target", "order", "direction", "alignment", "columns", "separation", "margins", "minimum_size", "stretch_ratio", "horizontal", "vertical", "anchors", "offsets", "type_variation", "styleboxes", "colors", "constants"]
const SIZE_FLAGS := {"fill": Control.SIZE_FILL, "expand_fill": Control.SIZE_EXPAND_FILL, "shrink_begin": Control.SIZE_SHRINK_BEGIN, "shrink_center": Control.SIZE_SHRINK_CENTER, "shrink_end": Control.SIZE_SHRINK_END}
const ALIGNMENTS := {"begin": BoxContainer.ALIGNMENT_BEGIN, "center": BoxContainer.ALIGNMENT_CENTER, "end": BoxContainer.ALIGNMENT_END}
const STRETCH_MODES := {"stretch": StyleBoxTexture.AXIS_STRETCH_MODE_STRETCH, "tile": StyleBoxTexture.AXIS_STRETCH_MODE_TILE, "tile_fit": StyleBoxTexture.AXIS_STRETCH_MODE_TILE_FIT}

var _snapshots: Array[Dictionary] = []


static func validate_style(style: Dictionary, asset_root: String) -> String:
	return str(prepare(style, asset_root).get("error", ""))


static func prepare(style: Dictionary, pack_root: String) -> Dictionary:
	var context := {"error": "", "detail": "", "root": pack_root, "textures": {}}
	var normalized := style.duplicate(true)
	var parsed_palette: Dictionary = {}
	if not style.get("palette", {}) is Dictionary:
		return _failure(CONFIG_ERROR, "palette")
	for role: String in style.get("palette", {}):
		if role not in PALETTE_ROLES: return _failure(CONFIG_ERROR, "palette." + role)
		parsed_palette[role] = _color(style.palette[role], {}, context, "palette." + role)
	normalized.palette = parsed_palette
	var raw: Variant = style.get("appearance", {})
	if not raw is Dictionary: return _failure(CONFIG_ERROR, "appearance")
	for key: String in raw:
		if key not in ["styles", "colors", "constants", "variations"]:
			return _failure(CONFIG_ERROR, "appearance." + key)
	var visual := {"styles": {}, "colors": {}, "constants": {}, "variations": {}}
	for section: String in visual:
		if not raw.get(section, {}) is Dictionary:
			return _failure(CONFIG_ERROR, "appearance." + section)
		for type_name: String in raw.get(section, {}):
			if not _identifier(type_name): return _failure(CONFIG_ERROR, "appearance." + section)
			var value: Variant = raw[section][type_name]
			if section == "variations":
				if not value is String or not _identifier(value) or value == type_name:
					return _failure(CONFIG_ERROR, "appearance.variations." + type_name)
				visual.variations[type_name] = value
				continue
			if not value is Dictionary: return _failure(CONFIG_ERROR, "appearance." + section + "." + type_name)
			visual[section][type_name] = _items(value, section, parsed_palette, context, type_name)
	# A variation can inherit a built-in type or another external variation, never itself.
	for type_name: String in visual.variations:
		var seen := [type_name]
		var base: String = visual.variations[type_name]
		while visual.variations.has(base):
			if base in seen: return _failure(CONFIG_ERROR, "appearance.variations cycle")
			seen.append(base)
			base = visual.variations[base]
	normalized.appearance = visual
	var layout: Variant = style.get("layout", [])
	if not layout is Array or layout.size() > 256: return _failure(LAYOUT_ERROR, "layout")
	var patches: Array[Dictionary] = []
	for index in range(layout.size()):
		if not layout[index] is Dictionary: return _failure(LAYOUT_ERROR, "layout[%d]" % index)
		var patch: Dictionary = layout[index].duplicate(true)
		var error := _validate_patch(patch)
		if not error.is_empty(): return _failure(LAYOUT_ERROR, "layout[%d].%s" % [index, error])
		for section: String in ["styleboxes", "colors", "constants"]:
			if patch.has(section):
				patch[section] = _items(patch[section], "styles" if section == "styleboxes" else section, parsed_palette, context, "layout[%d]" % index)
		patches.append(patch)
	normalized.layout = patches
	if not context.error.is_empty(): return _failure(context.error, context.detail)
	return {"ok": true, "style": normalized, "palette": parsed_palette}


static func appearance(style: Dictionary) -> Dictionary:
	return style.get("appearance", {})


static func palette(style: Dictionary) -> Dictionary:
	return style.get("palette", {})


static func apply_to_theme(theme: Theme, style: Dictionary) -> void:
	var visual := appearance(style)
	for type_name: String in visual.get("variations", {}):
		theme.set_type_variation(type_name, visual.variations[type_name])
	# Base-type art also replaces the base theme's already-styled descendants.
	# A specific external variation is reapplied afterwards and remains authoritative.
	for section: String in ["styles", "colors", "constants"]:
		var types: Array = visual.get(section, {}).keys()
		types.sort_custom(func(a: String, b: String) -> bool: return _theme_depth(theme, a) < _theme_depth(theme, b))
		for type_name: String in types:
			var targets := _theme_descendants(theme, type_name)
			targets.append(type_name)
			for target: String in targets:
				for item: String in visual[section][type_name]:
					var value: Variant = visual[section][type_name][item]
					match section:
						"styles": theme.set_stylebox(item, target, value)
						"colors": theme.set_color(item, target, value)
						"constants": theme.set_constant(item, target, value)


static func stylebox(style: Dictionary, type_name: String, item := "panel") -> StyleBox:
	return appearance(style).get("styles", {}).get(type_name, {}).get(item) as StyleBox


static func panel_style(style: Dictionary, role := "panel") -> StyleBox:
	if role == "settings":
		var settings := stylebox(style, "SettingsPanel", "panel")
		if settings != null: return settings
	return stylebox(style, "PanelContainer", "panel")


static func validate_layout(root: Control, style: Dictionary) -> String:
	for patch: Dictionary in style.get("layout", []):
		var target := _target(root, str(patch.target))
		if target == null or not _compatible(target, patch): return LAYOUT_ERROR
	return ""


func apply_layout(root: Control, style: Dictionary) -> String:
	# Resolve and verify all targets before changing anything; a failed new layout
	# leaves the previous layout intact. Paths are relative to this supplied UI root.
	var plan: Array[Dictionary] = []
	for patch: Dictionary in style.get("layout", []):
		var target := _target(root, str(patch.target))
		if target == null: return LAYOUT_ERROR
		if not _compatible(target, patch): return LAYOUT_ERROR
		plan.append({"target": target, "patch": patch})
	restore_layout()
	for entry: Dictionary in plan:
		_apply_patch(entry.target, entry.patch)
	return ""


func restore_layout() -> void:
	for index in range(_snapshots.size() - 1, -1, -1):
		var saved := _snapshots[index]
		var control: Control = saved.node.get_ref()
		if not is_instance_valid(control): continue
		for key: String in saved.properties: control.set(key, saved.properties[key])
		for key: String in saved.metadata:
			if saved.metadata[key].present: control.set_meta(key, saved.metadata[key].value)
			else: control.remove_meta(key)
		for section: String in saved.overrides:
			for item: String in saved.overrides[section]:
				var previous: Variant = saved.overrides[section][item]
				match section:
					"styleboxes":
						if previous == null: control.remove_theme_stylebox_override(item)
						else: control.add_theme_stylebox_override(item, previous)
					"colors":
						if previous == null: control.remove_theme_color_override(item)
						else: control.add_theme_color_override(item, previous)
					"constants":
						if previous == null: control.remove_theme_constant_override(item)
						else: control.add_theme_constant_override(item, previous)
		for child: Node in saved.order:
			if is_instance_valid(child) and child.get_parent() == control:
				control.move_child(child, control.get_child_count() - 1)
	_snapshots.clear()


func _apply_patch(control: Control, patch: Dictionary) -> void:
	var saved := {"node": weakref(control), "properties": {}, "overrides": {}, "metadata": {}, "order": []}
	var properties := {}
	if patch.has("minimum_size"):
		properties.custom_minimum_size = Vector2(patch.minimum_size[0], patch.minimum_size[1])
		if control is Button:
			for key: String in ["layout_owned_width", "layout_owned_height"]:
				saved.metadata[key] = {"present": control.has_meta(key), "value": control.get_meta(key, false)}
				control.set_meta(key, true)
	if patch.has("stretch_ratio"): properties.size_flags_stretch_ratio = float(patch.stretch_ratio)
	for axis: String in ["horizontal", "vertical"]:
		if patch.has(axis): properties["size_flags_" + axis] = SIZE_FLAGS[patch[axis]]
	if patch.has("direction") and control.get_class() == "BoxContainer":
		properties.vertical = patch.direction == "vertical"
	if patch.has("alignment"): properties.alignment = ALIGNMENTS[patch.alignment]
	if patch.has("columns"): properties.columns = int(patch.columns)
	if patch.has("type_variation"): properties.theme_type_variation = StringName(patch.type_variation)
	for group: String in ["anchors", "offsets"]:
		if patch.has(group):
			for index in 4:
				properties[("anchor_" if group == "anchors" else "offset_") + ["left", "top", "right", "bottom"][index]] = patch[group][index]
	# Preserve anchor/offset geometry as one unit: setting anchors affects offsets.
	if patch.has("anchors") or patch.has("offsets"):
		for prefix: String in ["anchor_", "offset_"]:
			for side: String in ["left", "top", "right", "bottom"]:
				saved.properties[prefix + side] = control.get(prefix + side)
	for key: String in properties:
		if not saved.properties.has(key): saved.properties[key] = control.get(key)
		control.set(key, properties[key])
	var overrides := {"styleboxes": patch.get("styleboxes", {}), "colors": patch.get("colors", {}), "constants": patch.get("constants", {}).duplicate()}
	if patch.has("separation"): overrides.constants.separation = int(patch.separation)
	if patch.has("margins"):
		for index in 4: overrides.constants["margin_" + ["left", "top", "right", "bottom"][index]] = int(patch.margins[index])
	for section: String in overrides:
		saved.overrides[section] = {}
		for item: String in overrides[section]:
			match section:
				"styleboxes":
					saved.overrides[section][item] = control.get_theme_stylebox(item) if control.has_theme_stylebox_override(item) else null
					control.add_theme_stylebox_override(item, overrides[section][item])
				"colors":
					var old_color: Variant = null
					if control.has_theme_color_override(item): old_color = control.get_theme_color(item)
					saved.overrides[section][item] = old_color
					control.add_theme_color_override(item, overrides[section][item])
				"constants":
					var old_constant: Variant = null
					if control.has_theme_constant_override(item): old_constant = control.get_theme_constant(item)
					saved.overrides[section][item] = old_constant
					control.add_theme_constant_override(item, overrides[section][item])
	if patch.has("order"):
		saved.order = control.get_children()
		for index in range(patch.order.size()):
			control.move_child(control.get_node(NodePath(patch.order[index])), index)
	_snapshots.append(saved)


static func _validate_patch(patch: Dictionary) -> String:
	for key: String in patch:
		if key not in LAYOUT_KEYS: return key
	if not patch.get("target") is String or not _safe_selector(patch.target): return "target"
	if patch.has("order"):
		if not patch.order is Array or patch.order.size() > 128: return "order"
		var seen := []
		for name: Variant in patch.order:
			if not name is String or not _identifier(name) or name in seen: return "order"
			seen.append(name)
	if patch.has("direction") and patch.direction not in ["horizontal", "vertical"]: return "direction"
	if patch.has("alignment") and not ALIGNMENTS.has(patch.alignment): return "alignment"
	for key: String in ["horizontal", "vertical"]:
		if patch.has(key) and not SIZE_FLAGS.has(patch[key]): return key
	for key: String in ["columns", "separation", "stretch_ratio"]:
		if patch.has(key) and not _number(patch[key], 1.0 if key == "columns" else (0.01 if key == "stretch_ratio" else 0.0), 24.0 if key == "columns" else 256.0): return key
	if patch.has("columns") and float(patch.columns) != int(patch.columns): return "columns"
	for key: String in ["anchors", "offsets", "margins", "minimum_size"]:
		if not patch.has(key): continue
		if not _numbers(patch[key], 2 if key == "minimum_size" else 4, -8192.0 if key == "offsets" else 0.0, 1.0 if key == "anchors" else 8192.0): return key
	if patch.has("type_variation") and (not patch.type_variation is String or not _identifier(patch.type_variation)): return "type_variation"
	for key: String in ["styleboxes", "colors", "constants"]:
		if patch.has(key) and not patch[key] is Dictionary: return key
	return ""


static func _compatible(control: Control, patch: Dictionary) -> bool:
	if patch.has("direction") and not control is BoxContainer: return false
	# HBox/VBox lock this native property; only a neutral BoxContainer can switch.
	if control is HBoxContainer and patch.get("direction", "horizontal") != "horizontal": return false
	if control is VBoxContainer and patch.get("direction", "vertical") != "vertical": return false
	if patch.has("alignment") and not control is BoxContainer: return false
	if patch.has("columns") and not control is GridContainer: return false
	if patch.has("separation") and not control is BoxContainer: return false
	if patch.has("margins") and not control is MarginContainer: return false
	for child_name: String in patch.get("order", []):
		var child := control.get_node_or_null(NodePath(child_name))
		if not child is Control or child.get_parent() != control: return false
	return true


static func _target(root: Control, selector: String) -> Control:
	if selector.begins_with("@"):
		return _semantic_target(root, selector.trim_prefix("@"))
	return root.get_node_or_null(NodePath(selector)) as Control


static func _semantic_target(root: Node, id: String) -> Control:
	if root is Control and str(root.get_meta("external_ui_id", "")) == id: return root
	for child: Node in root.get_children():
		var found := _semantic_target(child, id)
		if found != null: return found
	return null


static func _items(raw: Dictionary, section: String, colors: Dictionary, context: Dictionary, location: String) -> Dictionary:
	var result := {}
	for item: String in raw:
		if not _identifier(item):
			_fail(context, CONFIG_ERROR, location + "." + item)
			continue
		match section:
			"styles": result[item] = _box(raw[item], colors, context, location + "." + item)
			"colors": result[item] = _color(raw[item], colors, context, location + "." + item)
			"constants":
				if not _number(raw[item], -8192.0, 8192.0) or float(raw[item]) != int(raw[item]):
					_fail(context, CONFIG_ERROR, location + "." + item)
				else: result[item] = int(raw[item])
	return result


static func _box(raw: Variant, colors: Dictionary, context: Dictionary, location: String) -> StyleBox:
	if not raw is Dictionary:
		_fail(context, CONFIG_ERROR, location)
		return null
	for key: String in raw:
		if key not in BOX_KEYS: _fail(context, CONFIG_ERROR, location + "." + key)
	for key: String in ["content_margins", "expand_margins", "slice"]:
		if raw.has(key) and not _numbers(raw[key], 4, 0.0, 8192.0): _fail(context, CONFIG_ERROR, location + "." + key)
	for key: String in ["border_width", "corner_radius", "shadow_size"]:
		if raw.has(key) and not _number(raw[key], 0.0, 256.0): _fail(context, CONFIG_ERROR, location + "." + key)
	if raw.has("shadow_offset") and not _numbers(raw.shadow_offset, 2, -256.0, 256.0): _fail(context, CONFIG_ERROR, location + ".shadow_offset")
	if raw.has("draw_center") and not raw.draw_center is bool: _fail(context, CONFIG_ERROR, location + ".draw_center")
	if not context.error.is_empty(): return null
	var box: StyleBox
	if raw.has("texture"):
		var texture := _texture(raw.texture, context, location + ".texture")
		if texture == null: return null
		var textured := StyleBoxTexture.new()
		textured.texture = texture
		textured.modulate_color = _color(raw.get("modulate", "#ffffffff"), colors, context, location + ".modulate")
		textured.draw_center = raw.get("draw_center", true)
		var slice: Array = raw.get("slice", [0, 0, 0, 0])
		if float(slice[0]) + float(slice[2]) > texture.get_width() or float(slice[1]) + float(slice[3]) > texture.get_height():
			_fail(context, CONFIG_ERROR, location + ".slice")
			return null
		for index in 4: textured.set_texture_margin(index, float(slice[index]))
		# JSON four-side arrays are L,T,R,B; Godot's Side order is L,T,R,B.
		for axis: String in ["horizontal", "vertical"]:
			var key := "axis_stretch_" + axis
			if raw.has(key):
				if not STRETCH_MODES.has(raw[key]): _fail(context, CONFIG_ERROR, location + "." + key)
				else: textured.set(key, STRETCH_MODES[raw[key]])
		box = textured
	else:
		var flat := StyleBoxFlat.new()
		flat.bg_color = _color(raw.get("background", "#00000000"), colors, context, location + ".background")
		flat.border_color = _color(raw.get("border_color", "#00000000"), colors, context, location + ".border_color")
		flat.set_border_width_all(int(raw.get("border_width", 0)))
		flat.set_corner_radius_all(int(raw.get("corner_radius", 0)))
		flat.shadow_color = _color(raw.get("shadow_color", "#00000000"), colors, context, location + ".shadow_color")
		flat.shadow_size = int(raw.get("shadow_size", 0))
		if raw.has("shadow_offset"): flat.shadow_offset = Vector2(raw.shadow_offset[0], raw.shadow_offset[1])
		flat.draw_center = raw.get("draw_center", true)
		box = flat
	for index in 4:
		if raw.has("content_margins"): box.set_content_margin(index, float(raw.content_margins[index]))
		if raw.has("expand_margins"): box.set("expand_margin_" + ["left", "top", "right", "bottom"][index], float(raw.expand_margins[index]))
	return box


static func _texture(value: Variant, context: Dictionary, location: String) -> Texture2D:
	if not value is String or not _relative_file(value) or value.get_extension().to_lower() not in IMAGE_EXTENSIONS:
		_fail(context, CONFIG_ERROR, location)
		return null
	if context.textures.has(value): return context.textures[value]
	var path := str(context.root).path_join(value)
	if _linked_asset(str(context.root), value) or not FileAccess.file_exists(path):
		_fail(context, IMAGE_ERROR, location)
		return null
	var image := Image.new()
	if image.load(path) != OK or image.is_empty() or image.get_width() > 8192 or image.get_height() > 8192:
		_fail(context, IMAGE_ERROR, location)
		return null
	var texture := ImageTexture.create_from_image(image)
	context.textures[value] = texture
	return texture


static func _color(value: Variant, colors: Dictionary, context: Dictionary, location: String) -> Color:
	if value is String:
		if value.begins_with("$") and colors.has(value.trim_prefix("$")):
			return colors[value.trim_prefix("$")]
		if value.begins_with("#") and Color.html_is_valid(value): return Color.html(value)
	_fail(context, CONFIG_ERROR, location)
	return Color.TRANSPARENT


static func _theme_descendants(theme: Theme, type_name: String) -> Array[String]:
	var targets: Array[String] = []
	for candidate: String in theme.get_type_list():
		var current := candidate
		var seen: Array[String] = []
		while not current.is_empty() and current not in seen:
			if current == type_name or (ClassDB.class_exists(current) and ClassDB.class_exists(type_name) and ClassDB.is_parent_class(current, type_name)):
				if candidate != type_name: targets.append(candidate)
				break
			seen.append(current)
			current = theme.get_type_variation_base(current)
	return targets


static func _theme_depth(theme: Theme, type_name: String) -> int:
	var seen: Array[String] = []
	while not type_name.is_empty() and type_name not in seen:
		seen.append(type_name)
		var parent := theme.get_type_variation_base(type_name)
		if parent.is_empty() and ClassDB.class_exists(type_name): parent = ClassDB.get_parent_class(type_name)
		type_name = parent
	return seen.size()


static func _linked_asset(root: String, relative: String) -> bool:
	var directory := DirAccess.open(root)
	if directory == null: return true
	var partial := ""
	for piece: String in relative.split("/"):
		partial = piece if partial.is_empty() else partial.path_join(piece)
		if directory.is_link(partial): return true
	return false


static func _safe_selector(value: String) -> bool:
	if value == ".": return true
	if value.begins_with("@") or value.begins_with("%"):
		return _identifier(value.substr(1))
	return _relative_file(value)


static func _relative_file(value: String) -> bool:
	if value.is_empty() or value.is_absolute_path() or ":" in value or "\\" in value: return false
	for piece: String in value.split("/", true):
		if piece in ["", ".", ".."]: return false
	return true


static func _identifier(value: String) -> bool:
	return not value.is_empty() and value.length() <= 128 and value.is_valid_ascii_identifier()


static func _number(value: Variant, minimum: float, maximum: float) -> bool:
	return (value is int or value is float) and is_finite(float(value)) and float(value) >= minimum and float(value) <= maximum


static func _numbers(value: Variant, count: int, minimum: float, maximum: float) -> bool:
	if not value is Array or value.size() != count: return false
	for item: Variant in value:
		if not _number(item, minimum, maximum): return false
	return true


static func _failure(error: String, detail: String) -> Dictionary:
	return {"ok": false, "error": error, "detail": detail}


static func _fail(context: Dictionary, error: String, detail: String) -> void:
	if not str(context.error).is_empty(): return
	context.error = error
	context.detail = detail
