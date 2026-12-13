extends RefCounted

const JsonFile = preload("res://shared/content_json.gd")


static func load_image(path: String) -> Image:
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		if path.begins_with("res://") and ResourceLoader.exists(path):
			var resource := ResourceLoader.load(path) as Texture2D
			if resource != null:
				return resource.get_image()
		return null
	if file.get_length() > 16777216:
		return null
	var bytes := file.get_buffer(file.get_length())
	# Inspect PNG dimensions before decoding to bound memory use.
	if bytes.size() < 24 or bytes.slice(0, 8).hex_encode() != "89504e470d0a1a0a":
		return null
	var width := 0
	var height := 0
	for i in range(4):
		width = width * 256 + bytes[16 + i]
		height = height * 256 + bytes[20 + i]
	if width < 1 or height < 1 or width > 4096 or height > 4096:
		return null
	var image := Image.new()
	return image if image.load_png_from_buffer(bytes) == OK else null


static func validate(root: String, data: Variant) -> String:
	if not data is Dictionary or data.size() != 3 or not JsonFile.valid_id(data.get("id")):
		return "Invalid Texture schema."
	var source: Variant = data.get("image")
	if not source is String or not source.begins_with("textures/images/") or not source.ends_with(".png") or source != "textures/images/" + source.get_file() or not JsonFile.valid_id(source.get_file().get_basename()):
		return "Expected a workspace PNG reference."
	var rect: Variant = data.get("rect")
	if not rect is Array or rect.size() != 4:
		return "Expected region X, Y, width, height."
	for v in rect:
		if not (v is int or v is float) or v < 0 or v > 4096 or int(v) != v:
			return "Invalid texture region."
	var image := load_image(root.path_join(source))
	if image == null:
		return "Missing or invalid PNG."
	if rect[2] < 1 or rect[3] < 1 or rect[0] + rect[2] > image.get_width() or rect[1] + rect[3] > image.get_height():
		return "Region exceeds PNG bounds."
	return ""


static func load_file(root: String, reference: String) -> Dictionary:
	if not JsonFile.valid_reference(reference, "textures"):
		return {"error": "Invalid texture reference."}
	var result := JsonFile.read(root.path_join(reference))
	if result.has("error"):
		return result
	var error := validate(root, result["data"])
	if error.is_empty() and result["data"]["id"] != reference.get_file().get_basename():
		error = "Texture ID must match filename."
	return result if error.is_empty() else {"error": error}


static func crop(root: String, data: Dictionary) -> Image:
	var image := load_image(root.path_join(data["image"]))
	if image == null:
		return null
	var rect: Array = data["rect"]
	return image.get_region(Rect2i(int(rect[0]), int(rect[1]), int(rect[2]), int(rect[3])))
