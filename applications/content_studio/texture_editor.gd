extends "res://applications/content_studio/asset_editor.gd"

const TextureAsset = preload("res://shared/voxel/texture.gd")

var _image := LineEdit.new()
var _rect: Array[SpinBox] = []
var _atlas := TextureRect.new()
var _tile := TextureRect.new()
var _dialog := FileDialog.new()
var _atlases := OptionButton.new()
var _atlas_image: Image
var _atlas_reference := ""
var _dragging := false
var _drag_from := Vector2i.ZERO
var _drag_to := Vector2i.ZERO


func _init() -> void:
	name = "Textures"
	folder = "textures"


func build_fields() -> void:
	label(inspector, "Spritesheet PNG")
	_image.editable = false
	inspector.add_child(_image)
	inspector.add_child(_atlases)
	_atlases.item_selected.connect(_select_atlas)
	button(inspector, "Import PNG", _import_dialog)
	label(inspector, "Atlas region (X, Y, width, height)")
	for title in ["X", "Y", "Width", "Height"]:
		var row := HBoxContainer.new()
		inspector.add_child(row)
		var caption := Label.new()
		caption.text = title
		caption.custom_minimum_size.x = 72
		row.add_child(caption)
		var field := SpinBox.new()
		field.max_value = 4096
		field.size_flags_horizontal = SIZE_EXPAND_FILL
		field.value_changed.connect(func(_value: float) -> void:
			changed()
			if not rendering:
				_update_preview())
		row.add_child(field)
		_rect.append(field)
	var view := VBoxContainer.new()
	view.size_flags_horizontal = SIZE_EXPAND_FILL
	add_child(view)
	label(view, "SPRITESHEET — drag to select a pixel region")
	_setup_image(view, _atlas, Vector2(320, 220))
	_atlas.size_flags_vertical = SIZE_EXPAND_FILL
	_atlas.mouse_filter = MOUSE_FILTER_STOP
	# The two-pixel selection outline may cross the atlas edge.
	_atlas.clip_contents = true
	_atlas.gui_input.connect(_atlas_input)
	_atlas.draw.connect(_draw_region)
	label(view, "SELECTED TEXTURE")
	_setup_image(view, _tile, Vector2(200, 200))
	add_child(_dialog)
	_dialog.access = FileDialog.ACCESS_FILESYSTEM
	_dialog.file_mode = FileDialog.FILE_MODE_OPEN_FILE
	_dialog.add_filter("*.png", "PNG spritesheets")
	_dialog.file_selected.connect(_import_png)


func _setup_image(parent: Control, view: TextureRect, size: Vector2) -> void:
	view.custom_minimum_size = size
	view.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	view.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	view.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	parent.add_child(view)


func default_data() -> Dictionary:
	return {"id": "new-texture", "image": "textures/images/sample.png", "rect": [0, 0, 16, 16]}


func validate(candidate: Dictionary) -> String:
	return TextureAsset.validate(workspace, candidate)


func render_fields() -> void:
	_image.text = data["image"]
	_atlas_reference = ""
	_refresh_atlases()
	for i in range(4):
		_rect[i].value = data["rect"][i]
	_update_preview()


func collect() -> Dictionary:
	var rect: Array = []
	for field in _rect:
		rect.append(int(field.value))
	return {"id": asset_id.text, "image": _image.text, "rect": rect}


func _update_preview() -> void:
	var current := collect()
	if _atlas_reference != current.image:
		_atlas_reference = current.image
		_atlas_image = TextureAsset.load_image(workspace.path_join(current.image))
		_atlas.texture = ImageTexture.create_from_image(_atlas_image) if _atlas_image != null else null
	_tile.texture = null
	if _atlas_image != null:
		var region := Rect2i(current.rect[0], current.rect[1], current.rect[2], current.rect[3])
		if region.has_area() and Rect2i(Vector2i.ZERO, _atlas_image.get_size()).encloses(region):
			_tile.texture = ImageTexture.create_from_image(_atlas_image.get_region(region))
	_atlas.queue_redraw()


