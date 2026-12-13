extends "res://applications/content_studio/asset_editor.gd"

const TextureAsset = preload("res://shared/voxel/texture.gd")

var _image := LineEdit.new()
var _rect: Array[SpinBox] = []
var _atlas := TextureRect.new()
var _tile := TextureRect.new()
var _dialog := FileDialog.new()


func _init() -> void:
	name = "Textures"
	folder = "textures"


func build_fields() -> void:
	label(inspector, "Spritesheet PNG")
	_image.editable = false
	inspector.add_child(_image)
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
	add_child(view)
	label(view, "SPRITESHEET")
	_setup_image(view, _atlas, Vector2(320, 130))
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
	var image := TextureAsset.load_image(workspace.path_join(current["image"]))
	_atlas.texture = ImageTexture.create_from_image(image) if image != null else null
	_tile.texture = null
	if validate(current).is_empty():
		_tile.texture = ImageTexture.create_from_image(TextureAsset.crop(workspace, current))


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
	rendering = true
	_rect[0].value = 0
	_rect[1].value = 0
	_rect[2].value = image.get_width()
	_rect[3].value = image.get_height()
	rendering = false
	changed()
	_update_preview()
	status.text = "PNG imported. Choose a region and save the binding."