func _refresh_atlases() -> void:
	_atlases.clear()
	for filename in DirAccess.get_files_at(workspace.path_join("textures/images")):
		if filename.ends_with(".png"):
			var reference := "textures/images/" + filename
			_atlases.add_item(filename)
			_atlases.set_item_metadata(_atlases.item_count - 1, reference)
			if reference == _image.text:
				_atlases.select(_atlases.item_count - 1)


func _select_atlas(index: int) -> void:
	_image.text = _atlases.get_item_metadata(index)
	changed()
	_update_preview()


func _atlas_bounds() -> Rect2:
	if _atlas_image == null:
		return Rect2()
	var dimensions := Vector2(_atlas_image.get_size())
	var scale := minf(_atlas.size.x / dimensions.x, _atlas.size.y / dimensions.y)
	var extent := dimensions * scale
	return Rect2((_atlas.size - extent) * 0.5, extent)


func _pixel(point: Vector2, bounds: Rect2) -> Vector2i:
	var dimensions := _atlas_image.get_size()
	var p := Vector2i(((point - bounds.position) / bounds.size * Vector2(dimensions)).floor())
	return p.clamp(Vector2i.ZERO, dimensions - Vector2i.ONE)


func _drag_region() -> Rect2i:
	var low := _drag_from.min(_drag_to)
	return Rect2i(low, _drag_from.max(_drag_to) - low + Vector2i.ONE)


func _atlas_input(event: InputEvent) -> void:
	if _atlas_image == null:
		return
	var bounds := _atlas_bounds()
	if not bounds.has_area():
		return
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
		if event.pressed and bounds.has_point(event.position):
			_drag_from = _pixel(event.position, bounds)
			_drag_to = _drag_from
			_dragging = true
		elif not event.pressed and _dragging:
			_drag_to = _pixel(event.position, bounds)
			var region := _drag_region()
			_dragging = false
			rendering = true
			for i in range(4):
				_rect[i].value = [region.position.x, region.position.y, region.size.x, region.size.y][i]
			rendering = false
			changed()
			_update_preview()
		_atlas.queue_redraw()
	elif event is InputEventMouseMotion and _dragging:
		_drag_to = _pixel(event.position, bounds)
		_atlas.queue_redraw()


func _draw_region() -> void:
	if _atlas_image == null:
		return
	var bounds := _atlas_bounds()
	var region := _drag_region() if _dragging else Rect2i(int(_rect[0].value), int(_rect[1].value), int(_rect[2].value), int(_rect[3].value))
	region = region.intersection(Rect2i(Vector2i.ZERO, _atlas_image.get_size()))
	if region.has_area():
		var scale := bounds.size / Vector2(_atlas_image.get_size())
		var display := Rect2(bounds.position + Vector2(region.position) * scale, Vector2(region.size) * scale)
		_atlas.draw_rect(display, Color(0.35, 0.85, 1, 0.16))
		_atlas.draw_rect(display, Color("#65dfef"), false, 2.0)


func _import_dialog() -> void:
	if workspace.begins_with("res://"):
		status.text = "Create an external workspace first."
		return
	_dialog.popup_centered_ratio(0.7)


func _import_png(path: String) -> void:
	var image := TextureAsset.load_image(path)
	if image == null:
		status.text = "Invalid PNG (maximum 4096 × 4096)."
		return
	var id := path.get_file().get_basename().to_lower()
	if not JsonFile.valid_id(id):
		status.text = "PNG filename must be a stable lowercase ID."
		return
	var reference := "textures/images/" + id + ".png"
	if DirAccess.make_dir_recursive_absolute(workspace.path_join("textures/images")) not in [OK, ERR_ALREADY_EXISTS]:
		status.text = "Cannot create image directory."
		return
	var destination := workspace.path_join(reference)
	if FileAccess.file_exists(destination):
		if FileAccess.get_sha256(path) != FileAccess.get_sha256(destination):
			status.text = "An image with this name already exists."
			return
	else:
		var error := DirAccess.copy_absolute(path, destination)
		if error != OK:
			status.text = "Cannot import PNG."
			return
	_image.text = reference
	_refresh_atlases()
	rendering = true
	_rect[0].value = 0
	_rect[1].value = 0
	_rect[2].value = image.get_width()
	_rect[3].value = image.get_height()
	rendering = false
	changed()
	_update_preview()
	status.text = "PNG imported. Choose a region and save the binding."
